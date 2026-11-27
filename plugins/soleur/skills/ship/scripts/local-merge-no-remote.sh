#!/usr/bin/env bash
# local-merge-no-remote.sh -- how soleur:ship finishes in a repository that has NO git remote.
#
# With no remote there is no pull request, no CI and no GitHub merge, so once review has passed
# ship fast-forwards the default branch to the feature branch locally (headless), or asks first
# (interactive). Procedure: ../references/no-remote-local-merge.md. Decision record: ADR-331.
#
# Usage:
#   local-merge-no-remote.sh detect
#       Exactly one line, exit 0:
#         SHIP_REMOTE=none base=<name>        zero remotes; <name> is the local default branch
#         SHIP_REMOTE=none base=unresolved    zero remotes; the default branch is undecidable
#         SHIP_REMOTE=present                 at least one remote: ship keeps its normal path
#   local-merge-no-remote.sh merge (--headless | --answer yes|no)
#       Exactly one line:
#         LOCAL-MERGE: merged <feature> into <default> (<old7>..<new7>, fast-forward). Undo: ... Cleanup when done: ...
#         LOCAL-MERGE: already merged - <default> already contains <feature>.
#         LOCAL-MERGE: declined - <feature> left unmerged; <default> unchanged at <sha7>. To merge later: ...
#         LOCAL-MERGE: not merged - <reason>. Next: <one action>
#   Not a repository, git failed, or wrong arguments: one `local-merge-no-remote: <reason>` line.
#
# Exit codes: 0 merged / already merged / declined / detect; 2 usage or git error; 3 refused (both
# branches unchanged); 4 refused because the default branch moved since the feature branched (the
# one refusal the agent repairs itself: sync, re-test, run merge again).
#
# The script never commits, never contacts a remote and never pushes. It moves the default branch at
# exactly one of two sites, chosen by layout (ADR-099), and only as a fast-forward:
#   * checked out in a working tree -> `git -C <that tree> merge --ff-only --no-autostash`
#     (autostash would re-apply the user's local changes and could leave conflict markers);
#   * checked out nowhere (bare root, or the main checkout parked on another branch) ->
#     `git fetch . refs/heads/<feature>:refs/heads/<default>`: git itself refuses a non-fast-forward
#     and refuses a branch checked out, being rebased or being bisected in any worktree. That refusal
#     is proven by fixtures on git 2.47, so this path refuses on an older git (MIN_FETCH_GIT).
#
# Review evidence -- the only pre-merge gate in this mode, since there is no CI -- is ship Phase 1.5
# Signal 2, spelled exactly as .claude/hooks/pre-merge-rebase.sh spells it (the suite pins the
# parity): a `Reviewed-By-Soleur:` trailer, or a subject matching REVIEW_SUBJECT_RE, on
# refs/heads/<default>..HEAD. It is a boolean that a review ran (ADR-127), not a binding to the tree.

set -euo pipefail
export LC_ALL=C

readonly REVIEW_SUBJECT_RE='^(refactor: add code review findings|review(\([^)]*\))?: )'
readonly MIN_FETCH_GIT_MAJOR=2
readonly MIN_FETCH_GIT_MINOR=47
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
readonly SELF

# --- output (stdout: operator-protection signals go to stdout, constitution) ---
usage_error() { printf 'local-merge-no-remote: %s\n' "$1"; exit 2; }
refuse() { printf 'LOCAL-MERGE: not merged - %s. Next: %s\n' "$1" "$2"; exit "${3:-3}"; }

# --- repository state ---
# remote_list -> prints the configured remote names (empty for none); rc 2 when git cannot list them.
remote_list() {
  local out
  out="$(git remote 2>/dev/null)" || return 2
  printf '%s' "$out"
}

branch_exists() { git show-ref --verify --quiet "refs/heads/$1"; }

