#!/usr/bin/env bash
# luks-monitor-split-soak-13796.sh — post-merge soak probe for the luks-monitor-install split (#13796).
#
# PR #14338 split luks-monitor-install.test.sh into two halves (G1+G2 in the main file,
# G3+G4 in luks-monitor-install-g34.test.sh) so neither half approaches the runner's
# 360 s per-suite bound. This probe checks the plan's AC11 on CI data:
#   over the first MIN_SAMPLES Infra Validation runs on main after the cutoff, each half
#   has a p90 below P90_BUDGET_MS, and neither half failed or was killed (rc=124).
#
# THE SAMPLE IS FIXED: the EARLIEST MIN_SAMPLES completed push runs on main created at or
# after the cutoff, walked oldest first. A sliding "newest N" window forgets a kill once its
# artifact expires (14 days) and could then close the tracker; a fixed prefix cannot, because
# every run in it must stay readable until the verdict is reached, or the probe says
# CANNOT ESTABLISH. Main push runs only: pull_request runs execute the PR's own copy of the
# suites, so they are not evidence about main (and a PR could otherwise supply samples).
#
# Data source: the `suite-timings-infra-<N>` artifact each deploy-script-tests leg uploads
# (`if: always()`), one `label<TAB>ms<TAB>verdict` row per suite, written by
# run-registered-suites.sh. ATTEMPT 1 ONLY: a re-run uploads a second artifact of the same
# name. For a re-run run, only artifacts created no later than attempt 1's `updated_at`
# (GET .../runs/<id>/attempts/1) are attempt 1's; the lowest id per name is then taken.
#
# Every run in the prefix must yield exactly one row per half. A missing row (no feed, an
# expired feed, a leg that never uploaded) is CANNOT ESTABLISH, never a skipped sample: an
# unread run could hold the kill. A run whose conclusion is `skipped` ran no job and is not
# part of the sample. Any row whose verdict is not PASS (FAIL — an assertion failure or a
# kill at the bound — or skip=unaccounted, a suite the runner lost) fails the soak.
#
# Exit semantics (sweep-followthroughs.sh contract):
#   0 = PASS              (MIN_SAMPLES runs read, every row PASS, each half p90 < budget)
#   1 = FAIL              (a non-PASS row in the sample, or a p90 >= budget)
#   2 = NOT YET           (fewer runs; cutoff unset or malformed; gh/jq/python3 missing)
#   3 = CANNOT ESTABLISH  (an API, download or parse failure, or an unreadable run)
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

die3() { echo "CANNOT ESTABLISH: $*" >&2; exit 3; }

# Oldest first. ISO-8601 UTC strings of one fixed shape compare and sort correctly as strings.
# The server-side filters are re-applied client-side so an ignored query parameter cannot
# widen the sample.
gh api --paginate \
  "repos/$REPO/actions/workflows/$WORKFLOW/runs?branch=main&event=push&status=completed&created=%3E%3D$CUTOFF&per_page=100" \
  > "$WORK/runs.json" 2> "$WORK/runs.err" || die3 "gh api runs list failed: $(head -c 300 "$WORK/runs.err")"
RUNS="$(jq -rs --arg c "$CUTOFF" '
  [.[].workflow_runs[]
   | select(.event == "push" and .head_branch == "main" and .created_at >= $c)]
  | sort_by(.created_at, .id) | .[]
  | "\(.id)\t\(.run_attempt)\t\(.conclusion)"' "$WORK/runs.json")" \
  || die3 "runs list is not the expected JSON"

: > "$WORK/rows.tsv"
n_runs=0
while IFS=$'\t' read -r id attempt concl; do
  [ -n "$id" ] || continue
  [ "$n_runs" -lt "$MIN_SAMPLES" ] || break
  [[ "$id" =~ ^[0-9]+$ && "$attempt" =~ ^[0-9]+$ ]] || die3 "malformed run entry '$id' '$attempt'"
  [ "$concl" = "skipped" ] && continue

  gh api --paginate "repos/$REPO/actions/runs/$id/artifacts?per_page=100" < /dev/null \
    > "$WORK/arts.json" 2> "$WORK/arts.err" \
    || die3 "artifact list for run $id unreadable: $(head -c 300 "$WORK/arts.err")"
  a1_end="9999-12-31T23:59:59Z"
  if [ "$attempt" -gt 1 ]; then
    a1_end="$(gh api "repos/$REPO/actions/runs/$id/attempts/1" < /dev/null 2> "$WORK/att.err" | jq -r '.updated_at')" \
      || die3 "attempt 1 of run $id unreadable: $(head -c 300 "$WORK/att.err")"
    [[ "$a1_end" =~ $ISO_RE ]] || die3 "attempt 1 of run $id has no usable updated_at ('$a1_end')"
  fi
  feeds="$(jq -rs --arg end "$a1_end" '
    [.[].artifacts[]
     | select(.name | test("^suite-timings-infra-[0-9]+$"))
     | select(.created_at <= $end)]
    | group_by(.name) | map(min_by(.id)) | .[]
    | "\(.id)\t\(.name)\t\(.expired)"' "$WORK/arts.json")" \
    || die3 "artifact list for run $id is not the expected JSON"
  : > "$WORK/run-rows.tsv"
  n_feeds=0
  while IFS=$'\t' read -r aid aname expired; do
    [ -n "$aid" ] || continue
    n_feeds=$((n_feeds + 1))
    [ "$n_feeds" -le "$MAX_FEEDS_PER_RUN" ] || die3 "run $id has more than $MAX_FEEDS_PER_RUN timing feeds"
    [[ "$aid" =~ ^[0-9]+$ && "$aname" =~ ^suite-timings-infra-[0-9]+$ ]] \
      || die3 "unexpected artifact '$aid' '$aname' in run $id"
    [ "$expired" = "false" ] \
      || die3 "attempt-1 feed $aname of run $id has expired; this run is in the fixed sample, so the soak cannot be read (advance earliest= past it only deliberately)"
    gh api "repos/$REPO/actions/artifacts/$aid/zip" < /dev/null > "$WORK/a.zip" 2> "$WORK/dl.err" \
      || die3 "download of artifact $aid (run $id) failed: $(head -c 300 "$WORK/dl.err")"
    python3 -I - "$WORK/a.zip" "$id" >> "$WORK/run-rows.tsv" <<'PY' \
      || die3 "artifact $aid (run $id) is not a readable timings zip"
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
    [ "$c" -eq 1 ] || die3 "run $id: $half has $c rows in its attempt-1 feeds (want exactly 1)"
  done
  cat "$WORK/run-rows.tsv" >> "$WORK/rows.tsv"
  n_runs=$((n_runs + 1))
done <<< "$RUNS"

python3 -I - "$WORK/rows.tsv" "$MIN_SAMPLES" "$P90_BUDGET_MS" <<'PY'
import math, sys
try:
    rows_path, min_n, budget = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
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
    report, short, over = [], False, False
    for half, xs in halves.items():
        if len(xs) < min_n:
            short = True
            report.append(f"{half}: {len(xs)}/{min_n} samples")
            continue
        p90 = sorted(xs)[math.ceil(0.9 * len(xs)) - 1]
        over = over or p90 >= budget
        report.append(f"{half}: n={len(xs)} p90={p90} ms (budget < {budget})")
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
