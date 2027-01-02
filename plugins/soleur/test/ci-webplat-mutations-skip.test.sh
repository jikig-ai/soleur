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
# ASSEMBLY. The shipped classifier is smoke-tested directly over the consumer polarity rows (never a mirror); the
# exhaustive row/mode grammar remains pinned once in ci-shard-totality-skip.test.sh rather than duplicated per consumer.
# The real test-webplat-mutations job section in ci.yml is pinned structurally: checkout -> detect -> skip recorder/setup ->
# battery, base-ref classifier extraction, exact Boolean validation, `!= 'false'` execution gates, explicit SKIP
# notice/summary, the exact five-entry include matrix (#13318: three distinct approval rows arms plus two unsplit
# batteries), safe rows-array invocation, and the tightened 20-minute timeout.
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
  # Not a pipe: a classifier that answers unread gives the writer a SIGPIPE, which pipefail reports (#14391).
  # Not <<<: its added newline would hide a classifier that drops an unterminated last row.
  actual="$(bash "$CLASSIFIER" "$event" 2>/dev/null < <(printf '%s' "$rows" 2>/dev/null))"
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
expect_verdict "root and kb markdown together may skip" false pull_request "$(arow knowledge-base/a.md; mrow README.md)"
expect_verdict "markdown plus app source runs" true pull_request "$(mrow knowledge-base/a.md; mrow apps/web-platform/server/approval/gate.ts)"
expect_verdict "shell script under knowledge-base runs" true pull_request "$(mrow knowledge-base/x.sh)"
expect_verdict "empty diff runs" true pull_request ''
expect_verdict "malformed raw row runs" true pull_request $'knowledge-base/a.md\n'
expect_verdict "mode-changing markdown modification runs" true pull_request "$(raw_row M 100644 100755 README.md)"

echo "── non-PR events and argv failures"
for event in push merge_group workflow_dispatch schedule; do
  expect_verdict "$event always runs" true "$event" "$(mrow knowledge-base/a.md)"
done
if bash "$CLASSIFIER" </dev/null >/dev/null 2>&1; then fail "missing event argv exits non-zero"; else pass "missing event argv exits non-zero"; fi
if bash "$CLASSIFIER" bogus_event </dev/null >/dev/null 2>&1; then fail "unknown event argv exits non-zero"; else pass "unknown event argv exits non-zero"; fi

echo "── anti-vacuity"
if [ "$TRUE_COUNT" -gt 0 ]; then pass "at least one fixture emitted true"; else fail "no fixture emitted true"; fi
if [ "$FALSE_COUNT" -gt 0 ]; then pass "at least one fixture emitted false"; else fail "no fixture emitted false"; fi

echo "── approval rows argv refusals"
APPROVAL_BATTERY="$REPO_ROOT/apps/web-platform/test/approval-guard1-mutation.test.sh"
argv_reject() { # <desc> <argv...>
  local desc="$1" out rc; shift
  out="$(timeout 10 bash "$APPROVAL_BATTERY" "$@" 2>&1)"; rc=$?
  if [ "$rc" -eq 2 ]; then pass "rows argv rejects $desc"; else fail "rows argv rejects $desc (rc=$rc out=$(printf '%s' "$out" | head -c 120))"; fi
}
argv_reject "malformed range" --rows 1x-5
argv_reject "repeated rows" --rows 1-2 --rows 3-4
argv_reject "missing rows value" --rows
argv_reject "equals-shaped rows" --rows=1-2
argv_reject "reversed range" --rows 5-1
argv_reject "out-of-bounds range" --rows 1-610
argv_reject "rows mixed with --only" --rows 1-2 --only G1-1a
argv_reject "rows mixed with --list" --rows 1-2 --list
argv_reject "rows mixed with --check-anchors" --rows 1-2 --check-anchors
argv_reject "missing --only value" --only
argv_reject "rows pre-scan leaves a bare --only" --rows 1-2 --only
argv_reject "unknown argument" --bogus

