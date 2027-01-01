#!/usr/bin/env bash
# queue-ahead-conflicts.sh <pr-number> [--head <sha>] — which merge-queue entries conflict with this PR, and in which files?
#
# An entry AHEAD that changes the same lines removes this PR from the queue once it merges (reason merge_conflict), often hours later.
# ship and merge-pr run this directly before arming, and their poll runs it once at its first queued reading; what to do with the answer is in
# skills/ship/references/merge-queue-dequeue.md, "Conflict with an entry ahead". Run it inside a checkout whose `origin` is the PR's repo.
# The output contract is the --help text below.
#
#   without --head   the PR's pushed head against the entries ahead: every entry when the PR is not queued, lower positions when it is.
#   with --head      a local, unpushed fix against EVERY other entry and the freshly fetched base branch, because a PR that leaves the
#                    queue goes behind all of them.
#
# A merge-tree rc of 1 is a conflict ONLY with a tree OID on the first line: a missing object is rc 1 with empty output. A clean pair whose
# merge bases are not all on the base branch (a stacked PR) can still conflict after the squash, so it is `stacked`, not clean.
#
# The trial merges run in a throwaway bare repository that borrows this clone's objects, with an empty environment. GitHub reads none of the
# caller's merge drivers, attributes, rename settings, replace refs or grafts, and each of them could turn a conflict into `clean`. The base
# branch's root .gitattributes does count, with every merge driver taken out: a file it marks `-merge`, `binary` or `merge=binary` conflicts
# whenever both sides change it. Not seen: the same lines in a nested .gitattributes, a conflict
# that needs several entries together, and one that appears only after the squash because the base branch changed a line and changed it back.
# Also not seen: an entry printed as `blocked` can still merge and remove this PR, if another entry ahead of it first removes its conflict with
# the base branch. That needs an entry enqueued later that stands ahead of the blocked one, for example after a queue jump.
#
# READ-ONLY for the caller: it writes fetched objects and the remote-tracking ref of the base branch, and no other ref, no FETCH_HEAD, no
# working tree, no index. File names are untrusted PR data: git escapes control characters in them, and they are printed, never executed.
set -uo pipefail
export LC_ALL=C GIT_TERMINAL_PROMPT=0 GIT_NO_LAZY_FETCH=1
# An inherited git-location variable (a hook's GIT_DIR) or GH_REPO would redirect the git reads below or gh's {owner}/{repo}.
unset GH_REPO GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE

if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
  cat <<'EOF'
usage: queue-ahead-conflicts.sh <pr-number> [--head <sha>]   (read-only)
One line per member, nothing for a clean pair:
  conflict ahead=#<n> eta_min=<minutes|unknown> files=<a, b|->   conflict base=<branch> files=<a, b|->   (base: with --head, or after a hit)
  unknown ahead=#<n> reason=<stacked|unreadable>                 unknown base=<branch> reason=unreadable
  blocked ahead=#<n>
stacked: the two share a commit that is not on the base branch, or a shallow clone cannot show that it is.
unreadable: an object or merge base could not be read, or a shallow clone cuts the history between the two (git fetch --no-tags --unshallow origin).
blocked: the entry conflicts with the base branch itself, so while that conflict stands it cannot merge and cannot remove this PR; it counts as checked.
Last line, always exactly one, and the only authority (a run without it is unknown, whatever its exit code):
  queue-ahead: state=<clean|conflict|unknown|no-queue> pr=<n> listed=<members to compare> checked=<members with a verdict>
A run that could compare nothing says, before listed=0 checked=0, reason=
  usage, gh (failed read), parse, partial (not the whole queue), not-open, origin (failed read), base-fetch, temp, unreadable,
  head (origin does not hold the head the API named: just pushed, or another repository; or --head is not on top of it)
exit: 0 clean or no-queue, 1 at least one conflict (it wins over an unknown; checked < listed still shows the gap), 2 unknown
EOF
  exit 0
fi

PR=-
whole() { printf 'queue-ahead: state=unknown pr=%s reason=%s listed=0 checked=0\n' "$PR" "$1"; exit 2; }
is_num() { [[ "$1" =~ ^[0-9]{1,15}$ ]]; }
is_oid() { [[ "$1" =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]]; }

[[ "${1:-}" =~ ^[1-9][0-9]{0,14}$ ]] || whole usage
PR="$1"; CAND=""
case "$#" in
  1) ;;
  3) [[ "$2" == --head && -n "$3" ]] || whole usage; CAND="$3" ;;
  *) whole usage ;;
