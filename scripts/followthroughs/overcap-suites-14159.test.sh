#!/usr/bin/env bash
# Guard for scripts/followthroughs/overcap-suites-14159.sh (#14159).
#
# PROPERTY: overcap-suites-14159.sh exits 0 iff >= 5 qualifying post-cutoff green
# merge_group runs confirm all 4 target suites have 5-run medians <= 600,000 ms
# AND all 4 temporary exemptions are absent from scripts/suite-weight-exemptions.tsv
# with committed measured weights <= 600,000 ms in scripts/suite-durations*.tsv.
# Exits 5 (ACTION REQUIRED) when medians <= 600,000 ms but exemptions or >600,000 ms /
# non-measured committed weights remain; exits 1 (FAIL) if any of the 4 suites exceeds
# 600,000 ms; exits 2 (NOT YET) on under-sample/expired/docs-only/partial/missing prereqs;
# exits 3 on API/zip/TSV/metadata errors; exits 78 under bash -x with a GitHub token set.
#
# Fixtures are synthesized (cq-test-fixtures-synthesized-only).
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$HERE/overcap-suites-14159.sh"

# BYTE-IDENTICAL to plugins/soleur/test/test-helpers.sh's assert_fixture_dir().
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

WORK="$(mktemp -d)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
trap 'rm -rf "$WORK"' EXIT

passes=0
fails=0
cases=0
mutants=0
pass() { printf '  PASS: %s\n' "$1"; passes=$((passes + 1)); }
fail() { printf '  FAIL: %s\n' "$1" >&2; fails=$((fails + 1)); }

# Instrument self-test (ADR-193): both helpers must move their counters.
_sp=$passes; _sf=$fails
pass "self-test" >/dev/null 2>&1
fail "self-test" >/dev/null 2>&1
if (( passes != _sp + 1 )) || (( fails != _sf + 1 )); then
  printf 'FATAL: instrument self-test failed (passes=%d fails=%d)\n' "$passes" "$fails" >&2
  exit 2
fi
passes=$_sp; fails=$_sf

FIXTURE_DIR=""
setup() {
  FIXTURE_DIR="$WORK/fx"
  assert_fixture_dir "$FIXTURE_DIR"
  rm -rf "$FIXTURE_DIR"
  mkdir -p "$FIXTURE_DIR/bin" "$FIXTURE_DIR/tsvs"
  : > "$FIXTURE_DIR/calls.log"

  cat > "$FIXTURE_DIR/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "$FIXTURE_DIR/calls.log"
jqargs=()
api_args=()
while [ $# -gt 0 ]; do
  case "$1" in
    --jq) jqargs+=("$2"); shift 2 ;;
    --paginate) shift ;;
    api) shift ;;
    *) api_args+=("$1"); shift ;;
  esac
done
url="${api_args[0]:-}"
out=""
case "$url" in
  repos/jikig-ai/soleur/actions/workflows/ci.yml/runs*)
    out="$FIXTURE_DIR/runs.json" ;;
  repos/jikig-ai/soleur/actions/runs/*/artifacts*)
    id="$(printf '%s' "$url" | sed -nE 's#.*/runs/([0-9]+)/artifacts.*#\1#p')"
    out="$FIXTURE_DIR/arts-$id.json" ;;
  repos/jikig-ai/soleur/actions/artifacts/*/zip)
    aid="$(printf '%s' "$url" | sed -nE 's#.*/artifacts/([0-9]+)/zip.*#\1#p')"
    if [ ! -f "$FIXTURE_DIR/art-$aid.zip" ]; then
      echo "STUB-MISSING-FIXTURE: art-$aid.zip" >&2
      exit 64
    fi
    cat "$FIXTURE_DIR/art-$aid.zip"
    exit 0 ;;
  *)
    echo "STUB-UNEXPECTED: $url" >> "$FIXTURE_DIR/calls.log"
    exit 64 ;;
esac
if [ ! -f "$out" ]; then
  echo "STUB-MISSING-FIXTURE: $out" >&2
  exit 64
fi
if [ "${#jqargs[@]}" -gt 0 ]; then
  jq -r "${jqargs[0]}" < "$out"
else
  cat "$out"
fi
STUB
  chmod +x "$FIXTURE_DIR/bin/gh"
}

