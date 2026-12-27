#!/usr/bin/env bash
# test-all-parallel-scheduler.test.sh — the parallel scheduler's contract guard (#8231).
#
# What this suite proves about scripts/test-all.sh's --jobs/SOLEUR_TEST_JOBS mode:
#
#   A1  the registered suite population is identical under parallel scheduling —
#       every run_suite registration produces exactly one rendered verdict,
#       so the terminal `=== N/M suites passed ===` denominator matches the
#       serial walk, and nothing is dropped, double-run, or misattributed.
#   A2  the top-level exit contract is preserved: a planted FAIL exits 1, a
#       planted signal-shaped exit renders [KILLED] and exits 3, a clean run
#       exits 0, and a decline keeps its skip semantics.
#   A3  verdict lines print in REGISTRATION order after drain — a late
#       registration finishing first cannot reorder the report.
#   A4  token-intersecting suites never overlap in time (shared-resource
#       serialization), and a `*` suite runs alone: it is PARKED by the pooled
#       scheduler and launches at the drain, after every non-`*` suite (#12231).
#   A5  parallel execution actually happened on this host: at least one pair of
#       independent fixtures' windows overlap (a degenerate-serial pool would
#       pass every other assertion while delivering nothing).
#   A6  the serial fallback arms: lock-not-held falls back to serial with a
#       named banner; --jobs=1 and jobs=0-class requests resolve serial; a
#       malformed value exits 2.
#   A7  the in-flight liveness pair `[run] <label> started/done` and the
#       tmp_delta=unattributed honesty field are emitted in parallel mode.
#   A8  (#12013) a red is visible at reap: the live `done` line carries the suite's
#       wall time, a non-zero rc is marked provisional (a signal-shaped one
#       unresolved), the authoritative [FAIL] verdict is unchanged and still
#       printed once, after the live line; and the pool width is a runner-only
#       carrier that no suite the runner spawns inherits.
#   A11 (#12728) runner signal-drain attribution: dual-stream [parallel]
#       RUNNER_SIGNAL_DRAIN on SIGTERM/SIGINT/unknown with live/queued/unaccounted
#       counts, measured drain [KILLED] wording (preserving non-drain selfterm
#       and pre-written-.rc workers byte-for-byte), first-signal lock, and
#       main-health-monitor.yml regex parity.
#   A12 (#14131) CI parallel opt-in & hygiene: CI with unset/1 width stays silent
#       serial, CI with explicit width engages parallel even with _pj_lock_held=0
#       (unless SOLEUR_DISABLE_SESSION_STATE=1), TEST_TIMING_LOG is demoted from
#       child env while both outer rows still record, and GIT_OPTIONAL_LOCKS is
#       NOT exported globally (operator-bootstrap scripts refuse unknown GIT_*).
#   A13 (#14252) the timing log's __run_boundary_start__ row carries `jobs=<N>`, the
#       EFFECTIVE pool width _pj_resolve_run_mode settled on (the engaged banner's
#       width=N; 1 on every serial fallback and on the unset default), never the
#       requested SOLEUR_TEST_JOBS; the __run_boundary_end__ row stays unstamped.
#       regenerate-shard-manifest.py refuses to price a window stamped jobs>1.
#
# The sandbox follows the killed-classification convention: copy the runner,
# assert each splice anchor occurs exactly once, neuter the advisory lock and
# preamble, replace the registration window with fixture calls. The scheduler's
# own additions sit INSIDE that window, so the fixture body re-arms them
# explicitly: a faked lock-held marker, then _pj_resolve_run_mode, then the
# fixture run_suite calls, then _pj_drain — the resolution call the real runner
# makes after the lock is preserved verbatim by living in the fixture body.

set -euo pipefail

cd "$(dirname "$0")/.."
REPO_ROOT="$(pwd)"
export REPO_ROOT

PASSES=0; FAILURES=0
MIN_PASSES_FLOOR=121  # the full green count (100 + 11 for A12 #14131 + 2 same-fill rows + 8 for A13 #14252); raise it in the same edit that adds an arm
pass() { PASSES=$((PASSES + 1)); printf '[pass] %s\n' "$1"; }
fail() { FAILURES=$((FAILURES + 1)); printf '[FAIL] %s\n' "$1"; }
dump() { sed 's/^/    /' <<<"${1:-}"; }

# macOS lacks `date +%N`; EPOCHREALTIME is bash 5+. Fixtures below write
# nanosecond stamps via `date +%s%N` where GNU coreutils exists — the sandbox
# arms that need it run on linux only (CI + dev hosts here).
TARGET="${TESTALL_TARGET_OVERRIDE:-$REPO_ROOT/scripts/test-all.sh}"  # overridable: point at a mutant to prove the rows red
[[ -f "$TARGET" ]] || { echo "FATAL: $TARGET not found"; exit 1; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/t8231.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
FIXTURES="$TMP/fixtures"
mkdir -p "$FIXTURES"

# --- Fixtures ---------------------------------------------------------------
# Timeline writers: each appends S/E nanosecond stamps to a shared log so the
# test can compute window overlap exactly, rather than inferring it.
mk_timeline_fixture() {  # <name> <sleep_s>
  cat > "$FIXTURES/$1.sh" <<EOF
#!/usr/bin/env bash
echo "S $1 \$(date +%s%N)" >> "$FIXTURES/timeline.log"
sleep "$2"
echo "E $1 \$(date +%s%N)" >> "$FIXTURES/timeline.log"
echo "out-$1"
echo "err-$1" >&2
exit 0
EOF
  chmod +x "$FIXTURES/$1.sh"
}
mk_timeline_fixture indA 0.4
mk_timeline_fixture indB 0.4
mk_timeline_fixture indC 0.4
mk_timeline_fixture tokA 0.4
mk_timeline_fixture tokB 0.4
mk_timeline_fixture starS 0.4
mk_timeline_fixture slowL 1.2
mk_timeline_fixture starT 0.4
mk_timeline_fixture starM 0.4
mk_timeline_fixture starTab 0.4

cat > "$FIXTURES/fail.sh" <<'EOF'
#!/usr/bin/env bash
echo "this fixture fails on purpose"
exit 1
EOF
cat > "$FIXTURES/sigred.sh" <<'EOF'
#!/usr/bin/env bash
# Interrupt the RUNNER (TERM to the pid the sandbox exported), then exit 1: a red reaped by an interrupted run.
kill -TERM "${SIGRED_TARGET:?}"
sleep 0.3
exit 1
EOF
cat > "$FIXTURES/selfterm.sh" <<'EOF'
#!/usr/bin/env bash
kill -TERM $$
sleep 5
exit 0
EOF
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
assert_fixture_dir "$FIXTURES"
cat > "$FIXTURES/envprobe.sh" <<'EOF'
#!/usr/bin/env bash
# Records runner-carrier demotions and parallel hygiene env vars (#12013, #14131).
if [ -n "${SOLEUR_TEST_JOBS+x}" ]; then own=set; else own=absent; fi
if [ -n "${SOLEUR_PJ_PROVISIONAL_FILE+x}" ]; then pj=set; else pj=absent; fi
if [ -n "${SOLEUR_PJ_FIFO+x}" ]; then ff=set; else ff=absent; fi
if [ -n "${TEST_TIMING_LOG+x}" ]; then tl=set; else tl=absent; fi
if [ -n "${GIT_OPTIONAL_LOCKS+x}" ]; then gl="$GIT_OPTIONAL_LOCKS"; else gl=absent; fi
printf '%s\n%s\n%s\n%s\n%s\n' "$own" "$pj" "$ff" "$tl" "$gl" > "${PROBE_OUT:?PROBE_OUT is not set}"
exit 0
EOF
cat > "$FIXTURES/ok.sh" <<'EOF'
#!/usr/bin/env bash
echo "fixture ok"
exit 0
EOF
assert_fixture_dir "$FIXTURES"
cat > "$FIXTURES/live_wait.sh" <<'EOF'
#!/usr/bin/env bash
# Signals readiness via $1, then stays live until _pj_drain sends SIGTERM (bounded so no orphan lingers).
: > "${1:?ready file required}"
sleep 15
exit 0
EOF
cat > "$FIXTURES/sig_after.sh" <<'EOF'
#!/usr/bin/env bash
# Waits for $SIG_WAIT_READY (proving sibling worker is live), then signals $SIG_RUNNER_TARGET.
for _i in $(seq 1 80); do
  [[ -e "${SIG_WAIT_READY:?}" ]] && break
  sleep 0.05
done
[[ -e "${SIG_WAIT_READY:?}" ]] || exit 1
kill -"${SIG_NAME:-TERM}" "${SIG_RUNNER_TARGET:?}"
exit 0
EOF
cat > "$FIXTURES/rc_then_wait.sh" <<'EOF'
#!/usr/bin/env bash
# Signals readiness ($1), waits 0.4s, then exits 143 so the wrapper overwrites 0.rc ONLY if _pj_drain did not SIGTERM it.
: > "${1:?ready file required}"
for _i in $(seq 1 8); do sleep 0.05; done
exit 143
EOF
chmod +x "$FIXTURES"/*.sh

# Release-file fixtures (#12013 backfill arms). The ORDER of two suites is decided by files, never by
# sleeps: <waitfor> is polled (at most <maxtenths> tenths of a second, so a scheduler that never lets the
# releasing suite start still terminates), <writeat> says when this suite creates its own release file.
mk_rel_fixture() {  # <name> <sleep_s> <waitfor|-> <writeat:start|end|none> [maxtenths]
  local name="$1" slp="$2" wf="$3" wa="$4" mt="${5:-20}"
  assert_fixture_dir "$FIXTURES"
  cat > "$FIXTURES/$name.sh" <<EOF
#!/usr/bin/env bash
echo "S $name \$(date +%s%N)" >> "$FIXTURES/timeline.log"
[ "$wa" = start ] && : > "$FIXTURES/rel.$name"
if [ "$wf" != "-" ]; then
  for _i in \$(seq 1 $mt); do [ -e "$FIXTURES/$wf" ] && break; sleep 0.1; done
fi
sleep "$slp"
[ "$wa" = end ] && : > "$FIXTURES/rel.$name"
echo "E $name \$(date +%s%N)" >> "$FIXTURES/timeline.log"
exit 0
EOF
  chmod +x "$FIXTURES/$name.sh"
}
mk_timeline_fixture indD 0.4
mk_timeline_fixture indE 0.4
# The four holders below keep their token for HOLD_TAIL_S after the release, and give up waiting after
# HOLD_CAP_TENTHS. Both are margins for a loaded host, not part of what is measured (#14535): the
# backfill rows assert that independents launched AFTER indA2 (indB, indC) also start before the hold
# ends, and with a 0.05 s tail and a 2 s cap a host at load ~1x its cores missed that on main and on
# branches alike. A longer tail cannot hide a scheduler that serialises independents behind the held
# token (they start after the hold ends however long it lasts), but it does widen the `S:x<E:holdT`
# window enough for a scheduler that holds a slot back while the head is blocked to pass it, so the
# bf1/bf5 arms also check, clock-free, that the independents launch before any reap (same_fill). The cost is the tail
# per arm that runs one of these holders (backfill, parked-star and accumulation arms), plus the cap on the
# FIFO-knob arms, where indA2 cannot start until the hold ends. (indA2 is the fixture the runner labels indA.)
HOLD_TAIL_S=1
HOLD_CAP_TENTHS=50
mk_rel_fixture holdT  "$HOLD_TAIL_S" rel.indA2 none "$HOLD_CAP_TENTHS"   # holds token T until indA2 has STARTED (or the cap elapses)
mk_rel_fixture headT  0.2  -        none
mk_rel_fixture headY  0.3  -        none
mk_rel_fixture xU     0.3  -        none
mk_rel_fixture indA2  0.4  -        start      # independent that releases holdT/holdQ when it starts
mk_rel_fixture holdQ  "$HOLD_TAIL_S" rel.indA2 none "$HOLD_CAP_TENTHS"   # holds T for the parked-star arms; released by indA2 starting
mk_rel_fixture holdD  0.3  -        none       # holds T for 0.3 s without waiting on anyone (drain-order and torn star arms)
mk_rel_fixture holdX  "$HOLD_TAIL_S" rel.indA2 none "$HOLD_CAP_TENTHS"   # accumulation arm: live holder of X
mk_rel_fixture holdY  "$HOLD_TAIL_S" rel.indA2 none "$HOLD_CAP_TENTHS"   # accumulation arm: live holder of Y
mk_rel_fixture qA     0.3  -        none
mk_rel_fixture qB     0.3  -        none
mk_rel_fixture s1     0.3  -        none
mk_rel_fixture qC     0.3  -        none
mk_exit_fixture() {  # <rc> — a suite that exits with exactly <rc>
  assert_fixture_dir "$FIXTURES"
  printf '#!/usr/bin/env bash\nexit %s\n' "$1" > "$FIXTURES/exit$1.sh"
  chmod +x "$FIXTURES/exit$1.sh"
}
for _erc in 128 130 137 160 255; do mk_exit_fixture "$_erc"; done

# tl_check "S:a<E:b" "E:x>=S:y" ... - every clause must hold over $FIXTURES/timeline.log (ns stamps).
# A missing label is a FAILED clause, never a skipped one. Self-tested below.
tl_check() {  # [--log <file>] <clause>...
  local log="$FIXTURES/timeline.log"
  if [[ "${1:-}" == --log ]]; then log="$2"; shift 2; fi
  python3 - "$log" "$@" <<'PY'
import sys, re
log, clauses = sys.argv[1], sys.argv[2:]
w = {}
for line in open(log):
    k, label, ns = line.split()
    w.setdefault(label, {})[k] = int(ns)
bad = 0
for c in clauses:
    m = re.fullmatch(r'([SE]):(\w+)(<|>=)([SE]):(\w+)', c)
    assert m, "bad clause " + c
    a = w.get(m.group(2), {}).get(m.group(1)); b = w.get(m.group(5), {}).get(m.group(4))
    if a is None or b is None:
        print("MISSING stamp for", c); bad += 1; continue
    ok = (a < b) if m.group(3) == '<' else (a >= b)
    if not ok:
        print("FAILED", c, a - b); bad += 1
sys.exit(1 if bad else 0)
PY
}
started_order() { grep -oE '^\[run\] [^ ]+ started' <<<"$1" | awk '{print $2}' | tr '\n' ' '; }
# run_pos <label> <started|done> - line number of the runner's own `[run]` line in ARM_OUT (empty when absent).
# These lines are written by the runner process itself, so their order is the order of its launch and reap events.
run_pos() { grep -nE "^\[run\] $1 $2" <<<"$ARM_OUT" | head -1 | cut -d: -f1 || true; }
# same_fill <label>... - every label's `started` line precedes the runner's FIRST `[run] <any> done` line, i.e. each
# launched before any reap. A clock-free check: it holds however long the hold tail is and however loaded the host,
# so it pins what the `S:x<E:holdT` timeline rows can only bound by HOLD_TAIL_S (a scheduler that keeps a slot in
# reserve while a head is blocked launches the last independent after a reap, inside the tail window). False when
# a `started` line or the first `done` line is absent, or when called with no labels.
same_fill() {
  local d s l
  (( $# > 0 )) || return 1
  d="$(grep -nE '^\[run\] [^ ]+ done' <<<"$ARM_OUT" | head -1 | cut -d: -f1 || true)"
  [[ -n "$d" ]] || return 1
  for l in "$@"; do s="$(run_pos "$l" started)"; [[ -n "$s" ]] && (( s < d )) || return 1; done
}
# same_fill_row <arm> <labels...> - one row: the arm must exit 0 and the pool must be exactly 4 wide (the runner
# lowers the requested width to nproc, free memory / per-suite MB, or a cap; run_arm pins the per-suite MB to the
# runner's 64 floor and scrubs the cap, so only nproc, or free memory under 4 x 64 MB, can), else the row fails on
# that, never blaming the scheduler.
same_fill_row() {
  local arm="$1" w; shift
  w="$(sed -n 's/^\[parallel\] mode engaged — width=\([0-9][0-9]*\) .*/\1/p' <<<"$ARM_OUT" | head -1)"
  if [[ "$ARM_RC" != 0 ]]; then
    fail "A10 — $arm: arm exited rc=$ARM_RC (timeout or crash); same-fill not measured"; dump "$ARM_OUT"
  elif [[ -z "$w" ]]; then
    fail "A10 — $arm: precondition: no 'mode engaged' line (parallel mode never engaged); same-fill not measured"; dump "$ARM_OUT"
  elif [[ "$w" != 4 ]]; then
    fail "A10 — $arm: precondition: pool width $w, need 4 (host nproc, or free memory under 256 MB, lowered it); same-fill not measured"; dump "$ARM_OUT"
  elif same_fill "$@"; then
    pass "A10 — $arm: $* all launch in the first fill, before any reap (no slot held back for the blocked head)"
  else
    fail "A10 — $arm: an independent launched only after a reap (slot held back while the head was blocked)"; dump "$ARM_OUT"
  fi
}

