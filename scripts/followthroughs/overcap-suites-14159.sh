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
#                          weights in scripts/suite-durations*.tsv <= 600000 ms
#                          with measured provenance)
#   1 = FAIL              (5 qualifying runs collected and >= 1 of the 4 suites has
#                          a 5-run median > 600000 ms)
#   2 = NOT YET           (< 5 qualifying post-cutoff runs; cutoff unset/invalid;
#                          GH_TOKEN/gh/jq/python3 missing)
#   3 = CANNOT ESTABLISH  (gh API/zip/parse failure or committed TSV missing/unreadable/malformed)
#   5 = ACTION REQUIRED   (5 qualifying runs collected, all 4 medians <= 600000 ms,
#                          but >= 1 temporary exemption row or >600000 ms / non-measured
#                          committed weight still exists — ready for PR 2 re-price + closure)
#  78 = xtrace refusal while a GitHub token env var is set (#7797)
#
# CREDENTIAL POSTURE: read-only GH_TOKEN (actions:read via scheduled-followthrough-sweeper.yml
# `secrets=GH_TOKEN`). All `gh api` calls are read-only GETs with query params in URL (never -f).
#
# RETIREMENT: one-shot soak probe. When PR 2 lands after 5 qualifying merge_group runs:
#   1. Delete scripts/followthroughs/overcap-suites-14159.{sh,test.sh} and the
#      `run_suite "scripts/overcap-suites-14159"` line in scripts/test-all.sh.
#   2. Remove the 4 temporary `#14159` rows from scripts/suite-weight-exemptions.tsv.
#   3. Re-price committed weights and shard assignments:
#        python3 scripts/regenerate-shard-manifest.py --runs 5 --write
#        python3 scripts/regenerate-shard-manifest.py --group heavy --runs 5 --write
#   4. Update `realized_saving_min=` in scripts/followthroughs/pr-battery-gate-saving-9323.test.sh
#      if the manifest rebalance shifts the expected value.
#   5. Close #14159 and remove its sweeper label so sweep-followthroughs.sh does not
#      raise SCRIPT_REFUSAL=1 for 14 days after deleting this script:
#        gh issue edit 14159 --remove-label follow-through
set -uo pipefail

