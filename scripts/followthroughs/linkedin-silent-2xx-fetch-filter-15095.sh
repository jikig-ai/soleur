#!/usr/bin/env bash
# Follow-through verification for #15095: both tracked defects in
# plugins/soleur/skills/community/scripts/linkedin-community.sh are absent.
#
# Why a probe: #15095 tracks (1) cmd_post_content() printing "Post created successfully."
# unconditionally after post_request with no check of the request result and no read-back
# (silent-2xx — HTTP 201 with empty body is valid while a mention may not have converted),
# and (2) cmd_fetch_activity()'s comment claiming no inbound filter is needed while none is
# implemented. The code fixes are scoped to that issue's own cycle; this probe DETECTS ONLY
# and edits nothing.
#
# DESIGN (CTO ruling 2027-01-01, RULING A + DISSENT 1 + DISSENT 2):
#   S1 (silent-2xx) is BEHAVIORAL (RULING A(4)): the extracted cmd_post_content() is eval'd
#   in a subshell with post_request stubbed to FAIL and get_request stubbed to record calls;
#   the success line emitted for the failed post with no read-back call => defect present
#   (5); success suppressed on failure OR read-back performed => that condition absent.
#   S2 filter limb is BEHAVIORAL (DISSENT 2 — the old bare-token s2_filter limb is REMOVED,
#   no bare token presence anywhere): get_request is stubbed to return a body whose
#   commentary contains @[Name](urn:...); the extracted cmd_fetch_activity() is eval'd and
#   its EMITTED output is read: raw mention markup present => no filter (claim limb
#   decides); scrubbed => filter behaviorally implemented => S2 absent regardless of any
#   standing claim comment; mangled/empty/anomalous => unevaluable (3).
#   S2 claim limb stays TEXTUAL (DISSENT 1 — a comment is inherently textual) under a
#   three-way classification over the quote-aware extracted COMMENT text of
#   cmd_fetch_activity() (full-line AND trailing comments — RULING EVIDENCE (ii)):
#     claim PRESENT (confident vocabulary) + no marker + no behavioral filter => 5
#     honest-re-documentation MARKER present (names the downstream human review/scrub
#       safeguard, e.g. digest-author review/scrub of member mentions) => S2 absent;
#       the marker wins over any standing or quoted claim text (DISSENT 1)
#     behavioral filter implemented => S2 absent
#     anything else (bare claim deletion, or a claim-class shape outside the confident
#       vocabulary) => CANNOT ESTABLISH (3), NEVER 0 — claim-vocabulary absence alone never
#       contributes toward exit 0.
#
# RULING-TENSION RESOLUTION (recorded, reviewable): DISSENT 1's literal text extends the
# claim-PRESENT vocabulary to contractions (don't/doesn't/isn't/aren't + need/require) and
# "pointless"/"useless" wordings, which would read 5 for e.g. "we don't need an inbound
# filter"; the ruling's suite row (c) binds that same example to 3 (NOT 5, NOT 0). This
# probe implements row (c): the extended vocabulary IS implemented as a recognizer (its
# matches are named in the CANNOT ESTABLISH detail) but extended-class matches route to
# cannot-establish, never 0 and never an asserted 5. Flip constant:
# EXTENDED_CLASS_VERDICT below ('unevaluable' per row (c); 'present' = literal DISSENT 1).
#
# Exit semantics (sweep-followthroughs.sh contract; CTO ruling 2027-01-01, row 1):
#   0 PASS              BOTH S1 and S2 are evaluated and absent (the sweeper closes #15095)
#   3 CANNOT ESTABLISH target unreadable, a function missing/truncated/unrecognizable, a
#                       tool missing, an eval anomaly, an unstubbed external call, or either
#                       limb unevaluable (and none present)
#   5 ACTION REQUIRED   either defect condition is present — never 0 on a partial fix
# Never 1: a present defect is an expected own-cycle-remediation state, not a regression.
# Never a vacuous 0: every path that cannot evaluate both limbs exits 3.
#
# EXECUTION-RISK ACCEPTANCE (RULING A, recorded as required): this probe executes whatever
# function body sits at the pinned path on main at sweep time. Accepted because the trust
# boundary is unchanged: the sweeper already executes repo-owned code from the same
# checkout; env -i means no credentials exist in the probe environment (all LINKEDIN_*
# values the probe sets are dummy literals); every network/credential helper is stubbed
# before eval and re-asserted after; and every anomaly exits 3, never 0.
#
# EVIDENCE (i) extraction integrity: extracted bodies must be non-empty, start at the
# column-0 `name() {` anchor, terminate at a column-0 `}`, and pass bash -n (authoritative
# balanced-braces check — truncation at a heredoc or pretty-printed jq body containing a
# column-0 `}` leaves the definition unterminated and bash -n rejects it) => else exit 3.
# EVIDENCE (ii) comment-satisfied signatures: no CODE-signature textual limb remains (S1 and
# the filter limb are behavioral); the only textual limbs are the S2 claim/marker
# documentation classifiers, which read comments by design — matched against quote-aware
# extracted comment text including TRAILING comments (whitespace-preceded `#` outside
# quotes). Lines that cannot be confidently stripped (open quote state) => exit 3.
# EVIDENCE (iii) tool preconditions: command -v for every tool the probe depends on; any
# missing => exit 3.
#
# CREDENTIAL POSTURE: none. No secrets= clause; no real network; dummy literal env only.
# TARGET RESOLUTION: $LINKEDIN_COMMUNITY_SCRIPT when set (fixture override for the .test.sh
# suite), else <checkout-root>/plugins/soleur/skills/community/scripts/linkedin-community.sh
# with the root from git rev-parse --show-toplevel (derivable under env -i).
#
# RESIDUAL (corrected per DISSENT 2 — the old header disclosed only one direction and
# mislabeled it; the undisclosed bare-token direction was fail-open):
#   - CLOSED: the old s2_filter bare-token limb could clear S2 on a mere "filter" token
#     (debug echo, mention-counting grep) with no real filter — the undisclosed fail-open
#     direction. Removed entirely; the behavioral mention-scrub check replaces it, so token
#     presence no longer clears anything (pinned by the .test.sh mention-counting row).
#   - CLOSED: the old claim vocabulary's false-0 class (a reworded claim outside the
#     vocabulary read absent => 0). Now: no confident claim + no marker + no filter => 3.
#   - ACCEPTED fail-safe: a bare historical QUOTE of the old claim with no safeguard
#     statement reads claim-present => 5 (DISSENT 1 accepted residual; quoted spans are not
#     stripped — fail-open parsing was rejected).
#   - ACCEPTED fail-safe: a scrubber that mangles rather than removes mention markup reads
#     unevaluable (3); a filter keyed to a different mention shape than the probe's reads
#     not_implemented, so the claim limb decides (5 while a confident claim stands, else 3 —
#     never 0).
#   - ACCEPTED fail-safe: the comment extractor is quote-aware but not heredoc-aware; an
#     apostrophe inside a heredoc body inside cmd_fetch_activity() can leave it unconfident
#     => 3. The eval runs under the probe's own `set -uo pipefail` (no -e), required for the
#     S1 failing-stub semantics and part of the accepted execution risk above.
#
# RETIREMENT: when #15095 closes and its follow-through label is removed, delete this file,
# linkedin-silent-2xx-fetch-filter-15095.test.sh, their scripts/test-all.sh run_suite lines,
# and the plan reference; re-census with `git grep linkedin-silent-2xx-fetch-filter-15095`.