# --- Sandbox builder --------------------------------------------------------
# $1 = out path, $2 = arm name, $3 = lock_held (default 1; 0 omits lock-held marker).
build_sandbox() {
  local out="$1" arm="$2" lock_held="${3:-1}"
  cp "$TARGET" "$out" || return 1
  mkdir -p "$(dirname "$out")/lib" || return 1
  # repo-write-boundary.sh stays a literal cp — the boundary-relocator census
  # keys on that form. The others go through the variable loop so the file list
  # lives in one place.
  cp "$REPO_ROOT/scripts/lib/repo-write-boundary.sh" "$(dirname "$out")/lib/" || return 1
  cp "$REPO_ROOT/scripts/lib/infra-triggers.sh" "$(dirname "$out")/lib/" || return 1
  for _lib in test-relevance-paths.sh test-suite-lanes.sh; do
    cp "$REPO_ROOT/scripts/lib/$_lib" "$(dirname "$out")/lib/" || return 1
  done
  python3 - "$out" "$arm" "$FIXTURES" "$lock_held" <<'PY'
import shlex, sys
path, arm, fixtures, lock_held = sys.argv[1:5]
s = open(path).read()

def sub_once(hay, old, new, what):
    assert hay.count(old) == 1, f"expected exactly one {what}, found {hay.count(old)}"
    return hay.replace(old, new)

start_anchor = 'tc_acquire "test-all"'
end_anchor = 'tc_epilogue "${_TC_RUN_START_ENTRIES:-0}"'
assert s.count(start_anchor) == 1, "start anchor not unique"
assert s.count(end_anchor) == 1, "end anchor not unique"
i = s.index(start_anchor) + len(start_anchor)
j = s.index(end_anchor)

# Fixture body: fake (or clear) the lock-held verdict (the sandbox neutered tc_acquire),
# resolve the run mode, register the arm's fixtures, drain. _pj_resolve_run_mode
# reads SOLEUR_TEST_JOBS from the environment the arm invocation exports.
if lock_held == "1":
    lock_setup = """
declare -gA _SESSION_LOCK_ACQUIRED 2>/dev/null || true
_SESSION_LOCK_ACQUIRED[test-all]=1
_pj_lock_held=1
"""
else:
    lock_setup = """
_pj_lock_held=0
"""
prelude = lock_setup + '''
_pj_resolve_run_mode
lane_declare "tokA" "artifact:fixture-shared" "fixture token pair A"
lane_declare "tokB" "artifact:fixture-shared" "fixture token pair B"
lane_declare "starS" "*" "fixture drain barrier"
lane_declare "starT" "*" "fixture second drain barrier"
lane_declare "starM" "* artifact:bfM" "fixture multi-token drain barrier"
lane_declare "starTab" $'artifact:bfM\t*' "fixture drain barrier whose star is separated by a TAB (read -ra splits on any whitespace)"
lane_declare "holdD" "artifact:bfT" "backfill fixture: holds T for a fixed 0.3 s"
lane_declare "holdT" "artifact:bfT" "backfill fixture: holds T"
lane_declare "holdQ" "artifact:bfT" "backfill fixture: holds T (parked-star arms)"
lane_declare "headT" "artifact:bfT" "backfill fixture: queued head blocked on T"
lane_declare "headY" "artifact:bfT artifact:bfU" "backfill fixture: head on T and U"
lane_declare "xU" "artifact:bfU" "backfill fixture: shares only U with headY"
lane_declare "holdX" "artifact:bfX" "backfill fixture: live holder of X"
lane_declare "holdY" "artifact:bfY" "backfill fixture: live holder of Y"
lane_declare "qA" "artifact:bfX artifact:bfW" "backfill fixture: first queued, blocked by live X, owns W"
lane_declare "s1" "artifact:bfX" "backfill fixture: skips on X alone (whole-set dedupe arm)"
lane_declare "qB" "artifact:bfY" "backfill fixture: second queued, blocked by live Y"
lane_declare "qC" "artifact:bfW" "backfill fixture: conflicts ONLY with the queued qA (W), not with anything live"
lane_declare "starA11" "*" "A11 parked star barrier"
lane_declare "a11mix_self" "artifact:a11mix" "A11c selfterm runs before sig_after"
lane_declare "a11mix_sig" "artifact:a11mix" "A11c signals runner only after selfterm finishes"
'''
calls = {
    "clean":     [("indA","indA.sh"),("indB","indB.sh"),("indC","indC.sh")],
    "mixed":     [("indA","indA.sh"),("bad","fail.sh"),("indC","indC.sh")],
    "killed":    [("selfterm","selfterm.sh"),("indA","indA.sh")],
    "tokens":    [("tokA","tokA.sh"),("tokB","tokB.sh"),("indC","indC.sh")],
    "star":      [("indA","indA.sh"),("starS","starS.sh"),("slowL","slowL.sh"),("indB","indB.sh")],
    "starblk":   [("holdT","holdT.sh"),("headT","headT.sh"),("starS","starS.sh"),("indA","indA2.sh")],
    "twostars":  [("indA","indA.sh"),("starS","starS.sh"),("starT","starT.sh"),("indB","indB.sh")],
    "dstar":     [("indA","indA.sh"),("dstar","nonexistent-derived-star.sh"),("indB","indB.sh")],
    "drainord":  [("holdD","holdD.sh"),("starS","starS.sh"),("headT","headT.sh")],
    "starfirst": [("starS","starS.sh")] + [(f"ok{i}","ok.sh") for i in range(10)],
    "starlast":  [("indA","indA.sh"),("indB","indB.sh"),("starS","starS.sh")],
    "starsig":   [("starS","starS.sh"),("sigred","sigred.sh"),("indA","indA.sh")],
    "starm":     [("holdQ","holdQ.sh"),("starM","starM.sh"),("indA","indA2.sh")],
    "starws":    [("holdQ","holdQ.sh"),("starTab","starTab.sh"),("indA","indA2.sh")],
    "solostar":  [("starS","starS.sh")],
    "starorn":   [("holdD","holdD.sh"),("starS","starS.sh")],
    "order":     [("first","indC.sh"),("second","indB.sh"),("third","indA.sh")],
    "one":       [("okfixture","ok.sh")],
    "envprobe":  [("envprobe","envprobe.sh")],
    "envprobe2": [("envprobe","envprobe.sh"),("okfixture","ok.sh")],
    "livered":   [("slowL","slowL.sh"),("bad","fail.sh")],
    "sigred":    [("sigred","sigred.sh"),("indA","indA.sh")],
    "rcs":       [("bad","fail.sh"),("r128","exit128.sh"),("r255","exit255.sh"),("r160","exit160.sh"),("r130","exit130.sh"),("r137","exit137.sh")],
    "couple":    [],
    "bf7":       [("holdX","holdX.sh"),("s1","s1.sh"),("qA","qA.sh"),("qC","qC.sh"),("indA","indA2.sh")],
    "bf6":       [("holdX","holdX.sh"),("holdY","holdY.sh"),("qA","qA.sh"),("qB","qB.sh"),("qC","qC.sh"),("indA","indA2.sh")],
    "bf1":       [("holdT","holdT.sh"),("headT","headT.sh"),("indA","indA2.sh"),("indB","indB.sh"),("indC","indC.sh")],
    "bf5":       [("holdT","holdT.sh"),("headT","headT.sh"),("indA","indA2.sh"),("indB","indB.sh"),("indC","indC.sh"),("indD","indD.sh"),("indE","indE.sh")],
    "bf2":       [("holdT","holdT.sh"),("headY","headY.sh"),("xU","xU.sh"),("indA","indA2.sh")],
    "bf3":       [("holdQ","holdQ.sh"),("starS","starS.sh"),("indA","indA2.sh")],
    "torn":      [("holdT","holdD.sh"),("headT","headT.sh")],   # holdD: holds T 0.3 s, waits on no releaser (holdT.sh would sit out its cap)
    "many":      [("starS","starS.sh")] + [(f"ok{i}","ok.sh") for i in range(60)],
    "a11term":   [("starA11","ok.sh"),("w1","live_wait.sh",f"{fixtures}/a11term.r1"),("w2","live_wait.sh",f"{fixtures}/a11term.r2"),("post1","ok.sh"),("post2","ok.sh")],
    "a11int":    [("starA11","ok.sh"),("w1","live_wait.sh",f"{fixtures}/a11int.r1"),("w2","live_wait.sh",f"{fixtures}/a11int.r2"),("post1","ok.sh"),("post2","ok.sh")],
    "a11mix":    [("a11mix_self","selfterm.sh"),("slowL","live_wait.sh",f"{fixtures}/a11mix.r1"),("a11mix_sig","sig_after.sh")],
    "a11lock":   [("w1","live_wait.sh",f"{fixtures}/a11lock.r1")],
    "a11unknown":[("w1","live_wait.sh",f"{fixtures}/a11unknown.r1")],
    "a11rc":     [("selfrc","ok.sh")],
    "a11rc_skip":[("rcskip","rc_then_wait.sh",f"{fixtures}/a11rc_skip.r1")],
    "jobstamp":  [("okfixture","ok.sh")],
}[arm]

def _a11_poller(arm_name, sigs):
    # Wait until both live workers touch their ready files, then pause 0.1s so
    # w2's _pj_submit enters wait -n in _pj_reap before delivering the signal(s).
    # Space multiple signals by 0.05s so the kernel delivers sigs[0] before sigs[1]
    # (otherwise POSIX delivers simultaneous pending signals in ascending signal-number order).
    sig_lines = "\n  sleep 0.05\n  ".join(f'kill -{s} "$_a11_runner" 2>/dev/null || true' for s in sigs)
    r1 = shlex.quote(f"{fixtures}/{arm_name}.r1")
    r2 = shlex.quote(f"{fixtures}/{arm_name}.r2")
    return f'''
_a11_runner=$$
(
  for _i in $(seq 1 100); do
    [[ -e {r1} && -e {r2} ]] && break
    sleep 0.05
  done
  sleep 0.1
  {sig_lines}
) >/dev/null 2>&1 &
'''

extra = {
    # The runner's own pid, so the sigred fixture really interrupts the RUNNER (not its worker wrapper).
    "sigred": '''
export SIGRED_TARGET=$$
''',
    "a11term": _a11_poller("a11term", ["TERM"]),
    "a11int":  _a11_poller("a11int",  ["INT"]),
    # A11e: first-signal lock tested synchronously in post_calls (TERM then INT before _pj_drain).
    "a11lock": f'''
_a11l_r1={shlex.quote(f"{fixtures}/a11lock.r1")}
''',
    # A11c: a11mix_sig shares a lane with a11mix_self so it starts only after selfterm has completed, then waits for slowL to start and TERMs the runner.
    "a11mix": f'''
export SIG_RUNNER_TARGET=$$
export SIG_NAME=TERM
export SIG_WAIT_READY={shlex.quote(f"{fixtures}/a11mix.r1")}
''',
    # A11e: torn wait -n path (_pj_sig=1 with empty _pj_sig_name) resolves to signal=unknown.
    "a11unknown": f'''
_a11u_r1={shlex.quote(f"{fixtures}/a11unknown.r1")}
''',
    # A11e: pre-written .rc sidecar (143) on a state=live worker must NOT receive drain attribution.
    "a11rc": '''
''',
    "a11rc_skip": f'''
_a11rs_r1={shlex.quote(f"{fixtures}/a11rc_skip.r1")}
''',
    # A13 (#14252): the real runner emits the start boundary AFTER _pj_resolve_run_mode (pinned
    # statically in A13) — extra_body sits after the prelude's resolve, so the order is preserved.
    "jobstamp": '''
_emit_bytes_probe "__run_boundary_start__"
''',
    # Drive the sidecar writer for a spread of rcs and print the runner's own class for each.
    "couple": '''
for _rc in 1 2 127 128 129 130 137 143 160 192 193 255; do
  _provisional_append "rc$_rc" "$_rc"; echo "CLASS $_rc $(suite_exit_class "$_rc")"
done
''',
    # Simulate the torn reap of _pj_reap: wait -n returns with an EMPTY -p variable once (the job
    # left the table first). `rp` is the caller's local; bash scoping lets the shadowing function clear it.
    "torn": '''
_tear_once=1
wait() { builtin wait "$@"; local _r=$?; if (( _tear_once == 1 )); then _tear_once=0; rp=""; fi; return $_r; }
''',
    # Count lane_tokens_conflict calls (a clock-free cost check on the fill pass).
    "many": '''
eval "$(declare -f lane_tokens_conflict | sed '1s/lane_tokens_conflict/_ltc_orig/')"
lane_tokens_conflict() { printf x >> "''' + fixtures + '''/conflict.count"; _ltc_orig "$@"; }
''',
}
extra["starsig"] = extra["sigred"]   # star arms reuse the interrupt and torn-reap shims
extra["starorn"] = extra["torn"]
extra_body = extra.get(arm, "")
def _fmt_call(entry):
    label, script, *cargs = entry
    argv = " ".join([shlex.quote(f"{fixtures}/{script}")] + [shlex.quote(a) for a in cargs])
    return f'run_suite {shlex.quote(label)} bash {argv}\n'

post_calls = ""
if arm == "a11lock":
    # Wait for w1 readiness, then deliver SIGTERM followed synchronously by SIGINT BEFORE _pj_drain
    # snapshots _pj_sig_name: deleting `: "${_pj_sig_name:=...}"` overwrites SIGTERM -> SIGINT and fails RED.
    post_calls = '''
for _i in $(seq 1 100); do [[ -e "$_a11l_r1" ]] && break; sleep 0.05; done
[[ -e "$_a11l_r1" ]] || exit 91
kill -TERM $$
kill -INT $$
'''
elif arm == "a11unknown":
    post_calls = 'for _i in $(seq 1 100); do [[ -e "$_a11u_r1" ]] && break; sleep 0.05; done; [[ -e "$_a11u_r1" ]] || exit 91; _pj_sig=1; _pj_sig_name=""\n'
elif arm == "a11rc":
    # Poll for worker 0's .rc sidecar (no fixed sleep), wait for worker 0 exit, then simulate the TOCTOU
    # window where _pj_term_by_runner[0] was set before .rc was observed: _pj_drain's .rc reap branch must
    # clear _pj_term_by_runner[0]="" so deleting that clear makes this arm FAIL RED.
    post_calls = '''
for _i in $(seq 1 100); do [[ -f "${_pj_cap}/0.rc" ]] && break; sleep 0.05; done
[[ -f "${_pj_cap}/0.rc" ]] || exit 91
wait "${_pj_pid[0]}" 2>/dev/null || true
printf '143' > "${_pj_cap}/0.rc"
_pj_state[0]=live
_pj_live_n=1
_pj_term_by_runner[0]=SIGTERM
_pj_sig=1
_pj_sig_name=SIGTERM
'''
elif arm == "a11rc_skip":
    # Worker 0 stays alive while a sentinel 0.rc=99 exists before _pj_drain: if _pj_drain's
    # `[[ ! -f "${_pj_cap}/${j}.rc" ]]` guard skips kill -TERM, the wrapper survives 0.4s and
    # overwrites 0.rc with 143; deleting the guard kills the wrapper early, leaving exit=99 (FAIL RED).
    post_calls = '''
for _i in $(seq 1 100); do [[ -e "$_a11rs_r1" ]] && break; sleep 0.05; done
[[ -e "$_a11rs_r1" ]] || exit 91
printf '99' > "${_pj_cap}/0.rc"
_pj_sig=1
_pj_sig_name=SIGTERM
'''

# A13: the end boundary follows the drain, as in the real runner.
tail = '_emit_bytes_probe "__run_boundary_end__"\n' if arm == "jobstamp" else ""
body = prelude + extra_body + "".join(_fmt_call(c) for c in calls) + post_calls + "_pj_drain\n" + tail
s = s[:i] + body + s[j:]

s = sub_once(s, 'tc_acquire "test-all"', 'true "test-all"  # sandbox: lock neutered', 'tc_acquire call')
import re
s = re.sub(r'^tc_preamble\b.*$', 'true  # sandbox: preamble neutered', s, count=1, flags=re.M)
# The orphan-process report scans every live process (3-6 s under load) once per arm; no row reads its output.
s = sub_once(s, 'timeout 10 bash scripts/orphan-process-reaper.sh report', 'true', 'orphan reaper report call')

open(path, 'w').write(s)
print("sandbox built")
PY
}

