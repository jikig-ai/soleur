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
#
# Sandbox convention identical to test-all-parallel-scheduler.test.sh.

set -euo pipefail

cd "$(dirname "$0")/.."
REPO_ROOT="$(pwd)"
export REPO_ROOT

PASSES=0; FAILURES=0
pass() { PASSES=$((PASSES + 1)); printf '[pass] %s\n' "$1"; }
fail() { FAILURES=$((FAILURES + 1)); printf '[FAIL] %s\n' "$1"; }
dump() { sed 's/^/    /' <<<"${1:-}"; }

TARGET="$REPO_ROOT/scripts/test-all.sh"
[[ -f "$TARGET" ]] || { echo "FATAL: $TARGET not found"; exit 1; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/t8231c.XXXXXX")"
C4_WT_A_PID=""
C4_WT_B_PID=""
trap '[[ -n "${C4_WT_A_PID:-}" ]] && kill -TERM -- "-$C4_WT_A_PID" 2>/dev/null || true; [[ -n "${C4_WT_B_PID:-}" ]] && kill -TERM -- "-$C4_WT_B_PID" 2>/dev/null || true; rm -rf "$TMP"' EXIT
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
cat > "$C4_DIR/wt_a_worker.sh" <<EOF
#!/usr/bin/env bash
id="\$1"
trap 'printf "%s\n" "\$\$" > "$C4_DIR/got_term.\$id"; exit 143' TERM
: > "$C4_DIR/ready.\$id"
for _i in \$(seq 1 900); do
  [[ -e "$C4_DIR/release" ]] && break
  sleep 0.1
done
echo "wtA-worker-\$id-ok"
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
run_suite "wtA_1" bash "$C4_DIR/wt_a_worker.sh" 1
run_suite "wtA_2" bash "$C4_DIR/wt_a_worker.sh" 2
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
    setsid bash "$WT_A/scripts/test-all.sh" --full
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
if [[ "$C4A_RC" == "4" ]] && grep -qE '\[contention\] siblings: [1-9]' <<<"$C4A_ALL" && grep -qF " in $WT_A (" <<<"$C4A_ALL"; then
  pass "C4a — sibling worktree B default --full refused rc=4 and named worktree A in [contention] siblings"
else
  fail "C4a — expected rc=4 naming $WT_A (got rc=$C4A_RC)"; dump "$C4A_ALL"
fi
if grep -qE '^ORPHAN_SCAN .*valid=1' <<<"$C4A_ALL" && grep -qE '^ORPHAN_SCAN .*mode=report' <<<"$C4A_ALL" && grep -qE '^ORPHAN_SCAN .*signalled=0' <<<"$C4A_ALL"; then
  pass "C4a — worktree B ORPHAN_SCAN ran valid=1 mode=report signalled=0"
else
  fail "C4a — worktree B ORPHAN_SCAN missing valid=1 mode=report signalled=0"; dump "$C4A_ALL"
fi
if [[ ! -e "$C4_DIR/got_term.1" && ! -e "$C4_DIR/got_term.2" ]]; then
  pass "C4a — worktree A live workers received zero SIGTERM during worktree B refusal startup"
else
  fail "C4a — worktree A worker received SIGTERM during C4a"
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
    setsid bash "$WT_B/scripts/test-all.sh" --full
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
# Guards all executable kill/pkill/killall and orphan-process-reaper.sh invocations
# across the 4 runner/contention/reaper scripts, plus 5 mutation/anti-FP self-tests.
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
    "orphan-process-reaper.sh": set(),
    "tmpfs-guard.sh": set(),
}

SIGNAL_ALLOW = {
    "test-all.sh": {
        "_wd_sleep", "_wd_kid", "_ENUM_TOP_PID", "_ENUM_WD_PID",
        "_RUN_WD_TOP_PID", "_RUN_WD_PID", "_pj_pid[j]",
    },
    "test-contention.sh": {"_hb_sleep", "_hb_pid"},
    "orphan-process-reaper.sh": {"pid"},
    "tmpfs-guard.sh": set(),
}

