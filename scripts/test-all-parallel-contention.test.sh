#!/usr/bin/env bash
# test-all-parallel-contention.test.sh — shared-resource serialization guard (#8231).
#
# The acceptance criterion this suite proves: "shared-resource suites remain
# serialized across worktrees." The guarantee has two halves, and both are
# asserted here:
#
#   C1  CROSS-WORKTREE: a run only goes wide WHILE HOLDING the repo-global
#       advisory lock — the same lock that serializes whole runs across
#       worktrees (ADR-133). The assertion is mechanical and anchored: mode
#       resolution reads _SESSION_LOCK_ACQUIRED, set only by the real acquire
#       path, and the resolve call sits AFTER `tc_acquire "test-all"` in the
#       file. A run whose lock is not taken (skipped, contended, unavailable)
#       never launches a single worker — the serial-fallback banner proves it.
#       Two worktrees therefore still serialize at run granularity; the pool
#       cannot leak concurrency past the lock.
#   C2  INTRA-RUN: suites carrying the same resource token never overlap in
#       time — proven against a REAL shared resource (a flock'd file), not a
#       timing proxy, so the assertion fails if the mechanism regresses even
#       when the schedule would coincidentally serialize.
#   C3  A `*` suite still runs alone under genuine pool pressure — one
#       registered mid-walk is parked by the scheduler and runs at the drain
#       (#12231), after every non-`*` suite, with nothing else live.
#   C4  (#12728) LIVE TWO-WORKTREE NON-INTERFERENCE: worktree A runs width-2
#       parallel workers in an isolated session (`setsid`); worktree B starts
#       live `tc_preamble` + `orphan-process-reaper.sh report` in both default
#       `--full` refusal (`rc=4`) and `SOLEUR_ALLOW_FULL_GATE=1` lock-queued
#       modes without signalling worktree A.
#   C5  (#12728) STATIC SIGNAL-BOUNDARY GUARD: shell-aware Python scanner over
#       `scripts/test-all.sh`, `scripts/lib/test-contention.sh`,
#       `scripts/orphan-process-reaper.sh`, `scripts/tmpfs-guard.sh`, and all
#       11 directly/transitively sourced helper libs, plus mutation/anti-FP
#       self-tests (M1–M5).
#
# Sandbox convention identical to test-all-parallel-scheduler.test.sh.

set -euo pipefail

cd "$(dirname "$0")/.."
REPO_ROOT="$(pwd)"
export REPO_ROOT

PASSES=0; FAILURES=0
MIN_PASSES_FLOOR=21   # flush floor (6 C1-C3 + 7 C4 + 8 C5); raise in the same edit that adds an arm
pass() { PASSES=$((PASSES + 1)); printf '[pass] %s\n' "$1"; }
fail() { FAILURES=$((FAILURES + 1)); printf '[FAIL] %s\n' "$1"; }
dump() { sed 's/^/    /' <<<"${1:-}"; }

