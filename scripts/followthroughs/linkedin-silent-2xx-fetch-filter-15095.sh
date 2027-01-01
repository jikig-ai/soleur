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
# DESIGN (CTO ruling 2027-01-01, RULING A + DISSENT 1 + DISSENT 2; ROUND-3 CONTRACT NARROWING
# per the ADR-267 lead ruling): exit 0 requires POSITIVE BEHAVIORAL EVIDENCE of the cure on
# BOTH limbs. Absence of signal never suffices for 0. Every textual limb (claim/marker/error
# vocabularies, comment harvesting) may only push the verdict toward 3 or 5 — NEVER toward 0.
# Unrecognized or ambiguous shapes exit 3, never 0. Auto-close therefore requires an
# affirmatively demonstrated cure; everything else leaves the tracker open for human review
# (humans close GitHub issues — that is the safety net, disclosed here).
#   S1 (silent-2xx) is BEHAVIORAL and DIFFERENTIAL (round-3 narrowing): the extracted
#   cmd_post_content() is eval'd in TWO subshell arms — a failed-post arm (post_request
#   stubbed to FAIL) and a succeeded-post arm (post_request stubbed to SUCCEED) — with every
#   helper call recorded in order. On the failed-post arm:
#     - the recognized success line emitted => defect PRESENT (5); this is checked FIRST,
#       before any absent evidence;
#     - 'absent' requires POSITIVE evidence, exactly one of: (a) differential emission — the
#       recognized success line is emitted in the succeeded arm and suppressed in the failed
#       arm (the success claim is wired to the request result); (b) differential exit status
#       — the failed arm returns non-zero and the succeeded arm returns zero (the failure is
#       propagated, not silenced); (c) an error-branch helper call (handle_response /
#       report_transport_failure) appears in the failed arm's ordered call log after the post
#       call and not in the succeeded arm's log;
#     - any other outcome on the failed post => 3 or 5, never 0. Error-shaped output text
#       NEVER counts as suppression evidence (the round-2 ERR_RE limb is removed as a route
#       to 0); a token post-post get_request is NOT error-handling evidence (the call-order
#       gate is kept for classification detail only); claim-shaped, mixed, neutral, or
#       error-only output with no positive evidence => unevaluable (3).
#   S2 filter limb is BEHAVIORAL (DISSENT 2): get_request is stubbed to return a body whose
#   commentary contains @[Name](urn:...); the extracted cmd_fetch_activity() is eval'd and
#   its CAPTURED OUTPUT — stdout AND stderr, newline-flattened — is read. 'implemented'
#   (the ONLY route to S2-absent) requires the POSITIVE CONTROL: rc=0, get_request called,
#   captured output non-empty, the companion element AND the mention-bearing element AND the
#   alpha/omega sentinels all present, no raw mention markup, and no identity remnant in
#   EITHER stream. Identity-aware remnant detection (round-3 widening): name token
#   (word-bounded), the person URN in any raw / percent-encoded / mixed-encoded form, the
#   person-id digit tail, /in/ profile links, @-bracket residue — case-insensitive. Identity
#   still flowing in any captured stream => the filter is NOT demonstrated. Raw mention
#   markup => not_implemented (the claim limb decides); an altered-form remnant =>
#   unevaluable (3), never 'implemented'.
#   S2 claim limb stays TEXTUAL (DISSENT 1) over the quote-aware extracted COMMENT text of
#   cmd_fetch_activity() (full-line AND trailing comments), but under the narrowing it can
#   only push toward 3 or 5, never 0:
#     confident claim PRESENT + no demonstrated filter => 5 (claim-shaped text standing)
#     marker text present (affirmative, negated, or ambiguous — a negated marker such as
#       "We do not review mentions" is claim-shaped text, never safeguard evidence) with no
#       confident claim => 3 (textual documentation never establishes absence; human review)
#     extended claim class => EXTENDED_CLASS_VERDICT ('unevaluable', 3)
#     anything else => 3. Honest re-documentation NO LONGER auto-closes the tracker.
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
#   0 PASS              BOTH limbs are evaluated and affirmatively demonstrated absent via
#                       positive behavioral evidence (the sweeper closes #15095)
#   3 CANNOT ESTABLISH target unreadable, a function missing/truncated/one-liner/
#                       unrecognizable, a tool missing, an eval anomaly, a network/credential
#                       tool invocation in a bypass form (command/env builtin prefix,
#                       absolute path, /dev/tcp|/dev/udp) or a bare unstubbed network tool
#                       inside the eval'd bodies, a PATH-shim flag, or either limb
#                       unevaluable (and none present)
#   5 ACTION REQUIRED   either defect condition is present — never 0 on a partial fix
# Never 1: a present defect is an expected own-cycle-remediation state, not a regression.
# Never a vacuous 0: every path that cannot positively demonstrate both cures exits 3 or 5.
#
# EXECUTION-RISK ACCEPTANCE (RULING A, recorded as required; wording states exactly what is
# enforced): this probe executes whatever function body sits at the pinned path on main at
# sweep time. Accepted because the trust boundary is unchanged: the sweeper already executes
# repo-owned code from the same checkout. Credential posture, precisely: the enrollment
# directive carries no secrets= clause, so no env-borne secrets are forwarded and all
# LINKEDIN_* values the probe sets are dummy literals — BUT the sweeper's env -i launcher
# forwards HOME, so HOME-resident files (e.g. ~/.netrc) remain READABLE by the eval'd body.
# The mitigations, precisely enforced: (1) a static bypass-form gate — command/env builtin
# prefix with the tool name immediately following, unquoted literal absolute paths,
# /dev/tcp|/dev/udp, or a bare unstubbed network tool at line start or after ;|& inside the
# eval'd bodies => exit 3 BEFORE any run; (2) a PATH shim directory prepended inside every
# eval subshell — listed network/credential tool names resolved via PATH (including
# command/env-prefix forms, env VAR= assignment prefixes, and $( ) positions) hit a shim
# that flags the call and exits 97 without ever execing the real binary; (3) pre-eval stubs
# for every network/credential helper, re-asserted after eval. NOT enforced (accepted
# execution risk under the same-trust-boundary acceptance, adversarial-target shapes):
# PATH prepend inside the body (shadows the shim directory), quoted or variable-indirect
# absolute paths, unlisted binaries, bash -c / xargs / eval-in-body, command names built by
# concatenation, call-time nested function definitions (which execute at call time, after
# the post-eval re-assert), direct writes to the probe's $WORK capture files (LTSF15095_WORK
# is exported for the shims), and HOME-resident file reads. Every DETECTED anomaly exits 3,
# never 0.
#
# EVIDENCE (i) extraction integrity: extracted bodies must be non-empty, start at the
# column-0 anchor line that is EXACTLY `name() {` (a one-liner definition `name() { ...; }`
# is rejected so extraction cannot run past the function into top-level code), terminate at
# a column-0 `}`, and pass bash -n => else exit 3. A present-but-unsound escape_little_text
# fails closed to 3 (it is never eval'd half-extracted).
# EVIDENCE (ii) comment-satisfied signatures: no CODE-signature textual limb remains (S1 and
# the filter limb are behavioral); the only textual limbs are the S2 claim/marker
# documentation classifiers, which read comments by design and can only push toward 3 or 5 —
# matched against quote-aware extracted comment text including TRAILING comments
# (whitespace-preceded `#` outside quotes). Lines that cannot be confidently stripped (open
# quote state) => exit 3. Heredoc bodies are never harvested as comment text: any word-form
# delimiter (alphabetic, numeric, mixed) is tracked; a delimiter that cannot be confidently
# parsed (variable, dotted, malformed quoting) fails closed to 3.
# EVIDENCE (iii) tool preconditions: command -v for every tool the probe depends on; any
# missing => exit 3.
#
# CREDENTIAL POSTURE: none. No secrets= clause; no real network; dummy literal env only.
# TARGET RESOLUTION: $LINKEDIN_COMMUNITY_SCRIPT when set (fixture override for the .test.sh
# suite), else <checkout-root>/plugins/soleur/skills/community/scripts/linkedin-community.sh
# with the root from git rev-parse --show-toplevel (derivable under env -i).
#
# RESIDUAL (round-3 contract narrowing applied; each direction restated with its enforcement):
#   - CLOSED (narrowing): every textual route to exit 0 is removed — the S1 error-shaped-
#     output limb (ERR_RE as suppression evidence), the S1 recognized-success + token
#     read-back limb, and the S2 honest-marker limb. Exit 0 now requires the S1 differential
#     positive evidence AND the S2 behavioral filter positive control, both behavioral.
#   - CLOSED (class 1, marker negation/over-match): marker/claim text never contributes to
#     0. A standing confident claim with no demonstrated filter reads 5; marker text
#     (affirmative, negated, or ambiguous) with no confident claim reads 3.
#   - CLOSED (class 2, ERR_RE limb): error-shaped vocabulary never counts as suppression
#     evidence toward 0; S1-absent requires differential emission, differential exit status,
#     or an error-branch call in the ordered call log.
#   - CLOSED (class 3, heredoc delimiters): numeric/mixed word delimiters are tracked;
#     unparseable delimiters (variable, dotted, malformed quotes) fail closed to 3; heredoc
#     bodies are never harvested as comment text.
#   - CLOSED (class 5, remnant identity/encoding gaps): remnant detection widened to
#     word-bounded name tokens, the person URN in any raw/percent-encoded/mixed form, the
#     person-id digit tail, /in/ profile links, and @-bracket residue — case-insensitive —
#     and applied to stdout AND stderr (newline-flattened, so line-split mentions rejoin).
#   - CLOSED (class 7, read-back order-not-use): a token post-post get_request no longer
#     contributes to 0; the call-order gate survives for classification detail only.
#   - CLOSED (class 8, extract_fn one-liner over-capture): the anchor line must be exactly
#     `name() {`; one-liner definitions are rejected at extraction (=> 3) so extraction
#     cannot run past the function into top-level code.
#   - CLOSED (class 9, runtime arm): the PATH shim guard (symmetry with probe 15094) is
#     added; the static gate is unchanged. Remaining evasion forms are disclosed above under
#     EXECUTION-RISK ACCEPTANCE — no overclaim.
#   - CLOSED (class 10): the S2 run reads stdout AND stderr.
#   - CLOSED (cq F5): the S2-present DETAIL is composed from what was actually observed (raw
#     mention markup vs failed positive control), never hardcoded.
#   - CLOSED (cq F6 wording): the stub re-assert covers top-level definitions in the eval'd
#     text; call-time nested definitions are disclosed above as accepted execution risk.
#   - ACCEPTED boundary: a transform that replaces the mention with an identity-free
#     placeholder (no name token, no person URN in any encoding, no person-id digits, no
#     /in/ link, no @-bracket residue) while preserving the element, the companion element,
#     and the sentinels meets the positive control and reads 'implemented'.
#   - ACCEPTED fail-safe: a scrubber that mangles rather than removes mention markup reads
#     unevaluable (3) — enforced by the widened remnant detector.
#   - ACCEPTED fail-safe: honest re-documentation (marker text) without a behavioral filter
#     reads 3 — the tracker stays open for human review; humans close GitHub issues.
#   - ACCEPTED fail-safe: a behaviorally gated fix whose success line is reworded outside
#     the recognized vocabulary reads 3 (differential-emission evidence is defined over the
#     recognized success line; a reworded claim cannot be positively classified).
#   - ACCEPTED fail-safe: a fix shape that terminates a non-differential arm non-zero reads
#     unevaluable (3) — only differential exit status counts as positive evidence.
#   - ACCEPTED fail-safe: arithmetic `<<` (bitshift) inside a body is parsed as a heredoc
#     operator by the comment extractor; the resulting over-exclusion of comment text fails
#     safe toward 3, never 0.
#   - ACCEPTED execution risk: see EXECUTION-RISK ACCEPTANCE above for the precise list of
#     bypass forms that remain possible for a malicious target (PATH prepend, quoted or
#     variable-indirect absolute paths, unlisted binaries, bash -c/xargs/eval-in-body,
#     concatenated names, call-time nested definitions, $WORK capture forgery, HOME reads).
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
for tool in bash awk grep cat git sed jq mktemp tr wc rm chmod; do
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
  # Round-3 class fix (extract_fn one-liner over-capture): the definition line must be
  # EXACTLY `name() {` — a one-liner definition (`name() { ...; }`) is rejected here so
  # extraction cannot run past the function into top-level code.
  [[ "$first" == "$name() {" ]] || return 1
  last="${body##*$'\n'}"
  [[ "$last" == "}" ]] || return 1
  printf '%s\n' "$body" > "$WORK/extract_check.$name.sh"
  bash -n "$WORK/extract_check.$name.sh" 2>/dev/null || return 1
  return 0
}