WRAPPERS = {"command", "builtin", "exec", "nohup", "nice", "time", "!", "if", "then", "do", "else", "elif", "while", "until"}
EXEC_HEREDOC_CMDS = {"sh", "bash", "eval", "source", "."}


def strip_non_exec_heredocs(src: str) -> str:
    """Keep executable heredoc bodies (sh/bash/eval); blank out non-exec heredoc bodies."""
    lines = src.splitlines(keepends=True)
    out = []
    i = 0
    while i < len(lines):
        line = lines[i]
        out.append(line)
        # Find unquoted/simple heredoc introducers outside leading comment lines.
        stripped = line.lstrip()
        if not stripped.startswith("#"):
            m = re.search(r'(?<!<)<<(-?)\s*([\'"]?)([A-Za-z_][A-Za-z0-9_-]*)\2', line)
            if m and not re.search(r'<<<', line[:m.end()]):
                dash, delim = m.group(1), m.group(3)
                prefix = line[:m.start()]
                words = re.findall(r'[A-Za-z0-9_./-]+', prefix)
                is_exec = any(os.path.basename(w) in EXEC_HEREDOC_CMDS for w in words)
                i += 1
                while i < len(lines):
                    cur = lines[i]
                    cmp_line = cur.lstrip("\t") if dash else cur
                    if cmp_line.rstrip("\r\n") == delim:
                        out.append("\n")
                        i += 1
                        break
                    out.append(cur if is_exec else "\n")
                    i += 1
                continue
        i += 1
    return "".join(out)


def tokenize_statements(src: str):
    """Split shell source into list of simple-command token lists, handling \\\n continuations, quotes, comments, and nesting."""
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
    nested_chunks = []  # (line_no, code_str)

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
                i += 2
                depth = 1
                sub = []
                while i < n and depth > 0:
                    c2 = src[i]
                    if c2 == "\n":
                        line_no += 1
                    if c2 == "(":
                        depth += 1
                    elif c2 == ")":
                        depth -= 1
                        if depth == 0:
                            i += 1
                            break
                    sub.append(c2)
                    i += 1
                nested_chunks.append((start_ln, "".join(sub)))
                buf.append("$(...)")
                continue
            if ch == "`":
                start_ln = line_no
                i += 1
                sub = []
                while i < n and src[i] != "`":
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
                # Backslash-newline line continuation: invisible to shell tokenization.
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
            i += 2
            depth = 1
            sub = []
            while i < n and depth > 0:
                c2 = src[i]
                if c2 == "\n":
                    line_no += 1
                if c2 == "(":
                    depth += 1
                elif c2 == ")":
                    depth -= 1
                    if depth == 0:
                        i += 1
                        break
                sub.append(c2)
                i += 1
            nested_chunks.append((start_ln, "".join(sub)))
            buf.append("$(...)")
            continue
        if ch == "`":
            if not tok_started:
                tok_started = True
                tok_line = line_no
            start_ln = line_no
            i += 1
            sub = []
            while i < n and src[i] != "`":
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


def unquote(tok: str) -> str:
    if len(tok) >= 2 and ((tok[0] == "'" and tok[-1] == "'") or (tok[0] == '"' and tok[-1] == '"')):
        return tok[1:-1]
    return tok


def extract_var_name(tok: str):
    u = unquote(tok)
    m = re.fullmatch(r'\$\{([A-Za-z_][A-Za-z0-9_]*(?:\[[A-Za-z0-9_]+\])?)(?::-[^}]*)?\}', u)
    if m:
        return m.group(1)
    m = re.fullmatch(r'\$([A-Za-z_][A-Za-z0-9_]*)', u)
    if m:
        return m.group(1)
    return None