# XTRACE REFUSAL (#7797). Never trace shell expansions while any GitHub token is present.
case "$-" in
  *x*)
    if [ -n "${GH_TOKEN:+x}${GITHUB_TOKEN:+x}${GH_ENTERPRISE_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

REPO="jikig-ai/soleur"
WORKFLOW="ci.yml"
MIN_RUNS=5
MAX_DOWNLOADED_RUNS=15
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
  [[ "${1:-}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || return 1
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
case "$WORK" in
  /?*) : ;;
  *) echo "CANNOT ESTABLISH: unsafe scratch dir '$WORK'" >&2; exit 3 ;;
esac
trap 'rm -rf -- "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

RUNS="$(gh api "repos/$REPO/actions/workflows/$WORKFLOW/runs?event=merge_group&status=completed&per_page=50" \
        --jq '.workflow_runs[] | select(.conclusion == "success" and .event == "merge_group" and .status == "completed") | [.id, .created_at] | @tsv')" \
  || { echo "CANNOT ESTABLISH: gh api runs list failed" >&2; exit 3; }

examined=0
qualifying=0
docs_only_or_expired=0
downloaded_runs=0
SEEN_IDS=" "
QUAL_IDS=()
INCOMPLETE_NOTES=()

while IFS=$'\t' read -r id created; do
  [ -n "$id" ] || continue
  if [[ ! "$id" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: non-numeric workflow run id '$id'" >&2
    exit 3
  fi
  case "$SEEN_IDS" in
    *" $id "*) continue ;;
  esac
  SEEN_IDS="${SEEN_IDS}${id} "

  created_epoch="$(iso_epoch "$created" || true)"
  [ -n "${created_epoch:-}" ] || continue
  [ "$created_epoch" -lt "$CUTOFF_EPOCH" ] && continue
  examined=$((examined + 1))

  ARTS="$(gh api --paginate "repos/$REPO/actions/runs/$id/artifacts?per_page=100" \
          | jq -s '[.[].artifacts[] | select(.expired == false) | select(.name | test("^suite-timings-(scripts|scripts-heavy)-[0-9]+$")) | {id: .id, name: .name}] | group_by(.name) | map(max_by(.id))')" \
    || { echo "CANNOT ESTABLISH: artifacts list for run $id unreadable" >&2; exit 3; }
  art_counts="$(printf '%s' "$ARTS" | jq -r '[([.[] | select(.name | test("^suite-timings-scripts-[0-9]+$"))] | length), ([.[] | select(.name | test("^suite-timings-scripts-heavy-[0-9]+$"))] | length)] | @tsv')" \
    || { echo "CANNOT ESTABLISH: artifacts count jq failed for run $id" >&2; exit 3; }
  IFS=$'\t' read -r n_light n_heavy <<< "$art_counts"
  if [ "${n_light:-0}" -eq 0 ] && [ "${n_heavy:-0}" -eq 0 ]; then
    docs_only_or_expired=$((docs_only_or_expired + 1))
    continue
  fi
  if [ "${n_light:-0}" -eq 0 ] || [ "${n_heavy:-0}" -eq 0 ]; then
    if [ "${n_light:-0}" -eq 0 ]; then
      INCOMPLETE_NOTES+=("run $id: missing light timing artifact")
    else
      INCOMPLETE_NOTES+=("run $id: missing heavy timing artifact")
    fi
    continue
  fi

  downloaded_runs=$((downloaded_runs + 1))
  if [ "$downloaded_runs" -gt "$MAX_DOWNLOADED_RUNS" ]; then
    INCOMPLETE_NOTES+=("capped after $MAX_DOWNLOADED_RUNS artifact-bearing runs")
    break
  fi

  mkdir -p "$WORK/$id" || { echo "CANNOT ESTABLISH: scratch dir failed" >&2; exit 3; }
  art_rows="$(printf '%s' "$ARTS" | jq -r '.[] | [.id, .name] | @tsv')" \
    || { echo "CANNOT ESTABLISH: artifacts table jq failed for run $id" >&2; exit 3; }
  dl_ok=1
  dl_err=""
  while IFS=$'\t' read -r aid aname; do
    [ -n "$aid" ] || continue
    if [[ ! "$aid" =~ ^[0-9]+$ ]] || [[ ! "$aname" =~ ^suite-timings-(scripts|scripts-heavy)-[0-9]+$ ]]; then
      echo "CANNOT ESTABLISH: unexpected artifact metadata id='$aid' name='$aname' in run $id" >&2
      exit 3
    fi
    if ! gh api "repos/$REPO/actions/artifacts/$aid/zip" > "$WORK/$id/${aname}-${aid}.zip" 2>"$WORK/dl.err"; then
      dl_err="$(head -c 240 "$WORK/dl.err" 2>/dev/null | tr '\n' ' ' || true)"
      dl_ok=0
      break
    fi
  done <<< "$art_rows"
  if [ "$dl_ok" != 1 ]; then
    echo "CANNOT ESTABLISH: artifact download failed for run $id${dl_err:+ ($dl_err)}" >&2
    exit 3
  fi

  extract_rc=0
  extract_out="$(python3 - "$WORK/$id" "$WORK/run-$id.tsv" "${TARGET_SUITES[@]}" <<'PY'
import glob, os, re, sys, zipfile, zlib

run_dir = sys.argv[1]
out_path = sys.argv[2]
targets = sys.argv[3:]
target_set = set(targets)
found = {}
max_bytes = 20 * 1024 * 1024
ascii_digits = re.compile(r"^[0-9]+$")

for zp in sorted(glob.glob(run_dir + "/*.zip")):
    bname = os.path.basename(zp)
    try:
        z = zipfile.ZipFile(zp)
    except (zipfile.BadZipFile, zipfile.LargeZipFile, zlib.error, EOFError, RuntimeError, OSError) as exc:
        print(f"CANNOT-READ {bname}: {exc}")
        sys.exit(0)
    with z:
        try:
            info = z.getinfo("suite-timings.tsv")
        except KeyError:
            print(f"CANNOT-READ {bname}: missing suite-timings.tsv")
            sys.exit(0)
        if info.file_size > max_bytes:
            print(f"CANNOT-READ {bname}: oversized suite-timings.tsv ({info.file_size}B)")
            sys.exit(0)
        try:
            with z.open(info) as fh:
                raw_bytes = fh.read(max_bytes + 1)
        except (zipfile.BadZipFile, zipfile.LargeZipFile, zlib.error, EOFError, RuntimeError, OSError) as exc:
            print(f"CANNOT-READ {bname}: {exc}")
            sys.exit(0)
        if len(raw_bytes) > max_bytes:
            print(f"CANNOT-READ {bname}: decompressed suite-timings.tsv exceeds {max_bytes}B")
            sys.exit(0)
        for raw in raw_bytes.decode("utf-8", errors="replace").splitlines():
            fields = raw.split("\t")
            if len(fields) < 2 or fields[0].startswith("__run_boundary"):
                continue
            label = fields[0]
            if label not in target_set:
                continue
            verdict = fields[2] if len(fields) > 2 else ""
            if verdict.startswith("skip=") or verdict in ("FAIL", "KILLED", "TRIPWIRE"):
                continue
            if not ascii_digits.fullmatch(fields[1]):
                print(f"CANNOT-READ {bname}: non-numeric duration '{fields[1]}' for {label}")
                sys.exit(0)
            ms = int(fields[1])
            found[label] = max(found.get(label, 0), ms)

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

  if [ "$extract_rc" -ne 0 ]; then
    echo "CANNOT ESTABLISH: run $id timing extraction crashed (rc=$extract_rc)" >&2
    exit 3
  fi
  case "$extract_out" in
    CANNOT-READ*)
      echo "CANNOT ESTABLISH: run $id timing artifacts unreadable or malformed ($extract_out)" >&2
      exit 3
      ;;
    QUALIFIED)
      ;;
    *)
      INCOMPLETE_NOTES+=("run $id: $extract_out")
      continue
      ;;
  esac

  QUAL_IDS+=("$id")
  qualifying=$((qualifying + 1))
  [ "$qualifying" -ge "$MIN_RUNS" ] && break