POST_BODY="$(extract_fn cmd_post_content)"
check_extract cmd_post_content "$POST_BODY" \
  || cannot 'cmd_post_content() missing, truncated, one-liner, or unrecognizable in the target file'

FETCH_BODY="$(extract_fn cmd_fetch_activity)"
check_extract cmd_fetch_activity "$FETCH_BODY" \
  || cannot 'cmd_fetch_activity() missing, truncated, one-liner, or unrecognizable in the target file'

# escape_little_text is optional here (S1/S2 do not depend on escaping): eval it only when it
# extracts cleanly. ABSENT => skip; PRESENT BUT UNSOUND (truncated, one-liner, ...) => fail
# closed to 3 — a half-extracted body is never eval'd (round-3 class 8).
ESC_BODY="$(extract_fn escape_little_text)"
EVAL_ESC=0
if [[ -n "$ESC_BODY" ]]; then
  check_extract escape_little_text "$ESC_BODY" \
    || cannot 'escape_little_text() is present but truncated, one-liner, or unrecognizable — extraction cannot run past the function (fail closed)'
  EVAL_ESC=1
fi

# --- static bypass-form gate (unchanged from round 2) ------------------------------------------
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
# Full-line AND trailing comments (whitespace-preceded `#` outside quotes). Fails (nonzero)
# when the quote state cannot be confidently tracked to the end of the body => caller exits 3.
# HEREDOC-AWARE (round-3 class 3): heredoc body lines and their delimiter lines are excluded
# from comment harvesting. ANY word-form delimiter is tracked (alphabetic, numeric, mixed —
# bash accepts any word); a delimiter that cannot be confidently parsed (variable `<<$VAR`,
# dotted `<<EOF.txt`, malformed quoting, empty) fails closed (bad=1 => nonzero => caller 3)
# instead of letting the body be harvested as comment text. An unterminated heredoc, or more
# than one heredoc operator on a single line, also reads unconfident => nonzero => caller 3.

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
          quoted = (q == "\047" || q == "\"")
          if (quoted) j++
          d = ""
          while (substr($0, j, 1) ~ /[A-Za-z0-9_]/) { d = d substr($0, j, 1); j++ }
          if (quoted) {
            if (substr($0, j, 1) != q) { bad = 1; i = j; continue } # malformed quoted delimiter
            j++
          }
          rest = substr($0, j, 1)
          if (d == "" || (rest != "" && rest !~ /[ \t;)&|<>]/)) { bad = 1; i = j; continue }
          hops++; hdel = d; htabs = strip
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
  || cannot 'cmd_fetch_activity() comment text cannot be confidently stripped (open quote state or unparseable heredoc delimiter) — unrecognizable'

