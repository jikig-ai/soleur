#!/usr/bin/env bash
# Pins compound's Route Learning to Definition step 3 (#13353 retro, proposal
# compound-route-budget-fit): the route step must name the body-budget lint with
# --base, the exactly-one-learning-file pointer condition, and link the fit
# procedure in references/route-budget-fit.md, which carries the commit-body clause.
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

# shellcheck source=../../../test/test-helpers.sh
source "$SCRIPT_DIR/../../../test/test-helpers.sh"

START_RE='^3\. \*\*Default action'
END_RE='^4\. \*\*File-issue exception'

echo "=== compound route step 3: budget-fit pins ==="

# Anchor cardinality: a renamed anchor must go RED, never run the slice to EOF.
n_start="$(grep -cE "$START_RE" "$SKILL_MD" || true)"
n_end="$(grep -cE "$END_RE" "$SKILL_MD" || true)"
assert_eq "1" "$n_start" "step-3 start anchor occurs exactly once"
assert_eq "1" "$n_end" "step-4 end anchor occurs exactly once"

# Exclusive-end slice, whitespace-normalized so a re-wrap cannot split a phrase.
slice="$(awk '/^4\. \*\*File-issue exception/{exit} /^3\. \*\*Default action/{f=1} f' "$SKILL_MD" | tr '\n' ' ' | tr -s ' ')"
assert_eq "1" "$([[ -n "${slice// /}" ]] && echo 1 || echo 0)" "step-3 slice is non-empty"

for needle in \
  'lint-skill-body-budget.py --base' \
  'exactly one learning file' \
  '](./references/route-budget-fit.md)'; do
  hit=0
  grep -qF -- "$needle" <<<"$slice" && hit=1
  assert_eq "1" "$hit" "step 3 names: $needle"
done

ref=""
[[ -f "$REF_MD" ]] && ref="$(tr '\n' ' ' <"$REF_MD" | tr -s ' ')"
hit=0
grep -qF -- 'name the dropped one in the commit body' <<<"$ref" && hit=1
assert_eq "1" "$hit" "route-budget-fit.md carries the dropped-clause commit-body rule"

print_results 7
