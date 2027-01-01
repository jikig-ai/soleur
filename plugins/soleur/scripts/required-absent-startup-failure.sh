#!/usr/bin/env bash
# required-absent-startup-failure.sh [--event merge_group] <pr-number> <required context>... — is a required context absent on the
# PR head because its workflow failed at startup? (#13415 retro, proposals 1 and 8.)
#
# The Phase 7 poll (ship) and its merge-pr mirror call this ONCE, at queue-wait expiry, just before they would fall back to the
# BEHIND auto-sync. A failed-at-startup run cannot itself be re-run, and a blind sync fires new runs that fail the same way while
# the cause persists (pull_request_target workflows that never start leave `cla-check` / `cla-evidence` absent), so on a hit the
# poll stops instead of pushing and the recovery is ready-run-wait.md's startup_failure bullet. Parsing lives HERE; the fences only
# dispatch on the marker line this prints.
#
# READ-ONLY. Four GitHub reads, in order, each stdout-only (`2>/dev/null`: `gh pr view` prints a hint on stderr for an open PR) and
# each rc-checked — a non-zero exit of ANY read is state=error and its partial stdout is never parsed:
#   1. gh pr view <PR> --json headRefOid                                  → the head sha
#   2. commits/<sha>/check-runs (paginated)                               → check-run names, one @json string per name
#   3. commits/<sha>/status (paginated)                                   → commit-status contexts, one @json string per context
#   4. actions/runs?head_sha=<sha> (paginated)                            → event, status, conclusion, id, path per run
# The required set is NOT re-read: the fence passes its own REQUIRED_CHECKS (from its one answered rules read) as trailing args.
#
# --event merge_group (#13614 item 3) asks the same question of the PR's MERGE QUEUE ENTRY instead of its head. Read 1 becomes
#   1'. gh api graphql  pullRequest(number).mergeQueueEntry { state headCommit { oid } }   → the entry head sha
# (a PR with no entry is state=none reason=not-queued; a failed or unparseable read is state=error reason=entry, NEVER none: a
# failed read taken as "not queued" is the #13693 class), reads 2-4 run on the entry head, and (b) counts only `merge_group` runs.
# Nothing else changes: the same cleaning, sanitizers and one-line output. The mode flag, when given, leads the argv.
#
# state=hit only when ALL THREE hold:
#   (a) a required context has no check run and no commit status on the head (names compared exactly, as JSON strings, so a
#       name carrying a newline cannot split into two "present" names);
#   (b) for at least one workflow path, the LATEST pull_request / pull_request_target run of that path at the head (highest run
#       id) ended startup_failure (other events do not count; a later run of the same path supersedes an earlier failure);
#       in --event merge_group mode, the latest merge_group run of that path at the entry head instead;
#   (c) no run at that head, of any event, is still running (any status other than `completed`).
# Contexts and workflows are LISTED, not paired: a startup_failure run creates no check runs, so a pairing cannot be proven.
#
# Output: exactly ONE line, exit 0 on every path (the marker is the answer, never the exit code):
#   SOLEUR_REQUIRED_ABSENT_STARTUP_FAILURE state=<hit|none|error> pr=<N|-> sha=<sha|unknown> reason=<word> event=<pull_request|merge_group|-> ctx=<a, b|-> wf=<p, q|->
# reason= is one of: hit → startup-failure; none → all-present | run-in-flight | no-startup-failure | not-queued; error → usage |
# no-required-set | no-jq | pr-view | entry | check-runs | status | runs | parse. ctx= and wf= are plain text (not JSON), each item joined
# with ", "; `-` when empty. event= names the mode the answer is about (#13709 review: a merge_group none and a pull_request none
# read alike without it); `-` only for a malformed --event. It sits before the two free-text fields, so a crafted ctx or wf cannot
# supply it. Every non-hit (none, error) means "carry on as today" — the fence falls toward the sync, never a stop.
#
# ctx= and wf= are UNTRUSTED PR data: printed, never executed, never passed to eval or a command substitution. ctx comes from the
# ruleset (the fence's args) and goes through soleur_ctx_sanitize. wf is AUTHOR-CONTROLLED (a pull_request run's workflow file comes
# from the PR head, and an invalid file is exactly what ends startup_failure), so each path is printed only when it matches
# ^\.github/workflows/[A-Za-z0-9._-]{1,100}\.ya?ml$, else as <unprintable>. Both fields are capped at 200 bytes on a character boundary.
set -uo pipefail

