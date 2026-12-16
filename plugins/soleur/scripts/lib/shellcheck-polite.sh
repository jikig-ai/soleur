#!/usr/bin/env bash
# Shared polite host-locked ShellCheck wrapper (ADR-178, ADR-324, #13636).
# Dual-mode:
#   1. Sourced by review-scan-gate.sh for separate lock acquisition/release around bounded scans.
#   2. Executed directly by actionlint (-shellcheck=...) and shell test suites, acquiring the
#      machine-wide per-UID flock and exec-ing shellcheck under nice -n 19 and ionice -t -c3.
# Bash 3.2-safe, zero eval (ADR-156), set -u safe when sourced.

if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  if [[ "${_SOLEUR_SHELLCHECK_POLITE_LOADED:-}" == "$$" \
     && "$(declare -p _SOLEUR_SHELLCHECK_POLITE_LOADED 2>/dev/null || true)" != "declare -x "* ]]; then
    return 0
  fi
  unset _SOLEUR_SHELLCHECK_POLITE_LOADED
  _SOLEUR_SHELLCHECK_POLITE_LOADED="$$"
  declare +x _SOLEUR_SHELLCHECK_POLITE_LOADED 2>/dev/null || true
fi

_SP_LOCK_HELD=0
_SP_FD_OPEN=0
_SP_WAIT_PID=""
_SP_LAST_WAIT_S=300
_SP_POLITE_PREFIX=()
_SP_SELF="${BASH_SOURCE[0]}"

shellcheck_polite_resolve_bin() {
  local cand
  while IFS= read -r cand; do
    if [ -n "$cand" ] && [ -x "$cand" ] && [ ! "$cand" -ef "$_SP_SELF" ]; then
      printf '%s\n' "$cand"
      return 0
    fi
  done < <(type -aP shellcheck 2>/dev/null || true)
  return 1
}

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
  if [ "${_SP_FD_OPEN:-0}" -eq 1 ]; then
    # Braced so stderr redirection does not persist on the shell.
    { exec 9>&-; } 2>/dev/null || true
    _SP_FD_OPEN=0
  fi
  _SP_LOCK_HELD=0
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

