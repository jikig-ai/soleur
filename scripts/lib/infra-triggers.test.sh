#!/usr/bin/env bash
# Tests for scripts/lib/infra-triggers.sh, the LOCAL infra trigger list (#14381).
#
# THE PROPERTY UNDER TEST. Every consumer of the local infra trigger set takes its entries from
# scripts/lib/infra-triggers.sh and from nowhere else, and the one permitted copy
# (AFFECTED_INFRA_RUNNER_PATHS) equals the list plus its THIS-FILE entry. This is the local
# test-selection set only: no workflow's on.push.paths is a consumer (CTO ruling, #14448).
#
# TWO HALVES.
#   Guard 1 (text): a hard-coded five-consumer manifest, the P4 copy parity, the P5 count-phrase
#     check, and the lib's own shape. No scan looks for entries INSIDE the scripts: whether a
#     script reads the list is proven by behaviour (below, and the two ship suites).
#   Guard 3 (behaviour, test-all.sh): a sandboxed `test-all.sh --print-selection --paths=<p>`
#     prints `INFRA_IN_DIFF<TAB><0|1>`, read after the trigger block and its fail-safes. Fixture
#     lists (a sentinel entry no real list holds, the real list minus one entry) prove the verdict
#     follows the list whatever variable the block reads (V2). Mutants of the sandbox copy prove
#     each row can go red. The wait script's and battery-owed's behaviour rows live in
#     plugins/soleur/test/ship-battery-refusal-wait.test.sh (C2) and ship-battery-owed.test.sh (T22).
#
# Stated residual (D10): a brand-new sixth file that hand-copies the list is caught only in review
# until #14449 lands.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
LIB="$SCRIPT_DIR/infra-triggers.sh"
LIB_REL="scripts/lib/infra-triggers.sh"
AFF_LIB="$SCRIPT_DIR/test-affected-paths.sh"
RUNNER="$REPO_ROOT/scripts/test-all.sh"
WAIT="$REPO_ROOT/plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh"
OWED="$REPO_ROOT/plugins/soleur/skills/ship/scripts/battery-owed.sh"
WAIT_MD="$REPO_ROOT/plugins/soleur/skills/ship/references/battery-refusal-wait.md"

