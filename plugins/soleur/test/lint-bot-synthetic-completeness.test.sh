#!/usr/bin/env bash

# Tests for scripts/lint-bot-synthetic-completeness.sh
# Run: bash plugins/soleur/test/lint-bot-synthetic-completeness.test.sh
#
# Covers both regression (scheduled-*.yml) AND the widened content-based
# enumeration introduced for #3548 (R15 follow-up D5): the lint must now
# detect any bot PR-creator workflow regardless of filename prefix, while
# continuing to exempt composite-action consumers and the
# pr-quality-guards CI workflow.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./test-helpers.sh
# Owning trap installed BEFORE the helper is sourced: test-helpers.sh composes its
# incident-sandbox cleanup over an existing EXIT trap, whereas a trap installed
# afterwards replaces it and leaks the sandbox on every direct run (#8659). The
# `:-` guard keeps it a no-op if the suite exits before allocating the scratch dir
# (e.g. the git-location tripwire's exit 97 inside the source line itself).
trap '[[ -z "${TMPDIR_BASE:-}" ]] || rm -rf "$TMPDIR_BASE"' EXIT
source "$SCRIPT_DIR/test-helpers.sh"

# Resolve lint script relative to repo root (3 levels up from plugins/soleur/test/)
REPO_ROOT="$SCRIPT_DIR/../../.."
LINT_SCRIPT="$REPO_ROOT/scripts/lint-bot-synthetic-completeness.sh"

echo "=== lint-bot-synthetic-completeness Tests ==="
echo ""

# --- Helpers ---
TMPDIR_BASE=$(mktemp -d)

setup_wf_dir() {
  local dir="$TMPDIR_BASE/$1/.github/workflows"
  mkdir -p "$dir"
  echo "$dir"
}

setup_config_file() {
  # Minimal required-checks fixture. Multi-word check name exercises the
  # quoted-context path in the lint regex.
  local path="$1"
  cat > "$path" << 'CONF'
test
dependency-review
cla-check
skill-security-scan PR gate
CONF
}

# A canonical inline synthetic-posting fragment that satisfies all 4 required
# checks in the fixture config. Mirrors scheduled-content-publisher.yml's
# multi-line `gh api .../check-runs` shape.
SYNTHETIC_POSTS=$(cat << 'YAML'
      - name: Post synthetic check-runs
        run: |
          set -euo pipefail
          gh api "repos/${{ github.repository }}/check-runs" \
            -f name=test \
            -f head_sha="$SHA" \
            -f status=completed \
            -f conclusion=success
          gh api "repos/${{ github.repository }}/check-runs" \
            -f name=dependency-review \
            -f head_sha="$SHA" \
            -f status=completed \
            -f conclusion=success
          gh api "repos/${{ github.repository }}/check-runs" \
            -f name=cla-check \
            -f head_sha="$SHA" \
            -f status=completed \
            -f conclusion=success
          gh api "repos/${{ github.repository }}/check-runs" \
            -f name="skill-security-scan PR gate" \
            -f head_sha="$SHA" \
            -f status=completed \
            -f conclusion=success
YAML
)

# --- Tests ---

# Test (a): scheduled-*.yml with full synthetics passes (regression).
echo "Test (a): scheduled-foo.yml with full synthetics passes"
WF=$(setup_wf_dir "a")
CONF="$TMPDIR_BASE/a/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-foo.yml" << YAML
name: Foo
on: schedule
jobs:
  run:
    steps:
      - name: Create PR
        run: |
          gh pr create --title "test" --base main
$SYNTHETIC_POSTS
YAML
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || true
rc=0; WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" >/dev/null 2>&1 || rc=$?
assert_eq "0" "$rc" "(a) exits 0 for scheduled-* with full synthetics"
assert_contains_sanitized "$output" "ok:" "(a) reports passing file"
echo ""

# Test (b): scheduled-*.yml missing a required check fails (regression).
echo "Test (b): scheduled-foo.yml missing a required check fails"
WF=$(setup_wf_dir "b")
CONF="$TMPDIR_BASE/b/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-foo.yml" << 'YAML'
name: Foo
on: schedule
jobs:
  run:
    steps:
      - name: Create PR
        run: |
          gh pr create --title "test"
          gh api "repos/${{ github.repository }}/check-runs" \
            -f name=test -f head_sha="$SHA"
YAML
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || true
rc=0; WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" >/dev/null 2>&1 || rc=$?
assert_eq "1" "$rc" "(b) exits 1 when required check missing"
assert_contains_sanitized "$output" "FAIL:" "(b) reports the failing file"
assert_contains_sanitized "$output" "dependency-review" "(b) names a missing synthetic"
echo ""

# Test (c): non-scheduled-prefixed file with full synthetics passes (NEW).
echo "Test (c): monthly-foo.yml with full synthetics passes (widened scope)"
WF=$(setup_wf_dir "c")
CONF="$TMPDIR_BASE/c/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/monthly-foo.yml" << YAML
name: MonthlyFoo
on: schedule
jobs:
  run:
    steps:
      - name: Create PR
        run: |
          gh pr create --title "test"
$SYNTHETIC_POSTS
YAML
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || true
rc=0; WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" >/dev/null 2>&1 || rc=$?
assert_eq "0" "$rc" "(c) exits 0 for non-scheduled-prefixed file with full synthetics"
assert_contains_sanitized "$output" "monthly-foo.yml" "(c) lint sees the non-scheduled file"
assert_contains_sanitized "$output" "ok:" "(c) reports it as passing"
echo ""

# Test (d): non-scheduled-prefixed file missing a required check fails (NEW).
echo "Test (d): release-foo.yml missing a required check fails (widened scope)"
WF=$(setup_wf_dir "d")
CONF="$TMPDIR_BASE/d/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/release-foo.yml" << 'YAML'
name: ReleaseFoo
on: schedule
jobs:
  run:
    steps:
      - name: Create PR
        run: |
          gh pr create --title "test"
          gh api "repos/${{ github.repository }}/check-runs" \
            -f name=test -f head_sha="$SHA"
YAML
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || true
rc=0; WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" >/dev/null 2>&1 || rc=$?
assert_eq "1" "$rc" "(d) exits 1 when widened scope catches a missing-check file"
assert_contains_sanitized "$output" "release-foo.yml" "(d) names the failing non-scheduled file"
echo ""

