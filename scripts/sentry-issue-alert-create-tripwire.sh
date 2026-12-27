#!/usr/bin/env bash
# Guard A(ii) — no run ever CREATES a `sentry_issue_alert` again (#7650 Phase 2).
# Guard 2 (#8451) — no run ever WRITES a `sentry_alert` that carries a legacy
# trigger the provider cannot express.
# Guard 5 (#13559) — no run ever WRITES a `sentry_alert` whose trigger group
# carries a condition Sentry's workflow API refuses as a trigger.
#
# Usage: sentry-issue-alert-create-tripwire.sh <plan.json>
# Exit 0 = the plan creates no sentry_issue_alert, writes no legacy-trigger
#          sentry_alert, and writes no sentry_alert with a non-trigger
#          condition (or an unknown value) in `trigger_conditions`.
# Exit 1 = it does, or the plan could not be read or evaluated.
#
# GUARD MAP. A(ii), 2 and 5 live here. Guard 1 (#6606, uptime) and Guard 4
# (#8451, frozen pin) are in scripts/sentry-alert-live-fidelity.sh; Guard 3
# (#8630, monitor binding) is scripts/sentry-monitor-binding-gate.sh. A(ii), 2,
# 3 and 5 are tested in tests/scripts/test-sentry-alert-adoption-guards.sh.
#
# ── WHY A SEPARATE, NARROW TRIPWIRE ────────────────────────────────────────
# The repo owns ZERO `sentry_issue_alert` resources. The last two
# (`auth_per_user_loop`, `sandbox_startup_failure`) were adopted as
# `sentry_alert` in #8451 after Sentry returned HTTP 410 for the legacy
# alert-rule API; `git_data_boot_warning` moved in Phase 3.4 and the other 27 in
# #7650 Phase 2. Every path that creates one now is a mistake:
#
#   * a re-authored block after someone "restores" one of the 27, which would
#     create a SECOND live rule paging on the same events; or
#   * a failed adoption that Terraform decides to resolve by creating rather
#     than importing.
#
# Both bill, both double-page, and one of them is `byok-art-33-breach` — the
# rule whose silence stops the GDPR Art. 33 72-hour clock from ever starting.
#
# ── GUARD 2: THE LEGACY-TRIGGER WRITE (#8451) ──────────────────────────────
# The two adopted rules page on `event_unique_user_frequency_count`, which the
# v0.15.7 provider cannot model (upstream jianyuan/terraform-provider-sentry
# issue 950, fixed on main but in no release; tracked at #7985). Read keeps only
# the TYPE string in `legacy_trigger_conditions`, dropping `{interval,value}`.
# Write (`getTriggerConditions`, shared by Create and Update) re-sends every
# legacy entry as `comparison: true`, so any create, update or replace would
# replace "> N distinct users in <window>" with a boolean, and `terraform plan`
# cannot show it because the threshold never existed in config.
# `ignore_changes = all` means no Update is planned today; this refusal covers
# the day someone narrows it, and every Create (a Sentry-UI delete dropping the
# rule from state, a label rename under [ack-destroy], `-replace`/taint).
# It keys on the LEGACY field, not the trigger type. The #7985 native
# conversion (`event_unique_user_frequency_count`) is itself refused by Sentry
# as a trigger since #129225, so it is no longer a safe path; see Guard 5.
# An import (`["no-op"]` + `importing`) is a read and is not refused.
#
# WHICH STATES IT READS, and why each (review of #8451):
#   * `after`  — the write itself. ANY legacy entry, not only the types the
#     fidelity projection excludes: the provider re-sends EVERY legacy entry
#     with `comparison: true`, so a type outside that set loses its parameters
#     the same way.
#   * `before` — the refreshed state. Narrowing `ignore_changes` AND deleting the
#     `legacy_trigger_conditions` line plans an update whose `after` legacy is
#     null while the live rule still carries the trigger: the write would strip
#     the paging trigger outright. The refreshed `before` still shows it.
#   * `after_unknown` — a legacy value computed at apply time cannot be judged
#     at plan time, so it is refused rather than passed.
# The #7985 conversion is not blocked by `before`: it bumps the provider first,
# and a provider that models the trigger reads it into the NATIVE field, so the
# refreshed `before` carries no legacy entry. If a future provider still reads
# it as legacy, the conversion is not safe yet — which is this refusal's job.
# (2026-12-05, #13559: Sentry now refuses that native trigger on any write, so the pair's exit is the action-filter shape (#13563); Guard 5 refuses the native form.)
#
# ── GUARD 5: THE TRIGGER GROUP SENTRY ACCEPTS (#13559) ─────────────────────
# Since getsentry/sentry PR #129225 (2026-11-19) every workflow create AND
# update rejects a trigger outside Sentry's WORKFLOW_TRIGGER group with HTTP
# 400; `event_frequency_count` is an ACTION_FILTER condition. The new
# dsar_workspace_source_unavailable rule copied the art17 set and its create
# failed on main. The 37 live rules (as of 2026-12-04) that still carry a
# stored frequency trigger keep firing (read back 2026-12-05), but any write
# to one would be refused. So a write passes only if every element of
# `trigger_conditions` carries exactly ONE non-null key and that key is one of
# the four lifecycle keys provider 0.15.7 models natively. Anything else
# (a typeless element, a key a future provider adds) fails closed. An empty
# list passes: an empty trigger group fires on every event. Evidence, recipes
# and the legacy-rule migration checklist:
# apps/web-platform/infra/sentry/README.md "Trigger conditions Sentry accepts
# (#13559)"; tracking #13563.
#
# WHICH STATES IT READS:
#   * `after` only — the write is what Sentry validates. Reading `before`
#     would refuse the migration itself (before = art17 shape, after = []),
#     the opposite of Guard 2, whose hazard lives in the refreshed state.
#   * `after_unknown.trigger_conditions` only — a value computed at apply
#     time cannot be judged, so any `true` in it refuses, and a non-object
#     `after_unknown` is a jq error, which refuses. Not the whole of
#     `after_unknown`: a real create plans `id` and `monitor_ids` unknown.
#   * `legacy_trigger_conditions` is not re-checked: Guard 2 refuses every
#     write carrying one.
#
# PROVIDER BUMP: re-derive the provider's native trigger keys, then move
# GUARD5_ALLOW below, the suite's set-identity pin (G5-11, which also pins the
# provider version), the `every_event` RED row (G5-6) and `def lifecycle` in
# tests/scripts/lib/sentry-alert-projection.jq together, and add any new key's
# null to the element-shape fixtures (`def native` in the adoption-guards suite,
# `_null_trig` in test-sentry-alert-reference-gate.sh). The refusal message
# prints the list from GUARD5_ALLOW, so it has no copy of its own.
#
# ── WHY IT IS NOT REACHABLE FROM [ack-destroy] ─────────────────────────────
# It is invoked BEFORE the ack is consulted, in both jobs, and it never reads
# the commit message. An unexplained create is a different failure from an
# intended destroy; typing one ack must not wave the other through. Modelled on
# `apex_move_orphans`: a narrow, un-ackable statement sitting on top of the
# broad diff-matched gate rather than inside it.
#
# ── WHY index("create") AND NOT == ["create"] ──────────────────────────────
# A `create_before_destroy` replace serialises as `["create","delete"]` (the
# ordering is not fixed), and a replace of a live rule is still that rule
# being torn down and rebuilt. `destroy-guard-filter-sentry.jq` uses
# exact equality for `resource_creates` for the opposite and equally deliberate
# reason — there, counting a replace as a create would fail an already-correct
# acknowledged plan twice and train blanket-acking. Here there is no ack to
# erode, so the wider selector is the right one. Guard 2 uses the same wide
# selector for the same reason, plus `update`.
#
# Behaviour is unit-tested by tests/scripts/test-sentry-alert-adoption-guards.sh.
set -uo pipefail