# resolve_base -> sets BASE (0) or BASE_ERR (1 undecidable, 2 git error). No stdout side channel.
BASE=""
BASE_ERR=""
resolve_base() {
  local common bare head init has_main=0 has_master=0
  BASE=""
  BASE_ERR=""
  common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || {
    BASE_ERR="git could not locate the repository directory"
    return 2
  }
  # core.bare read from the shared config FILE (ADR-173): --is-bare-repository is false inside a
  # worktree of a bare repository. Only a bare root's HEAD names the default branch; a non-bare
  # main checkout's HEAD is whatever branch it has open, possibly the feature branch itself.
  bare="$(git config --file "$common/config" --get core.bare 2>/dev/null || true)"
  if [[ "$bare" == true ]]; then
    head="$(git --git-dir="$common" symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
    if [[ -n "$head" ]] && branch_exists "$head"; then
      BASE="$head"
      return 0
    fi
  fi
  if branch_exists main; then has_main=1; fi
  if branch_exists master; then has_master=1; fi
  init="$(git config --get init.defaultBranch 2>/dev/null || true)"
  if [[ $has_main -eq 1 && $has_master -eq 1 ]]; then
    if [[ "$init" == main || "$init" == master ]]; then
      BASE="$init"
      return 0
    fi
    BASE_ERR="both main and master exist, so the default branch is ambiguous"
    return 1
  fi
  if [[ $has_main -eq 1 ]]; then BASE=main; return 0; fi
  if [[ $has_master -eq 1 ]]; then BASE=master; return 0; fi
  if [[ -n "$init" ]] && branch_exists "$init"; then
    BASE="$init"
    return 0
  fi
  BASE_ERR="no default branch was found (no main or master branch)"
  return 1
}

# review_evidence <old> <new> -> 0 found, 1 none, 2 git error
review_evidence() {
  local range="$1..$2" trailers subjects line
  trailers="$(git log --format='%(trailers:key=Reviewed-By-Soleur,valueonly)' "$range" 2>/dev/null)" || return 2
  if [[ "$trailers" =~ [^[:space:]] ]]; then return 0; fi
  subjects="$(git log --format=%s "$range" 2>/dev/null)" || return 2
  while IFS= read -r line; do
    if [[ "$line" =~ $REVIEW_SUBJECT_RE ]]; then return 0; fi
  done <<<"$subjects"
  return 1
}

# op_in_progress <gitdir> -> prints the operation in progress there; rc 1 when none
op_in_progress() {
  local gd="$1"
  if [[ -e "$gd/MERGE_HEAD" ]]; then printf 'merge'; return 0; fi
  if [[ -e "$gd/CHERRY_PICK_HEAD" ]]; then printf 'cherry-pick'; return 0; fi
  if [[ -e "$gd/REVERT_HEAD" ]]; then printf 'revert'; return 0; fi
  if [[ -d "$gd/sequencer" ]]; then printf 'cherry-pick or revert sequence'; return 0; fi
  if [[ -d "$gd/rebase-merge" || -d "$gd/rebase-apply" ]]; then printf 'rebase'; return 0; fi
  if [[ -e "$gd/BISECT_LOG" ]]; then printf 'bisect'; return 0; fi
  return 1
}

# checkout_of <branch> -> sets CHECKOUT to the working tree holding refs/heads/<branch> ("" when
# none); rc 2 when the worktree list cannot be read. NUL framing (`--porcelain -z`, git 2.36) is
# load-bearing: without it git prints a path raw, and a worktree path holding a newline followed by
# `branch refs/heads/<default>` forges a checkout, so the fast-forward would run in whatever
# repository that path names (reproduced at review; scripts/lib/incidents-roots.sh documents the
# same forgery). The loop reads the whole stream, never returning early, so git is not SIGPIPEd.
CHECKOUT=""
checkout_of() {
  local want="refs/heads/$1" field path="" seen=0
  CHECKOUT=""
  git worktree list --porcelain -z >/dev/null 2>&1 || return 2
  while IFS= read -r -d '' field; do
    case "$field" in
      "worktree "*) path="${field#worktree }"; seen=1 ;;
      "branch "*) if [[ -z "$CHECKOUT" && "${field#branch }" == "$want" ]]; then CHECKOUT="$path"; fi ;;
    esac
  done < <(git worktree list --porcelain -z 2>/dev/null)
  if [[ $seen -eq 0 ]]; then CHECKOUT=""; return 2; fi
  return 0
}

