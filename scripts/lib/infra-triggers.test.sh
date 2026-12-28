#!/usr/bin/env bash
# Tests for scripts/lib/infra-triggers.sh, the LOCAL infra trigger list (#14381).
#
# THE PROPERTY UNDER TEST. Every consumer of the local infra trigger set takes its entries from
# scripts/lib/infra-triggers.sh and from nowhere else, and the one permitted copy
# (AFFECTED_INFRA_RUNNER_PATHS) equals the list plus its THIS-FILE entry. This is the local
# test-selection set only: no workflow's on.push.paths is a consumer (CTO ruling, #14448).
#
# THREE PARTS.
#   Guard 1 (text): a hard-coded five-consumer manifest plus a census that no other shell file reads
#     the lib, the P4 copy parity (and its one-runner-row premise), the P5 count-phrase check, and the
#     lib's own shape.
#   Guard 4 (text, the negative): no consumer's code holds ANY entry as a literal, anywhere in the
#     file. Behaviour rows drop one entry, so they cannot see a copy of another one (review F1-F3).
#   Guard 3 (behaviour, test-all.sh): a sandboxed `test-all.sh --print-selection --paths=<p>`
#     prints `INFRA_IN_DIFF<TAB><0|1>`, read after the trigger block and its fail-safes. Fixture
#     lists (a sentinel entry no real list holds, the real list minus one entry) prove the verdict
#     follows the list whatever variable the block reads (V2). Mutants of the sandbox copy prove
#     each row can go red. The wait script's and battery-owed's behaviour rows live in
#     plugins/soleur/test/ship-battery-refusal-wait.test.sh (C2) and ship-battery-owed.test.sh (T22).
#
# Stated residuals: a brand-new sixth file that hand-copies entries WITHOUT naming the lib, and an entry
# assembled from fragments, are caught only in review until #14449 lands.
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
  env -u SOLEUR_INFRA_TRIGGER_PATHS bash -c 'set -u; source "$1" || exit 3; [[ "$(declare -p SOLEUR_INFRA_TRIGGER_PATHS 2>/dev/null)" == "declare -a"* ]] || exit 4; (( ${#SOLEUR_INFRA_TRIGGER_PATHS[@]} > 0 )) || exit 5; for _e in "${SOLEUR_INFRA_TRIGGER_PATHS[@]}"; do [[ -n "$_e" ]] || exit 6; done; printf "%s\n" "${SOLEUR_INFRA_TRIGGER_PATHS[@]}"' _ "$1"
}
lib_text() { # <entry>... ; a declarations-only lib holding exactly these entries
  local e
  printf 'SOLEUR_INFRA_TRIGGER_PATHS=(\n'
  for e in "$@"; do printf '  "%s"\n' "$e"; done
  printf ')\n'
}
mapfile -t REAL < <(load_list "$LIB")
# A script's code: full-line and trailing ` #` comments removed (a `#` inside `${#a[@]}` is kept).
code_only() { sed -E 's/(^|[[:space:]])#.*$//' "$1"; }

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
  # A script must name the lib in CODE: a comment naming it is not a read (review TD1).
  if [[ "$c" == *.sh ]]; then
    n="$(code_only "$REPO_ROOT/$c" 2>/dev/null | grep -cF 'infra-triggers.sh')" || true
  else
    n="$(grep -cF 'infra-triggers.sh' "$REPO_ROOT/$c" 2>/dev/null)" || true
  fi
  if [[ "$n" =~ ^[0-9]+$ ]] && (( n > 0 )); then pass "consumer names the lib: $c"; else fail "consumer does not name scripts/lib/infra-triggers.sh: $c"; fi
done
check "the manifest loop ran exactly five per-consumer checks" "5" "$consumers_checked"

# Census (review F4): every tracked non-test shell file whose CODE names the lib is a manifest member, or the
# path registry that lists the lib as a battery path. A sixth reader fails here until it joins the manifest.
# A sixth file that hand-copies entries WITHOUT naming the lib is the stated residual (#14449).
CENSUS_EXEMPT="scripts/lib/test-relevance-paths.sh"
census_extra() { # <root> ; reads root-relative paths on stdin; prints each lib-naming one outside the manifest
  local f m known
  while IFS= read -r f; do
    [[ "$f" == "$LIB_REL" || "$f" == "$CENSUS_EXEMPT" ]] && continue
    grep -qF 'infra-triggers.sh' < <(code_only "$1/$f" 2>/dev/null) || continue
    known=0; for m in "${MANIFEST[@]}"; do [[ "$m" == "$f" ]] && known=1; done
    (( known == 1 )) || printf '%s ' "$f"
  done
}
census_list() { git -C "$REPO_ROOT" ls-files -- '*.sh' | grep -vE '(\.test\.sh$|(^|/)tests?/)'; }
CENSUS_N="$(census_list | grep -c .)" || true
if [[ "$CENSUS_N" =~ ^[0-9]+$ ]] && (( CENSUS_N >= 200 )); then pass "census population is real ($CENSUS_N shell files; review TD-FR2)"; else fail "census population collapsed: ${CENSUS_N:-none} shell files (git ls-files failed?)"; fi
check "census: no lib-reading shell file outside the manifest" "" "$(census_list | census_extra "$REPO_ROOT")"
CEN_DIR="$TMP_ROOT/census"; mkdir -p "$CEN_DIR"
assert_fixture_dir "$CEN_DIR"
printf 'source scripts/lib/infra-triggers.sh\n' > "$CEN_DIR/reader.sh"
printf '# scripts/lib/infra-triggers.sh (a comment only)\n' > "$CEN_DIR/mention.sh"
check "census mutant: a sixth shell file naming the lib in code is red, a comment-only mention is not" "reader.sh " \
  "$(printf '%s\n' reader.sh mention.sh | census_extra "$CEN_DIR")"