TMP_ROOT=$(mktemp -d -t infratriggers.XXXXXXXX) || { echo "FATAL: cannot create scratch root" >&2; exit 1; }
: "${TMP_ROOT:?}"
[[ "$TMP_ROOT" == /* && -d "$TMP_ROOT" && ! -L "$TMP_ROOT" ]] || { echo "FATAL: bad scratch root" >&2; exit 1; }
readonly TMP_ROOT
trap 'rm -rf -- "$TMP_ROOT"' EXIT INT TERM

# The canonical fixture-dir assertion, byte-equal to the definition in
# plugins/soleur/test/test-helpers.sh (that file also defines assert_eq/PASS/FAIL
# counters this suite owns itself, so it is copied rather than sourced).
# plugins/soleur/test/fixture-dir-operand-assert.test.sh compares every copy in the
# tree against that one with comments stripped — edit there, then re-sync here.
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
assert_fixture_dir "$TMP_ROOT"

fails=0
passes=0
pass() { echo "  PASS: $1"; passes=$((passes + 1)); }
fail() { echo "  FAIL: $1"; fails=$((fails + 1)); }
check() { # <label> <expected> <actual>
  if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (expected '$2', got '$3')"; fi
}

# --- instrument self-test -------------------------------------------------------
# Drive BOTH helpers once each and require both counters to move, before any real case, reported
# with printf + exit, never through the helpers it guards (ADR-193).
pass "instrument self-test (pass path)"
fail "instrument self-test (fail path — expected, subtracted below)"
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf 'FATAL: assertion helpers are not dispatching (passes=%s fails=%s)\n' "$passes" "$fails" >&2
  exit 2
fi
fails=0   # subtract the deliberate self-test failure

[[ -r "$LIB" ]] || { echo "  FAIL: $LIB not readable (RED expected before implementation)"; echo "0 passed, 1 failed"; exit 1; }

echo "infra-triggers.test.sh"

# Loads a lib file in a clean subshell and prints its entries, one per line; rc 3/4/5 = source failed / not an
# array / empty. The same contract the consumers use.
load_list() { # <lib-path>
  env -u SOLEUR_INFRA_TRIGGER_PATHS bash -c 'set -u; source "$1" || exit 3; [[ "$(declare -p SOLEUR_INFRA_TRIGGER_PATHS 2>/dev/null)" == "declare -a"* ]] || exit 4; (( ${#SOLEUR_INFRA_TRIGGER_PATHS[@]} > 0 )) || exit 5; printf "%s\n" "${SOLEUR_INFRA_TRIGGER_PATHS[@]}"' _ "$1"
}
lib_text() { # <entry>... ; a declarations-only lib holding exactly these entries
  local e
  printf 'SOLEUR_INFRA_TRIGGER_PATHS=(\n'
  for e in "$@"; do printf '  "%s"\n' "$e"; done
  printf ')\n'
}
mapfile -t REAL < <(load_list "$LIB")

# =============================================================================
# Guard 1 — the lib's shape
# =============================================================================
# shape_verdict prints "ok" or the first violated property; the mutant rows below feed it fixture libs.
shape_verdict() { # <lib-path>
  local out rc=0 e seen=""
  # Declarations only: every non-comment, non-blank line belongs to the ONE array assignment (test-all.sh sources
  # this file in-process, so a stray `exit 0` would end the gate green with nothing run). Checked FIRST: such a
  # line also ends the loader's subshell with rc 0 before it prints anything.
  awk '
    /^[[:space:]]*(#|$)/ { next }
    !inb && /^SOLEUR_INFRA_TRIGGER_PATHS=\(\)[[:space:]]*$/ { if (opened++) { bad = 1; exit } next }
    !inb && /^SOLEUR_INFRA_TRIGGER_PATHS=\($/ { if (opened++) { bad = 1; exit } inb = 1; next }
    inb && /^\)[[:space:]]*(#.*)?$/ { inb = 0; next }
    inb && /^[[:space:]]+"[^"]*"[[:space:]]*(#.*)?$/ { next }
    { bad = 1; exit }
    END { exit (bad || inb || opened != 1) ? 1 : 0 }
  ' "$1" || { echo "not-declarations-only"; return 0; }
  out="$(load_list "$1" 2>/dev/null)" || rc=$?
  (( rc == 0 )) || { echo "unloadable-rc$rc"; return 0; }
  [[ -n "$out" ]] || { echo "unloadable-no-output"; return 0; }
  while IFS= read -r e; do
    [[ "$e" =~ ^[A-Za-z0-9._/-]+$ ]] || { echo "charset:$e"; return 0; }
    [[ $'\n'"$seen" == *$'\n'"$e"$'\n'* ]] && { echo "duplicate:$e"; return 0; }
    seen+="$e"$'\n'
  done <<<"$out"
  [[ $'\n'"$seen" == *$'\n'"apps/web-platform/infra/"$'\n'* ]] || { echo "no-runner-root"; return 0; }
  [[ $'\n'"$seen" == *$'\n'"$LIB_REL"$'\n'* ]] || { echo "no-self-entry"; return 0; }
  echo ok
}
check "shape: the real lib loads under set -u, in charset, no duplicates, holds the runner root and itself, declarations only" \
  "ok" "$(shape_verdict "$LIB")"
check "shape: the real list is non-empty (more than one entry)" "1" "$(( ${#REAL[@]} > 1 ))"

# Shape mutants (fixture libs; the real lib is never edited).
MUT_DIR="$TMP_ROOT/shape"; mkdir -p "$MUT_DIR"
assert_fixture_dir "$MUT_DIR"
printf 'SOLEUR_INFRA_TRIGGER_PATHS=()\n' > "$MUT_DIR/empty.sh"
assert_fixture_dir "$MUT_DIR"
lib_text "${REAL[@]}" 'apps/web-platform/infra/*' > "$MUT_DIR/charset.sh"
assert_fixture_dir "$MUT_DIR"
{ lib_text "${REAL[@]}"; printf 'exit 0\n'; } > "$MUT_DIR/exit.sh"
assert_fixture_dir "$MUT_DIR"
lib_text "${REAL[@]}" "${REAL[0]}" > "$MUT_DIR/dup.sh"
check "shape mutant: an emptied array is red" "unloadable-rc5" "$(shape_verdict "$MUT_DIR/empty.sh")"
check "shape mutant: an entry with a regex metacharacter is red" "charset:apps/web-platform/infra/*" "$(shape_verdict "$MUT_DIR/charset.sh")"
check "shape mutant: an 'exit 0' after the array is red" "not-declarations-only" "$(shape_verdict "$MUT_DIR/exit.sh")"
check "shape mutant: a duplicate entry is red" "duplicate:${REAL[0]}" "$(shape_verdict "$MUT_DIR/dup.sh")"

# =============================================================================
# Guard 1 — the five-consumer manifest
# =============================================================================
MANIFEST=(
  "scripts/test-all.sh"
  "plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh"
  "plugins/soleur/skills/ship/scripts/battery-owed.sh"
  "scripts/lib/test-affected-paths.sh"
  "plugins/soleur/skills/ship/references/battery-refusal-wait.md"
)
consumers_checked=0
for c in "${MANIFEST[@]}"; do
  consumers_checked=$((consumers_checked + 1))
  if [[ -f "$REPO_ROOT/$c" ]]; then pass "consumer exists: $c"; else fail "consumer missing (renamed?): $c"; fi
  n="$(grep -cF 'infra-triggers.sh' "$REPO_ROOT/$c" 2>/dev/null)" || true
  if [[ "$n" =~ ^[0-9]+$ ]] && (( n > 0 )); then pass "consumer names the lib: $c"; else fail "consumer does not name scripts/lib/infra-triggers.sh: $c"; fi
done
check "the manifest loop ran exactly five per-consumer checks" "5" "$consumers_checked"

# =============================================================================
# Guard 1 — P4: AFFECTED_INFRA_RUNNER_PATHS is the list plus THIS FILE, exactly (both directions, counts)
# =============================================================================
p4_verdict() { # <lib-path> <affected-paths-lib-path> ; prints "ok" or what each side lacks
  local list copy want miss_copy miss_list
  list="$(load_list "$1" 2>/dev/null)" || { echo "lib-unloadable"; return 0; }
  copy="$(bash -c 'source "$1" >/dev/null 2>&1; printf "%s\n" "${AFFECTED_INFRA_RUNNER_PATHS[@]}"' _ "$2" 2>/dev/null)"
  [[ -n "$copy" ]] || { echo "copy-unloadable"; return 0; }
  want="$(printf '%s\n%s\n' "$list" "scripts/lib/test-affected-paths.sh" | LC_ALL=C sort)"
  copy="$(LC_ALL=C sort <<<"$copy")"
  miss_copy="$(LC_ALL=C comm -23 <(printf '%s\n' "$want") <(printf '%s\n' "$copy") | tr '\n' ' ')"
  miss_list="$(LC_ALL=C comm -13 <(printf '%s\n' "$want") <(printf '%s\n' "$copy") | tr '\n' ' ')"
  if [[ -z "$miss_copy" && -z "$miss_list" && "$(wc -l <<<"$want")" == "$(wc -l <<<"$copy")" ]]; then echo ok; return 0; fi
  echo "AFFECTED_INFRA_RUNNER_PATHS (scripts/lib/test-affected-paths.sh) lacks [${miss_copy}]; scripts/lib/infra-triggers.sh lacks [${miss_list}]"
}
check "P4: AFFECTED_INFRA_RUNNER_PATHS equals the list plus scripts/lib/test-affected-paths.sh" "ok" "$(p4_verdict "$LIB" "$AFF_LIB")"
P4_DIR="$TMP_ROOT/p4"; mkdir -p "$P4_DIR"
assert_fixture_dir "$P4_DIR"
lib_text "${REAL[@]}" 'zz-new/trigger.txt' > "$P4_DIR/lib-plus.sh"
check "P4 mutant: an entry added to the lib only is red" \
  "AFFECTED_INFRA_RUNNER_PATHS (scripts/lib/test-affected-paths.sh) lacks [zz-new/trigger.txt ]; scripts/lib/infra-triggers.sh lacks []" \
  "$(p4_verdict "$P4_DIR/lib-plus.sh" "$AFF_LIB")"
assert_fixture_dir "$P4_DIR"
sed 's|^  "scripts/lib/test-affected-paths.sh"   # THIS FILE — see the self-inclusion note above$|  "zz-new/trigger.txt"\n&|' "$AFF_LIB" > "$P4_DIR/aff-plus.sh"
check "P4 mutant: an entry added to AFFECTED_INFRA_RUNNER_PATHS only is red (the reverse direction)" \
  "AFFECTED_INFRA_RUNNER_PATHS (scripts/lib/test-affected-paths.sh) lacks []; scripts/lib/infra-triggers.sh lacks [zz-new/trigger.txt ]" \
  "$(p4_verdict "$LIB" "$P4_DIR/aff-plus.sh")"
REORD=(); for (( i=${#REAL[@]}-1; i>=0; i-- )); do REORD+=("${REAL[$i]}"); done
assert_fixture_dir "$P4_DIR"
{ lib_text "${REORD[@]}"; printf '# trailing comment line\n'; } > "$P4_DIR/reordered.sh"
check "P4 must-pass: the same entries in another order with a trailing comment" "ok" "$(p4_verdict "$P4_DIR/reordered.sh" "$AFF_LIB")"
check "shape must-pass: the reordered lib with a trailing comment" "ok" "$(shape_verdict "$P4_DIR/reordered.sh")"

# =============================================================================
# Guard 1 — P5: no hand-written count of the set, and no hand copy of a file entry in the .md
# =============================================================================
P5_RE='\b(two|three|four|five|six|seven) (other )?(infra )?(triggers?|paths|literals|prefixes)\b|\b(two|three|four|five|six|seven) since #'
pattern_compiles() { local rc=0; grep -Ei -e "$1" /dev/null >/dev/null 2>&1 || rc=$?; [[ "$rc" == 1 ]]; }
p5_count() { # <re> <text> ; prints the match count, or "bad-pattern" when the pattern does not compile
  pattern_compiles "$1" || { echo bad-pattern; return 0; }
  local n; n="$(grep -ciE -e "$1" <<<"$2")" || true
  echo "$n"
}
check "P5: the pattern compiles" "1" "$(pattern_compiles "$P5_RE" && echo 1 || echo 0)"
check "P5: known-positive control (a weakened pattern that matches nothing reds here)" "1" "$(p5_count "$P5_RE" 'the other three infra triggers')"
check "P5 mutant: a corrupted pattern is reported, never read as zero" "bad-pattern" "$(p5_count '\b(two|three (triggers' 'x')"
check "P5 mutant: a typo in the pattern loses the known-positive control" "0" "$(p5_count "${P5_RE/triggers?/trigers?}" 'the other three infra triggers')"
TA_REGION="$(awk '/^_infra_trigger_hit\(\)/{f=1} f{print} /^fi$/&&f{exit}' "$RUNNER")"
check "P5: the test-all.sh _infra_trigger_hit/_infra_in_diff region was extracted (non-empty, holds _infra_in_diff=1)" \
  "1" "$([[ -n "$TA_REGION" && "$TA_REGION" == *"_infra_in_diff=1"* ]] && echo 1 || echo 0)"
for f in "$WAIT_MD" "$WAIT" "$OWED"; do
  check "P5: no count phrase for the trigger set in ${f#"$REPO_ROOT"/}" "0" "$(p5_count "$P5_RE" "$(cat "$f")")"
done
check "P5: no count phrase in test-all.sh's trigger region" "0" "$(p5_count "$P5_RE" "$TA_REGION")"
check "P5 mutant: the .md regaining 'the other three infra triggers' after compliant scripts is red" \
  "1" "$(p5_count "$P5_RE" "$(cat "$WAIT_MD"; printf 'the other three infra triggers\n')")"
md_copies=0
for e in "${REAL[@]}"; do
  [[ "$e" == */ || "$e" == "$LIB_REL" ]] && continue   # prefix entries are prose-safe; the lib's own path is how it is named
  n="$(grep -cF -e "$e" "$WAIT_MD")" || true
  md_copies=$((md_copies + n))
