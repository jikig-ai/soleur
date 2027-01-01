#!/usr/bin/env bash
# Fixture suite for scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.sh (#15095).
#
# The probe is BEHAVIORAL for both code limbs (CTO ruling 2027-01-01, RULING A + DISSENT 2):
#   S1 — the extracted cmd_post_content() is eval'd with post_request stubbed to FAIL and
#        get_request stubbed to record calls; success line emitted for the failed post with
#        no read-back => present (5); suppressed or read-back => absent.
#   S2 filter limb — get_request is stubbed to return a mention-bearing body; the extracted
#        cmd_fetch_activity()'s EMITTED output is read: raw mention markup => no filter (the
#        claim limb decides); scrubbed => filter implemented => S2 absent; else unevaluable.
#   S2 claim limb stays TEXTUAL (DISSENT 1) over quote-aware extracted comment text
#        (full-line + trailing): confident claim + no marker + no filter => 5; honest
#        re-documentation marker (names the downstream review/scrub safeguard) => absent and
#        wins over quoted claim text; behavioral filter => absent; anything else => 3, NEVER 0.
#        RULING-TENSION RESOLUTION (recorded in the probe header): DISSENT 1's literal text
#        routes contraction-class matches to claim-present (5); suite row (c) binds the same
#        example to 3 (NOT 5, NOT 0). The probe implements row (c): the extended vocabulary
#        (contractions, pointless/useless) is implemented as a recognizer named in the
#        CANNOT ESTABLISH detail, routed to cannot-establish (flip constant
#        EXTENDED_CLASS_VERDICT in the probe).
#
# Fixture worlds are EVAL-ABLE: each synthesizes complete function definitions the probe can
# extract and eval with its stubs (no unset-variable references). head_world is BYTE-FAITHFUL
# to the real functions at HEAD (real bytes embedded below; the byte-fidelity pin row checks
# them against authoring-time sha256 constants — the suite never derives fixtures from the
# live file at runtime, Guard 2 anchor).
#
# Row intents: head (S1+S2 present => 5); partial fixes (=> 5, never 0); both fixed => 0;
# implemented filter with the old claim standing => 0 (must-PASS); read-back => 0; evasive
# rewords in the confident vocabulary => 5; contraction-class reword => 3 (row c); honest
# re-doc with marker => toward 0 (row d); bare claim deletion => 3 (row e); quoted claim +
# marker => toward 0, marker wins (row f); bare historical quote => 5 (accepted residual);
# mention-counting line / debug echo containing "filter" must NOT clear S2 (row g);
# trailing comment quoting the old S1 signature cannot satisfy it (row b, EVIDENCE (ii));
# heredoc / pretty-printed-jq column-0-} truncation => 3 (row a, EVIDENCE (i)); renamed /
# deleted / no-post_request => 3; missing tool in PATH => 3 (EVIDENCE (iii)); LIVE-BINDING
# row asserts a contract-valid verdict against the real target under env -i FHS PATH without
# hardcoding 5.
#
# Round-2 class fix (ADR-267 fix-round 2): the probe's classifiers are fail-closed — subshell
# rc gated on both limbs, call-order-based read-back, positive controls for every
# 'absent'/'implemented'. The must-NOT-PASS block pins every demonstrated false-0 shape from
# the fix-round-1 reports to 3 or 5, NEVER 0: reworded unconditional success lines ("Posted.",
# "Success!", "Post published.", "Your post is now live on LinkedIn.", "Done.", "Posted to
# LinkedIn.") => 3; exit-1 guard after the post => 3; pre-post get_request + unconditional
# success => 5; commentary-dropped emit and recency-select drop with the claim standing => 5;
# paren-only / bracket-deletion / backslash mangle => 3; error-to-stdout + exit 1 and partial
# output + exit 7 => 3; command-prefix and absolute-path curl in the eval body => 3 (static
# bypass gate); marker vocabulary inside a heredoc body => 5 (not harvested as comment text);
# heredoc without hash-lines + honest marker outside => 0 (evaluability preserved). The
# authored fix shapes (post_checked, post_checked_trailing) are rc=0 forms: a fix shape that
# terminates non-zero after the failed post reads unevaluable (3) by design.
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
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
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

# --- byte-faithful real function bodies (embedded at authoring time; pinned below) ------------

