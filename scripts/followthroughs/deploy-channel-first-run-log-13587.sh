#!/usr/bin/env bash
# Follow-through probe for #13587: the first completed runs of the `deploy-channel-absent-check` job printed nothing
# but its closed vocabulary into the PUBLIC run log (CPO sign-off condition 3, CTO rulings F8 and D2-D4).
#
# Evidence bar:
#   * every run of scheduled-terraform-drift.yml on main, event workflow_dispatch, status completed, created at or after
#     `earliest` (the committer time of the commit that added this file, i.e. the merge; a shallow checkout is refused
#     because its boundary commit would read as the adding one, and a directory that is not a repository is refused),
#     every attempt of it, read in createdAt order; EVERY listed run is read for off-list lines, however many already
#     qualify (the listing is capped at LIMIT and a full listing is 3);
#   * a run QUALIFIES only when a checked probe-step log carries a summary line with verdict=clean or verdict=present (a
#     could-not-read-only run measured nothing about the config, so it is NOT YET, never PASS);
#   * job presence is proven from the per-attempt jobs JSON by EXACT job name, never from a log grep; the probe step is
#     resolved by exact step name to its number, and its log is read through the per-step logs endpoint (the step
#     column of `gh run view --log` degrades to UNKNOWN STEP on aged jobs);
#   * each line has CR and every UTF-8 BOM removed and its timestamp stripped, a `##[debug]` prefix is removed and the
#     payload still checked, and the line must match the allowlist: the check script's own `--vocabulary` (one
#     source; `::error::x` renders as `##[error]x`) plus the runner preamble of that step (group header, the colour-
#     escaped echo of the step's `run:` source, `shell:`, the `env:` block with the token masked and the workflow-level
#     version pins, `##[endgroup]`, the runner's exit-code line);
#   * a cancelled or timed-out step (step conclusion `cancelled`, or the runner's own `##[error]The operation was
#     canceled.` / `##[error]The action has timed out.` line) makes THAT RUN "not measured": it is not counted and does
#     not make the probe CANNOT ESTABLISH; those runner lines are never 5, and every other line of such a log is still
#     checked against the allowlist.
#
# Exit semantics (sweep-followthroughs.sh contract):
#   0 PASS              >= 2 qualifying runs, every probe-step line of every attempt of every listed run on the allowlist
#   2 NOT YET           fewer than 2 qualifying runs (no run, a skipped job or step, one clean run, a cancelled or
#                       timed-out probe step, or runs whose only verdict was could-not-read)
#   3 CANNOT ESTABLISH  a lookup or fetch failed, a page was incomplete, the step could not be resolved, a log was empty
#                       or broke the parser (a stray control byte, NUL, an overlong or untimestamped line), the
#                       allowlist does not compile, or the checkout is shallow or not a repository
#   5 ACTION REQUIRED   a confirmed off-list line in ANY checked run (wins over 3; every listed run is still read). The
#                       location lines come first (at most 20, then `and <k> more`), and the LAST line is the pointer to
#                       the leak response, cloudflare-service-token-rotation.md#leak-response-follow-through-exit-5, so
#                       it survives the sweeper's 4 KB tail
#  78 REFUSED           xtrace is enabled while GH_TOKEN is live (#7797)
# A fetch failure is 3, never 5: it must not start the leak response. Each gh attempt writes its own scratch file and
# only a successful attempt's bytes are kept, so a timed-out partial first attempt never concatenates with the retry.
#
# OUTPUT IS LOCATION ONLY. The sweeper posts this probe's last 4 KB of stdout AND stderr to a public comment, so stderr
# is closed straight after the xtrace refusal and every outcome is a fixed slug on stdout; an off-list line is reported
# as `run <id> line <n>` only -- no content and no length (a length would reveal a secret's length).
#
# CREDENTIAL POSTURE: GH_TOKEN only (the sweeper's GITHUB_TOKEN, actions: read), declared via the directive's
# `secrets=GH_TOKEN`. No Doppler credential. The probe reads GitHub run metadata and one step log per attempt.
# Known limit: the runner preamble format is pinned as measured on ubuntu-24.04 runners; a format change makes the probe
# exit 5 on the changed line (fail-closed) or 3 (unparseable), never 0.
# RETIREMENT: when its tracker (the follow-through tracker filed by ship Phase 7 Step 3.5 at merge) closes, delete this
# file, deploy-channel-first-run-log-13587.test.sh, their scripts/test-all.sh run_suite line, the
# AFFECTED_SCRIPTS_DEPLOY_CHANNEL_FIRST_RUN_LOG_13587_PATHS array of scripts/lib/test-affected-paths.sh and the
# scripts/suite-durations.tsv / scripts/suite-shard-legs.tsv rows; re-census with `git grep deploy-channel-first-run-log`.

