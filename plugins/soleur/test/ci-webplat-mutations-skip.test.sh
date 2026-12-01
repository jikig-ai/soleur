#!/usr/bin/env bash
# shellcheck disable=SC2016  # several assertions intentionally pin literal workflow shell text
# Guard — test-webplat-mutations may skip only a diff that cannot reach its mutation subjects (#12717).
#
# PROPERTY. The dedicated web-platform mutation matrix stays present and green on every pull request. Only a
# well-formed pull_request raw diff consisting entirely of plain markdown under knowledge-base/ or at the repository
# root may skip the expensive setup and battery steps, and that skip must be explicit. Every uncertainty — mixed or
# unknown paths, scripts under knowledge-base/, malformed rows, mode irregularities, deletion/rename/typechange,
# empty diffs, non-PR events, or broken classifier argv — runs the battery or fails closed.
#
# ASSEMBLY. The shipped classifier is executed directly over fixture raw rows (never a mirror), and the real
# test-webplat-mutations job section in ci.yml is pinned structurally: checkout -> detect -> skip recorder/setup ->
# battery, base-ref classifier extraction, exact Boolean validation, `!= 'false'` execution gates, explicit SKIP
# notice/summary, unchanged matrix membership, and no rows matrix key in this issue.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CLASSIFIER="$REPO_ROOT/scripts/ci-shard-totality-classify.sh"
CI_YML="$REPO_ROOT/.github/workflows/ci.yml"

PASS=0
FAIL=0
TRUE_COUNT=0
FALSE_COUNT=0
pass() { PASS=$((PASS + 1)); echo "ok   $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL $1"; }

_p0=$PASS; _f0=$FAIL
pass "instrument self-test (expected)" >/dev/null
fail "instrument self-test (expected, subtracted)" >/dev/null
if [ "$PASS" -ne $((_p0 + 1)) ] || [ "$FAIL" -ne $((_f0 + 1)) ]; then
  printf 'FATAL: pass()/fail() did not each move their counter\n' >&2
  exit 1
fi
PASS=$_p0; FAIL=$_f0

expect_verdict() { # <desc> <true|false> <event> <stdin-rows>
  local desc="$1" expected="$2" event="$3" rows="$4" actual rc
  actual="$(printf '%s' "$rows" | bash "$CLASSIFIER" "$event" 2>/dev/null)"
  rc=$?
  if [ "$rc" -eq 0 ] && [ "$actual" = "$expected" ]; then
    pass "$desc"
  else
    fail "$desc (want=$expected got='${actual}' rc=$rc)"
  fi
  if [ "$actual" = true ]; then TRUE_COUNT=$((TRUE_COUNT + 1)); fi
  if [ "$actual" = false ]; then FALSE_COUNT=$((FALSE_COUNT + 1)); fi
}

raw_row() { printf ':%s %s 1111111 2222222 %s\t%s\n' "$2" "$3" "$1" "$4"; }
mrow() { raw_row M 100644 100644 "$1"; }
arow() { raw_row A 000000 100644 "$1"; }

echo "── classifier artifact"
if [ -x "$CLASSIFIER" ]; then pass "classifier exists and is executable"; else fail "classifier missing/not executable: $CLASSIFIER"; fi

echo "── decision fixtures"
expect_verdict "kb markdown only may skip" false pull_request "$(mrow knowledge-base/project/learnings/x.md)"
expect_verdict "root and kb markdown together may skip" false pull_request "$(arow knowledge-base/a.md; mrow README.md)"
expect_verdict "markdown plus app source runs" true pull_request "$(mrow knowledge-base/a.md; mrow apps/web-platform/server/approval/gate.ts)"
expect_verdict "shell script under knowledge-base runs" true pull_request "$(mrow knowledge-base/x.sh)"
expect_verdict "unknown non-markdown path runs" true pull_request "$(mrow docs/legal/x.md)"
expect_verdict "empty diff runs" true pull_request ''
expect_verdict "malformed raw row runs" true pull_request $'knowledge-base/a.md\n'
expect_verdict "malformed first row dominates a valid second row" true pull_request $'junk\n'"$(mrow knowledge-base/a.md)"
expect_verdict "deleted markdown runs" true pull_request "$(raw_row D 100644 000000 knowledge-base/a.md)"
expect_verdict "renamed markdown runs" true pull_request "$(raw_row R100 100644 100644 $'knowledge-base/a.md\tknowledge-base/b.md')"
expect_verdict "typechanged markdown runs" true pull_request "$(raw_row T 100644 120000 knowledge-base/a.md)"
expect_verdict "C-quoted markdown path runs" true pull_request "$(mrow '"knowledge-base/x\ny.md"')"
expect_verdict "executable markdown runs" true pull_request "$(raw_row A 000000 100755 knowledge-base/x.md)"
expect_verdict "symlinked markdown runs" true pull_request "$(raw_row A 000000 120000 knowledge-base/x.md)"
expect_verdict "mode-changing markdown modification runs" true pull_request "$(raw_row M 100644 100755 README.md)"
expect_verdict "add with non-null old mode runs" true pull_request "$(raw_row A 100644 100644 knowledge-base/x.md)"

echo "── non-PR events and argv failures"
for event in push merge_group workflow_dispatch schedule; do
  expect_verdict "$event always runs" true "$event" "$(mrow knowledge-base/a.md)"
done
if bash "$CLASSIFIER" </dev/null >/dev/null 2>&1; then fail "missing event argv exits non-zero"; else pass "missing event argv exits non-zero"; fi
if bash "$CLASSIFIER" bogus_event </dev/null >/dev/null 2>&1; then fail "unknown event argv exits non-zero"; else pass "unknown event argv exits non-zero"; fi

