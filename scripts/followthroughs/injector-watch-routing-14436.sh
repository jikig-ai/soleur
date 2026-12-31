#!/usr/bin/env bash
# Follow-through for #14995 (Ref #14436, Ref #13946): the two Sentry monitors of the daily injector watch must email someone.
#
#   scheduled_egress_injector_watch      red for any problem of the run; its route is declared since #15034
#   scheduled_egress_injector_findings   red for a critical finding with a fix, an open advisory or an unmeasured day; its route is
#                                        declared by the second pull request of #14995 (two-PR rule)
# A route added while a monitor is failing never fires for that failure, so the second alert pull request waits for a scheduled
# check-in that reads ok. This probe says when that pull request is due. It closes the tracker once both routes are on main and
# the findings monitor's newest check-in reads ok: the file proves that the route is there, not that it could fire.
#
# It runs only while an open issue with the label `follow-through` carries this directive. Paste it without the `# `, at the
# start of the line and outside a code fence, or the sweeper does not see it
# (knowledge-base/engineering/operations/runbooks/followthrough-convention.md):
#   <!-- soleur:followthrough
#   script=scripts/followthroughs/injector-watch-routing-14436.sh
#   earliest=<the day after the merge>T00:00:00Z
#   secrets=SENTRY_ACTIONS_RO_TOKEN
#   -->
#
# Exit semantics (sweep-followthroughs.sh contract):
#   0 = PASS       both routes are in the checked-out file (listed in monitor_ids, gone from the unrouted map), and the newest
#                  check-in of the findings monitor reads ok. The Terraform apply is not read. A scheduled sweep reads main; one
#                  started by hand on another branch reads that branch, and the sweeper then neither comments nor closes.
#   2 = NOT YET    the findings monitor is unrouted, and it has no check-in or its newest one reads error, missed or timeout
#   3 = CANNOT ESTABLISH  the file is unreadable or does not name each monitor in exactly one place, no usable token, any other
#                  status (a check-in still in progress included), Sentry's answer is unreadable, or both are routed and
#                  the findings monitor has no check-in
#   5 = ACTION REQUIRED   the watch monitor is back in the unrouted map; or the findings monitor is unrouted and its newest
#                  check-in reads ok: open the alert pull request; or both are routed and it reads error, missed or timeout
#  78 = REFUSED    running under `set -x` with a live token (#7797)
#
# Required env: SENTRY_ACTIONS_RO_TOKEN (the directive's secrets= clause). It is not needed for the answer that the watch
# monitor's route was moved back.
# RETIREMENT: this file, its .test.sh, the run_suite line in scripts/test-all.sh, one row each in scripts/suite-shard-legs.tsv
# and scripts/suite-durations.tsv, and in tests/scripts/argv-bearer-sweep/ the `DELEGATED_MANIFEST` row of 01-*.sh (its
# `section_rows` count drops by one) and the path in `S4_SCRIPT_MANIFEST` of 05-*.sh. Also its name in the rollback list of
# knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md ("The records stay").
set -uo pipefail

case "$-" in
  *x*)
    if [ -n "${SENTRY_ACTIONS_RO_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

HERE="$(dirname "${BASH_SOURCE[0]}")"
readonly HERE
readonly TF="$HERE/../../apps/web-platform/infra/sentry/cron-monitor-alerts.tf"
readonly WATCH="scheduled_egress_injector_watch"
readonly FINDINGS="scheduled_egress_injector_findings"
# Org, host and monitor are literals, never read from the environment (Rule D, ADR-202).
readonly URL="https://de.sentry.io/api/0/organizations/jikigai-eu/monitors/scheduled-egress-injector-findings/checkins/?per_page=1"

cannot() { echo "CANNOT ESTABLISH: $1" >&2; exit 3; }

# place <label>: sets PLACE to routed or unrouted. A map line and a list line have different shapes, and a comment has neither.
# The parity test (sentry-cron-monitor-routing-parity.test.ts) holds every monitor to one of the two places.
place() {
  local in_map in_list
  in_map=$(grep -cE "^[[:space:]]*\"?${1}\"?[[:space:]]*[=:]" "$TF")
  in_list=$(grep -cE "^[[:space:]]*sentry_cron_monitor\.${1}\.id,?[[:space:]]*$" "$TF")
  case "${in_map}/${in_list}" in
    0/1) PLACE=routed ;;
    1/0) PLACE=unrouted ;;
    *) cannot "${1} appears ${in_map} time(s) in the unrouted map and ${in_list} in monitor_ids" ;;
  esac
}
[[ -r "$TF" ]] || cannot "the Terraform file apps/web-platform/infra/sentry/cron-monitor-alerts.tf is not readable"
place "$WATCH"; watch_place=$PLACE
place "$FINDINGS"; findings_place=$PLACE