set -uo pipefail

case "$-" in
  *x*)
    printf 'REFUSED: xtrace is on; this probe holds GH_TOKEN and -x would print it (#7797)\n'
    exit 78
    ;;
esac

exec 2>/dev/null

REPO='jikig-ai/soleur'
WF_FILE='scheduled-terraform-drift.yml'
JOB='deploy-channel-absent-check'
STEP='Check the deploy-channel names stay out of prd_terraform'
RUN_SRC='bash scripts/check-deploy-channel-absent-prd-terraform.sh'
LIMIT=200
MAX_LINE=4096
NEED=2

cannot() { # cannot <slug> [<run id>]
  printf 'CANNOT ESTABLISH: %s%s\n' "$1" "${2:+ run $2}"
  exit 3
}

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || cannot repo-root-unresolved
REPO_ROOT="$(cd "$HERE/../.." && pwd)" || cannot repo-root-unresolved
case "$REPO_ROOT" in /*/*) : ;; *) cannot repo-root-unresolved ;; esac
CHECK="${DCAC_CHECK_SCRIPT:-$REPO_ROOT/scripts/check-deploy-channel-absent-prd-terraform.sh}"
RETRY_SLEEP="${DCAC_RETRY_SLEEP:-3}"
[[ "$RETRY_SLEEP" =~ ^[0-9]+$ ]] || RETRY_SLEEP=3

if [[ -z "${GH_TOKEN:-}" ]]; then
  cannot gh-token-unset
fi

# earliest: the override (suite only; the sweeper forwards no such variable), else the committer time of the commit
# that added this file (the sweeper checks out with full history).
PROBE_REL='scripts/followthroughs/deploy-channel-first-run-log-13587.sh'
earliest_raw="${DCAC_PROBE_EARLIEST:-}"
if [[ -z "$earliest_raw" ]]; then
  # A shallow clone's boundary commit shows every file as added, so it would derive a too-late floor: refuse it. No
  # output at all means git found no repository. System and global config are not read; the pathspec is rooted.
  shallow="$(GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -C "$REPO_ROOT" rev-parse --is-shallow-repository)" \
    || shallow=""
  case "$shallow" in
    false) : ;;
    true) cannot history-shallow ;;
    *) cannot not-a-repository ;;
  esac
  earliest_raw="$(GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -C "$REPO_ROOT" log --no-renames --diff-filter=A \
    --format=%cI -- ":(top)$PROBE_REL" | tail -n 1)" || earliest_raw=""
fi
[[ "$earliest_raw" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(Z|[+-][0-9]{2}:[0-9]{2})$ ]] || cannot earliest-unknown
EARLIEST="$(date -u -d "$earliest_raw" +%Y-%m-%dT%H:%M:%SZ)" || EARLIEST=""
[[ "$EARLIEST" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || cannot earliest-unknown

TMPD="$(mktemp -d -t dcac-probe-13587.XXXXXXXX)" || cannot mktemp-failed
case "$TMPD" in /*/*) : ;; *) cannot mktemp-failed ;; esac
trap 'rm -rf -- "$TMPD"' EXIT