mk_tsvs() {
  local mode="$1" # exempt | clean | over-weight | over-weight-boundary | floor-src | bad-exempt | missing
  assert_fixture_dir "$FIXTURE_DIR/tsvs"
  rm -f "$FIXTURE_DIR/tsvs/exemptions.tsv" "$FIXTURE_DIR/tsvs/light.tsv" "$FIXTURE_DIR/tsvs/heavy.tsv"
  if [ "$mode" = "missing" ]; then
    return 0
  fi
  if [ "$mode" = "exempt" ]; then
    cat > "$FIXTURE_DIR/tsvs/exemptions.tsv" <<'TSV'
# suite-weight-exemptions.tsv
scripts/test-all-affected-c	1196214	temp #14159
scripts/test-all-affected-d	987719	temp #14159
scripts/test-all-group-affected	722329	temp #14159
scripts/battery-tag-authorship-mutations	800212	temp #14159
TSV
  elif [ "$mode" = "bad-exempt" ]; then
    cat > "$FIXTURE_DIR/tsvs/exemptions.tsv" <<'TSV'
# suite-weight-exemptions.tsv
malformed-single-column-row
TSV
  else
    cat > "$FIXTURE_DIR/tsvs/exemptions.tsv" <<'TSV'
# suite-weight-exemptions.tsv
tests/scripts/registry-gate-mutation-battery	961014	unrelated #11679
TSV
  fi
  case "$mode" in
    over-weight)
      cat > "$FIXTURE_DIR/tsvs/light.tsv" <<'TSV'
# suite-durations.tsv
scripts/test-all-affected-c	320000	measured
scripts/test-all-affected-d	350000	measured
scripts/test-all-group-affected	25000	measured
TSV
      cat > "$FIXTURE_DIR/tsvs/heavy.tsv" <<'TSV'
# suite-durations-heavy.tsv
scripts/battery-tag-authorship-mutations	701940	measured
TSV
      ;;
    over-weight-boundary)
      cat > "$FIXTURE_DIR/tsvs/light.tsv" <<'TSV'
# suite-durations.tsv
scripts/test-all-affected-c	600001	measured
scripts/test-all-affected-d	600000	measured
scripts/test-all-group-affected	600000	measured
TSV
      cat > "$FIXTURE_DIR/tsvs/heavy.tsv" <<'TSV'
# suite-durations-heavy.tsv
scripts/battery-tag-authorship-mutations	600000	measured
TSV
      ;;
    floor-src)
      cat > "$FIXTURE_DIR/tsvs/light.tsv" <<'TSV'
# suite-durations.tsv
scripts/test-all-affected-c	320000	measured
scripts/test-all-affected-d	350000	measured
scripts/test-all-group-affected	25000	floor
TSV
      cat > "$FIXTURE_DIR/tsvs/heavy.tsv" <<'TSV'
# suite-durations-heavy.tsv
scripts/battery-tag-authorship-mutations	90000	measured
TSV
      ;;
    *)
      cat > "$FIXTURE_DIR/tsvs/light.tsv" <<'TSV'
# suite-durations.tsv
scripts/test-all-affected-c	320000	measured
scripts/test-all-affected-d	350000	measured
scripts/test-all-group-affected	25000	measured
TSV
      cat > "$FIXTURE_DIR/tsvs/heavy.tsv" <<'TSV'
# suite-durations-heavy.tsv
scripts/battery-tag-authorship-mutations	90000	measured
TSV
      ;;
  esac
}

mk_runs() {
  local out="$1"; shift
  assert_fixture_dir "$out"
  {
    printf '{"workflow_runs": ['
    local first=1
    for pair in "$@"; do
      [ "$first" = 1 ] || printf ','
      first=0
      printf '{"id": %s, "created_at": "%s", "conclusion": "success", "event": "merge_group", "status": "completed"}' \
        "${pair%%:*}" "${pair#*:}"
    done
    printf ']}'
  } > "$out"
}

mk_qualifying_run() {
  # mk_qualifying_run <rid> <ms_c> <ms_d> <ms_g> <ms_b> [verdict_b]
  local rid="$1" ms_c="$2" ms_d="$3" ms_g="$4" ms_b="$5" vb="${6:-PASS}"
  assert_fixture_dir "$FIXTURE_DIR"
  cat > "$FIXTURE_DIR/arts-$rid.json" <<JSON
{"artifacts": [
  {"id": ${rid}01, "name": "suite-timings-scripts-0", "expired": false},
  {"id": ${rid}02, "name": "suite-timings-scripts-heavy-1", "expired": false}
]}
JSON
  python3 - "$FIXTURE_DIR" "$rid" "$ms_c" "$ms_d" "$ms_g" "$ms_b" "$vb" <<'PY'
import os, sys, zipfile
d, rid, ms_c, ms_d, ms_g, ms_b, vb = sys.argv[1:8]
light_tsv = (
    f"scripts/test-all-affected-c\t{ms_c}\tPASS\n"
    f"scripts/test-all-affected-d\t{ms_d}\tPASS\n"
    f"scripts/test-all-group-affected\t{ms_g}\tPASS\n"
)
heavy_tsv = f"scripts/battery-tag-authorship-mutations\t{ms_b}\t{vb}\n"
with zipfile.ZipFile(os.path.join(d, f"art-{rid}01.zip"), "w") as z:
    z.writestr("suite-timings.tsv", light_tsv)
with zipfile.ZipFile(os.path.join(d, f"art-{rid}02.zip"), "w") as z:
    z.writestr("suite-timings.tsv", heavy_tsv)
PY
}

