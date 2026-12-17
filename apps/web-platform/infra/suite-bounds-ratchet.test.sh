#!/usr/bin/env bash
#
# Shrink-only ratchet over the infra runner's per-suite bounds (operator policy P1, 2026-12-17).
#
# A slow or timing-out suite is made faster or split onto another leg, never given a larger bound:
# raising bounds grows CI and merge-queue cycle time (policy P2: work toward <5 min, #14345). Rule
# owner: plugins/soleur/skills/test-fix-loop/references/determinism-checklist.md, section
# "Slow or timing-out tests".
#
# What is checked. Every per-suite bound the matrix runner applies flows through three chokepoints in
# run-registered-suites.sh (suites run by a dedicated or privileged workflow step, the runner's kill
# grace, a job's `timeout-minutes` leg cap and env set outside .github/ are not in scope): the one `_SUITE_BOUNDS=(` array literal, its one export
# `SOLEUR_SUITE_TIMEOUTS="${_SUITE_BOUNDS[*]}"`, and the one `SOLEUR_SUITE_TIMEOUT_DEFAULT=`
# assignment. The runner is parsed statically (never sourced) and compared, as a whole set, with
# suite-bounds-baseline.tsv. It compares EFFECTIVE bounds: a suite with no entry runs under the default.
#   - a raised value, a raised default, an added entry at or above the default, or a removed entry
#     that sat below the default (its suite moves UP to the default)   -> FAIL naming policy P1;
#   - a lowered value, a lowered default, an added entry below the default, or a removed entry at or
#     above the default                                                -> FAIL "tighten the baseline in this PR";
#   - a side door (`_SUITE_BOUNDS+=`, `_SUITE_BOUNDS[k]=`, a second literal, a line in the block the
#     parser cannot read, or a .github/ file setting either variable) -> FAIL, closed.
# The verdict therefore never rests on how many entries exist today.
# Limit: the baseline is in-tree, so a PR that raises the same value in BOTH files passes. The ratchet
# stops an accidental raise; a deliberate co-edit is a visible change to a file whose header says
# shrink-only, and review owns it.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
RUNNER="${HERE}/run-registered-suites.sh"
BASELINE="${HERE}/suite-bounds-baseline.tsv"
GH_DIR="${REPO}/.github"

pass=0
fail=0
ok() { pass=$((pass + 1)); printf '[ok] %s\n' "$1"; }
no() { fail=$((fail + 1)); printf '[FAIL] %s\n' "$1"; }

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

# Instrument self-test: ok() and no() must each move their own counter, or nothing below means anything.
ok "instrument" > /dev/null
no "instrument" > /dev/null
if [[ "$pass" -ne 1 || "$fail" -ne 1 ]]; then
  printf '[FATAL] instrument self-test: pass=%s fail=%s (want 1 and 1)\n' "$pass" "$fail" >&2
  exit 2
fi
pass=0
fail=0

