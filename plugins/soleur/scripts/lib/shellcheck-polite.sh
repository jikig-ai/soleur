#!/usr/bin/env bash
# Shared polite host-locked ShellCheck wrapper (ADR-178, ADR-324, #13636).
# Dual-mode:
#   1. Sourced by review-scan-gate.sh for separate lock acquisition/release around bounded scans.
#   2. Executed directly by actionlint (-shellcheck=...) and shell test suites, acquiring the
#      machine-wide per-UID flock and exec-ing shellcheck under nice -n 19 and ionice -t -c3.
# Bash 3.2-safe, zero eval (ADR-156), set -u safe when sourced.

if [[ "${BASH_SOURCE[0]}" != "$0" && "${_SOLEUR_SHELLCHECK_POLITE_LOADED:-}" == "1" ]]; then
  return 0
fi
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  _SOLEUR_SHELLCHECK_POLITE_LOADED=1
fi

_SP_LOCK_HELD=0
_SP_FD_OPEN=0
_SP_WAIT_PID=""
_SP_LAST_WAIT_S=300
_SP_POLITE_PREFIX=()

shellcheck_polite_build_prefix() {
  local nice_bin ionice_bin
  _SP_POLITE_PREFIX=()
  nice_bin="$(type -P nice 2>/dev/null || true)"
  if [ -n "$nice_bin" ]; then
    _SP_POLITE_PREFIX+=("$nice_bin" -n 19)
  fi
  ionice_bin="$(type -P ionice 2>/dev/null || true)"
  if [ -n "$ionice_bin" ]; then
    _SP_POLITE_PREFIX+=("$ionice_bin" -t -c3)
  fi
  return 0
}

shellcheck_polite_lock_release() {
  if [ "${_SP_FD_OPEN:-0}" -eq 1 ] || [ "${_SP_LOCK_HELD:-0}" -eq 1 ]; then
    # Braced so stderr redirection does not persist on the shell.
    { exec 9>&-; } 2>/dev/null || true
    _SP_FD_OPEN=0
    _SP_LOCK_HELD=0
  fi
  return 0
}

shellcheck_polite_cleanup() {
  if [ -n "${_SP_WAIT_PID:-}" ]; then
    builtin kill -TERM "$_SP_WAIT_PID" 2>/dev/null || true
    wait "$_SP_WAIT_PID" 2>/dev/null || true
    _SP_WAIT_PID=""
  fi
  shellcheck_polite_lock_release
  return 0
}

