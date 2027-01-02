# Sentry alerting for the web-platform project.
#
# THE COUNT, read from this file and never restated from memory (#11637 PR-3d1):
# 77 `sentry_alert` resources here and 0 `sentry_issue_alert`
#   grep -cE '^resource +"sentry_alert"' issue-alerts.tf        -> 77
#   grep -cE '^resource +"sentry_issue_alert"' issue-alerts.tf  -> 0
# The root holds 78 (cron-monitor-alerts.tf has one more); README.md's opening
# rule-count sentence states the root count and test/sentry-git-data-pin-fault-alert-op-contract.test.ts
# pins it. The rest of this header is the history of the "28 + 2" count it
# used to state, kept as a dated record and superseded by the two greps above.
#
# ADOPTED (history, 2026-09): 28 of the 30 rules were managed as `sentry_alert`, the non-deprecated
# resource. TWO remained on the deprecated `sentry_issue_alert`, and they were
# blocked for ONE shared reason:
#   - `auth-per-user-loop` and `sandbox-startup-failure` both use
#     `event_unique_user_frequency_count`, which v0.15.7's `trigger_conditions`
#     does not offer (verified against the provider schema at the pinned tag,
#     not a changelog — upstream jianyuan/terraform-provider-sentry issue 950).
# The count was then 28 + 2.
#
# HISTORY OF THIS COUNT, because it has been wrong twice and both times the
# wrongness outlived the edit that caused it. Phase 2 (2026-09-04) took it to
# 27 + 3; a revision of this header then said 27 + 2 and named only the two
# blocked rules, which was already false against this file's own README.
# `git-data-boot-warning` was the third: never blocked by 950 (it triggers on
# `event_frequency`), it lingered only because it post-dated Phase 2's adoption
# capture. #7985 Phase 3.4 migrated it, taking the count to 28 + 2 — the same
# arithmetic the stale revision asserted, now actually true.
#
# THE REMAINING TWO ARE A RELEASE WATCH, NOT A FIX WATCH. Upstream 950 was FIXED
# on 2026-09-09 (PR #953, commit 0deba790) — seven days AFTER v0.15.7, the latest
# release. Terraform consumes releases, so a closed upstream issue does not
# unblock them. Tracked at #7985, whose follow-through probe polls for a release
# that actually CONTAINS that commit rather than merely outranking the pin.
#
# > **Superseded 2026-09-09 (#7985 Phase 3.4):** the reading above is the
# > 2026-09-06 measurement and is left exactly as taken. Since then
# > `git_data_boot_warning` migrated, so the counts it cites are history: the
# > `sentry_alert` set is now 28 and the surviving `sentry_issue_alert` set is
# > TWO, not the three it names. Phase 3.4 added one further `removed{}`/
# > `import{}` pair, which the forget/import bijection gate checks as a set and
# > not against a hardcoded 27.
#
# > **Superseded 2026-09-21 (#8451):** the legacy alert-rule family is REMOVED —
# > a persistent 410 on every plan since 2026-09-18 — so no resource reads it. The
# > last two are adopted as `sentry_alert` under an `ignore_changes = all` freeze
# > until #7985 (see the frozen-rules banner below). Every rule here is now a
# > `sentry_alert`; AC17 derives the counts from this file, so none is restated.

# NAMES ARE LOAD-BEARING. `apps/web-platform/scripts/assert-byok-rules-exist.sh`
# EXPECTED_RULES and the operator dashboard queries both key on the `name`
# string. Preserve every byte.
#
# AUTHORING SOURCE. The 27 blocks below were generated from the committed live
# capture `knowledge-base/project/specs/fix-7650-sentry-alert-migration/
# phase2-live-workflows-capture-2026-09-04.json` — never from this file's own
# prior contents and never from configure-sentry-alerts.sh. Measured
# 2026-09-04: that script writes `frequency 60` for all three auth burst rules
# while live carries 60/61/62, so it is a drift source, not a source of truth.
# See phase2-measurements-2026-09-04.md.
#
# ADOPTION MECHANISM (RETIRED 2026-09-06, #7826). Each rule CARRIED a paired
# `removed{}` (forget the `sentry_issue_alert` address without destroying the
# live object) and `import{}` (adopt the same live object at the `sentry_alert`
# address). All 54 blocks landed in one merge, did their job at apply time, and
# have now been deleted. The 27 `import{}` blocks each pinned a hardcoded live
# instance id (the `removed{}` blocks named a Terraform address, not an id), so
# while they remained this root could not be rebuilt from an empty state — a DR rebuild or
# a second Sentry org would have tried to import ids that do not exist there and
# failed rather than creating the rules.
#
# WHERE THE ADOPTED IDS LIVE NOW. The `import{}` blocks were the last committed
# record of which live Sentry object each address adopted. That mapping now
# exists in exactly two places: Terraform state, and the committed capture named
# under AUTHORING SOURCE above. Recovery is a two-step join, and both halves are
# committed: that capture maps live id -> live rule NAME, and each
# `resource "sentry_alert" "<label>"` block below carries its `name`. Neither half
# needs Terraform state.
#
# The removal was gated, not assumed. Measured on `main` 2026-09-06, all three
# limbs: 27 `sentry_alert` addresses in state forming an exact 1:1 with the 27
# resource labels here; the surviving `sentry_issue_alert` set being exactly the
# three named above, disjoint from all 27 `removed{}` from-labels (so no forget
# had silently failed, which would have made deleting its block plan a DESTROY
# of a live paging rule); and `scripts/sentry-alert-live-fidelity.sh` reporting
# PASS field-for-field against the capture.
#
# TRIGGER LOGIC IS HARDCODED BY THE PROVIDER. `sentry_alert` exposes no
# `logic_type` on `trigger_conditions` -- it always applies `any-short`. That is
# semantics-preserving for all 27: measured 2026-09-04, every in-scope rule whose
# live `logicType` is "all" carries exactly ONE trigger condition, where `all` and
# `any-short` are identical, and zero rules have both multiple conditions and a
# non-any-short logic type. Had even one, adoption would have silently WIDENED a
# live paging trigger. Do not add a multi-condition trigger here without
# re-checking that. (Stated once: a per-block copy on 27 of 27 blocks is
# boilerplate, and the plan's own Cut List rejects markers that ship
# pre-suppressed for exactly that reason.)
#
# `ignore_changes = [environment]` on every block except the two frozen ones
# (#8451, `ignore_changes = all`, see their banner): no block SETS `environment`
# and all 27 are live-null, so this defends against an out-of-band UI edit
# binding a rule to an environment, not against config drift. It is deliberately
# the ONLY ignored attribute -- the wide `ignore_changes` the legacy blocks
# carried is what made Terraform not own their filters (see
# assert-byok-rules-exist.sh and the 2026-08-19 learning).
#
# THREE RESOURCE LABELS ARE NOT MECHANICAL derivations of their live name:
#   cron-egress-blocked            -> egress_blocked
#   web-host-private-nic-boot-gate -> web_private_nic_boot_gate
#   web-host-terminal-boot-fatal   -> web_terminal_boot_fatal
# These are historical aliases inherited from the `sentry_issue_alert` blocks
# this migration replaces. Being precise about why they are kept, because the
# obvious justification is wrong for half of it: the alias is FORCED only on the
# `removed{}` from-addresses, which must match the addresses already in state.
# The new `sentry_alert` labels were free to choose. They match the aliases so
# that a rule's three blocks (resource / removed / import) share one label and
# the forget<->import bijection is readable by eye. Once this config is applied
# the `sentry_alert` labels ARE state, and renaming one then IS a Terraform
# address change -- a destroy+create of a live paging rule. So: free to change
# before the first apply, load-bearing after it. Do not "tidy" them.
#
# Note the three runs below are sorted by LIVE RULE NAME, not by label, so
# `egress_blocked` sits under `cron-egress-blocked` between
# `container_restart_burst` and `disk_io_wal_concentration`. That is consistent
# across all three runs and is not a sort bug.
#
# A CLEAN PLAN IS NOT EVIDENCE THE DEPRECATION LIFTED. All THREE survivors still
# read through the deprecated endpoint, so a green plan may simply mean it ran
# outside a brownout window. The brownout retry in apply-sentry-infra.yml STAYS
# until zero `sentry_issue_alert` resources remain. Phase 3.4 is only PARTLY
# blocked on 950: that upstream issue blocks `auth_per_user_loop` and
# `sandbox_startup_failure`, whose `event_unique_user_frequency_count` trigger the
# pinned provider cannot express. `git_data_boot_warning` uses `event_frequency`,
# which `sentry_alert.trigger_conditions` already expresses in 11 of the 27 blocks
# below — it is migratable today, and stays only because it landed after the
# adoption capture was taken.
#
# > **Superseded 2026-09-21 (#8451):** the family is removed (persistent 410); no
# > resource reads it and the brownout retry is gone from apply-sentry-infra.yml.
# > The last two are adopted as `sentry_alert` under an `ignore_changes = all`
# > freeze until #7985.

data "sentry_project_issue_stream_monitor" "web_platform" {
  organization = var.sentry_org
  project      = var.sentry_project
  first        = true
}

# --------------------------------------------------------------------------
# The TWO FROZEN rules (#8451). Both read through Sentry's legacy alert-rule API,
# which now answers `410 {"detail":"This API no longer exists."}` on every plan
# since 2026-09-18, so as `sentry_issue_alert` they wedged every full-root plan.
# They are adopted as `sentry_alert` below, with their trigger carried by TYPE
# only: `event_unique_user_frequency_count` is absent from `trigger_conditions`
# at v0.15.7 (upstream issue 950 — fixed on main 2026-09-09, unreleased; #7985).
#
# WHY `ignore_changes = all`, AND WHY THE TRIPWIRE. The provider reads an
# unmodeled trigger into `legacy_trigger_conditions` as a bare type string and
# DISCARDS its `{value, interval}`; on ANY Create or Update it re-sends each
# legacy entry with `comparison: true` (resource_alert_impl.go
# getTriggerConditions). One write would replace "> 3 distinct users / 5m" and
# "> 2 distinct tenants / 1h" with a boolean, and `terraform plan` could not show
# it. `ignore_changes = all` removes Update structurally;
# scripts/sentry-issue-alert-create-tripwire.sh refuses Create, replace, and an
# Update after someone narrows `ignore_changes`, at plan_pr and before apply.
# The live values are pinned by scripts/sentry-alert-live-fidelity.sh against the
# committed capture. Terraform owns these rules' EXISTENCE (the address and the
# destroy gate), not their content, until #7985's native conversion.
# (2026-12-05, #13559: Sentry now refuses that native trigger on any write, so the pair's exit is the action-filter shape (#13563).)
# --------------------------------------------------------------------------

removed {
  from = sentry_issue_alert.auth_per_user_loop
  lifecycle {
    destroy = false
  }
}

import {
  to = sentry_alert.auth_per_user_loop
  id = "${var.sentry_org}/566671" # WORKFLOW id (GET /workflows/), not the /rules/ id
}

# EDITS TO THIS BLOCK ARE INERT until #7985 (ignore_changes = all). Terraform owns this rule's
# EXISTENCE only. Change its content in a #7985 conversion, never by editing these values.
# Values below are the live workflow 566671 as read 2026-09-21, equal to the committed capture
# phase34-live-workflows-capture-2026-09-09.json (pinned by the op-contract test).
resource "sentry_alert" "auth_per_user_loop" {
  organization      = var.sentry_org
  name              = "auth-per-user-loop"
  enabled           = true
  frequency_minutes = 30
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  # Live trigger: event_unique_user_frequency_count {value = 3, interval = "5m"} (STRICT `>`).
  # v0.15.7 cannot model it, so it is carried by TYPE only.
  trigger_conditions        = []
  legacy_trigger_conditions = ["event_unique_user_frequency_count"]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "auth" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  # ALL, not [environment]: any Create/Update re-sends every legacy trigger with
  # `comparison: true`, destroying the threshold. Remove only together with the
  # native-trigger conversion (#7985).
  lifecycle {
    ignore_changes = all
  }
}

# #7772 — git-data's WARNING stages, which until now reached no rule at all.
#
# WHAT WAS BROKEN. git-data-emit mirrors two degradations to Sentry at level:warning:
# `betterstack_ingest` (shipped #7460 — the emitter fell back to the stale baked token after a
# Better-Stack-side rotation, so the pre-Doppler stages go dark) and, as of #7772,
# `gitdata_nftables_metadata_warn` (the metadata-egress drop failed to arm). NOTHING read either.
# (#8043 F11) A THIRD was in the same state: `sshd_config_warn` — emitted by the sshd stage when
# `sshd -t` could not run, when the unit action failed, and now (#8043) when a hardening
# directive is absent from the `sshd -T` effective config or `-T` could not run. The rehearsal
# row that carried the F11 measurement ("Unit sshd.service not found.") reached no rule at all;
# the op-contract test now derives the emitter's warning vocabulary and set-compares it here.
# `git_data_boot_fatal` below filters fourteen stage values and neither is among them, and the rung-2
# rehearsal's `_sentry_consult` is pinned to level:fatal BY DESIGN — its job is catching a boot
# death the Better Stack read missed. ADR-198 states this plainly: as shipped, the mirror was "a
# queryable record for whoever is already looking", which is a weaker claim than "not silent".
#
# WHY A SEPARATE RULE, not two more values on the fatal router: these are not terminal. The host
# boots. An unarmed egress drop is a hardening regression and a stale ingest token is a telemetry
# regression; paging the founder for either would train them to discount the rule that also
# carries genuine dark-host fatals. Same argument the private-NIC gate below makes for itself.
#
# WHY IT MATTERS MOST ON THE FIRST BOOT — which is exactly when it now exists. git-data's
# user_data is ForceNew, so this had to land before birth or cost a destructive host replace.
# On that first boot nobody is watching a dashboard, and an ingest failure would otherwise be
# discovered by its own absence, which is the hardest signal to notice.
#
# NOT `first_seen_event` (V2). That fires once per issue GROUP, ever. soleur-boot-emit sends one
# shared message for every stage, so all boot events land in a single perpetually-active group —
# the rule would fire once and go inert for the life of the host, silent for exactly the repeat
# failures that indicate something systemic. `event_frequency > 0 / 1h` fires on each occurrence.
#
# `fallthrough_type = "NoOne"` is what makes this NON-paging: IssueOwners has no ownership rule on
# this project, so the fatal router's "ActiveMembers" fallthrough pages the solo founder. NoOne
# means it lands in the issue stream to be read, not pushed. That is the whole severity split.
# MIGRATED to `sentry_alert` (#7985 Phase 3.4, 2026-09-09). This rule was NEVER blocked by
# upstream jianyuan/terraform-provider-sentry issue 950 — that issue is about
# `event_unique_user_frequency_count`, and this rule triggers on `event_frequency`, which
# `sentry_alert.trigger_conditions` already expresses as `event_frequency_count` in 11 of the
# migrated blocks below. It stayed on the deprecated resource only because it landed AFTER
# Phase 2's adoption capture was taken, so it was never in that migration's scope.
#
# FIELD MAPPING, each verified against a migrated block in this same file rather than inferred
# from the provider docs: `frequency` -> `frequency_minutes`; `project` -> `monitor_ids`;
# `conditions_v2.event_frequency{comparison_type="count"}` -> `trigger_conditions.
# event_frequency_count` (proven at `git_data_boot_fatal` with the identical
# `interval = "1h", value = 0`, until #13890 moved that block to an empty trigger group,
# #13559); `filter_match = "any"` -> `logic_type = "any-short"`, which is
# what LIVE carries — see below; `IS_IN` -> `match = "in"` with the SAME comma-joined string;
# `IssueOwners`/`NoOne` -> `issue_owners`/`NoOne` (proven together at `byok_cap_exceeded`).
#
# TEMPORARY ADOPTION MECHANISM — retire once applied, exactly as Phase 2's 54 blocks were
# retired in #7826. `removed{}` forgets the OLD address without destroying the live object;
# `import{}` re-adopts that same live object at the NEW address. A bare rename would make
# Terraform DESTROY and RECREATE a live alert, changing its id and discarding its history.
# The id below is the live rule read from the Sentry API on 2026-09-09.
#
# WHILE THESE BLOCKS REMAIN this root cannot be rebuilt from an empty state — `import{}` pins a
# live instance id that does not exist in a fresh org, so a DR rebuild would fail rather than
# create. That is the same constraint the Phase 2 header records, and the same reason to retire
# them promptly.
#
# THE ID IS A WORKFLOW ID, NOT A RULE ID. These are DISJOINT identifier spaces and both endpoints
# answer for the same alert, so the wrong one is not an error — it is a plausible number that
# adopts a different object. `GET /rules/` reports 775998 for this rule; `GET /workflows/` reports
# 804298, and 804298 is what `sentry_alert` imports. Every Phase 2 import id is a workflow id
# (spot-checked 715628 and 566683 against the capture). Verified here by reading the live
# workflow, whose body also confirmed every field below rather than only its id.
removed {
  from = sentry_issue_alert.git_data_boot_warning
  lifecycle {
    destroy = false
  }
}

import {
  to = sentry_alert.git_data_boot_warning
  id = "${var.sentry_org}/804298"
}

