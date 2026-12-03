#!/usr/bin/env bash
# soleur-sandbox.sh — thin CLI over soleur_sandbox_new / soleur_sandbox_rm
# (scripts/lib/scratch-root.sh). For agent seats that need a mutable copy of the tree.
#
#   SBX=$(bash scripts/soleur-sandbox.sh new <label> [--link-node-modules])   # prints the path
#   bash scripts/soleur-sandbox.sh rm "$SBX"                                  # takes the PATH
#   bash scripts/soleur-sandbox.sh run-isolated "$SBX" -- <cmd> [args...]     # cmd as PID 1 of a PID namespace
#   bash scripts/soleur-sandbox.sh git "$SBX" -- <subcommand> [args...]      # git confined to the sandbox
#
# `rm` takes the path (not a label/handle) because cleanup runs in a different Bash call than
# the allocation; the path is the only state that survives. See
# plugins/soleur/skills/work/references/work-scratch-sandboxes.md.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/lib/scratch-root.sh
source "$HERE/lib/scratch-root.sh" || { echo "soleur-sandbox: cannot source scratch-root.sh" >&2; exit 2; }

usage() {
  echo "usage: soleur-sandbox.sh new <label> [--link-node-modules] | rm <path> | run-isolated <path> -- <cmd> [args...] | git <path> -- <subcommand> [args...]" >&2
}

# soleur_sandbox_enter <verb> <sandbox-path>: refuse (rc 2) unless the path is an allocated sandbox, then cd
# into it. The conjuncts mirror soleur_sandbox_rm (marker content, directly under a scratch base, owner)
# because the lib that holds them is not shared with these verbs; the one extra is the symlink-component
# refusal. This checks the path's VALUE, which is what the review-seat guard relies on for `git` (ADR-339).
soleur_sandbox_enter() {
  local v="$1" p="$2" cand rb ok=0
  while [[ "$p" == */ && "$p" != / ]]; do p="${p%/}"; done
  [[ "$p" == /* ]] || { echo "${v}: sandbox path must be absolute: $p" >&2; return 2; }
  case "${p##*/}" in soleur-sbx.?*) ;; *) echo "${v}: not an allocated sandbox name (soleur-sbx.<label>.<id>): $p" >&2; return 2 ;; esac
  cd -P -- "$p" 2>/dev/null || { echo "${v}: not a directory: $p" >&2; return 2; }
  [[ "$PWD" == "$p" ]] || { echo "${v}: path has a symlink component (resolves to $PWD): $p" >&2; return 2; }
  if [[ ! -f .soleur-owned || -L .soleur-owned || ! -O . ]] \
     || ! grep -Eq '^pid=[0-9]+$' .soleur-owned 2>/dev/null \
     || ! grep -Fxq 'schema=1' .soleur-owned 2>/dev/null \
     || ! grep -Eq '^ns=.+$' .soleur-owned 2>/dev/null; then
    echo "${v}: no valid .soleur-owned marker (pid=, schema=1, ns=), or the directory is not owned by this user: $p" >&2; return 2
  fi
  while IFS= read -r cand; do
    rb="$(cd -P "$cand" 2>/dev/null && pwd -P)" || continue
    [[ "${p%/*}" == "$rb" ]] && { ok=1; break; }
  done < <(_soleur_sandbox_bases)
  [[ "$ok" == 1 ]] || { echo "${v}: not directly under a scratch base: $p" >&2; return 2; }
}

# run-isolated <sandbox-path> -- <cmd> [args...]: exec the PID-namespace helper with the sandbox as cwd.
# The helper comes from the live tree (HERE, physical), never from the sandbox copy. The namespace bounds
# signals, not writes, so the path check is working-directory hygiene, not part of the isolation property.
soleur_run_isolated() {
  local p="$1" helper; shift
  soleur_sandbox_enter run-isolated "$p" || return 2
  helper="$HERE/../plugins/soleur/scripts/run-in-pid-namespace.sh"
  [[ -f "$helper" && -x "$helper" ]] || { echo "run-isolated: helper missing or not executable: $helper" >&2; return 2; }
  exec "$helper" -- "$@"
}

# git <sandbox-path> -- <subcommand> [args...]: git confined to the sandbox. No global options (-C, -c,
# --git-dir, --work-tree would move it), no inherited GIT_* location variables, and repository discovery
# stops at the sandbox, so a sandbox with no .git is never resolved to an enclosing repository.
soleur_sandbox_git() {
  local p="$1"; shift
  [[ $# -ge 1 && "$1" != -* ]] || { echo "git: the first word after -- must be a git subcommand, not an option: ${1-}" >&2; return 2; }
  soleur_sandbox_enter git "$p" || return 2
  exec env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_COMMON_DIR -u GIT_OBJECT_DIRECTORY \
    -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_NAMESPACE -u GIT_PREFIX \
    GIT_CEILING_DIRECTORIES="${PWD%/*}" git "$@"
}

case "${1:-}" in
  new) shift; [[ $# -ge 1 ]] || { usage; exit 2; }; soleur_sandbox_new "$@" ;;
  rm)  shift; [[ $# -eq 1 ]] || { usage; exit 2; }; soleur_sandbox_rm "$1" ;;
  run-isolated)
    shift
    [[ $# -ge 3 && "${2:-}" == "--" ]] || { usage; exit 2; }
    soleur_run_isolated "$1" "${@:3}"; exit $? ;;
  git)
    shift
    [[ $# -ge 3 && "${2:-}" == "--" ]] || { usage; exit 2; }
    soleur_sandbox_git "$1" "${@:3}"; exit $? ;;
  *)   usage; exit 2 ;;
esac
