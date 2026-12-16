#!/usr/bin/env bash
# local-merge-no-remote.sh -- how soleur:ship finishes in a repository that has NO git remote.
#
# With no remote there is no pull request, no CI and no GitHub merge, so once review has passed
# ship fast-forwards the default branch to the feature branch locally (headless), or asks first
# (interactive). Procedure: ../references/no-remote-local-merge.md. Decision record: ADR-335.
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
#   Every path and name inside a printed command is shell-quoted (printf %q), so each line stays one
#   line and each command can be pasted as printed.
#
# Exit codes: 0 merged / already merged / declined / detect; 2 usage or git error; 3 refused (both
# branches unchanged); 4 refused because the default branch moved since the feature branched (the
# one refusal the agent repairs itself: sync, re-test, run merge again).
#
# The script never commits, never contacts a remote and never pushes. It writes exactly the commit
# it checked (a SHA, never a branch name read again later) at one of two sites, chosen by layout
# (ADR-099), and only as a fast-forward:
#   * checked out in a working tree -> `git -C <that tree> merge --ff-only --no-autostash <sha>`,
#     after proving that tree IS the default branch's checkout in this repository (its common dir,
#     toplevel and HEAD), so a stale, re-created or foreign directory at the registered path is
#     refused rather than merged into; autostash is off because it could leave conflict markers;
#   * checked out nowhere (bare root, or the main checkout parked on another branch) ->
#     `git fetch . <sha>:refs/heads/<default>`: git itself refuses a non-fast-forward and refuses a
#     branch checked out, being rebased or being bisected in any worktree. That refusal is proven by
#     fixtures on git 2.47, so this path refuses on an older git.
#
# Review evidence -- the only pre-merge gate in this mode, since there is no CI -- is ship Phase 1.5
# Signal 2, spelled exactly as .claude/hooks/pre-merge-rebase.sh spells it (the suite pins the
# parity): a `Reviewed-By-Soleur:` trailer, or a subject matching REVIEW_SUBJECT_RE, on
# refs/heads/<default>..HEAD. It is a boolean that a review ran (ADR-127), not a binding to the tree.

set -euo pipefail
export LC_ALL=C

# Inherited repository-location variables (a hook's GIT_DIR or GIT_INDEX_FILE, GIT_NAMESPACE, ...)
# would aim the reads and writes below at another repository or ref namespace. Drop them once, for
# every git call; `--local-env-vars` is git's own list of them.
while IFS= read -r _var; do
  if [[ -n "$_var" ]]; then unset "$_var"; fi
done < <(git rev-parse --local-env-vars 2>/dev/null || true)
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_NAMESPACE _var

readonly REVIEW_SUBJECT_RE='^(refactor: add code review findings|review(\([^)]*\))?: )'
SELF="$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/$(basename -- "${BASH_SOURCE[0]}")"
readonly SELF

# --- output (stdout: operator-protection signals go to stdout, constitution) ---
usage_error() { printf 'local-merge-no-remote: %s\n' "$1"; exit 2; }
refuse() { printf 'LOCAL-MERGE: not merged - %s. Next: %s\n' "$1" "$2"; exit "${3:-3}"; }
q() { printf '%q' "$1"; }
# first_line <text> -> its first line with control characters replaced, for a reason quoted from git
first_line() { local s="${1%%$'\n'*}"; printf '%s' "${s//[[:cntrl:]]/?}"; }

# --- repository state ---
COMMON=""
# has_remote -> 0 a remote is configured, 1 none, 2 git cannot tell. A legacy remote file
# (.git/remotes/<name>, .git/branches/<name>) counts: git still resolves it, so ship keeps its path.
has_remote() {
  local out
  out="$(git remote 2>/dev/null)" || return 2
  if [[ -n "$out" ]]; then return 0; fi
  COMMON="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 2
  if [[ -n "$(ls -A -- "$COMMON/remotes" 2>/dev/null)" || -n "$(ls -A -- "$COMMON/branches" 2>/dev/null)" ]]; then
    return 0
  fi
  return 1
}

branch_exists() { git show-ref --verify --quiet "refs/heads/$1"; }