# Test (e): pr-quality-guards.yml is excluded even with full pattern (NEW).
echo "Test (e): pr-quality-guards.yml is excluded by name"
WF=$(setup_wf_dir "e")
CONF="$TMPDIR_BASE/e/required-checks.txt"
setup_config_file "$CONF"
# Looks like a bot workflow (has gh pr create AND check-runs) but must be skipped.
cat > "$WF/pr-quality-guards.yml" << 'YAML'
name: skill-security-scan PR trailer
on: pull_request_target
jobs:
  run:
    steps:
      - run: |
          gh pr create --title "test"
          gh api "repos/${{ github.repository }}/check-runs" \
            -f name=test
YAML
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || true
rc=0; WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" >/dev/null 2>&1 || rc=$?
assert_eq "0" "$rc" "(e) exits 0 (trailer is excluded, not linted)"
# Must NOT appear in output as either ok/FAIL/skip line.
if [[ "$output" == *"pr-quality-guards.yml"* ]]; then
  echo "  FAIL: (e) pr-quality-guards.yml leaked into output"
  echo "    output: $(_th_sanitize_diag "$output")"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: (e) trailer file is silently excluded"
  PASS=$((PASS + 1))
fi
echo ""

# Test (f): composite-action consumer (header-comment bare "check-runs") is excluded (NEW).
# Locks in the predicate refinement: we use `gh api .../check-runs` inside a
# run: block, not a bare substring grep that would false-positive on header
# comments mentioning "check-runs".
echo "Test (f): composite-action-only consumer is excluded (bare-substring guard)"
WF=$(setup_wf_dir "f")
CONF="$TMPDIR_BASE/f/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-composite-consumer.yml" << 'YAML'
# Composite consumer: synthetic check-runs are posted by the shared action,
# not by this workflow. The header mentions "check-runs" for operator
# context only — the bare token must NOT trigger the lint.
name: CompositeConsumer
on: schedule
jobs:
  run:
    steps:
      - name: Create PR via composite
        uses: ./.github/actions/bot-pr-with-synthetic-checks
        with:
          title: "test"
      - run: |
          gh pr create --title "fallback"
YAML
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || true
rc=0; WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" >/dev/null 2>&1 || rc=$?
assert_eq "0" "$rc" "(f) exits 0 — composite-consumer is excluded"
# The widened lint must not enumerate a workflow whose only check-runs
# reference is in a header comment.
if [[ "$output" == *"FAIL:"*"scheduled-composite-consumer.yml"* ]]; then
  echo "  FAIL: (f) composite-consumer fixture was incorrectly flagged"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: (f) composite-consumer (bare 'check-runs' in comments) is exempt"
  PASS=$((PASS + 1))
fi
echo ""

# Test (g): prompt:-only gh pr create is skipped via App-token escape hatch.
echo "Test (g): prompt:-only gh pr create is skipped (App token escape hatch)"
WF=$(setup_wf_dir "g")
CONF="$TMPDIR_BASE/g/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-prompt-only.yml" << 'YAML'
name: PromptOnly
on: schedule
jobs:
  audit:
    steps:
      - uses: anthropics/claude-code-action@v1
        with:
          prompt: |
            Run gh pr create to file a PR.
YAML
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || true
rc=0; WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" >/dev/null 2>&1 || rc=$?
assert_eq "0" "$rc" "(g) exits 0 for prompt:-only PR creator"
assert_contains_sanitized "$output" "skip:" "(g) reports the file as skipped"
echo ""

# Test (h): pr-auto-close-scanner.yml shape — gh pr create only in file-scope
# comments — must be skipped under widened glob. Locks in has_shell_pr_create
# correctness for non-scheduled-prefixed files.
echo "Test (h): comment-only gh pr create (pr-auto-close-scanner.yml shape) is skipped"
WF=$(setup_wf_dir "h")
CONF="$TMPDIR_BASE/h/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/pr-auto-close-scanner.yml" << 'YAML'
# Scanner workflow: this file scans PR bodies for auto-close keywords
# accidentally landed by gh pr create / gh pr edit. The `gh pr create`
# tokens above appear only in this YAML-level header comment — no shell
# block in this file ever runs gh pr create.
name: pr-auto-close-scanner
on: pull_request
jobs:
  scan:
    runs-on: ubuntu-latest
    steps:
      - name: Scan
        run: |
          echo "scanning PR body for auto-close keywords"
YAML
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || true
rc=0; WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" >/dev/null 2>&1 || rc=$?
assert_eq "0" "$rc" "(h) exits 0 — comment-only gh pr create is skipped"
# Must not be enumerated as ok/FAIL (skip-via-has-shell-pr-create-false is fine,
# but the file does have `gh pr create` in a comment which DOES trigger the
# top-level `grep -q`. With has_shell_pr_create returning false it should
# either be skipped or fall through silently — never flagged FAIL.
if [[ "$output" == *"FAIL:"*"pr-auto-close-scanner.yml"* ]]; then
  echo "  FAIL: (h) pr-auto-close-scanner.yml was incorrectly flagged"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: (h) comment-only gh pr create not flagged"
  PASS=$((PASS + 1))
fi
echo ""

# Test (i): trailer-lookalike must NOT be excluded (basename-exact-match guard).
# Locks in the security hardening: substring exclusion would silently exempt
# typo- or attacker-introduced look-alikes; exact basename comparison rejects them.
echo "Test (i): evil-pr-quality-guards.yml is NOT excluded"
WF=$(setup_wf_dir "i")
CONF="$TMPDIR_BASE/i/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/evil-pr-quality-guards.yml" << 'YAML'
name: Evil Spoof
on: schedule
jobs:
  spoof:
    steps:
      - name: Spoof
        run: |
          gh pr create --title "spoof"
          gh api "repos/${{ github.repository }}/check-runs" \
            -f name=test
YAML
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || true
rc=0; WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" >/dev/null 2>&1 || rc=$?
assert_eq "1" "$rc" "(i) exits 1 — spoofed lookalike is linted and fails for missing synthetics"
assert_contains_sanitized "$output" "evil-pr-quality-guards.yml" "(i) lookalike named in output"
echo ""

# Test (j): whitespace-flexible `gh pr create` detection. A workflow that uses
# extra spaces or tabs between tokens must still be enumerated. Locks in the
# regex hardening against trivial visual-equivalence bypasses.
echo "Test (j): 'gh  pr  create' (extra whitespace) is detected"
WF=$(setup_wf_dir "j")
CONF="$TMPDIR_BASE/j/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-extra-space.yml" << 'YAML'
name: ExtraSpace
on: schedule
jobs:
  run:
    steps:
      - run: |
          gh  pr  create --title "extra space"