set -uo pipefail

PROBE_NAME='linkedin-silent-2xx-fetch-filter-15095'
DETAIL=''

emit() { # <verdict-word> <exit-code>; DETAIL carries the lines after the first
  printf 'FOLLOWTHROUGH-PROBE %s verdict=%s\n' "$PROBE_NAME" "$1"
  [[ -z "$DETAIL" ]] || printf '%s\n' "$DETAIL"
  exit "$2"
}

cannot() { # <reason>
  DETAIL="CANNOT ESTABLISH: $1"
  emit CANNOT_ESTABLISH 3
}

# --- RULING EVIDENCE (iii): tool preconditions ------------------------------------------------
for tool in bash awk grep cat git sed jq mktemp tr wc rm; do
  command -v "$tool" >/dev/null 2>&1 || cannot "required tool missing from PATH: $tool"
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/ltsf15095.XXXXXXXX")" || cannot 'mktemp -d failed'
trap 'rm -rf -- "$WORK"' EXIT

# --- resolve and read the target ONCE -------------------------------------------------------

if [[ -n "${LINKEDIN_COMMUNITY_SCRIPT:-}" ]]; then
  TARGET="$LINKEDIN_COMMUNITY_SCRIPT"
else
  ROOT="$(git rev-parse --show-toplevel 2>/dev/null)"
  [[ -n "$ROOT" ]] || cannot 'the checkout root does not resolve (git rev-parse --show-toplevel failed)'
  TARGET="$ROOT/plugins/soleur/skills/community/scripts/linkedin-community.sh"