M=SOLEUR_REQUIRED_ABSENT_STARTUP_FAILURE
if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
  printf 'usage: required-absent-startup-failure.sh [--event merge_group] <pr-number> <required context>... — read-only; prints one line: %s state=<hit|none|error> pr=<N|-> sha=<sha|unknown> reason=<word> event=<pull_request|merge_group|-> ctx=<contexts|-> wf=<workflow paths|-> and exits 0\n' "$M"
  exit 0
fi

# An inherited git-location variable (a hook's GIT_DIR) would redirect gh's {owner}/{repo} resolution.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd -P)"
# Shared context-sanitize lib (#10395). When it cannot be sourced the fallback is battery-owed.sh's strip set (C0, DEL, LS, PS).
_ctx_lib="$HERE/lib/context-sanitize.sh"
# shellcheck source=lib/context-sanitize.sh disable=SC1091
[[ -r "$_ctx_lib" ]] && source "$_ctx_lib" 2>/dev/null
declare -F soleur_ctx_sanitize >/dev/null 2>&1 \
  || soleur_ctx_sanitize() { LC_ALL=C tr -d '\000-\037\177' | LC_ALL=C sed $'s/\xe2\x80\xa8//g; s/\xe2\x80\xa9//g'; }

# cap200: at most 200 bytes, cut on a UTF-8 character boundary (jq counts the bytes of each codepoint).
cap200() {
  jq -Rrs 'reduce (explode[] | [.] | implode) as $c ({s: "", b: 0, stop: false};
      if .stop then . elif (.b + ($c | utf8bytelength)) > 200 then .stop = true else .s += $c | .b += ($c | utf8bytelength) end) | .s' \
    2>/dev/null || printf -- '-'
}
say() {   # say <state> <pr> <sha> <reason> <ctx> <wf> — the one line
  local c w
  c="$(printf '%s' "$5" | soleur_ctx_sanitize | cap200)"; w="$(printf '%s' "$6" | soleur_ctx_sanitize | cap200)"
  printf '%s state=%s pr=%s sha=%s reason=%s event=%s ctx=%s wf=%s\n' "$M" "$1" "$2" "$3" "$4" "$EVENT" "${c:--}" "${w:--}"
  exit 0
}

# The one mode switch: `--event merge_group` (leading) selects the entry-head read and the merge_group run filter. Any other value,
# or a bare flag, is a usage error with no read. EVERY argument is scanned for `--event*` first: a second `--event` (a repeated
# leading one included), an `--event=<x>` spelling, or one after the first position is a usage error with event=-, never a PR
# number or a required context named "--event" that answers a question the caller did not ask.
EVENT=pull_request
_n_ev=0
for _a in "$@"; do [[ "$_a" != --event* ]] || _n_ev=$((_n_ev + 1)); done
if (( _n_ev > 1 )) || { (( _n_ev == 1 )) && [[ "${1:-}" != --event ]]; }; then EVENT=-; say error - unknown usage - -; fi
if [[ "${1:-}" == --event ]]; then
  [[ "${2:-}" == merge_group ]] || { EVENT=-; say error - unknown usage - -; }
  EVENT=merge_group; shift 2
