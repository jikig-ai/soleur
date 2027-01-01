#!/usr/bin/env bash
# Fixture suite for scripts/followthroughs/linkedin-escape-little-text-15094.sh (#15094).
#
# The probe detects the mention-markup mangling defect in
# plugins/soleur/skills/community/scripts/linkedin-community.sh: D1 (escape_little_text()
# still unconditionally escapes [ ] ( )) AND D2 (cmd_post_content() still routes commentary
# through it). Defect present iff D1 AND D2 (plan Phase 1.1: "absent when either no longer
# holds"); exit 5 then, 0 when either is absent, 3 when the target or a function is
# missing/unrecognizable — never 1, never a vacuous 0.
#
# INTERPRETATION RECORDED FOR REVIEW (plan internal tension): plan matrix row 2 / suite row
# (d) read literally ("escaper fixed but call site re-added -> 5") would make the probe
# unclosable on the realistic fix (repair the escaper, keep the call site, which still
# escapes | { } < > * ~ legitimately). Phase 1.1's operative sentence, the Guard 1 property
# ("exits 0 only when cmd_post_content() no longer routes commentary through an escaper THAT
# MANGLES"), issue #15094's own defect statement (the conjunction) and the CTO ruling's
# parenthetical ("#15095 needs both signatures clear" — attributed to #15095 only) all read
# as the conjunction. The row "call site re-added after a compliant first" below pins the
# regression direction (compliant -> re-added -> 5); the rows "escaper fixed, call kept" and
# "call removed, escaper kept" pin both absent directions -> 0.
#
# Fixtures are independent synthesized copies (cq-test-fixtures-synthesized-only), never
# derived from the live file at suite runtime (Guard 1 anchor).
set -uo pipefail

REPO_ROOT="${LTLT15094_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
NAME=linkedin-escape-little-text-15094.sh
PROBE="$REPO_ROOT/scripts/followthroughs/$NAME"
FIRST_LINE='FOLLOWTHROUGH-PROBE linkedin-escape-little-text-15094 verdict='

passes=0
fails=0
pass() { passes=$((passes + 1)); echo "[ok]   $1"; }
fail() { fails=$((fails + 1)); echo "[FAIL] $1"; }
abort() { printf 'harness: %s\n' "$1" >&2; exit 2; }

pass "instrument self-test (pass path)"
fail "instrument self-test (fail path, EXPECTED and discounted below)"
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf 'harness: instrument self-test did not move both counters (passes=%s fails=%s)\n' "$passes" "$fails" >&2
  exit 2
fi
passes=0
fails=0
echo "--- instrument verified; counters reset ---"

[[ -f "$PROBE" ]] || abort "the probe is missing at $PROBE"

# Canonical fixture-dir guard, copied byte-for-byte (fixture-scan.py recognises this helper
# only in this exact shape; an inline case is NOT recognised).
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

SCRATCH="$(mktemp -d -t ltlt-15094.XXXXXXXX)" || abort "mktemp -d failed"
assert_fixture_dir "$SCRATCH"
readonly SCRATCH
trap 'rm -rf -- "$SCRATCH"' EXIT
FX="$SCRATCH/fx"
mkdir -p "$FX" "$SCRATCH/home"
assert_fixture_dir "$FX"
TARGET="$FX/linkedin-community.sh"
OUT="$SCRATCH/out.txt"
ERR="$SCRATCH/err.txt"

# --- fixture worlds (independent copies; each guards its writing window) -------------------

head_world() { # current-HEAD shape: D1 and D2 both present
  assert_fixture_dir "$FX"
  cat > "$TARGET" <<'FXEOF'
#!/usr/bin/env bash
# fixture: current-HEAD shape of the target script (synthesized copy)

escape_little_text() {
  local t="$1"
  t="${t//|/\\|}"
  t="${t//\\[/\\\\[}"
  t="${t//\\]/\\\\]}"
  t="${t//(/\\\\(}"
  t="${t//)/\\\\)}"
  printf '%s' "$t"
}

cmd_post_content() {
  local text="$1"
  local escaped_text
  escaped_text=$(escape_little_text "$text")
  local result
  result=$(post_request "/rest/posts" "$json_body")
  echo "$result"
  echo "Post created successfully." >&2
}
FXEOF
}

