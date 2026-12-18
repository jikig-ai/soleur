#!/usr/bin/env bash
# luks-monitor-split-soak-13796.sh — post-merge soak probe for the luks-monitor-install split (#13796).
#
# PR #14338 split luks-monitor-install.test.sh into two halves (G1+G2 in the main file,
# G3+G4 in luks-monitor-install-g34.test.sh) so neither half approaches the runner's
# 360 s per-suite bound. This probe checks the plan's AC11 on CI data:
#   over the first MIN_SAMPLES Infra Validation runs on main after the cutoff, each half
#   has a p90 below P90_BUDGET_MS, and neither half failed or was killed (rc=124).
#
# THE SAMPLE IS FIXED: the EARLIEST MIN_SAMPLES push runs on main created at or after the
# cutoff whose attempt 1 ran a deploy-script-tests leg, walked oldest first. A sliding
# "newest N" window forgets a kill once its artifact expires (14 days) and could then close
# the tracker; a fixed prefix cannot. Main push runs only: pull_request runs execute the PR's
# own copy of the suites, so they are not evidence about main.
#
# The run list is NOT filtered on status: a run being re-run is reset to in_progress, and a
# status filter would drop it, shifting the sample past it (#14338 verification seat). Every
# run's attempt 1 is read through GET .../runs/<id>/attempts/1: while attempt 1 itself is not
# completed, the sample is not fixed yet and the verdict is NOT YET (a FAIL already read
# still wins). A run whose attempt 1 ran no deploy-script-tests job (a duplicate push, a
# skipped or startup-failed run) holds no luks timing and is not part of the sample.
#
# Data source: the `suite-timings-infra-<N>` artifact each deploy-script-tests leg uploads
# (`if: always()`), one `label<TAB>ms<TAB>verdict` row per suite, written by
# run-registered-suites.sh. Attempt 1's artifacts are those created no later than attempt
# 1's `updated_at`; the lowest id per name is taken (a re-run that starts before the list is
# read uploads higher ids).
#
# Every sampled run must yield exactly one row per half. A missing row (an expired feed, a leg
# that ran and uploaded nothing) is CANNOT ESTABLISH, never a skipped sample: an unread run
# could hold the kill. Because the sample is fixed, that verdict repeats daily until
# `earliest=` is advanced past the run deliberately (record why on the tracker). The likely
# cause is a leg that failed before its suite step (an apt, docker or checkout flake): it uploads
# no feed, and the run's attempt-1 job steps show it. Any row whose
# verdict is not PASS (FAIL, an assertion failure or an rc=124 kill at the bound, or
# skip=unaccounted, a suite the runner lost) fails the soak; so does one red commit on main
# inside the sample, by design. A non-PASS row already read wins over any later stop.
#
# Exit semantics (sweep-followthroughs.sh contract):
#   0 = PASS              (MIN_SAMPLES runs read, every row PASS, each half p90 < budget)
#   1 = FAIL              (a non-PASS row in the sample, or a p90 >= budget)
#   2 = NOT YET           (fewer runs, or attempt 1 of a run in the sample still running;
#                          cutoff unset or malformed; gh/jq/python3 missing)
#   3 = CANNOT ESTABLISH  (an API, download or parse failure, or an unreadable sampled run)
#  78 = xtrace refusal while a GitHub token is set (#7797)
# 130/143 on INT/TERM.
#
# Secrets: GH_TOKEN (actions:read), via the directive's `secrets=GH_TOKEN`.
# RETIREMENT: once the sweeper closes the tracker, delete this file, its .test.sh and the
# `run_suite "scripts/luks-monitor-split-soak-13796"` line in scripts/test-all.sh, plus its
# rows in scripts/suite-durations.tsv and scripts/suite-shard-legs.tsv.
set -uo pipefail

case "$-" in
  *x*)
    if [ -n "${GH_TOKEN:+x}${GITHUB_TOKEN:+x}${GH_ENTERPRISE_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

REPO="jikig-ai/soleur"
WORKFLOW="infra-validation.yml"
MIN_SAMPLES=20
P90_BUDGET_MS=180000
MAX_FEEDS_PER_RUN=8
ISO_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
PERMANENT="; this run is inside the fixed sample, so this verdict repeats daily until earliest= is advanced past it deliberately (record why on the tracker)"

if [ -z "${GH_TOKEN:-}" ]; then echo "NOT YET: GH_TOKEN not set (secrets= clause)" >&2; exit 2; fi
for t in gh jq python3; do
  command -v "$t" >/dev/null || { echo "NOT YET: $t not on PATH" >&2; exit 2; }
done

CUTOFF="${SOLEUR_FT_EARLIEST:-}"
if [[ ! "$CUTOFF" =~ $ISO_RE ]]; then
  echo "NOT YET: cutoff '${CUTOFF}' is unset or not ISO-8601 UTC (YYYY-MM-DDTHH:MM:SSZ)." >&2
  exit 2
fi

WORK="$(mktemp -d)" || { echo "CANNOT ESTABLISH: mktemp failed" >&2; exit 3; }
case "$WORK" in /?*) : ;; *) echo "CANNOT ESTABLISH: unsafe scratch dir '$WORK'" >&2; exit 3 ;; esac
trap 'rm -rf -- "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
: > "$WORK/rows.tsv"
: > "$WORK/run-rows.tsv"

