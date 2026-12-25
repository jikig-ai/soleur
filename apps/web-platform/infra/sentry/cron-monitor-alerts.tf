# Email route for Sentry cron-monitor failures (#8630).
#
# Every `sentry_cron_monitor` in this root (cron-monitors.tf today) opens a Sentry
# issue when a check-in is missed or fails. Before this file no alert workflow was
# bound to any cron detector, so those issues emailed nobody. This one
# `sentry_alert` binds every declared cron monitor and emails the org.
#
# ROUTING RULE (Guard 1, test/server/inngest/sentry-cron-monitor-routing-parity.test.ts):
# each declared cron monitor is EITHER an element of the alert's id list below
# (as `sentry_cron_monitor.<label>.id`) OR a key of the unrouted map in `locals`
# with a "<reason> (#N)" value -- never both, never neither. Derive the list, never
# hand-type it:
#   grep -hoE '^resource "sentry_cron_monitor" "[a-z0-9_]+"' apps/web-platform/infra/sentry/*.tf | awk -F'"' '{print $4}' | LC_ALL=C sort
#
# TWO-PR RULE (add AND remove): see this root's README.
#
# TRIGGERS. The cron occurrence fingerprint is `crons:{monitor_env.id}`, so each
# monitor environment is ONE issue group for its whole life:
#   - first_seen_event: its first incident.
#   - regression_event: each failure after a recovery.
#   - reappeared_event: an issue archived "until escalating" escalates, i.e. the
#     cron failed again after the operator archived it (without it, archiving
#     would silence the monitor for good).
# frequency_minutes = 1441 throttles actions per group: a flapping monitor emails
# at most once per ~24 h. 1441, not 1440, follows this root's unique-frequency
# convention (issue-alerts.tf comments record a POST-time dedup keyed on action
# shape + frequency); anthropic_credit_exhausted holds 1440 with the same email
# action. Whether the workflows endpoint dedups at all is unmeasured: two groups of
# three live rules already share such a key.
# No event-frequency-count re-page, deliberately (ADR-031 #8630 amendment): a
# persistent failure emails once, at its start. The provider hard-codes
# `any-short` for the triggers, so any single one fires.
#
# Cron issues have no owners, so `issue_owners` always falls through to
# ActiveMembers (every active org member). `environment` stays unset, the root's
# convention: heartbeats post no environment, so every monitor env is `production`.
#
# Long form: ADR-031 (knowledge-base/engineering/architecture/decisions/ADR-031-sentry-as-iac.md),
# #8630 amendment.

