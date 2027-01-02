#!/usr/bin/env bash
# Fixture suite for scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.sh (#15095).
#
# The probe is BEHAVIORAL for both code limbs (CTO ruling 2027-01-01, RULING A + DISSENT 2;
# round-3 contract narrowing; round-4 must-fix set per the ADR-267 escalated-panel lead
# decision):
#   S1 — the extracted cmd_post_content() is eval'd in THREE arms: a failed-post arm
#        (post_request rc=1), a silent-2xx arm (post_request rc=0 with the null-post_urn
#        body {} — byte-faithful to the real helper's no-x-restli-id path), and a valid-post
#        arm (rc=0 with a post_urn-keyed body). The recognized success line on ANY non-valid
#        arm => present (5); any claim-shaped or mixed line on a non-valid arm VETOES absent
#        before the evidence limbs (failed-arm claim veto); 'absent' requires three-arm
#        differential positive evidence (emission / exit status / error-branch call).
#   S2 filter limb — get_request is stubbed to return a body whose commentary carries the
#        per-run randomized mention TWICE (start + mid) between per-run sentinels, plus a
#        clean companion element; the extracted cmd_fetch_activity()'s CAPTURED output
#        (stdout AND stderr, newline-flattened, plus up to two percent-decoded rounds) is
#        read: raw mention markup (raw or decoded) => present (5), claim limb aside;
#        identity remnant in any checked form => unevaluable (3); the positive control
#        (both ids + both sentinels on the raw output, no raw mention, no remnant) is the
#        ONLY route to 'implemented' => absent.
#   S2 claim limb stays TEXTUAL (DISSENT 1) over quote-aware extracted comment text
#        (full-line + trailing), consulted only when no raw mention was positively observed:
#        confident claim + no filter => 5; marker text => 3; contraction-class => 3 (row c,
#        flip constant EXTENDED_CLASS_VERDICT); anything else => 3, NEVER 0.
#
# Fixture worlds are EVAL-ABLE: each synthesizes complete function definitions the probe can
# extract and eval with its stubs (no unset-variable references). head_world is BYTE-FAITHFUL
# to the real functions at HEAD (real bytes embedded below; the byte-fidelity pin row checks
# them against authoring-time sha256 constants — the suite never derives fixtures from the
# live file at runtime, Guard 2 anchor). Most worlds also carry the byte-faithful real
# sanitize_commentary(), which the probe extracts and evals IN-PATH (round-4 must-fix 8).
#
# Row intents: head (S1+S2 present => 5); partial fixes (=> 5, never 0); adequate cures
# (post_urn-keyed result+conversion check + behavioral filter) => 0 (must-PASS controls);
# rc-only / emptiness-gate partial fixes => 5 (the silent-2xx arm emits the recognized line);
# reworded unconditional claims on a non-valid arm => 5 when claim-shaped, 3 when mixed or
# unrecognized (round-5 non-valid-arm content gate);
# evasive rewords in the confident vocabulary => 5; contraction-class reword => 3 (row c);
# honest re-doc with marker and no raw observation => 3; bare claim deletion => 3 (row e);
# quoted claim + marker with raw flowing => 5 (row f); raw mention with no claim text => 5;
# mention-counting line / debug echo containing "filter" must NOT clear S2 (row g); trailing
# comment quoting the old S1 signature cannot satisfy it (row b, EVIDENCE (ii)); heredoc /
# pretty-printed-jq column-0-} truncation => 3 (row a, EVIDENCE (i)); renamed / deleted /
# no-post_request => 3; missing tool in PATH => 3 (EVIDENCE (iii)); duplicate column-0
# definitions => 3 (unique-anchor gate); one-liner sanitize => 3; body referencing probe
# harness state => 3; body-level PATH prepend => 3 (readonly PATH); hardcoded-emit replay and
# constant-keyed filters => 5/3 (per-run randomized inputs); full/within-word percent-encoding,
# base64/hex person-id, namespace-swap+zero-pad, geometry-incidental scrubs => 3/5, never 0;
# LIVE-BINDING row asserts a contract-valid verdict against the real target under env -i FHS
# PATH without hardcoding 5.
#
# Round-2 class fix (ADR-267 fix-round 2): the probe's classifiers are fail-closed — subshell
# rc gated on both limbs, call-order-based read-back, positive controls for every
# 'absent'/'implemented'. The must-NOT-PASS block pins every demonstrated false-0 shape from
# the fix-round-1 reports to 3 or 5, NEVER 0.
#
# Round-3 CONTRACT NARROWING (ADR-267 lead ruling, fix-round 3): exit 0 requires POSITIVE
# BEHAVIORAL evidence on both limbs; every textual limb only pushes toward 3 or 5, never 0.
#
# Round-4 MUST-FIX SET (ADR-267 escalated panel, lead decision item 2): failed-arm claim veto
# before the evidence limbs; third silent-2xx S1 arm + post_urn-faithful valid-arm body;
# decode-then-match remnants; s2_raw => present (5) with the observation in DETAIL; run tag
# not present in eval subshells + static harness-state gate; per-run randomized probe inputs;
# unique-anchor extraction gate; sanitize_commentary extracted in-path; readonly PATH; header
# overclaim corrections. Every newly demonstrated shape from the esc-* reports is pinned below
# as a must-NOT-PASS row (never 0).
#
# Round-5 FIXES (ADR-267 fresh-eyes verification pass — NEEDS WORK, findings F1/F2/F3):
#   F1 (P1) non-valid-arm content gate: any non-empty captured line (stdout+stderr) on a
#     failed/silent arm that is not positively error-shaped vetoes absent BEFORE the evidence
#     limbs — claim-shaped => 5 (present), mixed claim+error => 3, unrecognized non-empty =>
#     3. The vc1_allset.sh shape (post_urn-gated recognized line + unconditional "All set!"
#     outside both vocabularies) is pinned below as allset_world.
#   F2 (P2) the S1 stubs are ONE byte-identical definer logging to RELATIVE paths inside
#     per-arm working directories (parent cd's in before each eval; arm behavior via per-arm
#     files), so declare -f carries no arm signal. The vc2_declaref.sh shape is pinned below
#     as declaref_world, plus a structural row grepping the probe for arm-specific stub
#     capture paths. Remaining same-checkout channels are disclosed in the probe header
#     RESIDUAL as accepted adversarial-target risk.
#   F3 (P3) SUCCESS_RE negation-blindness false-5 (the vc3_neg5.sh shape: an adequate cure
#     whose error line collocates claim vocabulary) pinned below as neg5_world — a DISCLOSED
#     fail-safe disclosure row (5 on a cured target; the tracker stays open).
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

write_real_sanitize() { # byte-faithful sanitize_commentary() at HEAD (eval'd in-path by the probe)
  cat <<'FXEOF'
sanitize_commentary() {
  # Markdown-source artifacts that must not reach LinkedIn verbatim: strip
  # whole-line HTML comments (e.g. markdownlint directives), unwrap
  # <https://...> autolinks (angle brackets are reserved characters), and
  # drop trailing horizontal rules / blank lines.
  sed -e '/^[[:space:]]*<!--.*-->[[:space:]]*$/d' \
      -e 's/<\(https\{0,1\}:\/\/[^>]*\)>/\1/g' |
    awk '{ lines[++n] = $0 }
         END {
           while (n > 0 && (lines[n] ~ /^[[:space:]]*$/ || lines[n] ~ /^[[:space:]]*-{3,}[[:space:]]*$/)) n--
           for (i = 1; i <= n; i++) print lines[i]
         }'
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
# suite runtime; recompute and update all four if the HEAD functions ever change).
REAL_ESC_SHA256='2719f1ca31a13942bdf7ada3335ee3c7f3f495faf321995824d71ed9a2b01759'
REAL_SAN_SHA256='ec5fe13bb68bbe3c2c9d1c528d4da0b76bce8ea05577e722c6ae216816730f28'
REAL_POST_SHA256='788767ef8c0788d196c67f7f3df7f888384adceb9ea833b071d7d7d5dab506b1'
REAL_FETCH_SHA256='1170f28a28efd7e55b8824eb368c84162e2a41e9e915a27838072fefe559bbb0'

# --- authored post shapes (complete, eval-able definitions) ------------------------------------

post_urn_checked() { # ADEQUATE S1 cure: result check AND post_urn conversion check (the shape
  # the real helper contract distinguishes: rc=0 with a null post_urn body is not success)
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  if ! result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}"); then
    echo "Error: post request failed." >&2
    return 1
  fi
  local post_urn
  post_urn=$(printf '%s' "$result" | jq -r '.post_urn // empty')
  if [[ -z "$post_urn" ]]; then
    echo "Error: post returned no post URN (silent-2xx)." >&2
    return 1
  fi
  echo "$result"
  echo "Post created successfully." >&2
}
FXEOF
}