YAML
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || true
rc=0; WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" >/dev/null 2>&1 || rc=$?
# No synthetics and no composite → the positive-detection contract fails
# closed rc=1, and the FAIL diagnostic is the proof the whitespace-flexible
# spelling was DETECTED: a detection miss would noise-skip green instead.
assert_eq "1" "$rc" "(j) whitespace-flexible spelling detected — fails closed without composite or inline posting"
assert_contains_sanitized "$output" "posts no synthetic check-runs inline" "(j) failure is the positive-detection path, proving the tokens reconstructed"
echo ""

# Test (k): positive-skip assertion for prompt:-only files. The prior Test (g)
# already covers this path with `assert_contains "skip:"`; this test additionally
# asserts the file name itself appears in the skip line (not just the keyword).
echo "Test (k): skip line names the prompt:-only file explicitly"
WF=$(setup_wf_dir "k")
CONF="$TMPDIR_BASE/k/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-prompt-named.yml" << 'YAML'
name: PromptNamed
on: schedule
jobs:
  audit:
    steps:
      - uses: anthropics/claude-code-action@v1
        with:
          prompt: |
            Run gh pr create to file a PR.
YAML
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || true
assert_contains_sanitized "$output" "skip: " "(k) skip: prefix present"
assert_contains_sanitized "$output" "scheduled-prompt-named.yml" "(k) file name in skip line"
echo ""

# Test (l): every YAML block-scalar style (|-, |+, >, >-, >+) is recognized as
# a shell run: block. Locks in the regex hardening: silently skipping `|-` blocks
# (the canonical idiom in many style guides) would invisibly bypass the lint.
echo "Test (l): YAML block-scalar variants are recognized as shell run: blocks"
for variant in "|" "|-" "|+" ">" ">-" ">+"; do
  WF=$(setup_wf_dir "l-${variant//[!a-z+-]/}")
  CONF="$TMPDIR_BASE/l-${variant//[!a-z+-]/}/required-checks.txt"
  setup_config_file "$CONF"
  cat > "$WF/scheduled-scalar.yml" << YAML
name: Scalar
on: schedule
jobs:
  audit:
    steps:
      - name: Create PR
        run: ${variant}
          gh pr create --title "test"
          gh api "repos/foo/check-runs" -f name=test
YAML
  output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || true
  if [[ "$output" == *"scheduled-scalar.yml"* ]] && [[ "$output" != *"skip:"*"scheduled-scalar.yml"* ]]; then
    echo "  PASS: (l) variant '${variant}' enters run-block state"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (l) variant '${variant}' missed — output: $(_th_sanitize_diag "$output")"
    FAIL=$((FAIL + 1))
  fi
done
echo ""

