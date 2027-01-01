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
#   in a subshell with post_request stubbed to FAIL and every helper call recorded in
#   order; the recognized success line emitted for the failed post with no read-back call
#   AFTER the post call => defect present (5). FAIL-CLOSED classification (round-2 class
#   fix): the subshell exit code is gated (non-zero => unevaluable, 3 — a partial run
#   cannot establish suppression); a read-back counts only when a get_request call occurs
#   AFTER the post call in the recorded call sequence; and 'absent' requires POSITIVE
#   evidence — the run must complete (rc=0) and every captured output line must be
#   error-shaped or empty. Any completion-claim-shaped, mixed claim/error, or unrecognized
#   output line reads UNEVALUABLE (3), never absent — a reworded success claim outside the
#   recognizer vocabulary can no longer read absent.
#   S2 filter limb is BEHAVIORAL (DISSENT 2 — the old bare-token s2_filter limb is REMOVED,
#   no bare token presence anywhere): get_request is stubbed to return a body whose
#   commentary contains @[Name](urn:...); the extracted cmd_fetch_activity() is eval'd and
#   its EMITTED output is read. FAIL-CLOSED classification (round-2 class fix): the
#   subshell exit code is gated (non-zero => unevaluable, 3); raw mention markup present
#   => no filter (claim limb decides); any mention REMNANT (name token, URN in raw or
#   percent-encoded form, @-bracket residue) in altered form => unevaluable (3), never
#   'implemented'; 'implemented' requires a POSITIVE CONTROL — rc=0, get_request called,
#   output non-empty, and the companion element AND the mention-bearing element AND the
#   surrounding commentary sentinels all verifiably present in the emitted output with no
#   remnant — otherwise the filter is not established and the claim limb decides (5 while
#   a confident claim stands, else 3 — never 0).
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
#                       tool missing, an eval anomaly, a network/credential tool invocation
#                       in a bypass form (command/env builtin prefix, absolute path,
#                       /dev/tcp|/dev/udp) or a bare unstubbed network tool inside the
#                       eval'd bodies, or either limb unevaluable (and none present)
#   5 ACTION REQUIRED   either defect condition is present — never 0 on a partial fix
# Never 1: a present defect is an expected own-cycle-remediation state, not a regression.
# Never a vacuous 0: every path that cannot evaluate both limbs exits 3.
#
# EXECUTION-RISK ACCEPTANCE (RULING A, recorded as required; wording CORRECTED in round 2
# to state what is actually enforced): this probe executes whatever function body sits at
# the pinned path on main at sweep time. Accepted because the trust boundary is unchanged:
# the sweeper already executes repo-owned code from the same checkout. Credential posture,
# precisely: the enrollment directive carries no secrets= clause, so no env-borne secrets
# are forwarded and all LINKEDIN_* values the probe sets are dummy literals — BUT the
# sweeper's env -i launcher forwards HOME, so HOME-resident files (e.g. ~/.netrc) remain
# READABLE by the eval'd body. The mitigations are: a static bypass-form gate (any
# network/credential tool invocation inside the eval'd bodies in a command/env-builtin-
# prefix, absolute-path, /dev/tcp|/dev/udp, or bare-unstubbed form => exit 3 BEFORE any
# run), plus pre-eval stubs for every network/credential helper re-asserted after eval.
# Bypass forms outside the gate's recognition (bash -c, xargs, eval-in-body, command names
# built by concatenation) and HOME-resident file reads remain accepted execution risk
# under the same-trust-boundary acceptance. Every detected anomaly exits 3, never 0.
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
# RESIDUAL (round-2 class fix applied; each direction restated with its enforcement):
#   - CLOSED: the old s2_filter bare-token limb could clear S2 on a mere "filter" token
#     (debug echo, mention-counting grep) with no real filter — the undisclosed fail-open
#     direction. Removed entirely; the behavioral mention-scrub check replaces it, so token
#     presence no longer clears anything (pinned by the .test.sh mention-counting row).
#   - CLOSED: the old claim vocabulary's false-0 class (a reworded claim outside the
#     vocabulary read absent => 0). Now: no confident claim + no marker + no filter => 3.
#   - CLOSED (P1-A): the S1 success-line recognizer was vocabulary-bound — a reworded
#     unconditional success line on a failed post read 'absent' => 0. Now any completion-
#     claim-shaped, mixed, or unrecognized output line reads unevaluable (3), never
#     absent; 'absent' requires rc=0 AND every captured line error-shaped or empty.
#   - CLOSED (P1-Ba): mention-ABSENCE in the emitted output was inferred as filter-
#     PRESENCE ('implemented' was the default else). Now 'implemented' requires the
#     positive control (companion element + mention-bearing element + commentary
#     sentinels + rc=0 + no remnant); otherwise the claim limb decides.
#   - CLOSED (P1-Bb): the mangled-mention detector saw only backslash-escaped mangling.
#     Now any mention remnant (name token, URN raw or percent-encoded, @-bracket residue)
#     in altered form reads unevaluable (3).
#   - CLOSED (P1-Bc): the S1/S2 subshell exit codes were discarded. Both are now gated:
#     non-zero => that limb unevaluable (3).
#   - CLOSED (P2-E): any get_request call counted as read-back. Now only a get_request
#     call AFTER the post call in the recorded call sequence counts.
#   - CLOSED (F8): the comment extractor harvested heredoc body hash-lines as comment
#     text (marker vocabulary inside a heredoc could read S2 absent toward 0). Heredoc
#     bodies are now excluded from comment harvesting; an unterminated heredoc or more
#     than one heredoc operator on a single line reads unconfident => 3. This also closes
#     the old apostrophe-in-heredoc residual (body lines no longer touch quote state).
#   - ACCEPTED fail-safe: a bare historical QUOTE of the old claim with no safeguard
#     statement reads claim-present => 5 (DISSENT 1 accepted residual; quoted spans are not
#     stripped — fail-open parsing was rejected).
#   - ACCEPTED fail-safe: a scrubber that mangles rather than removes mention markup reads
#     unevaluable (3) — now enforced by the remnant detector, not just backslash forms.
#   - ACCEPTED fail-safe: a filter keyed to a different mention shape than the probe's, or
#     one that drops the mention-bearing element / the commentary field entirely, fails the
#     positive control and reads not_implemented, so the claim limb decides (5 while a
#     confident claim stands, else 3 — never 0; absent only via an honest marker, which
#     retires the claim the defect requires).
#   - ACCEPTED fail-safe: a fix shape that terminates the function with a non-zero status
#     after the failed post (e.g. error + return 1) reads unevaluable (3) — the tracker
#     stays open; only a completed run (rc=0) can establish S1-absent.
#   - ACCEPTED boundary: a transform that replaces the mention with an identity-free
#     placeholder while preserving the element and the surrounding commentary meets the
#     positive control and reads 'implemented'; the remnant detector draws the line at any
#     surviving name token, URN, or @-bracket residue.
#   - ACCEPTED execution risk: bypass forms outside the static gate's recognition (bash -c,
#     xargs, eval-in-body, concatenated command names) and HOME-resident file reads remain
#     possible for a malicious target; the trust boundary is repo-owned code in the same
#     checkout (see EXECUTION-RISK ACCEPTANCE). The comment extractor remains quote-aware;
#     lines that cannot be confidently stripped (open quote state) => 3. The eval runs
#     under the probe's own `set -uo pipefail` (no -e), required for the S1 failing-stub
#     semantics and part of the accepted execution risk above.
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