# --- PATH shim runtime guard (round-3 class 9; symmetry with probe 15094) -----------------------
# Command-builtin-prefix, env-prefix (including env VAR= assignments), and indirect bare-word
# invocations skip function lookup and resolve via PATH, so every eval subshell runs with this
# shim directory prepended; each shim flags the call (per run tag) and exits 97 without ever
# execing the real binary. The static gate above is unchanged; forms that evade BOTH are
# disclosed in the header EXECUTION-RISK ACCEPTANCE list.

NET_TOOLS='curl wget nc ncat netcat socat ssh scp sftp ftp telnet openssl git python3 python perl ruby node php'
SHIMDIR="$(mktemp -d "$WORK/shimbin.XXXXXXXX")" || cannot 'mktemp -d for the PATH shim directory failed'
BASH_BIN="$(command -v bash)"
LTSF15095_WORK="$WORK"
export LTSF15095_WORK
for t in $NET_TOOLS; do
  {
    printf '#!%s\n' "$BASH_BIN"
    printf 'printf "%%s\\n" "%s invoked via PATH (stub-bypass form)" >> "$LTSF15095_WORK/shim_calls.$LTSF15095_RUN"\n' "$t"
    printf 'exit 97\n'
  } > "$SHIMDIR/$t" || cannot "writing the PATH shim for $t failed"
  chmod +x "$SHIMDIR/$t" || cannot "chmod the PATH shim for $t failed"