echo "── anti-vacuity"
if [ "$TRUE_COUNT" -gt 0 ]; then pass "at least one fixture emitted true"; else fail "no fixture emitted true"; fi
if [ "$FALSE_COUNT" -gt 0 ]; then pass "at least one fixture emitted false"; else fail "no fixture emitted false"; fi

echo "── ci.yml wiring"
section="$(awk '/^  test-webplat-mutations:/{f=1} f && !/^  test-webplat-mutations:/ && /^  [a-zA-Z0-9_-]+:/{exit} f{print}' "$CI_YML")"
if [ -n "$section" ]; then pass "test-webplat-mutations job section extracted"; else fail "test-webplat-mutations job section missing"; fi

require_line() { # <desc> <exact-or-fixed-text>
  if printf '%s\n' "$section" | grep -cF -e "$2" >/dev/null; then pass "$1"; else fail "$1 (missing: $2)"; fi
}

require_line "matrix retains approval battery" 'approval-guard1-mutation'
require_line "matrix retains destroy battery" 'destroy-ask-mutation'
require_line "matrix retains home-census battery" 'home-census-mutations'
require_line "matrix batteries remain one inline list" 'battery: ["approval-guard1-mutation", "destroy-ask-mutation", "home-census-mutations"]'
if printf '%s\n' "$section" | grep -qE '^[[:space:]]+rows:'; then fail "no rows matrix key is introduced"; else pass "no rows matrix key is introduced"; fi

checkout_line="$(printf '%s\n' "$section" | grep -nF 'uses: actions/checkout@' | head -1 | cut -d: -f1)"
detect_line="$(printf '%s\n' "$section" | grep -nF 'name: Classify webplat-mutations applicability' | head -1 | cut -d: -f1)"
setup_line="$(printf '%s\n' "$section" | grep -nF 'name: Setup Bun' | head -1 | cut -d: -f1)"
battery_line="$(printf '%s\n' "$section" | grep -nF 'name: Run mutation battery' | head -1 | cut -d: -f1)"
if [ -n "$checkout_line" ] && [ -n "$detect_line" ] && [ -n "$setup_line" ] && [ -n "$battery_line" ] \
  && [ "$checkout_line" -lt "$detect_line" ] && [ "$detect_line" -lt "$setup_line" ] && [ "$setup_line" -lt "$battery_line" ]; then
  pass "ordering is checkout -> detect -> setup -> battery"
else
  fail "ordering is not checkout -> detect -> setup -> battery (checkout=${checkout_line:-none} detect=${detect_line:-none} setup=${setup_line:-none} battery=${battery_line:-none})"
fi

require_line "base-ref classifier is the PR judge" 'git show "origin/${GITHUB_BASE_REF}:scripts/ci-shard-totality-classify.sh"'
require_line "raw merge-base diff feeds the classifier" 'git diff --raw --no-color --no-ext-diff --ignore-submodules=none "origin/${GITHUB_BASE_REF}...HEAD"'
require_line "classifier output is exactly validated" "webplat-mutations classifier emitted invalid verdict"
require_line "run_battery output is emitted" 'echo "run_battery=$RUN_BATTERY" >> "$GITHUB_OUTPUT"'
require_line "enum-failure fallback forces execution" 'RUN_BATTERY=true'
require_line "git stderr is captured for fallback diagnostics" 'GIT_ERR'
require_line "known non-PR events use the checked-out classifier" 'bash scripts/ci-shard-totality-classify.sh "$EVENT_NAME" </dev/null'
require_line "unknown events fail closed by running" "webplat-mutations classifier received unknown event"
require_line "unknown-event fallback forces execution" 'RUN_BATTERY=true ;;'
require_line "explicit uppercase skip notice exists" '::notice::SKIP webplat-mutations: markdown-only diff'
require_line "explicit uppercase skip summary exists" '**SKIP webplat-mutations: markdown-only diff**'
require_line "leg-count contract is documented" "the \`test\` aggregator's leg contract is unchanged"

step_block() { # <step name>
  awk -v name="$1" '
    $0 == "      - name: " name {f=1; print; next}
    f && /^      - /{exit}
    f{print}
  ' <<<"$section"
}

expect_step_gate() { # <step name> <want exact if line>
  local block
  block="$(step_block "$1")"
  if [ -z "$block" ]; then fail "$1 step exists"; return; fi
  pass "$1 step exists"
  if grep -qxF "$2" <<<"$block"; then pass "$1 carries its execution gate"; else fail "$1 lacks gate: $2"; fi
}

RUN_GATE="        if: steps.detect.outputs.run_battery != 'false'"
expect_step_gate "Setup Bun" "$RUN_GATE"
expect_step_gate "Setup Node.js" "$RUN_GATE"
expect_step_gate "Install web-platform dependencies" "$RUN_GATE"
expect_step_gate "Install likec4 CLI (pinned — matches Dockerfile/package.json)" "$RUN_GATE"
expect_step_gate "Install bubblewrap (C4 render sandbox) and socat (SDK sandbox startup check)" "$RUN_GATE"
expect_step_gate "Run mutation battery" "$RUN_GATE"

detect_block="$(printf '%s\n' "$section" | awk '/^      - name: Classify webplat-mutations applicability/{f=1; print; next} f && /^      - /{exit} f{print}')"
if [ -n "$detect_block" ] && ! grep -qE '^[[:space:]]+if:' <<<"$detect_block"; then
  pass "detect step is unconditional so its output is always populated"
else
  fail "detect step is conditional or missing"
fi
skip_block="$(step_block "Record webplat-mutations skip verdict")"
if grep -qxF "        if: steps.detect.outputs.run_battery == 'false'" <<<"$skip_block"; then
  pass "skip recorder is gated on exact false"
else
  fail "skip recorder lacks exact-false gate"
fi

echo
printf 'Guard: %s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
