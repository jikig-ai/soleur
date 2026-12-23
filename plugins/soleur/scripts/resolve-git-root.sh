#!/usr/bin/env bash

# resolve-git-root.sh -- Sourceable helper to detect bare repos and resolve GIT_ROOT
#
# Usage: source this file. It sets GIT_ROOT, GIT_COMMON_ROOT, and IS_BARE.
# Do NOT execute directly.
#
# Scope: non-destructive caller helper (hooks, metrics, setup scripts). This helper
# does NOT perform recursive deletion or physical direct-child containment; destructive
# worktree lifecycle operations belong strictly to `worktree-manager.sh` (ADR-353).
#
# Variables set:
#   GIT_ROOT        -- canonical physical path to the current checkout or bare root
#   GIT_COMMON_ROOT -- canonical physical path to the shared repo root across all worktrees
#                      (equals GIT_ROOT when not in a linked worktree)
#   IS_BARE         -- "true" or "false"
#
# On error (not inside a git repo, or unresolvable root), returns 1 without calling exit.
# Does not call set or modify the caller's shell options. Bash 3.2 compatible.

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  echo "Error: resolve-git-root.sh must be sourced, not executed." >&2
  echo "Usage: source path/to/resolve-git-root.sh" >&2
  exit 1
fi

_resolve_cleanup() {
  unset _resolve_is_bare _resolve_git_dir _resolve_git_dir_phys \
    _resolve_common_dir _resolve_common_dir_phys _resolve_top_raw _resolve_top_phys \
    _resolve_porcelain_rc _resolve_rec _resolve_cur_wt _resolve_cur_bare \
    _resolve_bare_wt _resolve_bare_phys _resolve_common_is_bare _resolve_pin_raw \
    _resolve_pin_phys _resolve_pin_in_wt _resolve_pin_top _resolve_pin_gdir \
    _resolve_rc _resolve_fallback_parent
  unset -f _resolve_cleanup _resolve_canon_dir _resolve_has_crlf _resolve_porcelain_bare_wt
}

_resolve_has_crlf() {
  case "$1" in
    *$'\n'*|*$'\r'*) return 0 ;;
  esac
  return 1
}

