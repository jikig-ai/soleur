#!/usr/bin/env bash
# Tests for plugins/soleur/scripts/lib/session-state.sh.
#
# T1-T8 per plan 2026-05-12-feat-bg-readiness-concurrency-hardening-plan.md.
# Run via:  bash plugins/soleur/test/session-state.test.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELPER="$SCRIPT_DIR/../scripts/lib/session-state.sh"

PASS=0
FAIL=0
fail() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
pass() { echo "  pass: $1"; PASS=$((PASS+1)); }

ROOTS=()
cleanup() {
  for r in "${ROOTS[@]}"; do
    rm -rf "$r" 2>/dev/null || true
  done
}
trap cleanup EXIT

make_root() {
  local dir
  dir="$(mktemp -d)"
  mkdir -p "$dir/locks" "$dir/leases" "$dir/logs"
  echo "$dir"
}

# Isolate state dirs per-test by overriding before sourcing.
# session-state.sh consults SOLEUR_SESSION_STATE_ROOT for tests.
source_helper() {
  local root="$1"
  export SOLEUR_SESSION_STATE_ROOT="$root"
  # shellcheck source=/dev/null
  source "$HELPER"
}

# ------------------------------------------------------------------------
# T1: Three parallel acquire_lock invocations are mutually exclusive
# ------------------------------------------------------------------------
echo "T1: mutual exclusion under contention"
ROOT=$(make_root); ROOTS+=("$ROOT")
TS_FILE="$ROOT/timestamps"
: > "$TS_FILE"

worker() {
  bash -c "
    export SOLEUR_SESSION_STATE_ROOT='$ROOT'
    source '$HELPER'
    if acquire_lock t1 5; then
      printf '%s START\n' \"\$(date +%s%N)\" >> '$TS_FILE'
      sleep 0.2
      printf '%s END\n' \"\$(date +%s%N)\" >> '$TS_FILE'
      release_lock t1
    fi
  "
}

worker & worker & worker &
wait
# Each START must be followed by its END (no interleave); 3 START + 3 END.
starts=$(grep -c START "$TS_FILE" || true)
ends=$(grep -c END "$TS_FILE" || true)
lines=$(wc -l < "$TS_FILE")
ok=1
if [[ "$starts" -ne 3 || "$ends" -ne 3 ]]; then
  fail "T1: expected 3 START + 3 END, got starts=$starts ends=$ends"
  ok=0
fi
# Verify interleave invariant: in order, each START must be immediately followed by END.
awk '{print $2}' "$TS_FILE" | awk '
  /START/ { if (prev=="START") { exit 1 } prev="START"; next }
  /END/ { if (prev!="START") { exit 1 } prev="END"; next }
' || { fail "T1: START/END interleaved — mutual exclusion violated"; ok=0; }
[[ "$ok" == "1" ]] && pass "T1"

# ------------------------------------------------------------------------
# T2: acquire_lock returns 99 within timeout+1s when contended
# ------------------------------------------------------------------------
echo "T2: timeout returns 99"
ROOT=$(make_root); ROOTS+=("$ROOT")
HOLDER_OUT="$ROOT/holder.out"

# Background holder holds for 4s
bash -c "
  export SOLEUR_SESSION_STATE_ROOT='$ROOT'
  source '$HELPER'
  acquire_lock t2 5
  sleep 4
  release_lock t2
" &
HOLDER_PID=$!
sleep 0.3  # let holder acquire

# Contender with 1s timeout
START_S=$(date +%s)
set +e
bash -c "
  export SOLEUR_SESSION_STATE_ROOT='$ROOT'
  source '$HELPER'
  acquire_lock t2 1
  echo \$?
" > "$HOLDER_OUT"
set -e
END_S=$(date +%s)
rc=$(cat "$HOLDER_OUT" | tail -1)

elapsed=$((END_S - START_S))
if [[ "$rc" != "99" ]]; then
  fail "T2: expected rc=99 on timeout, got rc=$rc"
elif (( elapsed > 2 )); then
  fail "T2: contender took ${elapsed}s, expected <=2s"
else
  pass "T2"
fi
wait "$HOLDER_PID" 2>/dev/null || true

# ------------------------------------------------------------------------
# T3: Lease roundtrip
# ------------------------------------------------------------------------
echo "T3: lease acquire/release roundtrip"
ROOT=$(make_root); ROOTS+=("$ROOT")
(
  export SOLEUR_SESSION_STATE_ROOT="$ROOT"
  source "$HELPER"
  acquire_lease test-wt one-shot 240
)
LEASE_FILE="$ROOT/leases/test-wt.lease"
if [[ ! -f "$LEASE_FILE" ]]; then
  fail "T3: lease file not created at $LEASE_FILE"
elif ! grep -q '^pid=' "$LEASE_FILE" || ! grep -q '^skill=one-shot$' "$LEASE_FILE"; then
  fail "T3: lease file missing expected key=value pairs (contents: $(cat "$LEASE_FILE"))"
else
  # Release must remove only when same pid+hostname+started_at.
  # We acquired in a subshell so $$ differs. Test the same-pid path via single shell:
  (
    export SOLEUR_SESSION_STATE_ROOT="$ROOT"
    source "$HELPER"
    acquire_lease test-wt-2 work 240
    release_lease test-wt-2
  )
  if [[ -f "$ROOT/leases/test-wt-2.lease" ]]; then
    fail "T3: release_lease did not remove same-pid lease"
  else
    pass "T3"
  fi
fi

# ------------------------------------------------------------------------
# T4: is_lease_active returns 1 for dead PID
# ------------------------------------------------------------------------
echo "T4: dead-PID lease not active"
ROOT=$(make_root); ROOTS+=("$ROOT")

# Spawn a short-lived process, acquire lease using its PID, kill it, then check.
bash -c "
  export SOLEUR_SESSION_STATE_ROOT='$ROOT'
  source '$HELPER'
  acquire_lease dead-wt one-shot 240
  echo \$\$ > '$ROOT/bg.pid'
  sleep 60
" &
BG_PID=$!
# Wait for lease file
for _ in 1 2 3 4 5 6 7 8 9 10; do
  [[ -f "$ROOT/leases/dead-wt.lease" ]] && break
  sleep 0.1
done
kill -9 "$BG_PID" 2>/dev/null || true
wait "$BG_PID" 2>/dev/null || true

# Now check is_lease_active reports inactive.
set +e
(
  export SOLEUR_SESSION_STATE_ROOT="$ROOT"
  source "$HELPER"
  is_lease_active dead-wt
)
rc=$?
set -e
# CONTRACT CHANGED 2026-08-06 (#5454). This assertion was inverted: it used to
# require INACTIVE for a dead pid, and that requirement is what reaped two live
# worktrees in one afternoon.
#
# The fixture above kills a LONG-RUNNING acquirer, which is the only shape where
# pid-liveness is real orphan evidence. But `is_lease_active` cannot see the
# shape — it sees only "pid is dead", and that is ALSO what every documented CLI
# entry point produces on the happy path, because `acquire_lease` records `pid=$$`
# and those processes exit within milliseconds by design:
#
#     bash <plugin-root>/scripts/lib/session-state.sh acquire_lease <worktree>
#     bash .../worktree-manager.sh --yes create <branch>
#
# One signal, two indistinguishable causes — so the old rule could not be right in
# both. It optimised for the rare case (crash) and mis-served the common one
# (normal CLI exit), which meant NO CLI-acquired lease was ever honoured: the file
# existed, showed four hours remaining, and cleanup-merged removed the worktree,
# deleted the branch local AND remote, and closed the PR anyway.
#
# The window is now the authority. A killed session still holds its worktree until
# its window closes — bounded by max(expected_duration, 4h) and by the 24h mtime
# sweep (T5) — which is the correct direction to fail: a worktree released a little
# late is recoverable; one reaped mid-run is not.
if [[ "$rc" == "0" ]]; then
  pass "T4: a killed acquirer's lease is still honoured INSIDE its window (window is the authority, not pid liveness)"
else
  fail "T4: lease reads inactive purely because its pid is dead — the #5454 reaper is back"
fi

# ------------------------------------------------------------------------
# T5: Orphan sweep — 25h-mtime removed, 1h preserved
# ------------------------------------------------------------------------
echo "T5: orphan sweep removes 25h, preserves 1h"
ROOT=$(make_root); ROOTS+=("$ROOT")
# Create two fake leases, both with our own pid (alive) so PID-liveness doesn't trigger removal.
mkdir -p "$ROOT/leases"
cat > "$ROOT/leases/old.lease" <<EOF
pid=$$
ppid=$PPID
skill=one-shot
started_at=2020-01-01T00:00:00Z
expected_duration_min=60
hostname=$HOSTNAME
EOF
cat > "$ROOT/leases/fresh.lease" <<EOF
pid=$$
ppid=$PPID
skill=one-shot
started_at=2020-01-01T00:00:00Z
expected_duration_min=60
hostname=$HOSTNAME
EOF
touch -d "25 hours ago" "$ROOT/leases/old.lease"
touch -d "1 hour ago" "$ROOT/leases/fresh.lease"