echo "── approval rows premature-exit floor guard"
probe="$REPO_ROOT/apps/web-platform/test/.approval-rows-trap-probe.sh"
probe_out="$REPO_ROOT/apps/web-platform/test/.approval-rows-trap-probe.out"
vitest_bin="$REPO_ROOT/apps/web-platform/node_modules/.bin/vitest"
created_vitest=0
created_bin_dir=0
created_node_modules_dir=0
if [ -e "$probe" ] || [ -L "$probe" ]; then
  fail "rows premature-exit probe path is already occupied"
else
  if python3 - "$APPROVAL_BATTERY" "$probe" <<'PY'
import sys
src, dst = sys.argv[1], sys.argv[2]
s = open(src).read()
needle = "trap cleanup EXIT"
if s.count(needle) != 1:
    raise SystemExit(f"trap anchor count {s.count(needle)} != 1")
open(dst, "w").write(s.replace(needle, needle + "\nexit 0", 1))
PY
  then
    if [ ! -x "$vitest_bin" ]; then
      [ -d "$REPO_ROOT/apps/web-platform/node_modules" ] || { mkdir "$REPO_ROOT/apps/web-platform/node_modules" && created_node_modules_dir=1; }
      [ -d "$REPO_ROOT/apps/web-platform/node_modules/.bin" ] || { mkdir "$REPO_ROOT/apps/web-platform/node_modules/.bin" && created_bin_dir=1; }
      printf '#!/usr/bin/env bash\nexit 0\n' > "$vitest_bin" && chmod +x "$vitest_bin" && created_vitest=1
    fi
    out="$(timeout 10 bash "$probe" --rows 1-1 >"$probe_out" 2>&1; printf '%s' "$?")"
    rc="$out"
    if [ "$rc" = 2 ] && grep -qF 'authoritative rows arm exited before rows_gate_floor completed' "$probe_out"; then
      pass "rows arm turns a pre-floor exit 0 into exit 2"
    else
      fail "rows arm turns a pre-floor exit 0 into exit 2 (rc=$rc out=$(tail -n 3 "$probe_out" 2>/dev/null | tr '\n' ' ' | head -c 160))"
    fi
  else
    fail "rows premature-exit probe construction"
  fi
  rm -f "$probe" "$probe_out"
  if [ "$created_vitest" = 1 ]; then rm -f "$vitest_bin"; fi
  if [ "$created_bin_dir" = 1 ]; then rmdir "$REPO_ROOT/apps/web-platform/node_modules/.bin" 2>/dev/null || true; fi
  if [ "$created_node_modules_dir" = 1 ]; then rmdir "$REPO_ROOT/apps/web-platform/node_modules" 2>/dev/null || true; fi
fi

echo "── ci.yml wiring"
section="$(awk '/^  test-webplat-mutations:/{f=1} f && !/^  test-webplat-mutations:/ && /^  [a-zA-Z0-9_-]+:/{exit} f{print}' "$CI_YML")"
if [ -n "$section" ]; then pass "test-webplat-mutations job section extracted"; else fail "test-webplat-mutations job section missing"; fi

require_line() { # <desc> <exact-or-fixed-text>
  if printf '%s\n' "$section" | grep -cF -e "$2" >/dev/null; then pass "$1"; else fail "$1 (missing: $2)"; fi
}

