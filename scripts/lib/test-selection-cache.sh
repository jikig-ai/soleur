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
# Bash 3.2-safe: no declare -A/declare -n, no ${var,,}, no mktemp, read-only TEST_GROUP.

_SC_SCHEMA="v1"
_SC_ROOT=""
_SC_DIR=""
_SC_DIRREADY=0
_SC_PRUNED=0
_SC_NOTE=0
_SC_KEY=""
_SC_TREE=""
_SC_PENDING_STORE=0

# Scrub all 11 git-location/config env vars so hooks/fixtures cannot redirect git.
_sc_git() {
  env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_COMMON_DIR \
      -u GIT_OBJECT_DIRECTORY -u GIT_ALTERNATE_OBJECT_DIRECTORIES \
      -u GIT_CONFIG -u GIT_CONFIG_COUNT -u GIT_CONFIG_PARAMETERS \
      -u GIT_EXTERNAL_DIFF -u GIT_DIFF_OPTS \
    git -C "$_SC_ROOT" "$@" 2>/dev/null
}

_sc_note() {
  if (( _SC_NOTE == 0 )); then
    printf '[selection-cache] %s; continuing with fresh derive\n' "$1" >&2
    _SC_NOTE=1
  fi
  return 0
}

_sc_is_clean() {
  local _st="" _rc=0
  _st="$(_sc_git status --porcelain --untracked-files=normal --ignore-submodules=none)" || _rc=$?
  (( _rc == 0 )) && [[ -z "$_st" ]]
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
  printf '%s|%s|%s|%s|%s|%s|%s|%s|%s' \
    "${BASH_VERSION:-}" "${LC_ALL:-}" "${LC_COLLATE:-}" "${LC_CTYPE:-}" \
    "${LC_MESSAGES:-}" "${LANG:-}" "$-" \
    "$(shopt -p nocasematch nullglob failglob dotglob nocaseglob 2>/dev/null | tr '\n' ',')" \
    "${IFS}"
}

_sc_key() { # <tree_oid> <paths> -> hex key on stdout
  local _tree="$1" _paths="$2" _envfp
  _envfp="$(_sc_envfp)"
  printf 'schema=%s\ntree=%s\npaths=%d:%s\nenvfp=%s\n' \
    "$_SC_SCHEMA" "$_tree" "${#_paths}" "$_paths" "$_envfp" \
    | _sc_git hash-object --stdin
}