# --- static bypass-form gate (round-2 security fix) ---------------------------------------------
# Network/credential tool invocations inside the eval'd bodies in a form that BYPASSES the
# function stubs — command/env builtin prefix, absolute path, /dev/tcp|/dev/udp — or a bare
# invocation of an unstubbed network tool => exit 3 BEFORE any run. Bare-word calls to the
# stubbed helpers are intercepted by the stubs and are not flagged.

BYPASS_RE='(^|[^[:alnum:]_])(command|env)[[:space:]]+(curl|wget|nc|ncat|netcat|socat|ssh|scp|sftp|ftp|telnet|openssl|git|python3?|perl|ruby|node|php|post_request|get_request|linkedin_authed_curl|handle_response|report_transport_failure)([[:space:]]|$)|/[[:alnum:]_.-]+/(curl|wget|nc|ncat|netcat|socat|ssh|scp|sftp|ftp|telnet|openssl|git|python3?|perl|ruby|node|php)([[:space:]]|$)|/dev/(tcp|udp)'
UNSTUBBED_RE='(^|[;|&])[[:space:]]*(ssh|scp|sftp|ftp|telnet|ncat|netcat|socat|openssl|git|python3?|perl|ruby|node|php)([[:space:]]|$)'

scan_body() { # <fn-name> <body> — refuse bypass-form network/credential invocations
  if grep -qE "$BYPASS_RE" <<<"$2" || grep -qE "$UNSTUBBED_RE" <<<"$2"; then
    cannot "the extracted $1() body invokes a network/credential tool in a bypass form (command/env builtin prefix, absolute path, /dev/tcp|/dev/udp, or a bare unstubbed network tool) — the behavioral run is refused"
  fi
}