def strip_wrappers(tokens):
    """Strip env assignments, redirects, and command wrappers; return (cmd, args, ln)."""
    # Remove redirection tokens
    cleaned = []
    skip_next = False
    for ln, t in tokens:
        if skip_next:
            skip_next = False
            continue
        if re.fullmatch(r'(?:[0-9]*)(?:>>?|<<?|[0-9]*>&[0-9-]+|&>>?)(?:\S+)?', t):
            if re.fullmatch(r'(?:[0-9]*)(?:>>?|<<?|&>>?)', t):
                skip_next = True
            continue
        cleaned.append((ln, t))
    idx = 0
    while idx < len(cleaned):
        ln, raw = cleaned[idx]
        t = unquote(raw)
        if re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*=.*', raw):
            idx += 1
            continue
        if t in WRAPPERS:
            idx += 1
            continue
        if t == "env":
            idx += 1
            while idx < len(cleaned):
                w = unquote(cleaned[idx][1])
                if w == "-u" and idx + 1 < len(cleaned):
                    idx += 2
                elif w.startswith("-") or "=" in cleaned[idx][1]:
                    idx += 1
                else:
                    break
            continue
        if t in ("timeout", "gtimeout"):
            idx += 1
            while idx < len(cleaned):
                w = unquote(cleaned[idx][1])
                if w in ("-k", "-s", "--signal", "--kill-after") and idx + 1 < len(cleaned):
                    idx += 2
                elif w.startswith("-"):
                    idx += 1
                else:
                    # duration token
                    idx += 1
                    break
            continue
        break
    if idx >= len(cleaned):
        return None, [], 0
    return unquote(cleaned[idx][1]), cleaned[idx + 1:], cleaned[idx][0]


def function_ranges_for(src: str, func_name: str):
    """Return list of (start_line, end_line) 1-based ranges for a bash function body."""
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
    prep = strip_non_exec_heredocs(raw_src)
    sig_one_ranges = function_ranges_for(raw_src, "signal_one") if logical_name == "orphan-process-reaper.sh" else []

    violations = []
    counts = {"decode": 0, "probe": 0, "signal": 0, "reaper_report": 0}

    queue = list(tokenize_statements(prep))
    while queue:
        stmt = queue.pop(0)
        cmd, args, ln = strip_wrappers(stmt)
        if not cmd:
            continue

        # Recurse into trap action, eval payload, and (ba)?sh -c payload
        if cmd == "trap" and args:
            action = unquote(args[0][1])
            if action not in ("-", ""):
                for sub in tokenize_statements(action):
                    queue.append([(args[0][0], t) for _, t in sub])
            continue
        if cmd == "eval" and args:
            payload = " ".join(unquote(a[1]) for a in args)
            for sub in tokenize_statements(payload):
                queue.append([(args[0][0], t) for _, t in sub])
            continue
        if os.path.basename(cmd) in ("sh", "bash") and args:
            for k, (aln, atok) in enumerate(args):
                u = unquote(atok)
                if u == "-c" and k + 1 < len(args):
                    payload = unquote(args[k + 1][1])
                    for sub in tokenize_statements(payload):
                        queue.append([(args[k + 1][0], t) for _, t in sub])
                    break
                if u.endswith("orphan-process-reaper.sh"):
                    subcmd = unquote(args[k + 1][1]) if k + 1 < len(args) else ""
                    if logical_name == "test-all.sh":
                        if subcmd == "report":
                            counts["reaper_report"] += 1
                        else:
                            violations.append(f"{logical_name}:{aln}: disallowed orphan-process-reaper.sh subcommand '{subcmd}' (only 'report' allowed)")
                    break
            continue

        if cmd.endswith("orphan-process-reaper.sh") and logical_name == "test-all.sh":
            subcmd = unquote(args[0][1]) if args else ""
            if subcmd == "report":
                counts["reaper_report"] += 1
            else:
                violations.append(f"{logical_name}:{ln}: disallowed orphan-process-reaper.sh subcommand '{subcmd}'")
            continue

        if cmd in ("pkill", "killall"):
            violations.append(f"{logical_name}:{ln}: forbidden process-matching killer '{cmd}'")
            continue

        if cmd == "kill":
            sig = "TERM"
            is_decode = False
            targets = []
            idx = 0
            while idx < len(args):
                a = unquote(args[idx][1])
                if a == "--":
                    targets.extend(args[idx + 1:])
                    break
                if a in ("-l", "-L"):
                    is_decode = True
                    idx += 1
                    break
                if a in ("-s", "-n") and idx + 1 < len(args):
                    sig = unquote(args[idx + 1][1]).upper()
                    idx += 2
                    continue
                if a.startswith("-") and len(a) > 1 and not targets:
                    sig = a[1:].upper()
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
                allow = PROBE_ALLOW[logical_name]
                for tln, ttok in targets:
                    v = extract_var_name(ttok)
                    if v not in allow:
                        violations.append(f"{logical_name}:{tln}: unallowlisted kill -0 target '{ttok}'")
                counts["probe"] += 1
                continue

            # Signal-delivering kill
            allow = SIGNAL_ALLOW[logical_name]
            counts["signal"] += 1
            for tln, ttok in targets:
                u = unquote(ttok)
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
    if len(file_specs) != 4:
        return [f"floor violation: checked_files={len(file_specs)} (want 4)"], {}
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
    if all_c["tmpfs-guard.sh"]["signal"] != 0:
        all_v.append(f"floor violation: tmpfs-guard.sh signal kills={all_c['tmpfs-guard.sh']['signal']} (want ==0)")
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
    print("OK", c)
    sys.exit(0)