mk_docs_only_run() {
  local rid="$1"
  assert_fixture_dir "$FIXTURE_DIR"
  printf '{"artifacts": []}\n' > "$FIXTURE_DIR/arts-$rid.json"
}

mk_expired_run() {
  local rid="$1"
  assert_fixture_dir "$FIXTURE_DIR"
  cat > "$FIXTURE_DIR/arts-$rid.json" <<JSON
{"artifacts": [
  {"id": ${rid}01, "name": "suite-timings-scripts-0", "expired": true},
  {"id": ${rid}02, "name": "suite-timings-scripts-heavy-1", "expired": true}
]}
JSON
}

mk_bad_zip_run() {
  local rid="$1"
  assert_fixture_dir "$FIXTURE_DIR"
  cat > "$FIXTURE_DIR/arts-$rid.json" <<JSON
{"artifacts": [
  {"id": ${rid}01, "name": "suite-timings-scripts-0", "expired": false},
  {"id": ${rid}02, "name": "suite-timings-scripts-heavy-1", "expired": false}
]}
JSON
  python3 - "$FIXTURE_DIR" "$rid" <<'PY'
import os, sys, zipfile
d, rid = sys.argv[1:3]
with zipfile.ZipFile(os.path.join(d, f"art-{rid}01.zip"), "w") as z:
    z.writestr("other.txt", "nope\n")
with zipfile.ZipFile(os.path.join(d, f"art-{rid}02.zip"), "w") as z:
    z.writestr("suite-timings.tsv", "scripts/battery-tag-authorship-mutations\t90000\tPASS\n")
PY
}

run_probe() {
  local target="${1:-$PROBE}"
  local rc=0
  local _fx="$FIXTURE_DIR"
  PATH="$_fx/bin:$PATH" \
    GH_TOKEN="${TEST_GH_TOKEN-fake-token}" \
    FIXTURE_DIR="$_fx" \
    SOLEUR_FT_EARLIEST="${SOLEUR_FT_EARLIEST-2099-06-01T00:00:00Z}" \
    OVERCAP_14159_EXEMPTIONS_TSV="$_fx/tsvs/exemptions.tsv" \
    OVERCAP_14159_DURATIONS_LIGHT_TSV="$_fx/tsvs/light.tsv" \
    OVERCAP_14159_DURATIONS_HEAVY_TSV="$_fx/tsvs/heavy.tsv" \
    bash "$target" > "$_fx/out.log" 2>&1 || rc=$?
  LAST_RC="$rc"
  LAST_OUT="$(cat "$_fx/out.log")"
}

expect_rc() {
  local label="$1" want="$2"
  cases=$((cases + 1))
  run_probe
  if [ "$LAST_RC" = "$want" ] && ! grep -qF 'STUB-UNEXPECTED:' "$FIXTURE_DIR/calls.log"; then
    pass "$label (rc=$LAST_RC)"
  else
    fail "$label: rc=$LAST_RC want=$want unexpected=$(grep -cF 'STUB-UNEXPECTED:' "$FIXTURE_DIR/calls.log" || true) — $(printf '%s' "$LAST_OUT" | tail -3)"
  fi
}

echo "=== overcap-suites-14159 guard ==="

# Case 1: bash -x with GH_TOKEN refuses exit 78
cases=$((cases + 1))
setup; mk_tsvs clean
_xrc=0
_fx="$FIXTURE_DIR"
_xout="$(PATH="$_fx/bin:$PATH" GH_TOKEN=fake-secret FIXTURE_DIR="$_fx" \
  SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" bash -x "$PROBE" 2>&1)" || _xrc=$?
if [ "$_xrc" = "78" ] && grep -qF '[FATAL] refusing to trace' <<<"$_xout" && [ ! -s "$FIXTURE_DIR/calls.log" ]; then
  pass "xtrace with GH_TOKEN refuses exit 78 before any gh call"
else
  fail "xtrace refusal: rc=$_xrc calls=$(wc -l < "$FIXTURE_DIR/calls.log")"
fi

# Case 2: missing GH_TOKEN -> NOT YET (2)
setup; mk_tsvs clean; mk_runs "$FIXTURE_DIR/runs.json"
TEST_GH_TOKEN="" expect_rc "missing GH_TOKEN -> NOT YET" 2

