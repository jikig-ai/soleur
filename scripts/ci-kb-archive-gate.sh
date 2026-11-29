#!/usr/bin/env bash
# kb-archive: the server-side evaluator behind the `kb-archive` member step of the `guards-ruleset` required umbrella
# (.github/workflows/ci.yml; #13123, ADR-032 addendum 2026-11-29).
#
# Fails the check while the head lands an added, modified or type-changed path under knowledge-base/project/{specs,
# plans,brainstorms} outside those roots' archive/. The PreToolUse hook .claude/hooks/ship-kb-archive-gate.sh is the
# early local arm of the same rule; it reads command TEXT, so a merge spelled through indirection never reaches it.
# This step reads the diff, so the spelling is irrelevant. The two predicates are copies kept equal by the parity rows
# of scripts/ci-kb-archive-gate.test.sh (a shared lib would give the hook a fail-open dependency).
#
# merge_group always enforces. pull_request enforces unless the payload says draft == true, which prints a notice.
# The one hatch is the label `kb-archive-exempt`, read LIVE (a re-run reuses its original payload) and only when there
# are live rows. An unreadable input fails; it is never read as clean. Residuals: the ADR addendum. Needs bash >= 4.4.
#
# Inputs (ALL from the step's env:, never interpolated into the run: block):
#   EVENT_NAME, REPO, GH_TOKEN                      github.event_name, github.repository, github.token
#   PR_NUMBER, PR_DRAFT, PR_HEAD_SHA                github.event.pull_request.{number,draft,head.sha}
#   MG_HEAD_SHA, MG_BASE_SHA, MG_HEAD_REF           github.event.merge_group.{head_sha,base_sha,head_ref}
#   KB_ARCHIVE_RETRY_SLEEP                          seconds between the two label reads (default 2; the suite sets 0)
#
# Output: annotations carry fixed text and a count; paths are sanitized and printed on prefixed plain lines only.
# Exit: 0 clean, draft, exempt or no PR on this event; 1 live rows or unreadable; 78 refused under set -x with a live
# credential (#7797).
set -uo pipefail

case "$-" in
  *x*)
    if [ -n "${GH_TOKEN:+x}" ]; then
      printf '[FATAL] kb-archive: refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

fail() { # fail <fixed message>
  printf '::error::kb-archive: %s\n' "$1"
  exit 1
}

case "${EVENT_NAME:-}" in
  pull_request | merge_group) ;;
  "") fail "EVENT_NAME is empty" ;;
  *)
    echo "kb-archive: no pull request on this event; nothing to evaluate"
    exit 0
    ;;
esac

# Root-relative pathspecs whatever the cwd.
root="$(git rev-parse --show-toplevel)" || fail "could not resolve the repository root"
cd "$root" || fail "could not enter the repository root"

is_commit() { [[ "$1" =~ ^[0-9a-f]{40}$ ]] && git cat-file -e "$1^{commit}" 2>/dev/null; }

if [ "$EVENT_NAME" = pull_request ]; then
  head="${PR_HEAD_SHA:-}"
  # The full ref: a TAG named origin/main shadows the short form.
  against=refs/remotes/origin/main
  git rev-parse --verify --quiet "$against^{commit}" >/dev/null || fail "refs/remotes/origin/main is missing"
else
  head="${MG_HEAD_SHA:-}"
  against="${MG_BASE_SHA:-}"
  is_commit "$against" || fail "the merge_group base sha is empty, malformed or not in this checkout"
fi
is_commit "$head" || fail "the head sha is empty, malformed or not in this checkout"

base="$(git merge-base "$against" "$head")" || fail "no merge base between the base and the head"
[ -n "$base" ] || fail "no merge base between the base and the head"
if [ "$EVENT_NAME" = merge_group ] && [ "$base" = "$head" ]; then
  fail "the merge_group base equals the head, so the census would compare the head with itself"
fi

# --no-renames turns every rename into an A row at its destination, so AMT covers what lands.
# --ignore-submodules=none: a .gitmodules `ignore = all` would otherwise hide a gitlink.
census="$(mktemp)" || fail "could not create a temporary file"
trap 'rm -f "$census"' EXIT
git diff -z --no-renames --ignore-submodules=none --name-only --diff-filter=AMT "$base" "$head" -- \
  knowledge-base/project/specs \
  knowledge-base/project/plans \
  knowledge-base/project/brainstorms >"$census" || fail "the census diff failed"
mapfile -d '' -t paths <"$census" || fail "the census file could not be read"
# mapfile returns 0 on a read error, so a non-empty census must have produced paths.
[ ! -s "$census" ] || [ "${#paths[@]}" -gt 0 ] || fail "the census file could not be read"