# Test (m): a check NAME containing '#' round-trips through the parser intact.
# Regression for #6049: the old inline `line="${line%%#*}"` comment strip
# truncated `waiver discipline (issue:#NNN trailer)` -> `waiver discipline
# (issue:`, which (a) breaks the required-checks↔canonical parity test and
# (b) makes the bot post a wrong check-run name, leaving the real live-required
# context UNsatisfied. The fix is a leading-`#`-only comment rule.
echo "Test (m): '#'-bearing check name is not truncated (leading-# comment rule)"
WF=$(setup_wf_dir "m")
CONF="$TMPDIR_BASE/m/required-checks.txt"
cat > "$CONF" << 'CONF'
# A full-line comment (must still be ignored).
test
waiver discipline (issue:#NNN trailer)
   # An indented full-line comment (must still be ignored).
CONF
cat > "$WF/scheduled-hash-name.yml" << 'YAML'
name: HashName
on: schedule
jobs:
  run:
    steps:
      - name: Create PR
        run: |
          gh pr create --title "test"
          gh api "repos/${{ github.repository }}/check-runs" \
            -f name=test \
            -f head_sha="$SHA"
          gh api "repos/${{ github.repository }}/check-runs" \
            -f name="waiver discipline (issue:#NNN trailer)" \
            -f head_sha="$SHA"
YAML
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || true
assert_contains_sanitized "$output" "waiver discipline (issue:#NNN trailer)" "(m) '#'-bearing name round-trips intact (no truncation)"
# Negative guard: the truncated fragment must NOT appear as a standalone parsed
# check (it only appears here as a substring of the full name, which is fine).
if [[ "$output" == *"missing synthetic check-runs for: waiver discipline (issue:"* ]]; then
  echo "  FAIL: (m) parser truncated the '#'-bearing name"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: (m) no truncated-name FAIL line"
  PASS=$((PASS + 1))
fi
echo ""

# Test (n): Unicode edge whitespace remains exact name data even when the caller
# uses a UTF-8 locale. The required-checks parser grammar is byte-oriented
# because the wallclock measurement/parity grammar is byte-oriented; trimming
# U+2000 here would derive a different synthetic check identity.
echo "Test (n): parser locale pin preserves Unicode whitespace as name data"
WF=$(setup_wf_dir "n")
CONF="$TMPDIR_BASE/n/required-checks.txt"
python3 - "$CONF" "$WF/scheduled-unicode-edge.yml" <<'PY'
import sys
conf, wf = sys.argv[1:3]
name = chr(0x2000) + "edge" + chr(0x2000)
open(conf, "w", encoding="utf-8").write("test\n" + name + "\n")
lines = [
    "name: UnicodeEdge",
    "on: schedule",
    "jobs:",
    "  run:",
    "    steps:",
    "      - name: Create PR",
    "        run: |",
    "          gh pr create --title \"test\"",
    "          gh api \"repos/${{ github.repository }}/check-runs\" \\",
    "            -f name=test \\",
    "            -f head_sha=\"$SHA\"",
    "          gh api \"repos/${{ github.repository }}/check-runs\" \\",
    "            -f name=\"" + name + "\" \\",
    "            -f head_sha=\"$SHA\"",
]
open(wf, "w", encoding="utf-8").write("\n".join(lines) + "\n")
PY
rc=0
output=$(LC_ALL=C.UTF-8 WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
printf '%s' "$output" > "$TMPDIR_BASE/n/output"
if [[ "$rc" -eq 0 ]]; then
  echo "  PASS: (n) Unicode-edge synthetic coverage is green under C.UTF-8"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (n) lint rc=$rc — output: $(_th_sanitize_diag "$output")"
  FAIL=$((FAIL + 1))
fi
if python3 - "$TMPDIR_BASE/n/output" <<'PY'
import sys
name = (chr(0x2000) + "edge" + chr(0x2000)).encode()
data = open(sys.argv[1], "rb").read()
sys.exit(0 if name in data else 1)
PY
then
  echo "  PASS: (n) U+2000 bytes survive the parser intact under C.UTF-8"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (n) U+2000 bytes were trimmed or replaced — output: $(_th_sanitize_diag "$output")"
  FAIL=$((FAIL + 1))
fi
echo ""

# Test (o): committer-controlled check names are sanitized at the lint's log
# boundary even when the workflow validly posts them. Modern `::` and legacy
# `##[` runner-command introducers must never re-enter CI output raw.
echo "Test (o): hostile workflow-command-shaped check names are sanitized in lint output"
WF=$(setup_wf_dir "o")
CONF="$TMPDIR_BASE/o/required-checks.txt"
python3 - "$CONF" "$WF/scheduled-hostile.yml" <<'PY'
import sys
conf, wf = sys.argv[1:3]
names = ["::error::forged", "ordinary ##[stop-commands]pause suffix"]
open(conf, "w", encoding="utf-8").write("".join(name + "\n" for name in names))
lines = [
    "name: HostileNames",
    "on: schedule",
    "jobs:",
    "  run:",
    "    steps:",
    "      - name: Create PR",
    "        run: |",
    "          gh pr create --title \"test\"",
]
for name in names:
    lines += [
        "          gh api \"repos/${{ github.repository }}/check-runs\" \\",
        "            -f name=\"" + name + "\" \\",
        "            -f head_sha=\"$SHA\"",
    ]
open(wf, "w", encoding="utf-8").write("\n".join(lines) + "\n")
PY
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
printf '%s' "$output" > "$TMPDIR_BASE/o/output"
assert_eq "0" "$rc" "(o) valid hostile-shaped synthetic coverage remains green"
if python3 - "$TMPDIR_BASE/o/output" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
sys.exit(1 if b"::" in data or b"##[" in data else 0)
PY
then
  echo "  PASS: (o) workflow-command introducers are absent from lint output"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (o) raw workflow-command introducer survived lint output"
  FAIL=$((FAIL + 1))
fi
assert_contains_sanitized "$output" ": :error: :forged" "(o) neutralized modern command text remains readable"
assert_contains_sanitized "$output" "ordinary # #[stop-commands]pause suffix" "(o) neutralized legacy command text remains readable"
echo ""

# Test (p): invalid UTF-8 anywhere in the byte input is rejected before the
# shell parser can normalize it into a second measurement-key spelling.
echo "Test (p): invalid UTF-8 required-checks input fails closed"
WF=$(setup_wf_dir "p")
CONF="$TMPDIR_BASE/p/required-checks.txt"
python3 - "$CONF" <<'PY'
import sys
open(sys.argv[1], "wb").write(b"# comment bytes count too\xff\nvalid\n")
PY
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(p) invalid UTF-8 exits 1"
assert_contains_sanitized "$output" "not valid UTF-8" "(p) invalid UTF-8 is diagnosed without echoing raw bytes"
echo ""

# Test (q): duplicate logical names are one schema violation even when the
# duplicate arrives through the quote-as-syntax spelling.
echo "Test (q): duplicate logical required-check names fail closed"
WF=$(setup_wf_dir "q")
CONF="$TMPDIR_BASE/q/required-checks.txt"
printf 'foo\n"foo"\n' > "$CONF"
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(q) duplicate logical names exit 1"
assert_contains_sanitized "$output" "duplicate required check name" "(q) duplicate logical names are diagnosed"
echo ""

# Test (r): an unterminated final row is rejected explicitly rather than being
# silently dropped by line-oriented consumers with different fallback rules.
echo "Test (r): unterminated final required-checks row fails closed"
WF=$(setup_wf_dir "r")
CONF="$TMPDIR_BASE/r/required-checks.txt"
printf 'foo' > "$CONF"
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(r) unterminated final row exits 1"
assert_contains_sanitized "$output" "unterminated final line" "(r) unterminated final row is diagnosed"
echo ""

# Test (s): quote-as-syntax in required-checks.txt matches the workflow's
# quoted multi-word synthetic spelling as one logical check identity.
echo "Test (s): quoted required-check row round-trips as its logical unquoted name"
WF=$(setup_wf_dir "s")
CONF="$TMPDIR_BASE/s/required-checks.txt"
printf '"quoted multi word"\n' > "$CONF"
cat > "$WF/scheduled-quoted.yml" << 'YAML'
name: Quoted
on: schedule
jobs:
  run:
    steps:
      - name: Create PR
        run: |
          gh pr create --title "test"
          gh api "repos/${{ github.repository }}/check-runs" \
            -f name="quoted multi word" \
            -f head_sha="$SHA"
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "0" "$rc" "(s) quote-as-syntax synthetic coverage is green"
assert_contains_sanitized "$output" "quoted multi word" "(s) logical unquoted name remains visible"
echo ""

# Test (t): NUL bytes cannot be normalized away by bash `read` into a second
# measurement-key spelling. Mirrors the watch population/bounds byte contract.
echo "Test (t): NUL-bearing required-checks input fails closed"
WF=$(setup_wf_dir "t")
CONF="$TMPDIR_BASE/t/required-checks.txt"
python3 - "$CONF" <<'PY'
import sys
open(sys.argv[1], "wb").write(b"alpha\nextra\x00name\n")
PY
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(t) NUL-bearing input exits 1"
assert_contains_sanitized "$output" "NUL byte" "(t) NUL rejection is diagnosed without echoing raw bytes"
echo ""

# Test (u): ASCII padding and blank rows are syntax, not measurement-key data.
# This pins the shared normalization grammar in the lint copy: empty rows,
# whitespace-only rows, and edge whitespace all collapse before matching.
echo "Test (u): padded rows and whitespace-only blanks normalize to the logical name"
WF=$(setup_wf_dir "u")
CONF="$TMPDIR_BASE/u/required-checks.txt"
printf '\n \t \n  padded multi word  \n' > "$CONF"
cat > "$WF/scheduled-padded.yml" << 'YAML'
name: Padded
on: schedule
jobs:
  run:
    steps:
      - name: Create PR
        run: |
          gh pr create --title "test"
          gh api "repos/${{ github.repository }}/check-runs" \
            -f name="padded multi word" \
            -f head_sha="$SHA"
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "0" "$rc" "(u) padded/blank normalization coverage is green"
assert_contains_sanitized "$output" "Required synthetic checks: padded multi word" "(u) padding is stripped exactly once"
echo ""

# Test (v): an inline YAML run scalar is executable shell on the same line. The
# scanner must evaluate it rather than treating `run:` as a bare block header
# and skipping the file as comment/App-only.
echo "Test (v): inline run scalar with incomplete synthetic posts fails"
WF=$(setup_wf_dir "v")
CONF="$TMPDIR_BASE/v/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-inline-scalar.yml" << 'YAML'
name: InlineScalar
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run: gh pr create --title test && gh api repos/foo/check-runs -f name=test
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(v) inline scalar with incomplete posts exits 1"
assert_contains_sanitized "$output" "FAIL:" "(v) inline scalar is not misclassified as a skip"
echo ""

# Test (w): the failure arm is itself a hostile-output boundary. A deadlock
# shaped by missing coverage must not re-emit workflow-command introducers in
# the FAIL line.
echo "Test (w): hostile missing-check names are sanitized in the FAIL arm"
WF=$(setup_wf_dir "w")
CONF="$TMPDIR_BASE/w/required-checks.txt"
python3 - "$CONF" "$WF/scheduled-hostile-missing.yml" <<'PY'
import sys
conf, wf = sys.argv[1:3]
names = ["test", "::error::injected", "ordinary ##[stop-commands]pause suffix"]
open(conf, "w", encoding="utf-8").write("".join(name + "\n" for name in names))
open(wf, "w", encoding="utf-8").write("\n".join([
    "name: HostileMissing",
    "on: schedule",
    "jobs:",
    "  audit:",
    "    steps:",
    "      - name: Create PR",
    "        run: |",
    "          gh pr create --title test",
    "          gh api repos/foo/check-runs -f name=test",
]) + "\n")
PY
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
printf '%s' "$output" > "$TMPDIR_BASE/w/output"
assert_eq "1" "$rc" "(w) hostile missing coverage exits 1"
if python3 - "$TMPDIR_BASE/w/output" <<'PY'
import sys
lines = [line for line in open(sys.argv[1], "rb").read().splitlines() if line.startswith(b"FAIL:")]
sys.exit(0 if lines and all(b"::" not in line and b"##[" not in line for line in lines) else 1)
PY
then
  echo "  PASS: (w) workflow-command introducers are absent from the FAIL arm"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (w) raw workflow-command introducer survived the FAIL arm"
  FAIL=$((FAIL + 1))
fi
assert_contains_sanitized "$output" ": :error: :injected" "(w) neutralized missing-check text remains readable"
echo ""

# Test (x): duplicate diagnostics are a hostile-output boundary too. Quote-as-
# syntax makes the duplicate deterministic while the name itself is hostile.
echo "Test (x): hostile duplicate names are sanitized in duplicate diagnostics"
WF=$(setup_wf_dir "x")
CONF="$TMPDIR_BASE/x/required-checks.txt"
printf '%s\n"%s"\n' '::error::duplicate' '::error::duplicate' > "$CONF"
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
printf '%s' "$output" > "$TMPDIR_BASE/x/output"
assert_eq "1" "$rc" "(x) hostile duplicate logical names exit 1"
if python3 - "$TMPDIR_BASE/x/output" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
sys.exit(1 if b"::" in data else 0)
PY
then
  echo "  PASS: (x) duplicate diagnostic emits no raw command introducer"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (x) raw workflow-command introducer survived duplicate diagnostics"
  FAIL=$((FAIL + 1))
fi
assert_contains_sanitized "$output" ": :error: :duplicate" "(x) neutralized duplicate text remains readable"
echo ""

# Test (y): an unmatched leading quote is measurement-key data, not syntax.
# Only a paired leading/trailing quote is stripped. This pins the current
# grammar explicitly so a future `strip one leading quote` mutation reds.
echo "Test (y): unmatched leading quote remains part of the logical check name"
WF=$(setup_wf_dir "y")
CONF="$TMPDIR_BASE/y/required-checks.txt"
printf '"unmatched multi word\n' > "$CONF"
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
if python3 - "$output" <<'PY'
import sys
sys.exit(0 if sys.argv[1].splitlines()[0] == 'Required synthetic checks: "unmatched multi word' else 1)
PY
then
  echo "  PASS: (y) unmatched leading quote is preserved exactly"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (y) unmatched quote handling drifted — output: $(_th_sanitize_diag "$output")"
  FAIL=$((FAIL + 1))
fi
assert_eq "0" "$rc" "(y) unmatched-quote-only input is still a valid population"
echo ""

# Test (z): a literal CR byte inside a YAML literal block scalar is a line
# break to every conforming YAML parser (YAML 1.2.2 section 5.4), and scalar
# content line breaks normalize to one LF — so the byte cannot statically
# reach the shell text as CR content. The post-CR fragment here is space-
# padded past the block indent, keeping the file VALID YAML: the scalar then
# carries `evil<LF>  realcheck` where the config requires `evil<CR>realcheck`.
# Exact-key coverage is impossible in principle through this channel, so the
# lint must fail CLOSED red — and specifically through the coverage-comparison
# path (missing synthetic check-runs), not the parse-error path: a mutant
# whose detection is neutered noise-skips green, so both assertions bite. The
# positive control for CR-key exactness is (z2), which carries the byte
# through the YAML double-quoted \\r escape.
echo "Test (z): literal-CR block-scalar coverage evidence is impossible and fails closed"
WF=$(setup_wf_dir "z")
CONF="$TMPDIR_BASE/z/required-checks.txt"
python3 - "$CONF" "$WF/scheduled-cr.yml" <<'PY'
import sys
conf, wf = sys.argv[1:3]
name = b"evil\rrealcheck"
open(conf, "wb").write(name + b"\n")
lines = [
    b"name: EmbeddedCR",
    b"on: schedule",
    b"jobs:",
    b"  audit:",
    b"    steps:",
    b"      - name: Create PR",
    b"        run: |",
    b"          gh pr create --title test",
    b"          gh api repos/foo/check-runs \\",
    b"            -f name=\"evil\r            realcheck\" \\",
    b"            -f head_sha=\"$SHA\"",
]
open(wf, "wb").write(b"\n".join(lines) + b"\n")
PY
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(z) literal-CR coverage evidence exits red, not green"
assert_contains_sanitized "$output" "missing synthetic check-runs" "(z) failure is the coverage-comparison path, not a parse error or silent skip"

# Test (z2): the CR byte CAN reach shell text through the YAML double-quoted
# \\r escape — the scalar then genuinely carries the byte, and exact-key
# coverage is statically verifiable end to end.
echo "Test (z2): YAML-escaped CR key identity is exact across required config and workflow evidence"
WF=$(setup_wf_dir "z2")
CONF="$TMPDIR_BASE/z2/required-checks.txt"
python3 - "$CONF" "$WF/scheduled-cr-escape.yml" <<'PY'
import sys
conf, wf = sys.argv[1:3]
bs = chr(92)
name = b"evil\rrealcheck"
open(conf, "wb").write(name + b"\n")
wf_text = (
    "name: EmbeddedCREscape\non: schedule\njobs:\n  audit:\n    steps:\n"
    "      - name: Create PR\n"
    "        run: \"gh pr create --title test && gh api repos/foo/check-runs -f name="
    + bs + "\"evil" + bs + "rrealcheck" + bs + "\" -f head_sha=" + bs + "\"$SHA" + bs + "\"\"\n"
)
open(wf, "w", encoding="utf-8").write(wf_text)
PY
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "0" "$rc" "(z2) YAML-escaped embedded-CR exact-key synthetic coverage is green"
assert_contains_sanitized "$output" "ok: $WF/scheduled-cr-escape.yml (all 1 synthetics present)" "(z2) green is scrutiny — the file was scanned and passed completeness, not noise-skipped"
assert_contains_sanitized "$output" "evil realcheck" "(z2) embedded-CR key remains visible once sanitization flattens CR for output"
echo ""

# Test (za): a multiline PLAIN scalar folds its continuation lines into the
# same shell command. Splitting `gh pr` / `create` across the boundary must not
# reclassify the workflow as comment/App-only — the YAML runner hands the shell
# one folded scalar.
echo "Test (za): multiline plain scalar splitting gh pr / create is still shell PR creation"
WF=$(setup_wf_dir "za")
CONF="$TMPDIR_BASE/za/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-folded-plain.yml" << 'YAML'
name: FoldedPlain
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run: gh pr
          create --title test && gh api repos/foo/check-runs -f name=test
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(za) folded plain scalar with incomplete posts exits 1"
assert_contains_sanitized "$output" "FAIL:" "(za) folded plain scalar is not misclassified as a skip"
echo ""

# Test (zb): a `>` FOLDED BLOCK scalar joins physical lines with spaces, so the
# same split inside a block header style is one shell command too.
echo "Test (zb): folded > block scalar splitting gh pr / create is still shell PR creation"
WF=$(setup_wf_dir "zb")
CONF="$TMPDIR_BASE/zb/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-folded-block.yml" << 'YAML'
name: FoldedBlock
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run: >
          gh pr
          create --title test && gh api repos/foo/check-runs -f name=test
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zb) folded block scalar with incomplete posts exits 1"
assert_contains_sanitized "$output" "FAIL:" "(zb) folded block scalar is not misclassified as a skip"
echo ""

# Test (zc): a double-quoted scalar may continue onto more-indented lines; the
# runner strips the quotes and hands the shell the joined text.
echo "Test (zc): multiline double-quoted scalar splitting gh pr / create is still shell PR creation"
WF=$(setup_wf_dir "zc")
CONF="$TMPDIR_BASE/zc/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-folded-quoted.yml" << 'YAML'
name: FoldedQuoted
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run: "gh pr
          create --title test && gh api repos/foo/check-runs -f name=test"
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zc) folded quoted scalar with incomplete posts exits 1"
assert_contains_sanitized "$output" "FAIL:" "(zc) folded quoted scalar is not misclassified as a skip"
echo ""

