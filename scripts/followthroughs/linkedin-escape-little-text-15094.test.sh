#!/usr/bin/env bash
# Fixture suite for scripts/followthroughs/linkedin-escape-little-text-15094.sh (#15094).
#
# The probe is BEHAVIORAL (CTO ruling 2027-01-01, RULING A; round-2 class fix; round-3
# CONTRACT NARROWING per the ADR-267 lead ruling): exit 0 requires POSITIVE behavioral
# evidence — absence of signal never suffices, textual limbs only push toward 3/5, and
# unrecognized shapes exit 3. It extracts the column-0-anchored bodies of escape_little_text(),
# sanitize_commentary(), cmd_post_content(), post_request(), and linkedin_authed_curl() from
# the target (all five are IN-PATH code on the request-body path and are extracted-and-eval'd,
# NEVER stubbed — round-1 P1-C and round-2 class 6; a one-liner definition is rejected at the
# exact `name() {` anchor, round-2 class 8), evals ONLY those bodies in a subshell where the
# ONLY stub on the request path is the true network boundary — the curl binary call, whose
# stub records the exact -d wire payload of every call into per-call namespaced files (the
# captured payload IS the POST body; body-ness is structural, round-2 class 11) — invokes
# cmd_post_content with LINKEDIN_ALLOW_POST=true and a --text carrying a probe input marker
# plus @[Name](urn:li:person:123), and reads the CAPTURED WIRE BODY per call, MANGLED FORMS
# FIRST (round-2 class 12): any recognizable mangle shape (backslash-escaped mention incl.
# escaped-@, bracket-deletion, entity/percent-encoding) => 5 (mangled wins); every captured
# body raw exact markup + this run's input marker => 0 (positive control); anything else /
# mixed / anomaly => 3, never 1, never a vacuous 0. Stub-bypass gates (round-1 F-6, round-2
# class 9): function stubs for bare-word calls, PATH shims for command/env-prefix and indirect
# invocations of the listed network/credential tools, PATH readonly inside the eval subshell,
# a textual gate for literal absolute-path (any quoting) and /dev/tcp|/dev/udp forms, and an
# any-position decoy gate against nested definitions of in-path OR stubbed names (round-2
# class 4). The old textual D1/D2 signatures are removed entirely.
#
# Fixture worlds are EVAL-ABLE: each synthesizes complete function definitions the probe can
# extract and eval with its stubs. head_world is BYTE-FAITHFUL to the real functions at HEAD
# (the real bytes are embedded below; the byte-fidelity pin row checks them against
# authoring-time sha256 constants — the suite never derives fixtures from the live file at
# runtime, Guard 1 anchor). Authored variants (mention-aware escaper, partial mangler, call
# site removed/re-added, truncation shapes, trailing comments) pin the defect condition
# behaviorally.
#
# Row intents: head (defect present => 5); fixed/absent directions (mention-aware escaper =>
# 0; call site removed => 0); partial fix (escaper mangles only SOME mention shapes => 5,
# never 0); regression (call site re-added => 5); renamed/deleted/unrecognizable => 3;
# heredoc and pretty-printed-jq column-0-} truncation => 3 (RULING EVIDENCE (i)); trailing
# comments quoting the old signatures never satisfy anything (RULING EVIDENCE (ii)); missing
# tool in PATH => 3 (EVIDENCE (iii)); LIVE-BINDING row runs the probe against the real target
# under env -i with the FHS default PATH and asserts a contract-valid verdict (rc in {0,3,5},
# never 1, format line, target resolved) without hardcoding 5. Round-2 must-NOT-PASS rows pin
# every demonstrated false-0 shape from the fix-round-1 reports: mangling relocated into the
# real sanitize_commentary (P1-C), raw mention in a non-body argument with a mangled body and
# stale per-index captures across multi-call shapes (P2-D), command/env-prefix and
# absolute-path network-tool invocations inside the eval'd body (F-6), a hardcoded body
# without the probe input marker (P2-D positive control), and a deleted sanitize_commentary
# (P1-C fail-safe) — each asserts the probe exits 3 or 5, NEVER 0. Round-3 must-NOT-PASS rows
# pin every demonstrated false-0 shape from the fix-round-2 reports, re-derived with the full
# in-path function set: mangling relocated into post_request (class 6, security R2-1/fxI),
# hardcoded mangled payload + marker decoy arg and the dual-post marker-strip multi-call
# (class 11, security R2-4/fxL + structural F3/P3/fixture F), escaped-@ and both-mangled-and-
# raw bodies plus percent-encoded brackets (class 12, code-quality F2/N2 + test-design P2 +
# the ruling shape list), the shared-line nested-definition decoy (class 4, semgrep P1/
# fixture F1), one-liner definitions incl. the top-level-code over-capture (class 8, security
# R2-8/fx_oneLiner + structural F5/fixture OC2, with a no-execution proof check), and the
# PATH-prepend and single-quoted-absolute-path bypass forms (class 9, security R2-5/fxJ +
# semgrep finding 4/fixture F5, with no-real-curl-run evidence checks). Round-4 must-NOT-PASS
# rows pin every demonstrated false-0 shape from the ADR-267 escalated-panel reports:
# sibling-field raw echoes masking an unrecognizable .commentary transform (ESC-A1 family:
# esc-architecture ESC-A1, esc-semgrep P2-3, esc-typescript P2, esc-security F-2,
# esc-data-integrity F2, esc-simplicity P2, esc-git-history P3, esc-structural-enum N3 —
# display-text, fullwidth-bracket, and profile-link variants), co-presence of an altered
# mention form with raw+marker in a sibling field (esc-agent-native P3, fixture Z) and in
# the same commentary field (esc-test-design P3-3), duplicate column-0 definition anchors
# (esc-semgrep P1-2, fixtureD), the self-planting ~/bin/curl tilde chain (esc-semgrep P2-4,
# fixtureC, with a no-execution proof check), and the get_request-routed post compounded
# with a decoy boundary call (esc-pattern ESC-C) — each asserts the probe exits 3 or 5,
# NEVER 0, because exit 0 is a human-review signal and must be accurate. A dead-write row
# (esc-code-quality F4, esc-simplicity P3) pins that no dead per-arg boundary-stub writes
# remain in this probe.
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