# Case 3: missing SOLEUR_FT_EARLIEST -> NOT YET (2)
setup; mk_tsvs clean; mk_runs "$FIXTURE_DIR/runs.json"
SOLEUR_FT_EARLIEST="" expect_rc "missing SOLEUR_FT_EARLIEST -> NOT YET" 2

# Case 4: non-ISO SOLEUR_FT_EARLIEST -> NOT YET (2)
setup; mk_tsvs clean; mk_runs "$FIXTURE_DIR/runs.json"
SOLEUR_FT_EARLIEST="yesterday" expect_rc "non-ISO SOLEUR_FT_EARLIEST -> NOT YET" 2

# Case 5: missing committed TSV -> CANNOT ESTABLISH (3)
setup; mk_tsvs missing; mk_runs "$FIXTURE_DIR/runs.json"
expect_rc "missing committed TSV -> CANNOT ESTABLISH" 3

# Case 6: gh runs-list failure -> CANNOT ESTABLISH (3)
setup; mk_tsvs clean
expect_rc "gh runs-list failure -> CANNOT ESTABLISH" 3

# Case 7: gh artifacts failure -> CANNOT ESTABLISH (3)
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" "9001:2099-06-02T00:00:00Z"
expect_rc "gh artifacts failure -> CANNOT ESTABLISH" 3

# Case 8: artifact zip missing suite-timings.tsv -> CANNOT ESTABLISH (3)
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" "9001:2099-06-02T00:00:00Z"
mk_bad_zip_run 9001
expect_rc "malformed zip missing suite-timings.tsv -> CANNOT ESTABLISH" 3

# Case 9: < 5 post-cutoff qualifying runs (4 post-cutoff + 2 pre-cutoff) -> NOT YET (2)
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" \
  "9006:2099-06-06T00:00:00Z" "9005:2099-06-05T00:00:00Z" \
  "9004:2099-06-04T00:00:00Z" "9003:2099-06-03T00:00:00Z" \
  "9002:2099-05-30T00:00:00Z" "9001:2099-05-29T00:00:00Z"
for r in 9006 9005 9004 9003 9002 9001; do mk_qualifying_run "$r" 320000 350000 25000 90000; done
expect_rc "4 post-cutoff + 2 pre-cutoff -> NOT YET" 2

# Case 10: expired + docs-only runs skipped (4 valid + 1 expired + 1 docs-only) -> NOT YET (2)
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" \
  "9006:2099-06-06T00:00:00Z" "9005:2099-06-05T00:00:00Z" \
  "9004:2099-06-04T00:00:00Z" "9003:2099-06-03T00:00:00Z" \
  "9002:2099-06-02T00:00:00Z" "9001:2099-06-01T00:00:00Z"
for r in 9006 9005 9004 9003; do mk_qualifying_run "$r" 320000 350000 25000 90000; done
mk_expired_run 9002
mk_docs_only_run 9001
expect_rc "expired and docs-only runs do not count toward 5 -> NOT YET" 2

# Case 11: run with FAIL verdict on 1 suite does not qualify -> NOT YET (2)
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002; do mk_qualifying_run "$r" 320000 350000 25000 90000; done
mk_qualifying_run 9001 320000 350000 25000 90000 FAIL
expect_rc "run with FAIL verdict on one suite does not qualify -> NOT YET" 2

# Case 12: 5 qualifying runs, 1st suite median > 600000 -> FAIL (1)
setup; mk_tsvs exempt
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002 9001; do mk_qualifying_run "$r" 650000 350000 25000 90000; done
expect_rc "1st suite median > 600000 -> FAIL" 1

# Case 13: 5 qualifying runs, 1st-3rd <= 600000, 4th suite median > 600000 -> FAIL (1)
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002 9001; do mk_qualifying_run "$r" 320000 350000 25000 650000; done
expect_rc "4th suite median > 600000 (stop-at-first guard) -> FAIL" 1

# Case 14: 5 qualifying runs <= 600000, exemptions still present -> ACTION REQUIRED (5)
setup; mk_tsvs exempt
mk_runs "$FIXTURE_DIR/runs.json" \
  "9008:2099-06-08T00:00:00Z" "9007:2099-06-07T00:00:00Z" \
  "9006:2099-06-06T00:00:00Z" "9005:2099-06-05T00:00:00Z" \
  "9004:2099-06-04T00:00:00Z" "9003:2099-06-03T00:00:00Z" \
  "9002:2099-06-02T00:00:00Z" "9001:2099-06-01T00:00:00Z"
