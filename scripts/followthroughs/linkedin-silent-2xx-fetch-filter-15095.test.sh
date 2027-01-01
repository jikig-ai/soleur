#!/usr/bin/env bash
# Fixture suite for scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.sh (#15095).
#
# The probe detects two tracked defects in
# plugins/soleur/skills/community/scripts/linkedin-community.sh:
#   S1 — cmd_post_content() emits the unconditional success line after post_request with no
#        check of the request result and no read-back (silent-2xx);
#   S2 — cmd_fetch_activity() still carries the unqualified "no inbound filter needed" claim
#        with no inbound filter implemented. S2 absence is DISJUNCTIVE per the issue's own
#        fix definition and the CTO ruling: an implemented inbound filter OR an honest
#        re-documentation both count as absent; the matcher matches the claim CLASS, not one
#        literal string, and is pinned both ways below (honest-reword -> toward 0,
#        evasive-reword -> 5).
# Exit 0 only when BOTH S1 and S2 are absent; 5 when either is present (never 0 on a partial
# fix); 3 when a function is missing/unrecognizable; never 1, never a vacuous 0.
#
# Fixtures are independent synthesized copies (cq-test-fixtures-synthesized-only), never
# derived from the live file at suite runtime (Guard 2 anchor).
set -uo pipefail

REPO_ROOT="${LTSF15095_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
NAME=linkedin-silent-2xx-fetch-filter-15095.sh
PROBE="$REPO_ROOT/scripts/followthroughs/$NAME"
FIRST_LINE='FOLLOWTHROUGH-PROBE linkedin-silent-2xx-fetch-filter-15095 verdict='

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
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' "$1" >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

SCRATCH="$(mktemp -d -t ltsf-15095.XXXXXXXX)" || abort "mktemp -d failed"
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
# Post shapes: HEAD ( unchecked success print ), CHECKED ( result check added ),
# READBACK ( read-back added ). Fetch shapes: CLAIM ( unqualified no-filter claim ),
# HONEST ( honest re-documentation ), EVASIVE1/EVASIVE2 ( reworded unqualified claim ),
# FILTERED ( old claim comment standing but a filter implemented ).

post_head() {
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "$json_body")
  echo "$result"
  echo "Post created successfully." >&2
}
FXEOF
}

post_checked() {
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  if ! result=$(post_request "/rest/posts" "$json_body"); then
    echo "Error: post request failed." >&2
    return 1
  fi
  echo "$result"
  echo "Post created successfully." >&2
}
FXEOF
}

post_readback() {
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "$json_body")
  echo "$result"
  local readback
  readback=$(get_request "/rest/posts?author=x" 0 "")
  echo "Post created successfully." >&2
}
FXEOF
}

post_no_request() { # cmd_post_content present but no post_request call — S1 unrecognizable
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  curl -sS -X POST "https://api.linkedin.com/rest/posts" -d "$json_body"
  echo "Post created successfully." >&2
}
FXEOF
}

fetch_claim() {
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # commentary is operator-authored Page-public post text. If a post @mentions a
  # member it flows to the digest, but the LIA's no-@mention posting TOM bounds
  # this — no inbound filter needed. Emit metadata only.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_honest() {
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # commentary is operator-authored Page-public post text. If a post @mentions a
  # member it flows to the digest unfiltered; the digest author reviews each entry
  # and scrubs member mentions before anything is committed to the public repo.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_evasive1() {
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # the LIA's no-@mention posting TOM bounds this — no inbound filtering is required here.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id } ] }'
}
FXEOF
}

fetch_evasive2() {
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # this does not need an inbound filter because the posting TOM bounds it.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id } ] }'
}
FXEOF
}

fetch_filtered() { # old claim comment standing, but a filter is implemented
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # the LIA's no-@mention posting TOM bounds this — no inbound filter needed.
  posts_body=$(apply_inbound_filter "$posts_body")
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id } ] }'
}
FXEOF
}

write_world() { # <post-shape-fn> <fetch-shape-fn>
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: synthesized copy\n\n'
    "$1"
    printf '\n'
    "$2"
  } > "$TARGET"
}

head_world()      { write_world post_head      fetch_claim; }
s1_fixed_world()  { write_world post_checked  fetch_claim; }
s2_honest_world() { write_world post_head     fetch_honest; }
both_fixed_world() { write_world post_checked fetch_honest; }
filter_world()    { write_world post_checked  fetch_filtered; }
readback_world()  { write_world post_readback fetch_honest; }
evasive1_world()  { write_world post_checked  fetch_evasive1; }
evasive2_world()  { write_world post_checked  fetch_evasive2; }