done <<< "$RUNS"

if [ "$qualifying" -lt "$MIN_RUNS" ]; then
  echo "NOT YET: only $qualifying qualifying post-cutoff green merge_group run(s)"
  echo "  (need $MIN_RUNS; examined $examined; docs-only/expired=$docs_only_or_expired; cutoff=$CUTOFF)."
  if [ "${#QUAL_IDS[@]}" -gt 0 ]; then
    echo "  qualifying so far: ${QUAL_IDS[*]}"
  fi
  if [ "${#INCOMPLETE_NOTES[@]}" -gt 0 ]; then
    echo "  skipped incomplete runs:"
    for note in "${INCOMPLETE_NOTES[@]}"; do
      echo "    - $note"
    done
  fi
  exit 2
fi

grade_rc=0
python3 - "$WORK" "$CAP_MS" "$EXEMPTIONS_TSV" "$DURATIONS_LIGHT_TSV" "$DURATIONS_HEAVY_TSV" "${QUAL_IDS[*]}" "${TARGET_SUITES[@]}" <<'PY' || grade_rc=$?
import re, statistics, sys

ascii_digits = re.compile(r"^[0-9]+$")

try:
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
        raw_med = statistics.median(vals)
        med = int(round(raw_med))
        medians[t] = (raw_med, med)
        if raw_med > cap_ms:
            breached.append((t, raw_med, med))

    def read_exemptions(path):
        rows = {}
        with open(path, encoding="utf-8") as fh:
            for lineno, raw in enumerate(fh, 1):
                raw = raw.rstrip("\n")
                if not raw or raw.startswith("#"):
                    continue
                parts = raw.split("\t")
                if len(parts) < 2:
                    print(f"CANNOT ESTABLISH: malformed TSV row {path}:{lineno} (<2 columns)", file=sys.stderr)
                    sys.exit(3)
                rows[parts[0]] = parts[1]
        return rows

    def read_durations(path, into):
        with open(path, encoding="utf-8") as fh:
            for lineno, raw in enumerate(fh, 1):
                raw = raw.rstrip("\n")
                if not raw or raw.startswith("#"):
                    continue
                parts = raw.split("\t")
                if len(parts) < 2:
                    print(f"CANNOT ESTABLISH: malformed TSV row {path}:{lineno} (<2 columns)", file=sys.stderr)
                    sys.exit(3)
                suite = parts[0]
                raw_w = parts[1]
                src = parts[2] if len(parts) >= 3 else ""
                if not ascii_digits.fullmatch(raw_w):
                    print(f"CANNOT ESTABLISH: non-numeric duration '{raw_w}' in {path}:{lineno}", file=sys.stderr)
                    sys.exit(3)
                w_int = int(raw_w)
                if suite in into:
                    prev_w, prev_src = into[suite]
                    if w_int > prev_w or (w_int == prev_w and prev_src == "measured" and src != "measured"):
                        into[suite] = (w_int, src)
                else:
                    into[suite] = (w_int, src)

    exempt_rows = read_exemptions(exemptions_path)
    dur_rows = {}
    read_durations(light_path, dur_rows)
    read_durations(heavy_path, dur_rows)

    print(f"qualifying_runs ({len(run_ids)}): " + " ".join(run_ids))
    for t in targets:
        vals_str = ",".join(str(v) for v in samples[t])
        raw_med, med = medians[t]
        status = "OVER" if raw_med > cap_ms else "OK"
        print(f"  {t}: median={med}ms [{status}] (samples={vals_str})")

    if breached:
        bad_str = ", ".join(f"{t}={m}ms" for t, _, m in breached)
        print(f"FAIL: {len(breached)} suite(s) exceed {cap_ms}ms 5-run merge_group median cap: {bad_str}", file=sys.stderr)
        sys.exit(1)

    still_exempt = [t for t in targets if t in exempt_rows]
    over_committed = []
    for t in targets:
        entry = dur_rows.get(t)
        if entry is None:
            over_committed.append((t, "missing"))
        else:
            w_int, src = entry
            if w_int > cap_ms or src != "measured":
                over_committed.append((t, f"{w_int}({src or 'unknown'})"))

    if still_exempt or over_committed:
        print("ACTION REQUIRED: all 4 suites measure <= 600000ms across 5 post-merge merge_group runs — ready for PR 2:")
        if still_exempt:
            print("  remaining temporary exemptions: " + ", ".join(still_exempt))
        if over_committed:
            print("  committed weights > 600000ms, missing, or non-measured: " + ", ".join(f"{t}={w}" for t, w in over_committed))
        print("  PR 2 steps:")
        print("    1. delete scripts/followthroughs/overcap-suites-14159.{sh,test.sh} and its run_suite line in scripts/test-all.sh")
        print("    2. remove the 4 #14159 rows from scripts/suite-weight-exemptions.tsv")
        print("    3. python3 scripts/regenerate-shard-manifest.py --runs 5 --write")
        print("    4. python3 scripts/regenerate-shard-manifest.py --group heavy --runs 5 --write")
        print("    5. update realized_saving_min= in scripts/followthroughs/pr-battery-gate-saving-9323.test.sh if shifted")
        print("    6. close #14159 and run: gh issue edit 14159 --remove-label follow-through")
        sys.exit(5)

    print(f"PASS: all {len(targets)} suites measure <= {cap_ms}ms across {len(run_ids)} post-merge merge_group runs, temporary exemptions removed, committed measured weights <= {cap_ms}ms.")
    sys.exit(0)
except SystemExit:
    raise
except Exception as exc:
    print(f"CANNOT ESTABLISH: unexpected grading error: {exc}", file=sys.stderr)
    sys.exit(3)
PY

exit "$grade_rc"