mk_docs_only_run 9008
mk_qualifying_run 9007 310000 340000 22000 85000
mk_expired_run 9006
mk_qualifying_run 9005 320000 350000 25000 90000
mk_docs_only_run 9004
mk_qualifying_run 9003 330000 360000 24000 95000
mk_qualifying_run 9002 315000 345000 26000 88000
mk_qualifying_run 9001 325000 355000 23000 92000
cases=$((cases + 1))
run_probe
if [ "$LAST_RC" = "5" ] && grep -qF 'ACTION REQUIRED:' <<<"$LAST_OUT" \
   && grep -qF '9007 9005 9003 9002 9001' <<<"$LAST_OUT" \
   && grep -qF 'scripts/test-all-affected-c: median=320000ms' <<<"$LAST_OUT" \
   && grep -qF -- '--group heavy --runs 5 --write' <<<"$LAST_OUT" \
   && grep -qF 'gh issue edit 14159 --remove-label follow-through' <<<"$LAST_OUT" \
   && ! grep -qF 'STUB-UNEXPECTED:' "$FIXTURE_DIR/calls.log"; then
  pass "5 qualifying <= 600000 with exemptions present -> ACTION REQUIRED (rc=5) + accurate PR 2 guidance"
else
  fail "exemptions present: rc=$LAST_RC out=$(printf '%s' "$LAST_OUT" | tail -8)"
fi

# Case 15: 5 qualifying runs <= 600000, exemptions removed, committed weight > 600000 -> ACTION REQUIRED (5)
setup; mk_tsvs over-weight
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002 9001; do mk_qualifying_run "$r" 320000 350000 25000 90000; done
expect_rc "exemptions removed but committed weight > 600000 -> ACTION REQUIRED" 5

# Case 16: Must-PASS non-canonical input — 5 qualifying runs interspersed with 2 docs-only + 1 expired,
# exemptions removed and committed weights <= 600000 -> PASS (0), plus --paginate & no -f check
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" \
  "9008:2099-06-08T00:00:00Z" "9007:2099-06-07T00:00:00Z" \
  "9006:2099-06-06T00:00:00Z" "9005:2099-06-05T00:00:00Z" \
  "9004:2099-06-04T00:00:00Z" "9003:2099-06-03T00:00:00Z" \
  "9002:2099-06-02T00:00:00Z" "9001:2099-06-01T00:00:00Z"
mk_docs_only_run 9008
mk_qualifying_run 9007 310000 340000 22000 85000
mk_expired_run 9006
mk_qualifying_run 9005 320000 350000 25000 90000
mk_docs_only_run 9004
mk_qualifying_run 9003 330000 360000 24000 95000
mk_qualifying_run 9002 315000 345000 26000 88000
mk_qualifying_run 9001 325000 355000 23000 92000
cases=$((cases + 1))
run_probe
if [ "$LAST_RC" = "0" ] && grep -qF 'PASS: all 4 suites measure <= 600000ms' <<<"$LAST_OUT" \
   && grep -qF '9007 9005 9003 9002 9001' <<<"$LAST_OUT" \
   && grep -qF -- '--paginate repos/jikig-ai/soleur/actions/runs/9007/artifacts?per_page=100' "$FIXTURE_DIR/calls.log" \
   && ! grep -qE '(^| )(-f|-F|--field|--raw-field)( |$)' "$FIXTURE_DIR/calls.log" \
   && ! grep -qF 'STUB-UNEXPECTED:' "$FIXTURE_DIR/calls.log"; then
  pass "5 qualifying interspersed with docs-only+expired, clean TSVs -> PASS (rc=0) + GET/--paginate verified"
else
  fail "must-pass non-canonical: rc=$LAST_RC out=$(printf '%s' "$LAST_OUT" | tail -5)"
fi

# Case 17: SIGPIPE-ignored failable download stub exits 3 cleanly
cases=$((cases + 1))
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" "9001:2099-06-02T00:00:00Z"
cat > "$FIXTURE_DIR/arts-9001.json" <<'JSON'
{"artifacts": [
  {"id": 900101, "name": "suite-timings-scripts-0", "expired": false},
  {"id": 900102, "name": "suite-timings-scripts-heavy-1", "expired": false}
]}
JSON
_sprc=0
( trap '' PIPE; run_probe; exit "$LAST_RC" ) || _sprc=$?
if [ "$_sprc" = "3" ]; then
  pass "SIGPIPE-ignored failable download stub exits 3 cleanly"
else
  fail "SIGPIPE-ignored failable download stub: rc=$_sprc want=3"
fi

