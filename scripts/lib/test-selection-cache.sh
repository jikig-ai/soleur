# shellcheck shell=bash
# test-selection-cache.sh — shared tree-keyed selection snapshot cache for
# `test-all.sh --print-selection --paths=<P>` (#14437, ADR-242 2026-12-21 amendment).
#
# WHY. `test-affected-kb-consumers.test.sh` and future shards run
# `test-all.sh --print-selection --paths=<P>` on clean git trees (including
# ephemeral ratchet-lane `$SCRATCH` worktrees where the per-worktree derive cache
# starts cold). Caching the deterministic whole-selection stdout under
# `<git-common-dir>/soleur-cache/selection/v1/` keyed on
# (schema, HEAD^{tree}, paths, envfp) lets retries, sibling worktrees, and shards
# over the same merged tree skip enumerate + derive completely while leaving
# `scripts/lib/test-affected-derive-cache.sh` untouched.
#
# ADVISORY-ONLY. Every failure path degrades cleanly to fresh derivation and
# exits 0. `SOLEUR_SELECTION_CACHE=0` (or `SOLEUR_AFFECTED_DERIVE_CACHE=0`)
# disables reads and writes entirely. Telemetry (`SELECTION_CACHE ...`) is
# written to stderr only; stdout is strictly the cached selection stream.
#
# Bash 3.2-safe: no declare -A/declare -n, no lowercase parameter expansion,
# zero temp-dir helper calls, read-only TEST_GROUP.

_SC_SCHEMA="v1"
_SC_ROOT=""
_SC_DIR=""
_SC_KEY=""
_SC_TREE=""
_SC_PENDING_STORE=0

# Byte-identical canonical copy from plugins/soleur/test/test-helpers.sh so
# fixture-relative-assert and fixture-dir-operand-assert stay at 0 baseline rows.
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

# Scrub git-location and git-config env vars (and ignore user core.excludesFile)
# so hooks, fixtures, or user global ignore files cannot redirect or blind git.
_sc_git_env() {
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_COMMON_DIR \
      -u GIT_OBJECT_DIRECTORY -u GIT_ALTERNATE_OBJECT_DIRECTORIES \
      -u GIT_CONFIG -u GIT_CONFIG_COUNT -u GIT_CONFIG_PARAMETERS \
      -u GIT_CONFIG_GLOBAL -u GIT_CONFIG_SYSTEM \
      -u GIT_EXTERNAL_DIFF -u GIT_DIFF_OPTS \
      GIT_CONFIG_NOSYSTEM=1 \
    git "$@" 2>/dev/null
}

_sc_git() {
  _sc_git_env -C "$_SC_ROOT" -c core.excludesFile=/dev/null "$@"
}

_sc_emit() {
  local IFS=$'\t'
  printf 'SELECTION_CACHE\t%s\n' "$*" >&2
}

_sc_note() {
  printf '[selection-cache] %s; continuing with fresh derive\n' "$1" >&2
  return 0
}

