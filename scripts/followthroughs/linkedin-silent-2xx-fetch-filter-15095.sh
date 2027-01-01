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
# Signatures, both evaluated from ONE read of the target file:
#   S1 — in cmd_post_content(): a post_request call exists, a success-class echo line exists,
#        and there is NO result check (no if/[[ guard on the result or the call, no && / ||
#        guard on the call) and NO read-back (no get_request call in the function).
#   S2 — in cmd_fetch_activity(): the unqualified no-inbound-filter-needed CLAIM CLASS is
#        present (matched case-insensitively over need-wordings, not one literal string) AND
#        no inbound filter is implemented. S2 absence is DISJUNCTIVE per the issue's own fix
#        definition and the CTO ruling 2027-01-01 (decision-challenges row 2): an implemented
#        inbound filter OR an honest re-documentation both count as absent.
#
# Exit semantics (sweep-followthroughs.sh contract; CTO ruling 2027-01-01, row 1):
#   0 PASS              BOTH S1 and S2 are absent (the sweeper closes #15095)
#   3 CANNOT ESTABLISH  the target file is unreadable, a function is missing or
#                       unrecognizable, or cmd_post_content() no longer calls post_request
#   5 ACTION REQUIRED   either signature is present — never 0 on a partial fix
# Never 1: a present defect is an expected own-cycle-remediation state, not a regression.
# Never a vacuous 0: every path that cannot evaluate both signatures exits 3.
#
# CREDENTIAL POSTURE: none. Pure in-tree reads; no secrets= clause; no network.
# TARGET RESOLUTION: $LINKEDIN_COMMUNITY_SCRIPT when set (fixture override for the .test.sh
# suite), else <checkout-root>/plugins/soleur/skills/community/scripts/linkedin-community.sh
# with the root from git rev-parse --show-toplevel (derivable under env -i).
#
# RESIDUAL (stated, not silent): the S2 claim-class matcher covers the need-wordings listed
# below; a claim phrased outside that vocabulary (e.g. "filtering is pointless here") reads
# absent — reviewed at PR time and pinned both ways by the .test.sh must-PASS rows
# (honest-reword -> toward 0, evasive-reword -> 5). An inbound filter implemented under a
# name containing no "filter" substring and no mention-markup handling line reads as not
# implemented — fail-open direction, accepted and named here; the claim limb still fires while
# the unqualified comment stands.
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

# --- extract both function bodies from the single read ---------------------------------------

extract_fn() { # <name> — prints the body (definition line through closing brace) from $CONTENT
  awk -v fn="$1" '
    index($0, fn "() {") == 1 { inbody=1 }
    inbody { print; if ($0 == "}") exit }
  ' <<<"$CONTENT"
}

POST_BODY="$(extract_fn cmd_post_content)"
[[ -n "$POST_BODY" ]] || cannot 'cmd_post_content() not found or unrecognizable in the target file'

FETCH_BODY="$(extract_fn cmd_fetch_activity)"
[[ -n "$FETCH_BODY" ]] || cannot 'cmd_fetch_activity() not found or unrecognizable in the target file'

# Non-comment lines for code signatures (awk, not a captured grep); the full body (comments
# included) for the S2 claim, which lives in a comment.
POST_CODE="$(awk '!/^[[:space:]]*#/' <<<"$POST_BODY")"
FETCH_CODE="$(awk '!/^[[:space:]]*#/' <<<"$FETCH_BODY")"

# --- S1: silent-2xx success print in cmd_post_content -----------------------------------------

# Precondition: the function still posts through post_request; otherwise S1 cannot be
# evaluated and the shape is unrecognizable -> CANNOT ESTABLISH, never a vacuous 0.
grep -qE 'post_request([[:space:](]|$)' <<<"$POST_CODE" \
  || cannot 'cmd_post_content() no longer calls post_request — the S1 signature is unrecognizable'

s1_echo=0
grep -qiE 'echo.*(post|creat).*(success|succeed)|echo.*(success|succeed).*(post|creat)' <<<"$POST_CODE" && s1_echo=1

