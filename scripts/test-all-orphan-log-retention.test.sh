#!/usr/bin/env bash
# scripts/test-all-orphan-log-retention.test.sh — Guard 2 + Guard 3 for
# #8993 (orphaned run holds the repo flock forever), #8940 (suite output
# lost when the scratch root is cleaned on run exit), #9686 (the same
# watchdog must not fire on a transient single-poll anomaly — Part C drives
# forged ps answers through a PATH shim and pins the consecutive-failure
# verdict, the deciding-poll re-verify, and the runner-death arm), and #9791
# (simultaneous runner+parent death must still reap retained suite children
# via _wd_reap_retained_kids, C.9 must keep its parent alive, and C.9/C.10
# failures must emit bounded `    | `-guttered diagnostics before EXIT cleanup).
#
# HOW IT TESTS. Sandbox copies of the runner, spliced the same way as
# test-all-killed-classification.test.sh: fixture run_suite calls replace the
# registration region between the acquire statement and the epilogue call
# (both uniqueness-asserted anchors), with tc_acquire and tc_preamble
# neutered. The behaviours under test — a watchdog subshell polling a real
# parent, a tee'd suite log retained durably — are exercised against LIVE
# processes and REAL signals, not mocks: #8993's fix is wrong if the poll
# does not observe an actual reparenting event.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET="${TESTALL_TARGET_OVERRIDE:-$REPO_ROOT/scripts/test-all.sh}"
PASS=0; FAIL=0

TMP=$(mktemp -d) || exit 2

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
assert_fixture_dir "$TMP"

C9_WRAP_PID=""
C10_WRAP_PID=""
FIXTURES=""
FIXTURES_RE=""
SLEEPTOK=""
SLEEPTOK_RE=""

ere_escape() {
  printf '%s' "$1" | sed 's/[][\\.^$*+?(){}|]/\\&/g'
}
TMP_RE="$(ere_escape "$TMP")"

teardown_arm_procs() {  # [wrap-pid...]
  local wp kid i wstat
  if [[ -n "${FIXTURES_RE:-}" ]]; then
    pkill -KILL -f "${FIXTURES_RE}/sleepfx\\.sh" 2>/dev/null || true
    pkill -KILL -f "${FIXTURES_RE}/napfx\\.sh" 2>/dev/null || true
  fi
  if [[ -n "${SLEEPTOK_RE:-}" ]]; then
    pkill -KILL -f "$SLEEPTOK_RE" 2>/dev/null || true
  fi
  if [[ -n "${TMP_RE:-}" ]]; then
    pkill -KILL -f "${TMP_RE}/sbx-[^/]+/test-all\\.sh" 2>/dev/null || true
  fi
  for wp in "$@"; do
    [[ -n "$wp" ]] || continue
    for kid in $(pgrep -P "$wp" 2>/dev/null || true); do
      kill -TERM "$kid" 2>/dev/null || true
    done
    kill -TERM "$wp" 2>/dev/null || true
    i=0
    while (( i < 10 )) && kill -0 "$wp" 2>/dev/null; do
      wstat="$(ps -o stat= -p "$wp" 2>/dev/null || true)"
      [[ "$wstat" == Z* ]] && break
      sleep 0.1; i=$(( i + 1 ))
    done
    kill -KILL "$wp" 2>/dev/null || true
    wait "$wp" 2>/dev/null || true
  done
}

