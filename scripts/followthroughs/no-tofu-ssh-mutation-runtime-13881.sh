#!/usr/bin/env bash
# no-tofu-ssh-mutation-runtime-13881.sh — post-merge 5-run merge_group timing & ADR-242 repricing probe for #13881.
#
# Verifies #13881 Exit Criterion 1 and CTO Ruling T3 after PR #14184 merges:
#   1. Across 5 completed, successful post-merge `merge_group` runs of ci.yml,
#      `tests/scripts/no-tofu-ssh-mutation` must measure median <= 180,000 ms AND max < 300,000 ms.
#   2. Committed `$ROOT/scripts/suite-durations.tsv` must record `tests/scripts/no-tofu-ssh-mutation`
#      at <= 180,000 ms with `src == measured` (ADR-242 repricing).
#
# Exit semantics (sweep-followthroughs.sh contract):
#   0 = PASS              (PR #14184 merged, 5 qualifying post-merge merge_group runs have
#                          median <= 180,000 ms and max < 300,000 ms, AND suite-durations.tsv
#                          records <= 180,000 ms measured; sweeper auto-closes #13881)
#   1 = FAIL              (5 qualifying runs breach median > 180,000 ms OR max >= 300,000 ms;
#                          triggers ADR-313 --rows arm split follow-up; evaluated BEFORE durations check)
#   2 = NOT YET           (PR #14184 still open; <5 qualifying post-merge runs; zip cap reached;
#                          cutoff unset/unparseable; GH_TOKEN/gh/jq/python3 missing)
#   3 = CANNOT ESTABLISH  (PR #14184 closed without merge; gh API failure; corrupt zip or
#                          missing suite-timings.tsv; missing/malformed/duplicate/unknown-src
#                          row in suite-durations.tsv)
#   5 = ACTION REQUIRED   (5 qualifying runs pass <= 180,000 ms median & < 300,000 ms max, BUT
#                          suite-durations.tsv is still > 180,000 ms or src is floor/estimate;
#                          prints the 5 run IDs, per-run ms, median, max, and ADR-242 reprice line)
#   78 = xtrace refusal while a GitHub token is set (#7797)
#
# Required env: GH_TOKEN (read-only actions:read + pull-requests:read — forwarded by
# scheduled-followthrough-sweeper.yml under `secrets=GH_TOKEN`).
# Clock: SOLEUR_FT_EARLIEST (forwarded from the directive's `earliest=`) — required, strict
# canonical ISO-8601 UTC; effective cutoff is max(SOLEUR_FT_EARLIEST, PR #14184 merged_at).
#
# `gh api` calls embed query params in the URL and never pass -f (which flips to POST).
#
# RETIREMENT: one-shot soak probe. When #13881 closes (and after the 14-day closed-issue
# `follow-through` label sweep), delete all 5 footprint sites and re-census via
# `git grep no-tofu-ssh-mutation-runtime`:
#   1. scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh
#   2. scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.test.sh
#   3. The `run_suite "scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881"` line in scripts/test-all.sh
#   4. The `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881` row in scripts/suite-durations.tsv
#   5. The `scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881` row in scripts/suite-shard-legs.tsv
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
PR_NUM="14184"
TARGET_SUITE="tests/scripts/no-tofu-ssh-mutation"  # repo-path: runtime (suite-id key in suite-durations.tsv, not a file path)
MIN_RUNS=5
MEDIAN_CAP_MS=180000
MAX_CAP_MS=300000
MAX_ZIP_DOWNLOADS=60
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DURATIONS="$ROOT/scripts/suite-durations.tsv"
MANIFEST="$ROOT/scripts/suite-shard-legs.tsv"

[[ -n "${GH_TOKEN:-}" ]] || { echo "NOT YET: GH_TOKEN not set (secrets= clause)" >&2; exit 2; }
command -v gh      >/dev/null || { echo "NOT YET: gh not on PATH" >&2; exit 2; }
command -v jq      >/dev/null || { echo "NOT YET: jq not on PATH" >&2; exit 2; }
command -v python3 >/dev/null || { echo "NOT YET: python3 not on PATH" >&2; exit 2; }

