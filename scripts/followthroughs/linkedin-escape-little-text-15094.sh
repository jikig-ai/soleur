#!/usr/bin/env bash
# Follow-through verification for #15094: the Little Text mention-markup mangling defect in
# plugins/soleur/skills/community/scripts/linkedin-community.sh is absent.
#
# Why a probe: #15094 tracks that escape_little_text() unconditionally escapes [ ] ( ) and
# cmd_post_content() applies it to all commentary before POST /rest/posts, so Little Text
# mention markup (@[Name](urn:...)) arrives MANGLED (brackets escaped) in the POST body. The
# code fix is scoped to that issue's own cycle; this probe DETECTS ONLY and edits nothing.
#
# DESIGN (CTO ruling 2027-01-01, RULING A): the old textual D1/D2 signatures are REPLACED
# (removed entirely, RULING A(6)) by a BEHAVIORAL extract-and-eval check:
#   - extract_fn pulls the column-0-anchored body of escape_little_text() and
#     cmd_post_content() from ONE read of the target; ONLY those extracted bodies are
#     eval'd, in a subshell, never the whole file (RULING A(1): no top-level code runs).
#   - Stubs are defined BEFORE eval for every network/credential-touching helper the
#     extracted bodies can call (post_request, get_request, require_*, sanitize_commentary,
#     linkedin_authed_curl, handle_response, report_transport_failure, curl, wget, nc —
#     the real dependency set read off the HEAD functions), and re-asserted AFTER eval so
#     nothing the extracted text defines can displace them (RULING A(2)). post_request
#     CAPTURES its arguments to files; the probe makes NO real network call.
#   - The extracted cmd_post_content is invoked with LINKEDIN_ALLOW_POST=true and a --text
#     containing @[Name](urn:li:person:123); the verdict reads the CAPTURED POST body:
#       raw unmangled markup present  => defect ABSENT  => exit 0
#       mangled (escaped) form        => defect PRESENT => exit 5
#       anything else / anomaly       => CANNOT ESTABLISH => exit 3, never 0 (RULING A(4)(5))
#     This behaviorally preserves the old D1-and-D2 conjunction: an escaper that still
#     mangles but is no longer called reads 0 (the captured body is raw); a mention-aware
#     escaper reads 0; deletion/rename/unrecognizable reads 3.
#
# Exit semantics (sweep-followthroughs.sh contract; CTO ruling 2027-01-01, decision-challenges
# row 1):
#   0 PASS              the captured POST body carries the raw unmangled mention markup
#   3 CANNOT ESTABLISH target unreadable, a function missing/truncated/unrecognizable,
#                       a tool missing, an eval anomaly, an unstubbed external call, or an
#                       unrecognized captured shape
#   5 ACTION REQUIRED   the captured POST body carries the mangled mention markup
# Never 1: a present defect is an expected own-cycle-remediation state, not a regression.
# Never a vacuous 0: every path that cannot evaluate the behavioral check exits 3.
#
# EXECUTION-RISK ACCEPTANCE (RULING A, recorded as required): this probe executes whatever
# function body sits at the pinned path on main at sweep time. Accepted because the trust
# boundary is unchanged: the sweeper already executes repo-owned code from the same
# checkout; env -i means no credentials exist in the probe environment (all LINKEDIN_*
# values the probe sets are dummy literals); every network/credential helper is stubbed
# before eval and re-asserted after; and every anomaly exits 3, never 0.
#
# EVIDENCE (i) extraction integrity: the extracted body must be non-empty, start at the
# column-0 `name() {` anchor, terminate at a column-0 `}`, and pass bash -n (authoritative
# balanced-braces/syntax check — any truncation at a heredoc or pretty-printed jq body
# containing a column-0 `}` leaves the definition unterminated and bash -n rejects it).
# Truncation or anomaly => exit 3.
# EVIDENCE (ii) comment-satisfied signatures: NO code-signature textual limb remains in
# this probe (RULING A(6) removed D1/D2 entirely; the verdict reads only captured runtime
# behavior), so no comment — full-line or trailing — can satisfy a signature. The .test.sh
# trailing-comment worlds pin this behaviorally.
# EVIDENCE (iii) tool preconditions: command -v for every tool the probe depends on;
# any missing => exit 3 (a missing grep can no longer short-circuit signature checks into
# a vacuous 0, because there are no textual signature checks left to short-circuit).
#
# CREDENTIAL POSTURE: none. No secrets= clause; no real network; dummy literal env only.
# TARGET RESOLUTION: $LINKEDIN_COMMUNITY_SCRIPT when set (fixture override for the .test.sh
# suite), else <checkout-root>/plugins/soleur/skills/community/scripts/linkedin-community.sh
# with the root from git rev-parse --show-toplevel (derivable under env -i).
#
# RESIDUAL (stated, not silent): (1) a fix that mangles the mention into a form that is
# neither the raw markup nor a recognizable backslash-escaped variant (e.g. bracket
# deletion) reads CANNOT ESTABLISH (3) — fail-safe, human review at re-eval, never a false
# close. (2) a fix that routes posting through a helper function defined elsewhere in the
# target file (not extracted, not stubbed) reads 3 via the command-not-found anomaly gate —
# fail-safe. (3) the eval runs under the probe's own `set -uo pipefail` (no -e); this is
# required for the behavioral semantics and is part of the accepted execution risk above.
#
# RETIREMENT: when #15094 closes and its follow-through label is removed, delete this file,
# linkedin-escape-little-text-15094.test.sh, their scripts/test-all.sh run_suite lines, and
# the plan reference; re-census with `git grep linkedin-escape-little-text-15094`.