scan_body cmd_post_content "$POST_BODY"
scan_body cmd_fetch_activity "$FETCH_BODY"
if [[ "$EVAL_ESC" -eq 1 ]]; then scan_body escape_little_text "$ESC_BODY"; fi

# --- quote-aware comment extraction (RULING EVIDENCE (ii)) -------------------------------------
# Full-line AND trailing comments (whitespace-preceded `#` outside quotes). Fails (nonzero) when
# the quote state cannot be confidently tracked to the end of the body => caller exits 3.
# HEREDOC-AWARE (round-2 fix): heredoc body lines and their delimiter lines are excluded from
# comment harvesting (a `#`-line inside a heredoc body is data, not a comment — harvesting it
# could read marker vocabulary toward S2-absent). An unterminated heredoc, or more than one
# heredoc operator on a single line, reads unconfident => nonzero => caller exits 3.

extract_comments() { # reads a function body on stdin; prints its comment text
  awk '
    {
      if (hdel != "") { # inside a heredoc: body and delimiter lines are never comment text
        line = $0
        if (htabs) sub(/^\t+/, "", line)
        if (line == hdel) hdel = ""
        next
      }
      n = length($0); i = 1; incomment = 0; text = ""; hops = 0
      while (i <= n) {
        c = substr($0, i, 1)
        if (incomment) { text = text c; i++; continue }
        if (sq) { if (c == "\047") sq = 0; i++; continue }
        if (dq) { if (c == "\\") { i += 2; continue } if (c == "\"") dq = 0; i++; continue }
        if (c == "#" && (i == 1 || substr($0, i - 1, 1) ~ /[ \t]/)) { incomment = 1; text = text c; i++; continue }
        if (c == "\047") { sq = 1; i++; continue }
        if (c == "\"") { dq = 1; i++; continue }
        if (c == "\\") { i += 2; continue }
        if (c == "<" && substr($0, i + 1, 1) == "<") {
          if (substr($0, i + 2, 1) == "<") { i += 3; continue } # <<< herestring, not a heredoc
          j = i + 2; strip = 0
          if (substr($0, j, 1) == "-") { strip = 1; j++ }
          while (substr($0, j, 1) ~ /[ \t]/) j++
          q = substr($0, j, 1)
          if (q == "\047" || q == "\"") j++
          d = ""
          while (substr($0, j, 1) ~ /[A-Za-z0-9_]/) { d = d substr($0, j, 1); j++ }
          if (q == "\047" || q == "\"") j++
          if (d ~ /^[A-Za-z_]/) { hops++; hdel = d; htabs = strip }
          i = j; continue
        }
        i++
      }
      if (hops > 1) bad = 1 # more than one heredoc operator on a line: unconfident
      if (incomment) print text
    }
    END { if (sq || dq || hdel != "" || bad) exit 2 } # nonzero sentinel (never 1: the no-exit-1 row greps this file)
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
# The stubbed get_request body carries TWO elements: the mention-bearing element (id
# urn:li:share:1, commentary with the mention wrapped in the sentinels "alpha"/"omega") and a
# clean companion element (id urn:li:share:2). They are the S2 positive control: 'implemented'
# requires both ids AND both sentinels verifiably present in the emitted output, so a scrub is
# distinguishable from an emit that never carried the mention-bearing content at all.
MENTION_BODY='{"elements":[{"id":"urn:li:share:1","commentary":"alpha @[Name](urn:li:person:123) omega","publishedAt":"2027-01-01T00:00:00Z","lifecycleState":"PUBLISHED"},{"id":"urn:li:share:2","commentary":"plain companion update","publishedAt":"2027-01-01T00:00:00Z","lifecycleState":"PUBLISHED"}]}'

# --- stub sets (defined before eval AND re-asserted after eval, RULING A(2)) --------------------

define_stubs_s1() { # S1 run: post_request FAILS; every call is recorded in order (s1_calls)
  post_request() { # records the call, then FAILS (the S1 failing-stub semantics)
    printf 'post\n' >> "$WORK/s1_calls"
    printf 'stub: post_request failed (probe stub)\n' >&2
    return 1
  }
  get_request() { printf 'get\n' >> "$WORK/s1_calls"; return 0; }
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
# S1 fail-closed content classification (round-2 class fix): per captured output line,
# completion-claim-shaped vs error-shaped vocabulary. A line matching both is mixed
# (unclassifiable); a line matching neither is unrecognized. Neither may read 'absent'.
CLAIM_RE='\b(posted|published|publish|success|successful|succeed|succeeded|done|complete|completed|live|created|shared|sent|uploaded|finished|confirmed)\b'
ERR_RE='\b(error|err|failed|failure|fail|unable|cannot|denied|invalid|missing|required|exceeds|exceeded|abort|aborted|warning|problem)\b'
# S2 mention-remnant detector (round-2 class fix): any surviving mention token in altered form
# (name token, URN raw or percent-encoded, @-bracket residue) => unevaluable, never 'implemented'.
REMNANT_RE='name|urn:li:person|urn%3ali|@[][()]'

# --- S1 behavioral run: does the success line survive a FAILED post with no read-back? ---------

( # subshell: ONLY the extracted bodies are eval'd (RULING A(1))
  define_stubs_s1
  if [[ "$EVAL_ESC" -eq 1 ]]; then eval "$ESC_BODY"; fi
  eval "$POST_BODY"
  define_stubs_s1 # re-assert: nothing the extracted text defined may displace a stub
  cmd_post_content --text 'probe silent-2xx text'
) >"$WORK/s1.out" 2>"$WORK/s1.err"
s1_rc=$?

s1_state='unevaluable'
s1_reason=''
if [[ -f "$WORK/s1_network" ]]; then
  s1_reason="an unstubbed network/credential helper was reached during the S1 run: $(grep -m1 . "$WORK/s1_network")"
elif grep -qE "$ANOMALY_RE" "$WORK/s1.err"; then
  s1_reason="the extracted cmd_post_content hit an anomaly during the S1 run: $(grep -m1 -E "$ANOMALY_RE" "$WORK/s1.err")"
elif [[ ! -f "$WORK/s1_calls" ]] || ! grep -q '^post$' "$WORK/s1_calls"; then
  s1_reason='cmd_post_content did not call post_request — the S1 shape is unrecognizable'
elif [[ "$s1_rc" -ne 0 ]]; then
  s1_reason="the S1 run terminated abnormally (rc=$s1_rc) after the post call — a partial run cannot establish suppression"
else
  s1_all="$(cat "$WORK/s1.out" "$WORK/s1.err")"
  # read-back positive control (round-2 fix): only a get_request call AFTER the post call in
  # the recorded call sequence counts; an unrelated pre-post lookup does not.
  s1_readback=0
  if awk '$0=="post"{p=NR} $0=="get" && p>0 && NR>p {f=1} END{exit(f?0:1)}' "$WORK/s1_calls"; then
    s1_readback=1
  fi
  if grep -qiE '(post|creat)[^.]*(success|succeed)|(success|succeed)[^.]*(post|creat)' <<<"$s1_all"; then
    if [[ "$s1_readback" -eq 1 ]]; then
      s1_state='absent'
      s1_reason='read-back performed (get_request called after the post call)'
    else
      s1_state='present'
    fi
  else
    # fail-closed content classification: 'absent' requires POSITIVE evidence — the run
    # completed (rc=0, gated above) and every captured non-empty line is error-shaped.
    # Claim-shaped, mixed, or unrecognized lines read unevaluable, never absent.
    s1_claim=0; s1_mixed=0; s1_neutral=0
    while IFS= read -r s1_line; do
      [[ "$s1_line" =~ ^[[:space:]]*$ ]] && continue
      s1_c=0; s1_e=0
      grep -qiE "$CLAIM_RE" <<<"$s1_line" && s1_c=1
      grep -qiE "$ERR_RE" <<<"$s1_line" && s1_e=1
      if [[ "$s1_c" -eq 1 && "$s1_e" -eq 1 ]]; then s1_mixed=$((s1_mixed + 1))
      elif [[ "$s1_c" -eq 1 ]]; then s1_claim=$((s1_claim + 1))
      elif [[ "$s1_e" -eq 0 ]]; then s1_neutral=$((s1_neutral + 1)); fi
    done <<<"$s1_all"
    if [[ "$s1_mixed" -gt 0 ]]; then
      s1_reason='the captured output mixes completion-claim and error vocabulary on the same line — cannot classify'
    elif [[ "$s1_claim" -gt 0 ]]; then
      s1_reason='the captured output carries completion-claim-shaped language outside the recognized success vocabulary — a reworded success claim cannot be established absent'
    elif [[ "$s1_neutral" -gt 0 ]]; then
      s1_reason='the captured output carries a line that is neither error-shaped nor claim-shaped — suppression cannot be established'
    else
      s1_state='absent'
      s1_reason='the run completed (rc=0) and every captured output line is error-shaped or empty — positive suppression evidence'
    fi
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
s2_rc=$?

filter_state='unevaluable'
filter_reason=''
if [[ -f "$WORK/s2_network" ]]; then
  filter_reason="an unstubbed network/credential helper was reached during the S2 run: $(grep -m1 . "$WORK/s2_network")"
elif grep -qE "$ANOMALY_RE" "$WORK/s2.err"; then
  filter_reason="the extracted cmd_fetch_activity hit an anomaly during the S2 run: $(grep -m1 -E "$ANOMALY_RE" "$WORK/s2.err")"
elif [[ -f "$WORK/s2_post_calls" ]]; then
  filter_reason='cmd_fetch_activity called post_request — the filter shape is unrecognizable'
elif [[ ! -f "$WORK/s2_get_calls" ]]; then
  filter_reason='cmd_fetch_activity did not call get_request — the filter behavior cannot be established'
elif [[ "$s2_rc" -ne 0 ]]; then
  filter_reason="the S2 run terminated abnormally (rc=$s2_rc) — a partial run cannot establish the filter behavior"
elif [[ ! -s "$WORK/s2.out" ]]; then
  filter_reason='cmd_fetch_activity emitted no output — the filter behavior cannot be established'
elif grep -qF "$MENTION" "$WORK/s2.out"; then
  filter_state='not_implemented'
elif grep -qiE "$REMNANT_RE" "$WORK/s2.out"; then
  filter_reason='the emitted output carries a mention remnant (name token, URN, or @-bracket residue) in an altered form — unrecognized transform'
else
  # positive control for 'implemented' (round-2 class fix): the run completed (rc=0, gated
  # above), the mention-bearing input was delivered (get_request called, gated above), and
  # the emitted output verifiably carries the companion element, the mention-bearing
  # element, and the surrounding commentary sentinels — the mention was verifiably
  # transformed in place, not merely absent from an emit that never carried it.
  if grep -qF 'urn:li:share:2' "$WORK/s2.out" \
     && grep -qF 'urn:li:share:1' "$WORK/s2.out" \
     && grep -qF 'alpha' "$WORK/s2.out" \
     && grep -qF 'omega' "$WORK/s2.out"; then
    filter_state='implemented'
  else
    filter_state='not_implemented'
    filter_reason='no positive filter evidence — the companion element, the mention-bearing element, or the commentary sentinels are missing from the emitted output'
  fi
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
  s2_reason="no claim-class comment shape, no honest-re-documentation marker, and no behavioral filter established${filter_reason:+ ($filter_reason)} — cannot establish"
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