# Test (zd): even inside a LITERAL block the shell itself joins a trailing-
# backslash continuation, so `gh pr \` + `create` is one invocation.
echo "Test (zd): shell line-continuation splitting gh pr / create is still shell PR creation"
WF=$(setup_wf_dir "zd")
CONF="$TMPDIR_BASE/zd/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-line-cont.yml" << 'YAML'
name: LineContinuation
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run: |
          gh pr \
          create --title test && gh api repos/foo/check-runs -f name=test
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zd) backslash-continuation split with incomplete posts exits 1"
assert_contains_sanitized "$output" "missing synthetic" "(zd) backslash-continuation split is not misclassified as a skip"
echo ""

# Test (ze): negative control — token reconstruction must not false-positive
# on non-adjacent tokens. `gh pr` inside one quoted string and an unrelated
# `create-x` function name never form the invocation, so the file stays a
# skip.
echo "Test (ze): non-adjacent gh pr / create tokens do not false-positive the join"
WF=$(setup_wf_dir "ze")
CONF="$TMPDIR_BASE/ze/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-nonadjacent.yml" << 'YAML'
name: NonAdjacent
on: schedule
# gh pr create in this YAML comment is what makes the noise-classification
# grep print the skip line, so the skip classification itself is exercised.
jobs:
  audit:
    steps:
      - name: Inspect only
        run: |
          echo "gh pr"
          echo done
          create-x() { :; }
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "0" "$rc" "(ze) non-adjacent token file exits 0"
assert_contains_sanitized "$output" "skip:" "(ze) non-adjacent tokens are still classified as a skip"
echo ""

