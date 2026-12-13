#!/usr/bin/env bash
# debug-probe-residue-budget-13882.sh — post-merge 5-run merge_group timing probe for #13882.
#
# Verifies #13882 Exit Criterion 2 after PR #14120 merges: across 5 completed, successful
# post-merge `merge_group` runs of ci.yml, every sampled run of
# `plugins/soleur/test/debug-probe-residue.test.sh` must finish in <= 10,000 ms (keeping it
# stably inside ALWAYS_ON_SUITES under LOCAL_FAST_CAP_MS=10000).
#
# Exit semantics (sweep-followthroughs.sh contract):
#   0 = PASS              (PR #14120 merged AND 5 qualifying post-merge merge_group runs
#                          each <= 10,000 ms; sweeper auto-closes #13882)
#   1 = FAIL              (at least one of the 5 sampled runs exceeded 10,000 ms; sweeper
#                          comments and leaves #13882 open)
#   2 = NOT YET           (PR #14120 still open; <5 qualifying post-merge runs; cutoff
#                          unset/unparseable; GH_TOKEN/gh/jq/python3 missing)
#   3 = CANNOT ESTABLISH  (PR #14120 closed without merge; gh API failure; corrupt zip or
#                          artifact missing suite-timings.tsv)
#   78 = xtrace refusal while a GitHub token is set (#7797)
#
# Required env: GH_TOKEN (needs read-only actions:read + pull-requests:read — forwarded by
# scheduled-followthrough-sweeper.yml under `secrets=GH_TOKEN`).
# Clock: SOLEUR_FT_EARLIEST (forwarded from the directive's `earliest=`) — required, strict
# canonical ISO-8601 UTC; effective cutoff is max(SOLEUR_FT_EARLIEST, PR #14120 merged_at).
#
# `gh api` calls embed query params in the URL and never pass -f (which flips to POST).
#
# RETIREMENT: one-shot soak probe. When #13882 closes, delete all 5 footprint sites and
# re-census via `git grep debug-probe-residue-budget`:
#   1. scripts/followthroughs/debug-probe-residue-budget-13882.sh
#   2. scripts/followthroughs/debug-probe-residue-budget-13882.test.sh
#   3. The `run_suite "scripts/followthroughs/debug-probe-residue-budget-13882"` line in scripts/test-all.sh
#   4. The `scripts/followthroughs/debug-probe-residue-budget-13882` row in scripts/suite-durations.tsv
#   5. The `scripts/followthroughs/debug-probe-residue-budget-13882` row in scripts/suite-shard-legs.tsv
set -uo pipefail

# Rule A xtrace refusal (#7797): must execute before any non-set/shopt command (PROLOGUE_MAX_CMDS=0).
case "$-" in
  *x*)
    if [[ -n "${GH_TOKEN:+x}${GITHUB_TOKEN:+x}${GH_ENTERPRISE_TOKEN:+x}" ]]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

REPO="jikig-ai/soleur"
WORKFLOW="ci.yml"
PR_NUM="14120"
TARGET_SUITE="plugins/soleur/test/debug-probe-residue.test.sh"
MIN_RUNS=5
CAP_MS=10000
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="$HERE/../suite-shard-legs.tsv"

[[ -n "${GH_TOKEN:-}" ]] || { echo "NOT YET: GH_TOKEN not set (secrets= clause)" >&2; exit 2; }
command -v gh      >/dev/null || { echo "NOT YET: gh not on PATH" >&2; exit 2; }
command -v jq      >/dev/null || { echo "NOT YET: jq not on PATH" >&2; exit 2; }
command -v python3 >/dev/null || { echo "NOT YET: python3 not on PATH" >&2; exit 2; }

# Strict ISO-8601 UTC calendar parser -> epoch seconds (fast GNU date first, portable python3 fallback).
iso_epoch() {
  date -u -d "$1" +%s 2>/dev/null && return 0
  python3 - "$1" <<'PY' 2>/dev/null
import datetime, sys
dt = datetime.datetime.strptime(sys.argv[1], "%Y-%m-%dT%H:%M:%SZ")
dt = dt.replace(tzinfo=datetime.timezone.utc)
print(int(dt.timestamp()))
PY
}

CUTOFF="${SOLEUR_FT_EARLIEST:-}"
if [[ -z "$CUTOFF" ]]; then
  echo "NOT YET: no cutoff clock — SOLEUR_FT_EARLIEST unset." >&2
  exit 2
