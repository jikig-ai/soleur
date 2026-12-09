#!/usr/bin/env bash
# Guard 2 (#12867, PR B): the bastion's host-key proof body equals git-data's, except the name.
#
# Sources: cloud-init-git-data.yml's sshd_config item (`git_data_hostkey_proof`, 4-space indent)
# and bastion-hostkey-proof.sh (`bastion_hostkey_proof`, column 0). Each is extracted by its exact
# header line, de-indented, the git-data name is renamed, and the two must be byte-identical.
#
# parity_check is run once against the tracked files (must pass) and then against MUTATED COPIES
# in a mktemp dir (each must fail): a one-character edit to either side, an unclosed or empty
# extraction, a second definition after a compliant first, and a rename skipped. Tracked files are
# never edited. The git-data body must carry no `${` (template text then equals the render).
#
# ANTI-VACUITY: instrument self-test; floor and conservation by printf + exit (ADR-193).
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASTION="$DIR/bastion-hostkey-proof.sh"
GITDATA="$DIR/cloud-init-git-data.yml"

passes=0
fails=0
cases=0
pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '[FAIL] %s\n' "$1"; if [ -n "${2:-}" ]; then printf '       %s\n' "$2"; fi; }

pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [ "$passes" -ne 1 ] || [ "$fails" -ne 1 ]; then
  printf 'INSTRUMENT BROKEN: pass/fail helpers did not move their counters (passes=%s fails=%s)\n' "$passes" "$fails"
  exit 2
fi
passes=0
fails=0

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

W="$(mktemp -d)"
assert_fixture_dir "$W"
trap 'rm -rf "$W"' EXIT

# extract <file> <name> <indent> -> stdout: the de-indented function, header to closing brace.
# Prints nothing unless the closing brace is found at the same indent (an unclosed body is empty).
extract() {
  awk -v hdr="$3$2() {" -v end="$3}" -v ind="$3" '
    $0 == hdr { f = 1 }
    f { buf = buf substr($0, length(ind) + 1) "\n" }
    f && $0 == end { printf "%s", buf; done = 1; exit }
    END { if (!done) exit 1 }' "$1"
}

# parity_check <bastion-file> <gitdata-file> -> prints one reason word; rc 0 only on "parity".
parity_check() {
  local b=$1 g=$2 nb ng
  nb="$(grep -cE '^[[:space:]]*bastion_hostkey_proof\(\)' "$b" || true)"
  ng="$(grep -cE '^[[:space:]]*git_data_hostkey_proof\(\)' "$g" || true)"
  if [ "$nb" != 1 ]; then echo "bastion_definitions=$nb"; return 1; fi
  if [ "$ng" != 1 ]; then echo "gitdata_definitions=$ng"; return 1; fi
  extract "$b" bastion_hostkey_proof "" > "$W/pc-b" 2>/dev/null || true
  extract "$g" git_data_hostkey_proof "    " > "$W/pc-g" 2>/dev/null || true
  if ! grep -q 'hostkey_mismatch' "$W/pc-b"; then echo bastion_extraction_empty; return 1; fi
  if ! grep -q 'hostkey_mismatch' "$W/pc-g"; then echo gitdata_extraction_empty; return 1; fi
  # shellcheck disable=SC2016  # literal ${ is the point
  if grep -qE '[$%]\{' "$W/pc-g"; then echo gitdata_body_templated; return 1; fi
  sed '1s/^git_data_hostkey_proof() {$/bastion_hostkey_proof() {/' "$W/pc-g" > "$W/pc-g-renamed"
  if ! diff -u "$W/pc-g-renamed" "$W/pc-b" > "$W/pc-diff"; then echo bodies_differ; return 1; fi
  echo parity
}

expect_fail() {  # <name> <bastion-copy> <gitdata-copy> <original> <copy> <want-word>
  cases=$((cases + 1))
  local out rc
  if cmp -s "$4" "$5"; then fail "$1" "the mutation did not land ($5 equals $4)"; return; fi
  out="$(parity_check "$2" "$3")"; rc=$?
  if [ "$rc" -ne 0 ] && [ "$out" = "$6" ]; then pass "$1 -> red ($out)"
  else fail "$1" "want red [$6], got rc $rc [$out]"; fi
}

# expect_fail is an instrument too: a landed edit that keeps parity must FAIL the row.
cp "$BASTION" "$W/st.orig"; { cat "$BASTION"; printf '# self-test tail\n'; } > "$W/st.copy"
expect_fail "instrument self-test (expect_fail on a parity-keeping edit)" "$W/st.copy" "$GITDATA" "$W/st.orig" "$W/st.copy" bodies_differ >/dev/null
if [ "$fails" -ne 1 ] || [ "$cases" -ne 1 ]; then
  printf 'INSTRUMENT BROKEN: expect_fail() passed a row whose check stayed green (fails=%s cases=%s)\n' "$fails" "$cases"; exit 2
fi
passes=0; fails=0; cases=0

for _f in "$BASTION" "$GITDATA"; do
  if [ ! -s "$_f" ]; then
    cases=$((cases + 1)); fail "source present: $_f" "every row below would be vacuous"
    printf '\n%s passed, %s failed (%s assertions) — a source is missing, stopping\n' "$passes" "$fails" "$cases"; exit 1
  fi