fi

[[ -r "$TARGET" ]] || cannot "target file is not readable: $TARGET"
[[ -f "$TARGET" ]] || cannot "target is not a regular file: $TARGET"

CONTENT="$(cat -- "$TARGET")" || cannot "reading $TARGET failed"
[[ -n "$CONTENT" ]] || cannot "target file is empty: $TARGET"

# --- extract with integrity gate (RULING EVIDENCE (i)) ----------------------------------------

extract_fn() { # <name> — prints the body (definition line through closing brace) from $CONTENT
  awk -v fn="$1" '
    index($0, fn "() {") == 1 { inbody=1 }
    inbody { print; if ($0 == "}") exit }
  ' <<<"$CONTENT"
}

check_extract() { # <name> <body> — integrity gate; returns 0 only when the extraction is sound
  local name="$1" body="$2" first last
  [[ -n "$body" ]] || return 1
  first="${body%%$'\n'*}"
  [[ "$first" == "$name() {"* ]] || return 1
  last="${body##*$'\n'}"
  [[ "$last" == "}" ]] || return 1
  printf '%s\n' "$body" > "$WORK/extract_check.$name.sh"
  bash -n "$WORK/extract_check.$name.sh" 2>/dev/null || return 1
  return 0
}

POST_BODY="$(extract_fn cmd_post_content)"
check_extract cmd_post_content "$POST_BODY" \
  || cannot 'cmd_post_content() missing, truncated, or unrecognizable in the target file'

FETCH_BODY="$(extract_fn cmd_fetch_activity)"
check_extract cmd_fetch_activity "$FETCH_BODY" \
  || cannot 'cmd_fetch_activity() missing, truncated, or unrecognizable in the target file'

# escape_little_text is optional here (S1/S2 do not depend on escaping): eval it only when it
# extracts cleanly; if the extracted bodies call it while it is absent/unsound, the
# command-not-found anomaly gate reads that limb unevaluable (3), never 0.
ESC_BODY="$(extract_fn escape_little_text)"
EVAL_ESC=0
if [[ -n "$ESC_BODY" ]] && check_extract escape_little_text "$ESC_BODY"; then
  EVAL_ESC=1
fi

# --- quote-aware comment extraction (RULING EVIDENCE (ii)) -------------------------------------
# Full-line AND trailing comments (whitespace-preceded `#` outside quotes). Fails (nonzero) when
# the quote state cannot be confidently tracked to the end of the body => caller exits 3.

extract_comments() { # reads a function body on stdin; prints its comment text
  awk '
    {
      n = length($0); i = 1; incomment = 0; text = ""
      while (i <= n) {
        c = substr($0, i, 1)
        if (incomment) { text = text c; i++; continue }
        if (sq) { if (c == "\047") sq = 0; i++; continue }
        if (dq) { if (c == "\\") { i += 2; continue } if (c == "\"") dq = 0; i++; continue }
        if (c == "#" && (i == 1 || substr($0, i - 1, 1) ~ /[ \t]/)) { incomment = 1; text = text c; i++; continue }
        if (c == "\047") { sq = 1; i++; continue }
        if (c == "\"") { dq = 1; i++; continue }
        if (c == "\\") { i += 2; continue }
        i++
      }
      if (incomment) print text
    }
    END { if (sq || dq) exit 2 } # nonzero sentinel (never 1: the no-exit-1 row greps this file)
  '
}

