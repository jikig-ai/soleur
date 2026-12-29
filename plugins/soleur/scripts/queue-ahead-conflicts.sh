#!/usr/bin/env bash
# queue-ahead-conflicts.sh <pr-number> [--head <sha>] — which merge-queue entries conflict with this PR, and in which files?
#
# An entry AHEAD that changes the same lines removes this PR from the queue once it merges (reason merge_conflict), often hours later.
# ship and merge-pr run this directly before arming and at the first `[ship.phase7.queued]`; what to do with the answer is in
# skills/ship/references/merge-queue-dequeue.md, "Conflict with an entry ahead". Run it inside a checkout whose `origin` is the PR's repo.
#
#   without --head   the PR's pushed head against the entries ahead: every entry when the PR is not queued, lower positions when it is.
#   with --head      a local, unpushed fix against EVERY other entry and the freshly fetched base branch, because a PR that leaves the
#                    queue goes behind all of them.
#
# Per member one line, nothing for a clean pair:
#   conflict ahead=#<n> eta_min=<minutes|unknown> files=<a, b|->     conflict base=<branch> files=<a, b|->
#   unknown ahead=#<n> reason=<stacked|unreadable>                   unknown base=<branch> reason=<stacked|unreadable>
# Last line, always exactly one, and the only authority (a run without it is unknown, whatever its exit code):
#   queue-ahead: state=<clean|conflict|unknown|no-queue> pr=<n> listed=<members to compare> checked=<members with a verdict>
# A run that could compare nothing says `reason=<usage|gh|parse|partial|not-open|base-fetch|head> listed=0 checked=0` there.
# Exit: 0 clean or no-queue, 1 at least one conflict, 2 unknown. A conflict wins over an unknown; checked < listed still shows the gap.
#
# A merge-tree rc of 1 is a conflict ONLY with a tree OID on the first line: a missing object is rc 1 with empty output. A clean pair whose
# merge bases are not all on the base branch (a stacked PR) can still conflict after the squash, so it is `stacked`, not clean.
#
# READ-ONLY: writes git objects and the base's remote-tracking ref; never a branch, the index, the working tree, FETCH_HEAD, GitHub or the PR.
# File names are untrusted PR data: core.quotePath escapes control characters, and they are printed, never executed.
set -uo pipefail
export LC_ALL=C GIT_TERMINAL_PROMPT=0
# An inherited git-location variable (a hook's GIT_DIR) would redirect every git read below and gh's {owner}/{repo}.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE

if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
  cat <<'EOF'
usage: queue-ahead-conflicts.sh <pr-number> [--head <sha>]   (read-only)
  conflict ahead=#<n> eta_min=<minutes|unknown> files=<a, b|->   one line per conflicting entry (base=<branch> for the base, with --head)
  unknown ahead=#<n> reason=<stacked|unreadable>                 one line per entry without a verdict
  queue-ahead: state=<clean|conflict|unknown|no-queue> pr=<n> listed=<L> checked=<C>   always the last line; without it: unknown
exit: 0 clean or no-queue, 1 conflict, 2 unknown
EOF
  exit 0
fi

PR=-
whole() { printf 'queue-ahead: state=unknown pr=%s reason=%s listed=0 checked=0\n' "$PR" "$1"; exit 2; }
is_num() { [[ "$1" =~ ^[0-9]{1,15}$ ]]; }
is_oid() { [[ "$1" =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]]; }

is_num "${1:-}" || whole usage
PR="$1"; CAND=""
case "$#" in
  1) ;;
  3) [[ "$2" == --head && -n "$3" ]] || whole usage; CAND="$3" ;;
  *) whole usage ;;
esac
case "$(git merge-tree -h 2>&1)" in *--write-tree*) ;; *) whole usage ;; esac

