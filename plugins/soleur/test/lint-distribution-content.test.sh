#!/usr/bin/env bash

# Tests for scripts/lint-distribution-content.sh
# Run: bash plugins/soleur/test/lint-distribution-content.test.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Owning trap installed BEFORE the helper is sourced: test-helpers.sh composes its
# incident-sandbox cleanup over an existing EXIT trap, whereas a trap installed
# afterwards replaces it and leaks the sandbox on every direct run (#8659). The
# `:-` guard keeps it a no-op if the suite exits before allocating the scratch dir
# (e.g. the git-location tripwire's exit 97 inside the source line itself).
trap '[[ -z "${TMPDIR_BASE:-}" ]] || rm -rf "$TMPDIR_BASE"' EXIT
source "$SCRIPT_DIR/test-helpers.sh"

REPO_ROOT="$SCRIPT_DIR/../../.."
LINT_SCRIPT="$REPO_ROOT/scripts/lint-distribution-content.sh"

echo "=== lint-distribution-content Tests ==="
echo ""

# --- Helpers ---
TMPDIR_BASE=$(mktemp -d)

write_fixture() {
  local name="$1"
  local body="$2"
  local path="$TMPDIR_BASE/$name.md"
  {
    echo "---"
    echo "title: \"$name\""
    echo "status: draft"
    echo "---"
    echo ""
    echo "$body"
  } > "$path"
  echo "$path"
}

# --- Tests ---