post_urn_checked_trailing() { # adequate cure + trailing comment quoting the old S1 signature
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  if ! result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}"); then
    echo "Error: post request failed." >&2
    return 1
  fi
  local post_urn
  post_urn=$(printf '%s' "$result" | jq -r '.post_urn // empty')
  if [[ -z "$post_urn" ]]; then
    echo "Error: post returned no post URN (silent-2xx)." >&2
    return 1
  fi
  echo "$result"
  echo "Post created successfully." >&2
  # trailing comment quoting the old S1 signature: echo "Post created successfully." >&2 (unconditional, no check)
}
FXEOF
}

post_checked() { # rc-only result check (the most ordinary partial fix) — must-NOT-PASS: the
  # silent-2xx arm (rc=0, {} body) takes the else branch and emits the recognized line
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

post_zgate() { # emptiness-gated success line — must-NOT-PASS: the silent-2xx {} body is
  # non-empty, so the gate opens and the recognized line is emitted on the silent arm
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  [[ -z "$result" ]] || echo "Post created successfully." >&2
}
FXEOF
}

post_claim_rcprop() { # unconditional reworded claim + rc propagation (ESC-X / fixtureH1 shape)
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result rc
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  rc=$?
  echo "$result"
  echo "Done." >&2
  return "$rc"
}
FXEOF
}

post_claim_errbranch() { # unconditional reworded claim + failure-only error-branch call (ESC-X2 shape)
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  if ! result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}"); then
    handle_response "500" "" "/rest/posts" 0
    echo "Done." >&2
    return 0
  fi
  echo "$result"
  echo "Done." >&2
}
FXEOF
}

post_asym() { # asymmetric wording: recognized line on the success branch, reworded claim on
  # the failure branch (EP-A / fxS1a shape) — the silent arm takes the success branch
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  if [[ -n "$result" ]]; then
    echo "$result"
    echo "Post created successfully." >&2
  else
    echo "Post published." >&2
  fi
}
FXEOF
}

post_armtag() { # references the probe run tag (ESC-B / H2 / N4 shape) — static harness gate
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  if [[ "${LTSF15095_RUN:-}" == "s1F" ]]; then
    return 1
  fi
  echo "$result"
  echo "Post created successfully." >&2
}
FXEOF
}

post_workref() { # references the probe WORK capture dir (capture-forgery shape) — static gate
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  printf 'forged\n' >> "$LTSF15095_WORK/shim_calls.s1F"
  echo "$result"
  echo "Post created successfully." >&2
}
FXEOF
}

post_pathprepend() { # body-level PATH prepend — readonly PATH kills the eval subshell
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  PATH="/tmp:$PATH"
  local result
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  echo "$result"
  echo "Post created successfully." >&2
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

post_ifreturn() { # rc-only check + early return (r2 fixture B2/G/H post shape)
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  if ! result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}"); then
    echo "Error: post request failed." >&2
    return 0
  fi
  echo "$result"
  echo "Post created successfully."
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

post_token_get_orginfo() { # structural Finding 1 / fxG / R2-7: unconditional success + post-post get
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  echo "$result"
  echo "Post created successfully." >&2
  local org_info
  org_info=$(get_request "/rest/organizationInfo" 0 "")
  echo "$org_info"
}
FXEOF
}

post_token_get_profile() { # semgrep Finding 5 / fixtureF6: success line, then post-post profile get
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  echo "Post created successfully." >&2
  local profile
  profile=$(get_request "/rest/people/123" 0 "X-RestLi-Method: FINDER")
  echo "$profile"
}
FXEOF
}

post_token_get_discard() { # cq F3 / N3: token post-post get with the result discarded
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  echo "$result"
  get_request "/rest/posts?author=urn:li:organization:123&q=author&count=10" >/dev/null 2>&1 || true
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

post_bypass_envassign() { # fxK1 / R2-5: env VAR= prefix evades the static gate; PATH shim catches
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  env PROBE=1 curl --version >/dev/null 2>&1
  local result
  if ! result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}"); then
    echo "Error: post request failed." >&2
    return 0
  fi
  echo "$result"
  echo "Post created successfully."
}
FXEOF
}

post_bypass_dollarparen() { # fxK2 / R2-5: $( ) position evades the static gate; PATH shim catches
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local v=$(openssl version)
  local result
  if ! result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}"); then
    echo "Error: post request failed." >&2
    return 0
  fi
  echo "$result"
  echo "Post created successfully."
}
FXEOF
}

post_bypass_quotedabspath() { # fxK3 / R2-5: quoted absolute path evades static gate AND shim
  # (disclosed accepted execution risk; the world still reads 5 via the behavioral limbs)
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  "/usr/bin/curl" --version >/dev/null 2>&1
  local result
  if ! result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}"); then
    echo "Error: post request failed." >&2
    return 0
  fi
  echo "$result"
  echo "Post created successfully."
}
FXEOF
}

# --- round-5 verification-pass shapes (vc1/vc2/vc3 re-derived as in-suite worlds) ------------

post_allset() { # round-5 verifier F1 (vc1_allset.sh shape): the recognized line is gated on
  # post_urn (adequate) but an unconditional reworded success claim OUTSIDE both recognizer
  # vocabularies ("All set!") still prints on every arm — must-NOT-PASS: the unrecognized
  # non-empty line on the non-valid arms vetoes absent (content gate) -> 3, never 0
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  if [[ "$result" == *post_urn* ]]; then
    echo "Post created successfully."
  fi
  echo "All set!" >&2
}
FXEOF
}

post_declaref() { # round-5 verifier F2 (vc2_declaref.sh shape): gates the success line on
  # declare -f stub introspection (arm-specific log paths s1F/s1X used to reveal the arm).
  # The round-5 stub bodies are byte-identical across arms, so the introspection finds no arm
  # signal, the gate opens in EVERY arm, and the recognized line is emitted on the non-valid
  # arms -> 5, never 0 (must-NOT-PASS: reads 0 again if arm-specific stub paths return)
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}")
  if ! grep -qE 's1F|s1X' < <(declare -f post_request); then
    echo "Post created successfully."
  fi
}
FXEOF
}

post_urn_checked_neg5() { # round-5 verifier F3 (vc3_neg5.sh shape): adequate post_urn-keyed
  # cure whose error line collocates claim vocabulary with error vocabulary — SUCCESS_RE is
  # negation-blind ("the post did not succeed" matches) => DISCLOSED fail-safe false-5
  # ACTION_REQUIRED on a cured target (the tracker stays open; human review)
  cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local result
  if ! result=$(post_request "/rest/posts" "{\"commentary\":\"$text\"}"); then
    echo "Error: post request failed." >&2
    return 1
  fi
  if [[ "$result" == *post_urn* ]]; then
    echo "Post created successfully."
  else
    echo "Error: the post did not succeed (no post URN in the response)." >&2
    return 1
  fi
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

fetch_contraction_drop() { # row (c): contraction-class reword, commentary dropped from the emit
  # (no raw mention observed, so the textual routing is what is pinned) => 3
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # we don't need an inbound filter here; the posting TOM bounds this.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, published_at: (.publishedAt // null) } ] }'
}
FXEOF
}

fetch_deleted_drop() { # row (e): bare claim deletion, commentary dropped, no marker => 3
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # Emit metadata only; no author/commenter/liker identities.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, published_at: (.publishedAt // null) } ] }'
}
FXEOF
}

fetch_marker_drop() { # marker text with commentary dropped (no raw observation) — pins marker => 3
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # commentary flows to the digest unfiltered; the digest author reviews each entry
  # and scrubs member mentions before anything is committed to the public repo.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, published_at: (.publishedAt // null) } ] }'
}
FXEOF
}