esac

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
# One stalled connection must not hang the run: every network call gets a wall-clock limit when timeout(1) exists.
limit=()
if command -v timeout >/dev/null 2>&1; then limit=(timeout -k 2 60)
elif command -v gtimeout >/dev/null 2>&1; then limit=(gtimeout -k 2 60); fi
rc=0; rows="$(${limit[@]+"${limit[@]}"} gh api graphql -F owner='{owner}' -F name='{repo}' -F number="$PR" -f query="$query" --jq "$rows_jq" 2>/dev/null </dev/null)" || rc=$?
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
  if [[ -z "$CAND" && "$own" != - ]] && (( 10#$f2 > 10#$own )); then continue; fi
  nums+=("$f1"); oids+=("$f3"); etas+=("$f4")
done <<<"$rows"
[[ -n "$state" ]] || whole parse   # a here-string that cannot be created skips the loop; an empty answer is one empty row, refused inside it
[[ "$state" == OPEN ]] || whole not-open
[[ "$own" == - || "$queue" == yes ]] || whole parse
# No network call to origin starts after 55 s, so that the last line is printed within a caller's usual two minutes.
remote() { (( SECONDS < 55 )) || return 1; ${limit[@]+"${limit[@]}"} git "$@" 2>/dev/null </dev/null; }
# gh and git must mean the same repository: the origin that is fetched from has to hold exactly the head the API named.
pulled="$(remote ls-remote origin "refs/pull/$PR/head")" || whole origin
[[ "$pulled" == "$head"$'\t'* ]] || whole head
if [[ "$queue" == yes ]]; then
  { [[ "$page" == last ]] && (( seen == 10#$total )); } || whole partial
elif [[ -z "$CAND" ]]; then
  printf 'queue-ahead: state=no-queue pr=%s listed=0 checked=0\n' "$PR"; exit 0
fi
listed=${#nums[@]}
if [[ -z "$CAND" ]] && (( listed == 0 )); then printf 'queue-ahead: state=clean pr=%s listed=0 checked=0\n' "$PR"; exit 0; fi

# ── objects ──
fetch() { remote fetch -q --refmap= --no-tags --no-write-fetch-head --no-recurse-submodules origin "$1" >/dev/null; }
# A partial clone loads a missing object from origin on demand; the isolated repository cannot, so load what a merge needs beforehand.
partial="$(git config --type=bool remote.origin.promisor)"
load() { if [[ "$partial" == true ]]; then GIT_NO_LAZY_FETCH=0 remote "$@" >/dev/null; fi; }
have() { git cat-file -e "$1^{commit}" 2>/dev/null; }
# The explicit destination matters: in a single-branch clone a fetch without it returns 0 and leaves an old base behind.
fetch "+refs/heads/$base:refs/remotes/origin/$base" || whole base-fetch
base_oid="$(git rev-parse --verify --quiet "refs/remotes/origin/$base^{commit}")" || whole base-fetch
have "$head" || fetch "refs/pull/$PR/head"
have "$head" || whole head
# A head that moved since the read stays missing (unreadable): the SHA from the API is compared, never whatever was fetched.
for i in "${!nums[@]}"; do have "${oids[$i]}" || fetch "refs/pull/${nums[$i]}/head"; done

# ── the isolated repository: every merge and ancestry question is asked in here, never in the caller's clone ──
ISO="$(mktemp -d 2>/dev/null)" || whole temp
trap 'rm -rf "$ISO"' EXIT
iso() { env -i PATH="$PATH" LC_ALL=C GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ATTR_NOSYSTEM=1 git --git-dir="$ISO" "$@" 2>/dev/null; }
{ iso init -q --bare --template= --object-format="$(git rev-parse --show-object-format)" && mkdir -p "$ISO/info" "$ISO/objects/info" \
  && git rev-parse --path-format=absolute --git-path objects > "$ISO/objects/info/alternates"; } || whole temp
load cat-file -e "$base_oid:.gitattributes"
listing="$(iso ls-tree "$base_oid" -- .gitattributes)" || whole unreadable
if [[ -n "$listing" ]]; then
  attrs="$(iso show "$base_oid:.gitattributes")" || whole unreadable
  sed -E 's/([[:space:]])merge=binary([[:space:]]|$)/\1-merge\2/g; s/([[:space:]])merge=binary([[:space:]]|$)/\1-merge\2/g; s/([[:space:]])merge=[^[:space:]]*/\1merge/g' <<<"$attrs" > "$ISO/info/attributes" || whole temp
fi
# A shallow clone: cut the history only where a parent really is missing, because a head fetched above can have brought it in.
shallow="$(git rev-parse --path-format=absolute --git-path shallow)"
if [[ -s "$shallow" ]]; then
  bad=0
  while IFS= read -r c; do
    iso rev-list --quiet --no-walk "$c^@" || printf '%s\n' "$c" || bad=1
  done < "$shallow" > "$ISO/cut" || bad=1
  { (( bad == 0 )) && mv "$ISO/cut" "$ISO/shallow"; } || whole temp
fi

ours="$head"
if [[ -n "$CAND" ]]; then
  ours="$(git rev-parse --verify --quiet --end-of-options "$CAND^{commit}" 2>/dev/null)" || whole head
  rc=0; iso merge-base --is-ancestor "$head" "$ours" || rc=$?
  (( rc <= 1 )) || whole unreadable
  (( rc == 0 )) || whole head
fi

# ── one classify function for every member; its counters are the only inputs of the last line ──
checked=0; conflicts=0; blocked=0
trial() {  # trial <oid> <oid>: sets `tree`, `out` and `bases`; 0 merges clean, 1 conflicts, 2 cannot be read
  local rc=0 cut=0
  load diff --no-ext-diff --no-textconv --numstat "$1...$2"; load diff --no-ext-diff --no-textconv --numstat "$2...$1"
  out="$(iso merge-tree --write-tree --name-only --no-messages "$1" "$2")" || rc=$?
  tree="${out%%$'\n'*}"
  if ! is_oid "$tree" || (( rc > 1 )); then return 2; fi
  bases="$(iso merge-base --all "$1" "$2")" || bases=""
  # In a cut history the merge base that git sees can be the wrong one, and then neither answer above counts. It is the right one if no
  # commit between the heads and it is cut: every other common ancestor is then below it. With several bases, one can be below another
  # through a cut, so there the whole history has to be complete.
  if [[ -s "$ISO/shallow" ]]; then
    if { printf '%s\n' "$1" "$2"; [[ "$bases" == *$'\n'* ]] || sed 's/^/^/' <<<"$bases"; } | iso rev-list --stdin > "$ISO/span"; then
      grep -qxFf "$ISO/shallow" "$ISO/span" || cut=$?
    fi
    # Only 1 says that grep read both files and found no cut.
    (( cut == 1 )) || return 2
  fi
  return "$rc"
}
classify() {  # classify <label> <oid> [<eta field>]: prints the member's line, if any
  local label="$1" oid="$2" eta="${3:-}" out tree bases rc=0 line files="" b
  trial "$oid" "$ours" || rc=$?
  if (( rc == 1 )); then
    while IFS= read -r line; do
      [[ -z "$line" || "$line" == "$tree" ]] || files="${files:+$files, }$line"
    done <<<"$out"
    checked=$((checked + 1))
    # An entry that conflicts with the base branch itself cannot merge, so it cannot remove this PR. Not known: it stays a conflict.
    if [[ "$oid" != "$base_oid" ]]; then
      rc=0; trial "$oid" "$base_oid" || rc=$?
      if (( rc == 1 )); then blocked=$((blocked + 1)); printf 'blocked %s\n' "$label"; return; fi
    fi
    conflicts=$((conflicts + 1))
    printf 'conflict %s%s files=%s\n' "$label" "${eta:+ $eta}" "${files:--}"; return
  fi
  if (( rc != 0 )); then printf 'unknown %s reason=unreadable\n' "$label"; return; fi
  # Clean now. It stays clean after the squash only if EVERY merge base is already on the base branch.
  while IFS= read -r b; do
    rc=0; iso merge-base --is-ancestor "$b" "$base_oid" || rc=$?
    case "$rc" in
      0) ;;
      1) printf 'unknown %s reason=stacked\n' "$label"; return ;;
      *) printf 'unknown %s reason=unreadable\n' "$label"; return ;;
    esac
  done <<<"$bases" || { printf 'unknown %s reason=unreadable\n' "$label"; return; }
  checked=$((checked + 1))
}

for i in "${!nums[@]}"; do
  n="${nums[$i]}"; oid="${oids[$i]}"; eta=unknown
  [[ "${etas[$i]}" == - ]] || eta=$(( (10#${etas[$i]} + 59) / 60 ))
  classify "ahead=#$n" "$oid" "eta_min=$eta"
done
# With --head, and after any hit, the base is compared as well: a PR that conflicts with the base conflicts with every entry that already contains that change,
# and the entry must not be blamed for it.
if [[ -n "$CAND" ]] || (( conflicts + blocked > 0 )); then listed=$((listed + 1)); classify "base=$base" "$base_oid"; fi

verdict=unknown; code=2
if (( conflicts > 0 )); then verdict=conflict; code=1
elif (( checked == listed )); then verdict=clean; code=0; fi
printf 'queue-ahead: state=%s pr=%s listed=%s checked=%s\n' "$verdict" "$PR" "$listed" "$checked"
exit "$code"
