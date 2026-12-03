#!/usr/bin/env bash
# required-absent-startup-failure.sh <pr-number> <required context>... — is a required context absent on the PR head because its
# workflow failed at startup? (#13415 retro, proposals 1 and 8.)
#
# The Phase 7 poll (ship) and its merge-pr mirror call this ONCE, at queue-wait expiry, just before they would fall back to the
# BEHIND auto-sync. A sync cannot re-run a workflow that failed at startup (pull_request_target workflows that never start leave
# `cla-check` / `cla-evidence` absent forever), so on a hit the poll stops instead of pushing. Parsing lives HERE; the fences only
# dispatch on the marker line this prints.
#
# READ-ONLY. Four GitHub reads, in order, each stdout-only (`2>/dev/null`: `gh pr view` prints a hint on stderr for an open PR) and
# each rc-checked — a non-zero exit of ANY read is state=error and its partial stdout is never parsed:
#   1. gh pr view <PR> --json headRefOid                                  → the head sha
#   2. commits/<sha>/check-runs (paginated)                               → check-run names, one @json string per name
#   3. commits/<sha>/status (paginated)                                   → commit-status contexts, one @json string per context
#   4. actions/runs?head_sha=<sha> (paginated)                            → event, status, conclusion, path per run
# The required set is NOT re-read: the fence passes its own REQUIRED_CHECKS (read once at loop entry) as trailing args.
#
# state=hit only when ALL THREE hold:
#   (a) a required context has no check run and no commit status on the head (names compared exactly, as JSON strings, so a
#       name carrying a newline cannot split into two "present" names);
#   (b) at least one pull_request / pull_request_target run at that head ended startup_failure (other events do not count);
#   (c) no run at that head, of any event, is still running (any status other than `completed`).
# Contexts and workflows are LISTED, not paired: a startup_failure run creates no check runs, so a pairing cannot be proven.
#
# Output: exactly ONE line, exit 0 on every path (the marker is the answer, never the exit code):
#   SOLEUR_REQUIRED_ABSENT_STARTUP_FAILURE state=<hit|none|error> pr=<N|-> sha=<sha|unknown> reason=<word> ctx=<a, b|-> wf=<p, q|->
# Every non-hit (none, error) means "carry on as today" — the fence falls toward the sync, never toward a stop.
#
# ctx= and wf= are UNTRUSTED PR data: printed, never executed, never passed to eval or a command substitution. ctx comes from the
# ruleset (the fence's args) and goes through soleur_ctx_sanitize. wf is AUTHOR-CONTROLLED (a pull_request run's workflow file comes
# from the PR head, and an invalid file is exactly what ends startup_failure), so each path is printed only when it matches
# ^\.github/workflows/[A-Za-z0-9._-]{1,100}\.ya?ml$, else as <unprintable>. Both fields are capped at 200 bytes on a character boundary.
set -uo pipefail

M=SOLEUR_REQUIRED_ABSENT_STARTUP_FAILURE
if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
  printf 'usage: required-absent-startup-failure.sh <pr-number> <required context>... — read-only; prints one line: %s state=<hit|none|error> pr=<N> sha=<sha|unknown> reason=<word> ctx=<contexts|-> wf=<workflow paths|-> and exits 0\n' "$M"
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
  printf '%s state=%s pr=%s sha=%s reason=%s ctx=%s wf=%s\n' "$M" "$1" "$2" "$3" "$4" "${c:--}" "${w:--}"
  exit 0
}

PR="${1:-}"
# Explicit digit class: in a UTF-8 locale [0-9] matches non-ASCII digits. At most 15 digits.
[[ "$PR" =~ ^[0123456789]{1,15}$ ]] || say error - unknown usage - -
shift
(( $# > 0 )) || say error "$PR" unknown no-required-set - -
command -v jq >/dev/null 2>&1 || say error "$PR" unknown no-jq - -

rc=0; sha="$(gh pr view "$PR" --json headRefOid --jq '.headRefOid' 2>/dev/null)" || rc=$?
(( rc == 0 )) || say error "$PR" unknown pr-view - -
[[ "$sha" =~ ^[0123456789abcdef]{7,64}$ ]] || say error "$PR" unknown pr-view - -

rc=0; names="$(gh api --paginate "repos/{owner}/{repo}/commits/$sha/check-runs?per_page=100" --jq '.check_runs[].name | @json' 2>/dev/null)" || rc=$?
(( rc == 0 )) || say error "$PR" "$sha" check-runs - -
rc=0; ctxs="$(gh api --paginate "repos/{owner}/{repo}/commits/$sha/status?per_page=100" --jq '.statuses[].context | @json' 2>/dev/null)" || rc=$?
(( rc == 0 )) || say error "$PR" "$sha" status - -
rc=0; runs="$(gh api --paginate "repos/{owner}/{repo}/actions/runs?head_sha=$sha&per_page=100" \
  --jq '.workflow_runs[] | [.event, .status, (.conclusion // ""), .path] | @tsv' 2>/dev/null)" || rc=$?
(( rc == 0 )) || say error "$PR" "$sha" runs - -

# (a) absent required contexts, in the fence's order; exact JSON-string comparison against every present name.
rc=0; absent="$(printf '%s\n%s\n' "$names" "$ctxs" \
  | jq -rs --args '. as $p | [$ARGS.positional[] | select(. as $r | ($p | any(.[]; . == $r)) | not)] | join(", ")' "$@" 2>/dev/null)" || rc=$?
(( rc == 0 )) || say error "$PR" "$sha" parse - -
[[ -n "$absent" ]] || say none "$PR" "$sha" all-present - -

# (b) pull_request / pull_request_target startup failures, (c) anything still running.
inflight=0; wf=""
while IFS=$'\t' read -r ev st co path; do
  [[ -z "$ev$st$co$path" ]] && continue
  [[ "$st" != completed ]] && inflight=1
  if [[ "$co" == startup_failure && ( "$ev" == pull_request || "$ev" == pull_request_target ) ]]; then
    if ! LC_ALL=C grep -qE '^\.github/workflows/[A-Za-z0-9._-]{1,100}\.ya?ml$' <<<"$path" || [[ "$path" == *$'\n'* ]]; then
      path='<unprintable>'
    fi
    case ", $wf, " in *", $path, "*) ;; *) wf="${wf:+$wf, }$path" ;; esac
  fi
done <<<"$runs"
(( inflight == 0 )) || say none "$PR" "$sha" run-in-flight "$absent" -
[[ -n "$wf" ]] || say none "$PR" "$sha" no-startup-failure "$absent" -
say hit "$PR" "$sha" startup-failure "$absent" "$wf"