set -uo pipefail

PROBE_NAME='linkedin-escape-little-text-15094'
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
# Every tool the probe depends on (directly, or through the extracted bodies it evals).
for tool in bash awk grep cat git sed jq mktemp tr wc rm; do
  command -v "$tool" >/dev/null 2>&1 || cannot "required tool missing from PATH: $tool"
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/ltlt15094.XXXXXXXX")" || cannot 'mktemp -d failed'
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
# Content-anchored extraction: the definition line starts at column 0 with `<name>() {` and
# the body runs through the first line that is exactly `}`.

extract_fn() { # <name> — prints the body (definition line through closing brace) from $CONTENT
  awk -v fn="$1" '
    index($0, fn "() {") == 1 { inbody=1 }
    inbody { print; if ($0 == "}") exit }
  ' <<<"$CONTENT"
}

check_extract() { # <name> <body> — integrity gate; returns 0 only when the extraction is sound
  local name="$1" body="$2" first last
  [[ -n "$body" ]] || return 1                       # missing or empty
  first="${body%%$'\n'*}"
  [[ "$first" == "$name() {"* ]] || return 1         # column-0 anchor
  last="${body##*$'\n'}"
  [[ "$last" == "}" ]] || return 1                   # must terminate at a column-0 }
  printf '%s\n' "$body" > "$WORK/extract_check.$name.sh"
  bash -n "$WORK/extract_check.$name.sh" 2>/dev/null || return 1  # balanced braces / syntax
  return 0
}

ESC_BODY="$(extract_fn escape_little_text)"
check_extract escape_little_text "$ESC_BODY" \
  || cannot 'escape_little_text() missing, truncated, or unrecognizable in the target file'

POST_BODY="$(extract_fn cmd_post_content)"
check_extract cmd_post_content "$POST_BODY" \
  || cannot 'cmd_post_content() missing, truncated, or unrecognizable in the target file'

# --- behavioral run: capture what cmd_post_content actually posts ------------------------------

MENTION='@[Name](urn:li:person:123)'

# Dummy literal environment for the extracted body (no credentials exist under env -i; these
# are probe-owned literals, mirroring what main() would have validated).
LINKEDIN_ALLOW_POST=true
LINKEDIN_PERSON_URN='123'
LINKEDIN_POST_MAX_LENGTH=3000
LINKEDIN_ACCESS_TOKEN='probe-dummy-token'
LINKEDIN_ORG_ACCESS_TOKEN='probe-dummy-token'
LINKEDIN_ORG_ID='123'
export LINKEDIN_ALLOW_POST LINKEDIN_PERSON_URN LINKEDIN_POST_MAX_LENGTH \
       LINKEDIN_ACCESS_TOKEN LINKEDIN_ORG_ACCESS_TOKEN LINKEDIN_ORG_ID