TARGET="$REPO_ROOT/scripts/test-all.sh"
[[ -f "$TARGET" ]] || { echo "FATAL: $TARGET not found"; exit 1; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/t8231c.XXXXXX")"
C4_WT_A_PID=""
C4_WT_B_PID=""
cleanup_c4() {
  local _pid _i
  for _pid in "${C4_WT_A_PID:-}" "${C4_WT_B_PID:-}"; do
    [[ -n "$_pid" ]] || continue
    kill -TERM -- "-$_pid" 2>/dev/null || true
    kill -TERM "$_pid" 2>/dev/null || true
  done
  for _i in 1 2 3 4 5 6 7 8 9 10; do
    local _any=0
    for _pid in "${C4_WT_A_PID:-}" "${C4_WT_B_PID:-}"; do
      [[ -n "$_pid" ]] && kill -0 "$_pid" 2>/dev/null && _any=1
    done
    (( _any == 0 )) && break
    sleep 0.1
  done
  for _pid in "${C4_WT_A_PID:-}" "${C4_WT_B_PID:-}"; do
    [[ -n "$_pid" ]] || continue
    kill -KILL -- "-$_pid" 2>/dev/null || true
    kill -KILL "$_pid" 2>/dev/null || true
    wait "$_pid" 2>/dev/null || true
  done
  C4_WT_A_PID=""
  C4_WT_B_PID=""
}
trap 'cleanup_c4; rm -rf "$TMP"' EXIT
trap 'cleanup_c4; exit 130' INT
trap 'cleanup_c4; exit 143' TERM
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
FIXTURES="$TMP/fixtures"
mkdir -p "$FIXTURES"

# C2 fixture: takes an exclusive flock on a shared file, records S/E inside the
# critical section. If the lane mechanism failed, two holders' S..E windows
# would interleave — which is exactly what the flock log detects.
SHARED_LOCK="$FIXTURES/shared.lock"
mk_flock_fixture() {
  cat > "$FIXTURES/$1.sh" <<EOF
#!/usr/bin/env bash
exec 9>>"$SHARED_LOCK"
flock -x 9
echo "S $1 \$(date +%s%N)" >> "$FIXTURES/flock-timeline.log"
sleep 0.4
echo "E $1 \$(date +%s%N)" >> "$FIXTURES/flock-timeline.log"
flock -u 9
echo "done-$1"
exit 0
EOF
  chmod +x "$FIXTURES/$1.sh"
}
# Same token as each other -> mutually exclusive (correct by mechanism).
mk_flock_fixture resA
mk_flock_fixture resB
# A `*` barrier fixture queued between independent ones.
cat > "$FIXTURES/bar.sh" <<'EOF'
#!/usr/bin/env bash
echo "S bar $(date +%s%N)" >> "TIMELINE"
sleep 0.4
echo "E bar $(date +%s%N)" >> "TIMELINE"
exit 0
EOF
sed -i "s|TIMELINE|$FIXTURES/bar-timeline.log|" "$FIXTURES/bar.sh"
chmod +x "$FIXTURES/bar.sh"
cat > "$FIXTURES/ind.sh" <<'EOF'
#!/usr/bin/env bash
sleep 0.4
echo ok
exit 0
EOF
chmod +x "$FIXTURES/ind.sh"

build_sandbox() {  # <out> <python-body-file>
  local out="$1" bodyfile="$2"
  cp "$TARGET" "$out" || return 1
  mkdir -p "$(dirname "$out")/lib" || return 1
  cp "$REPO_ROOT/scripts/lib/repo-write-boundary.sh" "$(dirname "$out")/lib/" || return 1
  cp "$REPO_ROOT/scripts/lib/infra-triggers.sh" "$(dirname "$out")/lib/" || return 1
  for _lib in test-relevance-paths.sh test-suite-lanes.sh; do
    cp "$REPO_ROOT/scripts/lib/$_lib" "$(dirname "$out")/lib/" || return 1
  done
  python3 - "$out" "$bodyfile" <<'PY'
import sys, re
path, bodyfile = sys.argv[1:3]
s = open(path).read()
a = 'tc_acquire "test-all"'
b = 'tc_epilogue "${_TC_RUN_START_ENTRIES:-0}"'
assert s.count(a) == 1, "start anchor not unique"
assert s.count(b) == 1, "end anchor not unique"
i = s.index(a) + len(a); j = s.index(b)
body = open(bodyfile).read()
# The leading \n is load-bearing: the tc_acquire anchor is neutered with a
# trailing `# sandbox: lock neutered` COMMENT, which would swallow the
# body's first line without a line break between them.
s = s[:i] + "\n" + body + s[j:]
s = s.replace(a, 'true "test-all"  # sandbox: lock neutered', 1)
s = re.sub(r'^tc_preamble\b.*$', 'true  # sandbox: preamble neutered', s, count=1, flags=re.M)
open(path, 'w').write(s)
PY
}

# --- C1a: the lock precedes the pool — anchored file-order assertion ---------
acq_line=$(grep -n '^tc_acquire "test-all"$' "$TARGET" | cut -d: -f1) || true
res_line=$(grep -n '^_pj_resolve_run_mode$' "$TARGET" | cut -d: -f1) || true
drain_line=$(grep -n '^_pj_drain$' "$TARGET" | cut -d: -f1) || true
epi_line=$(grep -n '^tc_epilogue ' "$TARGET" | cut -d: -f1) || true
if [[ -n "$acq_line" && -n "$res_line" && -n "$drain_line" && -n "$epi_line" \
      && "$acq_line" -lt "$res_line" && "$res_line" -lt "$drain_line" && "$drain_line" -lt "$epi_line" ]]; then
  pass "C1 — ordering: tc_acquire < resolve < drain < epilogue (the lock precedes the pool, the drain precedes the boundary)"
else
  fail "C1 — ordering broken: acquire=$acq_line resolve=$res_line drain=$drain_line epilogue=$epi_line"
fi
# The lock verdict the scheduler reads is the one the real acquire path sets.
if grep -q '_SESSION_LOCK_ACQUIRED\[test-all\]' "$TARGET"; then
  pass "C1 — mode resolution reads the measured lock verdict, not tc_acquire's rc"
else
  fail "C1 — resolve does not consult _SESSION_LOCK_ACQUIRED"
fi

# --- C1b: lock-not-held => never goes wide ------------------------------------
cat > "$TMP/body-nolock.sh" <<EOF
_pj_lock_held=0
_pj_resolve_run_mode
run_suite "indA" bash "$FIXTURES/ind.sh"
run_suite "indB" bash "$FIXTURES/ind.sh"
_pj_drain
EOF
sb="$TMP/runner-nolock.sh"
build_sandbox "$sb" "$TMP/body-nolock.sh" >/dev/null || { fail "nolock sandbox build failed"; }
NL_OUT=$(env -u CI SOLEUR_SUBAGENT= SOLEUR_ALLOW_FULL_GATE= TEST_TIMING_LOG=/dev/null \
        TEST_GROUP=all SOLEUR_TEST_JOBS=4 timeout 60 bash "$sb" 2>&1) || true
if ! grep -q '\[parallel\] mode engaged' <<<"$NL_OUT" && grep -q 'serial fallback — reason=lock-not-held' <<<"$NL_OUT"; then
  pass "C1 — a run without the advisory lock never launches a worker (cross-worktree serialization preserved)"
else
  fail "C1 — lock-not-held run went wide"; dump "$NL_OUT"
fi

# --- C2: same-token fixtures never overlap on a REAL shared resource ---------
cat > "$TMP/body-res.sh" <<EOF
declare -gA _SESSION_LOCK_ACQUIRED 2>/dev/null || true
_SESSION_LOCK_ACQUIRED[test-all]=1
_pj_lock_held=1
_pj_resolve_run_mode
lane_declare "resA" "artifact:shared-flock" "fixture"
lane_declare "resB" "artifact:shared-flock" "fixture"
run_suite "resA" bash "$FIXTURES/resA.sh"
run_suite "resB" bash "$FIXTURES/resB.sh"
_pj_drain
EOF
sb="$TMP/runner-res.sh"
build_sandbox "$sb" "$TMP/body-res.sh" >/dev/null || { fail "res sandbox build failed"; }
rm -f "$FIXTURES/flock-timeline.log"
RES_OUT=$(env -u CI SOLEUR_SUBAGENT= SOLEUR_ALLOW_FULL_GATE= TEST_TIMING_LOG=/dev/null \
         TEST_GROUP=all SOLEUR_TEST_JOBS=4 timeout 60 bash "$sb" 2>&1) || true
if python3 - "$FIXTURES/flock-timeline.log" <<'PY'
import sys
wins = {}
try:
    for line in open(sys.argv[1]):
        k, label, ns = line.split()
        wins.setdefault(label, {})[k] = int(ns)
except FileNotFoundError:
    sys.exit(2)
a, b = wins['resA'], wins['resB']
# resB's flock critical section may not begin inside resA's.
overlap = a['S'] < b['E'] and b['S'] < a['E']
sys.exit(1 if overlap else 0)
PY
then
  pass "C2 — token-intersecting fixtures serialized on a real shared flock"
else
  fail "C2 — shared-resource fixtures overlapped"; dump "$(cat "$FIXTURES/flock-timeline.log" 2>/dev/null)"
fi

# --- C3: a mid-walk `*` suite runs alone, at the drain -------------------------
cat > "$TMP/body-bar.sh" <<EOF
declare -gA _SESSION_LOCK_ACQUIRED 2>/dev/null || true
_SESSION_LOCK_ACQUIRED[test-all]=1
_pj_lock_held=1
_pj_resolve_run_mode
lane_declare "bar" "*" "fixture barrier"
run_suite "indA" bash "$FIXTURES/ind.sh"
run_suite "bar"  bash "$FIXTURES/bar.sh"
run_suite "indB" bash "$FIXTURES/ind.sh"
run_suite "indC" bash "$FIXTURES/ind.sh"
_pj_drain
EOF
sb="$TMP/runner-bar.sh"
build_sandbox "$sb" "$TMP/body-bar.sh" >/dev/null || { fail "bar sandbox build failed"; }
BAR_OUT=$(env -u CI SOLEUR_SUBAGENT= SOLEUR_ALLOW_FULL_GATE= TEST_TIMING_LOG=/dev/null \
         TEST_GROUP=all SOLEUR_TEST_JOBS=4 timeout 60 bash "$sb" 2>&1) || true
# bar's [run] window must not overlap any other [run] window.
bar_start=$(grep -oE 'pid=[0-9]+' <<<"$(grep '\[run\] bar started' <<<"$BAR_OUT" || true)" || true)
if python3 - "$BAR_OUT" <<'PY'
import sys, re
events = []
for line in sys.argv[1].splitlines():
    m = re.match(r'\[run\] (\S+) (started|done)', line)
    if m:
        events.append((m.group(1), m.group(2)))
live = set()
bar_windows_alone = True
bar_live = False
live_at_bar_start = set()
live_at_bar_end = set()
for label, ev in events:
    if ev == 'started':
        if bar_live:
            live_at_bar_start.add(label)   # joined while bar live -> violation
        if label == 'bar':
            bar_live = True
            live_at_bar_start |= live
        live.add(label)
    else:
        if label == 'bar':
            live.discard('bar')
            bar_live = False
            live_at_bar_end |= (live - {'bar'})
        else:
            if bar_live:
                live_at_bar_end.add(label)
            live.discard(label)
sys.exit(1 if (live_at_bar_start or live_at_bar_end) else 0)
PY
then
  pass "C3 — the * suite ran with a drained pool, last (width 4, four suites registered around it)"
else
  fail "C3 — the * suite overlapped a live worker"; dump "$BAR_OUT"
fi
# The checker above passes vacuously when bar never starts: require both [run] lines, and that bar is the LAST to start
# (it is parked until the drain, so it starts after indB and indC, which were registered behind it).
if grep -qE '^\[run\] bar started' <<<"$BAR_OUT" && grep -qE '^\[run\] bar done' <<<"$BAR_OUT" \
   && [[ "$(grep -oE '^\[run\] [^ ]+ started' <<<"$BAR_OUT" | awk '{print $2}' | tail -1)" == "bar" ]]; then
  pass "C3 — the * suite started and finished, and started last (parked until the drain)"
else
  fail "C3 — bar did not start/finish, or did not start last"; dump "$BAR_OUT"
fi

# --- C4: live two-worktree #12728 reproduction (cross-worktree non-interference) ---
# Reproduces the exact #12728 two-worktree sequence with un-neutered tc_preamble,
# orphan-process-reaper.sh report, sibling refusal, and tc_acquire "test-all".
C4_DIR="$TMP/c4"
assert_fixture_dir "$TMP"
mkdir -p "$C4_DIR" "$C4_DIR/state" "$C4_DIR/scratch"
assert_fixture_dir "$C4_DIR"
WT_A="$C4_DIR/wt-a"
WT_B="$C4_DIR/wt-b"
mkdir -p "$WT_A"
assert_fixture_dir "$WT_A"
env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_COMMON_DIR \
  git -C "$WT_A" init -q -b main
env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_COMMON_DIR \
  git -C "$WT_A" -c user.name="Test" -c user.email="test@example.com" commit -q --allow-empty -m "init"
env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_COMMON_DIR \
  git -C "$WT_A" worktree add -q "$WT_B" -b sibling
assert_fixture_dir "$WT_B"

# Workers for WT_A: record readiness, trap SIGTERM to leave evidence if ever signalled, wait on release file.
cat > "$C4_DIR/wt_a_worker.sh" <<'EOF'
#!/usr/bin/env bash
id="$1"
c4dir="$2"
trap 'printf "%s\n" "$$" > "$c4dir/got_term.$id"; exit 143' TERM
: > "$c4dir/ready.$id"
for _i in $(seq 1 900); do
  [[ -e "$c4dir/release" ]] && break
  sleep 0.1
done
echo "wtA-worker-$id-ok"
exit 0
EOF
cat > "$C4_DIR/wt_b_worker.sh" <<'EOF'
#!/usr/bin/env bash
echo "wtB-worker-ok"
exit 0
EOF
chmod +x "$C4_DIR/wt_a_worker.sh" "$C4_DIR/wt_b_worker.sh"

stage_c4_worktree() { # <wt-dir> <body-file>
  local wt="$1" bodyf="$2"
  assert_fixture_dir "$wt"
  mkdir -p "$wt/scripts/lib"
  cp "$TARGET" "$wt/scripts/test-all.sh"
  cp "$REPO_ROOT/scripts/orphan-process-reaper.sh" "$wt/scripts/orphan-process-reaper.sh"
  cp "$REPO_ROOT/scripts/lib/repo-write-boundary.sh" "$wt/scripts/lib/"
  cp "$REPO_ROOT/scripts/lib/infra-triggers.sh" "$wt/scripts/lib/"
  for _lib in test-contention.sh test-relevance-paths.sh test-suite-lanes.sh; do
    cp "$REPO_ROOT/scripts/lib/$_lib" "$wt/scripts/lib/"
  done
  python3 - "$wt/scripts/test-all.sh" "$bodyf" <<'PY'
import sys
path, bodyfile = sys.argv[1:3]
s = open(path).read()
a = 'tc_acquire "test-all"'
b = 'tc_epilogue "${_TC_RUN_START_ENTRIES:-0}"'
assert s.count(a) == 1, "C4 start anchor not unique"
assert s.count(b) == 1, "C4 end anchor not unique"
i = s.index(a) + len(a)
j = s.index(b)
body = open(bodyfile).read()
# Keep tc_preamble, orphan-process-reaper.sh report, sibling refusal, and tc_acquire 100% live.
# Splice only AFTER tc_acquire to tc_epilogue (preserving _pj_lock_held, _pj_resolve_run_mode, _pj_drain).
s = s[:i] + "\n" + body + s[j:]
open(path, 'w').write(s)
PY
}

assert_fixture_dir "$C4_DIR"
cat > "$C4_DIR/body-a.sh" <<EOF
_pj_lock_held=0
if declare -p _SESSION_LOCK_ACQUIRED >/dev/null 2>&1 && [[ -n "\${_SESSION_LOCK_ACQUIRED[test-all]:-}" ]]; then
  _pj_lock_held=1
fi
_pj_resolve_run_mode
run_suite "wtA_1" bash "$C4_DIR/wt_a_worker.sh" 1 "$C4_DIR"
run_suite "wtA_2" bash "$C4_DIR/wt_a_worker.sh" 2 "$C4_DIR"
_pj_drain
EOF
assert_fixture_dir "$C4_DIR"
cat > "$C4_DIR/body-b.sh" <<EOF
_pj_lock_held=0
if declare -p _SESSION_LOCK_ACQUIRED >/dev/null 2>&1 && [[ -n "\${_SESSION_LOCK_ACQUIRED[test-all]:-}" ]]; then
  _pj_lock_held=1
fi
_pj_resolve_run_mode
run_suite "wtB_1" bash "$C4_DIR/wt_b_worker.sh"
_pj_drain
EOF

stage_c4_worktree "$WT_A" "$C4_DIR/body-a.sh"
stage_c4_worktree "$WT_B" "$C4_DIR/body-b.sh"

# Launch WT_A in its own session/pgroup (setsid) so _tc_scan_procs in WT_B sees WT_A as a sibling.
WT_A_REAL="$(cd "$WT_A" && pwd -P)"
assert_fixture_dir "$C4_DIR"
(
  cd "$WT_A" && exec env -u CI -u SOLEUR_SUBAGENT -u SOLEUR_DISABLE_SESSION_STATE -u TC_SIBLING_RUN_COUNT \
    SOLEUR_ALLOW_FULL_GATE=1 SOLEUR_TEST_JOBS=2 \
    TC_SESSION_STATE="$REPO_ROOT/plugins/soleur/scripts/lib/session-state.sh" \
    SOLEUR_SESSION_STATE_ROOT="$C4_DIR/state" \
    SOLEUR_SCRATCH_BASE="$C4_DIR/scratch" \
    ORPHAN_REAPER_EVIDENCE_FILE="$C4_DIR/orphan.ev" \
    ORPHAN_REAPER_LOCKFILE="$C4_DIR/orphan.lock" \
    TC_QUEUE_POLL_S=1 TC_WAIT_HEARTBEAT_S=0 TC_LOCK_TIMEOUT=60 TC_QUEUE_TIMEOUT=60 \
    TEST_TIMING_LOG=/dev/null TEST_GROUP=all \
    setsid timeout 120 bash "$WT_A/scripts/test-all.sh" --full
) >"$C4_DIR/a.out" 2>"$C4_DIR/a.err" &
C4_WT_A_PID=$!

_c4_ready=0
for _i in $(seq 1 600); do
  if [[ -e "$C4_DIR/ready.1" && -e "$C4_DIR/ready.2" ]]; then
    _c4_ready=1; break
  fi
  sleep 0.05
done
if (( _c4_ready == 1 )); then
  pass "C4 — worktree A launched live width-2 parallel workers in an isolated session"
else
  fail "C4 — worktree A workers did not become ready in time"; dump "$(cat "$C4_DIR/a.out" "$C4_DIR/a.err" 2>/dev/null)"
fi

# C4a: default --full in sibling worktree B (no SOLEUR_ALLOW_FULL_GATE) refuses rc=4, runs report-only orphan scan, never signals A.
C4A_RC=0
assert_fixture_dir "$C4_DIR"
(
  cd "$WT_B" && env -u CI -u SOLEUR_SUBAGENT -u SOLEUR_DISABLE_SESSION_STATE -u TC_SIBLING_RUN_COUNT -u SOLEUR_ALLOW_FULL_GATE \
    TC_SESSION_STATE="$REPO_ROOT/plugins/soleur/scripts/lib/session-state.sh" \
    SOLEUR_SESSION_STATE_ROOT="$C4_DIR/state" \
    SOLEUR_SCRATCH_BASE="$C4_DIR/scratch" \
    ORPHAN_REAPER_EVIDENCE_FILE="$C4_DIR/orphan.ev" \
    ORPHAN_REAPER_LOCKFILE="$C4_DIR/orphan.lock" \
    TC_QUEUE_POLL_S=1 TC_WAIT_HEARTBEAT_S=0 TC_LOCK_TIMEOUT=60 TC_QUEUE_TIMEOUT=60 \
    TEST_TIMING_LOG=/dev/null TEST_GROUP=all \
    timeout 60 bash "$WT_B/scripts/test-all.sh" --full
) >"$C4_DIR/b1.out" 2>"$C4_DIR/b1.err" || C4A_RC=$?
C4A_ALL="$(cat "$C4_DIR/b1.out" "$C4_DIR/b1.err" 2>/dev/null || true)"
if [[ "$C4A_RC" == "4" ]] && grep -qE '\[contention\] siblings: [1-9]' <<<"$C4A_ALL" && grep -qF " in $WT_A_REAL (" <<<"$C4A_ALL"; then
  pass "C4a — sibling worktree B default --full refused rc=4 and named worktree A in [contention] siblings"
else
  fail "C4a — expected rc=4 naming $WT_A_REAL (got rc=$C4A_RC)"; dump "$C4A_ALL"
fi
if grep -qE '^ORPHAN_SCAN .*valid=1' <<<"$C4A_ALL" && grep -qE '^ORPHAN_SCAN .*mode=report' <<<"$C4A_ALL" && grep -qE '^ORPHAN_SCAN .*signalled=0' <<<"$C4A_ALL"; then
  pass "C4a — worktree B ORPHAN_SCAN ran valid=1 mode=report signalled=0"
else
  fail "C4a — worktree B ORPHAN_SCAN missing valid=1 mode=report signalled=0"; dump "$C4A_ALL"
fi
if [[ ! -e "$C4_DIR/got_term.1" && ! -e "$C4_DIR/got_term.2" ]] && kill -0 "$C4_WT_A_PID" 2>/dev/null; then
  pass "C4a — worktree A stays alive with zero SIGTERM during worktree B refusal startup"
else
  fail "C4a — worktree A died or received SIGTERM during C4a"
fi

# C4b: SOLEUR_ALLOW_FULL_GATE=1 in worktree B runs live preamble + orphan scan, queues behind A's lock, then both exit 0.
assert_fixture_dir "$C4_DIR"
(
  cd "$WT_B" && exec env -u CI -u SOLEUR_SUBAGENT -u SOLEUR_DISABLE_SESSION_STATE -u TC_SIBLING_RUN_COUNT \
    SOLEUR_ALLOW_FULL_GATE=1 SOLEUR_TEST_JOBS=2 \
    TC_SESSION_STATE="$REPO_ROOT/plugins/soleur/scripts/lib/session-state.sh" \
    SOLEUR_SESSION_STATE_ROOT="$C4_DIR/state" \
    SOLEUR_SCRATCH_BASE="$C4_DIR/scratch" \
    ORPHAN_REAPER_EVIDENCE_FILE="$C4_DIR/orphan.ev" \
    ORPHAN_REAPER_LOCKFILE="$C4_DIR/orphan.lock" \
    TC_QUEUE_POLL_S=1 TC_WAIT_HEARTBEAT_S=0 TC_LOCK_TIMEOUT=60 TC_QUEUE_TIMEOUT=60 \
    TEST_TIMING_LOG=/dev/null TEST_GROUP=all \
    setsid timeout 120 bash "$WT_B/scripts/test-all.sh" --full
) >"$C4_DIR/b2.out" 2>"$C4_DIR/b2.err" &
C4_WT_B_PID=$!

_c4b_queued=0
for _i in $(seq 1 600); do
  _b2_now="$(cat "$C4_DIR/b2.out" "$C4_DIR/b2.err" 2>/dev/null || true)"
  if grep -qE '^ORPHAN_SCAN ' <<<"$_b2_now" && grep -q 'LOCK_WAITING:' <<<"$_b2_now"; then
    _c4b_queued=1; break
  fi
  sleep 0.05
done
# Release worktree A so both A and queued B complete cleanly.
assert_fixture_dir "$C4_DIR"
: > "$C4_DIR/release"
C4_A_RC=0; wait "$C4_WT_A_PID" || C4_A_RC=$?; C4_WT_A_PID=""
C4_B_RC=0; wait "$C4_WT_B_PID" || C4_B_RC=$?; C4_WT_B_PID=""
C4_A_ALL="$(cat "$C4_DIR/a.out" "$C4_DIR/a.err" 2>/dev/null || true)"
C4_B2_ALL="$(cat "$C4_DIR/b2.out" "$C4_DIR/b2.err" 2>/dev/null || true)"

if (( _c4b_queued == 1 )) && grep -qE '^ORPHAN_SCAN .*valid=1' <<<"$C4_B2_ALL" && grep -qE '^ORPHAN_SCAN .*mode=report' <<<"$C4_B2_ALL" && grep -qE '^ORPHAN_SCAN .*signalled=0' <<<"$C4_B2_ALL"; then
  pass "C4b — worktree B (SOLEUR_ALLOW_FULL_GATE=1) ran ORPHAN_SCAN mode=report signalled=0 and queued on LOCK_WAITING behind A"
else
  fail "C4b — worktree B did not queue cleanly with ORPHAN_SCAN mode=report signalled=0 (queued=$_c4b_queued)"; dump "$C4_B2_ALL"
fi
if [[ "$C4_A_RC" == "0" && ! -e "$C4_DIR/got_term.1" && ! -e "$C4_DIR/got_term.2" ]] \
   && ! grep -qE '^\[(KILLED|UNACCOUNTED)\]' <<<"$C4_A_ALL"; then
  pass "C4b — worktree A completed rc=0 with zero SIGTERM, zero [KILLED], and zero [UNACCOUNTED]"
else
  fail "C4b — worktree A failed or was signalled (rc=$C4_A_RC)"; dump "$C4_A_ALL"
fi
if [[ "$C4_B_RC" == "0" ]] && grep -q '^\[ok\] wtB_1 ' <<<"$C4_B2_ALL"; then
  pass "C4b — queued worktree B completed rc=0 after worktree A released the lock"
else
  fail "C4b — worktree B failed after A released (rc=$C4_B_RC)"; dump "$C4_B2_ALL"
fi

# --- C5: shell-aware static cross-worktree signal-boundary guard (#12728) ----
# Guards all executable kill/pkill/killall, non-shell signalers, and
# orphan-process-reaper.sh invocations across the 4 core scripts + all 11
# directly/transitively sourced helper libs, plus mutation/anti-FP self-tests.
C5_DIR="$TMP/c5"
assert_fixture_dir "$TMP"
mkdir -p "$C5_DIR"
assert_fixture_dir "$C5_DIR"
cat > "$C5_DIR/check_signal_boundary.py" <<'PY'
import os, re, sys

PROBE_ALLOW = {
    "test-all.sh": {
        "_ENUM_TOP_PID", "_ENUM_WD_PID", "_RUN_WD_PID",
        "_RUN_WD_TOP_PID", "_RUN_WD_PARENT_PID", "_wd_kp", "_pj_pid[j]",
    },
    "test-contention.sh": {"_hpid"},
    "session-state.sh": {"lease_pid"},
}

SIGNAL_ALLOW = {
    "test-all.sh": {
        "_wd_sleep", "_wd_kid", "_ENUM_TOP_PID", "_ENUM_WD_PID",
        "_RUN_WD_TOP_PID", "_RUN_WD_PID", "_pj_pid[j]",
    },
    "test-contention.sh": {"_hb_sleep", "_hb_pid"},
    "orphan-process-reaper.sh": {"pid"},
}

EXPECTED_FILES = 16
SIMPLE_WRAPPERS = {"nohup", "time", "!", "if", "then", "do", "else", "elif", "while", "until"}
EXEC_HEREDOC_CMDS = {"sh", "bash", "eval", "source", "."}
NON_SHELL_KILL_PATTERNS = {
    "python": re.compile(r'\b(?:os\.kill|os\.killpg|signal\.pthread_kill)\b'),
    "python3": re.compile(r'\b(?:os\.kill|os\.killpg|signal\.pthread_kill)\b'),
    "perl": re.compile(r'\bkill\s*(?:\(|\d|[A-Z_]+\b|\$)'),
    "node": re.compile(r'\bprocess\.kill\b'),
}


def shell_unquote(tok: str) -> str:
    """Resolve bash single/double quotes and backslash escapes into the literal word."""
    out = []
    in_sq = False
    in_dq = False
    i = 0
    n = len(tok)
    while i < n:
        ch = tok[i]
        if in_sq:
            if ch == "'":
                in_sq = False
            else:
                out.append(ch)
            i += 1
        elif in_dq:
            if ch == "\\" and i + 1 < n and tok[i + 1] in ('"', "\\", "$", "`", "\n"):
                if tok[i + 1] != "\n":
                    out.append(tok[i + 1])
                i += 2
            elif ch == '"':
                in_dq = False
                i += 1
            else:
                out.append(ch)
                i += 1
        else:
            if ch == "\\" and i + 1 < n:
                if tok[i + 1] != "\n":
                    out.append(tok[i + 1])
                i += 2
            elif ch == "'":
                in_sq = True
                i += 1
            elif ch == '"':
                in_dq = True
                i += 1
            else:
                out.append(ch)
                i += 1
    return "".join(out)


def find_unquoted_heredoc(line: str):
    """Return (dash, quoted_delim, delim, code_without_comments) if line has an unquoted << heredoc."""
    in_sq = False
    in_dq = False
    i = 0
    n = len(line)
    # Strip trailing comment outside quotes first
    code_end = n
    while i < n:
        ch = line[i]
        if in_sq:
            if ch == "'":
                in_sq = False
            i += 1
        elif in_dq:
            if ch == "\\" and i + 1 < n:
                i += 2
            elif ch == '"':
                in_dq = False
                i += 1
            else:
                i += 1
        else:
            if ch == "\\" and i + 1 < n:
                i += 2
            elif ch == "'":
                in_sq = True
                i += 1
            elif ch == '"':
                in_dq = True
                i += 1
            elif ch == "#" and (i == 0 or line[i - 1] in (" ", "\t", ";", "|", "&", "(")):
                code_end = i
                break
            else:
                i += 1
    code = line[:code_end]
    # Scan code for unquoted << (not <<<)
    in_sq = False
    in_dq = False
    i = 0
    m_len = len(code)
    while i < m_len:
        ch = code[i]
        if in_sq:
            if ch == "'":
                in_sq = False
            i += 1
        elif in_dq:
            if ch == "\\" and i + 1 < m_len:
                i += 2
            elif ch == '"':
                in_dq = False
                i += 1
            else:
                i += 1
        else:
            if ch == "\\" and i + 1 < m_len:
                i += 2
            elif ch == "'":
                in_sq = True
                i += 1
            elif ch == '"':
                in_dq = True
                i += 1
            elif ch == "<" and i + 1 < m_len and code[i + 1] == "<":
                if i + 2 < m_len and code[i + 2] == "<":
                    i += 3
                    continue
                j = i + 2
                dash = ""
                if j < m_len and code[j] == "-":
                    dash = "-"
                    j += 1
                while j < m_len and code[j] in (" ", "\t"):
                    j += 1
                raw_delim = []
                while j < m_len and code[j] not in (" ", "\t", "\r", "\n", ";", "|", "&", ")", ">", "<"):
                    raw_delim.append(code[j])
                    j += 1
                rd = "".join(raw_delim)
                if rd:
                    quoted = any(q in rd for q in ("'", '"', "\\"))
                    delim = shell_unquote(rd)
                    if delim and re.fullmatch(r'[A-Za-z_][A-Za-z0-9_-]*', delim):
                        return dash, quoted, delim, code
                i += 2
            else:
                i += 1
    return None


def extract_cmdsubst(src: str, start: int, line_no: int):
    """Extract balanced $(...) starting at index after '$('; quote- and case-aware."""
    i = start
    n = len(src)
    depth = 1
    in_sq = False
    in_dq = False
    sub = []
    # Track simple `case ... esac` pattern parens so `a)` does not close $(...)
    case_depth = 0
    word = []
    while i < n and depth > 0:
        ch = src[i]
        if ch == "\n":
            line_no += 1
        if in_sq:
            if ch == "'":
                in_sq = False
            sub.append(ch)
            i += 1
            continue
        if in_dq:
            if ch == "\\" and i + 1 < n:
                sub.append(ch)
                sub.append(src[i + 1])
                if src[i + 1] == "\n":
                    line_no += 1
                i += 2
                continue
            if ch == '"':
                in_dq = False
                sub.append(ch)
                i += 1
                continue
            if ch == "$" and i + 1 < n and src[i + 1] == "(":
                if i + 2 < n and src[i + 2] == "(":
                    sub.append("$((")
                    i += 3
                    continue
                inner, next_i, line_no = extract_cmdsubst(src, i + 2, line_no)
                sub.append("$(" + inner + ")")
                i = next_i
                continue
            sub.append(ch)
            i += 1
            continue
        # Unquoted inside $(...)
        if ch == "\\" and i + 1 < n:
            sub.append(ch)
            sub.append(src[i + 1])
            if src[i + 1] == "\n":
                line_no += 1
            i += 2
            continue
        if ch == "#" and (not sub or sub[-1] in (" ", "\t", "\n", ";", "|", "&", "(")):
            while i < n and src[i] != "\n":
                sub.append(src[i])
                i += 1
            continue
        if ch == "'":
            in_sq = True
            sub.append(ch)
            i += 1
            continue
        if ch == '"':
            in_dq = True
            sub.append(ch)
            i += 1
            continue
        if ch.isalnum() or ch == "_":
            word.append(ch)
        else:
            if word:
                w = "".join(word)
                if w == "case":
                    case_depth += 1
                elif w == "esac" and case_depth > 0:
                    case_depth -= 1
                word.clear()
        if ch == "$" and i + 1 < n and src[i + 1] == "(":
            if i + 2 < n and src[i + 2] == "(":
                sub.append("$((")
                i += 3
                continue
            inner, next_i, line_no = extract_cmdsubst(src, i + 2, line_no)
            sub.append("$(" + inner + ")")
            i = next_i
            continue
        if ch == "(":
            depth += 1
            sub.append(ch)
            i += 1
            continue
        if ch == ")":
            if case_depth > 0 and depth == 1:
                # Could be a `case` pattern `pat)` rather than closing `$(...)`.
                # Only close `$(...)` once `esac` balances `case`.
                sub.append(ch)
                i += 1
                continue
            depth -= 1
            if depth == 0:
                i += 1
                break
            sub.append(ch)
            i += 1
            continue
        sub.append(ch)
        i += 1
    return "".join(sub), i, line_no


def extract_unquoted_heredoc_substs(body: str, start_ln: int):
    """Return list of (line_no, snippet) for executable $(...) and `...` embedded in an unquoted heredoc body."""
    chunks = []
    i = 0
    n = len(body)
    line_no = start_ln
    while i < n:
        ch = body[i]
        if ch == "\n":
            line_no += 1
            i += 1
            continue
        if ch == "\\" and i + 1 < n:
            if body[i + 1] == "\n":
                line_no += 1
            i += 2
            continue
        if ch == "$" and i + 1 < n and body[i + 1] == "(":
            if i + 2 < n and body[i + 2] == "(":
                i += 3
                continue
            c_ln = line_no
            inner, next_i, line_no = extract_cmdsubst(body, i + 2, line_no)
            chunks.append((c_ln, inner))
            i = next_i
            continue
        if ch == "`":
            c_ln = line_no
            i += 1
            buf = []
            while i < n and body[i] != "`":
                if body[i] == "\\" and i + 1 < n:
                    buf.append(body[i + 1])
                    if body[i + 1] == "\n":
                        line_no += 1
                    i += 2
                else:
                    if body[i] == "\n":
                        line_no += 1
                    buf.append(body[i])
                    i += 1
            if i < n:
                i += 1
            chunks.append((c_ln, "".join(buf)))
            continue
        i += 1
    return chunks


def strip_non_exec_heredocs(src: str, logical_name: str):
    """Keep executable heredoc bodies (including piped `| bash`), scan interpreter heredocs and unquoted substitutions."""
    lines = src.splitlines(keepends=True)
    out = []
    heredoc_violations = []
    heredoc_chunks = []
    i = 0
    while i < len(lines):
        line = lines[i]
        out.append(line)
        hd = find_unquoted_heredoc(line)
        if hd is not None:
            dash, quoted, delim, code = hd
            words = [os.path.basename(shell_unquote(w)) for w in re.findall(r'[^\s;|&()<>]+', code)]
            is_exec = any(w in EXEC_HEREDOC_CMDS for w in words)
            interp_cmds = [w for w in words if w in NON_SHELL_KILL_PATTERNS]
            i += 1
            body_start_ln = i + 1
            body_lines = []
            while i < len(lines):
                cur = lines[i]
                cmp_line = cur.lstrip("\t") if dash else cur
                if cmp_line.rstrip("\r\n") == delim:
                    out.append("\n")
                    i += 1
                    break
                body_lines.append((i + 1, cur))
                if is_exec:
                    out.append(cur)
                else:
                    out.append("\n")
                i += 1
            if interp_cmds and body_lines:
                for ic in interp_cmds:
                    pat = NON_SHELL_KILL_PATTERNS[ic]
                    matched_ln = None
                    for bln, btxt in body_lines:
                        if pat.search(btxt):
                            matched_ln = bln
                            break
                    if matched_ln is None and pat.search("".join(b for _, b in body_lines)):
                        matched_ln = body_start_ln
                    if matched_ln is not None:
                        heredoc_violations.append(f"{logical_name}:{matched_ln}: forbidden non-shell signaler via {ic} heredoc")
            if not is_exec and not quoted and body_lines:
                full_body = "".join(b for _, b in body_lines)
                heredoc_chunks.extend(extract_unquoted_heredoc_substs(full_body, body_start_ln))
            continue
        i += 1
    return "".join(out), heredoc_violations, heredoc_chunks


def tokenize_statements(src: str):
    """Split shell source into list of simple-command token lists, handling \\\n, quotes, ${...}, comments, and nesting."""
    stmts = []
    cur = []
    buf = []
    tok_started = False
    in_sq = False
    in_dq = False
    line_no = 1
    tok_line = 1
    i = 0
    n = len(src)
    nested_chunks = []

    def flush_tok():
        nonlocal tok_started
        if tok_started or buf:
            cur.append((tok_line, "".join(buf)))
            buf.clear()
            tok_started = False

    def flush_stmt():
        flush_tok()
        if cur:
            stmts.append(list(cur))
            cur.clear()

    while i < n:
        ch = src[i]
        if in_sq:
            if ch == "'":
                in_sq = False
                buf.append(ch)
            else:
                if ch == "\n":
                    line_no += 1
                buf.append(ch)
            i += 1
            continue
        if in_dq:
            if ch == "\\" and i + 1 < n:
                nxt = src[i + 1]
                if nxt == "\n":
                    line_no += 1
                    i += 2
                    continue
                buf.append(ch)
                buf.append(nxt)
                i += 2
                continue
            if ch == '"':
                in_dq = False
                buf.append(ch)
                i += 1
                continue
            if ch == "$" and i + 1 < n and src[i + 1] == "(":
                if i + 2 < n and src[i + 2] == "(":
                    buf.append("$((")
                    i += 3
                    continue
                start_ln = line_no
                inner, next_i, line_no = extract_cmdsubst(src, i + 2, line_no)
                nested_chunks.append((start_ln, inner))
                buf.append("$(...)")
                i = next_i
                continue
            if ch == "`":
                start_ln = line_no
                i += 1
                sub = []
                while i < n and src[i] != "`":
                    if src[i] == "\\" and i + 1 < n:
                        sub.append(src[i + 1])
                        if src[i + 1] == "\n":
                            line_no += 1
                        i += 2
                    else:
                        if src[i] == "\n":
                            line_no += 1
                        sub.append(src[i])
                        i += 1
                if i < n:
                    i += 1
                nested_chunks.append((start_ln, "".join(sub)))
                buf.append("`...`")
                continue
            if ch == "\n":
                line_no += 1
            buf.append(ch)
            i += 1
            continue

        # Unquoted
        if ch == "\\" and i + 1 < n:
            if src[i + 1] == "\n":
                line_no += 1
                i += 2
                continue
            if not tok_started:
                tok_started = True
                tok_line = line_no
            buf.append(ch)
            buf.append(src[i + 1])
            i += 2
            continue
        if ch == "#" and not tok_started:
            while i < n and src[i] != "\n":
                i += 1
            continue
        if ch == "'":
            if not tok_started:
                tok_started = True
                tok_line = line_no
            in_sq = True
            buf.append(ch)
            i += 1
            continue
        if ch == '"':
            if not tok_started:
                tok_started = True
                tok_line = line_no
            in_dq = True
            buf.append(ch)
            i += 1
            continue
        if ch == "$" and i + 1 < n and src[i + 1] == "{":
            if not tok_started:
                tok_started = True
                tok_line = line_no
            depth = 1
            p_sq = False
            p_dq = False
            buf.append("${")
            i += 2
            while i < n and depth > 0:
                c2 = src[i]
                if p_sq:
                    if c2 == "\n":
                        line_no += 1
                    if c2 == "'":
                        p_sq = False
                    buf.append(c2)
                    i += 1
                    continue
                if p_dq:
                    if c2 == "\\" and i + 1 < n:
                        if src[i + 1] == "\n":
                            line_no += 1
                        buf.append(c2)
                        buf.append(src[i + 1])
                        i += 2
                        continue
                    if c2 == '"':
                        p_dq = False
                        buf.append(c2)
                        i += 1
                        continue
                    if c2 == "$" and i + 1 < n and src[i + 1] == "(":
                        if i + 2 < n and src[i + 2] == "(":
                            buf.append("$((")
                            i += 3
                            continue
                        start_ln = line_no
                        inner, next_i, line_no = extract_cmdsubst(src, i + 2, line_no)
                        nested_chunks.append((start_ln, inner))
                        buf.append("$(...)")
                        i = next_i
                        continue
                    if c2 == "`":
                        start_ln = line_no
                        i += 1
                        sub = []
                        while i < n and src[i] != "`":
                            if src[i] == "\\" and i + 1 < n:
                                sub.append(src[i + 1])
                                if src[i + 1] == "\n":
                                    line_no += 1
                                i += 2
                            else:
                                if src[i] == "\n":
                                    line_no += 1
                                sub.append(src[i])
                                i += 1
                        if i < n:
                            i += 1
                        nested_chunks.append((start_ln, "".join(sub)))
                        buf.append("`...`")
                        continue
                    if c2 == "\n":
                        line_no += 1
                    buf.append(c2)
                    i += 1
                    continue
                if c2 == "\\" and i + 1 < n:
                    if src[i + 1] == "\n":
                        line_no += 1
                    buf.append(c2)
                    buf.append(src[i + 1])
                    i += 2
                    continue
                if c2 == "'":
                    p_sq = True
                    buf.append(c2)
                    i += 1
                    continue
                if c2 == '"':
                    p_dq = True
                    buf.append(c2)
                    i += 1
                    continue
                if c2 == "$" and i + 1 < n and src[i + 1] == "(":
                    if i + 2 < n and src[i + 2] == "(":
                        buf.append("$((")
                        i += 3
                        continue
                    start_ln = line_no
                    inner, next_i, line_no = extract_cmdsubst(src, i + 2, line_no)
                    nested_chunks.append((start_ln, inner))
                    buf.append("$(...)")
                    i = next_i
                    continue
                if c2 == "`":
                    start_ln = line_no
                    i += 1
                    sub = []
                    while i < n and src[i] != "`":
                        if src[i] == "\\" and i + 1 < n:
                            sub.append(src[i + 1])
                            if src[i + 1] == "\n":
                                line_no += 1
                            i += 2
                        else:
                            if src[i] == "\n":
                                line_no += 1
                            sub.append(src[i])
                            i += 1
                    if i < n:
                        i += 1
                    nested_chunks.append((start_ln, "".join(sub)))
                    buf.append("`...`")
                    continue
                if c2 == "\n":
                    line_no += 1
                if c2 == "{":
                    depth += 1
                elif c2 == "}":
                    depth -= 1
                buf.append(c2)
                i += 1
            continue
        if ch == "$" and i + 1 < n and src[i + 1] == "(":
            if i + 2 < n and src[i + 2] == "(":
                if not tok_started:
                    tok_started = True
                    tok_line = line_no
                buf.append("$((")
                i += 3
                continue
            if not tok_started:
                tok_started = True
                tok_line = line_no
            start_ln = line_no
            inner, next_i, line_no = extract_cmdsubst(src, i + 2, line_no)
            nested_chunks.append((start_ln, inner))
            buf.append("$(...)")
            i = next_i
            continue
        if ch == "`":
            if not tok_started:
                tok_started = True
                tok_line = line_no
            start_ln = line_no
            i += 1
            sub = []
            while i < n and src[i] != "`":
                if src[i] == "\\" and i + 1 < n:
                    sub.append(src[i + 1])
                    if src[i + 1] == "\n":
                        line_no += 1
                    i += 2
                else:
                    if src[i] == "\n":
                        line_no += 1
                    sub.append(src[i])
                    i += 1
            if i < n:
                i += 1
            nested_chunks.append((start_ln, "".join(sub)))
            buf.append("`...`")
            continue
        if ch in (" ", "\t", "\r"):
            flush_tok()
            i += 1
            continue
        if ch == "\n":
            flush_stmt()
            line_no += 1
            i += 1
            continue
        if ch == "(" and tok_started and buf and buf[-1] == "=" and re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*\+?=.*', "".join(buf)):
            # Bash array literal assignment VAR=( ... ): consume elements as data while still
            # extracting any nested $(...) or `...` command substitutions inside them.
            buf.append(ch)
            i += 1
            arr_depth = 1
            arr_sq = False
            arr_dq = False
            while i < n and arr_depth > 0:
                c2 = src[i]
                if c2 == "\n":
                    line_no += 1
                if arr_sq:
                    if c2 == "'":
                        arr_sq = False
                    i += 1
                    continue
                if arr_dq:
                    if c2 == "\\" and i + 1 < n:
                        if src[i + 1] == "\n":
                            line_no += 1
                        i += 2
                        continue
                    if c2 == '"':
                        arr_dq = False
                        i += 1
                        continue
                    if c2 == "$" and i + 1 < n and src[i + 1] == "(":
                        if i + 2 < n and src[i + 2] == "(":
                            i += 3
                            continue
                        start_ln = line_no
                        inner, next_i, line_no = extract_cmdsubst(src, i + 2, line_no)
                        nested_chunks.append((start_ln, inner))
                        i = next_i
                        continue
                    if c2 == "`":
                        start_ln = line_no
                        i += 1
                        sub = []
                        while i < n and src[i] != "`":
                            if src[i] == "\\" and i + 1 < n:
                                sub.append(src[i + 1])
                                if src[i + 1] == "\n":
                                    line_no += 1
                                i += 2
                            else:
                                if src[i] == "\n":
                                    line_no += 1
                                sub.append(src[i])
                                i += 1
                        if i < n:
                            i += 1
                        nested_chunks.append((start_ln, "".join(sub)))
                        continue
                    i += 1
                    continue
                if c2 == "\\" and i + 1 < n:
                    if src[i + 1] == "\n":
                        line_no += 1
                    i += 2
                    continue
                if c2 == "#":
                    while i < n and src[i] != "\n":
                        i += 1
                    continue
                if c2 == "'":
                    arr_sq = True
                    i += 1
                    continue
                if c2 == '"':
                    arr_dq = True
                    i += 1
                    continue
                if c2 == "$" and i + 1 < n and src[i + 1] == "(":
                    if i + 2 < n and src[i + 2] == "(":
                        i += 3
                        continue
                    start_ln = line_no
                    inner, next_i, line_no = extract_cmdsubst(src, i + 2, line_no)
                    nested_chunks.append((start_ln, inner))
                    i = next_i
                    continue
                if c2 == "`":
                    start_ln = line_no
                    i += 1
                    sub = []
                    while i < n and src[i] != "`":
                        if src[i] == "\\" and i + 1 < n:
                            sub.append(src[i + 1])
                            if src[i + 1] == "\n":
                                line_no += 1
                            i += 2
                        else:
                            if src[i] == "\n":
                                line_no += 1
                            sub.append(src[i])
                            i += 1
                    if i < n:
                        i += 1
                    nested_chunks.append((start_ln, "".join(sub)))
                    continue
                if c2 == "(":
                    arr_depth += 1
                elif c2 == ")":
                    arr_depth -= 1
                i += 1
            buf.append(")")
            flush_tok()
            continue
        if ch == "&" and ((buf and buf[-1] in (">", "<")) or (not tok_started and i + 1 < n and src[i + 1] == ">")):
            # Keep & attached to redirection operators (2>&1, <&3, &>, &>>) rather than splitting the statement.
            if not tok_started:
                tok_started = True
                tok_line = line_no
            buf.append(ch)
            i += 1
            continue
        if ch in (";", "|", "&", "(", ")", "{", "}"):
            flush_stmt()
            if ch in ("|", "&") and i + 1 < n and src[i + 1] == ch:
                i += 2
            else:
                i += 1
            continue
        if not tok_started:
            tok_started = True
            tok_line = line_no
        buf.append(ch)
        i += 1

    flush_stmt()
    for base_ln, chunk in nested_chunks:
        for sub_stmt in tokenize_statements(chunk):
            stmts.append([(base_ln, t) for _, t in sub_stmt])
    return stmts


def extract_var_name(tok: str):
    """Extract plain variable name (rejecting default expansions like ${var:-0} or ${var--1})."""
    u = shell_unquote(tok)
    m = re.fullmatch(r'\$\{([A-Za-z_][A-Za-z0-9_]*(?:\[[A-Za-z0-9_]+\])?)\}', u)
    if m:
        return m.group(1)
    m = re.fullmatch(r'\$([A-Za-z_][A-Za-z0-9_]*)', u)
    if m:
        return m.group(1)
    return None


def strip_wrappers(tokens):
    """Strip redirections, env assignments, and command wrappers (with their options)."""
    cleaned = []
    skip_next = False
    for ln, t in tokens:
        if skip_next:
            skip_next = False
            continue
        if re.fullmatch(r'(?:[0-9]*)(?:>>?|<<?|[><]&[0-9-]+|[><]&|&>>?)(?:\S+)?', t):
            if re.fullmatch(r'(?:[0-9]*)(?:>>?|<<?|&>>?|[><]&)', t):
                skip_next = True
            continue
        cleaned.append((ln, t))

    idx = 0
    env_s_expansions = 0
    while idx < len(cleaned):
        ln, raw = cleaned[idx]
        u = shell_unquote(raw)
        base = os.path.basename(u)
        if re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*=.*', raw, re.DOTALL):
            idx += 1
            continue
        if base in SIMPLE_WRAPPERS:
            idx += 1
            continue
        if base in ("command", "builtin"):
            idx += 1
            while idx < len(cleaned):
                w = shell_unquote(cleaned[idx][1])
                if w == "--":
                    idx += 1
                    break
                if w.startswith("-") and len(w) > 1:
                    idx += 1
                else:
                    break
            continue
        if base == "exec":
            idx += 1
            while idx < len(cleaned):
                w = shell_unquote(cleaned[idx][1])
                if w == "--":
                    idx += 1
                    break
                if w == "-a" and idx + 1 < len(cleaned):
                    idx += 2
                elif w.startswith("-") and len(w) > 1:
                    idx += 1
                else:
                    break
            continue
        if base == "nice":
            idx += 1
            while idx < len(cleaned):
                w = shell_unquote(cleaned[idx][1])
                if w == "--":
                    idx += 1
                    break
                if w in ("-n", "--adjustment") and idx + 1 < len(cleaned):
                    idx += 2
                elif w.startswith("-"):
                    idx += 1
                else:
                    break
            continue
        if base == "env":
            idx += 1
            while idx < len(cleaned):
                w = shell_unquote(cleaned[idx][1])
                if w == "--":
                    idx += 1
                    break
                if w in ("-S", "--split-string") and idx + 1 < len(cleaned) and env_s_expansions < 8:
                    env_s_expansions += 1
                    s_ln = cleaned[idx + 1][0]
                    s_toks = [(s_ln, tok) for st in tokenize_statements(shell_unquote(cleaned[idx + 1][1])) for _, tok in st]
                    cleaned = cleaned[:idx] + s_toks + cleaned[idx + 2:]
                    continue
                if (w.startswith("--split-string=") or (w.startswith("-S") and len(w) > 2)) and env_s_expansions < 8:
                    env_s_expansions += 1
                    s_ln = cleaned[idx][0]
                    s_val = w[len("--split-string="):] if w.startswith("--split-string=") else w[2:]
                    s_toks = [(s_ln, tok) for st in tokenize_statements(s_val) for _, tok in st]
                    cleaned = cleaned[:idx] + s_toks + cleaned[idx + 1:]
                    continue
                if w in ("-u", "-C", "--unset", "--chdir") and idx + 1 < len(cleaned):
                    idx += 2
                elif w.startswith("-") or "=" in cleaned[idx][1]:
                    idx += 1
                else:
                    break
            continue
        if base in ("timeout", "gtimeout"):
            idx += 1
            while idx < len(cleaned):
                w = shell_unquote(cleaned[idx][1])
                if w == "--":
                    idx += 1
                    if idx < len(cleaned):
                        idx += 1  # duration after --
                    break
                if w in ("-k", "-s", "--signal", "--kill-after") and idx + 1 < len(cleaned):
                    idx += 2
                elif w.startswith("-"):
                    idx += 1
                else:
                    idx += 1  # duration
                    break
            continue
        if base == "xargs":
            idx += 1
            while idx < len(cleaned):
                w = shell_unquote(cleaned[idx][1])
                if w == "--":
                    idx += 1
                    break
                if w in ("-n", "-P", "-I", "-L", "-d", "-E", "-s", "-a", "--max-args", "--max-procs", "--replace", "--delimiter") and idx + 1 < len(cleaned):
                    idx += 2
                elif w.startswith("-"):
                    idx += 1
                else:
                    break
            continue
        if base == "setsid":
            idx += 1
            while idx < len(cleaned):
                w = shell_unquote(cleaned[idx][1])
                if w == "--":
                    idx += 1
                    break
                if w.startswith("-"):
                    idx += 1
                else:
                    break
            continue
        if base in ("ionice", "stdbuf"):
            idx += 1
            while idx < len(cleaned):
                w = shell_unquote(cleaned[idx][1])
                if w == "--":
                    idx += 1
                    break
                if w in ("-c", "-n", "-i", "-o", "-e") and idx + 1 < len(cleaned):
                    idx += 2
                elif w.startswith("-"):
                    idx += 1
                else:
                    break
            continue
        break
    if idx >= len(cleaned):
        return None, [], 0
    return shell_unquote(cleaned[idx][1]), cleaned[idx + 1:], cleaned[idx][0]


def function_ranges_for(src: str, func_name: str):
    lines = src.splitlines()
    ranges = []
    pat = re.compile(r'^\s*(?:function\s+)?' + re.escape(func_name) + r'\s*\(\s*\)\s*\{')
    i = 0
    while i < len(lines):
        if pat.match(lines[i]):
            start = i + 1
            depth = lines[i].count("{") - lines[i].count("}")
            j = i + 1
            while j < len(lines) and depth > 0:
                depth += lines[j].count("{") - lines[j].count("}")
                j += 1
            ranges.append((start, j))
            i = j
        else:
            i += 1
    return ranges


def scan_file(path: str, logical_name: str):
    raw_src = open(path, encoding="utf-8", errors="replace").read()
    prep, heredoc_violations, heredoc_chunks = strip_non_exec_heredocs(raw_src, logical_name)
    sig_one_ranges = function_ranges_for(raw_src, "signal_one") if logical_name == "orphan-process-reaper.sh" else []

    violations = list(heredoc_violations)
    counts = {"decode": 0, "probe": 0, "signal": 0, "reaper_report": 0}

    queue = list(tokenize_statements(prep))
    for h_ln, h_chunk in heredoc_chunks:
        for sub in tokenize_statements(h_chunk):
            queue.append([(h_ln, t) for _, t in sub])
    while queue:
        stmt = queue.pop(0)
        cmd, args, ln = strip_wrappers(stmt)
        if not cmd:
            continue
        cmd_base = os.path.basename(cmd)

        # Recurse into trap action (skipping `--` and ignoring read-only `-p`/`-l`)
        if cmd_base == "trap" and args:
            aidx = 0
            readonly_trap = False
            while aidx < len(args):
                w = shell_unquote(args[aidx][1])
                if w == "--":
                    aidx += 1
                    break
                if w in ("-p", "-l"):
                    readonly_trap = True
                    break
                if w.startswith("-") and len(w) > 1:
                    aidx += 1
                else:
                    break
            if not readonly_trap and aidx < len(args):
                action = shell_unquote(args[aidx][1])
                if action not in ("-", ""):
                    for sub in tokenize_statements(action):
                        queue.append([(args[aidx][0], t) for _, t in sub])
            continue

        if cmd_base == "eval" and args:
            payload = " ".join(shell_unquote(a[1]) for a in args)
            for sub in tokenize_statements(payload):
                queue.append([(args[0][0], t) for _, t in sub])
            continue

        # Check non-shell signalers (python/python3/perl/node)
        if cmd_base in NON_SHELL_KILL_PATTERNS and args:
            pat = NON_SHELL_KILL_PATTERNS[cmd_base]
            for k, (aln, atok) in enumerate(args):
                u = shell_unquote(atok)
                if u in ("-c", "-e", "-E", "--eval") and k + 1 < len(args):
                    payload = shell_unquote(args[k + 1][1])
                    if pat.search(payload):
                        violations.append(f"{logical_name}:{aln}: forbidden non-shell signaler via {cmd_base} {u}")
                elif u.startswith("--eval="):
                    if pat.search(u[len("--eval="):]):
                        violations.append(f"{logical_name}:{aln}: forbidden non-shell signaler via {cmd_base} --eval=")
                elif len(u) > 2 and u[:2] in ("-c", "-e", "-E"):
                    if pat.search(u[2:]):
                        violations.append(f"{logical_name}:{aln}: forbidden non-shell signaler via {cmd_base} {u[:2]}")
            continue

        # Check sh/bash/source/. for `-*c*` payloads AND orphan-process-reaper.sh invocations
        if cmd_base in ("sh", "bash", "source", ".") and args:
            for k, (aln, atok) in enumerate(args):
                u = shell_unquote(atok)
                if cmd_base in ("sh", "bash") and re.fullmatch(r'-[A-Za-z]*c[A-Za-z]*', u) and k + 1 < len(args):
                    c_idx = k + 1
                    if shell_unquote(args[c_idx][1]) == "--" and c_idx + 1 < len(args):
                        c_idx += 1
                    payload = shell_unquote(args[c_idx][1])
                    for sub in tokenize_statements(payload):
                        queue.append([(args[c_idx][0], t) for _, t in sub])
                    break
                if u.endswith("orphan-process-reaper.sh"):
                    subcmd = shell_unquote(args[k + 1][1]) if k + 1 < len(args) else ""
                    if logical_name != "orphan-process-reaper.sh":
                        if logical_name == "test-all.sh" and subcmd == "report":
                            counts["reaper_report"] += 1
                        else:
                            violations.append(f"{logical_name}:{aln}: disallowed orphan-process-reaper.sh subcommand '{subcmd}' (only 'report' in test-all.sh allowed)")
                    break
            continue

        if cmd.endswith("orphan-process-reaper.sh") and logical_name != "orphan-process-reaper.sh":
            subcmd = shell_unquote(args[0][1]) if args else ""
            if logical_name == "test-all.sh" and subcmd == "report":
                counts["reaper_report"] += 1
            else:
                violations.append(f"{logical_name}:{ln}: disallowed orphan-process-reaper.sh subcommand '{subcmd}'")
            continue

        if cmd_base in ("pkill", "killall"):
            violations.append(f"{logical_name}:{ln}: forbidden process-matching killer '{cmd}'")
            continue

        if cmd_base == "kill":
            sig = "TERM"
            seen_sig = False
            after_ddash = False
            is_decode = False
            targets = []
            idx = 0
            while idx < len(args):
                a = shell_unquote(args[idx][1])
                if not after_ddash and a == "--":
                    after_ddash = True
                    idx += 1
                    continue
                if not after_ddash and not targets and not seen_sig and a in ("-l", "-L"):
                    is_decode = True
                    idx += 1
                    break
                if not after_ddash and not targets and not seen_sig and a in ("-s", "-n") and idx + 1 < len(args):
                    sig = shell_unquote(args[idx + 1][1]).upper()
                    seen_sig = True
                    idx += 2
                    continue
                if not after_ddash and not targets and not seen_sig and a.startswith("-") and len(a) > 1:
                    sig = a[1:].upper()
                    seen_sig = True
                    idx += 1
                    continue
                targets.append(args[idx])
                idx += 1

            if is_decode:
                if logical_name != "test-all.sh":
                    violations.append(f"{logical_name}:{ln}: unexpected kill -l")
                else:
                    counts["decode"] += 1
                continue

            if not targets:
                violations.append(f"{logical_name}:{ln}: kill with no target operand")
                continue

            if sig == "0":
                allow = PROBE_ALLOW.get(logical_name, set())
                for tln, ttok in targets:
                    u = shell_unquote(ttok)
                    if u == "0" or u.startswith("-"):
                        violations.append(f"{logical_name}:{tln}: forbidden pgroup/zero kill -0 target '{ttok}'")
                        continue
                    v = extract_var_name(ttok)
                    if v not in allow:
                        violations.append(f"{logical_name}:{tln}: unallowlisted kill -0 target '{ttok}'")
                counts["probe"] += 1
                continue

            allow = SIGNAL_ALLOW.get(logical_name, set())
            counts["signal"] += 1
            for tln, ttok in targets:
                u = shell_unquote(ttok)
                if u == "0" or u.startswith("-"):
                    violations.append(f"{logical_name}:{tln}: forbidden pgroup/zero kill target '{ttok}'")
                    continue
                v = extract_var_name(ttok)
                if v not in allow:
                    violations.append(f"{logical_name}:{tln}: unallowlisted signal-delivering kill target '{ttok}' (sig={sig})")
                if logical_name == "orphan-process-reaper.sh":
                    if sig != "TERM":
                        violations.append(f"{logical_name}:{tln}: orphan-process-reaper.sh must only use SIGTERM (got {sig})")
                    if not any(s <= tln <= e for s, e in sig_one_ranges):
                        violations.append(f"{logical_name}:{tln}: kill outside signal_one() in orphan-process-reaper.sh")

    return counts, violations


def check_suite(file_specs):
    if len(file_specs) != EXPECTED_FILES:
        return [f"floor violation: checked_files={len(file_specs)} (want {EXPECTED_FILES})"], {}
    all_v = []
    all_c = {}
    for logical, path in file_specs:
        c, v = scan_file(path, logical)
        all_c[logical] = c
        all_v.extend(v)
    if all_c["test-all.sh"]["signal"] < 18:
        all_v.append(f"floor violation: test-all.sh signal kills={all_c['test-all.sh']['signal']} (want >=18)")
    if all_c["test-all.sh"]["reaper_report"] < 1:
        all_v.append(f"floor violation: test-all.sh reaper_report={all_c['test-all.sh']['reaper_report']} (want >=1)")
    if all_c["test-contention.sh"]["signal"] < 2:
        all_v.append(f"floor violation: test-contention.sh signal kills={all_c['test-contention.sh']['signal']} (want >=2)")
    if all_c["orphan-process-reaper.sh"]["signal"] != 1:
        all_v.append(f"floor violation: orphan-process-reaper.sh signal kills={all_c['orphan-process-reaper.sh']['signal']} (want ==1)")
    if all_c["session-state.sh"]["probe"] < 2 or all_c["session-state.sh"]["signal"] != 0:
        all_v.append(f"floor violation: session-state.sh probes={all_c['session-state.sh']['probe']} signal={all_c['session-state.sh']['signal']}")
    for zero_name in (
        "tmpfs-guard.sh", "scratch-root.sh", "test-weight-drift.sh",
        "test-suite-lanes.sh", "repo-write-boundary.sh", "strip-log-injection.sh",
        "test-relevance-paths.sh", "test-affected-paths.sh", "affected-glob.sh",
        "test-affected-derive-cache.sh", "test-selection-cache.sh", "tmp-classify.sh",
    ):
        if all_c[zero_name]["signal"] != 0:
            all_v.append(f"floor violation: {zero_name} signal kills={all_c[zero_name]['signal']} (want ==0)")
    return all_v, all_c


def main():
    mode = sys.argv[1]
    if mode == "empty":
        v, _ = check_suite([])
        if v:
            print("RED_AS_EXPECTED:", v[0])
            sys.exit(1)
        sys.exit(0)
    pairs = []
    for arg in sys.argv[2:]:
        logical, path = arg.split("=", 1)
        pairs.append((logical, path))
    v, c = check_suite(pairs)
    if v:
        for item in v:
            print("VIOLATION:", item)
        sys.exit(1)
    print("OK", {k: c[k] for k in ("test-all.sh", "test-contention.sh", "orphan-process-reaper.sh", "session-state.sh", "tmpfs-guard.sh")})
    sys.exit(0)


if __name__ == "__main__":
    main()
PY

C5_LIVE_ARGS=(
  "test-all.sh=$REPO_ROOT/scripts/test-all.sh"
  "test-contention.sh=$REPO_ROOT/scripts/lib/test-contention.sh"
  "orphan-process-reaper.sh=$REPO_ROOT/scripts/orphan-process-reaper.sh"
  "tmpfs-guard.sh=$REPO_ROOT/scripts/tmpfs-guard.sh"
  "scratch-root.sh=$REPO_ROOT/scripts/lib/scratch-root.sh"
  "test-weight-drift.sh=$REPO_ROOT/scripts/lib/test-weight-drift.sh"
  "test-suite-lanes.sh=$REPO_ROOT/scripts/lib/test-suite-lanes.sh"
  "repo-write-boundary.sh=$REPO_ROOT/scripts/lib/repo-write-boundary.sh"
  "strip-log-injection.sh=$REPO_ROOT/scripts/lib/strip-log-injection.sh"
  "test-relevance-paths.sh=$REPO_ROOT/scripts/lib/test-relevance-paths.sh"
  "test-affected-paths.sh=$REPO_ROOT/scripts/lib/test-affected-paths.sh"
  "affected-glob.sh=$REPO_ROOT/scripts/lib/affected-glob.sh"
  "test-affected-derive-cache.sh=$REPO_ROOT/scripts/lib/test-affected-derive-cache.sh"
  "test-selection-cache.sh=$REPO_ROOT/scripts/lib/test-selection-cache.sh"
  "session-state.sh=$REPO_ROOT/plugins/soleur/scripts/lib/session-state.sh"
  "tmp-classify.sh=$REPO_ROOT/plugins/soleur/scripts/lib/tmp-classify.sh"
)
c5_run_with_override() { # <logical-name> <override-path> -> prints stdout+stderr, returns rc
  local target_logical="$1" override_path="$2"
  local -a args=()
  local pair
  for pair in "${C5_LIVE_ARGS[@]}"; do
    if [[ "${pair%%=*}" == "$target_logical" ]]; then
      args+=("${target_logical}=${override_path}")
    else
      args+=("$pair")
    fi
  done
  python3 "$C5_DIR/check_signal_boundary.py" check "${args[@]}" 2>&1
}
C5_LAST_OUT=""
c5_assert_red() { # <logical-name> <override-path> <expected-substr>
  local out rc=0
  out="$(c5_run_with_override "$1" "$2")" || rc=$?
  C5_LAST_OUT="rc=$rc $out"
  if [[ "$rc" -eq 1 ]] && grep -qF "$3" <<<"$out"; then
    return 0
  fi
  return 1
}

C5_LIVE_OUT=""
if C5_LIVE_OUT="$(python3 "$C5_DIR/check_signal_boundary.py" check "${C5_LIVE_ARGS[@]}" 2>&1)"; then
  pass "C5 — static signal-boundary guard passed on all 16 scripts ($C5_LIVE_OUT)"
else
  fail "C5 — static signal-boundary guard rejected live repo scripts"; dump "$C5_LIVE_OUT"
fi

# C5 Mutation self-tests (M1-M5) against temp copies in $C5_DIR; every mutant verifies rc==1 and violation text.
assert_fixture_dir "$C5_DIR"
cp "$REPO_ROOT/scripts/test-all.sh" "$C5_DIR/m1-test-all.sh"
python3 - "$C5_DIR/m1-test-all.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
assert "scripts/orphan-process-reaper.sh report" in s
open(p, "w").write(s.replace("scripts/orphan-process-reaper.sh report", "scripts/orphan-process-reaper.sh reap", 1))
PY
cp "$REPO_ROOT/scripts/tmpfs-guard.sh" "$C5_DIR/m1-tmpfs-guard.sh"
printf '\nbash scripts/orphan-process-reaper.sh reap\n' >> "$C5_DIR/m1-tmpfs-guard.sh"
if c5_assert_red "test-all.sh" "$C5_DIR/m1-test-all.sh" "disallowed orphan-process-reaper.sh" \
   && c5_assert_red "tmpfs-guard.sh" "$C5_DIR/m1-tmpfs-guard.sh" "disallowed orphan-process-reaper.sh"; then
  pass "C5 M1 — orphan-process-reaper.sh reap in test-all.sh or sibling scripts fails rc=1 with violation text"
else
  fail "C5 M1 — mutant (reap) survived C5"
fi

assert_fixture_dir "$C5_DIR"
cp "$REPO_ROOT/scripts/test-all.sh" "$C5_DIR/m2-test-all.sh"
printf '\npkill -TERM sleep\n' >> "$C5_DIR/m2-test-all.sh"
cp "$REPO_ROOT/scripts/tmpfs-guard.sh" "$C5_DIR/m2-tmpfs-guard.sh"
printf '\n/usr/bin/pkill -TERM sleep\n' >> "$C5_DIR/m2-tmpfs-guard.sh"
if c5_assert_red "test-all.sh" "$C5_DIR/m2-test-all.sh" "forbidden process-matching killer" \
   && c5_assert_red "tmpfs-guard.sh" "$C5_DIR/m2-tmpfs-guard.sh" "forbidden process-matching killer"; then
  pass "C5 M2 — pkill and /usr/bin/pkill mutants fail rc=1 with violation text"
else
  fail "C5 M2 — pkill mutant survived C5"
fi

_m3a_ok=1
for _m3_case in \
  $'kill -TERM 0' \
  $'kill \\\n  -TERM 0' \
  $'/bin/kill -TERM 0' \
  $'\\kill -TERM 0' \
  $'k\x27i\x27ll -TERM 0' \
  $'2>&1 kill -TERM 0' \
  $'trap -- \x27kill -TERM 0\x27 EXIT' \
  $'command -p kill -TERM -- -123' \
  $'env -S \x27kill -TERM 0\x27' \
  $'timeout -- 5 kill -TERM 0' \
  $'setsid -c kill -TERM 0' \
  $'echo 123 | xargs kill -TERM' \
  $'bash -ec \x27kill -TERM 0\x27' \
  $'bash -c -- \x27kill -TERM 0\x27' \
  $'python3 -c \x27import os; os.kill(12345, 15)\x27' \
  $'node --eval=\x27process.kill(12345, "SIGTERM")\x27'; do
  assert_fixture_dir "$C5_DIR"
  cp "$REPO_ROOT/scripts/test-all.sh" "$C5_DIR/m3a-test-all.sh"
  printf '\n%s\n' "$_m3_case" >> "$C5_DIR/m3a-test-all.sh"
  if ! c5_assert_red "test-all.sh" "$C5_DIR/m3a-test-all.sh" "VIOLATION:"; then
    _m3a_ok=0
    fail "C5 M3a — mutant survived: $_m3_case"; dump "$C5_LAST_OUT"
  fi
done
(( _m3a_ok == 1 )) && pass "C5 M3a — kill 0, 2>&1, path-qualified, escaped, quoted, wrapper flags (env -S/timeout --/setsid -c/xargs/bash -c --), and non-shell signalers all fail rc=1"

_m3b_ok=1
for _m3_case in \
  $'kill -TERM -123 "$_wd_sleep"' \
  $'kill -TERM -0 "$_ENUM_TOP_PID"' \
  $'kill -TERM "${_wd_sleep:-0}"' \
  $'echo ${_wd_sleep:-$(kill -TERM 0)}' \
  $'kill -TERM 12345 -l'; do
  assert_fixture_dir "$C5_DIR"
  cp "$REPO_ROOT/scripts/test-all.sh" "$C5_DIR/m3b-test-all.sh"
  printf '\n%s\n' "$_m3_case" >> "$C5_DIR/m3b-test-all.sh"
  if ! c5_assert_red "test-all.sh" "$C5_DIR/m3b-test-all.sh" "VIOLATION:"; then
    _m3b_ok=0
    fail "C5 M3b — kill-parser mutant survived: $_m3_case"; dump "$C5_LAST_OUT"
  fi
done
(( _m3b_ok == 1 )) && pass "C5 M3b — negative PGID before allowlisted var, default-expansion target, unquoted \${...} cmdsubst, and trailing -l mutants all fail rc=1"

_m3c_ok=1
for _m3_case in \
  $'cat <<\x27EOF\x27 | bash\nkill -TERM 0\nEOF' \
  $'cat <<EOF >/dev/null\n$(kill -TERM 0)\nEOF' \
  $'cat <<EOF >/dev/null\n$(\nkill -TERM 0\n)\nEOF' \
  $'python3 - <<\x27EOF\x27\nimport os\nos.kill(12345, 15)\nEOF' \
  $'echo "$(echo \x27)\x27; kill -TERM 0)"'; do
  assert_fixture_dir "$C5_DIR"
  cp "$REPO_ROOT/scripts/test-all.sh" "$C5_DIR/m3c-test-all.sh"
  printf '\n%s\n' "$_m3_case" >> "$C5_DIR/m3c-test-all.sh"
  if ! c5_assert_red "test-all.sh" "$C5_DIR/m3c-test-all.sh" "VIOLATION:"; then
    _m3c_ok=0
    fail "C5 M3c — heredoc/cmdsubst mutant survived: $_m3_case"; dump "$C5_LAST_OUT"
  fi
done
(( _m3c_ok == 1 )) && pass "C5 M3c — piped heredoc, single/multi-line unquoted heredoc subst, python3 heredoc, and quoted-paren cmdsubst mutants all fail rc=1"

_m4_out=""; _m4_rc=0
_m4_out="$(python3 "$C5_DIR/check_signal_boundary.py" empty 2>&1)" || _m4_rc=$?
if [[ "$_m4_rc" -eq 1 ]] && grep -qF "floor violation: checked_files=0" <<<"$_m4_out"; then
  pass "C5 M4 — empty file list fails floor assertion rc=1 with violation text"
else
  fail "C5 M4 — empty file list survived floor assertion (rc=$_m4_rc)"; dump "$_m4_out"
fi

assert_fixture_dir "$C5_DIR"
cp "$REPO_ROOT/scripts/test-all.sh" "$C5_DIR/m5-test-all.sh"
printf '\n# kill -TERM 0\necho "do not pkill or <<MARKER"\n' >> "$C5_DIR/m5-test-all.sh"
if _m5_out="$(c5_run_with_override "test-all.sh" "$C5_DIR/m5-test-all.sh")"; then
  pass "C5 M5 — anti-FP negative control (comment kill + echo pkill + quoted <<MARKER) stays GREEN"
else
  fail "C5 M5 — anti-FP control triggered a false positive"; dump "$_m5_out"
fi

# Dispatch floor, reported directly (never through fail()): deleting C4 or C5 lowers PASSES.
(( PASSES < MIN_PASSES_FLOOR )) && { printf '[FATAL] only %s assertions passed, expected at least %s\n' "$PASSES" "$MIN_PASSES_FLOOR"; exit 1; }
echo ""
echo "=== test-all-parallel-contention: $PASSES passed, $FAILURES failed ==="
(( FAILURES == 0 )) || exit 1
exit 0