# =============================================================================
# Guard 4 — no consumer holds a literal copy of ANY entry (the negative, over the whole file; review F1-F3)
# =============================================================================
# Guard 3 and the ship rows drop ONE entry, so a hand copy of any other entry, one reading `git diff` directly, or
# one placed after the receipt passed them. This asserts the property itself: outside the lib and the one permitted
# copy (AFFECTED_INFRA_RUNNER_PATHS, held by P4), no consumer's code holds an entry as a whole token. Comments and
# echo/printf message lines are not decisions and are skipped; a longer path that merely starts with a directory
# entry (apps/web-platform/infra/run-registered-suites.sh) is not the entry. The lib's own path is exempt: every
# consumer must name it. Residual: an entry assembled from fragments ('bearer-' 'curl.sh') is not seen.
entry_ere() { # <entry> ; ERE matching the entry as a whole token
  local e="$1" esc tail='([^A-Za-z0-9_-]|$)'
  # A directory entry is matched with or without its slash (`infra*`, `${f#…/infra}`, review CQ-F2): the bare
  # name then ends the token, or the slash is followed by no further path character.
  if [[ "$e" == */ ]]; then e="${e%/}"; tail='(/([^A-Za-z0-9_]|$)|[^A-Za-z0-9_./-]|$)'; fi
  esc="$(printf '%s' "$e" | sed -E 's/[].^$*+?(){}|\\[]/\\&/g')"
  printf '(^|[^A-Za-z0-9_.-])%s%s' "$esc" "$tail"
}
literal_hits() { # <file> ; prints "<n> <entry>|" per entry with a whole-token copy, or nothing
  local txt e n
  # Only a PURE message line (`echo "…"`, optionally to stderr) is skipped: an echo or printf feeding a pipe or a
  # list decides (review CQ-F1/TD-FR3). Regex spellings are normalised, so `\.github/…`, `action[.]yml`, `\/`,
  # `[/]` and `[-]` in a pattern are still the entry.
  txt="$(code_only "$1" | grep -vE '^[[:space:]]*echo[[:space:]]+"[^"]*"[[:space:]]*(>&2)?[[:space:]]*$' \
    | sed -E 's/\[\.\]/./g; s/\\\././g; s/\[\/\]/\//g; s/\\\//\//g; s/\[-\]/-/g')"
  for e in "${REAL[@]}"; do
    [[ "$e" == "$LIB_REL" ]] && continue
    n="$(grep -cE -- "$(entry_ere "$e")" <<<"$txt")" || true
    [[ "$n" =~ ^[0-9]+$ ]] && (( n > 0 )) && printf '%s %s|' "$n" "$e"
  done
}
for c in "$RUNNER" "$WAIT" "$OWED"; do
  check "G4: no literal entry copy in ${c#"$REPO_ROOT/"}" "" "$(literal_hits "$c")"
done
G4_DIR="$TMP_ROOT/g4"; mkdir -p "$G4_DIR"
g4_mutant() { # <id> <consumer> <line> ; the consumer with <line> appended, checked for a hit
  assert_fixture_dir "$G4_DIR"
  { cat "$2"; printf '%s\n' "$3"; } > "$G4_DIR/$1.sh"
  if [[ -n "$(literal_hits "$G4_DIR/$1.sh")" ]]; then pass "G4 mutant $1 is killed"; else fail "G4 mutant $1 survived: $3"; fi
}
g4_i=0
for e in "${REAL[@]}"; do
  [[ "$e" == "$LIB_REL" ]] && continue
  g4_i=$((g4_i + 1))
  g4_mutant "R$g4_i" "$RUNNER" "_late=\$(git diff --name-only origin/main...HEAD | grep -cF '$e')"
done
check "G4 ran one runner mutant per non-lib entry" "$(( ${#REAL[@]} - 1 ))" "$g4_i"
g4_mutant RX "$RUNNER" 'grep -qE "^apps/web-platform/infra/" <<<"$_diff_names" && _infra_in_diff=1'
g4_mutant W1 "$WAIT" "_hit=\$(grep -cF 'scripts/lib/bearer-curl.sh' <<<\"\$CHANGED\")"
g4_mutant RE "$RUNNER" 'printf "%s\n" "$_diff_names" | grep -cF scripts/lib/bearer-curl.sh >/dev/null && _infra_in_diff=1'
g4_mutant RG "$RUNNER" 'case "$f" in apps/web-platform/infra*) _infra_in_diff=1 ;; esac'
g4_mutant O1 "$OWED" 'INFRA_RE="${INFRA_RE}|^\.github/actions/infra-credentials/action[.]yml$"'
assert_fixture_dir "$G4_DIR"
{ cat "$RUNNER"; printf '%s\n' "# grep -qF 'scripts/lib/bearer-curl.sh' (a comment)" "  echo \"NOTE: apps/web-platform/infra/ was skipped\""; } > "$G4_DIR/prose.sh"
check "G4 must-pass: a comment and a message line naming entries are not copies" "" "$(literal_hits "$G4_DIR/prose.sh")"

# Review F5: _affected_classify takes the FIRST matching row, so P4 is only about the array the runner really
# routes to while the runner has exactly one row, and that row names AFFECTED_INFRA_RUNNER_PATHS.
# Read from the SOURCED array (what the classifier walks), never from the text: prints "<rows> <first row's array>".
runner_rows() { bash -c 'source "$1" >/dev/null 2>&1 || exit 3; n=0; t=""; for r in "${AFFECTED_CONSUMED_EDGES[@]}"; do [[ "${r%%|*}" == "apps/web-platform/infra/run-registered-suites.sh" ]] || continue; n=$((n + 1)); [[ -n "$t" ]] || t="${r#*|}"; done; printf "%s %s" "$n" "$t"' _ "$1"; }
P4_PREMISE_OK="1 AFFECTED_INFRA_RUNNER_PATHS"
check "P4 premise: the runner has exactly one edge row, and it maps to AFFECTED_INFRA_RUNNER_PATHS" "$P4_PREMISE_OK" "$(runner_rows "$AFF_LIB")"
assert_fixture_dir "$G4_DIR"
sed 's#^  "apps/web-platform/infra/run-registered-suites.sh|AFFECTED_INFRA_RUNNER_PATHS"$#  "apps/web-platform/infra/run-registered-suites.sh|AFFECTED_SCRIPTS_TEST_ALL_SH_PATHS"\n&#' "$AFF_LIB" > "$G4_DIR/aff-dup.sh"
p4p="$(runner_rows "$G4_DIR/aff-dup.sh")"
if [[ "$p4p" != "$P4_PREMISE_OK" ]]; then pass "P4 premise mutant: a second runner row above the real one is red ($p4p)"; else fail "P4 premise mutant survived: $p4p"; fi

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

# A here-string that cannot be written answers "no match" (status 1), and the runner would skip the infra suites (#14651). The list is
# longer than a pipe holds, so bash has to write a file for it, and no file can be written. Run alone: only this function is under test.
TRIG_FN="$(awk '/^_infra_trigger_hit\(\) \{/{f=1} f{print} f&&/^\}$/{exit}' "$RUNNER")"
trig_answer() { # <name to look for in a long list of changed paths> ; prints hit, miss, or what went wrong
  ( eval "$TRIG_FN"; _INFRA_TRIG_OK=1; SOLEUR_INFRA_TRIGGER_PATHS=("$SENTINEL")
    printf -v _diff_names 'docs/%080d.md\n' $(seq 1 1000); _diff_names+="$1"
    (( ${#_diff_names} > 65536 )) || { echo short; exit 0; }
    trap '' XFSZ; ulimit -f 0
    if cat <<<"$_diff_names" >/dev/null 2>&1; then echo here-string-works; exit 0; fi
    if _infra_trigger_hit; then echo hit; else echo miss; fi ) 2>/dev/null | cat
}
check "G2 a long list with the trigger selects although no temp file can be written" "hit" "$(trig_answer "$SENTINEL")"
check "G2 control: the same list without the trigger does not select" "miss" "$(trig_answer docs/last.md)"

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
mrow TA1 "the block reads another variable" "$(lib_text "${REAL[@]}" "$SENTINEL")" "$SENTINEL" 1 \
  '[[ "$_diff_names" == *"${SOLEUR_INFRA_TRIGGER_PATHS[$_ith_i]}"* ]]' '[[ "${_names_other:-}" == *"${SOLEUR_INFRA_TRIGGER_PATHS[$_ith_i]}"* ]]'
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
MIN_CASES=80
if [[ "$fails" -eq 0 && "$REAL_PASSES" -lt "$MIN_CASES" ]]; then
  printf 'FATAL: anti-vacuity floor — %s real assertions passed, expected at least %s\n' \
    "$REAL_PASSES" "$MIN_CASES" >&2
  exit 1
fi

echo "$REAL_PASSES passed, $fails failed"
[[ "$fails" -eq 0 ]] || exit 1