cleanup_all() {
  teardown_arm_procs "${C9_WRAP_PID:-}" "${C10_WRAP_PID:-}"
  rm -rf "$TMP"
}
trap cleanup_all EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Bounded failure diagnostics (#9791): prefixes every emitted line with the
# non-whitespace gutter `    | ` so CI failure dumps cannot false-trip
# main-health-monitor.yml (`^ERROR: parent process gone`) or
# watchdog-debounce-soak-9686.sh (`^<ts>[[:space:]]+ERROR: ...`).
dump_arm_diag() {  # <arm-label> <log-file> <wrap-pid> <runner-pid> <sbx-dir> <phase-summary> [shim-dir]
  local arm="${1:-?}" log_file="${2:-}" wrap_pid="${3:-}" runner_pid="${4:-}"
  local sbx_dir="${5:-}" phase="${6:-}" shim_dir="${7:-}"
  local bytes lines ps_row f val ent_n m_n fsz
  printf '  --- DIAG [%s] (%s) ---\n' "$arm" "$phase"
  if [[ -n "$log_file" && -f "$log_file" ]]; then
    bytes="$(wc -c "$log_file" 2>/dev/null | awk '{print $1}' || true)"
    lines="$(wc -l "$log_file" 2>/dev/null | awk '{print $1}' || true)"
    printf '    | log=%s bytes=%s lines=%s (tail <=16KiB / <=120 lines)\n' \
      "$log_file" "${bytes:-?}" "${lines:-?}"
    tail -c 16384 "$log_file" 2>/dev/null | tail -n 120 | awk '{ printf "    | %s\n", $0 }' || true
  else
    printf '    | log=%s (missing)\n' "${log_file:-<empty>}"
  fi
  printf '    | --- ps snapshot ---\n'
  if [[ -n "$wrap_pid" ]]; then
    ps_row="$(ps -o pid=,ppid=,stat=,etime=,args= -p "$wrap_pid" 2>/dev/null || true)"
    printf '    | wrap_pid=%s: %s\n' "$wrap_pid" "${ps_row:-<not in process table>}"
  fi
  if [[ -n "$runner_pid" ]]; then
    ps_row="$(ps -o pid=,ppid=,stat=,etime=,args= -p "$runner_pid" 2>/dev/null || true)"
    printf '    | runner_pid=%s: %s\n' "$runner_pid" "${ps_row:-<not in process table>}"
  fi
  if [[ -n "$sbx_dir" ]]; then
    ps -eo pid=,ppid=,stat=,etime=,args= 2>/dev/null \
      | _DIAG_SBX="$sbx_dir" _DIAG_TOK="${SLEEPTOK:+sleep $SLEEPTOK}" awk -v self="$$" '
        BEGIN { sbx = ENVIRON["_DIAG_SBX"]; tok = ENVIRON["_DIAG_TOK"]; n = 0 }
        $1 == self { next }
        (sbx != "" && index($0, sbx) > 0) || (tok != "" && index($0, tok) > 0) {
          if (++n <= 20) printf "    | %s\n", $0
        }
      ' || true
  fi
  if [[ -n "$shim_dir" && -d "$shim_dir" ]]; then
    printf '    | --- shim dir %s ---\n' "$shim_dir"
    ent_n=0
    for f in "$shim_dir"/*; do
      [[ -e "$f" || -L "$f" ]] || continue
      ent_n=$(( ent_n + 1 ))
      (( ent_n <= 15 )) || break
      if [[ -L "$f" ]]; then
        printf '    | entry %s (symlink)\n' "$(basename -- "$f")"
      elif [[ -f "$f" ]]; then
        fsz="$(wc -c "$f" 2>/dev/null | awk '{print $1}' || true)"
        printf '    | entry %s (%s bytes)\n' "$(basename -- "$f")" "${fsz:-?}"
      else
        printf '    | entry %s (other)\n' "$(basename -- "$f")"
      fi
    done
    m_n=0
    for f in "$shim_dir"/arm "$shim_dir"/hit "$shim_dir"/*.pid "$shim_dir"/*.count; do
      [[ -f "$f" && ! -L "$f" ]] || continue
      m_n=$(( m_n + 1 ))
      (( m_n <= 10 )) || break
      val=""
      IFS= read -r val < "$f" 2>/dev/null || true
      printf '    | shim %s=%s\n' "$(basename -- "$f")" "${val:-<empty>}"
    done
  fi
  printf '  --- END DIAG [%s] ---\n' "$arm"
}

pass() { echo "  PASS: $1"; PASS=$((PASS + 1)); }
fail() { echo "  FAIL: $1"; FAIL=$((FAIL + 1)); }

echo "=== test-all.sh orphan watchdog (#8993) + failure-output retention (#8940) ==="

# ---------------------------------------------------------------------------
# Source-level pins (mutation anchors). Every row states what a mutant would
# have to remove and stay green against.
# ---------------------------------------------------------------------------

# The run-path watchdog arm exists exactly once, sits AFTER flag parsing and
# BEFORE the lock acquisition, and arms only on the non-enumerate path.
arm_count=$(grep -c '_RUN_WD_PID=$!' "$TARGET" || true)
if [[ "$arm_count" == "1" ]]; then
  pass "watchdog armed exactly once (_RUN_WD_PID=\$! occurs once)"
else
  fail "expected exactly one run-path watchdog arm, found $arm_count"
fi

# Ordering: the arm precedes `tc_acquire "test-all"` — an orphan QUEUED on the
# lock must already be watched (the incident's queue-holding shape).
arm_line=$(grep -n '_RUN_WD_PID=$!' "$TARGET" | cut -d: -f1)
acq_line=$(grep -n 'tc_acquire "test-all"' "$TARGET" | cut -d: -f1)
if [[ -n "$arm_line" && -n "$acq_line" && "$arm_line" -lt "$acq_line" ]]; then
  pass "watchdog arm precedes the lock acquisition"
else
  fail "watchdog arm must precede the lock acquisition (arm=${arm_line:-none} acq=${acq_line:-none})"
fi

# Kill ordering inside the watchdog block: the in-flight suite children are
# signalled BEFORE the runner itself. Extracted by anchored range so a rename
# of either kill line fails loudly here.
wd_block="$(sed -n '/_RUN_WD_TOP_PID=\$\$/,/^fi$/p' "$TARGET")"
wd_loop="$(printf '%s\n' "$wd_block" | sed -n '/^    while :; do$/,/^    done$/p')"
wd_post="$(printf '%s\n' "$wd_block" | sed -n '/^    done$/,$p')"
wd_loop_code="$(printf '%s\n' "$wd_loop" | grep -vE '^[[:space:]]*#' || true)"
wd_post_code="$(printf '%s\n' "$wd_post" | grep -vE '^[[:space:]]*#' || true)"
kid_kill_line="$(printf '%s\n' "$wd_block" | grep -n 'kill -TERM "$_wd_kid"' | tail -1 | cut -d: -f1)"
top_kill_line="$(printf '%s\n' "$wd_block" | grep -n 'kill -TERM "$_RUN_WD_TOP_PID"' | head -1 | cut -d: -f1)"
if [[ -n "$kid_kill_line" && -n "$top_kill_line" && "$kid_kill_line" -lt "$top_kill_line" ]] \
   && grep -q 'kill -TERM "\$_wd_kid"' <<<"$wd_post_code"; then
  pass "watchdog kills in-flight suite children before the runner (TERM order)"
else
  fail "expected child-TERM loop before runner-TERM inside the watchdog post-break block (kid=${kid_kill_line:-none} top=${top_kill_line:-none})"
fi

# The poll loop actually polls: a `sleep` inside a `while` in the watchdog
# subshell is what makes liveness re-checked rather than evaluated once.
if printf '%s\n' "$wd_block" | grep -c >/dev/null 'while :; do' \
   && printf '%s\n' "$wd_block" | grep -c >/dev/null 'sleep "$_RUN_WD_POLL_S"'; then
  pass "watchdog liveness loop polls on _RUN_WD_POLL_S"
else
  fail "watchdog block must contain a polling loop (while + sleep _RUN_WD_POLL_S)"
fi

# The reparented/zombie-parent arm: the poll checks `ps -o stat=` for Z and
# re-reads the parent's lstart (pid-reuse). Removing either leaves a live
# corpse or a recycled pid reading as a live parent.
if printf '%s\n' "$wd_block" | grep -c >/dev/null 'stat= -p "\$_RUN_WD_PARENT_PID"' \
   && printf '%s\n' "$wd_block" | grep -c >/dev/null '_RUN_WD_PARENT_LSTART'; then
  pass "watchdog guards zombie-parent AND pid-reuse (stat check + lstart compare)"
else
  fail "watchdog must check zombie stat and parent lstart identity"
fi

# Disarm is spliced into the single EXIT trap (one trap per script, ADR-129).
if grep -q 'trap .*_run_wd_disarm.* EXIT' "$TARGET"; then
  pass "run watchdog disarm is spliced into the EXIT trap"
else
  fail "expected _run_wd_disarm inside the EXIT trap line"
fi

# Retention ordering in the trap: _run_log_retain MUST precede
# _soleur_scratch_cleanup — the source file lives inside the scratch root the
# cleanup deletes.
# The FULL chain trap, not the provisional one that precedes it (a bare scratch-cleanup trap near the top).
trap_line="$(grep -n '^trap .*_enum_wd_disarm.*EXIT$' "$TARGET" | head -1 | cut -d' ' -f2-)"
retain_pos="$(printf '%s' "$trap_line" | grep -bo '_run_log_retain' | head -1 | cut -d: -f1)"
scratch_pos="$(printf '%s' "$trap_line" | grep -bo '_soleur_scratch_cleanup' | head -1 | cut -d: -f1)"
if [[ -n "$retain_pos" && -n "$scratch_pos" && "$retain_pos" -lt "$scratch_pos" ]]; then
  pass "EXIT trap retains the in-flight log BEFORE scratch cleanup deletes it"
else
  fail "expected _run_log_retain before _soleur_scratch_cleanup in the EXIT trap (retain=${retain_pos:-none} scratch=${scratch_pos:-none})"
fi

# ---------------------------------------------------------------------------
# Sandbox builder — same splice discipline as killed-classification: fixture
# registrations replace the region between the acquire statement and the
# epilogue call; acquire + preamble are neutered. Plus scratch-root.sh — the
# tee'd suite logs live under the session root, so the lib must resolve.
# ---------------------------------------------------------------------------
FIXTURES="$TMP/fixtures"
FIXTURES_RE="$(ere_escape "$FIXTURES")"
mkdir -p "$FIXTURES"
printf '#!/usr/bin/env bash\nexit 0\n'                              > "$FIXTURES/ok.sh"
printf '#!/usr/bin/env bash\necho MARKER-FAIL-FX\nexit 1\n'         > "$FIXTURES/failfx.sh"
printf '#!/usr/bin/env bash\necho MARKER-KILLED-FX\nkill -TERM $$\n' > "$FIXTURES/killedfx.sh"
# The sleep duration is a UNIQUE-per-run token ($$-suffixed) so
# fixture-process sweeps can match it without touching an unrelated
# `sleep 60` on a shared box OR a parallel run of this same test in a
# sibling worktree — the bare `sleep <secs>` cmdline carries no fixture
# path, so the token is the only discriminator.
SLEEPTOK="617.$$"
SLEEPTOK_RE="^sleep $(ere_escape "$SLEEPTOK")\$"
printf '#!/usr/bin/env bash\necho MARKER-SLEEP-FX\nsleep %s\n' "$SLEEPTOK" > "$FIXTURES/sleepfx.sh"
# napfx keeps the run alive ~8s so the watchdog poll loop iterates several
# times against the fixture parent, then lets the run COMPLETE (rc=0) — the
# completion the debounce-transient arms assert on. The bare `sleep 8` needs
# no SLEEPTOK: it is self-limiting, so a leaked copy reaps itself; sweeps
# only need the token where a fixture could otherwise wedge forever.
printf '#!/usr/bin/env bash\necho MARKER-NAP-FX\nsleep 8\n' > "$FIXTURES/napfx.sh"

build_sandbox() {  # build_sandbox <out-dir> <arm>
  local dir="$1" arm="$2"
  mkdir -p "$dir/lib"
  cp "$TARGET" "$dir/test-all.sh" || return 1
  # The boundary lib is an EXPLICIT cp — the repo-write-boundary census
  # (row 28) enumerates runner-relocating suites by this literal shape and a
  # loop-carried copy reads as an undeclared sandbox.
  cp "$REPO_ROOT/scripts/lib/repo-write-boundary.sh" "$dir/lib/" || return 1
  cp "$REPO_ROOT/scripts/lib/infra-triggers.sh" "$dir/lib/" || return 1
  for lib in test-relevance-paths.sh scratch-root.sh test-contention.sh; do
    [[ -f "$REPO_ROOT/scripts/lib/$lib" ]] && cp "$REPO_ROOT/scripts/lib/$lib" "$dir/lib/" || true
  done
  python3 - "$dir/test-all.sh" "$arm" "$FIXTURES" <<'PY'
import sys
path, arm, fixtures = sys.argv[1:4]
s = open(path).read()

start_anchor = 'tc_acquire "test-all"'
end_anchor = 'tc_epilogue "${_TC_RUN_START_ENTRIES:-0}"'
assert s.count(start_anchor) == 1, "start anchor not unique"
assert s.count(end_anchor) == 1, "end anchor not unique"
i = s.index(start_anchor) + len(start_anchor)
j = s.index(end_anchor)

calls = {
    "clean":  [("okfx", "ok.sh")],
    "fail":   [("failfx", "failfx.sh")],
    "killed": [("killedfx", "killedfx.sh")],
    "sleep":  [("sleepfx", "sleepfx.sh")],
    "nap":    [("napfx", "napfx.sh")],
}[arm]
body = "\n" + "".join(
    f'run_suite "{label}" bash "{fixtures}/{script}"\n' for label, script in calls
)
s = s[:i] + body + s[j:]
s = s.replace('tc_acquire "test-all"', 'true "test-all"  # sandbox: lock neutered', 1)
import re
s = re.sub(r'^tc_preamble\b.*$', 'true  # sandbox: preamble neutered', s, count=1, flags=re.M)
open(path, "w").write(s)
PY
}

echo ""
echo "--- Part A: #8940 durable failure-output retention ---"

DURABLE="$TMP/durable-a"
SBX_A="$TMP/sbx-a"
build_sandbox "$SBX_A" fail || { echo "FATAL: sandbox build failed"; exit 2; }
out="$TMP/out-a.log"
rc=0
# env -u SOLEUR_SUBAGENT -u SOLEUR_SCRATCH_SESSION_ROOT -u SOLEUR_SCRATCH_OWNER_PID -u SOLEUR_SCRATCH_BASE -u TEST_GROUP -u MODE -u SCRIPTS_SHARD -u SOLEUR_TEST_FORCE_ALL: under an agent-run gate the refusal guard would
# bounce the sandbox run to exit 4 before any suite executes. TEST_GROUP/MODE/
# SCRIPTS_SHARD/SOLEUR_TEST_FORCE_ALL are the outer run's selection state — an
# inherited TEST_GROUP value (a shard, or the TEST_GROUP=affected alias of
# --affected) perturbs the sandbox's own selection and the run's fixture
# coverage.
env -u SOLEUR_SUBAGENT -u SOLEUR_SCRATCH_SESSION_ROOT -u SOLEUR_SCRATCH_OWNER_PID -u SOLEUR_SCRATCH_BASE -u TEST_GROUP -u MODE -u SCRIPTS_SHARD -u SOLEUR_TEST_FORCE_ALL TEST_TIMING_LOG=/dev/null SOLEUR_TEST_ALL_LOG_DIR="$DURABLE" SOLEUR_TEST_ALL_WD_POLL_S=1 bash "$SBX_A/test-all.sh" >"$out" 2>&1 || rc=$?

if [[ "$rc" != "0" ]]; then
  pass "failing-suite run exits non-zero (rc=$rc)"
else
  fail "failing-suite run should exit non-zero, got 0"
fi

# The [FAIL] summary line carries the durable path; the file exists OUTSIDE
# the scratch root and contains the suite's own marker.
fail_line="$(grep -E '^\[FAIL\] failfx' "$out" | head -1)"
if printf '%s' "$fail_line" | grep -c >/dev/null 'log='; then
  pass "[FAIL] line prints a durable log= path"
else
  fail "[FAIL] line missing log= path — got: ${fail_line:-<no FAIL line>}"
fi
durable_path="$(printf '%s' "$fail_line" | grep -o 'log=[^ ]*' | head -1 | cut -d= -f2-)"
if [[ -n "$durable_path" && -f "$durable_path" ]]; then
  pass "durable artifact exists at the printed path"
else
  fail "durable artifact missing at printed path '${durable_path:-<none>}'"
fi
if [[ -n "$durable_path" ]] && grep -q 'MARKER-FAIL-FX' "$durable_path" 2>/dev/null; then
  pass "durable artifact contains the suite's own marker"
else
  fail "durable artifact lacks MARKER-FAIL-FX"
fi
# The durable path is outside the scratch root — survives cleanup.
if [[ -n "$durable_path" && "$durable_path" == "$DURABLE/"* ]]; then
  pass "durable path resolves under SOLEUR_TEST_ALL_LOG_DIR (outside scratch root)"
else
  fail "durable path '${durable_path:-<none>}' not under $DURABLE"
fi

# Mid-suite termination: TERM the runner while a suite sleeps; the EXIT-trap
# arm must retain the in-flight tee'd log.
DURABLE_B="$TMP/durable-b"
SBX_B="$TMP/sbx-b"
build_sandbox "$SBX_B" sleep || { echo "FATAL: sandbox build failed"; exit 2; }
out="$TMP/out-b.log"
env -u SOLEUR_SUBAGENT -u SOLEUR_SCRATCH_SESSION_ROOT -u SOLEUR_SCRATCH_OWNER_PID -u SOLEUR_SCRATCH_BASE -u TEST_GROUP -u MODE -u SCRIPTS_SHARD -u SOLEUR_TEST_FORCE_ALL TEST_TIMING_LOG=/dev/null SOLEUR_TEST_ALL_LOG_DIR="$DURABLE_B" SOLEUR_TEST_ALL_WD_POLL_S=1 bash "$SBX_B/test-all.sh" >"$out" 2>&1 &
RUNNER_PID=$!
deadline=$(( SECONDS + 15 ))
while ! grep -q 'MARKER-SLEEP-FX' "$out" 2>/dev/null && (( SECONDS < deadline )); do
  sleep 0.2
done
kill -TERM "$RUNNER_PID" 2>/dev/null || true
wait "$RUNNER_PID" 2>/dev/null || true
if grep -q 'mid-termination retention:' "$out"; then
  pass "mid-suite termination emits the retention line"
else
  fail "no '[suite-log] mid-termination retention' line on TERM'd run"
fi
retained="$(ls "$DURABLE_B"/*/sleepfx.log 2>/dev/null | head -1)"
if [[ -n "$retained" ]] && grep -q 'MARKER-SLEEP-FX' "$retained"; then
  pass "mid-suite termination retains a durable log containing the marker"
else
  fail "mid-suite termination produced no durable sleepfx.log with the marker"
fi
# A TERM'd runner exits without reaping its in-flight suite children (they
# reparent) — that is pre-existing behaviour the #8993 watchdog addresses only
# on the parent-death path. Clean the fixture's leftovers HERE so the
# Part-B sweep below cannot match a process this arm left behind.
for leftover in $(pgrep -f "$FIXTURES/sleepfx\.sh" 2>/dev/null); do
  kill -KILL "$leftover" 2>/dev/null || true
done
pkill -f "sleep $SLEEPTOK" 2>/dev/null || true

# Clean run: no durable artifacts.
DURABLE_C="$TMP/durable-c"
SBX_C="$TMP/sbx-c"
build_sandbox "$SBX_C" clean || { echo "FATAL: sandbox build failed"; exit 2; }
out="$TMP/out-c.log"
rc=0
env -u SOLEUR_SUBAGENT -u SOLEUR_SCRATCH_SESSION_ROOT -u SOLEUR_SCRATCH_OWNER_PID -u SOLEUR_SCRATCH_BASE -u TEST_GROUP -u MODE -u SCRIPTS_SHARD -u SOLEUR_TEST_FORCE_ALL TEST_TIMING_LOG=/dev/null SOLEUR_TEST_ALL_LOG_DIR="$DURABLE_C" SOLEUR_TEST_ALL_WD_POLL_S=1 bash "$SBX_C/test-all.sh" >"$out" 2>&1 || rc=$?
if [[ "$rc" == "0" ]]; then
  pass "clean run exits 0"
else
  fail "clean run should exit 0, got $rc"
fi
if [[ -n "$(find "$DURABLE_C" -type f 2>/dev/null | head -1)" ]]; then
  fail "clean run left durable artifacts under $DURABLE_C"
else
  pass "clean run creates no durable artifacts"
fi

echo ""
echo "--- Part B: #8993 orphan watchdog ---"

# B1: a run whose PARENT dies mid-suite is terminated by the watchdog —
# runner AND in-flight suite children gone within ~2 polls + the TERM grace.
DURABLE_D="$TMP/durable-d"
SBX_D="$TMP/sbx-d"
build_sandbox "$SBX_D" sleep || { echo "FATAL: sandbox build failed"; exit 2; }
out="$TMP/out-d.log"
# A wrapping subshell is the runner's killable parent. The trailing `wait`
# is LOAD-BEARING: a `( cmd )` subshell whose body is a single command is
# exec-optimised by bash — the subshell process would BECOME the runner, so
# killing "the parent" would TERM the runner directly and the watchdog's
# parent-death path would never be exercised (measured: the runner died and
# the watchdog never printed, because it had been disarmed by the runner's
# own EXIT trap).
( env -u SOLEUR_SUBAGENT -u SOLEUR_SCRATCH_SESSION_ROOT -u SOLEUR_SCRATCH_OWNER_PID -u SOLEUR_SCRATCH_BASE -u TEST_GROUP -u MODE -u SCRIPTS_SHARD -u SOLEUR_TEST_FORCE_ALL TEST_TIMING_LOG=/dev/null SOLEUR_TEST_ALL_LOG_DIR="$DURABLE_D" SOLEUR_TEST_ALL_WD_POLL_S=1 SOLEUR_TEST_ALL_WD_FAILS_N=1 bash "$SBX_D/test-all.sh" >"$out" 2>&1; wait ) &
WRAP_PID=$!
deadline=$(( SECONDS + 15 ))
while ! grep -q 'MARKER-SLEEP-FX' "$out" 2>/dev/null && (( SECONDS < deadline )); do
  sleep 0.2
done
# Resolve the runner pid (the subshell's only child) and its suite children.
RUNNER_PID="$(pgrep -P "$WRAP_PID" 2>/dev/null | head -1)"
if [[ -z "$RUNNER_PID" ]]; then
  fail "could not resolve the sandbox runner pid under the wrapper"
else
  SUITE_CHILD="$(pgrep -P "$RUNNER_PID" 2>/dev/null | wc -l | tr -d ' ')"
  kill -TERM "$WRAP_PID" 2>/dev/null
  # Parent dead → watchdog fires within ~1 poll (FAILS_N=1 pins the
  # pre-debounce detection bound) + deciding-poll re-verify + the TERM →
  # grace(~5s) → KILL chain. 25s, not 12s: the chain is ~10s post-debounce
  # and this arm shares the box with concurrent suites.
  deadline=$(( SECONDS + 25 ))
  while kill -0 "$RUNNER_PID" 2>/dev/null && (( SECONDS < deadline )); do
    sleep 0.2
  done
  if kill -0 "$RUNNER_PID" 2>/dev/null; then
    fail "orphaned runner survived parent death (still alive after ${deadline}s window)"
  else
    pass "orphaned runner is terminated after parent death"
  fi
  # Children were killed too — no suite/tee survives reparented.
  leftover="$(pgrep -f "$FIXTURES/sleepfx.sh" 2>/dev/null | head -1)"
  if [[ -n "$leftover" ]]; then
    fail "in-flight suite child survived the orphan reap (pid $leftover)"
    kill -KILL "$leftover" 2>/dev/null || true
  else
    pass "in-flight suite children are terminated with the orphaned run"
  fi
  if grep -q '#8993' "$out"; then
    pass "orphan reap is announced on stderr"
  else
    fail "no '#8993' orphan line in runner output"
  fi
fi
# The watchdog sweeps TRANSITIVE descendants (the _wd_descendants awk
# walk): the suite's own `sleep $SLEEPTOK` grandchild should already be
# reaped — sweep anyway, belt-and-braces on a shared box.
pkill -f "sleep $SLEEPTOK" 2>/dev/null || true

# B2: a live parent is never reaped — the run completes normally.
SBX_E="$TMP/sbx-e"
build_sandbox "$SBX_E" clean || { echo "FATAL: sandbox build failed"; exit 2; }
out="$TMP/out-e.log"
rc=0
env -u SOLEUR_SUBAGENT -u SOLEUR_SCRATCH_SESSION_ROOT -u SOLEUR_SCRATCH_OWNER_PID -u SOLEUR_SCRATCH_BASE -u TEST_GROUP -u MODE -u SCRIPTS_SHARD -u SOLEUR_TEST_FORCE_ALL TEST_TIMING_LOG=/dev/null SOLEUR_TEST_ALL_LOG_DIR="$TMP/durable-e" SOLEUR_TEST_ALL_WD_POLL_S=1 bash "$SBX_E/test-all.sh" >"$out" 2>&1 || rc=$?
# Pin the WATCHDOG's reap line (`orphaned test-all run ...`), never the bare
# word 'orphaned' — the orphan-process-reaper epilogue's `look orphaned`
# report (unrelated subsystem, fires whenever the box carries stale
# processes) false-trips the looser pattern on a dirty box.
if [[ "$rc" == "0" ]] && ! grep -q 'orphaned test-all run' "$out"; then
  pass "live-parent run completes normally — watchdog never fires"
else
  fail "live-parent run broke (rc=$rc) or emitted an orphan line"
fi

# B3: the documented opt-out skips the arm and SAYS SO — a silent skip would
# make "fired" and "never armed" indistinguishable.
out="$TMP/out-e2.log"
rc=0
env -u SOLEUR_SUBAGENT -u SOLEUR_SCRATCH_SESSION_ROOT -u SOLEUR_SCRATCH_OWNER_PID -u SOLEUR_SCRATCH_BASE -u TEST_GROUP -u MODE -u SCRIPTS_SHARD -u SOLEUR_TEST_FORCE_ALL SOLEUR_TEST_ALL_ALLOW_ORPHAN=1 TEST_TIMING_LOG=/dev/null SOLEUR_TEST_ALL_LOG_DIR="$TMP/durable-e2" SOLEUR_TEST_ALL_WD_POLL_S=1 bash "$SBX_E/test-all.sh" >"$out" 2>&1 || rc=$?
if grep -q 'SOLEUR_TEST_ALL_ORPHAN_WATCHDOG_DISABLED' "$out"; then
  pass "opt-out emits the named DISABLED banner"
else
  fail "SOLEUR_TEST_ALL_ALLOW_ORPHAN=1 produced no opt-out banner"
fi
# ...and the watchdog subshell is disarmed on exit — no stray poll survives.
stray="$(pgrep -f "$SBX_E/test-all.sh" 2>/dev/null | head -1)"
if [[ -z "$stray" ]]; then
  pass "watchdog disarms on normal exit (no stray sandbox processes)"
else
  fail "a sandbox process outlived the run (pid $stray)"
  kill -KILL "$stray" 2>/dev/null || true
fi

# ---------------------------------------------------------------------------
# Durable-log age GC (#9117). `_gc_durable_logs` is defined beside the other
# durable-log state (outside the spliced window) and CALLED after tc_acquire
# (inside it), so sandbox copies never run it against a real /var/tmp. The arms
# below extract the function by anchored range and drive it directly against a
# fixture namespace — nothing outside $TMP is ever a candidate.
# ---------------------------------------------------------------------------
echo "--- durable-log GC (#9117) ---"
gc_fn="$(sed -n '/^_gc_durable_logs() {/,/^}/p' "$TARGET")"
if [[ -n "$gc_fn" ]]; then
  pass "_gc_durable_logs is defined in test-all.sh"
else
  fail "_gc_durable_logs is missing from test-all.sh (no age reap for the durable log namespace)"
fi

GCNS="$TMP/gc/soleur-test-all-logs"; GCOTHER="$TMP/gc/other-logs"
mkdir -p "$GCNS" "$GCOTHER" "$TMP/gc/victim"; : > "$TMP/gc/victim/keep"
mk_gc_dir() { # <ns> <name> <age-days>
  mkdir -p "$1/$2"; : > "$1/$2/suite.log"
  touch -d "-$3 days" "$1/$2/suite.log" "$1/$2"
}
mk_gc_dir "$GCNS" "repo-111-1700000000" 20    # old, shaped like a run dir  -> reaped
mk_gc_dir "$GCNS" "repo-222-1700000001" 0     # fresh                       -> kept
mk_gc_dir "$GCNS" "repo-333-1700000002" 13    # inside the 14-day window    -> kept
mk_gc_dir "$GCNS" "notarun"                  20   # old, wrong shape         -> kept
mk_gc_dir "$GCNS" "repo-444-17x"              20  # old, non-numeric epoch   -> kept
: > "$GCNS/stray-1-2"; touch -d '-20 days' "$GCNS/stray-1-2"                  # old FILE -> kept
ln -s "$TMP/gc/victim" "$GCNS/repo-555-1700000003"                            # symlink to a dir -> kept, target untouched
touch -h -d '-20 days' "$GCNS/repo-555-1700000003"
mk_gc_dir "$GCOTHER" "repo-666-1700000004" 20 # same shape, WRONG namespace  -> kept

gc_run() { bash -c "set -uo pipefail; $gc_fn; _gc_durable_logs \"\$1\" \"\$2\"" _ "$1" "$2"; }
if [[ -n "$gc_fn" ]]; then
  gc_rc=0; gc_run "$GCNS" 14 >/dev/null 2>&1 || gc_rc=$?
  [[ "$gc_rc" == "0" && ! -e "$GCNS/repo-111-1700000000" ]] \
    && pass "GC reaps a run dir untouched for more than 14 days" || fail "old run dir not reaped (rc=$gc_rc)"
  [[ -d "$GCNS/repo-222-1700000001" && -d "$GCNS/repo-333-1700000002" ]] \
    && pass "GC keeps fresh and 13-day-old run dirs (window honoured)" || fail "GC reaped a dir inside the window"
  [[ -d "$GCNS/notarun" && -d "$GCNS/repo-444-17x" && -f "$GCNS/stray-1-2" ]] \
    && pass "GC keeps old entries that are not <label>-<pid>-<epoch> directories" || fail "GC reaped an entry outside the run-dir shape"
  [[ -L "$GCNS/repo-555-1700000003" && -f "$TMP/gc/victim/keep" ]] \
    && pass "GC never follows or removes a symlink (target untouched)" || fail "GC touched a symlinked entry"
  gc_run "$GCOTHER" 14 >/dev/null 2>&1 || true
  [[ -d "$GCOTHER/repo-666-1700000004" ]] \
    && pass "GC refuses any namespace not named soleur-test-all-logs" || fail "GC reaped outside the dedicated namespace"
  mk_gc_dir "$GCNS" "repo-777-1700000005" 20   # old + well-shaped: only an invalid window protects it
  gc_run "$GCNS" "x14" >/dev/null 2>&1 || true
  gc_run "$GCNS" "0" >/dev/null 2>&1 || true
  [[ -d "$GCNS/repo-777-1700000005" ]] \
    && pass "GC with a non-numeric or zero window reaps nothing (fail closed)" || fail "GC reaped on an invalid window"
fi
gc_call_line="$(grep -n '_gc_durable_logs "' "$TARGET" | head -1 | cut -d: -f1)"
acq_line2="$(grep -n 'tc_acquire "test-all"' "$TARGET" | head -1 | cut -d: -f1)"
if [[ -n "$gc_call_line" && -n "$acq_line2" && "$gc_call_line" -gt "$acq_line2" ]] \
   && grep -F '_gc_durable_logs "' "$TARGET" | grep -cF >/dev/null '${SOLEUR_SCRATCH_BASE:-/var/tmp}/soleur-test-all-logs'; then
  pass "GC runs after the lock acquisition, on the default namespace only (never SOLEUR_TEST_ALL_LOG_DIR)"
else
  fail "GC call must follow tc_acquire and target the default soleur-test-all-logs namespace (call=${gc_call_line:-none} acq=${acq_line2:-none})"
fi

# ---------------------------------------------------------------------------
# Part C: #9686 — parent-death watchdog debounce. A single anomalous poll
# (transient `kill -0` ESRCH / one-shot `stat==Z` / sampled `lstart` mismatch
# under fork churn) must not reap a live-parent run; N CONSECUTIVE failed
# polls still must. `ps` resolves via PATH at every call inside the watchdog
# subshell, so a shim directory prepended to PATH injects forged answers for
# the watched parent pid only. `kill -0` is a bash builtin and cannot be
# shimmed — the recorded seam limit for these arms.
# ---------------------------------------------------------------------------
echo ""
echo "--- Part C: #9686 watchdog debounce ---"

# C.1 — source-level pins (plan 1.1). The verdict is ONE per-poll _wd_bad
# over the three parent legs feeding a consecutive counter — a mutant that
# kept any `|| break`/`&& break` would still fire on poll 1.
if grep -qE '^\s*_RUN_WD_FAILS_N="\$\{SOLEUR_TEST_ALL_WD_FAILS_N' "$TARGET"; then
  pass "debounce knob _RUN_WD_FAILS_N is declared from SOLEUR_TEST_ALL_WD_FAILS_N"
else
  fail "missing _RUN_WD_FAILS_N declaration bound to SOLEUR_TEST_ALL_WD_FAILS_N"
fi
if grep -qE '^\s*\[\[ "\$_RUN_WD_FAILS_N" =~ \^\[0-9\]\+\$ \]\]' "$TARGET"; then
  pass "_RUN_WD_FAILS_N carries the same numeric-floor parse idiom as _RUN_WD_POLL_S"
else
  fail "_RUN_WD_FAILS_N lacks the ^[0-9]+$ + 10# numeric-floor parse"
fi
break_forms="$(printf '%s\n' "$wd_block" | grep -cE '(\|\||&&)[[:space:]]+break' || true)"
if [[ "$break_forms" == "0" ]]; then
  pass "no single-poll ||/&&-break forms remain in the watchdog block"
else
  fail "watchdog still has $break_forms ||/&&-break forms — single-poll fire path intact"
fi
# Totality, not spelling: there is exactly ONE break in the whole block —
# the threshold `if … then break`. A rogue `if …; then break; fi` or `exit`
# added outside the counter escapes the spelling pin above, not this count.
break_total="$(printf '%s\n' "$wd_block" | grep -cE '^[[:space:]]+break;?[[:space:]]*$' || true)"
if [[ "$break_total" == "1" ]]; then
  pass "exactly one break statement exists in the watchdog block (the threshold fire)"
else
  fail "watchdog block has $break_total break statements, want exactly 1 — an uncountered fire path exists"
fi
init_counters="$(printf '%s\n' "$wd_block" | grep -cE '^[[:space:]]+_wd_(top_)?fails=0' || true)"
if [[ "$init_counters" == "5" ]]; then
  pass "all 5 counter-reset sites present (_wd_fails/_wd_top_fails init, both healthy-poll resets, re-verify recovery)"
else
  fail "counter-reset sites changed: found $init_counters _wd_*fails=0 lines, want exactly 5"
fi
if grep -q "printf 'WARN: parent-liveness poll failed" <<<"$wd_block"; then
  pass "per-failure WARN diagnostic is a real printf naming the failed leg"
else
  fail "no 'WARN: parent-liveness poll failed' printf in the watchdog block"
fi
if grep -q "printf 'WARN: runner-liveness poll failed" <<<"$wd_block"; then
  pass "runner-liveness leg participates in the same counter+WARN shape"
else
  fail "no 'WARN: runner-liveness poll failed' printf — runner leg not debounced"
fi
# Sliced C.1 pins (#9791): separate wd_loop_code and wd_post_code (comments
# stripped) so a deletion in one leg cannot hide behind the other leg's code.
if [[ -n "$wd_loop_code" && -n "$wd_post_code" ]]; then
  pass "watchdog block cleanly slices into non-empty loop and post-break code regions"
else
  fail "failed to slice watchdog block into loop and post-break code regions"
fi
if grep -qE '^[[:space:]]+_wd_tstat="\$\(ps -o stat= -p "\$_RUN_WD_TOP_PID"' <<<"$wd_loop_code" \
   && grep -qF 'if [[ "$_wd_tstat" == Z* ]]; then' <<<"$wd_loop_code" \
   && grep -qE '^[[:space:]]+_wd_top_bad=zombie$' <<<"$wd_loop_code"; then
  pass "in-loop runner-liveness leg checks runner zombie stat (ps -o stat= + == Z* -> zombie)"
else
  fail "in-loop runner-liveness leg lacks complete ps -o stat= + == Z* -> _wd_top_bad=zombie check"
fi
if grep -qF '[[ -z "$_wd_tstat" ]] && ! kill -0 "$_RUN_WD_TOP_PID"' <<<"$wd_loop_code"; then
  pass "in-loop runner-liveness leg re-checks kill -0 when runner stat read is empty"
else
  fail "in-loop runner-liveness leg missing empty-stat kill -0 re-check"
fi
if grep -qF '[[ -z "$_wd_tlstart" ]] && ! kill -0 "$_RUN_WD_TOP_PID"' <<<"$wd_loop_code"; then
  pass "in-loop runner-liveness leg re-checks kill -0 when runner lstart read is empty"
else
  fail "in-loop runner-liveness leg missing empty-lstart kill -0 re-check"
fi
if awk '/^[[:space:]]+_wd_reap_retained_kids([[:space:]]*;|[[:space:]]*$)/ { want=1; next }
        want && /^[[:space:]]+exit 0([[:space:]]*$)/ { ok=1; exit 0 }
        want { want=0 }
        END { exit(ok ? 0 : 1) }' <<<"$wd_loop_code"; then
  pass "in-loop runner-death threshold dispatches through _wd_reap_retained_kids followed by exit 0"
else
  fail "in-loop runner-death threshold missing _wd_reap_retained_kids + exit 0"
fi
_loop_reset_ln="$(grep -nE '^[[:space:]]+_wd_top_fails=0$' <<<"$wd_loop_code" | head -1 | cut -d: -f1)"
_loop_snap_ln="$(grep -nE '^[[:space:]]+_wd_kids_new="\$\(pgrep -P "\$_RUN_WD_TOP_PID"' <<<"$wd_loop_code" | head -1 | cut -d: -f1)"
if [[ -n "$_loop_reset_ln" && -n "$_loop_snap_ln" && "$_loop_snap_ln" -gt "$_loop_reset_ln" ]]; then
  pass "in-loop _wd_kids snapshot refreshes only after runner liveness/identity passes (_wd_top_fails=0)"
else
  fail "in-loop _wd_kids snapshot must occur after _wd_top_fails=0 (reset=${_loop_reset_ln:-none} snap=${_loop_snap_ln:-none})"
fi
_post_before_gone="$(awk '/ERROR: parent process gone/ { exit } { print }' <<<"$wd_post_code")"
if grep -qE '\[\[ "\$\(ps -o stat= -p "\$_RUN_WD_TOP_PID".*== Z\* \]\]' <<<"$_post_before_gone"; then
  pass "post-break parent-death block checks runner zombie stat (== Z*) before parent-gone announce"
else
  fail "post-break parent-death block lacks ps -o stat= ... == Z* dead/zombie guard before parent-gone announce"
fi
if grep -qF '[[ -z "$_wd_now" ]] && ! kill -0 "$_RUN_WD_TOP_PID"' <<<"$_post_before_gone"; then
  pass "post-break parent-death block re-checks kill -0 when runner lstart read is empty"
else
  fail "post-break parent-death block missing empty-_wd_now kill -0 re-check before parent-gone announce"
fi
_post_reap_exit_cnt="$(awk '/^[[:space:]]+_wd_reap_retained_kids([[:space:]]*;|[[:space:]]*$)/ { want=1; next }
                            want && /^[[:space:]]+exit 0([[:space:]]*$)/ { c++; want=0; next }
                            want { want=0 }
                            END { print c+0 }' <<<"$_post_before_gone")"
if (( _post_reap_exit_cnt >= 3 )); then
  pass "post-break dead-runner guards dispatch through _wd_reap_retained_kids + exit 0 (${_post_reap_exit_cnt} sites before parent-gone)"
else
  fail "post-break dead-runner guards expected >=3 _wd_reap_retained_kids + exit 0 sites before parent-gone (got ${_post_reap_exit_cnt})"
fi

# C.2 — real parent death under the DEFAULT debounce still reaps (plan 1.3):
# ~N polls to detect + the unchanged TERM->grace->KILL chain (~8-11s).
DURABLE_C2="$TMP/durable-c2"
SBX_C2="$TMP/sbx-c2"
build_sandbox "$SBX_C2" sleep || { echo "FATAL: sandbox build failed"; exit 2; }
out="$TMP/out-c2.log"
( env -u SOLEUR_SUBAGENT -u SOLEUR_SCRATCH_SESSION_ROOT -u SOLEUR_SCRATCH_OWNER_PID -u SOLEUR_SCRATCH_BASE -u TEST_GROUP -u MODE -u SCRIPTS_SHARD -u SOLEUR_TEST_FORCE_ALL TEST_TIMING_LOG=/dev/null SOLEUR_TEST_ALL_LOG_DIR="$DURABLE_C2" SOLEUR_TEST_ALL_WD_POLL_S=1 bash "$SBX_C2/test-all.sh" >"$out" 2>&1; wait ) &
WRAP_PID=$!
deadline=$(( SECONDS + 15 ))
while ! grep -q 'MARKER-SLEEP-FX' "$out" 2>/dev/null && (( SECONDS < deadline )); do
  sleep 0.2
done
RUNNER_PID="$(pgrep -P "$WRAP_PID" 2>/dev/null | head -1)"
if [[ -z "$RUNNER_PID" ]]; then
  fail "could not resolve the default-N sandbox runner pid under the wrapper"
else
  kill -TERM "$WRAP_PID" 2>/dev/null
  deadline=$(( SECONDS + 25 ))
  while kill -0 "$RUNNER_PID" 2>/dev/null && (( SECONDS < deadline )); do
    sleep 0.2
  done
  if kill -0 "$RUNNER_PID" 2>/dev/null; then
    fail "orphaned runner survived parent death under default debounce (still alive at ${deadline}s)"
  else
    pass "orphaned runner is terminated after parent death under default debounce (N=3)"
  fi
  leftover="$(pgrep -f "$FIXTURES/sleepfx.sh" 2>/dev/null | head -1)"
  if [[ -n "$leftover" ]]; then
    fail "in-flight suite child survived the default-N orphan reap (pid $leftover)"
    kill -KILL "$leftover" 2>/dev/null || true
  else
    pass "in-flight suite children are reaped under default debounce"
  fi
  if grep -q 'parent process gone' "$out"; then
    pass "default-N reap emits the unchanged 'parent process gone' line"
  else
    fail "no 'parent process gone' line under the default-N reap"
  fi
fi
pkill -f "sleep $SLEEPTOK" 2>/dev/null || true

# --- ps PATH-shim (#9686) ----------------------------------------------------
# Forges stat=/lstart= answers for the watched parent pid only; every other
# query passes through to the real binary. The parent pid reaches the shim
# through a FILE (not an env var): the wrapper subshell's pid does not exist
# until after `&`, and env is captured at exec — the wrapper writes it via
# the nested-bash $PPID idiom (same one the watchdog uses for _wd_self).
SHIMBIN="$TMP/shimbin"; mkdir -p "$SHIMBIN"
REAL_PS="$(command -v ps)"
cat > "$SHIMBIN/ps" <<'SHIM'
#!/usr/bin/env bash
set -uo pipefail
mode="${WD_SHIM_MODE:-}"
dir="${WD_SHIM_DIR:-}"
real="${WD_SHIM_REAL_PS:-/bin/ps}"
parent=""
[[ -n "${WD_SHIM_PIDFILE:-}" && -f "$WD_SHIM_PIDFILE" ]] \
  && parent="$(cat "$WD_SHIM_PIDFILE" 2>/dev/null)"
fmt=""; pid=""; prev=""
for a in "$@"; do
  case "$prev" in
    -o) fmt="$a" ;;
    -p) pid="$a" ;;
  esac
  prev="$a"
