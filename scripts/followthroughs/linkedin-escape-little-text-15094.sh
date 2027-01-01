#!/usr/bin/env bash
# Follow-through verification for #15094: the Little Text mention-markup mangling defect in
# plugins/soleur/skills/community/scripts/linkedin-community.sh is absent.
#
# Why a probe: #15094 tracks that escape_little_text() unconditionally escapes [ ] ( ) and
# cmd_post_content() applies it to all commentary before POST /rest/posts, so Little Text
# mention markup (@[Name](urn:...)) is mangled client-side into literal text. The code fix is
# scoped to that issue's own cycle; this probe DETECTS ONLY and edits nothing.
#
# Signatures, both evaluated from ONE read of the target file:
#   D1 — escape_little_text() still unconditionally escapes any of [ ] ( ) (each one alone
#        mangles @[Name](urn:...); matched as escape lines, bash-substitution or sed shape)
#   D2 — cmd_post_content() still routes commentary through escape_little_text()
# Defect present iff D1 AND D2 (the conjunction is the defect per the issue body); absent
# when either no longer holds.
#
# Exit semantics (sweep-followthroughs.sh contract; CTO ruling 2027-01-01, decision-challenges
# row 1):
#   0 PASS              the conjunction no longer holds (the sweeper closes #15094)
#   3 CANNOT ESTABLISH  the target file is unreadable, or escape_little_text() /
#                       cmd_post_content() is missing or unrecognizable
#   5 ACTION REQUIRED   D1 and D2 both hold; the output names each
# Never 1: a present defect is an expected own-cycle-remediation state, not a regression.
# Never a vacuous 0: every path that cannot evaluate both signatures exits 3.
#
# CREDENTIAL POSTURE: none. Pure in-tree reads; no secrets= clause; no network.
# TARGET RESOLUTION: $LINKEDIN_COMMUNITY_SCRIPT when set (fixture override for the .test.sh
# suite), else <checkout-root>/plugins/soleur/skills/community/scripts/linkedin-community.sh
# with the root from git rev-parse --show-toplevel (the sweeper checks out main and runs from
# the repo root; the path is derivable under env -i).
#
# RESIDUAL (stated, not silent): a fix that keeps the four escape lines but applies them only
# outside mention spans (mention-aware escaping) still matches D1's escape-line signature and
# reads ACTION REQUIRED — the fail-safe direction (the tracker stays open for human review at
# the 2027-03-31 re-eval, never a false close). A fix that deletes escape_little_text()
# entirely reads CANNOT ESTABLISH (3), also fail-safe, per the plan's mutation matrix row 3.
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
# Content-anchored extraction: the definition line starts at column 0 with `<name>() {` and
# the body runs through the closing brace at column 0. A rename or reshape that breaks this
# shape yields an empty body -> CANNOT ESTABLISH, never a vacuous 0.

extract_fn() { # <name> — prints the body (definition line through closing brace) from $CONTENT
  awk -v fn="$1" '
    index($0, fn "() {") == 1 { inbody=1 }
    inbody { print; if ($0 == "}") exit }
  ' <<<"$CONTENT"
}

ESC_BODY="$(extract_fn escape_little_text)"
[[ -n "$ESC_BODY" ]] || cannot 'escape_little_text() not found or unrecognizable in the target file'

POST_BODY="$(extract_fn cmd_post_content)"
[[ -n "$POST_BODY" ]] || cannot 'cmd_post_content() not found or unrecognizable in the target file'

# Non-comment lines only (awk, not a captured grep): a comment quoting an escape line must not
# count as the escape existing, and a comment quoting the call must not count as the call.
ESC_CODE="$(awk '!/^[[:space:]]*#/' <<<"$ESC_BODY")"
POST_CODE="$(awk '!/^[[:space:]]*#/' <<<"$POST_BODY")"

# --- D1: does the escaper still unconditionally escape any of [ ] ( ) ? -----------------------
# Matched as fixed strings: two backslashes followed by the character, the byte shape both the
# bash-substitution form (t="${t//\\[/\\\\[}") and a sed s/// replacement carry. Any ONE of
# the four mangles @[Name](urn:...); all four present at HEAD.

d1=0
grep -qF '\\[' <<<"$ESC_CODE" && d1=1
grep -qF '\\]' <<<"$ESC_CODE" && d1=1
grep -qF '\\(' <<<"$ESC_CODE" && d1=1
grep -qF '\\)' <<<"$ESC_CODE" && d1=1

# --- D2: does cmd_post_content still route commentary through escape_little_text? ------------

d2=0
grep -qE 'escape_little_text([[:space:](]|$)' <<<"$POST_CODE" && d2=1

# --- verdict ----------------------------------------------------------------------------------

if [[ "$d1" -eq 1 && "$d2" -eq 1 ]]; then
  DETAIL="ACTION REQUIRED: Little Text mention markup is still mangled before POST /rest/posts.
- D1: escape_little_text() still unconditionally escapes little-text reserved characters ([ ] ( ))
- D2: cmd_post_content() still routes commentary through escape_little_text()
Next: the code fix is tracked on #15094 and lands in that issue's own cycle; this probe detects only."
  emit ACTION_REQUIRED 5
fi

DETAIL="PASS: the mention-markup mangling conjunction no longer holds (D1 present=$d1, D2 present=$d2): either the escaper no longer unconditionally escapes [ ] ( ) or cmd_post_content() no longer routes commentary through it."
emit PASS 0