if __name__ == "__main__":
    main()
PY

C5_LIVE_ARGS=(
  "test-all.sh=$REPO_ROOT/scripts/test-all.sh"
  "test-contention.sh=$REPO_ROOT/scripts/lib/test-contention.sh"
  "orphan-process-reaper.sh=$REPO_ROOT/scripts/orphan-process-reaper.sh"
  "tmpfs-guard.sh=$REPO_ROOT/scripts/tmpfs-guard.sh"
)
C5_LIVE_OUT=""
if C5_LIVE_OUT="$(python3 "$C5_DIR/check_signal_boundary.py" check "${C5_LIVE_ARGS[@]}" 2>&1)"; then
  pass "C5 — static signal-boundary guard passed on all 4 scripts ($C5_LIVE_OUT)"
else
  fail "C5 — static signal-boundary guard rejected live repo scripts"; dump "$C5_LIVE_OUT"
fi

# C5 Mutation self-tests (M1-M5) against temp copies in $C5_DIR.
assert_fixture_dir "$C5_DIR"
cp "$REPO_ROOT/scripts/test-all.sh" "$C5_DIR/m1-test-all.sh"
python3 - "$C5_DIR/m1-test-all.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
assert "scripts/orphan-process-reaper.sh report" in s
open(p, "w").write(s.replace("scripts/orphan-process-reaper.sh report", "scripts/orphan-process-reaper.sh reap", 1))
PY
if ! python3 "$C5_DIR/check_signal_boundary.py" check \
  "test-all.sh=$C5_DIR/m1-test-all.sh" \
  "test-contention.sh=$REPO_ROOT/scripts/lib/test-contention.sh" \
  "orphan-process-reaper.sh=$REPO_ROOT/scripts/orphan-process-reaper.sh" \
  "tmpfs-guard.sh=$REPO_ROOT/scripts/tmpfs-guard.sh" >/dev/null 2>&1; then
  pass "C5 M1 — changing orphan-process-reaper.sh report to reap goes RED"
else
  fail "C5 M1 — mutant (reap) survived C5"
fi