done
bump() {
  local n
  n=$(( $(cat "$dir/$1" 2>/dev/null || echo 0) + 1 ))
  printf '%s' "$n" > "$dir/$1"
  printf '%s' "$n"
}
if [[ "$mode" == "runner-lstart-delay" ]]; then
  if [[ -n "$dir" && -n "$parent" && "$pid" == "$parent" \
        && "$fmt" == lstart=* && -f "$dir/arm" && ! -f "$dir/hit" ]]; then
    out_ps="$("$real" "$@" 2>/dev/null || true)"
    : > "$dir/hit"
    _rel_i=0
    while [[ ! -f "$dir/release" ]] && (( _rel_i < 300 )); do
      sleep 0.05
      _rel_i=$(( _rel_i + 1 ))
    done
    [[ -n "$out_ps" ]] && printf '%s\n' "$out_ps"
    exit 0
  fi
elif [[ -n "$mode" && -n "$dir" && -n "$parent" && "$pid" == "$parent" ]]; then
  case "$fmt" in
    stat=*)
      n="$(bump stat.count)"
      case "$mode" in
        zstat-once) [[ "$n" == "1" ]] && { printf 'Z\n'; : > "$dir/fired.$n"; exit 0; } ;;
        zstat-alt)  (( n % 2 == 1 )) && { printf 'Z\n'; : > "$dir/fired.$n"; exit 0; } ;;
        zstat-all)  { printf 'Z\n'; : > "$dir/fired.$n"; exit 0; } ;;
        zstat-n3)   (( n <= 3 )) && { printf 'Z\n'; : > "$dir/fired.$n"; exit 0; } ;;
      esac
      ;;
    lstart=*)
      n="$(bump lstart.count)"
      if [[ "$mode" == "lstart-forge" && "$n" == "2" ]]; then
        printf 'Thu Jan  1 00:00:00 1970\n'; : > "$dir/fired"; exit 0
      fi
      ;;
  esac