require_line "matrix retains approval battery" 'approval-guard1-mutation'
require_line "matrix retains destroy battery" 'destroy-ask-mutation'
require_line "matrix retains home-census battery" 'home-census-mutations'
require_line "matrix uses include entries for battery/rows coupling" 'include:'
require_line "approval rows arm 1-202 is matrixed" 'rows: "1-202"'
require_line "approval rows arm 203-363 is matrixed" 'rows: "203-363"'
require_line "approval rows arm 364-480 is matrixed" 'rows: "364-480"'
require_line "approval rows arm 481-609 is matrixed" 'rows: "481-609"'
require_line "checkout preserves full history for merge-base classification" 'fetch-depth: 0'
require_line "approval job timeout is tightened to forty minutes" 'timeout-minutes: 40'
require_line "approval battery step timeout is twenty minutes" 'timeout-minutes: 20'
require_line "rows value reaches the battery through env" 'MATRIX_ROWS: ${{ matrix.rows }}'
require_line "approval without rows fails closed" 'approval-guard1-mutation matrix child carries no --rows arm'
require_line "unsplit battery with rows fails closed" 'carries rows=$MATRIX_ROWS; refusing partial coverage'
require_line "rows array appends only a nonempty arm" 'args+=(--rows "$MATRIX_ROWS")'
require_line "battery invocation consumes the argv array" 'bash "apps/web-platform/test/${MATRIX_BATTERY}.test.sh" "${args[@]}"'
if grep -qF 'bash apps/web-platform/test/${{ matrix.battery }}.test.sh' <<<"$section" || grep -qF 'bash apps/web-platform/test/${MATRIX_BATTERY}.test.sh' <<<"$section"; then fail "unquoted direct battery invocation remains"; else pass "battery invocation never string-concatenates rows"; fi
if python3 - "$CI_YML" >/dev/null <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
matrix = doc["jobs"]["test-webplat-mutations"]["strategy"]["matrix"]
expected = {"include": [
    {"battery": "approval-guard1-mutation", "rows": "1-202"},
    {"battery": "approval-guard1-mutation", "rows": "203-363"},
    {"battery": "approval-guard1-mutation", "rows": "364-480"},
    {"battery": "approval-guard1-mutation", "rows": "481-609"},
    {"battery": "destroy-ask-mutation"},
    {"battery": "home-census-mutations"},
]}
if matrix != expected:
    raise SystemExit(f"matrix drift: {matrix!r}")
approval = [e for e in matrix["include"] if e["battery"] == "approval-guard1-mutation"]
if sorted((int(e["rows"].split("-")[0]), int(e["rows"].split("-")[1])) for e in approval) != [(1, 202), (203, 363), (364, 480), (481, 609)]:
    raise SystemExit("approval rows arms do not tile 1-609 contiguously")
unsplit = [e for e in matrix["include"] if e["battery"] != "approval-guard1-mutation"]
if any("rows" in e for e in unsplit):
    raise SystemExit("an unsplit battery carries rows")
steps = doc["jobs"]["test-webplat-mutations"]["steps"]
names = [s.get("name", "") for s in steps]
if names.count("Validate mutation matrix shape") != 1:
    raise SystemExit("Validate mutation matrix shape step missing or duplicated")
vi = names.index("Validate mutation matrix shape")
di = names.index("Classify webplat-mutations applicability")
validate = steps[vi]
if vi >= di:
    raise SystemExit("Validate mutation matrix shape does not precede the skip classifier")
if "if" in validate:
    raise SystemExit("Validate mutation matrix shape is conditional, so a skipped leg can bypass it")
validate_run = validate.get("run", "")
for needle in (
    'if [ "$MATRIX_BATTERY" = approval-guard1-mutation ] && [ -z "$MATRIX_ROWS" ]; then',
    "approval-guard1-mutation matrix child carries no --rows arm",
    'if [ "$MATRIX_BATTERY" != approval-guard1-mutation ] && [ -n "$MATRIX_ROWS" ]; then',
    "refusing partial coverage",
):
    if needle not in validate_run:
        raise SystemExit(f"Validate mutation matrix shape lost fail-closed check: {needle}")
run_step = steps[names.index("Run mutation battery")]
if run_step.get("timeout-minutes") != 20:
    raise SystemExit(f"Run mutation battery timeout drifted: {run_step.get('timeout-minutes')!r}")