_sc_resolve_dir() {
  if [[ -n "${SOLEUR_SELECTION_CACHE_DIR:-}" ]]; then
    local _ovr="${SOLEUR_SELECTION_CACHE_DIR%/}"
    case "$_ovr" in
      /*) ;;
      *) return 1 ;;
    esac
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
  [[ -n "$_common" && "$_common" == /* && -d "$_common" ]] || return 1
  _SC_DIR="$_common/soleur-cache/selection/$_SC_SCHEMA"
  return 0
}

_sc_ensure_dir() {
  if (( _SC_DIRREADY == 1 )); then
    [[ -d "$_SC_DIR" && ! -L "$_SC_DIR" && -O "$_SC_DIR" && -w "$_SC_DIR" ]] && return 0
    _SC_DIRREADY=0
  fi
  local _lvls=() _lvl
  if [[ -n "${SOLEUR_SELECTION_CACHE_DIR:-}" ]]; then
    local _ovr="${SOLEUR_SELECTION_CACHE_DIR%/}"
    _lvls=("$_ovr" "$_SC_DIR")
  else
    local _p2="${_SC_DIR%/*}"
    local _p1="${_p2%/*}"
    _lvls=("$_p1" "$_p2" "$_SC_DIR")
  fi
  for _lvl in "${_lvls[@]}"; do
    if [[ -L "$_lvl" ]]; then
      _sc_note "refusing symlink cache path ($_lvl)"
      return 1
    fi
    if [[ ! -d "$_lvl" ]]; then
      if ! mkdir -p "$_lvl" 2>/dev/null; then
        _sc_note "cache dir unwritable ($_lvl)"
        return 1
      fi
      chmod 700 "$_lvl" 2>/dev/null || true
    elif [[ -w "$_lvl" ]]; then
      chmod 700 "$_lvl" 2>/dev/null || true
    else
      _sc_note "cache dir unwritable ($_lvl)"
      return 1
    fi
    if [[ ! -d "$_lvl" || -L "$_lvl" || ! -O "$_lvl" ]]; then
      _sc_note "cache dir ownership check failed ($_lvl)"
      return 1
    fi
  done
  if [[ ! -w "$_SC_DIR" ]]; then
    _sc_note "cache dir unwritable ($_SC_DIR)"
    return 1
  fi
  _SC_DIRREADY=1
  return 0
}

# Validate and stream a cached selection record to stdout.
# Returns 0 on verified hit, 1 on miss/reject (prints nothing to stdout on reject).
_sc_lookup() { # <key> <tree> <paths>
  local _key="$1" _tree="$2" _paths="$3"
  local _rec="$_SC_DIR/$_key.sel"
  [[ -f "$_rec" && ! -L "$_rec" && -O "$_rec" && -r "$_rec" ]] || return 1

  local _state="hdr" _seen_schema=0 _seen_tree=0 _seen_paths=0
  local _r_schema="" _r_tree="" _r_paths="" _r_sum=""
  local _body_rows=0 _seen_summary=0 _line _tag _val

  while IFS= read -r _line; do
    case "$_state" in
      hdr)
        if [[ "$_line" == "---BODY---" ]]; then
          (( _seen_schema == 1 && _seen_tree == 1 && _seen_paths == 1 )) || return 1
          [[ "$_r_schema" == "$_SC_SCHEMA" && "$_r_tree" == "$_tree" && "$_r_paths" == "$_paths" ]] || return 1
          _state="body"
        else
          case "$_line" in
            *$'\t'*)
              _tag="${_line%%$'\t'*}"
              _val="${_line#*$'\t'}"
              ;;
            *) return 1 ;;
          esac
          case "$_tag" in
            schema) (( _seen_schema == 0 )) || return 1; _r_schema="$_val"; _seen_schema=1 ;;
            tree)   (( _seen_tree == 0 ))   || return 1; _r_tree="$_val";   _seen_tree=1 ;;
            paths)  (( _seen_paths == 0 ))  || return 1; _r_paths="$_val";  _seen_paths=1 ;;
            *)      return 1 ;;
          esac
        fi
        ;;
      body)
        if [[ "$_line" == "---END-BODY---" ]]; then
          (( _seen_summary == 1 && _body_rows > 0 )) || return 1
          _state="post_body"
        else
          case "$_line" in
            AFFECTED_SELECTED$'\t'*)
              (( _seen_summary == 0 )) || return 1
              _body_rows=$(( _body_rows + 1 ))
              ;;
            "AFFECTED_SUMMARY "*" fallback=none")
              (( _seen_summary == 0 && _body_rows > 0 )) || return 1
              _seen_summary=1
              ;;
            *) return 1 ;;
          esac
        fi
        ;;
      post_body)
        case "$_line" in
          sum$'\t'*)
            _r_sum="${_line#*$'\t'}"
            [[ -n "$_r_sum" ]] || return 1
            _state="post_sum"
            ;;
          *) return 1 ;;
        esac
        ;;
      post_sum)
        [[ "$_line" == "end" ]] || return 1
        _state="done"
        ;;
      done)
        [[ -z "$_line" ]] || return 1
        ;;
    esac
  done < "$_rec"

  [[ "$_state" == "done" && -n "$_r_sum" ]] || return 1

  local _computed=""
  _computed="$(awk 'index($0, "sum\t") == 1 {exit} {print}' "$_rec" 2>/dev/null | cksum 2>/dev/null)" || _computed=""
  [[ -n "$_computed" && "$_computed" == "$_r_sum" ]] || return 1

  awk '/^---BODY---$/ {p=1; next} /^---END-BODY---$/ {exit} p {print}' "$_rec"
  return 0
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
    printf 'SELECTION_CACHE\tstate=off\treason=disabled\n' >&2
    return 1
  fi

  if [[ "${TEST_GROUP:-all}" != "all" ]] || (( ${_PRINT_AFFECTED:-0} != 0 || ${_FULL_GATE:-0} != 0 )); then
    printf 'SELECTION_CACHE\tstate=on\tresult=skip\treason=mode\n' >&2
    return 1
  fi

  if [[ "${_AFF_SCOPE:-branch}" != "branch" ]]; then
    printf 'SELECTION_CACHE\tstate=on\tresult=skip\treason=scope\n' >&2
    return 1
  fi

  if [[ -n "${CI:-}" || -n "${VITEST_SHARD:-}" || "${SOLEUR_INCIDENT_SKIP:-0}" == "1" ]]; then
    printf 'SELECTION_CACHE\tstate=on\tresult=skip\treason=env\n' >&2
    return 1
  fi

  if [[ -n "${_aff_fallback:-}" ]]; then
    printf 'SELECTION_CACHE\tstate=on\tresult=skip\treason=fallback\n' >&2
    return 1
  fi

  case "${_PRINT_PATHS:-}" in
    ""|*$'\t'*|*$'\n'*)
      printf 'SELECTION_CACHE\tstate=on\tresult=skip\treason=paths-unsafe\n' >&2
      return 1
      ;;
  esac

  local _r=""
  _r="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_COMMON_DIR \
        -u GIT_OBJECT_DIRECTORY -u GIT_ALTERNATE_OBJECT_DIRECTORIES \
        -u GIT_CONFIG -u GIT_CONFIG_COUNT -u GIT_CONFIG_PARAMETERS \
        -u GIT_EXTERNAL_DIFF -u GIT_DIFF_OPTS \
        git rev-parse --show-toplevel 2>/dev/null)" || _r=""
  if [[ -z "$_r" || ! -d "$_r" || ! "$PWD" -ef "$_r" ]]; then
    printf 'SELECTION_CACHE\tstate=on\tresult=skip\treason=not-repo-root\n' >&2
    return 1
  fi
  _SC_ROOT="$_r"

  if [[ -z "${SOLEUR_SELECTION_CACHE_DIR:-}" ]]; then
    if [[ -z "${_SC_RUNNER:-}" ]] \
       || [[ ! "$_SC_RUNNER" -ef "$_SC_ROOT/scripts/test-all.sh" ]] \
       || [[ ! "${BASH_SOURCE[0]}" -ef "$_SC_ROOT/scripts/lib/test-selection-cache.sh" ]]; then
      printf 'SELECTION_CACHE\tstate=on\tresult=skip\treason=non-canonical-runner\n' >&2
      return 1
    fi
  fi

  if ! _sc_is_clean; then
    printf 'SELECTION_CACHE\tstate=on\tresult=skip\treason=dirty-tree\n' >&2
    return 1
  fi

  local _tree=""
  _tree="$(_sc_tree_oid)" || _tree=""
  if [[ -z "$_tree" ]]; then
    printf 'SELECTION_CACHE\tstate=on\tresult=skip\treason=no-tree\n' >&2
    return 1
  fi
  _SC_TREE="$_tree"

  if ! _sc_resolve_dir; then
    printf 'SELECTION_CACHE\tstate=on\tresult=skip\treason=no-cache-dir\n' >&2
    return 1
  fi

  local _key=""
  _key="$(_sc_key "$_SC_TREE" "$_PRINT_PATHS")" || _key=""
  case "$_key" in
    ""|*[!0-9a-f]*) _key="" ;;
  esac
  if [[ -z "$_key" ]] || (( ${#_key} < 40 )); then
    printf 'SELECTION_CACHE\tstate=on\tresult=skip\treason=no-key\n' >&2
    return 1
  fi
  _SC_KEY="$_key"

  if _sc_lookup "$_SC_KEY" "$_SC_TREE" "$_PRINT_PATHS"; then
    printf 'SELECTION_CACHE\tstate=on\tresult=hit\tkey=%s\ttree=%s\n' "${_SC_KEY:0:12}" "$_SC_TREE" >&2
    return 0
  fi

  _SC_PENDING_STORE=1
  return 1
}

# Store the completed clean, non-fallback selection rows from in-memory `_aff_*` arrays.
# Zero mktemp; atomic dot-prefixed temp file + pre-commit TOCTOU re-verification.
_sc_store() {
  (( ${_SC_PENDING_STORE:-0} == 1 )) || return 0
  _SC_PENDING_STORE=0

  local _k12="${_SC_KEY:0:12}"
  if (( ${_aff_ready:-0} != 1 )) || [[ -n "${_aff_fallback:-}" ]] || (( ${_aff_cmd_records:-0} <= 0 )); then
    printf 'SELECTION_CACHE\tstate=on\tresult=miss\tstored=0\treason=not-ready\tkey=%s\ttree=%s\n' "$_k12" "$_SC_TREE" >&2
    return 0
  fi

  if ! _sc_ensure_dir; then
    printf 'SELECTION_CACHE\tstate=on\tresult=miss\tstored=0\treason=unwritable\tkey=%s\ttree=%s\n' "$_k12" "$_SC_TREE" >&2
    return 0
  fi

  local _rec="$_SC_DIR/$_SC_KEY.sel"
  local _tmp="$_SC_DIR/.$_SC_KEY.tmp.$$"
  local _i _rows=0

  {
    printf 'schema\t%s\n' "$_SC_SCHEMA"
    printf 'tree\t%s\n' "$_SC_TREE"
    printf 'paths\t%s\n' "$_PRINT_PATHS"
    printf '%s\n' '---BODY---'
    for (( _i=1; _i<=${_aff_ordinal:-0}; _i++ )); do
      [[ -n "${_aff_sel[$_i]:-}" ]] || continue
      printf 'AFFECTED_SELECTED\t%s\t%s\t%s\t%s\n' \
        "${_aff_label[$_i]:-}" "${_aff_sel[$_i]}" \
        "${_aff_cls[$_i]:-}" "${_aff_edges[$_i]:-}"
      _rows=$(( _rows + 1 ))
    done
    printf 'AFFECTED_SUMMARY selected=%d of=%d always_on=%d edge=%d fallback=none\n' \
      "${_aff_selected:-0}" "${_aff_cmd_records:-0}" "${_aff_n_always:-0}" "${_aff_n_edge:-0}"
    printf '%s\n' '---END-BODY---'
  } > "$_tmp" 2>/dev/null || {
    rm -f "$_tmp" 2>/dev/null || true
    _sc_note "record write failed"
    printf 'SELECTION_CACHE\tstate=on\tresult=miss\tstored=0\treason=write-failed\tkey=%s\ttree=%s\n' "$_k12" "$_SC_TREE" >&2
    return 0
  }

  local _sum=""
  _sum="$(cksum < "$_tmp" 2>/dev/null)" || _sum=""
  if [[ -z "$_sum" ]]; then
    rm -f "$_tmp" 2>/dev/null || true
    printf 'SELECTION_CACHE\tstate=on\tresult=miss\tstored=0\treason=cksum-failed\tkey=%s\ttree=%s\n' "$_k12" "$_SC_TREE" >&2
    return 0
  fi

  if ! printf 'sum\t%s\nend\n' "$_sum" >> "$_tmp" 2>/dev/null; then
    rm -f "$_tmp" 2>/dev/null || true
    _sc_note "record trailer write failed"
    printf 'SELECTION_CACHE\tstate=on\tresult=miss\tstored=0\treason=write-failed\tkey=%s\ttree=%s\n' "$_k12" "$_SC_TREE" >&2
    return 0
  fi
  chmod 600 "$_tmp" 2>/dev/null || true

  # Mid-flight TOCTOU check: tree must still be clean and at the exact same HEAD^{tree}.
  local _now_tree=""
  _now_tree="$(_sc_tree_oid)" || _now_tree=""
  if ! _sc_is_clean || [[ "$_now_tree" != "$_SC_TREE" ]]; then
    rm -f "$_tmp" 2>/dev/null || true
    printf 'SELECTION_CACHE\tstate=on\tresult=miss\tstored=0\treason=toctou\tkey=%s\ttree=%s\n' "$_k12" "$_SC_TREE" >&2
    return 0
  fi

  if [[ -L "$_rec" ]]; then
    rm -f "$_rec" 2>/dev/null || true
  fi
  if ! mv "$_tmp" "$_rec" 2>/dev/null; then
    rm -f "$_tmp" 2>/dev/null || true
    _sc_note "record commit failed"
    printf 'SELECTION_CACHE\tstate=on\tresult=miss\tstored=0\treason=commit-failed\tkey=%s\ttree=%s\n' "$_k12" "$_SC_TREE" >&2
    return 0
  fi

  if (( _SC_PRUNED == 0 )) && [[ "${_SC_DIR##*/}" == "$_SC_SCHEMA" ]]; then
    _SC_PRUNED=1
    find "$_SC_DIR" -maxdepth 1 -type f \( -name '*.sel' -mtime +7 -o -name '.*.tmp.*' -mtime +0 \) -delete 2>/dev/null || true
  fi

  printf 'SELECTION_CACHE\tstate=on\tresult=miss\tstored=1\tkey=%s\ttree=%s\n' "$_k12" "$_SC_TREE" >&2
  return 0
}