fi
exec "$real" "$@"
SHIM
chmod +x "$SHIMBIN/ps"

# shim_nap <sbx> <mode> <sdir> <out-log> — launches a nap-armed sandbox run
# under the ps shim; returns via SHIM_RC the wrapper's exit status.
shim_nap() {
  local sbx="$1" mode="$2" sdir="$3" out="$4" wp deadline
  assert_fixture_dir "$sdir"
  assert_fixture_dir "$out"
  mkdir -p "$sdir"
  ( bash -c 'printf "%s" "$PPID" > "$1"' _ "$sdir/parent.pid"
    env -u SOLEUR_SUBAGENT -u SOLEUR_SCRATCH_SESSION_ROOT -u SOLEUR_SCRATCH_OWNER_PID -u SOLEUR_SCRATCH_BASE -u TEST_GROUP -u MODE -u SCRIPTS_SHARD -u SOLEUR_TEST_FORCE_ALL \
      PATH="$SHIMBIN:$PATH" WD_SHIM_MODE="$mode" WD_SHIM_DIR="$sdir" \
      WD_SHIM_PIDFILE="$sdir/parent.pid" WD_SHIM_REAL_PS="$REAL_PS" \
      TEST_TIMING_LOG=/dev/null SOLEUR_TEST_ALL_LOG_DIR="$TMP/durable-$mode" SOLEUR_TEST_ALL_WD_POLL_S=1 \
      bash "$sbx/test-all.sh" >"$out" 2>&1
    # The trailing `wait` is load-bearing (kills the exec-optimisation that
    # would make this subshell become the runner) — but a bare `wait`'s rc
    # is always 0, so the runner's real exit goes to a file instead.
    printf '%s' "$?" > "$sdir/runner.rc"; wait ) &
  wp=$!
  deadline=$(( SECONDS + 40 ))
  while kill -0 "$wp" 2>/dev/null && (( SECONDS < deadline )); do sleep 0.2; done
  if kill -0 "$wp" 2>/dev/null; then
    kill -KILL "$wp" 2>/dev/null || true
    SHIM_RC=124
  elif [[ -f "$sdir/runner.rc" ]]; then
    wait "$wp" 2>/dev/null || true
    SHIM_RC="$(cat "$sdir/runner.rc" 2>/dev/null || echo 126)"
  else
    SHIM_RC=125  # runner died before writing its rc — a reap class, not a pass
  fi
}