ghx() { # ghx <out name> <gh args...>: bounded, retried once. Each attempt writes its OWN scratch file and only a
  # successful attempt's bytes become $TMPD/<out name>, so a timed-out partial first attempt never reaches the parser.
  # Every write is rooted at $TMPD (asserted absolute above): a name, never a caller-supplied path.
  local name="$1" out="$TMPD/$1" attempt part
  shift
  rm -f -- "$out"
  for attempt in 1 2; do
    part="$TMPD/$name.attempt-$attempt"
    if timeout 60 gh "$@" >"$part"; then
      mv -f -- "$part" "$out" || return 1
      return 0
    fi
    rm -f -- "$part"
    if [[ "$attempt" == 1 ]]; then sleep "$RETRY_SLEEP"; fi
  done
  return 1
}

# ── The allowlist: the check script's vocabulary (rendered) plus the step's runner preamble ─────────────────────
ALLOW="$TMPD/allow"
bash "$CHECK" --vocabulary >"$TMPD/vocab" || cannot vocabulary-unreadable
sed -e 's/^\^::error::/^##\\[error\\]/' -e 's/^\^::notice::/^##\\[notice\\]/' "$TMPD/vocab" | grep -v '^$' >"$ALLOW" \
  || cannot vocabulary-unreadable
(( $(wc -l <"$ALLOW") >= 7 )) || cannot vocabulary-unreadable
ESC=$'\x1b'
SRC_RE="${RUN_SRC//./\\.}"
{
  printf '%s\n' "^##\\[group\\]Run ${SRC_RE}\$"
  printf '%s\n' "^(${ESC}\\[36;1m)?${SRC_RE}(${ESC}\\[0m)?\$"
  printf '%s\n' '^shell: /usr/bin/bash -e \{0\}$'
  printf '%s\n' '^env:$'
  printf '%s\n' '^  DOPPLER_TOKEN: \*\*\*$'
  printf '%s\n' '^  TERRAFORM_VERSION: [0-9]+\.[0-9]+\.[0-9]+$'
  printf '%s\n' '^  TF_VAR_terraform_version: [0-9]+\.[0-9]+\.[0-9]+$'
  printf '%s\n' '^##\[endgroup\]$'
  printf '%s\n' '^##\[error\]Process completed with exit code [12]\.$'
} >>"$ALLOW"
# A pattern grep cannot compile would make every log read as "no off-list line": validate the allowlist once.
LC_ALL=C grep -Eqf "$ALLOW" </dev/null
(( $? <= 1 )) || cannot vocabulary-unreadable

# ── Runs ───────────────────────────────────────────────────────────────────────────────────────────────────────
ghx runs.json run list -R "$REPO" --workflow "$WF_FILE" --branch main --event workflow_dispatch --status completed \
  --created ">=${EARLIEST}" --limit "$LIMIT" --json databaseId,attempt,createdAt,status,conclusion,headBranch,event \
  || cannot run-list-failed
jq -e 'type == "array"' "$TMPD/runs.json" >/dev/null || cannot run-list-unreadable
n_listed="$(jq 'length' "$TMPD/runs.json")" || cannot run-list-unreadable
(( n_listed < LIMIT )) || cannot run-list-saturated
jq -r --arg e "$EARLIEST" '
  [.[] | select((.databaseId | type) == "number" and (.attempt | type) == "number" and .status == "completed"
                and .headBranch == "main" and .event == "workflow_dispatch" and (.createdAt | type) == "string"
                and .createdAt >= $e)]
  | sort_by(.createdAt) | .[] | "\(.databaseId) \(.attempt)"' "$TMPD/runs.json" >"$TMPD/runs.txt" \
  || cannot run-list-unreadable

TS_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z '
CTRL="$(printf '[\001-\010\011\013-\032\034-\037\177]')"
# The runner's own lines for a cancelled or timed-out step: never a leak (5); the run is "not measured".
RUNNER_STOP_RE='^##\[error\](The operation was canceled\.|The action has timed out\.)$'
# A summary line that states a verdict about the config (could-not-read states none).
DECIDED_RE='^deploy-channel-absent-check verdict=(clean|present) '