done
check "P5: the .md hand-copies no exact-file entry of the list" "0" "$md_copies"

# =============================================================================
# Guard 3 — test-all.sh's _infra_in_diff follows the list (the INFRA_IN_DIFF receipt)
# =============================================================================
# The sandbox copies the runner, the two libs it needs to start, and a FIXTURE lib. It omits
# test-affected-paths.sh on purpose: the index-missing fallback still prints the receipt and exits, and skips the
# enumerate child and the classification walk. The environment is scrubbed as scripts/test-all-affected.test.sh does.
ENV_SCRUB="-u TEST_GROUP -u SCRIPTS_SHARD -u CI -u SOLEUR_SUBAGENT -u SOLEUR_ALLOW_FULL_GATE -u SOLEUR_TEST_FORCE_ALL -u SOLEUR_INCIDENT_SKIP -u TC_RUNTIME_CEILING_S -u SOLEUR_ENUM_DEADLINE_S -u SECONDS -u SOLEUR_AFFECTED_DERIVE_CACHE -u SOLEUR_INFRA_TRIGGER_PATHS"
SB_N=0
build_tsb() { # <out-var> <lib-contents|__NONE__> [<runner-file>] ; a fresh sandbox
  local d
  SB_N=$((SB_N + 1)); d="$TMP_ROOT/sb-$SB_N"
  assert_fixture_dir "$d"
  mkdir -p "$d/lib"
  cp "${3:-$RUNNER}" "$d/test-all.sh"
  cp "$SCRIPT_DIR/test-relevance-paths.sh" "$SCRIPT_DIR/repo-write-boundary.sh" "$d/lib/"
  if [[ "$2" != "__NONE__" ]]; then printf '%s\n' "$2" > "$d/lib/infra-triggers.sh"; fi
  printf -v "$1" '%s' "$d"
}
# receipt <sandbox> <path> [VAR=value...] ; sets RC, OUT, R (the INFRA_IN_DIFF value when exactly one line carries it)
receipt() {
  local d="$1" p="$2"; shift 2
  RC=0
  # shellcheck disable=SC2086  # ENV_SCRUB is a word list by design
  OUT="$( cd "$REPO_ROOT" && env $ENV_SCRUB "$@" TEST_GROUP=all bash "$d/test-all.sh" --print-selection --paths="$p" 2>&1 )" || RC=$?
  if [[ "$(grep -cE $'^INFRA_IN_DIFF\t' <<<"$OUT")" == 1 ]]; then R="$(sed -n $'s/^INFRA_IN_DIFF\t//p' <<<"$OUT")"; else R="lines:$(grep -cE $'^INFRA_IN_DIFF\t' <<<"$OUT")"; fi
}
errs() { grep -c '^ERROR: scripts/lib/infra-triggers.sh unreadable' <<<"$OUT" || true; }
REAL_TEXT="$(cat "$LIB")"
SENTINEL='zz-infra-sentinel/trigger.txt'
DROPPED='.github/actions/infra-credentials/action.yml'
REDUCED=(); for e in "${REAL[@]}"; do [[ "$e" == "$DROPPED" ]] || REDUCED+=("$e"); done