# Strict ISO-8601 UTC calendar parser -> epoch seconds (canonical format enforced at entry;
# fast GNU date first, portable python3 -I fallback).
iso_epoch() {
  local ts="${1:-}"
  [[ "$ts" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || return 1
  date -u -d "$ts" +%s 2>/dev/null && return 0
  python3 -I - "$ts" <<'PY' 2>/dev/null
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

# PR #14184 merge-gate: eliminates pre-merge merge_group sample contamination.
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
MERGED_AT_EPOCH="$(iso_epoch "$PR_MERGED_AT" || true)"
if [[ -z "${MERGED_AT_EPOCH:-}" ]]; then
  echo "CANNOT ESTABLISH: PR #$PR_NUM merged_at '$PR_MERGED_AT' is not a valid canonical UTC timestamp." >&2
  exit 3
fi
EFFECTIVE_CUTOFF_ISO="$CUTOFF"
if [[ "$MERGED_AT_EPOCH" -gt "$CUTOFF_EPOCH" ]]; then
  EFFECTIVE_CUTOFF_ISO="$PR_MERGED_AT"
fi

WORK="$(mktemp -d)"
case "$WORK" in
  /?*) : ;;
  *) echo "CANNOT ESTABLISH: mktemp failed" >&2; exit 3 ;;
esac
trap 'rm -rf -- "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Best-effort preferred leg lookup from $ROOT/scripts/suite-shard-legs.tsv (1-based k -> 0-based artifact).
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
zip_downloads=0
declare -a sample_ids=()
declare -a sample_ms=()

while IFS=$'\t' read -r id created; do
  [[ "$id" =~ ^[0-9]+$ ]] || continue
  # Canonical ISO-8601 UTC strings (YYYY-MM-DDTHH:MM:SSZ) compare lexicographically in pure bash
  # (using `<` + `==` instead of `>` avoids fixture-scan.py misreading `> "$VAR"` as a redirect).
  [[ "$created" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || continue
  [[ "$created" < "$EFFECTIVE_CUTOFF_ISO" || "$created" == "$EFFECTIVE_CUTOFF_ISO" ]] && continue
  examined=$((examined + 1))

  # Paginated artifact listing WITHOUT --jq (applied per page by gh), excluding expired
  # artifacts, deduplicated per artifact name to newest attempt (max_by(.id)), then sorted
  # preferred-leg-first and numeric leg ascending.
  ARTS_TSV="$(gh api --paginate "repos/$REPO/actions/runs/$id/artifacts?per_page=100" \
              | jq -rs --arg pref "$PREFERRED_ART" \
                '[.[].artifacts[] | select(.expired != true and (.name | test("^suite-timings-scripts-[0-9]+$"))) | {id: .id, name: .name}] | group_by(.name) | map(max_by(.id)) | sort_by([(.name != $pref), (.name | ltrimstr("suite-timings-scripts-") | tonumber)]) | .[] | [.id, .name] | @tsv')" \
    || { echo "CANNOT ESTABLISH: artifacts list for run $id unreadable" >&2; exit 3; }
  [[ -n "$ARTS_TSV" ]] || continue  # docs-only merge_group run (0 active timing artifacts)

  mkdir -p "$WORK/$id" || { echo "CANNOT ESTABLISH: scratch dir creation failed" >&2; exit 3; }
  run_status="NOT-FOUND"
  run_ms=""
  while IFS=$'\t' read -r aid aname; do
    [[ "$aid" =~ ^[0-9]+$ && -n "$aname" ]] || continue
    if [[ "$zip_downloads" -ge "$MAX_ZIP_DOWNLOADS" ]]; then
      echo "NOT YET: reached zip download cap ($MAX_ZIP_DOWNLOADS) after $qualifying qualifying run(s) (need $MIN_RUNS; examined $examined)."
      exit 2
    fi
    zip_downloads=$((zip_downloads + 1))
    zp="$WORK/$id/${aname}-${aid}.zip"
    gh api "repos/$REPO/actions/artifacts/$aid/zip" > "$zp" 2>/dev/null \
      || { echo "CANNOT ESTABLISH: artifact download failed for run $id ($aname)" >&2; exit 3; }

    probe_out="$(python3 -I - "$zp" "$TARGET_SUITE" <<'PY'
import sys, zipfile, zlib

zp, target = sys.argv[1], sys.argv[2]
try:
    with zipfile.ZipFile(zp) as z:
        try:
            fh = z.open("suite-timings.tsv")
        except KeyError:
            print("CANNOT-READ")
            sys.exit(0)
        with fh:
            max_bytes = 16 * 1024 * 1024
            raw_bytes = fh.read(max_bytes + 1)
            if len(raw_bytes) > max_bytes:
                print("CANNOT-READ")
                sys.exit(0)
            found_ms = None
            saw_skip = False
            for raw in raw_bytes.decode("utf-8").splitlines():
                f = raw.split("\t")
                if not f or f[0] != target:
                    continue
                if len(f) < 2 or not (f[1].isascii() and f[1].isdigit()):
                    saw_skip = True
                    continue
                ms = int(f[1])
                if ms <= 0:
                    saw_skip = True
                    continue
                # Validate ALL trailing columns f[2:] so 4th-column FAIL/SKIP tags are rejected.
                if all(c == "" or c.startswith("tmp_delta=") for c in f[2:]):
                    found_ms = ms if found_ms is None else max(found_ms, ms)
                else:
                    saw_skip = True
            if saw_skip:
                print("SKIP-ROW")
            elif found_ms is not None:
                print(f"FOUND {found_ms}")
            else:
                print("NOT-FOUND")
except (zipfile.BadZipFile, zipfile.LargeZipFile, zlib.error, EOFError, RuntimeError, OSError, UnicodeDecodeError):
    print("CANNOT-READ")
PY
)" || { echo "CANNOT ESTABLISH: suite-timings.tsv inspection failed for run $id ($aname)" >&2; exit 3; }

    case "$probe_out" in
      CANNOT-READ)
        echo "CANNOT ESTABLISH: run $id artifact $aname is corrupt or missing suite-timings.tsv" >&2
        exit 3 ;;
      FOUND\ *)
        PREFERRED_ART="$aname"
        run_status="FOUND"
        run_ms="${probe_out#FOUND }"
        break ;;
      SKIP-ROW)
        PREFERRED_ART="$aname"
        run_status="SKIP-ROW"
        break ;;
      NOT-FOUND)
        continue ;;
      *)
        echo "CANNOT ESTABLISH: unexpected parser verdict for run $id ($aname): $probe_out" >&2
        exit 3 ;;
    esac
  done <<< "$ARTS_TSV"

  [[ "$run_status" == "FOUND" ]] || continue

  qualifying=$((qualifying + 1))
  sample_ids+=("$id")
  sample_ms+=("$run_ms")
  [[ "$qualifying" -ge "$MIN_RUNS" ]] && break