(
  export SOLEUR_SESSION_STATE_ROOT="$ROOT"
  source "$HELPER"
  sweep_orphan_leases
)

if [[ -f "$ROOT/leases/old.lease" ]]; then
  fail "T5: 25h-mtime lease still present"
elif [[ ! -f "$ROOT/leases/fresh.lease" ]]; then
  fail "T5: 1h-mtime lease wrongly removed"
else
  pass "T5"
fi

# ------------------------------------------------------------------------
# T6: Hard-fail when flock missing
# ------------------------------------------------------------------------
echo "T6: hard-fail when flock absent"
ROOT=$(make_root); ROOTS+=("$ROOT")
# Build a sandbox PATH that contains all standard tools EXCEPT flock so
# `command -v flock` returns false but everything else still resolves.
SANDBOX_BIN=$(mktemp -d); ROOTS+=("$SANDBOX_BIN")
for t in bash date mkdir stat rm mv cat basename dirname grep head cut printf sleep ln mktemp git kill touch wc awk tr sh; do
  src=$(command -v "$t" 2>/dev/null || true)
  [[ -n "$src" ]] && ln -s "$src" "$SANDBOX_BIN/$t"
done
# Intentionally omit flock.
set +e
OUT=$(PATH="$SANDBOX_BIN" bash -c "
  export SOLEUR_SESSION_STATE_ROOT='$ROOT'
  source '$HELPER'
  acquire_lock t6 1
" 2>&1)
rc=$?
set -e
if [[ "$rc" != "99" ]]; then
  fail "T6: expected rc=99 when flock missing, got rc=$rc (out: $OUT)"
elif ! grep -qi flock <<<"$OUT"; then
  fail "T6: error message did not mention flock (got: $OUT)"
else
  pass "T6"
fi

# ------------------------------------------------------------------------
# T7: Multi-signal trap releases lease on SIGTERM
# ------------------------------------------------------------------------
echo "T7: multi-signal trap releases lease"
ROOT=$(make_root); ROOTS+=("$ROOT")

bash -c "
  export SOLEUR_SESSION_STATE_ROOT='$ROOT'
  source '$HELPER'
  acquire_lease trap-wt work 240
  _register_lease_release_trap trap-wt
  # sleep&wait so bash itself receives the signal and runs the trap; a
  # foreground 'sleep' would block bash and SIGTERM would skip the trap.
  sleep 30 & wait
" &
TRAP_PID=$!
# Wait for lease file to appear
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  [[ -f "$ROOT/leases/trap-wt.lease" ]] && break
  sleep 0.1
done
if [[ ! -f "$ROOT/leases/trap-wt.lease" ]]; then
  fail "T7: lease file never created"
else
  kill -TERM "$TRAP_PID" 2>/dev/null || true
  # Allow trap to run
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    [[ -f "$ROOT/leases/trap-wt.lease" ]] || break
    sleep 0.1
  done
  if [[ -f "$ROOT/leases/trap-wt.lease" ]]; then
    fail "T7: lease file remained after SIGTERM"
  else
    pass "T7"
  fi
fi
wait "$TRAP_PID" 2>/dev/null || true

# ------------------------------------------------------------------------
# T8: headless_or_stderr branches on TTY + CLAUDECODE
# ------------------------------------------------------------------------
echo "T8: headless_or_stderr branches correctly"
ROOT=$(make_root); ROOTS+=("$ROOT")

# Headless branch: no TTY on fd 2, CLAUDECODE set → write to log file
ERR_OUT="$ROOT/h.err"
bash -c "
  export SOLEUR_SESSION_STATE_ROOT='$ROOT'
  export CLAUDECODE=1
  source '$HELPER'
  headless_or_stderr warn 'headless test message'
" 2>"$ERR_OUT" </dev/null

LOG_GLOB="$ROOT/logs/"*.log
log_match=$(grep -l "headless test message" "$ROOT/logs/"*.log 2>/dev/null || true)
if [[ -z "$log_match" ]]; then
  fail "T8: headless branch did not write to log file under $ROOT/logs/"
elif [[ -s "$ERR_OUT" ]]; then
  fail "T8: headless branch wrote to stderr (expected silent): $(cat "$ERR_OUT")"
else
  pass "T8 (headless branch)"
fi

# Foreground branch: stderr should receive the message when a TTY is present.
# Use `script` to fake a pty on fd 2; capture full pty output via the
# typescript file (NOT a per-call redirect — that would replace the pty
# with a regular file and defeat the test).
if command -v script >/dev/null; then
  TYPESCRIPT="$ROOT/typescript.out"
  script -q -c "
    export SOLEUR_SESSION_STATE_ROOT='$ROOT'
    export CLAUDECODE=1
    source '$HELPER'
    headless_or_stderr warn 'foreground test message'
  " "$TYPESCRIPT" >/dev/null
  if grep -q "foreground test message" "$TYPESCRIPT"; then
    pass "T8 (foreground branch)"
  else
    fail "T8: foreground branch did not write to stderr (typescript: $(cat "$TYPESCRIPT"))"
  fi
else
  echo "  skip: script(1) not available"
fi

# ------------------------------------------------------------------------
# T9: a lease whose ACQUIRING PROCESS HAS EXITED is still active inside its
# expected duration.
#
# This is the defect that reaped two live worktrees on 2026-08-06 (#5454).
# `acquire_lease` records `pid=$$`. The DOCUMENTED entry points are
# short-lived processes:
#
#     bash <plugin-root>/scripts/lib/session-state.sh acquire_lease <worktree>
#     bash .../worktree-manager.sh --yes create <branch>
#
# so `$$` belongs to a bash that exits within milliseconds. `is_lease_active`
# then hit `kill -0 <dead pid> || return 1` and reported INACTIVE, and
# `sweep_orphan_leases` deleted the file outright. Every CLI-acquired lease
# was therefore DEAD ON ARRIVAL: the file existed, carried four hours of
# remaining duration, and protected nothing. cleanup-merged reaped the
# worktree, deleted the branch local AND remote, and closed the PR.
#
# A lease is a TIME-BOXED RESERVATION. PID liveness is an optimisation that
# lets a finished session release early — it is not the authority, and it
# must not be able to expire a lease that is still inside its window.
# ------------------------------------------------------------------------
echo "T9: a lease outlives the process that acquired it (#5454 reaper)"
ROOT=$(make_root); ROOTS+=("$ROOT")
source_helper "$ROOT"

T9_WT="wt-dead-acquirer-$$"
# Acquire from a SEPARATE process which then exits — the real CLI shape.
if bash -c "
  export SOLEUR_SESSION_STATE_ROOT='$ROOT'
  # shellcheck source=/dev/null
  source '$HELPER'
  acquire_lease '$T9_WT' one-shot 240
" >/dev/null 2>&1; then t9_acq_rc=0; else t9_acq_rc=$?; fi

if [[ "$t9_acq_rc" -ne 0 ]]; then
  fail "T9 setup: child could not acquire the lease (rc=$t9_acq_rc)"
elif [[ ! -f "$ROOT/leases/$T9_WT.lease" ]]; then
  fail "T9 setup: no lease file was written"
else
  t9_pid=$(grep '^pid=' "$ROOT/leases/$T9_WT.lease" | cut -d= -f2) || true
  # PRECONDITION, asserted rather than assumed: if the recorded pid were
  # somehow still alive this fixture would exercise the happy path and pass
  # vacuously against the very bug it exists to pin.
  if [[ -z "$t9_pid" ]] || kill -0 "$t9_pid" 2>/dev/null; then
    fail "T9 precondition: recorded pid '$t9_pid' is alive or empty — fixture cannot reach the dead-pid path"
  else
    pass "T9 precondition: the acquiring process has exited (pid $t9_pid is dead)"

    if is_lease_active "$T9_WT"; then
      pass "T9a: a lease whose acquirer exited is ACTIVE inside its duration"
    else
      fail "T9a: lease reads INACTIVE inside its window — cleanup-merged would reap live work"
    fi

    # The sweep must not delete it either: worktree-manager runs
    # sweep_orphan_leases BEFORE it consults is_lease_active, so a sweep that
    # reaps on a dead pid alone defeats the check downstream of it.
    sweep_orphan_leases
    if [[ -f "$ROOT/leases/$T9_WT.lease" ]]; then
      pass "T9b: sweep_orphan_leases preserves a dead-acquirer lease inside its window"
    else
      fail "T9b: sweep_orphan_leases deleted a lease that is still inside its window"
    fi
  fi
fi

# ------------------------------------------------------------------------
# T10: the fix must NOT make leases immortal. A lease past its window is
# still inactive and still sweepable, dead pid or not — otherwise a crashed
# session would block cleanup forever, which is the opposite failure.
# ------------------------------------------------------------------------
echo "T10: an EXPIRED lease is still inactive (the fix is time-boxed, not immortal)"
ROOT=$(make_root); ROOTS+=("$ROOT")
source_helper "$ROOT"

T10_WT="wt-expired-$$"
# started_at well beyond the 4h floor; pid 999999 is not running.
cat > "$ROOT/leases/$T10_WT.lease" <<EOF
pid=999999
ppid=1
skill=one-shot
started_at=$(date -u -d '30 hours ago' +%Y-%m-%dT%H:%M:%SZ)
expected_duration_min=240
hostname=$HOSTNAME
EOF

if is_lease_active "$T10_WT"; then
  fail "T10a: a lease 30h past a 4h window reads ACTIVE — cleanup could never reap"
else
  pass "T10a: a lease past its window is inactive"
fi

# T10b: the sweep must actually DELETE it. Nothing covered this branch before —
# T9b covers preserve-inside-window and T5 returns at the 24h mtime cap before
# ever reaching it, so flipping `>=` to `<` in sweep_orphan_leases left the whole
# suite green on precisely the immortality axis this change promises to defend.
sweep_orphan_leases
if [[ -f "$ROOT/leases/$T10_WT.lease" ]]; then
  fail "T10b: sweep_orphan_leases kept a dead-pid lease 30h past its window"
else
  pass "T10b: sweep_orphan_leases deletes a dead-pid lease past its window"
fi

# ------------------------------------------------------------------------
# T12: a CORRUPT expected_duration_min must fail CLOSED (lease still honoured),
# never open.
#
# `$(( abc * 60 ))` under `set -u` treats `abc` as an unset variable name and
# ERRORS. is_lease_active is called from inside an `if` in worktree-manager, so
# `set -e` is suspended and that error read as "no active lease" — a FRESH lease
# with one corrupt field became reapable. Measured before the fix.
# ------------------------------------------------------------------------
echo "T12: a corrupt expected_duration_min fails closed"
ROOT=$(make_root); ROOTS+=("$ROOT")
source_helper "$ROOT"

T12_WT="wt-corrupt-dur-$$"
cat > "$ROOT/leases/$T12_WT.lease" <<EOF
pid=999999
ppid=1
skill=one-shot
started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
expected_duration_min=abc
hostname=$HOSTNAME
EOF

if ( set -euo pipefail; is_lease_active "$T12_WT" ) 2>/dev/null; then
  pass "T12: a fresh lease with a corrupt duration is still ACTIVE (fails closed)"
else
  fail "T12: a corrupt duration field made a fresh lease reapable — fail-open on a destructive path"
fi

# T12b: the input the regex ACCEPTS but bash arithmetic rejects. `^[0-9]+$`
# admits a leading zero; bash then reads it as OCTAL, where 8 and 9 are invalid
# digits, so the arithmetic ERRORS and the window comes back empty. Measured
# before the `10#` fix: a 0-second-old lease read INACTIVE *and* was swept in
# the same pass. T12's `abc` cannot reach this — it is rejected by the regex.
for T12B_DUR in 08 09 090; do
  T12B_WT="wt-octal-${T12B_DUR}-$$"
  cat > "$ROOT/leases/$T12B_WT.lease" <<EOF
pid=999999
ppid=1
skill=one-shot
started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
expected_duration_min=$T12B_DUR
hostname=$HOSTNAME
EOF
  if ( set -euo pipefail; is_lease_active "$T12B_WT" ) 2>/dev/null; then
    pass "T12b: a fresh lease with expected_duration_min=$T12B_DUR is ACTIVE (octal-safe)"
  else
    fail "T12b: expected_duration_min=$T12B_DUR made a FRESH lease reapable (octal arithmetic error)"
  fi
  sweep_orphan_leases
  if [[ -f "$ROOT/leases/$T12B_WT.lease" ]]; then
    pass "T12b: sweep preserves the expected_duration_min=$T12B_DUR lease"
  else
    fail "T12b: sweep DELETED a 0-second-old lease because of expected_duration_min=$T12B_DUR"
  fi
done

# T12c: a leading zero must not silently SHRINK the window either. `0700` does
# not error — octal 0700 is 448, so the lease would be honoured 7.5h instead of
# the 11.7h it declares. Quiet under-protection is still under-protection.
if [[ "$(_lease_window_seconds 0700)" == "42000" ]]; then
  pass "T12c: expected_duration_min=0700 yields 42000s (decimal 700min), not octal 448min"
else
  fail "T12c: expected_duration_min=0700 yielded $(_lease_window_seconds 0700)s — octal shrank the window"
fi

# ------------------------------------------------------------------------
# T13: an unbounded expected_duration_min must NOT create an immortal lease.
#
# The field is operator-supplied via SOLEUR_EXPECTED_DURATION_MIN and validated
# only as digits. Unclamped, a typo (240000 for 240) silently disables
# cleanup-merged for months. Measured before the clamp: a 20-day-old lease with
# expected_duration_min=525600 read ACTIVE.
# ------------------------------------------------------------------------
echo "T13: an absurd duration cannot outlive the 24h ceiling"
ROOT=$(make_root); ROOTS+=("$ROOT")
source_helper "$ROOT"

T13_WT="wt-immortal-$$"
cat > "$ROOT/leases/$T13_WT.lease" <<EOF
pid=999999
ppid=1
skill=one-shot
started_at=$(date -u -d '20 days ago' +%Y-%m-%dT%H:%M:%SZ)
expected_duration_min=525600
hostname=$HOSTNAME
EOF

if is_lease_active "$T13_WT"; then
  fail "T13: a 20-day-old lease with a 1-year declared duration reads ACTIVE — cleanup-merged is disabled indefinitely"
else
  pass "T13: the 24h ceiling bounds an absurd declared duration"
fi

# ------------------------------------------------------------------------
# T11: a lease from ANOTHER host is not active here (unchanged invariant,
# pinned because T9 loosens the pid check and must not loosen this one).
# ------------------------------------------------------------------------
echo "T11: a foreign-host lease is inactive"
ROOT=$(make_root); ROOTS+=("$ROOT")
source_helper "$ROOT"

T11_WT="wt-foreign-$$"
cat > "$ROOT/leases/$T11_WT.lease" <<EOF
pid=999999
ppid=1
skill=one-shot
started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
expected_duration_min=240
hostname=some-other-machine
EOF

if is_lease_active "$T11_WT"; then
  fail "T11: a lease owned by another host reads ACTIVE on this one"
else
  pass "T11: a foreign-host lease is inactive"
fi

# ------------------------------------------------------------------------
# T14: sweep_orphan_leases must return 0 on a malformed / racing lease.
#
# cleanup_merged_worktrees calls it BARE under `set -euo pipefail`, so a
# non-zero return aborts every maintenance step after it — fetch-prune, the
# whole reap loop, orphan-dir cleanup, tmp reclamation, runaway-kill. The
# failure direction is safe (nothing is reaped) which is precisely what makes
# it a SILENT disable. `_lease_read_field` returns 1 for a missing field and
# for a vanished file, and a sibling releasing its lease mid-sweep is an
# ordinary race — no corruption required.
# ------------------------------------------------------------------------
echo "T14: the sweep survives malformed and racing leases under set -e"
ROOT=$(make_root); ROOTS+=("$ROOT")
source_helper "$ROOT"

# Each fixture omits exactly one field.
printf 'ppid=1\nskill=one-shot\nstarted_at=%s\nexpected_duration_min=240\nhostname=%s\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$HOSTNAME" > "$ROOT/leases/no-pid-$$.lease"
printf 'pid=999999\nppid=1\nskill=one-shot\nexpected_duration_min=240\nhostname=%s\n' \
  "$HOSTNAME" > "$ROOT/leases/no-started-$$.lease"
printf 'pid=999999\nppid=1\nskill=one-shot\nstarted_at=%s\nhostname=%s\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$HOSTNAME" > "$ROOT/leases/no-dur-$$.lease"
printf 'pid=999999\nppid=1\nskill=one-shot\nstarted_at=%s\nexpected_duration_min=240\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$ROOT/leases/no-host-$$.lease"
: > "$ROOT/leases/empty-$$.lease"

# `bash -c`, NOT a `( … )` subshell. Measured: the subshell form does NOT
# reproduce the abort — it inherits this suite's already-relaxed option state and
# the mutation (dropping `|| true`) survived it, reporting coverage that did not
# exist. A fresh process entered with `set -euo pipefail` is the shape
# worktree-manager.sh actually has, and it reds correctly.
t14_rc=0
bash -c "
  set -euo pipefail
  export SOLEUR_SESSION_STATE_ROOT='$ROOT'
  # shellcheck source=/dev/null
  source '$HELPER'
  sweep_orphan_leases
" >/dev/null 2>&1 || t14_rc=$?

if [[ "$t14_rc" -eq 0 ]]; then
  pass "T14: sweep returns 0 on malformed leases under set -euo pipefail"
else
  fail "T14: sweep returned $t14_rc — cleanup-merged would abort here, silently skipping every step after it"
fi

# ------------------------------------------------------------------------
# T15: the release trap must NOT fire on normal process exit.
#
# This is ONE OF TWO defects that made every other protection in this file dead
# code for the path that matters. A worktree-creating function acquires the
# lease and registers the trap IN THE SAME PROCESS, and that process exits
# normally on success — so with EXIT armed the lease was deleted before the
# command returned, and `is_lease_active` never got past its
# `[[ -f "$lease_file" ]]` guard. Measured before the fix: the leases directory
# is EMPTY the instant create returns.
#
# That measurement had TWO independent causes and this header originally named
# only one. The second: `create_worktree` — the function `create` dispatches to,
# and the one the autonomous pipeline actually invokes — did not acquire a lease
# AT ALL until PR #7373. An empty leases directory looks identical under both
# causes, which is exactly how the second survived the fix for the first. This
# arm pins the trap half only; scenarios 3-4 of
# plugins/soleur/skills/git-worktree/test/lease-protects-active.test.sh pin the
# acquisition half.
#
# Both directions are pinned: normal exit must PRESERVE, an abnormal signal must
# still RELEASE (that genuinely means the holder died).
# ------------------------------------------------------------------------
echo "T15: the release trap fires on signals, not on normal exit"
ROOT=$(make_root); ROOTS+=("$ROOT")
source_helper "$ROOT"

bash -c "
  export SOLEUR_SESSION_STATE_ROOT='$ROOT'
  # shellcheck source=/dev/null
  source '$HELPER'
  acquire_lease t15-normal one-shot 240
  _register_lease_release_trap t15-normal
" >/dev/null 2>&1
if [[ -f "$ROOT/leases/t15-normal.lease" ]]; then
  pass "T15a: a lease survives the acquiring process exiting NORMALLY"
else
  fail "T15a: the EXIT trap deleted the lease on normal exit — every guard below the file check is dead code"
fi

bash -c "
  export SOLEUR_SESSION_STATE_ROOT='$ROOT'
  # shellcheck source=/dev/null
  source '$HELPER'
  acquire_lease t15-signal one-shot 240
  _register_lease_release_trap t15-signal
  kill -TERM \$\$
  sleep 5
" >/dev/null 2>&1
if [[ -f "$ROOT/leases/t15-signal.lease" ]]; then
  fail "T15b: SIGTERM left the lease behind — an abnormal exit does mean the holder died, and should release"
else
  pass "T15b: SIGTERM still releases the lease"
fi

# ------------------------------------------------------------------------
# T16: the documented CLI release must actually release.
#
# Measured before the fix: `bash session-state.sh release_lease <wt>` — the call
# one-shot and work both instruct at end-of-work — returned rc=0 and deleted
# NOTHING, because a fresh process has a different `$$` and an empty
# `_LEASE_ACQUIRED_STARTED_AT`. It reported success while leaking the lease.
# With the trap no longer firing on normal exit, this is the ONLY clean release
# path, so an unreachable guard here would make every lease live its full window.
# ------------------------------------------------------------------------
echo "T16: the documented post-exit release works"
ROOT=$(make_root); ROOTS+=("$ROOT")
source_helper "$ROOT"

bash -c "
  export SOLEUR_SESSION_STATE_ROOT='$ROOT'
  # shellcheck source=/dev/null
  source '$HELPER'
  acquire_lease t16-wt one-shot 240
" >/dev/null 2>&1
if [[ ! -f "$ROOT/leases/t16-wt.lease" ]]; then
  fail "T16 setup: no lease to release"
else
  SOLEUR_SESSION_STATE_ROOT="$ROOT" bash "$HELPER" release_lease t16-wt >/dev/null 2>&1
  if [[ -f "$ROOT/leases/t16-wt.lease" ]]; then
    fail "T16a: the documented release_lease call is a silent no-op — leases would never be released"
  else
    pass "T16a: a fresh process can release a lease whose acquirer has exited"
  fi
fi

# T16b: it must NOT release a lease held by a different, still-LIVE process.
sleep 300 &
T16_LIVE=$!
cat > "$ROOT/leases/t16-live.lease" <<EOF
pid=$T16_LIVE
ppid=1
skill=one-shot
started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
expected_duration_min=240
hostname=$HOSTNAME
EOF
SOLEUR_SESSION_STATE_ROOT="$ROOT" bash "$HELPER" release_lease t16-live >/dev/null 2>&1
if [[ -f "$ROOT/leases/t16-live.lease" ]]; then
  pass "T16b: a lease held by a different LIVE process is refused"
else
  fail "T16b: released another live session's lease — the ownership guard is gone"
fi
kill "$T16_LIVE" 2>/dev/null || true

# ------------------------------------------------------------------------
# T17: the floor and ceiling are pinned AS VALUES, not just behaviourally.
#
# T13 proves a 20-day-old lease is inactive, but it passes for ANY ceiling under
# 20 days — widening 86400 to 604800 (7d) left the whole suite green. A constant
# whose only test is a fixture far outside it is not pinned. These assert the
# function's output directly, so changing either literal reds immediately.
# ------------------------------------------------------------------------
echo "T17: _lease_window_seconds pins both bounds as values"
ROOT=$(make_root); ROOTS+=("$ROOT")
source_helper "$ROOT"

t17() { # label, input, expected
  local got; got=$(_lease_window_seconds "$2")
  if [[ "$got" == "$3" ]]; then pass "T17: $1 ($2 -> $3)"; else fail "T17: $1 — expected $3, got $got"; fi
}
t17 "floor binds below 4h"            1        14400
t17 "floor binds at the default"      240      14400
t17 "declared duration passes through" 700     42000
t17 "ceiling binds above 24h"         525600   86400
t17 "ceiling binds on overflow"       99999999999999999999 86400

# T17b: the ceiling and the sweep's mtime cap MUST be the same number. The
# comment on the ceiling claims pinning them together is "what makes 'the 24h
# sweep is the backstop' TRUE rather than merely claimed" — nothing verified
# that, so the two 86400s could drift apart silently.
T17_CEIL=$(_lease_window_seconds 525600)
T17_MTIME=$(grep -oE '\(\( age > [0-9]+ \)\)' "$HELPER" | grep -oE '[0-9]+' | head -1) || true
if [[ "$T17_CEIL" == "$T17_MTIME" ]]; then
  pass "T17b: window ceiling ($T17_CEIL) == sweep mtime cap ($T17_MTIME) — the backstop claim holds"
else
  fail "T17b: ceiling $T17_CEIL != mtime cap $T17_MTIME — 'the 24h sweep is the backstop' is no longer true"
fi

# ------------------------------------------------------------------------
# T18: worktree-manager must actually CALL the sweep inside cleanup, and must
# fail CLOSED when the lease library is missing.
#
# Both were unpinned: reverting the stub to `return 1` (the pre-fix fail-open
# that is half this branch's point) and deleting the sweep call each left every
# suite green. Anchored on the call/return syntax, not a bare token — the
# explanatory comments above both sites name them, so a bare grep would be
# satisfied by the prose.
# ------------------------------------------------------------------------
echo "T18: the worktree-manager wiring is pinned"
# `../../..` reaches the repo root from plugins/soleur/test/ — the same depth it
# reached from the pre-#7409 home at .claude/hooks/lib/, so this line survived the
# move by COINCIDENCE rather than by design. Stated explicitly so a future
# relocation does not silently point it at the wrong tree.
WM="$(cd "$SCRIPT_DIR/../../.." && pwd)/plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh"

if [[ ! -f "$WM" ]]; then
  fail "T18 setup: worktree-manager.sh not found at $WM"
else
  # The sweep call must appear INSIDE cleanup_merged_worktrees, at the start of
  # a line (a comment line starts with '#', so this cannot match the prose).
  #
  # The awk output is captured FIRST rather than piped into `grep -q`. This file
  # runs under `set -uo pipefail` (line 7), and `awk … | grep -q …` is a race:
  # `grep -q` exits the moment it matches — here at relative line 41 of a
  # ~350-line function — which SIGPIPEs awk (141), and pipefail then reports 141
  # as the PIPELINE's status. The `if` takes the else branch and the suite claims
  # the sweep call is gone while it is sitting right there.
  #
  # It is scheduling-dependent, so it passes locally and fails on a loaded CI
  # runner: measured 1 failure in 10 consecutive local runs. This suite reached
  # CI for the first time in #7409, and the first CI run it ever had failed
  # exactly this way — a green local run is not evidence either way.
  _t18_body="$(awk '/^cleanup_merged_worktrees\(\)/,/^}/' "$WM")"
  if grep -qE '^[[:space:]]*sweep_orphan_leases' <<<"$_t18_body"; then
    pass "T18a: cleanup_merged_worktrees invokes sweep_orphan_leases"
  else
    fail "T18a: the sweep call is gone from cleanup_merged_worktrees — the 24h backstop never runs during cleanup"
  fi

  # The missing-library stub must fail CLOSED.
  if grep -qE '^[[:space:]]*is_lease_active\(\)[[:space:]]*\{[[:space:]]*return 0;' "$WM"; then
    pass "T18b: the missing-library stub fails CLOSED (is_lease_active returns 0)"
  else
    fail "T18b: the stub no longer returns 0 — with no lease library, cleanup would reap every worktree"
  fi
fi

# ------------------------------------------------------------------------
# T19: is_lease_active and the sweep must AGREE in the middle of the window.
#
# `_lease_window_seconds` was extracted so the two callers agree exactly, and
# nothing asserted that they do: quartering ONLY the sweep's threshold survived
# the whole suite. That mutant reproduces #5454's mechanism precisely — at ~3h a
# lease reads ACTIVE while the sweep deletes its file, so the reap loop finds no
# lease and destroys a live worktree.
#
# Every other fixture samples age ~0 or age ~30h/20d — never a value where a
# disagreement is observable. This one sits deliberately in between.
# ------------------------------------------------------------------------
echo "T19: the two window consumers agree mid-window (desync guard)"
ROOT=$(make_root); ROOTS+=("$ROOT")
source_helper "$ROOT"

T19_WT="wt-midwindow-$$"
cat > "$ROOT/leases/$T19_WT.lease" <<EOF
pid=999999
ppid=1
skill=one-shot
started_at=$(date -u -d '3 hours ago' +%Y-%m-%dT%H:%M:%SZ)
expected_duration_min=240
hostname=$HOSTNAME
EOF

if is_lease_active "$T19_WT"; then
  pass "T19a: a 3h-old lease inside a 4h window is ACTIVE"
else
  fail "T19a: a 3h-old lease read INACTIVE inside its own window"
fi

sweep_orphan_leases
if [[ -f "$ROOT/leases/$T19_WT.lease" ]]; then
  pass "T19b: the sweep agrees — it preserves the same 3h-old lease"
else
  fail "T19b: the sweep DELETED a lease is_lease_active considers active — the two consumers have desynced (#5454's mechanism)"
fi

# ------------------------------------------------------------------------
# T20-T23: the declared lock-wait bound must fire under an INHERITED signal
# mask (#7697). `flock -w`'s own expiry is delivered to the flock process via
# SIGALRM; a caller that inherited that signal as BLOCKED parks in
# locks_lock_inode_wait past the bound indefinitely — the 4.6-day wedged
# holder incident. Measured pre-fix on this box: `sigprocmask(SIG_BLOCK,
# SIGALRM)` before exec leaves `flock -w 3` still waiting at 6 s, while the
# SIG_IGN arm returns at 3 s and `timeout 4 flock -w 60` fires at 4 s. The
# bound therefore lives at the EXEC boundary: `timeout -k` wraps the flock
# call (SIGKILL needs no mask cooperation), rc=124 maps to the same
# return-99 contended path, and absent timeout/gtimeout degrades to the bare
# `flock -w` of before with a printed [note].
# ------------------------------------------------------------------------

MASKWRAP=""
if command -v python3 >/dev/null 2>&1; then
  MASKWRAP="$(mktemp -d)"
  ROOTS+=("$MASKWRAP")
  # Quoted heredoc — the python is a fixed fixture, never interpolated.
  cat > "$MASKWRAP/maskwrap.py" <<'PYEOF'
import os, signal, sys
mode, script = sys.argv[1], sys.argv[2]
if mode == "block":
    signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGALRM})