# C.4 — a single forged zombie-stat poll is absorbed (plan 1.4).
SBX_C4="$TMP/sbx-c4"
build_sandbox "$SBX_C4" nap || { echo "FATAL: sandbox build failed"; exit 2; }
shim_nap "$SBX_C4" zstat-once "$TMP/shim-zstat-once" "$TMP/out-c4.log"
if [[ "$SHIM_RC" == "0" ]] && ! grep -qE 'parent process gone|runner died untrappably' "$TMP/out-c4.log"; then
  pass "a single forged zombie-stat poll does not reap a live-parent run"
else
  fail "one anomalous stat read reaped a live-parent run (rc=$SHIM_RC, log $TMP/out-c4.log)"
fi
if [[ -f "$TMP/shim-zstat-once/fired.1" ]]; then
  pass "zstat-once injection marker exists — the transient was actually delivered"
else
  fail "zstat-once shim never fired — arm is vacuous"
fi
if grep -q 'leg=zombie, 1/' "$TMP/out-c4.log"; then
  pass "the forged read is consumed as a zombie-leg WARN at count 1"
else
  fail "no 'leg=zombie, 1/N' WARN — the verdict never saw the injected read"
fi

# C.5 — a single forged lstart (pid-reuse look-alike) is absorbed (plan 1.5).
SBX_C5="$TMP/sbx-c5"
build_sandbox "$SBX_C5" nap || { echo "FATAL: sandbox build failed"; exit 2; }
shim_nap "$SBX_C5" lstart-forge "$TMP/shim-lstart-forge" "$TMP/out-c5.log"
if [[ "$SHIM_RC" == "0" ]] && ! grep -qE 'parent process gone|runner died untrappably' "$TMP/out-c5.log"; then
  pass "a single forged lstart mismatch does not reap a live-parent run"