_resolve_canon_dir() {
  local _p="$1" _out=""
  [[ -n "$_p" && "$_p" == /* ]] || return 1
  _resolve_has_crlf "$_p" && return 1
  [[ -d "$_p" ]] || return 1
  _out="$( CDPATH="" cd -P -- "$_p" 2>/dev/null && pwd -P && printf x )" || return 1
  _out="${_out%$'\nx'}"
  [[ -n "$_out" && "$_out" == /* && "$_out" != "/" ]] || return 1
  _resolve_has_crlf "$_out" && return 1
  printf '%s' "$_out"
}

# Read bare worktree path from `git worktree list --porcelain -z` with caller-set-e-safe
# sentinel exit-code propagation (Bash 3.2 compatible). Accepts unborn bare repos
# (`worktree <path>\0bare\0\0` with no HEAD line).
# Usage: _resolve_porcelain_bare_wt <optional -C dir>
_resolve_porcelain_bare_wt() {
  local _cdir="${1:-}"
  _resolve_porcelain_rc=""
  _resolve_bare_wt=""
  _resolve_cur_wt=""
  _resolve_cur_bare=false
  while IFS= read -r -d '' _resolve_rec || [[ -n "$_resolve_rec" ]]; do
    case "$_resolve_rec" in
      __SOLEUR_GIT_RC__=*)
        _resolve_porcelain_rc="${_resolve_rec#__SOLEUR_GIT_RC__=}"
        ;;
      "")
        if [[ -n "$_resolve_cur_wt" && "$_resolve_cur_bare" == "true" && -z "$_resolve_bare_wt" ]]; then
          _resolve_bare_wt="$_resolve_cur_wt"
        fi
        _resolve_cur_wt=""
        _resolve_cur_bare=false
        ;;
      "worktree "*)
        _resolve_cur_wt="${_resolve_rec#worktree }"
        ;;
      "bare")
        _resolve_cur_bare=true
        ;;
    esac
  done < <(
    _rc=0
    if [[ -n "$_cdir" ]]; then
      env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT \
        git -C "$_cdir" worktree list --porcelain -z 2>/dev/null || _rc=$?
    else
      git worktree list --porcelain -z 2>/dev/null || _rc=$?
    fi
    printf '\0__SOLEUR_GIT_RC__=%d\0' "$_rc"
  )
  if [[ -n "$_resolve_cur_wt" && "$_resolve_cur_bare" == "true" && -z "$_resolve_bare_wt" ]]; then
    _resolve_bare_wt="$_resolve_cur_wt"
  fi
  [[ "$_resolve_porcelain_rc" == "0" ]]
}

# shellcheck disable=SC2034 # Exported outputs consumed by sourcing callers
IS_BARE=false
# shellcheck disable=SC2034
GIT_ROOT=""
# shellcheck disable=SC2034
GIT_COMMON_ROOT=""

_resolve_rc=0
_resolve_is_bare="$(git rev-parse --is-bare-repository 2>/dev/null)" || _resolve_rc=$?
if [[ "$_resolve_rc" -ne 0 ]]; then
  echo "Error: Not inside a git repository." >&2
  _resolve_cleanup
  return 1
fi

_resolve_rc=0
_resolve_git_dir="$(git rev-parse --absolute-git-dir 2>/dev/null)" || _resolve_rc=$?
if [[ "$_resolve_rc" -ne 0 || -z "$_resolve_git_dir" ]]; then
  echo "Error: Not inside a git repository." >&2
  _resolve_cleanup
  return 1
fi
_resolve_git_dir_phys="$(_resolve_canon_dir "$_resolve_git_dir")" || {
  echo "Error: GIT_ROOT resolved to non-existent path: $_resolve_git_dir" >&2
  _resolve_cleanup
  return 1
}

_resolve_rc=0
_resolve_common_dir="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || _resolve_rc=$?
if [[ "$_resolve_rc" -ne 0 || -z "$_resolve_common_dir" ]]; then
  echo "Error: Not inside a git repository." >&2
  _resolve_cleanup
  return 1
fi
_resolve_common_dir_phys="$(_resolve_canon_dir "$_resolve_common_dir")" || {
  echo "Error: GIT_COMMON_ROOT resolved to non-existent path: $_resolve_common_dir" >&2
  _resolve_cleanup
  return 1
}

if [[ "$_resolve_is_bare" == "true" ]]; then
  # shellcheck disable=SC2034 # Exported output consumed by sourcing callers
  IS_BARE=true
  if ! _resolve_porcelain_bare_wt ""; then
    echo "Error: Could not resolve bare repository root." >&2
    _resolve_cleanup
    return 1
  fi
  if [[ -z "$_resolve_bare_wt" ]]; then
    echo "Error: Could not resolve bare repository root." >&2
    _resolve_cleanup
    return 1
  fi
  _resolve_bare_phys="$(_resolve_canon_dir "$_resolve_bare_wt")" || {
    echo "Error: GIT_ROOT resolved to non-existent path: $_resolve_bare_wt" >&2
    _resolve_cleanup
    return 1
  }
  if [[ "$_resolve_bare_phys" == "$_resolve_common_dir_phys" ]] \
    || { [[ "$_resolve_common_dir_phys" == "$_resolve_bare_phys/.git" ]] && [[ -d "$_resolve_bare_phys/.git" && ! -L "$_resolve_bare_phys/.git" ]]; }; then
    GIT_ROOT="$_resolve_bare_phys"
    GIT_COMMON_ROOT="$_resolve_bare_phys"
    _resolve_cleanup
    return 0
  fi
  echo "Error: Bare repository root mismatch." >&2
  _resolve_cleanup
  return 1
fi

# Non-bare context (main checkout or linked worktree).
_resolve_rc=0
_resolve_top_raw="$(git rev-parse --show-toplevel 2>/dev/null)" || _resolve_rc=$?
if [[ "$_resolve_rc" -ne 0 || -z "$_resolve_top_raw" ]]; then
  echo "Error: Not inside a git repository." >&2
  _resolve_cleanup
  return 1
fi
_resolve_top_phys="$(_resolve_canon_dir "$_resolve_top_raw")" || {
  echo "Error: GIT_ROOT resolved to non-existent path: $_resolve_top_raw" >&2
  _resolve_cleanup
  return 1
}
GIT_ROOT="$_resolve_top_phys"

# Main checkout (normal clone OR --separate-git-dir main checkout): wt_gitdir == common_dir.
if [[ "$_resolve_git_dir_phys" == "$_resolve_common_dir_phys" ]]; then
  GIT_COMMON_ROOT="$GIT_ROOT"
  _resolve_cleanup
  return 0
fi

# Linked worktree: check first whether the shared common dir is genuinely bare.
# Read shared config files first — never trust `git -C "$common" rev-parse --is-bare-repository`
# on a `*/.git` dir or masked `.git/config` (#5934), where git defaults core.bare to true.
_resolve_common_is_bare=false
if [[ "$(git config --file "$_resolve_common_dir_phys/config" --type=bool --get core.bare 2>/dev/null || true)" == "true" ]]; then
  _resolve_common_is_bare=true
elif [[ "$(git config --file "$_resolve_common_dir_phys/config" --type=bool --get extensions.worktreeConfig 2>/dev/null || true)" == "true" ]] \
  && [[ "$(git config --file "$_resolve_common_dir_phys/config.worktree" --type=bool --get core.bare 2>/dev/null || true)" == "true" ]]; then
  _resolve_common_is_bare=true
elif [[ "$_resolve_common_dir_phys" != */.git && ! -c "$_resolve_common_dir_phys/config" ]]; then
  if [[ "$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT \
    git -C "$_resolve_common_dir_phys" rev-parse --is-bare-repository 2>/dev/null || true)" == "true" ]]; then
    _resolve_common_is_bare=true
  fi
fi
if [[ "$_resolve_common_is_bare" == "true" ]]; then
  if ! _resolve_porcelain_bare_wt "$_resolve_common_dir_phys"; then
    echo "Error: Could not resolve bare common root." >&2
    _resolve_cleanup
    return 1
  fi
  if [[ -n "$_resolve_bare_wt" ]]; then
    _resolve_bare_phys="$(_resolve_canon_dir "$_resolve_bare_wt")" || {
      echo "Error: GIT_COMMON_ROOT resolved to non-existent path: $_resolve_bare_wt" >&2
      _resolve_cleanup
      return 1
    }
    if [[ "$_resolve_bare_phys" == "$_resolve_common_dir_phys" ]] \
      || { [[ "$_resolve_common_dir_phys" == "$_resolve_bare_phys/.git" ]] && [[ -d "$_resolve_bare_phys/.git" && ! -L "$_resolve_bare_phys/.git" ]]; }; then
      GIT_COMMON_ROOT="$_resolve_bare_phys"
      _resolve_cleanup
      return 0
    fi
  fi
  echo "Error: Bare common root mismatch." >&2
  _resolve_cleanup
  return 1
fi

# Linked worktree of a non-bare repo: validate shared-config `soleur.mainworktree` pin first.
_resolve_rc=0
_resolve_pin_raw="$(git config --file "$_resolve_common_dir_phys/config" --get soleur.mainworktree 2>/dev/null)" || _resolve_rc=$?
if [[ "$_resolve_rc" -eq 0 && -n "$_resolve_pin_raw" ]]; then
  _resolve_pin_phys="$(_resolve_canon_dir "$_resolve_pin_raw")" || {
    echo "Error: soleur.mainworktree pin is invalid." >&2
    _resolve_cleanup
    return 1
  }
  _resolve_pin_in_wt="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT \
    git -C "$_resolve_pin_phys" rev-parse --is-inside-work-tree 2>/dev/null || true)"
  _resolve_pin_top="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT \
    git -C "$_resolve_pin_phys" rev-parse --show-toplevel 2>/dev/null || true)"
  _resolve_pin_gdir="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_INDEX_FILE -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT \
    git -C "$_resolve_pin_phys" rev-parse --absolute-git-dir 2>/dev/null || true)"
  _resolve_pin_top="$(_resolve_canon_dir "$_resolve_pin_top" 2>/dev/null || true)"
  _resolve_pin_gdir="$(_resolve_canon_dir "$_resolve_pin_gdir" 2>/dev/null || true)"
  if [[ "$_resolve_pin_in_wt" == "true" && "$_resolve_pin_top" == "$_resolve_pin_phys" && "$_resolve_pin_gdir" == "$_resolve_common_dir_phys" && "$_resolve_pin_phys" != "$GIT_ROOT" ]]; then
    GIT_COMMON_ROOT="$_resolve_pin_phys"
    _resolve_cleanup
    return 0
  fi
  echo "Error: soleur.mainworktree pin does not match this repository's main checkout." >&2
  _resolve_cleanup
  return 1
fi

# Unpinned non-bare linked worktree: allow `*/.git` parent fallback only for standard
# `<main>/.git` layout (preserving non-destructive raw `git worktree add` callers);
# fail closed when common_dir does not end in `/.git` (e.g. unpinned `--separate-git-dir`).
if [[ "$_resolve_common_dir_phys" == */.git ]]; then
  _resolve_fallback_parent="$(_resolve_canon_dir "${_resolve_common_dir_phys%/.git}")" || {
    echo "Error: Could not resolve GIT_COMMON_ROOT." >&2
    _resolve_cleanup
    return 1
  }
  # shellcheck disable=SC2034 # Exported output consumed by sourcing callers
  GIT_COMMON_ROOT="$_resolve_fallback_parent"
  _resolve_cleanup
  return 0
fi

echo "Error: Could not resolve GIT_COMMON_ROOT for unpinned separate-git-dir worktree." >&2
_resolve_cleanup
return 1