# Stamp each output line with the wall clock (ns) it ARRIVED at, tab-separated, so a test can tell a line
# printed while a suite was still running from one replayed after it finished.
ts_filter() { local l; while IFS= read -r l; do printf '%s\t%s\n' "$(date +%s%N)" "$l"; done; }

run_arm() {  # <arm> [jobs-env] — an EMPTY second arg leaves the knob unset (serial arm)
  local arm="$1" jobs="${2-4}" lock_held="${ARM_LOCK_HELD:-1}"
  # SOLEUR_TEST_SUITE_MEM_MB=64 below is the runner's floor, PINNED (not unset like the other runner calls), so the
  # same-fill rows' 4-wide pool depends on nproc, not on the host's free memory / the 512 MB default.
  local sb="$TMP/runner-${arm}-${jobs}-lh${lock_held}.sh"
  ARM_OUT=""; ARM_RC=-1
  rm -f "$FIXTURES/timeline.log"
  build_sandbox "$sb" "$arm" "$lock_held" >/dev/null || { fail "sandbox build failed: $arm"; return 1; }
  if ARM_OUT=$(cd "$REPO_ROOT" && env -u CI -u SOLEUR_PJ_FIFO -u SOLEUR_DISABLE_SESSION_STATE -u GIT_OPTIONAL_LOCKS \
            -u SOLEUR_TEST_JOBS_CAP SOLEUR_TEST_SUITE_MEM_MB=64 SOLEUR_SUBAGENT= SOLEUR_ALLOW_FULL_GATE= \
            ${ARM_CI:+CI="$ARM_CI"} ${ARM_DISABLE_SS:+SOLEUR_DISABLE_SESSION_STATE="$ARM_DISABLE_SS"} \
            ${ARM_FIFO:+SOLEUR_PJ_FIFO="$ARM_FIFO"} TEST_TIMING_LOG="${TIMING_FILE:-/dev/null}" TEST_GROUP=all \
            ${jobs:+SOLEUR_TEST_JOBS="$jobs"} timeout 120 bash "$sb" 2>&1 | { if [[ "${ARM_TS:-}" == 1 ]]; then ts_filter; else cat; fi; }); then
    ARM_RC=0
  else
    ARM_RC=$?
  fi
  return 0
}

verdict_lines() { grep -oE '^\[(ok|FAIL|KILLED|TRIPWIRE|UNACCOUNTED)\] [^ ]+' <<<"$1" | awk '{print $2}'; }

# --- A1: population parity ---------------------------------------------------
run_arm clean 4 || true
vl="$(verdict_lines "$ARM_OUT")"
if [[ "$vl" == $'indA\nindB\nindC' && "$ARM_RC" == "0" ]]; then
  pass "A1 — every registration renders exactly one verdict; clean parallel run exits 0"
else
  fail "A1 — verdict lines '$vl' or rc=$ARM_RC wrong"; dump "$ARM_OUT"
fi
if grep -qE '^=== 3/3 suites passed ===$' <<<"$ARM_OUT"; then
  pass "A1 — the terminal marker denominator equals the registration count"
else
  fail "A1 — terminal marker wrong"; dump "$ARM_OUT"
fi
if grep -q '\[parallel\] mode engaged' <<<"$ARM_OUT"; then
  pass "A5b — the mode banner announced the engaged width"
else
  fail "A5b — no [parallel] mode-engaged banner"; dump "$ARM_OUT"
fi

# --- A5: parallel actually ran ----------------------------------------------
if python3 - "$FIXTURES/timeline.log" <<'PY'
import sys
wins = {}
for line in open(sys.argv[1]):
    k, label, ns = line.split()
    wins.setdefault(label, {})[k] = int(ns)
labels = sorted(wins)
overlap = any(
    wins[a]['S'] < wins[b]['E'] and wins[b]['S'] < wins[a]['E']
    for i, a in enumerate(labels) for b in labels[i+1:]
    if 'S' in wins[a] and 'E' in wins[a] and 'S' in wins[b] and 'E' in wins[b]
)
sys.exit(0 if overlap else 1)
PY
then
  pass "A5 — at least one independent pair's windows overlap (parallel scheduling engaged)"
else
  fail "A5 — no window overlap: the pool degenerated to serial"
fi

# --- A3: registration-order rendering ---------------------------------------
run_arm order 4 || true
order_out="$(grep -E '^--- (first|second|third) ---$' <<<"$ARM_OUT" | tr -d '-' | tr -d ' ' | paste -sd, -)" || true
if [[ "$order_out" == "first,second,third" ]]; then
  pass "A3 — verdict blocks print in registration order after drain"
else
  fail "A3 — order was $order_out"; dump "$ARM_OUT"
fi

# --- A2a: a planted FAIL exits 1 ---------------------------------------------
run_arm mixed 4 || true
if [[ "$ARM_RC" == "1" ]]; then
  pass "A2 — a fixture failure exits 1 under parallel mode"
else
  fail "A2 — mixed arm exited $ARM_RC, expected 1"; dump "$ARM_OUT"
fi
if grep -qE '^\[FAIL\] bad ' <<<"$ARM_OUT"; then
  pass "A2 — [FAIL] line survives the scheduler (unmasked)"
else
  fail "A2 — no [FAIL] bad line"; dump "$ARM_OUT"
fi
if grep -qE '^\[ok\] indA ' <<<"$ARM_OUT" && grep -qE '^\[ok\] indC ' <<<"$ARM_OUT"; then
  pass "A2 — the sibling ok verdicts are preserved beside the failure"
else
  fail "A2 — ok siblings missing"; dump "$ARM_OUT"
fi
if grep -qE '^=== 2/3 suites passed ===$' <<<"$ARM_OUT"; then
  pass "A2 — the marker counts the failure correctly"
else
  fail "A2 — marker wrong"; dump "$ARM_OUT"
fi

# --- A2b: signal-shaped exit stays [KILLED] + exit 3 -------------------------
run_arm killed 4 || true
if [[ "$ARM_RC" == "3" ]]; then
  pass "A2 — a signal-shaped fixture exit resolves to exit 3"
else
  fail "A2 — killed arm exited $ARM_RC, expected 3"; dump "$ARM_OUT"
fi
if grep -qE '^\[KILLED\] selfterm ' <<<"$ARM_OUT"; then
  pass "A2 — [KILLED] marker emitted for a 128+15 wait status"
else
  fail "A2 — no [KILLED] selfterm line"; dump "$ARM_OUT"
fi
if grep -qE '^=== 2 suites: 1 passed, 0 failed, 1 killed' <<<"$ARM_OUT"; then
  pass "A2 — the summary names the killed count"
else
  fail "A2 — summary line wrong"; dump "$ARM_OUT"
fi

# --- A4a: shared-token suites never overlap ----------------------------------
run_arm tokens 4 || true
if [[ "$ARM_RC" == "0" ]]; then
  pass "A4 — the token arm completed cleanly"
else
  fail "A4 — token arm exited $ARM_RC"; dump "$ARM_OUT"
fi
if python3 - "$FIXTURES/timeline.log" <<'PY'
import sys
wins = {}
for line in open(sys.argv[1]):
    k, label, ns = line.split()
    wins.setdefault(label, {})[k] = int(ns)
a, b = wins['tokA'], wins['tokB']
overlap = a['S'] < b['E'] and b['S'] < a['E']
sys.exit(1 if overlap else 0)
PY
then
  pass "A4 — tokA and tokB (shared artifact token) never ran concurrently"
else
  fail "A4 — token-intersecting fixtures OVERLAPPED"
fi

# --- A4b: a `*` suite runs alone, at the drain (#12231) ------------------------
# indA, starS, slowL, indB: the `*` is parked by the scheduler, so it starts only after BOTH later suites
# (slowL holds a 1.2 s window, so a premature launch overlaps it for at least 0.8 s) have ended.
assert_fixture_dir "$TMP"
TIMING_FILE="$TMP/timing.star"; : > "$TIMING_FILE"
run_arm star 4 || true
STAR_VERDICTS="$(verdict_lines "$ARM_OUT" | tr '\n' ' ')"; STAR_RC="$ARM_RC"   # also read by the FIFO star control (A10)
if python3 - "$FIXTURES/timeline.log" <<'PY'
import sys
wins = {}
for line in open(sys.argv[1]):
    k, label, ns = line.split()
    wins.setdefault(label, {})[k] = int(ns)
star = wins['starS']
bad = [l for l, w in wins.items() if l != 'starS' and 'S' in w and 'E' in w
       and star['S'] < w['E'] and w['S'] < star['E']]
sys.exit(1 if bad else 0)
PY
then
  pass "A4 — the * suite ran alone (its window overlaps no other fixture)"
else
  fail "A4 — the * suite overlapped another fixture"
fi
if tl_check "S:starS>=E:indB" "S:starS>=E:slowL" "S:starS>=E:indA"; then
  pass "A4 — star-last: the * suite started only after the suites registered both before and after it had ended"
else
  fail "A4 — star-last: the * started while an independent was still running (a parked * must launch at the drain)"; dump "$(cat "$FIXTURES/timeline.log")"
fi
if [[ "$STAR_RC" == "0" && "$STAR_VERDICTS" == "indA starS slowL indB " ]] && grep -qE '^=== 4/4 suites passed ===$' <<<"$ARM_OUT"; then
  pass "A4 — a parked * leaves the verdict lines, exit code and terminal marker in registration order"
else
  fail "A4 — star arm verdicts '$STAR_VERDICTS' rc=$STAR_RC"; dump "$ARM_OUT"
fi
STAR_TIMING_ORDER="$(cut -f1 "$TIMING_FILE" | tr '\n' ' ')"
if [[ "$STAR_TIMING_ORDER" == "indA starS slowL indB " ]]; then
  pass "A4 — TEST_TIMING_LOG rows keep registration order under a parked *"
else
  fail "A4 — timing rows '$STAR_TIMING_ORDER'"; dump "$(cat "$TIMING_FILE")"
fi
if grep -qE 'tmp_delta=-?[0-9]+$' < <(grep -E '^starS	' "$TIMING_FILE"); then
  pass "A4 — the parked * launched solo, so its tmp_delta is a number (not unattributed)"
else
  fail "A4 — starS tmp_delta is not numeric: $(grep -E '^starS' "$TIMING_FILE" | tr '\t' '>')"
fi
unset TIMING_FILE

# --- A7: liveness + honesty fields -------------------------------------------
TIMING_FILE="$TMP/timing.log"
run_arm clean 4 || true
if grep -qE '^\[run\] indA started' <<<"$ARM_OUT" && grep -qE '^\[run\] indA done' <<<"$ARM_OUT"; then
  pass "A7 — [run] started/done liveness pairs are emitted on stderr"