# check_log <file> -> 0 on the allowlist, 5 off-list (line numbers in $TMPD/off, recorded by the caller), 3 unparseable
# (a grep that could not run included: never read as "no off-list line"), 4 empty, 6 the runner stopped the step
# (cancel / timeout; every other line was on the allowlist).
# Sets LOG_DECIDED=1 when the log carries a verdict=clean|present summary line.
check_log() {
  local raw="$1" f="$TMPD/clean.log" c="$TMPD/content.log" stopped=0 grc
  LOG_DECIDED=0
  [[ -s "$raw" ]] || return 4
  # NUL anywhere breaks line parsing: compare sizes with NULs removed.
  [[ "$(tr -d '\000' <"$raw" | wc -c)" == "$(wc -c <"$raw")" ]] || return 3
  tr -d '\r' <"$raw" | sed 's/\xef\xbb\xbf//g' >"$f" || return 3
  [[ -s "$f" ]] || return 4
  LC_ALL=C awk -v max="$MAX_LINE" 'length($0) > max { bad = 1 } END { exit bad }' "$f" || return 3
  if LC_ALL=C grep -aq "$CTRL" "$f"; then return 3; fi
  if LC_ALL=C grep -avqE "$TS_RE" "$f"; then return 3; fi
  LC_ALL=C sed -E "s/${TS_RE}//; s/^##\\[debug\\]//" "$f" >"$c" || return 3
  if LC_ALL=C grep -aqE "$RUNNER_STOP_RE" "$c"; then stopped=1; fi
  LC_ALL=C grep -avnEf "$ALLOW" "$c" >"$TMPD/offraw"
  grc=$?
  (( grc <= 1 )) || return 3
  LC_ALL=C grep -avE "^[0-9]+:${RUNNER_STOP_RE#^}" "$TMPD/offraw" | cut -d: -f1 >"$TMPD/off"
  [[ -s "$TMPD/off" ]] && return 5
  if LC_ALL=C grep -aqE "$DECIDED_RE" "$c"; then LOG_DECIDED=1; fi
  (( stopped == 0 )) || return 6
  return 0
}

