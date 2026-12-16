#!/usr/bin/env bash
# Guard for scripts/followthroughs/overcap-suites-14159.sh (#14159).
#
# PROPERTY: overcap-suites-14159.sh exits 0 iff >= 5 qualifying post-cutoff green
# merge_group runs confirm all 4 target suites have 5-run medians <= 600,000 ms
# AND all 4 temporary exemptions are absent from scripts/suite-weight-exemptions.tsv
# with committed weights <= 600,000 ms in scripts/suite-durations*.tsv.
# Exits 5 (ACTION REQUIRED) when medians <= 600,000 ms but exemptions or >600,000 ms
# committed weights remain; exits 1 (FAIL) if any of the 4 suites exceeds 600,000 ms;
# exits 2 (NOT YET) on under-sample/expired/docs-only/missing prereqs; exits 3 on
# API/zip/TSV errors; exits 78 under bash -x with GH_TOKEN set.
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
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' "$1" >&2; exit 2 ;;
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
  local mode="$1" # exempt | clean | over-weight | missing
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
  else
    cat > "$FIXTURE_DIR/tsvs/exemptions.tsv" <<'TSV'
# suite-weight-exemptions.tsv
tests/scripts/registry-gate-mutation-battery	961014	unrelated #11679
TSV
  fi
  if [ "$mode" = "over-weight" ]; then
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
  else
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
  fi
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
      printf '{"id": %s, "created_at": "%s", "conclusion": "success"}' \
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
  {"id": ${rid}01, "name": "suite-timings-scripts-0", "expired": false}
]}
JSON
  python3 - "$FIXTURE_DIR" "$rid" <<'PY'
import os, sys, zipfile
d, rid = sys.argv[1:3]
with zipfile.ZipFile(os.path.join(d, f"art-{rid}01.zip"), "w") as z:
    z.writestr("other.txt", "nope\n")
PY
}

run_probe() {
  local target="${1:-$PROBE}"
  local rc=0
  PATH="$FIXTURE_DIR/bin:$PATH" \
    GH_TOKEN="${TEST_GH_TOKEN-fake-token}" \
    FIXTURE_DIR="$FIXTURE_DIR" \
    SOLEUR_FT_EARLIEST="${SOLEUR_FT_EARLIEST-2099-06-01T00:00:00Z}" \
    OVERCAP_14159_EXEMPTIONS_TSV="$FIXTURE_DIR/tsvs/exemptions.tsv" \
    OVERCAP_14159_DURATIONS_LIGHT_TSV="$FIXTURE_DIR/tsvs/light.tsv" \
    OVERCAP_14159_DURATIONS_HEAVY_TSV="$FIXTURE_DIR/tsvs/heavy.tsv" \
    bash "$target" > "$FIXTURE_DIR/out.log" 2>&1 || rc=$?
  LAST_RC="$rc"
  LAST_OUT="$(cat "$FIXTURE_DIR/out.log")"
}

expect_rc() {
  local label="$1" want="$2"
  cases=$((cases + 1))
  run_probe
  if [ "$LAST_RC" = "$want" ]; then
    pass "$label (rc=$LAST_RC)"
  else
    fail "$label: rc=$LAST_RC want=$want — $(printf '%s' "$LAST_OUT" | tail -3)"
  fi
}

echo "=== overcap-suites-14159 guard ==="

# Case 1: bash -x with GH_TOKEN refuses exit 78
cases=$((cases + 1))
setup; mk_tsvs clean
_xrc=0
_xout="$(PATH="$FIXTURE_DIR/bin:$PATH" GH_TOKEN=fake-secret FIXTURE_DIR="$FIXTURE_DIR" \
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

# Case 11: run with FAIL/skip= verdict on 1 suite does not qualify -> NOT YET (2)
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
   && grep -qF 'scripts/test-all-affected-c: median=320000ms' <<<"$LAST_OUT"; then
  pass "5 qualifying <= 600000 with exemptions present -> ACTION REQUIRED (rc=5)"
else
  fail "exemptions present: rc=$LAST_RC out=$(printf '%s' "$LAST_OUT" | tail -5)"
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
# exemptions removed and committed weights <= 600000 -> PASS (0)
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
   && grep -qF '9007 9005 9003 9002 9001' <<<"$LAST_OUT"; then
  pass "5 qualifying interspersed with docs-only+expired, clean TSVs -> PASS (rc=0)"