locals {
  # label => "<reason> (#<issue>)". Declared-unrouted cron monitors.
  # Not read by any resource: it is the reviewed record Guard 1 checks against.
  cron_monitor_alert_unrouted = {
    # #6931 — the web-2 soak-marker job's liveness monitor, added under the two-PR rule: the in-run
    # ci/luks-verify-web2 GitHub issue is the primary channel; route this after its first measured check-in.
    workspaces_luks_verify_web2 = "in-run ci/luks-verify-web2 GitHub issue is the primary channel; route after the first measured check-in (#9372)"
    # #10390 WS1 — the Better Stack incident mirror's liveness monitor, added under the two-PR rule:
    # the mirror's own [ci/betterstack-incident] issues are the primary channel; route after the
    # first measured check-in.
    scheduled_betterstack_incident_mirror = "the mirror's own ci/betterstack-incident GitHub issues are the primary channel; route after the first measured check-in (#10390)"
    # #11631 — the dead-man heartbeat feeder's liveness monitor, added under the two-PR rule: the Better Stack
    # heartbeats (soleur-luks-monitor-host-timer-prd, soleur-claude-cost-capture-prd) are the paging surface and
    # time out when the feeder goes dark; route this after three measured check-ins (tracked on #11672).
    scheduled_deadman_heartbeat_feeder = "the Better Stack heartbeats are the paging surface; route after three measured check-ins (tracked on #11672)"
    # #13620 — the keyward deploy watcher's liveness monitor, added under the two-PR rule: its findings page through
    # sentry_alert.keyward_refusal_or_watch; route this after its first apply.
    cron_keyward_deploy_watch = "route after first apply (#13620)"
    # #13890 — keyward slice B-2's watcher (scheduled-keyward-host-watch.yml: bump watch plus the D2 live chain
    # probe), added under the two-PR rule; the move into monitor_ids rides the B-2 evidence PR (a named row in the
    # B-2 tracking issue #14171; #13890 closes with the merge).
    scheduled_keyward_host_watch = "route after first apply (#14171)"
    # #13946 (#11637 PR-3d3b Part 1) — Obligations 9 & 11 daily egress-injector watch
    # (scheduled-egress-injector-watch.yml), added under the two-PR rule; PR 2 moves it
    # into monitor_ids and regenerates alert-reference.json after first apply.
    scheduled_egress_injector_watch = "route after first apply (#13946)"
    # #14378 (Ref #13980) — daily read-only repo-binding re-verification cron
    # (cron-repo-binding-recheck.ts), added under the two-PR rule; #14378 closes
    # with PR 1, so PR 2 (moving it into monitor_ids and regenerating
    # alert-reference.json after first apply) tracks on open parent #13980.
    cron_repo_binding_recheck = "route after first apply (#13980)"
  }
}

resource "sentry_alert" "cron_monitor_failure" {
  organization      = var.sentry_org
  name              = "cron-monitor-failure"
  enabled           = true
  frequency_minutes = 1441
  # ONE element per declared sentry_cron_monitor, minus the unrouted map, sorted.
  monitor_ids = [
    sentry_cron_monitor.cron_egress_resolve.id,
    sentry_cron_monitor.cron_email_ingress_probe.id,
    sentry_cron_monitor.cron_kb_template_health.id,
    sentry_cron_monitor.cron_workspace_sync_health.id,
    sentry_cron_monitor.image_cve_scan.id,
    sentry_cron_monitor.main_health_monitor.id,
    sentry_cron_monitor.scheduled_agent_spawn_stale_settle.id,
    sentry_cron_monitor.scheduled_anthropic_credit_probe.id,
    sentry_cron_monitor.scheduled_approval_expiry.id,
    sentry_cron_monitor.scheduled_git_data_erasure_redrive.id,
    sentry_cron_monitor.scheduled_github_app_drift_guard.id,
    sentry_cron_monitor.scheduled_heartbeat_reconcile.id,
    sentry_cron_monitor.scheduled_inngest_cron_watchdog.id,
    sentry_cron_monitor.scheduled_inngest_health.id,
    sentry_cron_monitor.scheduled_inngest_probe_heartbeat.id,
    sentry_cron_monitor.scheduled_marketplace_drift.id,
    sentry_cron_monitor.scheduled_membership_health.id,
    sentry_cron_monitor.scheduled_merge_queue_stall_dispatch.id,
    sentry_cron_monitor.scheduled_oauth_probe.id,
    sentry_cron_monitor.scheduled_realtime_probe.id,
    sentry_cron_monitor.scheduled_sentry_alert_drift.id,
    sentry_cron_monitor.scheduled_supabase_watchdog.id,
    sentry_cron_monitor.scheduled_terraform_drift.id,
    sentry_cron_monitor.workspaces_luks_verify.id,
    sentry_cron_monitor.zot_restart_loop_alarm.id,
  ]

  trigger_conditions = [
    { first_seen_event = {} },
    { reappeared_event = {} },
    { regression_event = {} },
  ]

  action_filters = [
    {
      logic_type = "all"
      conditions = []
      actions = [
        { email = { target_type = "issue_owners", fallthrough_type = "ActiveMembers" } },
      ]
    },
  ]

  lifecycle {
    ignore_changes = [environment]
  }
}
