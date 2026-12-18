#!/usr/bin/env bash
# luks-monitor-split-soak-13796.sh — post-merge soak probe for the luks-monitor-install split (#13796).
#
# PR #14338 split luks-monitor-install.test.sh into two halves (G1+G2 in the main file,
# G3+G4 in luks-monitor-install-g34.test.sh) so neither half approaches the runner's
# 360 s per-suite bound. This probe checks the plan's AC11 on CI data:
#   over >= MIN_SAMPLES Infra Validation runs created after the cutoff, each half has a
#   p90 below P90_BUDGET_MS, and no half was killed at its bound (rc=124).
#
# Data source: the `suite-timings-infra-<N>` artifact each deploy-script-tests leg uploads
# (`if: always()`), one `label<TAB>ms<TAB>verdict` row per suite, written by
# run-registered-suites.sh. ATTEMPT 1 ONLY: a re-run uploads a second artifact of the same
# name; the lowest artifact id per name is the first attempt's, so a kill that a re-run hid
# is still counted.
#
# A row with verdict FAIL and ms >= the bound is a kill (the runner records elapsed time,
# and its timeout fires at the bound). A FAIL row below the bound is an assertion failure on
# some branch, not a timing sample: it is skipped, never counted as a pass.
#
# Exit semantics (sweep-followthroughs.sh contract):
#   0 = PASS              (each half has >= MIN_SAMPLES PASS rows, p90 < budget, no kill)
#   1 = FAIL              (a kill was seen, or a p90 >= budget once the samples are in)
#   2 = NOT YET           (fewer samples; cutoff unset or malformed; gh/jq/python3 missing)
#   3 = CANNOT ESTABLISH  (a gh API, download or parse failure)
#  78 = xtrace refusal while a GitHub token is set (#7797)
#
# Secrets: GH_TOKEN (actions:read), via the directive's `secrets=GH_TOKEN`.
# RETIREMENT: once the sweeper closes the tracker, delete this file, its .test.sh and the
# `run_suite "scripts/luks-monitor-split-soak-13796"` line in scripts/test-all.sh.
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
BOUND_MS=360000
MAX_RUNS=80

if [ -z "${GH_TOKEN:-}" ]; then echo "NOT YET: GH_TOKEN not set (secrets= clause)" >&2; exit 2; fi
for t in gh jq python3; do
  command -v "$t" >/dev/null || { echo "NOT YET: $t not on PATH" >&2; exit 2; }
done

CUTOFF="${SOLEUR_FT_EARLIEST:-}"
if [[ ! "$CUTOFF" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then
  echo "NOT YET: cutoff '${CUTOFF}' is unset or not ISO-8601 UTC (YYYY-MM-DDTHH:MM:SSZ)." >&2
  exit 2
fi

WORK="$(mktemp -d)" || { echo "CANNOT ESTABLISH: mktemp failed" >&2; exit 3; }
case "$WORK" in /?*) : ;; *) echo "CANNOT ESTABLISH: unsafe scratch dir '$WORK'" >&2; exit 3 ;; esac
trap 'rm -rf -- "$WORK"' EXIT

# ISO-8601 UTC strings of one fixed shape compare correctly as strings.
RUNS="$(gh api "repos/$REPO/actions/workflows/$WORKFLOW/runs?status=completed&per_page=100" \
  --jq ".workflow_runs[] | select(.created_at >= \"$CUTOFF\") | .id")" \
  || { echo "CANNOT ESTABLISH: gh api runs list failed" >&2; exit 3; }

: > "$WORK/rows.tsv"
n_runs=0
while IFS= read -r id; do
  [ -n "$id" ] || continue
  [[ "$id" =~ ^[0-9]+$ ]] || { echo "CANNOT ESTABLISH: non-numeric run id '$id'" >&2; exit 3; }
  n_runs=$((n_runs + 1))
  [ "$n_runs" -le "$MAX_RUNS" ] || break
  arts="$(gh api --paginate "repos/$REPO/actions/runs/$id/artifacts?per_page=100" \
    | jq -rs '[.[].artifacts[] | select(.expired == false)
               | select(.name | test("^suite-timings-infra-[0-9]+$"))]
              | group_by(.name) | map(min_by(.id)) | .[] | "\(.id)\t\(.name)"')" \
    || { echo "CANNOT ESTABLISH: artifact list for run $id unreadable" >&2; exit 3; }
  while IFS=$'\t' read -r aid aname; do
    [ -n "$aid" ] || continue
    [[ "$aid" =~ ^[0-9]+$ && "$aname" =~ ^suite-timings-infra-[0-9]+$ ]] \
      || { echo "CANNOT ESTABLISH: unexpected artifact '$aid' '$aname' in run $id" >&2; exit 3; }
    gh api "repos/$REPO/actions/artifacts/$aid/zip" > "$WORK/a.zip" 2>/dev/null \
      || { echo "CANNOT ESTABLISH: download of artifact $aid (run $id) failed" >&2; exit 3; }
    python3 -I - "$WORK/a.zip" "$id" >> "$WORK/rows.tsv" <<'PY' \
      || { echo "CANNOT ESTABLISH: artifact $aid (run $id) is not a readable timings zip" >&2; exit 3; }
import sys, zipfile
path, run = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(path) as z:
    for name in z.namelist():
        for line in z.read(name).decode("utf-8", "replace").splitlines():
            f = line.split("\t")
            if len(f) == 3 and f[0].endswith(("/luks-monitor-install.test.sh",
                                               "/luks-monitor-install-g34.test.sh")):
                if not f[1].isdigit():
                    sys.exit(f"bad ms field: {line!r}")
                print(f"{run}\t{f[0]}\t{f[1]}\t{f[2]}")
PY
  done <<< "$arts"
done <<< "$RUNS"

python3 -I - "$WORK/rows.tsv" "$MIN_SAMPLES" "$P90_BUDGET_MS" "$BOUND_MS" <<'PY'
import math, sys
rows_path, min_n, budget, bound = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
halves = {"luks-monitor-install.test.sh": [], "luks-monitor-install-g34.test.sh": []}
kills = []
try:
    rows = [line.rstrip("\n").split("\t") for line in open(rows_path, encoding="utf-8")]
    rows = [(r[0], r[1].rsplit("/", 1)[-1], int(r[2]), r[3]) for r in rows]
except (OSError, ValueError, IndexError) as e:
    print(f"CANNOT ESTABLISH: collected rows unreadable: {e}")
    sys.exit(3)
for run, half, ms, verdict in rows:
    if verdict == "PASS":
        halves[half].append(ms)
    elif verdict == "FAIL" and ms >= bound:
        kills.append(f"run {run}: {half} killed at {ms} ms")
if kills:
    print("FAIL: a luks half reached its bound on attempt 1: " + "; ".join(kills))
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
PY