# finish <none|pending|unreadable> [message]: grade every row read so far and exit with the
# verdict. A non-PASS row already read outranks the stop reason, so a kill followed by an
# unreadable or still-running run reads FAIL, not CANNOT ESTABLISH or NOT YET.
finish() {
  cat "$WORK/run-rows.tsv" >> "$WORK/rows.tsv"
  : > "$WORK/run-rows.tsv"
  python3 -I - "$WORK/rows.tsv" "$MIN_SAMPLES" "$P90_BUDGET_MS" "$1" "${2:-}" <<'PY'
import math, sys
try:
    rows_path, min_n, budget, stop, msg = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4], sys.argv[5]
    halves = {"luks-monitor-install.test.sh": [], "luks-monitor-install-g34.test.sh": []}
    bad = []
    for line in open(rows_path, encoding="utf-8"):
        run, half, ms, verdict = line.rstrip("\n").split("\t")
        ms = int(ms)
        if verdict != "PASS":
            bad.append(f"run {run}: {half} verdict={verdict} at {ms} ms")
        halves[half].append(ms)
    if bad:
        print("FAIL: a luks half did not pass on attempt 1 (a FAIL at its bound is an rc=124 kill): "
              + "; ".join(bad))
        sys.exit(1)
    if stop == "unreadable":
        print(f"CANNOT ESTABLISH: {msg}")
        sys.exit(3)
    report, short, over = [], False, False
    for half, xs in halves.items():
        if len(xs) < min_n:
            short = True
            report.append(f"{half}: {len(xs)}/{min_n} samples")
            continue
        p90 = sorted(xs)[math.ceil(0.9 * len(xs)) - 1]
        over = over or p90 >= budget
        report.append(f"{half}: n={len(xs)} p90={p90} ms (budget < {budget})")
    if stop == "pending":
        print(f"NOT YET: {msg}; " + "; ".join(report))
        sys.exit(2)
    if short:
        print("NOT YET: " + "; ".join(report))
        sys.exit(2)
    print(("FAIL: " if over else "PASS: ") + "; ".join(report))
    sys.exit(1 if over else 0)
except SystemExit:
    raise
except Exception as e:  # any grader defect is CANNOT ESTABLISH, never FAIL
    print(f"CANNOT ESTABLISH: grader error: {type(e).__name__}: {e}")
    sys.exit(3)
PY
  exit $?
}
stop3() { finish unreadable "$*"; }

# Oldest first. ISO-8601 UTC strings of one fixed shape compare and sort correctly as strings.
# The branch/event/created filters are re-applied client-side so an ignored query parameter
# cannot widen the sample.
gh api --paginate \
  "repos/$REPO/actions/workflows/$WORKFLOW/runs?branch=main&event=push&created=%3E%3D$CUTOFF&per_page=100" \
  > "$WORK/runs.json" 2> "$WORK/runs.err" || stop3 "gh api runs list failed: $(head -c 300 "$WORK/runs.err")"
RUNS="$(jq -rs --arg c "$CUTOFF" '
  [.[].workflow_runs[]
   | select(.event == "push" and .head_branch == "main" and .created_at >= $c)]
  | sort_by(.created_at, .id) | .[] | "\(.id)"' "$WORK/runs.json")" \
  || stop3 "runs list is not the expected JSON"