fi
if [[ ! "$CUTOFF" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then
  echo "NOT YET: cutoff '$CUTOFF' is not canonical ISO-8601 UTC (YYYY-MM-DDTHH:MM:SSZ)." >&2
  exit 2
fi
CUTOFF_EPOCH="$(iso_epoch "$CUTOFF" || true)"
if [[ -z "${CUTOFF_EPOCH:-}" ]]; then
  echo "NOT YET: cutoff '$CUTOFF' is not a valid calendar UTC timestamp." >&2
  exit 2
fi

# PR #14120 merge-gate: eliminates pre-merge merge_group sample contamination.
PR_JSON="$(gh api "repos/$REPO/pulls/$PR_NUM")" \
  || { echo "CANNOT ESTABLISH: gh api pulls/$PR_NUM failed" >&2; exit 3; }
PR_STATE="$(printf '%s' "$PR_JSON" | jq -r '.state // empty')" \
  || { echo "CANNOT ESTABLISH: PR #$PR_NUM state parse failed" >&2; exit 3; }
PR_MERGED_AT="$(printf '%s' "$PR_JSON" | jq -r '.merged_at // empty')" \
  || { echo "CANNOT ESTABLISH: PR #$PR_NUM merged_at parse failed" >&2; exit 3; }
if [[ -z "$PR_MERGED_AT" ]]; then
  if [[ "$PR_STATE" == "open" ]]; then
    echo "NOT YET: PR #$PR_NUM not yet merged (state=open)."
    exit 2
  fi
  echo "CANNOT ESTABLISH: PR #$PR_NUM closed without merge (state=${PR_STATE:-unknown})." >&2
  exit 3
fi
if [[ ! "$PR_MERGED_AT" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then
  echo "CANNOT ESTABLISH: PR #$PR_NUM merged_at '$PR_MERGED_AT' is not canonical ISO-8601 UTC." >&2
  exit 3
fi
MERGED_AT_EPOCH="$(iso_epoch "$PR_MERGED_AT" || true)"
if [[ -z "${MERGED_AT_EPOCH:-}" ]]; then
  echo "CANNOT ESTABLISH: PR #$PR_NUM merged_at '$PR_MERGED_AT' failed epoch parse." >&2
  exit 3
fi
EFFECTIVE_CUTOFF="$CUTOFF_EPOCH"
if [[ "$MERGED_AT_EPOCH" -gt "$EFFECTIVE_CUTOFF" ]]; then
  EFFECTIVE_CUTOFF="$MERGED_AT_EPOCH"
fi

WORK="$(mktemp -d)"
case "$WORK" in
  /?*) : ;;
  *) echo "CANNOT ESTABLISH: mktemp failed" >&2; exit 3 ;;
esac
trap 'rm -rf -- "$WORK"' EXIT

# Best-effort preferred leg lookup from scripts/suite-shard-legs.tsv (1-based k -> 0-based artifact).
PREFERRED_ART=""
if [[ -r "$MANIFEST" ]]; then
  LEG_1B="$(awk -F'\t' -v s="$TARGET_SUITE" '$1 == s { print $2; exit }' "$MANIFEST" 2>/dev/null || true)"
  if [[ "$LEG_1B" =~ ^[0-9]+$ ]] && (( 10#$LEG_1B >= 1 )); then
    PREFERRED_ART="suite-timings-scripts-$((10#$LEG_1B - 1))"
  fi
fi

# Completed successful merge_group runs of ci.yml, newest first (URL params only, no -f).
RUNS="$(gh api "repos/$REPO/actions/workflows/$WORKFLOW/runs?event=merge_group&status=completed&per_page=100" \
        --jq '.workflow_runs[] | select(.conclusion == "success") | [.id, .created_at] | @tsv')" \
  || { echo "CANNOT ESTABLISH: gh api runs list failed" >&2; exit 3; }

examined=0
qualifying=0
declare -a sample_ids=()
declare -a sample_ms=()
declare -a breaching=()

while IFS=$'\t' read -r id created; do
  [[ -n "$id" ]] || continue
  created_epoch="$(iso_epoch "$created" || true)"
  [[ -n "${created_epoch:-}" ]] || continue
  [[ "$created_epoch" -le "$EFFECTIVE_CUTOFF" ]] && continue
  examined=$((examined + 1))

  # Paginated artifact listing WITHOUT --jq (applied per page by gh), sorted preferred-leg-first.
  ARTS="$(gh api --paginate "repos/$REPO/actions/runs/$id/artifacts?per_page=100" \
          | jq -s --arg pref "$PREFERRED_ART" \
            '[.[].artifacts[] | select(.name | test("^suite-timings-scripts-[0-9]+$")) | {id: .id, name: .name}] | sort_by([(.name != $pref), (.name | ltrimstr("suite-timings-scripts-") | tonumber)])')" \
    || { echo "CANNOT ESTABLISH: artifacts list for run $id unreadable" >&2; exit 3; }
  narts="$(printf '%s' "$ARTS" | jq 'length')" \
    || { echo "CANNOT ESTABLISH: artifacts length parse failed for run $id" >&2; exit 3; }
  [[ "$narts" -gt 0 ]] || continue  # docs-only merge_group run (0 timing artifacts)

  mkdir -p "$WORK/$id" || { echo "CANNOT ESTABLISH: scratch dir creation failed" >&2; exit 3; }
  run_status="NOT-FOUND"
  run_ms=""
  while IFS= read -r aj; do
    [[ -n "$aj" ]] || continue
    aid="$(printf '%s' "$aj" | jq -r '.id')"
    aname="$(printf '%s' "$aj" | jq -r '.name')"
    zp="$WORK/$id/$aname.zip"
    gh api "repos/$REPO/actions/artifacts/$aid/zip" > "$zp" 2>/dev/null \
      || { echo "CANNOT ESTABLISH: artifact download failed for run $id ($aname)" >&2; exit 3; }

    probe_out="$(python3 - "$zp" "$TARGET_SUITE" <<'PY'
import sys, zipfile

zp, target = sys.argv[1], sys.argv[2]
try:
    with zipfile.ZipFile(zp) as z:
        try:
            fh = z.open("suite-timings.tsv")
        except KeyError:
            print("CANNOT-READ")
            sys.exit(0)
        with fh:
            for raw in fh.read().decode("utf-8").splitlines():
                f = raw.split("\t")
                if not f or f[0] != target:
                    continue
                if len(f) < 2 or not f[1].isdigit():
                    print("SKIP-ROW")
                    sys.exit(0)
                col3 = f[2] if len(f) > 2 else ""
                if col3 == "" or col3.startswith("tmp_delta="):
                    print(f"FOUND {int(f[1])}")
                else:
                    print("SKIP-ROW")
                sys.exit(0)
except (zipfile.BadZipFile, OSError, UnicodeDecodeError):
    print("CANNOT-READ")
    sys.exit(0)
print("NOT-FOUND")
PY
)" || { echo "CANNOT ESTABLISH: suite-timings.tsv inspection failed for run $id ($aname)" >&2; exit 3; }

    case "$probe_out" in
      CANNOT-READ)
        echo "CANNOT ESTABLISH: run $id artifact $aname is corrupt or missing suite-timings.tsv" >&2
        exit 3 ;;
      FOUND\ *)
        run_status="FOUND"
        run_ms="${probe_out#FOUND }"
        break ;;
      SKIP-ROW)
        run_status="SKIP-ROW"
        break ;;
      NOT-FOUND)
        continue ;;
      *)
        echo "CANNOT ESTABLISH: unexpected parser verdict for run $id ($aname): $probe_out" >&2
        exit 3 ;;
    esac
  done < <(printf '%s' "$ARTS" | jq -c '.[]')

  [[ "$run_status" == "FOUND" ]] || continue

  qualifying=$((qualifying + 1))
  sample_ids+=("$id")
  sample_ms+=("$run_ms")
  if [[ "$run_ms" -gt "$CAP_MS" ]]; then
    breaching+=("${id}=${run_ms}ms")
  fi
  [[ "$qualifying" -ge "$MIN_RUNS" ]] && break