done

# ── the tracked files ─────────────────────────────────────────────────────────────────────
cases=$((cases + 1))
_out="$(parity_check "$BASTION" "$GITDATA")"; _rc=$?
if [ "$_rc" -eq 0 ] && [ "$_out" = parity ]; then
  pass "PARITY: bastion_hostkey_proof == git_data_hostkey_proof (renamed, de-indented)"
else
  fail "PARITY: the two proof bodies diverge ($_out)" "$(head -20 "$W/pc-diff" 2>/dev/null)"
fi
cases=$((cases + 1))
_lines="$(wc -l < "$W/pc-b")"
if [ "$_lines" -ge 9 ]; then pass "PARITY: the compared body is non-trivial ($_lines lines)"; else
  fail "PARITY: the compared body has only $_lines lines" "an extraction that stops early would compare a fragment"; fi

# ── mutations (copies only) ───────────────────────────────────────────────────────────────
cp "$BASTION" "$W/b.orig"; cp "$GITDATA" "$W/g.orig"

# row 1: one character changed in the bastion copy.
sed '/^bastion_hostkey_proof() {$/,/^}$/ s/echo hostkey_count/echo hostkey_counT/' "$W/b.orig" > "$W/b1"
expect_fail "row 1: one character changed in the bastion copy" "$W/b1" "$W/g.orig" "$W/b.orig" "$W/b1" bodies_differ
# row 2: one character changed in the git-data copy.
sed '/^    git_data_hostkey_proof() {$/,/^    }$/ s/echo hostkey_count/echo hostkey_counT/' "$W/g.orig" > "$W/g2"
expect_fail "row 2: one character changed in the git-data copy" "$W/b.orig" "$W/g2" "$W/g.orig" "$W/g2" bodies_differ
# row 3a: the bastion copy loses its closing brace at column 0 (unclosed extraction).
awk 'f==0 && /^bastion_hostkey_proof\(\) \{$/{f=1} f==1 && $0=="}"{print "  :"; f=2; next} {print}' "$W/b.orig" > "$W/b3a"
expect_fail "row 3a: bastion copy loses its closing brace (the extraction runs on)" "$W/b3a" "$W/g.orig" "$W/b.orig" "$W/b3a" bodies_differ
# row 3b: the git-data copy re-indented by one space (its exact header no longer matches).
sed 's/^    git_data_hostkey_proof() {$/     git_data_hostkey_proof() {/' "$W/g.orig" > "$W/g3b"
expect_fail "row 3b: git-data extraction empty (header moved)" "$W/b.orig" "$W/g3b" "$W/g.orig" "$W/g3b" gitdata_extraction_empty
# row 4: a second definition appended after a compliant first (a later definition overrides in sh).
{ cat "$W/b.orig"; printf 'bastion_hostkey_proof() {\n  echo ok\n}\n'; } > "$W/b4"
expect_fail "row 4: a second bastion definition after a compliant first" "$W/b4" "$W/g.orig" "$W/b.orig" "$W/b4" bastion_definitions=2
# row 5: the rename not applied (the bastion copy keeps the git-data name).
sed 's/^bastion_hostkey_proof() {$/git_data_hostkey_proof() {/' "$W/b.orig" > "$W/b5"
expect_fail "row 5: rename not applied in the bastion copy" "$W/b5" "$W/g.orig" "$W/b.orig" "$W/b5" bastion_definitions=0
# row 6: the git-data body gains a template interpolation.
# shellcheck disable=SC2016  # literal ${ is the point
# The same edit is mirrored in the bastion copy, so only the templated-body check can red it.
sed '/^    git_data_hostkey_proof() {$/,/^    }$/ s/echo ok/echo ${ok}/' "$W/g.orig" > "$W/g6"
sed '/^bastion_hostkey_proof() {$/,/^}$/ s/echo ok/echo ${ok}/' "$W/b.orig" > "$W/b6"
expect_fail "row 6: both bodies carry the same \${ (template text would differ from the render)" "$W/b6" "$W/g6" "$W/g.orig" "$W/g6" gitdata_body_templated
# row 6b: the same with a %{ template directive.
sed '/^    git_data_hostkey_proof() {$/,/^    }$/ s/echo ok/echo %{ok}/' "$W/g.orig" > "$W/g6b"
sed '/^bastion_hostkey_proof() {$/,/^}$/ s/echo ok/echo %{ok}/' "$W/b.orig" > "$W/b6b"
expect_fail "row 6b: both bodies carry the same %{ (a template directive)" "$W/b6b" "$W/g6b" "$W/g.orig" "$W/g6b" gitdata_body_templated

# Floor and conservation — printf + exit, never through fail(). Threshold is the literal below.
if [ "$cases" -lt 10 ]; then
  printf 'FLOOR: only %s assertions ran (expected at least 10) — rows were lost\n' "$cases"; exit 1
fi
if [ $((passes + fails)) -ne "$cases" ]; then
  printf 'CONSERVATION: passes(%s) + fails(%s) != cases(%s) — a verdict was discarded\n' "$passes" "$fails" "$cases"; exit 1
fi
printf '\n%s passed, %s failed (%s assertions)\n' "$passes" "$fails" "$cases"
[ "$fails" -eq 0 ]