define_stubs() { # network/credential helpers: capture, flag, and NEVER reach the real thing
  post_request() { # capture arguments to files; succeed with a minimal body
    local i=0 a
    for a in "$@"; do
      i=$((i + 1))
      printf '%s' "$a" > "$WORK/post_arg.$i"
    done
    printf '%s' "$i" > "$WORK/post_argc"
    printf '{}'
    return 0
  }
  get_request() { printf 'called\n' >> "$WORK/get_calls"; return 0; }
  require_jq() { :; }
  require_credentials() { :; }
  require_org_credentials() { :; }
  sanitize_commentary() { cat; } # pass-through: byte-faithful for the probe's mention input
  linkedin_authed_curl() { printf 'linkedin_authed_curl\n' >> "$WORK/network_calls"; return 97; }
  handle_response() { printf 'handle_response\n' >> "$WORK/network_calls"; return 97; }
  report_transport_failure() { printf 'report_transport_failure\n' >> "$WORK/network_calls"; return 97; }
  curl() { printf 'curl\n' >> "$WORK/network_calls"; return 97; }
  wget() { printf 'wget\n' >> "$WORK/network_calls"; return 97; }
  nc() { printf 'nc\n' >> "$WORK/network_calls"; return 97; }
}

( # subshell: ONLY the extracted bodies are eval'd (RULING A(1)); stubs before AND after eval
  define_stubs
  eval "$ESC_BODY"
  eval "$POST_BODY"
  define_stubs # re-assert: nothing the extracted text defined may displace a stub
  cmd_post_content --text "probe $MENTION text"
) >"$WORK/run.out" 2>"$WORK/run.err"
run_rc=$?

# --- anomaly gates (RULING A(5)): every anomaly exits 3, never 0 -------------------------------

[[ ! -f "$WORK/network_calls" ]] \
  || cannot "an unstubbed network/credential helper was reached: $(grep -m1 . "$WORK/network_calls")"

if grep -qE 'command not found|unbound variable|syntax error' "$WORK/run.err"; then
  cannot "the extracted body hit an anomaly: $(grep -m1 -E 'command not found|unbound variable|syntax error' "$WORK/run.err")"
fi

[[ "$run_rc" -eq 0 ]] \
  || cannot "the extracted cmd_post_content exited nonzero ($run_rc) under the probe harness"

[[ -f "$WORK/post_argc" ]] \
  || cannot 'cmd_post_content did not call post_request — no captured POST body exists (unrecognizable shape)'

# --- verdict: read the CAPTURED POST body ------------------------------------------------------

captured="$(cat "$WORK"/post_arg.* 2>/dev/null)"

if grep -qF "$MENTION" <<<"$captured"; then
  DETAIL="PASS: the captured POST body carries the raw unmangled mention markup ($MENTION verbatim); the mangling defect is behaviorally absent."
  emit PASS 0
fi

# Not raw. Decode the JSON body argument when possible, then look for a recognizable mangled
# (backslash-escaped) mention form — in decoded text, raw JSON, or plain captured arguments.
text="$captured"
if [[ -f "$WORK/post_arg.2" ]]; then
  dec="$(jq -r '.commentary // empty' < "$WORK/post_arg.2" 2>/dev/null)" \
    && [[ -n "$dec" ]] && text="$dec"
fi

if grep -qE '@\\{0,2}\[Name\\{0,2}\]\\{0,2}\(urn:li:person:123\\{0,2}\)' <<<"$text"; then
  DETAIL="ACTION REQUIRED: the captured POST body mangles the Little Text mention markup before POST /rest/posts (behavioral check).
- post_request arguments captured; the POST body carries the mention in escaped (mangled) form, not the raw markup
Next: the code fix is tracked on #15094 and lands in that issue's own cycle; this probe detects only."
  emit ACTION_REQUIRED 5
fi

cannot "the captured POST body contains the mention markup in neither raw nor a recognizable mangled form"
