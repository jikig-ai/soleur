#!/usr/bin/env bash
# soleur-sandbox.sh — thin CLI over soleur_sandbox_new / soleur_sandbox_rm
# (scripts/lib/scratch-root.sh). For agent seats that need a mutable copy of the tree.
#
#   SBX=$(bash scripts/soleur-sandbox.sh new <label> [--link-node-modules])   # prints the path
#   bash scripts/soleur-sandbox.sh rm "$SBX"                                  # takes the PATH
#   bash scripts/soleur-sandbox.sh run-isolated "$SBX" -- <cmd> [args...]     # cmd as PID 1 of a PID namespace
#   bash scripts/soleur-sandbox.sh git "$SBX" -- <subcommand> [args...]      # local git on the sandbox's own repo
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
  case "/$p/" in */./*|*/../*) echo "${v}: sandbox path has a '.' or '..' segment: $p" >&2; return 2 ;; esac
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
# The only git write the review-seat guard lets a seat TYPE (ADR-339; a script the seat runs is not
# read by the guard). The guard does not read past `--`, so this verb carries the whole policy: an
# allowlist of local subcommands, the sandbox's own `.git` pinned by GIT_DIR/GIT_WORK_TREE (a gitfile,
# a symlinked `.git`, a symlink anywhere inside `.git` or a linked-worktree `commondir` is refused),
# no protocol (no fetch or push, not even to a local path), no hooks, no fsmonitor, no option that
# names an output path or moves git (refused in every abbreviation git accepts, except an exact name
# such as `diff --text`), a fixed identity and no signing (every signing program is `false`, so an
# explicit -S fails), and no inherited git location or exec variables. Review measured each of these as a
# write outside the sandbox when it was left open. Repository config the seat writes into its own
# `.git/config` can still make git run a program (filters, diff drivers); that grants nothing a seat
# cannot already do by running a script in its sandbox (ADR-339 residuals).
SANDBOX_GIT_SUBCOMMANDS=" init add commit status diff log show rev-parse ls-files restore checkout reset rm mv apply stash branch tag switch cat-file "
# Long options that name an output path or move git out of the sandbox. `apply --unsafe-paths`,
# `--directory` and `--build-fake-ancestor` were each measured writing another repository.
SANDBOX_GIT_REFUSED_LONG="output output-directory exec-path git-dir work-tree separate-git-dir template ext-diff textconv filters"
SANDBOX_GIT_APPLY_REFUSED="unsafe-paths directory build-fake-ancestor"
# Real options whose full name is a prefix of a refused one: allowed when written exactly.
SANDBOX_GIT_EXACT_OK=" text "
soleur_sandbox_git() {
  local p="$1" a; shift
  [[ $# -ge 1 && "$1" != -* ]] || { echo "git: the first word after -- must be a git subcommand, not an option: ${1-}" >&2; return 2; }
  [[ "$SANDBOX_GIT_SUBCOMMANDS" == *" $1 "* ]] \
    || { echo "git: '$1' is not a local sandbox subcommand (allowed:${SANDBOX_GIT_SUBCOMMANDS% })" >&2; return 2; }
  if [[ "$1" == init ]]; then
    for a in "${@:2}"; do [[ "$a" == -q || "$a" == --quiet ]] || { echo "git: init takes only -q in a sandbox: $a" >&2; return 2; }; done
  fi
  local n f
  for a in "${@:2}"; do
    [[ "$a" == --?* ]] || continue
    n="${a#--}"; n="${n%%=*}"
    [[ "$SANDBOX_GIT_EXACT_OK" == *" $n "* ]] && continue
    for f in $SANDBOX_GIT_REFUSED_LONG $( [[ "$1" == apply ]] && echo "$SANDBOX_GIT_APPLY_REFUSED" ); do
      # git accepts any unambiguous prefix of a long option, so refuse every prefix of a refused name.
      [[ "$f" == "$n"* && ${#n} -ge 2 ]] && { echo "git: option not allowed in a sandbox: $a (--$f)" >&2; return 2; }
    done
  done
  soleur_sandbox_enter git "$p" || return 2
  if [[ -e .git || -L .git ]]; then
    [[ -d .git && ! -L .git && ! -e .git/commondir ]] \
      || { echo "git: the sandbox's .git must be a real directory of its own (not a gitfile, symlink or linked worktree)" >&2; return 2; }
    [[ -z "$(find .git -type l -print -quit 2>/dev/null)" ]] \
      || { echo "git: the sandbox's .git contains a symlink (refs, objects or index could point at another repository)" >&2; return 2; }
  elif [[ "$1" != init ]]; then
    echo "git: the sandbox has no repository yet; run: git <path> -- init -q" >&2; return 2
  fi
  exec env -u GIT_INDEX_FILE -u GIT_COMMON_DIR -u GIT_OBJECT_DIRECTORY -u GIT_ALTERNATE_OBJECT_DIRECTORIES \
    -u GIT_NAMESPACE -u GIT_PREFIX -u GIT_CONFIG -u GIT_EXEC_PATH -u GIT_TEMPLATE_DIR -u GIT_EXTERNAL_DIFF \
    -u GIT_PAGER -u GIT_EDITOR -u GIT_SEQUENCE_EDITOR -u GIT_SSH -u GIT_SSH_COMMAND -u GIT_PROXY_COMMAND \
    GIT_DIR="$PWD/.git" GIT_WORK_TREE="$PWD" GIT_CEILING_DIRECTORIES="${PWD%/*}" GIT_PAGER=cat GIT_EDITOR=false \
    git -c protocol.allow=never -c core.hooksPath=/dev/null -c core.fsmonitor=false -c core.sshCommand=false -c core.pager=cat \
      -c user.name=soleur-sandbox -c user.email=sandbox@invalid -c commit.gpgSign=false -c tag.gpgSign=false \
      -c gpg.program=false -c gpg.ssh.program=false -c gpg.x509.program=false "$@"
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