# resolve_base -> sets BASE (0) or BASE_ERR (1 undecidable, 2 git error). No stdout side channel.
# Order: a bare root's HEAD; else exactly one of main/master; both -> init.defaultBranch if it names
# one of them; neither -> init.defaultBranch if that branch exists (what the refusal tells the user to
# set); else undecidable. Full ref names throughout: `--short` turns refs/heads/x into heads/x when a
# tag x exists.
BASE=""
BASE_ERR=""
resolve_base() {
  local bare head init has_main=0 has_master=0
  BASE=""
  BASE_ERR=""
  COMMON="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || {
    BASE_ERR="git could not locate the repository directory"
    return 2
  }
  # core.bare read from the shared config FILE (ADR-173): --is-bare-repository is false inside a
  # worktree of a bare repository. Only a bare root's HEAD names the default branch; a non-bare
  # main checkout's HEAD is whatever branch it has open, possibly the feature branch itself.
  bare="$(git config --file "$COMMON/config" --get core.bare 2>/dev/null || true)"
  if [[ "$bare" == true ]]; then
    head="$(git --git-dir="$COMMON" symbolic-ref --quiet HEAD 2>/dev/null || true)"
    if [[ "$head" == refs/heads/?* ]] && branch_exists "${head#refs/heads/}"; then
      BASE="${head#refs/heads/}"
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
  BASE_ERR="no default branch was found (no main or master branch, and init.defaultBranch names none)"
  return 1
}

# resolve_base_checked -> resolve_base, refusing a default literally named "unresolved": detect's
# `base=unresolved` sentinel would otherwise name a real branch and every consumer would disagree.
resolve_base_checked() {
  local rc=0
  resolve_base || rc=$?
  if [[ $rc -eq 0 && "$BASE" == unresolved ]]; then
    BASE=""
    BASE_ERR="the default branch is named unresolved, which collides with detect's own sentinel"
    return 1
  fi
  return $rc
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

# checkout_of <branch> -> CHECKOUT (the first working tree holding refs/heads/<branch>, "" when
# none), CHECKOUT_COUNT (how many hold it), CHECKOUT_STALE (1 when git marks that entry prunable);
# rc 2 when the worktree list cannot be read. NUL framing (`--porcelain -z`, git 2.36) is
# load-bearing: without it git prints a path raw, and a worktree path holding a newline followed by
# `branch refs/heads/<default>` forges a checkout (scripts/lib/incidents-roots.sh documents the same
# forgery). Records end with an empty field. The loop reads the whole stream, so git is not SIGPIPEd.
CHECKOUT=""
CHECKOUT_COUNT=0
CHECKOUT_STALE=0
checkout_of() {
  local want="refs/heads/$1" field path="" branch="" stale=0 seen=0
  CHECKOUT=""
  CHECKOUT_COUNT=0
  CHECKOUT_STALE=0
  while true; do
    field=""
    IFS= read -r -d '' field || [[ -n "$field" ]] || field=$'\x01end'
    case "$field" in
      "worktree "*) path="${field#worktree }"; seen=1 ;;
      "branch "*) branch="${field#branch }" ;;
      prunable | "prunable "*) stale=1 ;;
      "" | $'\x01end')
        if [[ -n "$path" && "$branch" == "$want" ]]; then
          CHECKOUT_COUNT=$((CHECKOUT_COUNT + 1))
          if [[ $CHECKOUT_COUNT -eq 1 ]]; then CHECKOUT="$path"; CHECKOUT_STALE=$stale; fi
        fi
        path=""
        branch=""
        stale=0
        if [[ "$field" == $'\x01end' ]]; then break; fi
        ;;
    esac
  done < <(git worktree list --porcelain -z 2>/dev/null)
  if [[ $seen -eq 0 ]]; then return 2; fi
  return 0
}

realdir() { (CDPATH='' cd -P -- "$1" 2>/dev/null && pwd -P); }

git_at_least() { # git_at_least <major> <minor>
  local v major minor
  v="$(git version 2>/dev/null)" || return 1
  [[ "$v" =~ ([0-9]+)\.([0-9]+) ]] || return 1
  major="${BASH_REMATCH[1]}"
  minor="${BASH_REMATCH[2]}"
  ((major > $1 || (major == $1 && minor >= $2)))
}