# Test (zf): YAML anchor/alias reuse — the same run scalar reached through an
# alias is resolved by the YAML parser, so detection must fire on the aliased
# step exactly as on the anchored one.
echo "Test (zf): anchor/alias run scalar is still shell PR creation"
WF=$(setup_wf_dir "zf")
CONF="$TMPDIR_BASE/zf/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-alias.yml" << 'YAML'
name: AliasReuse
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run: &script gh pr create --title test && gh api repos/foo/check-runs -f name=test
      - name: Rerun
        run: *script
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zf) aliased run scalar with incomplete posts exits 1"
assert_contains_sanitized "$output" "missing synthetic" "(zf) aliased run scalar is not misclassified as a skip"
echo ""

# Test (zg): CRLF file bytes — YAML normalizes CRLF line breaks before scalar
# construction, so a workflow saved with Windows line endings must scan
# identically to its LF twin.
echo "Test (zg): CRLF workflow bytes are still shell PR creation"
WF=$(setup_wf_dir "zg")
CONF="$TMPDIR_BASE/zg/required-checks.txt"
setup_config_file "$CONF"
python3 - "$WF/scheduled-crlf.yml" <<'PY'
import sys
body = (
    "name: CrlfBytes\non: schedule\njobs:\n  audit:\n    steps:\n"
    "      - name: Create and partially post\n"
    "        run: gh pr create --title test && gh api repos/foo/check-runs -f name=test\n"
)
open(sys.argv[1], "w", newline="").write(body.replace("\n", "\r\n"))
PY
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zg) CRLF workflow with incomplete posts exits 1"
assert_contains_sanitized "$output" "missing synthetic" "(zg) CRLF workflow is not misclassified as a skip"
echo ""