# Clean-tree check: no tracked/staged/untracked/submodule dirt, AND no gitignored
# test files matching the runner's single-source-of-truth SUITE_GLOBS array
# (which `--enumerate-commands` expands directly on disk). Fail closed if
# SUITE_GLOBS is unset/empty.
_sc_is_clean() {
  local _st="" _rc=0
  _st="$(_sc_git status --porcelain --untracked-files=normal --ignore-submodules=none)" || _rc=$?
  (( _rc == 0 )) && [[ -z "$_st" ]] || return 1
  [[ -n "${SUITE_GLOBS[*]+x}" ]] && (( ${#SUITE_GLOBS[@]} > 0 )) || return 1
  local _ign="" _irc=0
  _ign="$(_sc_git ls-files --others --ignored --exclude-standard -- "${SUITE_GLOBS[@]}")" || _irc=$?
  (( _irc == 0 )) && [[ -z "$_ign" ]]
}

_sc_tree_oid() {
  local _t=""
  _t="$(_sc_git rev-parse --verify 'HEAD^{tree}')" || _t=""
  case "$_t" in
    ""|*[!0-9a-f]*) return 1 ;;
  esac
  (( ${#_t} >= 40 )) || return 1
  printf '%s' "$_t"
}

_sc_envfp() {
  local _opts="" _o
  for _o in nocasematch nullglob failglob dotglob nocaseglob extglob globstar; do
    if shopt -q "$_o" 2>/dev/null; then
      _opts="${_opts}${_o}=1,"
    else
      _opts="${_opts}${_o}=0,"
    fi
  done
  printf '%s|%s|%s|%s|%s|%s|%s|%s|%s|%s' \
    "${BASH_VERSION:-}" "${BASH_COMPAT-}" "${LC_ALL:-}" "${LC_COLLATE:-}" "${LC_CTYPE:-}" \
    "${LC_MESSAGES:-}" "${LANG:-}" "$-" "$_opts" "${IFS}"
}

_sc_key() { # <tree_oid> <paths> -> hex key on stdout
  local _tree="$1" _paths="$2" _envfp
  _envfp="$(_sc_envfp)"
  printf 'schema=%s\ntree=%s\npaths=%d:%s\nenvfp=%s\n' \
    "$_SC_SCHEMA" "$_tree" "${#_paths}" "$_paths" "$_envfp" \
    | _sc_git hash-object --stdin
}

_sc_path_safe() {
  case "${1:-}" in
    ""|"/"|//*|*//*|*/|*/.|*/./*|*/../*|*/..|../*|/proc|/proc/*|/sys|/sys/*|/dev|/dev/*) return 1 ;;
    /*) return 0 ;;
    *) return 1 ;;
  esac
}

_sc_strip_trailing_slashes() {
  local _s="$1"
  while [[ "$_s" == */ && "$_s" != "/" ]]; do
    _s="${_s%/}"
  done
  printf '%s' "$_s"
}

_sc_resolve_dir() {
  if [[ -n "${SOLEUR_SELECTION_CACHE_DIR:-}" ]]; then
    local _ovr=""
    _ovr="$(_sc_strip_trailing_slashes "$SOLEUR_SELECTION_CACHE_DIR")"
    _sc_path_safe "$_ovr" || return 1
    _SC_DIR="$_ovr/$_SC_SCHEMA"
    return 0
  fi
  local _common="" _raw=""
  _common="$(_sc_git rev-parse --path-format=absolute --git-common-dir)" || _common=""
  if [[ -z "$_common" || "$_common" != /* ]]; then
    _raw="$(_sc_git rev-parse --git-common-dir)" || _raw=""
    if [[ -n "$_raw" ]]; then
      _common="$(cd "$_SC_ROOT" && cd "$_raw" 2>/dev/null && pwd -P)" || _common=""
    fi
  fi
  _common="$(_sc_strip_trailing_slashes "$_common")"
  _sc_path_safe "$_common" && [[ -d "$_common" ]] || return 1
  _SC_DIR="$_common/soleur-cache/selection/$_SC_SCHEMA"
  return 0
}

_sc_check_parents_safe() {
  local _lvls=() _lvl
  if [[ -n "${SOLEUR_SELECTION_CACHE_DIR:-}" ]]; then
    local _ovr=""
    _ovr="$(_sc_strip_trailing_slashes "$SOLEUR_SELECTION_CACHE_DIR")"
    _lvls=("$_ovr" "$_SC_DIR")
  else
    local _p2="${_SC_DIR%/*}"
    local _p1="${_p2%/*}"
    _lvls=("$_p1" "$_p2" "$_SC_DIR")
  fi
  for _lvl in "${_lvls[@]}"; do
    [[ -d "$_lvl" && ! -L "$_lvl" && -O "$_lvl" ]] || return 1
  done
  return 0
}

_sc_ensure_dir() {
  local _lvls=() _lvl _is_ovr_parent=0
  if [[ -n "${SOLEUR_SELECTION_CACHE_DIR:-}" ]]; then
    local _ovr=""
    _ovr="$(_sc_strip_trailing_slashes "$SOLEUR_SELECTION_CACHE_DIR")"
    _lvls=("$_ovr" "$_SC_DIR")
  else
    local _p2="${_SC_DIR%/*}"
    local _p1="${_p2%/*}"
    _lvls=("$_p1" "$_p2" "$_SC_DIR")
  fi
  local _idx=0
  for _lvl in "${_lvls[@]}"; do
    _is_ovr_parent=0
    if [[ -n "${SOLEUR_SELECTION_CACHE_DIR:-}" && $_idx -eq 0 ]]; then
      _is_ovr_parent=1
    fi
    _idx=$(( _idx + 1 ))
    if [[ -L "$_lvl" ]]; then
      _sc_note "refusing symlink cache path ($_lvl)"
      return 1
    fi
    if [[ ! -d "$_lvl" ]]; then
      if ! ( umask 077; mkdir -p "$_lvl" ) 2>/dev/null; then
        _sc_note "cache dir unwritable ($_lvl)"
        return 1
      fi
      if [[ ! -d "$_lvl" || -L "$_lvl" || ! -O "$_lvl" ]]; then
        _sc_note "cache dir ownership check failed ($_lvl)"
        return 1
      fi
      if ! chmod 700 "$_lvl" 2>/dev/null; then
        _sc_note "cache dir chmod failed ($_lvl)"
        return 1
      fi
    else
      if [[ ! -O "$_lvl" ]]; then
        _sc_note "cache dir ownership check failed ($_lvl)"
        return 1
      fi
      if [[ ! -w "$_lvl" ]]; then
        _sc_note "cache dir unwritable ($_lvl)"
        return 1
      fi
      # Never tighten permissions on a pre-existing caller-supplied override parent;
      # only enforce 0700 on cache-owned directories (default chain and v1 leaf).
      if (( _is_ovr_parent == 0 )); then
        if ! chmod 700 "$_lvl" 2>/dev/null; then
          _sc_note "cache dir chmod failed ($_lvl)"
          return 1
        fi
      fi
    fi
  done
  [[ -d "$_SC_DIR" && ! -L "$_SC_DIR" && -O "$_SC_DIR" && -w "$_SC_DIR" ]]
}

# Validate and stream a cached selection record to stdout.
# Single pathname open (read once into memory after parent+dir+file ownership checks)
# eliminates validate-vs-emit TOCTOU and validates strict framing in one awk pass.
_sc_lookup() { # <key> <tree> <paths>
  local _key="$1" _tree="$2" _paths="$3"
  _sc_check_parents_safe || return 1
  local _rec="$_SC_DIR/$_key.sel"
  [[ -f "$_rec" && ! -L "$_rec" && -O "$_rec" && -r "$_rec" ]] || return 1

  local _raw=""
  _raw="$(cat "$_rec" 2>/dev/null; printf 'X')" || return 1
  local _old_lc="${LC_ALL-}" _had_lc=0
  [[ -n "${LC_ALL+x}" ]] && _had_lc=1
  LC_ALL=C
  _raw="${_raw%X}"
  if (( _had_lc == 1 )); then LC_ALL="$_old_lc"; else unset LC_ALL; fi
  [[ -n "$_raw" ]] || return 1

  # Single-pass strict framing & header validation in awk; pass paths via ENVIRON
  # so C-style backslash escapes are never interpreted; prints stored `sum` on stdout.
  local _r_sum=""
  _r_sum="$(SC_WANT_SCHEMA="$_SC_SCHEMA" SC_WANT_TREE="$_tree" SC_WANT_PATHS="$_paths" LC_ALL=C awk '
    BEGIN {
      want_schema = ENVIRON["SC_WANT_SCHEMA"]
      want_tree = ENVIRON["SC_WANT_TREE"]
      want_paths = ENVIRON["SC_WANT_PATHS"]
      state = "hdr"; s_sc = 0; s_tr = 0; s_pa = 0; rows = 0; seen_sum_row = 0; r_sum = ""
    }
    {
      if (state == "hdr") {
        if ($0 == "---BODY---") {
          if (s_sc != 1 || s_tr != 1 || s_pa != 1) exit 1
          if (r_sc != want_schema || r_tr != want_tree || r_pa != want_paths) exit 1
          state = "body"
        } else {
          ti = index($0, "\t")
          if (ti <= 1) exit 1
          tag = substr($0, 1, ti - 1)
          val = substr($0, ti + 1)
          if (tag == "schema") { if (s_sc) exit 1; r_sc = val; s_sc = 1 }
          else if (tag == "tree") { if (s_tr) exit 1; r_tr = val; s_tr = 1 }
          else if (tag == "paths") { if (s_pa) exit 1; r_pa = val; s_pa = 1 }
          else exit 1
        }
      } else if (state == "body") {
        if ($0 == "---END-BODY---") {
          if (seen_sum_row != 1 || rows <= 0) exit 1
          state = "post_body"
        } else if (index($0, "AFFECTED_SELECTED\t") == 1) {
          if (seen_sum_row) exit 1
          rows++
        } else if (index($0, "AFFECTED_SUMMARY ") == 1 && substr($0, length($0) - 13) == " fallback=none") {
          if (seen_sum_row || rows <= 0) exit 1
          seen_sum_row = 1
        } else {
          exit 1
        }
      } else if (state == "post_body") {
        if (index($0, "sum\t") == 1) {
          r_sum = substr($0, 5)
          if (r_sum == "") exit 1
          state = "post_sum"
        } else exit 1
      } else if (state == "post_sum") {
        if ($0 == "end") state = "done"
        else exit 1
      } else if (state == "done") {
        if ($0 != "") { state = "err"; exit 1 }
      }
    }
    END {
      if (state != "done" || r_sum == "") exit 1
      print r_sum
    }
  ' <<<"$_raw" 2>/dev/null)" || return 1
  [[ -n "$_r_sum" ]] || return 1

  # Verify POSIX cksum over everything strictly before `sum<TAB>` from the same in-memory buffer.
  local _computed=""
  _computed="$(LC_ALL=C awk 'index($0, "sum\t") == 1 {exit} {print}' <<<"$_raw" 2>/dev/null | cksum 2>/dev/null)" || _computed=""
  [[ -n "$_computed" && "$_computed" == "$_r_sum" ]] || return 1

  # Captured first: an awk that dies half way must be a miss, not a shorter selection. The test for an empty text stays: bash
  # returns status 0 and no text when it gets no descriptor for the capture.
  local _body=""
  _body="$(LC_ALL=C awk '/^---BODY---$/ {p=1; next} /^---END-BODY---$/ {exit} p {print}' <<<"$_raw" 2>/dev/null)" || return 1
  [[ -n "$_body" ]] || return 1
  printf '%s\n' "$_body"
}

# Entry point called from scripts/test-all.sh right before spawning --enumerate-commands.
# Returns 0 on cache hit (stdout already emitted, stderr telemetry printed).
# Returns 1 on miss/skip/off (sets _SC_PENDING_STORE=1 iff eligible for store after derive).
_sc_try_serve() {
  _SC_PENDING_STORE=0
  _SC_KEY=""
  _SC_TREE=""

  (( ${_PRINT_SELECTION:-0} == 1 && ${_PRINT_PATHS_REQ:-0} == 1 )) || return 1

  if [[ "${SOLEUR_SELECTION_CACHE:-1}" == "0" || "${SOLEUR_AFFECTED_DERIVE_CACHE:-1}" == "0" ]]; then
    _sc_emit "state=off" "reason=disabled"
    return 1
  fi

  if [[ "${TEST_GROUP:-all}" != "all" ]] || (( ${_PRINT_AFFECTED:-0} != 0 || ${_FULL_GATE:-0} != 0 )); then
    _sc_emit "state=on" "result=skip" "reason=mode"
    return 1
  fi

  if [[ "${_AFF_SCOPE:-branch}" != "branch" ]]; then
    _sc_emit "state=on" "result=skip" "reason=scope"
    return 1
  fi

  if [[ -n "${CI:-}" || -n "${VITEST_SHARD:-}" || "${SOLEUR_INCIDENT_SKIP:-0}" == "1" \
     || -n "${GLOBIGNORE:-}" || -n "${BASH_ENV:-}" ]]; then
    _sc_emit "state=on" "result=skip" "reason=env"
    return 1
  fi

  if [[ -n "${_aff_fallback:-}" ]]; then
    _sc_emit "state=on" "result=skip" "reason=fallback"
    return 1
  fi

  case "${_PRINT_PATHS:-}" in
    ""|*$'\t'*|*$'\n'*)
      _sc_emit "state=on" "result=skip" "reason=paths-unsafe"
      return 1
      ;;
  esac

  local _r=""
  _r="$(_sc_git_env rev-parse --show-toplevel)" || _r=""
  if [[ -z "$_r" || ! -d "$_r" || ! "$PWD" -ef "$_r" ]]; then
    _sc_emit "state=on" "result=skip" "reason=not-repo-root"
    return 1
  fi
  _SC_ROOT="$_r"

  # Unconditional canonical-runner soundness guard (even when SOLEUR_SELECTION_CACHE_DIR
  # is set): _sc_key() hashes HEAD^{tree}, not runner bytes, so out-of-tree runners or
  # symlink/hardlink directories pairing canonical inodes with modified sibling libs must
  # never read or poison a tree-keyed cache.
  if [[ -z "${_SC_RUNNER:-}" ]] \
     || [[ ! "$_SC_RUNNER" -ef "$_SC_ROOT/scripts/test-all.sh" ]] \
     || [[ ! "$(dirname "$_SC_RUNNER")" -ef "$_SC_ROOT/scripts" ]] \
     || [[ ! "${BASH_SOURCE[0]}" -ef "$_SC_ROOT/scripts/lib/test-selection-cache.sh" ]] \
     || [[ ! "$(dirname "${BASH_SOURCE[0]}")" -ef "$_SC_ROOT/scripts/lib" ]]; then
    _sc_emit "state=on" "result=skip" "reason=non-canonical-runner"
    return 1
  fi

  if ! _sc_is_clean; then
    _sc_emit "state=on" "result=skip" "reason=dirty-tree"
    return 1
  fi

  local _tree=""
  _tree="$(_sc_tree_oid)" || _tree=""
  if [[ -z "$_tree" ]]; then
    _sc_emit "state=on" "result=skip" "reason=no-tree"
    return 1
  fi
  _SC_TREE="$_tree"

  if ! _sc_resolve_dir; then
    _sc_emit "state=on" "result=skip" "reason=no-cache-dir"
    return 1
  fi

  local _key=""
  _key="$(_sc_key "$_SC_TREE" "$_PRINT_PATHS")" || _key=""
  case "$_key" in
    ""|*[!0-9a-f]*) _key="" ;;
  esac
  if [[ -z "$_key" ]] || (( ${#_key} < 40 )); then
    _sc_emit "state=on" "result=skip" "reason=no-key"
    return 1
  fi
  _SC_KEY="$_key"

  if _sc_lookup "$_SC_KEY" "$_SC_TREE" "$_PRINT_PATHS"; then
    _sc_emit "state=on" "result=hit" "key=${_SC_KEY:0:12}" "tree=${_SC_TREE}"
    return 0
  fi

  _SC_PENDING_STORE=1
  return 1
}

# Store the completed clean, non-fallback selection body produced by the runner's
# single-source formatter (`_aff_print_selection_stream`).
# Zero temp-dir helpers; atomic dot-prefixed temp file with umask 077 + noclobber +
# pre-commit TOCTOU re-verification.
_sc_store() {
  (( ${_SC_PENDING_STORE:-0} == 1 )) || return 0
  _SC_PENDING_STORE=0

  local _k12="${_SC_KEY:0:12}"
  if [[ -n "${_ENUM_T0:-}" && -n "${_ENUM_DEADLINE_S:-}" ]] \
     && (( SECONDS - _ENUM_T0 >= _ENUM_DEADLINE_S )); then
    _sc_emit "state=on" "result=miss" "stored=0" "reason=deadline" "key=${_k12}" "tree=${_SC_TREE}"
    return 0
  fi
  if (( ${_aff_ready:-0} != 1 )) || [[ -n "${_aff_fallback:-}" ]] || (( ${_aff_cmd_records:-0} <= 0 )); then
    _sc_emit "state=on" "result=miss" "stored=0" "reason=not-ready" "key=${_k12}" "tree=${_SC_TREE}"
    return 0
  fi

  if ! declare -F _aff_print_selection_stream >/dev/null 2>&1; then
    _sc_emit "state=on" "result=miss" "stored=0" "reason=no-formatter" "key=${_k12}" "tree=${_SC_TREE}"
    return 0
  fi

  local _body=""
  _body="$(_aff_print_selection_stream)" || _body=""
  local _rows=0
  _rows="$(grep -c $'^AFFECTED_SELECTED\t' <<<"$_body" 2>/dev/null || true)"
  if (( _rows <= 0 )); then
    _sc_emit "state=on" "result=miss" "stored=0" "reason=zero-rows" "key=${_k12}" "tree=${_SC_TREE}"
    return 0
  fi

  if ! _sc_ensure_dir; then
    _sc_emit "state=on" "result=miss" "stored=0" "reason=unwritable" "key=${_k12}" "tree=${_SC_TREE}"
    return 0
  fi

  local _rec="$_SC_DIR/$_SC_KEY.sel"
  local _tmp="$_SC_DIR/.$_SC_KEY.tmp.$$"
  assert_fixture_dir "$_tmp"
  assert_fixture_dir "$_rec"

  if [[ -d "$_rec" && ! -L "$_rec" ]]; then
    _sc_note "refusing commit over directory ($_rec)"
    _sc_emit "state=on" "result=miss" "stored=0" "reason=commit-failed" "key=${_k12}" "tree=${_SC_TREE}"
    return 0
  fi

  local _payload=""
  _payload="$(
    printf 'schema\t%s\n' "$_SC_SCHEMA"
    printf 'tree\t%s\n' "$_SC_TREE"
    printf 'paths\t%s\n' "$_PRINT_PATHS"
    printf '%s\n' '---BODY---'
    printf '%s\n' "$_body"
    printf '%s\n' '---END-BODY---'
  )"
  local _sum=""
  _sum="$(printf '%s\n' "$_payload" | cksum 2>/dev/null)" || _sum=""
  if [[ -z "$_sum" ]]; then
    _sc_emit "state=on" "result=miss" "stored=0" "reason=cksum-failed" "key=${_k12}" "tree=${_SC_TREE}"
    return 0
  fi

  rm -f "$_tmp" 2>/dev/null || true
  if ! (
    umask 077
    set -C
    printf '%s\nsum\t%s\nend\n' "$_payload" "$_sum" > "$_tmp"
  ) 2>/dev/null; then
    rm -f "$_tmp" 2>/dev/null || true
    _sc_note "record write failed"
    _sc_emit "state=on" "result=miss" "stored=0" "reason=write-failed" "key=${_k12}" "tree=${_SC_TREE}"
    return 0
  fi

  # Mid-flight TOCTOU check: tree must still be clean and at the exact same HEAD^{tree}.
  local _now_tree=""
  _now_tree="$(_sc_tree_oid)" || _now_tree=""
  if ! _sc_is_clean || [[ "$_now_tree" != "$_SC_TREE" ]]; then
    rm -f "$_tmp" 2>/dev/null || true
    _sc_emit "state=on" "result=miss" "stored=0" "reason=toctou" "key=${_k12}" "tree=${_SC_TREE}"
    return 0
  fi

  if [[ -L "$_rec" ]]; then
    rm -f "$_rec" 2>/dev/null || true
  fi
  if [[ -d "$_rec" && ! -L "$_rec" ]] || ! mv -f "$_tmp" "$_rec" 2>/dev/null; then
    rm -f "$_tmp" 2>/dev/null || true
    _sc_note "record commit failed"
    _sc_emit "state=on" "result=miss" "stored=0" "reason=commit-failed" "key=${_k12}" "tree=${_SC_TREE}"
    return 0
  fi

  if [[ "${_SC_DIR##*/}" == "$_SC_SCHEMA" ]]; then
    find "$_SC_DIR" -maxdepth 1 -type f \( -name '*.sel' -mtime +7 -o -name '.*.tmp.*' -mtime +0 \) -delete 2>/dev/null || true
  fi

  _sc_emit "state=on" "result=miss" "stored=1" "key=${_k12}" "tree=${_SC_TREE}"
  return 0
}