for needle in (
    'if [ "$MATRIX_BATTERY" = approval-guard1-mutation ] && [ -z "$MATRIX_ROWS" ]; then',
    'if [ "$MATRIX_BATTERY" != approval-guard1-mutation ] && [ -n "$MATRIX_ROWS" ]; then',
):
    if needle not in run_step.get("run", ""):
        raise SystemExit(f"Run mutation battery lost fail-closed check: {needle}")
run = steps[di]["run"]
try:
    pr_branch, nonpr_branch = run.split("\nelse\n  # Non-PR events", 1)
except ValueError as exc:
    raise SystemExit("detect step PR/non-PR branch boundary missing") from exc
if pr_branch.count("\n    RUN_BATTERY=true") != 1:
    raise SystemExit("enum-failure fallback assignment missing or duplicated in the PR branch")
if nonpr_branch.count("\n  RUN_BATTERY=true") != 1:
    raise SystemExit("constant-fold assignment missing or duplicated in the non-PR branch")
for s in steps[di + 1:]:
    want = "steps.detect.outputs.run_battery == 'false'" if s.get("name") == "Record webplat-mutations skip verdict" else "steps.detect.outputs.run_battery != 'false'"
    if s.get("if") != want:
        raise SystemExit(f"post-detect step {s.get('name')!r} gate drift: {s.get('if')!r}")
PY
then
  pass "matrix and every post-detect step gate match the exact contract"
else
  fail "matrix or post-detect step gates drifted from the exact contract"
fi

validate_script="$(mktemp)"
cleanup_validate_script() { rm -f "$validate_script"; }
trap cleanup_validate_script EXIT
if python3 - "$CI_YML" "$validate_script" <<'PY'
import sys, yaml
workflow, out = sys.argv[1], sys.argv[2]
doc = yaml.safe_load(open(workflow))
steps = doc["jobs"]["test-webplat-mutations"]["steps"]
validate = next(s for s in steps if s.get("name") == "Validate mutation matrix shape")
open(out, "w").write(validate["run"])
PY
then
  matrix_shape_rc() { # <battery> <rows>; prints the shipped validation body's exit status
    MATRIX_BATTERY="$1" MATRIX_ROWS="$2" bash "$validate_script" >/dev/null 2>&1
    printf '%s' "$?"
  }
  matrix_shape_case() { # <desc> <battery> <rows> <want-rc>
    local desc="$1" battery="$2" rows="$3" want="$4" rc
    rc="$(matrix_shape_rc "$battery" "$rows")"
    if [ "$rc" = "$want" ]; then pass "shipped matrix-shape validation $desc"; else fail "shipped matrix-shape validation $desc (rc=$rc want=$want)"; fi
  }
  matrix_shape_case "rejects an approval child with no rows" approval-guard1-mutation "" 2
  matrix_shape_case "rejects rows on an unsplit battery" destroy-ask-mutation "1-2" 2
  matrix_shape_case "accepts a valid approval rows arm" approval-guard1-mutation "1-202" 0
  matrix_shape_case "accepts an unflagged unsplit battery" home-census-mutations "" 0
else
  fail "shipped matrix-shape validation body could not be extracted"
fi
rm -f "$validate_script"

checkout_line="$(printf '%s\n' "$section" | grep -nF 'uses: actions/checkout@' | head -1 | cut -d: -f1)"
validate_line="$(printf '%s\n' "$section" | grep -nF 'name: Validate mutation matrix shape' | head -1 | cut -d: -f1)"
detect_line="$(printf '%s\n' "$section" | grep -nF 'name: Classify webplat-mutations applicability' | head -1 | cut -d: -f1)"
setup_line="$(printf '%s\n' "$section" | grep -nF 'name: Setup Bun' | head -1 | cut -d: -f1)"
battery_line="$(printf '%s\n' "$section" | grep -nF 'name: Run mutation battery' | head -1 | cut -d: -f1)"
if [ -n "$checkout_line" ] && [ -n "$validate_line" ] && [ -n "$detect_line" ] && [ -n "$setup_line" ] && [ -n "$battery_line" ] \
  && [ "$checkout_line" -lt "$validate_line" ] && [ "$validate_line" -lt "$detect_line" ] && [ "$detect_line" -lt "$setup_line" ] && [ "$setup_line" -lt "$battery_line" ]; then
  pass "ordering is checkout -> validate -> detect -> setup -> battery"
