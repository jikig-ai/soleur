#!/usr/bin/env bash
# actions-event-policy.test.sh — the offline battery for the pull_request_target Actions event
# policies (#13445). Two guards, one suite:
#
#   Guard 1  scripts/lint-actions-event-policy.py   workflow files <-> canonical (static, required)
#   Guard 2  scripts/apply-actions-event-policy.sh  canonical <-> live policy set (--check / --apply)
#
# The row ids below are the plan's Guard Contract ids
# (knowledge-base/project/plans/archive/20261203-165938-2026-12-03-fix-pull-request-target-actions-policy-plan.md):
# Guard 1 rows 1-22, H1-H3, H5, H6 and Guard 2 rows 1-8, 11, 12, H1-H6. Guard 2 rows 9, 10 and 13
# (the drift-workflow wiring of the live policy probe) were retired with that drift-leg probe
# (#13457/#13520); the drift leg now runs scripts/cla-startup-failure-check.sh instead.
#
# FIXTURES ARE SYNTHESIZED (cq-test-fixtures-synthesized-only). Guard 1 rows run the lint over a
# synthesized workflow tree and a synthesized canonical in a mktemp sandbox. Guard 2 rows run a
# sandbox COPY of the script with the synthesized canonical beside it, against a STRICT, STATEFUL
# `gh` stub on PATH:
#   * it models only `gh api` with `-X/--method`, `-H/--header`, `--input`, `-f/-F/--field/--raw-field`
#     and exactly the endpoints the script may call; anything else is REFUSED (exit 64, a line in
#     refusals.log). Every row asserts refusals.log is empty unless the row is about a refusal;
#   * it rejects any call that does not carry `-H "X-GitHub-Api-Version: 2026-03-10"`;
#   * it treats `--input` / a field flag without `-X GET` as a write (gh defaults such a call to
#     POST), so a write hidden inside --check shows up as a non-GET line in calls.log;
#   * on 4xx/5xx it prints a JSON error body on stdout, `gh: <msg> (HTTP <code>)` on stderr and
#     exits 1 — the real gh contract — and a recorded POST/PUT changes the state the next LIST sees.
#
# Never touches the network: `env -i` with PATH="<stub bin>:/usr/bin:/bin" and a sandbox HOME.
set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
LINT="$REPO_ROOT/scripts/lint-actions-event-policy.py"
APPLY="$REPO_ROOT/scripts/apply-actions-event-policy.sh"
REAL_CANONICAL="$REPO_ROOT/scripts/actions-event-policy-canonical.json"
REMEDY_POINTER='infra/github/README.md#actions-event-policies'
API_HEADER='X-GitHub-Api-Version: 2026-03-10'

# The declared row total is EXPECTED_ROWS, bound directly above the row-count floor at the bottom
# of this file. The suite fails unless EXACTLY that many rows ran, and fails on 0 passed.

SUITE_TMP="$(mktemp -d "${TMPDIR}/actions-event-policy-test.XXXXXXXX")" || {
  echo "FATAL: mktemp failed" >&2; exit 2; }
cleanup_suite() { [[ -n "${SUITE_TMP:-}" && -d "$SUITE_TMP" ]] && rm -rf "$SUITE_TMP" || true; return 0; }
trap cleanup_suite EXIT