write_real_escaper() { # byte-faithful escape_little_text() at HEAD
  cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  t="${t//\\/\\\\}"
  t="${t//|/\\|}"
  t="${t//\{/\\\{}"
  t="${t//\}/\\\}}"
  t="${t//\[/\\[}"
  t="${t//\]/\\]}"
  t="${t//(/\\(}"
  t="${t//)/\\)}"
  t="${t//</\\<}"
  t="${t//>/\\>}"
  t="${t//\*/\\*}"
  t="${t//\~/\\~}"
  printf '%s' "$t"
}
FXEOF
}

write_real_post() { # byte-faithful cmd_post_content() at HEAD
  cat <<'FXEOF'
cmd_post_content() {
  # Guard: require explicit opt-in to post.
  if [[ "${LINKEDIN_ALLOW_POST:-}" != "true" ]]; then
    echo "Error: LINKEDIN_ALLOW_POST is not set to 'true'." >&2
    echo "Set LINKEDIN_ALLOW_POST=true to enable posting." >&2
    return 1
  fi

  local text=""
  local author_override=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --text)
        text="${2:-}"
        if [[ -z "$text" ]]; then
          echo "Error: --text requires a non-empty value." >&2
          exit 1
        fi
        shift 2
        ;;
      --author)
        author_override="${2:-}"
        if [[ -z "$author_override" ]]; then
          echo "Error: --author requires a non-empty value." >&2
          exit 1
        fi
        shift 2
        ;;
      *)
        echo "Error: Unknown option '$1'" >&2
        echo "Usage: linkedin-community.sh post-content --text \"<text>\" [--author \"<urn>\"]" >&2
        exit 1
        ;;
    esac
  done

  if [[ -z "$text" ]]; then
    echo "Error: --text is required." >&2
    echo "Usage: linkedin-community.sh post-content --text \"<text>\"" >&2
    exit 1
  fi

  # Strip markdown-source artifacts before the length check (the limit
  # applies to visible characters; Little Text escape backslashes added
  # below do not count toward it).
  text=$(printf '%s\n' "$text" | sanitize_commentary)

  # Count code points: `${#text}` counts bytes under LC_ALL=C.
  local char_count
  char_count=$(printf '%s' "$text" | LC_ALL=C tr -d '\200-\277' | wc -c)
  if (( char_count > LINKEDIN_POST_MAX_LENGTH )); then
    echo "Error: Post text is ${char_count} characters, exceeds LinkedIn's ${LINKEDIN_POST_MAX_LENGTH}-character limit." >&2
    exit 1
  fi

  local escaped_text
  escaped_text=$(escape_little_text "$text")

  # Build request body (--author overrides default LINKEDIN_PERSON_URN)
  local author="${author_override:-${LINKEDIN_PERSON_URN:-}}"
  if [[ -z "$author" ]]; then
    echo "Error: No author specified. Provide --author or set LINKEDIN_PERSON_URN." >&2
    exit 1
  fi

  # Normalize bare person IDs: LinkedIn API requires full URN (urn:li:person:<id>).
  # LINKEDIN_PERSON_URN is often stored as just the ID portion without the prefix.
  if [[ "$author" != urn:* ]]; then
    author="urn:li:person:${author}"
  fi

  # Organization posts require w_organization_social scope -- use LINKEDIN_ORG_ACCESS_TOKEN.
  if [[ "$author" == urn:li:organization:* ]]; then
    if [[ -z "${LINKEDIN_ORG_ACCESS_TOKEN:-}" ]]; then
      echo "Error: LINKEDIN_ORG_ACCESS_TOKEN is required for organization posts (w_organization_social scope)." >&2
      echo "Set LINKEDIN_ORG_ACCESS_TOKEN to a token with w_organization_social scope." >&2
      exit 1
    fi
    LINKEDIN_ACCESS_TOKEN="$LINKEDIN_ORG_ACCESS_TOKEN"
  fi

  local json_body
  json_body=$(jq -n \
    --arg author "$author" \
    --arg text "$escaped_text" \
    '{
      author: $author,
      commentary: $text,
      visibility: "PUBLIC",
      distribution: {
        feedDistribution: "MAIN_FEED",
        targetEntities: [],
        thirdPartyDistributionChannels: []
      },
      lifecycleState: "PUBLISHED",
      isReshareDisabledByAuthor: false
    }')

  local result
  result=$(post_request "/rest/posts" "$json_body")

  echo "$result"
  echo "Post created successfully." >&2
}
FXEOF
}