elif mode == "ignore":
    signal.signal(signal.SIGALRM, signal.SIG_IGN)
os.execvp("bash", ["bash", "-c", script])
PYEOF
fi

echo "T20: a BLOCKED-SIGALRM waiter returns inside its declared bound (#7697)"
ROOT=$(make_root); ROOTS+=("$ROOT")
if [[ -z "$MASKWRAP" ]] || ! command -v timeout >/dev/null 2>&1; then
  echo "  skip: python3 or timeout absent — the exec-boundary bound cannot be exercised"
else
  # A live holder holds the lock well past every bound asserted below.
  bash -c "
    export SOLEUR_SESSION_STATE_ROOT='$ROOT'
    source '$HELPER'
    acquire_lock t20 30
    sleep 15
    release_lock t20
  " &
  T20_HOLDER=$!
  for _ in {1..200}; do
    flock -w 0 -x "$ROOT/locks/t20.lock" -c true 2>/dev/null || break
    sleep 0.05
  done
  T20_START=$(date +%s)
  SOLEUR_LOCK_BOUND_SLACK_S=2 python3 "$MASKWRAP/maskwrap.py" block "
    export SOLEUR_SESSION_STATE_ROOT='$ROOT'
    source '$HELPER'
    # The fixture's load-bearing precondition: verify the blocked mask
    # actually propagated across exec (SIGALRM=14 -> bit 13 -> 0x2000),
    # else this arm silently degrades into an unmasked wait.
    sigblk=\$(awk '/^SigBlk/{print \$2}' /proc/self/status)
    if (( 16#\$sigblk & 0x2000 )); then echo mask_verified; else echo mask_MISSING_\$sigblk; fi
    acquire_lock t20 2
    echo acquire_rc=\$?
  " > "$ROOT/t20.out" 2>&1
  T20_ELAPSED=$(( $(date +%s) - T20_START ))
  # The bound is timeout_s=2 + slack=2 + scheduling margin; a defeated bound
  # waits until the holder releases (15 s), so <10 s distinguishes fired from
  # hung. LOCK_BOUND_FORCED is NOT asserted here: GNU timeout unblocks the
  # child's signal mask (measured: `timeout 6 flock -w 3` under a blocked
  # SIGALRM returns rc=1 at 3 s), so the inner expiry itself fires and rc=124
  # is reserved for a flock that cannot return at all — that path is
  # fixtured separately in T20b below.
  if grep -q 'mask_verified' "$ROOT/t20.out" \
     && (( T20_ELAPSED < 10 )) && grep -q 'acquire_rc=99' "$ROOT/t20.out"; then
    pass "T20: blocked-SIGALRM waiter returns 99 in ${T20_ELAPSED}s inside the declared bound"
  else
    fail "T20: blocked-SIGALRM waiter: elapsed=${T20_ELAPSED}s out=$(tail -3 "$ROOT/t20.out")"
  fi

  # T20b: the rc=124 path — a flock that cannot return at all. A PATH-pinned
  # flock stub that never exits makes the OUTER bound fire; the wrapper must
  # map it to the contended rc=99 AND name it LOCK_BOUND_FORCED so the
  # "the -w bound did not hold" event is never silent.
  STUB_BIN="$ROOT/stub-bin"; mkdir -p "$STUB_BIN"
  for t in bash date mkdir stat rm mv cat basename dirname grep head cut printf sleep ln mktemp git kill touch wc awk tr sh env seq tail timeout python3; do
    src=$(command -v "$t" 2>/dev/null || true)
    [[ -n "$src" ]] && ln -s "$src" "$STUB_BIN/$t"
  done
  printf '#!/usr/bin/env bash\nexec sleep 3600\n' > "$STUB_BIN/flock"
  chmod +x "$STUB_BIN/flock"
  T20B_START=$(date +%s)
  # The stub sleeps an hour; an outer bound keeps a regressed wrapper
  # failing here instead of stalling the suite.
  timeout 60 env PATH="$STUB_BIN" SOLEUR_LOCK_BOUND_SLACK_S=2 bash -c "
    export SOLEUR_SESSION_STATE_ROOT='$ROOT'
    source '$HELPER'
    acquire_lock t20b 2
    echo acquire_rc=\$?
  " > "$ROOT/t20b.out" 2>&1
  T20B_ELAPSED=$(( $(date +%s) - T20B_START ))
  # timeout fires at 2+2; <10 leaves margin for the -k grace and scheduling.
  if grep -q 'acquire_rc=99' "$ROOT/t20b.out" \
     && grep -q 'LOCK_BOUND_FORCED' "$ROOT/t20b.out" \
     && (( T20B_ELAPSED < 10 )); then
    pass "T20b: a flock that cannot return hits the exec bound, rc=99, LOCK_BOUND_FORCED emitted (${T20B_ELAPSED}s)"
  else
    fail "T20b: forced-bound path missing or unbounded: elapsed=${T20B_ELAPSED}s out=$(tail -3 "$ROOT/t20b.out")"
  fi

  # Guard-1 row 3: the bound sits on the CHOKEPOINT, not on the acquire_lock
  # entry point — with_lock must be covered by the same wrapper. Its own
  # holder on a DISTINCT lock: reusing t20 would measure a free lock whenever
  # the T20 holder has already released.
  bash -c "
    export SOLEUR_SESSION_STATE_ROOT='$ROOT'
    source '$HELPER'
    acquire_lock t21 30
    sleep 15
    release_lock t21
  " &
  T21_HOLDER=$!
  for _ in {1..200}; do
    flock -w 0 -x "$ROOT/locks/t21.lock" -c true 2>/dev/null || break
    sleep 0.05
  done
  T21_START=$(date +%s)
  SOLEUR_LOCK_BOUND_SLACK_S=2 python3 "$MASKWRAP/maskwrap.py" block "
    export SOLEUR_SESSION_STATE_ROOT='$ROOT'
    source '$HELPER'
    with_lock t21 2 -- true
    echo with_lock_rc=\$?
  " > "$ROOT/t21.out" 2>&1
  T21_ELAPSED=$(( $(date +%s) - T21_START ))
  if (( T21_ELAPSED < 10 )) && grep -q 'with_lock_rc=99' "$ROOT/t21.out"; then
    pass "T21: with_lock is bounded under the same blocked mask (${T21_ELAPSED}s)"
  else
    fail "T21: with_lock not bounded: elapsed=${T21_ELAPSED}s out=$(tail -3 "$ROOT/t21.out")"
  fi
  kill "$T20_HOLDER" "$T21_HOLDER" 2>/dev/null || true
  wait "$T20_HOLDER" "$T21_HOLDER" 2>/dev/null || true
fi

echo "T22: an IGNORED-SIGALRM waiter still returns via flock's own expiry (control)"
ROOT=$(make_root); ROOTS+=("$ROOT")
if [[ -z "$MASKWRAP" ]]; then
  echo "  skip: python3 absent"
else
  bash -c "
    export SOLEUR_SESSION_STATE_ROOT='$ROOT'
    source '$HELPER'
    acquire_lock t22 30
    sleep 15
    release_lock t22
  " &
  T22_HOLDER=$!
  for _ in {1..200}; do
    flock -w 0 -x "$ROOT/locks/t22.lock" -c true 2>/dev/null || break
    sleep 0.05
  done
  T22_START=$(date +%s)
  SOLEUR_LOCK_BOUND_SLACK_S=2 python3 "$MASKWRAP/maskwrap.py" ignore "
    export SOLEUR_SESSION_STATE_ROOT='$ROOT'
    source '$HELPER'
    acquire_lock t22 2
    echo acquire_rc=\$?
  " > "$ROOT/t22.out" 2>&1
  T22_ELAPSED=$(( $(date +%s) - T22_START ))
  # Guard-1 row 4 (must-PASS differing input): SIG_IGN is harmless — flock's
  # OWN -w expiry fires at ~timeout_s, so the return is rc=99 WITHOUT the
  # forced-bound line (which only the rc=124 path emits).
  if grep -q 'acquire_rc=99' "$ROOT/t22.out" \
     && (( T22_ELAPSED < 10 )) \
     && ! grep -q 'LOCK_BOUND_FORCED' "$ROOT/t22.out"; then
    pass "T22: SIG_IGN waiter returns 99 in ${T22_ELAPSED}s through the inner bound (no forced line)"
  else
    fail "T22: SIG_IGN arm regressed: elapsed=${T22_ELAPSED}s out=$(tail -3 "$ROOT/t22.out")"
  fi
  kill "$T22_HOLDER" 2>/dev/null || true
  wait "$T22_HOLDER" 2>/dev/null || true
fi

echo "T23: a host without timeout/gtimeout degrades to the bare flock -w bound"
ROOT=$(make_root); ROOTS+=("$ROOT")
# T6's PATH-sandbox shape: every tool the lib's lock path touches, minus
# timeout and gtimeout.
SANDBOX_BIN2=$(mktemp -d); ROOTS+=("$SANDBOX_BIN2")
for t in bash date mkdir stat rm mv cat basename dirname grep head cut printf sleep ln mktemp git kill touch wc awk tr sh env seq tail flock; do
  src=$(command -v "$t" 2>/dev/null || true)
  [[ -n "$src" ]] && ln -s "$src" "$SANDBOX_BIN2/$t"
done
bash -c "
  export SOLEUR_SESSION_STATE_ROOT='$ROOT'
  source '$HELPER'
  acquire_lock t23 30
  sleep 15
  release_lock t23
" &
T23_HOLDER=$!
for _ in {1..200}; do
  flock -w 0 -x "$ROOT/locks/t23.lock" -c true 2>/dev/null || break
  sleep 0.05
done
T23_START=$(date +%s)
PATH="$SANDBOX_BIN2" bash -c "
  export SOLEUR_SESSION_STATE_ROOT='$ROOT'
  source '$HELPER'
  acquire_lock t23 2
  echo acquire_rc=\$?
" > "$ROOT/t23.out" 2>&1
T23_ELAPSED=$(( $(date +%s) - T23_START ))
# The degrade path's own observable: the [note] naming that the bound is
# now only flock's -w — a bare rc=99+elapsed would also match a fallback
# where `timeout` was invoked unconditionally and errored rc=127.
if grep -q 'acquire_rc=99' "$ROOT/t23.out" \
   && grep -q 'timeout(1) absent' "$ROOT/t23.out" \
   && (( T23_ELAPSED < 10 )); then
  pass "T23: no-timeout host still bounds the wait at flock's own -w (${T23_ELAPSED}s)"
else
  fail "T23: degrade path did not return the contended rc: elapsed=${T23_ELAPSED}s out=$(tail -3 "$ROOT/t23.out")"
fi
kill "$T23_HOLDER" 2>/dev/null || true
wait "$T23_HOLDER" 2>/dev/null || true

# ------------------------------------------------------------------------
# T24-T32: session-hold record (record_hold / read_hold / clear_hold), items
# 10/11 of the #13602 plan. Driven through the CLI shim, the way the hook,
# one-shot and cleanup-merged call it.
# ------------------------------------------------------------------------
echo "T24-T32: session-hold record"
# The suite above leaves `set -e` on; these rows read non-zero exits on purpose.
set +e
HROOT=$(make_root); ROOTS+=("$HROOT")
HSTUB="$HROOT/stub"; mkdir -p "$HSTUB"
# gh stub: `gh pr view <branch> --json state,mergedAt,closedAt` answers from $HSTUB/state (default
# OPEN; `fail` exits 1) and $HSTUB/at (the merge or close time; default 2099, after every record).
# MERGED carries mergedAt and closedAt; CLOSED carries closedAt and mergedAt null.
# git stub: `git ls-remote` exits with the rc in $HSTUB/remote (default 2, the branch is gone
# from origin); every other git call runs the real git. Every call is logged so "not called" is checkable.
HREALGIT=$(command -v git)
cat > "$HSTUB/gh" <<'STUB'
#!/usr/bin/env bash
d="$(cd "$(dirname "$0")" && pwd)"
printf '%s\n' "$*" >> "$d/gh.log"
st="$(cat "$d/state" 2>/dev/null || echo OPEN)"
[[ "$st" == fail ]] && { echo "HTTP 502" >&2; exit 1; }
[[ "$1 $2" == "pr view" ]] || { echo "STUB-MISS $*" >&2; exit 64; }
at="\"$(cat "$d/at" 2>/dev/null || echo 2099-01-01T00:00:00Z)\""
case "$st" in
  MERGED) m="$at"; c="$at" ;;
  CLOSED) m=null; c="$at" ;;
  *) m=null; c=null ;;
