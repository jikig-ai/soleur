# shellcheck shell=bash
set -euo pipefail
# Shared last fragment of every ci-deploy suite. The entrypoint sets CI_DEPLOY_EXPECTED_ROWS; this file turns a FAIL row,
# a lost row or a broken family structure into a red exit. The EXIT trap of fragment 01 rejects a suite that never got here.
: "${CI_DEPLOY_EXPECTED_ROWS:?the entrypoint must state how many counted rows its fragments print}"

# The structure check. A row can vanish with every suite green when no suite sources its fragment or when an entrypoint exits
# before its trap line. The index in ci-deploy.test.sh is the second statement of who runs what, so a dropped `source` line or a
# deleted suite shows too. Every suite checks the whole family: an entrypoint holds only the lines listed here, the trap line
# among them, and sources 01, then exactly the fragments of its index row, then 13.
# A family entrypoint is a ci-deploy*.test.sh with a whole-line `source` of a fragment; ci-deploy-flush.test.sh borrows only the
# mocks of 01, with a redirect, and is not one.
_cid_bad='' _cid_sourced=' ' _cid_index=$'\n'
_cid_trap="trap 'echo \"FAIL: the suite ended before fragment 01 installed its EXIT trap\"; exit 1' EXIT"
while IFS= read -r _cid_l || [[ -n "$_cid_l" ]]; do
  if [[ "$_cid_l" =~ ^'#   '(ci-deploy[a-z0-9-]*\.test\.sh)' '+([0-9][0-9](', '[0-9][0-9])*)'  ' ]]; then
    _cid_index+="${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"$'\n'
  fi
done < "$SCRIPT_DIR/ci-deploy.test.sh"
for _cid_f in "$SCRIPT_DIR"/ci-deploy*.test.sh; do
  _cid_src='' _cid_odd='' _cid_trapped=0
  while IFS= read -r _cid_l || [[ -n "$_cid_l" ]]; do
    if [[ "$_cid_l" =~ ^'source "$SCRIPT_DIR/'(ci-deploy-test-([0-9][0-9])-[a-z0-9-]+\.sh)'"'$ ]]; then
      _cid_src+=" ${BASH_REMATCH[2]}"; _cid_sourced+="${BASH_REMATCH[1]} "
    elif [[ "$_cid_l" == "$_cid_trap" ]]; then
      _cid_trapped=1
    elif [[ -n "$_cid_l" && "$_cid_l" != '#'* && "$_cid_l" != 'set -euo pipefail' && -z "$_cid_odd" \
      && "$_cid_l" != 'SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"' \
      && ! "$_cid_l" =~ ^CI_DEPLOY_EXPECTED_ROWS=[1-9][0-9]*$ ]]; then
      _cid_odd="$_cid_l"
    fi
  done < "$_cid_f"
  [[ -n "$_cid_src" ]] || continue
  [[ -z "$_cid_odd" ]] || _cid_bad+="  ${_cid_f##*/} may hold only the lines the other entrypoints have; move this one into a fragment: $_cid_odd"$'\n'
  (( _cid_trapped == 1 )) || _cid_bad+="  ${_cid_f##*/} needs this line above its first source line: $_cid_trap"$'\n'
  _cid_row="${_cid_src# 01 }"; _cid_row="${_cid_row% 13}"; _cid_row="${_cid_f##*/} ${_cid_row// /, }"
  if [[ "$_cid_src" == ' 01 '*' 13' && "$_cid_index" == *$'\n'"$_cid_row"$'\n'* ]]; then
    _cid_index="${_cid_index/$'\n'"$_cid_row"$'\n'/$'\n'}"
  else
    _cid_bad+="  ${_cid_f##*/} sources$_cid_src; it must source 01, the fragments of its row in the index of ci-deploy.test.sh, then 13"$'\n'
  fi
done
[[ "$_cid_index" == $'\n' ]] || _cid_bad+="  index rows of ci-deploy.test.sh that match no suite:${_cid_index//$'\n'/ | }"$'\n'
for _cid_f in "$SCRIPT_DIR"/ci-deploy-test-*.sh; do
  [[ "$_cid_sourced" == *" ${_cid_f##*/} "* ]] \
    || _cid_bad+="  no suite sources ${_cid_f##*/}: name it ci-deploy-test-NN-*.sh in lower-case letters, digits and hyphens, source it in the suite that runs its rows, add NN to that suite's index row in ci-deploy.test.sh and raise its CI_DEPLOY_EXPECTED_ROWS, or delete it"$'\n'
done
[[ -z "$_cid_bad" ]] || { printf 'FAIL: the structure of the ci-deploy family (every ci-deploy suite reports this):\n%s' "$_cid_bad"; exit 1; }

# #6665: surface a sleep-cap fire BY NAME. Any test whose run_deploy hot-spun under the no-op
# `sleep` aborted with a bare nonzero rc, which reads as an ordinary assertion failure naming the
# wrong cause (the mock's stderr is discarded at 18 call sites, and $MOCK_DIR is removed by
# run_deploy's EXIT trap). This is the one channel that survives, so report it adjacent to the
# results line where it cannot be mistaken for an assertion message.
if [[ -s "$MOCK_SLEEP_CAP_MARKER" ]]; then
  TOTAL=$((TOTAL + 1)); FAIL=$((FAIL + 1))
  echo ""
  echo "  FAIL: sleep-mock invocation cap fired — a wall-clock-gated loop hot-spun under the no-op sleep."
  echo "        This is the named cause; the failing assertion above will name a different one."
  sort -u "$MOCK_SLEEP_CAP_MARKER" | sed 's/^/          /'
fi
rm -f "$MOCK_SLEEP_CAP_MARKER"

echo ""
echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="

# Exact row count (#8077 review): a suite that silently narrows (a block skipped, a loop that iterates zero times, a helper that
# returns before counting) still ends "N/N passed". Deliberately a bare printf + exit 1, NOT a counted assertion through a helper
# that could itself be the thing that broke. Exact and not a floor, because a floor hides a row that was added without raising it,
# and that slack later hides a row that was lost. What a count cannot see: a new row that never runs when the count was not raised
# with it, and one row lost in the same edit that adds another. The history of the old single count is in git (#13062).
# As root a few rows prove nothing, because root ignores file modes; each prints SKIP and raises CI_DEPLOY_ROOT_SKIPS. Two in one
# suite is the most (login hygiene).
(( CI_DEPLOY_ROOT_SKIPS == 0 )) || [[ "$(id -u)" -eq 0 && "$CI_DEPLOY_ROOT_SKIPS" -le 2 ]] \
  || { printf 'FAIL: CI_DEPLOY_ROOT_SKIPS=%s: only a root run may skip rows, and at most 2 in one suite\n' "$CI_DEPLOY_ROOT_SKIPS"; exit 1; }
_cid_want=$((CI_DEPLOY_EXPECTED_ROWS - CI_DEPLOY_ROOT_SKIPS))
if [[ "$TOTAL" -ne "$_cid_want" || $((PASS + FAIL)) -ne "$TOTAL" ]]; then
  printf 'FAIL: row count: TOTAL=%s (PASS+FAIL=%s), expected exactly %s. A row was lost, added or miscounted; update CI_DEPLOY_EXPECTED_ROWS in the entrypoint only for a row you added or removed.\n' \
    "$TOTAL" "$((PASS + FAIL))" "$_cid_want"
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
CI_DEPLOY_FOOTER_TOTAL=$TOTAL # read by the EXIT trap of fragment 01