# Instrument control first: the real lib on a path holding no entry.
build_tsb SB_REAL "$REAL_TEXT"
receipt "$SB_REAL" docs/zz-not-infra.md
check "G3 instrument control: rc 0 and exactly one INFRA_IN_DIFF<TAB>0 line" "0/1" "$RC/$(grep -cxF $'INFRA_IN_DIFF\t0' <<<"$OUT")"
check "G3 the receipt precedes AFFECTED_SUMMARY" "INFRA_IN_DIFF AFFECTED_SUMMARY" "$(grep -oE '^(INFRA_IN_DIFF|AFFECTED_SUMMARY)' <<<"$OUT" | tr '\n' ' ' | sed 's/ $//')"
for e in "${REAL[@]}"; do
  p="$e"; [[ "$e" == */ ]] && p="${e}x.tf"   # --paths= refuses a trailing /, so a prefix is fed as a child
  receipt "$SB_REAL" "$p"
  check "G3 the real list selects the runner on '$p'" "0/1" "$RC/$R"
done
receipt "$SB_REAL" "$SENTINEL"
check "G3 control: the sentinel path under the REAL list does not select" "0/0" "$RC/$R"
build_tsb SB_SENT "$(lib_text "${REAL[@]}" "$SENTINEL")"
receipt "$SB_SENT" "$SENTINEL"
check "G3 a sentinel placed LAST in the fixture list selects (the verdict follows the list)" "0/1" "$RC/$R"
build_tsb SB_RED "$(lib_text "${REDUCED[@]}")"
receipt "$SB_RED" "$DROPPED"
check "G3 a list without $DROPPED does not select on it (no literal fallback)" "0/0" "$RC/$R"
build_tsb SB_REORD "$(lib_text "${REORD[@]}" "$SENTINEL")
# trailing comment line"
receipt "$SB_REORD" "$SENTINEL"
check "G3 must-pass: a reordered list with a trailing comment selects on its sentinel" "0/1" "$RC/$R"
receipt "$SB_REORD" docs/zz-not-infra.md
check "G3 must-pass: the same reordered list does not select on a non-trigger path" "0/0" "$RC/$R"
# Guard 2 for test-all.sh: an unreadable list selects the runner, with exactly one ERROR line naming the lib.
build_tsb SB_NONE __NONE__
receipt "$SB_NONE" docs/zz-not-infra.md
check "G2 no lib: INFRA_IN_DIFF 1 and one ERROR line (source failed)" "0/1/1/1" "$RC/$R/$(errs)/$(grep -c 'unreadable (source failed)' <<<"$OUT")"
build_tsb SB_EMPTY 'SOLEUR_INFRA_TRIGGER_PATHS=()'
receipt "$SB_EMPTY" docs/zz-not-infra.md
check "G2 an empty array: INFRA_IN_DIFF 1 and one ERROR line (empty)" "0/1/1/1" "$RC/$R/$(errs)/$(grep -c 'unreadable (empty)' <<<"$OUT")"
build_tsb SB_CHARSET "$(lib_text "${REAL[@]}" 'apps/web-platform/infra/*')"
receipt "$SB_CHARSET" docs/zz-not-infra.md
check "G2 an out-of-charset entry: INFRA_IN_DIFF 1 and one ERROR line" "0/1/1/1" "$RC/$R/$(errs)/$(grep -c 'out of charset' <<<"$OUT")"
build_tsb SB_BLANK ''
receipt "$SB_BLANK" docs/zz-not-infra.md SOLEUR_INFRA_TRIGGER_PATHS=apps/
check "G2 an empty lib file plus an exported SOLEUR_INFRA_TRIGGER_PATHS=apps/: INFRA_IN_DIFF 1 (not an array)" "0/1/1/1" "$RC/$R/$(errs)/$(grep -c 'unreadable (not an array)' <<<"$OUT")"