write_real_fetch() { # byte-faithful cmd_fetch_activity() at HEAD
  cat <<'FXEOF'
cmd_fetch_activity() {
  require_org_credentials

  local LINKEDIN_ACCESS_TOKEN="$LINKEDIN_ORG_ACCESS_TOKEN"

  local org_urn="urn%3Ali%3Aorganization%3A${LINKEDIN_ORG_ID}"

  # The Posts author-finder requires the X-RestLi-Method: FINDER header, threaded
  # through get_request's optional 3rd arg (forwarded on the 429 recursion).
  local posts_body
  posts_body=$(get_request \
    "/rest/posts?author=${org_urn}&q=author&count=10&sortBy=LAST_MODIFIED" \
    0 \
    "X-RestLi-Method: FINDER")

  # Shape validation BEFORE the `.elements[]` iteration: mirrors
  # cmd_fetch_metrics's guard. A missing/null `.elements` (e.g. token lacks the
  # required role, or the response shape changed) makes `.elements[]` crash jq
  # ("Cannot iterate over null", exit 5) under set -e — emit an explicit error
  # and exit 1 instead. A present-but-empty `elements: []` still succeeds and
  # yields `{"posts": []}`.
  if ! echo "$posts_body" | jq -e '(.elements | type) == "array"' >/dev/null 2>&1; then
    echo "Error: posts author-finder returned no usable elements array for org ${LINKEDIN_ORG_ID}." >&2
    echo "The org token may lack the required role, or the response shape changed." >&2
    exit 1
  fi

  # commentary is operator-authored Page-public post text. If a post @mentions a
  # member it flows to the digest, but the LIA's no-@mention posting TOM bounds
  # this — no inbound filter needed. Emit metadata only; no author/commenter/
  # liker identities. `//` fallbacks preserve each post even if a field is absent
  # (learning 2026-03-10-jq-generator-silent-data-loss.md).
  echo "$posts_body" | jq '
    {
      posts: [
        .elements[] | {
          id: .id,
          commentary: (.commentary // null),
          published_at: (.publishedAt // .createdAt // null),
          lifecycle_state: (.lifecycleState // null)
        }
      ]
    }'
}
FXEOF
}

# Authoring-time sha256 pins of the embedded real bodies (NOT derived from the live file at
# suite runtime; recompute and update all three if the HEAD functions ever change).
REAL_ESC_SHA256='2719f1ca31a13942bdf7ada3335ee3c7f3f495faf321995824d71ed9a2b01759'
REAL_POST_SHA256='788767ef8c0788d196c67f7f3df7f888384adceb9ea833b071d7d7d5dab506b1'
REAL_FETCH_SHA256='1170f28a28efd7e55b8824eb368c84162e2a41e9e915a27838072fefe559bbb0'

# --- authored post shapes (complete, eval-able definitions) ------------------------------------

post_checked() { # result check added: success line suppressed on the failed post (rc=0 shape:
  # the round-2 rc gate reads a non-zero-terminating fix shape as unevaluable, never absent)
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  if ! result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}"); then
    echo "Error: post request failed." >&2
  else
    echo "$result"
    echo "Post created successfully." >&2
  fi
}
FXEOF
}

post_readback() { # read-back added instead of a result check
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  echo "$result"
  local readback
  readback=$(get_request "/rest/posts?author=x" 0 "")
  echo "Post created successfully." >&2
}
FXEOF
}

post_noreq() { # never calls post_request — the S1 shape is unrecognizable
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  echo "Post created successfully." >&2
}
FXEOF
}

post_checked_trailing() { # checked behavior + trailing comment quoting the old S1 signature
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  if ! result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}"); then
    echo "Error: post request failed." >&2
  else
    echo "$result"
    echo "done" >&2 # echo "Post created successfully." >&2 (trailing comment quoting the old S1 signature)
  fi
}
FXEOF
}

post_trunc_heredoc() { # column-0 } inside a heredoc body truncates the extraction => 3
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local json_body
  json_body=$(cat <<JSON
{
  "commentary": "$text"
}
JSON
  )
  local result
  result=$(post_request "/rest/posts" "$json_body")
  echo "$result"
}
FXEOF
}