n_runs=0
while IFS= read -r id; do
  [ -n "$id" ] || continue
  [ "$n_runs" -lt "$MIN_SAMPLES" ] || break
  [[ "$id" =~ ^[0-9]+$ ]] || stop3 "malformed run id '$id'"

  # Attempt 1, whatever attempt the run is on now.
  gh api "repos/$REPO/actions/runs/$id/attempts/1" < /dev/null > "$WORK/att.json" 2> "$WORK/att.err" \
    || stop3 "attempt 1 of run $id unreadable: $(head -c 300 "$WORK/att.err")"
  a1="$(jq -r '"\(.status)\t\(.updated_at)"' "$WORK/att.json")" \
    || stop3 "attempt 1 of run $id is not the expected JSON"
  a1_status="${a1%%$'\t'*}"; a1_end="${a1#*$'\t'}"
  if [ "$a1_status" != "completed" ]; then
    finish pending "attempt 1 of run $id is $a1_status, so the sample is not fixed yet"
  fi
  [[ "$a1_end" =~ $ISO_RE ]] || stop3 "attempt 1 of run $id has no usable updated_at ('$a1_end')"

  # In the sample only if attempt 1 ran a deploy-script-tests leg (not -fixed, not -done).
  gh api --paginate "repos/$REPO/actions/runs/$id/attempts/1/jobs?per_page=100" < /dev/null \
    > "$WORK/jobs.json" 2> "$WORK/jobs.err" \
    || stop3 "attempt-1 jobs of run $id unreadable: $(head -c 300 "$WORK/jobs.err")"
  legs="$(jq -rs '[.[].jobs[]
    | select(.name | test("^deploy-script-tests( \\(|$)"))
    | select(.conclusion != null and .conclusion != "skipped")] | length' "$WORK/jobs.json")" \
    || stop3 "attempt-1 jobs of run $id are not the expected JSON"
  [[ "$legs" =~ ^[0-9]+$ ]] || stop3 "attempt-1 jobs of run $id gave a leg count of '$legs'"
  [ "$legs" -gt 0 ] || continue

  gh api --paginate "repos/$REPO/actions/runs/$id/artifacts?per_page=100" < /dev/null \
    > "$WORK/arts.json" 2> "$WORK/arts.err" \
    || stop3 "artifact list for run $id unreadable: $(head -c 300 "$WORK/arts.err")"
  feeds="$(jq -rs --arg end "$a1_end" '
    [.[].artifacts[]
     | select(.name | test("^suite-timings-infra-[0-9]+$"))
     | select(.created_at <= $end)]
    | group_by(.name) | map(min_by(.id)) | .[]
    | "\(.id)\t\(.name)\t\(.expired)"' "$WORK/arts.json")" \
    || stop3 "artifact list for run $id is not the expected JSON"
  n_feeds=0
  while IFS=$'\t' read -r aid aname expired; do
    [ -n "$aid" ] || continue
    n_feeds=$((n_feeds + 1))
    [ "$n_feeds" -le "$MAX_FEEDS_PER_RUN" ] || stop3 "run $id has more than $MAX_FEEDS_PER_RUN timing feeds"
    [[ "$aid" =~ ^[0-9]+$ && "$aname" =~ ^suite-timings-infra-[0-9]+$ ]] \
      || stop3 "unexpected artifact '$aid' '$aname' in run $id"
    [ "$expired" = "false" ] || stop3 "attempt-1 feed $aname of run $id has expired$PERMANENT"
    gh api "repos/$REPO/actions/artifacts/$aid/zip" < /dev/null > "$WORK/a.zip" 2> "$WORK/dl.err" \
      || stop3 "download of artifact $aid (run $id) failed: $(head -c 300 "$WORK/dl.err")"
    python3 -I - "$WORK/a.zip" "$id" >> "$WORK/run-rows.tsv" <<'PY' \
      || stop3 "artifact $aid (run $id) is not a readable timings zip"
import sys, zipfile
path, run = sys.argv[1], sys.argv[2]
HALVES = ("luks-monitor-install.test.sh", "luks-monitor-install-g34.test.sh")
with zipfile.ZipFile(path) as z:
    for info in z.infolist():
        if info.file_size > 5 * 1024 * 1024:
            sys.exit(f"member {info.filename!r} is {info.file_size} bytes")
        for line in z.read(info).decode("utf-8", "replace").splitlines():
            label = line.split("\t", 1)[0]
            half = label.rsplit("/", 1)[-1]
            if half not in HALVES:
                continue
            f = line.split("\t")
            if len(f) != 3 or not f[1].isdigit() or not f[2]:
                sys.exit(f"malformed row: {line!r}")
            print(f"{run}\t{half}\t{f[1]}\t{f[2]}")
PY
  done <<< "$feeds"
  for half in luks-monitor-install.test.sh luks-monitor-install-g34.test.sh; do
    c="$(awk -F'\t' -v h="$half" '$2 == h' "$WORK/run-rows.tsv" | wc -l)"
    [ "$c" -eq 1 ] || stop3 "run $id: attempt 1 ran $legs deploy-script-tests leg(s) but $half has $c rows in its feeds (want exactly 1)$PERMANENT"
  done
  cat "$WORK/run-rows.tsv" >> "$WORK/rows.tsv"
  : > "$WORK/run-rows.tsv"
  n_runs=$((n_runs + 1))
done <<< "$RUNS"

finish none
