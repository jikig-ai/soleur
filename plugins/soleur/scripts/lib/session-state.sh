#!/usr/bin/env bash
# Soleur session state: cross-session locks + leases + headless visibility.
#
# Designed for N parallel CC sessions (foreground or `claude --bg`). Pays the
# 2026-04-21 concurrency bill so worktree reaping, fetch races, and merge-main
# collisions become safe side-effects.
#
# Plan: knowledge-base/project/plans/2026-05-12-feat-bg-readiness-concurrency-hardening-plan.md
# Canonical flock idiom: the `flock -w 5` append block in agent-token-tee.sh
# (search that file for `Append under flock`). Cited by content, not by line
# number: the previous `:160-170` range pointed at the jq_fail block, and a
# repo-relative line citation is unresolvable from the plugin cache anyway —
# which is the class of defect this file's relocation exists to fix.
# Location: ships INSIDE the plugin (ADR-178, #7409) so a marketplace install
# resolves it; .claude/hooks/** consumers reach in from the repo side.

# Guard against double-source within a single shell.
if [[ "${_SOLEUR_SESSION_STATE_LOADED:-}" == "1" ]]; then
  return 0 2>/dev/null || true
fi
_SOLEUR_SESSION_STATE_LOADED=1

# The state root used when there is no repository. No hook reads it, so
# record_hold refuses to write there. _session_state_root prints the same path as
# a literal (the fixture scanner reads its emit): change both together.
readonly _SOLEUR_ORPHAN_ROOT=/tmp/soleur-session-state-orphan

# Kill switch (matches SOLEUR_DISABLE_* idiom). When set to 1, every function
# in this module short-circuits to a no-op so operators can disable the lock
# layer in emergencies without surgery.
_session_state_disabled() {
  [[ "${SOLEUR_DISABLE_SESSION_STATE:-}" == "1" ]]
}

# Path resolution. Tests override via SOLEUR_SESSION_STATE_ROOT; production
# anchors to git-common-dir so all worktrees of one repo share state.
_session_state_root() {
  if [[ -n "${SOLEUR_SESSION_STATE_ROOT:-}" ]]; then
    printf '%s\n' "$SOLEUR_SESSION_STATE_ROOT"
    return 0
  fi
  local common
  common=$(git rev-parse --git-common-dir 2>/dev/null) || {
    # The same literal as _SOLEUR_ORPHAN_ROOT above (record_hold compares against that constant): change both together.
    printf '/tmp/soleur-session-state-orphan\n'
    return 0
  }
  # Canonicalize per existing idiom.
  ( cd -P "$common" 2>/dev/null && printf '%s/soleur-session-state\n' "$(pwd -P)" )
}

# Initialize state dirs (idempotent). Called at module load and on demand.
_session_state_init_dirs() {
  local root
  root=$(_session_state_root)
  LOCK_DIR="$root/locks"
  LEASE_DIR="$root/leases"
  LOG_DIR="$root/logs"
  HOLD_DIR="$root/holds"
  mkdir -p "$LOCK_DIR" "$LEASE_DIR" "$LOG_DIR" "$HOLD_DIR" 2>/dev/null || true
}