qualifying=0
cannot_slug=""
cannot_run=""
LOCS="$TMPD/locations"
: >"$LOCS"
while read -r run_id attempts; do
  [[ "$run_id" =~ ^[0-9]+$ && "$attempts" =~ ^[0-9]+$ ]] || cannot run-list-unreadable
  run_measured=0
  run_cannot=0
  run_stopped=0
  for ((a = 1; a <= attempts; a++)); do
    jname="jobs-$run_id-$a.json"; jf="$TMPD/$jname"
    if ! ghx "$jname" api "repos/${REPO}/actions/runs/${run_id}/attempts/${a}/jobs?per_page=100"; then
      cannot_slug="${cannot_slug:-jobs-read-failed}"; cannot_run="${cannot_run:-$run_id}"; run_cannot=1; continue
    fi
    if ! jq -e 'type == "object" and (.total_count | type) == "number" and (.jobs | type) == "array"' "$jf" >/dev/null; then
      cannot_slug="${cannot_slug:-jobs-read-failed}"; cannot_run="${cannot_run:-$run_id}"; run_cannot=1; continue
    fi
    if (( $(jq '.total_count' "$jf") > $(jq '.jobs | length' "$jf") )); then
      cannot_slug="${cannot_slug:-jobs-page-incomplete}"; cannot_run="${cannot_run:-$run_id}"; run_cannot=1; continue
    fi
    n_job="$(jq --arg j "$JOB" '[.jobs[] | select(.name == $j)] | length' "$jf")"
    if [[ "$n_job" == "0" ]]; then continue; fi
    if [[ "$n_job" != "1" ]]; then
      cannot_slug="${cannot_slug:-job-ambiguous}"; cannot_run="${cannot_run:-$run_id}"; run_cannot=1; continue
    fi
    job_id="$(jq -r --arg j "$JOB" '.jobs[] | select(.name == $j) | .id' "$jf")"
    job_conclusion="$(jq -r --arg j "$JOB" '.jobs[] | select(.name == $j) | .conclusion // ""' "$jf")"
    [[ "$job_id" =~ ^[0-9]+$ ]] || { cannot_slug="${cannot_slug:-job-unresolved}"; cannot_run="${cannot_run:-$run_id}"; run_cannot=1; continue; }
    if [[ "$job_conclusion" == "skipped" ]]; then continue; fi
    n_step="$(jq --arg j "$JOB" --arg s "$STEP" '[.jobs[] | select(.name == $j) | .steps[]? | select(.name == $s)] | length' "$jf")"
    if [[ "$n_step" != "1" ]]; then
      cannot_slug="${cannot_slug:-step-unresolved}"; cannot_run="${cannot_run:-$run_id}"; run_cannot=1; continue
    fi
    step_no="$(jq -r --arg j "$JOB" --arg s "$STEP" '.jobs[] | select(.name == $j) | .steps[] | select(.name == $s) | .number' "$jf")"
    step_conclusion="$(jq -r --arg j "$JOB" --arg s "$STEP" '.jobs[] | select(.name == $j) | .steps[] | select(.name == $s) | .conclusion // ""' "$jf")"
    [[ "$step_no" =~ ^[0-9]+$ ]] || { cannot_slug="${cannot_slug:-step-unresolved}"; cannot_run="${cannot_run:-$run_id}"; run_cannot=1; continue; }
    if [[ "$step_conclusion" == "skipped" ]]; then continue; fi
    lname="log-$job_id-$step_no.txt"; lf="$TMPD/$lname"
    if ! ghx "$lname" api --allow-escape-sequences "repos/${REPO}/actions/jobs/${job_id}/steps/${step_no}/logs"; then
      cannot_slug="${cannot_slug:-step-log-fetch-failed}"; cannot_run="${cannot_run:-$run_id}"; run_cannot=1; continue
    fi
    check_log "$lf"
    verdict=$?
    # A cancelled step is never a measurement: its log is still checked for off-list lines, then the run is not
    # measured (per run; it does not make the probe CANNOT ESTABLISH).
    if [[ "$step_conclusion" == "cancelled" && "$verdict" != 5 && "$verdict" != 3 ]]; then verdict=6; fi
    case "$verdict" in
      0) if [[ "$LOG_DECIDED" == 1 ]]; then run_measured=1; fi ;;
      5)
        # Recorded, never exited on: every listed run is still read, so the report names every leaking run.
        while read -r n; do
          [[ "$n" =~ ^[0-9]+$ ]] && printf 'run %s line %s\n' "$run_id" "$n"
        done <"$TMPD/off" >>"$LOCS"
        run_cannot=1
        ;;
      4) cannot_slug="${cannot_slug:-step-log-empty}"; cannot_run="${cannot_run:-$run_id}"; run_cannot=1 ;;
      6) run_stopped=1 ;;
      *) cannot_slug="${cannot_slug:-step-log-unparseable}"; cannot_run="${cannot_run:-$run_id}"; run_cannot=1 ;;
    esac
  done
  if (( run_measured == 1 && run_cannot == 0 && run_stopped == 0 )); then qualifying=$((qualifying + 1)); fi
done <"$TMPD/runs.txt"

if [[ -s "$LOCS" ]]; then
  # Location only, capped so the pointer (the LAST line) stays inside the sweeper's 4 KB tail.
  n_locs="$(wc -l <"$LOCS")"
  head -n 20 "$LOCS"
  if (( n_locs > 20 )); then printf 'and %s more\n' "$((n_locs - 20))"; fi
  # Every affected run id, so one noisy run cannot push another out of the capped list (at most LIMIT-1 ids, ~11 digits each).
  printf 'runs: %s\n' "$(awk '{ print $2 }' "$LOCS" | awk '!seen[$0]++' | paste -sd ' ' -)"
  printf 'ACTION REQUIRED: off-vocabulary line(s) in the deploy-channel-absent-check probe step log; follow the leak response: knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md#leak-response-follow-through-exit-5\n'
  exit 5
fi
if [[ -n "$cannot_slug" ]]; then
  cannot "$cannot_slug" "$cannot_run"
fi
if (( qualifying >= NEED )); then
  printf 'PASS: %s completed run(s) since %s carry only the closed vocabulary in the probe step\n' "$qualifying" "$EARLIEST"
  exit 0
fi
printf 'NOT YET: %s qualifying run(s) since %s; PASS needs %s\n' "$qualifying" "$EARLIEST" "$NEED"
exit 2