done <<< "$RUNS"

if [[ "$qualifying" -lt "$MIN_RUNS" ]]; then
  echo "NOT YET: only $qualifying qualifying post-merge merge_group run(s) after PR #$PR_NUM merged at $PR_MERGED_AT (need $MIN_RUNS; examined $examined)."
  exit 2
fi

# Exact doubled-sum median comparison (no even-count int() truncation) and strict max < 300,000 ms.
stats="$(python3 -I - "$MEDIAN_CAP_MS" "$MAX_CAP_MS" "${sample_ms[@]}" <<'PY'
import sys
med_cap = int(sys.argv[1])
max_cap = int(sys.argv[2])
vals = sorted(int(x) for x in sys.argv[3:])
n = len(vals)
med_2x = vals[n // 2] * 2 if n % 2 == 1 else vals[n // 2 - 1] + vals[n // 2]
med_str = f"{med_2x // 2}" if med_2x % 2 == 0 else f"{med_2x / 2:.1f}"
max_ms = vals[-1]
breach_med = 1 if med_2x > 2 * med_cap else 0
breach_max = 1 if max_ms >= max_cap else 0
print(f"{med_str} {max_ms} {breach_med} {breach_max}")
PY
)" || { echo "CANNOT ESTABLISH: stats computation failed" >&2; exit 3; }
read -r median_ms max_ms breach_med breach_max <<< "$stats"