COMMENTS="$(extract_comments <<<"$FETCH_BODY")" \
  || cannot 'cmd_fetch_activity() comment text cannot be confidently stripped (open quote state) — unrecognizable'

# --- dummy literal environment for the extracted bodies ----------------------------------------
LINKEDIN_ALLOW_POST=true
LINKEDIN_PERSON_URN='123'
LINKEDIN_POST_MAX_LENGTH=3000
LINKEDIN_ACCESS_TOKEN='probe-dummy-token'
LINKEDIN_ORG_ACCESS_TOKEN='probe-dummy-token'
LINKEDIN_ORG_ID='123'
export LINKEDIN_ALLOW_POST LINKEDIN_PERSON_URN LINKEDIN_POST_MAX_LENGTH \
       LINKEDIN_ACCESS_TOKEN LINKEDIN_ORG_ACCESS_TOKEN LINKEDIN_ORG_ID

MENTION='@[Name](urn:li:person:123)'
MENTION_BODY='{"elements":[{"id":"urn:li:share:1","commentary":"hello @[Name](urn:li:person:123) world","publishedAt":"2027-01-01T00:00:00Z","lifecycleState":"PUBLISHED"}]}'

# --- stub sets (defined before eval AND re-asserted after eval, RULING A(2)) --------------------

define_stubs_s1() { # S1 run: post_request FAILS; get_request records read-back calls
  post_request() {
    local i=0 a
    for a in "$@"; do
      i=$((i + 1))
      printf '%s' "$a" > "$WORK/s1_post_arg.$i"
    done
    printf '%s' "$i" > "$WORK/s1_post_argc"
    printf 'stub: post_request failed (probe stub)\n' >&2
    return 1
  }
  get_request() { printf 'called\n' >> "$WORK/s1_get_calls"; return 0; }
  require_jq() { :; }
  require_credentials() { :; }
  require_org_credentials() { :; }
  sanitize_commentary() { cat; }
  linkedin_authed_curl() { printf 'linkedin_authed_curl\n' >> "$WORK/s1_network"; return 97; }
  handle_response() { printf 'handle_response\n' >> "$WORK/s1_network"; return 97; }
  report_transport_failure() { printf 'report_transport_failure\n' >> "$WORK/s1_network"; return 97; }
  curl() { printf 'curl\n' >> "$WORK/s1_network"; return 97; }
  wget() { printf 'wget\n' >> "$WORK/s1_network"; return 97; }
  nc() { printf 'nc\n' >> "$WORK/s1_network"; return 97; }
}

define_stubs_s2() { # S2 filter run: get_request returns a mention-bearing body
  get_request() { printf 'called\n' >> "$WORK/s2_get_calls"; printf '%s' "$MENTION_BODY"; return 0; }
  post_request() { printf 'called\n' >> "$WORK/s2_post_calls"; printf '{}'; return 0; }
  require_jq() { :; }
  require_credentials() { :; }
  require_org_credentials() { :; }
  sanitize_commentary() { cat; }
  linkedin_authed_curl() { printf 'linkedin_authed_curl\n' >> "$WORK/s2_network"; return 97; }
  handle_response() { printf 'handle_response\n' >> "$WORK/s2_network"; return 97; }
  report_transport_failure() { printf 'report_transport_failure\n' >> "$WORK/s2_network"; return 97; }
  curl() { printf 'curl\n' >> "$WORK/s2_network"; return 97; }
  wget() { printf 'wget\n' >> "$WORK/s2_network"; return 97; }
  nc() { printf 'nc\n' >> "$WORK/s2_network"; return 97; }
}

ANOMALY_RE='command not found|unbound variable|syntax error'

# --- S1 behavioral run: does the success line survive a FAILED post with no read-back? ---------

( # subshell: ONLY the extracted bodies are eval'd (RULING A(1))
  define_stubs_s1
  if [[ "$EVAL_ESC" -eq 1 ]]; then eval "$ESC_BODY"; fi
  eval "$POST_BODY"
  define_stubs_s1 # re-assert: nothing the extracted text defined may displace a stub
  cmd_post_content --text 'probe silent-2xx text'
) >"$WORK/s1.out" 2>"$WORK/s1.err"