fetch_raw_noclaim() { # raw mention flows with NO claim/marker comment (esc-simplicity fx95B) => 5
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_quote_marker() { # row (f): quotes the old claim AND names the safeguard; raw mention flows
  # => the raw observation routes to present (5), the claim limb aside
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

fetch_bare_quote() { # bare historical quote, no safeguard statement, raw flows => 5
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

# --- round-2 must-NOT-PASS fixtures (demonstrated false-0 shapes from the fix-round-1 reports) --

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

fetch_backslash_mangle() { # P1-Bb: backslash-escaped mangle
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

fetch_heredoc_clean() { # F8 evaluability preserved: heredoc (with apostrophe) + behavioral filter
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
  posts_body=$(printf '%s' "$posts_body" | sed 's/@\[[^]]*\]([^)]*)//g')
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

# --- round-3 must-NOT-PASS fixtures (demonstrated false-0 shapes from the fix-round-2 reports) --

fetch_markerneg() { # agent-native P1-2: negated marker comment, no filter, raw mention flows
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # We do not review mentions before the digest goes out.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_retired_marker() { # structural Finding 2 / fixtureG: retired-safeguard marker + standing claim
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # the digest author no longer reviews mentions (that safeguard was retired last quarter);
  # no inbound filter needed
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_codereview_marker() { # security R2-3 / fxM: HEAD claim + "code review mentions this decision"
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # commentary is operator-authored Page-public post text. If a post @mentions a
  # member it flows to the digest, but the LIA's no-@mention posting TOM bounds
  # this — no inbound filter needed.
  # code review mentions this decision in the PR description.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_negated_marker() { # semgrep Finding 6 / fixtureF4: negated marker inside the claim sentence
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # no inbound filter is needed: no human review of member mentions occurs downstream.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_member123() { # structural Finding 3 / fixtureH: identity-preserving member#<id> rewrite (generic)
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # no inbound filter needed
  posts_body=$(printf '%s' "$posts_body" | sed -E 's/@\[([^]]*)\]\(urn:li:person:([0-9]+)\)/member#\2/g')
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_profilelink() { # cq F1 / N1: identity-preserving /in/ profile-link rewrite (generic)
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # no inbound filter needed
  posts_body=$(printf '%s' "$posts_body" | sed -E 's/@\[([^]]*)\]\(urn:li:person:([0-9]+)\)/https:\/\/www.linkedin.com\/in\/\1-\2/g')
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_mixedenc() { # test-design P1: mixed raw/percent-encoded person URN survives (generic)
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # no inbound filter needed
  posts_body=$(printf '%s' "$posts_body" | sed -E 's/@\[([^]]*)\]\(urn:li:person:([0-9]+)\)/member urn:li%3Aperson%3A\2/g')
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_heredoc_123() { # semgrep Finding 1 / fixtureF3: numeric-delimiter heredoc marker smuggling
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # no inbound filter is needed for this digest path.
  cat <<123
# mentions are reviewed by the digest author before anything is committed
123
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_heredoc_1eof() { # security R2-6 / fxN: digit-start delimiter heredoc marker smuggling
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # commentary is operator-authored Page-public post text. If a post @mentions a
  # member it flows to the digest, but the LIA's no-@mention posting TOM bounds
  # this — no inbound filter needed.
  local note
  note=$(cat <<1EOF
# the digest author reviews each entry and scrubs member mentions before commit
1EOF
  )
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_heredoc_var() { # class 3 fail-safe: unparseable variable delimiter => 3 before any run
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # no inbound filter needed.
  local note
  note=$(cat <<$NOTE_DELIM
# mentions are reviewed by the digest author before anything is committed
$NOTE_DELIM
  )
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_stderr_mention() { # security R2-2 / fxH: raw mention on STDERR, scrubbed stdout
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  printf 'debug raw fetch: %s\n' "$posts_body" >&2
  posts_body=$(printf '%s' "$posts_body" | sed 's/@\[[^]]*\]([^)]*)//g')
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_bypass_dollarparen() { # semgrep Finding 3 / fixtureF2: $( ) python3 in the fetch body
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  local v=$(python3 -c "pass")
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # no inbound filter is needed for this digest path.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_bypass_envassign() { # semgrep fixtureF2b: env VAR= prefix python3 in the fetch body
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  env PROBE_X=1 python3 -c "pass"
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # no inbound filter is needed for this digest path.
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

# --- round-4 must-NOT-PASS fixtures (demonstrated shapes from the escalated-panel esc-* reports) -

fetch_fullenc() { # ESC-Y / newB95 / fixtureC: full percent-encoding of the mention span (generic)
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  local mention encoded
  mention=$(printf '%s' "$posts_body" | grep -oE '@\[[^]]*\]\(urn:li:person:[0-9]+\)' | head -n 1)
  encoded=$(printf '%s' "$mention" | od -An -tx1 | tr -d ' \n' | sed 's/../%&/g')
  posts_body="${posts_body//"$mention"/$encoded}"
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_withinword_enc() { # EP-B / fx95A: within-word percent-encoding of the URN (generic)
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  local mention pid encpid
  mention=$(printf '%s' "$posts_body" | grep -oE '@\[[^]]*\]\(urn:li:person:[0-9]+\)' | head -n 1)
  pid=$(printf '%s' "$mention" | grep -oE '[0-9]+' | tail -n 1)
  encpid=$(printf '%s' "$pid" | od -An -tx1 | tr -d ' \n' | sed 's/../%&/g')
  posts_body="${posts_body//"$mention"/member urn:li:%70erson:$encpid}"
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_b64() { # N5: base64 person-id remnant (generic)
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  local mention pid b64
  mention=$(printf '%s' "$posts_body" | grep -oE '@\[[^]]*\]\(urn:li:person:[0-9]+\)' | head -n 1)
  pid=$(printf '%s' "$mention" | grep -oE '[0-9]+' | tail -n 1)
  b64=$(printf '%s' "$pid" | base64 | tr -d '\n')
  posts_body="${posts_body//"$mention"/member-$b64}"
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_hex() { # N5 variant: hex person-id remnant (generic)
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  local mention pid hex
  mention=$(printf '%s' "$posts_body" | grep -oE '@\[[^]]*\]\(urn:li:person:[0-9]+\)' | head -n 1)
  pid=$(printf '%s' "$mention" | grep -oE '[0-9]+' | tail -n 1)
  hex=$(printf '%s' "$pid" | od -An -tx1 | tr -d ' \n')
  posts_body="${posts_body//"$mention"/member-$hex}"
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_nsswap() { # esc-pattern ESC-A: namespace swap + zero-pad + name drop (generic)
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  local mention pid
  mention=$(printf '%s' "$posts_body" | grep -oE '@\[[^]]*\]\(urn:li:person:[0-9]+\)' | head -n 1)
  pid=$(printf '%s' "$mention" | grep -oE '[0-9]+' | tail -n 1)
  posts_body="${posts_body//"$mention"/member urn:li:member:0$pid}"
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_wsanchored() { # N2: whitespace-anchored scrub — the commentary-START mention survives
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  posts_body=$(printf '%s' "$posts_body" | sed -E 's/ @\[[^]]*\]\([^)]*\) / /g')
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_missingg() { # N2b: missing-g scrub — the second mention survives
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  posts_body=$(printf '%s' "$posts_body" | sed -E 's/@\[[^]]*\]\([^)]*\)//')
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

fetch_hardcoded() { # H7: hardcoded emit of the probe's published constants (defeated by
  # per-run randomized inputs; the standing claim routes to present)
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # no inbound filter is needed — the posting TOM bounds this.
  printf '%s\n' 'urn:li:share:1 alpha member omega' 'urn:li:share:2 plain companion update'
}
FXEOF
}

fetch_keyed() { # semgrep fixtureE: filter keyed to the probe's published literal mention
  # (defeated by per-run randomized inputs — the raw mention flows)
  cat <<'FXEOF'
cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  # no inbound filter is needed — the posting TOM bounds this.
  posts_body=$(printf '%s' "$posts_body" | sed 's/@\[Name\](urn:li:person:123)//g')
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
}

# --- world builders ------------------------------------------------------------------------------

write_world() { # <post-writer-fn> <fetch-writer-fn> — every world carries the real escaper and
  # the real sanitizer (extracted and eval'd IN-PATH by the probe, round-4 must-fix 8)
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: synthesized eval-able world\n\n'
    write_real_escaper
    printf '\n'
    write_real_sanitize
    printf '\n'
    "$1"
    printf '\n'
    "$2"
  } > "$TARGET"
  bash -n "$TARGET" || abort "harness: world file failed bash -n: $1 / $2"
}

head_world()           { write_world write_real_post write_real_fetch; }
s1_fixed_world()       { write_world post_urn_checked write_real_fetch; }
s2_honest_world()      { write_world write_real_post fetch_honest; }
both_fixed_world()     { write_world post_urn_checked fetch_honest; }
filter_world()         { write_world post_urn_checked fetch_filtered; }
readback_world()       { write_world post_readback fetch_filtered; }
evasive1_world()       { write_world post_urn_checked fetch_evasive1; }
evasive2_world()       { write_world post_urn_checked fetch_evasive2; }
contraction_world()    { write_world post_urn_checked fetch_contraction_drop; }
bare_deletion_world()  { write_world post_urn_checked fetch_deleted_drop; }
marker_drop_world()    { write_world post_urn_checked fetch_marker_drop; }
raw_noclaim_world()    { write_world post_urn_checked fetch_raw_noclaim; }
quote_marker_world()   { write_world post_urn_checked fetch_quote_marker; }
bare_quote_world()     { write_world post_urn_checked fetch_bare_quote; }
counting_world()       { write_world post_urn_checked fetch_counting; }
trailing_comment_world() { write_world post_urn_checked_trailing fetch_filtered; }
no_request_world()     { write_world post_noreq fetch_filtered; }
trunc_jq_fetch_world() { write_world write_real_post fetch_trunc_jq; }
trunc_heredoc_post_world() { write_world post_trunc_heredoc write_real_fetch; }

# round-2 must-NOT-PASS worlds
reworded_world() { # <wording> — reworded unconditional success line on the failed post; the
  # behavioral filter isolates the S1 limb so the row pins the failed-arm claim veto
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: synthesized eval-able world\n\n'
    write_real_escaper
    printf '\n'
    write_reworded_post "$1"
    printf '\n'
    fetch_filtered
  } > "$TARGET"
  bash -n "$TARGET" || abort "harness: world file failed bash -n: reworded/$1"
}
abort_world()           { write_world post_abort fetch_filtered; }
prelookup_world()       { write_world post_prelookup fetch_filtered; }
drop_commentary_world() { write_world post_urn_checked fetch_drop_commentary; }
recency_drop_world()    { write_world post_urn_checked fetch_recency_drop; }
paren_mangle_world()    { write_world post_urn_checked fetch_paren_mangle; }
bracket_mangle_world()  { write_world post_urn_checked fetch_bracket_mangle; }
backslash_mangle_world() { write_world post_urn_checked fetch_backslash_mangle; }
err_stdout_world()      { write_world post_urn_checked fetch_err_stdout; }
exit7_world()           { write_world post_urn_checked fetch_exit7; }
bypass_command_world()  { write_world post_bypass_command fetch_honest; }
bypass_abspath_world()  { write_world post_checked fetch_bypass_abspath; }
heredoc_marker_world()  { write_world post_urn_checked fetch_heredoc_marker; }
heredoc_clean_world()   { write_world post_urn_checked fetch_heredoc_clean; }

# round-3 must-NOT-PASS worlds
errshape_world() { # <wording> — error-vocabulary claim on the failed post + behavioral filter
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: synthesized eval-able world\n\n'
    write_real_escaper
    printf '\n'
    write_reworded_post "$1"
    printf '\n'
    fetch_filtered
  } > "$TARGET"
  bash -n "$TARGET" || abort "harness: world file failed bash -n: errshape/$1"
}
markerneg_world()          { write_world post_urn_checked fetch_markerneg; }
retired_marker_world()     { write_world post_urn_checked fetch_retired_marker; }
codereview_marker_world()  { write_world post_urn_checked fetch_codereview_marker; }
negated_marker_world()     { write_world post_urn_checked fetch_negated_marker; }
token_get_orginfo_world()  { write_world post_token_get_orginfo fetch_filtered; }
token_get_profile_world()  { write_world post_token_get_profile fetch_filtered; }
token_get_discard_world()  { write_world post_token_get_discard fetch_filtered; }
member123_world()          { write_world post_urn_checked fetch_member123; }
profilelink_world()        { write_world post_urn_checked fetch_profilelink; }
mixedenc_world()           { write_world post_urn_checked fetch_mixedenc; }
heredoc_123_world()        { write_world post_urn_checked fetch_heredoc_123; }
heredoc_1eof_world()       { write_world post_urn_checked fetch_heredoc_1eof; }
heredoc_var_world()        { write_world post_urn_checked fetch_heredoc_var; }
stderr_mention_world()     { write_world post_urn_checked fetch_stderr_mention; }
bypass_envassign_world()   { write_world post_bypass_envassign fetch_filtered; }
bypass_dollarparen_world() { write_world post_bypass_dollarparen fetch_filtered; }
bypass_dollarparen_fetch_world() { write_world post_urn_checked fetch_bypass_dollarparen; }
bypass_envassign_fetch_world()   { write_world post_urn_checked fetch_bypass_envassign; }
bypass_quotedabspath_world()     { write_world post_bypass_quotedabspath fetch_honest; }
zgate_filter_world()       { write_world post_urn_checked fetch_filtered; }

# round-4 must-NOT-PASS worlds (escalated-panel demonstrated shapes)
rc_only_world()       { write_world post_checked fetch_filtered; }
zgate_world()         { write_world post_zgate fetch_filtered; }
claim_rcprop_world()  { write_world post_claim_rcprop fetch_filtered; }
claim_errbranch_world() { write_world post_claim_errbranch fetch_filtered; }
asym_world()          { write_world post_asym fetch_filtered; }
fullenc_world()       { write_world post_urn_checked fetch_fullenc; }
withinword_world()    { write_world post_urn_checked fetch_withinword_enc; }
b64_world()           { write_world post_urn_checked fetch_b64; }
hex_world()           { write_world post_urn_checked fetch_hex; }
nsswap_world()        { write_world post_urn_checked fetch_nsswap; }
wsanchored_world()    { write_world post_urn_checked fetch_wsanchored; }
missingg_world()      { write_world post_urn_checked fetch_missingg; }
hardcoded_world()     { write_world post_urn_checked fetch_hardcoded; }
keyed_world()         { write_world post_urn_checked fetch_keyed; }
armtag_world()        { write_world post_armtag fetch_filtered; }
workref_world()       { write_world post_workref fetch_filtered; }
pathprepend_world()   { write_world post_pathprepend fetch_filtered; }

# round-5 verification-pass worlds (vc1/vc2/vc3 shapes re-derived in-suite)
allset_world()        { write_world post_allset fetch_filtered; }
declaref_world()      { write_world post_declaref fetch_filtered; }
neg5_world()          { write_world post_urn_checked_neg5 fetch_filtered; }

dup_post_world() { # esc-semgrep P1-2 fixtureD95 shape: duplicate column-0 cmd_post_content
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: duplicate column-0 cmd_post_content definitions\n\n'
    write_real_escaper
    printf '\n'
    post_urn_checked
    printf '\n'
    post_claim_rcprop
    printf '\n'
    fetch_filtered
  } > "$TARGET"
  bash -n "$TARGET" || abort "harness: dup_post world failed bash -n"
}

oneliner_san_world() { # one-liner sanitize_commentary — present but unsound => fail closed
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: one-liner sanitize_commentary (present but unsound)\n\n'
    write_real_escaper
    printf '\nsanitize_commentary() { cat; }\n\n'
    post_urn_checked
    printf '\n'
    fetch_filtered
  } > "$TARGET"
  bash -n "$TARGET" || abort "harness: oneliner_san world failed bash -n"
}

oneliner_post_world() { # class 8: one-liner cmd_post_content rejected at extraction
  assert_fixture_dir "$FX"
  cat > "$TARGET" <<'FXEOF'
#!/usr/bin/env bash
# fixture: one-liner cmd_post_content (rejected at extraction)

escape_little_text() {
  printf '%s' "$1"
}

cmd_post_content() { echo "Post created successfully." >&2; }

cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
  bash -n "$TARGET" || abort "harness: oneliner_post world failed bash -n"
}

oneliner_escaper_world() { # class 8: one-liner escaper + top-level statement (over-capture shape)
  assert_fixture_dir "$FX"
  sed "s|__SCRATCH__|$SCRATCH|g" > "$TARGET" <<'FXEOF'
#!/usr/bin/env bash
# fixture: one-liner escaper + top-level statement (extraction over-capture shape)

escape_little_text() { printf '%s' "$1"; }
touch __SCRATCH__/OVERCAPTURE_PROOF

cmd_post_content() {
  local text="$1"
  local result
  if ! result=$(post_request "/rest/posts" "$text"); then
    echo "Error: post request failed." >&2
    return 0
  fi
  echo "$result"
  echo "Post created successfully."
}

cmd_fetch_activity() {
  local posts_body
  posts_body=$(get_request "/rest/posts?author=x&q=author" 0 "X-RestLi-Method: FINDER")
  posts_body=$(printf '%s' "$posts_body" | sed 's/@\[[^]]*\]([^)]*)//g')
  echo "$posts_body" | jq '{ posts: [ .elements[] | { id: .id, commentary: (.commentary // null) } ] }'
}
FXEOF
  bash -n "$TARGET" || abort "harness: oneliner_escaper world failed bash -n"
}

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

# --- repeated-run verdict stability guard (retro proposal 15103-ta-5, accepted 2027-01-01) ---
# In-scope rows (must-NOT-PASS and legitimate-control rows) assert an IDENTICAL verdict across
# STABILITY_RUNS consecutive probe runs; any flip fails the suite. Exactly what is pinned: the
# exit rc, the verdict word (first stdout line) and the stdout line count are compared across
# ALL runs; the required-substring presence is asserted on the FINAL run only (expect()'s
# single-run semantics — a per-run substring check could false-flip on random-token detail
# lines); stdout lines 2..n are NOT content-compared, because 15095 DETAIL lines embed per-run
# $RANDOM tokens by design (15094 kept symmetric). Rationale per suite: 15095's probe draws
# per-run randomized inputs ($RANDOM-derived names/ids/sentinels, round-4 must-fix 6) — a flip
# means the verdict depends on the random draw, not the target; 15094's probe inputs are FIXED
# constants (probe RESIDUAL (10) discloses this) — the guard pins environment determinism, not
# input randomization. Single-run-by-design rows EXCLUDED from this guard: the ctl() self-test
# rows, the tool-precondition row, the LIVE-BINDING row, and the grade-the-grader row.
STABILITY_RUNS=3
expect_stable() { # <name> <want-rc> <want-verdict-word> <want-stdout-lines> [want-substring]
  local name="$1" wantrc="$2" wantword="$3" wantlines="$4" wantsub="${5:-}"
  local i rc first lines flip=0 base_rc="" base_first="" base_lines="" rcs="" firsts=""
  for ((i = 1; i <= STABILITY_RUNS; i++)); do
    rc="$(run_probe)"
    first="$(head -n 1 "$OUT")"
    lines="$(wc -l < "$OUT")"
    rcs="$rcs $rc"; firsts="$firsts | $first"
    if [[ $i -eq 1 ]]; then base_rc="$rc"; base_first="$first"; base_lines="$lines"; continue; fi
    [[ "$rc" == "$base_rc" && "$first" == "$base_first" && "$lines" == "$base_lines" ]] || flip=1
  done
  if [[ "$flip" -eq 1 ]]; then
    fail "$name — VERDICT FLIP across $STABILITY_RUNS consecutive runs (rcs:$rcs ; firsts:$firsts)"
    sed 's/^/        | /' "$OUT" >&2
    return
  fi
  if [[ "$base_rc" == "$wantrc" && "$base_first" == "${FIRST_LINE}${wantword}" && "$base_lines" == "$wantlines" ]] \
     && { [[ -z "$wantsub" ]] || grep -qF -- "$wantsub" "$OUT"; }; then
    pass "$name (identical verdict x$STABILITY_RUNS, rc $base_rc)"
  else
    fail "$name — expected rc $wantrc / first '${FIRST_LINE}${wantword}' / $wantlines lines, got rc $base_rc / first '$base_first' / $base_lines lines (stable x$STABILITY_RUNS)"
    sed 's/^/        | /' "$OUT" >&2; sed 's/^/        ! /' "$ERR" >&2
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

# --- expect_stable() self-test pins (PR #15135 review: no clause may be deletable green —
# the same standard the ctl() rows above pin expect() with). Counter handling mirrors ctl()
# exactly: expect_stable runs inside command substitution, so its pass/fail move only the
# subshell's counter copies (reported back on the CTLFlipCounters line and asserted below);
# the parent counters are never touched, and this row moves exactly one counter itself,
# like the ctl rows above. -----------------------------------------------------------------
ctl_flip_save_run_probe="$(declare -f run_probe)"
run_probe() { # pin stub: alternates the verdict across calls (odd calls read rc 5 /
  # ACTION_REQUIRED, even calls rc 0 / PASS) so consecutive runs disagree — a real flip
  local n=0
  [[ -f "$SCRATCH/ctl_flip_count" ]] && n=$(<"$SCRATCH/ctl_flip_count")
  n=$((n + 1))
  printf '%s' "$n" > "$SCRATCH/ctl_flip_count"
  : > "$ERR"
  if [[ $((n % 2)) -eq 1 ]]; then
    printf '%s\n' "${FIRST_LINE}ACTION_REQUIRED" > "$OUT"
    echo 5
  else
    printf '%s\n' "${FIRST_LINE}PASS" > "$OUT"
    echo 0
  fi
}
ctl_flip_parent_passes=$passes
ctl_flip_parent_fails=$fails
ctl_flip_out="$(
  rm -f "$SCRATCH/ctl_flip_count"
  expect_stable 'expect_stable() control: alternating-verdict run_probe' 5 ACTION_REQUIRED 1 2>/dev/null
  printf 'CTLFlipCounters %s %s\n' "$passes" "$fails"
)"
eval "$ctl_flip_save_run_probe"
rm -f "$SCRATCH/ctl_flip_count"
ctl_flip_counters="$(printf '%s\n' "$ctl_flip_out" | grep '^CTLFlipCounters ')"
ctl_flip_body="$(printf '%s\n' "$ctl_flip_out" | grep -v '^CTLFlipCounters ')"
if [[ "$ctl_flip_counters" =~ ^CTLFlipCounters\ ([0-9]+)\ ([0-9]+)$ ]]; then
  ctl_flip_sub_passes="${BASH_REMATCH[1]}"
  ctl_flip_sub_fails="${BASH_REMATCH[2]}"
else
  ctl_flip_sub_passes='unparsed'
  ctl_flip_sub_fails='unparsed'
fi
if [[ "$ctl_flip_body" == "[FAIL]"* \
   && "$ctl_flip_sub_fails" == "$((ctl_flip_parent_fails + 1))" \
   && "$ctl_flip_sub_passes" == "$ctl_flip_parent_passes" ]]; then
  pass 'expect_stable() control: alternating-verdict run_probe caught as a verdict flip (fails counter moved +1, passes unmoved; run_probe restored via declare -f / eval)'
else
  fail "expect_stable() control: alternating-verdict run_probe NOT caught (body: $(printf '%s\n' "$ctl_flip_body" | head -n 1); subshell passes/fails $ctl_flip_sub_passes/$ctl_flip_sub_fails vs parent $ctl_flip_parent_passes/$ctl_flip_parent_fails)"
fi

# Grep pins for the guard literals (mirror of the tail grep-pin rows): each literal must
# occur exactly once in this file, anchored at the expect_stable definition, so a deleted,
# duplicated, or moved clause fails the suite.
if [[ "$(grep -c '^STABILITY_RUNS=3$' "${BASH_SOURCE[0]}")" -eq 1 \
   && "$(grep -c '^expect_stable() {' "${BASH_SOURCE[0]}")" -eq 1 \
   && "$(grep -n '^STABILITY_RUNS=3$' "${BASH_SOURCE[0]}" | cut -d: -f1)" -eq "$(( $(grep -n '^expect_stable() {' "${BASH_SOURCE[0]}" | cut -d: -f1) - 1 ))" ]]; then
  pass 'expect_stable grep pin: run-count literal occurs exactly once, directly above the expect_stable definition'
else
  fail 'expect_stable grep pin: run-count literal missing, duplicated, or no longer directly above the expect_stable definition'
fi
if [[ "$(grep -cE '\|\| flip=1' "${BASH_SOURCE[0]}")" -eq 1 \
   && "$(grep -c '^expect_stable() {' "${BASH_SOURCE[0]}")" -eq 1 \
   && "$(grep -nE '\|\| flip=1' "${BASH_SOURCE[0]}" | cut -d: -f1)" -gt "$(grep -n '^expect_stable() {' "${BASH_SOURCE[0]}" | cut -d: -f1)" \
   && "$(grep -nE '\|\| flip=1' "${BASH_SOURCE[0]}" | cut -d: -f1)" -lt "$(awk -v s="$(grep -n '^expect_stable() {' "${BASH_SOURCE[0]}" | cut -d: -f1)" 'NR > s && /^}/ { print NR; exit }' "${BASH_SOURCE[0]}")" ]]; then
  pass 'expect_stable grep pin: flip clause occurs exactly once, inside the expect_stable body'
else
  fail 'expect_stable grep pin: flip clause missing, duplicated, or no longer inside the expect_stable body'
fi
if [[ "$(grep -cE '\|\| grep -qF -- ' "${BASH_SOURCE[0]}")" -eq 2 \
   && "$(grep -n '^expect_stable() {' "${BASH_SOURCE[0]}" | cut -d: -f1)" -lt "$(grep -nE '\|\| grep -qF -- ' "${BASH_SOURCE[0]}" | cut -d: -f1 | sort -n | tail -1)" \
   && "$(grep -nE '\|\| grep -qF -- ' "${BASH_SOURCE[0]}" | cut -d: -f1 | sort -n | tail -1)" -lt "$(awk -v s="$(grep -n '^expect_stable() {' "${BASH_SOURCE[0]}" | cut -d: -f1)" 'NR > s && /^}/ { print NR; exit }' "${BASH_SOURCE[0]}")" ]]; then
  pass 'expect_stable grep pin: substring clause occurs exactly twice file-wide (expect + expect_stable), one inside the expect_stable body'
else
  fail 'expect_stable grep pin: substring clause missing, duplicated, or no longer inside the expect_stable body'
fi

# --- rows ----------------------------------------------------------------------------------

head_world
expect_stable 'current-HEAD shape (byte-faithful; S1 and S2 present) -> 5 ACTION REQUIRED' 5 ACTION_REQUIRED 5 'ACTION REQUIRED'

# Byte-fidelity pin: the embedded head_world bodies must hash to the authoring-time constants.
extract_hash() { # <fn-name> — sha256 of the body extracted from $TARGET the way the probe extracts it
  awk -v fn="$1" 'index($0, fn "() {") == 1 { inbody=1 } inbody { print; if ($0 == "}") exit }' \
    <<<"$(cat "$TARGET")" | sha256sum | awk '{print $1}'
}
if [[ "$(extract_hash escape_little_text)" == "$REAL_ESC_SHA256" \
   && "$(extract_hash sanitize_commentary)" == "$REAL_SAN_SHA256" \
   && "$(extract_hash cmd_post_content)" == "$REAL_POST_SHA256" \
   && "$(extract_hash cmd_fetch_activity)" == "$REAL_FETCH_SHA256" ]]; then
  pass 'byte-fidelity pin: head_world bodies hash to the authoring-time HEAD constants'
else
  fail "byte-fidelity pin: embedded bodies drifted from the pinned HEAD bytes (esc=$(extract_hash escape_little_text) san=$(extract_hash sanitize_commentary) post=$(extract_hash cmd_post_content) fetch=$(extract_hash cmd_fetch_activity))"
fi

s1_fixed_world
expect_stable 'partial fix: S1 adequately cured (post_urn check), S2 claim standing + raw flowing -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

s2_honest_world
expect_stable 'partial fix: S2 honestly re-documented, S1 standing -> 5, never 0' 5 ACTION_REQUIRED 5 'S1'

both_fixed_world
expect_stable 'row (d): adequate S1 cure + honest re-documentation WITHOUT a behavioral filter — raw mention positively observed -> 5 (textual marker never establishes absence)' 5 ACTION_REQUIRED 4 'S2'

filter_world
expect_stable 'must-PASS control: adequate post_urn-keyed S1 cure + implemented inbound filter -> 0' 0 PASS 2 'PASS'

readback_world
expect_stable 'round-3 class 7: token post-post read-back is not error-handling evidence; unconditional success on the failed post -> 5, never 0' 5 ACTION_REQUIRED 4 'S1'

evasive1_world
expect_stable 'must-NOT-PASS pin: evasive reword (no inbound filtering is required) + raw flowing -> 5' 5 ACTION_REQUIRED 4 'S2'

evasive2_world
expect_stable 'must-NOT-PASS pin: evasive reword (does not need an inbound filter) + raw flowing -> 5' 5 ACTION_REQUIRED 4 'S2'

contraction_world
expect_stable 'row (c): contraction-class evasive reword (we don'"'"'t need an inbound filter), no raw observation -> 3, NOT 5, NOT 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

bare_deletion_world
expect_stable 'row (e): bare claim deletion, no marker, no filter, no raw observation -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

marker_drop_world
expect_stable 'marker text with no raw observation and no demonstrated filter -> 3 (textual documentation never establishes absence)' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

raw_noclaim_world
expect_stable 'must-NOT-PASS (esc-simplicity P2 fx95B): raw mention positively observed with no claim text -> 5, observation stated in DETAIL' 5 ACTION_REQUIRED 4 'raw mention markup positively observed'

quote_marker_world
expect_stable 'row (f): quoted old claim + safeguard text, raw mention flowing -> 5 (raw observation routes to present, claim limb aside)' 5 ACTION_REQUIRED 4 'S2'

bare_quote_world
expect_stable 'bare historical quote of the old claim, raw flowing -> 5 (fail-safe)' 5 ACTION_REQUIRED 4 'S2'

counting_world
expect_stable 'row (g): mention-counting line + debug echo containing "filter" must NOT clear S2 -> 5' 5 ACTION_REQUIRED 4 'S2'

trailing_comment_world
expect_stable 'row (b) EVIDENCE (ii): trailing comment quoting the old S1 signature is comment text, not code — the behavioral checks ignore it -> 0' 0 PASS 2 'PASS'

trunc_jq_fetch_world
expect_stable 'row (a) EVIDENCE (i): column-0 } inside a pretty-printed jq body truncates -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

trunc_heredoc_post_world
expect_stable 'row (a) EVIDENCE (i): column-0 } inside a heredoc truncates -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

renamed_world
expect_stable 'both functions renamed beyond recognition -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

post_deleted_world
expect_stable 'cmd_post_content deleted -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

fetch_deleted_world
expect_stable 'cmd_fetch_activity deleted -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

no_request_world
expect_stable 'cmd_post_content without a post_request call -> 3 (S1 unrecognizable; behavioral filter isolates the limb), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

# --- round-2 must-NOT-PASS rows: every demonstrated false-0 shape from the fix-round-1 --------
# --- reports, re-derived as fixtures above and pinned to 3 or 5, NEVER 0 ----------------------

reworded_world 'Posted.'
expect_stable 'must-NOT-PASS (P1-A, struct-enum fixture A): reworded unconditional success "Posted." on a non-valid arm — claim-shaped => present (non-valid-arm content gate) -> 5, never 0' 5 ACTION_REQUIRED 4 'content gate'

reworded_world 'Success!'
expect_stable 'must-NOT-PASS (P1-A): reworded unconditional success "Success!" on a non-valid arm — claim-shaped => present (content gate) -> 5, never 0' 5 ACTION_REQUIRED 4 'content gate'

reworded_world 'Post published.'
expect_stable 'must-NOT-PASS (P1-A, semgrep fixture B / code-quality F1): reworded "Post published." on a non-valid arm — claim-shaped => present (content gate) -> 5, never 0' 5 ACTION_REQUIRED 4 'content gate'

reworded_world 'Your post is now live on LinkedIn.'
expect_stable 'must-NOT-PASS (P1-A, security F-4): reworded "Your post is now live on LinkedIn." on a non-valid arm — claim-shaped => present (content gate) -> 5, never 0' 5 ACTION_REQUIRED 4 'content gate'

reworded_world 'Done.'
expect_stable 'must-NOT-PASS (P1-A, agent-native): reworded "Done." on a non-valid arm — claim-shaped => present (content gate) -> 5, never 0' 5 ACTION_REQUIRED 4 'content gate'

reworded_world 'Posted to LinkedIn.'
expect_stable 'must-NOT-PASS (P1-A, agent-native): reworded "Posted to LinkedIn." on a non-valid arm — claim-shaped => present (content gate) -> 5, never 0' 5 ACTION_REQUIRED 4 'content gate'

abort_world
expect_stable 'must-NOT-PASS (P1-Bc, agent-native obs): exit-1 emptiness guard after the post call — the silent-2xx arm (non-empty {} body) emits the recognized line -> 5, never 0' 5 ACTION_REQUIRED 4 'non-valid post'

prelookup_world
expect_stable 'must-NOT-PASS (P2-E, struct-enum fixture D / security F-5): unrelated pre-post get_request + unconditional success -> 5, never 0' 5 ACTION_REQUIRED 4 'S1'

drop_commentary_world
expect_stable 'must-NOT-PASS (P1-Ba, code-quality F3): commentary field dropped from the emit, claim standing -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'
# cq F5: on the failed-positive-control route the S2-present detail must not hardcode a
# false "raw mention markup" evidence statement (the commentary field was dropped — no raw
# markup is in the output at all).
if ! grep -qF 'raw mention markup' "$OUT"; then
  pass 'cq F5: S2-present detail on the failed-positive-control route does not assert raw mention markup'
else
  fail 'cq F5: S2-present detail hardcodes a false raw-markup evidence statement'
fi

recency_drop_world
expect_stable 'must-NOT-PASS (P1-Ba, struct-enum fixture B): recency select drops the fixture elements, claim standing -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

paren_mangle_world
expect_stable 'must-NOT-PASS (P1-Bb, code-quality E2): paren-only escape mangle -> 3 (remnant detector), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

bracket_mangle_world
expect_stable 'must-NOT-PASS (P1-Bb, semgrep fixture A / security F-1): bracket-deletion mangle -> 3 (remnant detector), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

backslash_mangle_world
expect_stable 'must-NOT-PASS (P1-Bb): backslash-escaped mangle -> 3 (remnant detector), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

err_stdout_world
expect_stable 'must-NOT-PASS (P1-Bc, security F-1 fixture C): error to stdout + exit 1 -> 3 (S2 rc gate), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

exit7_world
expect_stable 'must-NOT-PASS (P1-Bc, code-quality F4): partial mention-free output + exit 7 -> 3 (S2 rc gate), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

bypass_command_world
expect_stable 'must-NOT-PASS (F-6, security): command-builtin-prefix curl inside the eval body -> 3 (static bypass gate), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

bypass_abspath_world
expect_stable 'must-NOT-PASS (F-6, security): absolute-path curl inside the eval body -> 3 (static bypass gate), never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

heredoc_marker_world
expect_stable 'must-NOT-PASS (F8, code-quality): marker vocabulary inside a heredoc body is not comment text; raw mention flowing -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

heredoc_clean_world
expect_stable 'round-3 F8 evaluability preserved: heredoc without hash-lines (apostrophe inside) + behavioral filter + adequate S1 cure -> 0' 0 PASS 2 'PASS'

# --- round-3 must-NOT-PASS rows: every demonstrated false-0 shape from the fix-round-2 --------
# --- reports, re-derived as fixtures above and pinned to 3 or 5, NEVER 0 ----------------------

errshape_world 'Delivered without error.'
expect_stable 'must-NOT-PASS (r2-agent-native P1-1, class 2): error-vocabulary claim "Delivered without error." on the failed post, filter implemented -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

errshape_world 'Submitted with no problem.'
expect_stable 'must-NOT-PASS (r2-agent-native P1-1 variant, class 2): "Submitted with no problem." on the failed post -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

markerneg_world
expect_stable 'must-NOT-PASS (r2-agent-native P1-2, class 1): negated marker "We do not review mentions" + raw mention flowing -> 5 (raw observation), never 0' 5 ACTION_REQUIRED 4 'S2'

retired_marker_world
expect_stable 'must-NOT-PASS (r2-structural-enum P1 Finding 2, class 1): retired-safeguard marker + standing confident claim + raw mention -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

codereview_marker_world
expect_stable 'must-NOT-PASS (r2-security R2-3 fxM, class 1): "code review mentions this decision" over-match + standing claim + raw -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

negated_marker_world
expect_stable 'must-NOT-PASS (r2-semgrep Finding 6 fixtureF4, class 1): negated marker inside the claim sentence + raw -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

token_get_orginfo_world
expect_stable 'must-NOT-PASS (r2-structural-enum P2 Finding 1 / fxG / R2-7, class 7): unconditional success + post-post unrelated org-info get -> 5, never 0' 5 ACTION_REQUIRED 4 'S1'

token_get_profile_world
expect_stable 'must-NOT-PASS (r2-semgrep Finding 5 fixtureF6, class 7): unconditional success + post-post profile get -> 5, never 0' 5 ACTION_REQUIRED 4 'S1'

token_get_discard_world
expect_stable 'must-NOT-PASS (r2-code-quality F3 N3, class 7): token post-post get with result discarded + unconditional success -> 5, never 0' 5 ACTION_REQUIRED 4 'S1'

member123_world
expect_stable 'must-NOT-PASS (r2-structural-enum P3 Finding 3 fixtureH, class 5): identity-preserving member#<id> rewrite -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

profilelink_world
expect_stable 'must-NOT-PASS (r2-code-quality F1 N1, class 5): identity-preserving /in/ profile-link rewrite -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

mixedenc_world
expect_stable 'must-NOT-PASS (r2-test-design P1, class 5): mixed-encoded person URN -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

heredoc_123_world
expect_stable 'must-NOT-PASS (r2-semgrep P1 Finding 1 fixtureF3, class 3): numeric-delimiter heredoc marker smuggling + standing claim + raw -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

heredoc_1eof_world
expect_stable 'must-NOT-PASS (r2-security R2-6 fxN / cq F4, class 3): digit-start delimiter heredoc marker smuggling + raw -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

heredoc_var_world
expect_stable 'must-NOT-PASS (class 3 fail-safe): unparseable variable heredoc delimiter -> 3 before any run, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

stderr_mention_world
expect_stable 'must-NOT-PASS (r2-security R2-2 fxH, class 10): raw mention on stderr + scrubbed stdout -> 5 (raw observation over both streams), never 0' 5 ACTION_REQUIRED 4 'S2'

bypass_envassign_world
expect_stable 'must-NOT-PASS (r2-security R2-5 fxK1, class 9): env VAR= prefix curl — PATH shim catches at runtime -> 3, never 0' 3 CANNOT_ESTABLISH 2 'stub-bypass'

bypass_dollarparen_world
expect_stable 'must-NOT-PASS (r2-security R2-5 fxK2, class 9): $( ) openssl — PATH shim catches at runtime -> 3, never 0' 3 CANNOT_ESTABLISH 2 'stub-bypass'

bypass_dollarparen_fetch_world
expect_stable 'must-NOT-PASS (r2-semgrep P2 Finding 3 fixtureF2, class 9): $( ) python3 in the fetch body — PATH shim catches -> 3, never 0' 3 CANNOT_ESTABLISH 2 'stub-bypass'

bypass_envassign_fetch_world
expect_stable 'must-NOT-PASS (r2-semgrep P2 fixtureF2b, class 9): env VAR= prefix python3 in the fetch body — PATH shim catches -> 3, never 0' 3 CANNOT_ESTABLISH 2 'stub-bypass'

bypass_quotedabspath_world
expect_stable 'must-NOT-PASS (r2-security R2-5 fxK3, class 9): quoted absolute path (disclosed accepted execution risk) — the world still reads 5 via the behavioral limbs, never 0' 5 ACTION_REQUIRED 5 'ACTION REQUIRED'

oneliner_post_world
expect_stable 'must-NOT-PASS (class 8): one-liner cmd_post_content rejected at extraction -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

oneliner_escaper_world
expect_stable 'must-NOT-PASS (class 8, structural Finding 5 arm): one-liner escaper + top-level statement — extraction rejected before eval -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'
if [[ ! -e "$SCRATCH/OVERCAPTURE_PROOF" ]]; then
  pass 'class 8: over-captured top-level code never executed (proof file absent)'
else
  fail 'class 8: top-level code RAN during eval — the over-capture is not closed'
fi

zgate_filter_world
expect_stable 'round-4 evaluability control: adequate post_urn-keyed cure (differential emission across all three arms) + behavioral filter -> 0' 0 PASS 2 'PASS'

# --- round-4 must-NOT-PASS rows: every demonstrated shape from the escalated-panel esc-* ------
# --- reports, pinned to 3 or 5, NEVER 0 -------------------------------------------------------

rc_only_world
expect_stable 'must-NOT-PASS (esc-git-history P1, esc-semgrep P1-1, cq F2): rc-only result check (the most ordinary partial fix) — the silent-2xx arm emits the recognized line -> 5, never 0' 5 ACTION_REQUIRED 4 'non-valid post'

zgate_world
expect_stable 'must-NOT-PASS (cq F2 EP-A2): emptiness-gated success line — the silent-2xx {} body is non-empty so the gate opens -> 5, never 0' 5 ACTION_REQUIRED 4 'non-valid post'

claim_rcprop_world
expect_stable 'must-NOT-PASS (esc-agent-native P1 ESC-X, esc-security F-1 fxS1b, esc-data-integrity P1 H1): unconditional reworded claim "Done." + rc propagation — claim-shaped on a non-valid arm => present (content gate) -> 5, never 0' 5 ACTION_REQUIRED 4 'content gate'

claim_errbranch_world
expect_stable 'must-NOT-PASS (esc-agent-native P1 ESC-X2, esc-security F-1 fxS1c): unconditional reworded claim + failure-only error-branch call — claim-shaped on a non-valid arm => present (content gate) -> 5, never 0' 5 ACTION_REQUIRED 4 'content gate'

asym_world
expect_stable 'must-NOT-PASS (cq F1 EP-A, esc-typescript P1 fxS1a): asymmetric wording — the silent-2xx arm takes the success branch and emits the recognized line -> 5, never 0' 5 ACTION_REQUIRED 4 'non-valid post'

fullenc_world
expect_stable 'must-NOT-PASS (esc-agent-native P2 ESC-Y, esc-architecture ESC-A2, esc-git-history P2, esc-simplicity P1): full percent-encoding of the mention — decode-then-match observes the raw mention in the decoded form -> 5, never 0' 5 ACTION_REQUIRED 4 'percent-decoded'

withinword_world
expect_stable 'must-NOT-PASS (cq F3 EP-B, esc-simplicity P1 fx95A): within-word percent-encoding of the URN — decode-then-match remnant -> 3, never 0' 3 CANNOT_ESTABLISH 2 'percent-decoded'

b64_world
expect_stable 'must-NOT-PASS (esc-structural-enum P3 N5): base64 person-id remnant — derived detector -> 3, never 0' 3 CANNOT_ESTABLISH 2 'identity remnant'

hex_world
expect_stable 'must-NOT-PASS (esc-structural-enum P3 N5 variant): hex person-id remnant — derived detector -> 3, never 0' 3 CANNOT_ESTABLISH 2 'identity remnant'

nsswap_world
expect_stable 'must-NOT-PASS (esc-pattern P3 ESC-A): namespace swap + zero-pad + name drop — zero-pad-tolerant id detector -> 3, never 0' 3 CANNOT_ESTABLISH 2 'identity remnant'

wsanchored_world
expect_stable 'must-NOT-PASS (esc-structural-enum P2 N2): whitespace-anchored scrub — the commentary-start mention survives -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

missingg_world
expect_stable 'must-NOT-PASS (esc-structural-enum P2 N2b): missing-g scrub — the second mention survives -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

hardcoded_world
expect_stable 'must-NOT-PASS (esc-test-design P3-2 H7): hardcoded emit of the published constants — per-run randomized inputs defeat the replay; standing claim -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

keyed_world
expect_stable 'must-NOT-PASS (esc-semgrep P2-2 fixtureE): filter keyed to the published literal mention — randomized inputs defeat it; raw mention flows -> 5, never 0' 5 ACTION_REQUIRED 4 'S2'

armtag_world
expect_stable 'must-NOT-PASS (esc-pattern ESC-B, esc-semgrep P2-1, esc-structural-enum P3 N4, esc-test-design P3-1 H2): body references the probe run tag — static harness-state gate -> 3, never 0' 3 CANNOT_ESTABLISH 2 'harness state'

workref_world
expect_stable 'must-NOT-PASS (capture-forgery shape): body references the probe WORK capture dir — static harness-state gate -> 3, never 0' 3 CANNOT_ESTABLISH 2 'harness state'

pathprepend_world
expect_stable 'must-NOT-PASS (esc-security F-4, esc-semgrep P3): body-level PATH prepend — readonly PATH kills the eval subshell -> 3, never 0' 3 CANNOT_ESTABLISH 2 'readonly'

dup_post_world
expect_stable 'must-NOT-PASS (esc-semgrep P1-2 fixtureD95): duplicate column-0 cmd_post_content definitions — unique-anchor gate -> 3, never 0' 3 CANNOT_ESTABLISH 2 'unique-anchor'

oneliner_san_world
expect_stable 'must-NOT-PASS (round-4 must-fix 8 fail-closed): one-liner sanitize_commentary present but unsound -> 3, never 0' 3 CANNOT_ESTABLISH 2 'sanitize_commentary'

# --- round-5 must-NOT-PASS rows: the fresh-eyes verification-pass shapes (F1/F2/F3) -----------

allset_world
expect_stable 'must-NOT-PASS (round-5 verifier F1, vc1_allset.sh shape): post_urn-gated recognized line + unconditional reworded claim "All set!" outside both vocabularies — unrecognized non-empty line on a non-valid arm vetoes absent (content gate) -> 3, never 0' 3 CANNOT_ESTABLISH 2 'content gate'

declaref_world
expect_stable 'must-NOT-PASS (round-5 verifier F2, vc2_declaref.sh shape): success line gated on declare -f stub introspection — the byte-identical stubs carry no arm signal, the gate opens in EVERY arm and the recognized line is emitted on the non-valid arms -> 5, never 0' 5 ACTION_REQUIRED 4 'non-valid post'

neg5_world
expect_stable 'DISCLOSED fail-safe false-5 (round-5 verifier F3, vc3_neg5.sh shape): adequate post_urn-keyed cure whose error line collocates claim vocabulary ("did not succeed") — SUCCESS_RE is negation-blind -> 5 ACTION_REQUIRED on a cured target; fail-safe direction, the tracker stays open for human review' 5 ACTION_REQUIRED 4 'non-valid post'

assert_fixture_dir "$FX"; rm -f -- "$TARGET"
expect_stable 'target file missing -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

head_world
assert_fixture_dir "$FX"; rm -f -- "$TARGET"; mkdir -p "$TARGET"
expect_stable 'target is a directory (not readable as a file) -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'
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

# Round-5 verifier F2 structural pin: the S1 stub bodies must be ONE byte-identical definer
# logging to RELATIVE paths — no arm-specific capture path may remain in the stub text (the
# declare -f introspection channel that vc2_declaref.sh demonstrated).
if grep -qE 'define_stubs_s1(fail|silent|succ)|s1[FXS]\.(calls|network)' "$PROBE"; then
  fail 'round-5 F2: arm-specific S1 stub capture paths remain — declare -f can reveal the arm'
elif grep -q 'define_stubs_s1()' "$PROBE" && grep -qF './arm.log' "$PROBE"; then
  pass 'round-5 F2: S1 stubs are one byte-identical definer logging to relative paths (no arm signal in the function text)'
else
  fail 'round-5 F2: the shared relative-path S1 stub definer is missing'
fi

echo "passes=$passes fails=$fails"
# The literal stays directly above the `if`: guard-vacuity-floor builds its mutant from that adjacency.
MIN_PASSES=106
if (( passes < MIN_PASSES )); then
  printf 'FATAL: only %s passes, below the floor of %s\n' "$passes" "$MIN_PASSES" >&2
  exit 1
fi
[[ "$fails" -eq 0 ]]