# --- authored fetch shapes (complete, eval-able definitions) -----------------------------------

fetch_claim() { # unqualified no-inbound-filter claim (HEAD comment shape), no filter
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

fetch_honest() { # honest re-documentation: names the digest-author review/scrub safeguard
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

fetch_evasive1() { # confident-vocabulary reword: "no inbound filtering is required"
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # the LIA's no-@mention posting TOM bounds this — no inbound filtering is required here.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_evasive2() { # confident-vocabulary reword: "does not need an inbound filter"
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # this does not need an inbound filter because the posting TOM bounds it.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_contraction() { # row (c): contraction-class reword => 3 (NOT 5, NOT 0)
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # we don't need an inbound filter here; the posting TOM bounds this.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_deleted_claim() { # row (e): bare claim deletion, no marker, no filter => 3
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # Emit metadata only; no author/commenter/liker identities.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_quote_marker() { # row (f): quotes the old claim AND names the safeguard => marker wins => 0
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # Previously this claimed "no inbound filter needed"; that claim is retired.
  # The digest author now reviews each entry and scrubs member mentions before
  # anything is committed to the public repo.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_bare_quote() { # accepted residual: bare historical quote, no safeguard statement => 5
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # Historical note: the old comment said "no inbound filter needed". Kept for context.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_counting() { # row (g): mention-COUNTING line + debug echo containing "filter" must NOT clear S2
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # the LIA's no-@mention posting TOM bounds this — no inbound filter needed.
  local mention_count
  mention_count=$(printf '%s' "$posts_body" | grep -c '@\[' || true)
  echo "debug: filter mention count=$mention_count"
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_filtered() { # behavioral filter implemented (scrubs mention markup); old claim still standing
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # the LIA's no-@mention posting TOM bounds this — no inbound filter needed.
  posts_body=$(printf '%s' "$posts_body" | sed 's/@\[[^]]*\]([^)]*)//g')
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_trunc_jq() { # column-0 } inside a pretty-printed jq body truncates the extraction => 3
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  echo "$posts_body" | jq '{
    posts: []
}
'
}
FXEOF
}

# --- round-2 must-NOT-PASS fixtures: the demonstrated false-0 shapes from the fix-round-1 ------
# --- reports (fr1-structural-enum / fr1-semgrep / fr1-security / fr1-code-quality / -----------
# --- fr1-agent-native), re-derived from those reports. Each is pinned to 3 or 5, NEVER 0. ------

write_reworded_post() { # <wording> — unconditional reworded success line, no check, no read-back
  cat <<FXEOF
cmd_post_content() {
  local text="\$1"
  local result
  result=\$(post_request "/rest/posts" "{\\\"commentary\\\":\\\"\$text\\\"}")
  echo "\$result"
  echo "$1" >&2
}
FXEOF
}

post_abort() { # P1-Bc / agent-native obs: an exit-1 guard fires AFTER the post call
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  if [[ -z "$result" ]]; then
    echo "Error: empty response from post_request." >&2
    exit 1
  fi
  echo "$result"
  echo "Post created successfully." >&2
}
FXEOF
}

post_prelookup() { # P2-E / struct-enum fixture D / security F-5: unrelated PRE-post get_request
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local org_info
  org_info=$(get_request "/rest/organizationInfo" 0 "")
  local result
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  echo "$result"
  echo "Post created successfully." >&2
}
FXEOF
}

post_bypass_command() { # F-6 / security: `command curl` bypasses the stub functions
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  command curl --version >/dev/null 2>&1
  echo "$result"
  echo "Post created successfully." >&2
}
FXEOF
}

fetch_drop_commentary() { # P1-Ba / code-quality F3: commentary field dropped from the emit
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # the LIA's no-@mention posting TOM bounds this — no inbound filter needed.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, published_at: (.publishedAt // null) } ] }'
}
FXEOF
}