resource "sentry_alert" "git_data_boot_warning" {
  organization = var.sentry_org
  name         = "git-data-boot-warning"
  enabled      = true
  # Unused frequency value (taken from the free ranges 6-9, 28-29, 31-59, 64+) so this rule's
  # dedupe window cannot be confused with a sibling's when reading the Sentry UI.
  frequency_minutes = 31
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      # `any-short`, NOT `any`. Sentry's own representation has no `any`: the live capture
      # carries only `all` (41) and `any-short` (19), and all four rules whose deprecated
      # `filter_match` was `"any"` — including this rule's sibling `git_data_boot_fatal` —
      # migrated to `any-short`, because the Phase 2 generator emits `logicType` straight from
      # live. Read back from live workflow 804298, which carries `"logicType": "any-short"`.
      #
      # An earlier revision of this block wrote `"any"` and justified it as "in use twice". That
      # count was of PROSE MENTIONS in two comments, whose blocks both assign `any-short` — the
      # index-by-phrasing error, and it would have made the import plan an `["update"]` that
      # rewrites the live condition-group type instead of the intended no-op adoption.
      # Semantically both are OR, so this is drift rather than a severity change.
      logic_type = "any-short"
      conditions = [
        # `in`, not two `eq` filters: the values are a closed set that grows with the emitter's
        # warning vocabulary, and one list keeps the reconciliation suite's assertion single-sited.
        # `gc_report` is emitted by the git-data-gc.sh PAYLOAD (not the template): a weekly run
        # that did not complete or had per-repo failures. Before #8052 it was routed by nothing —
        # and on the pinned image every run emitted it (safe.directory inert on git 2.43).
        # (#8210) `gitdata_luks_reopen_arm_warn`: the boot-time LUKS reopen unit failed to arm at
        # birth — a hardening regression on a host that does not self-reboot, not a dark host,
        # and the boot_complete boolean it also flips is what FAILS the birth/replace poll.
        { tagged_event = { key = "stage", match = "in", value = "betterstack_ingest,gitdata_nftables_metadata_warn,sshd_config_warn,gc_report,gitdata_luks_reopen_arm_warn" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "NoOne" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

removed {
  from = sentry_issue_alert.sandbox_startup_failure
  lifecycle {
    destroy = false
  }
}

import {
  to = sentry_alert.sandbox_startup_failure
  id = "${var.sentry_org}/669246" # WORKFLOW id (GET /workflows/), not the /rules/ id
}

# ── Sandbox-startup failure alert (#5875 / ADR-079) — APPLY-CREATED ──────────
# Pages when the agent-sandbox startup path fails for ≥K DISTINCT tenants in a
# rolling window. The 2026-07-01 P0 (#5873 — a seccomp EPERM on the SDK's split
# unshare() after bump #5849) produced ZERO server-side signal: the catch sites
# tagged only the SDK's missing-binary preflight substring, so the EPERM fell
# through to a bare untagged captureException. PR1 tags EVERY sandbox-startup
# failure (missing_binary + the #5873 seccomp/userns denial) with
# feature="agent-sandbox", op="sdk-startup" via reportSilentFallback
# (agent-runner.ts) / mirrorWithDebounce (cc-dispatcher.ts, per-user key). The
# emit is per-USER (no global-key debounce) so the affected-users condition below
# can distinguish a one-tenant blip from a fleet-wide outage (the #5873 class,
# where every tenant's Bash sandbox is down at once).
#
# Native affected-users threshold (event_unique_user_frequency_count): fire when ≥3
# distinct tenants hit a sandbox-startup failure within 1h. LIVE carries
# `{value = 2, interval = "1h"}`; since #8451 this block carries only the trigger TYPE
# (see the frozen-rules banner above). Distinct frequency=22 avoids Sentry POST-time
# exact-duplicate dedup (keyed on action-shape + frequency + match — see the auth
# rules' comment above).
#
# ═══ WHY value = 2 AND NOT 3 (#6429) ═══
#
# The live comparison `value` is a STRICT `current_value > value` — `event_unique_user_frequency`
# extends the same BaseEventFrequencyCondition as `event_frequency`, whose strict-`>`
# semantics zot_mirror_fallback_rate documents below
# (sentry/rules/conditions/event_frequency.py). So `value = 2` means ">2 distinct users",
# i.e. it fires at **≥3** — the stated intent above. It shipped as `3`, which fires at ≥4:
# a silent off-by-one against its own comment, and #6429's real defect. Do NOT "restore"
# the live value to 3 to match the "≥3" prose — the prose is the intent, `2` is how you
# spell it. The live value is pinned against the committed capture by
# scripts/sentry-alert-live-fidelity.sh; when #7985 converts this block to a native
# trigger, it must carry `value = 2`.
#
# NOT the zot rule's defect (#6429's filed premise, falsified). That rule is
# `event_frequency` — a count of EVENTS in one issue-group, which a high-cardinality
# message breaks by minting a fresh group per event. This one counts DISTINCT USERS, and
# its group is stack-keyed (reportSilentFallback routes an Error to captureException), so
# the group is stable and the threshold is reachable. The discriminator is CAPTURE SHAPE,
# not the condition name: message-event → grouped on the message; exception-event →
# grouped on the stack. Guarded by sentry-zot-mirror-fallback-alert-op-contract.test.ts.
#
# Sentry also short-circuits the first event of a NEW group when value > 1 ("Assumes that
# the first event in a group will always be below the threshold"). Harmless here: a
# brand-new group has exactly one distinct user, already below 3.
#
# The corrected frequency-rule sweep (#6429's generalizable ask): this file has TWO
# `event_frequency` rules — zot_mirror_fallback_rate (value = 0, the #6285 fix) and
# web_terminal_boot_fatal (value = 1 then; value = 0 since #8036 1d, because its `pull` stage
# rides its OWN group, where a strict `>` 1 cannot page a single event) — plus THIS ONE
# `event_unique_user_frequency`. The issue's "three event_frequency rules" was wrong on both the
# count and every line it cited. (A census as of #6429; later rules are not recounted here.)
#
# EDITS TO THIS BLOCK ARE INERT until #7985 (ignore_changes = all). Terraform owns this rule's
# EXISTENCE only. Change its content in a #7985 conversion, never by editing these values.
# Values below are the live workflow 669246 as read 2026-09-21, equal to the committed capture
# phase34-live-workflows-capture-2026-09-09.json (pinned by the op-contract test).
resource "sentry_alert" "sandbox_startup_failure" {
  organization      = var.sentry_org
  name              = "sandbox-startup-failure"
  enabled           = true
  frequency_minutes = 22
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  # Live trigger: event_unique_user_frequency_count {value = 2, interval = "1h"} (STRICT `>`,
  # fires at >=3 distinct tenants, #6429). v0.15.7 cannot model it, so it is carried by TYPE only.
  trigger_conditions        = []
  legacy_trigger_conditions = ["event_unique_user_frequency_count"]

  # N=1 accepted risk (mirrors the sibling rules in this file): issue_owners has no
  # ownership rule on this project → falls through to ActiveMembers, paging the
  # active founder + ops@soleur.ai. The event carries only a userIdHash (Recital
  # 26 pseudonymized at the emit boundary) + bwrap/kernel stderr — no plaintext
  # tenant PII — so the fallthrough does not over-disclose. Revisit recipient
  # pinning (target_type="Member") before the first non-ops Sentry seat.
  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "agent-sandbox" } },
        { tagged_event = { key = "op", match = "eq", value = "sdk-startup" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  # ALL, not [environment]: any Create/Update re-sends every legacy trigger with
  # `comparison: true`, destroying the threshold. Remove only together with the
  # native-trigger conversion (#7985).
  lifecycle {
    ignore_changes = all
  }
}

# --------------------------------------------------------------------------
# The 27 adopted rules, generated from the live capture.
# --------------------------------------------------------------------------

# Rule — action-required SLA cron auto-closed an issue an operator had ENGAGED with
# (#6836). This is the FEARED case, and by construction it should NEVER fire: the worker's
# human-engagement veto (action-required-sla-policy.ts) blocks any close where a non-bot
# assignee or a recent non-bot touch exists. If this alert fires, the veto failed — a genuine
# operator ask may have been silently closed (single-user-incident brand-survival). We
# deliberately do NOT alert on out-of-allowlist expire: the fail-safe allowlist makes that
# unreachable, so such a rule could never fire (deepen-plan review finding #3 blind-spot).
# Filters (logic_type = "all"): op=action-required-sla AND sla_action=expire AND
# human_engaged=true. The `op`/`sla_action`/`human_engaged` tags are set by the worker's
# `emit()` via reportSilentFallback (sla-issue-process.ts).
resource "sentry_alert" "action_required_sla_veto_bypass" {
  organization      = var.sentry_org
  name              = "action-required-sla-veto-bypass"
  enabled           = true
  frequency_minutes = 5
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "op", match = "eq", value = "action-required-sla" } },
        { tagged_event = { key = "sla_action", match = "eq", value = "expire" } },
        { tagged_event = { key = "human_engaged", match = "eq", value = "true" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

resource "sentry_alert" "auth_callback_no_code_burst" {
  organization      = var.sentry_org
  name              = "auth-callback-no-code-burst"
  enabled           = true
  frequency_minutes = 62
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "15m", value = 3 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "auth" } },
        { tagged_event = { key = "op", match = "eq", value = "callback_no_code" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# The three auth burst rules (callback-no-code above, exchange-code and signout
# below) are Terraform-owned sentry_alert blocks with ignore_changes = [environment]
# only (#7650); live drift is caught by scripts/sentry-alert-live-fidelity.sh.
# auth_per_user_loop is Terraform-frozen (see its banner). Match by id, never by name.
# Names are operator-keyed (email filters, runbook `startswith("auth-")` reads): do not rename.
resource "sentry_alert" "auth_exchange_code_burst" {
  organization      = var.sentry_org
  name              = "auth-exchange-code-burst"
  enabled           = true
  frequency_minutes = 61
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "15m", value = 5 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "auth" } },
        { tagged_event = { key = "op", match = "eq", value = "exchangeCodeForSession" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

resource "sentry_alert" "auth_signout_burst" {
  organization      = var.sentry_org
  name              = "auth-signout-burst"
  enabled           = true
  frequency_minutes = 60
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "15m", value = 5 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "auth" } },
        { tagged_event = { key = "op", match = "eq", value = "signOut" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# Rule 1 — GDPR Art. 33 breach (cross-tenant BYOK key leak). Highest urgency:
# tight frequency + notify ActiveMembers fallthrough. Filters require BOTH
# feature=byok-delegations AND art_33_breach=true (logic_type = "all").
resource "sentry_alert" "byok_art_33_breach" {
  organization      = var.sentry_org
  name              = "byok-art-33-breach"
  enabled           = true
  frequency_minutes = 5
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "byok-delegations" } },
        { tagged_event = { key = "art_33_breach", match = "eq", value = "true" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# Rule 1b — GDPR Art. 17 erasure did not complete (#8094). The Art. 30 register records
# this gap at TOM (g)(3): the cascade emits feature=account-delete
# op=git-data-bare-repo-erasure, "no Sentry issue-alert rule matches that `op`, so the
# event lands in the issue stream un-routed (#8094 carries the rule)". This is that rule.
#
# It is load-bearing for a USER-FACING PROMISE, which is why it ships with the code rather
# than after it. On a non-completing erasure the deleted user is told, on the login page,
# that the outstanding erasure "will be completed". Without a route to a human that
# sentence is false — the event would sit in the un-routed issue stream and the subject's
# bare repo would persist with nobody assigned to sweep it.
#
# Keys on the `erasure_outcome` TAG, not on `extra`: Sentry does not index `extra`, so a
# rule cannot filter on a value that lives only there. The four routed values are
# refused | unauthorized | unconfigured | unreachable; `erased` and `skipped` never emit.
#
# Frequency matches the Art. 33 rule rather than the cap rules: these are per-deletion
# events, so volume is naturally low, and each one is a subject whose erasure is owed.
# `unauthorized` in particular is fleet-wide when it fires — the REMOVE key is baked into
# cloud-init authorized_keys, so a Doppler rotation without a host replace fails EVERY
# deletion until the host is replaced.
#
# (2026-09-28, #8572) Two corrections to the paragraphs above, and one change:
#   - "Keys on the `erasure_outcome` TAG" is wrong: the filters below are `feature` and
#     `op` only, which is why EVERY outcome routes. `erasure_outcome` names the outcome; the
#     message, which leads with the status, is what splits the Sentry issues. The tag is
#     not a filter.
#   - "The four routed values" is now refused | unauthorized | unconfigured | unreachable |
#     host_key_mismatch | threw, and `unconfigured` also carries an `erasure_reason` tag
#     (remove_key_absent | pin_absent | pin_invalid | ssh_client_absent).
#   - The rule now also re-pages per event: `event_frequency_count {1h, 0}` fires on every
#     event, not only on first-seen / reappeared / regression, so an issue left open no
#     longer swallows the next refusal. The throttle is `frequency_minutes = 5` per issue:
#     at most one email per issue per 5 minutes, and refusals inside that window share one
#     email. Each event is one refused deletion, so the volume is the refusal count; 288 a
#     day per issue is only the ceiling (CLO ruling, #8572). Triggers fire only on an
#     UNRESOLVED issue: an archived or ignored Art. 17 issue silences every later refusal
#     that groups into it, so these issues are resolved after the sweep, never archived.
#
# (2026-12-04, #13559) DO NOT COPY THE TRIGGER SET BELOW. Since getsentry/sentry PR #129225 (2026-11-19) every
# workflow create AND update rejects a trigger outside Sentry's WORKFLOW_TRIGGER group with HTTP 400, and
# `event_frequency_count` is an ACTION_FILTER condition. This rule survives only because Terraform never re-PUTs
# it; any attribute edit is refused by tripwire Guard 5 until the rule is migrated (#13563). Recipes:
# README.md "Trigger conditions Sentry accepts (#13559)".
# The erasure report is deliberately NOT tagged `pin_fault`: that tag would also match
# git-data-host-key-pin-fault below and send two emails for one refusal.
resource "sentry_alert" "art17_erasure_incomplete" {
  organization      = var.sentry_org
  name              = "art17-erasure-incomplete"
  enabled           = true
  frequency_minutes = 5
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "account-delete" } },
        { tagged_event = { key = "op", match = "eq", value = "git-data-bare-repo-erasure" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# (#8211) Sibling of art17_erasure_incomplete, for the LOCAL working-tree leg of the Art. 17
# erasure. `deleteWorkspace` reaps WORKSPACES_ROOT/<id> and WORKTREE_ROOT/<id>; a root it cannot
# remove (or a tree only MOVED ASIDE to `<id>.orphaned-<ts>`) is mirrored as op=workspace-tree-
# erasure by account-delete (feature=account-delete) AND repo/disconnect (feature=repo-disconnect)
# while the caller still succeeds, and by a session start that could not delete a leftover copy
# (feature=stale-copy-after-disconnect, #14806; that session can be refused), so the filter is the OP ALONE. Triggers/actions copy the rule
# above (re-pages per event). Distinct `frequency_minutes = 38` avoids Sentry POST-time
# exact-duplicate dedup (taken: 5,10-37,60-63,120,240,1440-1442; keyed on action shape +
# frequency, NOT conditions). Contract: test/sentry-git-data-pin-fault-alert-op-contract.test.ts.
resource "sentry_alert" "art17_workspace_tree_erasure_incomplete" {
  organization      = var.sentry_org
  name              = "art17-workspace-tree-erasure-incomplete"
  enabled           = true
  frequency_minutes = 38
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "op", match = "eq", value = "workspace-tree-erasure" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# (#13366, CTO B-9) A DSAR export (Art. 15/20) that could not read the subject's workspace files. Since the git-data
# flip the working copy lives only on the host that last ran a session, so the export reads the git-data store; when
# that read fails (transient after 3 attempts, or non-transient: unauthorized, host key mismatch, missing key or pin,
# no repository) the job ends `failed` with failure_reason `workspace_source_unavailable` and NO archive, and
# server/dsar-workspace-source.ts emits ONE reportSilentFallback with op=dsar-workspace-source-unavailable and a `host`
# tag. A misconfigured host is an operator fix (moving the job to another host would hide it), so every repeat must
# re-page: the trigger group is EMPTY on purpose (#13559), and an empty group fires on every event the `op` filter
# matches. Not the art17 set: Sentry refuses `event_frequency_count` as a trigger on create and update (README.md "Trigger
# conditions Sentry accepts (#13559)"). This relies on Sentry treating an empty group as always-triggered (workflow
# engine code and tests, not public docs); switch to a native `every_event` trigger once a provider release models it
# (#13563). Resolve the Sentry issue after the fix, never archive it (an archived issue fires nothing); runbook
# dsar-export-failed-job.md. The filter is the OP ALONE (the art17_workspace_tree_erasure_incomplete shape).
# Distinct `frequency_minutes = 48` avoids Sentry POST-time exact-duplicate dedup (taken: 5,10-47,60-63,120,240,360,
# 720,1440,1442; keyed on action shape + frequency, not conditions). Events carry the host key, a failure class, an
# attempt count, a temp-dir uuid and a workspace hash prefix: no path, no content. Contract: test/sentry-dsar-workspace-source-alert-op-contract.test.ts.
resource "sentry_alert" "dsar_workspace_source_unavailable" {
  organization      = var.sentry_org
  name              = "dsar-workspace-source-unavailable"
  enabled           = true
  frequency_minutes = 48
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "op", match = "eq", value = "dsar-workspace-source-unavailable" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# Rule 2 — BYOK delegation cap exceeded (hourly | daily). Lower urgency:
# wider frequency + quieter `NoOne` fallthrough. Filters require
# feature=byok-delegations AND op ∈ {hourly-cap-exceeded, daily-cap-exceeded}
# via a single `in` match (comma-separated; `in` confirmed in beta2 schema).
#
# #7829 IS NOT SETTLED BY THIS FILE. Read the whole note before changing the
# line below, in either direction. The ledger half of #7829 was fixed elsewhere
# (migration 137); the routing half below was never part of that fix and is
# still undecided.
#
# WHAT WAS MEASURED (2026-09-06). The project has NO Sentry ownership rule:
# GET /api/0/projects/<org>/web-platform/ownership/ returns HTTP 200 with
# `"raw":null` and `"schema":null`, against a passing control probe on
# .../projects/<org>/web-platform/ (also 200), so the null is a real absence and
# not a wrong-project or auth artifact. `issue_owners` therefore resolves to
# nobody, and `fallthrough_type` alone decides delivery. Re-measure before
# relying on this: adding an ownership rule makes `issue_owners` resolve, at
# which point `NoOne` stops being what decides delivery.
#
# WHAT THAT DOES AND DOES NOT ANSWER. It establishes that the `NoOne` above was
# TYPED ON PURPOSE — see the Rule 1 / Rule 2 severity split in the comment
# directly above this one, which is the authority for that and is not restated
# here. It does NOT establish that a cap breach reaching nobody is acceptable,
# which is what #7829 actually asked.
#
# THE PART THAT WAS NOT A ROUTING QUESTION — FIXED 2026-09-07 BY MIGRATION 137
# (#7829). This paragraph previously asserted that "on a cap breach no audit row
# is written" and that "the window numerator does not advance either". BOTH ARE
# NOW FALSE, and the text is corrected rather than deleted so the next reader can
# see what changed and why the routing line below did not change with it.
#
# What was true under migration 084: `check_and_record_byok_delegation_use`
# signalled every refusal with an unhandled plpgsql `RAISE EXCEPTION`. That aborts
# the function's own transaction and discards the `INSERT INTO
# public.audit_byok_use` made in it — so no refusal branch persisted a row, not
# even `consent_withdrawn` and `expired`, which insert before raising and
# therefore looked correct. The defect was five branches, not two. Meanwhile the
# provider had already been charged (`persistTurnCost` runs after
# `messages.create`), and `v_hourly_spent` is a SUM over exactly the rows that
# were not written, so the window numerator never advanced.
#
# What is true under migration 137: refusal is a RETURNED value, not an
# exception. All five refusal branches persist their `audit_byok_use` row inside
# the same `FOR UPDATE` lock and then return the reason. THE LEDGER ROW IS
# WRITTEN, and BOTH CAP WINDOWS COUNT IT — the SUMs are deliberately unfiltered on
# `attribution_shift_reason`, because the money has already moved and excluding it
# would freeze the numerator and leak the cap. Cap rows are attributed to the
# grantee (`founder_id` = caller); see ADR-208.
#
# What migration 137 did NOT do, so that nothing here is read as more than it is:
# the delegation cap enforced nothing before it and enforces nothing after it.
# The RPC is a post-hoc recorder and the caller is fire-and-forget, so a refusal
# still does not stop the turn. 137 is an accounting fix. A preventative pre-call
# gate is filed separately.
#
# Unchanged by any of the above: `trigger_conditions` here is `first_seen_event`
# alone — no `reappeared_event`/`regression_event`, unlike Rule 1 — so the
# issue-stream entry is a single first-seen row for all time. This is a PULL
# surface, not a delivery.
#
# THE ROUTING QUESTION REMAINS OPEN AND IS A SEPARATE DECISION. Do not treat
# #7829's closure as authority to flip it: 137 fixed the ledger, and the ledger
# was never what `fallthrough_type` controls. The question this rule still cannot
# answer is the one #7829 actually asked — whether a cap breach reaching nobody is
# acceptable. DO NOT FLIP `fallthrough_type` HERE, and do not touch this rule, on
# the strength of the migration or of the routing evidence above; that change
# needs its own decision, on its own evidence, and is filed on its own terms.
resource "sentry_alert" "byok_cap_exceeded" {
  organization      = var.sentry_org
  name              = "byok-cap-exceeded"
  enabled           = true
  frequency_minutes = 15
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "byok-delegations" } },
        { tagged_event = { key = "op", match = "in", value = "hourly-cap-exceeded,daily-cap-exceeded" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "NoOne" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── Chat write-absence liveness alert (#4849) — APPLY-CREATED, NOT import-only ─
# Pages on any interactive-message INSERT failure in `dispatchSoleurGo`. All
# three insert-blocking ops throw AND carry `feature=cc-dispatcher`
# (cc-dispatcher.ts:1457 tenant-mint, :1477 workspaceRead, :1502 the INSERT) —
# scoping to only the INSERT slug would leave the two sibling failure paths
# (identical user-visible outage: "message didn't save") unpaged, the
# single-user-incident window this alert exists to close. The signal already
# exists (reportSilentFallback → captureException); no app change needed. The
# 3-week chat-RLS outage (#4831/#4848) hit the :1502 INSERT — this catches that
# class and its two siblings. Cross-artifact op/feature contract pinned by
# test/sentry-chat-alert-op-contract.test.ts.
#
# `action_match="any"`: first_seen/reappeared/regression are mutually-exclusive
# event-lifecycle states (a captured event is exactly one) — "all" is never
# satisfiable. reappeared+regression re-page a recurrence after the founder
# resolves the Sentry issue. This path uses plain `reportSilentFallback` (no
# `mirrorP0Deduped` TTL), so every failed save emits — re-paging relies on
# Sentry's own issue-fingerprint folding, which the 3 lifecycle conditions
# handle. Distinct `frequency_minutes=10` avoids Sentry POST-time exact-duplicate dedup
# (taken: 5,15,30,60,61,62). `IS_IN` proven in beta2 at byok_cap_exceeded above.
resource "sentry_alert" "chat_message_save_failure" {
  organization      = var.sentry_org
  name              = "chat-message-save-failure"
  enabled           = true
  frequency_minutes = 10
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "cc-dispatcher" } },
        { tagged_event = { key = "op", match = "in", value = "tenant-mint.persistUserMessage,persistUserMessage.workspaceRead,persist-user-message" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# container-restart-monitor.sh (#5417): the host systemd-timer detector posts a
# Sentry error EVENT tagged feature=container-restart-monitor when the
# soleur-web-platform container's restart rate breaches RESTART_THRESHOLD
# (op=restart_storm) or a freshly-deployed container is already crash-looping
# (op=fresh_crash_loop). This rule is the no-SSH NOTIFICATION layer
# (hr-no-dashboard-eyeball-pull-data-yourself) for the restart-churn root cause:
# the monitor reads docker inspect RestartCount + the cgroup memory.events
# oom_kill counter directly on the host (authoritative — catches the cgroup-v2
# child-cgroup OOM that .State.OOMKilled and the "Server startup" event-frequency
# both miss), so paging on its event is the host-authoritative restart-rate
# signal. The monitor does the rate thresholding host-side, so a first-seen page
# is correct (no event_frequency condition needed here). NB: beta2's conditions_v2
# DOES expose event_frequency — schema-verified in #6278 (first used by
# zot_mirror_fallback_rate at the bottom of this file); the earlier "no verified
# support" claim (and ADR-062:120) was stale ("no in-repo precedent" was the only
# true part, and it no longer holds).
#
# op-SCOPED filter (op `in`, NOT feature-only): the monitor also emits
# op=recovered (a "storm cleared" event) under the SAME feature tag; scoping to
# {restart_storm, fresh_crash_loop} keeps the recovery note from paging as an
# incident. Mirrors chat_message_save_failure / kb_db_error op-scoping. A new
# alertable monitor op MUST be added to BOTH this `in` value AND the op-contract
# test (test/sentry-container-restart-alert-op-contract.test.ts).
#
# `action_match="any"` + first_seen/reappeared/regression: lifecycle states are
# mutually exclusive (a captured event is exactly one) so "all" is never
# satisfiable; reappeared+regression re-page a recurrence after the founder
# resolves the Sentry issue. Distinct `frequency_minutes=17` avoids Sentry POST-time
# exact-duplicate dedup (taken: 5,10,11,12,13,14,15,16,30,60,61,62; keyed on
# action_match+logic_type+frequency+actions-shape, NOT conditions). Events
# carry only container id / counts / exit code — no user content.
resource "sentry_alert" "container_restart_burst" {
  organization      = var.sentry_org
  name              = "container-restart-burst"
  enabled           = true
  frequency_minutes = 17
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "container-restart-monitor" } },
        { tagged_event = { key = "op", match = "in", value = "restart_storm,fresh_crash_loop" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# #5046 PR-2 (AC-P2.10) — container egress firewall fail-loud alert. The
# nftables default-drop logs to the kernel journal; cron-egress-resolve.sh
# counts fresh `egress-blocked:` hits each 5-min tick and posts ONE error
# event tagged feature=cron-egress-firewall / op=egress_blocked. A block of
# a NEEDED host (allowlist gap / frozen set) must page — silent egress loss
# is the exact silent-green failure the umbrella issue exists to prevent.
# Modeled on kb_sync_silent_failure; unique frequency (30) so this alert's
# re-notification cadence is distinguishable in Sentry's alert list.
#
# #9275 (ADR-096 5.3b-iii): the `op` filter also routes the two GHCR-deny ops that
# cron-egress-resolve.sh emits from its ~5-minute in-container probe of ghcr.io and
# docker.pkg.github.com (the generator carves GitHub's Packages frontends out of the
# container allow list; the probe proves the carve holds):
#   ghcr_deny_lost         -> a bridge container completed a TCP handshake to a
#                             Packages frontend (the deny stopped holding). Static
#                             message, so every loss groups into ONE issue; name and
#                             remote_ip live in `extra`.
#   ghcr_deny_probe_blind  -> the probe could not decide for ~1 hour (DNS failure or
#                             hang, docker exec failing, container absent, or the tick
#                             budget gate skipping it), i.e. the control itself went
#                             dark. Re-emitted hourly while the blindness lasts.
# Both ride this rule rather than a new one: same feature=cron-egress-firewall family,
# same recipients, no new frequency_minutes (the rule emails ONCE per unresolved issue
# group, so "resolved in Sentry" does not mean the deny is back; see the runbook
# cron-egress-blocked.md#ghcr-carve-9275). `enforcement_missing` is deliberately NOT
# added: it is a different failure (the enforcement self-heal), tracked by #9392 (297
# events since 2026-06-11, about 2.7/day on average and about 15/day in the week to
# 2026-10-01), and widening an alert filter for an unexamined recurring event is a
# separate decision. (Routing it would not page daily: this rule emails once per
# unresolved issue group, and again on a reappearance after a resolve.)
#
# #9377: the `op` filter also routes `resolve_link_local`, which cron-egress-resolve.sh emits (same
# feature=cron-egress-firewall tag) when an allowlisted vendor name resolves into 169.254.0.0/16, the
# instance-metadata range. The address is dropped and never allowlisted, so the firewall is intact, but a
# name that answers with a metadata address is either a poisoned answer or a vendor misconfiguration and a
# person should read it. The message interpolates the resolving source, so each source is its own issue
# group (first_seen pages once per source on first sighting; the resolver sends once per source until it answers clean,
# writing its once-per-source marker only after a POST succeeded, so a failed or unconfigured attempt is retried on the next
# tick; delivery is best-effort, a curl rc 0 is not an HTTP 2xx).
# Same rule, recipients and frequency; no new rule. Decoded in the runbook cron-egress-blocked.md.
# Do NOT rename this resource or the live rule name
# (`cron-egress-blocked`): a rename is a destroy/create of a live paging rule.
# Op literals are pinned against the resolver by
# apps/web-platform/test/sentry-egress-ghcr-deny-alert-op-contract.test.ts.
resource "sentry_alert" "egress_blocked" {
  organization      = var.sentry_org
  name              = "cron-egress-blocked"
  enabled           = true
  frequency_minutes = 30
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "cron-egress-firewall" } },
        { tagged_event = { key = "op", match = "in", value = "egress_blocked,ghcr_deny_lost,ghcr_deny_probe_blind,resolve_link_local" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── Egress audit read path (#9545 PR2, ADR-288 amendment) — member view of the egress rollup ──
# apps/web-platform/server/egress-audit-read.ts mirrors faults on the destination page with
# feature=egress-audit-read and the reason in `op`, `err = null` and a STATIC message per reason, so
# each reason is its own Sentry issue group and this tag filter matches (an Error object would let the
# pino mirror capture it first and de-duplicate the tagged event away, #8629). Paged ops:
#   rpc_error              -> the summary RPC failed or returned a malformed body
#   rpc_timeout            -> the summary RPC outlived its bound
#   workspace_read_error   -> the destination PAGE's current-workspace pointer read threw or timed out
#                             (the view renders `unavailable`); page-only, the card has its own unpaged op
# Everything else the loader emits is a WARNING-level debounced mirror of a decorative read and is
# deliberately NOT routed here: this rule has no level filter, so routing them would email a person for
# a hidden "Last recorded request". They stay searchable as feature:egress-audit-read, unpaged:
# hint_timeout, hint_rpc_error, hint_workspace_read (the card), org_read, flag_eval, web_access_read.
# The in-body 42501 denial (a removed member or stale pointer) is never mirrored at all; an engine 42501
# ("permission denied for function", a lost grant) IS a fault and arrives as rpc_error with pg_code=42501.
# Do NOT rename this resource or the live rule name (`egress-audit-read-failure`): a rename is a
# destroy/create of a live paging rule. frequency_minutes=41 is distinct from every other rule (Sentry
# de-duplicates on action_match+logic_type+frequency+actions-shape, not on conditions). The feature
# and op literals are pinned against the loader by
# apps/web-platform/test/sentry-egress-audit-read-alert-op-contract.test.ts.
resource "sentry_alert" "egress_audit_read_failure" {
  organization      = var.sentry_org
  name              = "egress-audit-read-failure"
  enabled           = true
  frequency_minutes = 41
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "egress-audit-read" } },
        { tagged_event = { key = "op", match = "in", value = "rpc_error,rpc_timeout,workspace_read_error" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── Disk-IO WAL-concentration alert (#5736) — APPLY-CREATED, NOT import-only ────
# server/inngest/functions/cron-supabase-disk-io.ts: the 6-hourly disk-IO monitor
# now reads the per-statement WAL signal (migration 114: top_wal_statements +
# max_wal_pct from extensions.pg_stat_statements) and emits ONE Sentry capture
# tagged feature=cron-supabase-disk-io / op=wal-concentration when a single
# statement's share of total WAL exceeds WAL_CONCENTRATION_PCT_CEIL (40). This is
# the continuous backstop for the #5736 class — a webhook dedup INSERT that was
# 63% of prod WAL yet shipped through review + green CI because no lens checked
# write frequency × per-write WAL. This rule is the NOTIFICATION layer
# (hr-no-dashboard-eyeball-pull-data-yourself): without it the capture sits in
# Sentry un-paged. The signal already exists (reportSilentFallback →
# captureException); no app change beyond the emit.
#
# 2-tag AND filter (`logic_type="all"`, feature + op tagged_event) — mirrors
# github_webhook_founder_ambiguous's `eq`/`eq` shape. Scoped to
# `op=wal-concentration` (NOT feature-only): `feature=cron-supabase-disk-io` also
# carries the read-signal failure op (`op=read-signal`) which is paged via the
# cron's own heartbeat monitor (scheduled-supabase-disk-io); a feature-only
# filter here would double-page that. This rule fires ONLY on WAL concentration.
#
# `action_match="any"`: first_seen/reappeared/regression are mutually-exclusive
# event-lifecycle states (a captured event is exactly one) — "all" is never
# satisfiable. reappeared+regression re-page a recurrence after the founder
# resolves the Sentry issue (e.g. fixes the dominating statement, then a later
# regression re-introduces it). Distinct `frequency_minutes=21` avoids Sentry POST-time
# exact-duplicate dedup (taken: 5,10,11,12,13,14,15,16,17,18,19,20,30,60,61,62;
# keyed on action_match+logic_type+frequency+actions-shape, NOT conditions —
# must be unique). Cross-artifact op/feature contract pinned by
# test/sentry-disk-io-wal-concentration-alert-op-contract.test.ts.
resource "sentry_alert" "disk_io_wal_concentration" {
  organization      = var.sentry_org
  name              = "disk-io-wal-concentration"
  enabled           = true
  frequency_minutes = 21
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "cron-supabase-disk-io" } },
        { tagged_event = { key = "op", match = "eq", value = "wal-concentration" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# #6657 / ADR-125 — GitHub Pages cert-reissue failure pager.
# cron-gh-pages-cert-reissue is event-triggered (no Sentry cron monitor), so its
# only paging surface is the reportSilentFallback events it emits on a genuine
# remediation failure: poll_timeout / reissue_failed / proxy_restore_failed /
# precondition_blocked (CAA appeared, TXT missing, carve-out regressed) /
# reissue_incomplete_restore_ok (a retries-exhausted body throw whose restore
# still succeeded). Benign outcomes are deliberately NOT emitted to Sentry
# (logger only): issued, not_stuck, and config_missing (the DNS-edit token IaC
# not yet applied — see cron-gh-pages-cert-reissue.ts BENIGN_OUTCOMES). So every
# event carrying feature=cron-gh-pages-cert-reissue is by construction a failed
# remediation — page the founder. The highest-severity arm (proxy_restore_failed:
# origin IPs exposed AND/OR custom domain unset) is included by the feature filter.
resource "sentry_alert" "gh_pages_cert_reissue_failed" {
  organization      = var.sentry_org
  name              = "gh-pages-cert-reissue-failed"
  enabled           = true
  frequency_minutes = 63
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "cron-gh-pages-cert-reissue" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# #6982 — the git-data host's boot-stage fatal channel.
#
# WITHOUT THIS RULE EVERY EMIT #6982 ADDS IS WRITE-ONLY. That is not hypothetical: this file's
# own web_terminal_boot_fatal comment records exactly that state for the web host's runcmd
# stages before #6090. git-data is worse placed than the web host — deny-all public ingress, no
# human SSH path (git-shell + three command=/no-pty forced commands), no console, and no log
# shipper — so an unrouted Sentry event is the ONLY trace of a failed boot, read by nobody.
#
# EMPTY trigger group (#13559; migrated in #13890, which edited this block's stage rows; the
# git_data_unavailable shape). It always fires, so a matching event pages unless the same (rule,
# issue group) paged within `frequency_minutes`; the first event of a group pages at once.
# git-data-emit sends the caller's message with no fingerprint, so issue groups follow the
# message, not the stage: most stages send `git-data $STAGE FAILED`, and some emit several
# distinct messages. The rule has no label filter, so rehearsal hosts share these groups with prd:
# a rehearsal fatal can absorb a prd page of the same message within `frequency_minutes`. The old
# `event_frequency_count {1h, value = 0}` trigger (count > 0, true on every event) paged the same
# way, and Sentry now refuses that trigger on any write (HTTP 400, Guard 5). The first-event
# property is load-bearing: a new message, or a new failure class, lands in a group of its own,
# and a threshold trigger (`value = 1`, a STRICT `>`) would NOT page its first event — the failure class the
# ci_deploy_ghcr_fallback comment above warns about. When this rule was written,
# web_terminal_boot_fatal (below) used `value = 1` on the argument that its shared
# `soleur-boot-emit` group is always already hot. That argument did not cover its `pull` stage,
# which rides its own group, and the one seed fatal in 30 days could not page (#8036 1d); it has
# used `value = 0` since, following THIS rule's precedent. Do not put a threshold on a rule
# whose first event can land in a group of its own.
#
# `logic_type = "any"`: these stages are alternatives, not conjuncts — one boot dies at one
# stage. The set is the STAGE progression git-data's runcmd arms, plus the two child-shell
# stages that only exist because the emitter is a /usr/local/bin binary (a parent shell function
# cannot cross `doppler run`'s exec boundary — ADR-147's #6982 addendum).
#
# `bootcmd_start` is deliberately ABSENT: it is an `info` beacon, not a fatal, and its ABSENCE
# (with no runcmd_early following) is what brackets a pre-runcmd death. Alerting on its presence
# would page on every healthy boot.
#
# (#8210) `luks_reopen_ok` is deliberately ABSENT for the same reason, and the reason is
# load-bearing: this rule has NO `level` condition — its filters are `stage` rows under an
# empty trigger group that always fires — so an `info` row on a routed stage would page the host's
# only fatal channel on every healthy reboot. The reopen's SUCCESS row therefore lives on its
# own unrouted stage, and its FAILURE row (`luks_reopen`, emitted once by the OnFailure
# reporter with action=<phase>) plus the runcmd arm item's fatal (`gitdata_luks_reopen_arm`)
# are the two values that join the set below.
#
# PII: the payload is six booleans, a df percentage, an rc, and a `detail` that passes the
# emitter's internal redactor on EVERY path — a bare-UUID rule and a repo-path rule run BEFORE
# the 180-byte cap, because on this host the repo identifier IS the user identifier
# (<workspace_id>.git, workspace_id === user_id). No repo path and no raw UUID can reach here.
resource "sentry_alert" "git_data_boot_fatal" {
  organization      = var.sentry_org
  name              = "git-data-boot-fatal"
  enabled           = true
  frequency_minutes = 24
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "any-short"
      conditions = [
        { tagged_event = { key = "stage", match = "eq", value = "gitdata_runcmd_early" } },
        { tagged_event = { key = "stage", match = "eq", value = "sshd_config" } },
        { tagged_event = { key = "stage", match = "eq", value = "volume_mount" } },
        { tagged_event = { key = "stage", match = "eq", value = "gitdata_doppler_dl" } },
        { tagged_event = { key = "stage", match = "eq", value = "doppler_run" } },
        { tagged_event = { key = "stage", match = "eq", value = "luks_open" } },
        { tagged_event = { key = "stage", match = "eq", value = "bootstrap" } },
        { tagged_event = { key = "stage", match = "eq", value = "gc" } },
        { tagged_event = { key = "stage", match = "eq", value = "gc_timer" } },
        { tagged_event = { key = "stage", match = "eq", value = "gitdata_nftables_metadata" } },
        { tagged_event = { key = "stage", match = "eq", value = "gitdata_luks_reopen_arm" } },
        { tagged_event = { key = "stage", match = "eq", value = "luks_reopen" } },
        # (#13890, keyward B-2) The two birth fetches: the sha256-pinned keyward-host binary
        # (keyward_host_dl) and the three liveness release assets (liveness_fetch, CTO T1). Both are
        # non-blocking (the boot continues on the Doppler path, and without the liveness timer), so
        # this page is the only signal that the host booted without them. The keyward reopen and
        # enroll stages are deliberately NOT here: they route to git-data-keyward below (T10).
        { tagged_event = { key = "stage", match = "eq", value = "keyward_host_dl" } },
        { tagged_event = { key = "stage", match = "eq", value = "liveness_fetch" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── GitHub-webhook founder-ambiguous alert (#5437) — APPLY-CREATED ────────────
# ADR-044 R8 asserts the founder-ambiguous standing-state MUST PAGE. The
# non-push webhook resolver (server/resolve-founder-for-installation.ts) now
# reads the NON-UNIQUE `workspaces.github_installation_id` (the mig-052 UNIQUE
# was dropped), so >1 solo workspaces sharing one installation is genuinely
# reachable. The route (app/api/webhooks/github/route.ts, `op=founder-ambiguous`
# branch) FAILS CLOSED: it drops the event with a 404 (GitHub does not retry
# 4xx) and never picks a founder — strictly safer than misattributing an
# action/installation-token to the WRONG founder (the brand-survival hazard).
# But the drop is a STANDING state: every subsequent webhook for that install
# also drops until the duplicate solo row is removed, and the HTTP monitor
# treats 404 as expected. This rule is the missing NOTIFICATION layer
# (hr-no-dashboard-eyeball-pull-data-yourself) — the `Sentry.captureException`
# already fires with `feature=github-webhook` + `op=founder-ambiguous` tags; no
# app change needed.
#
# 2-tag AND filter (`logic_type="all"`, feature + op tagged_event) — mirrors
# chat_message_save_failure's shape. Scoped to `op=founder-ambiguous` (NOT
# feature-only): the `github-webhook` feature tag also carries the routine
# no-founder 404 (`op` absent), the inngest-send-push failure
# (`op=inngest-send-push`), and the db-error mirror (`op=founder-resolve`,
# already paged by the workspace-resolver family). A feature-only filter would
# over-page on the expected no-founder 404. This rule fires ONLY on the
# standing-state ambiguity.
#
# `action_match="any"`: first_seen/reappeared/regression are mutually-exclusive
# event-lifecycle states (a captured event is exactly one) — "all" is never
# satisfiable. reappeared+regression re-page a recurrence after the founder
# resolves the Sentry issue (e.g. removes the duplicate solo row, then a later
# install drift re-introduces it). Distinct `frequency_minutes=19` avoids Sentry
# POST-time exact-duplicate dedup (taken: 5,10,11,12,13,14,15,16,17,18,30,60,61,
# 62; keyed on action-shape + frequency + match — must be unique).
resource "sentry_alert" "github_webhook_founder_ambiguous" {
  organization      = var.sentry_org
  name              = "github-webhook-founder-ambiguous"
  enabled           = true
  frequency_minutes = 19
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "github-webhook" } },
        { tagged_event = { key = "op", match = "eq", value = "founder-ambiguous" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── Missed action_required inbox dispatch (feat-severity-ranked-inbox #6007) ──
# APPLY-CREATED (not import-only). A missed action_required inbox notification —
# the insert failing, or the push/email dispatch failing — is the exact "a
# decision that needs the founder, with no notice" failure this feature exists
# to prevent (ADR-085). notifyInboxItem + notifyOfflineUser→mirrorNotifyFailure
# emit feature=inbox / op=notify-inbox-action-required for the action_required
# class specifically (info/attention misses do not page). Op-pinned (`eq`, not
# feature-only) because the `inbox` feature also carries non-paging list/read
# errors (op=list, op=set-state) that must NOT fire this rule.
resource "sentry_alert" "inbox_action_required_notify_failure" {
  organization      = var.sentry_org
  name              = "inbox-action-required-notify-failure"
  enabled           = true
  frequency_minutes = 15
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "inbox" } },
        { tagged_event = { key = "op", match = "eq", value = "notify-inbox-action-required" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── KB db-error alert (#4929) — APPLY-CREATED, NOT import ──────────────────
# Pages on the first occurrence of any KB share db-error event — the "breaks
# every insert" class: the 23502 NOT-NULL constraint that caused PIR #4913 (the
# missing `workspace_id` on NOT-NULL inserts dead-ended every "Generate link"
# create), and the 42501 RLS class that caused the 3-week chat-save outage
# (#4831). The signal already exists: `createShare`'s db-error path
# (kb-share.ts:340) calls `reportSilentFallback(feature:"kb-share", op:"create")`
# — `create` is the 23502 insert path — and the sibling list/revoke/preview ops
# emit the same `feature:"kb-share"` family. This rule is the missing
# NOTIFICATION layer (hr-no-dashboard-eyeball-pull-data-yourself): without it a
# constraint that breaks every insert sits latent for weeks (PIR #4913 sat ~19
# days) instead of paging on first occurrence. No app change needed.
#
# op-SCOPED filter (op `in`, NOT feature-only): mirrors
# kb_sync_silent_failure / chat_message_save_failure. The `kb-share`
# feature tag spans MORE than these 5 ops — sibling files emit feature="kb-share"
# for non-db ops too (cf-cache-purge.ts `revoke-purge`; kb-preview-metadata.ts
# `preview-pdf-*`/`preview-image-*`; agent-runner.ts `baseUrl`). This rule is
# DELIBERATELY scoped to the db-error subset that originates in kb-share.ts
# (create/list/revoke/preview/preview-invariant — query/insert/update failures;
# `create` is the 23502 path) so a CDN-purge or PDF-parse failure does not page
# the founder. A new db-error op added to kb-share.ts MUST be added to BOTH this
# `in` value AND the op-contract test (the test's reverse-guard fails closed on
# any unlisted kb-share.ts op).
#
# `action_match="any"`: first_seen/reappeared/regression are mutually-exclusive
# event-lifecycle states (a captured event is exactly one) — "all" is never
# satisfiable. reappeared+regression re-page a recurrence after the founder
# resolves the Sentry issue. Distinct `frequency_minutes=13` avoids Sentry POST-time
# exact-duplicate dedup (taken: 5,10,11,12,15,30,60,61,62; keyed on action-shape
# + frequency + match, NOT conditions — not evaluated by lifecycle-condition
# rules but must be unique). `IS_IN` proven in beta2 at byok_cap_exceeded above.
# Cross-artifact op/feature contract pinned by
# test/sentry-kb-db-error-alert-op-contract.test.ts.
resource "sentry_alert" "kb_db_error" {
  organization      = var.sentry_org
  name              = "kb-db-error"
  enabled           = true
  frequency_minutes = 13
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "kb-share" } },
        { tagged_event = { key = "op", match = "in", value = "create,list,revoke,preview,preview-invariant" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── KB-sync protected-branch fallback failure (#5426) — APPLY-CREATED ───────
# server/session-sync.ts `syncPush`: when the user's default branch is
# protected (a GH006 line, or a `remote:` require-PR line such as a GH013
# ruleset's), the server-built KB commit can't be pushed onto it, so
# `runSideFallback` (server/kb-sync-publish.ts, #12600) builds the side commit on
# `soleur/kb-sync` in the isolated GIT_DIR (no workspace checkout, commit or
# reset), pushes it and opens/updates a PR. On any failure the workspace keeps
# its KB commit for the next turn, and `op=kb-sync.protected-fallback-failed` is
# emitted: tag `reason=fallback_failed` with a closed `fallback_reason` tag naming
# the step (e.g. side_push_rejected, side_hash_mismatch, pr_failed), or
# `reason=persistent_other` (e.g. `shallow update not allowed`). This rule is the
# NOTIFICATION layer (hr-no-dashboard-eyeball-pull-data-yourself): without it a
# user whose KB writes silently fail to deliver (the divergence-treadmill class
# #5426 fixes) goes unnoticed. The emit passes a null error (captureMessage with
# the feature/op tags; an Error would lose them to the pino-mirror capture,
# #8629), and the fallback_failed branch is debounced per workspace and reason.
#
# op-SCOPED filter (op `in`, NOT feature-only): `feature=session-sync` spans
# many routine ops (syncPull, syncPush, recordKbSyncHistory, appendKbSyncRow,
# auth-probe.*, AND the warn-level success entry op kb-sync.push-protected-
# fallback). A feature-only filter would over-page on every transient sync blip.
# Scoped to the single FAILURE op so only an undelivered-writes incident pages;
# the success entry op (kb-sync.push-protected-fallback) is warn-level and
# deliberately excluded. Mirrors kb_sync_silent_failure / chat_message_save_failure.
#
# `action_match="any"` + first_seen/reappeared/regression: lifecycle states are
# mutually exclusive (a captured event is exactly one) so "all" is never
# satisfiable; reappeared+regression re-page a recurrence after the founder
# resolves the Sentry issue. Distinct `frequency_minutes=18` avoids Sentry POST-time
# exact-duplicate dedup (taken: 5,10,11,12,13,14,15,16,17,30,60,61,62; 18 free
# 2026-06-16 — 17 taken by container_restart_burst #5417) — dedup keys on
# action_match+logic_type+frequency+actions-shape, NOT conditions. ``in``
# proven in beta2 at byok_cap_exceeded above. Cross-artifact op/feature contract
# pinned by test/sentry-kb-sync-protected-fallback-alert-op-contract.test.ts.
resource "sentry_alert" "kb_sync_protected_fallback_failed" {
  organization      = var.sentry_org
  name              = "kb-sync-protected-fallback-failed"
  enabled           = true
  frequency_minutes = 18
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "session-sync" } },
        { tagged_event = { key = "op", match = "in", value = "kb-sync.protected-fallback-failed" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── New files that the auto-commit leaves out (#15006, notice: #15115) ─────────
# `autoCommit` in server/session-sync.ts sends `op=kb-sync.other-repository-left-out` when new files in `knowledge-base/` are not
# saved because a folder there is another git repository. Until #15115 is built nobody tells the user, and the next deploy can
# delete the files. What to do: runbook unsaved-copies-at-a-redeploy.md, "The warning `kb-sync.other-repository-left-out`".
#
# EMPTY trigger group (#13559, the git_data_unavailable shape): every event that the filters match can page, also when older
# events of the same issue are open. All users share ONE issue, so one e-mail can stand for several of them; it repeats at most
# every 3 h (181 minutes: 180 is taken, and Sentry refuses a second rule of the same shape and frequency).
# Contract: test/sentry-kb-sync-other-repository-left-out-alert-op-contract.test.ts.
resource "sentry_alert" "kb_sync_other_repository_left_out" {
  organization      = var.sentry_org
  name              = "kb-sync-other-repository-left-out"
  enabled           = true
  frequency_minutes = 181
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "session-sync" } },
        { tagged_event = { key = "op", match = "in", value = "kb-sync.other-repository-left-out" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── KB sync silent-failure alert (#4918, re-pointed #5005) — APPLY-CREATED ─────
# Pages on the first occurrence of an unexpected (uncaught) failure on the
# manual KB-sync path. PIR #4913 (generate-link-tenant-mint-regression-
# postmortem.md) found the durability gap that motivated this rule: a silent
# failure on a KB route emitted a `reportSilentFallback` Sentry signal on every
# dead-end, yet no alert routed it to attention, so it sat latent ~19 days until
# the founder hit the dead button while dogfooding. This rule is the missing
# NOTIFICATION layer (hr-no-dashboard-eyeball-pull-data-yourself) — the signal
# already exists (captureException with feature/op tags); no app change needed.
#
# #5005 re-point: kb/sync converged off the per-user tenant client onto the
# ADR-044 service-role resolvers (resolveActiveWorkspaceKbRoot +
# resolveActiveWorkspaceRepoMeta), removing the LAST `kb-sync.tenant-mint` emit
# site (the prior surviving slug after #4953/#4956 migrated the other KB
# routes). The tenant-mint failure CLASS no longer exists on any KB route, so
# pinning the alert to that slug would dark it. The route's surviving
# silent-failure surface is its top-level catch, which mirrors under
# `feature=kb-route-helpers`, `op=kb-sync.unexpected` (sync/route.ts) — the same
# "a kb/sync request 500'd and the user saw a dead Sync button" class the alert
# exists to catch. The `in` filter is re-pointed there. (The resolver's own
# query errors mirror separately under `feature=workspace-resolver`.)
#
# op-SCOPED filter (op `in`, NOT feature-only): `feature=kb-route-helpers`
# spans several ops beyond the unexpected-failure catch — workspace-sync-*,
# 3x self-heal-*, etc. A feature-only filter would over-page on those routine
# self-heal/workspace-sync events. So this mirrors chat_message_save_failure's
# op-scoped shape.
#
# `action_match="any"`: first_seen/reappeared/regression are mutually-exclusive
# event-lifecycle states (a captured event is exactly one) — "all" is never
# satisfiable. reappeared+regression re-page a recurrence after the founder
# resolves the Sentry issue — the issue-alert equivalent of the issue text's
# `failure_issue_threshold = 1` (which is a cron/uptime-monitor attribute, NOT
# valid on sentry_issue_alert). Distinct `frequency_minutes=12` avoids Sentry POST-time
# exact-duplicate dedup (taken: 5,10,11,15,30,60,61,62; keyed on action-shape +
# frequency + match, NOT conditions — not evaluated by lifecycle-condition rules
# but must be unique). `IS_IN` proven in beta2 at byok_cap_exceeded above.
# Cross-artifact op/feature contract pinned by
# test/sentry-kb-sync-silent-failure-alert-op-contract.test.ts.
resource "sentry_alert" "kb_sync_silent_failure" {
  organization      = var.sentry_org
  name              = "kb-sync-silent-failure"
  enabled           = true
  frequency_minutes = 12
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "kb-route-helpers" } },
        { tagged_event = { key = "op", match = "in", value = "kb-sync.unexpected" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# #6512 Fix 1 — seccomp reload local-cache reuse (registry == "local-cache"). ci-deploy.sh's
# pull_image_with_fallback grew a THIRD, last-resort tier: when BOTH the zot-primary and the
# GHCR-fallback legs fail to serve a same-version `web` reload (the item-4 seccomp redeploy of
# v<running_version>), it reuses the ALREADY-RUNNING container's cosign-verified image ID instead
# of dying image_pull_failed, and emits `registry_pull_event local-cache` at level=warning.
#
# This is a SEPARATE alert from zot_mirror_fallback_rate on purpose (do NOT fold local-cache into
# that rule). AMENDED 2026-09-23 (#8036 item 1c) — the original rationale here read:
# "`ghcr-fallback` means 'zot missed but GHCR served' and is the single no-SSH page gating the
# IRREVERSIBLE ADR-096 §5.5 GHCR-PAT retirement — a `local-cache` event means NEITHER registry
# served". Both halves are now void, and this block sat 500 lines from the
# zot_mirror_fallback_rate block that voids them, stating the opposite position in the same file:
#   * `ghcr-fallback` has NO emit site since 1c deleted the host-side GHCR read path, so it gates
#     nothing and its condition was removed from zot_mirror_fallback_rate in this same change.
#   * a `local-cache` event no longer means "neither of two registries served". It means the SOLE
#     registry did not serve — a single-point condition that is strictly WORSE than the
#     two-registry outage this paragraph described, and the correct reading when triaging a page.
# The rules stay decoupled for a different and still-good reason: local-cache is a SUCCESS-with-
# degradation (the deploy shipped by reusing verified local bits), while the zot rule watches
# gate/pull degradation that now ends in image_pull_failed. Folding them would merge a "shipped
# anyway" signal with a "nothing shipped" signal.
#
# value=0 pages on ANY local-cache reuse (mirrors zot_mirror_fallback_rate's #6285 value=0 posture):
# the reload succeeded THIS time by reusing the local image, but both registries failing to serve an
# already-built image is a standing supply-chain-path degradation that must not hide behind the
# working local cache (the silent-fallback-14-days class). GROUPING: registry_pull_event embeds the
# unique deploy tag in the MESSAGE ("image pulled from local-cache (web:vX.Y.Z)"), so Sentry mints a
# FRESH issue-group per deploy — no pre-existing mute can permanently silence it.
#
# Distinct frequency_minutes = 26 avoids Sentry POST-time exact-duplicate dedup (taken: 5,10-25,30,60-62).
# Events carry only registry/image/tag — no user content.
resource "sentry_alert" "local_cache_reload_rate" {
  organization      = var.sentry_org
  name              = "local-cache-reload-rate"
  enabled           = true
  frequency_minutes = 26
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "registry", match = "eq", value = "local-cache" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# server/email-triage/outbound.ts: agent-native cold-outbound email (#5325).
# Pages on ANY failure in `sendCompliantOutbound`. The four emit sites all call
# reportSilentFallback with `feature=outbound-email`:
#   - outbound.suppression_check — suppression-lookup DB error (fail-closed: the
#     send is BLOCKED, so a recurring failure silently halts all outbound).
#   - outbound.dedup_check       — dedup-lookup DB error (also fail-closed).
#   - outbound.send_error        — Resend API send failure (the email never went).
#   - outbound.record_error      — record_outbound_send failed AFTER a successful
#     send: the email WENT OUT but the WORM `outbound_sends` audit row is missing.
#     This is a GDPR Art. 30 accountability gap (an un-logged send), so it must
#     page even though the user-visible send "succeeded".
# Detection already exists (reportSilentFallback → captureException); this is the
# missing NOTIFICATION layer (hr-no-dashboard-eyeball-pull-data-yourself).
#
# feature-ONLY filter (no `op` `in`): `feature=outbound-email` is dedicated to
# outbound.ts and EVERY emit site is an operator-actionable failure (all four are
# reportSilentFallback — there is NO routine info/warn emit under this feature;
# pinned by test/sentry-outbound-email-alert-op-contract.test.ts, which fails
# closed if a non-error emit is ever added). Mirrors workspace_sync_health's
# feature-only rationale and future-proofs new failure ops. A NEW non-error emit
# under feature=outbound-email would over-page — the contract test guards that.
#
# `action_match="any"` + first_seen/reappeared/regression: lifecycle states are
# mutually exclusive (a captured event is exactly one) so "all" is never
# satisfiable; reappeared+regression re-page a recurrence after the founder
# resolves the Sentry issue. Distinct `frequency_minutes=16` avoids Sentry POST-time
# exact-duplicate dedup (taken: 5,10,11,12,13,14,15,30,60,61,62; 16 free
# 2026-06-15) — dedup keys on action_match+logic_type+frequency+actions-shape,
# NOT conditions.
resource "sentry_alert" "outbound_email_send_failure" {
  organization      = var.sentry_org
  name              = "outbound-email-send-failure"
  enabled           = true
  frequency_minutes = 16
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "outbound-email" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# server/repo-resolver-divergence.ts: emits `feature=repo-resolver-divergence`
# breadcrumbs via reportSilentFallback for the dual-resolver divergence class
# (ADR-044). The divergence file shipped the QUERYABLE signal but called the
# NOTIFICATION rule a fast-follow — this rule is that fast-follow. The
# dispatch-time op `connected-null-install-at-dispatch` (added this PR) is the
# member cold-dispatch into a genuinely-connected workspace whose credential
# read `resolve_workspace_installation_id` returned NULL — previously a SILENT
# repo-less agent spawn (the "no git repository" Concierge incident). Without
# this rule the events sit in Sentry un-notified
# (hr-no-dashboard-eyeball-pull-data-yourself).
#
# feature-ONLY filter (no `op` `in`): the `repo-resolver-divergence` feature tag
# is dedicated and EVERY op (non-member-claim-reset / self-heal-failed /
# connected-null-install-at-dispatch) is operator-actionable. Op-scoping would
# risk silently darking a future op (the failure mode test/sentry-repo-resolver
# -divergence-alert-op-contract.test.ts pins against). Feature-only future-proofs
# new ops.
#
# `action_match="any"` + first_seen/reappeared/regression lifecycle conditions:
# Sentry folds repeated fires of the same fingerprint into one issue and re-pages
# only on regression after the operator resolves it (anti-fatigue). Distinct
# `frequency_minutes=20` avoids Sentry POST-time exact-duplicate dedup (taken by
# siblings: 5,10,11,12,13,14,15,16,17,18,19,30,60,61,62); not evaluated by
# lifecycle-condition rules but must be unique.
resource "sentry_alert" "repo_resolver_divergence" {
  organization      = var.sentry_org
  name              = "repo-resolver-divergence"
  enabled           = true
  frequency_minutes = 20
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "repo-resolver-divergence" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# #6512 Fix 2a — seccomp remediation redeploy terminally FAILED, leaving the running container's
# profile UNENFORCED (op == "seccomp-remediation-failed"). Emitted by scripts/seccomp-unenforced-alert.sh
# (sourced by apply-deploy-pipeline-fix.yml's item-4 step) at every terminal failure that gives up
# with the profile confirmed-or-presumed unenforced (redeploy image_pull_failed / diagnose_and_fail).
#
# This is a DEDICATED alert, distinct from the container/registry supply-chain rules: the operator's
# PRIMARY surface is the plain-language `ci/seccomp-unenforced` GitHub issue the same emitter files
# (operator-digest harvests action-required issues, never red CI jobs); this Sentry rule is the
# secondary alerting plane. It is EVENT-driven, deliberately NOT a cron-monitor check-in — an
# event-driven check-in to a cadence monitor's slug resets its missed-check-in clock and masks a
# genuinely-missed scheduled beat (code-simplicity MEDIUM).
#
# value=0 pages on the FIRST occurrence — an unenforced security control on prod is high-severity and
# invisible on the site's own health (the #6454/#6512 shape). GROUPING: the event message embeds the
# failure detail so Sentry groups per distinct cause.
#
# Distinct frequency_minutes = 27 avoids Sentry POST-time exact-duplicate dedup (taken: 5,10-26,30,60-62).
# Events carry only the failure detail (host_present/host_sha/loaded_matches or a redeploy reason) —
# no user content.
resource "sentry_alert" "seccomp_remediation_failed" {
  organization      = var.sentry_org
  name              = "seccomp-remediation-failed"
  enabled           = true
  frequency_minutes = 27
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "op", match = "eq", value = "seccomp-remediation-failed" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# server/agent-runner-sandbox-config.ts (buildAgentSandboxConfig) pre-creates each masked dir (peer-socket,
# transcript, session-tmp) before every dispatch (an ungated, idempotent mkdirSync on each build); the SDK skips a deny landing that does not exist, so a failed
# mkdir leaves a cross-tenant read channel UNMASKED for that dir (the entry stays in denyRead: fail-open per dir).
# Before this rule the failure was an error event with nobody behind it (#10455). The emit is
# `reportSilentFallback(null, { feature: "agent-sandbox", op: "masked-dir-precreate", tags: { dir_kind } })`: the
# literal `null` first argument keeps it on the MESSAGE path, because an Error would be mirrored by the pino
# logger as feature=pino-mirror and the tagged capture deduplicated behind it (#8629), so this rule could never
# match. Contract: test/sentry-masked-dir-precreate-alert-op-contract.test.ts (emit site <-> this block) and
# test/agent-sandbox-precreate-sentry-path.test.ts (real logger, real helper).
#
# GROUPING: the message is constant per `dir_kind` (peer-socket | transcript | session-tmp) and carries no path, so
# Sentry opens ONE issue per kind (an acknowledged benign kind cannot silence a later one); no per-dir fingerprint
# (one persistent fault would otherwise page once per dir). value=0 notifies on the first event of a group within
# the hour, and a persistent fault re-notifies every `frequency_minutes` (an acknowledged/resolved issue stops it).
# Email only (issue owners, ActiveMembers fallthrough: the project has no ownership rule, so issue_owners alone
# resolves to nobody); NOT paged to Slack until ADR-260's Slack path is verified. Both filters (feature AND op)
# are carried: `op` alone would also match any future emitter reusing the op name under another feature.
# Distinct frequency_minutes = 39 avoids Sentry POST-time exact-duplicate dedup (taken: 5,10-38,60-63,120,240,
# 1440-1442; re-verified free after merging main, which took 38 for art17_workspace_tree_erasure_incomplete); dedup keys on action shape + action_match + filter_match + frequency, not
# conditions. Events carry only the kind, the errno (code/syscall) and the dir path: no user content.
resource "sentry_alert" "masked_dir_precreate_failed" {
  organization      = var.sentry_org
  name              = "masked-dir-precreate-failed"
  enabled           = true
  frequency_minutes = 39
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "agent-sandbox" } },
        { tagged_event = { key = "op", match = "eq", value = "masked-dir-precreate" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# server/agent-shim-enforcement.ts refuses a production agent session when /etc/claude-code/managed-settings.json is not exactly the
# root-owned file the image bakes, because the Claude CLI could then start the system bwrap (that module says why). Every session on that container is refused until it is
# fixed, except that check `shim_binary` refuses none (Bash may then run without isolation), so every event may notify: an empty trigger group always fires, throttled by frequency_minutes per issue (Guard 5, #13559). The emit has
# feature "agent-sandbox", op "shim-not-enforced" and tag `check`, once at boot and then at most once per fault and 5
# minutes; the literal `null` keeps it on the MESSAGE path (#8629, see masked_dir_precreate_failed).
# `check` names the failed property: content | owner | mode | extra_dir | unreadable, or shim_binary (boot only: the settings are right
# but no usable shim is at the path), or model_relay (server/model-relay.ts is not listening).
# It is in the message too, so each fault is its own issue. The event carries no user content.
# Contract: test/sentry-shim-not-enforced-alert-op-contract.test.ts and test/shim-not-enforced-sentry-path.test.ts.
# Response: runbooks/canary-probe-set.md, "Sentry rule `shim-not-enforced`". Distinct frequency_minutes = 56 (50-55 are taken).
resource "sentry_alert" "shim_not_enforced" {
  organization      = var.sentry_org
  name              = "shim-not-enforced"
  enabled           = true
  frequency_minutes = 56
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "agent-sandbox" } },
        { tagged_event = { key = "op", match = "eq", value = "shim-not-enforced" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# server/agent-auth-failure.ts observes the SDK stream of BOTH runners (legacy agent-runner.ts, cc-dispatcher.ts)
# and emits ONE event when the Claude CLI replies "Not logged in · Please run /login" (or its structured
# `authentication_failed` code): `reportSilentFallback(null, { feature: "agent-auth", op: "cli-auth-failure", ... })`.
# Before this rule that reply reached the user with nothing in Sentry or Better Stack (#10455, #10548); the cause is
# not known, so the event carries ten closed-enum tags that separate the competing hypotheses in ONE event. The
# literal `null` first argument keeps it on the MESSAGE path: an Error would be mirrored by the pino logger as
# feature=pino-mirror and the tagged capture deduplicated behind it (#8629), so this rule could never match.
# Contract: test/sentry-agent-auth-failure-alert-op-contract.test.ts (emit site <-> this block <-> alert-reference.json)
# and test/agent-auth-failure-sentry-path.test.ts (real logger, real helper, secret canary).
#
# TEMPORARY DIAGNOSTIC. It exists to find the cause of the outage, not to page on a steady state. Lifecycle: step 1
# (#11085, first real event 2026-10-27T09:01Z recorded on #10455) takes effect when this change is applied on merge: the
# provider rejects a rule with no action, so the rule keeps ONE issue_owners email with the NoOne fallthrough, which
# resolves to no recipient. Step 2 removes the rule when the root-cause fix merges or on 2026-11-26 (30 days after the
# first event), whichever comes first. The removal checklist is in the header of server/agent-auth-mode.ts.
#
# GROUPING: the message is constant, so every event shares ONE Sentry issue; the per-user 5-minute debounce and the
# process-wide cap (10 events per 5 minutes) bound the events. NoOne resolves to no recipient ONLY while the project has
# no Sentry ownership rule (last measured 2026-09-06; a 2026-10-29 retry with the read-only token got 403): a rule that
# names owners would deliver to them. This covers THIS rule only: Sentry's vendor-default workflow "Send a notification
# for high priority issues" (not managed here) can still email active members for a new or re-prioritised high-priority
# issue; see README.md.
# No Slack action is wired for this rule. Both filters (feature AND op) are carried so a later diagnostic op under
# feature=agent-auth cannot match by accident.
#
# DECODE KEY: README.md ("Diagnostic rule: agent-auth-failure") is the one copy of the tag decode table, the responder
# steps and the read commands.
# Distinct frequency_minutes = 40 avoids Sentry POST-time exact-duplicate dedup (`grep -h frequency_minutes *.tf` lists
# the values in use); dedup keys on action shape + action_match + filter_match + frequency, not conditions. The value is
# provisional until the last merge of origin/main: re-check it then.
# Events carry only ten closed-enum values: no key material, env value, message body, user or workspace id, or path.
resource "sentry_alert" "agent_auth_failure" {
  organization      = var.sentry_org
  name              = "agent-auth-failure"
  enabled           = true
  frequency_minutes = 40
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "agent-auth" } },
        { tagged_event = { key = "op", match = "eq", value = "cli-auth-failure" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "NoOne" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# server/inngest/functions/cron-cloud-task-heartbeat.ts: the stale-bot-PR
# watchdog (#5138) emits `feature=cron-cloud-task-heartbeat` events for three
# ops — `stale-bot-pr` (warnSilentFallback, a ci/* PR open >48h: auto-merge
# silently disarmed on conflict, or a `direct` pipeline that fell back and
# stalled — ADR-054) plus two detector SELF-failure ops (`stale-bot-pr-scan-
# failed`, `stale-bot-pr-comment-failed`, reportSilentFallback). This rule is
# the NOTIFICATION layer (hr-no-dashboard-eyeball-pull-data-yourself): the warn
# is search-only without it, AND the scan deliberately does NOT flip the
# heartbeat monitor (found-work ≠ liveness), so a daily-failing scan would
# silently stop the watchdog — exactly the silent-stale gap #5138 closes.
#
# op `in` (NOT feature-only): `feature=cron-cloud-task-heartbeat` is SHARED —
# the same function also emits `task-pending-first-run`, `check-task`,
# `issue-handling` for the unrelated cloud-task-silence check, which must NOT
# page here. Scoping to the three watchdog ops routes only this concern.
# Routing the self-failure ops (not just `stale-bot-pr`) is load-bearing: the
# watchdog is the only detector for these stuck PRs, so its OWN blindness must
# page. `action_match="any"` + first_seen/reappeared/regression: lifecycle
# states are mutually exclusive ("all" never satisfiable) and re-page a
# recurrence after the operator resolves the issue. Distinct frequency (14)
# avoids Sentry POST-time exact-duplicate dedup (taken: 5,10,11,12,13,15,30,60,
# 61,62; verified free 2026-06-12) — dedup keys on action_match+logic_type+
# frequency+actions-shape, NOT conditions. A new watchdog op MUST be added to
# this `in` value. Events carry only PR number/head/age — no user content.
resource "sentry_alert" "stale_bot_pr" {
  organization      = var.sentry_org
  name              = "stale-bot-pr"
  enabled           = true
  frequency_minutes = 14
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "cron-cloud-task-heartbeat" } },
        { tagged_event = { key = "op", match = "in", value = "stale-bot-pr,stale-bot-pr-scan-failed,stale-bot-pr-comment-failed" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# #6441 — the first-boot private-NIC gate's non-ready outcomes (ADR-114 I1).
#
# WHY A SEPARATE RULE rather than two more stages on web_terminal_boot_fatal above: these are
# NOT terminal. soleur-wait-nic is fail-OPEN by contract — it defers and lets the boot continue,
# so folding them into a rule named "terminal-boot-fatal" would page a deferral as a boot
# failure and, worse, train the reader to discount that rule.
#
# WHY THE RULE IS LOAD-BEARING: the gate's entire value is converting a pathological case from
# SILENT to OBSERVED, and review established that without this the two stages matched no
# tagged_event filter anywhere in this file. They would also not raise a NEW-issue notification,
# because soleur-boot-emit sends one shared message ("soleur-cloud-init boot stage") for every
# stage, so all boot events land in a single perpetually-active issue group. Emitting into a
# bucket nobody reads is not observability — it is the silence the gate was built to end.
#
# Fires rarely by construction: runcmd runs once per pass (a web birth has two since ADR-326), so a fresh host boot emits at most
# one event per emitter per pass (a fresh web boot has three, below). Any occurrence means either the NIC never converged within that host's bound
# (private_nic_timeout) or the probe could not measure at all (private_nic_probe_fault).
#
# HOST-GENERIC since #8539 — DO NOT re-scope this to web-1. This rule filters on `stage` and
# NEVER on host, and every host bakes the same var.sentry_dsn, so it matches every emitter:
# soleur-wait-nic on web-1 (#6441, 60 s bound), soleur-inngest-nic-wait on the dedicated
# inngest host (#8539, 150 s bound), and, since #8651, two cloud-init.yml runcmd emitters on
# every fresh web boot: the early `networkctl reload` (private_nic_probe_fault, detail `gate=reload`) and
# the pre-pull seed wait (150 s bound, detail `gate=seed`). A web event's detail says which one. That is deliberate and it is the earliest automated warning
# either host produces. On inngest it is no longer the only page: since #8036 1d a zot pull miss
# ends the boot with `inngest_pull_fatal` at fatal, which zot_mirror_fallback_rate (below) pages —
# but a non-converged NIC is paged HERE first, before the pull it will cause to fail.
#
# The severity note this block used to carry ("neither an emergency, since cloudflared dials its
# origin per connection and self-heals when the attach lands") was true of web-1 ONLY and is
# FALSE for inngest, where a non-converged NIC means the zot pull fails and the sole scheduler
# does not come up. Judge severity by the event's host_name tag, not by this rule's name.
#
# The rule's `name` still reads "web-host-…", which now misattributes an inngest page. Renaming
# it is an in-place Sentry update that would drift from the committed alert-reference.json until
# an apply runs, so it is deliberately NOT done in this PR; tracked on #8539.
resource "sentry_alert" "web_private_nic_boot_gate" {
  organization      = var.sentry_org
  name              = "web-host-private-nic-boot-gate"
  enabled           = true
  frequency_minutes = 24
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 1 } },
  ]

  action_filters = [
    {
      logic_type = "any-short"
      conditions = [
        { tagged_event = { key = "stage", match = "eq", value = "private_nic_timeout" } },
        { tagged_event = { key = "stage", match = "eq", value = "private_nic_probe_fault" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# web-host terminal serving-block boot FATAL (#6396). The cloud-init terminal `docker run` block
# emits `soleur-boot-emit <stage> fatal` (tags.stage ∈ {terminal_preamble, hostscripts_incomplete,
# doppler_download, docker_run}) on a no-SSH boot abort, and the seed block's on_err sends
# `soleur-hostscript-seed failed` with stage=pull at fatal when the zot login/pull fails (#8651).
#
# HOST-GENERIC — DO NOT DELETE AS "web-2 surface" (#6575). This alert filters on `stage` and NEVER
# on host, so it was never web-2-specific; the original comment here said it was "the SOLE PAGE for
# a dead web-2 WARM STANDBY", which was already the wrong framing and became a live falsehood when
# web-2 was retired 2026-07-17 (#6538/#6463). Post-retire this is **web-1's sole no-SSH boot page**:
# a web-1 that aborts its cloud-init runcmd at stage=verify never binds :80/:3000, and `runcmd` does
# not re-run on a later reboot (only the earlier ADR-326 kernel-settle reboot re-runs it), so no reboot repairs it. The #5933 per-host origin uptime probe was RETIRED
# (dns.tf), and `betteruptime_monitor.app` probes the app.soleur.ai A-record — which is web-1
# itself, so on a dead web-1 it goes red only after the host is already dark.
#
# SCOPE — READ BEFORE RELYING ON THIS (corrected at review, #6575). This alert does NOT detect
# the ADR-128 cross-commit skew mode (#6712). That failure aborts cloud-init at `stage=verify`,
# and `verify` is NOT among the five stages in `action_filters[].conditions` below (`terminal_preamble`,
# `hostscripts_incomplete`, `doppler_download`, `docker_run`, `pull`). The rest of the `runcmd`
# stage set — verify/extract/runcmd_early/apt_install/doppler_dl/docker_apt/docker_restart —
# emits `fatal` to Sentry via the baked DSN and matches NO alert rule, so those events are
# write-only today. Detection for the skew mode is therefore ABSENT; the mitigation is
# PREVENTION (the coherence preflight, run per runbooks/web-host-birth.md step 2).
# Widening this rule to the runcmd stages is the obvious fix and is deliberately NOT bundled
# into a deletion PR — it changes live paging behaviour and wants its own change. Do not read
# the paragraph above as "boot failures page"; only these five stages do.
# (`pull` was added by #7071, 2026-07-30, when GHCR became unreadable and a zot-probe miss started
# killing the host at stage=pull. Since #8036 1d there is no GHCR arm behind the zot pull at all,
# so a `pull` fatal is a web fresh boot that zot could not serve — the web twin of
# zot_mirror_fallback_rate's `inngest_pull_fatal`, paged HERE rather than there.)
#
# Pages on the FIRST occurrence (a serving-host boot failure is high-severity), NOT a rate. All
# five stage conditions are FAILURE-ONLY emits: the four terminal-block tags are sent only by the
# terminal-block EXIT trap's `[ "$rc" = 0 ] || soleur-boot-emit "$stage" fatal` and the explicit
# `soleur-boot-emit hostscripts_incomplete fatal`, and `pull` only by the seed block's on_err
# fatal `_emit`. So the stage filter alone selects fatal boot failures (no level filter needed),
# and a healthy boot matches nothing.
#
# GROUPING NOTE (mirrors the GROUPING paragraph of zot_mirror_fallback_rate below) — and why the
# trigger is `value = 0` (#8036 1d). `event_frequency` counts the whole ISSUE-GROUP's events and
# compares with a STRICT `>`. The four terminal-block stages use the SHARED `soleur-boot-emit`
# message ("soleur-cloud-init boot stage"; stage is a tag), a group that is effectively always
# active — which is what the old `value = 1` relied on. The `pull` fatal does NOT: its message is
# "soleur-hostscript-seed failed", its own group. Measured: the only such event in 30 days (the
# #8651 dark boot, WEB-PLATFORM-4T, 2026-09-23T20:10:21Z, stage=pull, fatal) was one event in its
# own group, so `> 1` could never page it. `value = 0` fires on the first event of ANY group,
# which is safe here only because every condition above is failure-only — the same precedent
# git_data_boot_warning follows (git_data_boot_fatal, too, now as an empty trigger group with the
# same first-event property, #13559). Do not raise it back to 1.
#
# Distinct `frequency_minutes = 24` avoids Sentry POST-time exact-duplicate dedup (taken: 5,10-23,30,60-62).
# Events carry stage/host_id/region tags. FROM THE FIRST HOST BORN on an image containing #6969
# (ADR-147) they additionally carry `host_name` and `detail`; hosts running today keep emitting
# the three-tag payload, because runcmd does not re-run on a running host and hcloud_server.web pins user_data
# under lifecycle.ignore_changes — the new tags reach a host only at a fresh create.
# `detail` is the failing boot stage's own stderr — machine output from a first-booting host,
# never user or tenant content. It is redacted for credential shapes (Doppler/GitHub tokens, URI
# userinfo, Bearer, PEM headers), stripped to printable ASCII and byte-capped at 180 before emit.
# Only stages with an explicit producer populate it; `docker run` stderr is deliberately NOT
# captured (its env-file parse errors quote prd secret lines back verbatim — see cloud-init.yml).
# host_name is the TF-injected server name, not a user identifier.
resource "sentry_alert" "web_terminal_boot_fatal" {
  organization      = var.sentry_org
  name              = "web-host-terminal-boot-fatal"
  enabled           = true
  frequency_minutes = 24
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "any-short"
      conditions = [
        { tagged_event = { key = "stage", match = "eq", value = "terminal_preamble" } },
        { tagged_event = { key = "stage", match = "eq", value = "hostscripts_incomplete" } },
        { tagged_event = { key = "stage", match = "eq", value = "doppler_download" } },
        { tagged_event = { key = "stage", match = "eq", value = "docker_run" } },
        { tagged_event = { key = "stage", match = "eq", value = "pull" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# #6931 / ADR-263 — the fresh-boot LUKS path's stages (the guest-side provisioner, the cloud-init
# hard gate, the readiness gate). TWO rules, split by severity, the web_host_github_app_key_boot
# precedent: a degraded-but-booted host must not be paged as a dead one, and a dead one must not be
# folded into a quiet rule.
#
# WHY THIS IS LOAD-BEARING. soleur-boot-emit sends ONE shared message ("soleur-cloud-init boot
# stage") for every stage, so a stage that matches no tagged_event filter lands in the always-open
# group and pages nobody (the failure web_terminal_boot_fatal above and web_private_nic_boot_gate
# already record). A web-2 whose provisioner fails, whose gate powers it off, or whose readiness
# gate fails is a host that never comes up; with no console and no SSH route the Sentry event is the
# ONLY signal. Pinned both ways by test/sentry-fresh-boot-luks-alert-op-contract.test.ts.
#
# web_luks_boot_fatal (pages). Every stage below but one ends the boot (provisioner fatal arms exit
# 10-17 and cloud-init `poweroff -f`s on a nonzero exit; `workspaces_luks_not_mounted` is followed
# by `poweroff -f` itself) or marks a first boot that is not ready to serve
# (`fresh_boot_not_ready_<reason>`, one stage per readiness reason). The one exception is
# `workspaces_luks_provision_escrow` (#9377, ADR-263 D8): the off-host header copy failed, the boot
# CONTINUES (the provisioner emits it at level warning and exits 0), but a web-class host whose LUKS header
# has no off-host copy is a single-point loss of its store, so a person is paged. Severity is separated by
# STAGE NAME, not by Sentry level: no rule in this file filters on `level` (unproven against live Sentry,
# and the drift probe's projection maps only the stage-style tagged_event), so a stage that exists at both
# levels would page on its warning. The provisioner therefore gives its other warnings their OWN stage names
# (`..._wire_warn`), never a level of a paging stage; escrow is the single deliberate stage that pages while
# the boot continues, and the op-contract test pins it as the closed PAGE_AT_WARNING list.
#
# THROTTLE WINDOW (#9377 review; real, fleet-wide, spans boots). frequency_minutes = 35 is a per-rule, per-issue-group
# throttle, and every boot event shares ONE perpetually-active issue group (the web_terminal_boot_fatal and
# web_private_nic_boot_gate comments above: one shared message, no fingerprint). So the window is NOT per boot and NOT per
# host: at most one email per 35 minutes across ALL fifteen paging stages and ALL web-class hosts. A retry within 35 minutes
# of any earlier page from this rule (another stage, another host, or an earlier failed attempt of the same host) can fold an
# escrow page into silence, and the escrow page (emitted first in a boot) can equally fold a fatal stage that follows it.
# Read from those group comments, not measured against live Sentry. The reads that do not depend on the throttle are the
# readiness row's escrow=ok, the ready_escrow verify leg, and `scripts/sentry-issue.sh --host-events <host> --stage
# workspaces_luks_provision_escrow` (web-host-replace.md and web-host-birth.md). frequency_minutes is deliberately unchanged.
#
# web_luks_boot_warning (NoOne fallthrough, so it lands in the issue stream to be read, not pushed):
# the non-fatal stages that do not page. `workspaces_luks_provision_wire_warn` (the daily probe
# timer did not arm), `workspaces_luks_provision_result` (the arm-file write failed), and
# `fresh_boot_ready_bs_egress` (the readiness row could not be sent direct to Better Stack; the Sentry
# twin carries luks_arm/escrow/boot_id). Do NOT put `fresh_boot_ready` (info, the green twin) on either rule.
#
# Distinct frequency_minutes 35 and 36 avoid Sentry POST-time exact-duplicate dedup (both unused).
# `value = 0` pages the first event of any group, safe because every listed stage is failure-only.
resource "sentry_alert" "web_luks_boot_fatal" {
  organization      = var.sentry_org
  name              = "web-host-luks-boot-fatal"
  enabled           = true
  frequency_minutes = 35
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "any-short"
      conditions = [
        { tagged_event = { key = "stage", match = "in", value = "workspaces_luks_provision_config,workspaces_luks_provision_device,workspaces_luks_provision_discriminate,workspaces_luks_provision_key,workspaces_luks_provision_format,workspaces_luks_provision_open,workspaces_luks_provision_wire,workspaces_luks_provision_mount,workspaces_luks_not_mounted,fresh_boot_not_ready_token,fresh_boot_not_ready_vector,fresh_boot_not_ready_volume,fresh_boot_not_ready_luks,fresh_boot_not_ready_kernel,workspaces_luks_provision_escrow" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

resource "sentry_alert" "web_luks_boot_warning" {
  organization      = var.sentry_org
  name              = "web-host-luks-boot-warning"
  enabled           = true
  frequency_minutes = 36
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "any-short"
      conditions = [
        { tagged_event = { key = "stage", match = "in", value = "workspaces_luks_provision_wire_warn,workspaces_luks_provision_result,fresh_boot_ready_bs_egress" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "NoOne" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# #8609 / ADR-241 D10 — the web host's runtime GitHub App key, checked at boot and at deploy.
#
# BOOT (web_host_github_app_key_boot). After the first `docker run`, soleur-host-bootstrap.sh runs
# the canary key probe (`GET /app`, slug soleur-ai) in the serving container and emits ONE
# soleur-boot-emit stage per outcome: `github_app_key_ok` or one of the six below. A SEPARATE
# rule, not six more stages on web_terminal_boot_fatal above: the boot is not aborted (the
# container is already up), so folding them into "terminal-boot-fatal" would page a degraded key
# as a dead host and teach the reader to discount that rule — the web_private_nic_boot_gate
# precedent. Without a stage-filtered rule these events land in the shared, always-open
# "soleur-cloud-init boot stage" group and page nobody (observability review P1-1).
# `value = 0` pages the first event: every condition is a NON-ok emit (`github_app_key_ok` is
# deliberately absent), the same failure-only precedent as web_terminal_boot_fatal.
# `_transport` is included although it does not block a deploy: at boot it means the host could
# not prove its key at all, and R5/R7 read web-2's key state from exactly these events.
# `_ok_fallback` (warning) is a key GitHub ACCEPTED that did not come from the isolated project
# (source != isolated: the prd copy, before R6). It is NOT an ok for R5/R6, which read only
# `github_app_key_ok`; paging it keeps a fallback boot from passing silently. Expected on every
# web host boot until R3 delivers the read token, so a page then is informational.
#
# DEPLOY (ci_deploy_github_app_key). ci-deploy.sh's curl emitter sends feature=ci-deploy
# op=github-app-key for every classification at warning or error (a classification and a length
# only, never Doppler stderr): env_hijack (a refused runtime-hijack name in prd; deploy ABORT),
# unverified_image (unsigned or wrong identity; no key handed out), fetch_failed and merge_failed
# (the isolated-project read or the env-file overlay), key_missing and probe_rejected (canary
# refusal), probe_transport (warning: GitHub unreachable or rate-limited; promotes) and
# probe_absent (warning: the image has no probe, so acceptance went unchecked; promotes — the same
# level the boot rule pages on). The info classes (no_token, the pre-R3 state; ok; probe_ok;
# verified_ref_unrecorded) are journald-only and never reach Sentry, so every event here is
# non-ok. The rule matches the op, not a class list, so a new emitter class pages unedited.
#
# Distinct `frequency_minutes` 29 and 32 avoid Sentry POST-time exact-duplicate dedup (both unused).
# Judge severity by the event's host_name / level, not by the rule name. Runbook:
# infra-credential-tiers-8209.md, "Runtime App key (#8609)".
resource "sentry_alert" "web_host_github_app_key_boot" {
  organization      = var.sentry_org
  name              = "web-host-github-app-key-boot"
  enabled           = true
  frequency_minutes = 29
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "any-short"
      conditions = [
        { tagged_event = { key = "stage", match = "eq", value = "github_app_key_rejected" } },
        { tagged_event = { key = "stage", match = "eq", value = "github_app_key_missing" } },
        { tagged_event = { key = "stage", match = "eq", value = "github_app_key_transport" } },
        { tagged_event = { key = "stage", match = "eq", value = "github_app_key_probe_absent" } },
        { tagged_event = { key = "stage", match = "eq", value = "github_app_key_exec_failed" } },
        { tagged_event = { key = "stage", match = "eq", value = "github_app_key_ok_fallback" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

resource "sentry_alert" "ci_deploy_github_app_key" {
  organization      = var.sentry_org
  name              = "ci-deploy-github-app-key"
  enabled           = true
  frequency_minutes = 32
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "ci-deploy" } },
        { tagged_event = { key = "op", match = "eq", value = "github-app-key" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# server/inngest/functions/cron-workspace-sync-health.ts: a daily probe that
# emits `feature=workspace-sync-health` events via reportSilentFallback for both
# user-actionable findings (op ∈ {ready-null-installation, stale-sync-failed,
# went-quiet}) AND probe-self-failures (op ∈ {scan, scan-stale, scan-went-quiet,
# went-quiet-probe}). Detection (#4712/#4717) shipped the probe; this rule
# (#4882) is the missing NOTIFICATION layer — without it the events sit in
# Sentry un-notified (hr-no-dashboard-eyeball-pull-data-yourself), so the
# KB-sync-stale PIR (#4878) failure mode (user reports a missing KB file before
# the operator knows) recurs.
#
# feature-ONLY filter (no `op` `in`): unlike chat_message_save_failure (whose
# `cc-dispatcher` feature spans many unrelated ops, forcing op-scoping), this
# feature tag is dedicated to one cron and EVERY event is operator-actionable.
# Op-scoping here would silently drop the probe-self-failure ops — and arms 2/3
# swallow their own scan errors (return {reported:0}/{wentQuiet:0}) while the
# heartbeat keys only on arm 1, so the probe-failure op is the ONLY signal that
# the detector itself broke. Feature-only also future-proofs against new arms.
#
# `action_match="any"` + first_seen/reappeared/regression lifecycle conditions
# (NOT a per-event condition): Sentry folds repeated daily fires of the same
# workspace into one issue by fingerprint and re-pages only on regression after
# the operator resolves it — this is the anti-fatigue mechanism, so a transient
# `ok:false` does not train the operator to mute the channel. Distinct
# `frequency_minutes=11` avoids Sentry POST-time exact-duplicate dedup (taken by
# siblings: 5,10,15,30,60,61,62); not evaluated by lifecycle-condition rules but
# must be unique. Cross-artifact feature contract pinned by
# test/sentry-workspace-sync-health-alert-op-contract.test.ts.
resource "sentry_alert" "workspace_sync_health" {
  organization      = var.sentry_org
  name              = "workspace-sync-health"
  enabled           = true
  frequency_minutes = 11
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "workspace-sync-health" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# #6604 / #13365 — the /workspaces, WORKTREE_ROOT, and .claude LUKS at-rest drift PAGE.
# Vector is Better-Stack-only and never reaches Sentry, so the drift page depends on all four
# emit paths matching this filter (DP-8/DP-10): every emitter sets BOTH feature=workspaces-luks
# AND op=workspaces-luks-drift, and logic_type="all" requires both:
#   1. workspaces-luks-emit.sh / luks-monitor.sh (daily + cutover canary direct-curl envelope);
#   2. ci-deploy.sh worktrees_luks_emit (#13365 PR-3a host-side deploy findmnt/prep/canary gates);
#   3. apps/web-platform/server/readiness.ts (#13365 PR-3b in-container prod readiness drift mirror,
#      rate-limited to 15 min via reportSilentFallback);
#   4. apps/web-platform/server/carried-copy-review.ts (#14806: carried working copies, at most daily per copy).
# The reasons of 4, and the `carry_*` reasons of 2, are no LUKS drift: runbook unsaved-copies-at-a-redeploy.md.
# Cross-artifact contract pinned by test/sentry-workspaces-luks-drift-alert-op-contract.test.ts.
resource "sentry_alert" "workspaces_luks_drift" {
  organization      = var.sentry_org
  name              = "workspaces-luks-drift"
  enabled           = true
  frequency_minutes = 25
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "workspaces-luks" } },
        { tagged_event = { key = "op", match = "eq", value = "workspaces-luks-drift" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── zot mirror-staleness fallback-rate alarm (#6278 / ADR-096 "Loud, no-SSH signal") ──
# APPLY-CREATED. Pages on the FIRST zot degrade or terminal inngest-boot pull event (event_frequency
# count > 0 in 1h). The LIVE-RUNTIME complement to the create-time CI degraded signal
# (mirror_status=degraded → Slack ⚠️ + ::warning::) that merged in #6274 / PR #6276.
#
# ⚠ THE NAME IS HISTORICAL — READ IT AS "zot did not serve" (#8036 1d, AP-021). Since #8036 1c
# (rolling deploy) and 1d (fresh boot) no host-side code reads GHCR, so there is no fallback left
# for this rule to count. It now pages two things, and ONE OF THEM IS NOT A FALLBACK AT ALL:
#   registry ∈ {zot-gate-degraded}   (ci-deploy.sh rolling deploy) — the zot gate degraded; with
#                                     no GHCR leg the deploy then ends in image_pull_failed.
#   stage    ∈ {inngest_pull_fatal}  (cloud-init-inngest.yml + cloud-init.yml's gated colocated
#                                     block) — a TERMINAL inngest fresh boot: the zot pull failed,
#                                     there is no second registry, and the boot ended. A page on
#                                     this value is a dark scheduler host, not a degraded one.
# The `name` is kept (`zot-mirror-fallback-rate`) so the alert-reference.json key and the live
# rule stay stable across the change; renaming it is an in-place Sentry update that would drift
# from the committed reference until an apply runs.
#
# logic_type="any" over the tag-VALUES (NOT feature+op "all"): the ci-deploy.sh signal carries
# feature/op, but the inngest boot `soleur-boot-emit` events carry only `stage` — an all-match on
# feature+op would silently exclude the boot path.
#
# RETIRED conditions (each has no emit site left; do not re-add):
#   registry = "ghcr-fallback"         #8036 1c — ci-deploy.sh's GHCR leg deleted. Structurally dark
#                                      since #7071 (ADR-169 Named residual 3, #7295): the credential
#                                      it depended on has been revoked since 2026-07-29.
#   stage = "app_ghcr_fallback"        #8036 1d — the web seed block's GHCR login + pull arm deleted.
#   stage = "app_ghcr_served"          #8036 1d — same deletion. Its "never mute this group"
#                                      exception, and the "split it into its own resource" lever,
#                                      retired with it.
#   stage = "inngest_ghcr_fallback"    #8036 1d — RENAMED inngest_pull_fatal and raised to fatal
#                                      (the GHCR pull after a zot miss is gone). The new name does
#                                      not BEGIN WITH inngest_zot: an operator's Better Stack search
#                                      (`betterstack-query.sh --grep 'stage=inngest_zot'`) is a
#                                      substring LIKE match, so an `inngest_zot…` failure stage
#                                      would read as a zot-served boot there. (Sentry `stage:` and
#                                      inngest-zot-boot-7462.sh's `grep -cxF` count are exact.)
# A web fresh boot whose zot pull fails is NOT watched here: it sends stage=pull at fatal, and
# web_terminal_boot_fatal (above) pages that. zot-soak-6122.sh counts it in a separate WEB_FATAL
# arm outside its FAIL set, so this rule's conditions and the soak's FAIL set stay equal.
#
# ═══ WHY value = 0, AND WHY IT MUST STAY 0 (#6285) ═══
#
# MECHANISM. `event_frequency` counts the whole Sentry ISSUE-GROUP's events over the
# interval — `action_filters[].conditions` gate whether an event evaluates the rule, they do NOT scope
# the count. And `registry_pull_event` embeds the unique deploy tag in the MESSAGE
# (ci-deploy.sh: "image pulled from <reg> (<img>:<tag>)"), so Sentry mints a FRESH
# issue-group per deploy. The per-group count is therefore bounded by the pulling fleet
# size — it is NOT a rate.
#
# INVARIANT. Any value > 0 is fleet-shape-dependent and silently unreachable whenever
# the per-group event count cannot exceed it. Sentry compounds this: it short-circuits
# the FIRST EVENT of a new group when value > 1 ("Assumes that the first event in a
# group will always be below the threshold" — sentry/rules/conditions/event_frequency.py),
# then compares with a STRICT `current_value > value`. value = 0 is the ONLY fleet-
# independent setting: it fires on the first event of any group, at any fleet size.
# This is what the original >3/1h got wrong: on the rolling-deploy signal it needed 4+
# events in ONE group, and each deploy mints its own group sized by the puller count.
# (Not literally unfireable — re-deploying the SAME tag within the hour reuses the group
# — but a first-miss on a fresh tag, the case that matters, could never page.)
# (2026-12-05, #13559: Sentry now refuses `event_frequency_count` as a trigger on any write,
# so for a NEW or edited rule the fleet-independent setting is `trigger_conditions = []`;
# README.md "Trigger conditions Sentry accepts".)
#
# web_terminal_boot_fatal (above) uses value = 0 for the same reason, and git_data_boot_fatal an
# empty trigger group (#13559), which fires on the first event too. Do not raise any of them:
# a strict `>` over a threshold of 1 cannot page a single event in a group
# of its own, which is exactly what a first-ever terminal boot is.
#
# CHANGE-TRIGGER. Do not raise above 0 without re-deriving against the surviving emitters'
# message construction. Parity: zot-soak-6122.sh FAILs the Phase-5 gate on >=1 watched event
# — a threshold above 0 is strictly less sensitive than the gate it exists to pre-warn.
#
# GROUPING is per-signal asymmetric: `zot-gate-degraded` groups per reason (3 fixed literals);
# `inngest_pull_fatal` rides the shared always-hot `soleur-boot-emit` group ("soleur-cloud-init
# boot stage"; stage is a tag, not the message). It does not affect WHETHER a group pages at
# value = 0 — every group fires on its first event — but it is load-bearing for HOW to quiet
# noise safely (below), and relevant to the threshold again only if value is ever raised.
#
# IF THIS GETS NOISY, MUTE THE ISSUE — NEVER THE RULE. Both signals share one rule
# (logic_type = "any"), so muting the RULE to escape `zot-gate-degraded` noise also kills the
# terminal inngest-boot page. Muting the `zot-gate-degraded` ISSUE is safe by construction: it
# groups on a stable reason literal, so a mute pins to that group only. Pre-cutover its dominant
# noise was `probe_unreachable` — zot's probe genuinely failing (the real fix is the zot host,
# #6416 / #6288, not the alarm). ⚠ Do NOT mute the shared `soleur-boot-emit` group to quiet
# anything: it carries the boot stages of every host built with that emitter, so that mute would
# silence inngest_pull_fatal (and web_terminal_boot_fatal's terminal-block stages, which ride the
# same group) permanently.
#
# (The pre-1c claim that `ghcr-fallback` was "the only no-SSH page gating the IRREVERSIBLE ADR-096
# 5.5 PAT rotate+revoke" retired with that signal: the PAT it guarded had been REVOKED since
# 2026-07-29, so by 1c it was guarding a step already taken. An earlier draft of this comment also
# offered "pin the soak's START past the cutover" as a noise lever — a CATEGORY ERROR: START is
# read only in zot-soak-6122.sh's sentry_count URL, and THIS rule has no window at all.)
#
# Distinct `frequency_minutes = 23` avoids Sentry POST-time exact-duplicate dedup (taken:
# 5,10-22,30,60-62; keyed on action_match+logic_type+frequency+actions-shape, NOT
# conditions). Events carry only registry/stage/image/host_id/region/host_name/zot_gate_reason tags
# and a `detail` rc — no user content.
resource "sentry_alert" "zot_mirror_fallback_rate" {
  organization      = var.sentry_org
  name              = "zot-mirror-fallback-rate"
  enabled           = true
  frequency_minutes = 23
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "any-short"
      conditions = [
        # #8036 1c removed `registry = "ghcr-fallback"`; #8036 1d removed `app_ghcr_fallback` /
        # `app_ghcr_served` and renamed `inngest_ghcr_fallback` → `inngest_pull_fatal`. Each was
        # NARROWED here rather than retiring the rule, because retiring the rule blinds the
        # survivors (the `RETIREMENT TRIPWIRE (#6285)` rule 1c executed).
        { tagged_event = { key = "registry", match = "eq", value = "zot-gate-degraded" } },
        { tagged_event = { key = "stage", match = "eq", value = "inngest_pull_fatal" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── Ops-email delivery failure (#7989) ────────────────────────────────────────
# Three Inngest crons send operator alerts through Resend. Until #7989 two of
# them sent from an unverified domain and DISCARDED the response, so the vendor
# refused every message while the paths reported success — dead for 111 days.
#
# The fix mirrors a non-OK response via `reportSilentFallback`, which makes the
# failure QUERYABLE. Queryable is not alerted: no rule matched these tags, so
# "the alert channel is dead again" would have landed in the issue stream and
# paged nobody — the same posture that let the original defect live. This rule
# closes that, and is the reason the mirror is worth having at all.
#
# `op` is matched on the kebab spelling only because #7989 unified it; the outer
# catch previously used `notifyOpsEmail`, so an `op`-ANDing rule would have seen
# the throw path and missed every vendor rejection.
#
# `cron-bug-fixer` is included although it already checked its response: the
# rule is scoped to the failure CLASS, not to the two paths that were broken.
resource "sentry_alert" "ops_email_delivery_failure" {
  organization      = var.sentry_org
  name              = "ops-email-delivery-failure"
  enabled           = true
  frequency_minutes = 22
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  # The three transition triggers alone would alert ONCE and then go quiet: an
  # issue that is never resolved is never "first seen", "reappeared" or
  # "regressed" again, so a cron that fails every day at 18:00 produces one
  # notification and then silence. That is this PR's own bug wearing a different
  # hat -- an alert path that reports success while nothing is being delivered --
  # so `event_frequency_count` is here to make PERSISTENT failure keep paging.
  # Shape verified against `git_data_boot_warning` in this file, not inferred
  # from provider docs; `frequency_minutes = 22` above bounds the repeat rate.
  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "in", value = "cron-oauth-probe,cron-github-app-drift-guard,cron-bug-fixer" } },
        { tagged_event = { key = "op", match = "eq", value = "notify-ops-email" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# #8505 — operator Anthropic credit exhaustion. Emitted by server/anthropic-credit.ts
# (`reportAnthropicCreditExhausted`) from the two operator-key chokepoints: the shared
# HTTP transport (credit-probe canary, compound-promote, weekly-release-digest) and the
# email-triage summarizer. The emitter uses the MESSAGE path on purpose — see the header
# of anthropic-credit.ts for why the Error path would reach Sentry with no tags and never
# match this rule. This rule does not depend on the `scheduled-anthropic-credit-probe`
# cron monitor, which is routed to cron-monitor-failure (#8630) but muted (#8704).
#
# `frequency_minutes = 1440`: while the balance stays empty the canary fires hourly, and an
# hourly page during a known outage is what got that monitor muted. `event_frequency_count`
# keeps a persistent exhaustion re-paging once a day instead of going quiet after the first
# notification (the transition triggers alone fire once per issue lifetime).
resource "sentry_alert" "anthropic_credit_exhausted" {
  organization      = var.sentry_org
  name              = "anthropic-credit-exhausted"
  enabled           = true
  frequency_minutes = 1440
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "anthropic-credit" } },
        { tagged_event = { key = "op", match = "eq", value = "anthropic-credit-exhausted" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# #8719 — leader-loop dead-letters of agent.spawn.requested. Emitted by
# server/spawn-dead-letter.ts (`reportSpawnDeadLetter`), which `persistFailure` and the
# lifecycle settle in inngest/functions/agent-on-spawn-requested.ts call. The
# emitter uses the MESSAGE path with a `reason` tag on purpose — see its header for why
# the Error path would reach Sentry with no tags (#8629) and never match this rule.
#
# The `reason` list is `PAGED_DEAD_LETTER_REASONS`, derived from `PAGES_OPERATOR` in
# lib/failure-reason.ts: defects on our side, plus every reason whose founder copy says
# "CTO has been notified". Change the decision there, then paste the list here;
# test/sentry-spawn-dead-letter-alert-op-contract.test.ts refuses a mismatch.
#
# Triggers: the event is a message event with no stack trace, so Sentry groups it by
# message text, which carries the reason and the action class — one issue per (reason,
# class) pair for its whole life. The transition triggers alone would page once per
# pair, ever; `event_frequency_count` keeps a persisting pair re-paging, and
# `frequency_minutes = 1442` (unused elsewhere in the root) bounds that to at most once
# per ~24 h per pair. Non-paged reasons are emitted at warning level.
#
# Reading a `leader_class_disabled` email: the event's additional data `err.message`
# says either "disabled via LEADER_CLASSES_DISABLED" (the kill switch working) or "no
# leader module for class X" (a defect). `actionClass`, `status`, `turn`, `model` and
# `tool` in the same data discriminate the other reasons.
#
# #8803: runs the handler never finished (a retry-exhausted throw, the finish timeout, an
# Inngest-level cancel) are settled by `agent-on-spawn-settle` and page
# `leader_internal_error` with a message suffix `(failed)`, `(cancelled)`, `(timed_out)` or
# `(settle_failed)`. Triage per suffix: knowledge-base/engineering/operations/runbooks/spawn-dead-letter-triage.md.
resource "sentry_alert" "spawn_agent_dead_letter" {
  organization      = var.sentry_org
  name              = "spawn-agent-dead-letter"
  enabled           = true
  frequency_minutes = 1442
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "spawn-agent" } },
        { tagged_event = { key = "op", match = "eq", value = "agent-on-spawn-requested" } },
        { tagged_event = { key = "reason", match = "in", value = "acknowledgment_persist_failed,anthropic_request_rejected,leader_class_disabled,leader_internal_error,leader_refused,leader_response_truncated,leader_tool_invalid" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# git-data host-key pin faults (#8572). The web app reaches the git-data store only over
# SSH pinned to the host key (ADR-237, #5914), so a missing or wrong pin, or a missing ssh
# client, stops replication (and after the flag flip, rehydration reads) with nothing else
# to notice.
#
# Keys on the `pin_fault` TAG, which the emitter sends on Sentry's MESSAGE path. The push
# failure's own report goes through the Error path, where the pino mirror pre-captures it
# as `feature=pino-mirror` and drops every tag (#8629), so a rule keyed on its `op` would
# never fire. The single writer of the tag is `reportGitDataPinFault` in
# apps/web-platform/server/git-data-pin-fault.ts, and the `in` value below is exactly its
# GIT_DATA_PIN_FAULT_REASONS (sentry-git-data-pin-fault-alert-op-contract.test.ts holds it).
#
# Surfaces: boot (feature git_data_host_key_pin / git_data_ssh_client, ops
# pin_invalid_at_startup | pin_absent_at_startup | ssh_client_absent_at_startup) and the
# push (feature worktree_lease, op git_data_replication_push; `via` in the event's extra
# says ssh = provision dial, git = push). Before the GIT_DATA_STORE_ENABLED flip only the
# boot arm can fire. Not tagged, on purpose:
#   - the Art. 17 erasure path, which pages through art17_erasure_incomplete;
#   - the rehydration read (git-data-client.ts fetchFromGitData). Its pin is the same
#     process-wide value the boot arm pages on, and it dials the same host as the next
#     session-end provision dial, which pages a host identity fault. Its own stderr is
#     git's, which a tenant can write into (below), so it is never read for host identity.
# This rule is #8211's `pin_fault_paging_absent` anchor.
#
# Grouping is per message and the reason leads it, so each (surface, reason) is its own
# Sentry issue. `frequency_minutes = 240` is Sentry's per-issue action interval and covers
# all four triggers: a persisting fault re-pages at most every 4 h per issue (about 6 emails
# a day per live issue). A fault that recurs within 4 h of a resolve is silent, so the
# runbook has the operator run the `pin_fault:*` query after resolving. 240 was chosen over
# 1443 (a 24 h blind window) and over hourly (the cadence that got the credit-probe monitor
# muted, #8704), and is unused elsewhere in the root (Sentry dedups identical rules).
#
# The tag is ADVISORY. `host_key_mismatch` is read only from the provision dial's ssh
# stderr (exit 255), never from git's: git exits 128 on every fatal error and some echo the
# tenant's workspace (`fatal: unexpected line in .git/packed-refs: <line>`), so reading it
# would let a tenant forge this page and, sharing its issue and 4 h window, mask a real one.
# What remains: ssh passes the remote's stderr through, so a compromised host that already
# holds the pinned key can print host-key text; under StrictHostKeyChecking=yes an absent or
# unwritable known_hosts file reads the same; and anyone holding the public client DSN can
# post an event with this tag (true of every tag-keyed rule in this root). So corroborate a
# page against the Better Stack pino line (`pinFault`, not DSN-forgeable) before acting. A
# network attacker can also fail the connection before the host-key check, which stays
# unclassified. None of this leaks anything, because the pin still fails closed. The remedy
# is never to re-pin to the key a host presents (runbook H4 rule).
resource "sentry_alert" "git_data_host_key_pin_fault" {
  organization      = var.sentry_org
  name              = "git-data-host-key-pin-fault"
  enabled           = true
  frequency_minutes = 240
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "pin_fault", match = "in", value = "host_key_mismatch,pin_absent,pin_invalid,ssh_client_absent" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── git-data store unavailable, and store history rescued (#13891) ────────────────────────
# Makes the in-chat card's "We've been alerted" true by construction. server/git-data-availability.ts
# sends `op=git-data-unavailable` on EVERY host-only marker write (the session-start overlay
# could not fetch the user's saved project history, an existing copy could not be brought up to
# it (#15006), or the session-end replication did not complete) except a pin fault, which
# `git_data_host_key_pin_fault` above already pages, and saved work that a rescue branch
# already holds; and
# `op=git-data-store-tip-rescued` when the pre-push check kept newer store history on a
# `soleur-store-tip-*` branch. Both are message-path events with tags {reason, phase,
# user_id_hash} / {phase, user_id_hash}: no raw id, stderr or sha. `reason` (store_offline,
# store_frozen, host_unreachable, other) is ADVISORY triage, read from line-anchored stderr.
# Three more reasons are about ONE working copy and no outage: copy_behind (with a tag `cause`:
# local_change, filter_config, undo_unknown), copy_diverged and copy_update_failed. Each reason and
# cause of these has its own fingerprint, so its own Sentry issue and its own 3 h window.
#
# EMPTY trigger group (#13559, the dsar_workspace_source_unavailable shape): every event the
# `op` filter matches pages, the first one at once; `frequency_minutes = 180` re-pages a live
# issue at most every 3 h. Sentry rejects `event_frequency_count` as a trigger (HTTP 400,
# Guard 5), and lifecycle triggers alone would let an open issue swallow every later event.
# 180 is unused elsewhere in the root (Sentry dedups identical rules at POST). Op alone is the
# filter: both ops are this feature's own.
#
# On a page with a copy_* reason: "A session start that could not load the saved work" in the runbook
# unsaved-copies-at-a-redeploy.md; no message, no hold. On any other page: message the affected testers with
# knowledge-base/support/templates/git-data-unavailable-tester-message.md (find them with
# `scripts/sentry-issue.sh --tag-values <issue> user_id_hash` and
# `apps/web-platform/scripts/hash-user-id.ts --sentry-tag <uuid>`), and HOLD REDEPLOYS:
# `gh workflow disable web-platform-release.yml`, re-enabled after 15 minutes of healthy
# storage plus one quiet session end (runbook git-data-luks-cutover-5274.md). No SSH.
resource "sentry_alert" "git_data_unavailable" {
  organization      = var.sentry_org
  name              = "git-data-unavailable"
  enabled           = true
  frequency_minutes = 180
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "op", match = "in", value = "git-data-unavailable,git-data-store-tip-rescued" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── Pre-swap image freshness abort (#6428) ────────────────────────────────────
# ci-deploy.sh's verify_image_freshness refuses a web deploy when the image about to run was not
# BUILT as the requested version (the stale-but-signed image a zot can serve: its cosign signature
# is valid, so the verify alone passes it). Every event this rule matches is an ABORTED deploy,
# emitted by image_freshness_event with level=error and `freshness_result` in
# {version_mismatch, version_absent, inspect_failed} — the op alone is the filter, so a new result
# value pages without editing this rule. The old container stays live, so nothing user-facing
# breaks, but releases stop reaching the host until the registry serves the right image.
#
# Emitted from web-1 only until web-2's next replace: terraform_data.deploy_pipeline_fix pushes
# ci-deploy.sh to web-1 alone (#9151).
#
# value = 0 pages on the FIRST event of any group (see zot_mirror_fallback_rate for why a threshold
# above 0 is fleet-shape-dependent). The message embeds the expected and served versions, so each
# stale version groups on its own.
#
# Distinct frequency_minutes = 28 avoids Sentry POST-time exact-duplicate dedup (taken:
# 5,10-27,30,31,60-63,1440-1442). Events carry image refs, version strings and the host id — no
# user content.
resource "sentry_alert" "image_freshness_mismatch" {
  organization      = var.sentry_org
  name              = "image-freshness-mismatch"
  enabled           = true
  frequency_minutes = 28
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "op", match = "eq", value = "image-freshness" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── Cosign image-signature verify failure (#6129) ─────────────────────────────
# ci-deploy.sh's verify_image_signature emits cosign_verify_event (op=image-verify, tags
# verify_result + mode) on every verify failure: unsigned, wrong_identity, verify_failed,
# rekor_unreachable, inspect_failed, cosign_absent. Under ENFORCE (the default from #6129, PR #9308) each
# such event is a REFUSED web deploy: the old container stays live, but the release does not reach
# that host. A web-1 refusal also reds the release run. A web-2 refusal is otherwise SILENT (the peer
# fan-out does not wait on web-2's verdict), which would leave the standby on the previous version.
# This rule is the page for both.
#
# EXCLUDED: verify_result=reused_local_reload. It rides the same op as a deliberate breadcrumb (the
# #6512 same-version local-cache reload reuses the already-verified running image), and paging on
# it would be noise. `nc`, the operator the inngest-provision-failure rule already uses, keeps the
# exclusion to a single substring.
#
# value = 0 pages on the FIRST event of a group. Distinct frequency_minutes = 33 avoids Sentry
# POST-time exact-duplicate dedup (taken: 5,10-32,60-63,120,240,1440-1442). Events carry the
# image ref, the verify result and a stderr tail from cosign, with no user content.
resource "sentry_alert" "image_verify_failed" {
  organization      = var.sentry_org
  name              = "image-verify-failed"
  enabled           = true
  frequency_minutes = 33
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "op", match = "eq", value = "image-verify" } },
        { tagged_event = { key = "verify_result", match = "nc", value = "reused_local_reload" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── Inngest host provisioning failure, non-pull (#9176) ───────────────────────
# The dedicated inngest host's soleur-inngest-provision unit (ADR-257) reports through
# soleur-boot-emit (cloud-init-inngest.yml), which tags each event stage/detail/host_id/host_name.
# Once its on_exit trap is armed, every non-zero exit emits stage=provision_attempt_failed at
# warning with detail `rc=<rc>.attempt=<n>.why=<last_stage>.iid=<iid>` (the earlier xtrace refusal
# and a SIGKILL emit nothing). So the isolation-check FATAL, provision-fsm-busy, a bootstrap exit,
# an unnamed arm and a TimeoutStartSec kill all arrive as this one stage, told apart by why=. The
# degraded-bootstrap stage has its own rule below (inngest_provision_degraded): a throttle is per
# rule per issue group, and a once-per-boot signal cannot share a window with a repeating one
# (#9299).
#
# logic_type = "all" is load-bearing. Every web and inngest host boot stage shares ONE issue group
# (WEB-PLATFORM-4S, "soleur-cloud-init boot stage"), and the nc row alone passes for any event whose
# detail lacks the string, so under "any" this rule would page on every boot.
#
# A pull miss is excluded: both pull-fatal arms set last_stage=inngest_pull_fatal and emit
# stage=inngest_pull_fatal (paged by zot_mirror_fallback_rate) before exiting, so on_exit's
# `why=inngest_pull_fatal` event would page the same group a second time. Emitted is not delivered
# (soleur-boot-emit has no retry; a lost POST shows as sentry-emit-FAILED in Better Stack). nc is a
# case-insensitive SUBSTRING match: keep pull-fatal stage names distinct from any stage that must
# page.
#
# value = 0 pages on the first event (see zot_mirror_fallback_rate). frequency_minutes = 120: the
# unit retries without limit (~8 attempts in the first hour, ~4/h once backed off — the comment on
# soleur-inngest-provision.service), so this re-pages at most every 2 h. Distinct from every other
# rule's frequency in the root (the op-contract test enforces it), which avoids Sentry POST-time
# duplicate dedup. Arms dark until the next inngest-host-replace delivers the unit (ADR-257
# §Status). Reading and quieting a page: runbook inngest-server.md § "Reading an
# inngest-provision-failure page".
resource "sentry_alert" "inngest_provision_failure" {
  organization      = var.sentry_org
  name              = "inngest-provision-failure"
  enabled           = true
  frequency_minutes = 120
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "stage", match = "eq", value = "provision_attempt_failed" } },
        { tagged_event = { key = "detail", match = "nc", value = "why=inngest_pull_fatal" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  # Records the coupling (#9299): this rule is correct only while the degraded rule exists, so
  # Terraform narrows it after that rule is created and skips the narrowing if the create fails
  # (the degraded stage is never left paged by nothing). Keep it; the op-contract test pins it.
  depends_on = [sentry_alert.inngest_provision_degraded]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── Inngest host provisioning degraded (#9299) ────────────────────────────────
# A soleur-inngest-provision bootstrap that exits 0 without its durable store emits
# stage=bootstrap_done_degraded at warning, once per boot, with detail
# `why=<reasons>.attempt=<n>.iid=<iid>`, the reasons being .redis-inactive and/or
# .no-durable-execstart. There is no latch, so nothing retries it until the next boot, and the
# event is not re-emitted before then.
#
# A separate rule because Sentry throttles per rule per issue group and every boot stage shares
# WEB-PLATFORM-4S: under #9176's single rule, a provision_attempt_failed page consumed the 2 h
# window, so the degraded event that usually follows it minutes later would be suppressed until
# the next boot. This rule has its own throttle state.
#
# No detail nc row: the degraded detail carries only those reasons, the attempt and the iid, so
# it cannot contain why=inngest_pull_fatal. logic_type = "all" is still written, uniform with the
# sibling; it keeps the rule safe if a second row is ever added (under "any" a lone nc-style row
# pages every boot stage). value = 0 pages on the first event; not first_seen_event, see
# git_data_boot_warning.
#
# frequency_minutes = 34: distinct from every other rule in the root (the op-contract test
# enforces it; POST-time dedup keys on action shape + filter match + frequency, and this rule's
# action and logic match the sibling's). Short because the signal does not repeat: it bounds, per
# forged event from the semi-public DSN, the window in which a real degraded event is suppressed
# (a suppressed real event stays silent until the next boot). Arms dark until the
# next inngest-host-replace delivers the unit (ADR-257 §Status). Reading a page: runbook
# inngest-server.md § "Reading an inngest-provision-degraded page".
resource "sentry_alert" "inngest_provision_degraded" {
  organization      = var.sentry_org
  name              = "inngest-provision-degraded"
  enabled           = true
  frequency_minutes = 34
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "stage", match = "eq", value = "bootstrap_done_degraded" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# Haiku "no usable answer" rate. server/domain-router.ts (feature domain-router) and
# server/email-triage/summarize.ts (feature email-triage) report op `no-text-block` on
# Sentry's MESSAGE path when a Haiku 5.5 turn has no text block, ends at max_tokens or is
# refused (adaptive thinking spends the same max_tokens budget as the answer). Both callers
# degrade gracefully (the router falls back to its default leader, the summarizer stores a
# neutral summary), so one isolated empty turn is noise. A RUN of them means the effort or
# budget setting no longer fits the model, and that is the signal. Hence a RATE trigger and
# no first-seen/regression/reappeared page.
#
# The emitter uses a constant message per site, so each site is ONE Sentry issue and
# `event_frequency_count` (per issue) counts it correctly. The threshold of 4 events in one
# hour is PROVISIONAL: the sites shipped on 2026-10-08 and no baseline exists. Recalibrate it
# from the first 14 days of data, on or after 2026-10-23 (ADR-053 addendum 2026-10-09; the
# owner is whoever next edits this file or reads an alert email from it). The `feature` list is the
# set of emit sites under server/; test/sentry-no-text-block-alert-op-contract.test.ts
# derives that set by scanning server/ and refuses a rule that omits or adds one.
# `frequency_minutes = 37` is unused elsewhere in the root (Sentry dedups identical rules).
resource "sentry_alert" "haiku_no_text_block_rate" {
  organization      = var.sentry_org
  name              = "haiku-no-text-block-rate"
  enabled           = true
  frequency_minutes = 37
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 4 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "in", value = "domain-router,email-triage" } },
        { tagged_event = { key = "op", match = "eq", value = "no-text-block" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# Approval request nobody answered (#4672, ADR-309). The 5-minute expiry cron
# (server/inngest/functions/cron-approval-expiry.ts) fires the `gate_unanswered` op ONCE per request, 15 minutes after
# it was created while still pending (sweep_approvals() marks `unanswered_flagged_at`, so a request flags at most once).
# The agent has stopped waiting at 5 minutes, so a request this old means the Owner's push/inbox nudge did not land.
# The approval alerts are this one, approval_key_unavailable, approval_vend_unshown, approval_decide_failed and the Art. 17
# anonymise alert: every other approval op is a Sentry event that emails nobody; its rate is the rollout metric reviewed at
# the enabling gate. The op has its own static message (server/approval/ops.ts),
# so the group is one condition; `approval_id` is a row UUID tag, not personal data.
#
# Triggers: the event is a message event with no stack trace, so Sentry groups it by message text and EVERY unanswered
# request lands in the same one issue for its whole life (`approval_id` is a tag, not part of the group). The three
# transition triggers alone would therefore email once for the first request ever and then stay silent while the issue
# is open. `event_frequency_count {1h, 0}` fires on every event, as the sibling alerts (anthropic_credit_exhausted,
# spawn_agent_dead_letter) do. `frequency_minutes = 42` (unused elsewhere in the root) is the per-issue throttle: a
# second unanswered request more than 42 minutes after the previous email emails again; requests inside that window
# share one email. Triggers fire only on an UNRESOLVED issue, so resolve this issue after triage, never archive it.
resource "sentry_alert" "approval_gate_unanswered" {
  organization      = var.sentry_org
  name              = "approval-gate-unanswered"
  enabled           = true
  frequency_minutes = 42
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "approval-queue" } },
        { tagged_event = { key = "op", match = "eq", value = "gate_unanswered" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# (#4672, ADR-309) The approval HMAC key is unavailable: SENTRY_USERID_PEPPER is unset or empty in the container, so
# deriveApprovalHashKey (server/approval/canonical.ts) throws key_unavailable and the gate FAILS CLOSED for every
# approval-gated tool call (no request is created, the agent is told approvals are unavailable). server/approval/ops.ts
# registers it as its own op (`approval-key-unavailable`, ERROR level via reportSilentFallback(null, ...)) so it does not
# disappear into the shared approval-gate-failed group. It is a deploy/config fault, not a user event: while the flag is
# on, a missing pepper blocks every gated action for every workspace until the secret is restored, and the same fault
# during a pepper ROTATION window invalidates live approvals. The op has its own static message, so the group is one
# condition; the filter is `feature` + `op`.
#
# Triggers/actions copy approval_gate_unanswered (re-pages per event: the event is a message event with no stack trace,
# so Sentry groups every occurrence into one issue and the three transition triggers alone would email once and then
# stay silent while the issue is open). Distinct `frequency_minutes = 44` avoids Sentry POST-time exact-duplicate dedup
# (re-verified root-wide and against origin/main: 5,10-43,60-63,120,240,1440-1442 taken). Resolve the issue after the
# pepper is restored, never archive it.
resource "sentry_alert" "approval_key_unavailable" {
  organization      = var.sentry_org
  name              = "approval-key-unavailable"
  enabled           = true
  frequency_minutes = 44
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "approval-queue" } },
        { tagged_event = { key = "op", match = "eq", value = "approval-key-unavailable" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# (#4672) The Art. 17 approval-queue anonymise step failed. server/account-delete.ts saga step 5.16 calls
# anonymise_approval_request (migration 180) and mirrors BOTH failure shapes (an RPC error and a thrown error) as
# feature=account-delete, op=anonymise-approval-request, then ABORTS the deletion with a user-facing "Account deletion
# failed" error. The step is flag-independent (it runs for every account whether or not the approval-queue flag was ever
# on) and fail-closed, so a persistent fault here blocks EVERY account deletion and the data subject is owed their
# erasure. The filter is `feature` + `op` (the op string is unique to this step). Triggers/actions copy
# art17_erasure_incomplete (re-pages per event, because an issue left open must not swallow the next refusal).
# Distinct `frequency_minutes = 43` avoids Sentry POST-time exact-duplicate dedup (taken: 5,10-42,60-63,120,240,1440-1443).
# Resolve the Sentry issue after the sweep, never archive it (an archived issue silences later events).
resource "sentry_alert" "art17_approval_anonymise_failed" {
  organization      = var.sentry_org
  name              = "art17-approval-anonymise-failed"
  enabled           = true
  frequency_minutes = 43
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "account-delete" } },
        { tagged_event = { key = "op", match = "eq", value = "anonymise-approval-request" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# (#12011, PR-C; ADR-319) The founder legal-acceptance card's failure signals. The web card
# (server/legal-acceptance/**, app/api/legal-acceptance/**) emits Sentry events tagged feature=legal-acceptance with an
# `op` of accepted (an accepted row was written; liveness, never paged), decide_rejected (the decide RPC refused;
# `reason` tag), reauth_failed (the email code send or verify failed; provider error class tag), page_read_failed (a
# founder page could not read its rows; not matched by either rule, not paged) or row_without_event (a legal_acceptance
# row with no matching accepted event; reconciliation). Two rules route them, and neither matches the
# feature alone (that would email on every accepted row): test/sentry-legal-acceptance-alert-op-contract.test.ts derives
# the op set from the server source and refuses a rule that omits or adds one.
#
# legal_acceptance_failure_burst: decide_rejected and reauth_failed, 3 events in one hour on one issue. Only a BURST pages:
# one stale hash or one mistyped-code provider error is expected on a card a single founder uses, so the transition
# triggers are deliberately absent. The threshold of 3 in 1h is PROVISIONAL (the card ships behind the approval-queue flag
# and no baseline exists): recalibrate from the first 14 days of data after the flag is enabled. The email is the existing
# approval alerts' route (issue_owners, ActiveMembers fallthrough). `frequency_minutes = 45` is unused elsewhere in the root.
resource "sentry_alert" "legal_acceptance_failure_burst" {
  organization      = var.sentry_org
  name              = "legal-acceptance-failure-burst"
  enabled           = true
  frequency_minutes = 45
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { event_frequency_count = { interval = "1h", value = 3 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "legal-acceptance" } },
        { tagged_event = { key = "op", match = "in", value = "decide_rejected,reauth_failed" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# legal_acceptance_row_without_event: PAGE severity, but INERT until the PR-D verify endpoint exists: nothing emits
# op=row_without_event before then, so this rule cannot fire. A legal_acceptance row exists with no matching op=accepted event, so
# the write path and the observability disagree about a recorded acceptance of a legal text. Any single event matters,
# and the event is a message event with a static message (one Sentry issue for its whole life), so the three transition
# triggers alone would email once and then stay silent while the issue is open; `event_frequency_count {1h, 0}` fires on
# every event, as approval_gate_unanswered does. `frequency_minutes = 46` (unused elsewhere in the root) is the per-issue
# throttle. Resolve the Sentry issue after the row has been reconciled, never archive it (an archived issue fires no trigger).
resource "sentry_alert" "legal_acceptance_row_without_event" {
  organization      = var.sentry_org
  name              = "legal-acceptance-row-without-event"
  enabled           = true
  frequency_minutes = 46
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "legal-acceptance" } },
        { tagged_event = { key = "op", match = "eq", value = "row_without_event" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# (#10914, Ref #8211) The git-data erasure re-drive's paging rules. server/inngest/functions/
# cron-git-data-erasure-redrive.ts (feature=cron-git-data-erasure-redrive, op=git-data-erasure-redrive)
# raises a Sentry ERROR event when the oldest pending erasure whose owner is GONE reaches 20 days
# (tag escalation=20d) and another at 28 days (escalation=28d). Without a rule those are issues in the
# un-routed stream that email nobody, and the privacy policy promises the erasure "will be completed":
# the Art. 12(3) one-month limit (as short as 28 days) could pass with nobody told. This is that rule.
# The 28-day event is the LAST warning, not a margin.
#
# Filter = feature AND the `escalation` tag, with `in` over the two tiers (the `in` match is comma
# separated, as in egress_audit_read_failure). It deliberately does NOT match the feature alone: the
# same feature also emits an info event on each run that claimed a row or found one pending (idle runs
# emit none), the owner_still_exists / live_owner_aged warns and the heartbeat/claim/resolve error ops, none of which is a deadline. Nothing here reads
# GIT_DATA_STORE_ENABLED or any environment: if the ledger write is later gated on that flag, rows (and so
# escalations) simply stop appearing while it is off, and this rule is unchanged. The tags are low-cardinality
# and carry no workspace id (the handler never tags one).
#
# Triggers copy art17_erasure_incomplete (an open issue must not swallow the next escalation): the
# handler re-emits each tier at most hourly per process, and `frequency_minutes = 360` is the per-issue
# action interval, so a persisting escalation re-pages at most every 6 h per tier (about 4 emails a day
# per live issue). Resolve the Sentry issue after the erasure is confirmed, never archive it: an
# archived issue fires no trigger. 360 is used only by this rule in the root (Sentry dedups identical
# rules on action shape + frequency; the other values in use are 5,10-44,60-63,120,240,1440-1442, plus 720 for the
# no-progress rule below).
#
# DEAD-OR-FAILING-CRON GAP, stated so nobody reads this rule as covering it: if the cron stops, no escalation
# event is ever emitted and this rule stays silent; a cron that runs but fails (heartbeat ?status=error, or the
# stage-failure ERROR events) matches neither new rule either, and only the unrouted monitor issue sees it. The liveness cover is the cron's own Sentry monitor
# (sentry_cron_monitor.scheduled_git_data_erasure_redrive), routed into cron_monitor_failure (PR 2 of the README's
# two-PR rule, #10914), so a missed or failed check-in emails.
# The tag literals are pinned against the handler by
# apps/web-platform/test/sentry-git-data-erasure-redrive-alert-op-contract.test.ts.
resource "sentry_alert" "git_data_erasure_redrive_escalation" {
  organization      = var.sentry_org
  name              = "git-data-erasure-redrive-escalation"
  enabled           = true
  frequency_minutes = 360
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "cron-git-data-erasure-redrive" } },
        { tagged_event = { key = "escalation", match = "in", value = "20d,28d" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# (#10914) Fleet-wide refusal, the early warning ahead of the 20-day escalation above: a run drove rows at
# the host and the host confirmed none (reason=no_erasure_progress, a WARNING-level event with the status
# counts in `extra.byStatus`). It is a separate rule so it can be disabled on its own: it also fires during
# a deliberate freeze / rotate window (the runbook says a refusal inside the window simply waits), where the
# right move is to leave it open and resolve it after the unfreeze. Same trigger set and email as the rule
# above; a quieter `frequency_minutes = 720` (at most 2 emails a day per issue) because it is a lead
# indicator, not the deadline. 720 is used only by this rule in the root.
resource "sentry_alert" "git_data_erasure_redrive_no_progress" {
  organization      = var.sentry_org
  name              = "git-data-erasure-redrive-no-progress"
  enabled           = true
  frequency_minutes = 720
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "cron-git-data-erasure-redrive" } },
        { tagged_event = { key = "reason", match = "eq", value = "no_erasure_progress" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# (#10479, ADR-321 items 11 and 12) origin-tls-event: ANY Sentry event tagged feature=origin_tls pages. server/origin-tls.ts is the
# only emitter: op=listen (phase=runtime, reason=unexpected-close, which is FATAL under ORIGIN_TLS_REQUIRED=1 and restarts the
# container; and the rate-limited post-bind server-error report), op=load / op=create (rejected, absent or unbuildable certificate
# material at start), and op=cert_expiry (a warning once per start while under 90 days remain; silent until about 90 days before the 2041 expiry).
# Before this rule nothing paged on any of them: a Sentry event was a pull-based check (ADR-321 R-B).
#
# Filter = the feature tag ALONE, on purpose. An `op`, `phase` or `reason` filter would make a future op (or a renamed tag) silently
# un-paged, which is the class this rule exists to close; the interesting tuples (phase=runtime, reason=unexpected-close) are
# covered by default. The op-contract test derives the feature literal from the emitter and asserts there is no second filter.
#
# Triggers copy legal_acceptance_row_without_event: the events are message events with static messages (few issue groups), so the
# three transition triggers alone would email once and stay silent while the issue is open; `event_frequency_count {1h, 0}` fires on
# every event. `frequency_minutes = 47` (unused elsewhere in the root) is the per-issue throttle, so a deploy that keeps restarting
# under REQUIRED with bad material re-pages at most once every 47 minutes per issue group until it is resolved. Resolve the Sentry
# issue after the cause is fixed, never archive it (an archived issue fires no trigger).
#
# DECLARED in this change; live only after apply-sentry-infra.yml has applied it on merge. A dead :443 that raises NO event
# (docker-proxy or iptables failure) is not covered here: the Better Stack app/app_health monitors and the https LB monitor remain
# the detectors for that (ADR-321 R-B). The REQUIRED fatal paths flush Sentry for up to 2 s before exiting (createExitAfterFlush), so
# the events above are sent before the container restarts; if the 2.25 s hard timer wins, only the pino line in Better Stack remains.
# Pinned against the emitter by apps/web-platform/test/sentry-origin-tls-alert-op-contract.test.ts.
resource "sentry_alert" "origin_tls_event" {
  organization      = var.sentry_org
  name              = "origin-tls-event"
  enabled           = true
  frequency_minutes = 47
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
    { event_frequency_count = { interval = "1h", value = 0 } },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "origin_tls" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── keyward (#13620, ADR-341) ───────────────────────────────────────────────
# keyward releases the git-data LUKS passphrase; it sends its own events (plain envelope fetch, tags component=keyward,
# event, reason, label) and cron-keyward-deploy-watch adds deploy_mismatch / watch_blind / deploy_seen (tags component,
# event, cause).
# Both rules use the EMPTY trigger group so every event re-pages (#13559; the dsar_workspace_source_unavailable shape):
# each release is one more use of the passphrase and each refusal or drift is a fresh fact, and keyward groups them
# per (event, reason, label), so a lifecycle trigger would page once and go quiet. Resolve, never archive.
# Distinct `frequency_minutes` 6 and 7 (free; taken: 5,10-48,60-63,120,240,360,720,1440-1442) avoid Sentry POST-time
# exact-duplicate dedup and keep the throttle short. Contract: test/sentry-keyward-alerts-op-contract.test.ts.
resource "sentry_alert" "keyward_release" {
  organization      = var.sentry_org
  name              = "keyward-release"
  enabled           = true
  frequency_minutes = 6
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "component", match = "eq", value = "keyward" } },
        { tagged_event = { key = "event", match = "in", value = "release,enroll,admin" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# Refusals, clone evidence, an unreachable control object, and the deploy watcher's drift, blind reads, and every
# deployment created since 65 minutes before its scheduled tick (deploy_seen: attended or not; consecutive runs'
# windows overlap however late either starts, so a deploy-read-redeploy inside one hour still pages). The operator's first move on any of these is `keyward-admin lock --lock-key` (apps/keyward/README.md),
# except a deploy_seen the operator just made.
resource "sentry_alert" "keyward_refusal_or_watch" {
  organization      = var.sentry_org
  name              = "keyward-refusal-or-watch"
  enabled           = true
  frequency_minutes = 7
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "component", match = "eq", value = "keyward" } },
        { tagged_event = { key = "event", match = "in", value = "refusal,clone_evidence,control_unreachable,deploy_mismatch,watch_blind,deploy_seen" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── git-data host side of keyward (#13890, slice B-2, ADR-341 amendment 2026-12-14) ─────────────
# The git-data host asks keyward for its LUKS passphrase at every reopen and enrolls at birth. Its rows come
# through git-data-emit (the host emitter, not the Worker), so they carry `stage` and `label`, never
# `component=keyward`, and the two keyward rules above cannot see them. Three rules, split by emission
# cadence (CTO R1, R2):
#   git-data-keyward           a per-boot failure: luks_reopen_fallback (keyward failed, Doppler opened the
#                              volume; class and reason in the message) or keyward_enroll (the birth enroll
#                              failed, so R was never escrowed).
#   git-data-keyward-hygiene   kw_warn=1 on an info row: swap present, keyslots >= 16 (around 29 slots a
#                              correct R cannot open inside OpenGrace), or a prd reopen that found the host
#                              unenrolled (exit 19, D5: after B-2 that means a failed birth enroll or an
#                              unpaired replace, and the single birth page can be lost).
#   git-data-keyward-unpaired  keyward_unpaired_replace, the once-only audit event of an override replace:
#                              no keyward window, or a paired replace past an unreadable Sentry B-3 rule
#                              (b3_rule=unreadable, D-2) (scripts/lib/git-data-keyward-preconditions.sh).
#
# EVERY RULE IS `all(label eq prd, …)`. The rung-2 rehearsal host renders with KEYWARD_LABEL=rehearsal and
# emits the same stages; a rehearsal failure is read from the rehearsal workflow's own evidence step. Rehearsal
# error rows can still reach git-data-boot-fatal (birth stages) and the vendor-default high-priority workflow;
# the rehearsal runbook names both channels. The success rows (luks_reopen_ok, keyward_enroll_ok) are on NO
# stage rule: git_data_boot_fatal has no level condition, and the kw_warn rule is how an info row pages.
#
# TRIGGER: an empty trigger group (`trigger_conditions = []`, #13559), as git_data_boot_fatal: it always fires,
# so a matching row pages unless the same (rule, issue group) paged within `frequency_minutes`. git-data-emit
# sends the caller's message with no fingerprint, and the callers put the stage, class and reason in it, so each
# distinct message is its own issue group: a fallback alternating two classes pages once per class per window.
# A recurring message lands in its already-open group, where a lifecycle trigger would not fire again, and Sentry
# refuses the old `event_frequency_count {1h, 0}` trigger on any write (Guard 5). Resolve each open issue, never
# archive (an archived issue fires no trigger).
# FREQUENCIES 50, 9 and 8 are free in this root (taken: 5-7, 10-49, 60-63, 120, 240, 360, 720, 1440-1442) and
# distinct, so Sentry's POST-time duplicate dedup (action shape + frequency) never merges two of them.
# Contract: test/sentry-git-data-keyward-op-contract.test.ts (stage sets derived from the three emitters).
resource "sentry_alert" "git_data_keyward" {
  organization      = var.sentry_org
  name              = "git-data-keyward"
  enabled           = true
  frequency_minutes = 50
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "label", match = "eq", value = "prd" } },
        { tagged_event = { key = "stage", match = "in", value = "luks_reopen_fallback,keyward_enroll" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# kw_warn=1 is set by the emitters only (git-data-luks-reopen.sh on the reopen row; keyward-enroll.sh on the
# keyward_enroll_ok row, which carries the swap check at birth because a birth has no reopen row). The level of
# those rows stays info; this rule is what makes them page, prd only.
resource "sentry_alert" "git_data_keyward_hygiene" {
  organization      = var.sentry_org
  name              = "git-data-keyward-hygiene"
  enabled           = true
  frequency_minutes = 9
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "label", match = "eq", value = "prd" } },
        { tagged_event = { key = "kw_warn", match = "eq", value = "1" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# A once-only audit event (CTO R1): a git-data replace that ran with `unpaired_replace=true` because keyward was
# unreachable. It falls back to the pre-B-2 Doppler posture and resets slice C's 14-day clock (CPO N1). Kept off
# git-data-keyward so a per-boot signal's throttle can never swallow it. The CI emitter (the preconditions lib)
# also writes a Better Stack row and, when a sink fails, an UNAUDITED annotation (D3a: no GitHub-issue sink).
# The same stage carries a b3_rule=unreadable bypass (D-2). The runbook routes this stage to breach triage
# (knowledge-base/legal/breach-register.md).
resource "sentry_alert" "git_data_keyward_unpaired" {
  organization      = var.sentry_org
  name              = "git-data-keyward-unpaired"
  enabled           = true
  frequency_minutes = 8
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "stage", match = "eq", value = "keyward_unpaired_replace" } },
        { tagged_event = { key = "label", match = "eq", value = "prd" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# Beta Tester application intake (/api/apply, Segment B, ADR-345). A founder who submits the
# soleur.ai/pricing/ form and lands on /apply/error/ has lost their application with no other
# trace, so the three ops on that path page: op=insert (the beta_applications write failed),
# op=handler (an unexpected throw in the route), op=validate (a parse or allow-list rejection:
# a static reason plus the contract field NAME, never the value). All three pass `null` as the
# first argument (#8629), so their feature/op tags survive. op=origin and op=honeypot stay OUT:
# op=origin passes an Error (pino-mirror would strip the tags) and both are bot-shaped traffic
# with no burst rule; they remain searchable in Sentry. Emitters: app/api/apply/apply.ts and
# app/api/apply/route.ts. Contract: test/sentry-beta-apply-alert-op-contract.test.ts.
# Lifecycle triggers under `any-short`, as chat_message_save_failure: a new failure class pages
# once, and re-pages when it comes back after the issue is resolved. UNUSED frequency_minutes=49.
resource "sentry_alert" "beta_apply_failure" {
  organization      = var.sentry_org
  name              = "beta-apply-failure"
  enabled           = true
  frequency_minutes = 49
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "beta-apply" } },
        { tagged_event = { key = "op", match = "in", value = "insert,handler,validate" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# ── credential broker (#11637 PR-3b2 + PR-3c, CTO G9 / T5, #13946 item 6) ─────
# Four rules beside their emitters, each with the EMPTY trigger group (#13559; the keyward shape): every matching event
# pages, throttled per issue by `frequency_minutes`. A lifecycle-only trigger group would let an open issue swallow every
# later event, and every emitter below fingerprints its events so each discriminator is its own issue. Resolve, never
# archive. Distinct `frequency_minutes` 51, 52, 53 and 54 (free root-wide; taken: 5-50,60-63,120,180,240,360,720,1440-1442)
# avoid Sentry POST-time exact-duplicate dedup. Triage: knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md.
# The flag (FLAG_CREDENTIAL_BROKER) ships off, so none of the four can fire until it is turned on.
#
# credential-vend-refused: `reportVendRefusal` (server/credential-broker/vend-audit.ts), the warning event
# "credential-vend refused". By CLO B-4 it carries exactly two tags, `reason` and `subreason`, and no feature/op, so
# the groups filter on those two alone (the op-contract test censuses the server tree for another emitter tagging an
# alerted reason literal). Fingerprint ["credential-vend-refused", reason, subreason or "none"]. Five disjoint groups:
#   (a)  reason in approval-unavailable,internal
#   (b1) consume-failed with subreason in the `rpc_error` list GENERATED from VEND_RPC_CODES (bare `rpc_error` plus
#        `rpc_error:<code>` per code; the op-contract test derives it from the code and fails on any difference)
#   (b2) consume-failed with subreason unknown
#   (c)  flag-off with subreason read-failed (the flag read failed and was treated as off)
#   (d)  invalid-action with subreason default-branch-unknown (#14893: every push of that session is refused)
# Every other refusal (no-approval, pending, cap, denied-recently, a consume rejection such as expired, a push to a ref the
# broker never writes) is the system
# working and pages nobody (AC-A28). The emitter also debounces one event per (reason, subreason) per 10 minutes per
# process, under this rule's 52-minute per-issue throttle. Contract: test/sentry-credential-vend-refused-alert-op-contract.test.ts.
resource "sentry_alert" "credential_vend_refused" {
  organization      = var.sentry_org
  name              = "credential-vend-refused"
  enabled           = true
  frequency_minutes = 52
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "reason", match = "in", value = "approval-unavailable,internal" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "reason", match = "eq", value = "consume-failed" } },
        { tagged_event = { key = "subreason", match = "in", value = "rpc_error,rpc_error:57014,rpc_error:57P01,rpc_error:57P03,rpc_error:08006,rpc_error:42501,rpc_error:42883,rpc_error:40001,rpc_error:40P01,rpc_error:53300,rpc_error:55P03,rpc_error:PGRST000,rpc_error:PGRST001,rpc_error:PGRST002,rpc_error:PGRST003,rpc_error:PGRST202,rpc_error:PGRST301,rpc_error:PGRST303,rpc_error:bad_payload" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "reason", match = "eq", value = "consume-failed" } },
        { tagged_event = { key = "subreason", match = "eq", value = "unknown" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "reason", match = "eq", value = "flag-off" } },
        { tagged_event = { key = "subreason", match = "eq", value = "read-failed" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "reason", match = "eq", value = "invalid-action" } },
        { tagged_event = { key = "subreason", match = "eq", value = "default-branch-unknown" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# approval-vend-unshown: APPROVAL_OPS.vendUnshown (server/approval/ops.ts), warn level, sent when an Owner's approve of a
# credential vend request was refused (AP409) because the card or landing page did not show the current request. The op
# sets `fingerprintBy: "approvalId"`, so the event's fingerprint is ["approval-vend-unshown", approvalId]: one issue per
# row, and each new row pages (counted per row). Filter: the approval-queue feature plus the op.
# Contract: test/sentry-approval-vend-unshown-alert-op-contract.test.ts.
resource "sentry_alert" "approval_vend_unshown" {
  organization      = var.sentry_org
  name              = "approval-vend-unshown"
  enabled           = true
  frequency_minutes = 53
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "approval-queue" } },
        { tagged_event = { key = "op", match = "eq", value = "approval-vend-unshown" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# (#14596) An Owner's decision was not confirmed, or the server failed to record it. Three reports:
#   approval-decide-client-failed  sent by the browser (lib/approval-decide-client.ts): no usable answer from the decide
#                                  route, with one closed reason in the message. A decision reported here can still have been
#                                  recorded. Silent until the browser SDK starts in the production build (#14616)
#   approval-decide-failed         sent by the server (server/approval/ops.ts): the RPC failed
#   approval-decide-refused        sent by the server, only with refusal=privilege: the call itself was refused (a lost grant
#                                  would stop every Owner)
# A failed revoke matters most: the approval then stays usable until it expires, and only the Owner who clicked sees it.
# approval-decide-refused with refusal=rpc_refused is not here: one user can cause it with made-up ids. The two refusals are
# separate Sentry issues (server/approval/ops.ts, `fingerprintBy`), so that noise can be archived without silencing this rule.
# Resolve an issue of this rule after triage, never archive it: an archived issue fires no trigger.
#
# Empty trigger group: it pages on every matching event, throttled per issue by `frequency_minutes = 57` (unused elsewhere
# in the root). No threshold on purpose: Sentry refuses the native one on create (README.md, #13559), and the browser client
# drops an event that equals the one before it, so a count would run short.
resource "sentry_alert" "approval_decide_failed" {
  organization      = var.sentry_org
  name              = "approval-decide-failed"
  enabled           = true
  frequency_minutes = 57
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "approval-queue" } },
        { tagged_event = { key = "op", match = "in", value = "approval-decide-client-failed,approval-decide-failed" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "approval-queue" } },
        { tagged_event = { key = "op", match = "eq", value = "approval-decide-refused" } },
        { tagged_event = { key = "refusal", match = "eq", value = "privilege" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# egress-chain-dead: `markChainDead` (server/egress-chain.ts), error level, sent when a LIVE credential chain stopped
# (F3: never for a chain being disposed). Tag `stage` is which process ended or stopped answering (probe-timeout,
# hook-exit, injector-exit, forwarder-exit, route-latched: the forwarder latched its inject route); fingerprint
# ["egress-chain-dead", stage], one issue per stage. The filter
# is feature + op, never stage, so a new stage cannot go dark. A token reaching its one-hour expiry is a normal end
# (cause token-expiry), not this event. Contract: test/sentry-egress-chain-dead-alert-op-contract.test.ts.
resource "sentry_alert" "egress_chain_dead" {
  organization      = var.sentry_org
  name              = "egress-chain-dead"
  enabled           = true
  frequency_minutes = 51
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "egress-chain" } },
        { tagged_event = { key = "op", match = "eq", value = "egress-chain-dead" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# egress-chain-refused: `reportEgressChainRefused` (server/egress-chain.ts), error level, sent when a cold-dispatched
# session whose broker flag is on got no chain (F2; #13946 item 6, CTO T5). Tag `stage` is the refusal stage; fingerprint
# ["egress-chain-refused", stage], one issue per stage so non-paging `b1-refused` cannot starve the `mint-failed` or
# `spawn-failed` throttle. Only `mint-failed` and `spawn-failed` page; `b1-refused` reaches Sentry without paging, and
# `scope-empty`, `web-off`, and `flag-unreadable` are pino info lines only. UNUSED frequency_minutes=54.
# Contract: test/sentry-egress-chain-refused-alert-op-contract.test.ts.
resource "sentry_alert" "egress_chain_refused" {
  organization      = var.sentry_org
  name              = "egress-chain-refused"
  enabled           = true
  frequency_minutes = 54
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "egress-chain" } },
        { tagged_event = { key = "op", match = "eq", value = "chain-refused" } },
        { tagged_event = { key = "stage", match = "in", value = "mint-failed,spawn-failed" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# egress-chain-flag-unreadable: `reportBrokerFlagUnreadable` (server/credential-broker/b1-seam.ts), error level, sent
# when a cold-dispatch flag read fails or falls back while `FLAG_CREDENTIAL_BROKER=1`, or at boot via
# `verifyBrokerMirrorBootPosture` when `FLAG_CREDENTIAL_BROKER=1` and no Flagsmith client is configured (#13946 D1,
# CPO P6-a, CTO-4). Tag `mirror = 1` restricts paging to mirror-1 outages (mirror-0 warnings never page). Empty trigger
# group (`trigger_conditions = []`, Guard 5 / #13559); throttled per (mirror, subreason) issue by UNUSED
# frequency_minutes=55.
# Contract: test/sentry-egress-chain-flag-unreadable-alert-op-contract.test.ts.
resource "sentry_alert" "egress_chain_flag_unreadable" {
  organization      = var.sentry_org
  name              = "egress-chain-flag-unreadable"
  enabled           = true
  frequency_minutes = 55
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "egress-chain" } },
        { tagged_event = { key = "op", match = "eq", value = "flag-unreadable" } },
        { tagged_event = { key = "mirror", match = "eq", value = "1" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# repo-setup-caller-write-indeterminate (#14379, Ref #13980): pages when a GitHub or membership fault
# makes the repo-setup / repo-install / repo-detect binding check indeterminate (caller receives 503
# Retry-After: 30, or uniform 403 on covered-probe faults). Emitted through `INDETERMINATE_REPORT` in
# `server/repo-connect-responses.ts`. Measured 2026-12-25 (7 days post-#14353 deploy): 0 events over 14d
# in Sentry Discover and 0 rows over 168h in Better Stack. Empty trigger group (`trigger_conditions = []`,
# Guard 5 / #13559; see #13563 to restore a count threshold > 1 once action-filter `event_frequency_count`
# is projected); throttled per issue by UNUSED frequency_minutes = 58.
# Contract: test/sentry-repo-indeterminate-alert-op-contract.test.ts.
resource "sentry_alert" "repo_setup_caller_write_indeterminate" {
  organization      = var.sentry_org
  name              = "repo-setup-caller-write-indeterminate"
  enabled           = true
  frequency_minutes = 58
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "in", value = "repo-setup,repo-install,repo-detect" } },
        { tagged_event = { key = "op", match = "eq", value = "caller-write-indeterminate" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# repo-create-caller-create-indeterminate (#14379, Ref #13980): pages when a GitHub fault makes the
# Start Fresh repo-create check indeterminate (caller receives 503 Retry-After: 30). Emitted through
# `INDETERMINATE_REPORT.create` in `server/repo-connect-responses.ts`. Measured 2026-12-25 (7 days
# post-#14353 deploy): 0 events over 14d in Sentry Discover and 0 rows over 168h in Better Stack. Empty
# trigger group (`trigger_conditions = []`, Guard 5 / #13559; see #13563 to restore a count threshold > 1
# once action-filter `event_frequency_count` is projected); throttled per issue by UNUSED
# frequency_minutes = 59.
# Contract: test/sentry-repo-indeterminate-alert-op-contract.test.ts.
resource "sentry_alert" "repo_create_caller_create_indeterminate" {
  organization      = var.sentry_org
  name              = "repo-create-caller-create-indeterminate"
  enabled           = true
  frequency_minutes = 59
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "repo-create" } },
        { tagged_event = { key = "op", match = "eq", value = "caller-create-indeterminate" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# repo-binding-recheck (#14378, Ref #13980): notification layer for the daily read-only
# repo-binding re-verification cron (`server/inngest/functions/cron-repo-binding-recheck.ts`),
# mirroring `workspace_sync_health` (#4882). Routes all counts-only signals emitted under
# `feature = "repo-binding-recheck"` (`op` in {recheck-failed, bindings-failed,
# bindings-indeterminate}) to issue owners so binding drift or probe failures never sit silent
# in Sentry (Step 3 deliberately checks in ok:true when status === "ok" even if fail > 0).
# Empty trigger group (`trigger_conditions = []`, Guard 5 / #13559); throttled per issue by
# UNUSED frequency_minutes = 64.
# Contract: test/sentry-repo-indeterminate-alert-op-contract.test.ts.
resource "sentry_alert" "repo_binding_recheck" {
  organization      = var.sentry_org
  name              = "repo-binding-recheck"
  enabled           = true
  frequency_minutes = 64
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "repo-binding-recheck" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# bastion_tunnel_connector_warning (#12868 PR 1): the bastion's cloudflared connector did not start, started without a
# web host it should reach, or has no connector id. The boot goes on, so the host reads READY and nothing else reports it.
# These five stages are failure-only, so every matching event may page (an empty trigger; Sentry refuses
# event_frequency_count there, README "Trigger conditions Sentry accepts"). NEVER list `tunnel_connector` or
# `tunnel_origin_probe`: both are info events of a healthy boot. It pages (ActiveMembers) because deploys and SSH use this
# tunnel (CTO ruling 2026-12-29). frequency_minutes 65 is used by no other rule
# (sentry-bastion-tunnel-connector-alert-op-contract.test.ts checks it).
resource "sentry_alert" "bastion_tunnel_connector_warning" {
  organization      = var.sentry_org
  name              = "bastion tunnel connector: start warning"
  enabled           = true
  frequency_minutes = 65
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "any-short"
      conditions = [
        { tagged_event = { key = "stage", match = "in", value = "tunnel_connector_install,tunnel_connector_probe,tunnel_connector_start,tunnel_connector_id,tunnel_connector_degraded" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# installation-token-scope-mismatch (#12668): GitHub answered a read-only token request with a level above read or with no levels, or
# named another repository; or it answered a write request for one repository (#14893: `pull_requests: write` of the web pull request
# tool, or that with `contents: write` of the merge tool) with a level that was not asked for. Extra permission names at read are accepted and raise no event. `generateInstallationToken` (server/github-app.ts) then asks GitHub to revoke the token and gives the caller none, so nobody
# holds it, but GitHub did not do what the read-only shell token relies on. Tag `cause`: permissions_missing, level_not_read,
# level_not_asked or repository_mismatch. No event is expected, so any event pages. Empty trigger group (`trigger_conditions = []`,
# Guard 5 / #13559): a lifecycle trigger would let an open issue swallow later events. Throttled per issue by UNUSED
# frequency_minutes = 66.
# Contract: test/sentry-installation-token-alert-op-contract.test.ts. Triage: README.md.
resource "sentry_alert" "installation_token_scope_mismatch" {
  organization      = var.sentry_org
  name              = "installation-token-scope-mismatch"
  enabled           = true
  frequency_minutes = 66
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "github-app" } },
        { tagged_event = { key = "op", match = "eq", value = "installation-token-scope-mismatch" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}

# mint-gh-token-refused (#12668): GitHub refused the shell token of a web conversation with 422, so `gh` and git are dead in
# that conversation. 422 means that the installation did not accept one of the six read permissions, or that the connected
# repository was renamed or deselected: neither passes by itself. The other statuses have no rule (server/cc-dispatcher.ts
# reports each one as its own Sentry issue). Empty trigger group (`trigger_conditions = []`, Guard 5 / #13559); at most one
# email a day per issue by UNUSED frequency_minutes = 1443, because one such repository fails at every conversation start.
# Contract: test/sentry-installation-token-alert-op-contract.test.ts. Triage: README.md.
resource "sentry_alert" "mint_gh_token_refused" {
  organization      = var.sentry_org
  name              = "mint-gh-token-refused"
  enabled           = true
  frequency_minutes = 1443
  monitor_ids       = [data.sentry_project_issue_stream_monitor.web_platform.id]

  trigger_conditions = []

  action_filters = [
    {
      logic_type = "all"
      conditions = [
        { tagged_event = { key = "feature", match = "eq", value = "cc-dispatcher" } },
        { tagged_event = { key = "op", match = "eq", value = "mint-gh-token" } },
        { tagged_event = { key = "status", match = "eq", value = "422" } },
      ]
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}