# Case 18: non-merge_group or in_progress runs are filtered out by jq -> NOT YET (2)
setup; mk_tsvs clean
cat > "$FIXTURE_DIR/runs.json" <<'JSON'
{"workflow_runs": [
  {"id": 9005, "created_at": "2099-06-05T00:00:00Z", "conclusion": "success", "event": "merge_group", "status": "completed"},
  {"id": 9004, "created_at": "2099-06-04T00:00:00Z", "conclusion": "success", "event": "merge_group", "status": "completed"},
  {"id": 9003, "created_at": "2099-06-03T00:00:00Z", "conclusion": "success", "event": "merge_group", "status": "completed"},
  {"id": 9002, "created_at": "2099-06-02T00:00:00Z", "conclusion": "success", "event": "pull_request", "status": "completed"},
  {"id": 9001, "created_at": "2099-06-01T00:00:00Z", "conclusion": "success", "event": "merge_group", "status": "in_progress"}
]}
JSON
for r in 9005 9004 9003 9002 9001; do mk_qualifying_run "$r" 320000 350000 25000 90000; done
cases=$((cases + 1))
run_probe
if [ "$LAST_RC" = "2" ] && grep -qF 'only 3 qualifying' <<<"$LAST_OUT" \
   && ! grep -qF 'STUB-UNEXPECTED:' "$FIXTURE_DIR/calls.log"; then
  pass "pull_request and in_progress runs both filtered out (only 3 qualifying) -> NOT YET (rc=2)"
else
  fail "event/status filter: rc=$LAST_RC out=$(printf '%s' "$LAST_OUT" | tail -4)"
fi

# Case 19: exact boundary 600000 ms median passes -> PASS (0)
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002 9001; do mk_qualifying_run "$r" 600000 600000 600000 600000; done
expect_rc "exact 600000 ms boundary median -> PASS" 0

# Case 20: exact boundary 600001 ms median fails -> FAIL (1)
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002 9001; do mk_qualifying_run "$r" 600001 600000 600000 600000; done
expect_rc "exact 600001 ms boundary median -> FAIL" 1

# Case 21: exact boundary 600001 ms committed weight -> ACTION REQUIRED (5)
setup; mk_tsvs over-weight-boundary
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002 9001; do mk_qualifying_run "$r" 320000 350000 25000 90000; done
expect_rc "exact 600001 ms committed weight -> ACTION REQUIRED" 5

# Case 22: partial run missing heavy artifact skipped without downloading zips -> NOT YET (2)
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002; do mk_qualifying_run "$r" 320000 350000 25000 90000; done
cat > "$FIXTURE_DIR/arts-9001.json" <<'JSON'
{"artifacts": [{"id": 900101, "name": "suite-timings-scripts-0", "expired": false}]}
JSON
cases=$((cases + 1))
run_probe
if [ "$LAST_RC" = "2" ] && grep -qF 'missing heavy timing artifact' <<<"$LAST_OUT" \
   && ! grep -qF '/artifacts/900101/zip' "$FIXTURE_DIR/calls.log"; then
  pass "partial run missing heavy artifact skipped before zip download -> NOT YET (rc=2)"
else
  fail "partial run missing heavy: rc=$LAST_RC out=$(printf '%s' "$LAST_OUT" | tail -5)"
fi

# Case 23: skip=relevance verdict disqualifies run -> NOT YET (2)
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002; do mk_qualifying_run "$r" 320000 350000 25000 90000; done
mk_qualifying_run 9001 320000 350000 25000 90000 skip=relevance
expect_rc "skip=relevance verdict disqualifies run -> NOT YET" 2

# Case 24: duplicate re-run attempt artifact name selects max_by(.id) -> PASS (0)
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002; do mk_qualifying_run "$r" 320000 350000 25000 90000; done
cat > "$FIXTURE_DIR/arts-9001.json" <<'JSON'
{"artifacts": [
  {"id": 900101, "name": "suite-timings-scripts-0", "expired": false},
  {"id": 900109, "name": "suite-timings-scripts-0", "expired": false},
  {"id": 900102, "name": "suite-timings-scripts-heavy-1", "expired": false}
]}
JSON
python3 - "$FIXTURE_DIR" <<'PY'
import os, sys, zipfile
d = sys.argv[1]
# Older attempt 900101 had a FAIL verdict; newer attempt 900109 passed <= cap.
with zipfile.ZipFile(os.path.join(d, "art-900101.zip"), "w") as z:
    z.writestr("suite-timings.tsv", "scripts/test-all-affected-c\t999999\tFAIL\nscripts/test-all-affected-d\t999999\tFAIL\nscripts/test-all-group-affected\t999999\tFAIL\n")
with zipfile.ZipFile(os.path.join(d, "art-900109.zip"), "w") as z:
    z.writestr("suite-timings.tsv", "scripts/test-all-affected-c\t320000\tPASS\nscripts/test-all-affected-d\t350000\tPASS\nscripts/test-all-group-affected\t25000\tPASS\n")