esac
printf '{"state":"%s","mergedAt":%s,"closedAt":%s}\n' "$st" "$m" "$c"
STUB
cat > "$HSTUB/git" <<STUB
#!/usr/bin/env bash
d="\$(cd "\$(dirname "\$0")" && pwd)"
if [[ "\$1" == ls-remote ]]; then
  printf '%s\\n' "\$*" >> "\$d/git.log"
  exit "\$(cat "\$d/remote" 2>/dev/null || echo 2)"
fi
exec "$HREALGIT" "\$@"
STUB
chmod +x "$HSTUB/gh" "$HSTUB/git"
hcli() { SOLEUR_SESSION_STATE_ROOT="$HROOT" PATH="$HSTUB:$PATH" bash "$HELPER" "$@"; }

# T24: record_hold writes holds/<branch with / -> ->.hold, one Operator-authorizes line + branch=.
out=$(hcli record_hold feat/x "Operator-authorizes: gh pr merge 4242 --squash" 2>&1); rc=$?
nl=$'\n'
t24_re="^Operator-authorizes: gh pr merge 4242 --squash${nl}branch=feat/x${nl}recorded_at=[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\$"
if [[ "$rc" == 0 && -f "$HROOT/holds/feat-x.hold" ]] \
   && [[ "$(cat "$HROOT/holds/feat-x.hold")" =~ $t24_re ]]; then
  pass "T24: record_hold wrote holds/feat-x.hold with the line, branch=feat/x and recorded_at="