else
  fail "ordering is not checkout -> validate -> detect -> setup -> battery (checkout=${checkout_line:-none} validate=${validate_line:-none} detect=${detect_line:-none} setup=${setup_line:-none} battery=${battery_line:-none})"
fi

require_line "base-ref classifier is the PR judge" 'git show "origin/${GITHUB_BASE_REF}:scripts/ci-shard-totality-classify.sh"'
require_line "detect step declares the PR head endpoint" "PR_HEAD_SHA: \${{ github.event.pull_request.head.sha || '' }}"
require_line "raw merge-base-to-PR-head diff feeds the classifier" 'git diff --raw --no-color --no-ext-diff --ignore-submodules=none "origin/${GITHUB_BASE_REF}...$PR_HEAD_SHA"'
require_line "PR head object availability is enforced before diffing" 'git cat-file -e "$PR_HEAD_SHA^{commit}"'
require_line "classifier output is exactly validated" "webplat-mutations classifier emitted invalid verdict"
require_line "run_battery output is emitted" 'echo "run_battery=$RUN_BATTERY" >> "$GITHUB_OUTPUT"'
require_line "git stderr is captured for fallback diagnostics" 'GIT_ERR'
require_line "explicit uppercase skip notice exists" '::notice::SKIP webplat-mutations: markdown-only diff'
require_line "explicit uppercase skip summary exists" '**SKIP webplat-mutations: markdown-only diff**'
require_line "leg-count contract is documented" "battery step carries"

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
if grep -qF 'bash scripts/ci-shard-totality-classify.sh' <<<"$detect_block"; then
  fail "non-PR verdict must not execute the candidate classifier"
else
  pass "non-PR verdict never executes the candidate classifier"
fi
if grep -qE 'github\.event\.action|EVENT_ACTION|(^|[^A-Za-z0-9_])ACTION([^A-Za-z0-9_]|$)' <<<"$detect_block"; then
  fail "webplat mutation skip must be action-independent"
else
  pass "webplat mutation skip is action-independent"
fi
if grep -qxF '        id: detect' <<<"$detect_block"; then
  pass "detect step binds the id consumed by every gate"
else
  fail "detect step lacks exact id: detect"
fi
invalid_line="$(grep -nF 'classifier emitted invalid verdict' <<<"$detect_block" | head -1 | cut -d: -f1)"
output_line="$(grep -nF 'echo "run_battery=$RUN_BATTERY" >> "$GITHUB_OUTPUT"' <<<"$detect_block" | head -1 | cut -d: -f1)"
if [ -n "$invalid_line" ] && [ -n "$output_line" ] && [ "$invalid_line" -lt "$output_line" ]; then
  pass "Boolean validation precedes output emission"
else
  fail "Boolean validation does not precede output emission (invalid=${invalid_line:-none} output=${output_line:-none})"
fi
if grep -qF 'echo "::error::webplat-mutations classifier emitted invalid verdict '"'"'$RUN_BATTERY'"'"'" >&2; exit 1 ;;' <<<"$detect_block"; then
  pass "invalid verdict diagnostic exits the detect step"
else
  fail "invalid verdict diagnostic is not paired with exit 1"
fi
if grep -qF 'test-webplat-mutations|Classify webplat-mutations applicability|scripts/ci-shard-totality-classify.sh' "$REPO_ROOT/plugins/soleur/test/ci-classify-step-exec.test.sh"; then
  pass "executed-classifier harness covers the webplat detect step"