with zipfile.ZipFile(os.path.join(d, "art-900102.zip"), "w") as z:
    z.writestr("suite-timings.tsv", "scripts/battery-tag-authorship-mutations\t90000\tPASS\n")
PY
cases=$((cases + 1))
run_probe
if [ "$LAST_RC" = "0" ] && grep -qF '/artifacts/900109/zip' "$FIXTURE_DIR/calls.log" \
   && ! grep -qF '/artifacts/900101/zip' "$FIXTURE_DIR/calls.log"; then
  pass "duplicate re-run artifact selects max_by(.id) only -> PASS (rc=0)"
else
  fail "duplicate re-run artifact: rc=$LAST_RC out=$(printf '%s' "$LAST_OUT" | tail -4)"
fi

# Case 25: traversal-shaped workflow run id rejected fail-closed -> CANNOT ESTABLISH (3)
setup; mk_tsvs clean
cat > "$FIXTURE_DIR/runs.json" <<'JSON'
{"workflow_runs": [
  {"id": "../evil", "created_at": "2099-06-05T00:00:00Z", "conclusion": "success", "event": "merge_group", "status": "completed"}
]}
JSON
cases=$((cases + 1))
run_probe
if [ "$LAST_RC" = "3" ] && grep -qF "non-numeric workflow run id '../evil'" <<<"$LAST_OUT" \
   && ! grep -qF '/artifacts' "$FIXTURE_DIR/calls.log" \
   && ! grep -qF 'STUB-UNEXPECTED:' "$FIXTURE_DIR/calls.log"; then
  pass "traversal-shaped run id rejected before artifacts API call -> CANNOT ESTABLISH (rc=3)"
else
  fail "traversal-shaped run id: rc=$LAST_RC out=$(printf '%s' "$LAST_OUT" | tail -4)"
fi

# Case 26: malformed 1-column exemption TSV row rejected fail-closed -> CANNOT ESTABLISH (3)
setup; mk_tsvs bad-exempt
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002 9001; do mk_qualifying_run "$r" 320000 350000 25000 90000; done
expect_rc "malformed 1-column exemption row -> CANNOT ESTABLISH" 3

# Case 27: committed duration with non-measured (floor) provenance -> ACTION REQUIRED (5)
setup; mk_tsvs floor-src
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002 9001; do mk_qualifying_run "$r" 320000 350000 25000 90000; done
expect_rc "committed weight with floor provenance -> ACTION REQUIRED" 5

# --- Mutation controls (Guard 2) --------------------------------------------
make_mutant() {
  local name="$1" old="$2" new="$3"
  local mdir="$WORK/mut-$name"
  assert_fixture_dir "$mdir"
  mkdir -p "$mdir" || return 1
  python3 - "$PROBE" "$mdir/probe.sh" "$old" "$new" <<'PY' || return 1
import sys
src, dst, old, new = sys.argv[1:5]
s = open(src, encoding="utf-8").read()
assert s.count(old) == 1, f"expected 1 occurrence of {old!r}, got {s.count(old)}"
open(dst, "w", encoding="utf-8").write(s.replace(old, new, 1))
PY
  chmod +x "$mdir/probe.sh" || return 1
  printf '%s' "$mdir/probe.sh"
}

# Mutant 1: remove expired == false filter -> expired run falsely qualifies (paired with $PROBE rc=2 control)
mutants=$((mutants + 1)); cases=$((cases + 1))
M1="$(make_mutant expired 'select(.expired == false) | ' '')" || exit 2
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002; do mk_qualifying_run "$r" 320000 350000 25000 90000; done
mk_expired_run 9001
# Supply zip payloads for the expired run so bypassing the filter lets it qualify as PASS!
python3 - "$FIXTURE_DIR" <<'PY'
import os, sys, zipfile
d = sys.argv[1]
with zipfile.ZipFile(os.path.join(d, "art-900101.zip"), "w") as z:
    z.writestr("suite-timings.tsv", "scripts/test-all-affected-c\t320000\tPASS\nscripts/test-all-affected-d\t350000\tPASS\nscripts/test-all-group-affected\t25000\tPASS\n")
with zipfile.ZipFile(os.path.join(d, "art-900102.zip"), "w") as z:
    z.writestr("suite-timings.tsv", "scripts/battery-tag-authorship-mutations\t90000\tPASS\n")
PY
run_probe "$PROBE"
_m1_ctrl="$LAST_RC"
run_probe "$M1"
if [ "$_m1_ctrl" = "2" ] && [ "$LAST_RC" = "0" ]; then
  pass "mutant M1 (drop expired filter) flips control rc=2 -> mutant rc=0 — filter is load-bearing"
else
  fail "mutant M1: expected control=2 & mutant=0, got control=$_m1_ctrl mutant=$LAST_RC"
fi