PASS=0
FAIL=0
ASSERTED=0
# ASSERTED is incremented at the CALL SITE (inside the expect_* helpers, before the verdict),
# never inside pass()/fail(), so a neutered verdict helper breaks PASS+FAIL == ASSERTED below.
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() {
  FAIL=$((FAIL + 1))
  echo "  FAIL: $1"; [[ $# -lt 2 ]] || echo "        $2"
}

# accounting_ok <pass> <fail> <asserted> <declared> -> 0 iff every declared row ran, each recorded
# exactly one verdict, and at least one passed. Exercised by the H5 rows below and used by the
# end-of-suite check.
accounting_ok() {
  [[ "$3" -eq "$4" ]] || return 1
  [[ $(($1 + $2)) -eq "$3" ]] || return 1
  [[ "$1" -ge 1 ]] || return 1
  return 0
}

REAL_JQ="$(command -v jq || true)"
if [[ -z "$REAL_JQ" ]]; then echo "FATAL: jq required" >&2; exit 2; fi
if ! python3 -I -c 'import yaml' > /dev/null 2>&1; then echo "FATAL: python3 with PyYAML required" >&2; exit 2; fi

squash() { tr '\n' ' ' < "$1" | cut -c1-400; }

echo "=== actions-event-policy ==="

# ------------------------------------------------------------------------------------------------
# Instrument self-test (the pass/fail helpers and the accounting arbiter)
# ------------------------------------------------------------------------------------------------
echo "--- instrument ---"
# probe_counts <helper> — run one verdict helper against FRESH function-local counters (bash's
# dynamic scoping makes the helper's increments land on these locals) and print "PASS:FAIL".
probe_counts() { local PASS=0 FAIL=0; "$1" probe > /dev/null 2>&1; echo "$PASS:$FAIL"; }
# A wrong count is reported with printf >&2 + exit DIRECTLY, never through fail(): a broken fail()
# could otherwise record its own failure as a pass.
ASSERTED=$((ASSERTED + 1))
got="$(probe_counts pass)"
if [[ "$got" != "1:0" ]]; then
  printf '[FATAL] I1 pass() moves PASS only: got PASS:FAIL=%s, want 1:0\n' "$got" >&2; exit 1
fi
pass "I1 pass() moves PASS only"
ASSERTED=$((ASSERTED + 1))
got="$(probe_counts fail)"
if [[ "$got" != "0:1" ]]; then
  printf '[FATAL] I2 fail() moves FAIL only: got PASS:FAIL=%s, want 0:1\n' "$got" >&2; exit 1
fi
pass "I2 fail() moves FAIL only"
H5_N=10 # any declared total; these rows test the arbiter, the real total is bound at the floor
ASSERTED=$((ASSERTED + 1))
if ! accounting_ok 0 0 0 "$H5_N"; then pass "H5a (G1+G2) 0 rows executed fails the suite"
else fail "H5a (G1+G2) 0 rows executed fails the suite"; fi
ASSERTED=$((ASSERTED + 1))
if ! accounting_ok $((H5_N - 1)) 0 $((H5_N - 1)) "$H5_N"; then
  pass "H5b (G1+G2) a row-count below the declared total fails the suite"
else fail "H5b (G1+G2) a row-count below the declared total fails the suite"; fi
ASSERTED=$((ASSERTED + 1))
if accounting_ok "$H5_N" 0 "$H5_N" "$H5_N"; then
  pass "H5c control: the full declared count with every verdict recorded is accepted"
else fail "H5c control: the full declared count with every verdict recorded is accepted"; fi

# ------------------------------------------------------------------------------------------------
# Guard 1 — lint-actions-event-policy.py
# ------------------------------------------------------------------------------------------------
echo "--- Guard 1: workflow <-> canonical static guard ---"

SYN_CANON="$SUITE_TMP/synthesized-canonical.json"
cat > "$SYN_CANON" <<'EOF'
{
  "repository": "jikig-ai/soleur",
  "policies": [
    {
      "name": "allow-pull_request_target-cla",
      "target": "actions",
      "enforcement": "active",
      "conditions": { "workflow_path": { "include": [".github/workflows/cla.yml", ".github/workflows/cla-evidence.yml"], "exclude": [] } },
      "rules": [ { "type": "restrict_action_events", "parameters": { "allowed_events": ["pull_request_target", "issue_comment"] } } ]
    },
    {
      "name": "allow-pull_request_target-dev-ledger-reconcile",
      "target": "actions",
      "enforcement": "active",
      "conditions": { "workflow_path": { "include": [".github/workflows/dev-ledger-reconcile.yml"], "exclude": [] } },
      "rules": [ { "type": "restrict_action_events", "parameters": { "allowed_events": ["pull_request_target", "workflow_dispatch"] } } ]
    }
  ]
}
EOF

write_cla() { # <path> [extra-trigger-line]
  {
    printf 'name: cla\non:\n  issue_comment:\n    types: [created]\n'
    printf '  pull_request_target:\n    types: [opened, synchronize, reopened]\n'
    if [[ -n "${2:-}" ]]; then printf '  %s\n' "$2"; fi
    printf 'jobs:\n  check:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo ok\n'
  } > "$1"
}

ROW_N=0
ROW=""
ROW_SETUP_ERR=""
LINT_ALSO="" # an optional second needle the next expect_lint row must also print
new_row() { # fresh baseline tree: 3 canonical-covered files + one unrelated workflow
  ROW_N=$((ROW_N + 1))
  ROW="$SUITE_TMP/g1-$ROW_N"
  ROW_SETUP_ERR=""
  LINT_ALSO=""
  mkdir -p "$ROW/wf"
  cp "$SYN_CANON" "$ROW/canon.json"
  write_cla "$ROW/wf/cla.yml"
  cat > "$ROW/wf/cla-evidence.yml" <<'EOF'
name: cla-evidence
on:
  pull_request_target:
    types: [opened, synchronize, reopened]
  issue_comment:
    types: [created, edited, deleted]
jobs:
  evidence:
    runs-on: ubuntu-latest
    steps:
      - run: echo ok
EOF
  cat > "$ROW/wf/dev-ledger-reconcile.yml" <<'EOF'
name: dev-ledger-reconcile
on:
  workflow_dispatch:
    inputs:
      pr:
        required: true
        type: string
  pull_request_target:
    types: [closed]
    branches: [main]
jobs:
  reconcile:
    runs-on: ubuntu-latest
    steps:
      - run: echo ok
EOF
  cat > "$ROW/wf/ci.yml" <<'EOF'
name: ci
on:
  push:
    branches: [main]
  pull_request:
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - run: echo ok
EOF
}

# mut_canon <jq-filter> — mutate THIS row's canonical in the current shell and prove it landed. A
# filter that errors or changes nothing would make a RED row pass for an unrelated reason.
mut_canon() {
  if ! "$REAL_JQ" "$1" "$ROW/canon.json" > "$ROW/canon.next" 2> "$ROW/jqerr.txt"; then
    ROW_SETUP_ERR="mutate: jq filter failed: $1 :: $(squash "$ROW/jqerr.txt")"; return 0
  fi
  if cmp -s "$ROW/canon.json" "$ROW/canon.next"; then
    ROW_SETUP_ERR="mutate: filter produced NO change (vacuous row): $1"; return 0
  fi
  mv "$ROW/canon.next" "$ROW/canon.json"
}

# The body below is a COPY. The canonical definition lives in
# plugins/soleur/test/test-helpers.sh; plugins/soleur/test/fixture-dir-operand-assert.test.sh
# asserts this copy is byte-equal to it. Do not reword it in one file only. #7652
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

# add_trigger <workflow-file> <event> — add a bare `<event>:` trigger as the last key of the on:
# mapping (the baseline files all have `jobs:` right after it) and prove the edit landed.
add_trigger() {
  local f="$1"
  assert_fixture_dir "$f"
  if ! sed "s/^jobs:\$/  $2:\njobs:/" "$f" > "$f.next" 2> "$ROW/sederr.txt"; then
    ROW_SETUP_ERR="mutate: sed failed: $(squash "$ROW/sederr.txt")"; return 0
  fi
  if cmp -s "$f" "$f.next"; then ROW_SETUP_ERR="mutate: add_trigger changed nothing: $f"; return 0; fi
  mv "$f.next" "$f"
}

# expect_lint <label> <want-rc> <needle> [absent-needle]
# A non-zero row must ALSO print its own message substring (and LINT_ALSO, when set) and the remedy
# pointer, and must never print a Python traceback; a zero row must print the OK line.
expect_lint() {
  local label="$1" want="$2" needle="$3" absent="${4:-}" rc out
  ASSERTED=$((ASSERTED + 1))
  if [[ -n "$ROW_SETUP_ERR" ]]; then fail "$label" "$ROW_SETUP_ERR"; return 0; fi
  out="$ROW/out.txt"
  python3 -I "$LINT" --canonical "$ROW/canon.json" --workflows-dir "$ROW/wf" > "$out" 2>&1
  rc=$?
  if [[ "$rc" != "$want" ]]; then fail "$label" "expected exit $want, got $rc: $(squash "$out")"; return 0; fi
  if grep -q 'Traceback' "$out"; then fail "$label" "printed a traceback: $(squash "$out")"; return 0; fi
  if ! grep -qF -- "$needle" "$out"; then fail "$label" "missing message '$needle': $(squash "$out")"; return 0; fi
  if [[ -n "$LINT_ALSO" ]] && ! grep -qF -- "$LINT_ALSO" "$out"; then
    fail "$label" "missing message '$LINT_ALSO': $(squash "$out")"; return 0
  fi
  if [[ -n "$absent" ]] && grep -qF -- "$absent" "$out"; then
    fail "$label" "printed '$absent', which belongs to a different row: $(squash "$out")"; return 0
  fi
  if [[ "$want" != 0 ]] && ! grep -qF -- "$REMEDY_POINTER" "$out"; then
    fail "$label" "no remedy pointer to $REMEDY_POINTER: $(squash "$out")"; return 0
  fi
  pass "$label (exit $rc)"
}

new_row
expect_lint "G1 control: the synthesized baseline tree passes" 0 "OK: 4 workflow file(s) parsed, 3 declare pull_request_target, 2 polic(ies) checked"

new_row
printf 'on: { pull_request_target: {} }\njobs: {}\n' > "$ROW/wf/new.yml"
LINT_ALSO="- Hold: Operator-authorizes: bash scripts/apply-actions-event-policy.sh --apply"
expect_lint "G1.1 an uncovered pull_request_target workflow is rejected (with the exact Hold line)" 1 "uncovered: .github/workflows/new.yml"

new_row
rm -f "$ROW/wf/"*.yml
expect_lint "G1.2 an empty workflows dir fails closed (anti-vacuity, exit 2)" 2 "anti-vacuity: 0 workflow file(s) parsed"

new_row
printf 'on:\n  pull_request_target:\n    types: [opened]\njobs: {}\n' > "$ROW/wf/aa-first.yml"
printf 'on:\n  pull_request_target:\n    types: [opened]\njobs: {}\n' > "$ROW/wf/zz-second.yml"
LINT_ALSO="uncovered: .github/workflows/aa-first.yml"
expect_lint "G1.3 TWO uncovered files (one sorted after the compliant ones) are both named" 1 "uncovered: .github/workflows/zz-second.yml"
G1_ROW4_OUT=""
G1_ROW5_OUT=""

new_row
mut_canon '(.policies[0].conditions.workflow_path.include) |= map(select(. != ".github/workflows/cla-evidence.yml"))'
expect_lint "G1.4 a declarer dropped from the include is rejected" 1 "uncovered: .github/workflows/cla-evidence.yml" "covers-non-declarer"
G1_ROW4_OUT="$ROW/out.txt"

new_row
mut_canon '.policies[0].conditions.workflow_path.include += [".github/workflows/ci.yml"]'
expect_lint "G1.5 the canonical covering a non-declarer is rejected" 1 "covers-non-declarer: .github/workflows/ci.yml" "uncovered:"
G1_ROW5_OUT="$ROW/out.txt"

new_row
write_cla "$ROW/wf/cla.yml" "merge_group:"
expect_lint "G1.6 a trigger added to a covered file is rejected" 1 "only in workflow: [merge_group]"

new_row
mut_canon '.policies[0].rules[0].parameters.allowed_events += ["workflow_dispatch"]'
expect_lint "G1.7 an allowed event the files do not use is rejected" 1 "only in policy: [workflow_dispatch]"

new_row
add_trigger "$ROW/wf/cla-evidence.yml" merge_group
expect_lint "G1.7b a trigger added to the SECOND include path of policy 1 is rejected" 1 \
  "event-set-mismatch: .github/workflows/cla-evidence.yml"
new_row
add_trigger "$ROW/wf/dev-ledger-reconcile.yml" push
expect_lint "G1.7c a trigger added to a workflow of the SECOND policy is rejected" 1 \
  "event-set-mismatch: .github/workflows/dev-ledger-reconcile.yml"

new_row
mut_canon '.policies[0].conditions.workflow_path.include = ["~ALL"]'
expect_lint "G1.8a include [~ALL] is rejected" 1 "not an exact workflow path: '~ALL'"
new_row
mut_canon '.policies[0].conditions.workflow_path.include = [".github/workflows/*.yml"]'
expect_lint "G1.8b a glob include is rejected" 1 "not an exact workflow path: '.github/workflows/*.yml'"
new_row
mut_canon '.policies[0].conditions.workflow_path.include = []'
expect_lint "G1.8c an empty include is rejected" 1 "include must be a non-empty list"
new_row
mut_canon 'del(.policies[0].conditions.workflow_path)'
expect_lint "G1.8d a removed workflow_path is rejected" 1 "conditions.workflow_path is missing"

new_row
mut_canon '.policies[0].conditions.workflow_path.exclude = [".github/workflows/x.yml"]'
expect_lint "G1.9 a non-empty exclude is rejected" 1 "exclude must be []"

new_row
mut_canon '.policies[0].enforcement = "evaluate"'
expect_lint "G1.10a enforcement evaluate is rejected" 1 'enforcement must be "active"'
new_row
mut_canon '.policies[0].enforcement = "disabled"'
expect_lint "G1.10b enforcement disabled is rejected" 1 'enforcement must be "active"'

new_row
mut_canon '.policies[1].conditions.workflow_path.include += [".github/workflows/cla.yml"]'
expect_lint "G1.11 one path in two policies is rejected" 1 "duplicate-coverage: .github/workflows/cla.yml"

new_row
mut_canon '.policies[1].name = .policies[0].name'
expect_lint "G1.12 a duplicate policy name is rejected" 1 "duplicate-name: 'allow-pull_request_target-cla'"

new_row
mut_canon '.policies[0].rules += [{"type": "restrict_action_events", "parameters": {"allowed_events": ["pull_request_target"]}}]'
expect_lint "G1.13a a second rule is rejected" 1 "rules must be exactly one rule"
new_row
mut_canon '.policies[0].rules[0].type = "allow_action_events"'
expect_lint "G1.13b a changed rule type is rejected" 1 'rule type must be "restrict_action_events"'

new_row
printf 'on: [push\njobs: {\n' > "$ROW/wf/broken.yml"
expect_lint "G1.14 an invalid YAML workflow fails closed (fix <file>, no apply remedy)" 2 \
  "fix .github/workflows/broken.yml: does not parse" "Operator-authorizes"

new_row
printf 'on: pull_request_target\njobs: {}\n' > "$ROW/wf/new.yml"
expect_lint "G1.15a the string form is seen" 1 "uncovered: .github/workflows/new.yml"
new_row
printf 'on: [push, pull_request_target]\njobs: {}\n' > "$ROW/wf/new.yml"
expect_lint "G1.15b the list form is seen" 1 "uncovered: .github/workflows/new.yml"
new_row
printf 'on:\n  pull_request_target: {}\njobs: {}\n' > "$ROW/wf/new.yaml"
expect_lint "G1.15c the .yaml extension is seen" 1 "uncovered: .github/workflows/new.yaml"

new_row
mut_canon '.policies[0].conditions.workflow_path.include += [".github/workflows/ghost.yml"]'
expect_lint "G1.16 an include path with no file is rejected" 1 "missing-file: .github/workflows/ghost.yml"

new_row
: > "$ROW/wf/empty.yml"
expect_lint "G1.17a an empty workflow file fails closed" 2 "is empty"
new_row
printf -- '- a\n- b\n' > "$ROW/wf/list.yml"
expect_lint "G1.17b a top-level list fails closed" 2 "top level is not a mapping"

new_row
printf 'name: no-trigger\njobs: {}\n' > "$ROW/wf/no-on.yml"
expect_lint "G1.18 a workflow with no on: key is an empty event set (must-PASS)" 0 "OK: 5 workflow file(s) parsed, 3 declare pull_request_target"

new_row
printf '"on": pull_request_target\njobs: {}\n' > "$ROW/wf/quoted.yml"
expect_lint "G1.19 the quoted \"on\" key is seen" 1 "uncovered: .github/workflows/quoted.yml"

new_row
printf '"on": push\non: pull_request_target\njobs: {}\n' > "$ROW/wf/both.yml"
expect_lint "G1.20a a quoted \"on\" beside a bare on fails closed" 2 'both a quoted "on" key and a bare on key'
new_row
printf 'on: pull_request_target\non: push\njobs: {}\n' > "$ROW/wf/dup.yml"
expect_lint "G1.20b a duplicate on key fails closed" 2 "duplicate key"
new_row
printf 'x-base: &base\n  pull_request_target: {}\non:\n  <<: *base\n  push: {}\njobs: {}\n' > "$ROW/wf/merge.yml"
expect_lint "G1.20c a YAML merge key fails closed" 2 "fix .github/workflows/merge.yml: merge key"

new_row
printf 'on: pull_request_target\njobs: {}\n' > "$ROW/wf/.evil.yml"
expect_lint "G1.21a a dotfile workflow is enumerated" 1 "uncovered: .github/workflows/.evil.yml"
new_row
printf 'on: pull_request_target\njobs: {}\n' > "$ROW/wf/x.YML"
expect_lint "G1.21b an upper-case .YML is enumerated" 1 "uncovered: .github/workflows/x.YML"
new_row
ln -s ci.yml "$ROW/wf/link.yml"
expect_lint "G1.21c a symlink in the workflows dir fails closed" 2 "symlink"
new_row
mkdir -p "$ROW/wf/sub"
printf 'on: pull_request_target\njobs: {}\n' > "$ROW/wf/sub/nested.yml"
expect_lint "G1.21d a subdirectory holding YAML fails closed" 2 "subdirectory"

new_row
mut_canon '.policies[0].bypass = true'
expect_lint "G1.22a an unknown canonical key is rejected" 1 "unknown key 'bypass'"
new_row
mut_canon 'del(.repository)'
expect_lint "G1.22b a missing repository is rejected" 1 "repository must be a non-empty"
new_row
mut_canon '.policies[0].name = ""'
expect_lint "G1.22c an empty policy name is rejected" 1 "policy name must be a non-empty string"
new_row
mut_canon '.policies[1].rules[0].parameters.allowed_events = ["workflow_dispatch"]'
expect_lint "G1.22d allowed_events without pull_request_target is rejected" 1 "allowed_events must contain pull_request_target"
new_row
mut_canon '.policies[0].target = "branch"'
expect_lint "G1.22e a target other than actions is rejected" 1 'target must be "actions"'

# --- harness rows -------------------------------------------------------------------------------
new_row
mut_canon '.policies[0].conditions.workflow_path.include |= reverse | .policies[0].rules[0].parameters.allowed_events |= reverse | .policies |= reverse'
printf 'on:\n  schedule:\n    - cron: "0 0 * * *"\njobs: {}\n' > "$ROW/wf/unrelated.yml"
expect_lint "G1.H1 reordered arrays and an unrelated workflow pass (must-PASS, not the canonical)" 0 "OK: 5 workflow file(s) parsed, 3 declare pull_request_target, 2 polic(ies) checked"

new_row
cat > "$ROW/wf/mentions.yml" <<'EOF'
# This workflow is NOT a pull_request_target workflow; it only names the trigger here.
on:
  push:
jobs:
  x:
    runs-on: ubuntu-latest
    steps:
      - run: echo "pull_request_target is mentioned only in a string"
EOF
expect_lint "G1.H2 a comment/run-string mention is not a declaration (must-PASS)" 0 "OK: 5 workflow file(s) parsed, 3 declare pull_request_target"

ASSERTED=$((ASSERTED + 1))
H3_OUT="$SUITE_TMP/g1-h3.txt"
python3 -I "$LINT" --canonical "$REAL_CANONICAL" --workflows-dir "$REPO_ROOT/.github/workflows" > "$H3_OUT" 2>&1
rc=$?
if [[ "$rc" == 0 ]] && grep -qE '^OK: [0-9]+ workflow file\(s\) parsed, 3 declare pull_request_target, 2 polic\(ies\) checked$' "$H3_OUT"; then
  pass "G1.H3 the live tree with the committed canonical passes (3 declarers, 2 policies)"
else
  fail "G1.H3 the live tree with the committed canonical passes (3 declarers, 2 policies)" "exit $rc: $(squash "$H3_OUT")"
fi

# CI wiring: the lint runs as a member step of the guards-ruleset job (the required context).
# Comment lines are dropped first, then only the guards-ruleset job block is scanned.
ASSERTED=$((ASSERTED + 1))
CI_YML="$REPO_ROOT/.github/workflows/ci.yml"
ci_hits="$(awk '/^[[:space:]]*#/ {next}
  /^  guards-ruleset:[[:space:]]*$/ {inb = 1; next}
  inb && /^  [^ ]/ {inb = 0}
  inb {print}' "$CI_YML" 2> /dev/null \
  | grep -cxE '[[:space:]]*run: python3 -I scripts/lint-actions-event-policy\.py[[:space:]]*')"
if [[ "$ci_hits" == 1 ]]; then
  pass "G1.CI ci.yml runs the lint exactly once inside the guards-ruleset job"
else
  fail "G1.CI ci.yml runs the lint exactly once inside the guards-ruleset job" "found $ci_hits uncommented invocation(s) in the job block"
fi

# H6: rows 4 and 5 are told apart by their messages, not only by an exit code they share.
ASSERTED=$((ASSERTED + 1))
if [[ -f "$G1_ROW4_OUT" && -f "$G1_ROW5_OUT" ]] \
  && grep -qF 'uncovered:' "$G1_ROW4_OUT" && ! grep -qF 'covers-non-declarer' "$G1_ROW4_OUT" \
  && grep -qF 'covers-non-declarer' "$G1_ROW5_OUT" && ! grep -qF 'uncovered:' "$G1_ROW5_OUT"; then
  pass "G1.H6 rows 4 and 5 carry distinct violation classes"
else
  fail "G1.H6 rows 4 and 5 carry distinct violation classes"
fi

# ------------------------------------------------------------------------------------------------
# Guard 2 — apply-actions-event-policy.sh against the strict, stateful gh stub
# ------------------------------------------------------------------------------------------------
echo "--- Guard 2: canonical <-> live (stubbed gh) ---"

BIN="$SUITE_TMP/bin"
FAULT_BIN="$SUITE_TMP/fault-bin"
mkdir -p "$BIN" "$FAULT_BIN" "$SUITE_TMP/home" "$SUITE_TMP/tmp"

cat > "$BIN/gh" <<'STUB'
#!/usr/bin/env bash
# Strict, stateful `gh` stub for actions-event-policy.test.sh. Refuses unmodeled argv.
set -u
shopt -s nullglob
FIX="${STUB_FIX:?STUB_FIX unset}"
JQ="${STUB_JQ:?STUB_JQ unset}"
BASE="repos/jikig-ai/soleur/actions/policies"
ARGV="$*"
refuse() {
  printf 'STUB-UNEXPECTED: %s :: %s\n' "$1" "$ARGV" >> "$FIX/refusals.log"
  printf 'STUB-UNEXPECTED: %s\n' "$1" >&2
  exit 64
}
http_fail() { # <code> <message>
  printf '{"message":"%s SECRET-BODY-MARKER","status":"%s"}\n' "$2" "$1"
  printf 'gh: %s (HTTP %s)\n' "$2" "$1" >&2
  exit 1
}
[[ "${1:-}" == "api" ]] || refuse "not a 'gh api' call"
shift
method=""; hdr_ok=0; input=""; fields=0; endpoint=""
while (($#)); do
  case "$1" in
    -X|--method)
      (($# >= 2)) || refuse "flag $1 without a value"; method="$2"; shift 2 ;;
    -H|--header)
      (($# >= 2)) || refuse "flag $1 without a value"
      [[ "$2" == "X-GitHub-Api-Version: 2026-03-10" ]] || refuse "unmodeled header: $2"
      hdr_ok=1; shift 2 ;;
    --input)
      (($# >= 2)) || refuse "flag $1 without a value"; input="$2"; shift 2 ;;
    -f|-F|--field|--raw-field)
      (($# >= 2)) || refuse "flag $1 without a value"; fields=1; shift 2 ;;
    -*) refuse "unmodeled flag: $1" ;;
    *)
      [[ -z "$endpoint" ]] || refuse "a second positional argument: $1"
      endpoint="$1"; shift ;;
  esac
done
if [[ -z "$method" ]]; then
  if [[ -n "$input" || "$fields" -eq 1 ]]; then method="POST"; else method="GET"; fi
fi
printf '%s %s\n' "$method" "$endpoint" >> "$FIX/calls.log"
[[ "$hdr_ok" -eq 1 ]] || refuse "missing X-GitHub-Api-Version: 2026-03-10"
[[ "${GH_TOKEN:-}" == "fake-token" ]] || refuse "GH_TOKEN is not the fixture token fake-token"
[[ "${GH_HOST:-}" == "github.com" ]] || refuse "GH_HOST is not pinned to github.com"
[[ -n "${GH_CONFIG_DIR:-}" ]] || refuse "GH_CONFIG_DIR is not pinned"
[[ -z "${GH_ENTERPRISE_TOKEN:-}${GITHUB_ENTERPRISE_TOKEN:-}" ]] || refuse "an enterprise token reached gh"
if [[ "$method" == "GET" && ( -n "$input" || "$fields" -eq 1 ) ]]; then refuse "GET with a body/field"; fi
if [[ "$method" != "GET" && ( -z "$input" || "$fields" -eq 1 ) ]]; then refuse "write without exactly an --input body"; fi

state_files() { local f; for f in "$FIX"/state/*.json; do printf '%s\n' "$f"; done; }
file_for_id() { local f; for f in "$FIX"/state/*-"$1".json; do printf '%s\n' "$f"; return 0; done; return 1; }

record_write() {
  local seq
  seq=$(( $(find "$FIX/writes" -type f | wc -l) + 1 ))
  cp "$input" "$FIX/writes/$seq-$method.json"
}

case "$method $endpoint" in
  "GET $BASE?has_parents=true&per_page=100")
    if [[ -f "$FIX/list-fault" ]]; then
      fault="$(cat "$FIX/list-fault")"
      if [[ "$fault" == "nonjson" ]]; then printf '<html>SECRET-BODY-MARKER</html>\n'; exit 0; fi
      http_fail "$fault" "Forbidden"
    fi
    files=( "$FIX"/state/*.json )
    tc="null"; [[ -f "$FIX/total_count" ]] && tc="$(cat "$FIX/total_count")"
    if ((${#files[@]} == 0)); then
      "$JQ" -n --argjson tc "$tc" '{total_count: ($tc // 0), policies: []}'
    else
      "$JQ" -s --argjson tc "$tc" '{total_count: ($tc // length), policies: map(del(.conditions, .rules))}' "${files[@]}"
    fi
    ;;
  "GET $BASE/"*)
    id="${endpoint#"$BASE/"}"
    [[ "$id" =~ ^[0-9]+$ ]] || refuse "non-numeric policy id"
    [[ -f "$FIX/detail-404-$id" ]] && http_fail 404 "Not Found"
    if [[ -f "$FIX/detail-body-$id" ]]; then cat "$FIX/detail-body-$id"; exit 0; fi
    f="$(file_for_id "$id")" || http_fail 404 "Not Found"
    cat "$f"
    ;;
  "POST $BASE")
    "$JQ" -e 'type == "object"' "$input" > /dev/null 2>&1 || refuse "POST body is not a JSON object"
    record_write
    name="$("$JQ" -r '.name' "$input")"
    [[ -f "$FIX/post-fault-$name" ]] && http_fail "$(cat "$FIX/post-fault-$name")" "Internal Server Error"
    id=$(( 30000 + $(find "$FIX/writes" -type f | wc -l) ))
    "$JQ" --argjson id "$id" '. + {id: $id, source_type: "Repository", source: "jikig-ai/soleur", node_id: "NEW\($id)"}' \
      "$input" > "$FIX/state/90-$id.json"
    cat "$FIX/state/90-$id.json"
    ;;
  "PUT $BASE/"*)
    id="${endpoint#"$BASE/"}"
    [[ "$id" =~ ^[0-9]+$ ]] || refuse "non-numeric policy id"
    "$JQ" -e 'type == "object"' "$input" > /dev/null 2>&1 || refuse "PUT body is not a JSON object"
    record_write
    f="$(file_for_id "$id")" || http_fail 404 "Not Found"
    "$JQ" -s '.[0] as $old | .[1] + {id: $old.id, source_type: $old.source_type, source: $old.source, node_id: $old.node_id}' \
      "$f" "$input" > "$f.next" && mv "$f.next" "$f"
    cat "$f"
    ;;
  *) refuse "unmodeled endpoint" ;;
esac
STUB
chmod +x "$BIN/gh"

# jq wrapper for the mid-run fault row: passes through until the first gh call has been logged,
# then fails every later jq call — a failure that lands AFTER the script has started reading.
cat > "$FAULT_BIN/jq" <<'WRAP'
#!/usr/bin/env bash
if [[ -s "$STUB_FIX/calls.log" ]]; then echo "jq: injected failure" >&2; exit 5; fi
exec "$STUB_JQ" "$@"
WRAP
chmod +x "$FAULT_BIN/jq"

# The script under test runs from a sandbox copy, with the SYNTHESIZED canonical beside it.
APP="$SUITE_TMP/app"
mkdir -p "$APP"
cp "$APPLY" "$APP/apply-actions-event-policy.sh" 2> /dev/null
cp "$SYN_CANON" "$APP/actions-event-policy-canonical.json"

# mk_copy <name> <sed-script> -> sets COPY to a mutated sandbox copy, or ROW_SETUP_ERR if the
# edit did not land (a no-op mutation would make the row vacuous).
COPY=""
mk_copy() {
  local d="$SUITE_TMP/copy-$1"
  mkdir -p "$d"
  cp "$SYN_CANON" "$d/actions-event-policy-canonical.json"
  COPY="$d/apply-actions-event-policy.sh"
  if ! sed -e "$2" "$APPLY" > "$COPY" 2> "$d/sederr.txt"; then
    ROW_SETUP_ERR="mutate: sed failed: $(squash "$d/sederr.txt")"; return 0
  fi
  if cmp -s "$APPLY" "$COPY"; then ROW_SETUP_ERR="mutate: sed changed nothing (vacuous row): $2"; fi
}

FIX=""
new_fix() {
  ROW_N=$((ROW_N + 1))
  FIX="$SUITE_TMP/g2-$ROW_N"
  ROW_SETUP_ERR=""
  mkdir -p "$FIX/state" "$FIX/writes"
  : > "$FIX/calls.log"
  : > "$FIX/refusals.log"
}

# live_policy <order> <id> <canonical-name> [source_type] — a live detail object built from the
# synthesized canonical, carrying every server-side field the normalizer must ignore.
live_policy() {
  # shellcheck disable=SC2016 # a jq program: $n/$id/$st are jq variables
  "$REAL_JQ" --arg n "$3" --argjson id "$2" --arg st "${4:-Repository}" '
    .policies[] | select(.name == $n)
    | {id: $id, name, target, source_type: $st, source: "jikig-ai/soleur", enforcement,
       conditions: {workflow_path: {exclude: .conditions.workflow_path.exclude,
                                    include: .conditions.workflow_path.include}},
       rules, node_id: "NODE\($id)", created_at: "2026-12-03T00:00:00Z",
       updated_at: "2026-12-03T00:00:00Z", _links: {self: {href: "https://example.invalid/\($id)"}}}' \
    "$SYN_CANON" > "$FIX/state/$1-$2.json"
  if [[ ! -s "$FIX/state/$1-$2.json" ]]; then ROW_SETUP_ERR="fixture: no canonical policy named $3"; fi
}
seed_clean() {
  live_policy 10 20687 allow-pull_request_target-cla
  live_policy 20 20709 allow-pull_request_target-dev-ledger-reconcile
}
# mut_live <order> <id> <jq-filter> — mutate one live object (state/<order>-<id>.json, as written by
# live_policy) in this shell; prove it landed.
mut_live() {
  local f="$FIX/state/$1-$2.json"
  if [[ ! -f "$f" ]]; then ROW_SETUP_ERR="fixture: no live policy $1-$2"; return 0; fi
  if ! "$REAL_JQ" "$3" "$f" > "$f.next" 2> "$FIX/jqerr.txt"; then
    ROW_SETUP_ERR="mutate: jq filter failed: $3 :: $(squash "$FIX/jqerr.txt")"; return 0
  fi
  if cmp -s "$f" "$f.next"; then ROW_SETUP_ERR="mutate: filter produced NO change (vacuous row): $3"; return 0; fi
  mv "$f.next" "$f"
}

# run_script <script> <args...>  -> RUN_RC, output in $FIX/out.txt
# TOKEN_MODE: env (default, GH_TOKEN=$TOKEN_VAL) | file (GH_TOKEN_FILE holding $TOKEN_VAL)
TOKEN_MODE="env"
TOKEN_VAL="fake-token"
PATH_PREFIX="$BIN"
RUN_RC=0
run_script() {
  local script="$1"; shift
  local tokenvar
  if [[ "$TOKEN_MODE" == "file" ]]; then
    printf '%s\n' "$TOKEN_VAL" > "$FIX/token"
    chmod 600 "$FIX/token"
    tokenvar="GH_TOKEN_FILE=$FIX/token"
  else
    tokenvar="GH_TOKEN=$TOKEN_VAL"
  fi
  # A hostile ambient gh environment the script must override (the stub refuses it otherwise).
  env -i PATH="$PATH_PREFIX:/usr/bin:/bin" HOME="$SUITE_TMP/home" TMPDIR="$SUITE_TMP/tmp" \
    GH_HOST=ghes.example.invalid GH_ENTERPRISE_TOKEN=ambient GITHUB_ENTERPRISE_TOKEN=ambient \
    "$tokenvar" STUB_FIX="$FIX" STUB_JQ="$REAL_JQ" bash "$script" "$@" > "$FIX/out.txt" 2>&1
  RUN_RC=$?
}

count_calls() { grep -cE "$1" "$FIX/calls.log"; }

# expect_apply <label> <want-rc> <needle> <args...>
# Every row: exit code, its finding line, the final verdict line matching the exit code, an empty
# refusals.log (unless EXPECT_REFUSAL=1), and for --check rows zero non-GET calls. ROW_CHECK names
# an optional function that echoes a reason and returns non-zero to fail the row.
ROW_CHECK=""
EXPECT_REFUSAL=0
SCRIPT_UNDER_TEST="$APP/apply-actions-event-policy.sh"
expect_apply() {
  local label="$1" want="$2" needle="$3" verdict reason; shift 3
  ASSERTED=$((ASSERTED + 1))
  if [[ -n "$ROW_SETUP_ERR" ]]; then fail "$label" "$ROW_SETUP_ERR"; return 0; fi
  run_script "$SCRIPT_UNDER_TEST" "$@"
  if [[ "$EXPECT_REFUSAL" == 1 ]]; then
    if [[ ! -s "$FIX/refusals.log" ]]; then fail "$label" "the stub refused nothing: $(squash "$FIX/out.txt")"; return 0; fi
    if [[ "$RUN_RC" == 0 ]]; then fail "$label" "a refused call still exited 0"; return 0; fi
    pass "$label (refused: $(head -1 "$FIX/refusals.log" | cut -c1-120))"; return 0
  fi
  if [[ -s "$FIX/refusals.log" ]]; then fail "$label" "stub refusals: $(squash "$FIX/refusals.log")"; return 0; fi
  if [[ "$RUN_RC" != "$want" ]]; then fail "$label" "expected exit $want, got $RUN_RC: $(squash "$FIX/out.txt")"; return 0; fi
  case "$want" in 0) verdict=clean ;; 1) verdict=drift ;; 2) verdict=unverifiable ;; *) verdict="" ;; esac
  if [[ -n "$verdict" && "$(tail -n 1 "$FIX/out.txt")" != "verdict=$verdict" ]]; then
    fail "$label" "last line is not verdict=$verdict: $(squash "$FIX/out.txt")"; return 0
  fi
  if [[ -n "$needle" ]] && ! grep -qF -- "$needle" "$FIX/out.txt"; then
    fail "$label" "missing '$needle': $(squash "$FIX/out.txt")"; return 0
  fi
  if grep -qF 'SECRET-BODY-MARKER' "$FIX/out.txt"; then
    fail "$label" "response bytes were echoed: $(squash "$FIX/out.txt")"; return 0
  fi
  if [[ "${1:-}" == "--check" ]] && grep -qv '^GET ' "$FIX/calls.log"; then
    fail "$label" "--check issued a non-GET: $(squash "$FIX/calls.log")"; return 0
  fi
  if [[ -n "$ROW_CHECK" ]] && ! reason="$("$ROW_CHECK")"; then fail "$label" "$reason"; return 0; fi
  pass "$label (exit $RUN_RC)"
}
reset_row_opts() { ROW_CHECK=""; EXPECT_REFUSAL=0; TOKEN_MODE="env"; TOKEN_VAL="fake-token"
  PATH_PREFIX="$BIN"; SCRIPT_UNDER_TEST="$APP/apply-actions-event-policy.sh"; }

no_writes() {
  local n; n="$(grep -cvE '^GET ' "$FIX/calls.log")"
  [[ "$n" == 0 ]] || { echo "expected zero writes, got $n: $(squash "$FIX/calls.log")"; return 1; }
}
no_calls() { [[ ! -s "$FIX/calls.log" ]] || { echo "expected zero gh calls: $(squash "$FIX/calls.log")"; return 1; }; }

# --- Stub instrument rows ----------------------------------------------------------------------
new_fix; reset_row_opts
ASSERTED=$((ASSERTED + 1))
env -i PATH="$BIN:/usr/bin:/bin" GH_TOKEN=fake-token GH_HOST=github.com GH_CONFIG_DIR="$SUITE_TMP/home" \
  STUB_FIX="$FIX" STUB_JQ="$REAL_JQ" "$BIN/gh" api "repos/jikig-ai/soleur/actions/policies?has_parents=true&per_page=100" > "$FIX/out.txt" 2>&1
rc=$?
if [[ "$rc" == 64 ]] && grep -qF 'missing X-GitHub-Api-Version' "$FIX/refusals.log"; then
  pass "G2.S1 the stub refuses a call without the API-version header"
else fail "G2.S1 the stub refuses a call without the API-version header" "rc=$rc refusals: $(squash "$FIX/refusals.log")"; fi

new_fix; reset_row_opts
ASSERTED=$((ASSERTED + 1))
env -i PATH="$BIN:/usr/bin:/bin" GH_TOKEN=fake-token GH_HOST=github.com GH_CONFIG_DIR="$SUITE_TMP/home" \
  STUB_FIX="$FIX" STUB_JQ="$REAL_JQ" "$BIN/gh" api --paginate -H "$API_HEADER" "repos/jikig-ai/soleur/actions/policies?has_parents=true&per_page=100" > "$FIX/out.txt" 2>&1
rc=$?
if [[ "$rc" == 64 ]] && grep -qF 'unmodeled flag: --paginate' "$FIX/refusals.log"; then
  pass "G2.S2 the stub refuses an unmodeled flag"
else fail "G2.S2 the stub refuses an unmodeled flag" "rc=$rc refusals: $(squash "$FIX/refusals.log")"; fi

# --- Prerequisite ------------------------------------------------------------------------------
if [[ ! -f "$APP/apply-actions-event-policy.sh" ]]; then
  echo "  NOTE: $APPLY is absent — every Guard 2 row below is expected RED"
fi

# --- Matrix --------------------------------------------------------------------------------------
new_fix; reset_row_opts; seed_clean
ROW_CHECK=no_writes
expect_apply "G2.control --check against the canonical live set is clean" 0 "" --check

new_fix; reset_row_opts
live_policy 10 20687 allow-pull_request_target-cla
expect_apply "G2.1 live P2 absent is missing" 1 \
  "actions-event-policy: missing allow-pull_request_target-dev-ledger-reconcile:" --check

new_fix; reset_row_opts; seed_clean
printf '403' > "$FIX/list-fault"
expect_apply "G2.2a a 403 LIST is unverifiable (no body echoed)" 2 "actions-event-policy: unverifiable http=403" --check
new_fix; reset_row_opts; seed_clean
printf 'nonjson' > "$FIX/list-fault"
expect_apply "G2.2b a non-JSON LIST is unverifiable" 2 "actions-event-policy: unverifiable non-json" --check
new_fix; reset_row_opts; seed_clean
printf '3' > "$FIX/total_count"
expect_apply "G2.2c total_count 3 with 2 items is unverifiable" 2 "actions-event-policy: unverifiable count-mismatch" --check
new_fix; reset_row_opts; seed_clean
TOKEN_VAL=""; ROW_CHECK=no_calls
expect_apply "G2.2d an empty GH_TOKEN is unverifiable before any call" 2 "actions-event-policy: unverifiable token-empty" --check
new_fix; reset_row_opts; seed_clean
PATH_PREFIX="$FAULT_BIN:$BIN"
mid_run() { [[ -s "$FIX/calls.log" ]] || { echo "the jq fault never fired mid-run (no gh call happened)"; return 1; }; }
ROW_CHECK=mid_run
expect_apply "G2.2e jq failing mid-run is unverifiable, never exit 1" 2 "" --check

new_fix; reset_row_opts; seed_clean
"$REAL_JQ" -n '{id: 30001, name: "allow-everything", target: "actions", source_type: "Repository",
  source: "jikig-ai/soleur", enforcement: "active",
  conditions: {workflow_path: {include: ["**"], exclude: []}},
  rules: [{type: "restrict_action_events", parameters: {allowed_events: ["pull_request_target"]}}]}' \
  > "$FIX/state/30-30001.json"
expect_apply "G2.3 a SECOND, unmanaged policy listed after the compliant ones" 1 \
  "actions-event-policy: unmanaged allow-everything:" --check

new_fix; reset_row_opts; seed_clean
mut_live 10 20687 '.rules[0].parameters.allowed_events += ["pull_request"]'
expect_apply "G2.4 live P1 allowing pull_request too is a mismatch" 1 \
  "actions-event-policy: mismatch allow-pull_request_target-cla:" --check

new_fix; reset_row_opts; seed_clean
"$REAL_JQ" -n '{id: 40001, name: "org-wide-policy", target: "actions", source_type: "Organization",
  source: "jikig-ai", enforcement: "active"}' > "$FIX/state/05-40001.json"
: > "$FIX/detail-404-40001"
no_parent_detail() {
  if grep -qE '^GET repos/jikig-ai/soleur/actions/policies/40001$' "$FIX/calls.log"; then
    echo "a detail GET was issued for the org policy"; return 1; fi
}
ROW_CHECK=no_parent_detail
expect_apply "G2.5 an org policy is parent drift, classified from the LIST" 1 \
  "actions-event-policy: parent org-wide-policy:" --check

new_fix; reset_row_opts; seed_clean
mut_live 10 20687 '.conditions.repository_name = {include: ["soleur"]}'
expect_apply "G2.5b-i an extra conditions key is a mismatch" 1 "actions-event-policy: mismatch allow-pull_request_target-cla:" --check
new_fix; reset_row_opts; seed_clean
mut_live 10 20687 '.rules[0].parameters.allowed_actors = ["x"]'
expect_apply "G2.5b-ii an extra rule parameter is a mismatch" 1 "actions-event-policy: mismatch allow-pull_request_target-cla:" --check
new_fix; reset_row_opts; seed_clean
mut_live 10 20687 'del(.conditions.workflow_path.exclude)'
expect_apply "G2.5b-iii an absent exclude equals [] (must-PASS)" 0 "" --check
new_fix; reset_row_opts; seed_clean
mut_live 10 20687 '.rules[0].parameters.allowed_events += ["issue_comment"]'
expect_apply "G2.5b-iv a duplicated allowed_events entry is a mismatch (sorted, not de-duplicated)" 1 \
  "actions-event-policy: mismatch allow-pull_request_target-cla:" --check

new_fix; reset_row_opts; seed_clean
mut_live 10 20687 '.bypass_actors = [{"x": 1}]'
expect_apply "G2.5c an unknown live top-level key is a mismatch" 1 \
  "actions-event-policy: mismatch allow-pull_request_target-cla: live differs from the canonical in: bypass_actors" --check
new_fix; reset_row_opts; seed_clean
mut_live 10 20687 '.enforcement = "evaluate"'
expect_apply "G2.5d live enforcement evaluate is a mismatch" 1 \
  "mismatch allow-pull_request_target-cla: live differs from the canonical in: enforcement" --check
new_fix; reset_row_opts; seed_clean
mut_live 10 20687 '.target = "branch"'
expect_apply "G2.5e a live target other than actions is a mismatch" 1 \
  "mismatch allow-pull_request_target-cla: live differs from the canonical in: target" --check
new_fix; reset_row_opts; seed_clean
mut_live 10 20687 '.conditions.workflow_path.exclude = [".github/workflows/x.yml"]'
expect_apply "G2.5f a non-empty live exclude is a mismatch" 1 \
  "mismatch allow-pull_request_target-cla: live differs from the canonical in: conditions" --check
new_fix; reset_row_opts; seed_clean
mut_live 10 20687 '.conditions.workflow_path.include |= .[:1]'
expect_apply "G2.5g a live include missing one path is a mismatch" 1 \
  "mismatch allow-pull_request_target-cla: live differs from the canonical in: conditions" --check
new_fix; reset_row_opts; seed_clean
mut_live 10 20687 '.conditions.workflow_path.include += [".github/workflows/ci.yml"]'
expect_apply "G2.5h a live include with one extra path is a mismatch" 1 \
  "mismatch allow-pull_request_target-cla: live differs from the canonical in: conditions" --check

new_fix; reset_row_opts
both_missing() {
  local n
  for n in allow-pull_request_target-cla allow-pull_request_target-dev-ledger-reconcile; do
    grep -qF "actions-event-policy: missing $n:" "$FIX/out.txt" || { echo "no missing line for $n"; return 1; }
  done
  no_writes
}
ROW_CHECK=both_missing
expect_apply "G2.1b an empty live set (total_count 0) reports BOTH policies missing" 1 "" --check

new_fix; reset_row_opts; seed_clean
"$REAL_JQ" '.id = 99999' "$FIX/state/10-20687.json" > "$FIX/detail-body-20687"
expect_apply "G2.D1a a detail whose id is not the requested id is unverifiable" 2 \
  "actions-event-policy: unverifiable detail-mismatch" --check
new_fix; reset_row_opts; seed_clean
"$REAL_JQ" '.source_type = "Organization"' "$FIX/state/10-20687.json" > "$FIX/detail-body-20687"
expect_apply "G2.D1b a detail whose source_type is not Repository is unverifiable" 2 \
  "actions-event-policy: unverifiable detail-mismatch" --check

new_fix; reset_row_opts; seed_clean
live_policy 15 20999 allow-pull_request_target-cla
expect_apply "G2.6 two live policies with one canonical name" 1 \
  "actions-event-policy: duplicate-name allow-pull_request_target-cla:" --check

new_fix; reset_row_opts
live_policy 10 20687 allow-pull_request_target-cla
only_get() {
  local n; n="$(count_calls '^GET ')"
  [[ "$n" -ge 1 ]] || { echo "no GET was logged — the read-only property was not exercised"; return 1; }
  no_writes
}
ROW_CHECK=only_get
expect_apply "G2.7 --check on a drifted live set logs only GETs" 1 "would POST allow-pull_request_target-dev-ledger-reconcile" --check

new_fix; reset_row_opts; seed_clean
# shellcheck disable=SC2016 # a sed program matching the script's literal ${API_VERSION} text
mk_copy no-header 's/ -H "X-GitHub-Api-Version: ${API_VERSION}"//g'
SCRIPT_UNDER_TEST="$COPY"; EXPECT_REFUSAL=1
expect_apply "G2.8 a call without the API-version header is refused by the stub" "" "" --check

new_fix; reset_row_opts; seed_clean
mk_copy no-has-parents 's/has_parents=true&//'
SCRIPT_UNDER_TEST="$COPY"; EXPECT_REFUSAL=1
expect_apply "G2.11a a LIST without has_parents=true is refused" "" "" --check
new_fix; reset_row_opts; seed_clean
mk_copy no-per-page 's/&per_page=100//'
SCRIPT_UNDER_TEST="$COPY"; EXPECT_REFUSAL=1
expect_apply "G2.11b a LIST without per_page=100 is refused" "" "" --check
new_fix; reset_row_opts; seed_clean
mk_copy hidden-post 's/gh api -H/gh api --raw-field probe=1 -H/'
SCRIPT_UNDER_TEST="$COPY"; EXPECT_REFUSAL=1
hidden_post_logged() { [[ "$(count_calls '^POST ')" -ge 1 ]] || { echo "the hidden write was not logged as a POST"; return 1; }; }
expect_apply "G2.11c a field flag without -X GET is a hidden POST and is refused" "" "" --check
ASSERTED=$((ASSERTED + 1))
if reason="$(hidden_post_logged)"; then pass "G2.11c' the hidden write is logged as POST in calls.log"
else fail "G2.11c' the hidden write is logged as POST in calls.log" "$reason"; fi

new_fix; reset_row_opts; seed_clean
mut_live 10 20687 '.rules[0].parameters.allowed_events += ["pull_request"]'
one_put_full_body() {
  local puts posts others
  puts="$(count_calls '^PUT repos/jikig-ai/soleur/actions/policies/20687$')"
  posts="$(count_calls '^POST ')"
  others="$(count_calls '^(PATCH|DELETE) ')"
  [[ "$puts" == 1 && "$posts" == 0 && "$others" == 0 ]] || {
    echo "expected exactly one PUT on 20687 and no other write: $(squash "$FIX/calls.log")"; return 1; }
  [[ "$(count_calls '^PUT ')" == 1 ]] || { echo "a PUT on another id"; return 1; }
  "$REAL_JQ" -S '.policies[] | select(.name == "allow-pull_request_target-cla")' "$SYN_CANON" > "$FIX/want.json"
  "$REAL_JQ" -S . "$FIX/writes/1-PUT.json" > "$FIX/got.json" 2> /dev/null || { echo "no PUT body recorded"; return 1; }
  cmp -s "$FIX/want.json" "$FIX/got.json" || { echo "PUT body is not the full canonical P1: $(squash "$FIX/got.json")"; return 1; }
}
ROW_CHECK=one_put_full_body
expect_apply "G2.12a --apply on mismatch: exactly one PUT with the full canonical body, then clean" 0 \
  "applied: PUT 20687 allow-pull_request_target-cla" --apply

new_fix; reset_row_opts; seed_clean
live_policy 15 20999 allow-pull_request_target-cla
ROW_CHECK=no_writes
expect_apply "G2.12b --apply never writes a duplicate name" 1 \
  "actions-event-policy: duplicate-name allow-pull_request_target-cla:" --apply

new_fix; reset_row_opts; seed_clean
"$REAL_JQ" -n '{id: 30001, name: "allow-everything", target: "actions", source_type: "Repository",
  source: "jikig-ai/soleur", enforcement: "active",
  conditions: {workflow_path: {include: ["**"], exclude: []}},
  rules: [{type: "restrict_action_events", parameters: {allowed_events: ["pull_request_target"]}}]}' \
  > "$FIX/state/30-30001.json"
"$REAL_JQ" -n '{id: 40001, name: "org-wide-policy", target: "actions", source_type: "Organization",
  source: "jikig-ai", enforcement: "active"}' > "$FIX/state/05-40001.json"
ROW_CHECK=no_writes
expect_apply "G2.12c --apply never deletes unmanaged or parent policies" 1 \
  "actions-event-policy: unmanaged allow-everything:" --apply

new_fix; reset_row_opts
live_policy 10 20687 allow-pull_request_target-cla
mut_live 10 20687 '.rules[0].parameters.allowed_events += ["pull_request"]'
printf '500' > "$FIX/post-fault-allow-pull_request_target-dev-ledger-reconcile"
stop_on_failure() {
  [[ "$(count_calls '^POST ')" == 1 && "$(count_calls '^(PUT|PATCH|DELETE) ')" == 0 ]] || {
    echo "expected one failed POST and no later write: $(squash "$FIX/calls.log")"; return 1; }
}
ROW_CHECK=stop_on_failure
expect_apply "G2.12d --apply stops at a failed write: exit 2, no later write" 2 \
  "actions-event-policy: unverifiable http=500" --apply

# --- Guard 2 harness rows ------------------------------------------------------------------------
new_fix; reset_row_opts
live_policy 10 20709 allow-pull_request_target-dev-ledger-reconcile
live_policy 20 20687 allow-pull_request_target-cla
mut_live 20 20687 '.conditions.workflow_path.include |= reverse | .rules[0].parameters.allowed_events |= reverse | .conditions.workflow_path.exclude = null'
ROW_CHECK=no_writes
expect_apply "G2.H1 reverse order, reordered arrays, exclude null, server fields: clean" 0 "" --check

new_fix; reset_row_opts
live_policy 10 20687 allow-pull_request_target-cla
one_post_then_recheck() {
  [[ "$(count_calls '^POST repos/jikig-ai/soleur/actions/policies$')" == 1 && "$(count_calls '^(PUT|PATCH|DELETE) ')" == 0 ]] || {
    echo "expected exactly one POST: $(squash "$FIX/calls.log")"; return 1; }
  "$REAL_JQ" -S '.policies[] | select(.name == "allow-pull_request_target-dev-ledger-reconcile")' "$SYN_CANON" > "$FIX/want.json"
  "$REAL_JQ" -S . "$FIX/writes/1-POST.json" > "$FIX/got.json" 2> /dev/null || { echo "no POST body recorded"; return 1; }
  cmp -s "$FIX/want.json" "$FIX/got.json" || { echo "POST body is not the canonical P2: $(squash "$FIX/got.json")"; return 1; }
  [[ "$(awk '/^POST /{p=1; next} p && /has_parents=true/{print "y"; exit}' "$FIX/calls.log")" == y ]] || {
    echo "no re-check LIST after the POST"; return 1; }
}
ROW_CHECK=one_post_then_recheck
expect_apply "G2.H2 --apply on P2 missing: one POST with the canonical body, then a clean re-check" 0 "" --apply

new_fix; reset_row_opts; seed_clean
ROW_CHECK=no_writes
expect_apply "G2.H3a --apply against clean makes zero writes" 0 "" --apply
new_fix; reset_row_opts
live_policy 10 20687 allow-pull_request_target-cla
ROW_CHECK=no_writes
expect_apply "G2.H3b --check against missing prints the would-POST and makes zero writes" 1 \
  "would POST allow-pull_request_target-dev-ledger-reconcile" --check

new_fix; reset_row_opts; seed_clean
ROW_CHECK=no_calls
expect_apply "G2.H4a no argument exits 64 with zero gh calls" 64 "usage:"
new_fix; reset_row_opts; seed_clean
ROW_CHECK=no_calls
expect_apply "G2.H4b --check --apply exits 64 with zero gh calls" 64 "usage:" --check --apply
new_fix; reset_row_opts; seed_clean
ROW_CHECK=no_calls
expect_apply "G2.H4c an unknown flag exits 64 with zero gh calls" 64 "usage:" --bogus

new_fix; reset_row_opts; seed_clean
# shellcheck disable=SC2016 # the appended line is literal script text
mk_copy unset-var '/actions\/policies?has_parents=true&per_page=100"/a\
  : "${INJECTED_UNSET_VARIABLE}"'
SCRIPT_UNDER_TEST="$COPY"
expect_apply "G2.H6 an unset-variable abort after the LIST is unverifiable (exit 2), never 1" 2 \
  "actions-event-policy: unverifiable internal" --check

new_fix; reset_row_opts; seed_clean
TOKEN_MODE="file"; ROW_CHECK=no_writes
expect_apply "G2.X1 the token can be passed through GH_TOKEN_FILE" 0 "" --check
new_fix; reset_row_opts; seed_clean
TOKEN_MODE="file"; TOKEN_VAL=""; ROW_CHECK=no_calls
expect_apply "G2.X2 an empty GH_TOKEN_FILE is token-empty before any call" 2 \
  "actions-event-policy: unverifiable token-empty" --check

# ------------------------------------------------------------------------------------------------
# Row-count floor + accounting. Reported with printf >&2 + exit DIRECTLY, never through fail(): a
# floor enforced through the verdict helper cannot witness a neutered verdict helper.
# ------------------------------------------------------------------------------------------------
EXPECTED_ROWS=98
if [[ "$ASSERTED" -lt "$EXPECTED_ROWS" ]]; then
  printf '\n[FATAL] row-count floor: only %d row(s) ran, declared %d.\n' "$ASSERTED" "$EXPECTED_ROWS" >&2
  echo "=== Results: $PASS passed, $FAIL failed ($ASSERTED rows) ==="
  exit 1
fi
if ! accounting_ok "$PASS" "$FAIL" "$ASSERTED" "$EXPECTED_ROWS"; then
  printf '\n[FATAL] accounting: PASS=%d FAIL=%d ASSERTED=%d declared=%d (each declared row must record exactly one verdict, and >= 1 must pass).\n' \
    "$PASS" "$FAIL" "$ASSERTED" "$EXPECTED_ROWS" >&2
  echo "=== Results: $PASS passed, $FAIL failed ($ASSERTED rows) ==="
  exit 1
fi

echo "=== Results: $PASS passed, $FAIL failed ($ASSERTED rows) ==="
[[ "$FAIL" -eq 0 ]]
