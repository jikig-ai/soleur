#!/usr/bin/env bash
# Follow-through verification for #12878: the throwaway Better Stack canary behind
# `soleur-inngest-cutover-flip-silent-prd` is retired and its apply window is cleaned up.
#
# Why a probe: the retirement was due 2026-11-20T00:17Z and its only executor was a session's Monitor
# loops. The session ended, nobody retired the canary, and its by-design incident stayed open.
#
# Conditions, read from this checkout (the sweeper checks out main) and from open GitHub issues:
#   1  the canary's name on no non-comment line of any .tf under apps/web-platform/infra
#   2  no OPEN ci/betterstack-incident issue whose title names the canary or the production alert
#   3  neither canary address on a non-comment line of apply-web-platform-infra.yml or the census suite
#
# Exit semantics (sweep-followthroughs.sh contract):
#   0 PASS              all three hold (the sweeper closes #12878)
#   3 CANNOT ESTABLISH  a file is unreadable or is not the file expected, gh failed, or the list hit its limit
#   5 ACTION REQUIRED   at least one condition is false; the output names each one
#  78 REFUSED           xtrace is enabled while GH_TOKEN is live (#7797)
# Never 1: an unretired canary is not a regression of anything.
#
# RESIDUAL: exit 0 does not prove the two vendor objects are gone, nor that the production alert is unpaused
# with rows arriving. Condition 2 proves only that no mirror issue is open now. The apply log's `2 destroyed` and the vendor reads recorded on #12878 are that proof.
#
# CREDENTIAL POSTURE: GH_TOKEN with issues:read, declared via the directive's secrets= clause. No Better
# Stack token: the issue mirror already reads the vendor.
# RETIREMENT: when #12878 closes and its follow-through label is removed, delete this file,
# inngest-flip-canary-retired-12878.test.sh, their test-all registration and the generated shard and
# duration rows, and its mention in followthrough-convention.md; re-census with `git grep inngest-flip-canary-retired-12878`.

set -uo pipefail

case "$-" in
  *x*)
    if [[ -n "${GH_TOKEN:+x}" ]]; then
      printf '[FATAL] refusing to run under xtrace: this probe holds GH_TOKEN and -x would print it (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

REPO='jikig-ai/soleur'
LABEL='ci/betterstack-incident'
NAME_PART='soleur-inngest-cutover-flip-silent'
LIMIT=200
PROD='inngest_cutover_flip_silent'
CANARY="${PROD}_canary"

cannot() {
  echo "CANNOT ESTABLISH: $1" >&2
  exit 3
}

[[ -n "${GH_TOKEN:-}" ]] || cannot 'GH_TOKEN is not set'

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)" || cannot 'the checkout root does not resolve'
TF="$ROOT/apps/web-platform/infra/betterstack-logs-alerts.tf"
WF="$ROOT/.github/workflows/apply-web-platform-infra.yml"
CENSUS="$ROOT/tests/scripts/test-infra-privileged-tier-census.sh"

# Each file must still hold a line that outlives the retirement: an absence read from an empty, moved or
# truncated file is not an absence.
expect_line() { # <file> <extended regex>
  [[ -r "$1" ]] || cannot "${1#"$ROOT"/} is not readable"
  grep -qE -- "$2" "$1" || cannot "${1#"$ROOT"/} no longer holds its anchor line (/$2/)"
}
expect_line "$TF" "^[[:space:]]*resource[[:space:]]+\"logtail_exploration_alert\"[[:space:]]+\"${PROD}\""
expect_line "$WF" "-target=logtail_exploration_alert\\.${PROD}([^_[:alnum:]]|\$)"
expect_line "$CENSUS" 'INTENDED_DESTROYS'

holds_code() { # <file> <extended regex> -> 0 when a non-comment line matches
  local hit
  [[ -r "$1" ]] || cannot "${1#"$ROOT"/} is not readable"
  hit="$(grep -avE '^[[:space:]]*#' "$1" | grep -acE -- "$2" || true)"
  (( hit > 0 ))
}

open=()
tf_list="$(find "${TF%/*}" -name '*.tf' -not -path '*/.terraform/*')" || cannot 'listing the infra .tf files failed'
[[ -n "$tf_list" ]] || cannot 'no infra .tf file was listed'
mapfile -t tf_files <<<"$tf_list"
for f in "${tf_files[@]}"; do
  if holds_code "$f" "$CANARY"; then
    open+=("condition 1: the canary is still named in ${f#"$ROOT"/}")
  fi
done

rows="$(timeout 60 gh issue list --repo "$REPO" --label "$LABEL" --state open --limit "$LIMIT" --json number,title 2>/dev/null)" \
  || cannot "listing open ${LABEL} issues failed"
count="$(jq -e 'if type == "array" and all(.[]; (.number | type == "number") and (.title | type == "string")) then length else error("shape") end' <<<"$rows" 2>/dev/null)" \
  || cannot "the open ${LABEL} issue list has an unexpected shape"
(( count < LIMIT )) || cannot "the open ${LABEL} issue list reached its limit of ${LIMIT}"
issues="$(jq -r --arg t "$NAME_PART" '[.[] | select(.title | contains($t)) | "#\(.number)"] | join(" ")' <<<"$rows")" \
  || cannot "the open ${LABEL} issue list could not be projected"
if [[ -n "$issues" ]]; then
  open+=("condition 2: open incident issue(s) ${issues} name ${NAME_PART}")
fi

for f in "$WF" "$CENSUS"; do
  if holds_code "$f" "logtail_exploration(_alert)?\\.${CANARY}([^_[:alnum:]]|\$)"; then
    open+=("condition 3: a canary address is still named in ${f#"$ROOT"/}")
  fi
done

if (( ${#open[@]} )); then
  echo "ACTION REQUIRED: the inngest cutover-flip canary is not fully retired."
  printf -- '- %s\n' "${open[@]}"
  echo "Next: the remaining steps are on #12878. Do not close a mirror issue by hand while its incident is open."
  exit 5
fi
echo "PASS: no canary in the infra .tf files, no open canary or production mirror issue, no canary address left in the apply workflow or the census."
exit 0
