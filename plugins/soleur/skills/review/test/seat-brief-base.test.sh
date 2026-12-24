#!/usr/bin/env bash
#
# Pins the fixed safety lines of references/seat-brief-base.md, the template every review seat and
# fix-agent brief copies whole (ja-sk-01, ja-te-04 part B). Guard 3 of
# knowledge-base/project/plans/archive/20261210-191120-2026-12-10-chore-ja-retro-proposals-bundle-plan.md, plus the Guard 2
# whole-line pin of the review SKILL.md sentence that orders the canary probe before the panel.
#
# A pin is WHOLE-LINE and EXACTLY-ONCE: lines are compared after stripping leading indent and
# trailing whitespace, every line that starts with the pin's anchor is counted, and the count must
# be 1 and that line must equal the pin. So a commented-out line (`<!-- … -->`), a line folded into
# a code span inside prose, and an edited duplicate each fail; trailing whitespace does not.
#
# Mutation matrix (Guard 3) -> red row:
#   comment out the canary line                         B-canary
#   duplicate the prefix rule line with an edited copy  B-prefix (anchor count 2)
#   delete item 4 (output bound)                        B-items + B-output
#   indent-neuter the abort reply into a code span      B-abort
#   reword the gate's SUBAGENT_REASON (or item 3 quote) P-deny (P-deny-mut runs it on a copy)
#   keep the quote only in a trailing comment            P-deny (P-deny-cmt)
#   add a second literal copy of the deny reason         P-deny-one (P-deny-one-mut)
# Harness rows: the same checker on an EMPTY file fails every pin (not a vacuous pass), and on the
# template with trailing whitespace added to every pinned line passes every pin.
#
# Assertions are single-quoted `eval` bodies, expanded at assert time on purpose.
# shellcheck disable=SC2016
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$DIR" in
  /?*) : ;;
  *) printf '[FATAL] suite dir is not absolute: %s\n' "$DIR" >&2; exit 2 ;;
esac
TEMPLATE="$(cd "${DIR}/../references" && pwd)/seat-brief-base.md"
SKILL_MD="$(cd "${DIR}/.." && pwd)/SKILL.md"

passes=0
fails=0
# INDEPENDENT case counter (ADR-193): moves in assert(), never in the verdict helpers.
CASES=0

pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() {
  fails=$((fails + 1))
  printf '  FAIL %s\n' "$1"
  [[ -n "${2:-}" ]] && printf '       %s\n' "$2"
  return 0
}
assert() {
  CASES=$((CASES + 1))
  if eval "$2"; then
    pass "$1"
  else
    fail "$1" "${3:-$2}"
  fi
}

printf '\n=== seat-brief-base ===\n\n'

[[ -f "$TEMPLATE" ]] || { printf '\n[FATAL] template missing at %s\n' "$TEMPLATE" >&2; exit 1; }
[[ -f "$SKILL_MD" ]] || { printf '\n[FATAL] review SKILL.md missing at %s\n' "$SKILL_MD" >&2; exit 1; }

T="$(mktemp -d -t seatbrief.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 2; }
case "$T" in
  /?*) : ;;
  *) printf '[FATAL] scratch dir not absolute: %s\n' "$T" >&2; exit 2 ;;
esac
trap 'rm -rf "$T"' EXIT
# Incident sandbox (incident-sandbox-coverage.test.sh C1): this suite reaches an incident emitter, so
# its writes go to a scratch ledger, never the operator's live one. Sourced AFTER the EXIT trap above
# so the helper composes over it instead of being replaced by it (#8659).
REPO_ROOT="$(cd "${DIR}/../../../../.." && pwd)"
# shellcheck source=../../../../../.claude/hooks/lib/test-incident-sandbox.sh
source "$REPO_ROOT/.claude/hooks/lib/test-incident-sandbox.sh"

