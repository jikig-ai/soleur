#!/usr/bin/env bash
# Follow-through probe for #13706: the post-deploy live-verify harness ran, and PASSED, on the
# runner it was pinned to. The defect and the pin are recorded in ADR-064, Amendment 2026-12-08.
#
# EVIDENCE BAR. Some COMPLETED `workflow_run` release of web-platform-release.yml (the newest 100,
# newest first) has a job named exactly `live-verify` whose runner `labels` are exactly
# ["ubuntu-24.04"], whose harness step did not conclude `skipped`, and whose harness step LOG ends
# its verdict on `RESULT: PASS`: the LAST line carrying `RESULT: ` as the message text right after
# the line's timestamp must be a PASS. That is the workflow's own rule (its classifier takes
# `grep '^RESULT: ' | tail -1`), so a PASS followed by a FAIL is a FAIL here too. The label is the
# pin-era selector (no date floor): every live-verify job before the pin ran on `ubuntu-latest`, so
# no pre-pin run can satisfy it. The log line, not a step conclusion, decides PASS, because the
# harness step is `continue-on-error: true`. The timestamp anchor excludes the step's echoed source
# (the runner prints it indented and colour-escaped after the timestamp), which also contains the
# words `RESULT: PASS`.
#
# PIN BOUNDARY. Runs are listed newest first, and a re-run keeps its original workflow definition,
# so the first live-verify job carrying a non-empty label set other than the pin marks every older
# run as pre-pin. The walk stops there instead of spending a jobs call on each of them.
#
# EXIT CODES, as the sweeper (scripts/sweep-followthroughs.sh) acts on them:
#   0  PASS found: the sweeper closes #13706.
#   2  NOT YET: no PASS in the window (`NO-PASS: pinned=<n> ran=<k> runs=<m>`; `ran` counts the
#      pinned jobs whose harness actually ran), or a read failed (`TRANSIENT:` on stderr, with gh's
#      exit code and HTTP status when it printed one). The issue stays open and the next sweep looks
#      again.
# There is NO exit code 1. A FAIL or CANT-RUN on one release is not a verdict on the pin: the window
# slides, and a later PASS must still be able to close the issue (#8296's sliding-window rule). The
# xtrace refusal also exits 2, and the EXIT trap maps any stray 1 (an unbound variable under `set -u`)
# to 2.
#
# LIFETIME. Delete this probe once #13706 closes, together with its registrations: its test
# (live-verify-runner-pin-13706.test.sh), its `run_suite` line in scripts/test-all.sh, its
# AFFECTED_SCRIPTS_LIVE_VERIFY_RUNNER_PIN_13706_PATHS block in scripts/lib/test-affected-paths.sh, and
# its rows in scripts/suite-durations.tsv and scripts/suite-shard-legs.tsv. If live-verify leaves
# ubuntu-24.04 first (#13753), delete it in that PR instead.
#
# Run: env -u PS4 -u SHELLOPTS -u BASH_ENV GH_TOKEN=... bash scripts/followthroughs/live-verify-runner-pin-13706.sh

set -uo pipefail

case "$-" in
  *x*)
    printf 'REFUSED: xtrace is on; this probe holds GH_TOKEN and -x would print it (#7797)\n'
    exit 2
    ;;
esac
trap '[ $? -ne 1 ] || exit 2' EXIT

REPO='jikig-ai/soleur'
WF_FILE='web-platform-release.yml'
JOB='live-verify'
LABEL='ubuntu-24.04'
STEP='Run live-verify harness (verdict enforced by the Enforce step)'
LIMIT=100
RETRY_SLEEP="${LVPIN_RETRY_SLEEP:-3}"
[[ "$RETRY_SLEEP" =~ ^[0-9]+$ ]] || RETRY_SLEEP=3
# The sweeper kills a probe at 300 s; stop walking runs well before that so the verdict is always ours.
# BUDGET stops starting new runs; HARD_STOP caps every gh call, so one slow run cannot carry past 300 s.
BUDGET="${LVPIN_BUDGET_SECS:-240}"
[[ "$BUDGET" =~ ^[0-9]+$ ]] || BUDGET=240
HARD_STOP=$((BUDGET + 45))

pinned=0
ran=0
runs=0
transient() { printf 'TRANSIENT: %s\n' "$1" >&2; }
not_yet() { printf 'NO-PASS: pinned=%s ran=%s runs=%s\n' "$pinned" "$ran" "$runs"; exit 2; }

[[ -n "${GH_TOKEN:-}" ]] || { transient 'GH_TOKEN is unset'; not_yet; }
command -v jq >/dev/null 2>&1 || { transient 'jq is not installed'; not_yet; }