else
  fail "one anomalous lstart read reaped a live-parent run (rc=$SHIM_RC, log $TMP/out-c5.log)"
fi
if [[ -f "$TMP/shim-lstart-forge/fired" ]]; then
  pass "lstart-forge injection marker exists — the transient was actually delivered"
else
  fail "lstart-forge shim never fired — arm is vacuous"
fi

# C.6 — non-consecutive failures never accumulate (plan 1.6): alternating
# forged stat reads reset the counter every other poll. The WARN counter is
# the discriminator — outcome alone CANNOT separate consecutive from
# cumulative (a cumulative mutant reaches N on a forged poll, then the
# deciding-poll re-verify reads healthy and resets: same no-fire result,
# but the log carries the counter's own arithmetic).
SBX_C6="$TMP/sbx-c6"
build_sandbox "$SBX_C6" nap || { echo "FATAL: sandbox build failed"; exit 2; }
shim_nap "$SBX_C6" zstat-alt "$TMP/shim-zstat-alt" "$TMP/out-c6.log"
if [[ "$SHIM_RC" == "0" ]] && ! grep -qE 'parent process gone|runner died untrappably' "$TMP/out-c6.log"; then
  pass "alternating forged failures never accumulate into a reap"
else
  fail "non-consecutive forged failures reaped the run — counter is cumulative, not consecutive"
fi
if [[ -f "$TMP/shim-zstat-alt/fired.1" && -f "$TMP/shim-zstat-alt/fired.3" ]]; then
  pass "zstat-alt markers prove >=2 non-consecutive injections were delivered"
else
  fail "zstat-alt shim delivered <2 injections — arm is vacuous"
fi
if grep -q 'leg=zombie, 1/' "$TMP/out-c6.log" && ! grep -qE 'leg=zombie, [2-9]/' "$TMP/out-c6.log"; then
  pass "WARN counter stays at 1/N on alternating failures — resets are consecutive-only"
else
  fail "WARN counter reached >=2/N on alternating failures — cumulative counter survived (measured mutant class)"
fi

# C.7 — a SUSTAINED forged zombie stat still reaps after >=N polls (plan 1.7):
# the consecutive-only counter must never dissolve the #8993 guarantee.
SBX_C7="$TMP/sbx-c7"
build_sandbox "$SBX_C7" sleep || { echo "FATAL: sandbox build failed"; exit 2; }
sdir_c7="$TMP/shim-zstat-all"; mkdir -p "$sdir_c7"
out="$TMP/out-c7.log"
( bash -c 'printf "%s" "$PPID" > "$1"' _ "$sdir_c7/parent.pid"
  env -u SOLEUR_SUBAGENT -u SOLEUR_SCRATCH_SESSION_ROOT -u SOLEUR_SCRATCH_OWNER_PID -u SOLEUR_SCRATCH_BASE -u TEST_GROUP -u MODE -u SCRIPTS_SHARD -u SOLEUR_TEST_FORCE_ALL \
    PATH="$SHIMBIN:$PATH" WD_SHIM_MODE=zstat-all WD_SHIM_DIR="$sdir_c7" \
    WD_SHIM_PIDFILE="$sdir_c7/parent.pid" WD_SHIM_REAL_PS="$REAL_PS" \
    TEST_TIMING_LOG=/dev/null SOLEUR_TEST_ALL_LOG_DIR="$TMP/durable-c7" SOLEUR_TEST_ALL_WD_POLL_S=1 \
    bash "$SBX_C7/test-all.sh" >"$out" 2>&1; wait ) &
WRAP_PID=$!
deadline=$(( SECONDS + 25 ))
while ! grep -q 'parent process gone' "$out" 2>/dev/null && (( SECONDS < deadline )); do
  sleep 0.2
done
if grep -q 'parent process gone' "$out"; then
  pass "sustained forged zombie stat still reaps the run after consecutive failures"
else
  fail "sustained zombie stat never fired — debounce dissolved the orphan guarantee"
fi
wait "$WRAP_PID" 2>/dev/null || true
pkill -f "sleep $SLEEPTOK" 2>/dev/null || true

# C.8 — the deciding-poll re-verify aborts a threshold fire when the parent
# recovers (plan 1.8): N forged failures, then healthy reads. A mutant that
# breaks at the counter without the re-verify fires here.
SBX_C8="$TMP/sbx-c8"
build_sandbox "$SBX_C8" nap || { echo "FATAL: sandbox build failed"; exit 2; }
shim_nap "$SBX_C8" zstat-n3 "$TMP/shim-zstat-n3" "$TMP/out-c8.log"
if [[ "$SHIM_RC" == "0" ]] && ! grep -qE 'parent process gone|runner died untrappably' "$TMP/out-c8.log"; then
  pass "deciding-poll re-verify aborts a threshold fire on a recovered read"
else
  fail "N forged failures fired without a deciding re-verify (rc=$SHIM_RC, log $TMP/out-c8.log)"
fi
if [[ -f "$TMP/shim-zstat-n3/fired.1" && -f "$TMP/shim-zstat-n3/fired.2" && -f "$TMP/shim-zstat-n3/fired.3" ]]; then
  pass "zstat-n3 markers prove all N injections were delivered"
else
  fail "zstat-n3 shim delivered <3 injections — arm is vacuous"
fi
if grep -q 'leg=zombie, 3/' "$TMP/out-c8.log"; then
  pass "counter reaches the threshold under consecutive forged reads (the re-verify is what stops the fire)"
else
  fail "no 'leg=zombie, 3/N' WARN — the counter never reached the threshold; the no-fire is unexplained"
fi

# C.9 — behavioral runner-death arm: kill -KILL the RUNNER while the PARENT
# stays alive — the one leg no shim could reach (kill -0 is a builtin).
# The watchdog must detect it after ~N polls, reap the retained-snapshot
# children, print the untrappably-died line, and exit.
# Every wait is a BOUNDED POLL on a condition, parameterized by named budget
# constants so failure messages stay in sync (#9791/#10649).
C9_MARKER_BUDGET_S=60
C9_SETTLE_S=6
C9_DEATH_BUDGET_S=90
C9_REAP_BUDGET_S=30
C9_WD_EXIT_BUDGET_S=10
C9_KEEPALIVE_S=$(( C9_DEATH_BUDGET_S + C9_REAP_BUDGET_S + 30 ))
C10_HIT_BUDGET_S=30

SBX_C9="$TMP/sbx-c9"
build_sandbox "$SBX_C9" sleep || { echo "FATAL: sandbox build failed"; exit 2; }
out="$TMP/out-c9.log"
# Ref #9791: keep watchdog-only tracing in this synthetic sandbox. A missing
# announce previously erased all evidence when the fixture EXIT cleanup ran.
# The runner under test stays unchanged; only its copied watchdog is traced.
trace="$TMP/trace-c9.log"
python3 - "$SBX_C9/test-all.sh" "$trace" <<'PY'
import shlex
import sys
path, trace = sys.argv[1:]
s = open(path).read()
anchor = '    _wd_self="${BASHPID:-}"\n    if [[ -z "$_wd_self" || "$_wd_self" == "$$" ]]; then\n'
if s.count(anchor) != 1:
    raise SystemExit('C.9 watchdog trace anchor must occur exactly once')