else
  fail "A7 — no [run] liveness lines"; dump "$ARM_OUT"
fi
if grep -q $'tmp_delta=' "$TIMING_FILE" 2>/dev/null; then
  pass "A7 — timing rows carry the tmp_delta field"
else
  fail "A7 — no tmp_delta fields in $TIMING_FILE"; dump "$(cat "$TIMING_FILE" 2>/dev/null || true)"
fi
unset TIMING_FILE

# --- A8: a red is visible at reap (#12013) ------------------------------------
# The live `[run] <label> done` line is the only signal an operator polling the log sees before
# the drain replays the verdicts in registration order. It must say how long the suite took, and
# must not read as the final word on a non-zero rc. The authoritative text — `[FAIL] bad (Nms)` —
# is untouched and still appears exactly once, after the live line.
run_arm mixed 4 || true
if grep -qE '^\[run\] bad done \(rc=1, [0-9]+ms\) — provisional' <<<"$ARM_OUT"; then
  pass "A8 — a red suite's live line carries its rc, wall time and a provisional marker"
else
  fail "A8 — no provisional live line for the failing suite"; dump "$ARM_OUT"
fi
if grep -qE '^\[run\] indA done \(rc=0, [0-9]+ms\)$' <<<"$ARM_OUT"; then
  pass "A8 — a passing suite's live line carries its wall time and no marker"
else
  fail "A8 — passing live line wrong"; dump "$ARM_OUT"
fi
n_fail="$(grep -cE '^\[FAIL\] ' <<<"$ARM_OUT" || true)"
if [[ "$n_fail" == "1" ]]; then
  pass "A8 — exactly one [FAIL] verdict line (the live line did not add a second)"
else
  fail "A8 — expected exactly one ^[FAIL] line, got $n_fail"; dump "$ARM_OUT"
fi
live_ln="$(grep -nE '^\[run\] bad done ' <<<"$ARM_OUT" | head -1 | cut -d: -f1 || true)"
verd_ln="$(grep -nE '^\[FAIL\] bad ' <<<"$ARM_OUT" | head -1 | cut -d: -f1 || true)"
if [[ -n "$live_ln" && -n "$verd_ln" ]] && (( live_ln < verd_ln )); then
  pass "A8 — the live line precedes the drain verdict"
else
  fail "A8 — live line ($live_ln) does not precede the verdict ($verd_ln)"; dump "$ARM_OUT"
fi
# A line merely PRINTED before another proves nothing against a replay in reap order, so compare the clock:
# the red's live line must arrive before the slow suite (registered first) has finished running.
ARM_TS=1 run_arm livered 4 || true
bad_ts="$(grep -E $'\t\\[run\\] bad done ' <<<"$ARM_OUT" | head -1 | cut -f1 || true)"
slow_end="$(awk '$1=="E" && $2=="slowL" {print $3; exit}' "$FIXTURES/timeline.log" 2>/dev/null)"
if [[ "$bad_ts" =~ ^[0-9]+$ && "$slow_end" =~ ^[0-9]+$ ]] && (( bad_ts < slow_end )); then
  pass "A8 — the red's live line arrived while a slower suite was still running (not replayed after it)"
else
  fail "A8 — live line stamp '$bad_ts' is not before the slow suite's end '$slow_end'"; dump "$ARM_OUT"
fi
run_arm killed 4 || true
if grep -qE '^\[run\] selfterm done \(rc=143, [0-9]+ms\) — signal-shaped, unresolved' <<<"$ARM_OUT"; then
  pass "A8 — a signal-shaped rc is labelled unresolved, not provisional-failed (ADR-177)"
else
  fail "A8 — signal-shaped live line wrong"; dump "$ARM_OUT"
fi
# The pool width is consumed by the runner and demoted from the environment, like TEST_GROUP
# (#11939): a suite that itself runs a nested test-all.sh must not inherit a pool request.
PROBE_FILE="$TMP/envprobe.reading"; rm -f "$PROBE_FILE"
export PROBE_OUT="$PROBE_FILE"; run_arm envprobe 4 || true; unset PROBE_OUT
if [[ "$(sed -n 1p "$PROBE_FILE" 2>/dev/null)" == "absent" ]]; then
  pass "A8 — SOLEUR_TEST_JOBS is not in the environment of a suite the runner spawns"
else
  fail "A8 — the pool width leaked into a spawned suite: $(cat "$PROBE_FILE" 2>/dev/null || echo '<no reading>')"; dump "$ARM_OUT"
fi
if grep -q '\[parallel\] mode engaged' <<<"$ARM_OUT"; then
  pass "A8 — the demotion did not disarm the pool (mode still engaged)"
else
  fail "A8 — the pool did not engage on the probe arm"; dump "$ARM_OUT"
fi

# Static pins for A8: one writer for the live line, one demotion, and no reintroduced raw print.
n_helper="$(grep -c '^_pj_fmt_done "\?\$' <(sed 's/^[[:space:]]*//' "$TARGET") || true)"
n_raw="$(grep -c "printf '\[run\] %s done (rc=%s)" "$TARGET" || true)"
n_def="$(grep -c '^_pj_fmt_done() {' "$TARGET" || true)"
n_dem="$(grep -c '^export -n SOLEUR_TEST_JOBS$' "$TARGET" || true)"
if [[ "$n_def" == "1" && "$n_helper" == "3" && "$n_raw" == "0" ]]; then
  pass "A8 — the live done line has one definition and exactly three call sites, no raw print survives"
else
  fail "A8 — helper defs=$n_def call-sites=$n_helper raw-prints=$n_raw (want 1/3/0)"
fi
if [[ "$n_dem" == "1" ]]; then
  pass "A8 — SOLEUR_TEST_JOBS is demoted from the environment exactly once"
else
  fail "A8 — expected one 'export -n SOLEUR_TEST_JOBS', found $n_dem"
fi

# --- A9: the provisional-red sidecar (#12013) --------------------------------------
# affected-tests.sh hands the runner SOLEUR_PJ_PROVISIONAL_FILE; the runner appends one
# `label<TAB>rc<TAB>epoch` line per red at exactly two sites (the pool reap line, the serial tail), only for
# the runner's own `failed` class (suite_exit_class), and demotes the variable from the environment of every suite it spawns. The gate reads the file
# only when its budget kills the run (plugins/soleur/scripts/affected-tests.test.sh F4).
SC="$TMP/provisional.sidecar"
sidecar_run() {  # <arm> <jobs> — fresh empty sidecar, run, leave the file for inspection
  assert_fixture_dir "$TMP"
  : > "$SC"; export SOLEUR_PJ_PROVISIONAL_FILE="$SC"; run_arm "$1" "$2" || true; unset SOLEUR_PJ_PROVISIONAL_FILE
}
t_a="$(date +%s)"
sidecar_run mixed 4
t_b="$(date +%s)"
if [[ "$(wc -l < "$SC")" == "1" ]] && awk -F'\t' -v a="$t_a" -v b="$t_b" 'NR==1 && $1=="bad" && $2==1 && $3>=a && $3<=b+1 {ok=1} END {exit !ok}' "$SC"; then
  pass "A9 — pool: a planted red is recorded once as 'bad<TAB>1<TAB>epoch' (the reap site)"
else
  fail "A9 — pool sidecar wrong: $(tr '\t\n' '>|' < "$SC")"; dump "$ARM_OUT"
fi
sidecar_run mixed ""
if [[ "$(wc -l < "$SC")" == "1" ]] && awk -F'\t' '$1=="bad" && $2==1 && $3 ~ /^[0-9]+$/ {ok=1} END {exit !ok}' "$SC"; then
  pass "A9 — serial: the same red is recorded once (the run_suite tail site; no double count with the verdict)"
else
  fail "A9 — serial sidecar wrong: $(tr '\t\n' '>|' < "$SC")"; dump "$ARM_OUT"
fi
sidecar_run clean 4
if [[ ! -s "$SC" && "$ARM_RC" == "0" ]]; then
  pass "A9 — control: an all-green pool run writes nothing"
else
  fail "A9 — clean run wrote '$(tr '\t\n' '>|' < "$SC")' (rc=$ARM_RC)"
fi
sidecar_run killed 4
if [[ ! -s "$SC" ]]; then
  pass "A9 — a signal-shaped rc (143) is never recorded as a red (ADR-177: unresolved, not failed)"
else
  fail "A9 — signal-shaped rc was recorded: $(tr '\t\n' '>|' < "$SC")"; dump "$ARM_OUT"
fi
# Measured 2026-11-05: with the runner genuinely interrupted, the drain TERMs the worker, which exits as a NAMED
# signal (the `killed` class, never recorded), so deleting the `_pj_sig == 1` line in _provisional_append survives
# this arm. The line is kept as defense in depth; this arm pins the OBSERVABLE (nothing recorded, run non-zero).
sidecar_run sigred 4
if [[ ! -s "$SC" && "$ARM_RC" != "0" ]] && grep -q 'sigred done' <<<"$ARM_OUT"; then
  pass "A9 — a red reaped after the RUNNER was interrupted (TERM to its pid) is not recorded, and the run is non-zero"
else
  fail "A9 — interrupted-run arm wrong (rc=$ARM_RC, sidecar: $(tr '\t\n' '>|' < "$SC"))"; dump "$ARM_OUT"
fi
# The writer records exactly the runner's `failed` class (suite_exit_class): 1, 128, 193..255 and an unnamed
# signal (160 -> kill -l 32 has no name) are reds the drain prints [FAIL] for; a NAMED signal (130, 137) is not.
# rc 160 = 128 + 32, and `kill -l 32` has no name on glibc but may on another host: derive the expectation.
if [[ -z "$(kill -l 32 2>/dev/null)" ]]; then RC_WANT="bad r128 r160 r255 "; else RC_WANT="bad r128 r255 "; fi
sidecar_run rcs 4
RC_LABELS="$(cut -f1 "$SC" | sort | tr '\n' ' ')"
if [[ "$RC_LABELS" == "$RC_WANT" ]]; then
  pass "A9 — pool: rc 1, 128, 255 (and an unnamed signal) are recorded; named signals 130 and 137 are not"
else
  fail "A9 — pool recorded labels '$RC_LABELS' (want '$RC_WANT')"; dump "$ARM_OUT"
fi
if grep -qE '^\[run\] r255 done \(rc=255, [0-9]+ms\) — provisional' <<<"$ARM_OUT" \
   && grep -qE '^\[run\] r130 done \(rc=130, [0-9]+ms\) — signal-shaped' <<<"$ARM_OUT"; then
  pass "A9 — the live done line uses the same classifier: 255 is provisional, a named signal (130) is signal-shaped"
else
  fail "A9 — live done-line note disagrees with suite_exit_class"; dump "$ARM_OUT"
fi
sidecar_run rcs ""
RC_LABELS="$(cut -f1 "$SC" | sort | tr '\n' ' ')"
if [[ "$RC_LABELS" == "$RC_WANT" ]]; then
  pass "A9 — serial tail: the same rc classes are recorded at the other append site"
else
  fail "A9 — serial recorded labels '$RC_LABELS' (want '$RC_WANT')"; dump "$ARM_OUT"
fi
# Coupling: for every rc the sidecar holds a line exactly when suite_exit_class says `failed`.
sidecar_run couple 4
couple_bad=0; couple_n=0
while read -r _tag _rc _cls; do
  [[ "$_tag" == CLASS ]] || continue
  couple_n=$((couple_n + 1))
  _col="$(cut -f2 "$SC")"; _has=0; grep -qx "$_rc" <<<"$_col" && _has=1
  { [[ "$_cls" == failed ]] && (( _has == 1 )); } || { [[ "$_cls" != failed ]] && (( _has == 0 )); } || couple_bad=$((couple_bad + 1))
done <<<"$ARM_OUT"
if (( couple_n == 12 )) && (( couple_bad == 0 )); then
  pass "A9 — the sidecar and suite_exit_class cannot disagree: 12 rcs, a line exactly for the failed class"
else
  fail "A9 — coupling broke: n=$couple_n disagreements=$couple_bad"; dump "$ARM_OUT"; dump "$(cat "$SC")"
fi
rm -f "$SC"; export SOLEUR_PJ_PROVISIONAL_FILE="$SC"; run_arm mixed 4 || true; unset SOLEUR_PJ_PROVISIONAL_FILE
if [[ ! -e "$SC" ]]; then
  pass "A9 — a named-but-absent sidecar is never created by the runner (the gate owns the file)"
else
  fail "A9 — the runner created the sidecar itself"
fi
# nested-runner isolation: no suite the runner spawns sees the variable.
assert_fixture_dir "$TMP"
PROBE_FILE="$TMP/envprobe.sidecar"; rm -f "$PROBE_FILE"; : > "$SC"
export PROBE_OUT="$PROBE_FILE" SOLEUR_PJ_PROVISIONAL_FILE="$SC"; run_arm envprobe 4 || true; unset PROBE_OUT SOLEUR_PJ_PROVISIONAL_FILE
if [[ "$(sed -n 2p "$PROBE_FILE" 2>/dev/null)" == "absent" && "$(sed -n 1p "$PROBE_FILE" 2>/dev/null)" == "absent" ]]; then
  pass "A9 — SOLEUR_PJ_PROVISIONAL_FILE is not in the environment of a suite the runner spawns (a nested runner cannot append)"
else
  fail "A9 — the sidecar path leaked into a spawned suite: $(tr '\n' '|' < "$PROBE_FILE" 2>/dev/null || echo '<no reading>')"; dump "$ARM_OUT"
fi
n_pdem="$(grep -c '^export -n SOLEUR_PJ_PROVISIONAL_FILE$' "$TARGET" || true)"
n_pdef="$(grep -c '^_provisional_append() {' "$TARGET" || true)"
# every non-comment mention of the writer (definition + 2 calls) and of the variable (the demotion + the
# one read inside the writer): a third caller or a raw writer written in any other shape changes a count
n_pcall="$(sed -e 's/^[[:space:]]*#.*$//' "$TARGET" | grep -c '_provisional_append' || true)"
n_pvar="$(sed -e 's/^[[:space:]]*#.*$//' "$TARGET" | grep -c 'SOLEUR_PJ_PROVISIONAL_FILE' || true)"
if [[ "$n_pdem" == "1" && "$n_pdef" == "1" && "$n_pcall" == "3" && "$n_pvar" == "2" ]]; then
  pass "A9 — one demotion, one definition, exactly two append sites (reap line + serial tail), two code mentions of the variable"
else
  fail "A9 — demotions=$n_pdem defs=$n_pdef writer-mentions=$n_pcall var-mentions=$n_pvar (want 1/1/3/2)"
fi