done <<< "$RUNS"

if [[ "$qualifying" -lt "$MIN_RUNS" ]]; then
  echo "NOT YET: only $qualifying qualifying post-merge merge_group run(s) after PR #$PR_NUM merged at $PR_MERGED_AT (need $MIN_RUNS; examined $examined)."
  exit 2
fi

stats="$(python3 - "${sample_ms[@]}" <<'PY'
import sys
vals = sorted(int(x) for x in sys.argv[1:])
med = vals[len(vals) // 2]
print(f"{med} {vals[-1]}")
PY
)" || { echo "CANNOT ESTABLISH: stats computation failed" >&2; exit 3; }
median_ms="${stats%% *}"
max_ms="${stats#* }"

summary=""
for i in "${!sample_ids[@]}"; do
  summary="${summary:+${summary}, }${sample_ids[$i]}=${sample_ms[$i]}ms"
done

if [[ "${#breaching[@]}" -gt 0 ]]; then
  echo "FAIL: ${#breaching[@]} of $qualifying sampled post-merge merge_group runs exceeded ${CAP_MS}ms cap (median=${median_ms}ms, max=${max_ms}ms; breaching: ${breaching[*]}; all: $summary)."
  exit 1
fi

echo "PASS: $qualifying qualifying post-merge merge_group runs all <= ${CAP_MS}ms (median=${median_ms}ms, max=${max_ms}ms; runs: $summary)."
exit 0