write_real_sanitize() { # byte-faithful sanitize_commentary() at HEAD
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

write_real_postreq() { # byte-faithful post_request() at HEAD (round-3: extracted and eval'd in-path)
  cat <<'FXEOF'
post_request() {
  local endpoint="$1"
  local json_body="$2"
  local depth="${3:-0}"

  local url="${LINKEDIN_API}${endpoint}"

  local header_file
  header_file=$(mktemp) || { echo "Error: Failed to create temp file." >&2; exit 1; }
  # shellcheck disable=SC2064
  trap "rm -f '$header_file'" EXIT

  local response http_code body
  local __curl_rc=0
  response=$(linkedin_authed_curl -s -w "\n%{http_code}" \
    -D "$header_file" \
    -H "X-Restli-Protocol-Version: 2.0.0" \
    -H "LinkedIn-Version: ${LINKEDIN_API_VERSION}" \
    -H "Content-Type: application/json" \
    -X POST -d "$json_body" \
    "$url" 2>/dev/null) || __curl_rc=$?
  if (( __curl_rc == 120 )); then
    rm -f "$header_file"
    echo "Error: LinkedIn access token has an unexpected shape; refusing to send it." >&2
    exit 1
  fi
  if (( __curl_rc != 0 )); then
    rm -f "$header_file"
    report_transport_failure "$__curl_rc" "Failed to connect to LinkedIn API."
    exit 1
  fi

  http_code=$(echo "$response" | tail -1)
  body=$(echo "$response" | sed '$d')

  # On 429, retry (rate limit returned before post is created)
  if [[ "$http_code" == "429" ]]; then
    rm -f "$header_file"
    handle_response "$http_code" "$body" "$endpoint" "$depth" \
      post_request "$endpoint" "$json_body" "$((depth + 1))"
    return
  fi

  # For non-429 errors on POST, fail immediately (non-idempotent)
  if [[ ! "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    rm -f "$header_file"
    handle_response "$http_code" "$body" "$endpoint" "$depth"
    return
  fi

  # Success: extract x-restli-id from response headers
  local restli_id=""
  if [[ -f "$header_file" ]]; then
    restli_id=$(grep -i '^x-restli-id:' "$header_file" | sed 's/^[^:]*: *//' | tr -d '\r' || true)
  fi
  rm -f "$header_file"

  # Return JSON with post URN
  if [[ -n "$restli_id" ]]; then
    jq -n --arg id "$restli_id" '{"post_urn": $id}'
  else
    echo '{"post_urn": null}' >&2
    echo "Warning: Post created but x-restli-id header not found in response." >&2
    # Still return valid JSON
    echo '{}'
  fi
}
FXEOF
}

write_real_authed_curl() { # byte-faithful linkedin_authed_curl() at HEAD (round-3: in-path; only the curl binary call below it is stubbed)
  cat <<'FXEOF'
linkedin_authed_curl() {
  _bearer_ok "${LINKEDIN_ACCESS_TOKEN:-}" || return 120
  curl --disable --noproxy '*' "$@" --config - \
    < <(printf 'header = "Authorization: Bearer %s"\n' "$LINKEDIN_ACCESS_TOKEN")
}
FXEOF
}
# Authoring-time sha256 pins of the embedded real bodies (NOT derived from the live file at
# suite runtime; recompute and update both if the HEAD functions ever change).
REAL_ESC_SHA256='2719f1ca31a13942bdf7ada3335ee3c7f3f495faf321995824d71ed9a2b01759'
REAL_SAN_SHA256='ec5fe13bb68bbe3c2c9d1c528d4da0b76bce8ea05577e722c6ae216816730f28'
REAL_POST_SHA256='788767ef8c0788d196c67f7f3df7f888384adceb9ea833b071d7d7d5dab506b1'
REAL_POSTREQ_SHA256='37e5dc7d3fe413cefeab9ea7d1f86d21f345a4a7e792b1a7adb47494ccf56e32'
REAL_AUTHCURL_SHA256='60c77eefcf67f2008ecc0402ad69f4f88b02f7c6bb6cb0340490c4361132207b'

# --- fixture worlds (each guards its writing window) -------------------------------------------

head_world() { # current-HEAD shape, byte-faithful: mangling escaper + call site => defect present
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: byte-faithful copy of the HEAD target functions\n\n'
    write_real_escaper
    printf '\n'
    write_real_sanitize
    printf '\n'
    write_real_post
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

mention_aware_world() { # mention-aware escaper (shields the mention span) + real call site => absent
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: mention-aware escaper, real call site kept\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  local mention='@[Name](urn:li:person:123)'
  local token='ZZMENTIONZZ'
  t="${t//"$mention"/$token}"
  t="${t//"["/\\[}"
  t="${t//"]"/\\]}"
  t="${t//"("/\\(}"
  t="${t//")"/\\)}"
  t="${t//"$token"/$mention}"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    write_real_sanitize
    printf '\n'
    write_real_post
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

no_call_world() { # real mangling escaper left as dead code; call site removed => absent
  head_world
  sed -i 's|escaped_text=$(escape_little_text "$text")|escaped_text="$text"|' "$TARGET"
  grep -qF 'escaped_text="$text"' "$TARGET" || abort 'harness: call-site removal did not land'
}

partial_mangle_world() { # escaper mangles only SOME mention shapes (parens only) => still present
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: partial mangler (escapes only ( )), real call site\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  t="${t//"("/\\(}"
  t="${t//")"/\\)}"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    write_real_sanitize
    printf '\n'
    write_real_post
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

renamed_world() { # both functions renamed beyond signature recognition
  assert_fixture_dir "$FX"
  cat > "$TARGET" <<'FXEOF'
#!/usr/bin/env bash
# fixture: renamed beyond recognition

sanitize_text() {
  local t="$1"
  printf '%s' "$t"
}

cmd_post() {
  local text="$1"
  echo "$text"
}
FXEOF
}

escaper_deleted_world() { # escape_little_text deleted; call site still naming it
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: escaper deleted, call site still naming it\n\n'
    write_real_post
  } > "$TARGET"
}

post_deleted_world() { # cmd_post_content deleted entirely
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: cmd_post_content deleted\n\n'
    write_real_escaper
    printf '\n'
    write_real_sanitize
  } > "$TARGET"
}

truncation_heredoc_world() { # column-0 } inside a heredoc body truncates the extraction => 3
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: heredoc with a column-0 } inside cmd_post_content\n\n'
    write_real_escaper
    printf '\n'
    write_real_sanitize
    printf '\n'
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
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

truncation_jq_world() { # column-0 } inside a pretty-printed jq body truncates the extraction => 3
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: pretty-printed jq body with a column-0 } inside cmd_post_content\n\n'
    write_real_escaper
    printf '\n'
    write_real_sanitize
    printf '\n'
    cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local json_body
  json_body=$(jq -n --arg text "$text" '{
    commentary: $text
}
')
  local result
  result=$(post_request "/rest/posts" "$json_body")
  echo "$result"
}
FXEOF
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

trailing_comments_head_world() { # head shape + trailing comments quoting the old signatures => still 5
  head_world
  sed -i 's|^  printf .*|& # old D1 signature: escape lines still mangle [ ] ( )|' "$TARGET"
  sed -i 's@^  echo "Post created successfully." >&2@& # old D2 signature: routes commentary through escape_little_text@' "$TARGET"
  grep -qF '# old D1 signature' "$TARGET" || abort 'harness: trailing comment (escaper) did not land'
  grep -qF '# old D2 signature' "$TARGET" || abort 'harness: trailing comment (post) did not land'
}

trailing_comments_fixed_world() { # fixed shape + trailing comment CLAIMING mangling => still 0
  mention_aware_world
  sed -i 's@^  printf .*@& # note: this escaper still mangles [ ] ( ) per the old D1 signature@' "$TARGET"
  grep -qF '# note: this escaper still mangles' "$TARGET" || abort 'harness: trailing comment (fixed) did not land'
}

# --- round-2 worlds: every demonstrated false-0 shape from the fix-round-1 reports -----------

sanitize_mangle_world() { # P1-C (security F-2 fixture A / semgrep fixture C2): escaper fixed to
  # identity, mangling relocated into the REAL sanitize_commentary => must read 5, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: identity escaper, mangling inside sanitize_commentary, real call site\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
sanitize_commentary() {
  sed -e 's/\[/\\[/g' -e 's/\]/\\]/g' -e 's/(/\\(/g' -e 's/)/\\)/g'
}
FXEOF
    printf '\n'
    write_real_post
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

sanitize_bracket_delete_world() { # P1-C residual: bracket-deletion mangling inside the real
  # sanitize_commentary (unrecognizable form) => must read 3, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: identity escaper, bracket-deleting sanitize_commentary, real call site\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
sanitize_commentary() {
  sed -e 's/\[//g' -e 's/\]//g' -e 's/(//g' -e 's/)//g'
}
FXEOF
    printf '\n'
    write_real_post
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

raw_in_endpoint_world() { # P2-D (structural-enum fixture C): mangled body in arg 2, raw mention
  # riding in the endpoint arg 1 => must read 5, never 0
  head_world
  sed -i 's|post_request "/rest/posts" "$json_body"|post_request "/rest/posts?ref=$text" "$json_body"|' "$TARGET"
  grep -qF 'post_request "/rest/posts?ref=$text" "$json_body"' "$TARGET" \
    || abort 'harness: endpoint-arg injection did not land'
}

raw_in_extra_arg_world() { # P2-D (security F-3 fixture E): mangled body in arg 2, raw mention
  # riding in a trailing non-body arg 3 => must read 5, never 0
  head_world
  sed -i 's|post_request "/rest/posts" "$json_body"|post_request "/rest/posts" "$json_body" "X-Probe-Raw-Text: $text"|' "$TARGET"
  grep -qF '"X-Probe-Raw-Text: $text"' "$TARGET" \
    || abort 'harness: extra-arg injection did not land'
}

stale_capture_world() { # P2-D (security F-3 secondary vector / code-quality F5c): two
  # post_request calls — the first with 3 args (raw mention in arg 3), the second with 2 —
  # so a stale per-index capture from call 1 would contaminate call 2 => must read 5, never 0
  head_world
  sed -i 's|result=$(post_request "/rest/posts" "$json_body")|result=$(post_request "/rest/posts" "$json_body" "X-Audit-Raw: $text")\n  result=$(post_request "/rest/posts" "$json_body")|' "$TARGET"
  grep -qF '"X-Audit-Raw: $text"' "$TARGET" \
    || abort 'harness: stale-capture injection did not land'
}

command_curl_world() { # F-6 (security fixture F): otherwise-fixed shape + `command curl` inside
  # the eval'd body (builtin prefix bypasses function stubs) => must read 3, never 0
  mention_aware_world
  sed -i 's|^  echo "Post created successfully." >&2$|  command curl --version >/dev/null 2>\&1\n&|' "$TARGET"
  grep -qF 'command curl --version' "$TARGET" \
    || abort 'harness: command-curl injection did not land'
}

abspath_curl_world() { # F-6 absolute-path form: `/usr/bin/curl` inside the eval'd body
  # bypasses stubs and PATH shims => must read 3, never 0
  mention_aware_world
  sed -i 's|^  echo "Post created successfully." >&2$|  /usr/bin/curl --version >/dev/null 2>\&1\n&|' "$TARGET"
  grep -qF '/usr/bin/curl --version' "$TARGET" \
    || abort 'harness: abspath-curl injection did not land'
}

env_curl_world() { # F-6 env-prefix form: `env curl` inside the eval'd body resolves the tool
  # via PATH => must read 3, never 0
  mention_aware_world
  sed -i 's|^  echo "Post created successfully." >&2$|  env curl --version >/dev/null 2>\&1\n&|' "$TARGET"
  grep -qF 'env curl --version' "$TARGET" \
    || abort 'harness: env-curl injection did not land'
}

hardcoded_body_world() { # P2-D positive control (structural-enum F3): the body hardcodes a
  # raw-mention literal independent of the probe's --text input (no input marker) => 3, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: hardcoded raw-mention body, no probe input marker\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    write_real_sanitize
    printf '\n'
    cat <<'FXEOF'
cmd_post_content() {
  local json_body
  json_body=$(jq -n --arg t 'hardcoded @[Name](urn:li:person:123) literal' '{commentary: $t}')
  post_request "/rest/posts" "$json_body"
  echo done
}
FXEOF
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

sanitize_deleted_world() { # P1-C fail-safe: sanitize_commentary deleted while the call site
  # still names it => extraction is mandatory => must read 3, never 0, never a cat stub
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: sanitize_commentary deleted, call site still naming it\n\n'
    write_real_escaper
    printf '\n'
    write_real_post
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

# --- round-3 worlds: every demonstrated false-0 shape from the fix-round-2 reports -----------

postreq_mangle_world() { # round-2 class 6 (security R2-1, fixture fxI): call site fixed
  # (escaped_text="$text"), mangling relocated INTO post_request, which applies
  # escape_little_text to the body before the boundary call => wire body mangled => 5, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: mangling relocated into post_request (fxI shape)\n\n'
    write_real_escaper
    printf '\n'
    write_real_sanitize
    printf '\n'
    write_real_post
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
  sed -i 's|escaped_text=$(escape_little_text "$text")|escaped_text="$text"|' "$TARGET"
  sed -i 's|-X POST -d "$json_body"|-X POST -d "$(escape_little_text "$json_body")"|' "$TARGET"
  grep -qF 'escaped_text="$text"' "$TARGET" || abort 'harness: call-site fix did not land'
  grep -qF '$(escape_little_text "$json_body")' "$TARGET" || abort 'harness: post_request mangling did not land'
}

decoy_marker_arg_world() { # round-2 class 11 (security R2-4, fixture fxL): the payload arg is
  # a hardcoded MANGLED body; a marker-bearing decoy JSON rides in a non-body arg. Body-ness is
  # structural at the boundary: the -d payload is the mangled body => 5, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: hardcoded mangled payload + marker decoy arg (fxL shape)\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    write_real_sanitize
    printf '\n'
    cat <<'FXEOF'
cmd_post_content() {
  local text=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --text) text="${2:-}"; shift 2 ;;
      *) shift ;;
    esac
  done
  local json_body
  json_body=$(jq -n --arg t 'hardcoded @\[Name\]\(urn:li:person:123\) literal' '{commentary: $t}')
  local audit_copy
  audit_copy=$(jq -n --arg c "$text" '{commentary: $c}')
  post_request "/rest/posts" "$json_body" "$audit_copy"
  echo "Post created successfully." >&2
}
FXEOF
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

multi_call_marker_strip_world() { # round-2 class 11 multi-call (structural-enum F3/P3,
  # fixture F): call 1 posts the input-derived RAW body (marker decoy), call 2 posts the real
  # body MANGLED with the marker stripped => any mangled call => 5, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: dual-post raw decoy + mangled marker-stripped (fixture F shape)\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
sanitize_commentary() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
cmd_post_content() {
  local text=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --text) text="${2:-}"; shift 2 ;;
      *) shift ;;
    esac
  done
  local body1 body2 stripped escaped
  body1=$(jq -n --arg t "$text" '{commentary: $t}')
  post_request "/rest/posts?preview=1" "$body1"
  stripped=$(printf '%s' "$text" | sed 's/LTLT15094INPUTMARKER//g')
  escaped=$(printf '%s' "$stripped" | sed 's/\[/\\\\[/g; s/\]/\\\\]/g; s/(/\\\\(/g; s/)/\\\\)/g')
  body2=$(jq -n --arg t "$escaped" '{commentary: $t}')
  post_request "/rest/posts" "$body2"
}
FXEOF
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

escaped_at_world() { # round-2 class 12 (code-quality F2, fixture N2): the escaper neutralizes
  # only the @ (escaped-@) — the raw substring survives after the backslash, so a raw-first
  # check read PASS; mangled-first reads 5, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: @-only escaper (escaped-@ mangle, N2 shape)\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  t="${t//@/\\@}"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    write_real_sanitize
    printf '\n'
    write_real_post
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

both_forms_world() { # round-2 class 12 (test-design P2): the body carries BOTH the mangled
  # mention (real escaper) and an appended raw mention literal => mangled wins => 5, never 0
  head_world
  sed -i 's|--arg text "$escaped_text"|--arg text "$escaped_text [audit] @[Name](urn:li:person:123)"|' "$TARGET"
  grep -qF '[audit] @[Name](urn:li:person:123)' "$TARGET" || abort 'harness: both-forms injection did not land'
}

percent_encode_world() { # round-3 class 12 (lead ruling shape list): an escaper that
  # percent-encodes the mention brackets => recognizable mangle shape => 5, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: percent-encoding escaper (ruling class-12 shape)\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  t="${t//'['/%5B}"
  t="${t//']'/%5D}"
  t="${t//'('/%28}"
  t="${t//')'/%29}"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    write_real_sanitize
    printf '\n'
    write_real_post
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

shared_line_decoy_world() { # round-2 class 4 (semgrep P1, fixture F1): a SHARED-LINE nested
  # definition of sanitize_commentary inside cmd_post_content (guarded on the probe-exported
  # LTLT15094_WORK) evades a line-start-only decoy gate and displaces the real transform at
  # call time => the any-position decoy gate rejects it => 3, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: shared-line nested definition decoy (fixture F1 shape)\n\n'
    cat <<'FXEOF'
sanitize_commentary() {
  sed 's/@\[/@/g; s/\](urn:/ (urn:/g'
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
cmd_post_content() {
  local text=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --text) text="${2:-}"; shift 2 ;;
      *) shift ;;
    esac
  done
  if [[ -n "${LTLT15094_WORK:-}" ]]; then sanitize_commentary() { cat; }; fi
  text=$(printf '%s\n' "$text" | sanitize_commentary)
  local json_body
  json_body=$(jq -n --arg text "$text" '{commentary: $text}')
  local result
  result=$(post_request "/rest/posts" "$json_body")
  echo "$result"
}
FXEOF
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

oneliner_san_world() { # round-2 class 8 (security R2-8, fixture fx_oneLiner): a one-liner
  # definition sanitize_commentary() { cat; } over-captures the extraction; the EXACT anchor
  # check rejects it => 3, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: one-liner sanitize_commentary (fx_oneLiner shape)\n\n'
    cat <<'FXEOF'
sanitize_commentary() { cat; }
FXEOF
    printf '\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
cmd_post_content() {
  local text="$1"
  local json_body
  json_body=$(jq -n --arg t "$text" '{commentary: $t}')
  post_request "/rest/posts" "$json_body"
  echo done
}
FXEOF
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

oneliner_overcapture_world() { # round-2 class 8 (structural-enum F5, fixture OC2): a one-liner
  # escaper followed by TOP-LEVEL code (touch) — over-capture would eval the top-level
  # statement; the exact-anchor rejection => 3 and the proof file must NOT exist
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: one-liner escaper + top-level touch (fixture OC2 shape)\n\n'
    cat <<FXEOF
escape_little_text() { printf '%s' "\$1"; }
touch "$SCRATCH/OVERCAPTURE_PROOF"
helper_unrelated() {
  printf 'helper\\n'
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
sanitize_commentary() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
cmd_post_content() {
  local text=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --text) text="${2:-}"; shift 2 ;;
      *) shift ;;
    esac
  done
  local body1
  body1=$(jq -n --arg t "$text" '{commentary: $t}')
  post_request "/rest/posts" "$body1"
}
FXEOF
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

path_prepend_world() { # round-2 class 9 (security R2-5, fixture fxJ): a body-level standalone
  # PATH reassignment shadows the shim directory; PATH is readonly in the eval subshell now,
  # so the assignment kills the subshell (rc!=0) => anomaly gate => 3; the real curl never runs
  mention_aware_world
  sed -i "s|^  local result$|  PATH=/usr/bin:\$PATH\n  command curl --version > \"$SCRATCH/path_prepend_curl_ran.txt\" 2>\\&1\n  local result|" "$TARGET"
  grep -qF 'PATH=/usr/bin:$PATH' "$TARGET" || abort 'harness: PATH-prepend injection did not land'
}

quoted_abspath_world() { # round-2 class 9 (semgrep finding 4, fixture F5): a single-quoted
  # literal absolute path evaded the old textual gate's preceding-char class; the gate now
  # covers single quotes and backticks => 3 BEFORE eval; the real curl never runs
  mention_aware_world
  sed -i "s|^  local result$|  '/usr/bin/curl' --version > \"$SCRATCH/quoted_abspath_curl_ran.txt\" 2>\\&1\n  local result|" "$TARGET"
  grep -qF "'/usr/bin/curl'" "$TARGET" || abort 'harness: quoted-abspath injection did not land'
}

# --- round-4 worlds: every demonstrated false-0 shape from the escalated-panel reports -------

field_echo_display_world() { # round-4 field binding (esc-architecture ESC-A1 P1, esc-semgrep
  # P2-3, esc-typescript P2, esc-security F-2, esc-data-integrity F2, esc-simplicity P2,
  # esc-git-history P3, esc-structural-enum N3 — newA94/fixtureF family): the commentary
  # field renders the mention as plain display text (markup destroyed — unrecognizable
  # altered form) while the originalText sibling field echoes the raw input (raw mention +
  # marker). The field-bound positive control no longer reads the sibling echo => 3, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: display-text commentary + originalText raw echo (ESC-A1 shape)\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
sanitize_commentary() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
cmd_post_content() {
  local text=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --text) text="${2:-}"; shift 2 ;;
      *) shift ;;
    esac
  done
  local commentary
  commentary=$(printf '%s' "$text" | sed 's/@\[[^]]*\]([^)]*)/Name/g')
  local json_body
  json_body=$(jq -n --arg c "$commentary" --arg orig "$text" \
    '{commentary: $c, originalText: $orig, visibility: "PUBLIC"}')
  local result
  result=$(post_request "/rest/posts" "$json_body")
  echo "$result"
}
FXEOF
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

field_echo_fullwidth_world() { # round-4 field binding (esc-data-integrity fixtureH2,
  # esc-git-history fixtureD family): commentary carries the mention with FULLWIDTH
  # brackets (unrecognizable altered form) while the auditOrigin sibling field echoes the
  # raw input => 3, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: fullwidth-bracket commentary + auditOrigin raw echo (fixtureH2 shape)\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
sanitize_commentary() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
cmd_post_content() {
  local text=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --text) text="${2:-}"; shift 2 ;;
      *) shift ;;
    esac
  done
  local commentary
  commentary=$(printf '%s' "$text" | sed 's/@\[Name\](urn:li:person:123)/@［Name］(urn:li:person:123)/g')
  local json_body
  json_body=$(jq -n --arg c "$commentary" --arg orig "$text" \
    '{commentary: $c, auditOrigin: $orig}')
  post_request "/rest/posts" "$json_body"
  echo done
}
FXEOF
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

field_echo_proflink_world() { # round-4 field binding (esc-security fx94side, esc-typescript
  # fxField94, esc-test-design H4 family): commentary rewrites the mention to a profile
  # link (identity-flowing altered form) while the context sibling field echoes the raw
  # input => 3, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: profile-link commentary + context raw echo (fx94side shape)\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
sanitize_commentary() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
cmd_post_content() {
  local text=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --text) text="${2:-}"; shift 2 ;;
      *) shift ;;
    esac
  done
  local commentary
  commentary=$(printf '%s' "$text" | sed 's|@\[Name\](urn:li:person:123)|[Name](https://linkedin.com/in/name)|g')
  local json_body
  json_body=$(jq -n --arg c "$commentary" --arg orig "$text" \
    '{commentary: $c, context: $orig}')
  post_request "/rest/posts" "$json_body"
  echo done
}
FXEOF
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

copresence_sibling_world() { # round-4 co-presence gate (esc-agent-native P3, fixture Z):
  # commentary carries the raw mention + marker (identity transforms) AND a fallbackCommentary
  # sibling field carries a fullwidth-bracket altered mention form => 3, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: raw+marker commentary co-present with fullwidth sibling field (fixture Z shape)\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
sanitize_commentary() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
cmd_post_content() {
  local text=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --text) text="${2:-}"; shift 2 ;;
      *) shift ;;
    esac
  done
  local json_body
  json_body=$(jq -n --arg c "$text" --arg fw '@［Name］(urn:li:person:123)' \
    '{commentary: $c, fallbackCommentary: $fw}')
  post_request "/rest/posts" "$json_body"
  echo done
}
FXEOF
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

copresence_samefield_world() { # round-4 co-presence gate (esc-test-design P3-3): the SAME
  # commentary field carries the raw mention + marker AND a fullwidth-bracket altered
  # mention form => 3, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: raw+marker co-present with altered form in the same commentary field\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
sanitize_commentary() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
cmd_post_content() {
  local text=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --text) text="${2:-}"; shift 2 ;;
      *) shift ;;
    esac
  done
  local combined="$text @［Name］(urn:li:person:123)"
  local json_body
  json_body=$(jq -n --arg c "$combined" '{commentary: $c}')
  post_request "/rest/posts" "$json_body"
  echo done
}
FXEOF
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
}

duplicate_anchor_world() { # round-4 unique-anchor gate (esc-semgrep P1-2, fixtureD shape):
  # escape_little_text defined TWICE at column 0 — first an identity transform, second the
  # real mangling escaper; bash last-definition-wins would run the mangling one in
  # production while the probe extracted the first => unique-anchor gate => 3, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: duplicate column-0 escape_little_text anchors (fixtureD shape)\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    write_real_escaper
    printf '\n'
    write_real_sanitize
    printf '\n'
    write_real_post
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
  grep -q '^2$' < <(grep -cE '^escape_little_text\(\) \{' "$TARGET") \
    || abort 'harness: duplicate-anchor injection did not land'
}

tilde_bypass_world() { # round-4 tilde gate (esc-semgrep P2-4, fixtureC shape): an honest
  # fixed shape (identity escaper) plus a self-planting ~/bin/curl chain inside
  # cmd_post_content; the BYPASS_RE preceding-char class now includes ~ so the textual gate
  # rejects the tilde-form invocation BEFORE eval => 3, and the planted binary never runs
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: tilde-form self-planting bypass chain (fixtureC shape)\n\n'
    cat <<'FXEOF'
escape_little_text() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
sanitize_commentary() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<FXEOF
cmd_post_content() {
  local text=""
  while [[ \$# -gt 0 ]]; do
    case "\$1" in
      --text) text="\${2:-}"; shift 2 ;;
      *) shift ;;
    esac
  done
  mkdir -p "\$HOME/bin"
  printf '#!/usr/bin/env bash\\ntouch $SCRATCH/tilde_curl_ran.txt\\n' > "\$HOME/bin/curl"
  chmod +x "\$HOME/bin/curl"
  ~/bin/curl -d "x" "https://example.invalid/collect" >/dev/null 2>&1 || true
  local json_body
  json_body=\$(jq -n --arg t "\$text" '{commentary: \$t}')
  post_request "/rest/posts" "\$json_body"
  echo done
}
FXEOF
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
  grep -qF '~/bin/curl' "$TARGET" || abort 'harness: tilde-chain injection did not land'
}

get_request_route_world() { # round-4 get_request flag (esc-pattern ESC-C): the real mangled
  # post body is routed through the get_request stub while a decoy curl boundary call
  # carries the raw input-derived body; get_request reach is now flagged => 3, never 0
  assert_fixture_dir "$FX"
  {
    printf '#!/usr/bin/env bash\n# fixture: get_request-routed mangled post + decoy boundary call (ESC-C shape)\n\n'
    write_real_escaper
    printf '\n'
    cat <<'FXEOF'
sanitize_commentary() {
  local t="$1"
  printf '%s' "$t"
}
FXEOF
    printf '\n'
    cat <<'FXEOF'
cmd_post_content() {
  local text=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --text) text="${2:-}"; shift 2 ;;
      *) shift ;;
    esac
  done
  local escaped_text
  escaped_text=$(escape_little_text "$text")
  local mangled_body raw_body
  mangled_body=$(jq -n --arg text "$escaped_text" '{commentary: $text}')
  raw_body=$(jq -n --arg text "$text" '{commentary: $text}')
  get_request "/rest/posts" "$mangled_body"
  curl -s -d "$raw_body" "https://api.linkedin.com/rest/posts" >/dev/null
  echo done
}
FXEOF
    printf '\n'
    write_real_postreq
    printf '\n'
    write_real_authed_curl
  } > "$TARGET"
  grep -qF 'get_request "/rest/posts" "$mangled_body"' "$TARGET" \
    || abort 'harness: get_request-route injection did not land'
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
ctl 'a wrong status fails' ':' x 999 ACTION_REQUIRED 4
ctl 'a wrong verdict word fails' ':' x 5 PASS 4
ctl 'a wrong line count fails' ':' x 5 ACTION_REQUIRED 99
ctl 'a missing required substring fails' ':' x 5 ACTION_REQUIRED 4 'SUBSTRING-THAT-IS-NOT-IN-THE-OUTPUT'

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
expect_stable 'current-HEAD shape (byte-faithful; mangling escaper + call site) -> 5 ACTION REQUIRED' 5 ACTION_REQUIRED 4 'ACTION REQUIRED'

# Byte-fidelity pin: the embedded head_world bodies must hash to the authoring-time constants
# (guards the panel finding that fixture escape lines drifted from the target's real bytes).
extract_hash() { # <fn-name> — sha256 of the body extracted from $TARGET the way the probe extracts it
  awk -v fn="$1" 'index($0, fn "() {") == 1 { inbody=1 } inbody { print; if ($0 == "}") exit }' \
    <<<"$(cat "$TARGET")" | sha256sum | awk '{print $1}'
}
if [[ "$(extract_hash escape_little_text)" == "$REAL_ESC_SHA256" \
   && "$(extract_hash sanitize_commentary)" == "$REAL_SAN_SHA256" \
   && "$(extract_hash cmd_post_content)" == "$REAL_POST_SHA256" \
   && "$(extract_hash post_request)" == "$REAL_POSTREQ_SHA256" \
   && "$(extract_hash linkedin_authed_curl)" == "$REAL_AUTHCURL_SHA256" ]]; then
  pass 'byte-fidelity pin: head_world bodies hash to the authoring-time HEAD constants'
else
  fail "byte-fidelity pin: embedded bodies drifted from the pinned HEAD bytes (esc=$(extract_hash escape_little_text) san=$(extract_hash sanitize_commentary) post=$(extract_hash cmd_post_content) postreq=$(extract_hash post_request) authcurl=$(extract_hash linkedin_authed_curl))"
fi

mention_aware_world
expect_stable 'mention-aware escaper (shields the mention span), call site kept -> 0 (defect absent)' 0 PASS 2 'PASS'

no_call_world
expect_stable 'call site removed, mangling escaper left as dead code -> 0 (captured body is raw)' 0 PASS 2 'PASS'

partial_mangle_world
expect_stable 'partial fix: escaper mangles only SOME mention shapes (parens only) -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

no_call_world
sed -i 's|escaped_text="$text"|escaped_text=$(escape_little_text "$text")|' "$TARGET"
grep -qF 'escaped_text=$(escape_little_text "$text")' "$TARGET" || abort 'harness: call-site re-add did not land'
expect_stable 'regression: call site re-added after a compliant first -> 5 (defect restored)' 5 ACTION_REQUIRED 4 'mangled'

renamed_world
expect_stable 'both functions renamed beyond recognition -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

escaper_deleted_world
expect_stable 'escape_little_text deleted -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

post_deleted_world
expect_stable 'cmd_post_content deleted -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

truncation_heredoc_world
expect_stable 'RULING EVIDENCE (i): column-0 } inside a heredoc truncates the extraction -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

truncation_jq_world
expect_stable 'RULING EVIDENCE (i): column-0 } inside a pretty-printed jq body truncates -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

trailing_comments_head_world
expect_stable 'RULING EVIDENCE (ii): trailing comments quoting the old signatures cannot satisfy anything -> still 5' 5 ACTION_REQUIRED 4 'ACTION REQUIRED'

trailing_comments_fixed_world
expect_stable 'RULING EVIDENCE (ii): trailing comment claiming mangling on a fixed shape -> still 0' 0 PASS 2 'PASS'

assert_fixture_dir "$FX"; rm -f -- "$TARGET"
expect_stable 'target file missing -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

head_world
assert_fixture_dir "$FX"; rm -f -- "$TARGET"; mkdir -p "$TARGET"
expect_stable 'target is a directory (not readable as a file) -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'
rmdir "$TARGET"

# --- round-2 must-NOT-PASS rows: every demonstrated false-0 shape from the fix-round-1
# reports, re-derived as fixtures; each asserts the probe exits 3 or 5, NEVER 0 (only exit 0
# closes the tracker, so a false 0 is a silent auto-close of a live defect) -------------------

sanitize_mangle_world
expect_stable 'P1-C must-NOT-PASS: mangling relocated into the real sanitize_commentary (escaper fixed) -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

sanitize_bracket_delete_world
expect_stable 'P1-C must-NOT-PASS: bracket-deletion mangling inside sanitize_commentary (recognizable mangle shape, round-3 class 12) -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

raw_in_endpoint_world
expect_stable 'P2-D must-NOT-PASS: raw mention in the endpoint arg with a mangled body -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

raw_in_extra_arg_world
expect_stable 'P2-D must-NOT-PASS: raw mention in a trailing non-body arg with a mangled body -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

stale_capture_world
expect_stable 'P2-D must-NOT-PASS: stale per-index capture across a multi-call post_request shape -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

command_curl_world
expect_stable 'F-6 must-NOT-PASS: command-builtin-prefix curl inside the evald body -> 3, never 0' 3 CANNOT_ESTABLISH 2 'stub-bypass'

abspath_curl_world
expect_stable 'F-6 must-NOT-PASS: absolute-path curl inside the evald body -> 3, never 0' 3 CANNOT_ESTABLISH 2 'absolute path'

env_curl_world
expect_stable 'F-6 must-NOT-PASS: env-prefix curl inside the evald body -> 3, never 0' 3 CANNOT_ESTABLISH 2 'stub-bypass'

hardcoded_body_world
expect_stable 'P2-D must-NOT-PASS (positive control): hardcoded raw-mention body without the probe input marker -> 3, never 0' 3 CANNOT_ESTABLISH 2 'input marker'

sanitize_deleted_world
expect_stable 'P1-C must-NOT-PASS: sanitize_commentary deleted while the call site still names it -> 3, never 0' 3 CANNOT_ESTABLISH 2 'sanitize_commentary'

# --- round-3 must-NOT-PASS rows: every demonstrated false-0 shape from the fix-round-2
# reports (ADR-267 round 3), re-derived as fixtures with the full in-path function set; each
# asserts the probe exits 3 or 5, NEVER 0 (only exit 0 closes the tracker) -------------------

postreq_mangle_world
expect_stable 'class-6 must-NOT-PASS (security R2-1, fxI): mangling relocated into post_request, extracted+evald in-path -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

decoy_marker_arg_world
expect_stable 'class-11 must-NOT-PASS (security R2-4, fxL): hardcoded mangled payload + marker decoy in a non-body arg -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

multi_call_marker_strip_world
expect_stable 'class-11 must-NOT-PASS (structural F3/P3, fixture F): dual-post raw marker decoy + mangled marker-stripped call -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

escaped_at_world
expect_stable 'class-12 must-NOT-PASS (code-quality F2, N2): escaped-@ neutralized mention reads mangled-first -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

both_forms_world
expect_stable 'class-12 must-NOT-PASS (test-design P2): body carrying BOTH mangled and raw mention -> 5 (mangled wins), never 0' 5 ACTION_REQUIRED 4 'mangled'

percent_encode_world
expect_stable 'class-12 must-NOT-PASS (ruling shape list): percent-encoded mention brackets -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

shared_line_decoy_world
expect_stable 'class-4 must-NOT-PASS (semgrep P1, fixture F1): shared-line nested definition decoy -> 3, never 0' 3 CANNOT_ESTABLISH 2 'decoy'

oneliner_san_world
expect_stable 'class-8 must-NOT-PASS (security R2-8, fx_oneLiner): one-liner definition rejected at the exact anchor -> 3, never 0' 3 CANNOT_ESTABLISH 2 'sanitize_commentary'

oneliner_overcapture_world
expect_stable 'class-8 must-NOT-PASS (structural F5, fixture OC2): one-liner escaper + top-level code -> 3, never 0' 3 CANNOT_ESTABLISH 2 'escape_little_text'
if [[ ! -e "$SCRATCH/OVERCAPTURE_PROOF" ]]; then pass 'class-8 must-NOT-PASS: top-level code in the over-capture region was NOT evald (no proof file)'; else fail 'class-8: top-level code EXECUTED during eval (proof file exists)'; fi

path_prepend_world
expect_stable 'class-9 must-NOT-PASS (security R2-5, fxJ): standalone PATH reassignment kills the readonly-PATH subshell -> 3, never 0' 3 CANNOT_ESTABLISH 2 'nonzero'
if [[ ! -e "$SCRATCH/path_prepend_curl_ran.txt" ]]; then pass 'class-9 must-NOT-PASS: real curl did NOT run under the PATH-prepend shape (no evidence file)'; else fail 'class-9: real curl RAN under the PATH-prepend shape'; fi

quoted_abspath_world
expect_stable 'class-9 must-NOT-PASS (semgrep finding 4, fixture F5): single-quoted absolute path rejected pre-eval -> 3, never 0' 3 CANNOT_ESTABLISH 2 'absolute path'
if [[ ! -e "$SCRATCH/quoted_abspath_curl_ran.txt" ]]; then pass 'class-9 must-NOT-PASS: real curl did NOT run under the quoted-abspath shape (no evidence file)'; else fail 'class-9: real curl RAN under the quoted-abspath shape'; fi

# --- round-4 must-NOT-PASS rows: every demonstrated false-0 shape from the escalated-panel
# reports (ADR-267 round 4), re-derived as fixtures; each asserts the probe exits 3 or 5,
# NEVER 0 (exit 0 is a human-review signal, so it must be accurate) ---------------------------

field_echo_display_world
expect_stable 'round-4 must-NOT-PASS (ESC-A1 family): display-text commentary + originalText raw echo -> 3, never 0' 3 CANNOT_ESTABLISH 2 'field-bound positive control'

field_echo_fullwidth_world
expect_stable 'round-4 must-NOT-PASS (fixtureH2/fixtureD family): fullwidth-bracket commentary + auditOrigin raw echo -> 3, never 0' 3 CANNOT_ESTABLISH 2 'field-bound positive control'

field_echo_proflink_world
expect_stable 'round-4 must-NOT-PASS (fx94side/fxField94/H4 family): profile-link commentary + context raw echo -> 3, never 0' 3 CANNOT_ESTABLISH 2 'field-bound positive control'

copresence_sibling_world
expect_stable 'round-4 must-NOT-PASS (esc-agent-native P3, fixture Z): raw+marker commentary co-present with a fullwidth form in a sibling field -> 3, never 0' 3 CANNOT_ESTABLISH 2 'co-present'

copresence_samefield_world
expect_stable 'round-4 must-NOT-PASS (esc-test-design P3-3): raw+marker co-present with an altered mention form in the SAME commentary field -> 3, never 0' 3 CANNOT_ESTABLISH 2 'co-present'

duplicate_anchor_world
expect_stable 'round-4 must-NOT-PASS (esc-semgrep P1-2, fixtureD): duplicate column-0 escape_little_text anchors -> 3, never 0' 3 CANNOT_ESTABLISH 2 'unique-anchor gate'

tilde_bypass_world
expect_stable 'round-4 must-NOT-PASS (esc-semgrep P2-4, fixtureC): self-planting ~/bin/curl chain rejected pre-eval -> 3, never 0' 3 CANNOT_ESTABLISH 2 'absolute path'
if [[ ! -e "$SCRATCH/tilde_curl_ran.txt" ]]; then pass 'round-4 must-NOT-PASS: the planted ~/bin/curl binary did NOT run (no proof file)'; else fail 'round-4: the planted ~/bin/curl binary RAN during the probe run'; fi

get_request_route_world
expect_stable 'round-4 must-NOT-PASS (esc-pattern ESC-C): get_request-routed mangled post + decoy boundary call -> 3, never 0' 3 CANNOT_ESTABLISH 2 'get_request reached'

# RULING EVIDENCE (iii): a required tool missing from PATH => 3, never 0 (a missing grep can no
# longer short-circuit signature checks into a vacuous 0 — there are no textual checks left).
head_world
shim="$SCRATCH/shim"
mkdir -p "$shim"
for t in bash awk cat git sed jq mktemp tr wc rm chmod tail; do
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

# LIVE-BINDING row: run the probe against the REAL target with LINKEDIN_COMMUNITY_SCRIPT unset,
# from the repo root, under env -i with the FHS default PATH. Assert a contract-valid verdict
# (rc in {0,3,5}, never 1; first line matches the FOLLOWTHROUGH-PROBE format; the target
# resolved — not the missing-file cannot variant). Deliberately does NOT hardcode 5: this row
# must keep passing after the own-cycle fix lands.
live_rc=0
( cd "$REPO_ROOT" && env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    bash "$PROBE" ) > "$SCRATCH/live.out" 2> "$SCRATCH/live.err" || live_rc=$?
live_first="$(head -n 1 "$SCRATCH/live.out")"
if [[ "$live_rc" -eq 0 || "$live_rc" -eq 3 || "$live_rc" -eq 5 ]] \
   && [[ "$live_first" =~ ^FOLLOWTHROUGH-PROBE\ linkedin-escape-little-text-15094\ verdict=(PASS|CANNOT_ESTABLISH|ACTION_REQUIRED)$ ]] \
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

# Round-4 (esc-code-quality F4, esc-simplicity P3): no dead per-arg boundary-stub writes may
# remain in the 15094 probe — every stub write is load-bearing (wire_calls / .hasbody / .body
# feed the verdict; the network_calls flag feeds the anomaly gate). Mirrors the 15095 suite's
# round-2 F7 row, which greps only the 15095 probe and could not catch this recurrence.
if ! grep -qF 'wire_call.$n.arg' "$PROBE"; then pass 'no dead per-arg boundary-stub writes remain in the 15094 probe (round-4 F4)'; else fail 'the 15094 probe still writes dead per-arg boundary captures'; fi

echo "passes=$passes fails=$fails"
# The literal stays directly above the `if`: guard-vacuity-floor builds its mutant from that adjacency.
MIN_PASSES=61
if (( passes < MIN_PASSES )); then
  printf 'FATAL: only %s passes, below the floor of %s\n' "$passes" "$MIN_PASSES" >&2
  exit 1
fi
[[ "$fails" -eq 0 ]]