# Hard-fail predicate. flock from util-linux is required. macOS polyfill
# deferred per plan §Risks #1.
_session_state_require_flock() {
  if ! command -v flock >/dev/null 2>&1; then
    echo "session-state: flock(1) not found. Soleur requires util-linux flock for cross-session locking." >&2
    echo "  macOS: brew install util-linux && add \$(brew --prefix util-linux)/sbin to PATH" >&2
    return 99
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Locks
# ---------------------------------------------------------------------------
#
# Lock state is stashed in module-level associative-style vars. Because flock
# fd 9 must remain open for the lifetime of the critical section, we open it
# inline and stash the FD on a per-name basis so release_lock can close it.
# Bash does not let us programmatically open a numbered FD other than 9 in a
# portable way, so we serialize lock acquisitions in-process and hold fd 9
# for the duration. Callers that need nested locks open them in the natural
# (acquire-A, acquire-B, release-B, release-A) order.

# Per-name FD tracking. bash auto-assigns FDs via `exec {fd}>>file` which
# lets us hold multiple advisory locks (different files) at once. flock
# semantics are inode-bound, so cross-shell mutual exclusion is still
# correct against the same lock_file.
declare -gA _SESSION_LOCK_FDS 2>/dev/null || true
declare -gA _SESSION_LOCK_FILES 2>/dev/null || true
declare -gA _SESSION_LOCK_ACQUIRED 2>/dev/null || true
# Stash the started_at this shell wrote into each lease so `release_lease`
# can verify "I'm the recorded owner" before deleting. Closes the PID-reuse
# window where a new shell inheriting our pid would otherwise release.
declare -gA _LEASE_ACQUIRED_STARTED_AT 2>/dev/null || true

_acquire_lock_impl() {
  local name="$1"
  local timeout_s="${2:-30}"
  local mode="${3:-x}"  # x | s

  _session_state_disabled && return 0

  _session_state_require_flock || return 99
  _session_state_init_dirs

  # Idempotent: already held by this shell.
  if [[ -n "${_SESSION_LOCK_FDS[$name]:-}" ]]; then
    return 0
  fi

  # The name reaches two filesystem paths (.lock and .holder) — constrain it
  # before either is formed (the charset also rules out `/` traversal).
  [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || return 99

  local lock_file="$LOCK_DIR/$name.lock"
  # A non-regular lock path (fifo, dir) blocks in open(2) BEFORE the bounded
  # flock below is ever exec'd — the exec boundary cannot cover a wait that
  # precedes it. A symlink is refused outright: dangling, `exec {fd}>>` would
  # create the linked-to path; resolved, the named lock would alias a foreign
  # inode — both plantable on the cross-user /tmp orphan-fallback LOCK_DIR.
  [[ -L "$lock_file" ]] && return 99
  [[ -e "$lock_file" && ! -f "$lock_file" ]] && return 99
  local fd
  exec {fd}>>"$lock_file" || return 99

  local flag="-x"
  [[ "$mode" == "s" ]] && flag="-s"

  # #7697: bound the wait at the EXEC boundary, not only inside flock. flock's
  # own -w expiry is delivered via SIGALRM; a caller that inherited that
  # signal as BLOCKED (an outer process sigprocmask'd it before exec —
  # measured: `flock -w 3` still waiting at 6 s, a live holder then kept the
  # repo-wide lock for 4.6 days) defeats it silently. `timeout -k` wraps the
  # flock call: its deadline does not depend on this process's signal mask,
  # and the trailing SIGKILL needs no cooperation at all. The flock CHILD
  # shares this shell's fd, and flock(2) attaches to the open file
  # description — an acquisition lands on our fd even though flock ran in a
  # child, and a timeout kill releases nothing we hold.
  local _to_cmd="" _slack="${SOLEUR_LOCK_BOUND_SLACK_S:-60}"
  [[ "$_slack" =~ ^[0-9]+$ ]] || _slack=60
  # timeout_s reaches $(( )) arithmetic AND `flock -w` — a non-digit value is
  # an arithmetic name under `set -u` (unbound abort) or a silent 0 bound;
  # normalize like test-contention's tc_acquire does for its copy.
  [[ "$timeout_s" =~ ^[0-9]+$ ]] || timeout_s=30
  if command -v timeout >/dev/null 2>&1; then _to_cmd=timeout
  elif command -v gtimeout >/dev/null 2>&1; then _to_cmd=gtimeout; fi

  local _flock_rc=0
  if [[ -n "$_to_cmd" ]]; then
    # Outer bound = declared wait + slack; a normal -w expiry arrives first as
    # flock's own rc=1, so rc=124 from timeout means the inner expiry never
    # fired — the #7697 blocked-mask case. 137 is the same event one rung
    # later: timeout had to deliver the -k SIGKILL.
    "$_to_cmd" -k 5 "$(( timeout_s + _slack ))" flock -w "$timeout_s" "$flag" "$fd" || _flock_rc=$?
    if [[ "$_flock_rc" == "124" || "$_flock_rc" == "137" ]]; then
      echo "[contention] LOCK_BOUND_FORCED: '$name' — flock -w ${timeout_s}s never returned; the exec-boundary bound fired at ${timeout_s}s+${_slack}s. A blocked signal mask (SIGALRM) defeats flock's own expiry — proceeding contended." >&2
      _flock_rc=1
    fi
  else
    [[ -z "${_SESSION_LOCK_BOUND_NOTED:-}" ]] && {
      _SESSION_LOCK_BOUND_NOTED=1
      echo "[note] session-state: timeout(1) absent — lock waits bounded only by flock -w (a blocked SIGALRM mask can still defeat it; #7697)" >&2
    }
    flock -w "$timeout_s" "$flag" "$fd" || _flock_rc=$?
  fi
  if [[ "$_flock_rc" != "0" ]]; then
    eval "exec ${fd}>&-" 2>/dev/null || true
    return 99
  fi

  _SESSION_LOCK_FDS[$name]="$fd"
  _SESSION_LOCK_FILES[$name]="$lock_file"
  _SESSION_LOCK_ACQUIRED[$name]="${EPOCHSECONDS:-0}"

  # Advisory holder marker (#7697): waiters' heartbeats read this to tell a
  # progressing holder from a wedged one. The reader treats a torn or absent
  # file as holder=unreadable/none, never an error. Written via mktemp+mv:
  # a plain `>` follows a planted symlink — and on the /tmp orphan-fallback
  # LOCK_DIR a predictable name is cross-user plantable — and is non-atomic.
  # Shared (-s) holders have no single holder identity, so they mint none.
  if [[ "$mode" != "s" ]]; then
    local _hf_tmp
    # lint-trap-ownership: ok sourced library — an EXIT trap would clobber the consumer's; every path removes _hf_tmp and the SIGKILL-window residual is one ~150B file
    _hf_tmp=$(mktemp "$LOCK_DIR/.holder.XXXXXXXX" 2>/dev/null) && {
      {
        printf 'pid=%s\n' "$$"
        printf 'ppid=%s\n' "$PPID"
        printf 'acquired_epoch=%s\n' "${_SESSION_LOCK_ACQUIRED[$name]}"
        printf 'progress_epoch=%s\n' "${_SESSION_LOCK_ACQUIRED[$name]}"
      } > "$_hf_tmp" 2>/dev/null \
        && mv -f "$_hf_tmp" "$LOCK_DIR/$name.holder" 2>/dev/null
    } || true
    [[ -n "${_hf_tmp:-}" && -e "$_hf_tmp" ]] && rm -f "$_hf_tmp" 2>/dev/null || true
  fi
  return 0
}

acquire_lock() {
  _acquire_lock_impl "$1" "${2:-30}" "x"
}

acquire_lock_shared() {
  _acquire_lock_impl "$1" "${2:-30}" "s"
}

release_lock() {
  local name="$1"
  _session_state_disabled && return 0
  local fd="${_SESSION_LOCK_FDS[$name]:-}"
  [[ -z "$fd" ]] && return 0
  local lock_file="${_SESSION_LOCK_FILES[$name]:-}"
  # The advisory holder marker (#7697) dies BEFORE our hold does: removing
  # it while the fd is still open is provably removing OUR marker — after
  # the close, a queued successor could already have minted its own and we
  # would unlink that instead, leaving its hold markerless until release.
  [[ -n "$lock_file" ]] && rm -f "${lock_file%.lock}.holder" 2>/dev/null || true
  eval "exec ${fd}>&-" 2>/dev/null || true
  unset "_SESSION_LOCK_FDS[$name]"
  unset "_SESSION_LOCK_ACQUIRED[$name]"
  unset "_SESSION_LOCK_FILES[$name]"
  return 0
}

# stamp_lock_holder <name> [key=value ...] — refresh the holder marker's
# progress_epoch and set progress fields, in place. Call sites are the
# consumers' own progress points (test-all stamps once per suite boundary).
# NEVER mints: a marker is born at acquire and dies at release — stamping a
# lock this shell does not hold would fabricate holder identity, so it is a
# silent no-op. All failures are silent too: the marker is advisory.
stamp_lock_holder() {
  # Guard BEFORE shift: a zero-arg call must be a silent no-op (the marker is
  # advisory), and a bare `shift` with no args aborts a `set -e` caller.
  [[ -n "${1:-}" ]] || return 0
  local name="$1"
  shift
  _session_state_disabled && return 0
  [[ -n "${_SESSION_LOCK_FDS[$name]:-}" ]] || return 0
  [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || return 0
  local hf="$LOCK_DIR/$name.holder"
  # Regular-file + not-a-link: a planted symlink must not be stamped through
  # (the mint is mktemp+mv for the same reason), and anything that is not a
  # marker we minted is left alone.
  [[ -f "$hf" && ! -L "$hf" ]] || return 0
  local _hf_tmp
  # lint-trap-ownership: ok sourced library — same as the mint above; every path removes _hf_tmp, SIGKILL-window residual is a single file
  _hf_tmp=$(mktemp "$LOCK_DIR/.holder.XXXXXXXX" 2>/dev/null) || return 0
  {
    printf 'pid=%s\n' "$$"
    printf 'ppid=%s\n' "$PPID"
    printf 'acquired_epoch=%s\n' "${_SESSION_LOCK_ACQUIRED[$name]:-}"
    printf 'progress_epoch=%s\n' "${EPOCHSECONDS:-0}"
    local kv
    for kv in "$@"; do printf '%s\n' "${kv//$'\n'/ }"; done
  } > "$_hf_tmp" 2>/dev/null && mv -f "$_hf_tmp" "$hf" 2>/dev/null || true
  [[ -e "$_hf_tmp" ]] && rm -f "$_hf_tmp" 2>/dev/null || true
  return 0
}

# with_lock <name> <timeout_s> -- <command> [args...]
#
# CLI-friendly wrapper for SKILL.md callers. Each `bash session-state.sh
# acquire_lock` invocation is a separate process whose fd 9 closes on exit,
# so the standalone acquire/release pattern doesn't serialize anything when
# invoked separately. This wrapper acquires the lock and runs the command
# in the same shell so the lock outlives the critical section.
#
# Returns the command's exit code on success, 99 on lock-acquire timeout.
with_lock() {
  local name="$1"; shift
  local timeout_s="$1"; shift
  if [[ "$1" == "--" ]]; then shift; fi
  if ! acquire_lock "$name" "$timeout_s"; then
    headless_or_stderr warn "lock '$name' contended after ${timeout_s}s; aborting"
    return 99
  fi
  local rc=0
  "$@" || rc=$?
  release_lock "$name"
  return "$rc"
}

# ---------------------------------------------------------------------------
# Leases (durable, key=value, atomic-write)
# ---------------------------------------------------------------------------

# Validate that a worktree name is safe for filesystem-path interpolation.
# Rejects `..`, slashes, and any character outside [A-Za-z0-9._-]. Required
# because the CLI shim at the bottom of this file accepts arbitrary worktree
# names from operator/agent input; in-shell callers pass `$(basename "$PWD")`
# which is also safe but worth defense-in-depth.
_validate_worktree_name() {
  local n="$1"
  [[ "$n" =~ ^[A-Za-z0-9._-]+$ ]] || return 1
  [[ "$n" == "." || "$n" == ".." ]] && return 1
  return 0
}

_lease_file() {
  _session_state_init_dirs
  if ! _validate_worktree_name "$1"; then
    headless_or_stderr warn "invalid worktree name for lease: $1"
    return 1
  fi
  printf '%s/%s.lease\n' "$LEASE_DIR" "$1"
}

_lease_read_field() {
  local lease_file="$1"
  local key="$2"
  [[ -f "$lease_file" ]] || return 1
  # Simple key=value extractor. Values do not contain `=`.
  grep "^${key}=" "$lease_file" 2>/dev/null | head -1 | cut -d= -f2-
}

# The parameter is named `worktree`, and since #8400 that name is narrower than the KEY
# SPACE. `cleanup_merged_worktrees` consults `is_lease_active` twice per candidate: once on
# `_safe_worktree_name "$branch"` and once on `basename "$worktree_path"`. Those coincide for
# the standard producer, but the branch-keyed probe is the one that runs for a MERGED BRANCH
# WITH NO WORKTREE — the cohort every worktree-path-gated guard used to skip. So a key here is
# an opaque reservation name that a caller chooses, not an assertion that a directory exists;
# `_validate_worktree_name` is what bounds it, and nothing in this file should start deriving
# it from the filesystem.
acquire_lease() {
  local worktree="$1"
  local skill="${2:-unknown}"
  local expected_duration_min="${3:-240}"

  _session_state_disabled && return 0
  _session_state_init_dirs

  local lease_file
  lease_file=$(_lease_file "$worktree") || return 1
  # Sanitize skill/duration on write so `_lease_read_field` (grep+cut) sees
  # safe values. `=` and newline would corrupt the key=value parser; today
  # only `=` is plausible (operator-supplied SOLEUR_SKILL_NAME), but the
  # guard is cheap defense-in-depth and matches the documented invariant.
  skill=$(printf '%s' "$skill" | tr -d '=\n')
  if ! [[ "$expected_duration_min" =~ ^[0-9]+$ ]]; then
    expected_duration_min=240
  fi

  local tmp
  # Surfaced by #7409, PRE-EXISTING and deliberately left as-is. Moving this file
  # made it a "new entrant" for lint-trap-tempfile-ownership rule (c), which is
  # scoped to files changed vs the merge base — the pre-existing population is
  # fenced by the high-water instead. So the finding is new; the code is not.
  #
  # The remedy rule (c) proposes — "add a single owning trap ... EXIT" — is
  # ACTIVELY HARMFUL in this file specifically, for the reason recorded at
  # `_register_lease_release_trap` below: EXIT is deliberately excluded there
  # because `create_worktree` acquires the lease and registers its trap IN THE
  # SAME shell that then exits normally on success, so an armed EXIT trap fired
  # on that success and released the lease immediately. That is what made the
  # lease layer unreachable in production. Arming one here to satisfy a linter
  # would re-introduce it.
  #
  # The residual, stated honestly rather than waved away: `sweep_orphan_leases`
  # globs `*.lease`, so a leaked `*.lease.XXXXXX` does NOT match it and nothing
  # else reaps it. A SIGKILL (or power loss) in the window between this mktemp
  # and the `mv` below — one `date` subshell and one heredoc write — therefore
  # strands a single ~150-byte file in the repo's own scratch dir, permanently.
  # Bounded and non-destructive, but not zero.
  #
  # An earlier draft of this comment said INT/TERM/HUP were "already covered by
  # the multi-signal trap; only SIGKILL reaches this window." Both halves were
  # false. `_register_lease_release_trap` is invoked by the CALLER, after this
  # function has already returned, and only in trap mode — so during the window
  # below no trap is armed at all. And even when one is, its body releases
  # `<name>.lease`; it has never known anything about `<name>.lease.XXXXXX`. So
  # ANY signal strands the file, and Ctrl-C during `create` is a routine
  # operator action, which makes the accumulation rate higher than "power loss"
  # implies. Still bounded, still non-destructive; just not as rare as claimed.
  # lint-trap-ownership: ok  an EXIT trap is documented-harmful here (see _register_lease_release_trap) — it would re-arm the release-on-success bug; residual is one ~150B stranded file per SIGKILL in a two-statement window
  tmp=$(mktemp "${lease_file}.XXXXXX") || return 1

  local started_at
  started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)

  cat > "$tmp" <<EOF
pid=$$
ppid=$PPID
skill=$skill
started_at=$started_at
expected_duration_min=$expected_duration_min
hostname=$HOSTNAME
EOF
  # Atomic rename on same filesystem.
  #
  # CHECKED, and that is load-bearing. Every caller is the left side of an
  # `acquire_lease ... || warn` list, which suspends errexit for the whole call,
  # so an unchecked `mv` here meant ENOSPC / EROFS / EACCES returned SUCCESS
  # with no lease on disk: the caller believed it was protected, the `|| warn`
  # arm never fired, and cleanup-merged later found no file and reaped. That is
  # a fail-open on an irreversible path (worktree + local branch + remote branch
  # + the PR), reached without anything anywhere reporting a problem.
  #
  # Clean up the temp on failure too — sweep_orphan_leases globs `*.lease` and
  # would never collect a stranded `*.lease.XXXXXX`.
  if ! mv "$tmp" "$lease_file"; then
    rm -f "$tmp"
    return 1
  fi
  _LEASE_ACQUIRED_STARTED_AT[$worktree]="$started_at"
  return 0
}

release_lease() {
  local worktree="$1"
  _session_state_disabled && return 0
  local lease_file
  lease_file=$(_lease_file "$worktree") || return 0
  [[ -f "$lease_file" ]] || return 0

  # Flohr rule: only release the lease if THIS shell is the recorded owner.
  # Compares pid + hostname + started_at — the started_at field protects
  # against PID-reuse after a crash (new shell inherits the dead shell's
  # numeric pid; without started_at it would release someone else's lease).
  local lease_pid lease_host lease_started
  lease_pid=$(_lease_read_field "$lease_file" pid)
  lease_host=$(_lease_read_field "$lease_file" hostname)
  lease_started=$(_lease_read_field "$lease_file" started_at)
  # Same host is a hard requirement: a shared LEASE_DIR can carry other machines'
  # leases and this process cannot reason about their liveness at all.
  [[ "$lease_host" == "$HOSTNAME" ]] || return 0
  [[ -n "$lease_started" ]] || return 0

  # TWO owners can release, and the second one is why this function used to do
  # NOTHING. Measured before this change: the DOCUMENTED call —
  #   bash <plugin-root>/scripts/lib/session-state.sh release_lease "$(basename "$PWD")"
  # which both one-shot and work tell you to run at the end — returned rc=0 and
  # deleted no file, because a fresh process has a different `$$` and an empty
  # `_LEASE_ACQUIRED_STARTED_AT`, so the in-process conjunction could never
  # match. It reported success while leaking the lease. That is not a stricter
  # guard; it is an unreachable one.
  #
  #   in-process  — pid == $$ AND the started_at we recorded at acquire time.
  #                 This is the trap path, and started_at still guards PID reuse.
  #   post-exit   — the recorded pid is DEAD. The session that held it is gone,
  #                 so releasing is correct and is what the CLI call needs.
  #
  # A lease held by a DIFFERENT, still-LIVE process on this host matches neither
  # arm and is refused — which is the property the original guard was reaching
  # for and is the only one worth keeping.
  local owner=""
  if [[ "$lease_pid" == "$$" ]] \
     && [[ -n "${_LEASE_ACQUIRED_STARTED_AT[$worktree]:-}" ]] \
     && [[ "$lease_started" == "${_LEASE_ACQUIRED_STARTED_AT[$worktree]}" ]]; then
    owner="in-process"
  elif [[ -n "$lease_pid" ]] && ! kill -0 "$lease_pid" 2>/dev/null; then
    owner="post-exit"
  fi

  if [[ -n "$owner" ]]; then
    rm -f "$lease_file"
    unset "_LEASE_ACQUIRED_STARTED_AT[$worktree]"
  fi
  return 0
}

# Returns 0 (active) iff hostname matches and age is inside the window computed
# by _lease_window_seconds (declared duration, clamped to [4h, 24h]). PID
# liveness is deliberately NOT required — see the note in is_lease_active.
# How long a lease is honoured, in seconds, from a raw expected_duration_min
# field. ONE definition, because is_lease_active and sweep_orphan_leases must
# agree exactly — and when this logic was duplicated they did not:
#
#   * FLOOR 4h  — a short declared duration should not make a lease reapable
#                 while the session is plainly still working.
#   * CEILING 24h — the field is operator-supplied via SOLEUR_EXPECTED_DURATION_MIN
#                 and validated only as "digits". Unbounded, a typo (240000 for
#                 240) silently disables cleanup-merged for MONTHS: the lease
#                 reads ACTIVE forever and, in the cleanup path, nothing else
#                 reaps it. Pinning the ceiling to the same 24h as the mtime
#                 sweep is what makes "the 24h sweep is the backstop" TRUE
#                 rather than merely claimed. Measured before the clamp: a
#                 20-day-old lease with expected_duration_min=525600 read ACTIVE.
#   * NON-NUMERIC -> 240 (the documented default), never bare arithmetic. Under
#                 `set -u`, `$(( abc * 60 ))` treats `abc` as an unset variable
#                 name and ERRORS; is_lease_active is called from inside an `if`,
#                 so `set -e` is suspended and that error was read as "no active
#                 lease" — i.e. a fresh lease with one corrupt field became
#                 REAPABLE. Fail closed on corrupt input, never open.
_lease_window_seconds() {  # $1 raw expected_duration_min
  local mins="${1:-}"
  [[ "$mins" =~ ^[0-9]+$ ]] || mins=240
  # `10#` forces base 10. WITHOUT it this fails OPEN, which is the whole class
  # this function exists to close: `^[0-9]+$` ACCEPTS a leading zero, bash reads
  # a leading-zero token as OCTAL, and 8/9 are not octal digits — so `08`/`09`/
  # `090` pass validation and then ERROR in the arithmetic. `cap` is never
  # assigned, the function prints nothing, and both callers read an empty window:
  # `(( age < "" ))` is false (INACTIVE -> reapable) and `(( age >= "" ))` is
  # true (the sweep deletes it). Measured on a 0-second-old lease: INACTIVE and
  # SWEPT in the same pass — #5454's exact signature through a different door.
  # `0700` does not error and is worse for being quiet: octal 448 min, not 700.
  # T12 missed this because `abc` is REJECTED by the regex; the escaping input
  # is one the regex ACCEPTS. Pinned by T12's `090` case.
  local cap=$(( 10#$mins * 60 ))
  (( cap < 14400 )) && cap=14400
  (( cap > 86400 )) && cap=86400
  printf '%s\n' "$cap"
}

is_lease_active() {
  local worktree="$1"
  _session_state_disabled && return 1
  local lease_file
  lease_file=$(_lease_file "$worktree")
  [[ -f "$lease_file" ]] || return 1

  local lease_pid lease_host lease_started lease_expected
  lease_pid=$(_lease_read_field "$lease_file" pid)
  lease_host=$(_lease_read_field "$lease_file" hostname)
  lease_started=$(_lease_read_field "$lease_file" started_at)
  lease_expected=$(_lease_read_field "$lease_file" expected_duration_min)

  [[ -n "$lease_pid" ]] || return 1
  [[ "$lease_host" == "$HOSTNAME" ]] || return 1

  # NO `kill -0 "$lease_pid" || return 1` HERE — that line reaped two live
  # worktrees on 2026-08-06 (#5454), and it could never have worked.
  #
  # `acquire_lease` records `pid=$$`, and every DOCUMENTED entry point is a
  # short-lived process:
  #
  #     bash <plugin-root>/scripts/lib/session-state.sh acquire_lease <worktree>
  #     bash .../worktree-manager.sh --yes create <branch>
  #
  # so `$$` is a bash that exits within milliseconds of writing the file.
  # A pid-liveness gate therefore reported INACTIVE for every CLI-acquired
  # lease the instant it was taken — the file existed, carried its full
  # remaining duration, and protected nothing. cleanup-merged then removed
  # the worktree, deleted the branch locally AND on origin, and closed the PR.
  #
  # A lease is a TIME-BOXED RESERVATION; the age cap below is the authority.
  # PID liveness is only an optimisation for releasing early, and a session
  # that finishes cleanly calls `release_lease` (which still verifies pid +
  # hostname + started_at before releasing). The cost of this change is that
  # a CRASHED session holds its worktree until the window closes, bounded by
  # max(expected_duration, 4h) here and by the 24h mtime sweep below. That is
  # the correct direction to fail: a worktree kept slightly too long is
  # recoverable, a worktree reaped mid-run is not.
  #
  # The bound is the window computed by _lease_window_seconds, which is CLAMPED
  # to 24h. Do not restate it as "and the 24h mtime sweep backstops this" without
  # checking: an earlier draft of this comment said exactly that and it was FALSE
  # in the path that matters — sweep_orphan_leases was reachable only from the
  # `feature|feat` subcommand (create_for_feature), never from `create` and
  # never from cleanup_merged_worktrees. (This sentence said "the `create`
  # subcommand" until PR #7373; it was wrong in the same direction as the
  # _register_lease_release_trap comment below — both assumed `create` did
  # lease-work it did not do. As of PR #7373 `create` does sweep and acquire, so
  # the corrected statement describes the pre-#5454 world.) That is now also
  # wired (worktree-manager.sh calls the sweep at the top of cleanup), but the
  # clamp is what makes the bound hold regardless.
  #
  # Pinned by T9/T9b (a dead acquirer stays active + unswept inside the
  # window) and T10 (an expired lease is still inactive, so this is not an
  # immortality bug) in session-state.test.sh.

  # Age cap: see _lease_window_seconds. Computed there, not inline, because
  # sweep_orphan_leases needs the IDENTICAL number and two copies already
  # drifted once (one validated the field, one did not — the unvalidated copy
  # fail-OPENED under `set -u`, which on this path means "reap it").
  local cap
  cap=$(_lease_window_seconds "$lease_expected")

  # Anchor started_at to the strict ISO-8601-Z format we always write
  # ourselves (date -u +%Y-%m-%dT%H:%M:%SZ). A malformed or natural-language
  # value (e.g., "next year") fed to `date -d` would otherwise resolve to a
  # future epoch — combined with the clock-skew "fresh" branch below that
  # turns into a forever-active lease and a permanent reap block.
  if [[ ! "$lease_started" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then
    # Malformed or missing — treat as inactive; let sweep_orphan_leases
    # reap by mtime instead of forever-blocking cleanup-merged.
    return 1
  fi
  local started_epoch now_epoch age
  started_epoch=$(date -d "$lease_started" +%s 2>/dev/null || echo "")
  now_epoch=$(date +%s)
  if [[ -z "$started_epoch" ]]; then
    return 1
  fi
  age=$(( now_epoch - started_epoch ))
  # Negative age = clock skew or future-stamped lease. Treat as inactive
  # (not forever-fresh) to avoid the DoS vector.
  if (( age < 0 )); then
    return 1
  fi
  (( age < cap )) && return 0
  return 1
}

# Sweep orphan leases. Deletes on: mtime > 24h, OR (pid dead AND same host AND
# past its own window). The pid-dead arm is deliberately NOT sufficient on its
# own — see is_lease_active for why a dead pid is not orphan evidence here.
sweep_orphan_leases() {
  _session_state_disabled && return 0
  _session_state_init_dirs

  local now_epoch
  now_epoch=$(date +%s)
  local f mtime age lease_pid
  shopt -s nullglob
  for f in "$LEASE_DIR"/*.lease; do
    mtime=$(stat -c %Y "$f" 2>/dev/null || echo 0)
    age=$(( now_epoch - mtime ))
    if (( age > 86400 )); then
      rm -f "$f"
      continue
    fi
    lease_pid=$(_lease_read_field "$f" pid) || true
    if [[ -n "$lease_pid" ]] && ! kill -0 "$lease_pid" 2>/dev/null; then
      # Dead PID — but only sweep if same hostname (don't reap remote-host
      # leases that share the LEASE_DIR via shared filesystem).
      local lease_host
      lease_host=$(_lease_read_field "$f" hostname) || true
      if [[ "$lease_host" == "$HOSTNAME" ]]; then
        # ...AND only once the lease is past its own window. A dead pid alone
        # is NOT orphan evidence: `acquire_lease` records `pid=$$`, which for
        # every documented CLI entry point belongs to a process that exits
        # immediately (see the long note in is_lease_active). Sweeping on a
        # dead pid alone deleted the lease file BEFORE worktree-manager
        # consulted is_lease_active — so the downstream check found no file
        # and the reap proceeded. That is #5454, twice, on 2026-08-06.
        #
        # is_lease_active is the single source of truth for "still held";
        # the 24h mtime cap above remains the backstop for a truly abandoned
        # file. Pinned by T9b.
        # `|| true` on every field read: `_lease_read_field` returns 1 for a
        # missing field AND for a file that has vanished since the glob, and a
        # sibling releasing its lease mid-sweep is an ordinary race, not an
        # error. Bare assignments here abort the caller under `set -e` — and the
        # caller is cleanup-merged, so the blast radius is every maintenance
        # step after it. An empty value is handled below; a dead caller is not.
        local lease_started lease_expected lease_cap started_epoch lease_age
        lease_started=$(_lease_read_field "$f" started_at) || true
        lease_expected=$(_lease_read_field "$f" expected_duration_min) || true
        # Same window as is_lease_active, from the same function — these two
        # MUST agree, and when the arithmetic was duplicated here they did not.
        lease_cap=$(_lease_window_seconds "$lease_expected")
        started_epoch=""
        if [[ "$lease_started" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then
          started_epoch=$(date -d "$lease_started" +%s 2>/dev/null || echo "")
        fi
        if [[ -z "$started_epoch" ]]; then
          # Unparseable started_at: fall back to mtime, which the 24h cap
          # above already governs. Leave it for that cap rather than guessing.
          continue
        fi
        lease_age=$(( now_epoch - started_epoch ))
        if (( lease_age >= lease_cap )); then
          rm -f "$f"
        fi
      fi
    fi
  done
  shopt -u nullglob
  return 0
}

# Multi-signal trap helper. Body is unset-variable safe via local set +u.
_register_lease_release_trap() {
  local worktree="$1"
  # NOT `EXIT` — that is what made the lease layer unreachable in production.
  #
  # `create_worktree` acquires the lease and registers this trap IN THE SAME
  # PROCESS (as of PR #7373 — before that it did NEITHER; only `create_for_feature`
  # acquired, and `create` is what the pipeline invokes), and that process exits
  # normally on success. With EXIT armed, the trap fired on that success and
  # deleted the lease before the caller had even printed its path.
  #
  # Measured: the leases directory is EMPTY the instant
  # `worktree-manager.sh --yes create` returns. That measurement was real, but
  # it had TWO independent causes and this comment originally named only one:
  #
  #   1. EXIT released whatever was acquired (fixed by the signal list below).
  #   2. `create` never acquired anything in the first place (fixed separately
  #      by adding this block to `create_worktree`).
  #
  # Fixing the trap alone left the pipeline path dark — the empty directory
  # looked identical under both causes, which is exactly how cause 2 survived
  # the fix for cause 1. So a worktree made the DOCUMENTED way (what one-shot
  # and work both invoke) carried no lease at all, and `is_lease_active`
  # returned at its `[[ -f "$lease_file" ]]` guard — every protection below that
  # line was dead code for the path that matters.
  #
  # Normal process exit is not session end. That is this change's whole thesis,
  # applied to the write side: the CLI process is short-lived BY DESIGN, and the
  # session it acquired for outlives it by hours.
  #
  # The abnormal signals stay: those do mean the holder died, and releasing then
  # is correct. Clean release is the caller's explicit `release_lease` (now
  # reachable post-exit — see the owner arms there), plus the window as backstop.
  # shellcheck disable=SC2064
  trap "_lease_release_safe '$worktree'" INT TERM HUP
}

_lease_release_safe() {
  # Unset-var safe — traps fire in odd scopes.
  set +u
  local worktree="${1:-}"
  [[ -n "$worktree" ]] || return 0
  release_lease "$worktree" 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# Session-hold record (#13602 plan items 10/11; ADR-342). One file per branch:
#   $(git rev-parse --git-common-dir)/soleur-session-state/holds/<branch, / -> ->.hold
# holding one `Operator-authorizes: ...` line (ship/references/operator-holds.md
# grammar), `branch=<full branch>` and `recorded_at=<UTC ISO-8601>`. `a/b` and `a-b`
# share a file name, so every reader compares the stored `branch=` exactly. In THIS
# repository .claude/hooks/pre-merge-rebase.sh refuses a merge or ready of the held
# branch unless the owner's latest message is a go holding nothing but that exact
# command; elsewhere the record is advisory. A pre-merge mistake guard; scope and
# residuals in ADR-342.
#
# None of the hold functions honours the SOLEUR_DISABLE_SESSION_STATE kill switch: a
# disabled layer must not silently drop, hide or keep a hold (the lease lesson,
# where acquire_lease returns 0 and writes nothing when disabled).
#
#   record_hold <branch> <text>  0 written and read back whole; 2 bad args (empty
#                                branch, a key outside [A-Za-z0-9._-], empty or
#                                multi-line text) or no repository (the orphan root
#                                no hook reads); 3 key collision (prints
#                                SOLEUR_SESSION_HOLD_KEY_COLLISION branch=<new> existing=<old>);
#                                1 the write or its read-back failed (prints
#                                SOLEUR_SESSION_HOLD_WRITE_FAILED), incl. a concurrent writer winning.
#   read_hold <branch>           0 and prints the Operator-authorizes line when a record
#                                exists for exactly <branch>; 1 none; 2 a record file
#                                exists but cannot be read or has no Operator-authorizes line.
#   hold_path <branch>           prints the record's path, whether or not it exists.
#   clear_hold <branch>          0 removed, or no record for <branch> (gh not called);
#                                4 refused (prints SOLEUR_SESSION_HOLD_CLEAR_REFUSED
#                                branch=<b> state=<s> file=<path>[ next=owner-removes-by-hand|owner-deletes-remote-branch-then-retry]).
#                                It clears when `gh pr view <branch>` reads MERGED with
#                                mergedAt at or after the record's recorded_at, or CLOSED
#                                (never merged) with closedAt at or after recorded_at AND the
#                                head branch gone from origin (`git ls-remote --exit-code`
#                                rc 2), since a closed PR with its branch can be reopened.
#                                No clock tolerance: a reused branch name's earlier PR must
#                                not lift a newer hold. A record with no recorded_at predates
#                                the field: the time check is skipped. next=owner-removes-by-hand
#                                marks a refusal that no go or retry can lift; next=owner-deletes-remote-branch-then-retry marks a closed PR whose
#                                branch still exists: the OWNER deletes it (an agent must not delete the owner's branch).
# ---------------------------------------------------------------------------
_hold_file() {  # <branch> -> path; 1 when the branch cannot be a key
  local branch="$1" key
  [[ -n "$branch" ]] || return 1
  key="${branch//\//-}"
  _validate_worktree_name "$key" || return 1
  _session_state_init_dirs
  printf '%s/%s.hold\n' "$HOLD_DIR" "$key"
}

record_hold() {
  local branch="${1:-}" text="${2:-}" file existing tmp
  if [[ -z "$text" || "$text" == *$'\n'* || "$text" == *$'\r'* ]]; then
    echo "session-state: record_hold needs one non-empty line of hold text" >&2
    return 2
  fi
  file=$(_hold_file "$branch") || {
    echo "session-state: record_hold: branch '$branch' cannot be a hold key" >&2
    return 2
  }
  [[ "$text" == Operator-authorizes:* ]] || text="Operator-authorizes: $text"
  if [[ -f "$file" ]]; then
    existing=$(grep -m1 '^branch=' "$file" 2>/dev/null | cut -d= -f2-)
    if [[ "$existing" != "$branch" ]]; then
      echo "SOLEUR_SESSION_HOLD_KEY_COLLISION branch=$branch existing=${existing:-unreadable}"
      return 3
    fi
  fi
  local root body
  root=$(_session_state_root)
  if [[ -z "${SOLEUR_SESSION_STATE_ROOT:-}" && "$root" == "$_SOLEUR_ORPHAN_ROOT" ]]; then
    echo "session-state: record_hold: not in a git repository; no hook would read this record" >&2
    return 2
  fi
  body=$(printf '%s\nbranch=%s\nrecorded_at=%s' "$text" "$branch" "$(date -u +%Y-%m-%dT%H:%M:%SZ)")
  # mktemp in the same directory, so the rename is atomic and a reader sees the old file or the new one.
  tmp=$(mktemp "$file.XXXXXX" 2>/dev/null) || tmp=""  # lint-trap-ownership: ok — a sourced library must not own the caller's EXIT trap; removed on every failure path, renamed on success; a kill leaves one <name>.hold.XXXXXX file that no *.hold glob reads
  if [[ -z "$tmp" ]] || ! printf '%s\n' "$body" > "$tmp" 2>/dev/null || ! mv -f "$tmp" "$file" 2>/dev/null; then
    [[ -z "$tmp" ]] || rm -f "$tmp" 2>/dev/null
  fi
  # Read back the WHOLE record: a stale older record, or a concurrent writer that won the rename, is a failure.
  if [[ "$(cat "$file" 2>/dev/null)" != "$body" ]]; then
    echo "SOLEUR_SESSION_HOLD_WRITE_FAILED branch=$branch file=$file"
    return 1
  fi
  return 0
}

hold_path() {
  _hold_file "${1:-}"
}

read_hold() {
  local branch="${1:-}" file stored line
  file=$(_hold_file "$branch") || return 1
  [[ -e "$file" ]] || return 1
  [[ -r "$file" ]] || return 2
  stored=$(grep -m1 '^branch=' "$file" 2>/dev/null | cut -d= -f2-)
  [[ "$stored" == "$branch" ]] || return 1
  line=$(grep -m1 '^Operator-authorizes:' "$file" 2>/dev/null) || return 2
  printf '%s\n' "$line"
  return 0
}

# <pr json> <recorded_at> <field>: 0 when the PR's <field> time is at or after recorded_at.
# An empty recorded_at (a record older than the field) skips the check.
_hold_event_after() {
  [[ -z "$2" ]] && return 0
  jq -e --arg r "$2" --arg f "$3" '(.[$f] | fromdateiso8601) >= ($r | fromdateiso8601)' <<<"$1" >/dev/null 2>&1
}

clear_hold() {
  local branch="${1:-}" file rc=0 state="" next=""
  file=$(_hold_file "$branch") || return 0
  read_hold "$branch" >/dev/null || rc=$?
  [[ "$rc" == 1 ]] && return 0
  local to=()
  if command -v timeout >/dev/null 2>&1; then to=(timeout -k 2 20)
  elif command -v gtimeout >/dev/null 2>&1; then to=(gtimeout -k 2 20); fi
  local rec_at json ok="" lsrc=0
  rec_at=$(grep -m1 '^recorded_at=' "$file" 2>/dev/null | cut -d= -f2-)
  json=$(${to[@]+"${to[@]}"} gh pr view "$branch" --json state,mergedAt,closedAt 2>/dev/null) || json=""
  state=$(jq -r '.state // "" | strings' <<<"$json" 2>/dev/null | tr -cd 'A-Z_' | head -c 32)
  if [[ "$state" == "MERGED" ]]; then
    if _hold_event_after "$json" "$rec_at" mergedAt; then ok=1; else state="MERGED-before-hold"; next="owner-removes-by-hand"; fi
  elif [[ "$state" == "CLOSED" ]]; then
    if ! jq -e '.mergedAt == null' <<<"$json" >/dev/null 2>&1 || ! _hold_event_after "$json" "$rec_at" closedAt; then
      state="CLOSED-before-hold"; next="owner-removes-by-hand"
    else
      ${to[@]+"${to[@]}"} git ls-remote --exit-code --heads origin "refs/heads/$branch" >/dev/null 2>&1 || lsrc=$?
      if [[ "$lsrc" == 2 ]]; then ok=1
      elif [[ "$lsrc" == 0 ]]; then state="CLOSED-branch-on-remote"; next="owner-deletes-remote-branch-then-retry"
      else state="CLOSED-remote-unknown"; fi
    fi
  fi
  if [[ -z "$ok" ]]; then
    echo "SOLEUR_SESSION_HOLD_CLEAR_REFUSED branch=$branch state=${state:-unknown} file=$file${next:+ next=$next}"
    return 4
  fi
  rm -f "$file"
  return 0
}

# ---------------------------------------------------------------------------
# Headless visibility helper (sub-PR 2 will reuse this).
# ---------------------------------------------------------------------------
# If fd 2 is not a TTY AND CLAUDECODE is set (we are running under `claude --bg`
# or another headless harness), append a single timestamped line to
# $LOG_DIR/$PPID.log. Otherwise echo to stderr. POSIX-atomic append for lines
# < 4KB.
headless_or_stderr() {
  local level="${1:-warn}"
  local msg="${2:-}"
  _session_state_disabled && { echo "[$level] $msg" >&2; return 0; }

  local hook="${SOLEUR_HOOK_NAME:-$(basename "${BASH_SOURCE[1]:-${BASH_SOURCE[0]}}" .sh)}"

  if [[ ! -t 2 ]] && [[ -n "${CLAUDECODE:-}" ]]; then
    _session_state_init_dirs
    local ts
    ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    printf '[%s] [%s] [%s] %s\n' "$ts" "$level" "$hook" "$msg" >> "$LOG_DIR/${PPID}.log"
  else
    echo "[$level] $msg" >&2
  fi
  return 0
}

# Initialize state dirs once at source-time so consumers can rely on LOG_DIR
# and friends being readable.
_session_state_init_dirs

# Allow `bash session-state.sh <fn> <args>` as a CLI shim (used by SKILL.md
# Phase Exit hooks and ad-hoc operator invocations).
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  fn="${1:-}"
  shift || true
  case "$fn" in
    acquire_lock|release_lock|acquire_lock_shared|acquire_lease|release_lease|is_lease_active|sweep_orphan_leases|headless_or_stderr|with_lock|record_hold|read_hold|hold_path|clear_hold)
      "$fn" "$@"
      ;;
    "")
      echo "usage: $0 <function> [args...]" >&2
      exit 2
      ;;
    *)
      echo "session-state: unknown function: $fn" >&2
      exit 2
      ;;
  esac
fi