# Mutants of the SANDBOX COPY of test-all.sh (the real runner is never edited). Each must change the named row.
mutant_runner() { # <id> <old> <new> ; prints the mutant path, or nothing when the edit did not land exactly once
  local m="$TMP_ROOT/runner-$1.sh"
  assert_fixture_dir "$m"
  if OLD="$2" NEW="$3" python3 -c '
import os, sys
s = open(sys.argv[1]).read(); o = os.environ["OLD"]
if s.count(o) != 1: sys.exit(1)
open(sys.argv[2], "w").write(s.replace(o, os.environ["NEW"]))' "$RUNNER" "$m"; then printf '%s' "$m"; fi
}
mrow() { # <id> <label> <lib-contents|__NONE__> <path> <real-receipt> <old> <new>
  local m sb
  m="$(mutant_runner "$1" "$6" "$7")"
  if [[ -z "$m" ]]; then fail "G3 mutant $1 did not land exactly once"; return 0; fi
  build_tsb sb "$3" "$m"
  receipt "$sb" "$4"
  if [[ "$R" != "$5" ]]; then pass "G3 mutant $1 ($2) is killed: receipt $R, real $5"; else fail "G3 mutant $1 ($2) survived: receipt $R"; fi
}
mrow TA1 "the block greps another variable" "$(lib_text "${REAL[@]}" "$SENTINEL")" "$SENTINEL" 1 \
  'grep -qF -- "${SOLEUR_INFRA_TRIGGER_PATHS[$_ith_i]}" <<<"$_diff_names"' 'grep -qF -- "${SOLEUR_INFRA_TRIGGER_PATHS[$_ith_i]}" <<<"${_names_other:-}"'