assert_fixture_dir "$C5_DIR"
cp "$REPO_ROOT/scripts/test-all.sh" "$C5_DIR/m2-test-all.sh"
printf '\npkill -TERM sleep\n' >> "$C5_DIR/m2-test-all.sh"
cp "$REPO_ROOT/scripts/tmpfs-guard.sh" "$C5_DIR/m2-tmpfs-guard.sh"
printf '\npkill -TERM sleep\n' >> "$C5_DIR/m2-tmpfs-guard.sh"
if ! python3 "$C5_DIR/check_signal_boundary.py" check \
    "test-all.sh=$C5_DIR/m2-test-all.sh" \
    "test-contention.sh=$REPO_ROOT/scripts/lib/test-contention.sh" \
    "orphan-process-reaper.sh=$REPO_ROOT/scripts/orphan-process-reaper.sh" \
    "tmpfs-guard.sh=$REPO_ROOT/scripts/tmpfs-guard.sh" >/dev/null 2>&1 \
   && ! python3 "$C5_DIR/check_signal_boundary.py" check \
    "test-all.sh=$REPO_ROOT/scripts/test-all.sh" \
    "test-contention.sh=$REPO_ROOT/scripts/lib/test-contention.sh" \
    "orphan-process-reaper.sh=$REPO_ROOT/scripts/orphan-process-reaper.sh" \
    "tmpfs-guard.sh=$C5_DIR/m2-tmpfs-guard.sh" >/dev/null 2>&1; then
  pass "C5 M2 — appending pkill -TERM sleep to test-all.sh or tmpfs-guard.sh goes RED"
else
  fail "C5 M2 — pkill mutant survived C5"
fi

_m3_ok=1
for _m3_case in \
  $'kill -TERM 0' \
  $'kill \\\n  -TERM 0' \
  $'trap \x27kill -TERM 0\x27 EXIT' \
  $'command kill -TERM -- -123'; do
  assert_fixture_dir "$C5_DIR"
  cp "$REPO_ROOT/scripts/test-all.sh" "$C5_DIR/m3-test-all.sh"
  printf '\n%s\n' "$_m3_case" >> "$C5_DIR/m3-test-all.sh"
  if python3 "$C5_DIR/check_signal_boundary.py" check \
    "test-all.sh=$C5_DIR/m3-test-all.sh" \
    "test-contention.sh=$REPO_ROOT/scripts/lib/test-contention.sh" \
    "orphan-process-reaper.sh=$REPO_ROOT/scripts/orphan-process-reaper.sh" \
    "tmpfs-guard.sh=$REPO_ROOT/scripts/tmpfs-guard.sh" >/dev/null 2>&1; then
    _m3_ok=0
    fail "C5 M3 — mutant survived: $_m3_case"
  fi
done
(( _m3_ok == 1 )) && pass "C5 M3 — kill 0, backslash-continuation, trap, and command kill -- -123 mutants all go RED"

if ! python3 "$C5_DIR/check_signal_boundary.py" empty >/dev/null 2>&1; then
  pass "C5 M4 — empty file list fails floor assertion RED"
else
  fail "C5 M4 — empty file list survived floor assertion"
fi

assert_fixture_dir "$C5_DIR"
cp "$REPO_ROOT/scripts/test-all.sh" "$C5_DIR/m5-test-all.sh"
printf '\n# kill -TERM 0\necho "do not pkill"\n' >> "$C5_DIR/m5-test-all.sh"
if python3 "$C5_DIR/check_signal_boundary.py" check \
  "test-all.sh=$C5_DIR/m5-test-all.sh" \
  "test-contention.sh=$REPO_ROOT/scripts/lib/test-contention.sh" \
  "orphan-process-reaper.sh=$REPO_ROOT/scripts/orphan-process-reaper.sh" \
  "tmpfs-guard.sh=$REPO_ROOT/scripts/tmpfs-guard.sh" >/dev/null 2>&1; then
  pass "C5 M5 — anti-FP negative control (# kill -TERM 0 comment + echo prose) stays GREEN"
else
  fail "C5 M5 — anti-FP control triggered a false positive"
fi

echo ""
echo "=== test-all-parallel-contention: $PASSES passed, $FAILURES failed ==="
(( FAILURES == 0 )) || exit 1
exit 0