else
  fail "must-pass non-canonical: rc=$LAST_RC out=$(printf '%s' "$LAST_OUT" | tail -5)"
fi

# Case 17: SIGPIPE-ignored failable stub exits 3 cleanly
cases=$((cases + 1))
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json" "9001:2099-06-02T00:00:00Z"
cat > "$FIXTURE_DIR/arts-9001.json" <<'JSON'
{"artifacts": [{"id": 900101, "name": "suite-timings-scripts-0", "expired": false}]}
JSON
_sprc=0
( trap '' PIPE; run_probe; exit "$LAST_RC" ) || _sprc=$?
if [ "$_sprc" = "3" ]; then
  pass "SIGPIPE-ignored failable download stub exits 3 cleanly"
else
  fail "SIGPIPE-ignored failable download stub: rc=$_sprc want=3"
fi

# --- Mutation controls (Guard 2) --------------------------------------------
make_mutant() {
  local name="$1" old="$2" new="$3"
  local mdir="$WORK/mut-$name"
  assert_fixture_dir "$mdir"
  mkdir -p "$mdir"
  python3 - "$PROBE" "$mdir/probe.sh" "$old" "$new" <<'PY'
import sys
src, dst, old, new = sys.argv[1:5]
s = open(src, encoding="utf-8").read()
assert s.count(old) == 1, f"expected 1 occurrence of {old!r}, got {s.count(old)}"
open(dst, "w", encoding="utf-8").write(s.replace(old, new, 1))
PY
  chmod +x "$mdir/probe.sh"
  printf '%s' "$mdir/probe.sh"
}

# Mutant 1: remove expired != true filter -> expired run falsely qualifies
mutants=$((mutants + 1)); cases=$((cases + 1))
M1="$(make_mutant expired 'select(.expired != true) | ' '')"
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
run_probe "$M1"
if [ "$LAST_RC" = "0" ]; then
  pass "mutant M1 (drop expired filter) falsely passes on expired run — filter is load-bearing"
else
  fail "mutant M1: expected rc=0 (false pass), got rc=$LAST_RC"
fi

# Mutant 2: disable cutoff check -> pre-cutoff run falsely qualifies
mutants=$((mutants + 1)); cases=$((cases + 1))
M2="$(make_mutant cutoff '[ "$created_epoch" -lt "$CUTOFF_EPOCH" ] && continue' ': # cutoff disabled')"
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

# Mutant 3: disable median > cap_ms check -> 4th-suite breach falsely passes
mutants=$((mutants + 1)); cases=$((cases + 1))
M3="$(make_mutant cap 'if med > cap_ms:' 'if False:')"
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
M4="$(make_mutant exempt 'still_exempt = [t for t in targets if t in exempt_rows]' 'still_exempt = []')"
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

# Mutant 5: disable xtrace refusal -> bash -x with GH_TOKEN no longer exits 78
mutants=$((mutants + 1)); cases=$((cases + 1))
M5="$(make_mutant xtrace 'exit 78' ': # xtrace disabled')"
setup; mk_tsvs clean
mk_runs "$FIXTURE_DIR/runs.json"
_m5rc=0
PATH="$FIXTURE_DIR/bin:$PATH" GH_TOKEN=fake-secret FIXTURE_DIR="$FIXTURE_DIR" \
  SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" \
  OVERCAP_14159_EXEMPTIONS_TSV="$FIXTURE_DIR/tsvs/exemptions.tsv" \
  OVERCAP_14159_DURATIONS_LIGHT_TSV="$FIXTURE_DIR/tsvs/light.tsv" \
  OVERCAP_14159_DURATIONS_HEAVY_TSV="$FIXTURE_DIR/tsvs/heavy.tsv" \
  bash -x "$M5" >/dev/null 2>&1 || _m5rc=$?
if [ "$_m5rc" != "78" ]; then
  pass "mutant M5 (disable xtrace refusal) stops exiting 78 (rc=$_m5rc) — refusal is load-bearing"
else
  fail "mutant M5: still exited 78"
fi

# --- Conservation & anti-vacuity floors (guard-vacuity-floor.test.sh) -------
if (( passes + fails != cases )); then
  printf 'FATAL: accounting conservation failed: passes(%d)+fails(%d) != cases(%d)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
MIN_CASES=22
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