# --- A10: conservative backfill (#12013) -----------------------------------------------
# A candidate may launch iff a slot is free, it conflicts with no LIVE suite, and it conflicts with nothing
# still queued AHEAD of it. `*` conflicts with everything, so it runs alone: the scheduler PARKS it and launches it
# at the drain, after every non-`*` suite (#12231), so a parked `*` holds nothing back. SOLEUR_PJ_FIFO=1 restores the
# strict FIFO the runner had before (the A/B control of the measurement). Order of suites that share a token
# is registration order in both modes; only INDEPENDENT suites may jump a blocked head.

# Instrument self-test: the timeline checker must pass a real backfill timeline and FAIL an instantaneous,
# sequential one (so an overlap clause cannot pass vacuously when the fixtures degenerate), and fail on a
# missing label rather than skip it.
GOOD_TL="$TMP/tl.good"; BAD_TL="$TMP/tl.bad"
printf 'S holdT 100\nS indA2 110\nE holdT 200\nE indA2 210\n' > "$GOOD_TL"
printf 'S holdT 100\nE holdT 100\nS indA2 101\nE indA2 101\n' > "$BAD_TL"
if tl_check --log "$GOOD_TL" "S:indA2<E:holdT" >/dev/null && ! tl_check --log "$BAD_TL" "S:indA2<E:holdT" >/dev/null \
   && ! tl_check --log "$GOOD_TL" "S:nope<E:holdT" >/dev/null; then
  pass "A10 — instrument: the timeline checker passes a backfill timeline, fails a sequential one and a missing label"
else
  fail "A10 — the timeline checker is not discriminating"
fi
# The >= branch must discriminate too: a later start passes, an earlier one fails (an always-true >= survives otherwise).
if tl_check --log "$GOOD_TL" "S:indA2>=S:holdT" >/dev/null && ! tl_check --log "$GOOD_TL" "S:holdT>=S:indA2" >/dev/null; then
  pass "A10 — instrument: the >= clause passes a later start and fails an earlier one"
else
  fail "A10 — the >= branch of the timeline checker is not discriminating"
fi
# A star-last clause over a timeline that lacks the star's label must FAIL, never skip.
if ! tl_check --log "$GOOD_TL" "S:starS>=E:holdT" >/dev/null && ! tl_check --log "$BAD_TL" "S:starS>=E:indA2" >/dev/null; then
  pass "A10 — instrument: a star-last clause over a timeline with no star stamp fails (0 checked is not green)"
else
  fail "A10 — the timeline checker passed a star clause that has no star stamp"
fi

# Canonical shape: a blocked head with independent suites behind it.
run_arm bf1 4 || true
BF1_ORDER="$(verdict_lines "$ARM_OUT" | tr '\n' ' ')"
if [[ "$ARM_RC" == "0" && "$BF1_ORDER" == "holdT headT indA indB indC " ]]; then
  pass "A10 — backfill run exits 0 and the verdicts stay in registration order"
else
  fail "A10 — bf1 rc=$ARM_RC order='$BF1_ORDER'"; dump "$ARM_OUT"
fi
if tl_check "S:indA2<E:holdT" "S:indB<E:holdT" "S:indC<E:holdT" "S:headT>=E:holdT"; then
  pass "A10 — independent suites ran beside the live token holder; the token-blocked head waited for it"
else
  fail "A10 — backfill timeline wrong (independents must overlap holdT, headT must follow it)"; dump "$(cat "$FIXTURES/timeline.log")"
fi
same_fill_row bf1 indA indB indC
# Solo attribution: backfill overlaps a suite with a LATER launch, so the first one must stop claiming sole
# ownership of the machine-global tmp delta. The timing row carries the label and the tmp_delta field.
assert_fixture_dir "$TMP"
TIMING_FILE="$TMP/timing.bf1"; : > "$TIMING_FILE"
run_arm bf1 4 || true
unset TIMING_FILE
BF1_HOLD_ROW="$(grep -E '(^|[[:space:]])holdT([[:space:]]|$)' "$TMP/timing.bf1" || true)"
if grep -q 'tmp_delta=unattributed' <<<"$BF1_HOLD_ROW"; then
  pass "A10 — solo attribution: the suite overlapped by a backfilled launch reports tmp_delta=unattributed"
else
  fail "A10 — holdT's timing row lacks tmp_delta=unattributed: $(grep -E 'holdT' "$TMP/timing.bf1" | head -2 | tr '\t' '>')"
fi
# frozen from the strict-FIFO algorithm on main (recorded 2026-11-05; see the SOLEUR_PJ_FIFO arm below):
FIFO_FROZEN_ORDER="holdT headT indA indB indC "
# The star fixture's strict-FIFO launch order, recorded by running the FIFO arm against the UNMODIFIED merge-base runner
# in the commit that introduced it (#12231) - the independent anchor for this stored value:
FIFO_STAR_FROZEN_ORDER="indA starS slowL indB "

# Second blocked member after a compliant first: headY holds {T,U} behind the live T; xU shares only U.
# xU conflicts with nothing LIVE, only with the queued headY, so it must wait for headY.
run_arm bf2 4 || true
if [[ "$ARM_RC" == "0" ]] && tl_check "S:xU>=E:headY" "S:indA2<E:holdT" "S:headY>=E:holdT"; then
  pass "A10 — a suite sharing a token with an earlier QUEUED suite never jumps it (order among conflicting suites)"
else
  fail "A10 — order among conflicting suites violated"; dump "$(cat "$FIXTURES/timeline.log")"
fi

# Parked `*` (#12231): a parked `*` suite no longer blocks later token-free suites. indA2 (registered AFTER the star)
# starts while holdQ is live; the star starts only after both have ended.
run_arm bf3 4 || true
if [[ "$ARM_RC" == "0" ]] && tl_check "S:indA2<E:holdQ" "S:starS>=E:holdQ" "S:starS>=E:indA2"; then
  pass "A10 — a parked * does not block later token-free suites; it launches after both the holder and the independent ended"
else
  fail "A10 — parked-star arm wrong: a queued * must not hold back a later independent"; dump "$(cat "$FIXTURES/timeline.log")"
fi

# A token-blocked non-star ahead of the star, then an independent after it: the star must not enter the skipped set.
run_arm starblk 4 || true
if [[ "$ARM_RC" == "0" ]] && tl_check "S:indA2<E:holdT" "S:headT>=E:holdT" "S:starS>=E:headT" "S:starS>=E:indA2"; then
  pass "A10 — blocked-head star: the independent behind the star does not wait for it; the star waits for the blocked head"
else
  fail "A10 — blocked-head star arm wrong"; dump "$(cat "$FIXTURES/timeline.log")"
fi

# Two override stars: neither overlaps the other or anything, and registration order among stars holds.
run_arm twostars 4 || true
TWO_VERDICTS="$(verdict_lines "$ARM_OUT" | tr '\n' ' ')"
TWO_RUN="$(started_order "$ARM_OUT")"
if [[ "$ARM_RC" == "0" && "$TWO_VERDICTS" == "indA starS starT indB " && "$TWO_RUN" == "indA indB starS starT " ]] \
   && tl_check "S:starS>=E:indB" "S:starT>=E:starS"; then
  pass "A10 — two stars run one after the other at the drain, in registration order, never beside anything"
else
  fail "A10 — two-stars arm wrong (rc=$ARM_RC launch order '$TWO_RUN' verdicts '$TWO_VERDICTS')"; dump "$(cat "$FIXTURES/timeline.log")"
fi

# Independent of tl_check: the two stars' windows must not intersect (a release-all-parked mutant starts both together).
if python3 - "$FIXTURES/timeline.log" <<'PY'
import sys
w = {}
for line in open(sys.argv[1]):
    k, label, ns = line.split()
    w.setdefault(label, {})[k] = int(ns)
a, b = w['starS'], w['starT']
sys.exit(1 if (a['S'] < b['E'] and b['S'] < a['E']) else 0)
PY
then
  pass "A10 — two stars: the windows of starS and starT never intersect (checked without tl_check)"
else
  fail "A10 — two stars overlapped each other"; dump "$(cat "$FIXTURES/timeline.log")"
fi

# A DERIVED `*` (unreadable suite source, no override) is parked like an override one: it starts after indB is done.
run_arm dstar 4 || true
DS_B="$(run_pos indB "done")"; DS_S="$(run_pos dstar started)"
if [[ -n "$DS_B" && -n "$DS_S" ]] && (( DS_B < DS_S )) && grep -qE '^\[FAIL\] dstar ' <<<"$ARM_OUT" && [[ "$ARM_RC" != "0" ]]; then
  pass "A10 — a derived * (unreadable source) is parked until the drain, then runs and its failure is a [FAIL]"
else
  fail "A10 — derived-star arm wrong (indB done at '$DS_B', dstar started at '$DS_S', rc=$ARM_RC)"; dump "$ARM_OUT"
fi

# Drain order: the token-blocked head launches before the parked star, whatever the registration order.
run_arm drainord 4 || true
if [[ "$ARM_RC" == "0" ]] && tl_check "S:headT>=E:holdD" "S:starS>=E:headT"; then
  pass "A10 — drain order: a token-blocked non-* launches before the parked * (the release comes after the pass)"
else
  fail "A10 — the * was released before a queued non-* suite"; dump "$(cat "$FIXTURES/timeline.log")"
fi

# A star registered FIRST, with nothing to stamp: the ten suites behind it must all finish before it starts.
run_arm starfirst 4 || true
SF_LAST="$(run_pos ok9 "done")"; SF_STAR="$(run_pos starS started)"
if [[ "$ARM_RC" == "0" && -n "$SF_LAST" && -n "$SF_STAR" ]] && (( SF_LAST < SF_STAR )); then
  pass "A10 — star-first: a * registered first starts only after every later suite has finished (not on the empty pool)"
else
  fail "A10 — star-first arm wrong (ok9 done at '$SF_LAST', starS started at '$SF_STAR', rc=$ARM_RC)"; dump "$ARM_OUT"
fi

# Must-PASS (non-canonical): a star registered LAST keeps registration-order verdicts and runs alone after the others.
run_arm starlast 4 || true
if [[ "$ARM_RC" == "0" && "$(verdict_lines "$ARM_OUT" | tr '\n' ' ')" == "indA indB starS " ]] && tl_check "S:starS>=E:indA" "S:starS>=E:indB"; then
  pass "A10 — a * registered last runs alone after the others and the verdicts keep registration order"
else
  fail "A10 — star-last-registered arm wrong"; dump "$ARM_OUT"
fi

# Multi-token set containing `*`: parked like any `*` (the match is word-bounded, not equality with a lone `*`).
run_arm starm 4 || true
if [[ "$ARM_RC" == "0" ]] && tl_check "S:indA2<E:holdQ" "S:starM>=E:holdQ" "S:starM>=E:indA2"; then
  pass "A10 — a multi-token set containing * is parked like a lone *"
else
  fail "A10 — multi-token star arm wrong"; dump "$(cat "$FIXTURES/timeline.log")"
fi

# The star as a TAB-separated token: lane_tokens_conflict (read -ra) treats it as a star, so it must be parked too.
run_arm starws 4 || true
if [[ "$ARM_RC" == "0" ]] && tl_check "S:indA2<E:holdQ" "S:starTab>=E:holdQ" "S:starTab>=E:indA2"; then
  pass "A10 — a * separated from another token by a tab is parked like any * (one star predicate for park and conflict)"
else
  fail "A10 — tab-separated star arm wrong: the park and the conflict rule disagree about what a star is"; dump "$(cat "$FIXTURES/timeline.log")"
fi

# A lone star (nothing else registered) must still run: the drain releases it. Kills a release that needs a non-star
# to have been submitted, and one that lives only in the reap paths.
run_arm solostar 4 || true
if [[ "$ARM_RC" == "0" ]] && grep -qE '^\[run\] starS started' <<<"$ARM_OUT" && grep -qE '^=== 1/1 suites passed ===$' <<<"$ARM_OUT"; then
  pass "A10 — a lone * suite is released at the drain and runs (1/1)"
else
  fail "A10 — lone-star arm wrong (rc=$ARM_RC)"; dump "$ARM_OUT"
fi

# Signal while parked: the star is registered FIRST and parked; the interrupt arrives before the drain, so it never starts.
run_arm starsig 4 || true
if [[ "$ARM_RC" != "0" ]] && ! grep -qE '^\[run\] starS started' <<<"$ARM_OUT" && grep -qE '^\[UNACCOUNTED\] starS ' <<<"$ARM_OUT"; then
  pass "A10 — an interrupt that lands before the drain leaves the parked * unlaunched and UNACCOUNTED"
else
  fail "A10 — signal-while-parked arm wrong (rc=$ARM_RC)"; dump "$ARM_OUT"
fi

# Several queued blockers: qC conflicts ONLY with the queued qA (token W), while qB (a different token) was skipped
# between them. The skipped set must ACCUMULATE; an implementation that remembers only the latest skipped suite
# (or looks one entry ahead) lets qC jump qA.
run_arm bf6 4 || true
if [[ "$ARM_RC" == "0" ]] && tl_check "S:qC>=E:qA" "S:qA>=E:holdX" "S:qB>=E:holdY" "S:indA2<E:holdX"; then
  pass "A10 — the queued-ahead set accumulates: a suite sharing a token with an earlier queued suite waits for it behind other skips"
else
  fail "A10 — queued-ahead set did not accumulate"; dump "$(cat "$FIXTURES/timeline.log")"
fi

# Whole-set dedupe: s1 skips on X alone; qA then skips on the SET {X, W}. The union must still gain W, or qC (which
# conflicts only with the queued qA, through W) jumps it. A dedupe keyed on the first token only drops W.
run_arm bf7 4 || true
if [[ "$ARM_RC" == "0" ]] && tl_check "S:qC>=E:qA" "S:qA>=E:holdX" "S:s1>=E:holdX" "S:indA2<E:holdX"; then
  pass "A10 — de-duplicated skip set never drops a word of a multi-token set (qC still waits for qA)"
else
  fail "A10 — whole-set dedupe arm wrong"; dump "$(cat "$FIXTURES/timeline.log")"
fi

# (No starvation arm: _pj_submit blocks while the pool is saturated, so the queue never holds an independent suite
# beside a token-ready head when a slot frees - "head tried last" is observationally equivalent at the launcher.
# Measured with an order-preserving head-last mutant on 2026-11-05: it survives, and is equivalent for that reason.
# The head-first rule is pinned by the order-among-conflicting arms above (bf2, bf6, bf7), which a head-last
# reordering of the queue does fail.)