else
  fail "T24: rc=$rc out=$out file=$(cat "$HROOT/holds/feat-x.hold" 2>&1)"
fi
# T24b: read_hold prints the line, rc 0, for the exact branch.
out=$(hcli read_hold feat/x 2>/dev/null); rc=$?
if [[ "$rc" == 0 && "$out" == "Operator-authorizes: gh pr merge 4242 --squash" ]]; then
  pass "T24b: read_hold feat/x -> rc 0 and the Operator-authorizes line"
else
  fail "T24b: rc=$rc out=$out"
fi

# T25: the same file name, a different stored branch: no hold for feat-x (rc 1).
out=$(hcli read_hold feat-x 2>/dev/null); rc=$?
if [[ "$rc" == 1 && -z "$out" ]]; then
  pass "T25: read_hold feat-x against a feat/x record -> rc 1 (stored branch= compared exactly)"
else
  fail "T25: rc=$rc out=$out"
fi

# T26: record_hold refuses a key collision and leaves the existing record alone.
out=$(hcli record_hold feat-x "Operator-authorizes: other" 2>&1); rc=$?
if [[ "$rc" != 0 && "$out" == *"SOLEUR_SESSION_HOLD_KEY_COLLISION branch=feat-x existing=feat/x"* ]] \
   && grep -qxF 'branch=feat/x' "$HROOT/holds/feat-x.hold"; then
  pass "T26: record_hold feat-x over a feat/x record -> refused with the collision marker"
