#!/usr/bin/env bash
# Unit tests for scripts/followthroughs/keyward-mldsa-trigger-14965.sh (#13779, Pillar 2).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$SCRIPT_DIR/keyward-mldsa-trigger-14965.sh"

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

WORK="$(mktemp -d)"
assert_fixture_dir "$WORK"
# shellcheck disable=SC2329  # invoked via EXIT trap below
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

PASS=0
FAIL=0
CASES=0

pass() {
  PASS=$((PASS + 1))
  printf '  PASS: %s\n' "$1"
}

fail() {
  FAIL=$((FAIL + 1))
  printf '  FAIL: %s\n' "$1"
  if [[ -n "${2:-}" ]]; then
    printf '        %s\n' "$2"
  fi
}

# --- ADR-193 instrument self-test -----------------------------------------------------------------
_p0=$PASS
_f0=$FAIL
pass "instrument-probe-ok" >/dev/null
fail "instrument-probe-bad" >/dev/null
if [[ $((PASS - _p0)) -ne 1 || $((FAIL - _f0)) -ne 1 ]]; then
  printf 'INSTRUMENT SELF-TEST FAILED: pass delta=%d fail delta=%d\n' "$((PASS - _p0))" "$((FAIL - _f0))" >&2
  exit 1
fi
PASS=$_p0
FAIL=$_f0

echo "=== keyward-mldsa-trigger-14965.test.sh ==="

CASES=$((CASES + 1))
if [[ -x "$SUT" ]]; then
  pass "probe script is executable"
else
  fail "probe script is executable" "$SUT is not +x"
fi

CASES=$((CASES + 1))
if ! grep -qE '\$\{[A-Za-z0-9_]+:\?' "$SUT"; then
  pass "probe script contains zero \${VAR:?} parameter errors"
else
  fail "probe script contains forbidden \${VAR:?}"
fi

rc=0
out="$(bash "$SUT" 2>&1)" || rc=$?

CASES=$((CASES + 1))
if [[ "$rc" -eq 5 ]]; then
  pass "probe exits 5 (ACTION REQUIRED, never self-closing 0)"
else
  fail "probe must exit 5" "got rc=$rc"
fi

for needle in "ACTION REQUIRED" "ADR-341" "2027-06-30" "webcrypto_modern_algorithms" "#14965"; do
  CASES=$((CASES + 1))
  case "$out" in
    *"$needle"*) pass "probe output cites $needle" ;;
    *) fail "probe output missing $needle" "$out" ;;
  esac
done

# AP-025 xtrace refusal
CASES=$((CASES + 1))
xrc=0
bash -x "$SUT" >/dev/null 2>&1 || xrc=$?
if [[ "$xrc" -eq 78 ]]; then
  pass "AP-025: probe refuses bash -x with exit 78"
else
  fail "AP-025: probe must exit 78 under bash -x" "got xrc=$xrc"
fi

# Mutation check: flipping exit 5 -> exit 0 in a temp copy must differ and exit 0 (not 5)
MUT="$WORK/mut-probe.sh"
sed 's/^exit 5$/exit 0/' "$SUT" > "$MUT"
chmod 755 "$MUT"
mut_rc=0
bash "$MUT" >/dev/null 2>&1 || mut_rc=$?
CASES=$((CASES + 1))
if ! cmp -s "$SUT" "$MUT" && [[ "$mut_rc" -eq 0 ]]; then
  pass "mutation: flipping exit 5 to exit 0 is caught (mut_rc=$mut_rc)"
else
  fail "mutation: exit-0 mutant failed check" "mut_rc=$mut_rc"
fi

printf '\nkeyward-mldsa-trigger-14965.test.sh: pass=%d fail=%d cases=%d\n' "$PASS" "$FAIL" "$CASES"
if [[ $((PASS + FAIL)) -ne "$CASES" ]]; then
  printf 'CONSERVATION MISMATCH: pass(%d) + fail(%d) != cases(%d)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
MIN_CASES=10
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf 'FLOOR TRIPPED: only %d cases ran, expected at least %d\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
exit 0