fixed_escaper_world() { # D1 absent (four escapes gone), D2 present — the realistic fix shape
  assert_fixture_dir "$FX"
  cat > "$TARGET" <<'FXEOF'
#!/usr/bin/env bash
# fixture: escaper repaired, call site kept (still escapes | legitimately)

escape_little_text() {
  local t="$1"
  t="${t//|/\\|}"
  printf '%s' "$t"
}

cmd_post_content() {
  local text="$1"
  local escaped_text
  escaped_text=$(escape_little_text "$text")
  local result
  result=$(post_request "/rest/posts" "$json_body")
  echo "$result"
  echo "Post created successfully." >&2
}
FXEOF
}

no_call_world() { # D1 present, D2 absent — call site removed, escaper left as dead code
  assert_fixture_dir "$FX"
  cat > "$TARGET" <<'FXEOF'
#!/usr/bin/env bash
# fixture: call site removed, mangling escaper left behind

escape_little_text() {
  local t="$1"
  t="${t//\\[/\\\\[}"
  t="${t//(/\\\\(}"
  printf '%s' "$t"
}

cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "$json_body")
  echo "$result"
  echo "Post created successfully." >&2
}
FXEOF
}

single_char_world() { # only the ( escape present — any one of the four mangles the markup
  assert_fixture_dir "$FX"
  cat > "$TARGET" <<'FXEOF'
#!/usr/bin/env bash
# fixture: single-char regression — only ( is escaped

escape_little_text() {
  local t="$1"
  t="${t//|/\\|}"
  t="${t//(/\\\\(}"
  printf '%s' "$t"
}

cmd_post_content() {
  local text="$1"
  local escaped_text
  escaped_text=$(escape_little_text "$text")
  local result
  result=$(post_request "/rest/posts" "$json_body")
  echo "$result"
  echo "Post created successfully." >&2
}
FXEOF
}

renamed_world() { # both functions renamed beyond signature recognition
  assert_fixture_dir "$FX"
  cat > "$TARGET" <<'FXEOF'
#!/usr/bin/env bash
# fixture: renamed beyond recognition

sanitize_text() {
  local t="$1"
  t="${t//\\[/\\\\[}"
  printf '%s' "$t"
}

cmd_post() {
  local text="$1"
  local escaped_text
  escaped_text=$(sanitize_text "$text")
  local result
  result=$(post_request "/rest/posts" "$json_body")
  echo "Post created successfully." >&2
}
FXEOF
}

escaper_deleted_world() { # escape_little_text deleted entirely (matrix row 3)
  assert_fixture_dir "$FX"
  cat > "$TARGET" <<'FXEOF'
#!/usr/bin/env bash
# fixture: escaper deleted, call site still naming it

cmd_post_content() {
  local text="$1"
  local escaped_text
  escaped_text=$(escape_little_text "$text")
  local result
  result=$(post_request "/rest/posts" "$json_body")
  echo "Post created successfully." >&2
}
FXEOF
}

post_deleted_world() { # cmd_post_content deleted entirely (matrix row 3)
  assert_fixture_dir "$FX"
  cat > "$TARGET" <<'FXEOF'
#!/usr/bin/env bash
# fixture: cmd_post_content deleted

escape_little_text() {
  local t="$1"
  t="${t//\\[/\\\\[}"
  printf '%s' "$t"
}
FXEOF
}

# --- runner and expectation ----------------------------------------------------------------

run_probe() { # -> rc on stdout; probe stdout in $OUT, stderr in $ERR
  env -i PATH="$PATH" HOME="$SCRATCH/home" LINKEDIN_COMMUNITY_SCRIPT="$TARGET" \
    bash "$PROBE" > "$OUT" 2> "$ERR"
  echo $?
}

expect() { # <name> <want-rc> <want-verdict-word> <want-stdout-lines> [want-substring]
  local name="$1" wantrc="$2" wantword="$3" wantlines="$4" wantsub="${5:-}"
  local got first lines
  got="$(run_probe)"
  first="$(head -n 1 "$OUT")"
  lines="$(wc -l < "$OUT")"
  if [[ "$got" == "$wantrc" && "$first" == "${FIRST_LINE}${wantword}" && "$lines" == "$wantlines" ]] \
     && { [[ -z "$wantsub" ]] || grep -qF -- "$wantsub" "$OUT"; }; then
    pass "$name (rc $got)"
  else
    fail "$name — expected rc $wantrc / first '${FIRST_LINE}${wantword}' / $wantlines lines, got rc $got / first '$first' / $lines lines"
    sed 's/^/        | /' "$OUT" >&2
    sed 's/^/        ! /' "$ERR" >&2
  fi
}