# ── one read: the PR, its own queue entry, and the queue of its base branch ──
# shellcheck disable=SC2016  # `$owner` / `$name` / `$number` are GraphQL variables, not shell
query='query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){pullRequest(number:$number){state baseRefName headRefOid mergeQueueEntry{position} mergeQueue{entries(first:100){totalCount pageInfo{hasNextPage} nodes{position estimatedTimeToMerge pullRequest{number headRefOid}}}}}}}'
# A field that is absent or null prints `-`, so a tab never collapses; the shape check below decides whether `-` is allowed there.
rows_jq='.data.repository.pullRequest
  | if type != "object" or (has("mergeQueue") and has("mergeQueueEntry") | not) then "bad" else
      ([.state // "-", .baseRefName // "-", .headRefOid // "-",
        (if .mergeQueueEntry == null then "-" else .mergeQueueEntry.position // "bad" end),
        (if .mergeQueue == null then "no" else "yes" end), .mergeQueue.entries.totalCount // "-",
        (if .mergeQueue.entries.pageInfo.hasNextPage == false then "last" else "more" end)] | @tsv),
      (.mergeQueue.entries.nodes // [] | .[]
        | [.pullRequest.number // "-", .position // "-", .pullRequest.headRefOid // "-", .estimatedTimeToMerge // "-"] | @tsv)
    end'
rc=0; rows="$(gh api graphql -F owner='{owner}' -F name='{repo}' -F number="$PR" -f query="$query" --jq "$rows_jq" 2>/dev/null </dev/null)" || rc=$?
(( rc == 0 )) || whole gh

# ── shape check of every value, then the member list ──
state=""; seen=0; nums=(); oids=(); etas=()
while IFS=$'\t' read -r f1 f2 f3 f4 f5 f6 f7; do
  if [[ -z "$state" ]]; then
    state="$f1"; base="$f2"; head="$f3"; own="$f4"; queue="$f5"; total="$f6"; page="$f7"
    [[ "$state" =~ ^[A-Z]+$ && "$base" =~ ^[A-Za-z0-9_][A-Za-z0-9._/+#@-]*$ && "$base" != *..* ]] || whole parse
    is_oid "$head" || whole parse
    [[ "$own" == - ]] || is_num "$own" || whole parse
    [[ "$queue" == no ]] || { [[ "$queue" == yes ]] && is_num "$total"; } || whole parse
    continue
  fi
  { is_num "$f1" && is_num "$f2" && is_oid "$f3"; } || whole parse
  [[ "$f4" == - ]] || is_num "$f4" || whole parse
  seen=$((seen + 1))
  [[ "$f1" != "$PR" ]] || continue
  # Queued and no --head: only what is ahead can remove this PR.
  if [[ -z "$CAND" && "$own" != - ]] && (( 10#$f2 >= 10#$own )); then continue; fi
  nums+=("$f1"); oids+=("$f3"); etas+=("$f4")
done <<<"$rows"
[[ "$state" == OPEN ]] || whole not-open
if [[ "$queue" == yes ]]; then
  { [[ "$page" == last ]] && (( seen == 10#$total )); } || whole partial
elif [[ -z "$CAND" ]]; then
  printf 'queue-ahead: state=no-queue pr=%s listed=0 checked=0\n' "$PR"; exit 0
fi
listed=${#nums[@]}; [[ -z "$CAND" ]] || listed=$((listed + 1))
if (( listed == 0 )); then printf 'queue-ahead: state=clean pr=%s listed=0 checked=0\n' "$PR"; exit 0; fi

# ── objects ──
fetch() { git fetch -q --no-tags --no-write-fetch-head --no-recurse-submodules origin "$1" >/dev/null 2>&1 </dev/null; }
have() { git cat-file -e "$1^{commit}" 2>/dev/null; }
# The explicit destination matters: in a single-branch clone a fetch without it returns 0 and leaves an old base behind.
fetch "+refs/heads/$base:refs/remotes/origin/$base" || whole base-fetch
base_oid="$(git rev-parse --verify --quiet "refs/remotes/origin/$base^{commit}")" || whole base-fetch
have "$head" || fetch "refs/pull/$PR/head"
have "$head" || whole head
ours="$head"
if [[ -n "$CAND" ]]; then
  ours="$(git rev-parse --verify --quiet --end-of-options "$CAND^{commit}" 2>/dev/null)" || whole head
  git merge-base --is-ancestor "$head" "$ours" 2>/dev/null || whole head
fi

# ── one classify function for every member; its counters are the only inputs of the last line ──
checked=0; conflicts=0
classify() {  # classify <label> <oid> [<eta field>]: prints the member's line, if any
  local label="$1" oid="$2" eta="${3:-}" out rc=0 tree line files="" bases b
  out="$(git -c core.quotePath=true merge-tree --write-tree --name-only --no-messages "$oid" "$ours" 2>/dev/null)" || rc=$?
  tree="${out%%$'\n'*}"
  if ! is_oid "$tree" || (( rc > 1 )); then printf 'unknown %s reason=unreadable\n' "$label"; return; fi
  if (( rc == 1 )); then
    while IFS= read -r line; do
      [[ -z "$line" || "$line" == "$tree" ]] || files="${files:+$files, }$line"
    done <<<"$out"
    checked=$((checked + 1)); conflicts=$((conflicts + 1))
    printf 'conflict %s%s files=%s\n' "$label" "${eta:+ $eta}" "${files:--}"; return
  fi
  # Clean now. It stays clean after the squash only if EVERY merge base is already on the base branch.
  bases="$(git merge-base --all "$oid" "$ours" 2>/dev/null)" || bases=""
  [[ -n "$bases" ]] || { printf 'unknown %s reason=unreadable\n' "$label"; return; }
  while IFS= read -r b; do
    rc=0; git merge-base --is-ancestor "$b" "$base_oid" 2>/dev/null || rc=$?
    case "$rc" in
      0) ;;
      1) printf 'unknown %s reason=stacked\n' "$label"; return ;;
      *) printf 'unknown %s reason=unreadable\n' "$label"; return ;;
    esac
  done <<<"$bases"
  checked=$((checked + 1))
}

for i in "${!nums[@]}"; do
  n="${nums[$i]}"; oid="${oids[$i]}"; eta=unknown
  [[ "${etas[$i]}" == - ]] || eta=$(( (10#${etas[$i]} + 59) / 60 ))
  # A head that moved since the read stays missing (unreadable): the SHA from the API is compared, never whatever was fetched.
  have "$oid" || fetch "refs/pull/$n/head"
  classify "ahead=#$n" "$oid" "eta_min=$eta"
done
[[ -z "$CAND" ]] || classify "base=$base" "$base_oid"

verdict=unknown; code=2
if (( conflicts > 0 )); then verdict=conflict; code=1
elif (( checked == listed )); then verdict=clean; code=0; fi
printf 'queue-ahead: state=%s pr=%s listed=%s checked=%s\n' "$verdict" "$PR" "$listed" "$checked"
exit "$code"
