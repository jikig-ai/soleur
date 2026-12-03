#!/usr/bin/env bash
# Pins compound's Route Learning to Definition step 3 (#13353 retro, proposal
# compound-route-budget-fit): the route step must run the body-budget lint with
# --base, check that the pointer matches exactly one learning file, and fit the
# bullet BEFORE the route commit per references/route-budget-fit.md. The reference
# must keep the clause rule and ship's 50-byte margin. compound-capture Step 8.4,
# the sibling routing surface, must link the same procedure.
#
# Needles are whole clauses, not words, so a reversed sentence ("ship fits it
# later", "need not match") goes RED. HTML comments are stripped first, so a
# comment carrying the needles cannot stand in for the rule.
#
# The link is checked INSIDE the SKILL.md step-3 slice: the components.test.ts
# reachability census also counts this file's own mention of the basename, so it
# cannot vouch for SKILL.md.
#
# Run via:  bash plugins/soleur/skills/compound/test/route-budget-fit.test.sh

set -euo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SKILL_MD="$SCRIPT_DIR/../SKILL.md"
REF_MD="$SCRIPT_DIR/../references/route-budget-fit.md"
CAPTURE_MD="$SCRIPT_DIR/../../compound-capture/SKILL.md"

# shellcheck source=../../../test/test-helpers.sh
source "$SCRIPT_DIR/../../../test/test-helpers.sh"

START_RE='^3\. \*\*Default action'
END_RE='^4\. \*\*File-issue exception'

# Strip HTML comments (single- or multi-line), then normalize whitespace.
normalize() { perl -0pe 's/<!--.*?-->//gs' | tr '\n' ' ' | tr -s ' '; }

has() { # has <haystack> <needle> <label>
  local hit=0
  grep -qF -- "$2" <<<"$1" && hit=1
  assert_eq "1" "$hit" "$3"
}

echo "=== compound route step 3: budget-fit pins ==="

# Anchor cardinality: a renamed anchor must go RED, never run the slice to EOF.
n_start="$(grep -cE "$START_RE" "$SKILL_MD" || true)"
n_end="$(grep -cE "$END_RE" "$SKILL_MD" || true)"
assert_eq "1" "$n_start" "step-3 start anchor occurs exactly once"
assert_eq "1" "$n_end" "step-4 end anchor occurs exactly once"

# Exclusive-end slice; the anchors come from the variables above, never a second copy.
# ENVIRON, not -v: awk -v processes backslash escapes and would mangle the regexes.
slice="$(S_RE="$START_RE" E_RE="$END_RE" awk '$0 ~ ENVIRON["E_RE"] {exit} $0 ~ ENVIRON["S_RE"] {f=1} f' "$SKILL_MD" | normalize)"
assert_eq "1" "$([[ -n "${slice// /}" ]] && echo 1 || echo 0)" "step-3 slice is non-empty"

# shellcheck disable=SC2016  # literal markdown backticks, not command substitution
has "$slice" 'After the append, run `lint-skill-body-budget.py --base <merge-base>`' \
  "step 3 runs the body-budget lint with --base after the append"
has "$slice" 'confirm the bullet'\''s pointer matches exactly one learning file, else fit it before the route commit per [route-budget-fit.md](./references/route-budget-fit.md)' \
  "step 3 requires the single-match pointer and a fit before the route commit"

ref=""
[[ -f "$REF_MD" ]] && ref="$(normalize <"$REF_MD")"
has "$ref" 'fit the bullet HERE, before the route commit' \
  "reference fits at route time"
has "$ref" 'keep every clause or name the dropped one in the commit body' \
  "reference carries the dropped-clause commit-body rule"
has "$ref" 'leave at least 50 bytes under its ceiling' \
  "reference carries ship's 50-byte margin"
has "$ref" "grep -cF '<pointer>'\` prints \`1\`" \
  "reference carries the single-match pointer check"

cap=""
[[ -f "$CAPTURE_MD" ]] && cap="$(normalize <"$CAPTURE_MD")"
has "$cap" 'fit the bullet before committing per [route-budget-fit.md](../compound/references/route-budget-fit.md)' \
  "compound-capture Step 8.4 links the same fit procedure"

print_results 10