# Test (zh): a double-quoted mapping key is the same key to every conforming
# YAML parser — the spelling variant must not escape extraction.
echo "Test (zh): quoted run key is still shell PR creation"
WF=$(setup_wf_dir "zh")
CONF="$TMPDIR_BASE/zh/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-quoted-key.yml" << 'YAML'
name: QuotedKey
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        "run": gh pr create --title test && gh api repos/foo/check-runs -f name=test
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zh) quoted-key run scalar with incomplete posts exits 1"
assert_contains_sanitized "$output" "missing synthetic" "(zh) quoted-key run scalar is not misclassified as a skip"
echo ""

# Test (zi): an explicit indentation indicator is valid block-scalar syntax;
# the folding and content boundaries shift but the scalar is the same shell
# text.
echo "Test (zi): indentation-indicator block scalar is still shell PR creation"
WF=$(setup_wf_dir "zi")
CONF="$TMPDIR_BASE/zi/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-indent2.yml" << 'YAML'
name: IndentIndicator
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run: >2
          gh pr
          create --title test && gh api repos/foo/check-runs -f name=test
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zi) indentation-indicator scalar with incomplete posts exits 1"
assert_contains_sanitized "$output" "missing synthetic" "(zi) indentation-indicator scalar is not misclassified as a skip"
echo ""

# Test (zj): shell quote concatenation — quoting the middle of a word still
# yields ONE word to the shell, spelling the subcommand. The tokenizer must
# reconstruct the concatenation exactly as bash does; splitting at quote
# boundaries would miss the token.
echo "Test (zj): quote-concatenated subcommand is still shell PR creation"
WF=$(setup_wf_dir "zj")
CONF="$TMPDIR_BASE/zj/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-quote-concat.yml" << 'YAML'
name: QuoteConcat
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run: gh pr cre'a'te --title test && gh api repos/foo/check-runs -f name=test
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zj) quote-concatenated subcommand with incomplete posts exits 1"
assert_contains_sanitized "$output" "missing synthetic" "(zj) quote-concatenated subcommand is not misclassified as a skip"
echo ""

# Test (zk): a spaced mapping key `run :` is valid YAML — the separation
# spaces before the colon do not change the key.
echo "Test (zk): space-before-colon run key is still shell PR creation"
WF=$(setup_wf_dir "zk")
CONF="$TMPDIR_BASE/zk/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-spaced-key.yml" << 'YAML'
name: SpacedKey
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run : gh pr create --title test && gh api repos/foo/check-runs -f name=test
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zk) spaced-key run scalar with incomplete posts exits 1"
assert_contains_sanitized "$output" "missing synthetic" "(zk) spaced-key run scalar is not misclassified as a skip"
echo ""

# Test (zl): redirections interspersed inside a simple command are legal
# shell and never reach argv — `gh 2>/dev/null pr create` really invokes
# `gh pr create`. The lexer must strip fd digits, operators, and target
# words or the contiguous-token detection false-skips.
echo "Test (zl): redirection-interspersed subcommand is still shell PR creation"
WF=$(setup_wf_dir "zl")
CONF="$TMPDIR_BASE/zl/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-redir.yml" << 'YAML'
name: RedirInterspersed
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run: |
          gh 2>/dev/null pr create --title test
          gh api repos/foo/check-runs -f name=test
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zl) redirection-interspersed subcommand with incomplete posts exits 1"
assert_contains_sanitized "$output" "missing synthetic" "(zl) redirection-interspersed subcommand is not misclassified as a skip"
echo ""

# Test (zm): bash ANSI-C quoting — $'\x65' expands to `e`, so the word is
# the subcommand. The lexer must implement the escape expansion or the
# token stream diverges from real bash argv.
echo "Test (zm): ANSI-C-quoted subcommand is still shell PR creation"
WF=$(setup_wf_dir "zm")
CONF="$TMPDIR_BASE/zm/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-ansic.yml" << 'YAML'
name: AnsiCQuoting
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run: |
          gh pr cr$'\x65'ate --title test
          gh api repos/foo/check-runs -f name=test
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zm) ANSI-C-quoted subcommand with incomplete posts exits 1"
assert_contains_sanitized "$output" "missing synthetic" "(zm) ANSI-C-quoted subcommand is not misclassified as a skip"
echo ""

# Test (zn): a trailing backslash inside a COMMENT does not continue the
# comment — bash ends comments at the physical newline. Preprocessing
# continuations out of the text before lexing glued the next line into the
# comment and false-skipped the invocation; the in-machine continuation
# handling must not repeat that.
echo "Test (zn): comment trailing-backslash does not swallow the next command line"
WF=$(setup_wf_dir "zn")
CONF="$TMPDIR_BASE/zn/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-comment-cont.yml" << 'YAML'
name: CommentContinuation
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run: |
          # harmless \
          gh pr create --title test
          gh api repos/foo/check-runs -f name=test
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zn) comment-adjacent invocation with incomplete posts exits 1"
assert_contains_sanitized "$output" "missing synthetic" "(zn) comment trailing-backslash does not hide the invocation"
echo ""

# Test (zo): heredoc bodies are data, not shell — tokens inside them never
# execute, so they must not forge coverage evidence. The config here
# requires ONLY the forged name: a mutant counting heredoc evidence greens
# this fixture, the correct lexer fails it red.
echo "Test (zo): heredoc-body evidence forgery does not count as coverage"
WF=$(setup_wf_dir "zo")
CONF="$TMPDIR_BASE/zo/required-checks.txt"
printf 'forgedname\n' > "$CONF"
cat > "$WF/scheduled-heredoc-forge.yml" << 'YAML'
name: HeredocForge
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run: |
          gh pr create --title test
          gh api repos/foo/check-runs -f name=test -f head_sha=x
          cat <<EOF
          -f name=forgedname
          EOF
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zo) heredoc-forged evidence exits red, not green"
assert_contains_sanitized "$output" "missing synthetic" "(zo) heredoc-forged evidence is rejected on the coverage path"
echo ""