git_at_least_min() {
  local v major minor
  v="$(git version 2>/dev/null)" || return 1
  [[ "$v" =~ ([0-9]+)\.([0-9]+) ]] || return 1
  major="${BASH_REMATCH[1]}"
  minor="${BASH_REMATCH[2]}"
  ((major > MIN_FETCH_GIT_MAJOR || (major == MIN_FETCH_GIT_MAJOR && minor >= MIN_FETCH_GIT_MINOR)))
}

# --- subcommands ---
cmd_detect() {
  [[ $# -eq 0 ]] || usage_error "detect takes no arguments"
  git rev-parse --git-dir >/dev/null 2>&1 || usage_error "not inside a git repository"
  local remotes rc=0
  remotes="$(remote_list)" || usage_error "git could not list this repository's remotes"
  if [[ -n "$remotes" ]]; then
    printf 'SHIP_REMOTE=present\n'
    return 0
  fi
  resolve_base || rc=$?
  case "$rc" in
    0) printf 'SHIP_REMOTE=none base=%s\n' "$BASE" ;;
    1) printf 'SHIP_REMOTE=none base=unresolved\n' ;;
    *) usage_error "$BASE_ERR" ;;
  esac
}

cmd_merge() {
  local mode=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --headless)
        [[ -z "$mode" ]] || usage_error "pass either --headless or --answer, once"
        mode=yes
        shift
        ;;
      --answer)
        [[ -z "$mode" ]] || usage_error "pass either --headless or --answer, once"
        [[ $# -ge 2 ]] || usage_error "--answer needs yes or no"
        case "$2" in yes | no) mode="$2" ;; *) usage_error "--answer must be yes or no" ;; esac
        shift 2
        ;;
      *) usage_error "unknown option for merge: $1" ;;
    esac
  done
  [[ -n "$mode" ]] || usage_error "merge needs --headless or --answer yes|no"
  git rev-parse --git-dir >/dev/null 2>&1 || usage_error "not inside a git repository"

  local remotes feature old new rc=0 status common own_gd op top
  remotes="$(remote_list)" || usage_error "git could not list this repository's remotes"
  [[ -z "$remotes" ]] || refuse "this repository has a git remote, so ship uses its pull-request path" \
    "let ship continue on its normal path"
  feature="$(git symbolic-ref --quiet --short HEAD 2>/dev/null)" || refuse "this worktree is not on a branch" \
    "check out the feature branch, then run merge again"
  resolve_base || rc=$?
  case "$rc" in
    0) ;;
    1) refuse "$BASE_ERR" "git config init.defaultBranch <name>, then run ship again" ;;
    *) usage_error "$BASE_ERR" ;;
  esac
  [[ "$feature" != "$BASE" ]] || refuse "the current branch $feature is the default branch" \
    "run ship from the feature branch's worktree"
  old="$(git rev-parse --verify --quiet "refs/heads/$BASE^{commit}" 2>/dev/null)" || usage_error "git could not read $BASE"
  new="$(git rev-parse --verify --quiet "HEAD^{commit}" 2>/dev/null)" || usage_error "git could not read the current commit"

  if [[ "$mode" == no ]]; then
    printf 'LOCAL-MERGE: declined - %s left unmerged; %s unchanged at %s. To merge later: bash %s merge --answer yes (from this worktree)\n' \
      "$feature" "$BASE" "${old:0:7}" "$SELF"
    exit 0
  fi

  # Already contained (also a branch with no commits of its own): nothing is left unshipped.
  rc=0
  git merge-base --is-ancestor "$new" "$old" 2>/dev/null || rc=$?
  case "$rc" in
    0)
      printf 'LOCAL-MERGE: already merged - %s already contains %s.\n' "$BASE" "$feature"
      exit 0
      ;;
    1) ;;
    *) usage_error "git could not compare $feature with $BASE" ;;
  esac

  status="$(git status --porcelain --untracked-files=no 2>/dev/null)" || usage_error "git could not read this worktree's status"
  [[ -z "$status" ]] || refuse "this worktree has uncommitted changes that would be left behind" \
    "commit them, then run merge again"
  own_gd="$(git rev-parse --absolute-git-dir 2>/dev/null)" || usage_error "git could not locate this worktree's directory"
  if op="$(op_in_progress "$own_gd")"; then
    refuse "this worktree has a $op in progress" "finish or abort it, then run merge again"
  fi

  rc=0
  git merge-base --is-ancestor "$old" "$new" 2>/dev/null || rc=$?
  case "$rc" in
    0) ;;
    1) refuse "$BASE has moved since $feature branched" \
      "in this worktree run git merge --no-edit refs/heads/$BASE, re-run the tests, then run merge again" 4 ;;
    *) usage_error "git could not compare $BASE with $feature" ;;
  esac

  rc=0
  review_evidence "$old" "$new" || rc=$?
  case "$rc" in
    0) ;;
    1) refuse "no review evidence on $feature (no Reviewed-By-Soleur trailer and no review commit)" \
      "run review on this branch, then run merge again" ;;
    *) usage_error "git could not read the history of $feature" ;;
  esac

  local co_gd out undo
  checkout_of "$BASE" || usage_error "git could not list this repository's worktrees"
  if [[ -n "$CHECKOUT" ]]; then
    [[ -d "$CHECKOUT" ]] || refuse "$BASE is registered as checked out at $CHECKOUT, which no longer exists" \
      "git worktree prune, then run merge again"
    co_gd="$(git -C "$CHECKOUT" rev-parse --absolute-git-dir 2>/dev/null)" || usage_error "git could not read the worktree at $CHECKOUT"
    if op="$(op_in_progress "$co_gd")"; then
      refuse "the worktree at $CHECKOUT (on $BASE) has a $op in progress" "finish or abort it there, then run merge again"
    fi
    # Inherited git-location variables would aim `git -C` at the wrong repository.
    if ! out="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE \
      git -C "$CHECKOUT" merge --ff-only --no-autostash --quiet "$new" 2>&1)"; then
      refuse "git refused to fast-forward $BASE in $CHECKOUT (${out%%$'\n'*})" \
        "commit, move or discard the local changes in $CHECKOUT, then run merge again"
    fi
    undo="git -C $CHECKOUT reset --keep $old"
  else
    git_at_least_min || refuse "this git is older than $MIN_FETCH_GIT_MAJOR.$MIN_FETCH_GIT_MINOR, the oldest version whose checked-out-branch refusal is proven here" \
      "upgrade git, or check out $BASE in a worktree, then run merge again"
    rc=0
    out="$(git fetch --quiet . "refs/heads/$feature:refs/heads/$BASE" 2>&1)" || rc=$?
    case "$rc" in
      0) ;;
      1) refuse "$BASE moved while merging; nothing changed" "run merge again" ;;
      *) refuse "git refused to fast-forward $BASE (${out%%$'\n'*})" \
        "finish or abort whatever holds $BASE in another worktree, then run merge again" ;;
    esac
    undo="git update-ref refs/heads/$BASE $old $new"
  fi

  [[ "$(git rev-parse --verify --quiet "refs/heads/$BASE" 2>/dev/null || true)" == "$new" ]] ||
    usage_error "after the write, $BASE does not point at $feature; check it with git log $BASE"
  top="$(git rev-parse --show-toplevel 2>/dev/null || printf '<this worktree>')"
  printf 'LOCAL-MERGE: merged %s into %s (%s..%s, fast-forward). Undo: %s. Cleanup when done: git worktree remove %s and git branch -d %s (from outside this worktree).\n' \
    "$feature" "$BASE" "${old:0:7}" "${new:0:7}" "$undo" "$top" "$feature"
}

main() {
  local sub="${1:-}"
  if [[ $# -gt 0 ]]; then shift; fi
  case "$sub" in
    detect) cmd_detect "$@" ;;
    merge) cmd_merge "$@" ;;
    *) usage_error "usage: local-merge-no-remote.sh detect | merge (--headless | --answer yes|no)" ;;
  esac
}

main "$@"