s = s.replace(anchor, '    exec 9>' + shlex.quote(trace) + '\n'
              '    BASH_XTRACEFD=9\n    PS4="+ "\n    set -x\n' + anchor)
open(path, 'w').write(s)
PY
if [[ "$?" != "0" ]]; then
  echo "FATAL: C.9 watchdog tracing setup failed"
  exit 2
fi
# Keep WRAP_PID genuinely alive across the full runner-death + reap window:
# a bare `( test-all.sh; wait ) &` exits immediately when RUNNER_PID is killed,
# turning C.9 into a simultaneous runner+parent death race (#9791).
(
  _keep=""
  trap 'if [[ -n "$_keep" ]]; then kill -TERM "$_keep" 2>/dev/null || true; wait "$_keep" 2>/dev/null || true; fi; exit 0' TERM
  env -u SOLEUR_SUBAGENT -u SOLEUR_SCRATCH_SESSION_ROOT -u SOLEUR_SCRATCH_OWNER_PID -u SOLEUR_SCRATCH_BASE -u TEST_GROUP -u MODE -u SCRIPTS_SHARD -u SOLEUR_TEST_FORCE_ALL -u SOLEUR_TEST_ALL_ALLOW_ORPHAN -u WD_SHIM_MODE -u WD_SHIM_DIR -u WD_SHIM_PIDFILE \
    TEST_TIMING_LOG=/dev/null SOLEUR_TEST_ALL_LOG_DIR="$TMP/durable-c9" SOLEUR_TEST_ALL_WD_POLL_S=1 \
    bash "$SBX_C9/test-all.sh" >"$out" 2>&1 || true
  sleep "$C9_KEEPALIVE_S" >/dev/null 2>&1 &
  _keep=$!
  wait "$_keep" 2>/dev/null || true
) </dev/null >/dev/null 2>&1 &
WRAP_PID=$!
C9_WRAP_PID="$WRAP_PID"
c9_failed=0
c9_t0=$SECONDS
deadline=$(( SECONDS + C9_MARKER_BUDGET_S ))
while ! grep -q 'MARKER-SLEEP-FX' "$out" 2>/dev/null && (( SECONDS < deadline )); do
  sleep 0.2
done
c9_marker_dt=$(( SECONDS - c9_t0 ))
# Settle past one poll interval before the kill: the retained child
# snapshot refreshes only once per _RUN_WD_POLL_S, so a suite child born
# <1 poll before the runner's death is invisible to the reap (its ppid
# rewrites to init before the watchdog ever sampled it). 6s gives one poll
# plus starved-scheduler slack.
sleep "$C9_SETTLE_S"
RUNNER_PID="$(pgrep -P "$WRAP_PID" 2>/dev/null | head -1)"
# Capture identity before SIGKILL reparents the watchdog. Do not enumerate
# unrelated processes on a shared runner; this row only names fixture pids.
C9_WD_PID="$(sed -n 's/^+ _wd_self=\([0-9][0-9]*\)$/\1/p' "$trace" 2>/dev/null | head -1)"
C9_WD_START=""
if [[ -n "$C9_WD_PID" ]]; then
  C9_WD_START="$(ps -o lstart= -p "$C9_WD_PID" 2>/dev/null || true)"
fi
leftover=""
c9_death_dt=0
c9_reap_dt=0
if [[ -z "$RUNNER_PID" ]]; then
  fail "could not resolve the runner pid for the untrappable-death arm"
  c9_failed=1
else
  kill -KILL "$RUNNER_PID" 2>/dev/null || true
  c9_t_kill=$SECONDS
  deadline=$(( SECONDS + C9_DEATH_BUDGET_S ))
  while ! grep -qE 'runner died untrappably|parent process gone' "$out" 2>/dev/null && (( SECONDS < deadline )); do
    sleep 0.2
  done
  c9_death_dt=$(( SECONDS - c9_t_kill ))
  # The announce prints BEFORE the TERM -> 2s -> KILL sweep — poll for the
  # child's ABSENCE on a bounded budget instead (#9686).
  c9_t_reap=$SECONDS
  deadline=$(( SECONDS + C9_REAP_BUDGET_S ))
  while (( SECONDS < deadline )); do
    leftover="$(pgrep -f "$SLEEPTOK_RE" 2>/dev/null | head -1)"
    [[ -z "$leftover" ]] && break
    sleep 0.2
  done
  c9_reap_dt=$(( SECONDS - c9_t_reap ))
  if [[ -z "$leftover" ]]; then
    pass "the dead runner's suite children are reaped from the retained snapshot"
  else
    fail "suite child survived an untrappable runner death (pid $leftover) within ${C9_REAP_BUDGET_S}s — retained-snapshot reap failed"
    c9_failed=1
  fi
  # Verify the watchdog subshell itself exited after reaping (fd release half
  # of the #8993/#9791 contract — catches missing `exit 0`), THEN assert
  # exact-once announcement and absence of 'parent process gone' so a double-
  # fire or post-reap fall-through cannot race past the check.
  c9_wd_left=""
  deadline=$(( SECONDS + C9_WD_EXIT_BUDGET_S ))
  while (( SECONDS < deadline )); do
    c9_wd_left="$(pgrep -f "$(ere_escape "$SBX_C9/test-all.sh")" 2>/dev/null | head -1)"
    [[ -z "$c9_wd_left" ]] && break
    sleep 0.2
  done
  if [[ -z "$c9_wd_left" ]]; then
    pass "live-parent runner-death watchdog exits cleanly after reaping"
  else
    fail "live-parent runner-death watchdog stayed alive after reaping within ${C9_WD_EXIT_BUDGET_S}s (pid $c9_wd_left)"
    c9_failed=1
  fi
  c9_untrap_cnt="$(grep -c 'runner died untrappably' "$out" 2>/dev/null || true)"
  if [[ "$c9_untrap_cnt" == "1" ]]; then
    pass "an untrappable (SIGKILL) runner death is detected and announced exactly once under the debounce"
  else
    fail "untrappable runner death produced ${c9_untrap_cnt:-0} 'runner died untrappably' line(s) within ${C9_DEATH_BUDGET_S}s (want 1)"
    c9_failed=1
  fi
  if ! grep -q 'parent process gone' "$out"; then
    pass "live-parent untrappable runner death does not misattribute 'parent process gone'"
  else
    fail "live-parent untrappable runner death emitted unexpected 'parent process gone'"
    c9_failed=1
  fi
fi
if (( c9_failed )); then
  if [[ -n "$C9_WD_PID" && -n "$C9_WD_START" \
        && "$(ps -o lstart= -p "$C9_WD_PID" 2>/dev/null || true)" == "$C9_WD_START" ]]; then
    ps -o pid=,ppid=,stat=,wchan= -p "$C9_WD_PID" 2>/dev/null | sed 's/^/    | watchdog /' || true
  fi
  dump_arm_diag "C.9 watchdog" "$trace" "" "" "" "pid=${C9_WD_PID:-unresolved}"
  dump_arm_diag "C.9" "$out" "$WRAP_PID" "${RUNNER_PID:-}" "$SBX_C9" \
    "marker=${c9_marker_dt}s settle=${C9_SETTLE_S}s death=${c9_death_dt}s/${C9_DEATH_BUDGET_S}s reap=${c9_reap_dt}s/${C9_REAP_BUDGET_S}s"
fi
if [[ -n "$leftover" ]]; then
  kill -KILL "$leftover" 2>/dev/null || true
fi
teardown_arm_procs "$WRAP_PID"
C9_WRAP_PID=""