else
  fail "T26: rc=$rc out=$out"
fi

# T27: the kill switch does not drop a hold: record and read still work.
out=$(SOLEUR_DISABLE_SESSION_STATE=1 hcli record_hold k/s "Operator-authorizes: gh pr merge 7" 2>&1); rc=$?
out2=$(SOLEUR_DISABLE_SESSION_STATE=1 hcli read_hold k/s 2>/dev/null); rc2=$?
if [[ "$rc" == 0 && -f "$HROOT/holds/k-s.hold" && "$rc2" == 0 && "$out2" == "Operator-authorizes: gh pr merge 7" ]]; then
  pass "T27: SOLEUR_DISABLE_SESSION_STATE=1 still records and reads a hold"
else
  fail "T27: record rc=$rc out=$out; read rc=$rc2 out=$out2"
fi

# T28: no record -> read_hold rc 1; a multi-line text and an empty text are refused (nothing written).
out=$(hcli read_hold nope 2>/dev/null); rc=$?
out2=$(hcli record_hold ml $'Operator-authorizes: a\nbranch=main' 2>&1); rc2=$?
out3=$(hcli record_hold em "" 2>&1); rc3=$?
if [[ "$rc" == 1 && "$rc2" != 0 && "$rc3" != 0 && ! -e "$HROOT/holds/ml.hold" && ! -e "$HROOT/holds/em.hold" ]]; then
  pass "T28: no record -> rc 1; multi-line or empty hold text refused"