fi
PR="${1:-}"
# Explicit digit class: in a UTF-8 locale [0-9] matches non-ASCII digits. At most 15 digits.
[[ "$PR" =~ ^[0123456789]{1,15}$ ]] || say error - unknown usage - -
shift
(( $# > 0 )) || say error "$PR" unknown no-required-set - -
command -v jq >/dev/null 2>&1 || say error "$PR" unknown no-jq - -

if [[ "$EVENT" == merge_group ]]; then
  # The entry head, never headRefOid: the queue builds and tests its own merge commit. `-` = unreadable, `not-queued` = no entry.
  # shellcheck disable=SC2016  # `$owner` / `$name` / `$number` are GraphQL variables, not shell
  q='query($owner: String!, $name: String!, $number: Int!) { repository(owner: $owner, name: $name) { pullRequest(number: $number) { mergeQueueEntry { state headCommit { oid } } } } }'
  jqe='.data.repository.pullRequest | if type != "object" or (has("mergeQueueEntry") | not) then "-" elif .mergeQueueEntry == null then "not-queued" else (.mergeQueueEntry.headCommit.oid // "-") end'
  rc=0; sha="$(gh api graphql -F owner='{owner}' -F name='{repo}' -F number="$PR" -f query="$q" --jq "$jqe" 2>/dev/null)" || rc=$?
  (( rc == 0 )) || say error "$PR" unknown entry - -
  [[ "$sha" == not-queued ]] && say none "$PR" unknown not-queued - -
  [[ "$sha" =~ ^[0123456789abcdef]{7,64}$ ]] || say error "$PR" unknown entry - -
else
  rc=0; sha="$(gh pr view "$PR" --json headRefOid --jq '.headRefOid' 2>/dev/null)" || rc=$?
  (( rc == 0 )) || say error "$PR" unknown pr-view - -
  [[ "$sha" =~ ^[0123456789abcdef]{7,64}$ ]] || say error "$PR" unknown pr-view - -
fi

rc=0; names="$(gh api --paginate "repos/{owner}/{repo}/commits/$sha/check-runs?per_page=100" --jq '.check_runs[].name | @json' 2>/dev/null)" || rc=$?
(( rc == 0 )) || say error "$PR" "$sha" check-runs - -
rc=0; ctxs="$(gh api --paginate "repos/{owner}/{repo}/commits/$sha/status?per_page=100" --jq '.statuses[].context | @json' 2>/dev/null)" || rc=$?
(( rc == 0 )) || say error "$PR" "$sha" status - -
rc=0; runs="$(gh api --paginate "repos/{owner}/{repo}/actions/runs?head_sha=$sha&per_page=100" \
  --jq '.workflow_runs[] | [(.event // "-"), (.status // "-"), (.conclusion // "-"), (.id // 0 | tostring), (.path // "-")] | @tsv' 2>/dev/null)" || rc=$?
(( rc == 0 )) || say error "$PR" "$sha" runs - -

# (a) absent required contexts, in the fence's order; exact JSON-string comparison against every present name. Each arg carries an
# `x` prefix (stripped in jq) so a context named `-e` is never read as a jq option (`--` after --args needs jq >= 1.7).
rc=0; absent="$(printf '%s\n%s\n' "$names" "$ctxs" \
  | jq -rs --args '. as $p | [$ARGS.positional[] | .[1:] | select(. as $r | ($p | any(.[]; . == $r)) | not)] | join(", ")' "${@/#/x}" 2>/dev/null)" || rc=$?
(( rc == 0 )) || say error "$PR" "$sha" parse - -
[[ -n "$absent" ]] || say none "$PR" "$sha" all-present - -

# (b) pull_request / pull_request_target (merge_group in --event merge_group mode) startup failures of each path's latest run, (c) anything still running. A null field
# reads `-` / 0 (jq's `//` replaces null only; the API sends no empty strings), so the tab IFS never collapses a field; @tsv
# escapes a newline, so a path is one line.
inflight=0; wf=""; p_path=(); p_id=(); p_co=()
while IFS=$'\t' read -r ev st co id path; do
  [[ -z "$ev$st$co$id$path" ]] && continue
  [[ "$st" != completed ]] && inflight=1
  if [[ "$EVENT" == merge_group ]]; then [[ "$ev" == merge_group ]] || continue
  else [[ "$ev" == pull_request || "$ev" == pull_request_target ]] || continue; fi
  [[ "$id" =~ ^(0|[123456789][0123456789]{0,17})$ ]] || id=0   # decimal, no leading zero (octal), fits int64
  p_path+=("$path"); p_id+=("$id"); p_co+=("$co")
done <<<"$runs"
for j in "${!p_path[@]}"; do
  [[ "${p_co[$j]}" == startup_failure ]] || continue
  path="${p_path[$j]}"; latest=1
  for k in "${!p_path[@]}"; do
    [[ "${p_path[$k]}" == "$path" ]] && (( p_id[k] > p_id[j] )) && { latest=0; break; }
  done
  (( latest == 1 )) || continue
  LC_ALL=C grep -qE '^\.github/workflows/[A-Za-z0-9._-]{1,100}\.ya?ml$' <<<"$path" || path='<unprintable>'
  case ", $wf, " in *", $path, "*) ;; *) wf="${wf:+$wf, }$path" ;; esac
done
(( inflight == 0 )) || say none "$PR" "$sha" run-in-flight "$absent" -
[[ -n "$wf" ]] || say none "$PR" "$sha" no-startup-failure "$absent" -
say hit "$PR" "$sha" startup-failure "$absent" "$wf"