# ratchet <runner> <baseline> <github-dir>
# Prints one line per finding, each prefixed P1:, TIGHTEN: or CLOSED:. Prints nothing when the runner
# matches the baseline exactly. rc 0 always; the caller grades the lines.
ratchet() {
  local runner="$1" baseline="$2" ghdir="$3" n
  if [[ ! -r "$runner" || ! -r "$baseline" ]]; then
    printf 'CLOSED: cannot read runner %s or baseline %s\n' "$runner" "$baseline"
    return 0
  fi
  # Code lines only: a comment that mentions a variable is not an assignment.
  local code
  code="$(grep -v '^[[:space:]]*#' "$runner")"
  n=$(grep -c '^_SUITE_BOUNDS=($' <<< "$code")
  [[ "$n" -eq 1 ]] || printf 'CLOSED: %s `_SUITE_BOUNDS=(` lines (want exactly 1)\n' "$n"
  n=$(grep -cE '_SUITE_BOUNDS(\[[^]]*\])?\+?=' <<< "$code")
  [[ "$n" -eq 1 ]] || printf 'CLOSED: %s assignments to _SUITE_BOUNDS (want only the one literal; no += and no [k]=)\n' "$n"
  # Every code line that names a bound variable, or assigns or applies `bound`, must be one of these
  # exact lines, each present exactly once. An allowlist, not a list of forbidden spellings: `+=`,
  # `${V:=x}`, `printf -v`, a nameref, a unit suffix on the timeout argument or an edited lookup all
  # produce a line that is not on it (#13796 review: each of those raised a bound past a count of
  # `V=` lines). Integers are positive and have no leading zero: bash reads 0900 as octal, timeout(1)
  # reads it as 900 s, and 0 means no bound at all.
  local -a allow=(
    '^SOLEUR_SUITE_TIMEOUT_DEFAULT="\$\{SOLEUR_SUITE_TIMEOUT_DEFAULT:-[1-9][0-9]*\}"$'
    '^_SUITE_BOUNDS=\($'
    '^export SOLEUR_SUITE_TIMEOUTS="\$\{_SUITE_BOUNDS\[\*\]\}"$'
    '^export SOLEUR_SUITE_TIMEOUT_DEFAULT$'
    '^      bound="\$SOLEUR_SUITE_TIMEOUT_DEFAULT"$'
    '^      for kv in \$SOLEUR_SUITE_TIMEOUTS; do$'
    '^        \[\[ "\$\{kv%%=\*\}" == "\$s" \]\] && bound="\$\{kv##\*=\}"$'
    '^        set -- "\$SOLEUR_TIMEOUT_BIN" -k 30 "\$bound"$'
  )
  local sel stray a
  sel=$(grep -E 'SOLEUR_SUITE_TIMEOUT|_SUITE_BOUNDS|(^|[^[:alnum:]_])bound([^[:alnum:]_]|$)' <<< "$code" | grep -vE '^[[:space:]]*(echo|printf) ')
  stray="$sel"
  for a in "${allow[@]}"; do
    n=$(grep -cE "$a" <<< "$sel")
    [[ "$n" -eq 1 ]] || printf 'CLOSED: %s line(s) match the bound line /%s/ (want exactly 1)\n' "$n" "$a"
    stray=$(grep -vE "$a" <<< "$stray")
  done
  [[ -z "$stray" ]] || printf 'CLOSED: a line touches a bound outside the allowlist: %s\n' "$(head -n 1 <<< "$stray")"
  local def
  def=$(sed -n 's/^SOLEUR_SUITE_TIMEOUT_DEFAULT="\${SOLEUR_SUITE_TIMEOUT_DEFAULT:-\([1-9][0-9]*\)}"$/\1/p' <<< "$code" | head -n 1)
  if [[ -d "$ghdir" ]]; then
    local hits
    # Any mention, not an assignment shape: YAML has quoted keys, `env:` maps and `export` lines.
    hits=$(grep -rlE 'SOLEUR_SUITE_TIMEOUT' "$ghdir" 2>/dev/null | LC_ALL=C sort | tr '\n' ' ')
    [[ -z "$hits" ]] || printf 'CLOSED: %s names a suite-bound variable outside the runner: %s\n' "${ghdir##*/}" "$hits"
  else
    printf 'CLOSED: no %s directory to scan for bound overrides\n' "$ghdir"
  fi
  # The block, line by line. Every line must be blank, a comment, or exactly `  "<path>=<int>"`.
  local block
  block=$(awk '/^_SUITE_BOUNDS=\($/{f=1; next} f && /^\)$/{exit} f{print}' "$runner")
  local entries
  entries=$(awk '
    /^[[:space:]]*$/ || /^[[:space:]]*#/ { next }
    /^  "[^"=[:space:]]+=[1-9][0-9]*"$/ { s = $0; gsub(/^  "|"$/, "", s); i = index(s, "="); printf "%s\t%s\n", substr(s, 1, i - 1), substr(s, i + 1); next }
    { printf "UNREADABLE\t%s\n", $0 }' <<< "$block")
  if grep -q '^UNREADABLE' <<< "$entries"; then
    printf 'CLOSED: a _SUITE_BOUNDS line this parser cannot read: %s\n' "$(grep -m1 '^UNREADABLE' <<< "$entries" | cut -f2-)"
    entries=$(grep -v '^UNREADABLE' <<< "$entries")
  fi
  local n_entries
  n_entries=$(grep -c . <<< "$entries")
  [[ "$n_entries" -ge 1 ]] || printf 'CLOSED: the _SUITE_BOUNDS block parsed to zero entries (renamed or emptied?)\n'
  local dups
  dups=$(cut -f1 <<< "$entries" | LC_ALL=C sort | uniq -d | tr '\n' ' ')
  [[ -z "$dups" ]] || printf 'CLOSED: duplicate _SUITE_BOUNDS keys: %s\n' "$dups"
  # Baseline.
  local bdef brows
  bdef=$(sed -n 's/^# default=\([1-9][0-9]*\)$/\1/p' "$baseline")
  [[ "$(grep -c '^# default=' "$baseline")" -le 1 ]] || { printf 'CLOSED: the baseline has more than one `# default=` line\n'; bdef=""; }
  brows=$(grep -v '^#' "$baseline" | grep .)
  [[ -n "$bdef" ]] || printf 'CLOSED: the baseline has no `# default=<int>` line\n'
  if grep -qvE '^[^[:space:]]+	[1-9][0-9]*$' <<< "$brows"; then
    printf 'CLOSED: a baseline row is not `<path><TAB><int>`\n'
  fi
  # Compare EFFECTIVE bounds, both directions, as one set. A suite with no entry runs under the
  # default, so an entry the runner gains or loses moves that suite between its own value and the
  # default: deleting a 60 s entry is a raise to 360 s, and adding a 30 s one is a tightening.
  awk -F '\t' -v rdef="${def:-$bdef}" -v bdef="$bdef" '
    NR == FNR { base[$1] = $2; next }
    {
      seen[$1] = 1
      if (!($1 in base)) {
        if ($2 + 0 < bdef + 0) printf "TIGHTEN: %s=%s is a new entry below the default %s (add its baseline row)\n", $1, $2, bdef
        else printf "P1: added bound %s=%s (no baseline row; the default is %s)\n", $1, $2, bdef
        next
      }
      if ($2 + 0 > base[$1] + 0) { printf "P1: raised bound %s %s -> %s\n", $1, base[$1], $2; next }
      if ($2 + 0 < base[$1] + 0) { printf "TIGHTEN: %s is %s in the runner but %s in the baseline\n", $1, $2, base[$1] }
    }
    END {
      for (k in base) if (!(k in seen)) {
        if (rdef + 0 > base[k] + 0) printf "P1: removed entry %s raises it from %s to the default %s\n", k, base[k], rdef
        else printf "TIGHTEN: %s is in the baseline but no longer in the runner\n", k
      }
    }
  ' <(printf '%s\n' "$brows") <(printf '%s\n' "$entries") | LC_ALL=C sort
  local bdups
  bdups=$(cut -f1 <<< "$brows" | LC_ALL=C sort | uniq -d | tr '\n' ' ')
  [[ -z "${bdups// /}" ]] || printf 'CLOSED: duplicate baseline rows: %s\n' "$bdups"
  if [[ -n "$def" && -n "$bdef" ]]; then
    if (( 10#$def > 10#$bdef )); then printf 'P1: raised default %s -> %s\n' "$bdef" "$def"
    elif (( 10#$def < 10#$bdef )); then printf 'TIGHTEN: the default is %s in the runner but %s in the baseline\n' "$def" "$bdef"
    fi
  fi
  return 0
}

P1_MSG='operator policy P1 (2026-12-17) forbids adding or raising a suite bound or the default: make the suite faster or split it (plugins/soleur/skills/test-fix-loop/references/determinism-checklist.md, "Slow or timing-out tests")'

# ─────────────── the real tree ───────────────
# A key that names no suite is a silent raise: renaming a suite with a below-default entry moves it
# to the default. Every key must be a tracked file.
orphans=""
while IFS= read -r k; do
  [[ -f "$REPO/$k" ]] || orphans+=" $k"
done < <(awk '/^_SUITE_BOUNDS=\($/{f=1; next} f && /^\)$/{exit} f && /^  "/{s=$0; gsub(/^  "|=[0-9]+"$/, "", s); print s}' "$RUNNER")
if [[ -z "$orphans" ]]; then
  ok "every _SUITE_BOUNDS key names an existing suite"
else
  no "_SUITE_BOUNDS keys name no file (a renamed suite falls back to the default, a raise):$orphans"
fi
out="$(ratchet "$RUNNER" "$BASELINE" "$GH_DIR")"
if [[ -z "$out" ]]; then
  ok "run-registered-suites.sh bounds equal suite-bounds-baseline.tsv ($(grep -vc '^#' "$BASELINE") entries + default)"
else
  printf '%s\n' "$out"
  if grep -q '^P1:' <<< "$out"; then no "a suite bound was added or raised — $P1_MSG"; fi
  if grep -q '^TIGHTEN:' <<< "$out"; then no "the runner is tighter than suite-bounds-baseline.tsv — tighten the baseline in this PR so the old value cannot regrow"; fi
  if grep -q '^CLOSED:' <<< "$out"; then no "the bound chokepoints are not in the shape this ratchet reads — fail closed"; fi
fi

# ─────────────── self-tests over synthesized fixtures ───────────────
# Each case writes a SYNTHESIZED runner and baseline (the three chokepoints in the live runner's
# shape, nothing read from the live tree, so a red on the live tree cannot also break these) into its
# own scratch dir, applies one edit, and grades the verdict prefix. A case that cannot apply its
# edit is an instrument failure (rc 2), never a pass.

# Each case binds and writes its own scratch dir; this trap removes any a FATAL exit left behind.
_case_dirs=()
trap 'rm -rf ${_case_dirs[@]+"${_case_dirs[@]}"}' EXIT

# case_run <label> <want: P1|TIGHTEN|CLOSED|CLEAN> <python expr on s (runner)> [<python expr on b (baseline)>] [<workflow yml body>]
case_run() {
  local label="$1" want="$2" rexpr="$3" bexpr="${4:-b}" wf="${5:-}" d got
  d="$(mktemp -d "${TMPDIR:-/tmp}/suite-bounds-ratchet.XXXXXX")"
  assert_fixture_dir "$d"
  _case_dirs+=("$d")
  mkdir -p "$d/.github/workflows"
  if ! python3 - "$d/runner.sh" "$d/baseline.tsv" "$rexpr" "$bexpr" <<'PY'
import sys
out_r, out_b, rexpr, bexpr = sys.argv[1:5]
s = """#!/usr/bin/env bash
# _SUITE_BOUNDS+=("a comment that mentions an append is not one")
SOLEUR_SUITE_TIMEOUT_DEFAULT="${SOLEUR_SUITE_TIMEOUT_DEFAULT:-360}"
_SUITE_BOUNDS=(
  "apps/web-platform/infra/ci-deploy.test.sh=900"
  # a comment inside the block

  "apps/web-platform/infra/cloud-init-plugin-seed.test.sh=60"
)
export SOLEUR_SUITE_TIMEOUTS="${_SUITE_BOUNDS[*]}"
export SOLEUR_SUITE_TIMEOUT_DEFAULT
run_one() {
      bound="$SOLEUR_SUITE_TIMEOUT_DEFAULT"
      for kv in $SOLEUR_SUITE_TIMEOUTS; do
        [[ "${kv%%=*}" == "$s" ]] && bound="${kv##*=}"
      done
      if [[ -n "$SOLEUR_TIMEOUT_BIN" ]]; then
        set -- "$SOLEUR_TIMEOUT_BIN" -k 30 "$bound"
      fi
      echo "::error::suite exceeded its ${bound}s bound"
}
"""
b = """# synthesized baseline
# default=360
apps/web-platform/infra/ci-deploy.test.sh\t900
apps/web-platform/infra/cloud-init-plugin-seed.test.sh\t60
"""
s2 = eval(rexpr); b2 = eval(bexpr)
if s2 == s and b2 == b and rexpr != "s":
    sys.exit("edit did not land")
open(out_r, "w").write(s2); open(out_b, "w").write(b2)
PY
  then
    printf '[FATAL] self-test %s: the fixture edit did not apply (instrument)\n' "$label" >&2
    rm -rf "$d"
    exit 2
  fi
  [[ -z "$wf" ]] || printf '%s\n' "$wf" > "$d/.github/workflows/fixture.yml"
  out="$(ratchet "$d/runner.sh" "$d/baseline.tsv" "$d/.github")"
  rm -rf "$d"
  if [[ -z "$out" ]]; then got=CLEAN
  elif grep -q '^CLOSED:' <<< "$out"; then got=CLOSED
  elif grep -q '^P1:' <<< "$out"; then got=P1
  else got=TIGHTEN
  fi
  if [[ "$got" == "$want" ]]; then
    ok "self-test $label -> $got"
  else
    no "self-test $label -> $got, want $want: $(head -n 2 <<< "$out" | tr '\n' ' ')"
  fi
}

case_run "0 unchanged copy" CLEAN 's'
case_run "1 raise one value" P1 's.replace("cloud-init-plugin-seed.test.sh=60\"", "cloud-init-plugin-seed.test.sh=61\"", 1)'
case_run "2 add an entry" P1 's.replace("\n)\nexport SOLEUR_SUITE_TIMEOUTS", "\n  \"apps/web-platform/infra/luks-monitor-install.test.sh=720\"\n)\nexport SOLEUR_SUITE_TIMEOUTS", 1)'
case_run "3 raise the default" P1 's.replace("TIMEOUT_DEFAULT:-360}", "TIMEOUT_DEFAULT:-361}", 1)'
case_run "4 append with +=" CLOSED 's.replace("export SOLEUR_SUITE_TIMEOUTS=", "_SUITE_BOUNDS+=(\"x.test.sh=1\")\nexport SOLEUR_SUITE_TIMEOUTS=", 1)'
case_run "4b assign one key with [k]=" CLOSED 's.replace("export SOLEUR_SUITE_TIMEOUTS=", "_SUITE_BOUNDS[9]=\"x.test.sh=1\"\nexport SOLEUR_SUITE_TIMEOUTS=", 1)'
case_run "5 workflow env override" CLOSED 's' 'b' $'jobs:\n  t:\n    env:\n      SOLEUR_SUITE_TIMEOUT_DEFAULT: 720'
case_run "5b second array literal" CLOSED 's.replace("export SOLEUR_SUITE_TIMEOUTS=", "_SUITE_BOUNDS=(\n  \"x.test.sh=1\"\n)\nexport SOLEUR_SUITE_TIMEOUTS=", 1)'
case_run "6 renamed block parses to nothing" CLOSED 's.replace("_SUITE_BOUNDS=(\n", "_SUITE_BOUNDZ=(\n", 1)'
case_run "6b unreadable line in the block" CLOSED 's.replace("  \"apps/web-platform/infra/cloud-init-plugin-seed.test.sh=60\"", "  \"apps/web-platform/infra/cloud-init-plugin-seed.test.sh=$((60*2))\"", 1)'
case_run "7 shrink one value, baseline untouched" TIGHTEN 's.replace("cloud-init-plugin-seed.test.sh=60\"", "cloud-init-plugin-seed.test.sh=59\"", 1)'
case_run "7b shrink with the baseline tightened too" CLEAN 's.replace("cloud-init-plugin-seed.test.sh=60\"", "cloud-init-plugin-seed.test.sh=59\"", 1)' 'b.replace("cloud-init-plugin-seed.test.sh\t60\n", "cloud-init-plugin-seed.test.sh\t59\n", 1)'
case_run "8 lower the default" TIGHTEN 's.replace("TIMEOUT_DEFAULT:-360}", "TIMEOUT_DEFAULT:-300}", 1)'
case_run "9 remove an entry below the default" P1 's.replace("  \"apps/web-platform/infra/cloud-init-plugin-seed.test.sh=60\"\n", "", 1)'
case_run "9b remove an entry above the default" TIGHTEN 's.replace("  \"apps/web-platform/infra/ci-deploy.test.sh=900\"\n", "", 1)'
case_run "10 append to the exported map with +=" CLOSED 's.replace("export SOLEUR_SUITE_TIMEOUT_DEFAULT\n", "export SOLEUR_SUITE_TIMEOUT_DEFAULT\nSOLEUR_SUITE_TIMEOUTS+=\" x.test.sh=3600\"\n", 1)'
case_run "10b default reassigned with :=" CLOSED 's.replace("SOLEUR_SUITE_TIMEOUT_DEFAULT=\"", ": \"${SOLEUR_SUITE_TIMEOUT_DEFAULT:=900}\"\nSOLEUR_SUITE_TIMEOUT_DEFAULT=\"", 1)'
case_run "10c octal-looking default 0900" CLOSED 's.replace("TIMEOUT_DEFAULT:-360}", "TIMEOUT_DEFAULT:-0900}", 1)' 'b.replace("# default=360", "# default=0900", 1)'
case_run "10d an entry of 0 (no bound)" CLOSED 's.replace("cloud-init-plugin-seed.test.sh=60\"", "cloud-init-plugin-seed.test.sh=0\"", 1)'
case_run "10e a unit suffix on the timeout argument" CLOSED 's.replace("-k 30 \"$bound\"", "-k 30 \"${bound}m\"", 1)'
case_run "10f a quoted workflow env key" CLOSED 's' 'b' $'jobs:\n  t:\n    env:\n      "SOLEUR_SUITE_TIMEOUT_DEFAULT": 720'
case_run "10g a duplicate baseline row hides a raise" CLOSED 's.replace("cloud-init-plugin-seed.test.sh=60\"", "cloud-init-plugin-seed.test.sh=90\"", 1)' 'b + "apps/web-platform/infra/cloud-init-plugin-seed.test.sh\t90\n"'
case_run "10h the consumer doubles the bound in arithmetic" CLOSED 's.replace("      if [[ -n \"$SOLEUR_TIMEOUT_BIN\" ]]; then", "      (( bound *= 2 ))\n      if [[ -n \"$SOLEUR_TIMEOUT_BIN\" ]]; then", 1)'
case_run "9c add an entry below the default" TIGHTEN 's.replace("\n)\nexport SOLEUR_SUITE_TIMEOUTS", "\n  \"apps/web-platform/infra/luks-monitor-install.test.sh=30\"\n)\nexport SOLEUR_SUITE_TIMEOUTS", 1)'

printf '%s passed, %s failed\n' "$pass" "$fail"
# Anti-vacuity floor over every verdict reached (pass + fail), so a P1 red is not misreported as a
# truncated run: at least 2 real-tree verdicts + 24 self-tests. The threshold sits on the line directly
# above its `if`.
total=$((pass + fail))
MIN_ASSERTIONS=26
if [[ "$total" -lt "$MIN_ASSERTIONS" ]]; then
  printf 'FAIL - only %s verdicts were reached (floor %s) — a block stopped running\n' "$total" "$MIN_ASSERTIONS"
  exit 1
fi
[[ "$fail" -eq 0 ]] || exit 1