else
  fail "T28: read rc=$rc; multi-line rc=$rc2 ($out2); empty rc=$rc3 ($out3)"
fi

# T29: clear_hold refuses unless the PR reads MERGED; a failed read refuses too.
: > "$HSTUB/gh.log"
echo OPEN > "$HSTUB/state"
out=$(hcli clear_hold feat/x 2>&1); rc=$?
echo fail > "$HSTUB/state"
out2=$(hcli clear_hold feat/x 2>&1); rc2=$?
if [[ "$rc" != 0 && "$rc2" != 0 && -f "$HROOT/holds/feat-x.hold" \
      && "$out" == *"SOLEUR_SESSION_HOLD_CLEAR_REFUSED branch=feat/x state=OPEN"* \
      && "$out2" == *"SOLEUR_SESSION_HOLD_CLEAR_REFUSED branch=feat/x state=unknown"* ]]; then
  pass "T29: clear_hold refuses on OPEN and on a failed read; the record stays"
else
  fail "T29: open rc=$rc ($out); failed-read rc=$rc2 ($out2)"
fi

# t_at <record file> <seconds>: the record's recorded_at shifted by <seconds>, as UTC ISO-8601.
t_at() { jq -rn --arg r "$(grep -m1 '^recorded_at=' "$1" | cut -d= -f2-)" --argjson d "$2" '($r | fromdateiso8601) + $d | todateiso8601'; }

# T29b: a PR merged or closed 60 s BEFORE the record is a reused branch name's earlier PR:
# refused with no clock tolerance, the record stays, and the marker says a go cannot lift it.
echo MERGED > "$HSTUB/state"; t_at "$HROOT/holds/feat-x.hold" -60 > "$HSTUB/at"
out=$(hcli clear_hold feat/x 2>&1); rc=$?
echo CLOSED > "$HSTUB/state"
out2=$(hcli clear_hold feat/x 2>&1); rc2=$?
rm -f "$HSTUB/at"
if [[ "$rc" == 4 && "$rc2" == 4 && -f "$HROOT/holds/feat-x.hold" \
      && "$out" == *"state=MERGED-before-hold file=$HROOT/holds/feat-x.hold next=owner-removes-by-hand"* \
      && "$out2" == *"state=CLOSED-before-hold file=$HROOT/holds/feat-x.hold next=owner-removes-by-hand"* ]]; then
  pass "T29b: clear_hold refuses a PR merged/closed 60 s before the record, naming the file and next=owner-removes-by-hand"
else
  fail "T29b: merged-before rc=$rc ($out); closed-before rc=$rc2 ($out2)"
fi

# T29c: a legacy record (no recorded_at line, written before the field existed) clears on MERGED.
printf 'Operator-authorizes: gh pr merge 6\nbranch=feat/l\n' > "$HROOT/holds/feat-l.hold"
echo MERGED > "$HSTUB/state"; echo 2000-01-01T00:00:00Z > "$HSTUB/at"
out=$(hcli clear_hold feat/l 2>&1); rc=$?
rm -f "$HSTUB/at"
if [[ "$rc" == 0 && ! -e "$HROOT/holds/feat-l.hold" ]]; then
  pass "T29c: a legacy record with no recorded_at clears on MERGED (the time check is skipped)"
else
  fail "T29c: rc=$rc ($out)"
fi

# T29d: a hold recorded mid-run, after the PR was created, clears once the PR merges after it:
# the merge time decides, not the creation time.
hcli record_hold feat/m "Operator-authorizes: gh pr merge 8" >/dev/null 2>&1
echo MERGED > "$HSTUB/state"; t_at "$HROOT/holds/feat-m.hold" 1 > "$HSTUB/at"
out=$(hcli clear_hold feat/m 2>&1); rc=$?
rm -f "$HSTUB/at"
if [[ "$rc" == 0 && ! -e "$HROOT/holds/feat-m.hold" ]]; then
  pass "T29d: a hold recorded after PR creation clears when the PR merges after the record"
else
  fail "T29d: rc=$rc ($out)"
fi

# T29e: W7's "at or after" is inclusive: mergedAt EQUAL to recorded_at clears (a `>` would refuse it).
hcli record_hold feat/e "Operator-authorizes: gh pr merge 9" >/dev/null 2>&1
echo MERGED > "$HSTUB/state"; t_at "$HROOT/holds/feat-e.hold" 0 > "$HSTUB/at"
out=$(hcli clear_hold feat/e 2>&1); rc=$?
rm -f "$HSTUB/at"
if [[ "$rc" == 0 && ! -e "$HROOT/holds/feat-e.hold" ]]; then
  pass "T29e: mergedAt equal to recorded_at clears the hold"
else
  fail "T29e: rc=$rc ($out)"
fi

# T30: clear_hold removes the record on MERGED; a branch with no record clears without calling gh.
echo MERGED > "$HSTUB/state"
out=$(hcli clear_hold feat/x 2>&1); rc=$?
: > "$HSTUB/gh.log"
out2=$(hcli clear_hold never-held 2>&1); rc2=$?
if [[ "$rc" == 0 && ! -e "$HROOT/holds/feat-x.hold" && "$rc2" == 0 && ! -s "$HSTUB/gh.log" ]]; then
  pass "T30: clear_hold on MERGED removes the record; no record -> rc 0 with no gh call"
else
  fail "T30: merged rc=$rc ($out) exists=$([[ -e "$HROOT/holds/feat-x.hold" ]] && echo yes || echo no); none rc=$rc2 ($out2) gh.log=$(cat "$HSTUB/gh.log")"
fi