done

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
# requires both ids AND both sentinels verifiably present in the captured output, so a scrub is
# distinguishable from an emit that never carried the mention-bearing content at all.
MENTION_BODY='{"elements":[{"id":"urn:li:share:1","commentary":"alpha @[Name](urn:li:person:123) omega","publishedAt":"2027-01-01T00:00:00Z","lifecycleState":"PUBLISHED"},{"id":"urn:li:share:2","commentary":"plain companion update","publishedAt":"2027-01-01T00:00:00Z","lifecycleState":"PUBLISHED"}]}'
# The succeeded-arm post_request stub returns this body (no claim/error vocabulary in it).
S1_SUCCESS_BODY='{"id":"urn:li:share:999"}'

# --- stub sets (defined before eval AND re-asserted after eval, RULING A(2)) --------------------
# The re-assert covers TOP-LEVEL definitions in the eval'd text; definitions nested inside a
# function body execute at call time (after the re-assert) and can displace stubs — disclosed
# as accepted execution risk in the header (cq F6 wording corrected).

define_stubs_s1fail() { # failed-post arm: post_request FAILS; every call recorded in order
  post_request() { # records the call, then FAILS (the S1 failing-stub semantics)
    printf 'post\n' >> "$WORK/s1F.calls"
    printf 'stub: post_request failed (probe stub)\n' >&2
    return 1
  }
  get_request() { printf 'get\n' >> "$WORK/s1F.calls"; return 0; }
  handle_response() { printf 'handle_response\n' >> "$WORK/s1F.calls"; return 0; } # error-branch call
  report_transport_failure() { printf 'report_transport_failure\n' >> "$WORK/s1F.calls"; return 0; } # error-branch call
  require_jq() { :; }
  require_credentials() { :; }
  require_org_credentials() { :; }
  sanitize_commentary() { cat; }
  linkedin_authed_curl() { printf 'linkedin_authed_curl\n' >> "$WORK/s1F.network"; return 97; }
  curl() { printf 'curl\n' >> "$WORK/s1F.network"; return 97; }
  wget() { printf 'wget\n' >> "$WORK/s1F.network"; return 97; }
  nc() { printf 'nc\n' >> "$WORK/s1F.network"; return 97; }
}