PLAN="${1:?usage: sentry-issue-alert-create-tripwire.sh <plan.json>}"

if [[ ! -r "$PLAN" ]]; then
  echo "::error::sentry_issue_alert create tripwire: plan JSON not readable at '$PLAN'." >&2
  exit 1
fi

# Vacuity floor on the guard's own dispatch. A full-root plan ALWAYS carries a
# row per managed resource, no-ops included (the live baseline carries 88), so
# an absent or empty `resource_changes` does not mean "nothing to check" — it
# means this is not the document we think it is, or `terraform show` failed and
# left a stub. A guard that examined nothing must not report success.
rows=$(jq -r '(.resource_changes // []) | if type == "array" then length else "not-an-array" end' "$PLAN" 2>/dev/null) || rows=""
if [[ ! "$rows" =~ ^[0-9]+$ ]]; then
  echo "::error::sentry_issue_alert create tripwire: could not read .resource_changes from '$PLAN'." >&2
  exit 1
fi
if [[ "$rows" -eq 0 ]]; then
  echo "::error::sentry_issue_alert create tripwire: '$PLAN' has ZERO resource_changes rows." >&2
  echo "::error::A full-root Sentry plan always carries one row per managed resource, no-ops included. Zero rows means the plan document is truncated, targeted, or was never written — not that there is nothing to check. Refusing to report PASS." >&2
  exit 1