# expect() must fail on a wrong status, on a wrong verdict word, and on a wrong line count.
ctl() { # <label> <before: command> <expect args...>
  local out label="$1" before="$2"
  shift 2
  head_world; eval "$before"
  out="$(expect "$@" 2>/dev/null)"
  if [[ "$out" == "[FAIL]"* ]]; then pass "expect() control: $label"; else fail "expect() control: $label — saw: $out"; fi
}
ctl 'a wrong status fails' ':' x 999 ACTION_REQUIRED 5
ctl 'a wrong verdict word fails' ':' x 5 PASS 5
ctl 'a wrong line count fails' ':' x 5 ACTION_REQUIRED 99

# --- rows ----------------------------------------------------------------------------------

head_world
expect 'current-HEAD shape (D1 and D2 present) -> 5 ACTION REQUIRED' 5 ACTION_REQUIRED 5 'ACTION REQUIRED'

fixed_escaper_world
expect 'escaper fixed, call site kept -> 0 (D1 absent; the realistic fix closes the tracker)' 0 PASS 2 'PASS'

no_call_world
expect 'call site removed, escaper kept -> 0 (D2 absent)' 0 PASS 2 'PASS'

single_char_world
expect 'single-char regression (only ( escaped) -> 5 (any one of the four mangles)' 5 ACTION_REQUIRED 5 'D1'

head_world
expect 'matrix row 1: unconditional [ ] ( ) escapes present -> 5' 5 ACTION_REQUIRED 5 'D1'

no_call_world
# shellcheck disable=SC2016  # the mutation harness writes literal call-site text into the fixture; nothing may expand
sed -i 's|^  local result$|  local escaped_text\n  escaped_text=$(escape_little_text "$text")\n  local result|' "$TARGET"
# shellcheck disable=SC2016  # the landing grep matches that literal text; nothing may expand
grep -qF 'escaped_text=$(escape_little_text "$text")' "$TARGET" || abort 'harness: call-site re-add did not land'
expect 'row (d): call site re-added after a compliant first -> 5 (defect restored)' 5 ACTION_REQUIRED 5 'D2'

renamed_world
expect 'both functions renamed beyond recognition -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

escaper_deleted_world
expect 'escape_little_text deleted -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

post_deleted_world
expect 'cmd_post_content deleted -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

assert_fixture_dir "$FX"; rm -f -- "$TARGET"
expect 'target file missing -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

head_world
assert_fixture_dir "$FX"; rm -f -- "$TARGET"; mkdir -p "$TARGET"
expect 'target is a directory (not readable as a file) -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'
rmdir "$TARGET"

# Grade-the-grader: a neutered fail() must not be able to ship a green suite. Run a copy of
# this suite with fail() replaced by a no-op; it must exit non-zero. Two independent
# detectors stand in its way: the instrument self-test above (a neutered fail() leaves
# fails=0 after the self-test's deliberate fail call, which aborts with exit 2 — measured),
# and, behind it, the anti-vacuity floor below, which reads `passes` directly (never through
# fail()). The copy skips this row itself via LTLT15094_NEUTERED=1 (no recursion) and is
# pointed at the real repo root via LTLT15094_REPO_ROOT (it lives in the scratch dir).
if [[ -z "${LTLT15094_NEUTERED:-}" ]]; then
  neutered="$SCRATCH/neutered.sh"
  awk '{ if (index($0, "fail() {") == 1) print "fail() { :; }"; else print }' "${BASH_SOURCE[0]}" > "$neutered"
  grep -qF 'fail() { :; }' "$neutered" || abort 'harness: fail() neutering did not land'
  neutered_rc=0
  LTLT15094_NEUTERED=1 LTLT15094_REPO_ROOT="$REPO_ROOT" bash "$neutered" > "$SCRATCH/neutered.log" 2>&1 || neutered_rc=$?
  if [[ "$neutered_rc" -ne 0 ]]; then pass "grade-the-grader: neutered fail() copy exits $neutered_rc (refused)"
  else fail 'grade-the-grader: neutered fail() copy exited 0 — the floor did not fire'; fi
fi

# No fixture may ever produce exit 1 (the sweeper reads 1 as a regression); a sibling literal would.
if ! grep -qE '^[^#]*\bexit 1\b' "$PROBE"; then pass 'the probe holds no exit 1'; else fail 'the probe can exit 1'; fi

echo "passes=$passes fails=$fails"
# The literal stays directly above the `if`: guard-vacuity-floor builds its mutant from that adjacency.
MIN_PASSES=16
if (( passes < MIN_PASSES )); then
  printf 'FATAL: only %s passes, below the floor of %s\n' "$passes" "$MIN_PASSES" >&2
  exit 1
fi
[[ "$fails" -eq 0 ]]