# id|anchor|whole line. The anchor is the line's opening words: every stripped line that starts
# with it is counted.
PINS=(
  'canary|The first Bash call is exactly|The first Bash call is exactly `echo SEAT_GUARD_CANARY`.'
  'noprefix|Run it with NO prefix|Run it with NO prefix: it is the one exception to item 2.'
  'execute|On OpenCode, also run the top-level execute canary|On OpenCode, also run the top-level execute canary with input `void 0`; the expected result is structured `Tool.Error` (wire `tool.execution` on OpenCode v2.6.6) `RS-EXECUTE` with `executed:false`.'
  'evidence|On OpenCode, both lead-provided minimized direct-export records|On OpenCode, both lead-provided minimized direct-export records (`evidence_id` only, never raw session/call IDs or raw export) must match this brief'\''s head/config/authority/registry digests; missing, printed, reply-only, classifier-only, static-only, stale, earlier-head, or mismatched evidence aborts with `SEAT <name> verdict=aborted reason=seat-guard-inactive` before any other work.'
  'unsupported|An unsupported seat identity|An unsupported seat identity or an absent/rejected execute.before surface aborts with `SEAT <name> verdict=aborted reason=unsupported-seat`.'
  'abort|SEAT <name> verdict=aborted|SEAT <name> verdict=aborted reason=seat-guard-inactive'
  'prefix|Every Bash call after the canary|Every Bash call after the canary starts with the exact prefix the `RS-PREFIX` deny quotes; no Bash call runs `gh`, `doppler` or `ssh`.'
  'prodwrite|Never put a prod-write verb|Never put a prod-write verb in Bash text; a test fixture whose body needs one is written with the Write tool.'
  'denysub|A deny saying|A deny saying `a subagent cannot run or approve a production write` means stop: return the exact command to the lead and never re-spell it.'
  'output|Never print a whole file|Never print a whole file: read ranges of at most 60 lines, tails only, and about 25 tool calls in all.'
  'nobg|Never start background shell work|Never start background shell work or a Monitor, and never end a turn while your own background work runs.'
  'fgsuite|Run each suite in one foreground Bash call|Run each suite in one foreground Bash call with a timeout of at most 300000 ms; a suite that does not finish is `UNVERIFIED: <suite> (timeout under load=<1m>/<cores>)` in your Not verified: list, never waited on.'
  'onlynamed|Run only the suites your question names|Run only the suites your question names; the battery, group or affected runs and ratchet-lane members belong to the lead, which runs each once per head.'
  'scratch|Write scratch files only below|Write scratch files only in the sandbox your brief names or below your own `mktemp -d /var/tmp/<seat>.XXXXXXXX` (print its path, remove it before you reply), never at a fixed path such as `/tmp/x`: suites and other seats use those paths.'
  'findings|Write the final reply only after|Write the final reply only after the findings file exists.'
)
NUM_ITEMS=6

