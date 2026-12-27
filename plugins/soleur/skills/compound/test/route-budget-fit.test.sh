#!/usr/bin/env bash
# Pins compound's Route Learning to Definition step 3 (#13353 retro, proposal
# compound-route-budget-fit): the route step must run the body-budget lint with
# --base and a 50-byte margin, check that the pointer matches exactly one learning
# file, and fit the bullet BEFORE the route commit per references/route-budget-fit.md.
# The reference must keep the clause rule, ship's margin and an untracked-aware
# pointer count. compound-capture Step 8.4, the sibling routing surface, must run
# the same checks and link the same procedure.
#
# How the pins work: HTML comments are stripped from the WHOLE file before slicing
# (a comment opened above an anchor cannot hide a section, and a needle inside a
# comment cannot stand in for the rule). Each region is split into sentence
# fragments at `.`/`;`/`:` + space, and each rule fragment must occur as a WHOLE
# fragment exactly once, so a word inserted before or after a clause ("you need not
# confirm", "... at ship time only") changes the fragment and reds it.
# Residuals (stated, not pinned): an ADDED sentence that contradicts a pinned one
# stays green, including one ending in `.`/`;`/`:` inserted right before a pinned
# sentence; and a heading or step hidden inside a code fence is not detected. Those
# are the limits of a text pin (cq-assert-anchor-not-bare-token).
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

# An unterminated `<!--` strips to end of input, so it cannot hide text either.
strip() { perl -0pe 's/<!--.*?(?:-->|\z)//gs' "$1"; }

# region <file> <start-re> <end-re>: comment-stripped, exclusive-end slice, one
# sentence fragment per line. ENVIRON, not -v: awk -v processes backslash escapes
# and would mangle the regexes.
region() {
  # Drain stdin rather than calling `exit` on E_RE: under `set -o pipefail` + SIGPIPE=SIG_IGN
  # (GitHub Actions runner) + parallel CPU load, an early awk exit races perl's 8 KiB writes
  # and fails with `Unable to flush stdout: Broken pipe` (rc=1; #14131 r1 w4 run 49539970217).
  strip "$1" | S_RE="$2" E_RE="$3" awk '!d && $0 ~ ENVIRON["E_RE"] {d=1} !d && $0 ~ ENVIRON["S_RE"] {f=1} f && !d' |
    tr '\n' ' ' | tr -s ' ' | perl -pe 's/([.;:]) +/$1\n/g'
}

# anchors <file> <start-re> <end-re> <label>: each anchor occurs exactly once in the
# comment-stripped file, so a renamed anchor reds instead of running the slice to EOF.
anchors() {
  local body
  body="$(strip "$1")"
  assert_eq "1" "$(grep -cE -- "$2" <<<"$body" || true)" "$4: start anchor occurs exactly once"
  assert_eq "1" "$(grep -cE -- "$3" <<<"$body" || true)" "$4: end anchor occurs exactly once"
}

# sentence <region> <fragment> <label>: the fragment occurs whole, exactly once.
sentence() {
  assert_eq "1" "$(grep -cxF -- "$2" <<<"$1" || true)" "$3"
}

echo "=== compound route step 3: budget-fit pins ==="

S3_START='^3\. \*\*Default action'
S3_END='^4\. \*\*File-issue exception'
anchors "$SKILL_MD" "$S3_START" "$S3_END" "compound step 3"
step3="$(region "$SKILL_MD" "$S3_START" "$S3_END")"
# shellcheck disable=SC2016  # literal markdown backticks, not command substitution
sentence "$step3" 'After the append, run `lint-skill-body-budget.py --base <merge-base>` (keep 50 B spare) and confirm the bullet'\''s pointer matches exactly one learning file, else fit it before the route commit per [route-budget-fit.md](./references/route-budget-fit.md).' \
  "step 3 runs the lint with --base and the margin, requires the single-match pointer, and fits before the route commit"

ref=""
[[ -f "$REF_MD" ]] && ref="$(region "$REF_MD" '^# Fit a routed bullet' '^\*\*Why:\*\*')"
# shellcheck disable=SC2016  # literal markdown backticks, not command substitution
for frag in \
  'For a budgeted SKILL.md, a lint pass is not enough.' \
  'If the file does not fit, fit the bullet here, before the commit, by one of two routes:' \
  'Keep every clause, or name the dropped one in the commit body.' \
  'Move the detail into a step-gated `references/` file of the target skill, and link it from the bullet.' \
  'Either way, the pointer must still match exactly one learning file.'; do
  sentence "$ref" "$frag" "reference states: $frag"
done
# shellcheck disable=SC2016  # literal markdown backticks, not command substitution
sentence "$ref" 'Leave at least 50 bytes under its ceiling, the margin ship'\''s ready run requires (ship'\''s `ready-run-wait.md` reference):' \
  "reference carries ship's 50-byte margin"
# shellcheck disable=SC2016  # literal markdown backticks, not command substitution
sentence "$ref" '`git fetch --no-tags --quiet origin main && python3 "$(git rev-parse --show-toplevel)/scripts/lint-skill-body-budget.py" --base "$(git merge-base origin/main HEAD)"`.' \
  "reference carries the merge-base lint command"
# shellcheck disable=SC2016  # literal markdown backticks, not command substitution
sentence "$ref" '`git ls-files -co --exclude-standard -- '\''knowledge-base/project/learnings/**'\'' | grep -cF '\''<pointer>'\''` prints `1`.' \
  "reference counts tracked and untracked learnings for the pointer check"

C84_START='^#### 8\.4 Apply'
C84_END='^## Automatic Consolidation'
cap=""
if [[ -f "$CAPTURE_MD" ]]; then
  anchors "$CAPTURE_MD" "$C84_START" "$C84_END" "compound-capture Step 8.4"
  cap="$(region "$CAPTURE_MD" "$C84_START" "$C84_END")"
fi
sentence "$cap" "Then run the two checks of compound's route step 3 (the body-budget lint with its 50-byte margin, and the exactly-one-learning-file pointer match), and run them again after an Edit." \
  "compound-capture Step 8.4 runs the same two checks, again after an Edit"
sentence "$cap" 'If either fails, fit the bullet before committing per [route-budget-fit.md](../compound/references/route-budget-fit.md).' \
  "compound-capture Step 8.4 links the same fit procedure"

print_results 15