# Validate lock_dir (owned, non-symlink, mode 0700 / no group-or-other access bits) and lock_file
# (non-symlink, owned regular file) and open FD 9. Returns 0 on success, 1 on any safety failure.
_sp_open_lock_fd() {
  local uid_val lock_dir mkdir_bin find_bin find_rc py_bin loose lock_file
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
    ""|"/") return 1 ;;
    /*) ;;
    *) lock_dir="./$lock_dir" ;;
  esac

  if [ -L "$lock_dir" ]; then
    return 1
  fi

  if [ ! -e "$lock_dir" ]; then
    mkdir_bin="$(type -P mkdir 2>/dev/null || true)"
    if [ -z "$mkdir_bin" ] || ! ( umask 077; "$mkdir_bin" -p -- "$lock_dir" ) 2>/dev/null; then
      return 1
    fi
  fi

  if [ -L "$lock_dir" ] || [ ! -d "$lock_dir" ] || [ ! -O "$lock_dir" ] || [ ! -w "$lock_dir" ]; then
    return 1
  fi

  # Reject any group or other access bits (0o077): flock(2) LOCK_EX succeeds on an O_RDONLY FD,
  # so a 0755 dir lets another local user open shellcheck.lock read-only and DoS all scans.
  find_bin="$(type -P find 2>/dev/null || true)"
  if [ -n "$find_bin" ]; then
    find_rc=0
    loose="$("$find_bin" "$lock_dir" -maxdepth 0 \( -perm -040 -o -perm -020 -o -perm -010 -o -perm -004 -o -perm -002 -o -perm -001 \) 2>/dev/null)" || find_rc=$?
    if [ "$find_rc" -ne 0 ] || [ -n "$loose" ]; then
      return 1
    fi
  else
    py_bin="$(type -P python3 2>/dev/null || true)"
    if [ -n "$py_bin" ]; then
      if ! "$py_bin" -I -c 'import os,stat,sys; st=os.lstat(sys.argv[1]); sys.exit(0 if (stat.S_ISDIR(st.st_mode) and st.st_uid==os.geteuid() and (st.st_mode & 0o077)==0) else 1)' "$lock_dir" 2>/dev/null; then
        return 1
      fi
    else
      return 1
    fi
  fi

  lock_file="$lock_dir/shellcheck.lock"
  if [ -L "$lock_file" ] || { [ -e "$lock_file" ] && { [ ! -f "$lock_file" ] || [ ! -O "$lock_file" ]; }; }; then
    return 1
  fi

  local old_umask
  old_umask="$(umask)"
  umask 077
  # Braced so stderr redirection does not persist on the shell; umask 077 creates lock_file 0600 atomically.
  if ! { exec 9>>"$lock_file"; } 2>/dev/null; then
    umask "$old_umask"
    return 1
  fi
  umask "$old_umask"
  _SP_FD_OPEN=1
  return 0
}

shellcheck_polite_lock_acquire() {
  if [ "${_SP_LOCK_HELD:-0}" -eq 1 ]; then
    return 0
  fi

  local flock_bin wait_s to_bin rc
  flock_bin="$(type -P flock 2>/dev/null || true)"
  if [ -z "$flock_bin" ]; then
    return 0
  fi

  if ! _sp_open_lock_fd; then
    printf 'shellcheck-polite: unsafe lock path, running unlocked\n' >&2
    return 0
  fi

  wait_s="${SOLEUR_SHELLCHECK_LOCK_WAIT_S:-300}"
  # Cap at 86400s (and reject oversized digit strings) so wait_s + 15 never overflows int64.
  if [[ ! "$wait_s" =~ ^[0-9]{1,6}$ ]]; then
    wait_s=300
  else
    wait_s=$(( 10#$wait_s ))
    if [ "$wait_s" -gt 86400 ]; then
      wait_s=86400
    fi
  fi
  _SP_LAST_WAIT_S="$wait_s"

  # Fast path: non-blocking acquire avoids spawning timeout/subshell when uncontended and
  # never relies on SIGALRM (#7697). Falls through to bounded blocking wait only on conflict (75).
  rc=0
  "$flock_bin" -E 75 -n -x 9 2>/dev/null || rc=$?
  if [ "$rc" -eq 0 ]; then
    _SP_LOCK_HELD=1
    return 0
  fi
  if [ "$rc" -ne 75 ]; then
    shellcheck_polite_lock_release
    printf 'shellcheck-polite: flock failed (rc=%s), running unlocked\n' "$rc" >&2
    return 0
  fi
  if [ "$wait_s" -eq 0 ]; then
    shellcheck_polite_lock_release
    return 124
  fi

  # Wrap flock -w in timeout -k 5s with a bounded grace above wait_s (#7697: blocked SIGALRM hangs
  # bare flock -w on util-linux <= 2.39; timeout terminates wedged flock deterministically)
  # and wait asynchronously so SIGTERM/SIGINT traps fire immediately instead of deferring.
  local slack_s="${SOLEUR_SHELLCHECK_LOCK_SLACK_S:-15}"
  if [[ ! "$slack_s" =~ ^[0-9]{1,4}$ ]]; then
    slack_s=15
  else
    slack_s=$(( 10#$slack_s ))
    if [ "$slack_s" -gt 300 ]; then
      slack_s=300
    fi
  fi
  to_bin="$(type -P timeout 2>/dev/null || type -P gtimeout 2>/dev/null || true)"
  if [ -n "$to_bin" ]; then
    "$to_bin" -k 5s "$(( wait_s + slack_s ))s" "$flock_bin" -E 75 -w "$wait_s" -x 9 &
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
  case "$rc" in
    75|124|137) return 124 ;;
    *)
      printf 'shellcheck-polite: flock failed (rc=%s), running unlocked\n' "$rc" >&2
      return 0
      ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -uo pipefail

  SHELLCHECK_BIN=""
  SHELLCHECK_BIN="$(shellcheck_polite_resolve_bin || true)"
  if [ -z "$SHELLCHECK_BIN" ]; then
    printf 'shellcheck-polite: shellcheck not found on PATH\n' >&2
    exit 127
  fi

  # Build prefix before acquiring the host lock so nice/ionice PATH lookups never hold FD 9.
  shellcheck_polite_build_prefix

  trap 'shellcheck_polite_cleanup' EXIT
  trap 'shellcheck_polite_cleanup; exit 130' INT
  trap 'shellcheck_polite_cleanup; exit 143' TERM

  _sp_acq_rc=0
  shellcheck_polite_lock_acquire || _sp_acq_rc=$?
  if [ "$_sp_acq_rc" -eq 124 ]; then
    printf 'shellcheck-polite: timed out waiting for host shellcheck lock after %ss\n' "$_SP_LAST_WAIT_S" >&2
    exit 124
  fi

  exec ${_SP_POLITE_PREFIX[@]+"${_SP_POLITE_PREFIX[@]}"} "$SHELLCHECK_BIN" ${1+"$@"}
fi
