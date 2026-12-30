#!/usr/bin/env bash
# Follow-through for the injector re-pin (Ref #14436, Ref #13946): the daily injector watch must page someone.
#
# Its Sentry monitor `scheduled_egress_injector_watch` starts in `local.cron_monitor_alert_unrouted`. A route added while the
# monitor is failing never fires for that failure, so the alert pull request waits for a scheduled check-in that reads ok.
# This probe says when that pull request is due and closes the tracker once the route is on main.
#
# It runs only while an open issue with the label `follow-through` carries this directive (file it right after #14883 merges).
# Paste it without the `# `, at the start of the line and outside a code fence, or the sweeper does not see it
# (knowledge-base/engineering/operations/runbooks/followthrough-convention.md):
#   <!-- soleur:followthrough
#   script=scripts/followthroughs/injector-watch-routing-14436.sh
#   earliest=<the day after the merge>T00:00:00Z
#   secrets=GH_TOKEN
#   -->
#
# Exit semantics (sweep-followthroughs.sh contract):
#   0 = PASS       the route is in the checked-out file (listed in monitor_ids, gone from the unrouted map). The sweeper checks
#                  out main. The Terraform apply is not read.
#   2 = NOT YET    no route, and the newest finished scheduled run did not succeed
#   3 = CANNOT ESTABLISH  no token, gh failed, no finished scheduled run, or the file does not name the monitor exactly once
#   5 = ACTION REQUIRED   the newest finished scheduled run succeeded and the route is still missing: open the alert pull request
#  78 = REFUSED    running under `set -x` with a live GH_TOKEN (#7797)
#
# Required env: GH_TOKEN with actions:read (the directive's secrets= clause).
# RETIREMENT: this file, its .test.sh, the run_suite line in scripts/test-all.sh, and one row each in
# scripts/suite-shard-legs.tsv and scripts/suite-durations.tsv, and step 4 of "Move the pin" in the rebuild runbook.
set -uo pipefail

case "$-" in
  *x*)
    if [ -n "${GH_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

readonly REPO="jikig-ai/soleur"
TF="$(dirname "${BASH_SOURCE[0]}")/../../apps/web-platform/infra/sentry/cron-monitor-alerts.tf"
readonly TF
readonly WORKFLOW="scheduled-egress-injector-watch.yml"
readonly MONITOR="scheduled_egress_injector_watch"

cannot() { echo "CANNOT ESTABLISH: $1" >&2; exit 3; }

[[ -n "${GH_TOKEN:-}" ]] || cannot "GH_TOKEN not set"

# A map line and a list line have different shapes, and a comment has neither. The parity test
# (sentry-cron-monitor-routing-parity.test.ts) holds every monitor to one of the two places.
in_map=$(grep -cE "^[[:space:]]*${MONITOR}[[:space:]]*=" "$TF")
in_list=$(grep -cE "^[[:space:]]*sentry_cron_monitor\.${MONITOR}\.id,?[[:space:]]*$" "$TF")
case "${in_map}/${in_list}" in
  0/1) echo "PASS: ${MONITOR} is listed in monitor_ids; the apply of cron-monitor-alerts.tf is not read here"; exit 0 ;;
  1/0) ;;
  *) cannot "${MONITOR} appears ${in_map} time(s) in the unrouted map and ${in_list} in monitor_ids" ;;
esac

run=$(gh api "repos/${REPO}/actions/workflows/${WORKFLOW}/runs?event=schedule&branch=main&status=completed&per_page=1" \
  --jq '.workflow_runs[0] | "\(.conclusion) \(.html_url)"' 2>&1) || { run="${run//[$'\r\n']/ }"; cannot "reading the runs of ${WORKFLOW} failed: ${run:0:300}"; }
# gh may print a notice next to the answer.
run=$(grep -E '^[a-z_]+ https://[^ ]+$' <<<"$run")
case "$run" in
  "success https://"*)
    # The run's Sentry check-in step may fail without failing the run, so the monitor itself is not known to be ok.
    echo "ACTION REQUIRED: the last scheduled injector watch run succeeded (${run#success }) and ${MONITOR} is not routed. Confirm that the newest check-in of the Sentry monitor reads ok (scripts/followthroughs/community-monitor-checkin-soak-5728.sh shows the API call), then open the alert pull request: 'the two-PR rule' in apps/web-platform/infra/sentry/README.md."
    exit 5 ;;
  *" https://"*)
    echo "NOT YET: the last scheduled injector watch ended ${run%% *} (${run#* }); the route waits for one that reads ok"
    exit 2 ;;
  *) cannot "no finished scheduled run of ${WORKFLOW} on main" ;;
esac