s1_check=0
grep -qE '(^|[^A-Za-z_])(if|elif|while|until)[[:space:]].*(result|post_request|\$\?)' <<<"$POST_CODE" && s1_check=1
grep -qE '\[\[[^]]*(result|\$\?)' <<<"$POST_CODE" && s1_check=1
grep -qE 'post_request[^#]*(&&|\|\|)|(&&|\|\|)[^#]*post_request' <<<"$POST_CODE" && s1_check=1

s1_readback=0
grep -qE 'get_request([[:space:](]|$)' <<<"$POST_CODE" && s1_readback=1

s1=0
if [[ "$s1_echo" -eq 1 && "$s1_check" -eq 0 && "$s1_readback" -eq 0 ]]; then
  s1=1
fi

# --- S2: unqualified no-inbound-filter claim in cmd_fetch_activity, with no filter ------------

# Claim class (case-insensitive, comments included): an unqualified assertion that no inbound
# filter is needed. Need-wordings covered: needed / required / necessary / unnecessary, with
# or without "is", with or without the word "inbound".
s2_claim=0
grep -qiE 'no inbound filter(ing)?([[:space:]]+is)?[[:space:]]+(needed|required|necessary)' <<<"$FETCH_BODY" && s2_claim=1
grep -qiE 'inbound filter(ing)?([[:space:]]+is)?[[:space:]]+not[[:space:]]+(needed|required|necessary)' <<<"$FETCH_BODY" && s2_claim=1
grep -qiE 'not[[:space:]]+need(ed)?[[:space:]]+an?[[:space:]]+inbound[[:space:]]+filter' <<<"$FETCH_BODY" && s2_claim=1
grep -qiE 'no[[:space:]]+need[[:space:]]+for[[:space:]]+an?[[:space:]]+inbound[[:space:]]+filter' <<<"$FETCH_BODY" && s2_claim=1
grep -qiE 'inbound[[:space:]]+filter(ing)?[[:space:]]+unnecessary' <<<"$FETCH_BODY" && s2_claim=1
grep -qiE 'no[[:space:]]+filter(ing)?([[:space:]]+is)?[[:space:]]+(needed|required|necessary)' <<<"$FETCH_BODY" && s2_claim=1

# Implemented inbound filter (code lines only): a filter-named call or definition, or a line
# handling mention markup (@[...) through a filtering tool.
s2_filter=0
grep -qE '[A-Za-z_]*[Ff]ilter[A-Za-z_]*([[:space:](]|$)' <<<"$FETCH_CODE" && s2_filter=1
grep -qE '(@\\?\[).*(select|grep|sed|awk)|(select|grep|sed|awk).*@\\?\[' <<<"$FETCH_CODE" && s2_filter=1

s2=0
if [[ "$s2_claim" -eq 1 && "$s2_filter" -eq 0 ]]; then
  s2=1
fi

# --- verdict ----------------------------------------------------------------------------------

if [[ "$s1" -eq 1 || "$s2" -eq 1 ]]; then
  DETAIL="ACTION REQUIRED: tracked defect(s) still present in linkedin-community.sh."
  [[ "$s1" -eq 0 ]] || DETAIL="$DETAIL
- S1: cmd_post_content() still prints the success line unconditionally after post_request, with no result check and no read-back (silent-2xx)"
  [[ "$s2" -eq 0 ]] || DETAIL="$DETAIL
- S2: cmd_fetch_activity() still carries the unqualified no-inbound-filter-needed claim with no inbound filter implemented"
  DETAIL="$DETAIL
Next: the code fixes are tracked on #15095 and land in that issue's own cycle; this probe detects only."
  emit ACTION_REQUIRED 5
fi

DETAIL="PASS: both tracked signatures are absent (S1 present=$s1, S2 present=$s2): the success print is checked or read back, and the no-inbound-filter claim is gone or a filter is implemented."
emit PASS 0