rows=()
for path in "${paths[@]}"; do
  case "$path" in
    knowledge-base/project/specs/archive/* | knowledge-base/project/plans/archive/* | knowledge-base/project/brainstorms/archive/* | knowledge-base/project/specs/.gitkeep) ;;
    *) rows+=("$path") ;;
  esac
done
count=${#rows[@]}

if [ "$count" -eq 0 ]; then
  echo "kb-archive: no live KB rows"
  exit 0
fi

if [ "$EVENT_NAME" = pull_request ] && [ "${PR_DRAFT:-}" = true ]; then
  printf '::notice::kb-archive: draft: %d knowledge-base artifact(s) at live paths; archive them before marking the PR ready\n' "$count"
  exit 0
fi

[[ "${REPO:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || fail "REPO is not owner/name"
if [ "$EVENT_NAME" = pull_request ]; then
  [[ "${PR_NUMBER:-}" =~ ^[0-9]+$ ]] || fail "PR_NUMBER is not a number"
  pr="$PR_NUMBER"
else
  # Parity-pinned to scripts/ci-parked-hold.sh.
  [[ "${MG_HEAD_REF:-}" =~ ^refs/heads/gh-readonly-queue/main/pr-([0-9]+)-[0-9a-f]{40}$ ]] \
    || fail "merge_group head ref does not match the queue ref pattern"
  pr="${BASH_REMATCH[1]}"
fi
pr=$((10#$pr)) # normalise leading zeros so the numeric compare below is exact

again="re-run the failed job"
[ "$EVENT_NAME" = pull_request ] || again="re-queue the PR"
sleep_s="${KB_ARCHIVE_RETRY_SLEEP:-2}"
[[ "$sleep_s" =~ ^[0-9]+$ ]] || sleep_s=2

# ONE bounded retry (2 attempts) so a single transient API 5xx does not block the queue. The census is already in rows,
# so its file is reused for gh's stderr.
fetched=0
code=""
payload=""
for attempt in 1 2; do
  if payload="$(gh api "repos/${REPO}/pulls/${pr}" 2>"$census")"; then
    fetched=1
    break
  fi
  code="$(grep -oE 'HTTP [0-9]{3}' "$census" | head -n1 | cut -d' ' -f2)"
  [ "$attempt" -eq 1 ] && sleep "$sleep_s"
done
[ "$fetched" -eq 1 ] || fail "label state unreadable (HTTP ${code:-unknown}); $again"

# A wrong or partial body must never pass as "exempt".
jq -e --argjson pr "$pr" '(.number == $pr) and (.labels | type == "array")' <<<"$payload" >/dev/null 2>&1 \
  || fail "label state unreadable (unexpected response body); $again"
jq -e '[.labels[] | .name] | any(. == "kb-archive-exempt")' <<<"$payload" >/dev/null 2>&1
exempt=$?
[ "$exempt" -le 1 ] || fail "label state unreadable (label list could not be evaluated); $again"

print_rows() { # sanitized, at most 10 rows of 80 characters (a longer path keeps its end), never at line start
  local p n=0
  for p in "${rows[@]}"; do
    n=$((n + 1))
    if [ "$n" -gt 10 ]; then
      printf 'kb-archive: +%d more\n' "$((count - 10))"
      return
    fi
    p="$(printf '%s' "$p" | LC_ALL=C tr -c ' -~' '?')"
    p="${p//%/?}"
    while [[ "$p" == *'##['* ]]; do p="${p//'##['/'#-['}"; done
    [ "${#p}" -le 80 ] || p="...${p: -77}"
    printf 'kb-archive row: %s\n' "$p"
  done
}

if [ "$exempt" -eq 0 ]; then
  printf '::warning::kb-archive: %d knowledge-base artifact(s) at live paths under the kb-archive-exempt label\n' "$count"
  print_rows
  exit 0
fi

printf '::error::kb-archive: %d knowledge-base artifact(s) would land at live paths; archive them before merging\n' "$count"
print_rows
echo "Fix, from the repository root of the PR branch after git fetch origin main, and commit after each step (archive-kb reads commits). List the changes with:"
echo "  git -c core.quotePath=false diff --no-renames --ignore-submodules=none --name-status \"\$(git merge-base origin/main HEAD)\" HEAD -- knowledge-base/project/{specs,plans,brainstorms} ':(exclude)knowledge-base/project/specs/.gitkeep'"
echo "1. Undo what is not this feature's own (a sibling feature's file, a file you added under a sibling's directory, a file taken out of archive/, a replaced root directory). A rows: git rm PATH; M, T and D rows: git checkout \"\$(git merge-base origin/main HEAD)\" -- PATH"
echo "2. Archive your own artifacts: bash plugins/soleur/skills/archive-kb/scripts/archive-kb.sh"
echo "3. An A, M or T row still listed outside its root's archive/ after that: git mv it into its own root's archive/ directory."
echo "Then push."
if [ "$EVENT_NAME" = pull_request ]; then
  echo "If the artifact must land live: add the label kb-archive-exempt, then re-run the failed job (adding a label does not re-trigger it)."
else
  echo "If the artifact must land live: add the label kb-archive-exempt, then re-queue the PR."
fi
exit 1