s1_state='unevaluable'
s1_reason=''
if [[ -f "$WORK/s1_network" ]]; then
  s1_reason="an unstubbed network/credential helper was reached during the S1 run: $(grep -m1 . "$WORK/s1_network")"
elif grep -qE "$ANOMALY_RE" "$WORK/s1.err"; then
  s1_reason="the extracted cmd_post_content hit an anomaly during the S1 run: $(grep -m1 -E "$ANOMALY_RE" "$WORK/s1.err")"
elif [[ ! -f "$WORK/s1_post_argc" ]]; then
  s1_reason='cmd_post_content did not call post_request — the S1 shape is unrecognizable'
else
  s1_all="$(cat "$WORK/s1.out" "$WORK/s1.err")"
  if grep -qiE '(post|creat)[^.]*(success|succeed)|(success|succeed)[^.]*(post|creat)' <<<"$s1_all"; then
    if [[ -f "$WORK/s1_get_calls" ]]; then
      s1_state='absent'
      s1_reason='read-back performed (get_request called)'
    else
      s1_state='present'
    fi
  else
    s1_state='absent'
    s1_reason='success line suppressed on the failed post'
  fi
fi

# --- S2 behavioral filter run: does the emitted output still carry raw mention markup? --------

( # subshell: ONLY the extracted bodies are eval'd (RULING A(1))
  define_stubs_s2
  if [[ "$EVAL_ESC" -eq 1 ]]; then eval "$ESC_BODY"; fi
  eval "$FETCH_BODY"
  define_stubs_s2 # re-assert
  cmd_fetch_activity
) >"$WORK/s2.out" 2>"$WORK/s2.err"

filter_state='unevaluable'
filter_reason=''
if [[ -f "$WORK/s2_network" ]]; then
  filter_reason="an unstubbed network/credential helper was reached during the S2 run: $(grep -m1 . "$WORK/s2_network")"
elif grep -qE "$ANOMALY_RE" "$WORK/s2.err"; then
  filter_reason="the extracted cmd_fetch_activity hit an anomaly during the S2 run: $(grep -m1 -E "$ANOMALY_RE" "$WORK/s2.err")"
elif [[ ! -f "$WORK/s2_get_calls" ]]; then
  filter_reason='cmd_fetch_activity did not call get_request — the filter behavior cannot be established'
elif [[ ! -s "$WORK/s2.out" ]]; then
  filter_reason='cmd_fetch_activity emitted no output — the filter behavior cannot be established'
elif grep -qF "$MENTION" "$WORK/s2.out"; then
  filter_state='not_implemented'
elif grep -qE '@\\+\[Name' "$WORK/s2.out"; then
  filter_reason='the emitted output carries the mention in a mangled (escaped) form — unrecognized transform'
else
  filter_state='implemented'
fi

# --- S2 claim/marker classification over the extracted comment text (DISSENT 1) ----------------

# Confident claim vocabulary (the pre-ruling need-wordings, case-insensitive).
claim_confident=0
grep -qiE 'no inbound filter(ing)?([[:space:]]+is)?[[:space:]]+(needed|required|necessary)' <<<"$COMMENTS" && claim_confident=1
grep -qiE 'inbound filter(ing)?([[:space:]]+is)?[[:space:]]+not[[:space:]]+(needed|required|necessary)' <<<"$COMMENTS" && claim_confident=1
grep -qiE 'not[[:space:]]+need(ed)?[[:space:]]+an?[[:space:]]+inbound[[:space:]]+filter' <<<"$COMMENTS" && claim_confident=1
grep -qiE 'no[[:space:]]+need[[:space:]]+for[[:space:]]+an?[[:space:]]+inbound[[:space:]]+filter' <<<"$COMMENTS" && claim_confident=1
grep -qiE 'inbound[[:space:]]+filter(ing)?[[:space:]]+unnecessary' <<<"$COMMENTS" && claim_confident=1
grep -qiE 'no[[:space:]]+filter(ing)?([[:space:]]+is)?[[:space:]]+(needed|required|necessary)' <<<"$COMMENTS" && claim_confident=1