renamed_world() {
  assert_fixture_dir "$FX"
  cat > "$TARGET" <<'FXEOF'
#!/usr/bin/env bash
# fixture: renamed beyond recognition

cmd_post() {
  local result
  result=$(post_request "/rest/posts" "$json_body")
  echo "Post created successfully." >&2
}

cmd_fetch() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "")
  echo "$posts_body"
}
FXEOF
}

post_deleted_world() {
  assert_fixture_dir "$FX"
  cat > "$TARGET" <<'FXEOF'
#!/usr/bin/env bash
# fixture: cmd_post_content deleted

cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "")
  echo "$posts_body"
}
FXEOF
}

fetch_deleted_world() {
  assert_fixture_dir "$FX"
  cat > "$TARGET" <<'FXEOF'
#!/usr/bin/env bash
# fixture: cmd_fetch_activity deleted

cmd_post_content() {
  local result
  result=$(post_request "/rest/posts" "$json_body")
  echo "Post created successfully." >&2
}
FXEOF
}

no_request_world() { write_world post_no_request fetch_claim; }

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
expect 'current-HEAD shape (S1 and S2 present) -> 5 ACTION REQUIRED' 5 ACTION_REQUIRED 5 'ACTION REQUIRED'

s1_fixed_world
expect 'partial fix: S1 checked, S2 claim standing -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

s2_honest_world
expect 'partial fix: S2 honestly re-documented, S1 standing -> 5, never 0' 5 ACTION_REQUIRED 4 'S1'

both_fixed_world
expect 'both fixed (result check + honest re-documentation) -> 0' 0 PASS 2 'PASS'

filter_world
expect 'implemented inbound filter counts S2 absent even with the old comment standing -> 0' 0 PASS 2 'PASS'

readback_world
expect 'read-back instead of result check also fixes S1 -> 0 (issue fix definition: and/or)' 0 PASS 2 'PASS'

evasive1_world
expect 'must-PASS pin: evasive reword (no inbound filtering is required) -> 5' 5 ACTION_REQUIRED 4 'S2'

evasive2_world
expect 'must-PASS pin: evasive reword (does not need an inbound filter) -> 5' 5 ACTION_REQUIRED 4 'S2'

renamed_world
expect 'both functions renamed beyond recognition -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

post_deleted_world
expect 'cmd_post_content deleted -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

fetch_deleted_world
expect 'cmd_fetch_activity deleted -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

no_request_world
expect 'cmd_post_content without a post_request call -> 3 (S1 unrecognizable), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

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
# fail()). The copy skips this row itself via LTSF15095_NEUTERED=1 (no recursion) and is
# pointed at the real repo root via LTSF15095_REPO_ROOT (it lives in the scratch dir).
if [[ -z "${LTSF15095_NEUTERED:-}" ]]; then
  neutered="$SCRATCH/neutered.sh"
  awk '{ if (index($0, "fail() {") == 1) print "fail() { :; }"; else print }' "${BASH_SOURCE[0]}" > "$neutered"
  grep -qF 'fail() { :; }' "$neutered" || abort 'harness: fail() neutering did not land'
  neutered_rc=0
  LTSF15095_NEUTERED=1 LTSF15095_REPO_ROOT="$REPO_ROOT" bash "$neutered" > "$SCRATCH/neutered.log" 2>&1 || neutered_rc=$?
  if [[ "$neutered_rc" -ne 0 ]]; then pass "grade-the-grader: neutered fail() copy exits $neutered_rc (refused)"
  else fail 'grade-the-grader: neutered fail() copy exited 0 — the floor did not fire'; fi
fi

# No fixture may ever produce exit 1 (the sweeper reads 1 as a regression); a sibling literal would.
if ! grep -qE '^[^#]*\bexit 1\b' "$PROBE"; then pass 'the probe holds no exit 1'; else fail 'the probe can exit 1'; fi

echo "passes=$passes fails=$fails"
# The literal stays directly above the `if`: guard-vacuity-floor builds its mutant from that adjacency.
MIN_PASSES=19
if (( passes < MIN_PASSES )); then
  printf 'FATAL: only %s passes, below the floor of %s\n' "$passes" "$MIN_PASSES" >&2
  exit 1
fi
[[ "$fails" -eq 0 ]]
