#!/usr/bin/env bash
# Fixture suite for scripts/followthroughs/linkedin-escape-little-text-15094.sh (#15094).
#
# The probe is BEHAVIORAL (CTO ruling 2027-01-01, RULING A; round-2 class fix): it extracts the
# column-0-anchored bodies of escape_little_text(), sanitize_commentary(), and
# cmd_post_content() from the target (sanitize_commentary is an in-path text transform and is
# extracted-and-eval'd, NEVER stubbed — round-1 P1-C), evals ONLY those bodies in a subshell
# with every network/credential helper stubbed (post_request captures its arguments per call
# into namespaced files, so no stale capture survives), invokes cmd_post_content with
# LINKEDIN_ALLOW_POST=true and a --text carrying a probe input marker plus
# @[Name](urn:li:person:123), and reads the CAPTURED POST BODY — only captured arguments that
# decode as the JSON request body carrying this run's input marker (positive control,
# round-1 P2-D): raw unmangled mention markup => 0 (defect absent); mangled form => 5 (defect
# present); anything else / anomaly => 3, never 1, never a vacuous 0. Stub-bypass gates
# (round-1 F-6): function stubs for bare-word calls, PATH shims for command/env-prefix and
# indirect invocations of the listed network/credential tools, a textual gate for literal
# absolute-path and /dev/tcp|/dev/udp forms, and a decoy gate against nested in-path
# definitions. The old textual D1/D2 signatures are removed entirely.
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
# (P1-C fail-safe) — each asserts the probe exits 3 or 5, NEVER 0.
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

# Authoring-time sha256 pins of the embedded real bodies (NOT derived from the live file at
# suite runtime; recompute and update both if the HEAD functions ever change).
REAL_ESC_SHA256='2719f1ca31a13942bdf7ada3335ee3c7f3f495faf321995824d71ed9a2b01759'
REAL_SAN_SHA256='ec5fe13bb68bbe3c2c9d1c528d4da0b76bce8ea05577e722c6ae216816730f28'
REAL_POST_SHA256='788767ef8c0788d196c67f7f3df7f888384adceb9ea833b071d7d7d5dab506b1'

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
  } > "$TARGET"
}

trailing_comments_head_world() { # head shape + trailing comments quoting the old signatures => still 5
  head_world
  sed -i 's|^  printf .*|& # old D1 signature: escape lines still mangle [ ] ( )|' "$TARGET"
  sed -i 's|^  echo "Post created successfully." >&2|& # old D2 signature: routes commentary through escape_little_text|' "$TARGET"
  grep -qF '# old D1 signature' "$TARGET" || abort 'harness: trailing comment (escaper) did not land'
  grep -qF '# old D2 signature' "$TARGET" || abort 'harness: trailing comment (post) did not land'
}