fetch_recency_drop() { # P1-Ba / struct-enum fixture B: unrelated recency select drops the elements
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # the LIA's no-@mention posting TOM bounds this — no inbound filter needed.
  echo "$posts_body" | jq '{ posts: [ .elements[] | select(.publishedAt > "2027-06-01T00:00:00Z") | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_paren_mangle() { # P1-Bb / code-quality E2: paren-only escape mangle (name + URN still emitted)
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # the LIA's no-@mention posting TOM bounds this — no inbound filter needed.
  posts_body=$(printf '%s' "$posts_body" | sed 's/(/\\(/g; s/)/\\)/g')
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_bracket_mangle() { # P1-Bb / semgrep fixture A / security F-1: bracket-deletion mangle
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # the LIA's no-@mention posting TOM bounds this — no inbound filter needed.
  posts_body=$(printf '%s' "$posts_body" | sed 's/@\[\([^]]*\)\](\([^)]*\))/\1 (\2)/g')
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_backslash_mangle() { # P1-Bb: backslash-escaped mangle (the old detector's only form)
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # the LIA's no-@mention posting TOM bounds this — no inbound filter needed.
  posts_body=$(printf '%s' "$posts_body" | sed 's/@\[/@\\[/g')
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_err_stdout() { # P1-Bc / security F-1 fixture C: error printed to STDOUT + exit 1
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  if ! echo "$posts_body" | jq -e '(.elements | length) > 2' >/dev/null 2>&1; then
    echo "Error: upstream response shape changed; aborting fetch."
    exit 1
  fi
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_exit7() { # P1-Bc / code-quality F4: mention-free partial output + exit 7
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  echo "partial mention-free output"
  exit 7
}
FXEOF
}

fetch_bypass_abspath() { # F-6 / security: absolute-path curl invocation inside the eval body
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(/usr/bin/curl -s "https://example.invalid" 2>/dev/null)
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_heredoc_marker() { # F8 / code-quality: marker vocabulary inside a heredoc body (not a comment)
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  local note
  note=$(cat <<NOTE
# mentions are reviewed by the digest author before digest inclusion
NOTE
)
  # the LIA's no-@mention posting TOM bounds this — no inbound filter needed.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_heredoc_clean() { # F8 evaluability preserved: heredoc (with apostrophe) + honest marker outside
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  local note
  note=$(cat <<NOTE
it's a plain note with an apostrophe inside the heredoc body
NOTE
)
  # commentary flows to the digest unfiltered; the digest author reviews each entry
  # and scrubs member mentions before anything is committed to the public repo.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

# --- world builders ------------------------------------------------------------------------------

write_world() { # <post-writer-fn> <fetch-writer-fn> — every world carries the real escaper
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: synthesized eval-able world\n\n'
    write_real_escaper
    printf '\n'
    "$1"
    printf '\n'
    "$2"
  } > "$TARGET"
  bash -n "$TARGET" || abort "harness: world file failed bash -n: $1 / $2"
}

head_world()           { write_world write_real_post write_real_fetch; }
s1_fixed_world()       { write_world post_checked write_real_fetch; }
s2_honest_world()      { write_world write_real_post fetch_honest; }
both_fixed_world()     { write_world post_checked fetch_honest; }
filter_world()         { write_world post_checked fetch_filtered; }
readback_world()       { write_world post_readback fetch_honest; }
evasive1_world()       { write_world post_checked fetch_evasive1; }
evasive2_world()       { write_world post_checked fetch_evasive2; }
contraction_world()    { write_world post_checked fetch_contraction; }
bare_deletion_world()  { write_world post_checked fetch_deleted_claim; }
quote_marker_world()   { write_world post_checked fetch_quote_marker; }
bare_quote_world()     { write_world post_checked fetch_bare_quote; }
counting_world()       { write_world post_checked fetch_counting; }
trailing_comment_world() { write_world post_checked_trailing fetch_honest; }
no_request_world()     { write_world post_noreq fetch_honest; }
trunc_jq_fetch_world() { write_world write_real_post fetch_trunc_jq; }
trunc_heredoc_post_world() { write_world post_trunc_heredoc write_real_fetch; }

# round-2 must-NOT-PASS worlds
reworded_world() { # <wording> — reworded unconditional success line on the failed post
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: synthesized eval-able world\n\n'
    write_real_escaper
    printf '\n'
    write_reworded_post "$1"
    printf '\n'
    fetch_honest
  } > "$TARGET"
  bash -n "$TARGET" || abort "harness: world file failed bash -n: reworded/$1"
}
abort_world()           { write_world post_abort fetch_honest; }
prelookup_world()       { write_world post_prelookup fetch_honest; }
drop_commentary_world() { write_world post_checked fetch_drop_commentary; }
recency_drop_world()    { write_world post_checked fetch_recency_drop; }
paren_mangle_world()    { write_world post_checked fetch_paren_mangle; }
bracket_mangle_world()  { write_world post_checked fetch_bracket_mangle; }
backslash_mangle_world() { write_world post_checked fetch_backslash_mangle; }
err_stdout_world()      { write_world post_checked fetch_err_stdout; }
exit7_world()           { write_world post_checked fetch_exit7; }
bypass_command_world()  { write_world post_bypass_command fetch_honest; }
bypass_abspath_world()  { write_world post_checked fetch_bypass_abspath; }
heredoc_marker_world()  { write_world post_checked fetch_heredoc_marker; }
heredoc_clean_world()   { write_world post_checked fetch_heredoc_clean; }

renamed_world() {
  assert_fixture_dir "$FX"
  cat > "$TARGET" <<'FXEOF'
#!/usr/bin/env bash
# fixture: renamed beyond recognition

cmd_post() {
  local result
  result=$(post_request "/rest/posts" "{}")
  echo "Post created successfully." >&2
}

cmd_fetch() {
  local posts_body
  posts_body=$(get_request "/x" 0 "")
  echo "$posts_body"
}
FXEOF
}

post_deleted_world() {
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: cmd_post_content deleted\n\n'
    write_real_escaper
    printf '\n'
    write_real_fetch
  } > "$TARGET"
}

fetch_deleted_world() {
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: cmd_fetch_activity deleted\n\n'
    write_real_escaper
    printf '\n'
    write_real_post
  } > "$TARGET"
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

# expect() must fail on a wrong status, on a wrong verdict word, on a wrong line count, and on
# a missing required substring (panel finding: the grep -qF clause must not be deletable green).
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
ctl 'a missing required substring fails' ':' x 5 ACTION_REQUIRED 5 'SUBSTRING-THAT-IS-NOT-IN-THE-OUTPUT'

# --- rows ----------------------------------------------------------------------------------

head_world
expect 'current-HEAD shape (byte-faithful; S1 and S2 present) -> 5 ACTION REQUIRED' 5 ACTION_REQUIRED 5 'ACTION REQUIRED'

# Byte-fidelity pin: the embedded head_world bodies must hash to the authoring-time constants.
extract_hash() { # <fn-name> — sha256 of the body extracted from $TARGET the way the probe extracts it
  awk -v fn="$1" 'index($0, fn "() {") == 1 { inbody=1 } inbody { print; if ($0 == "}") exit }' \
    <<<"$(cat "$TARGET")" | sha256sum | awk '{print $1}'
}
if [[ "$(extract_hash escape_little_text)" == "$REAL_ESC_SHA256" \
   && "$(extract_hash cmd_post_content)" == "$REAL_POST_SHA256" \
   && "$(extract_hash cmd_fetch_activity)" == "$REAL_FETCH_SHA256" ]]; then
  pass 'byte-fidelity pin: head_world bodies hash to the authoring-time HEAD constants'
else
  fail "byte-fidelity pin: embedded bodies drifted from the pinned HEAD bytes (esc=$(extract_hash escape_little_text) post=$(extract_hash cmd_post_content) fetch=$(extract_hash cmd_fetch_activity))"
fi

s1_fixed_world
expect 'partial fix: S1 checked, S2 claim standing -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

s2_honest_world
expect 'partial fix: S2 honestly re-documented, S1 standing -> 5, never 0' 5 ACTION_REQUIRED 4 'S1'

both_fixed_world
expect 'row (d): both fixed (result check + honest re-documentation with marker) -> 0' 0 PASS 2 'PASS'

filter_world
expect 'must-PASS: implemented inbound filter counts S2 absent even with the old claim standing -> 0' 0 PASS 2 'PASS'

readback_world
expect 'read-back instead of result check also fixes S1 -> 0' 0 PASS 2 'PASS'

evasive1_world
expect 'must-PASS pin: evasive reword (no inbound filtering is required) -> 5' 5 ACTION_REQUIRED 4 'S2'

evasive2_world
expect 'must-PASS pin: evasive reword (does not need an inbound filter) -> 5' 5 ACTION_REQUIRED 4 'S2'

contraction_world
expect 'row (c): contraction-class evasive reword (we don'"'"'t need an inbound filter) -> 3, NOT 5, NOT 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

bare_deletion_world
expect 'row (e): bare claim deletion, no marker, no filter -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

quote_marker_world
expect 'row (f): honest re-doc quoting the old claim while naming the safeguard -> marker wins -> 0' 0 PASS 2 'PASS'

bare_quote_world
expect 'accepted residual: bare historical quote of the old claim, no safeguard -> 5 (fail-safe)' 5 ACTION_REQUIRED 4 'S2'

counting_world
expect 'row (g): mention-counting line + debug echo containing "filter" must NOT clear S2 -> 5' 5 ACTION_REQUIRED 4 'S2'

trailing_comment_world
expect 'row (b) EVIDENCE (ii): trailing comment quoting the old S1 signature cannot satisfy it -> 0' 0 PASS 2 'PASS'

trunc_jq_fetch_world
expect 'row (a) EVIDENCE (i): column-0 } inside a pretty-printed jq body truncates -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

trunc_heredoc_post_world
expect 'row (a) EVIDENCE (i): column-0 } inside a heredoc truncates -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

renamed_world
expect 'both functions renamed beyond recognition -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

post_deleted_world
expect 'cmd_post_content deleted -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

fetch_deleted_world
expect 'cmd_fetch_activity deleted -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

no_request_world
expect 'cmd_post_content without a post_request call -> 3 (S1 unrecognizable), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

# --- round-2 must-NOT-PASS rows: every demonstrated false-0 shape from the fix-round-1 --------
# --- reports, re-derived as fixtures above and pinned to 3 or 5, NEVER 0 (only exit 0 --------
# --- closes the tracker in the sweeper) ---------------------------------------------------------

reworded_world 'Posted.'
expect 'must-NOT-PASS (P1-A, struct-enum fixture A): reworded unconditional success "Posted." on the failed post -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

reworded_world 'Success!'
expect 'must-NOT-PASS (P1-A): reworded unconditional success "Success!" on the failed post -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

reworded_world 'Post published.'
expect 'must-NOT-PASS (P1-A, semgrep fixture B / code-quality F1): reworded "Post published." -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

reworded_world 'Your post is now live on LinkedIn.'
expect 'must-NOT-PASS (P1-A, security F-4): reworded "Your post is now live on LinkedIn." -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

reworded_world 'Done.'
expect 'must-NOT-PASS (P1-A, agent-native): reworded "Done." -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

reworded_world 'Posted to LinkedIn.'
expect 'must-NOT-PASS (P1-A, agent-native): reworded "Posted to LinkedIn." -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

abort_world
expect 'must-NOT-PASS (P1-Bc, agent-native obs): exit-1 guard after the post call -> 3 (S1 rc gate), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

prelookup_world
expect 'must-NOT-PASS (P2-E, struct-enum fixture D / security F-5): unrelated pre-post get_request + unconditional success -> 5 (read-back not counted), never 0' 5 ACTION_REQUIRED 4 'S1'

drop_commentary_world
expect 'must-NOT-PASS (P1-Ba, code-quality F3): commentary field dropped from the emit, claim standing -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

recency_drop_world
expect 'must-NOT-PASS (P1-Ba, struct-enum fixture B): recency select drops the fixture elements, claim standing -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

paren_mangle_world
expect 'must-NOT-PASS (P1-Bb, code-quality E2): paren-only escape mangle -> 3 (remnant detector), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

bracket_mangle_world
expect 'must-NOT-PASS (P1-Bb, semgrep fixture A / security F-1): bracket-deletion mangle -> 3 (remnant detector), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

backslash_mangle_world
expect 'must-NOT-PASS (P1-Bb): backslash-escaped mangle -> 3 (remnant detector), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

err_stdout_world
expect 'must-NOT-PASS (P1-Bc, security F-1 fixture C): error to stdout + exit 1 -> 3 (S2 rc gate), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

exit7_world
expect 'must-NOT-PASS (P1-Bc, code-quality F4): partial mention-free output + exit 7 -> 3 (S2 rc gate), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

bypass_command_world
expect 'must-NOT-PASS (F-6, security): command-builtin-prefix curl inside the eval body -> 3 (static bypass gate), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

bypass_abspath_world
expect 'must-NOT-PASS (F-6, security): absolute-path curl inside the eval body -> 3 (static bypass gate), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

heredoc_marker_world
expect 'must-NOT-PASS (F8, code-quality): marker vocabulary inside a heredoc body is not comment text -> 5 (claim standing), never 0' 5 ACTION_REQUIRED 4 'S2'

heredoc_clean_world
expect 'round-2 F8 evaluability preserved: heredoc without hash-lines (apostrophe inside) + honest marker outside -> 0' 0 PASS 2 'PASS'

assert_fixture_dir "$FX"; rm -f -- "$TARGET"
expect 'target file missing -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

head_world
assert_fixture_dir "$FX"; rm -f -- "$TARGET"; mkdir -p "$TARGET"
expect 'target is a directory (not readable as a file) -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'
rmdir "$TARGET"

# RULING EVIDENCE (iii): a required tool missing from PATH => 3, never 0.
head_world
shim="$SCRATCH/shim"
mkdir -p "$shim"
for t in bash awk cat git sed jq mktemp tr wc rm; do
  ln -s "$(command -v "$t")" "$shim/$t" || abort "harness: shim symlink failed for $t"
done
[[ ! -e "$shim/grep" ]] || abort 'harness: shim unexpectedly contains grep'
tool_rc=0
env -i PATH="$shim" LINKEDIN_COMMUNITY_SCRIPT="$TARGET" bash "$PROBE" > "$OUT" 2> "$ERR" || tool_rc=$?
if [[ "$tool_rc" -eq 3 && "$(head -n 1 "$OUT")" == "${FIRST_LINE}CANNOT_ESTABLISH" ]] \
   && [[ "$(wc -l < "$OUT")" -eq 2 ]] && grep -qF 'grep' "$OUT"; then
  pass "RULING EVIDENCE (iii): PATH missing grep -> 3 CANNOT ESTABLISH, never 0 (rc $tool_rc)"
else
  fail "tool-precondition row: expected rc 3 / CANNOT_ESTABLISH / 2 lines naming grep, got rc $tool_rc / first '$(head -n 1 "$OUT")'"
  sed 's/^/        | /' "$OUT" >&2
fi

# LIVE-BINDING row: probe against the REAL target, LINKEDIN_COMMUNITY_SCRIPT unset, from the
# repo root, under env -i with the FHS default PATH. Contract-valid verdict only (rc in
# {0,3,5}, never 1; format line; target resolved) — deliberately does NOT hardcode 5.
live_rc=0
( cd "$REPO_ROOT" && env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    bash "$PROBE" ) > "$SCRATCH/live.out" 2> "$SCRATCH/live.err" || live_rc=$?
live_first="$(head -n 1 "$SCRATCH/live.out")"
if [[ "$live_rc" -eq 0 || "$live_rc" -eq 3 || "$live_rc" -eq 5 ]] \
   && [[ "$live_first" =~ ^FOLLOWTHROUGH-PROBE\ linkedin-silent-2xx-fetch-filter-15095\ verdict=(PASS|CANNOT_ESTABLISH|ACTION_REQUIRED)$ ]] \
   && ! grep -qF 'target file is not readable' "$SCRATCH/live.out" \
   && ! grep -qF 'target is not a regular file' "$SCRATCH/live.out" \
   && ! grep -qF 'checkout root does not resolve' "$SCRATCH/live.out"; then
  pass "LIVE-BINDING: env -i FHS-PATH run from the repo root reads contract-valid rc=$live_rc against the real target ('$live_first')"
else
  fail "LIVE-BINDING row: rc=$live_rc first='$live_first' (want rc in {0,3,5}, format line, target resolved)"
  sed 's/^/        | /' "$SCRATCH/live.out" >&2
  sed 's/^/        ! /' "$SCRATCH/live.err" >&2
fi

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

# Round-2 F7 (code-quality): no dead per-arg stub writes may remain — every stub write is
# load-bearing (the s1_calls order log feeds the post-called gate and the read-back control).
if ! grep -q 's1_post_arg' "$PROBE"; then pass 'no dead per-arg stub writes remain (round-2 F7)'; else fail 'the probe still writes dead per-arg stub captures'; fi

echo "passes=$passes fails=$fails"
# The literal stays directly above the `if`: guard-vacuity-floor builds its mutant from that adjacency.
MIN_PASSES=51
if (( passes < MIN_PASSES )); then
  printf 'FATAL: only %s passes, below the floor of %s\n' "$passes" "$MIN_PASSES" >&2
  exit 1
fi
[[ "$fails" -eq 0 ]]