# Extended claim-class vocabulary (DISSENT 1 extension): contractions + pointless/useless.
# Recognized and named in the CANNOT ESTABLISH detail; routing per EXTENDED_CLASS_VERDICT.
claim_extended=0
grep -qiE "n't[[:space:]]+(need|require)[a-z]*[^.]*filter|filter[^.]*n't[[:space:]]+(need|require)" <<<"$COMMENTS" && claim_extended=1
grep -qiE '(inbound[[:space:]]+)?filter(ing)?([[:space:]]+is)?[[:space:]]+(pointless|useless)|(pointless|useless)[[:space:]]+to[[:space:]]+(inbound[[:space:]]+)?filter' <<<"$COMMENTS" && claim_extended=1

# Positive honest-re-documentation marker: the comment names the downstream human
# review/scrub safeguard (e.g. digest-author review/scrub of member mentions).
marker=0
grep -qiE '(digest[ -]author|human)[^.]+(review|scrub)|(review|scrub)[^.]+(digest[ -]author|human)' <<<"$COMMENTS" && marker=1
grep -qiE '(review|scrub)(s|ed|ing)?[[:space:]]+(of[[:space:]]+)?(each[[:space:]]+)?(member[[:space:]]+)?mentions?' <<<"$COMMENTS" && marker=1
grep -qiE 'mentions?[[:space:]]+(are|is|get|gets|being[[:space:]]+)?(reviewed|scrubbed)' <<<"$COMMENTS" && marker=1

# RULING-TENSION RESOLUTION flip constant (see header): 'unevaluable' implements suite row
# (c) (contraction-class reword => 3, NOT 5, NOT 0); 'present' would implement the literal
# DISSENT 1 reading (extended-vocabulary match => claim-present => 5).
EXTENDED_CLASS_VERDICT='unevaluable'

s2_state='unevaluable'
s2_reason=''
if [[ "$filter_state" == 'unevaluable' ]]; then
  s2_reason="$filter_reason"
elif [[ "$filter_state" == 'implemented' ]]; then
  s2_state='absent'
  s2_reason='inbound filter behaviorally implemented (emitted output scrubbed of raw mention markup)'
elif [[ "$marker" -eq 1 ]]; then
  s2_state='absent'
  s2_reason='honest re-documentation marker present (names the downstream review/scrub safeguard); marker wins over any standing or quoted claim text'
elif [[ "$claim_confident" -eq 1 ]]; then
  s2_state='present'
elif [[ "$claim_extended" -eq 1 ]]; then
  s2_state="$EXTENDED_CLASS_VERDICT"
  s2_reason='a claim-class comment shape (contraction/pointless class) is present but cannot be confidently classified; no marker and no behavioral filter'
else
  s2_reason='no claim-class comment shape, no honest-re-documentation marker, and no behavioral filter — cannot establish'
fi

# --- verdict ------------------------------------------------------------------------------------

if [[ "$s1_state" == 'present' || "$s2_state" == 'present' ]]; then
  DETAIL="ACTION REQUIRED: tracked defect(s) still present in linkedin-community.sh (behavioral check)."
  [[ "$s1_state" != 'present' ]] || DETAIL="$DETAIL
- S1: cmd_post_content() emitted the success line for a FAILED post (stubbed post_request failure) with no read-back call (silent-2xx)"
  [[ "$s2_state" != 'present' ]] || DETAIL="$DETAIL
- S2: cmd_fetch_activity() still carries the unqualified no-inbound-filter claim and its emitted output still carries raw mention markup (no behavioral filter)"
  DETAIL="$DETAIL
Next: the code fixes are tracked on #15095 and land in that issue's own cycle; this probe detects only."
  emit ACTION_REQUIRED 5
fi

if [[ "$s1_state" == 'absent' && "$s2_state" == 'absent' ]]; then
  DETAIL="PASS: both tracked defects are behaviorally absent (S1: success line suppressed on the failed post or read-back performed; S2: inbound filter behaviorally implemented or honestly re-documented)."
  emit PASS 0
fi

cannot "S1 $s1_state${s1_reason:+ ($s1_reason)}; S2 $s2_state${s2_reason:+ ($s2_reason)}"