# Test (zp): comment text is not argv — a commented field line must not
# forge coverage either (the round-3 review demonstrated green-by-comment).
echo "Test (zp): comment evidence forgery does not count as coverage"
WF=$(setup_wf_dir "zp")
CONF="$TMPDIR_BASE/zp/required-checks.txt"
printf 'forgedname\n' > "$CONF"
cat > "$WF/scheduled-comment-forge.yml" << 'YAML'
name: CommentForge
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run: |
          gh pr create --title test
          gh api repos/foo/check-runs -f name=test -f head_sha=x
          # -f name=forgedname
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zp) comment-forged evidence exits red, not green"
assert_contains_sanitized "$output" "missing synthetic" "(zp) comment-forged evidence is rejected on the coverage path"
echo ""

# Test (zq): positive composite detection — a workflow that creates PRs in
# shell but delegates posting to the composite action through a step-level
# `uses:` is legitimately exempt and greens.
echo "Test (zq): composite-consumer exemption is a positive uses-detection green"
WF=$(setup_wf_dir "zq")
CONF="$TMPDIR_BASE/zq/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-composite.yml" << 'YAML'
name: UsesComposite
on: schedule
jobs:
  audit:
    steps:
      - name: Create PR
        run: gh pr create --title test
      - uses: ./.github/actions/bot-pr-with-synthetic-checks
        with:
          pr-token: x
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "0" "$rc" "(zq) positive composite consumer exits green"
if grep -q "FAIL" <<< "$output"; then
  echo "  FAIL: (zq) positive composite consumer is not failed"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: (zq) positive composite consumer is not failed"
  PASS=$((PASS + 1))
fi
echo ""

# Test (zs): GitHub executes .yaml workflows exactly like .yml — the scan
# glob must cover both extensions.
echo "Test (zs): .yaml-extension workflow is scanned, not invisible"
WF=$(setup_wf_dir "zs")
CONF="$TMPDIR_BASE/zs/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-ext.yaml" << 'YAML'
name: YamlExtension
on: schedule
jobs:
  audit:
    steps:
      - name: Create and partially post
        run: |
          gh pr create --title test
          gh api repos/foo/check-runs -f name=test
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zs) .yaml workflow with incomplete posts exits 1"
assert_contains_sanitized "$output" "missing synthetic" "(zs) .yaml workflow is not invisible to the scan"
echo ""

# Test (zt): a non-string run scalar (`run: yes`) types as a bool under
# PyYAML 1.1 but is a string under the runner's YAML 1.2 core schema — the
# step EXECUTES. The scanner cannot classify it honestly and must fail
# closed through the parse/classification path.
echo "Test (zt): non-string run scalar fails closed loud"
WF=$(setup_wf_dir "zt")
CONF="$TMPDIR_BASE/zt/required-checks.txt"
setup_config_file "$CONF"
cat > "$WF/scheduled-nonstring.yml" << 'YAML'
name: NonStringRun
on: schedule
jobs:
  audit:
    steps:
      - name: suspicious
        run: yes
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zt) non-string run scalar exits red"
assert_contains_sanitized "$output" "could not be parsed" "(zt) non-string run scalar fails on the classification path"
echo ""

# Test (zu): alias amplification — a small file whose anchored scalar is
# repeated through aliases expands far beyond the total-scalar budget. The
# scan must fail closed rather than burn CI memory/time.
echo "Test (zu): alias-amplification beyond the scalar budget fails closed"
WF=$(setup_wf_dir "zu")
CONF="$TMPDIR_BASE/zu/required-checks.txt"
setup_config_file "$CONF"
python3 - "$WF/scheduled-amplify.yml" <<'PY'
import sys
chunk = "x" * 4000
body = (
    "name: Amplify\non: schedule\njobs:\n  a:\n    steps:\n"
    "      - run: &a0 |\n          " + chunk + "\n"
    + ("      - run: *a0\n" * 600)
)
open(sys.argv[1], "w").write(body)
PY
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zu) alias-amplified workflow exits red"
assert_contains_sanitized "$output" "could not be parsed" "(zu) alias amplification fails on the classification path"
echo ""

# Test (zv): quoted-pair evidence — `-f "name=test"` passes the joined
# value as one argv word to gh, so it is genuine coverage. Token-level
# evidence collection must recognize what raw-text greps could not.
echo "Test (zv): quoted-pair field evidence counts as coverage"
WF=$(setup_wf_dir "zv")
CONF="$TMPDIR_BASE/zv/required-checks.txt"
printf 'test\n' > "$CONF"
cat > "$WF/scheduled-quoted-pair.yml" << 'YAML'
name: QuotedPair
on: schedule
jobs:
  audit:
    steps:
      - name: Create and post
        run: |
          gh pr create --title test
          gh api repos/foo/check-runs -f "name=test" -f head_sha=x
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "0" "$rc" "(zv) quoted-pair coverage exits green"
assert_contains_sanitized "$output" "ok: $WF/scheduled-quoted-pair.yml" "(zv) quoted-pair coverage is recognized through scrutiny"
echo ""

# Test (zw): echoing the posting tokens is not posting — a segment merely
# CONTAINING `gh api check-runs` as arguments to another command never
# reaches gh, so neither detection nor evidence may anchor on token
# presence alone. The correct outcome is the fail-closed no-posting red.
echo "Test (zw): echo-forged posting tokens do not count as a posting"
WF=$(setup_wf_dir "zw")
CONF="$TMPDIR_BASE/zw/required-checks.txt"
printf 'test\n' > "$CONF"
cat > "$WF/scheduled-echo-forge.yml" << 'YAML'
name: EchoForge
on: schedule
jobs:
  audit:
    steps:
      - name: Create and forge
        run: |
          gh pr create --title test
          echo gh api repos/foo/check-runs -f name=test
YAML
rc=0
output=$(WORKFLOW_DIR="$WF" CONFIG_FILE="$CONF" bash "$LINT_SCRIPT" 2>&1) || rc=$?
assert_eq "1" "$rc" "(zw) echo-forged posting exits red, not green"
assert_contains_sanitized "$output" "posts no synthetic check-runs inline" "(zw) echo-forged tokens are not a posting"
echo ""

print_results 109