# --- subcommands ---
cmd_detect() {
  [[ $# -eq 0 ]] || usage_error "detect takes no arguments"
  git rev-parse --git-dir >/dev/null 2>&1 || usage_error "not inside a git repository"
  local rc=0
  has_remote || rc=$?
  case "$rc" in
    0) printf 'SHIP_REMOTE=present\n'; return 0 ;;
    1) ;;
    *) usage_error "git could not list this repository's remotes" ;;
  esac
  rc=0
  resolve_base_checked || rc=$?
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

  local feature_ref feature old new rc=0 status own_gd op top
  has_remote || rc=$?
  case "$rc" in
    0) refuse "this repository has a git remote, so ship uses its pull-request path" "let ship continue on its normal path" ;;
    1) ;;
    *) usage_error "git could not list this repository's remotes" ;;
  esac
  feature_ref="$(git symbolic-ref --quiet HEAD 2>/dev/null || true)"
  [[ "$feature_ref" == refs/heads/?* ]] || refuse "this worktree is not on a branch" \
    "check out the feature branch, then run merge again"
  feature="${feature_ref#refs/heads/}"
  rc=0
  resolve_base_checked || rc=$?
  case "$rc" in
    0) ;;
    1) refuse "$BASE_ERR" "git config init.defaultBranch <name>, then run ship again" ;;
    *) usage_error "$BASE_ERR" ;;
  esac
  [[ "$feature" != "$BASE" ]] || refuse "the current branch $(q "$feature") is the default branch" \
    "run ship from the feature branch's worktree"
  old="$(git rev-parse --verify --quiet "refs/heads/$BASE^{commit}" 2>/dev/null)" || usage_error "git could not read $(q "$BASE")"
  new="$(git rev-parse --verify --quiet "HEAD^{commit}" 2>/dev/null)" || usage_error "git could not read the current commit"

  # Already contained (also a branch with no commits of its own): nothing is left unshipped, whatever
  # the answer, so this comes before the decline.
  rc=0
  git merge-base --is-ancestor "$new" "$old" 2>/dev/null || rc=$?
  case "$rc" in
    0)
      printf 'LOCAL-MERGE: already merged - %s already contains %s.\n' "$BASE" "$feature"
      exit 0
      ;;
    1) ;;
    *) usage_error "git could not compare $(q "$feature") with $(q "$BASE")" ;;
  esac

  if [[ "$mode" == no ]]; then
    printf 'LOCAL-MERGE: declined - %s left unmerged; %s unchanged at %s. To merge later: bash %s merge --answer yes (from this worktree)\n' \
      "$feature" "$BASE" "${old:0:7}" "$(q "$SELF")"
    exit 0
  fi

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
      "in this worktree run git merge --no-edit refs/heads/$(q "$BASE"), re-run the tests, then run merge again" 4 ;;
    *) usage_error "git could not compare $(q "$BASE") with $(q "$feature")" ;;
  esac

  rc=0
  review_evidence "$old" "$new" || rc=$?
  case "$rc" in
    0) ;;
    1) refuse "no review evidence on $feature (no Reviewed-By-Soleur trailer and no review commit)" \
      "run review on this branch, then run merge again" ;;
    *) usage_error "git could not read the history of $(q "$feature")" ;;
  esac

  git_at_least 2 36 || refuse "this git is older than 2.36, which this script needs to read the worktree list safely" \
    "upgrade git, then run merge again"
  local co co_gd co_common co_top co_head out undo now
  checkout_of "$BASE" || usage_error "git could not list this repository's worktrees"
  [[ $CHECKOUT_COUNT -le 1 ]] || refuse "$BASE is checked out in $CHECKOUT_COUNT worktrees, so a fast-forward would leave one of them stale" \
    "check $BASE out in one worktree only, then run merge again"
  if [[ -n "$CHECKOUT" ]]; then
    co="$(q "$CHECKOUT")"
    if [[ $CHECKOUT_STALE -eq 1 || ! -d "$CHECKOUT" ]]; then
      refuse "$BASE is registered as checked out at $co, which git reports as missing or stale" \
        "git worktree unlock $co if it is locked, then git worktree prune, then run merge again"
    fi
    # Prove the directory IS the default branch's checkout in this repository before writing there:
    # a stale entry over a surviving directory, or another repository at that path, would otherwise
    # take the fast-forward (git -C walks up to whatever repository encloses the path).
    co_common="$(git -C "$CHECKOUT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
    co_top="$(git -C "$CHECKOUT" rev-parse --show-toplevel 2>/dev/null || true)"
    co_head="$(git -C "$CHECKOUT" symbolic-ref --quiet HEAD 2>/dev/null || true)"
    if [[ -z "$co_common" || -z "$co_top" || "$(realdir "$co_common")" != "$(realdir "$COMMON")" ||
      "$(realdir "$co_top")" != "$(realdir "$CHECKOUT")" || "$co_head" != "refs/heads/$BASE" ]]; then
      refuse "the directory at $co is not the checkout of $BASE in this repository" \
        "git worktree repair, or git worktree prune, then run merge again"
    fi
    co_gd="$(git -C "$CHECKOUT" rev-parse --absolute-git-dir 2>/dev/null)" || usage_error "git could not read the worktree at $co"
    if op="$(op_in_progress "$co_gd")"; then
      refuse "the worktree at $co (on $BASE) has a $op in progress" "finish or abort it there, then run merge again"
    fi
    if ! out="$(git -C "$CHECKOUT" merge --ff-only --no-autostash --quiet "$new" 2>&1)"; then
      now="$(git rev-parse --verify --quiet "refs/heads/$BASE" 2>/dev/null || true)"
      [[ "$now" == "$old" ]] || refuse "$BASE moved while merging" \
        "in this worktree run git merge --no-edit refs/heads/$(q "$BASE"), re-run the tests, then run merge again" 4
      refuse "git refused to fast-forward $BASE in $co ($(first_line "$out"))" \
        "resolve what git reports in $co, then run merge again"
    fi
    undo="[ \"\$(git -C $co symbolic-ref -q HEAD)\" = refs/heads/$(q "$BASE") ] && [ \"\$(git -C $co rev-parse HEAD)\" = $new ] && git -C $co reset --keep $old"
  else
    git_at_least 2 47 || refuse "this git is older than 2.47, the oldest version whose checked-out-branch refusal is proven here" \
      "upgrade git, or check out $BASE in a worktree, then run merge again"
    rc=0
    out="$(git fetch --quiet --no-write-fetch-head --no-recurse-submodules . "$new:refs/heads/$BASE" 2>&1)" || rc=$?
    if [[ $rc -ne 0 ]]; then
      now="$(git rev-parse --verify --quiet "refs/heads/$BASE" 2>/dev/null || true)"
      [[ "$now" == "$old" ]] || refuse "$BASE moved while merging" \
        "in this worktree run git merge --no-edit refs/heads/$(q "$BASE"), re-run the tests, then run merge again" 4
      refuse "git refused to fast-forward $BASE ($(first_line "$out"))" \
        "finish or abort whatever holds $BASE in another worktree, then run merge again"
    fi
    undo="[ \"\$(git rev-parse refs/heads/$(q "$BASE"))\" = $new ] && git branch -f $(q "$BASE") $old"
  fi

  now="$(git rev-parse --verify --quiet "refs/heads/$BASE" 2>/dev/null || true)"
  [[ "$now" == "$new" ]] ||
    usage_error "after the write, $(q "$BASE") is at ${now:-nothing}, not $new; it was at $old before (see git reflog $(q "$BASE"))"
  top="$(git rev-parse --show-toplevel 2>/dev/null || true)"
  local cleanup
  if [[ "$(realdir "$own_gd")" == "$(realdir "$COMMON")" ]]; then
    cleanup="git switch $(q "$BASE"), then git update-ref -d refs/heads/$(q "$feature") $new"
  else
    cleanup="git worktree remove $(q "$top"), then git -C $(q "$COMMON") update-ref -d refs/heads/$(q "$feature") $new (from outside this worktree)"
  fi
  printf 'LOCAL-MERGE: merged %s into %s (%s..%s, fast-forward). Undo: %s. Cleanup when done: %s.\n' \
    "$feature" "$BASE" "${old:0:7}" "${new:0:7}" "$undo" "$cleanup"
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
