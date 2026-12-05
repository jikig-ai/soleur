#!/usr/bin/env bash
# Unit & invariant suite for scripts/followthroughs/soleur-repo-owner-13473.sh (Ref #13471, #13473).
# Verifies notify-only exit contract ({2, 3, 5, 78}, never 0 or 1), xtrace refusal (Rule A),
# missing GH_TOKEN handling, and cutover signal transitions.

set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

unset GH_TOKEN GITHUB_TOKEN

DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd -P "$DIR/../.." && pwd -P)"
SUT="$REPO_ROOT/scripts/followthroughs/soleur-repo-owner-13473.sh"

SANDBOX="$(mktemp -d)" || { printf 'FATAL: mktemp -d failed\n' >&2; exit 2; }
trap 'rm -rf "$SANDBOX"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

CASES=0
PASSES=0
FAILS=0
declare -a FAILURES=()

pass() { PASSES=$((PASSES + 1)); printf '  PASS: %s\n' "$1"; }
fail() { FAILS=$((FAILS + 1)); FAILURES+=("$1"); printf '  FAIL: %s\n' "$1"; [[ $# -lt 2 ]] || printf '        %s\n' "$2"; }
check_eq() {
  CASES=$((CASES + 1))
  if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1" "expected [$2] got [$3]"; fi
}
check_has() {
  CASES=$((CASES + 1))
  if [[ "$3" == *"$2"* ]]; then pass "$1"; else fail "$1" "missing [$2] in output"; fi
}

# Self-test (ADR-193)
_sp="$PASSES" _sf="$FAILS"
pass "st-p" >/dev/null; fail "st-f" >/dev/null
if (( PASSES != _sp + 1 || FAILS != _sf + 1 || ${#FAILURES[@]} != 1 )); then
  printf 'FATAL: helper self-test failed\n' >&2; exit 1
fi
PASSES="$_sp" FAILS="$_sf" FAILURES=()

STUBS="$SANDBOX/stubs"
mkdir -p "$STUBS"
cat > "$STUBS/gh" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
case "${1:-}" in
  issue)
    if [[ "${STUB_ISSUE_RC:-0}" != 0 ]]; then exit "$STUB_ISSUE_RC"; fi
    printf '%s\n' "${STUB_ISSUE_STATE:-OPEN}"
    ;;
  api)
    if [[ "${STUB_TARGET_MODE:-404}" == "live" ]]; then
      printf 'soleur-ai/soleur\n'
      exit 0
    elif [[ "${STUB_TARGET_MODE:-404}" == "404" ]]; then
      echo "gh: Not Found (HTTP 404)" >&2
      exit 1
    elif [[ "${STUB_TARGET_MODE:-404}" == "port404" ]]; then
      echo "dial tcp 10.0.0.1:40412: i/o timeout" >&2
      exit 1
    else
      echo "gh: Internal Server Error (HTTP 500)" >&2
      exit 1
    fi
    ;;
  *)
    exit 64
    ;;
esac
STUB
chmod +x "$STUBS/gh"

run_probe() {
  LAST_RC=0
  LAST_OUT="$(PATH="$STUBS:$PATH" bash "$SUT" 2>&1)" || LAST_RC=$?
}

# 1. Xtrace refused when GH_TOKEN set -> 78
_rc=0; PATH="$STUBS:$PATH" GH_TOKEN=stub bash -x "$SUT" >/dev/null 2>&1 || _rc=$?
check_eq "xtrace-refused-rc78" "78" "$_rc"

# 2. Missing GH_TOKEN -> 3 (CANNOT ESTABLISH)
run_probe
check_eq "missing-token-rc3" "3" "$LAST_RC"
check_has "missing-token-msg" "CANNOT ESTABLISH:" "$LAST_OUT"

# 3. #13473 OPEN and soleur-ai/soleur 404 -> 2 (NOT YET)
GH_TOKEN=stub STUB_ISSUE_STATE=OPEN STUB_TARGET_MODE=404 run_probe
check_eq "open-and-404-rc2" "2" "$LAST_RC"
check_has "open-and-404-msg" "NOT YET:" "$LAST_OUT"

# 4. #13473 CLOSED -> 5 (ACTION REQUIRED)
GH_TOKEN=stub STUB_ISSUE_STATE=CLOSED STUB_TARGET_MODE=404 run_probe
check_eq "closed-issue-rc5" "5" "$LAST_RC"
check_has "closed-issue-msg" "ACTION REQUIRED:" "$LAST_OUT"

# 5. soleur-ai/soleur live (even if #13473 still OPEN) -> 5 (ACTION REQUIRED)
GH_TOKEN=stub STUB_ISSUE_STATE=OPEN STUB_TARGET_MODE=live run_probe
check_eq "target-live-rc5" "5" "$LAST_RC"
check_has "target-live-msg" "ACTION REQUIRED:" "$LAST_OUT"

# 6. GitHub 500 on target probe -> 3 (CANNOT ESTABLISH, never 0 or 1)
GH_TOKEN=stub STUB_ISSUE_STATE=OPEN STUB_TARGET_MODE=500 run_probe
check_eq "target-500-rc3" "3" "$LAST_RC"
check_has "target-500-msg" "CANNOT ESTABLISH:" "$LAST_OUT"

# 6b. Non-404 network error containing substring "404" (ephemeral port :40412) -> 3 (NOT 2!)
GH_TOKEN=stub STUB_ISSUE_STATE=OPEN STUB_TARGET_MODE=port404 run_probe
check_eq "target-port404-not-downgraded-rc3" "3" "$LAST_RC"
check_has "target-port404-msg" "CANNOT ESTABLISH:" "$LAST_OUT"

# 7. GitHub issue read failure -> 3 (CANNOT ESTABLISH, never 0 or 1)
GH_TOKEN=stub STUB_ISSUE_RC=1 run_probe
check_eq "issue-err-rc3" "3" "$LAST_RC"
check_has "issue-err-msg" "CANNOT ESTABLISH:" "$LAST_OUT"

# 8. Unexpected issue state -> 3
GH_TOKEN=stub STUB_ISSUE_STATE=BOGUS STUB_TARGET_MODE=404 run_probe
check_eq "unexpected-state-rc3" "3" "$LAST_RC"
check_has "unexpected-state-msg" "CANNOT ESTABLISH:" "$LAST_OUT"

# 9. Static check: probe never contains `exit 0` or `exit 1`
check_eq "never-exits-0-or-1" "0" "$(grep -cE '^[[:space:]]*exit[[:space:]]+[01]\b' "$SUT" || true)"

if (( PASSES + FAILS != CASES )) || (( FAILS != ${#FAILURES[@]} )); then
  printf '[FATAL] verdict accounting broken\n' >&2; exit 1
fi
MIN_CASES=18
if (( CASES < MIN_CASES )); then
  printf '[FATAL] anti-vacuity assertion floor: only %d cases ran, floor is %d\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if (( CASES > MIN_CASES )); then
  printf '[FATAL] anti-vacuity assertion floor: %d cases ran, expected exact %d\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
printf '\n%d passed, %d failed (%d cases)\n' "$PASSES" "$FAILS" "$CASES"
(( FAILS == 0 )) || exit 1
printf 'ALL TESTS PASSED\n'
exit 0