summary=""
for i in "${!sample_ids[@]}"; do
  summary="${summary:+${summary}, }${sample_ids[$i]}=${sample_ms[$i]}ms"
done

# Precedence (CTO Ruling T3): timing breach (exit 1) is evaluated BEFORE suite-durations.tsv check.
if [[ "$breach_med" -eq 1 || "$breach_max" -eq 1 ]]; then
  echo "FAIL: $qualifying post-merge merge_group runs breached target (median=${median_ms}ms cap <=${MEDIAN_CAP_MS}ms, max=${max_ms}ms cap <${MAX_CAP_MS}ms; runs: $summary) — schedule ADR-313 --rows arm split."
  exit 1
fi

# Timing passed; now verify committed $ROOT/scripts/suite-durations.tsv has been ADR-242 repriced.
if [[ ! -r "$DURATIONS" ]]; then
  echo "CANNOT ESTABLISH: suite-durations.tsv not readable at $DURATIONS" >&2
  exit 3
fi

dur_check="$(python3 -I - "$DURATIONS" "$TARGET_SUITE" <<'PY'
import sys
path, target = sys.argv[1], sys.argv[2]
matches = []
try:
    with open(path, "r", encoding="utf-8") as fh:
        for raw in fh:
            line = raw.rstrip("\r\n")
            if not line or line.startswith("#"):
                continue
            cols = line.split("\t")
            if cols and cols[0] == target:
                matches.append(cols)
except OSError as exc:
    print(f"ERR unreadable {exc}")
    sys.exit(0)

if len(matches) == 0:
    print("ERR missing")
elif len(matches) > 1:
    print(f"ERR duplicate count={len(matches)}")
else:
    cols = matches[0]
    if len(cols) != 3:
        print(f"ERR malformed cols={len(cols)}")
    elif not (cols[1].isascii() and cols[1].isdigit()) or int(cols[1]) <= 0:
        print(f"ERR bad-ms val={cols[1]}")
    elif cols[2] not in ("measured", "floor", "estimate"):
        print(f"ERR unknown-src val={cols[2]}")
    else:
        print(f"OK {int(cols[1])} {cols[2]}")
PY
)" || { echo "CANNOT ESTABLISH: suite-durations.tsv parse failed" >&2; exit 3; }

case "$dur_check" in
  OK\ *)
    read -r _ dur_ms dur_src <<< "$dur_check" ;;
  *)
    echo "CANNOT ESTABLISH: suite-durations.tsv row for $TARGET_SUITE invalid ($dur_check)" >&2
    exit 3 ;;
esac

if [[ "$dur_src" != "measured" || "$dur_ms" -gt "$MEDIAN_CAP_MS" ]]; then
  reprice_hint="python3 scripts/regenerate-shard-manifest.py --runs ${qualifying} --write"
  if [[ "$dur_src" == "measured" ]]; then
    reprice_hint="${reprice_hint} (or update ${TARGET_SUITE} to ${median_ms} measured and run python3 scripts/regenerate-shard-manifest.py --incremental --durations scripts/suite-durations.tsv --write)"
  fi
  echo "ACTION REQUIRED: $qualifying post-merge merge_group runs passed (median=${median_ms}ms <= ${MEDIAN_CAP_MS}ms, max=${max_ms}ms < ${MAX_CAP_MS}ms; runs: $summary), but scripts/suite-durations.tsv still records ${TARGET_SUITE}=${dur_ms}ms (${dur_src}). Reprice via ADR-242: ${reprice_hint}."
  exit 5
fi

echo "PASS: $qualifying post-merge merge_group runs passed (median=${median_ms}ms <= ${MEDIAN_CAP_MS}ms, max=${max_ms}ms < ${MAX_CAP_MS}ms; runs: $summary) and scripts/suite-durations.tsv is repriced (${dur_ms}ms ${dur_src})."
exit 0