else
  fail "executed-classifier harness does not cover the webplat detect step"
fi
if python3 "$REPO_ROOT/plugins/soleur/test/ci-webplat-mutations-kb-census.py" >/dev/null 2>&1; then
  pass "mechanical census finds no live allowlisted-markdown reach"
else
  fail "mechanical census found live or unclassified allowlisted-markdown reach"
fi
for needle in \
  'MIN_UNCONDITIONAL_CHECKS=693' \
  'if [ "$CHECKS_BEFORE_MUTANTS" -lt "$MIN_UNCONDITIONAL_CHECKS" ]; then' \
  'unconditional assertion base: only %s checks ran before the mutant loop'; do
  if grep -qF "$needle" "$APPROVAL_BATTERY"; then
    pass "approval rows arms retain the unconditional assertion-base floor: $needle"
  else
    fail "approval rows arms retain the unconditional assertion-base floor: $needle"
  fi
done
for harness in approval-guard1-mutation destroy-ask-mutation home-census-mutations; do
  harness_path="$REPO_ROOT/apps/web-platform/test/$harness.test.sh"
  for needle in \
    'live knowledge-base reached the mutation sandbox' \
    'root-level markdown reached the mutation sandbox' \
    'cp -al "$APP/node_modules"' \
    'mutation sandbox symlink escapes its root' \
    'for plugin_part in skills agents commands; do'; do
    if grep -qF "$needle" "$harness_path"; then
      pass "$harness positively pins isolation control: $needle"
    else
      fail "$harness lacks isolation control: $needle"
    fi
  done
  if grep -qF 'ln -s "$APP/node_modules"' "$harness_path"; then
    fail "$harness retains the node_modules symlink realpath portal"
  else
    pass "$harness has no node_modules symlink realpath portal"
  fi
  if grep -E '^[[:space:]]*ln[[:space:]].*knowledge-base' "$harness_path" >/dev/null; then
    fail "$harness links knowledge-base into its mutation sandbox"
  else
    pass "$harness has no knowledge-base link command"
  fi
done
if grep -qF 'mktemp -d "$REPO/.' "$REPO_ROOT/apps/web-platform/test/approval-guard1-mutation.test.sh" \
  && grep -qF 'mktemp -d "$REPO/.' "$REPO_ROOT/apps/web-platform/test/destroy-ask-mutation.test.sh" \
  && grep -qF 'mktemp -d "$REPO_ROOT/.' "$REPO_ROOT/apps/web-platform/test/home-census-mutations.test.sh" \
  && ! grep -qF 'mktemp -d "${TMPDIR:-/var/tmp}/' "$REPO_ROOT/apps/web-platform/test/approval-guard1-mutation.test.sh" \
  && ! grep -qF 'mktemp -d "${TMPDIR:-/var/tmp}/' "$REPO_ROOT/apps/web-platform/test/destroy-ask-mutation.test.sh" \
  && ! grep -qF 'mktemp -d "${TMPDIR:-/var/tmp}/' "$REPO_ROOT/apps/web-platform/test/home-census-mutations.test.sh"; then
  pass "all three batteries allocate inside the registered checkout, outside the orphan-reaper traversal and on the hardlink mount"
else
  fail "a battery leaves the registered checkout or the hardlink mount"
fi
skip_block="$(step_block "Record webplat-mutations skip verdict")"
if grep -qxF "        if: steps.detect.outputs.run_battery == 'false'" <<<"$skip_block"; then
  pass "skip recorder is gated on exact false"
else
  fail "skip recorder lacks exact-false gate"
fi

echo
total=$((PASS + FAIL))
if [ "$total" -lt 77 ]; then
  printf '[FATAL] assertion floor: only %s assertions ran, want >=77\n' "$total" >&2
  exit 1
fi
printf 'Guard: %s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
