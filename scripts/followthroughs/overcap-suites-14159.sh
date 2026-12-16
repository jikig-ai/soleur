#!/usr/bin/env bash
# overcap-suites-14159.sh — post-merge 5-run merge_group verification probe for #14159.
#
# Verifies that the four over-cap suites reduced in PR 1 (Ref #14159, epic #11556)
# measure <= 600,000 ms across 5 consecutive post-merge green artifact-bearing
# `merge_group` runs of `ci.yml`, and signals ACTION REQUIRED (exit 5) once the
# empirical window is satisfied so PR 2 can re-price committed weights and remove
# the four temporary exemption rows from scripts/suite-weight-exemptions.tsv.
#
# Exit semantics (sweep-followthroughs.sh contract):
#   0 = PASS              (5 qualifying post-cutoff green merge_group runs, all 4
#                          medians <= 600000 ms, all 4 temporary exemptions removed
#                          from scripts/suite-weight-exemptions.tsv, and committed
#                          weights in scripts/suite-durations*.tsv <= 600000 ms)
#   1 = FAIL              (5 qualifying runs collected and >= 1 of the 4 suites has
#                          a 5-run median > 600000 ms)
#   2 = NOT YET           (< 5 qualifying post-cutoff runs; cutoff unset/invalid;
#                          GH_TOKEN/gh/jq/python3 missing)
#   3 = CANNOT ESTABLISH  (gh API/zip/parse failure or committed TSV missing/unreadable)
#   5 = ACTION REQUIRED   (5 qualifying runs collected, all 4 medians <= 600000 ms,
#                          but >= 1 temporary exemption row or >600000 ms committed
#                          weight still exists — ready for PR 2 re-price + closure)
#  78 = xtrace refusal while GH_TOKEN is set (#7797)
#
# CREDENTIAL POSTURE: read-only GH_TOKEN (actions:read via scheduled-followthrough-sweeper.yml
# `secrets=GH_TOKEN`). All `gh api` calls are read-only GETs with query params in URL (never -f).
#
# RETIREMENT: one-shot soak probe. When PR 2 re-prices committed weights, removes the
# four temporary exemptions, and closes #14159, delete this file, its .test.sh, and the
# `run_suite "scripts/overcap-suites-14159"` line in scripts/test-all.sh, then run
# `python3 scripts/regenerate-shard-manifest.py --incremental --write`.
set -uo pipefail

