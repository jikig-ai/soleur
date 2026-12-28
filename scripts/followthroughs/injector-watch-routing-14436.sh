#!/usr/bin/env bash
# Follow-through for the injector re-pin (Ref #14436, Ref #13946): the daily injector watch must page someone.
#
# Its Sentry monitor `scheduled_egress_injector_watch` starts in `local.cron_monitor_alert_unrouted`. A route added while the
# monitor is failing never fires for that failure, so the alert pull request waits for a scheduled check-in that reads ok.
# This probe says when that pull request is due and closes the tracker once the route is on main.
#
# Exit semantics (sweep-followthroughs.sh contract):
#   0 = PASS       main routes the monitor (listed in monitor_ids, gone from the unrouted map)
#   1 = FAIL       the newest finished scheduled watch run succeeded and the route is still missing: open the alert pull request
#   2 = NOT YET    no route, and the newest finished scheduled run did not succeed
#   3 = CANNOT ESTABLISH  no token, gh failed, or the file does not have the expected shape
#  78 = REFUSED    running under `set -x` with a live GH_TOKEN (#7797)
#
# Required env: GH_TOKEN with contents:read and actions:read (the directive's secrets= clause).
# RETIREMENT: this file, its .test.sh, the run_suite line in scripts/test-all.sh, and one row each in
# scripts/suite-shard-legs.tsv and scripts/suite-durations.tsv.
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
readonly TF="apps/web-platform/infra/sentry/cron-monitor-alerts.tf"
readonly WORKFLOW="scheduled-egress-injector-watch.yml"
readonly MONITOR="scheduled_egress_injector_watch"

cannot() { echo "CANNOT ESTABLISH: $1" >&2; exit 3; }

[[ -n "${GH_TOKEN:-}" ]] || cannot "GH_TOKEN not set"

raw=$(gh api "repos/${REPO}/contents/${TF}?ref=main" --jq '.content' 2>/dev/null) || cannot "reading ${TF} on main failed"
body=$(printf '%s' "$raw" | base64 -d 2>/dev/null) || cannot "${TF} did not decode"

# Each block is read by its own opening line, so a comment that names the monitor counts for neither.
unrouted=$(awk '/^  cron_monitor_alert_unrouted = \{/{on=1; next} on && /^  \}/{exit} on' <<<"$body")
routed=$(awk '/^resource "sentry_alert" "cron_monitor_failure" \{/{res=1} res && /^  monitor_ids = \[/{on=1; next} on && /^  \]/{exit} on' <<<"$body")
[[ -n "$unrouted" && -n "$routed" ]] || cannot "${TF} has no unrouted map or no cron_monitor_failure monitor_ids list"

in_map=$(grep -cE "^[[:space:]]*${MONITOR}[[:space:]]*=" <<<"$unrouted")
in_list=$(grep -cE "^[[:space:]]*sentry_cron_monitor\.${MONITOR}\.id,?[[:space:]]*$" <<<"$routed")
case "${in_map}/${in_list}" in
  0/1) echo "PASS: ${MONITOR} is routed on main"; exit 0 ;;
  1/0) ;;
  *) cannot "${MONITOR} appears ${in_map} time(s) in the unrouted map and ${in_list} in monitor_ids" ;;
esac

run=$(gh api "repos/${REPO}/actions/workflows/${WORKFLOW}/runs?event=schedule&branch=main&status=completed&per_page=1" \
  --jq '.workflow_runs[0] | "\(.conclusion) \(.html_url)"' 2>/dev/null) || cannot "reading the runs of ${WORKFLOW} failed"
case "$run" in
  "success https://"*)
    echo "FAIL: the last scheduled injector watch read ok (${run#success }) and ${MONITOR} is not routed. Open the alert pull request now, while the monitor is ok."
    exit 1 ;;
  [a-z]*" https://"*)
    echo "NOT YET: the last scheduled injector watch ended ${run%% *} (${run#* }); the route waits for one that reads ok"
    exit 2 ;;
  *) cannot "no finished scheduled run of ${WORKFLOW} on main" ;;
esac