# Mutant 2: disable cutoff check -> pre-cutoff run falsely qualifies
mutants=$((mutants + 1)); cases=$((cases + 1))
# shellcheck disable=SC2016
M2="$(make_mutant cutoff '[ "$created_epoch" -lt "$CUTOFF_EPOCH" ] && continue' ': # cutoff disabled')" || exit 2
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-05-01T00:00:00Z"
for r in 9005 9004 9003 9002 9001; do mk_qualifying_run "$r" 320000 350000 25000 90000; done
run_probe "$M2"
if [ "$LAST_RC" = "0" ]; then
  pass "mutant M2 (disable cutoff) falsely passes on pre-cutoff run — cutoff is load-bearing"
else
  fail "mutant M2: expected rc=0 (false pass), got rc=$LAST_RC"
fi

# Mutant 3: disable raw_med > cap_ms check -> 4th-suite breach falsely passes
mutants=$((mutants + 1)); cases=$((cases + 1))
M3="$(make_mutant cap 'if raw_med > cap_ms:' 'if False:')" || exit 2
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002 9001; do mk_qualifying_run "$r" 320000 350000 25000 650000; done
run_probe "$M3"
if [ "$LAST_RC" = "0" ]; then
  pass "mutant M3 (disable cap check) falsely passes on 4th-suite breach — cap check is load-bearing"
else
  fail "mutant M3: expected rc=0 (false pass), got rc=$LAST_RC"
fi

# Mutant 4: disable exemption presence check -> exempt TSV falsely passes as rc=0 instead of rc=5
mutants=$((mutants + 1)); cases=$((cases + 1))
M4="$(make_mutant exempt 'still_exempt = [t for t in targets if t in exempt_rows]' 'still_exempt = []')" || exit 2
setup; mk_tsvs exempt
mk_runs "$FIXTURE_DIR/runs.json" \
  "9005:2099-06-05T00:00:00Z" "9004:2099-06-04T00:00:00Z" \
  "9003:2099-06-03T00:00:00Z" "9002:2099-06-02T00:00:00Z" \
  "9001:2099-06-01T00:00:00Z"
for r in 9005 9004 9003 9002 9001; do mk_qualifying_run "$r" 320000 350000 25000 90000; done
run_probe "$M4"
if [ "$LAST_RC" = "0" ]; then
  pass "mutant M4 (disable exemption check) falsely exits 0 — exemption gate is load-bearing"
else
  fail "mutant M4: expected rc=0 (false pass), got rc=$LAST_RC"
fi

# Mutant 5: disable xtrace refusal -> bash -x with GH_TOKEN continues into gh calls and exits 2
mutants=$((mutants + 1)); cases=$((cases + 1))
M5="$(make_mutant xtrace 'exit 78' ': # xtrace disabled')" || exit 2
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json"
_m5rc=0
_fx="$FIXTURE_DIR"
PATH="$_fx/bin:$PATH" GH_TOKEN=fake-secret FIXTURE_DIR="$_fx" \
  SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" \
  OVERCAP_14159_EXEMPTIONS_TSV="$_fx/tsvs/exemptions.tsv" \
  OVERCAP_14159_DURATIONS_LIGHT_TSV="$_fx/tsvs/light.tsv" \
  OVERCAP_14159_DURATIONS_HEAVY_TSV="$_fx/tsvs/heavy.tsv" \
  bash -x "$M5" >/dev/null 2>&1 || _m5rc=$?
if [ "$_m5rc" = "2" ] && [ -s "$FIXTURE_DIR/calls.log" ]; then
  pass "mutant M5 (disable xtrace refusal) proceeds to gh api and exits 2 — refusal is load-bearing"
else
  fail "mutant M5: expected rc=2 with gh calls, got rc=$_m5rc calls=$(wc -l < "$FIXTURE_DIR/calls.log")"
fi

# --- Conservation & anti-vacuity floors (guard-vacuity-floor.test.sh) -------
if (( passes + fails != cases )); then
  printf 'FATAL: accounting conservation failed: passes(%d)+fails(%d) != cases(%d)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
MIN_CASES=32
if (( cases < MIN_CASES )); then
  printf 'FATAL: vacuity floor — only %d cases executed (MIN_CASES=%d)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
MIN_MUTANTS=5
if (( mutants < MIN_MUTANTS )); then
  printf 'FATAL: vacuity floor — only %d mutants executed (MIN_MUTANTS=%d)\n' "$mutants" "$MIN_MUTANTS" >&2
  exit 1
fi

printf 'overcap-suites-14159: %d passed, %d failed (cases=%d mutants=%d)\n' "$passes" "$fails" "$cases" "$mutants"
if (( fails > 0 )); then
  exit 1
fi
exit 0
