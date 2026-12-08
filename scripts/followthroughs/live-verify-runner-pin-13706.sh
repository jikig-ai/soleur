#!/usr/bin/env bash
# Follow-through probe for #13706: the post-deploy live-verify harness ran, and PASSED, on the
# runner it was pinned to.
#
# THE DEFECT. live-verify floated on `ubuntu-latest`. When that label moved to ubuntu-26.04,
# Playwright 1.58.2 had no chromium build for it, the install step failed, the harness step was
# skipped, and every triggering release went red as `CANT-RUN:no-result-line` having verified
# nothing. The fix pins the job to `ubuntu-24.04`. This probe closes #13706 only on evidence that
# the pinned job verified a real deploy.
#
# EVIDENCE BAR. Some COMPLETED `workflow_run` release of web-platform-release.yml (the newest 100,
# newest first) has a job named exactly `live-verify` whose runner `labels` are exactly
# ["ubuntu-24.04"], whose harness step did not conclude `skipped`, and whose harness step LOG
# carries `RESULT: PASS` as the message text right after the line's timestamp. The label is the
# pin-era selector (no date floor): every live-verify job before the pin ran on `ubuntu-latest`,
# so no pre-pin run can satisfy it. The log line, not a step conclusion, decides PASS, because the
# harness step is `continue-on-error: true`. The anchor excludes the step's echoed source (the
# runner prints it indented and colour-escaped after the timestamp), which also contains the
# words `RESULT: PASS` (#13706 plan: the echoed-source false match measured in the old watcher).
#
# EXIT CODES, as the sweeper (scripts/sweep-followthroughs.sh) acts on them:
#   0  PASS found: the sweeper closes #13706.
#   2  NOT YET: no PASS in the window (`NO-PASS: pinned=<n> runs=<m>`), or a read failed
#      (`TRANSIENT:` on stderr). The issue stays open and the next sweep looks again.
# There is NO exit code 1. A FAIL or CANT-RUN on one release is not a verdict on the pin: the window
# slides, and a later PASS must still be able to close the issue (#8296's sliding-window rule).
# The xtrace refusal also exits 2.
#
# LIFETIME. This probe lives exactly as long as the pin. The Playwright-bump PR that moves
# live-verify off ubuntu-24.04 deletes it in the same PR (Guard 1's bump checklist names it).
#
# Run: GH_TOKEN=... bash scripts/followthroughs/live-verify-runner-pin-13706.sh

set -uo pipefail

case "$-" in
  *x*)
    printf 'REFUSED: xtrace is on; this probe holds GH_TOKEN and -x would print it (#7797)\n'
    exit 2
    ;;
esac

REPO='jikig-ai/soleur'
WF_FILE='web-platform-release.yml'
JOB='live-verify'
LABEL='ubuntu-24.04'
STEP='Run live-verify harness (verdict enforced by the Enforce step)'
LIMIT=100
RETRY_SLEEP="${LVPIN_RETRY_SLEEP:-3}"
[[ "$RETRY_SLEEP" =~ ^[0-9]+$ ]] || RETRY_SLEEP=3

transient() { printf 'TRANSIENT: %s\n' "$1" >&2; }
not_yet() { printf 'NO-PASS: pinned=%s runs=%s\n' "$1" "$2"; exit 2; }

command -v jq >/dev/null 2>&1 || { transient 'jq is not installed'; not_yet 0 0; }

TMPD="$(mktemp -d -t lvpin-probe-13706.XXXXXXXX)" || { transient 'mktemp failed'; not_yet 0 0; }
case "$TMPD" in /*/*) : ;; *) transient 'mktemp returned a non-absolute path'; not_yet 0 0 ;; esac
trap 'rm -rf -- "$TMPD"' EXIT

ghx() { # ghx <out name> <gh args...>: bounded, retried once; gh's own stderr is discarded.
  local out="$TMPD/$1" attempt
  shift
  for attempt in 1 2; do
    if timeout 60 gh "$@" >"$out" 2>/dev/null; then
      return 0
    fi
    if [[ "$attempt" == 1 ]]; then sleep "$RETRY_SLEEP"; fi
  done
  return 1
}

if ! ghx runs run list --repo "$REPO" --workflow "$WF_FILE" --event workflow_run --limit "$LIMIT" \
  --json databaseId,status,createdAt; then
  transient 'gh run list failed'
  not_yet 0 0
fi
if ! jq -e 'type == "array" and all(.[]; (.databaseId | type) == "number")' "$TMPD/runs" >/dev/null 2>&1; then
  transient 'gh run list returned an unreadable listing'
  not_yet 0 0
fi

pinned=0
runs=0
while IFS= read -r run_id; do
  [[ "$run_id" =~ ^[0-9]+$ ]] || continue
  runs=$((runs + 1))
  if ! ghx jobs api "repos/$REPO/actions/runs/$run_id/jobs?per_page=100"; then
    transient "jobs listing failed for run $run_id"
    continue
  fi
  if ! jq -e '(.jobs | type) == "array" and (.total_count | type) == "number"
              and .total_count <= (.jobs | length)' "$TMPD/jobs" >/dev/null 2>&1; then
    transient "jobs listing for run $run_id is unreadable or truncated"
    continue
  fi
  # One line per pinned live-verify job: <job id> TAB <harness step number> TAB <its conclusion>. A job
  # skipped as a whole (its deploy did not succeed) has no steps at all: its harness conclusion reads
  # `skipped`, the same as a release that touched no live-verify path. An absent field prints `-`, never
  # empty: a tab is IFS whitespace, so `read` would merge an empty field into its neighbour.
  jq -r --arg job "$JOB" --arg label "$LABEL" --arg step "$STEP" '
    .jobs[]
    | select(.name == $job and .labels == [$label])
    | . as $j
    | ([($j.steps // [])[] | select(.name == $step)] | first) as $s
    | [($j.id | tostring), (($s.number // "-") | tostring),
       (if $j.conclusion == "skipped" then "skipped" else ($s.conclusion // "-") end)]
    | @tsv' "$TMPD/jobs" >"$TMPD/pinned" 2>/dev/null || {
    transient "could not select the pinned job for run $run_id"
    continue
  }
  while IFS=$'\t' read -r job_id step_no conclusion; do
    [[ "$job_id" =~ ^[0-9]+$ ]] || continue
    pinned=$((pinned + 1))
    if [[ "$conclusion" == skipped ]]; then
      continue # no live-verify path touched, or the job never ran: nothing was verified
    fi
    if ! [[ "$step_no" =~ ^[0-9]+$ ]]; then
      transient "job $job_id has no step named '$STEP'"
      continue
    fi
    if ! ghx log api --allow-escape-sequences "repos/$REPO/actions/jobs/$job_id/steps/$step_no/logs"; then
      transient "step log fetch failed for job $job_id"
      continue
    fi
    hit="$(sed -e '1s/^\xef\xbb\xbf//' -e 's/\r$//' "$TMPD/log" | grep -m1 -E '^[0-9TZ:.-]+ RESULT: PASS( |$)')"
    if [[ -n "$hit" ]]; then
      printf 'PASS: run %s job %s on %s\n%s\n' "$run_id" "$job_id" "$LABEL" "$hit"
      exit 0
    fi
  done <"$TMPD/pinned"
done < <(jq -r '.[] | select(.status == "completed") | .databaseId' "$TMPD/runs")

not_yet "$pinned" "$runs"