# Test 1: Clean file passes (exit 0)
clean=$(write_fixture "clean" "## Discord

Blog: https://soleur.ai/blog/x/?utm_source=discord")
set +e
bash "$LINT_SCRIPT" "$clean" >/dev/null 2>&1
exit_code=$?
set -e
assert_eq "0" "$exit_code" "clean file exits 0"

# Test 2: File with {{ in body fails (exit 1)
dirty_braces=$(write_fixture "dirty-braces" "## Discord

Blog: <{{ site.url }}blog/x/>")
set +e
stderr=$(bash "$LINT_SCRIPT" "$dirty_braces" 2>&1 >/dev/null)
exit_code=$?
set -e
assert_eq "1" "$exit_code" "file with {{ exits 1"
assert_contains "$stderr" "{{" "stderr reports offending marker"
assert_contains "$stderr" "$dirty_braces" "stderr includes file path"

# Test 3: File with {% tag %} in body fails
dirty_tag=$(write_fixture "dirty-tag" "## Discord

{% if foo %}bar{% endif %}")
set +e
bash "$LINT_SCRIPT" "$dirty_tag" >/dev/null 2>&1
exit_code=$?
set -e
assert_eq "1" "$exit_code" "file with {% tag exits 1"

# Test 4: File where Liquid-like braces appear only in frontmatter passes
frontmatter_only="$TMPDIR_BASE/frontmatter-braces.md"
{
  echo "---"
  echo "title: \"Frontmatter Braces\""
  echo "note: \"{{ ignored }}\""
  echo "---"
  echo ""
  echo "## Discord"
  echo ""
  echo "Clean body, no markers."
} > "$frontmatter_only"
set +e
bash "$LINT_SCRIPT" "$frontmatter_only" >/dev/null 2>&1
exit_code=$?
set -e
assert_eq "0" "$exit_code" "braces in frontmatter only exits 0 (body-scope)"

# Test 5: Multiple files — exit 1 if any is dirty, reports all offenders
set +e
stderr=$(bash "$LINT_SCRIPT" "$clean" "$dirty_braces" 2>&1 >/dev/null)
exit_code=$?
set -e
assert_eq "1" "$exit_code" "multi-file invocation with one dirty exits 1"
assert_contains "$stderr" "dirty-braces" "stderr references dirty file"

# Test 6: All clean files exit 0
set +e
bash "$LINT_SCRIPT" "$clean" "$frontmatter_only" >/dev/null 2>&1
exit_code=$?
set -e
assert_eq "0" "$exit_code" "multi-file invocation all-clean exits 0"

# Test 7: No arguments — exit 0 (nothing staged)
set +e
bash "$LINT_SCRIPT" >/dev/null 2>&1
exit_code=$?
set -e
assert_eq "0" "$exit_code" "no args exits 0 (nothing to lint)"

# Test 8: Missing file — error with non-zero exit
set +e
bash "$LINT_SCRIPT" "$TMPDIR_BASE/does-not-exist.md" >/dev/null 2>&1
exit_code=$?
set -e
[[ "$exit_code" != "0" ]] && { echo "  PASS: missing file exits non-zero"; PASS=$((PASS + 1)); } \
  || { echo "  FAIL: missing file should exit non-zero"; FAIL=$((FAIL + 1)); }

# Test 9: Empty file (no frontmatter, no body) passes
empty="$TMPDIR_BASE/empty.md"
: > "$empty"
set +e
bash "$LINT_SCRIPT" "$empty" >/dev/null 2>&1
exit_code=$?
set -e
assert_eq "0" "$exit_code" "empty file exits 0"

# Test 10: File with no frontmatter fences passes when body has no markers
no_fm="$TMPDIR_BASE/no-frontmatter.md"
{
  echo "# Heading only"
  echo ""
  echo "Prose with no braces."
} > "$no_fm"
set +e
bash "$LINT_SCRIPT" "$no_fm" >/dev/null 2>&1
exit_code=$?
set -e
assert_eq "0" "$exit_code" "file without frontmatter exits 0 when body is clean"

# Test 11: File-relative line numbers are reported (not body-relative)
line_test=$(write_fixture "line-test" "## Discord

Blog: <{{ site.url }}blog/x/>")
# The marker is on file line 8 (after 4-line frontmatter + blank + heading + blank),
# not body line 3. Assert the emitted line number is file-relative.
set +e
stderr=$(bash "$LINT_SCRIPT" "$line_test" 2>&1 >/dev/null)
set -e
assert_contains "$stderr" ":8:" "file-relative line number is reported (line 8)"

# Test 12: Multiple markers on separate lines — all reported
multi=$(write_fixture "multi" "## Discord

First: {{ a }}
Second: {{ b }}")
set +e
stderr=$(bash "$LINT_SCRIPT" "$multi" 2>&1 >/dev/null)
set -e
assert_contains "$stderr" "{{ a }}" "first marker reported"
assert_contains "$stderr" "{{ b }}" "second marker reported"

# Test 13: Control bytes in offending line are stripped from stderr
ctrl="$TMPDIR_BASE/ctrl.md"
{
  echo "---"
  echo "title: \"Control\""
  echo "---"
  echo ""
  echo "## Discord"
  echo ""
  # Write a literal ESC (0x1b) byte + OSC-like sequence alongside the marker
  printf 'Blog: \x1b]0;hijack\x07{{ x }}\n'
} > "$ctrl"
set +e
stderr=$(bash "$LINT_SCRIPT" "$ctrl" 2>&1 >/dev/null)
set -e
# The ESC byte (0x1b) must not appear in stderr after sanitization.
if ! printf '%s' "$stderr" | grep -c >/dev/null $'\x1b'; then
  echo "  PASS: control bytes stripped from stderr"
  PASS=$((PASS + 1))
else
  echo "  FAIL: stderr still contains ESC byte"
  FAIL=$((FAIL + 1))
fi

# Tests 14+: Bluesky section length (#11450). Bluesky allows 300 characters and
# the publisher refuses more. LC_ALL=C is the publisher's locale: `wc -m` counts
# bytes there, so the 300-character case carries a three-byte character.
x_run() { printf 'x%.0s' $(seq 1 "$1"); }
lint_case() {
  local want="$1" label="$2" file="$3"
  set +e
  stderr=$(LC_ALL=C bash "$LINT_SCRIPT" "$file" 2>&1 >/dev/null)
  exit_code=$?
  set -e
  assert_eq "$want" "$exit_code" "$label"
}
two_lines="$(x_run 238)
$(x_run 59)"

lint_case 0 "300 characters over two lines, with a dash, passes" "$(write_fixture "bsky-300" "## Bluesky

${two_lines}—x

---

## Discord

$(x_run 400)")"

long=$(write_fixture "bsky-301" "## Bluesky

${two_lines}—xx")
lint_case 1 "301 characters in a draft exits 1" "$long"
assert_contains "$stderr" "301 characters" "stderr names the length"
assert_contains "$stderr" "$long" "stderr names the file"

sed -i 's/^status: draft$/status: "scheduled"/' "$long"
lint_case 1 "a scheduled file, status quoted, exits 1" "$long"
sed -i '/^status:/d' "$long"
lint_case 1 "a file with no status (a variant being written) exits 1" "$long"
sed -i 's/^title:/status: published\n&/' "$long"
lint_case 0 "a published file is history and passes" "$long"
sed -i 's/^status: published$/status: stale/' "$long"
lint_case 0 "a stale file is history and passes" "$long"
sed -i 's/^status: stale$/status: parked/' "$long"
lint_case 1 "a parked file can still be scheduled, so it exits 1" "$long"

# Without the publisher the length is unknown: exit 2, never a pass or a content error.
cp "$LINT_SCRIPT" "$TMPDIR_BASE/lint-alone.sh"
LINT_SCRIPT="$TMPDIR_BASE/lint-alone.sh"
lint_case 2 "an unmeasurable length exits 2" "$clean"
assert_contains "$stderr" "could not measure" "stderr says the length was not measured"
# A publisher whose section reader or count fails is just as unknown.
for broken in extract_section char_count; do
  printf 'BLUESKY_MAX_CHARS=300\nextract_section() { echo x; }\nchar_count() { echo 1; }\n%s() { return 1; }\n' "$broken" > "$TMPDIR_BASE/content-publisher.sh"
  lint_case 2 "a failing $broken exits 2" "$clean"
done
printf 'BLUESKY_MAX_CHARS=300\nextract_section() { echo x; }\nchar_count() { echo 1; }\n' > "$TMPDIR_BASE/content-publisher.sh"
lint_case 0 "control: the same stand-in with nothing failing passes" "$clean"

print_results