trailing_comments_fixed_world() { # fixed shape + trailing comment CLAIMING mangling => still 0
  mention_aware_world
  sed -i 's|^  printf .*|& # note: this escaper still mangles [ ] ( ) per the old D1 signature|' "$TARGET"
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
ctl 'a wrong status fails' ':' x 999 ACTION_REQUIRED 4
ctl 'a wrong verdict word fails' ':' x 5 PASS 4
ctl 'a wrong line count fails' ':' x 5 ACTION_REQUIRED 99
ctl 'a missing required substring fails' ':' x 5 ACTION_REQUIRED 4 'SUBSTRING-THAT-IS-NOT-IN-THE-OUTPUT'

# --- rows ----------------------------------------------------------------------------------

head_world
expect 'current-HEAD shape (byte-faithful; mangling escaper + call site) -> 5 ACTION REQUIRED' 5 ACTION_REQUIRED 4 'ACTION REQUIRED'

# Byte-fidelity pin: the embedded head_world bodies must hash to the authoring-time constants
# (guards the panel finding that fixture escape lines drifted from the target's real bytes).
extract_hash() { # <fn-name> — sha256 of the body extracted from $TARGET the way the probe extracts it
  awk -v fn="$1" 'index($0, fn "() {") == 1 { inbody=1 } inbody { print; if ($0 == "}") exit }' \
    <<<"$(cat "$TARGET")" | sha256sum | awk '{print $1}'
}
if [[ "$(extract_hash escape_little_text)" == "$REAL_ESC_SHA256" \
   && "$(extract_hash sanitize_commentary)" == "$REAL_SAN_SHA256" \
   && "$(extract_hash cmd_post_content)" == "$REAL_POST_SHA256" ]]; then
  pass 'byte-fidelity pin: head_world bodies hash to the authoring-time HEAD constants'
else
  fail "byte-fidelity pin: embedded bodies drifted from the pinned HEAD bytes (esc=$(extract_hash escape_little_text) san=$(extract_hash sanitize_commentary) post=$(extract_hash cmd_post_content))"
fi

mention_aware_world
expect 'mention-aware escaper (shields the mention span), call site kept -> 0 (defect absent)' 0 PASS 2 'PASS'

no_call_world
expect 'call site removed, mangling escaper left as dead code -> 0 (captured body is raw)' 0 PASS 2 'PASS'

partial_mangle_world
expect 'partial fix: escaper mangles only SOME mention shapes (parens only) -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

no_call_world
sed -i 's|escaped_text="$text"|escaped_text=$(escape_little_text "$text")|' "$TARGET"
grep -qF 'escaped_text=$(escape_little_text "$text")' "$TARGET" || abort 'harness: call-site re-add did not land'
expect 'regression: call site re-added after a compliant first -> 5 (defect restored)' 5 ACTION_REQUIRED 4 'mangled'

renamed_world
expect 'both functions renamed beyond recognition -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

escaper_deleted_world
expect 'escape_little_text deleted -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

post_deleted_world
expect 'cmd_post_content deleted -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

truncation_heredoc_world
expect 'RULING EVIDENCE (i): column-0 } inside a heredoc truncates the extraction -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

truncation_jq_world
expect 'RULING EVIDENCE (i): column-0 } inside a pretty-printed jq body truncates -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

trailing_comments_head_world
expect 'RULING EVIDENCE (ii): trailing comments quoting the old signatures cannot satisfy anything -> still 5' 5 ACTION_REQUIRED 4 'ACTION REQUIRED'

trailing_comments_fixed_world
expect 'RULING EVIDENCE (ii): trailing comment claiming mangling on a fixed shape -> still 0' 0 PASS 2 'PASS'

assert_fixture_dir "$FX"; rm -f -- "$TARGET"
expect 'target file missing -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

head_world
assert_fixture_dir "$FX"; rm -f -- "$TARGET"; mkdir -p "$TARGET"
expect 'target is a directory (not readable as a file) -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'
rmdir "$TARGET"

# --- round-2 must-NOT-PASS rows: every demonstrated false-0 shape from the fix-round-1
# reports, re-derived as fixtures; each asserts the probe exits 3 or 5, NEVER 0 (only exit 0
# closes the tracker, so a false 0 is a silent auto-close of a live defect) -------------------

sanitize_mangle_world
expect 'P1-C must-NOT-PASS: mangling relocated into the real sanitize_commentary (escaper fixed) -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

sanitize_bracket_delete_world
expect 'P1-C must-NOT-PASS: bracket-deletion mangling inside sanitize_commentary (unrecognizable form) -> 3, never 0' 3 CANNOT_ESTABLISH 2 'CANNOT ESTABLISH'

raw_in_endpoint_world
expect 'P2-D must-NOT-PASS: raw mention in the endpoint arg with a mangled body -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

raw_in_extra_arg_world
expect 'P2-D must-NOT-PASS: raw mention in a trailing non-body arg with a mangled body -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

stale_capture_world
expect 'P2-D must-NOT-PASS: stale per-index capture across a multi-call post_request shape -> 5, never 0' 5 ACTION_REQUIRED 4 'mangled'

command_curl_world
expect 'F-6 must-NOT-PASS: command-builtin-prefix curl inside the evald body -> 3, never 0' 3 CANNOT_ESTABLISH 2 'stub-bypass'

abspath_curl_world
expect 'F-6 must-NOT-PASS: absolute-path curl inside the evald body -> 3, never 0' 3 CANNOT_ESTABLISH 2 'absolute path'

env_curl_world
expect 'F-6 must-NOT-PASS: env-prefix curl inside the evald body -> 3, never 0' 3 CANNOT_ESTABLISH 2 'stub-bypass'

hardcoded_body_world
expect 'P2-D must-NOT-PASS (positive control): hardcoded raw-mention body without the probe input marker -> 3, never 0' 3 CANNOT_ESTABLISH 2 'input marker'

sanitize_deleted_world
expect 'P1-C must-NOT-PASS: sanitize_commentary deleted while the call site still names it -> 3, never 0' 3 CANNOT_ESTABLISH 2 'sanitize_commentary'

# RULING EVIDENCE (iii): a required tool missing from PATH => 3, never 0 (a missing grep can no
# longer short-circuit signature checks into a vacuous 0 — there are no textual checks left).
head_world
shim="$SCRATCH/shim"
mkdir -p "$shim"
for t in bash awk cat git sed jq mktemp tr wc rm chmod; do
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

echo "passes=$passes fails=$fails"
# The literal stays directly above the `if`: guard-vacuity-floor builds its mutant from that adjacency.
MIN_PASSES=33
if (( passes < MIN_PASSES )); then
  printf 'FATAL: only %s passes, below the floor of %s\n' "$passes" "$MIN_PASSES" >&2
  exit 1
fi
[[ "$fails" -eq 0 ]]