# Torn reap: wait -n comes back with an empty -p variable once. The torn branch never calls _pj_fill, so a
# queued suite is launched by the drain's own fill and must still be reaped (not left UNACCOUNTED).
run_arm torn 4 || true
if [[ "$ARM_RC" == "0" ]] && ! grep -q 'UNACCOUNTED' <<<"$ARM_OUT" && [[ "$(verdict_lines "$ARM_OUT" | tr '\n' ' ')" == "holdT headT " ]]; then
  pass "A10 — a torn reap does not strand a queued suite (drain fills until empty)"
else
  fail "A10 — torn-reap drain left a suite unaccounted (rc=$ARM_RC)"; dump "$ARM_OUT"
fi

# Torn reap with a parked star: the tear hits the last non-star, and the drain's own fill must still release the star.
run_arm starorn 4 || true
if [[ "$ARM_RC" == "0" ]] && ! grep -q 'UNACCOUNTED' <<<"$ARM_OUT" && [[ "$(verdict_lines "$ARM_OUT" | tr '\n' ' ')" == "holdD starS " ]] && tl_check "S:starS>=E:holdD"; then
  pass "A10 — a torn reap of the last non-* still releases the parked * (released from _pj_fill, not only the normal reap)"
else
  fail "A10 — torn-reap star arm wrong (rc=$ARM_RC)"; dump "$ARM_OUT"
fi

# The knob: SOLEUR_PJ_FIFO=1 reproduces strict FIFO exactly - independents wait behind the blocked head, and the
# launch order equals the frozen order recorded from main.
ARM_FIFO=1 run_arm bf1 4 || true
# `S:indB>=E:holdT`, not `S:indB>=S:headT`: under FIFO headT and indB are launched in the same fill,
# milliseconds apart, and each writes its own start stamp, so their order is process-start jitter
# (measured: indB 3.4 ms first at load 8.6/16, #14535). Idling behind the blocked head means not
# starting before the hold ends, which backfill violates and FIFO cannot; the launch ORDER itself is
# pinned by the frozen-order row below, from the scheduler's own output rather than child stamps.
if [[ "$ARM_RC" == "0" ]] && tl_check "S:indA2>=E:holdT" "S:indB>=E:holdT"; then
  pass "A10 — SOLEUR_PJ_FIFO=1 restores strict FIFO (independents idle behind the blocked head)"
else
  fail "A10 — FIFO knob did not reproduce strict FIFO"; dump "$(cat "$FIXTURES/timeline.log")"
fi
if [[ "$(started_order "$ARM_OUT")" == "$FIFO_FROZEN_ORDER" ]]; then
  pass "A10 — the knob's launch order equals the frozen order recorded from main"
else
  fail "A10 — FIFO launch order '$(started_order "$ARM_OUT")' != frozen '$FIFO_FROZEN_ORDER'"
fi
FIFO_VERDICTS="$(verdict_lines "$ARM_OUT" | tr '\n' ' ')"; FIFO_RC="$ARM_RC"
# 0 is backfill, not FIFO (the knob is 1-only), and an OUTER exported value never reaches the sandbox arms
ARM_FIFO=0 run_arm bf1 4 || true
if [[ "$ARM_RC" == "0" ]] && tl_check "S:indA2<E:holdT"; then
  pass "A10 — SOLEUR_PJ_FIFO=0 is backfill (only the value 1 selects strict FIFO)"
else
  fail "A10 — FIFO=0 did not backfill"; dump "$(cat "$FIXTURES/timeline.log")"
fi
export SOLEUR_PJ_FIFO=1; run_arm bf1 4 || true; unset SOLEUR_PJ_FIFO
if [[ "$ARM_RC" == "0" ]] && tl_check "S:indA2<E:holdT"; then
  pass "A10 — hermetic: an outer SOLEUR_PJ_FIFO=1 in the test's environment does not reach the sandboxed runner"
else
  fail "A10 — an inherited SOLEUR_PJ_FIFO leaked into a backfill arm"; dump "$(cat "$FIXTURES/timeline.log")"
fi
ARM_FIFO=yes run_arm bf1 4 || true
if [[ "$ARM_RC" == "0" ]] && tl_check "S:indA2<E:holdT"; then
  pass "A10 — any value other than 1 (yes) is backfill: the knob is 1-only"
else
  fail "A10 — SOLEUR_PJ_FIFO=yes selected FIFO"; dump "$(cat "$FIXTURES/timeline.log")"
fi
PROBE_FILE="$TMP/envprobe.fifo"; rm -f "$PROBE_FILE"
export PROBE_OUT="$PROBE_FILE"; ARM_FIFO=1 run_arm envprobe 4 || true; unset PROBE_OUT
if [[ "$(sed -n 3p "$PROBE_FILE" 2>/dev/null)" == "absent" ]] && grep -q '\[run\] envprobe started' <<<"$ARM_OUT"; then
  pass "A10 — SOLEUR_PJ_FIFO is demoted from the environment of a suite the runner spawns"
else
  fail "A10 — SOLEUR_PJ_FIFO leaked into a spawned suite: $(tr '\n' '|' < "$PROBE_FILE" 2>/dev/null || echo '<no reading>')"
fi
n_fdem="$(grep -c '^export -n SOLEUR_PJ_FIFO$' "$TARGET" || true)"
if [[ "$n_fdem" == "1" ]]; then pass "A10 — exactly one 'export -n SOLEUR_PJ_FIFO'"; else fail "A10 — found $n_fdem 'export -n SOLEUR_PJ_FIFO' (want 1)"; fi
if [[ "$FIFO_VERDICTS" == "$BF1_ORDER" && "$FIFO_RC" == "0" ]]; then
  pass "A10 — replay parity: backfill and strict FIFO print identical verdicts in identical order, same exit"
else
  fail "A10 — verdict replay differs between backfill ('$BF1_ORDER') and FIFO ('$FIFO_VERDICTS')"
fi
# Strict FIFO is unchanged by the park: on the star fixture the knob launches in registration order, the star alone in
# its turn, and prints the same verdicts and exit code as the parked backfill run above.
ARM_FIFO=1 run_arm star 4 || true
if [[ "$(started_order "$ARM_OUT")" == "$FIFO_STAR_FROZEN_ORDER" && "$(verdict_lines "$ARM_OUT" | tr '\n' ' ')" == "$STAR_VERDICTS" && "$ARM_RC" == "$STAR_RC" ]] \
   && tl_check "S:starS>=E:indA" "S:slowL>=E:starS" "S:indB>=E:starS"; then
  pass "A10 — SOLEUR_PJ_FIFO=1 keeps strict FIFO on the star fixture (frozen launch order) with the same verdicts and exit as backfill"
else
  fail "A10 — FIFO star control wrong (launch '$(started_order "$ARM_OUT")', want '$FIFO_STAR_FROZEN_ORDER')"; dump "$(cat "$FIXTURES/timeline.log")"
fi
# A second, non-canonical shape (5 independents) must also backfill and replay in order.
run_arm bf5 4 || true
if [[ "$ARM_RC" == "0" && "$(verdict_lines "$ARM_OUT" | tr '\n' ' ')" == "holdT headT indA indB indC indD indE " ]] \
   && tl_check "S:indA2<E:holdT" "S:indB<E:holdT" "S:headT>=E:holdT"; then
  pass "A10 — a differently shaped queue (5 independents behind the head) backfills and replays in order"
else
  fail "A10 — non-canonical backfill shape wrong (rc=$ARM_RC)"; dump "$(cat "$FIXTURES/timeline.log")"
fi
same_fill_row bf5 indA indB indC
# Cost, without a clock: lane_tokens_conflict calls while 60 suites queue behind a parked `*` suite.
rm -f "$FIXTURES/conflict.count"
run_arm many 4 || true
CC="$(wc -c < "$FIXTURES/conflict.count" 2>/dev/null || echo 0)"
MANY_LAST="$(run_pos ok59 "done")"; MANY_STAR="$(run_pos starS started)"
if [[ "$ARM_RC" == "0" ]] && (( CC > 0 )) && (( CC <= 61 )); then
  pass "A10 — the fill pass stays bounded: $CC lane_tokens_conflict calls for 61 suites (ceiling 61: exactly one per queued suite, and a parked * adds none; 60 observed)"
else
  fail "A10 — conflict-call count $CC outside (0, 61] or rc=$ARM_RC"
fi
if [[ -n "$MANY_LAST" && -n "$MANY_STAR" ]] && (( MANY_LAST < MANY_STAR )); then
  pass "A10 — 60 suites registered behind a * all finish before the * starts"
else
  fail "A10 — many arm: ok59 done at '$MANY_LAST', starS started at '$MANY_STAR'"; dump "$ARM_OUT"
fi

# --- A6: fallback arms --------------------------------------------------------
run_arm clean "" || true
if [[ "$ARM_RC" == "0" ]] && ! grep -q '\[parallel\] mode engaged' <<<"$ARM_OUT"; then
  pass "A6 — unset SOLEUR_TEST_JOBS runs serial (the measured default), silently"
else
  fail "A6 — unset-knob arm did not run serial"; dump "$ARM_OUT"
fi
run_arm clean 1 || true
if [[ "$ARM_RC" == "0" ]] && ! grep -q '\[parallel\] mode engaged' <<<"$ARM_OUT"; then
  pass "A6 — jobs=1 resolves serial"
else
  fail "A6 — jobs=1 arm went parallel"; dump "$ARM_OUT"
fi

# lock-not-held arm: same sandbox, but no _SESSION_LOCK_ACQUIRED fake.
sb_nolock="$TMP/runner-nolock.sh"
cp "$TARGET" "$sb_nolock"
mkdir -p "$TMP/lib"
cp "$REPO_ROOT/scripts/lib/repo-write-boundary.sh" "$TMP/lib/"
cp "$REPO_ROOT/scripts/lib/infra-triggers.sh" "$TMP/lib/"
for _lib in test-relevance-paths.sh test-suite-lanes.sh; do
  cp "$REPO_ROOT/scripts/lib/$_lib" "$TMP/lib/"
done
python3 - "$sb_nolock" "$FIXTURES" <<'PY'
import sys, re
path, fixtures = sys.argv[1:3]
s = open(path).read()
a = 'tc_acquire "test-all"'
b = 'tc_epilogue "${_TC_RUN_START_ENTRIES:-0}"'
assert s.count(a) == 1 and s.count(b) == 1
i = s.index(a) + len(a); j = s.index(b)
body = '''
_pj_lock_held=0
_pj_resolve_run_mode
run_suite "okfixture" bash "''' + fixtures + '''/ok.sh"
_pj_drain
'''
s = s[:i] + body + s[j:]
s = s.replace(a, 'true "test-all"  # sandbox: lock neutered', 1)
s = re.sub(r'^tc_preamble\b.*$', 'true  # sandbox: preamble neutered', s, count=1, flags=re.M)
_r = 'timeout 10 bash scripts/orphan-process-reaper.sh report'  # 3-6 s per arm under load; no row reads it
assert s.count(_r) == 1; s = s.replace(_r, 'true')
open(path, 'w').write(s)
PY
NL_OUT=$(cd "$REPO_ROOT" && env -u CI -u SOLEUR_TEST_JOBS_CAP -u SOLEUR_TEST_SUITE_MEM_MB SOLEUR_SUBAGENT= SOLEUR_ALLOW_FULL_GATE= \
        TEST_TIMING_LOG=/dev/null TEST_GROUP=all SOLEUR_TEST_JOBS=8 \
        timeout 60 bash "$sb_nolock" 2>&1) || true
if grep -q 'serial fallback — reason=lock-not-held' <<<"$NL_OUT"; then
  pass "A6 — lock-not-held falls back to serial with a named banner"
else
  fail "A6 — no lock-not-held fallback banner"; dump "$NL_OUT"
fi
if ! grep -q '\[parallel\] mode engaged' <<<"$NL_OUT"; then
  pass "A6 — the lock-not-held run never went wide"
else
  fail "A6 — lock-not-held run engaged parallel anyway"
fi

# stale-lib arm (#12231): a lane lib that has lane_tokens_for but not lane_tokens_has_star must take the NAMED serial
# fallback, not engage pooled mode with every job parked as a star.
sb_stale="$TMP/runner-stalelib.sh"
cp "$TARGET" "$sb_stale"
python3 - "$sb_stale" "$FIXTURES" <<'PY'
import sys, re
path, fixtures = sys.argv[1:3]
s = open(path).read()
a = 'tc_acquire "test-all"'
b = 'tc_epilogue "${_TC_RUN_START_ENTRIES:-0}"'
assert s.count(a) == 1 and s.count(b) == 1
i = s.index(a) + len(a); j = s.index(b)
body = '''
declare -gA _SESSION_LOCK_ACQUIRED 2>/dev/null || true
_SESSION_LOCK_ACQUIRED[test-all]=1
_pj_lock_held=1
unset -f lane_tokens_has_star
_pj_resolve_run_mode
_emit_bytes_probe "__run_boundary_start__"
run_suite "okfixture" bash "''' + fixtures + '''/ok.sh"
_pj_drain
_emit_bytes_probe "__run_boundary_end__"
'''
s = s[:i] + body + s[j:]
s = s.replace(a, 'true "test-all"  # sandbox: lock neutered', 1)
s = re.sub(r'^tc_preamble\b.*$', 'true  # sandbox: preamble neutered', s, count=1, flags=re.M)
_r = 'timeout 10 bash scripts/orphan-process-reaper.sh report'  # 3-6 s per arm under load; no row reads it
assert s.count(_r) == 1; s = s.replace(_r, 'true')
open(path, 'w').write(s)
PY
assert_fixture_dir "$TMP"
SL_TIMING="$TMP/stalelib-timing.tsv"; : > "$SL_TIMING"   # a REAL file: the A13 fallback stamp is read back from it
SL_OUT=$(cd "$REPO_ROOT" && env -u CI -u SOLEUR_TEST_JOBS_CAP -u SOLEUR_TEST_SUITE_MEM_MB SOLEUR_SUBAGENT= SOLEUR_ALLOW_FULL_GATE= \
        TEST_TIMING_LOG="$SL_TIMING" TEST_GROUP=all SOLEUR_TEST_JOBS=8 \
        timeout 60 bash "$sb_stale" 2>&1) || true
if grep -q 'serial fallback — reason=lane-table-unavailable' <<<"$SL_OUT" && ! grep -q '\[parallel\] mode engaged' <<<"$SL_OUT"; then
  pass "A6 — a lane lib without lane_tokens_has_star falls back to serial with the named banner (never an all-parked pool)"
else
  fail "A6 — stale-lib run did not take the lane-table-unavailable fallback"; dump "$SL_OUT"