mrow TA2 "the block assigns a renamed variable" "$(lib_text "${REAL[@]}" "$SENTINEL")" "$SENTINEL" 1 \
  $'if _infra_trigger_hit; then\n  _infra_in_diff=1\nfi' $'if _infra_trigger_hit; then\n  _infra_in_diff_x=1\nfi'
mrow TA3 "a literal fallback beside the list" "$(lib_text "${REDUCED[@]}")" "$DROPPED" 0 \
  'if _infra_trigger_hit; then' "if _infra_trigger_hit || grep -qF '$DROPPED' <<<\"\$_diff_names\"; then"
mrow TA4 "only the first entry is read" "$(lib_text "${REAL[@]}" "$SENTINEL")" "$SENTINEL" 1 \
  '_ith_i<${#SOLEUR_INFRA_TRIGGER_PATHS[@]}; _ith_i++' '_ith_i<1; _ith_i++'
mrow TA5 "an unreadable list answers no-hit" __NONE__ docs/zz-not-infra.md 1 \
  '(( _INFRA_TRIG_OK == 1 )) || return 0' '(( _INFRA_TRIG_OK == 1 )) || return 1'
mrow TA6 "the receipt prints a constant" "$(lib_text "${REAL[@]}" "$SENTINEL")" "$SENTINEL" 1 \
  "printf 'INFRA_IN_DIFF\\t%s\\n' \"\$_infra_in_diff\"" "printf 'INFRA_IN_DIFF\\t%s\\n' 0"

# --- anti-vacuity floor --------------------------------------------------------
# Counts REAL cases (total passes minus the one self-test pass). Reported with
# printf + exit rather than through fail(), so an edit that guts fail() cannot
# suppress the floor itself.
# SELFTEST_PASSES is a LITERAL here, not a binding far above: guard-vacuity-floor.test.sh slices the floor plus
# its CONTIGUOUS assignments into a mutant. The self-test asserts passes == 1, so the literal is proven, not chosen.
SELFTEST_PASSES=1
REAL_PASSES=$((passes - SELFTEST_PASSES))
MIN_CASES=57
if [[ "$fails" -eq 0 && "$REAL_PASSES" -lt "$MIN_CASES" ]]; then
  printf 'FATAL: anti-vacuity floor — %s real assertions passed, expected at least %s\n' \
    "$REAL_PASSES" "$MIN_CASES" >&2
  exit 1
fi

echo "$REAL_PASSES passed, $fails failed"
[[ "$fails" -eq 0 ]] || exit 1