shellcheck_polite_lock_acquire() {
  if [ "${_SP_LOCK_HELD:-0}" -eq 1 ]; then
    return 0
  fi

  local flock_bin uid_val lock_dir mkdir_bin find_bin find_rc py_bin loose lock_file wait_s to_bin rc
  flock_bin="$(type -P flock 2>/dev/null || true)"
  if [ -z "$flock_bin" ]; then
    return 0
  fi

  uid_val="${UID:-}"
  if [ -z "$uid_val" ]; then
    uid_val="$(id -u 2>/dev/null || echo 0)"
  fi
  lock_dir="${SOLEUR_SHELLCHECK_LOCK_DIR:-/tmp/soleur-shellcheck-${uid_val}}"

  # Strip trailing slashes before [ -L ] so a trailing slash cannot bypass symlink detection.
  while [[ "$lock_dir" == */ && "$lock_dir" != "/" ]]; do
    lock_dir="${lock_dir%/}"
  done
  case "$lock_dir" in
    "")
      printf 'shellcheck-polite: unsafe lock path, running unlocked\n' >&2
      return 0
      ;;
    /*) ;;
    *) lock_dir="./$lock_dir" ;;
  esac

  if [ -L "$lock_dir" ]; then
    printf 'shellcheck-polite: unsafe lock path, running unlocked\n' >&2
    return 0
  fi

  if [ ! -e "$lock_dir" ]; then
    mkdir_bin="$(type -P mkdir 2>/dev/null || true)"
    if [ -z "$mkdir_bin" ] || ! ( umask 077; "$mkdir_bin" -p -- "$lock_dir" ) 2>/dev/null; then
      printf 'shellcheck-polite: unsafe lock path, running unlocked\n' >&2
      return 0
    fi
  fi

  if [ -L "$lock_dir" ] || [ ! -d "$lock_dir" ] || [ ! -O "$lock_dir" ] || [ ! -w "$lock_dir" ]; then
    printf 'shellcheck-polite: unsafe lock path, running unlocked\n' >&2
    return 0
  fi

  find_bin="$(type -P find 2>/dev/null || true)"
  if [ -n "$find_bin" ]; then
    find_rc=0
    loose="$("$find_bin" "$lock_dir" -maxdepth 0 \( -perm -020 -o -perm -002 \) 2>/dev/null)" || find_rc=$?
    if [ "$find_rc" -ne 0 ] || [ -n "$loose" ]; then
      printf 'shellcheck-polite: unsafe lock path, running unlocked\n' >&2
      return 0
    fi
  else
    py_bin="$(type -P python3 2>/dev/null || true)"
    if [ -n "$py_bin" ]; then
      if ! "$py_bin" -I -c 'import os,stat,sys; st=os.lstat(sys.argv[1]); sys.exit(0 if (stat.S_ISDIR(st.st_mode) and not stat.S_ISLNK(st.st_mode) and st.st_uid==os.geteuid() and (st.st_mode & 0o022)==0) else 1)' "$lock_dir" 2>/dev/null; then
        printf 'shellcheck-polite: unsafe lock path, running unlocked\n' >&2
        return 0
      fi
    else
      printf 'shellcheck-polite: unsafe lock path, running unlocked\n' >&2
      return 0
    fi
  fi

  lock_file="$lock_dir/shellcheck.lock"
  if [ -L "$lock_file" ] || { [ -e "$lock_file" ] && [ ! -f "$lock_file" ]; }; then
    printf 'shellcheck-polite: unsafe lock path, running unlocked\n' >&2
    return 0
  fi

  # Braced so stderr redirection does not persist on the shell.
  if ! { exec 9>>"$lock_file"; } 2>/dev/null; then
    printf 'shellcheck-polite: unsafe lock path, running unlocked\n' >&2
    return 0
  fi
  _SP_FD_OPEN=1

  wait_s="${SOLEUR_SHELLCHECK_LOCK_WAIT_S:-300}"
  if [[ ! "$wait_s" =~ ^[0-9]+$ ]]; then
    wait_s=300
  fi
  wait_s=$(( 10#$wait_s ))
  _SP_LAST_WAIT_S="$wait_s"

  # Wrap flock -w in timeout -k 5s (#7697: blocked SIGALRM hangs bare flock -w) and wait
  # asynchronously so SIGTERM/SIGINT traps fire immediately instead of deferring.
  to_bin="$(type -P timeout 2>/dev/null || type -P gtimeout 2>/dev/null || true)"
  if [ -n "$to_bin" ]; then
    "$to_bin" -k 5s "$(( wait_s + 15 ))s" "$flock_bin" -E 75 -w "$wait_s" -x 9 &
  else
    "$flock_bin" -E 75 -w "$wait_s" -x 9 &
  fi
  _SP_WAIT_PID=$!
  rc=0
  wait "$_SP_WAIT_PID" || rc=$?
  _SP_WAIT_PID=""

  if [ "$rc" -eq 0 ]; then
    _SP_LOCK_HELD=1
    return 0
  fi

  shellcheck_polite_lock_release
  return 124
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -uo pipefail

  SHELLCHECK_BIN=""
  while IFS= read -r _sp_cand; do
    if [ -n "$_sp_cand" ] && [ -x "$_sp_cand" ] && [ ! "$_sp_cand" -ef "${BASH_SOURCE[0]}" ]; then
      SHELLCHECK_BIN="$_sp_cand"
      break
    fi
  done < <(type -aP shellcheck 2>/dev/null || true)

  if [ -z "$SHELLCHECK_BIN" ]; then
    printf 'shellcheck-polite: shellcheck not found on PATH\n' >&2
    exit 127
  fi

  trap 'shellcheck_polite_cleanup' EXIT
  trap 'shellcheck_polite_cleanup; exit 130' INT
  trap 'shellcheck_polite_cleanup; exit 143' TERM

  _sp_acq_rc=0
  shellcheck_polite_lock_acquire || _sp_acq_rc=$?
  if [ "$_sp_acq_rc" -eq 124 ]; then
    printf 'shellcheck-polite: timed out waiting for host shellcheck lock after %ss\n' "$_SP_LAST_WAIT_S" >&2
    exit 124
  fi

  shellcheck_polite_build_prefix
  exec ${_SP_POLITE_PREFIX[@]+"${_SP_POLITE_PREFIX[@]}"} "$SHELLCHECK_BIN" ${1+"$@"}
fi