# C.10 — deterministic simultaneous runner+parent death race (#9791):
# The wrapper exits immediately when RUNNER_PID dies, and SHIMBIN/ps
# (`runner-lstart-delay`) captures live runner lstart, touches `$dir/hit`, and
# waits on `$dir/release` until C.10 kills RUNNER_PID and confirms WRAP_PID
# exited — deterministically forcing Poll 1's runner check to read healthy
# while Poll 1's parent check sees the dead wrapper (1/N vs 0/N). Two polls
# later parent-liveness hits N/N and breaks into the post-break block while
# RUNNER_PID is dead — proving the post-break guard routes to
# _wd_reap_retained_kids instead of clobbering _wd_kids and printing
# 'parent process gone'.
c10_fails_n="${SOLEUR_TEST_ALL_WD_FAILS_N:-3}"
[[ "$c10_fails_n" =~ ^[0-9]+$ ]] && (( 10#$c10_fails_n >= 1 && 10#$c10_fails_n <= 3600 )) || c10_fails_n=3
c10_fails_n=$(( 10#${c10_fails_n} ))

SBX_C10="$TMP/sbx-c10"
build_sandbox "$SBX_C10" sleep || { echo "FATAL: sandbox build failed"; exit 2; }
sdir_c10="$TMP/shim-c10"
mkdir -p "$sdir_c10"
out="$TMP/out-c10.log"
( env -u SOLEUR_SUBAGENT -u SOLEUR_SCRATCH_SESSION_ROOT -u SOLEUR_SCRATCH_OWNER_PID -u SOLEUR_SCRATCH_BASE -u TEST_GROUP -u MODE -u SCRIPTS_SHARD -u SOLEUR_TEST_FORCE_ALL -u SOLEUR_TEST_ALL_ALLOW_ORPHAN \
    PATH="$SHIMBIN:$PATH" WD_SHIM_MODE=runner-lstart-delay WD_SHIM_DIR="$sdir_c10" \
    WD_SHIM_PIDFILE="$sdir_c10/runner.pid" WD_SHIM_REAL_PS="$REAL_PS" \
    TEST_TIMING_LOG=/dev/null SOLEUR_TEST_ALL_LOG_DIR="$TMP/durable-c10" SOLEUR_TEST_ALL_WD_POLL_S=1 \
    bash "$SBX_C10/test-all.sh" >"$out" 2>&1; wait ) </dev/null >/dev/null 2>&1 &
WRAP_PID=$!
C10_WRAP_PID="$WRAP_PID"
c10_failed=0
c10_t0=$SECONDS
deadline=$(( SECONDS + C9_MARKER_BUDGET_S ))
while ! grep -q 'MARKER-SLEEP-FX' "$out" 2>/dev/null && (( SECONDS < deadline )); do
  sleep 0.2
done
c10_marker_dt=$(( SECONDS - c10_t0 ))
sleep "$C9_SETTLE_S"
RUNNER_PID="$(pgrep -P "$WRAP_PID" 2>/dev/null | head -1)"
leftover=""
c10_hit_dt=0
c10_death_dt=0
c10_reap_dt=0
if [[ -z "$RUNNER_PID" ]]; then
  fail "C.10: could not resolve runner pid for simultaneous-death race arm"
  c10_failed=1
else
  # Write runner.pid strictly BEFORE creating arm so the shim never reads an
  # absent/partial pidfile on the armed poll.
  printf '%s' "$RUNNER_PID" > "$sdir_c10/runner.pid"
  : > "$sdir_c10/arm"
  c10_t_arm=$SECONDS
  deadline=$(( SECONDS + C10_HIT_BUDGET_S ))
  while [[ ! -f "$sdir_c10/hit" ]] && (( SECONDS < deadline )); do
    sleep 0.05
  done
  c10_hit_dt=$(( SECONDS - c10_t_arm ))
  kill -KILL "$RUNNER_PID" 2>/dev/null || true
  # Deterministic barrier: wait for WRAP_PID to exit BEFORE releasing the
  # shim so Poll 1's parent-liveness check is guaranteed to observe WRAP_PID
  # dead on the very same poll whose runner check returned live lstart.
  # Immediately clear C10_WRAP_PID once reaped so teardown/cleanup_all never
  # signals a freed or recycled PID.
  wait "$WRAP_PID" 2>/dev/null || true
  C10_WRAP_PID=""
  : > "$sdir_c10/release"
  if [[ -f "$sdir_c10/hit" ]]; then
    pass "C.10: runner-lstart-delay shim fired (hit marker present)"
  else
    fail "C.10: runner-lstart-delay shim never fired within ${C10_HIT_BUDGET_S}s — arm is vacuous"
    c10_failed=1
  fi
  c10_t_kill=$SECONDS
  deadline=$(( SECONDS + C9_DEATH_BUDGET_S ))
  while ! grep -qE 'runner died untrappably|parent process gone' "$out" 2>/dev/null && (( SECONDS < deadline )); do
    sleep 0.2
  done
  c10_death_dt=$(( SECONDS - c10_t_kill ))
  c10_t_reap=$SECONDS
  deadline=$(( SECONDS + C9_REAP_BUDGET_S ))
  while (( SECONDS < deadline )); do
    leftover="$(pgrep -f "$SLEEPTOK_RE" 2>/dev/null | head -1)"
    [[ -z "$leftover" ]] && break
    sleep 0.2
  done
  c10_reap_dt=$(( SECONDS - c10_t_reap ))
  if [[ -z "$leftover" ]]; then
    pass "C.10: simultaneous runner+parent death reaps retained-snapshot suite children"
  else
    fail "C.10: suite child survived simultaneous runner+parent death (pid $leftover) within ${C9_REAP_BUDGET_S}s"
    c10_failed=1
  fi
  c10_wd_left=""
  deadline=$(( SECONDS + C9_WD_EXIT_BUDGET_S ))
  while (( SECONDS < deadline )); do
    c10_wd_left="$(pgrep -f "$(ere_escape "$SBX_C10/test-all.sh")" 2>/dev/null | head -1)"
    [[ -z "$c10_wd_left" ]] && break
    sleep 0.2
  done
  if [[ -z "$c10_wd_left" ]]; then
    pass "C.10: simultaneous runner+parent death watchdog exits cleanly after reaping"
  else
    fail "C.10: simultaneous runner+parent death watchdog stayed alive after reaping within ${C9_WD_EXIT_BUDGET_S}s (pid $c10_wd_left)"
    c10_failed=1
  fi
  if grep -qE "WARN: parent-liveness poll failed \(leg=(kill0|zombie), ${c10_fails_n}/${c10_fails_n}" "$out"; then
    pass "C.10: parent-liveness leg won debounce race (${c10_fails_n}/${c10_fails_n}) and entered post-break guard"
  else
    fail "C.10: parent-liveness leg did not reach ${c10_fails_n}/${c10_fails_n} — post-break race path was not exercised"
    c10_failed=1
  fi
  c10_untrap_cnt="$(grep -c 'runner died untrappably' "$out" 2>/dev/null || true)"
  if [[ "$c10_untrap_cnt" == "1" ]]; then
    pass "C.10: simultaneous runner+parent death emits 'runner died untrappably' exactly once"
  else
    fail "C.10: simultaneous runner+parent death produced ${c10_untrap_cnt:-0} 'runner died untrappably' line(s) within ${C9_DEATH_BUDGET_S}s (want 1)"
    c10_failed=1
  fi
  if ! grep -q 'parent process gone' "$out"; then
    pass "C.10: simultaneous runner+parent death does not emit 'parent process gone'"
  else
    fail "C.10: simultaneous runner+parent death emitted 'parent process gone' instead of runner-death reap"
    c10_failed=1
  fi
fi
if (( c10_failed )); then
  dump_arm_diag "C.10" "$out" "${C10_WRAP_PID:-}" "${RUNNER_PID:-}" "$SBX_C10" \
    "marker=${c10_marker_dt}s settle=${C9_SETTLE_S}s hit=${c10_hit_dt}s death=${c10_death_dt}s/${C9_DEATH_BUDGET_S}s reap=${c10_reap_dt}s/${C9_REAP_BUDGET_S}s" \
    "$sdir_c10"
fi
if [[ -n "$leftover" ]]; then
  kill -KILL "$leftover" 2>/dev/null || true
fi
teardown_arm_procs "${C10_WRAP_PID:-}"
C10_WRAP_PID=""

# C.11 — diagnostic dump contract (#9791): verifies dump_arm_diag keeps the
# newest bytes/lines (<=16KiB and <=120 lines), truncates old lines, preserves
# ERROR lines with the non-whitespace `    | ` gutter, emits zero lines
# matching monitor/soak ERROR patterns, exercises all optional sections
# (wrap_pid, runner_pid, sbx_dir, shim_dir), reads no-newline marker files,
# and refuses symlinks in shim_dir.
syn_log_short="$TMP/syn-c11-short.log"
{
  i=1
  while (( i <= 147 )); do
    printf 'line-%03d\n' "$i"
    i=$(( i + 1 ))
  done
  printf 'ERROR: parent process gone — synthetic C.11\n'
  printf 'ERROR: runner died untrappably — synthetic C.11\n'
  printf 'MARKER-DIAG-C11\n'
} > "$syn_log_short"
c11_short_out="$(dump_arm_diag "C.11-short" "$syn_log_short" "" "" "" "synthetic-lines")"
if ! grep -qF 'line-001' <<<"$c11_short_out" && grep -qF 'MARKER-DIAG-C11' <<<"$c11_short_out"; then
  pass "C.11: dump_arm_diag truncates >120 lines while preserving newest EOF marker"
else
  fail "C.11: dump_arm_diag failed 120-line tail window check"
fi
syn_log="$TMP/syn-c11.log"
{
  i=1
  while (( i <= 147 )); do
    printf 'line-%03d %0200d\n' "$i" 0
    i=$(( i + 1 ))
  done
  printf 'ERROR: parent process gone — synthetic C.11\n'
  printf 'ERROR: runner died untrappably — synthetic C.11\n'
  printf 'MARKER-DIAG-C11\n'
} > "$syn_log"
syn_shim="$TMP/syn-c11-shim"
mkdir -p "$syn_shim"
: > "$syn_shim/arm"
: > "$syn_shim/hit"
printf '%s' "123456" > "$syn_shim/runner.pid"
ln -s "$syn_log_short" "$syn_shim/evil.count"
c11_out="$(dump_arm_diag "C.11" "$syn_log" "$$" "$$" "$TMP/syn-c11-sbx" "synthetic-full" "$syn_shim")"
c11_bytes="$(printf '%s\n' "$c11_out" | wc -c | awk '{print $1}')"
if [[ -n "$c11_bytes" ]] && (( c11_bytes <= 19500 )); then
  pass "C.11: dump_arm_diag enforces 16KiB byte cap on >30KiB log (${c11_bytes} <= 19500 bytes)"
else
  fail "C.11: dump_arm_diag exceeded 16KiB-bounded byte cap (got ${c11_bytes:-empty} bytes)"
fi
if grep -qF '    | ERROR: parent process gone' <<<"$c11_out" \
   && grep -qF '    | ERROR: runner died untrappably' <<<"$c11_out" \
   && grep -qF 'MARKER-DIAG-C11' <<<"$c11_out"; then
  pass "C.11: dump_arm_diag retains ERROR lines and EOF marker prefixed with the '    | ' gutter"
else
  fail "C.11: dump_arm_diag missing guttered ERROR lines or EOF marker"
fi
c11_err_hits="$(grep -cE '^[[:space:]]*ERROR: (parent process gone|runner died untrappably)' <<<"$c11_out" || true)"
if [[ "$c11_err_hits" == "0" ]]; then
  pass "C.11: dump_arm_diag emits zero lines matching monitor/soak ERROR patterns"
else
  fail "C.11: dump_arm_diag leaked $c11_err_hits raw/whitespace-only ERROR line(s)"
fi
if grep -qF "    | wrap_pid=$$:" <<<"$c11_out" \
   && grep -qF "    | runner_pid=$$:" <<<"$c11_out" \
   && grep -qF '    | shim runner.pid=123456' <<<"$c11_out" \
   && ! grep -qF 'shim evil.count=' <<<"$c11_out"; then
  pass "C.11: dump_arm_diag exercises ps + shim sections, reads no-newline pidfile, and skips symlinks"
else
  fail "C.11: dump_arm_diag ps/shim/symlink contract check failed"
fi
c11_lines="$(printf '%s\n' "$c11_out" | wc -l | awk '{print $1}')"
if [[ -n "$c11_lines" ]] && (( c11_lines <= 180 )); then
  pass "C.11: dump_arm_diag full-section output stays bounded (${c11_lines} <= 180 lines)"
else
  fail "C.11: dump_arm_diag output exceeded 180-line bound (got ${c11_lines:-empty})"
fi

echo ""
echo "=== RESULT: $PASS passed, $FAIL failed ==="
[[ "$FAIL" == "0" ]]