fi
# A13 (#14252): the fallback REQUESTED 8 and ran serial, so the start row must say jobs=1 — a stamp read from
# SOLEUR_TEST_JOBS (the requested width) would print jobs=8 here and let a parallel-looking window be refused
# or, worse, a serial one be mislabelled.
if [[ "$(grep -cE '^__run_boundary_start__'$'\t' "$SL_TIMING" || true)" == "1" ]] \
   && grep -qE '^__run_boundary_start__'$'\t''0'$'\t''bytes_tmp=[0-9]+'$'\t''bytes_tmpdir=[0-9]+'$'\t''jobs=1$' "$SL_TIMING"; then
  pass "A13 — the lane-table-unavailable fallback (requested 8) stamps the effective jobs=1 on the start boundary row"
else
  fail "A13 — fallback start row is not stamped jobs=1: $(tr '\t\n' '>|' < "$SL_TIMING" 2>/dev/null || true)"; dump "$SL_OUT"
fi

# jobs validation: malformed values exit 2. The `|| RC=$?` shape is required —
# a bare `VAR=$(cmd)` under `set -e` aborts on the non-zero before $? is read.
JB_RC=0
JB_OUT=$(cd "$REPO_ROOT" && env -u CI -u SOLEUR_TEST_JOBS_CAP -u SOLEUR_TEST_SUITE_MEM_MB SOLEUR_SUBAGENT= SOLEUR_ALLOW_FULL_GATE= \
        TEST_TIMING_LOG=/dev/null TEST_GROUP=all SOLEUR_TEST_JOBS=banana \
        timeout 60 bash "$sb_nolock" 2>&1) || JB_RC=$?
if [[ "$JB_RC" == "2" ]]; then
  pass "A6 — a malformed SOLEUR_TEST_JOBS refuses with exit 2"
else
  fail "A6 — SOLEUR_TEST_JOBS=banana exited $JB_RC, expected 2"; dump "$JB_OUT"
fi
JB2_RC=0
JB2_OUT=$(cd "$REPO_ROOT" && env -u CI -u SOLEUR_TEST_JOBS_CAP -u SOLEUR_TEST_SUITE_MEM_MB SOLEUR_SUBAGENT= SOLEUR_ALLOW_FULL_GATE= \
        TEST_TIMING_LOG=/dev/null TEST_GROUP=all SOLEUR_TEST_JOBS=bogus \
        timeout 60 bash scripts/test-all.sh --enumerate 2>&1) || JB2_RC=$?
if [[ "${JB2_RC:-0}" == "2" ]]; then
  pass "A6 — a malformed --jobs/SOLEUR_TEST_JOBS refuses before doing work (exit 2)"
else
  fail "A6 — malformed knob exited ${JB2_RC:-?}, expected 2"; dump "$JB2_OUT"
fi

# --- A11: runner signal-drain attribution (#12728) ---------------------------
# Split stdout/stderr capture so Guard 2 Mutation #1 (dropping stdout while keeping stderr) fails loud.
# Reset SIGINT to SIG_DFL before exec'ing bash so A11b works identically when this suite itself runs
# inside a backgrounded parallel test-all.sh worker (POSIX non-interactive `&` sets SIGINT=SIG_IGN).
run_arm_split() {  # <arm> [jobs-env]
  local arm="$1" jobs="${2-2}"
  assert_fixture_dir "$TMP"
  assert_fixture_dir "$FIXTURES"
  local sb="$TMP/runner-split-${arm}-${jobs}.sh"
  local outf="$TMP/split-${arm}.out" errf="$TMP/split-${arm}.err"
  ARM_STDOUT=""; ARM_STDERR=""; ARM_RC=0
  rm -f "$outf" "$errf" "$FIXTURES/${arm}.r1" "$FIXTURES/${arm}.r2"
  build_sandbox "$sb" "$arm" >/dev/null || { fail "split sandbox build failed: $arm"; return 1; }
  (
    cd "$REPO_ROOT" && env -u CI -u SOLEUR_PJ_FIFO -u SOLEUR_TEST_JOBS_CAP -u SOLEUR_TEST_SUITE_MEM_MB SOLEUR_SUBAGENT= SOLEUR_ALLOW_FULL_GATE= \
      TEST_TIMING_LOG=/dev/null TEST_GROUP=all \
      ${jobs:+SOLEUR_TEST_JOBS="$jobs"} \
      python3 -c 'import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execvp(sys.argv[1], sys.argv[1:])' \
      timeout 60 bash "$sb"
  ) >"$outf" 2>"$errf" || ARM_RC=$?
  ARM_STDOUT="$(cat "$outf" 2>/dev/null || true)"
  ARM_STDERR="$(cat "$errf" 2>/dev/null || true)"
  return 0
}

# A11a (TS1): SIGTERM with 2 live workers, 1 parked star (queued=1), 2 post-signal registrations (unaccounted=2).
run_arm_split a11term 2 || true
_a11_re='^\[parallel\] RUNNER_SIGNAL_DRAIN signal=SIGTERM runner_pid=[0-9]+ live=2 queued=1 unaccounted=2 — runner interrupted; issuing SIGTERM to live workers and marking queued suites UNACCOUNTED$'
if [[ "$ARM_RC" == "1" ]] && grep -qE "$_a11_re" <<<"$ARM_STDOUT"; then
  pass "A11a — SIGTERM drain exits 1 and emits RUNNER_SIGNAL_DRAIN on stdout with exact live/queued/unaccounted counts"
else
  fail "A11a — expected rc=1 and stdout RUNNER_SIGNAL_DRAIN (rc=$ARM_RC)"; dump "$ARM_STDOUT"
fi
if grep -qE "$_a11_re" <<<"$ARM_STDERR"; then
  pass "A11a — SIGTERM drain emits RUNNER_SIGNAL_DRAIN on stderr with exact live/queued/unaccounted counts"
else
  fail "A11a — stderr lacks RUNNER_SIGNAL_DRAIN (rc=$ARM_RC)"; dump "$ARM_STDERR"
fi
if grep -qE '^\[KILLED\] w1 \(exit=143, signal-shaped 128\+15 = SIGTERM, [0-9]+ms\) — UNRESOLVED, not a failure: runner received SIGTERM and _pj_drain issued SIGTERM to this live worker \(an outer wrapper may also have signalled the process group\)\.' <<<"$ARM_STDERR" \
   && grep -qE '^\[KILLED\] w2 \(exit=143, signal-shaped 128\+15 = SIGTERM, [0-9]+ms\) — UNRESOLVED, not a failure: runner received SIGTERM and _pj_drain issued SIGTERM to this live worker \(an outer wrapper may also have signalled the process group\)\.' <<<"$ARM_STDERR"; then
  pass "A11a — drain-killed live workers report measured runner SIGTERM drain clause instead of did-not-measure"
else
  fail "A11a — w1/w2 missing measured drain [KILLED] wording"; dump "$ARM_STDERR"
fi
if grep -qE '^\[KILLED\] .+ \(exit=[0-9]+, signal-shaped 128\+[0-9]+ = SIG[A-Z0-9+-]+, [0-9]+ms\)' <<<"$ARM_STDERR"; then
  pass "A11a — drain-killed [KILLED] line preserves main-health-monitor.yml regex parity"
else
  fail "A11a — drain-killed [KILLED] line broke main-health-monitor.yml shape"; dump "$ARM_STDERR"
fi
if ! grep -q 'this runner did not measure what terminated it' <<<"$ARM_STDERR"; then
  pass "A11a — drain-killed workers do not emit did-not-measure wording"
else
  fail "A11a — drain-killed run still emitted did-not-measure"; dump "$ARM_STDERR"
fi
if grep -qE '^\[UNACCOUNTED\] starA11 ' <<<"$ARM_STDERR" \
   && grep -qE '^\[UNACCOUNTED\] post1 ' <<<"$ARM_STDERR" \
   && grep -qE '^\[UNACCOUNTED\] post2 ' <<<"$ARM_STDERR"; then
  pass "A11a — parked star and post-signal registrations render [UNACCOUNTED]"
else
  fail "A11a — expected [UNACCOUNTED] lines for starA11/post1/post2"; dump "$ARM_STDERR"
fi

# A11b (TS2): SIGINT sets signal=SIGINT on both streams and runner received SIGINT on both w1 and w2.
run_arm_split a11int 2 || true
_a11_int_re='^\[parallel\] RUNNER_SIGNAL_DRAIN signal=SIGINT runner_pid=[0-9]+ live=2 queued=1 unaccounted=2 — runner interrupted; issuing SIGTERM to live workers and marking queued suites UNACCOUNTED$'
if [[ "$ARM_RC" == "1" ]] && grep -qE "$_a11_int_re" <<<"$ARM_STDOUT" && grep -qE "$_a11_int_re" <<<"$ARM_STDERR"; then
  pass "A11b — SIGINT drain exits 1 and emits RUNNER_SIGNAL_DRAIN signal=SIGINT on both stdout and stderr"
else
  fail "A11b — expected rc=1 and signal=SIGINT marker on both streams (rc=$ARM_RC)"; dump "STDOUT:\n$ARM_STDOUT\nSTDERR:\n$ARM_STDERR"
fi
if grep -qE '^\[KILLED\] w1 \(exit=143, signal-shaped 128\+15 = SIGTERM, [0-9]+ms\) — UNRESOLVED, not a failure: runner received SIGINT and _pj_drain issued SIGTERM to this live worker ' <<<"$ARM_STDERR" \
   && grep -qE '^\[KILLED\] w2 \(exit=143, signal-shaped 128\+15 = SIGTERM, [0-9]+ms\) — UNRESOLVED, not a failure: runner received SIGINT and _pj_drain issued SIGTERM to this live worker ' <<<"$ARM_STDERR"; then
  pass "A11b — both drain-killed workers attribute runner received SIGINT"
else
  fail "A11b — w1 or w2 missing runner received SIGINT"; dump "$ARM_STDERR"
fi

# A11c (TS3): selfterm completes before runner receives SIGTERM -> selfterm keeps did-not-measure, slowL gets drain clause.
run_arm_split a11mix 2 || true
if [[ "$ARM_RC" == "1" ]] && grep -qE '^\[KILLED\] a11mix_self \(exit=143, signal-shaped 128\+15 = SIGTERM, [0-9]+ms\) — UNRESOLVED, not a failure: this runner did not measure what terminated it, and exit 143 is also what a suite calling exit\(143\) reports\.' <<<"$ARM_STDERR"; then
  pass "A11c — pre-signal selfterm worker keeps byte-identical did-not-measure [KILLED] wording (rc=1)"
else
  fail "A11c — pre-signal selfterm lost did-not-measure wording or rc=$ARM_RC != 1"; dump "$ARM_STDERR"
fi
if grep -qE '^\[KILLED\] slowL \(exit=143, signal-shaped 128\+15 = SIGTERM, [0-9]+ms\) — UNRESOLVED, not a failure: runner received SIGTERM and _pj_drain issued SIGTERM to this live worker \(an outer wrapper may also have signalled the process group\)\.' <<<"$ARM_STDERR"; then
  pass "A11c — live worker terminated by _pj_drain carries measured runner-drain [KILLED] wording"
else
  fail "A11c — slowL missing measured runner-drain [KILLED] wording"; dump "$ARM_STDERR"
fi

# A11d (TS4): clean parallel run emits zero RUNNER_SIGNAL_DRAIN lines on stdout or stderr.
run_arm_split clean 4 || true
if [[ "$ARM_RC" == "0" ]] && ! grep -q 'RUNNER_SIGNAL_DRAIN' <<<"$ARM_STDOUT" && ! grep -q 'RUNNER_SIGNAL_DRAIN' <<<"$ARM_STDERR"; then
  pass "A11d — clean parallel run emits zero RUNNER_SIGNAL_DRAIN lines on stdout or stderr"
else
  fail "A11d — clean run rc=$ARM_RC or unexpectedly emitted RUNNER_SIGNAL_DRAIN"; dump "$ARM_STDERR"
fi

# A11e: first-signal lock (TERM then INT -> stays SIGTERM), torn wait -n fallback (signal=unknown),
# and pre-written .rc sidecar exclusion (keeps did-not-measure instead of drain attribution).
run_arm_split a11lock 2 || true
if [[ "$ARM_RC" == "1" ]] && grep -qE '^\[parallel\] RUNNER_SIGNAL_DRAIN signal=SIGTERM ' <<<"$ARM_STDOUT" \
   && ! grep -q 'signal=SIGINT' <<<"$ARM_STDOUT" && grep -q 'runner received SIGTERM' <<<"$ARM_STDERR"; then
  pass "A11e — first-signal lock preserves SIGTERM when SIGINT arrives immediately after"
else
  fail "A11e — second signal overwrote first-signal lock (rc=$ARM_RC)"; dump "$ARM_STDOUT"
fi
run_arm_split a11unknown 2 || true
if [[ "$ARM_RC" == "1" ]] && grep -qE '^\[parallel\] RUNNER_SIGNAL_DRAIN signal=unknown ' <<<"$ARM_STDOUT" \
   && grep -q 'runner received unknown and _pj_drain issued SIGTERM to this live worker' <<<"$ARM_STDERR"; then
  pass "A11e — torn wait -n fallback emits signal=unknown on marker and worker [KILLED] line"
else
  fail "A11e — torn wait -n fallback did not emit signal=unknown (rc=$ARM_RC)"; dump "$ARM_STDERR"
fi
run_arm_split a11rc 2 || true
if [[ "$ARM_RC" == "1" ]] && grep -qE '^\[KILLED\] selfrc \(exit=143, signal-shaped 128\+15 = SIGTERM, [0-9]+ms\) — UNRESOLVED, not a failure: this runner did not measure what terminated it' <<<"$ARM_STDERR"; then
  pass "A11e — reap .rc sidecar clears TOCTOU drain attribution and keeps did-not-measure wording"
else
  fail "A11e — pre-written .rc worker kept TOCTOU drain attribution (rc=$ARM_RC)"; dump "$ARM_STDERR"
fi
rm -f "$FIXTURES/a11rc_skip.r1"
run_arm_split a11rc_skip 2 || true
if [[ "$ARM_RC" == "1" ]] \
   && grep -qE '^\[KILLED\] rcskip \(exit=143, signal-shaped 128\+15 = SIGTERM, [0-9]+ms\) — UNRESOLVED, not a failure: this runner did not measure what terminated it' <<<"$ARM_STDERR"; then
  pass "A11e — live worker with pre-written .rc is not sent SIGTERM by _pj_drain and keeps did-not-measure wording"
else
  fail "A11e — live worker with pre-written .rc was signalled or misattributed (rc=$ARM_RC)"; dump "$ARM_STDERR"
fi