fi

creates=$(jq -r '
  [ .resource_changes[]?
    | select(.type == "sentry_issue_alert")
    | select((.change.actions // []) | index("create"))
    | "\(.address) actions=\((.change.actions // []) | join(","))" ]
  | .[]
' "$PLAN") || {
  echo "::error::sentry_issue_alert create tripwire: could not parse '$PLAN'." >&2
  exit 1
}

legacy_writes=$(jq -r '
  def legacy(x): (x // {}) | (.legacy_trigger_conditions // []) | if type == "array" then . else [tostring] end;
  [ .resource_changes[]?
    | select(.type == "sentry_alert")
    | select((.change.actions // []) | (index("create") or index("update")))
    | legacy(.change.after) as $after
    | legacy(.change.before) as $before
    | ((.change.after_unknown // {}) | if type == "object" then (.legacy_trigger_conditions // false) else false end) as $unknown
    | select(($after | length) > 0 or ($before | length) > 0 or ($unknown != false))
    | "\(.address) actions=\((.change.actions // []) | join(",")) legacy_trigger_conditions after=[\($after | join(","))] before=[\($before | join(","))]\(if $unknown != false then " after=(unknown at plan time)" else "" end)" ]
  | .[]
' "$PLAN") || {
  echo "::error::sentry_issue_alert create tripwire: could not evaluate the legacy-trigger check on '$PLAN'." >&2
  exit 1
}

# The one copy of the Guard 5 allowlist: the jq below and the refusal message
# both read it, and suite row G5-11 pins its set.
GUARD5_ALLOW='def allow: ["first_seen_event", "reappeared_event", "regression_event", "issue_resolved_trigger"];'

trigger_writes=$(jq -r "$GUARD5_ALLOW"'
  [ .resource_changes[]?
    | select(.type == "sentry_alert")
    | select((.change.actions // []) | (index("create") or index("update")))
    | ((.change.after_unknown // {}) | (.trigger_conditions // false) | any(..; . == true)) as $unknown
    | ((.change.after // {}) | .trigger_conditions
       | if . == null then [] elif type == "array" then . else error("trigger_conditions is not a list") end
       | [ .[] | [ to_entries[] | select(.value != null) | .key ] ]) as $elems
    | select($unknown or ([ $elems[][] ] - allow | length > 0) or any($elems[]; length != 1))
    | "\(.address) actions=\((.change.actions // []) | join(",")) trigger_conditions=\(if $unknown then "(unknown at plan time)" else "[\($elems | map(if length == 1 then .[0] else "{\(join("+"))}" end) | join(","))]" end)" ]
  | .[]
' "$PLAN") || {
  echo "::error::sentry_alert trigger-group guard (Guard 5): could not evaluate trigger_conditions on '$PLAN'. Refusing to report PASS." >&2
  exit 1
}

if [[ -z "$creates" && -z "$legacy_writes" && -z "$trigger_writes" ]]; then
  echo "sentry_issue_alert create tripwire: PASS (no sentry_issue_alert create, no legacy-trigger sentry_alert write, and no sentry_alert write outside the trigger group (Guard 5) in $rows plan row(s))"
  exit 0
fi

if [[ -n "$creates" ]]; then
  count=$(grep -c '' <<<"$creates")
  echo "::error::sentry_issue_alert create tripwire: this plan CREATES ${count} sentry_issue_alert resource(s):" >&2
  while IFS= read -r line; do echo "::error::  $line" >&2; done <<<"$creates"
  echo "::error::No sentry_issue_alert resource may exist: every rule in issue-alerts.tf is a sentry_alert, the last two (auth_per_user_loop, sandbox_startup_failure) adopted in #8451 after the legacy alert-rule API returned HTTP 410. A create here means a duplicate live paging rule that bills and double-pages, or an adoption that failed and is being resolved by creating instead of importing. There is NO acknowledgement for this and [ack-destroy] does not reach it: investigate the divergence." >&2
fi

if [[ -n "$legacy_writes" ]]; then
  count=$(grep -c '' <<<"$legacy_writes")
  echo "::error::sentry_issue_alert create tripwire: this plan WRITES ${count} sentry_alert resource(s) that carry a legacy trigger (before, after, or unknown at plan time):" >&2
  while IFS= read -r line; do echo "::error::  $line" >&2; done <<<"$legacy_writes"
  echo "::error::Provider v0.15.7 keeps only the type string of these triggers in legacy_trigger_conditions and re-sends each one with comparison: true on create and update, so applying this plan would replace the rule's paging threshold (N distinct users in a window) with a boolean, or strip the trigger if the write drops it. terraform plan cannot show that change. Import no-ops are allowed; a create, update or replace is not. The remedy is the #7985 native conversion (a provider release that models the trigger), not an edit to this rule's block. There is NO acknowledgement for this and [ack-destroy] does not reach it." >&2
fi

if [[ -n "$trigger_writes" ]]; then
  count=$(grep -c '' <<<"$trigger_writes")
  allowed=$(jq -rn "$GUARD5_ALLOW"' allow | join(", ")') || allowed="(allowlist unreadable)"
  # Remedy BEFORE the per-row list: GitHub keeps 10 error annotations per step,
  # and a long list must not push the fix out of the annotations.
  echo "::error::sentry_alert trigger-group guard (Guard 5): this plan WRITES ${count} sentry_alert resource(s) whose trigger_conditions hold an element that is not exactly one of ${allowed} (or are unknown at plan time). Sentry rejects such a write with HTTP 400 (getsentry/sentry PR #129225): event_frequency_count and every other non-lifecycle type is an action-filter condition, not a trigger." >&2
  echo "::error::sentry_alert trigger-group guard (Guard 5): remedy — to page on every event use trigger_conditions = [] (an empty group always fires; pages stay throttled by frequency_minutes per (rule, issue group)); if the value is unknown, write trigger_conditions = [] explicitly. If a named rule is a legacy rule, any write re-sends its stored triggers: if you edited its block (or something it shares), revert that change; if its block is untouched, the rule changed or was deleted in Sentry, so migrate the block rather than re-send the old shape. Which legacy shapes migrate today, and the interim for a threshold rule: apps/web-platform/infra/sentry/README.md 'Trigger conditions Sentry accepts (#13559)'; tracking #13563. There is NO acknowledgement for this and [ack-destroy] does not reach it. Separately, migrating an EXISTING rule's trigger list to [] removes its trigger elements, which the Sentry destroy gate counts as a nested delete, so that migration PR also needs [ack-destroy] for sentry-destroy-required (it satisfies the destroy gates only, never this guard). [ack-destroy] is ONE repo-wide token: every apply-* destroy gate the merge triggers reads it (the Sentry destroy gate and apply-web-platform-infra.yml's), it acknowledges ALL destructive changes in those plans, and the gate output does not list nested removals. Before adding it, check the Sentry plan's nested removals (run the gate's counter as apps/web-platform/infra/sentry/README.md 'Migration, by shape' step 4 shows: nested_deletes must equal the trigger elements you drop) and the web-platform plan (reboot_updates must be 0, never acked; resource_deletes and nested_deletes each 0 or intended). Form: a line holding only [ack-destroy] in a commit BODY, e.g. git commit --allow-empty -m \"<subject>\" -m \"[ack-destroy]\"." >&2
  while IFS= read -r line; do echo "::error::  $line" >&2; done <<<"$trigger_writes"
fi
exit 1