# T30b: CLOSED (never merged) clears only when the head branch is gone from origin (ls-remote rc 2),
# since a closed PR whose branch remains can be reopened. Branch present (rc 0) -> refused with
# next=owner-deletes-remote-branch-then-retry (the owner acts, not the agent); an ls-remote failure (rc 128) -> refused, no next (a retry can help).
hcli record_hold feat/c "Operator-authorizes: gh pr merge 5" >/dev/null 2>&1
echo CLOSED > "$HSTUB/state"
echo 0 > "$HSTUB/remote"; : > "$HSTUB/git.log"
out=$(hcli clear_hold feat/c 2>&1); rc=$?
echo 128 > "$HSTUB/remote"
out2=$(hcli clear_hold feat/c 2>&1); rc2=$?
t30b_kept=$([[ -e "$HROOT/holds/feat-c.hold" ]] && echo yes || echo no)
echo 2 > "$HSTUB/remote"
out3=$(hcli clear_hold feat/c 2>&1); rc3=$?
rm -f "$HSTUB/remote"
if [[ "$rc" == 4 && "$out" == *"state=CLOSED-branch-on-remote file=$HROOT/holds/feat-c.hold next=owner-deletes-remote-branch-then-retry"* \
      && "$rc2" == 4 && "$out2" == *"state=CLOSED-remote-unknown file=$HROOT/holds/feat-c.hold" \
      && "$t30b_kept" == yes && "$rc3" == 0 && ! -e "$HROOT/holds/feat-c.hold" \
      && "$(head -n1 "$HSTUB/git.log")" == "ls-remote --exit-code --heads origin refs/heads/feat/c" ]]; then
  pass "T30b: CLOSED clears only when the head branch is gone from origin; present or unknown -> refused"
else
  fail "T30b: present rc=$rc ($out); unknown rc=$rc2 ($out2) kept=$t30b_kept; gone rc=$rc3 ($out3) git.log=$(cat "$HSTUB/git.log")"
fi
# T30c: a failed rewrite over an older record for the same branch reports failure (read-back is the whole record).
# The failure is made with a PATH shim whose mktemp fails (a read-only directory would not stop root).
HMKT=$(mktemp -d); ROOTS+=("$HMKT")
printf '#!/bin/sh\nexit 1\n' > "$HMKT/mktemp"; chmod +x "$HMKT/mktemp"
hcli record_hold feat/r "Operator-authorizes: old text" >/dev/null 2>&1
out=$(SOLEUR_SESSION_STATE_ROOT="$HROOT" PATH="$HMKT:$HSTUB:$PATH" bash "$HELPER" record_hold feat/r "Operator-authorizes: NEW text" 2>&1); rc=$?
if [[ "$rc" == 1 && "$out" == *"SOLEUR_SESSION_HOLD_WRITE_FAILED branch=feat/r"* ]]; then
  pass "T30c: a failed rewrite over a stale record returns 1, not 0"
else
  fail "T30c: rc=$rc ($out)"
fi
# T30d: hold_path names the record path; outside a repository record_hold refuses (rc 2) rather than
# writing to the orphan root no hook reads. The orphan holds dir is snapshotted before and after (listing
# plus a -newer marker), so a file an earlier run or another checkout left there cannot red or green it.
# Files only: loading the library outside a repository mkdir -p's the empty orphan holds dir (on a fresh
# CI runner it does not exist yet), and that dir is not a record.
out=$(hcli hold_path feat/x 2>&1); rc=$?
HNOREPO=$(mktemp -d); ROOTS+=("$HNOREPO")
HORPH="$(sed -n 's/^readonly _SOLEUR_ORPHAN_ROOT=//p' "$HELPER")/holds"
orph_snap() { find "$HORPH" -mindepth 1 -type f 2>/dev/null | LC_ALL=C sort; }
t30d_before=$(orph_snap); touch "$HNOREPO/.t30d-marker"
out2=$(cd "$HNOREPO" && env -u SOLEUR_SESSION_STATE_ROOT -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_COMMON_DIR \
         GIT_CEILING_DIRECTORIES="$(dirname "$HNOREPO")" bash "$HELPER" record_hold feat/o "Operator-authorizes: x" 2>&1); rc2=$?
if [[ "$rc" == 0 && "$out" == "$HROOT/holds/feat-x.hold" && "$rc2" == 2 && "$out2" == *"not in a git repository"* \
      && "$HORPH" == /*/holds && "$(orph_snap)" == "$t30d_before" \
      && -z "$(find "$HORPH" -mindepth 1 -type f -newer "$HNOREPO/.t30d-marker" 2>/dev/null)" ]]; then
  pass "T30d: hold_path prints the path; record_hold outside a repository refuses with rc 2"
else
  fail "T30d: hold_path rc=$rc ($out); no-repo rc=$rc2 ($out2); orphan dir $HORPH changed: newer [$(find "$HORPH" -mindepth 1 -type f -newer "$HNOREPO/.t30d-marker" 2>/dev/null)] snapshot diff [$(diff <(printf '%s\n' "$t30d_before") <(orph_snap))]"
fi

# T31: production path: with no SOLEUR_SESSION_STATE_ROOT the record lands in
# $(git rev-parse --git-common-dir)/soleur-session-state/holds/, shared by every worktree.
# hgit / hcln: a constructed env, so an exported GIT_DIR / GIT_INDEX_FILE (a linked worktree's
# hook environment) cannot point the fixture's git, or the SUT's own rev-parse, at another repository.
HREPO=$(mktemp -d); ROOTS+=("$HREPO")
hcln() { env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_COMMON_DIR -u GIT_OBJECT_DIRECTORY \
  -u SOLEUR_SESSION_STATE_ROOT GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_CEILING_DIRECTORIES="$(dirname "$HREPO")" "$@"; }
hgit() { hcln git -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }
hgit -C "$HREPO" init -q -b main 2>/dev/null
hgit -C "$HREPO" commit -q --allow-empty -m init
hgit -C "$HREPO" worktree add -q -b feat/y "$HREPO/wt" main 2>/dev/null
out=$(cd "$HREPO/wt" && hcln bash "$HELPER" record_hold feat/y "Operator-authorizes: gh pr merge 9" 2>&1); rc=$?
out2=$(cd "$HREPO" && hcln bash "$HELPER" read_hold feat/y 2>/dev/null); rc2=$?
if [[ "$rc" == 0 && -f "$HREPO/.git/soleur-session-state/holds/feat-y.hold" && "$rc2" == 0 \
      && "$out2" == "Operator-authorizes: gh pr merge 9" ]]; then
  pass "T31: record lands under the git common dir and reads back from another checkout"
else
  fail "T31: rc=$rc ($out) read rc=$rc2 ($out2)"
fi

# T32: cleanup-merged clears the hold of every branch it reaps, so a record never outlives its
# branch: a clear_hold call on the reaped branch sits inside cleanup_merged_worktrees, after the
# SOLEUR_WORKTREE_REAPED marker (a reap that really happened) and as a code line, not prose.
# Body captured first, never `awk | grep -q` (T18's SIGPIPE note).
_t32_body="$(awk '/^cleanup_merged_worktrees\(\)/,/^}/' "$(cd "$SCRIPT_DIR/../../.." && pwd)/plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh")"
_t32_after="$(awk '/echo "SOLEUR_WORKTREE_REAPED /{f=1} f' <<<"$_t32_body")"
# shellcheck disable=SC2016  # a literal `$branch` in the pattern: the source text being pinned
if grep -qE '^[[:space:]]*[^#[:space:]].*clear_hold "\$branch"' <<<"$_t32_after"; then
  pass "T32: cleanup_merged_worktrees calls clear_hold \"\$branch\" after the REAPED marker"
else
  fail "T32: no clear_hold \"\$branch\" call after SOLEUR_WORKTREE_REAPED in cleanup_merged_worktrees"
fi
set -e

# ------------------------------------------------------------------------
echo
echo "=== Results ==="
echo "PASS: $PASS"
echo "FAIL: $FAIL"

# ANTI-VACUITY FLOOR. `[[ "$FAIL" -eq 0 ]]` alone is a pure zero-check with no
# lower bound on PASS, so anything that stops assertions from being REACHED is
# green by construction. Measured on a sandbox copy: replacing pass() and fail()
# with no-ops ran every fixture, asserted nothing, printed `PASS: 0 / FAIL: 0`
# and exited 0. A `continue`, an early `return`, a renamed helper or a setup
# ladder silently taking a third branch all produce the same shape.
#
# A FLOOR, never `-eq`: equality turns every added assertion into a spurious
# failure, which is how a floor gets deleted rather than maintained. Raise it
# when you add assertions; the number below is the count on a green run.
MIN_ASSERTIONS=61
if [[ "$PASS" -lt "$MIN_ASSERTIONS" ]]; then
  echo "FAIL: only $PASS assertions ran, expected >= $MIN_ASSERTIONS — the suite did not execute what it claims to cover."
  exit 1
fi

[[ "$FAIL" -eq 0 ]] || exit 1
exit 0