# XTRACE REFUSAL (#7797). Never trace shell expansions while GH_TOKEN is present.
case "$-" in
  *x*)
    if [ -n "${GH_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

REPO="jikig-ai/soleur"
WORKFLOW="ci.yml"
MIN_RUNS=5
CAP_MS=600000
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${OVERCAP_14159_REPO_ROOT:-$(cd "$HERE/../.." && pwd)}"

# Tracked repository paths (positively checked by lint-followthrough-varq-ban.sh Rule 3).
EXEMPTIONS_TSV="${OVERCAP_14159_EXEMPTIONS_TSV:-$REPO_ROOT/scripts/suite-weight-exemptions.tsv}"
DURATIONS_LIGHT_TSV="${OVERCAP_14159_DURATIONS_LIGHT_TSV:-$REPO_ROOT/scripts/suite-durations.tsv}"
DURATIONS_HEAVY_TSV="${OVERCAP_14159_DURATIONS_HEAVY_TSV:-$REPO_ROOT/scripts/suite-durations-heavy.tsv}"

# Non-file suite labels in a multi-line bash array (never on VAR= lines).
TARGET_SUITES=(
  "scripts/test-all-affected-c"
  "scripts/test-all-affected-d"
  "scripts/test-all-group-affected"
  "scripts/battery-tag-authorship-mutations"
)

if [ -z "${GH_TOKEN:-}" ]; then
  echo "NOT YET: GH_TOKEN not set (secrets= clause)" >&2
  exit 2
fi
command -v gh >/dev/null || { echo "NOT YET: gh not on PATH" >&2; exit 2; }
command -v jq >/dev/null || { echo "NOT YET: jq not on PATH" >&2; exit 2; }
command -v python3 >/dev/null || { echo "NOT YET: python3 not on PATH" >&2; exit 2; }

iso_epoch() {
  date -u -d "$1" +%s 2>/dev/null && return 0
  date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s 2>/dev/null
}

CUTOFF="${SOLEUR_FT_EARLIEST:-}"
if [ -z "$CUTOFF" ]; then
  echo "NOT YET: no cutoff clock — SOLEUR_FT_EARLIEST unset." >&2
  exit 2
fi
if [[ ! "$CUTOFF" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then
  echo "NOT YET: cutoff '$CUTOFF' is not canonical ISO-8601 UTC (YYYY-MM-DDTHH:MM:SSZ)." >&2
  exit 2
fi
CUTOFF_EPOCH="$(iso_epoch "$CUTOFF" || true)"
if [ -z "${CUTOFF_EPOCH:-}" ]; then
  echo "NOT YET: cutoff '$CUTOFF' is not a parseable ISO timestamp." >&2
  exit 2
fi

for tsv in "$EXEMPTIONS_TSV" "$DURATIONS_LIGHT_TSV" "$DURATIONS_HEAVY_TSV"; do
  if [ ! -r "$tsv" ]; then
    echo "CANNOT ESTABLISH: required committed TSV missing or unreadable: $tsv" >&2
    exit 3
  fi
done

WORK="$(mktemp -d)" || { echo "CANNOT ESTABLISH: mktemp failed" >&2; exit 3; }
trap 'rm -rf "$WORK"' EXIT

RUNS="$(gh api "repos/$REPO/actions/workflows/$WORKFLOW/runs?event=merge_group&status=completed&per_page=50" \
        --jq '.workflow_runs[] | select(.conclusion == "success") | [.id, .created_at] | @tsv')" \
  || { echo "CANNOT ESTABLISH: gh api runs list failed" >&2; exit 3; }

examined=0
qualifying=0
QUAL_IDS=()

while IFS=$'\t' read -r id created; do
  [ -n "$id" ] || continue
  created_epoch="$(iso_epoch "$created" || true)"
  [ -n "${created_epoch:-}" ] || continue
  [ "$created_epoch" -lt "$CUTOFF_EPOCH" ] && continue
  examined=$((examined + 1))

  ARTS="$(gh api --paginate "repos/$REPO/actions/runs/$id/artifacts?per_page=100" \
          | jq -s '[.[].artifacts[] | select(.expired != true) | select(.name | test("^suite-timings-(scripts|scripts-heavy)-[0-9]+$")) | {id: .id, name: .name}]')" \
    || { echo "CANNOT ESTABLISH: artifacts list for run $id unreadable" >&2; exit 3; }
  narts="$(printf '%s' "$ARTS" | jq 'length')" || { echo "CANNOT ESTABLISH: artifacts jq length failed for run $id" >&2; exit 3; }
  [ "$narts" -gt 0 ] || continue

  mkdir -p "$WORK/$id" || { echo "CANNOT ESTABLISH: scratch dir failed" >&2; exit 3; }
  dl_ok=1
  while IFS= read -r aj; do
    [ -n "$aj" ] || continue
    aid="$(printf '%s' "$aj" | jq -r '.id')"
    aname="$(printf '%s' "$aj" | jq -r '.name')"
    gh api "repos/$REPO/actions/artifacts/$aid/zip" > "$WORK/$id/$aname.zip" 2>/dev/null \
      || { dl_ok=0; break; }
  done < <(printf '%s' "$ARTS" | jq -c '.[]')
  if [ "$dl_ok" != 1 ]; then
    echo "CANNOT ESTABLISH: artifact download failed for run $id" >&2
    exit 3
  fi

  extract_rc=0
  extract_out="$(python3 - "$WORK/$id" "$WORK/run-$id.tsv" "${TARGET_SUITES[@]}" <<'PY'
import glob, sys, zipfile

run_dir = sys.argv[1]
out_path = sys.argv[2]
targets = sys.argv[3:]
target_set = set(targets)
found = {}

for zp in sorted(glob.glob(run_dir + "/*.zip")):
    try:
        z = zipfile.ZipFile(zp)
    except zipfile.BadZipFile:
        print("CANNOT-READ")
        sys.exit(0)
    with z:
        try:
            fh = z.open("suite-timings.tsv")
        except KeyError:
            print("CANNOT-READ")
            sys.exit(0)
        with fh:
            for raw in fh.read().decode("utf-8", errors="replace").splitlines():
                fields = raw.split("\t")
                if len(fields) < 2 or fields[0].startswith("__run_boundary"):
                    continue
                label = fields[0]
                if label not in target_set:
                    continue
                verdict = fields[2] if len(fields) > 2 else ""
                if verdict.startswith("skip=") or verdict in ("FAIL", "KILLED", "TRIPWIRE"):
                    continue
                if not fields[1].isdigit():
                    continue
                found[label] = int(fields[1])

if len(found) != len(targets):
    missing = [t for t in targets if t not in found]
    print("INCOMPLETE " + ",".join(missing))
    sys.exit(0)

with open(out_path, "w", encoding="utf-8") as out:
    for t in targets:
        out.write(f"{t}\t{found[t]}\n")
print("QUALIFIED")
PY
)" || extract_rc=$?

  if [ "$extract_rc" -ne 0 ] || [ "$extract_out" = "CANNOT-READ" ]; then
    echo "CANNOT ESTABLISH: run $id timing artifacts unreadable or malformed" >&2
    exit 3
  fi
  if [ "$extract_out" != "QUALIFIED" ]; then
    continue
  fi

  QUAL_IDS+=("$id")
  qualifying=$((qualifying + 1))
  [ "$qualifying" -ge "$MIN_RUNS" ] && break
done <<< "$RUNS"

if [ "$qualifying" -lt "$MIN_RUNS" ]; then
  echo "NOT YET: only $qualifying qualifying post-cutoff green merge_group run(s)"
  echo "  (need $MIN_RUNS; examined $examined; cutoff=$CUTOFF)."
  exit 2
fi

grade_rc=0
python3 - "$WORK" "$CAP_MS" "$EXEMPTIONS_TSV" "$DURATIONS_LIGHT_TSV" "$DURATIONS_HEAVY_TSV" "${QUAL_IDS[*]}" "${TARGET_SUITES[@]}" <<'PY' || grade_rc=$?
import statistics, sys

work_dir = sys.argv[1]
cap_ms = int(sys.argv[2])
exemptions_path = sys.argv[3]
light_path = sys.argv[4]
heavy_path = sys.argv[5]
run_ids = sys.argv[6].split()
targets = sys.argv[7:]

samples = {t: [] for t in targets}
for rid in run_ids:
    p = f"{work_dir}/run-{rid}.tsv"
    with open(p, encoding="utf-8") as fh:
        for line in fh:
            line = line.rstrip("\n")
            if not line:
                continue
            label, ms_s = line.split("\t", 1)
            if label in samples:
                samples[label].append(int(ms_s))

medians = {}
breached = []
for t in targets:
    vals = samples[t]
    if len(vals) != len(run_ids):
        print(f"CANNOT ESTABLISH: missing samples for {t}", file=sys.stderr)
        sys.exit(3)
    med = int(round(statistics.median(vals)))
    medians[t] = med
    if med > cap_ms:
        breached.append((t, med))

def read_tsv_col1(path):
    rows = {}
    with open(path, encoding="utf-8") as fh:
        for raw in fh:
            raw = raw.rstrip("\n")
            if not raw or raw.startswith("#"):
                continue
            parts = raw.split("\t")
            if len(parts) >= 2:
                rows[parts[0]] = parts[1]
    return rows

exempt_rows = read_tsv_col1(exemptions_path)
dur_rows = {}
dur_rows.update(read_tsv_col1(light_path))
dur_rows.update(read_tsv_col1(heavy_path))

print(f"qualifying_runs ({len(run_ids)}): " + " ".join(run_ids))
for t in targets:
    vals_str = ",".join(str(v) for v in samples[t])
    status = "OVER" if medians[t] > cap_ms else "OK"
    print(f"  {t}: median={medians[t]}ms [{status}] (samples={vals_str})")

if breached:
    bad_str = ", ".join(f"{t}={m}ms" for t, m in breached)
    print(f"FAIL: {len(breached)} suite(s) exceed {cap_ms}ms 5-run merge_group median cap: {bad_str}", file=sys.stderr)
    sys.exit(1)

still_exempt = [t for t in targets if t in exempt_rows]
over_committed = []
for t in targets:
    raw_w = dur_rows.get(t)
    if raw_w is None or not raw_w.isdigit() or int(raw_w) > cap_ms:
        over_committed.append((t, raw_w or "missing"))

if still_exempt or over_committed:
    print("ACTION REQUIRED: all 4 suites measure <= 600000ms across 5 post-merge merge_group runs — ready for PR 2:")
    if still_exempt:
        print("  remaining temporary exemptions: " + ", ".join(still_exempt))
    if over_committed:
        print("  committed weights > 600000ms or missing: " + ", ".join(f"{t}={w}" for t, w in over_committed))
    print("  PR 2 commands:")
    print("    python3 scripts/regenerate-shard-manifest.py --runs 5 --write")
    print("    python3 scripts/regenerate-shard-manifest.py --group scripts-heavy --runs 5 --write")
    print("    # remove the 4 #14159 rows from scripts/suite-weight-exemptions.tsv")
    print("    # update scripts/followthroughs/pr-battery-gate-saving-9323.test.sh if needed")
    print("    # retire scripts/followthroughs/overcap-suites-14159.{sh,test.sh} and Close #14159")
    sys.exit(5)

print(f"PASS: all {len(targets)} suites measure <= {cap_ms}ms across {len(run_ids)} post-merge merge_group runs, temporary exemptions removed, committed weights <= {cap_ms}ms.")
sys.exit(0)
PY

exit "$grade_rc"