# --- A12: CI parallel opt-in, TEST_TIMING_LOG demotion & GIT_OPTIONAL_LOCKS (#14131) ---
# A12a: CI=true with _pj_lock_held=0 and unset SOLEUR_TEST_JOBS stays silent serial.
ARM_CI=true ARM_LOCK_HELD=0 run_arm one "" || true
if [[ "$ARM_RC" == "0" ]] && grep -qE '^=== 1/1 suites passed ===$' <<<"$ARM_OUT" && ! grep -q '\[parallel\] mode engaged' <<<"$ARM_OUT" && ! grep -q 'serial fallback' <<<"$ARM_OUT"; then
  pass "A12a — CI=true with _pj_lock_held=0 and unset SOLEUR_TEST_JOBS runs silent serial"
else
  fail "A12a — CI unset-width arm wrong (rc=$ARM_RC)"; dump "$ARM_OUT"
fi

# A12b: CI=true with _pj_lock_held=0 and explicit SOLEUR_TEST_JOBS=2 engages parallel and overlaps independent fixtures.
ARM_CI=true ARM_LOCK_HELD=0 run_arm clean 2 || true
if [[ "$ARM_RC" == "0" ]] && grep -q '\[parallel\] mode engaged — width=2 ' <<<"$ARM_OUT"; then
  pass "A12b — CI=true with _pj_lock_held=0 and SOLEUR_TEST_JOBS=2 engages parallel mode (width=2)"
else
  fail "A12b — CI parallel opt-in failed (rc=$ARM_RC)"; dump "$ARM_OUT"
fi
if python3 - "$FIXTURES/timeline.log" <<'PY'
import sys
wins = {}
for line in open(sys.argv[1]):
    k, label, ns = line.split()
    wins.setdefault(label, {})[k] = int(ns)
labels = sorted(wins)
overlap = any(
    wins[a]['S'] < wins[b]['E'] and wins[b]['S'] < wins[a]['E']
    for i, a in enumerate(labels) for b in labels[i+1:]
    if 'S' in wins[a] and 'E' in wins[a] and 'S' in wins[b] and 'E' in wins[b]
)
sys.exit(0 if overlap else 1)
PY
then
  pass "A12b — CI=true parallel opt-in actually overlapped independent fixture windows"
else
  fail "A12b — CI=true parallel opt-in did not overlap independent fixtures"; dump "$(cat "$FIXTURES/timeline.log" 2>/dev/null || true)"
fi

# A12c: CI=true with SOLEUR_DISABLE_SESSION_STATE=1 honors the emergency kill-switch and falls back to serial;
# falsy CI=false with _pj_lock_held=0 also fails closed to serial (reason=lock-not-held).
ARM_CI=true ARM_LOCK_HELD=0 ARM_DISABLE_SS=1 run_arm one 2 || true
if [[ "$ARM_RC" == "0" ]] && grep -qE '^=== 1/1 suites passed ===$' <<<"$ARM_OUT" && grep -q 'serial fallback — reason=lock-not-held' <<<"$ARM_OUT" && ! grep -q '\[parallel\] mode engaged' <<<"$ARM_OUT"; then
  pass "A12c — CI=true with SOLEUR_DISABLE_SESSION_STATE=1 falls back to serial (reason=lock-not-held)"
else
  fail "A12c — SOLEUR_DISABLE_SESSION_STATE=1 kill-switch did not hold under CI (rc=$ARM_RC)"; dump "$ARM_OUT"
fi
ARM_CI=false ARM_LOCK_HELD=0 run_arm one 2 || true
if [[ "$ARM_RC" == "0" ]] && grep -qE '^=== 1/1 suites passed ===$' <<<"$ARM_OUT" && grep -q 'serial fallback — reason=lock-not-held' <<<"$ARM_OUT" && ! grep -q '\[parallel\] mode engaged' <<<"$ARM_OUT"; then
  pass "A12c — falsy CI=false with _pj_lock_held=0 fails closed to serial (reason=lock-not-held)"
else
  fail "A12c — falsy CI=false bypassed advisory-lock guard (rc=$ARM_RC)"; dump "$ARM_OUT"
fi

# A12d: CI=true with explicit SOLEUR_TEST_JOBS=1 resolves silent serial.
ARM_CI=true ARM_LOCK_HELD=0 run_arm one 1 || true
if [[ "$ARM_RC" == "0" ]] && grep -qE '^=== 1/1 suites passed ===$' <<<"$ARM_OUT" && ! grep -q '\[parallel\] mode engaged' <<<"$ARM_OUT" && ! grep -q 'serial fallback' <<<"$ARM_OUT"; then
  pass "A12d — CI=true with explicit SOLEUR_TEST_JOBS=1 runs silent serial"
else
  fail "A12d — CI explicit jobs=1 arm wrong (rc=$ARM_RC)"; dump "$ARM_OUT"
fi

# A12e: TEST_TIMING_LOG demotion, GIT_OPTIONAL_LOCKS absence (not exported globally), and dual-row timing parity.
n_tldem="$(sed 's/#.*$//' "$TARGET" | grep -cE '^[[:space:]]*export -n TEST_TIMING_LOG[[:space:]]*$' || true)"
tldem_ln="$(sed 's/#.*$//' "$TARGET" | grep -nE '^[[:space:]]*export -n TEST_TIMING_LOG[[:space:]]*$' | head -n1 | cut -d: -f1 || true)"
wd_ln="$(grep -n '# wd-default-arm-begin' "$TARGET" | head -n1 | cut -d: -f1 || true)"
if [[ "$n_tldem" == "1" && -n "$tldem_ln" && -n "$wd_ln" && "$tldem_ln" -lt "$wd_ln" ]]; then
  pass "A12e — scripts/test-all.sh carries exactly one 'export -n TEST_TIMING_LOG' before # wd-default-arm-begin"
else
  fail "A12e — expected one 'export -n TEST_TIMING_LOG' before # wd-default-arm-begin (count=$n_tldem ln=${tldem_ln:-none} wd=${wd_ln:-none})"
fi
assert_fixture_dir "$TMP"
A12E_PROBE="$TMP/envprobe.a12e"
A12E_TIMING="$TMP/a12e-timing.tsv"
rm -f "$A12E_PROBE" "$A12E_TIMING"; : > "$A12E_TIMING"
export PROBE_OUT="$A12E_PROBE"
TIMING_FILE="$A12E_TIMING" ARM_CI=true ARM_LOCK_HELD=0 run_arm envprobe2 2 || true
unset PROBE_OUT
if [[ "$ARM_RC" == "0" ]] && grep -q '\[parallel\] mode engaged — width=2 ' <<<"$ARM_OUT"; then
  pass "A12e — envprobe2 actually engaged CI parallel mode (width=2)"
else
  fail "A12e — envprobe2 did not engage CI parallel mode (rc=$ARM_RC)"; dump "$ARM_OUT"
fi
if [[ "$ARM_RC" == "0" && "$(sed -n 4p "$A12E_PROBE" 2>/dev/null)" == "absent" ]]; then
  pass "A12e — TEST_TIMING_LOG is not in the environment of a suite spawned under CI parallel mode"
else
  fail "A12e — TEST_TIMING_LOG leaked into spawned suite (rc=$ARM_RC, line4='$(sed -n 4p "$A12E_PROBE" 2>/dev/null || true)')"; dump "$ARM_OUT"
fi
if [[ "$ARM_RC" == "0" && "$(sed -n 5p "$A12E_PROBE" 2>/dev/null)" == "absent" ]]; then
  pass "A12e — GIT_OPTIONAL_LOCKS is not exported globally by parallel mode (preserves operator-bootstrap GIT_* refusal)"
else
  fail "A12e — GIT_OPTIONAL_LOCKS leaked into parallel worker (rc=$ARM_RC, line5='$(sed -n 5p "$A12E_PROBE" 2>/dev/null || true)')"; dump "$ARM_OUT"
fi
if awk -F'\t' '$1=="envprobe" && $2 ~ /^[0-9]+$/ {e++} $1=="okfixture" && $2 ~ /^[0-9]+$/ {o++} END {exit !(e==1 && o==1 && NR==2)}' "$A12E_TIMING"; then
  pass "A12e — outer CI parallel runner recorded exactly 2 valid numeric-ms timing rows (envprobe and okfixture)"
else
  fail "A12e — timing log missing or duplicated envprobe/okfixture rows: $(tr '\t\n' '>|' < "$A12E_TIMING" 2>/dev/null || true)"; dump "$ARM_OUT"
fi

# --- A13: the start boundary row carries the EFFECTIVE width (#14252) ----------
# The sandbox splices the real call sites away (both sit inside the tc_acquire..tc_epilogue window), so the
# producer ORDER is pinned statically: exactly one start-boundary emit, after the one top-level resolve call.
a13_strip="$(sed 's/#.*$//' "$TARGET")"
a13_res_ln="$(grep -nE '^_pj_resolve_run_mode[[:space:]]*$' <<<"$a13_strip" | cut -d: -f1 | paste -sd, - || true)"
a13_emit_ln="$(grep -nE '^[[:space:]]*_emit_bytes_probe[[:space:]]+"__run_boundary_start__"[[:space:]]*$' <<<"$a13_strip" | cut -d: -f1 | paste -sd, - || true)"
if [[ "$a13_res_ln" =~ ^[0-9]+$ && "$a13_emit_ln" =~ ^[0-9]+$ ]] && (( a13_res_ln < a13_emit_ln )); then
  pass "A13 — exactly one start-boundary emit, after the single top-level _pj_resolve_run_mode call"
else
  fail "A13 — start-boundary emit not uniquely after _pj_resolve_run_mode (resolve=${a13_res_ln:-none} emit=${a13_emit_ln:-none})"
fi
# a13_rows <timing-file> <expected-start-jobs> — exactly one start row stamped jobs=<N> and one UNSTAMPED end row.
a13_rows() {
  local f="$1" n="$2" t=$'\t'
  if [[ "$(grep -cE "^__run_boundary_start__${t}" "$f" || true)" == "1" ]] \
    && grep -qE "^__run_boundary_start__${t}0${t}bytes_tmp=[0-9]+${t}bytes_tmpdir=[0-9]+${t}jobs=${n}\$" "$f" \
    && [[ "$(grep -cE "^__run_boundary_end__${t}" "$f" || true)" == "1" ]] \
    && grep -qE "^__run_boundary_end__${t}0${t}bytes_tmp=[0-9]+${t}bytes_tmpdir=[0-9]+\$" "$f"; then
    return 0
  fi
  return 1
}
assert_fixture_dir "$TMP"
# Engaged: request 2, read N back from the banner (a small host narrows the width, so never assume a literal 2).
TIMING_FILE="$TMP/a13-engaged.tsv"; : > "$TIMING_FILE"
run_arm jobstamp 2 || true
a13_w="$(grep -oE '^\[parallel\] mode engaged — width=[0-9]+' <<<"$ARM_OUT" | grep -oE '[0-9]+$' | head -1 || true)"
if [[ -z "$a13_w" ]] && grep -q 'serial fallback — reason=width-1' <<<"$ARM_OUT"; then
  printf '[SKIP] A13 — engaged arm: host capacity leaves one slot (width-1 fallback), so jobs=N>=2 cannot be exercised here\n'
elif [[ "$ARM_RC" == "0" && "$a13_w" =~ ^[0-9]+$ ]] && (( a13_w >= 2 )); then
  pass "A13 — SOLEUR_TEST_JOBS=2 engaged the pool (banner width=$a13_w >= 2)"
  if a13_rows "$TIMING_FILE" "$a13_w"; then
    pass "A13 — engaged start row stamps jobs=$a13_w (the banner width) and the end row stays unstamped"
  else
    fail "A13 — engaged boundary rows wrong (want start jobs=$a13_w): $(tr '\t\n' '>|' < "$TIMING_FILE")"; dump "$ARM_OUT"
  fi
else
  fail "A13 — SOLEUR_TEST_JOBS=2 neither engaged (width>=2) nor took the width-1 fallback (rc=$ARM_RC w=${a13_w:-none})"; dump "$ARM_OUT"
fi
if [[ "$(cut -f1 "$TIMING_FILE" | paste -sd' ' -)" == "__run_boundary_start__ okfixture __run_boundary_end__" ]]; then
  pass "A13 — the engaged arm's suite row still lands between the boundary rows"
else
  fail "A13 — engaged arm wrote no okfixture row: $(tr '\t\n' '>|' < "$TIMING_FILE")"
fi
# Unset knob: the silent serial default stamps jobs=1.
TIMING_FILE="$TMP/a13-unset.tsv"; : > "$TIMING_FILE"
run_arm jobstamp "" || true
if [[ "$ARM_RC" == "0" ]] && ! grep -q '\[parallel\] mode engaged' <<<"$ARM_OUT" && a13_rows "$TIMING_FILE" 1; then
  pass "A13 — SOLEUR_TEST_JOBS unset stamps jobs=1 on the start row (end row unstamped)"
else
  fail "A13 — unset-knob boundary rows wrong (rc=$ARM_RC): $(tr '\t\n' '>|' < "$TIMING_FILE")"; dump "$ARM_OUT"
fi
# Explicit serial request: jobs=1 is both requested and effective — the row must agree.
TIMING_FILE="$TMP/a13-one.tsv"; : > "$TIMING_FILE"
run_arm jobstamp 1 || true
if [[ "$ARM_RC" == "0" ]] && a13_rows "$TIMING_FILE" 1; then
  pass "A13 — SOLEUR_TEST_JOBS=1 stamps jobs=1"
else
  fail "A13 — jobs=1 boundary rows wrong (rc=$ARM_RC): $(tr '\t\n' '>|' < "$TIMING_FILE")"; dump "$ARM_OUT"
fi
# Lock-not-held fallback: requested 4, ran serial, so the stamp must be the effective 1.
TIMING_FILE="$TMP/a13-nolock.tsv"; : > "$TIMING_FILE"
ARM_LOCK_HELD=0 run_arm jobstamp 4 || true
if [[ "$ARM_RC" == "0" ]] && grep -q 'serial fallback — reason=lock-not-held' <<<"$ARM_OUT" && a13_rows "$TIMING_FILE" 1; then
  pass "A13 — the lock-not-held fallback (requested 4) stamps the effective jobs=1"
else
  fail "A13 — lock-not-held boundary rows wrong (rc=$ARM_RC): $(tr '\t\n' '>|' < "$TIMING_FILE")"; dump "$ARM_OUT"
fi
unset TIMING_FILE

# --- Done --------------------------------------------------------------------
# Dispatch floor, reported directly (never through fail()): deleting a block of arms lowers PASSES.
(( PASSES < MIN_PASSES_FLOOR )) && { printf '[FATAL] only %s assertions passed, expected at least %s\n' "$PASSES" "$MIN_PASSES_FLOOR"; exit 1; }
echo ""
echo "=== test-all-parallel-scheduler: $PASSES passed, $FAILURES failed ==="
(( FAILURES == 0 )) || exit 1
exit 0