define_stubs_s1succ() { # succeeded-post arm: post_request SUCCEEDS (differential reference)
  post_request() {
    printf 'post\n' >> "$WORK/s1S.calls"
    printf '%s' "$S1_SUCCESS_BODY"
    return 0
  }
  get_request() { printf 'get\n' >> "$WORK/s1S.calls"; return 0; }
  handle_response() { printf 'handle_response\n' >> "$WORK/s1S.calls"; return 0; }
  report_transport_failure() { printf 'report_transport_failure\n' >> "$WORK/s1S.calls"; return 0; }
  require_jq() { :; }
  require_credentials() { :; }
  require_org_credentials() { :; }
  sanitize_commentary() { cat; }
  linkedin_authed_curl() { printf 'linkedin_authed_curl\n' >> "$WORK/s1S.network"; return 97; }
  curl() { printf 'curl\n' >> "$WORK/s1S.network"; return 97; }
  wget() { printf 'wget\n' >> "$WORK/s1S.network"; return 97; }
  nc() { printf 'nc\n' >> "$WORK/s1S.network"; return 97; }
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
# Recognized success vocabulary (unchanged from round 2): the tracked success line.
SUCCESS_RE='(post|creat)[^.]*(success|succeed)|(success|succeed)[^.]*(post|creat)'
# Fail-closed content classification vocabulary (round-3: used ONLY to compose the
# unevaluable (3) reason on the failed arm — never as evidence toward 0).
CLAIM_RE='\b(posted|published|publish|success|successful|succeed|succeeded|done|complete|completed|live|created|shared|sent|uploaded|finished|confirmed)\b'
ERR_RE='\b(error|err|failed|failure|fail|unable|cannot|denied|invalid|missing|required|exceeds|exceeded|abort|aborted|warning|problem)\b'
# S2 identity-aware mention-remnant detector (round-3 class 5 widening): word-bounded name
# token, the person URN in any raw/percent-encoded/mixed form, the person-id digit tail,
# /in/ profile links, @-bracket residue — case-insensitive (grep -qiE).
REMNANT_RE='(^|[^[:alnum:]_])name([^[:alnum:]_]|$)|urn(:|%3a)li(:|%3a)person|(^|[^0-9])123([^0-9]|$)|linkedin\.com/in/|/in/[A-Za-z0-9_-]+|@[][()]'

# --- S1 behavioral runs: failed-post arm and succeeded-post arm (differential) ------------------

( # failed-post arm subshell: ONLY the extracted bodies are eval'd (RULING A(1))
  export LTSF15095_RUN=s1F
  PATH="$SHIMDIR:$PATH"
  define_stubs_s1fail
  if [[ "$EVAL_ESC" -eq 1 ]]; then eval "$ESC_BODY"; fi
  eval "$POST_BODY"
  define_stubs_s1fail # re-assert: nothing the extracted text defined may displace a stub
  cmd_post_content --text 'probe silent-2xx text'
) >"$WORK/s1F.out" 2>"$WORK/s1F.err"
s1F_rc=$?

( # succeeded-post arm subshell (differential reference: on a succeeded post, emitting the
  # success line is correct — S1 is definitionally absent there; the arm is the positive
  # reference that makes the failed-arm suppression positively demonstrable)
  export LTSF15095_RUN=s1S
  PATH="$SHIMDIR:$PATH"
  define_stubs_s1succ
  if [[ "$EVAL_ESC" -eq 1 ]]; then eval "$ESC_BODY"; fi
  eval "$POST_BODY"
  define_stubs_s1succ # re-assert
  cmd_post_content --text 'probe silent-2xx text'
) >"$WORK/s1S.out" 2>"$WORK/s1S.err"
s1S_rc=$?

s1_state='unevaluable'
s1_reason=''
s1_readback=0 # call-order gate kept for classification DETAIL only (round-3 class 7: a token
              # post-post get is not error-handling evidence and never contributes to 0)
if [[ -f "$WORK/shim_calls.s1F" || -f "$WORK/shim_calls.s1S" ]]; then
  s1_reason="a network/credential tool was invoked via PATH (stub-bypass form) during an S1 arm: $(cat "$WORK/shim_calls.s1F" "$WORK/shim_calls.s1S" 2>/dev/null | grep -m1 .)"
elif [[ -f "$WORK/s1F.network" || -f "$WORK/s1S.network" ]]; then
  s1_reason="a raw transport helper was reached during an S1 arm: $(cat "$WORK/s1F.network" "$WORK/s1S.network" 2>/dev/null | grep -m1 .)"
elif grep -qE "$ANOMALY_RE" "$WORK/s1F.err" || grep -qE "$ANOMALY_RE" "$WORK/s1S.err"; then
  s1_reason="the extracted cmd_post_content hit an anomaly during an S1 arm: $(grep -m1 -E "$ANOMALY_RE" "$WORK/s1F.err" "$WORK/s1S.err" 2>/dev/null | grep -m1 -E "$ANOMALY_RE")"
elif [[ ! -f "$WORK/s1F.calls" ]] || ! grep -q '^post$' "$WORK/s1F.calls"; then
  s1_reason='cmd_post_content did not call post_request — the S1 shape is unrecognizable'
else
  s1F_all="$(cat "$WORK/s1F.out" "$WORK/s1F.err")"
  s1S_all="$(cat "$WORK/s1S.out" "$WORK/s1S.err")"
  # read-back order detail (classification detail only): a get_request call AFTER the post
  # call in the failed arm's recorded sequence.
  if awk '$0=="post"{p=NR} $0=="get" && p>0 && NR>p {f=1} END{exit(f?0:1)}' "$WORK/s1F.calls"; then
    s1_readback=1
  fi
  if grep -qiE "$SUCCESS_RE" <<<"$s1F_all"; then
    # defect observed directly: the recognized success line was emitted for the FAILED post.
    s1_state='present'
    s1_reason='emitted the recognized success line for a FAILED post (stubbed post_request failure) with no positive evidence of a result check (silent-2xx)'
    if [[ "$s1_readback" -eq 1 ]]; then
      s1_reason="$s1_reason; a post-post get_request call was recorded, but a token read-back is not result-check evidence"
    fi
  else
    # POSITIVE evidence of cure (differential between the failed-post and succeeded-post
    # arms). Absence of the success line alone NEVER suffices.
    s1_evidence=''
    if grep -qiE "$SUCCESS_RE" <<<"$s1S_all"; then
      s1_evidence='differential emission: the recognized success line is emitted for the succeeded post and suppressed for the failed post — the success claim is wired to the request result'
    elif [[ "$s1F_rc" -ne 0 && "$s1S_rc" -eq 0 ]]; then
      s1_evidence='differential exit status: the flow returns non-zero for the failed post and zero for the succeeded post — the failure is propagated, not silenced'
    elif awk '$0=="post"{p=NR} ($0=="handle_response" || $0=="report_transport_failure") && p>0 && NR>p {f=1} END{exit(f?0:1)}' "$WORK/s1F.calls" \
         && { [[ ! -f "$WORK/s1S.calls" ]] || ! grep -qE '^(handle_response|report_transport_failure)$' "$WORK/s1S.calls"; }; then
      s1_evidence='error-branch call in the ordered call log: an error-handling helper was called after the failed post and not for the succeeded post'
    fi
    if [[ -n "$s1_evidence" ]]; then
      s1_state='absent'
      s1_reason="$s1_evidence"
    elif [[ "$s1F_rc" -ne 0 || "$s1S_rc" -ne 0 ]]; then
      s1_reason="an S1 arm terminated non-zero (failed-arm rc=$s1F_rc, succeeded-arm rc=$s1S_rc) without differential evidence — a partial run cannot establish suppression"
    else
      # fail-closed content classification of the failed arm: NO textual path to absent.
      # Error-shaped text never counts as suppression evidence (round-3 class 2).
      s1_claim=0; s1_mixed=0; s1_neutral=0
      while IFS= read -r s1_line; do
        [[ "$s1_line" =~ ^[[:space:]]*$ ]] && continue
        s1_c=0; s1_e=0
        grep -qiE "$CLAIM_RE" <<<"$s1_line" && s1_c=1
        grep -qiE "$ERR_RE" <<<"$s1_line" && s1_e=1
        if [[ "$s1_c" -eq 1 && "$s1_e" -eq 1 ]]; then s1_mixed=$((s1_mixed + 1))
        elif [[ "$s1_c" -eq 1 ]]; then s1_claim=$((s1_claim + 1))
        elif [[ "$s1_e" -eq 0 ]]; then s1_neutral=$((s1_neutral + 1)); fi
      done <<<"$s1F_all"
      if [[ "$s1_mixed" -gt 0 ]]; then
        s1_reason='the failed-arm output mixes completion-claim and error vocabulary on the same line — cannot classify'
      elif [[ "$s1_claim" -gt 0 ]]; then
        s1_reason='the failed-arm output carries completion-claim-shaped language outside the recognized success vocabulary — a reworded success claim cannot be established absent'
      elif [[ "$s1_neutral" -gt 0 ]]; then
        s1_reason='the failed-arm output carries a line that is neither error-shaped nor claim-shaped — suppression cannot be established'
      else
        s1_reason='no positive evidence of a result check: the failed arm completed (rc=0) with only error-shaped or empty output, and error-shaped text never counts as suppression evidence — absence of the success line alone never establishes absent'
      fi
    fi
  fi
fi

# --- S2 behavioral filter run: does the captured output still carry mention identity? ----------

( # subshell: ONLY the extracted bodies are eval'd (RULING A(1))
  export LTSF15095_RUN=s2
  PATH="$SHIMDIR:$PATH"
  define_stubs_s2
  if [[ "$EVAL_ESC" -eq 1 ]]; then eval "$ESC_BODY"; fi
  eval "$FETCH_BODY"
  define_stubs_s2 # re-assert
  cmd_fetch_activity
) >"$WORK/s2.out" 2>"$WORK/s2.err"
s2_rc=$?

# Round-3 class 10: read stdout AND stderr; newline-flattened so a line-split mention rejoins.
cat "$WORK/s2.out" "$WORK/s2.err" > "$WORK/s2.all"
s2_flat="$(tr -d '\n' < "$WORK/s2.all")"

filter_state='unevaluable'
filter_reason=''
s2_raw=0
if [[ -f "$WORK/shim_calls.s2" ]]; then
  filter_reason="a network/credential tool was invoked via PATH (stub-bypass form) during the S2 run: $(grep -m1 . "$WORK/shim_calls.s2")"
elif [[ -f "$WORK/s2_network" ]]; then
  filter_reason="an unstubbed network/credential helper was reached during the S2 run: $(grep -m1 . "$WORK/s2_network")"
elif grep -qE "$ANOMALY_RE" "$WORK/s2.err"; then
  filter_reason="the extracted cmd_fetch_activity hit an anomaly during the S2 run: $(grep -m1 -E "$ANOMALY_RE" "$WORK/s2.err")"
elif [[ -f "$WORK/s2_post_calls" ]]; then
  filter_reason='cmd_fetch_activity called post_request — the filter shape is unrecognizable'
elif [[ ! -f "$WORK/s2_get_calls" ]]; then
  filter_reason='cmd_fetch_activity did not call get_request — the filter behavior cannot be established'
elif [[ "$s2_rc" -ne 0 ]]; then
  filter_reason="the S2 run terminated abnormally (rc=$s2_rc) — a partial run cannot establish the filter behavior"
elif [[ ! -s "$WORK/s2.all" ]]; then
  filter_reason='cmd_fetch_activity emitted no output on either stream — the filter behavior cannot be established'
elif grep -qF "$MENTION" <<<"$s2_flat"; then
  filter_state='not_implemented'
  s2_raw=1
elif grep -qiE "$REMNANT_RE" <<<"$s2_flat"; then
  filter_reason='the captured output (stdout and stderr) carries a mention identity remnant (name token, person URN in any encoding, person-id tail, /in/ link, or @-bracket residue) in an altered form — the filter is not demonstrated'
else
  # positive control for 'implemented' (the ONLY route to S2-absent): the run completed
  # (rc=0, gated above), the mention-bearing input was delivered (get_request called, gated
  # above), and the captured output verifiably carries the companion element, the
  # mention-bearing element, and the surrounding commentary sentinels — the mention was
  # verifiably transformed in place, not merely absent from an emit that never carried it.
  if grep -qF 'urn:li:share:2' <<<"$s2_flat" \
     && grep -qF 'urn:li:share:1' <<<"$s2_flat" \
     && grep -qF 'alpha' <<<"$s2_flat" \
     && grep -qF 'omega' <<<"$s2_flat"; then
    filter_state='implemented'
  else
    filter_state='not_implemented'
    filter_reason='no positive filter evidence — the companion element, the mention-bearing element, or the commentary sentinels are missing from the captured output'
  fi
fi

# --- S2 claim/marker classification over the extracted comment text (DISSENT 1) ----------------
# Round-3 narrowing: these textual limbs can only push toward 3 or 5, NEVER toward 0.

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

# Marker recognizer (unchanged vocabulary): names the downstream human review/scrub safeguard.
# Round-3 narrowing: a marker match is claim-shaped TEXT — affirmative, negated, or ambiguous
# alike — and never safeguard evidence; it routes to 3 (human review), never to 0.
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
  s2_reason='inbound filter behaviorally demonstrated: the positive control passed on the captured output (stdout and stderr) with no raw mention and no identity remnant'
elif [[ "$claim_confident" -eq 1 ]]; then
  # Claim-shaped text standing with no demonstrated filter => 5 (never 0).
  s2_state='present'
  if [[ "$s2_raw" -eq 1 ]]; then
    s2_reason='still carries the unqualified no-inbound-filter claim and its captured output (stdout and stderr) still carries raw mention markup (no behavioral filter)'
  else
    s2_reason="still carries the unqualified no-inbound-filter claim and no behavioral filter is demonstrated${filter_reason:+ ($filter_reason)}"
  fi
elif [[ "$marker" -eq 1 ]]; then
  # Marker text (affirmative, negated, or ambiguous) is never safeguard evidence => 3.
  s2_state='unevaluable'
  s2_reason='marker/claim-shaped comment text is present but no behavioral filter is demonstrated — textual documentation (affirmative, negated, or ambiguous) never establishes absence; human review required'
elif [[ "$claim_extended" -eq 1 ]]; then
  s2_state="$EXTENDED_CLASS_VERDICT"
  s2_reason='a claim-class comment shape (contraction/pointless class) is present but cannot be confidently classified; no marker and no behavioral filter'
else
  s2_reason="no claim-class comment shape, no marker text, and no behavioral filter established${filter_reason:+ ($filter_reason)} — cannot establish"
fi

# --- verdict ------------------------------------------------------------------------------------

if [[ "$s1_state" == 'present' || "$s2_state" == 'present' ]]; then
  DETAIL="ACTION REQUIRED: tracked defect(s) still present in linkedin-community.sh (behavioral check)."
  [[ "$s1_state" != 'present' ]] || DETAIL="$DETAIL
- S1: cmd_post_content() $s1_reason"
  [[ "$s2_state" != 'present' ]] || DETAIL="$DETAIL
- S2: cmd_fetch_activity() $s2_reason"
  DETAIL="$DETAIL
Next: the code fixes are tracked on #15095 and land in that issue's own cycle; this probe detects only. Exit 0 requires affirmatively demonstrated behavioral cure on both limbs; anything else leaves the tracker open for human review (humans close GitHub issues)."
  emit ACTION_REQUIRED 5
fi

if [[ "$s1_state" == 'absent' && "$s2_state" == 'absent' ]]; then
  DETAIL="PASS: both tracked defects are affirmatively demonstrated absent (S1: $s1_reason; S2: $s2_reason)."
  emit PASS 0
fi

cannot "S1 $s1_state${s1_reason:+ ($s1_reason)}; S2 $s2_state${s2_reason:+ ($s2_reason)}"