TMPD="$(mktemp -d -t lvpin-probe-13706.XXXXXXXX)" || { transient 'mktemp failed'; not_yet; }
case "$TMPD" in /*/*) : ;; *) transient 'mktemp returned a non-absolute path'; not_yet ;; esac
trap 'rc=$?; rm -rf -- "$TMPD"; [ "$rc" -ne 1 ] || exit 2' EXIT

ghx() { # ghx <out name> <gh args...>: bounded, retried once. gh's stderr is kept only for why().
  local out="$TMPD/$1" attempt rc=0 left
  shift
  for attempt in 1 2; do
    left=$((HARD_STOP - SECONDS))
    if (( left < 5 )); then rc=budget; break; fi
    (( left > 60 )) && left=60
    timeout "$left" gh "$@" >"$out" 2>"$out.err" && return 0
    rc=$?
    if [[ "$attempt" == 1 ]]; then sleep "$RETRY_SLEEP"; fi
  done
  printf '%s\n' "$rc" >"$out.rc"
  return 1
}
why() { # why <out name>: "(rc=<n>[ HTTP <nnn>])". Only that token of gh's stderr is ever printed.
  local http
  http="$(grep -aoE 'HTTP [0-9]{3}' "$TMPD/$1.err" 2>/dev/null | head -n 1)"
  printf '(rc=%s%s)' "$(head -n 1 "$TMPD/$1.rc" 2>/dev/null | tr -cd 'a-z0-9')" "${http:+ $http}"
}

if ! ghx runs run list --repo "$REPO" --workflow "$WF_FILE" --event workflow_run --limit "$LIMIT" \
  --json databaseId,status; then
  transient "gh run list failed $(why runs)"
  not_yet
fi
if ! jq -e 'type == "array" and all(.[]; (.databaseId | type) == "number")' "$TMPD/runs" >/dev/null 2>&1; then
  transient 'gh run list returned an unreadable listing'
  not_yet
fi

while IFS= read -r run_id; do
  [[ "$run_id" =~ ^[0-9]+$ ]] || continue
  if (( SECONDS >= BUDGET )); then
    transient "time budget of ${BUDGET}s spent after $runs run(s)"
    break
  fi
  runs=$((runs + 1))
  if ! ghx jobs api "repos/$REPO/actions/runs/$run_id/jobs?per_page=100"; then
    transient "jobs listing failed for run $run_id $(why jobs)"
    continue
  fi
  if ! jq -e '(.jobs | type) == "array" and (.total_count | type) == "number"
              and .total_count <= (.jobs | length)' "$TMPD/jobs" >/dev/null 2>&1; then
    transient "jobs listing for run $run_id is unreadable or truncated"
    continue
  fi
  # One line per pinned live-verify job: <job id> TAB <harness step number> TAB <its conclusion>. A job
  # skipped as a whole (its deploy did not succeed) has no steps at all: its harness conclusion reads
  # `skipped`, the same as a release that touched no live-verify path. A job that was not skipped but
  # ran no steps reports `nosteps` and the job's own conclusion. An absent field prints `-`, never
  # empty: a tab is IFS whitespace, so `read` would merge an empty field into its neighbour.
  jq -r --arg job "$JOB" --arg label "$LABEL" --arg step "$STEP" '
    .jobs[]
    | select(.name == $job and .labels == [$label])
    | . as $j
    | ($j.steps // []) as $steps
    | ([$steps[] | select(.name == $step)] | first) as $s
    | [($j.id | tostring),
       (if $j.conclusion == "skipped" then "-" elif ($steps | length) == 0 then "nosteps"
        else (($s.number // "-") | tostring) end),
       (if $j.conclusion == "skipped" then "skipped" elif ($steps | length) == 0 then ($j.conclusion // "-")
        else ($s.conclusion // "-") end)]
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
    if [[ "$step_no" == nosteps ]]; then
      transient "job $job_id ran no steps (job conclusion: $conclusion)"
      continue
    fi
    if ! [[ "$step_no" =~ ^[0-9]+$ ]]; then
      transient "job $job_id has no step named '$STEP'"
      continue
    fi
    ran=$((ran + 1))
    if ! ghx log api --allow-escape-sequences "repos/$REPO/actions/jobs/$job_id/steps/$step_no/logs"; then
      transient "step log fetch failed for job $job_id $(why log)"
      continue
    fi
    # -a: a NUL byte anywhere in the log must not turn grep's match into a "binary file" notice.
    last="$(sed -e '1s/^\xef\xbb\xbf//' -e 's/\r$//' "$TMPD/log" | grep -aE '^[0-9TZ:.-]+ RESULT: ' | tail -n 1)"
    if [[ "$last" =~ ^[0-9TZ:.-]+\ RESULT:\ PASS(\ |$) ]]; then
      printf 'PASS: run %s job %s on %s\n%s\n' "$run_id" "$job_id" "$LABEL" "$last"
      exit 0
    fi
  done <"$TMPD/pinned"
  if jq -e --arg job "$JOB" --arg label "$LABEL" \
       'any(.jobs[]; .name == $job and ((.labels // []) | length) > 0 and .labels != [$label])' \
       "$TMPD/jobs" >/dev/null 2>&1; then
    break # pin boundary: this run's live-verify ran on another label, so every older run predates the pin
  fi
done < <(jq -r '.[] | select(.status == "completed") | .databaseId' "$TMPD/runs")

not_yet