if [[ "$watch_place" == unrouted ]]; then
  echo "ACTION REQUIRED: ${WATCH} is in the unrouted map: someone moved the route of #14995 back. Find out why, then route it again."
  exit 5
fi
next_step=""
[[ "$findings_place" == routed ]] || next_step=" Next step: route ${FINDINGS} once the newest scheduled check-in of scheduled-egress-injector-findings reads ok."

# shellcheck source=scripts/lib/bearer-curl.sh
source "$HERE/../lib/bearer-curl.sh" || cannot "scripts/lib/bearer-curl.sh did not load"
bc_ok_var SENTRY_ACTIONS_RO_TOKEN || cannot "SENTRY_ACTIONS_RO_TOKEN is not set or malformed. Fix: the directive in the body of #14995 needs secrets=SENTRY_ACTIONS_RO_TOKEN.${next_step}"

# The sweeper posts this output on a public issue: of the reply, print the HTTP code and a status word of the closed list below, nothing else.
# curl's own error line names the host only, and the library's refusal names the variable only.
rc=0
reply=$(bc_curl injector-watch-routing-14436 'Authorization:Bearer :SENTRY_ACTIONS_RO_TOKEN' -- \
  -sS --max-time 30 -w '\n%{http_code}' "$URL") || rc=$?
[[ "$rc" -eq 0 ]] || cannot "the request to Sentry failed (curl exit ${rc})"
http=${reply##*$'\n'}
[[ "$http" =~ ^[0-9]{3}$ ]] || cannot "Sentry's answer has no HTTP code"
[[ "$http" == 200 ]] || cannot "Sentry answered HTTP ${http}"
status=$(jq -r 'if type != "array" then "" elif length == 0 then "EMPTY" else .[0].status end' 2>/dev/null <<<"${reply%$'\n'*}") || status=""

if [[ "$findings_place" == routed ]]; then
  if [[ "$status" == ok ]]; then
    echo "PASS: ${WATCH} and ${FINDINGS} are both listed in monitor_ids, and the newest check-in of scheduled-egress-injector-findings reads ok; the apply of cron-monitor-alerts.tf is not read here"
    exit 0
  elif [[ "$status" =~ ^(error|missed|timeout)$ ]]; then
    echo "ACTION REQUIRED: ${FINDINGS} is routed, and its newest check-in reads ${status}. If the route was there before this red, Sentry may have sent an email; if it came later, this red emails nobody. Either way, handle the newest scheduled run of scheduled-egress-injector-watch.yml now: 'When to rebuild' in the injector's rebuild runbook."
    exit 5
  elif [[ "$status" == EMPTY ]]; then
    cannot "${FINDINGS} is routed, and its monitor has no check-in"
  fi
elif [[ "$status" == ok ]]; then
  echo "ACTION REQUIRED: the newest check-in of scheduled-egress-injector-findings reads ok and ${FINDINGS} is not routed. Check that the monitor has no open incident and is not muted, and that the log of the newest scheduled run of scheduled-egress-injector-watch.yml reads findings=clear. Then open the alert pull request: 'the two-PR rule' in apps/web-platform/infra/sentry/README.md."
  exit 5
elif [[ "$status" == EMPTY ]]; then
  echo "NOT YET: scheduled-egress-injector-findings has no check-in yet; the route waits for one that reads ok"
  exit 2
elif [[ "$status" =~ ^(error|missed|timeout)$ ]]; then
  echo "NOT YET: the newest check-in of scheduled-egress-injector-findings reads ${status}; the route waits for one that reads ok. Until then this red emails nobody: handle the newest scheduled run of scheduled-egress-injector-watch.yml now, 'When to rebuild' in the injector's rebuild runbook."
  exit 2
fi
cannot "Sentry's answer is not a list of check-ins, or the newest one reads neither ok, error, missed nor timeout"