stripped() { sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' "$1"; }

# pin_check <file> -> one "ok <id>" or "bad <id> <why>" line per pin, plus the item-cardinality pin.
pin_check() {
  local f="$1" spec id rest anchor line n hit body
  body="$(stripped "$f")"
  for spec in "${PINS[@]}"; do
    id="${spec%%|*}"; rest="${spec#*|}"
    anchor="${rest%%|*}"; line="${rest#*|}"
    n="$(awk -v a="$anchor" 'index($0, a) == 1 { c++ } END { print c + 0 }' <<<"$body")"
    hit="$(awk -v a="$anchor" 'index($0, a) == 1 { print; exit }' <<<"$body")"
    if [[ "$n" -eq 1 && "$hit" == "$line" ]]; then
      printf 'ok %s\n' "$id"
    else
      printf 'bad %s anchor-count=%s\n' "$id" "$n"
    fi
  done
  # Item cardinality: exactly NUM_ITEMS numbered bold items, numbered 1..NUM_ITEMS in order.
  local nums want
  nums="$(grep -oE '^[0-9]+\. \*\*' <<<"$body" | grep -oE '^[0-9]+' | tr '\n' ' ')"
  want="$(seq 1 "$NUM_ITEMS" | tr '\n' ' ')"
  if [[ "$nums" == "$want" ]]; then printf 'ok items\n'; else printf 'bad items got=[%s]\n' "$nums"; fi
}

TOTAL_PINS=$(( ${#PINS[@]} + 1 ))

# ── B: the real template ────────────────────────────────────────────────────────────────────────
REAL="$(pin_check "$TEMPLATE")"
for id in canary noprefix execute evidence unsupported abort prefix prodwrite denysub output nobg fgsuite onlynamed scratch findings items; do
  assert "B-$id pinned whole and exactly once" 'grep -qx "ok $id" <<<"$REAL"' "$(grep -E "^bad $id( |$)" <<<"$REAL")"
done

# The canary line sits inside item 1 and before item 2 (the exception clause names item 2).
CANARY_LN="$(stripped "$TEMPLATE" | grep -nxF 'The first Bash call is exactly `echo SEAT_GUARD_CANARY`.' | cut -d: -f1)"
ITEM1_LN="$(stripped "$TEMPLATE" | grep -nE '^1\. \*\*Canary\*\*' | cut -d: -f1)"
ITEM2_LN="$(stripped "$TEMPLATE" | grep -nE '^2\. \*\*' | cut -d: -f1)"
assert "B-order canary line lies between item 1 and item 2" \
  '[[ -n "$CANARY_LN" && -n "$ITEM1_LN" && -n "$ITEM2_LN" && "$ITEM1_LN" -lt "$CANARY_LN" && "$CANARY_LN" -lt "$ITEM2_LN" ]]' \
  "item1=$ITEM1_LN canary=$CANARY_LN item2=$ITEM2_LN"

# The bracketed fields the plan names are present (the lead fills these and nothing else).
for field in '[worktree]' '[head]' '[range]' '[path list]' '[ledger]' '[scan receipt]' \
             '[contract/residual summary]' '[guard-scope: yes|no]' '[guard: active|disabled' \
             '[preflight]' '[shell evidence]' '[execute evidence]' '[head/config/authority/registry digests]'; do
  assert "B-field $field present" 'grep -qF -- "$field" "$TEMPLATE"'
done

# ── Guard 2 wiring pin: review SKILL.md requires the complete matrix, not a shell canary alone ──
SKILL_N="$(stripped "$SKILL_MD" | grep -cxF 'Only the complete harness-specific matrix lets the panel spawn; a shell canary alone never does on OpenCode.')"
assert "G2-skill review SKILL.md carries the complete-matrix sentence as a whole line, exactly once" \
  '[[ "$SKILL_N" -eq 1 ]]' "count=$SKILL_N"

RISK_MD="$(cd "${DIR}/../references" && pwd)/risk-tier-and-fix-rounds.md"
risk_oc_bullet() {
  stripped "$1" | awk 'index($0, "- **OpenCode enhanced seat-guard matrix") == 1'
}
risk_oc_check() {
  local line
  line="$(risk_oc_bullet "$1")"
  [[ "$(grep -c . <<<"$line")" -eq 1 ]] || return 1
  for token in 'coverage=opencode-runtime' 'RS-EXECUTE' 'tool.execution' 'executed:false' 'reference=none' 'earlier-head' 'unsupported-seat' 'transcript classifier is not used'; do
    grep -qF -- "$token" <<<"$line" || return 1
  done
}
RISK_OC_LINE="$(risk_oc_bullet "$RISK_MD")"
assert "G2-risk OpenCode enhanced seat-guard matrix bullet exists exactly once" \
  '[[ "$(grep -c . <<<"$RISK_OC_LINE")" -eq 1 ]]' "count=$(grep -c . <<<"$RISK_OC_LINE")"
for token in 'coverage=opencode-runtime' 'RS-EXECUTE' 'tool.execution' 'executed:false' 'reference=none' 'earlier-head' 'unsupported-seat' 'transcript classifier is not used'; do
  assert "G2-risk $token is pinned in the OpenCode enhanced matrix bullet" \
    'grep -qF -- "$token" <<<"$RISK_OC_LINE"' "token=$token"
done
awk 'index($0, "- **OpenCode enhanced seat-guard matrix") != 1' "$RISK_MD" > "$T/risk-no-oc.md"
assert "G2-risk-mut deleting the OpenCode enhanced matrix bullet fails risk_oc_check (not vacuous)" \
  '! risk_oc_check "$T/risk-no-oc.md"'

# ── Parity: the deny text item 3 tells a seat to stop on is the text the gate sends a subagent ───
# deny_reason_quote <template> -> the code span of the denysub line (the quoted deny text).
# subagent_reason_line <gate> -> every `SUBAGENT_REASON=` assignment line (the reason a seat reads).
# A reworded gate reason or a reworded item 3 reds P-deny; P-deny-mut proves the row can fail.
deny_reason_quote() {
  stripped "$1" | awk 'index($0, "A deny saying `") == 1' | sed -nE 's/^A deny saying `([^`]+)`.*$/\1/p'
}
subagent_reason_line() { grep -E '^[[:space:]]*SUBAGENT_REASON=' "$1"; }
# subagent_reason_value <gate> -> the double-quoted VALUE of that assignment only (a trailing
# comment on the line cannot satisfy the parity check).
subagent_reason_value() { subagent_reason_line "$1" | sed -nE 's/^[[:space:]]*SUBAGENT_REASON="([^"]*)".*$/\1/p'; }
# reason_copies <gate> -> non-comment gate lines that carry deny-reason prose. The gate keeps ONE
# copy (the assignment; the jq-failure fallback reuses it), so a second literal copy, divergent or
# not, makes this 2 and reds P-deny-one.
reason_copies() { grep -vE '^[[:space:]]*#' "$1" | grep -ciE 'a subagent (cannot|may not|must not)|production write'; }
deny_parity() { # <template> <gate> -> 0 when the quote is non-empty and inside the ONE assignment's value
  local q a v
  q="$(deny_reason_quote "$1")"
  a="$(subagent_reason_line "$2")"
  v="$(subagent_reason_value "$2")"
  [[ -n "$q" && "$(grep -c . <<<"$a")" -eq 1 && "$v" == *"$q"* ]]
}
GATE="$(cd "${DIR}/../../../../.." && pwd)/.claude/hooks/prod-write-defer-gate.sh"
[[ -f "$GATE" ]] || { printf '\n[FATAL] prod-write gate missing at %s\n' "$GATE" >&2; exit 1; }
assert "P-deny item 3's quoted deny text appears in the gate's one SUBAGENT_REASON assignment" \
  'deny_parity "$TEMPLATE" "$GATE"' \
  "quote=[$(deny_reason_quote "$TEMPLATE")] assignment=[$(subagent_reason_line "$GATE")]"
sed -E 's/(SUBAGENT_REASON="[^"]*)a subagent cannot run/\1a subagent may not run/' "$GATE" > "$T/gate-mut.sh"
assert "P-deny-mut a reworded gate reason reds the parity check" \
  '[[ "$(subagent_reason_line "$T/gate-mut.sh")" == *"a subagent may not run"* ]] && ! deny_parity "$TEMPLATE" "$T/gate-mut.sh"'
sed -E 's/^([[:space:]]*SUBAGENT_REASON="[^"]*")$/\1 # a subagent cannot run or approve a production write/; s/(SUBAGENT_REASON="[^"]*)a subagent cannot run/\1a subagent may not run/' "$GATE" > "$T/gate-mut-comment.sh"
assert "P-deny-cmt a quote held only in a trailing comment on the assignment reds parity" \
  '[[ "$(subagent_reason_line "$T/gate-mut-comment.sh")" == *"# a subagent cannot run"* ]] && ! deny_parity "$TEMPLATE" "$T/gate-mut-comment.sh"'
assert "P-deny-one the gate carries exactly one copy of the subagent deny reason (the fallback reuses it)" \
  '[[ "$(reason_copies "$GATE")" -eq 1 ]]' "copies=$(reason_copies "$GATE")"
{ cat "$GATE"; printf '%s\n' "  printf '%s' '{\"permissionDecisionReason\":\"prod-write-defer-gate: a subagent may not run a production write.\"}'"; } > "$T/gate-mut-copy.sh"
assert "P-deny-one-mut a second, divergent reason copy reds the one-copy check" \
  '[[ "$(reason_copies "$T/gate-mut-copy.sh")" -eq 2 ]]'

# ── Harness: an empty file fails EVERY pin ──────────────────────────────────────────────────────
: > "$T/empty.md"
EMPTY="$(pin_check "$T/empty.md")"
EMPTY_BAD="$(grep -c '^bad ' <<<"$EMPTY")"
assert "H-empty every pin fails on an empty file ($TOTAL_PINS pins)" \
  '[[ "$EMPTY_BAD" -eq "$TOTAL_PINS" ]]' "bad=$EMPTY_BAD of $TOTAL_PINS: $EMPTY"

# ── Harness: trailing whitespace on every pinned line still passes ──────────────────────────────
sed -E 's/^([[:space:]]*)(The first Bash call is exactly|Run it with NO prefix|On OpenCode, also run the top-level execute canary|On OpenCode, both lead-provided minimized direct-export records|An unsupported seat identity|SEAT <name> verdict=aborted|Every Bash call after the canary|Never put a prod-write verb|A deny saying|Never print a whole file|Never start background shell work|Run each suite in one foreground Bash call|Run only the suites your question names|Write scratch files only|Write the final reply only after)(.*)$/\1\2\3   \t/' \
  "$TEMPLATE" > "$T/trailing.md"
TRAIL_CHANGED="$(diff "$TEMPLATE" "$T/trailing.md" | grep -c '^>')"
TRAIL="$(pin_check "$T/trailing.md")"
assert "H-trailing the variant really added trailing whitespace to all 15 pinned lines" \
  '[[ "$TRAIL_CHANGED" -eq 15 ]]' "changed=$TRAIL_CHANGED"
assert "H-trailing every pin passes with trailing whitespace" \
  '[[ "$(grep -c "^ok " <<<"$TRAIL")" -eq "$TOTAL_PINS" ]]' "$TRAIL"

# ── Harness: each Guard 3 mutation, applied to a copy, reds its row through the same checker ────
mutant() { # <name> -> path of the mutated copy under $T
  printf '%s/%s.md' "$T" "$1"
}
M="$(mutant comment)"
sed -E 's/^([[:space:]]*)(The first Bash call is exactly.*)$/\1<!-- \2 -->/' "$TEMPLATE" > "$M"
MOUT="$(pin_check "$M")"
assert "M-canary commenting out the canary line reds the canary pin" \
  'grep -qE "^bad canary " <<<"$MOUT"' "$(grep -E "^(ok|bad) canary( |$)" <<<"$MOUT")"
M="$(mutant dup)"
awk '{ print } index($0, "Every Bash call after the canary") { sub(/no Bash call runs/, "a Bash call may run"); print }' "$TEMPLATE" > "$M"
MOUT="$(pin_check "$M")"
assert "M-prefix an edited duplicate of the prefix line reds the prefix pin" \
  'grep -qE "^bad prefix anchor-count=2" <<<"$MOUT"' "$(grep -E "^(ok|bad) prefix( |$)" <<<"$MOUT")"
M="$(mutant noitem4)"
awk '/^4\. \*\*Output bounds/ { skip = 1; next } skip && /^5\. \*\*/ { skip = 0 } !skip { print }' "$TEMPLATE" > "$M"
MOUT="$(pin_check "$M")"
assert "M-item4 deleting item 4 reds the item cardinality" \
  'grep -qE "^bad items " <<<"$MOUT"' "$(grep -E "^(ok|bad) items( |$)" <<<"$MOUT")"
MOUT="$(pin_check "$M")"
assert "M-item4 deleting item 4 reds the output-bound pin" \
  'grep -qE "^bad output " <<<"$MOUT"' "$(grep -E "^(ok|bad) output( |$)" <<<"$MOUT")"
M="$(mutant codespan)"
sed -E 's/^([[:space:]]*)(SEAT <name> verdict=aborted reason=seat-guard-inactive)$/\1reply with `\2`/' "$TEMPLATE" > "$M"
MOUT="$(pin_check "$M")"
assert "M-abort folding the abort reply into a code span reds the abort pin" \
  'grep -qE "^bad abort " <<<"$MOUT"' "$(grep -E "^(ok|bad) abort( |$)" <<<"$MOUT")"
M="$(mutant noitem6)"
awk '/^6\. \*\*Run discipline/ { skip = 1; next } skip && /^## / { skip = 0 } !skip { print }' "$TEMPLATE" > "$M"
MOUT="$(pin_check "$M")"
assert "M-item6 deleting item 6 reds the item cardinality" \
  'grep -qE "^bad items " <<<"$MOUT"' "$(grep -E "^(ok|bad) items( |$)" <<<"$MOUT")"
assert "M-item6 deleting item 6 reds the run-discipline pins" \
  '[[ "$(grep -cE "^bad (nobg|fgsuite|onlynamed|findings) " <<<"$MOUT")" -eq 4 ]]' "$(grep -E "^(ok|bad) (nobg|fgsuite|onlynamed|findings)( |$)" <<<"$MOUT")"
M="$(mutant dupfg)"
awk '{ print } index($0, "Run each suite in one foreground Bash call") { sub(/at most 300000 ms/, "at most 3000000 ms"); print }' "$TEMPLATE" > "$M"
MOUT="$(pin_check "$M")"
assert "M-fgsuite an edited duplicate of the 300000 ms line reds its pin (anchor count 2)" \
  'grep -qE "^bad fgsuite anchor-count=2" <<<"$MOUT"' "$(grep -E "^(ok|bad) fgsuite( |$)" <<<"$MOUT")"

M="$(mutant noexecute)"
sed -E 's/^([[:space:]]*)(On OpenCode, also run the top-level execute canary.*)$/\1<!-- \2 -->/' "$TEMPLATE" > "$M"
MOUT="$(pin_check "$M")"
assert "M-execute removing the execute canary reds its pin" \
  'grep -qE "^bad execute " <<<"$MOUT"' "$(grep -E "^(ok|bad) execute( |$)" <<<"$MOUT")"
M="$(mutant noevidence)"
sed -E '/On OpenCode, both lead-provided minimized direct-export records/d' "$TEMPLATE" > "$M"
MOUT="$(pin_check "$M")"
assert "M-evidence deleting digest correlation reds its pin" \
  'grep -qE "^bad evidence " <<<"$MOUT"' "$(grep -E "^(ok|bad) evidence( |$)" <<<"$MOUT")"
M="$(mutant dupunsupported)"
awk '{ print } index($0, "An unsupported seat identity") { print }' "$TEMPLATE" > "$M"
MOUT="$(pin_check "$M")"
assert "M-unsupported duplicating the unsupported-seat abort reds its anchor count" \
  'grep -qE "^bad unsupported anchor-count=2" <<<"$MOUT"' "$(grep -E "^(ok|bad) unsupported( |$)" <<<"$MOUT")"

# ── Accounting conservation (ADR-193 #3) — reported directly, never via verdict helpers ──────────
if [[ $((passes + fails)) -ne "$CASES" ]]; then
  printf '\n[FATAL] accounting: passes+fails (%d) != CASES (%d).\n' "$((passes + fails))" "$CASES" >&2
  exit 1
fi

# ── Anti-vacuity floor (ADR-193 #1) — reads the INDEPENDENT counter ──────────────────────────────
SEATBRIEF_MIN_ASSERTIONS=60
if (( CASES < SEATBRIEF_MIN_ASSERTIONS )); then
  printf '\n[FATAL] anti-vacuity floor: only %d assertion(s) ran, expected >= %d.\n' \
    "$CASES" "$SEATBRIEF_MIN_ASSERTIONS" >&2
  exit 1
fi

printf '\n=== seat-brief-base: %d passed, %d failed (%d assertions) ===\n\n' "$passes" "$fails" "$CASES"
[[ "$fails" -eq 0 ]]
