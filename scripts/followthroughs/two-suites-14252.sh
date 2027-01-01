#!/usr/bin/env bash
# two-suites-14252.sh: did running two suites at a time keep the light legs fast and green after the merge (#14252)?
# Walks the merge-queue runs of ci.yml since the directive's `earliest`, oldest first, until five have every light leg green.
# Five runs check speed. They say little about the flake rate: a slow rise shows up as red queue runs, not here.
#   0 PASS  1 FAIL: two or more runs with a red light leg, or the median longest job above 0.85 x BEFORE_S
#   2 NOT YET: fewer than five green runs  3 CANNOT ESTABLISH  5 ACTION REQUIRED: one run with a red light leg, look at it
# Remedy for 1: a small pull request that deletes the one SOLEUR_TEST_JOBS line in ci.yml, never a revert of the whole change.
# Credentials: GH_TOKEN (actions:read). RETIREMENT: delete this file when #14252 closes; nothing else refers to it.
set -uo pipefail
case "$-" in
  *x*) echo "[FATAL] refusing to trace with a credential in scope (#7797)" >&2; exit 78 ;;
esac

BEFORE_S=1530   # median longest job of five merge-queue runs before the change, 2026-12-31 and 2027-01-01
API="repos/jikig-ai/soleur/actions"
cannot() { echo "CANNOT ESTABLISH: $1" >&2; exit 3; }
SINCE="${SOLEUR_FT_EARLIEST:-}"
[[ "$SINCE" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || cannot "SOLEUR_FT_EARLIEST is not an ISO time: '$SINCE'"
[[ -n "${GH_TOKEN:-}" ]] || cannot "GH_TOKEN is not set"
cd "$(dirname "${BASH_SOURCE[0]}")/../.." || cannot "no repository root"
legs="$(sed -n 's/^# n=//p' scripts/suite-shard-legs.tsv)"
[[ "$legs" =~ ^[1-9][0-9]*$ ]] || cannot "no leg count in scripts/suite-shard-legs.tsv"
work="$(mktemp -d)" || cannot "no scratch directory"
trap 'rm -rf "$work"' EXIT

runs="$(gh api --paginate "$API/workflows/ci.yml/runs?event=merge_group&status=completed&per_page=100&created=%3E%3D$SINCE" \
  --jq '[.workflow_runs[].id] | reverse | .[]')" || cannot "the run list is unreadable"
green=0 red=0 args=()
: > "$work/longest"
for id in $runs; do
  (( green < 5 )) || break
  gh api --paginate "$API/runs/$id/jobs?per_page=100" --jq '.jobs[] | select(.conclusion != "skipped")
    | [.name, .conclusion, ((.completed_at | fromdate) - (.started_at | fromdate))] | @tsv' > "$work/jobs" || cannot "jobs of run $id"
  light="$(grep -cE '^test-scripts \(' "$work/jobs")"
  (( light > 0 )) || continue   # a docs-only run has no light legs
  bad="$(awk -F'\t' '/^test-scripts \(/ && ($2 == "failure" || $2 == "timed_out") { print $1 }' "$work/jobs" | paste -sd, -)"
  if [[ -n "$bad" ]]; then red=$((red + 1)); echo "run $id: red light leg: $bad"; continue; fi
  (( $(awk -F'\t' '/^test-scripts \(/ && $2 == "success"' "$work/jobs" | wc -l) == legs )) || continue   # cancelled by the queue
  longest="$(grep -E '^test-' "$work/jobs" | sort -t$'\t' -k3,3nr | head -n 1)"
  green=$((green + 1)); cut -f3 <<<"$longest" >> "$work/longest"
  echo "run $id: longest job ${longest//$'\t'/ } s"
  gh run download "$id" -R jikig-ai/soleur -p 'suite-timings-scripts-*' -D "$work/$id" >/dev/null 2>&1 || cannot "timing files of run $id"
  args+=(--timings-dir "$work/$id")
done
echo "green runs: $green of 5, runs with a red light leg: $red"
if (( red >= 2 )); then echo "FAIL: delete the SOLEUR_TEST_JOBS line"; exit 1; fi
(( green == 5 )) || { echo "NOT YET"; exit 2; }
python3 scripts/regenerate-shard-manifest.py --drift-report --group light "${args[@]}" 2>&1 | grep -E '^(RUN_MODE|PRICE_DRIFT_ROW|LEG_OBSERVED|BOUND)' \
  || cannot "the drift report gave nothing"
median="$(sort -n "$work/longest" | sed -n 3p)"
echo "median longest job: $median s, before: $BEFORE_S s, limit: $((BEFORE_S * 85 / 100)) s"
if (( median * 100 > BEFORE_S * 85 )); then echo "FAIL: not fast enough, delete the SOLEUR_TEST_JOBS line"; exit 1; fi
(( red == 0 )) || { echo "ACTION REQUIRED: read the one red light leg above"; exit 5; }
echo "PASS"
