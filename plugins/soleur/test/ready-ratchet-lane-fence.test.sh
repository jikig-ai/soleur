#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2329,SC2001,SC2015  # literals are single-quoted on purpose; mutation and row functions are dispatched indirectly; dump indents with sed; A && B || C is the assertion idiom
# Guard 4 (plan 2026-12-08-fix-ship-review-seven-retro-proposals, `## Guard Contract`): the ratchet lane must print
# a PASS verdict before ship's `gh pr ready`.
#
# PROPERTY. Ship's ready step never proceeds (the verdict block prints a `READY_LANE ok` line) unless the launcher
# recorded `launched head=<HEAD>` with HEAD equal to headRefOid, the rc file exists with rc 0 and the lane's LAST
# `^RATCHET_LANE verdict=` line matches `^RATCHET_LANE verdict=PASS( |$)`; or the launcher recorded `skipped-absent`.
# No automatic rerun (R5). merge-pr's and drain-prs's ready sites are outside this property (E1, #13718).
#
# The gate (step 4) has ONE owner, `ci-head-verdict.sh ready-count --lane` (its refusals are ci-head-verdict.test.sh W17/W18);
# here G1/G5 pin the receipt the verdict block writes or clears and G7 pins that the gate fence is that one call. The launcher
# records the lane's pid (and, under setsid, `pg=1` in ratchet-ready/pg: liveness is then the process group, R12b) and
# refuses a second lane while it lives. The closed-set TOKEN_SWEEP fence of the same doc is the other ready guard run here
# (T rows: it refuses a dirty tree, re-fetches origin/main, and writes its receipt only while HEAD is unmoved).
#
# ASSEMBLY. The five marker-delimited blocks of skills/ship/references/ready-run-wait.md (launch, the Monitor wait,
# verdict, gate, token sweep) are extracted VERBATIM and executed — only the literal PR_NUMBER is substituted, as R11
# does — so the doc and this suite cannot diverge. A missing or empty extraction is a FAIL, never a skip. Each row runs
# in a scratch repo whose core.hooksPath holds only `pre-commit`, under a PATH of symlinked tools plus a mock `gh`, a
# stub lane and a fast `sleep`. The mock `gh` is argv-exact: every call the fences make is modelled with its exact
# argv, anything else exits 64 and lands in a refusal log that every row asserts empty.
#
#   bash ready-ratchet-lane-fence.test.sh       driver: 7 extraction rows + 77 behaviour rows + the mutation matrix
#   RLF_DOC=<doc> RLF_ONLY=<row> bash ...       one run over a (mutant) doc, used by the mutation rows
#   RLF_WRAPPER=<wrapper> RLF_ONLY=<row> bash ... one run over a (mutant) repo-scanning guards wrapper
#   RLF_LANE=<lane> RLF_ONLY=<row> bash ...    one run over a (mutant) copy of the lane source (R49 only)
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"
case "$REPO_ROOT" in /?*) : ;; *) echo "FATAL: REPO_ROOT is not absolute: '$REPO_ROOT'" >&2; exit 2 ;; esac
DOC="${RLF_DOC:-$REPO_ROOT/plugins/soleur/skills/ship/references/ready-run-wait.md}"
# RLF_WRAPPER: the repo-scanning guards wrapper the G-P/G-B rows read; wrapper mutation rows point it at a copy.
WRAPPER="${RLF_WRAPPER:-$REPO_ROOT/scripts/ready-repo-scanning-guards.sh}"
# RLF_LANE: the lane source R49 reads for its main=$_mc emitter; the producer mutation row points it at a copy.
LANE_SRC="${RLF_LANE:-$REPO_ROOT/scripts/pre-push-ratchet-lane.sh}"
ONLY="${RLF_ONLY:-}"

cleanup() { rm -rf ${WORK:+"$WORK"}; }
trap cleanup EXIT
# shellcheck source=plugins/soleur/test/test-helpers.sh
source "$HERE/test-helpers.sh" || { echo "FATAL: could not source test-helpers.sh" >&2; exit 2; }
set +e -uo pipefail

PASSES=0; FAILS=0
pass() { PASSES=$((PASSES + 1)); printf '[pass] %s\n' "$1"; }
fail() { FAILS=$((FAILS + 1)); printf '[FAIL] %s\n' "$1"; }
dump() { sed 's/^/    /' <<<"${1:-}"; }

_p0=$PASSES; _f0=$FAILS
{ pass "instrument: pass() moves its counter"; fail "instrument: fail() moves its counter (expected)"; } >/dev/null
if (( PASSES == _p0 + 1 && FAILS == _f0 + 1 )); then FAILS=$_f0; else echo "FATAL: verdict helpers do not move their counters"; exit 2; fi

WORK="$(mktemp -d "$TMPDIR/ready-ratchet-lane.XXXXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
git_fixture_env "$WORK" || { echo "FATAL: git_fixture_env refused $WORK" >&2; exit 2; }
REAL_SLEEP="$(command -v sleep)"; REAL_TIMEOUT="$(command -v timeout)"
[[ -n "$REAL_SLEEP" && -n "$REAL_TIMEOUT" ]] || { echo "FATAL: sleep/timeout not on PATH" >&2; exit 2; }

# extract <doc> <marker> <out>: the fenced body between <!-- <marker>:start --> and :end, fence lines dropped,
# PR_NUMBER substituted. Non-zero when the markers are missing or the body is empty.
extract() {
  awk -v s="<!-- $2:start -->" -v e="<!-- $2:end -->" '
    index($0, s) { on = 1; next }
    index($0, e) { on = 0; next }
    on && /^[[:space:]]*```/ { next }
    on { print }
  ' "$1" | sed 's/PR_NUMBER/4242/g' > "$3"
  grep -q '[^[:space:]]' "$3"
}
BLK="$WORK/blocks"; mkdir -p "$BLK"
EXTRACT_OK=1
for bm in launch:ready-ratchet-lane-launch wait:ready-ratchet-lane-wait verdict:ready-ratchet-lane-verdict \
  gate:ready-ratchet-lane-gate token:ready-token-sweep guards:ready-repo-guards loadwait:ready-ratchet-lane-loadwait; do
  b="${bm%%:*}"; mk="${bm#*:}"
  if extract "$DOC" "$mk" "$BLK/$b.sh"; then
    [[ -n "$ONLY" ]] || pass "extraction: the $b block is present between its markers and non-empty"
  else fail "extraction: the $b block is missing or empty (markers $mk:start/:end in ${DOC##*/})"; EXTRACT_OK=0; fi
done

# The sandbox PATH: symlinked tools, a mock gh and a fast sleep. A second bin omits setsid.
mk_bin() {  # <dir> <with-setsid: 1|0>
  local d="$1" t p
  assert_fixture_dir "$d"
  mkdir -p "$d" || return 1
  for t in bash sh git cat grep sed tail head mv rm mkdir nohup env dirname tr awk date touch ls cut wc setsid; do
    [[ "$t" == setsid && "$2" != 1 ]] && continue
    p="$(command -v "$t")" || { echo "FATAL: $t not on PATH" >&2; return 1; }
    ln -s "$p" "$d/$t" || return 1
  done
  # The fast sleep logs each call (its argv) to $SLEEP_LOG when set, so the load-wait rows count polls, not wall clock.
  # A logged call returns at once: those rows count calls. Past 60 calls the stub kills the looping block, so a mutant with
  # no poll cap goes red on its count instead of running to run_block's timeout.
  {
    printf '#!%s\n' "$(command -v bash)"
    printf 'if [ -n "${SLEEP_LOG:-}" ]; then echo "sleep $*" >> "$SLEEP_LOG"; n=0; while read -r _; do n=$((n + 1)); done < "$SLEEP_LOG"; [ "$n" -gt 60 ] && kill -9 "$PPID"; exit 0; fi\n'
    printf 'exec %s 0.1\n' "$REAL_SLEEP"
  } > "$d/sleep"
  # argv-exact: a call whose argv differs from the modelled one by any flag exits 64 and is logged to refused. The
  # workflow file name is spelled split ('ci.y''ml') so this suite names no workflow file to the pipe guard's producer join.
  cat > "$d/gh" <<'GH'
#!/usr/bin/env bash
a="$*"; echo "gh $a" >> "$GH_DIR/calls"
if [ "$a" = 'pr view 4242 --json headRefOid -q .headRefOid' ]; then [ -f "$GH_DIR/head" ] || exit 1; cat "$GH_DIR/head"
elif [ "$a" = 'run list --branch main --workflow ci.y''ml --status completed --limit 1 --json databaseId,conclusion -q .[0] | "\(.databaseId) \(.conclusion)"' ]; then
  cat "$GH_DIR/runlist" 2>/dev/null
elif [[ "$a" =~ ^run\ view\ ([0-9]+)\ --log-failed$ ]]; then cat "$GH_DIR/log-${BASH_REMATCH[1]}" 2>/dev/null
else echo "$a" >> "$GH_DIR/refused"; exit 64
fi
GH
  chmod +x "$d/sleep" "$d/gh"
}
BIN="$WORK/bin"; BIN_NOSETSID="$WORK/bin-nosetsid"
mk_bin "$BIN" 1 && mk_bin "$BIN_NOSETSID" 0 || { echo "FATAL: sandbox bin build failed" >&2; exit 2; }

# mk_row <name> [nolane]: a scratch repo (hooksPath holding only pre-commit), its gh dir and lane files.
mk_row() {
  R="$WORK/row-$1"; REPO="$R/repo"; LAUNCH_OUT=""; WAIT_RC=""; WAIT_OUT=""; VERDICT=""; OUT=""; RC=""
  assert_fixture_dir "$R"
  mkdir -p "$REPO" "$R/hooks" "$R/gh" || return 1
  printf '#!/bin/sh\nexit 0\n' > "$R/hooks/pre-commit"; chmod +x "$R/hooks/pre-commit"
  git -C "$REPO" init -q -b feat || return 1
  git -C "$REPO" config core.hooksPath "$R/hooks" || return 1
  mkdir -p "$REPO/sub/dir" "$REPO/scripts" && printf 'x\n' > "$REPO/sub/dir/f"
  # Lane stub: logs its call, optionally sleeps or kills its wrapper, prints the row's output and exits with its rc.
  if [[ "${2:-}" != nolane ]]; then
    cat > "$REPO/scripts/pre-push-ratchet-lane.sh" <<'STUB'
#!/usr/bin/env bash
echo called >> "$LANE_CALLS"
[ -n "${LANE_DELAY:-}" ] && "$REAL_SLEEP" "$LANE_DELAY"
[ "${LANE_KILL:-}" = 1 ] && { echo "pid=$PPID" >> "$LANE_CALLS"; kill -9 "$PPID"; }
[ -n "${LANE_LINGER:-}" ] && "$REAL_SLEEP" "$LANE_LINGER"
cat "$LANE_OUT_FILE"
echo done >> "$LANE_CALLS"
exit "$(cat "$LANE_RC_FILE")"
STUB
  fi
  git -C "$REPO" add -A && git -C "$REPO" commit -q -m base || return 1
  HEADSHA="$(git -C "$REPO" rev-parse HEAD)"
  printf '%s\n' "$HEADSHA" > "$R/gh/head"
  : > "$R/calls"; : > "$R/gh/calls"
  printf 'RATCHET_LANE verdict=PASS members=1 red=0 seconds=1 merge=ok\n' > "$R/lane.out"; echo 0 > "$R/lane.rc"
  STATE_DIR="$(git -C "$REPO" rev-parse --absolute-git-dir)/ratchet-ready"
}
lane_says() { printf '%s\n' "$1" > "$R/lane.out"; echo "$2" > "$R/lane.rc"; }
# run_block <block> [cwd] [bin] [timeout-s]: runs an extracted block in the row's sandbox; sets OUT and RC. RB_ROOT, when
# set (even empty), replaces the plugin root the block sees. Seams: RLF_BUDGET and RLF_MODE are the retry exports the
# launch block records in ratchet-ready/bounds; RLF_LOADAVG and RLF_CORES pin the load-wait block's load source and core
# count (the sandbox PATH has no getconf or nproc, and no row may read the host's /proc/loadavg); RLF_SLEEP_LOG is the
# fast sleep's call log.
run_block() {
  local blk="$1" cwd="${2:-$REPO}" bin="${3:-$BIN}" to="${4:-20}"
  OUT="$(cd "$cwd" && "$REAL_TIMEOUT" "$to" env PATH="$bin" GH_DIR="$R/gh" LANE_CALLS="$R/calls" LANE_OUT_FILE="$R/lane.out" \
    LANE_RC_FILE="$R/lane.rc" REAL_SLEEP="$REAL_SLEEP" LANE_DELAY="${LANE_DELAY:-}" LANE_KILL="${LANE_KILL:-}" LANE_LINGER="${LANE_LINGER:-}" \
    PREPUSH_LANE_BUDGET="${RLF_BUDGET:-}" RATCHET_READY_MODE="${RLF_MODE:-}" \
    PREPUSH_LANE_LOADAVG_FILE="${RLF_LOADAVG:-}" PREPUSH_LANE_CORES="${RLF_CORES:-}" SLEEP_LOG="${RLF_SLEEP_LOG:-}" \
    CLAUDE_PLUGIN_ROOT="${RB_ROOT-$R/plugin}" bash "$BLK/$blk.sh" 2>&1)"; RC=$?
}
# pf_says <rc> <output>: the stub token-sweep preflight under $R/plugin prints <output> and exits <rc>.
pf_says() {
  mkdir -p "$R/plugin/scripts" || return 1
  printf '%s\n' "$2" > "$R/pf.out"; echo "$1" > "$R/pf.rc"
  printf '#!/usr/bin/env bash\ncat "%s"\nexit "$(cat "%s")"\n' "$R/pf.out" "$R/pf.rc" > "$R/plugin/scripts/token-sweep-preflight.sh"
}
# spawn_live / spawn_dead: a pid that is alive (a real sleep, killed by its row) or already reaped.
spawn_live() { "$REAL_SLEEP" 60 & LIVE=$!; }
spawn_dead() { bash -c ':' & DEAD=$!; wait "$DEAD"; }
# full <cwd> <bin> <wait-timeout>: launch, bounded wait, verdict. Sets VERDICT and WAIT_RC.
full() {
  local cwd="${1:-$REPO}" bin="${2:-$BIN}" wt="${3:-20}"
  run_block launch "$cwd" "$bin"; LAUNCH_OUT="$OUT"
  run_block wait "$cwd" "$bin" "$wt"; WAIT_RC=$RC; WAIT_OUT="$OUT"
  run_block verdict "$cwd" "$bin"; VERDICT="$OUT"
}
calls() { grep -c '^called$' "$R/calls"; }
ok_line() { grep -q '^READY_LANE ok' <<<"$VERDICT"; }
want() { [[ -z "$ONLY" || "$ONLY" == "$1" ]]; }
row() {  # <label> <condition-rc>: also red when the argv-exact gh mock refused any call in this row
  if [[ "$2" == 0 && ! -s "$R/gh/refused" ]]; then pass "$1"
  else fail "$1"; dump "launch: ${LAUNCH_OUT:-}"; dump "wait rc=${WAIT_RC:-}"; dump "verdict: ${VERDICT:-}"; dump "last block rc=${RC:-}: ${OUT:-}"
    [[ -s "$R/gh/refused" ]] && dump "gh mock refused: $(cat "$R/gh/refused")"; fi
}

if (( EXTRACT_OK )); then
  if want R01; then mk_row r01
    lane_says $'RATCHET_LANE member=a tier=fast verdict=PASS seconds=1\nRATCHET_LANE merge=skipped:no-diff\nRATCHET_LANE verdict=PASS members=0 red=0 seconds=3 merge=skipped:no-diff' 0
    full; ok_line && ! grep -q 'stale-base' <<<"$VERDICT"; row "R01 PASS with trailing fields -> pass" $?; fi
  if want R02; then mk_row r02; lane_says 'RATCHET_LANE verdict=PASS' 0
    full; ok_line; row "R02 bare PASS -> pass" $?; fi
  if want R03; then mk_row r03; lane_says 'RATCHET_LANE verdict=PASS members=2 red=0 seconds=4 merge=skipped:fetch-failed' 0
    full; grep -qx 'READY_LANE ok stale-base' <<<"$VERDICT"; row "R03 PASS merge=skipped:fetch-failed -> pass with a stale-base note" $?; fi
  if want R04; then mk_row r04; lane_says 'RATCHET_LANE verdict=RED members=2 red=1 seconds=4 merge=ok' 1
    full; ! ok_line && grep -q '^READY_LANE refuse: RATCHET_LANE verdict=RED' <<<"$VERDICT"; row "R04 RED -> refuse" $?; fi
  if want R05; then mk_row r05; lane_says 'RATCHET_LANE verdict=MERGE_CONFLICT members=0 red=0 seconds=2' 2
    full; ! ok_line && grep -q '^READY_LANE refuse: RATCHET_LANE verdict=MERGE_CONFLICT' <<<"$VERDICT"; row "R05 MERGE_CONFLICT -> refuse" $?; fi
  if want R06; then mk_row r06; lane_says 'RATCHET_LANE merge=ok' 0
    full; ! ok_line && grep -q '^READY_LANE refuse: no verdict line' <<<"$VERDICT"; row "R06 no verdict line (rc 0) -> refuse" $?; fi
  if want R07; then mk_row r07
    lane_says $'RATCHET_LANE member=a tier=fast verdict=PASS seconds=1\nRATCHET_LANE member=b tier=fast verdict=PASS seconds=1\nRATCHET_LANE verdict=PASS members=2 red=0 seconds=2 merge=ok\nRATCHET_LANE member=c tier=branch verdict=RED seconds=1\nRATCHET_LANE verdict=RED members=3 red=1 seconds=5 merge=ok' 1
    full; ! ok_line && grep -q '^READY_LANE refuse: RATCHET_LANE verdict=RED' <<<"$VERDICT"; row "R07 member PASS lines and an earlier PASS, then a terminal RED -> refuse (last verdict line)" $?; fi
  if want R08; then mk_row r08; lane_says 'RATCHET_LANE verdict=PASS members=1 red=0 seconds=1 merge=ok' 1
    full; ! ok_line && grep -q '^READY_LANE refuse: .*rc=1' <<<"$VERDICT"; row "R08 PASS with rc 1 -> refuse" $?; fi
  if want R09; then mk_row r09; lane_says "RATCHET_LANE verdict=ABORT members=0 red=0 seconds=1 reason=budget-exceeded hint='x'" 2
    full; ! ok_line && grep -q '^READY_LANE refuse: lane ABORT reason=budget-exceeded' <<<"$VERDICT" && [[ "$(calls)" == 1 ]]
    row "R09 ABORT -> refuse printing reason=, no rerun (one lane call)" $?; fi
  if want R10; then mk_row r10
    lane_says $'RATCHET_LANE member=fixture-relative-assert tier=fast verdict=RED seconds=2\nRATCHET_LANE verdict=RED members=1 red=1 seconds=2 merge=ok' 1
    echo '123 failure' > "$R/gh/runlist"; printf 'test (1/3)\tRun\t[FAIL] fixture-relative-assert row C3\n' > "$R/gh/log-123"
    full; ! ok_line && grep -q '^READY_LANE red-on-main member=fixture-relative-assert: follow red-on-main-quarantine.md' <<<"$VERDICT"
    row "R10 RED whose member is also red on main -> refuse naming red-on-main-quarantine.md" $?; fi
  if want R11; then mk_row r11
    lane_says $'RATCHET_LANE member=fixture-relative-assert tier=fast verdict=RED seconds=2\nRATCHET_LANE verdict=RED members=1 red=1 seconds=2 merge=ok' 1
    echo '124 success' > "$R/gh/runlist"
    full; ! ok_line && grep -q '^READY_LANE branch-red member=fixture-relative-assert: fix it on the branch' <<<"$VERDICT" \
      && ! grep -q 'red-on-main-quarantine' <<<"$VERDICT"
    row "R11 RED with main green on that suite -> refuse naming the branch fix" $?; fi
  if want R12; then mk_row r12; LANE_KILL=1
    full "$REPO" "$BIN" 10; LANE_KILL=""; P12="$(cat "$STATE_DIR/pid" 2>/dev/null)"
    # The wait must END because the lane's own pid (written by the launcher) died, not on its timeout (rc 124); the pid file
    # names the very wrapper the stub killed (its $PPID, logged before the kill).
    [[ "$WAIT_RC" == 0 && "$WAIT_OUT" == "RATCHET_READY settled" && "$P12" =~ ^[0-9]+$ ]] && ! kill -0 "$P12" 2>/dev/null \
      && [[ "$(sed -n 's/^pid=//p' "$R/calls")" == "$P12" ]] \
      && ! ok_line && grep -q '^READY_LANE refuse: no verdict line (killed or reaped)' <<<"$VERDICT" && [[ ! -e "$STATE_DIR/rc" ]]
    row "R12 killed run (launched, the launcher's pid file names the dead lane, no rc file) -> the wait settles, refuse 'no verdict line'" $?; fi
  if want R12b; then mk_row r12b; LANE_KILL=1; LANE_LINGER=30
    run_block launch; LAUNCH_OUT="$OUT"; LANE_KILL=""; LANE_LINGER=""
    # The stub kills its wrapper and sleeps on in the wrapper's process group: the lane is still running.
    "$REAL_TIMEOUT" 10 bash -c 'until p="$(sed -n "s/^pid=//p" "$1")"; [ -n "$p" ] && ! kill -0 "$p" 2>/dev/null; do sleep 0.1; done' _ "$R/calls"; k=$?
    P12="$(cat "$STATE_DIR/pid" 2>/dev/null)"
    run_block wait "$REPO" "$BIN" 2; WAIT_RC=$RC; run_block verdict; VERDICT="$OUT"; run_block launch; L2="$OUT"
    [[ "$P12" =~ ^[0-9]+$ ]] && kill -9 -- -"$P12" 2>/dev/null
    [[ "$k" == 0 && "$(cat "$STATE_DIR/pg" 2>/dev/null)" == pg=1 && "$WAIT_RC" == 124 && "$(calls)" == 1 ]] \
      && grep -qxE "READY_LANE refuse: lane still running pid=$P12 waited=[0-9]+s cap=3600s: wait with step 2's Monitor, then run step 3" <<<"$VERDICT" && grep -qx "RATCHET_READY state=refused:lane-running pid=$P12" <<<"$L2"
    row "R12b the lane killed its wrapper and runs on (setsid: liveness is the process group) -> the wait keeps waiting, the verdict says still running, a second launch refuses" $?; fi
  if want R13; then mk_row r13; assert_fixture_dir "$STATE_DIR"
    # (a) The launcher clears an earlier run's files: a stale rc 0 + PASS must not answer for this run.
    mkdir -p "$STATE_DIR"; echo 0 > "$STATE_DIR/rc"; echo 'RATCHET_LANE verdict=PASS members=1 red=0 seconds=1 merge=ok' > "$STATE_DIR/out"
    echo "launched head=$HEADSHA" > "$STATE_DIR/state"
    lane_says 'RATCHET_LANE verdict=RED members=1 red=1 seconds=1 merge=ok' 1; LANE_DELAY=2
    full; LANE_DELAY=""
    ! ok_line && grep -q '^READY_LANE refuse: RATCHET_LANE verdict=RED' <<<"$VERDICT"; a=$?
    # (b) The verdict block checks the recorded head: a finished PASS for an earlier head is not this head's verdict.
    "$REAL_TIMEOUT" 10 bash -c 'until grep -q "^done$" "$1"; do sleep 0.2; done' _ "$R/calls"
    echo "launched head=0000000000000000000000000000000000000000" > "$STATE_DIR/state"
    echo 0 > "$STATE_DIR/rc"; echo 'RATCHET_LANE verdict=PASS members=1 red=0 seconds=1 merge=ok' > "$STATE_DIR/out"
    run_block verdict; VERDICT="$OUT"
    ! ok_line && grep -q '^READY_LANE refuse: head moved, re-run this guard' <<<"$VERDICT"; b=$?
    [[ "$a$b" == 00 ]]; row "R13 stale rc file from an earlier head -> ignored (launcher clears it; verdict checks the recorded head)" $?; fi
  if want R14; then mk_row r14; echo 1111111111111111111111111111111111111111 > "$R/gh/head"
    full; ! ok_line && [[ "$(cat "$STATE_DIR/state")" == "refused:push-first" ]] \
      && grep -q '^READY_LANE refuse: .*push first, then re-run this guard' <<<"$VERDICT" && [[ ! -s "$R/calls" ]]
    row "R14 HEAD != headRefOid -> refused:push-first, lane never called" $?; fi
  if want R15; then mk_row r15; rm -f "$R/gh/head"
    full; ! ok_line && [[ "$(cat "$STATE_DIR/state")" == "refused:headRefOid-unreadable" ]] && grep -q '^READY_LANE refuse: headRefOid-unreadable' <<<"$VERDICT" \
      && [[ ! -s "$R/calls" ]]
    row "R15 unreadable headRefOid -> refused:headRefOid-unreadable" $?; fi
  if want R16; then mk_row r16 nolane
    full "$REPO" "$BIN" 5; [[ "$WAIT_RC" == 0 && "$(cat "$STATE_DIR/state")" == "skipped-absent" ]] && grep -qx 'RATCHET_LANE absent — skipped' <<<"$VERDICT" && ok_line
    row "R16 lane absent -> skipped-absent, the wait ends at once, verdict passes 'RATCHET_LANE absent — skipped'" $?; fi
  if want R17; then mk_row r17
    full "$REPO/sub/dir"; ok_line && [[ "$(calls)" == 1 ]] && ! grep -q 'absent' <<<"$VERDICT"
    row "R17 run from a subdirectory -> the lane IS called (path from the top level)" $?; fi
  if want R18; then mk_row r18; mkdir -p "$STATE_DIR"; echo pg=1 > "$STATE_DIR/pg"; LANE_DELAY=1
    full "$REPO" "$BIN_NOSETSID"; LANE_DELAY=""; ok_line && [[ "$(calls)" == 1 && ! -e "$STATE_DIR/pg" ]]
    row "R18 setsid absent from PATH (a stale pg file from an earlier run) -> the fallback detaches, liveness is the plain pid, the lane runs" $?; fi
  if want R19; then mk_row r19
    lane_says $'RATCHET_LANE member=slow-suite tier=branch verdict=TIMEOUT seconds=300\nRATCHET_LANE verdict=RED members=1 red=1 seconds=300 merge=ok' 1
    echo '125 success' > "$R/gh/runlist"
    full; ! ok_line && grep -qx 'READY_LANE branch-red member=slow-suite: fix it on the branch' <<<"$VERDICT"
    row "R19 a member that TIMED OUT is classified like a RED one (branch-red line)" $?; fi
  if want R20; then mk_row r20
    lane_says $'RATCHET_LANE member=x.test.sh tier=branch verdict=RED seconds=2\nRATCHET_LANE verdict=RED members=1 red=1 seconds=2 merge=ok' 1
    echo '126 failure' > "$R/gh/runlist"; printf 'test (2/3)\tRun\t[FAIL] ax.test.sh row 4\n' > "$R/gh/log-126"
    full; grep -qx 'READY_LANE branch-red member=x.test.sh: fix it on the branch' <<<"$VERDICT" && ! grep -q 'red-on-main' <<<"$VERDICT"
    row "R20 member x.test.sh is not red on main when main's failed log names only ax.test.sh (whole-word match)" $?; fi
  if want R21; then mk_row r21
    lane_says "RATCHET_LANE verdict=RED members=1 red=1 seconds=1 merge=ok hint='logs: x · bypass: git push --no-verify'" 1
    echo '127 success' > "$R/gh/runlist"
    full; grep -qx 'READY_LANE refuse: RATCHET_LANE verdict=RED members=1 red=1 seconds=1 merge=ok' <<<"$VERDICT" \
      && ! grep -q 'bypass\|no-verify\|hint=' <<<"$VERDICT"
    row "R21 the lane's hint= (with its bypass) is stripped from the echoed verdict line" $?; fi
  if want R22; then mk_row r22; mkdir -p "$STATE_DIR"; spawn_live
    echo "$LIVE" > "$STATE_DIR/pid"; echo "launched head=$HEADSHA" > "$STATE_DIR/state"
    run_block launch; LAUNCH_OUT="$OUT"; run_block verdict; VERDICT="$OUT"; kill "$LIVE" 2>/dev/null; wait "$LIVE" 2>/dev/null
    grep -qx "RATCHET_READY state=refused:lane-running pid=$LIVE" <<<"$LAUNCH_OUT" && [[ ! -s "$R/calls" ]] \
      && grep -qx "READY_LANE refuse: lane still running pid=$LIVE waited=unknown cap=3600s: leave the PR a draft" <<<"$VERDICT" && ! ok_line \
      && [[ "$(cat "$STATE_DIR/state")" == "launched head=$HEADSHA" ]]
    row "R22 a live prior lane pid -> the launcher refuses lane-running, starts nothing, keeps the running run's state" $?; fi
  if want R23; then mk_row r23; mkdir -p "$STATE_DIR"; spawn_dead
    echo "$DEAD" > "$STATE_DIR/pid"; echo "launched head=$HEADSHA" > "$STATE_DIR/state"
    run_block wait "$REPO" "$BIN" 5; WAIT_RC=$RC; run_block verdict; VERDICT="$OUT"
    [[ "$WAIT_RC" == 0 ]] && grep -qx 'READY_LANE refuse: no verdict line (killed or reaped)' <<<"$VERDICT"
    row "R23 lane pid dead with no rc file -> the wait ends at once, verdict refuses 'killed or reaped'" $?; fi
  if want R24; then mk_row r24; mkdir -p "$STATE_DIR"; spawn_live
    echo "$LIVE" > "$STATE_DIR/pid"; echo "launched head=$HEADSHA" > "$STATE_DIR/state"
    run_block wait "$REPO" "$BIN" 2; WAIT_RC=$RC; run_block verdict; VERDICT="$OUT"; kill "$LIVE" 2>/dev/null; wait "$LIVE" 2>/dev/null
    [[ "$WAIT_RC" == 124 ]] && grep -qx "READY_LANE refuse: lane still running pid=$LIVE waited=unknown cap=3600s: leave the PR a draft" <<<"$VERDICT"
    row "R24 lane pid alive with no rc file -> the wait keeps waiting, verdict refuses 'lane still running'" $?; fi
  if want R25; then mk_row r25
    sed 's/^PR="4242";/PR="12; x";/' "$BLK/launch.sh" > "$BLK/launch-bad.sh"
    if cmp -s "$BLK/launch.sh" "$BLK/launch-bad.sh"; then false
    else run_block launch-bad; [[ "$RC" == 2 ]] && grep -q '^RATCHET_READY refused: PR= must be' <<<"$OUT" && [[ ! -s "$R/calls" && ! -s "$R/gh/calls" ]]; fi
    row "R25 a PR value that is not digits -> the launcher refuses before any gh call" $?; fi
  # Gate rows. The gate's predicate has one owner, ci-head-verdict.sh ready-count --lane (W17/W18 there); these rows pin the
  # receipt step 3 writes or clears, and that the gate fence is exactly that one call.
  if want G1; then mk_row g1; full
    ok_line && [[ "$(cat "$STATE_DIR/verdict" 2>/dev/null)" == "ok head=$HEADSHA" ]]
    row "G1 READY_LANE ok writes ok head=<HEAD> to the verdict receipt" $?; fi
  if want G5; then mk_row g5; mkdir -p "$STATE_DIR"; spawn_live
    echo "$LIVE" > "$STATE_DIR/pid"; echo "launched head=$HEADSHA" > "$STATE_DIR/state"; echo "ok head=$HEADSHA" > "$STATE_DIR/verdict"
    run_block launch; LAUNCH_OUT="$OUT"; run_block verdict; VERDICT="$OUT"; kill "$LIVE" 2>/dev/null; wait "$LIVE" 2>/dev/null
    grep -q '^READY_LANE refuse: lane still running' <<<"$VERDICT" && [[ ! -e "$STATE_DIR/verdict" ]]
    row "G5 a refusal clears an earlier ok verdict receipt" $?; fi
  if want G7; then mk_row g7
    [[ "$(grep -c '' "$BLK/gate.sh")" == 1 ]] \
      && grep -qxF 'bash "${CLAUDE_PLUGIN_ROOT}/scripts/ci-head-verdict.sh" ready-count 4242 --lane >/dev/null && echo "READY_GATE ok head=$(git rev-parse HEAD)"' "$BLK/gate.sh"
    row "G7 the gate fence is the one owner's call (ci-head-verdict.sh ready-count --lane), no predicate of its own" $?; fi
  # Token-sweep rows: the TOKEN_SWEEP fence against a stub preflight.
  if want T1; then mk_row t1; pf_says 0 $'TOKEN_SWEEP suite=s.test.sh token=t1 hits=2 run=touch tok-ran\nTOKEN_SWEEP selected=1'
    run_block token; [[ "$RC" == 0 && -e "$REPO/tok-ran" ]] && grep -qx 'TOKEN_SWEEP ok' <<<"$OUT"
    row "T1 selected=1 with a parseable run line -> runs it, TOKEN_SWEEP ok" $?; fi
  if want T2; then mk_row t2
    pf_says 0 $'TOKEN_SWEEP suite=s.test.sh token=t1 hits=2 run=touch tok-ran\nTOKEN_SWEEP suite=u.test.sh token=t2 hits=? run=touch tok-ran2\nTOKEN_SWEEP selected=2'
    run_block token; [[ "$RC" == 1 && ! -e "$REPO/tok-ran" ]] && grep -qx 'TOKEN_SWEEP blocked: parsed 1 of selected=2' <<<"$OUT" && ! grep -qx 'TOKEN_SWEEP ok' <<<"$OUT"
    row "T2 selected=2 with one unparseable run line -> blocked, nothing runs" $?; fi
  if want T3; then mk_row t3
    run_block token; [[ "$RC" == 1 ]] && grep -qx 'TOKEN_SWEEP blocked: preflight-missing — update the Soleur plugin' <<<"$OUT"
    row "T3 preflight script absent -> blocked preflight-missing" $?; fi
  if want T4; then mk_row t4; pf_says 0 $'TOKEN_SWEEP suite=s.test.sh token=t1 hits=1 run=exit 3\nTOKEN_SWEEP selected=1'
    run_block token; [[ "$RC" == 1 ]] && grep -qx 'TOKEN_SWEEP blocked: a selected suite is red' <<<"$OUT"
    row "T4 a selected suite red -> blocked" $?; fi
  if want T5; then mk_row t5; pf_says 0 'TOKEN_SWEEP selected=0'
    run_block token; [[ "$RC" == 0 ]] && grep -qx 'TOKEN_SWEEP ok' <<<"$OUT"
    row "T5 selected=0 -> TOKEN_SWEEP ok (nothing owed)" $?; fi
  if want T6; then mk_row t6; mkdir -p "$STATE_DIR"; echo "ok head=$HEADSHA" > "$STATE_DIR/token-sweep"
    pf_says 0 $'TOKEN_SWEEP suite=s.test.sh token=t1 hits=1 run=exit 3\nTOKEN_SWEEP selected=1'
    run_block token; [[ "$RC" == 1 && ! -e "$STATE_DIR/token-sweep" ]]; a=$?
    pf_says 0 'TOKEN_SWEEP selected=0'; run_block token
    [[ "$RC" == 0 && "$(cat "$STATE_DIR/token-sweep" 2>/dev/null)" == "ok head=$HEADSHA" ]] && grep -qx 'TOKEN_SWEEP ok' <<<"$OUT"; b=$?
    [[ "$a$b" == 00 ]]; row "T6 the fence clears an earlier token-sweep file and writes ok head=<HEAD> only with TOKEN_SWEEP ok" $?; fi
  if want T7; then mk_row t7; printf 'suite\ttoken\n' > "$REPO/scripts/token-sweep-registry.tsv"
    git -C "$REPO" add -A && git -C "$REPO" commit -q -m registry
    git -C "$REPO" remote add origin "$R/no-such-remote.git"; pf_says 0 'TOKEN_SWEEP selected=0'
    run_block token
    [[ "$RC" == 1 && ! -e "$STATE_DIR/token-sweep" ]] && ! grep -q '^TOKEN_SWEEP selected=\|^TOKEN_SWEEP ok' <<<"$OUT" \
      && grep -qx 'TOKEN_SWEEP blocked: fetching origin/main failed; a stale base can select too few sweeps. Fix the fetch (network, credentials), then run this block again' <<<"$OUT"
    row "T7 registry present and the origin/main fetch fails -> blocked with a remedy, the preflight never runs, no token-sweep file" $?; fi
  if want T8; then mk_row t8; mkdir -p "$STATE_DIR"; echo "ok head=$HEADSHA" > "$STATE_DIR/token-sweep"; pf_says 0 'TOKEN_SWEEP selected=0'
    RB_ROOT="" run_block token
    [[ "$RC" == 2 && ! -e "$STATE_DIR/token-sweep" ]] && ! grep -q '^TOKEN_SWEEP ok' <<<"$OUT" \
      && grep -qx 'TOKEN_SWEEP blocked: plugin root unset — set it as the top of this file says (export CLAUDE_PLUGIN_ROOT=<root>), then run this block again' <<<"$OUT"
    row "T8 plugin root unset -> blocked naming the root (rc 2), an earlier token-sweep file is cleared" $?; fi
  if want T9; then mk_row t9; printf 'suite\ttoken\n' > "$REPO/scripts/token-sweep-registry.tsv"
    git -C "$REPO" add -A && git -C "$REPO" commit -q -m registry; OLD9="$(git -C "$REPO" rev-parse HEAD)"
    # origin's main is one commit ahead of the stale local origin/main: only the fence's fetch makes the preflight see it.
    git init -q --bare "$R/origin.git" && git -C "$REPO" push -q "$R/origin.git" HEAD:refs/heads/main
    NEW9="$(git -C "$REPO" commit-tree "HEAD^{tree}" -p HEAD -m ahead)" && git -C "$REPO" push -q "$R/origin.git" "$NEW9:refs/heads/main"
    git -C "$REPO" remote add origin "$R/origin.git" && git -C "$REPO" update-ref refs/remotes/origin/main "$OLD9"
    mkdir -p "$R/plugin/scripts"
    printf '#!/usr/bin/env bash\ngit rev-parse origin/main > "%s"\necho "TOKEN_SWEEP selected=0"\n' "$R/pf.saw" > "$R/plugin/scripts/token-sweep-preflight.sh"
    run_block token
    [[ "$RC" == 0 && -n "$NEW9" && "$NEW9" != "$OLD9" && "$(cat "$R/pf.saw" 2>/dev/null)" == "$NEW9" ]] && grep -qx 'TOKEN_SWEEP ok' <<<"$OUT"
    row "T9 registry present, origin's main one ahead of the local origin/main -> the preflight sees the fetched sha, TOKEN_SWEEP ok" $?; fi
  # T10-T13: the receipt attests HEAD, so the fence refuses a working tree that differs from it.
  DIRTY_LINE='TOKEN_SWEEP blocked: uncommitted or untracked changes — the sweep runs on the working tree but attests HEAD; commit or remove them, then run this block again'
  if want T10; then mk_row t10; mkdir -p "$STATE_DIR"; echo "ok head=$HEADSHA" > "$STATE_DIR/token-sweep"; pf_says 0 'TOKEN_SWEEP selected=0'
    echo y >> "$REPO/sub/dir/f"; run_block token
    [[ "$RC" == 1 && ! -e "$STATE_DIR/token-sweep" ]] && grep -qxF "$DIRTY_LINE" <<<"$OUT" && grep -qx ' M sub/dir/f' <<<"$OUT" \
      && ! grep -q '^TOKEN_SWEEP selected=\|^TOKEN_SWEEP ok' <<<"$OUT"
    row "T10 a modified tracked file -> blocked before the preflight naming the file, no token-sweep receipt" $?; fi
  if want T11; then mk_row t11; mkdir -p "$STATE_DIR"; echo "ok head=$HEADSHA" > "$STATE_DIR/token-sweep"; pf_says 0 'TOKEN_SWEEP selected=0'
    mkdir -p "$REPO/new/deep" && echo z > "$REPO/new/deep/untracked"; run_block token
    [[ "$RC" == 1 && ! -e "$STATE_DIR/token-sweep" ]] && grep -qxF "$DIRTY_LINE" <<<"$OUT" && ! grep -q '^TOKEN_SWEEP ok' <<<"$OUT"
    row "T11 an untracked file in a new directory -> blocked, no token-sweep receipt" $?; fi
  if want T12; then mk_row t12; pf_says 0 $'TOKEN_SWEEP suite=s.test.sh token=t1 hits=1 run=git commit -q --allow-empty -m moved\nTOKEN_SWEEP selected=1'
    run_block token
    [[ "$RC" == 1 && ! -e "$STATE_DIR/token-sweep" && "$(git -C "$REPO" rev-parse HEAD)" != "$HEADSHA" ]] \
      && grep -qx 'TOKEN_SWEEP blocked: HEAD moved during the sweep; run this block again on the new head' <<<"$OUT" && ! grep -q '^TOKEN_SWEEP ok' <<<"$OUT"
    row "T12 HEAD moved during the sweep -> blocked, no receipt for either head" $?; fi
  if want T14; then mk_row t14; pf_says 0 $'TOKEN_SWEEP suite=s.test.sh token=t1 hits=1 run=sh -c "echo z >> sub/dir/f"\nTOKEN_SWEEP selected=1'
    run_block token
    [[ "$RC" == 1 && ! -e "$STATE_DIR/token-sweep" ]] \
      && grep -qx 'TOKEN_SWEEP blocked: a tracked file changed during the sweep (listed above); restore it, then run the selected run= lines above one at a time to find the suite that changes it; that suite is the defect: fix it on the branch, never loop' <<<"$OUT" \
      && grep -qx ' M sub/dir/f' <<<"$OUT" && ! grep -q '^TOKEN_SWEEP ok' <<<"$OUT"
    row "T14 a suite modifies a tracked file during the sweep -> blocked naming the file, no receipt" $?; fi
  # T15/T16: a git status that fails is a refusal with its own cause, before and after the run (a corrupt index fails
  # `git status` while `git rev-parse` still works).
  if want T15; then mk_row t15; mkdir -p "$STATE_DIR"; echo "ok head=$HEADSHA" > "$STATE_DIR/token-sweep"; pf_says 0 'TOKEN_SWEEP selected=0'
    printf 'junk' > "$REPO/.git/index"; run_block token
    [[ "$RC" == 2 && ! -e "$STATE_DIR/token-sweep" ]] && grep -qx 'TOKEN_SWEEP blocked: git status failed; fix the checkout, then run this block again' <<<"$OUT" \
      && ! grep -q '^TOKEN_SWEEP selected=\|^TOKEN_SWEEP ok' <<<"$OUT"
    row "T15 git status fails before the sweep -> blocked rc 2 naming git status, the preflight never runs, no receipt" $?; fi
  if want T16; then mk_row t16; pf_says 0 $'TOKEN_SWEEP suite=s.test.sh token=t1 hits=1 run=sh -c "printf junk > .git/index"\nTOKEN_SWEEP selected=1'
    run_block token
    [[ "$RC" == 2 && ! -e "$STATE_DIR/token-sweep" ]] && grep -qx 'TOKEN_SWEEP blocked: git status failed after the sweep; fix the checkout, then run this block again' <<<"$OUT" \
      && ! grep -q '^TOKEN_SWEEP ok\|tracked file changed' <<<"$OUT"
    row "T16 git status fails after the sweep -> blocked rc 2 naming git status, not a changed file, no receipt" $?; fi
  if want T17; then mk_row t17; pf_says 0 $'TOKEN_SWEEP suite=s.test.sh token=t1 hits=1 run=sh -c "echo ok head=forged > .git/ratchet-ready/token-sweep; exit 3"\nTOKEN_SWEEP selected=1'
    run_block token
    [[ "$RC" == 1 && ! -e "$STATE_DIR/token-sweep" ]] && grep -qx 'TOKEN_SWEEP blocked: a selected suite is red' <<<"$OUT" && ! grep -q '^TOKEN_SWEEP ok' <<<"$OUT"
    row "T17 a red suite that wrote a receipt -> blocked, the receipt is cleared after the run" $?; fi
  if want T13; then mk_row t13; printf 'node_modules/\n' > "$REPO/.gitignore"; git -C "$REPO" add -A && git -C "$REPO" commit -q -m ignore
    mkdir -p "$REPO/node_modules/pkg" && echo m > "$REPO/node_modules/pkg/index.js"; pf_says 0 'TOKEN_SWEEP selected=0'
    run_block token; H13="$(git -C "$REPO" rev-parse HEAD)"
    [[ "$RC" == 0 && "$(cat "$STATE_DIR/token-sweep" 2>/dev/null)" == "ok head=$H13" ]] && grep -qx 'TOKEN_SWEEP ok' <<<"$OUT"
    row "T13 control: an ignored node_modules is not a dirty tree -> TOKEN_SWEEP ok" $?; fi
  # ---- Guard 3 (UNMEASURED): a member killed at its timeout on an overloaded host is not a branch defect. The lane's
  # member line carries `load=<x>/<n> overloaded=yes|no`; the block reads that token and never recomputes the load.
  RETRY_LINE='READY_LANE retry: re-run the launch block once with export PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600 in the same Bash call; on lane still running wait again, never relaunch'
  SPENT_LINE='READY_LANE retry spent: leave the PR a draft'
  LOADWAIT_LINE='READY_LANE load-wait: run the load-wait block; on load-ok run the launch block once with export RATCHET_READY_MODE=load-gated PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600 in the same Bash call; on load-timeout leave the PR a draft'
  if want R26; then mk_row r26
    lane_says $'RATCHET_LANE member=slow tier=conditional verdict=TIMEOUT seconds=900 load=32.00/16 overloaded=yes\nRATCHET_LANE verdict=UNMEASURED members=1 timeout=1 seconds=901 merge=ok hint=\'host overloaded at the timeout: re-launch once with PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600\'' 3
    full; ! ok_line && [[ ! -e "$STATE_DIR/verdict" ]] \
      && grep -qx 'READY_LANE refuse: RATCHET_LANE verdict=UNMEASURED members=1 timeout=1 seconds=901 merge=ok' <<<"$VERDICT" \
      && grep -qxF "$RETRY_LINE" <<<"$VERDICT" && ! grep -q 'branch-red\|hint=' <<<"$VERDICT"
    row "R26 UNMEASURED -> refuse, the fixed retry line naming all three bounds, no verdict file, no branch-red" $?; fi
  if want R27; then mk_row r27
    lane_says $'RATCHET_LANE member=slow tier=fast verdict=TIMEOUT seconds=300 load=32.00/16 overloaded=yes\nRATCHET_LANE member=broken tier=fast verdict=RED seconds=2\nRATCHET_LANE verdict=RED members=2 red=2 seconds=302 merge=ok' 1
    echo '128 success' > "$R/gh/runlist"
    full; ! ok_line && grep -qx 'READY_LANE unmeasured member=slow load=32.00/16: not measured; it runs again with the branch fix, no retry now' <<<"$VERDICT" \
      && grep -qx 'READY_LANE branch-red member=broken: fix it on the branch' <<<"$VERDICT" && ! grep -q 'branch-red member=slow' <<<"$VERDICT" \
      && ! grep -q 'READY_LANE retry' <<<"$VERDICT"
    row "R27 RED with an overloaded TIMEOUT member and a RED member -> one unmeasured line, one branch-red line, no retry line (a RED run cannot pass on a retry)" $?; fi
  if want R28; then mk_row r28
    lane_says $'RATCHET_LANE member=slow tier=fast verdict=TIMEOUT seconds=300 load=16.00/16 overloaded=no\nRATCHET_LANE verdict=RED members=1 red=1 seconds=300 merge=ok' 1
    echo '129 success' > "$R/gh/runlist"
    full; ! ok_line && grep -qx 'READY_LANE branch-red member=slow: fix it on the branch' <<<"$VERDICT" && ! grep -q 'unmeasured\|READY_LANE retry' <<<"$VERDICT"
    row "R28 a TIMEOUT at load 16.00/16 (overloaded=no) -> branch-red, no retry line" $?; fi
  if want R29; then mk_row r29
    lane_says 'RATCHET_LANE verdict=ABORT members=1 red=1 seconds=1810 reason=budget-exceeded retry=load' 2
    full; ! ok_line && grep -qx 'READY_LANE refuse: lane ABORT reason=budget-exceeded' <<<"$VERDICT" && grep -qxF "$RETRY_LINE" <<<"$VERDICT"
    row "R29 a budget ABORT with retry=load -> refuse plus the same single retry line" $?; fi
  if want R30; then mk_row r30
    lane_says "RATCHET_LANE verdict=ABORT members=1 red=1 seconds=1810 reason=budget-exceeded hint='retry=load'" 2
    full; ! ok_line && grep -qx 'READY_LANE refuse: lane ABORT reason=budget-exceeded' <<<"$VERDICT" && ! grep -q 'READY_LANE retry' <<<"$VERDICT"
    row "R30 a budget ABORT without the retry=load field (one only inside hint=) -> refuse, no retry line" $?; fi
  # AN-2 / Guard 3 (plan 2026-12-17, CTO T4/T11): the retry sequence is machine-visible. The launcher records
  # `${RATCHET_READY_MODE:+<mode>:}<budget>` in ratchet-ready/bounds (`default` when PREPUSH_LANE_BUDGET is unset). A first
  # run asks for the raised-bounds retry; the retry (a bare budget) asks for the load wait and one load-gated run; any
  # value holding `:` (the load-gated run, or a mistyped mode) ends on the single unchanged stop line.
  if want R31; then mk_row r31
    lane_says $'RATCHET_LANE member=slow tier=conditional verdict=TIMEOUT seconds=900 load=32.00/16 overloaded=yes\nRATCHET_LANE verdict=UNMEASURED members=1 timeout=1 seconds=901 merge=ok' 3
    full; ! ok_line && [[ "$(cat "$STATE_DIR/bounds" 2>/dev/null)" == default ]] && grep -qxF "$RETRY_LINE" <<<"$VERDICT" \
      && ! grep -q 'retry spent' <<<"$VERDICT"
    row "R31 a first run (no PREPUSH_LANE_BUDGET) records bounds=default; UNMEASURED -> the retry line, no retry-spent line" $?; fi
  if want R32; then mk_row r32
    lane_says $'RATCHET_LANE member=slow tier=conditional verdict=TIMEOUT seconds=1800 load=32.00/16 overloaded=yes\nRATCHET_LANE verdict=UNMEASURED members=1 timeout=1 seconds=1801 merge=ok' 3
    RLF_BUDGET=3600 full; ! ok_line && [[ ! -e "$STATE_DIR/verdict" && "$(cat "$STATE_DIR/bounds" 2>/dev/null)" == 3600 ]] \
      && grep -qxF "$LOADWAIT_LINE" <<<"$VERDICT" && ! grep -q 'READY_LANE retry:\|READY_LANE retry spent' <<<"$VERDICT"
    row "R32 a run launched with raised bounds; UNMEASURED -> the load-wait line, no retry or retry-spent line, no verdict file" $?; fi
  if want R33; then mk_row r33
    lane_says 'RATCHET_LANE verdict=ABORT members=1 red=0 seconds=3610 reason=budget-exceeded retry=load' 2
    RLF_BUDGET=3600 full; ! ok_line && grep -qx 'READY_LANE refuse: lane ABORT reason=budget-exceeded' <<<"$VERDICT" \
      && grep -qxF "$LOADWAIT_LINE" <<<"$VERDICT" && ! grep -q 'READY_LANE retry:\|READY_LANE retry spent' <<<"$VERDICT"
    row "R33 a run launched with raised bounds; ABORT retry=load -> the load-wait line, no retry or retry-spent line" $?; fi
  if want R38; then mk_row r38
    lane_says $'RATCHET_LANE member=slow tier=conditional verdict=TIMEOUT seconds=1800 load=32.00/16 overloaded=yes\nRATCHET_LANE verdict=UNMEASURED members=1 timeout=1 seconds=1801 merge=ok' 3
    RLF_MODE=load-gated RLF_BUDGET=3600 full; ! ok_line && [[ ! -e "$STATE_DIR/verdict" && "$(cat "$STATE_DIR/bounds" 2>/dev/null)" == load-gated:3600 ]] \
      && grep -qxF "$SPENT_LINE" <<<"$VERDICT" && ! grep -q 'READY_LANE retry:\|READY_LANE load-wait' <<<"$VERDICT"
    row "R38 the load-gated run records bounds=load-gated:3600; UNMEASURED -> the unchanged retry-spent line, no load-wait line, no verdict file" $?; fi
  if want R39; then mk_row r39
    lane_says 'RATCHET_LANE verdict=ABORT members=1 red=0 seconds=3610 reason=budget-exceeded retry=load' 2
    RLF_MODE=load-gated RLF_BUDGET=3600 full; ! ok_line && [[ ! -e "$STATE_DIR/verdict" && "$(cat "$STATE_DIR/bounds" 2>/dev/null)" == load-gated:3600 ]] \
      && grep -qx 'READY_LANE refuse: lane ABORT reason=budget-exceeded' <<<"$VERDICT" \
      && grep -qxF "$SPENT_LINE" <<<"$VERDICT" && ! grep -q 'READY_LANE retry:\|READY_LANE load-wait' <<<"$VERDICT"
    row "R39 the load-gated run; ABORT retry=load -> the retry-spent line, no load-wait line (both verdict shapes stop)" $?; fi
  if want R40; then mk_row r40
    lane_says $'RATCHET_LANE member=slow tier=conditional verdict=TIMEOUT seconds=1800 load=32.00/16 overloaded=yes\nRATCHET_LANE verdict=UNMEASURED members=1 timeout=1 seconds=1801 merge=ok' 3
    RLF_MODE=bogus RLF_BUDGET=3600 full; ! ok_line && [[ "$(cat "$STATE_DIR/bounds" 2>/dev/null)" == bogus:3600 ]] \
      && grep -qxF "$SPENT_LINE" <<<"$VERDICT" && ! grep -q 'READY_LANE retry:\|READY_LANE load-wait' <<<"$VERDICT"
    row "R40 a mistyped mode (bounds=bogus:3600) fails safe to the retry-spent line" $?; fi
  # Row 8: step 2's wait fence prints only its settled line; the lane's raw lines (and its hint=) never reach the reader there.
  if want R41; then mk_row r41
    lane_says $'RATCHET_LANE member=a tier=fast verdict=PASS seconds=1\nRATCHET_LANE verdict=PASS members=1 red=0 seconds=1 merge=ok' 0
    full; [[ "$WAIT_RC" == 0 && "$WAIT_OUT" == "RATCHET_READY settled" ]] && ok_line
    row "R41 the step-2 wait fence's whole output is RATCHET_READY settled (no lane line appended)" $?; fi
  # Load-wait rows (Guard 3 row 7, H2, H3): the fence polls load5 (field 2) against the core count, strictly <, at most 29
  # sleeps of 60 s. Each row pins a per-field-distinct loadavg seam and the core count, counts the sleep stub's calls and
  # asserts the printed values, so a fence that read field 1, the host's /proc/loadavg or a wall clock cannot pass.
  lw() {  # <name> <loadavg line> <cores>: runs the load-wait block; sets OUT, RC and SLEEPS (the number of `sleep 60` calls)
    mk_row "$1"; printf '%s\n' "$2" > "$R/loadavg"; : > "$R/sleeps"
    RLF_LOADAVG="$R/loadavg" RLF_CORES="$3" RLF_SLEEP_LOG="$R/sleeps" run_block loadwait "$REPO" "$BIN" 60
    SLEEPS="$(grep -cx 'sleep 60' "$R/sleeps")"; SLEEPS_ALL="$(grep -c '' "$R/sleeps")"
  }
  if want L1; then lw l1 '1.00 32.00 1.00' 16
    [[ "$RC" == 0 && "$OUT" == 'RATCHET_READY load-timeout load5=32.00 cores=16' && "$SLEEPS" == 29 && "$SLEEPS_ALL" == 29 ]]
    row "L1 load5 32.00 on 16 cores (load1 and load15 low) -> load-timeout after exactly 29 sleep 60 calls, printing load5=32.00 cores=16" $?; fi
  if want L2; then lw l2 '32.00 15.99 32.00' 16
    [[ "$RC" == 0 && "$OUT" == 'RATCHET_READY load-ok load5=15.99 cores=16' && "$SLEEPS_ALL" == 0 ]]
    row "L2 load5 15.99 on 16 cores (load1 and load15 high) -> load-ok at once, 0 sleep calls" $?; fi
  if want L3; then lw l3 '1.00 16.00 1.00' 16
    [[ "$RC" == 0 && "$OUT" == 'RATCHET_READY load-timeout load5=16.00 cores=16' && "$SLEEPS" == 29 && "$SLEEPS_ALL" == 29 ]]
    row "L3 load5 exactly equal to the core count keeps waiting (strict <) -> load-timeout after 29 calls" $?; fi
  if want L4; then lw l4 '1.00 - 1.00' 16
    [[ "$RC" == 0 && "$OUT" == 'RATCHET_READY load-timeout load5=- cores=16' && "$SLEEPS" == 29 && "$SLEEPS_ALL" == 29 ]]
    row "L4 a non-numeric load5 keeps waiting, never load-ok -> load-timeout after 29 calls" $?; fi
  if want L5; then lw l5 '1.00 2.00 1.00' x
    [[ "$RC" == 0 && "$OUT" == 'RATCHET_READY load-timeout load5=2.00 cores=x' && "$SLEEPS" == 29 && "$SLEEPS_ALL" == 29 ]]
    row "L5 a non-numeric core count keeps waiting, never load-ok -> load-timeout after 29 calls" $?; fi
  # PAT-1 (review #14357): the production defaults of the load-wait seams are pinned on the extracted block's first
  # line, since every L row overrides both; the line is matched whole and must occur once.
  if want L6; then mk_row l6
    [[ "$(grep -cxF 'F="${PREPUSH_LANE_LOADAVG_FILE:-/proc/loadavg}"; C="${PREPUSH_LANE_CORES:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null)}"; n=0; V=load-timeout' "$BLK/loadwait.sh")" == 1 ]]
    rc=$?; OUT="$(head -n 1 "$BLK/loadwait.sh")"; row "L6 the load-wait block reads /proc/loadavg and getconf/nproc cores by default (the seams' unset values)" $rc; fi
  # AN-2 (review #14357): the ladder is kept per head. A load-wait timeout records load-timeout:<budget> in bounds; a
  # launch on a head whose bounds carry a mode refuses ladder-spent and keeps the earlier run's files.
  if want L7; then lw l7 '1.00 32.00 1.00' 16; LW_OUT="$OUT"; [[ ! -e "$STATE_DIR/bounds" ]]; NB=$?; mkdir -p "$STATE_DIR"
    echo 3600 > "$STATE_DIR/bounds"; RLF_LOADAVG="$R/loadavg" RLF_CORES=16 RLF_SLEEP_LOG="$R/sleeps" run_block loadwait "$REPO" "$BIN" 60
    T1="$(cat "$STATE_DIR/bounds")"; echo 3600 > "$STATE_DIR/bounds"; printf '1.00 2.00 1.00\n' > "$R/loadavg"
    RLF_LOADAVG="$R/loadavg" RLF_CORES=16 RLF_SLEEP_LOG="$R/sleeps" run_block loadwait "$REPO" "$BIN" 60
    [[ "$NB" == 0 && "$LW_OUT" == 'RATCHET_READY load-timeout load5=32.00 cores=16' && "$T1" == load-timeout:3600 && "$(cat "$STATE_DIR/bounds")" == 3600 \
      && "$OUT" == 'RATCHET_READY load-ok load5=2.00 cores=16' ]]
    row "L7 a load-wait timeout records load-timeout:<budget> in bounds; load-ok leaves bounds alone; no bounds file, nothing written" $?; fi
  if want LS1; then mk_row ls1; mkdir -p "$STATE_DIR"
    echo "launched head=$HEADSHA" > "$STATE_DIR/state"; echo load-timeout:3600 > "$STATE_DIR/bounds"; echo 3 > "$STATE_DIR/rc"
    echo 'RATCHET_LANE verdict=UNMEASURED members=1 timeout=1 seconds=1 merge=ok' > "$STATE_DIR/out"
    run_block launch; LAUNCH_OUT="$OUT"; run_block verdict; VERDICT="$OUT"
    [[ "$LAUNCH_OUT" == 'RATCHET_READY state=refused:ladder-spent' && ! -s "$R/calls" && "$(cat "$STATE_DIR/bounds")" == load-timeout:3600 ]] \
      && [[ -s "$STATE_DIR/out" ]] && grep -qx 'READY_LANE retry spent: leave the PR a draft' <<<"$VERDICT" && ! ok_line
    row "LS1 a launch on a head whose bounds carry a mode (load-timeout:3600) refuses ladder-spent, launches nothing, keeps the files; step 3 says retry spent" $?; fi
  if want LS2; then mk_row ls2; mkdir -p "$STATE_DIR"
    echo "launched head=0000000000000000000000000000000000000000" > "$STATE_DIR/state"; echo load-gated:3600 > "$STATE_DIR/bounds"
    lane_says 'RATCHET_LANE verdict=PASS members=1 red=0 seconds=1 merge=ok' 0; full
    [[ "$(calls)" == 1 && "$(cat "$STATE_DIR/bounds")" == default ]] && ok_line
    row "LS2 a spent ladder on another head does not refuse: a new head starts a new ladder" $?; fi
  # TD2-1 (fix round): a same-head relaunch at default or bare-budget bounds is the retry or the load-gated run; it launches.
  if want LS3; then mk_row ls3; mkdir -p "$STATE_DIR"; lane_says 'RATCHET_LANE verdict=PASS members=1 red=0 seconds=1 merge=ok' 0
    echo "launched head=$HEADSHA" > "$STATE_DIR/state"; echo default > "$STATE_DIR/bounds"; echo 3 > "$STATE_DIR/rc"
    RLF_BUDGET=3600 full; A1="$LAUNCH_OUT"; B1="$(cat "$STATE_DIR/bounds")"
    RLF_MODE=load-gated RLF_BUDGET=3600 full
    [[ "$A1" == "RATCHET_READY state=launched head=$HEADSHA" && "$B1" == 3600 && "$LAUNCH_OUT" == "RATCHET_READY state=launched head=$HEADSHA" \
      && "$(calls)" == 2 && "$(cat "$STATE_DIR/bounds")" == load-gated:3600 ]] && ok_line
    row "LS3 same-head relaunches at bounds default (the retry) and 3600 (the load-gated run) both launch" $?; fi
  # AN-7 (fix round): every non-ok answer of a spent ladder carries the stop line, so no bullet sends the agent back around.
  if want LS4; then mk_row ls4; mkdir -p "$STATE_DIR"
    echo "launched head=$HEADSHA" > "$STATE_DIR/state"; echo 2 > "$STATE_DIR/rc"
    echo 'RATCHET_LANE verdict=ABORT reason=setup-failed red=0 seconds=1' > "$STATE_DIR/out"
    echo default > "$STATE_DIR/bounds"; run_block verdict; V1="$OUT"
    echo load-gated:3600 > "$STATE_DIR/bounds"; run_block verdict; V2="$OUT"
    rm -f "$STATE_DIR/rc" "$STATE_DIR/pid"; run_block verdict; V3="$OUT"
    ! grep -q 'retry spent' <<<"$V1" && grep -qx 'READY_LANE refuse: lane ABORT reason=setup-failed' <<<"$V2" \
      && grep -qx 'READY_LANE retry spent: leave the PR a draft' <<<"$V2" && grep -qx 'READY_LANE retry spent: leave the PR a draft' <<<"$V3" \
      && grep -qx 'READY_LANE refuse: no verdict line (killed or reaped)' <<<"$V3"
    row "LS4 a spent ladder's ABORT and no-verdict answers print the retry-spent stop line; a default-bounds ABORT does not" $?; fi
  # AN-1 (review #14357): the wait cap is read from the launch time the launcher records, never counted in conversation.
  if want W1; then mk_row w1; mkdir -p "$STATE_DIR"; spawn_live
    echo "$LIVE" > "$STATE_DIR/pid"; echo "launched head=$HEADSHA" > "$STATE_DIR/state"; echo 3600 > "$STATE_DIR/bounds"
    echo $(( $(date +%s) - 7300 )) > "$STATE_DIR/at"
    run_block verdict; VERDICT="$OUT"; kill "$LIVE" 2>/dev/null; wait "$LIVE" 2>/dev/null
    grep -qxE "READY_LANE refuse: lane still running pid=$LIVE waited=73[0-9][0-9]s cap=7200s: leave the PR a draft" <<<"$VERDICT" && ! ok_line
    row "W1 a raised-bounds run started 7300 s ago and still running -> cap 7200 s spent, leave the PR a draft" $?; fi
  if want W3; then mk_row w3; mkdir -p "$STATE_DIR"; spawn_live
    echo "$LIVE" > "$STATE_DIR/pid"; echo "launched head=$HEADSHA" > "$STATE_DIR/state"; echo default > "$STATE_DIR/bounds"
    echo $(( $(date +%s) + 600 )) > "$STATE_DIR/at"
    run_block verdict; VERDICT="$OUT"; kill "$LIVE" 2>/dev/null; wait "$LIVE" 2>/dev/null
    grep -qxE "READY_LANE refuse: lane still running pid=$LIVE waited=-[0-9]+s cap=3600s: leave the PR a draft" <<<"$VERDICT"
    row "W3 a start time in the future (negative elapsed) reads as cap spent, never an endless wait" $?; fi
  if want W2; then mk_row w2; lane_says 'RATCHET_LANE verdict=PASS members=1 red=0 seconds=1 merge=ok' 0; LANE_DELAY=30
    RLF_BUDGET=3600 run_block launch; LAUNCH_OUT="$OUT"; LANE_DELAY=""
    "$REAL_TIMEOUT" 10 bash -c 'until [ -s "$1/pid" ] && kill -0 "$(cat "$1/pid")" 2>/dev/null; do sleep 0.1; done' _ "$STATE_DIR"; k=$?
    P2="$(cat "$STATE_DIR/pid" 2>/dev/null)"; RLF_BUDGET=3600 run_block verdict; VERDICT="$OUT"
    [[ "$P2" =~ ^[0-9]+$ ]] && { kill -9 -- -"$P2" 2>/dev/null || kill -9 "$P2" 2>/dev/null; }
    [[ "$k" == 0 && "$(cat "$STATE_DIR/at" 2>/dev/null)" =~ ^[0-9]+$ ]] \
      && grep -qxE "READY_LANE refuse: lane still running pid=$P2 waited=[0-9]+s cap=7200s: wait with step 2's Monitor, then run step 3" <<<"$VERDICT"
    row "W2 the launcher records the start in at; a running raised-bounds run under its cap -> wait again (cap 7200 s)" $?; fi
  # SEC-2: the overloaded-TIMEOUT lookup reads only the lane's own member lines, never an indented tail of a member log.
  if want R34; then mk_row r34
    lane_says $'RATCHET_LANE member=broken tier=fast verdict=RED seconds=2\n    RATCHET_LANE member=broken tier=fast verdict=TIMEOUT seconds=300 load=32.00/16 overloaded=yes\nRATCHET_LANE verdict=RED members=1 red=1 seconds=2 merge=ok' 1
    echo '130 success' > "$R/gh/runlist"
    full; ! ok_line && grep -qx 'READY_LANE branch-red member=broken: fix it on the branch' <<<"$VERDICT" && ! grep -q 'unmeasured' <<<"$VERDICT"
    row "R34 a RED member whose tailed log holds an indented overloaded-TIMEOUT look-alike -> branch-red, not unmeasured" $?; fi
  # ARCH-1: a launch refused beside a running lane keeps that run's state, so step 3 (after the run ends) reads its verdict.
  if want R36; then mk_row r36; mkdir -p "$STATE_DIR"; spawn_live
    echo "$LIVE" > "$STATE_DIR/pid"; echo "launched head=$HEADSHA" > "$STATE_DIR/state"; echo 3600 > "$STATE_DIR/bounds"
    run_block launch; LAUNCH_OUT="$OUT"; kill "$LIVE" 2>/dev/null; wait "$LIVE" 2>/dev/null
    echo 'RATCHET_LANE verdict=PASS members=1 red=0 seconds=1 merge=ok' > "$STATE_DIR/out"; echo 0 > "$STATE_DIR/rc"
    run_block verdict; VERDICT="$OUT"
    grep -qx "RATCHET_READY state=refused:lane-running pid=$LIVE" <<<"$LAUNCH_OUT" && [[ ! -s "$R/calls" ]] \
      && [[ "$(cat "$STATE_DIR/bounds" 2>/dev/null)" == 3600 ]] && ok_line
    row "R36 a launch refused beside a running retry keeps its state and bounds; after it ends, step 3 reads its PASS" $?; fi
  # ARCH-2 / AN-FR1-1: a budget ABORT with a hard-RED member (no retry=load) names the member, like a RED run, no retry.
  if want R37; then mk_row r37
    lane_says $'RATCHET_LANE member=broken tier=fast verdict=RED seconds=2\nRATCHET_LANE verdict=ABORT members=1 red=1 seconds=1810 reason=budget-exceeded' 2
    echo '131 success' > "$R/gh/runlist"
    full; ! ok_line && grep -qx 'READY_LANE refuse: lane ABORT reason=budget-exceeded' <<<"$VERDICT" \
      && grep -qx 'READY_LANE branch-red member=broken: fix it on the branch' <<<"$VERDICT" && ! grep -q 'READY_LANE retry' <<<"$VERDICT"
    row "R37 a budget ABORT with a RED member and no retry=load -> branch-red line for the member, no retry line" $?; fi
  # ---- Guard 3 (plan 2026-12-21, #14462): the ready path reads the lane's main comparison. A branch-tier TIMEOUT line
  # at overloaded=no may end `main=<class>` (its LAST field); members() reads it from $NF of the same LINE as the UL read
  # (one awk pass over the member lines, never a lookup by name: suite basenames repeat across directories). Order:
  # unmeasured (overloaded=yes), red-on-main, main=timeout (host-slow), main=unchecked (unmeasured), main=unavailable
  # (branch-red naming the comparison), then the plain branch-red line (main=pass|red|absent, or no main= field).
  hs_line() { printf 'READY_LANE host-slow member=%s: main also exceeds its bound on this host; not a branch defect' "$1"; }
  HS_SPENT='READY_LANE retry spent: host-slow; leave the PR a draft'
  if want R42; then mk_row r42
    lane_says $'RATCHET_LANE member=hs.test.sh tier=branch verdict=TIMEOUT seconds=699 load=2.18/16 overloaded=no main=timeout\nRATCHET_LANE member=broken tier=fast verdict=RED seconds=2\nRATCHET_LANE verdict=RED members=2 red=2 seconds=701 merge=ok' 1
    echo '140 success' > "$R/gh/runlist"
    full; ! ok_line && grep -qxF "$(hs_line hs.test.sh)" <<<"$VERDICT" \
      && grep -qx 'READY_LANE branch-red member=broken: fix it on the branch' <<<"$VERDICT" \
      && ! grep -q 'branch-red member=hs\.test\.sh\|unmeasured member=hs\|READY_LANE retry' <<<"$VERDICT"
    row "R42 RED with a host-slow member (main=timeout) and a RED member -> one host-slow line, one branch-red line for the RED member, no branch-red for the host-slow one, no retry line" $?; fi
  if want R43; then mk_row r43
    lane_says $'RATCHET_LANE member=uc.test.sh tier=branch verdict=TIMEOUT seconds=699 load=2.18/16 overloaded=no main=unchecked\nRATCHET_LANE member=broken tier=fast verdict=RED seconds=2\nRATCHET_LANE verdict=ABORT members=2 red=2 seconds=1810 reason=budget-exceeded' 2
    echo '141 success' > "$R/gh/runlist"
    full; ! ok_line && grep -qx 'READY_LANE refuse: lane ABORT reason=budget-exceeded' <<<"$VERDICT" \
      && grep -qx 'READY_LANE unmeasured member=uc.test.sh main=unchecked: not measured; it runs again with the branch fix, no retry now' <<<"$VERDICT" \
      && grep -qx 'READY_LANE branch-red member=broken: fix it on the branch' <<<"$VERDICT" \
      && ! grep -q 'host-slow\|branch-red member=uc\.test\.sh\|READY_LANE retry' <<<"$VERDICT"
    row "R43 ABORT red>0 without retry=load, a member ending main=unchecked -> the unmeasured main=unchecked line, no host-slow, no retry line" $?; fi
  if want R44; then mk_row r44
    lane_says $'RATCHET_LANE main-baseline=degraded reason=no-origin-main\nRATCHET_LANE member=ua.test.sh tier=branch verdict=TIMEOUT seconds=699 load=2.18/16 overloaded=no main=unavailable\nRATCHET_LANE verdict=RED members=1 red=1 seconds=699 merge=ok' 1
    echo '142 success' > "$R/gh/runlist"
    full; ! ok_line && grep -qx 'READY_LANE branch-red member=ua.test.sh: fix it on the branch (the main comparison could not run: see the main-baseline=degraded line)' <<<"$VERDICT" \
      && ! grep -qx 'READY_LANE branch-red member=ua.test.sh: fix it on the branch' <<<"$VERDICT" && ! grep -q 'host-slow\|unmeasured' <<<"$VERDICT"
    row "R44 main=unavailable -> the branch-red line naming the comparison that could not run (exact line), no host-slow" $?; fi
  if want R45; then mk_row r45
    lane_says $'RATCHET_LANE member=X tier=branch verdict=TIMEOUT seconds=9 main=timeout overloaded=no\nRATCHET_LANE verdict=RED members=1 red=1 seconds=9 merge=ok' 1
    echo '143 success' > "$R/gh/runlist"
    full; ! ok_line && grep -qx 'READY_LANE branch-red member=X: fix it on the branch' <<<"$VERDICT" && ! grep -q 'host-slow\|unmeasured' <<<"$VERDICT"
    row "R45 a member line whose main=timeout is not its last field -> plain branch-red (the class is read from \$NF only)" $?; fi
  if want R46; then mk_row r46
    lane_says $'RATCHET_LANE member=hs1.test.sh tier=branch verdict=TIMEOUT seconds=699 load=2.18/16 overloaded=no main=timeout\nRATCHET_LANE member=hs2.test.sh tier=branch verdict=TIMEOUT seconds=420 load=2.30/16 overloaded=no main=timeout\nRATCHET_LANE member=broken tier=fast verdict=RED seconds=2\nRATCHET_LANE verdict=RED members=3 red=3 seconds=1121 merge=ok' 1
    echo '144 success' > "$R/gh/runlist"
    full; ! ok_line && grep -qxF "$(hs_line hs1.test.sh)" <<<"$VERDICT" && grep -qxF "$(hs_line hs2.test.sh)" <<<"$VERDICT" \
      && [[ "$(grep -c '^READY_LANE host-slow ' <<<"$VERDICT")" == 2 ]] \
      && grep -qx 'READY_LANE branch-red member=broken: fix it on the branch' <<<"$VERDICT" && ! grep -q 'branch-red member=hs' <<<"$VERDICT"
    row "R46 two host-slow members and one RED -> two host-slow lines, one branch-red line (every member is classified)" $?; fi
  if want R46b; then mk_row r46b
    lane_says $'RATCHET_LANE member=hs.test.sh tier=branch verdict=TIMEOUT seconds=699 load=2.18/16 overloaded=no main=timeout\nRATCHET_LANE verdict=RED members=1 red=1 seconds=699 merge=ok' 1
    echo '145 failure' > "$R/gh/runlist"; printf 'test (1/3)\tRun\t[FAIL] hs.test.sh row 3\n' > "$R/gh/log-145"
    full; ! ok_line && grep -qx 'READY_LANE red-on-main member=hs.test.sh: follow red-on-main-quarantine.md; ready waits for the quarantine or the fix on main' <<<"$VERDICT" \
      && ! grep -q 'host-slow\|branch-red' <<<"$VERDICT"
    row "R46b a main=timeout member also named in main's failed CI run log -> red-on-main line, no host-slow line (red-on-main keeps precedence)" $?; fi
  if want R47; then mk_row r47
    lane_says $'RATCHET_LANE member=bo.test.sh tier=branch verdict=TIMEOUT seconds=699 load=2.18/16 overloaded=no main=pass\nRATCHET_LANE verdict=RED members=1 red=1 seconds=699 merge=ok' 1
    echo '146 success' > "$R/gh/runlist"
    full; ! ok_line && grep -qx 'READY_LANE branch-red member=bo.test.sh: fix it on the branch' <<<"$VERDICT" && ! grep -q 'host-slow\|unmeasured\|READY_LANE retry' <<<"$VERDICT"
    row "R47 main=pass (a branch-only slowdown) -> plain branch-red, no host-slow, no retry line" $?; fi
  # R48: every prose bullet that lists READY_LANE line kinds names the new lines (Phase 5.3); the old wording is gone.
  if want R48; then R="$WORK/row-r48"; mkdir -p "$R"
    RELY="$REPO_ROOT/plugins/soleur/skills/ship/references/rely-on-ci-reply.md"; miss=""
    for ph in \
      'followed by `branch-red`, `host-slow`, `red-on-main` or `unmeasured member=` lines' \
      'a `host_slow=<n>` field means a measured branch member also timed out on `origin/main` under the same bound on this host' \
      'its one retry runs that member under 3x its CI time' \
      'ends with `READY_LANE retry spent: host-slow; leave the PR a draft`' \
      'An `unmeasured member=<m> load=…` or `… main=unchecked` line under a RED or ABORT verdict asks for no retry' \
      '(a member that went RED, or a TIMEOUT whose member line says `overloaded=no` or carries no `load=`, unless it ends `main=timeout` or `main=unchecked`)' \
      'Each `host-slow member=<m>` line (the member line ends `main=timeout`)' \
      'The `main=unavailable` variant of the branch-red line'; do
      grep -qF -- "$ph" "$DOC" || miss="$miss | doc: $ph"
    done
    grep -qF -- 'or a host-slow measured member' "$RELY" || miss="$miss | rely-on-ci-reply.md: or a host-slow measured member"
    for gone in \
      'An `unmeasured member=<m> load=<x>/<n>` line under a RED verdict asks for no retry' \
      'or carries no `load=`) is this branch'"'"'s defect'; do
      grep -qF -- "$gone" "$DOC" && miss="$miss | stale: $gone"
    done
    OUT="missing or stale:${miss:- none}"; [[ -z "$miss" ]]
    row "R48 the prose names the host-slow, main=unchecked and main=unavailable lines and the host-slow stop line; the old wording is gone" $?; fi
  # R49: producer/consumer parity. The lane's ONE emitter of the class field (`main=$_mc`, outside comments) and the
  # verdict block's ONE read (`$NF ~ /^main=/` with `substr($NF, 6)`) name the same token, and the offset skips it.
  if want R49; then R="$WORK/row-r49"; mkdir -p "$R"
    LE="$(grep -v '^[[:space:]]*#' "$LANE_SRC" | grep -E '[A-Za-z_]+=\$_mc([^A-Za-z0-9_]|$)')"
    VR="$(grep -F '$NF ~ /^' "$BLK/verdict.sh" | grep -F 'substr($NF, ')"
    LT="$(grep -oE '[A-Za-z_]+=\$_mc' <<<"$LE" | sed 's/\$_mc$//')"
    VT="$(grep -oE '\$NF ~ /\^[A-Za-z_]+=/' <<<"$VR" | sed -E 's/^.*\^//; s#/$##')"
    OFF="$(grep -oE 'substr\(\$NF, [0-9]+\)' <<<"$VR" | grep -oE '[0-9]+')"
    OUT="lane emitters: $(grep -c . <<<"$LE") token=[$LT] / verdict reads: $(grep -c . <<<"$VR") token=[$VT] substr=[$OFF]"
    [[ "$(grep -c . <<<"$LE")" == 1 && "$(grep -c . <<<"$VR")" == 1 && "$LT" == main= && "$VT" == main= && "$OFF" == $(( ${#VT} + 1 )) ]] \
      && grep -qF 'main=$_mc' <<<"$LE" && grep -qF '$NF ~ /^main=/' <<<"$VR" && grep -qF 'substr($NF, 6)' <<<"$VR"
    row "R49 the lane's single main=\$_mc emitter and the verdict block's \$NF ~ /^main=/ read with substr(\$NF, 6) name one token" $?; fi
  # R50 (ruling T5): a raised-bounds UNMEASURED whose soft members are all host-slow (timeout=0 host_slow>0) spends the
  # ladder: the host-slow stop line, bounds host-slow:<budget> (so the launcher refuses ladder-spent), idempotent on a
  # re-read. A default-bounds run with the same verdict gets the retry line; timeout=1 host_slow=1 keeps the load wait.
  if want R50; then r50=0; d50=""
    UM_HS=$'RATCHET_LANE member=hs.test.sh tier=branch verdict=TIMEOUT seconds=1398 load=2.18/16 overloaded=no main=timeout\nRATCHET_LANE verdict=UNMEASURED members=1 timeout=0 host_slow=1 seconds=1400 merge=ok hint=\'see the verdict block\''
    mk_row r50a; lane_says "$UM_HS" 3
    RLF_BUDGET=3600 full; B1="$(cat "$STATE_DIR/bounds" 2>/dev/null)"; V1="$VERDICT"
    run_block verdict; V1b="$OUT"; B1b="$(cat "$STATE_DIR/bounds" 2>/dev/null)"
    run_block launch; L1="$OUT"
    { ! ok_line && [[ ! -e "$STATE_DIR/verdict" && "$B1" == host-slow:3600 && "$B1b" == host-slow:3600 && "$(calls)" == 1 ]] \
      && grep -qx 'READY_LANE refuse: RATCHET_LANE verdict=UNMEASURED members=1 timeout=0 host_slow=1 seconds=1400 merge=ok' <<<"$V1" \
      && grep -qxF "$HS_SPENT" <<<"$V1" && grep -qxF "$HS_SPENT" <<<"$V1b" && ! grep -q 'READY_LANE retry:\|READY_LANE load-wait' <<<"$V1$V1b" \
      && [[ "$L1" == 'RATCHET_READY state=refused:ladder-spent' ]]; } || { r50=1; d50="$d50 | raised timeout=0: bounds=$B1/$B1b launch=$L1 verdict=$V1"; }
    mk_row r50b; lane_says "$UM_HS" 3
    full; B2="$(cat "$STATE_DIR/bounds" 2>/dev/null)"; V2="$VERDICT"
    { [[ "$B2" == default ]] && grep -qxF "$RETRY_LINE" <<<"$V2" && ! grep -q 'retry spent\|load-wait' <<<"$V2"; } || { r50=1; d50="$d50 | default: bounds=$B2 verdict=$V2"; }
    mk_row r50c
    lane_says $'RATCHET_LANE member=hs.test.sh tier=branch verdict=TIMEOUT seconds=1398 load=2.18/16 overloaded=no main=timeout\nRATCHET_LANE member=slow tier=conditional verdict=TIMEOUT seconds=1800 load=32.00/16 overloaded=yes\nRATCHET_LANE verdict=UNMEASURED members=2 timeout=1 host_slow=1 seconds=3200 merge=ok' 3
    RLF_BUDGET=3600 full; B3="$(cat "$STATE_DIR/bounds" 2>/dev/null)"; V3="$VERDICT"
    { [[ "$B3" == 3600 ]] && grep -qxF "$LOADWAIT_LINE" <<<"$V3" && ! grep -q 'retry spent\|READY_LANE retry:' <<<"$V3"; } || { r50=1; d50="$d50 | raised timeout=1: bounds=$B3 verdict=$V3"; }
    OUT="${d50:- all three shapes held}"; [[ "$r50" == 0 ]]
    row "R50 T5: raised bounds + timeout=0 host_slow=1 -> the host-slow stop line, bounds host-slow:3600, ladder-spent on relaunch; default bounds -> the retry line; timeout=1 host_slow=1 -> the load-wait line" $?; fi
  # R51/R51b (review round 1, SEC-1/S1): two member lines share a name (suites in two directories with one basename).
  # Each LINE is classified from its own fields, so a host-slow line never relabels the other line's RED, in either order.
  BR_MAIN='READY_LANE branch-red member=main.test: fix it on the branch'
  if want R51; then mk_row r51
    lane_says $'RATCHET_LANE member=main.test tier=branch verdict=TIMEOUT seconds=699 load=2.18/16 overloaded=no main=timeout\nRATCHET_LANE member=main.test tier=branch verdict=RED seconds=2\nRATCHET_LANE verdict=RED members=2 red=2 seconds=701 merge=ok' 1
    echo '147 success' > "$R/gh/runlist"
    full; ! ok_line && [[ "$(grep -cxF "$(hs_line main.test)" <<<"$VERDICT")" == 1 && "$(grep -cxF "$BR_MAIN" <<<"$VERDICT")" == 1 ]] \
      && [[ "$(grep -c '^READY_LANE \(host-slow\|branch-red\|unmeasured\|red-on-main\) ' <<<"$VERDICT")" == 2 ]]
    row "R51 a main=timeout TIMEOUT line, then a RED line with the same member name -> one host-slow line AND one branch-red line" $?; fi
  if want R51b; then mk_row r51b
    lane_says $'RATCHET_LANE member=main.test tier=branch verdict=RED seconds=2\nRATCHET_LANE member=main.test tier=branch verdict=TIMEOUT seconds=699 load=2.18/16 overloaded=no main=timeout\nRATCHET_LANE verdict=RED members=2 red=2 seconds=701 merge=ok' 1
    echo '148 success' > "$R/gh/runlist"
    full; ! ok_line && [[ "$(grep -cxF "$(hs_line main.test)" <<<"$VERDICT")" == 1 && "$(grep -cxF "$BR_MAIN" <<<"$VERDICT")" == 1 ]] \
      && [[ "$(grep -c '^READY_LANE \(host-slow\|branch-red\|unmeasured\|red-on-main\) ' <<<"$VERDICT")" == 2 ]]
    row "R51b the same two lines in the reverse order -> one branch-red line AND one host-slow line" $?; fi
  # R52 (review round 1, TD-2): the hard classes main=red and main=absent print the plain branch-red line, never host-slow.
  if want R52; then mk_row r52
    lane_says $'RATCHET_LANE member=mr.test tier=branch verdict=TIMEOUT seconds=699 load=2.18/16 overloaded=no main=red\nRATCHET_LANE member=ma.test tier=branch verdict=TIMEOUT seconds=699 load=2.18/16 overloaded=no main=absent\nRATCHET_LANE verdict=RED members=2 red=2 seconds=1398 merge=ok' 1
    echo '149 success' > "$R/gh/runlist"
    full; ! ok_line && grep -qx 'READY_LANE branch-red member=mr.test: fix it on the branch' <<<"$VERDICT" \
      && grep -qx 'READY_LANE branch-red member=ma.test: fix it on the branch' <<<"$VERDICT" \
      && ! grep -q 'host-slow\|unmeasured\|READY_LANE retry' <<<"$VERDICT"
    row "R52 TIMEOUT main=red and TIMEOUT main=absent -> two plain branch-red lines, no host-slow line" $?; fi
  # PAT-7, extended by Guard 3 row 9: every copy of the three retry bounds names one value set - the lane's default
  # UNMEASURED hint, the verdict block's `READY_LANE retry:` line and its `READY_LANE load-wait:` line - and no other doc
  # line names a partial or different copy (the prose does not restate the values).
  if want R35; then
    bset() { grep -oE 'PREPUSH_LANE_[A-Z_]+=[0-9]+' | sort | tr '\n' ' '; }
    # Each side anchored to the one code line that carries it (PAT7-FR2): a comment or prose copy never answers.
    LL="$(grep -E '^[[:space:]]*verdict_out "UNMEASURED .*host overloaded at the timeout' "$REPO_ROOT/scripts/pre-push-ratchet-lane.sh")"
    DL="$(grep -E '^[[:space:]]*RETRY="READY_LANE retry:' "$BLK/verdict.sh")"
    WL3="$(grep -E '^[[:space:]]*RETRY="READY_LANE load-wait:' "$BLK/verdict.sh")"
    LB="$(bset <<<"$LL")"; DB="$(bset <<<"$DL")"; WB="$(bset <<<"$WL3")"; odd=0
    while IFS= read -r dl; do [[ "$(bset <<<"$dl")" == "$LB" ]] || odd=$((odd + 1)); done < <(grep -E 'PREPUSH_LANE_[A-Z_]+=[0-9]' "$DOC")
    OUT="lane: $LB / retry: $DB / load-wait: $WB / doc lines with another set: $odd"
    [[ "$(grep -c . <<<"$LL")" == 1 && "$(grep -c . <<<"$DL")" == 1 && "$(grep -c . <<<"$WL3")" == 1 && -n "$LB" && "$LB" == "$DB" && "$LB" == "$WB" && "$odd" == 0 ]] \
      && (( $(wc -w <<<"$DB") == 3 )) && ! grep -qF 'PREPUSH_LANE_BUDGET=3600` at its top' "$DOC"
    row "R35 every copy of the retry bounds (lane hint, retry line, load-wait line) names one value set; no other doc line restates them" $?; fi
  # ---- Guard 1 (plan 2026-12-11 keyward slice-B retro): the repo-scanning ready guards read the checkout being readied.
  # The `ready-repo-guards` block must invoke scripts/ready-repo-scanning-guards.sh by its top-level path, never a suite
  # under ${CLAUDE_PLUGIN_ROOT}; the wrapper's argv must equal CI's registration and the lane member's; run from a
  # scratch repo with a decoy plugin root, every guard must scan the scratch tree.
  GUARD_RE='ready-repo-scanning-guards\.sh|fixture-relative-assert|fixture-env-adoption|lint-ratchet\.py'
  WRAP_LINE_RE='^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*bash[[:space:]]+"\$\(git rev-parse --show-toplevel\)/scripts/ready-repo-scanning-guards\.sh"[[:space:]]*(#.*)?$'
  noncomment() { grep -v '^[[:space:]]*#' "$1" || true; }
  # mk_guard_repo <dir> [nostubs]: a scratch repo holding a copy of $WRAPPER and three stub guards at CI's paths; each
  # stub prints SCANNED=<the repo root it derives from its own path> and goes red when <root>/red.<name> exists.
  mk_guard_repo() {
    local g="$1"
    assert_fixture_dir "$g"
    mkdir -p "$g/scripts" "$g/hooks" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$g/hooks/pre-commit"; chmod +x "$g/hooks/pre-commit"
    git -C "$g" init -q -b feat && git -C "$g" config core.hooksPath "$g/hooks" || return 1
    cp "$WRAPPER" "$g/scripts/ready-repo-scanning-guards.sh" || return 1
    if [[ "${2:-}" != nostubs ]]; then
      mkdir -p "$g/plugins/soleur/test" "$g/plugins/soleur/scripts" || return 1
      local n
      for n in fixture-relative-assert fixture-env-adoption; do
        printf '#!/usr/bin/env bash\nr="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd -P)"\necho "SCANNED=$r name=%s"\n[ -f "$r/red.%s" ] && exit 1\nexit 0\n' "$n" "$n" \
          > "$g/plugins/soleur/test/$n.test.sh"
      done
      printf 'import os, sys\nr = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))\nprint("SCANNED=" + r + " name=ruff")\nsys.exit(1 if os.path.exists(os.path.join(r, "red.ruff")) else 0)\n' \
        > "$g/plugins/soleur/scripts/lint-ratchet.py"
    fi
    git -C "$g" add -A && git -C "$g" commit -q -m base || return 1
  }
  # mk_decoy_root <dir>: a plugin root whose look-alike guards print SCANNED=DECOY.
  mk_decoy_root() {
    assert_fixture_dir "$1"
    mkdir -p "$1/test" "$1/scripts" || return 1
    printf '#!/usr/bin/env bash\necho "SCANNED=DECOY"\n' > "$1/test/fixture-relative-assert.test.sh"
    cp "$1/test/fixture-relative-assert.test.sh" "$1/test/fixture-env-adoption.test.sh"
    printf 'print("SCANNED=DECOY")\n' > "$1/scripts/lint-ratchet.py"
  }
  scanned_ok() {  # <out> <root>: exactly one SCANNED=<root> line per guard (fra, fea, ruff), and no DECOY
    local n
    for n in fixture-relative-assert fixture-env-adoption ruff; do
      [[ "$(grep -cxF "SCANNED=$2 name=$n" <<<"$1")" == 1 ]] || return 1
    done
    ! grep -q 'SCANNED=DECOY' <<<"$1"
  }
  # enum_argvs: every SUITE_COMMAND argv (fields 3..N, space-joined) the real runner registers, in every group.
  enum_argvs() {
    local grp e
    for grp in scripts bun webplat infra scripts-heavy; do
      e="$(cd "$REPO_ROOT" && env -u SCRIPTS_SHARD -u TEST_GROUP SOLEUR_TEST_FORCE_ALL=1 "$REAL_TIMEOUT" 120 bash scripts/test-all.sh --enumerate-commands "$grp" 2>/dev/null)" \
        || { echo "ENUM_FAILED group=$grp"; return 1; }
      awk -F'\t' '$1 == "SUITE_COMMAND" { s = $3; for (i = 4; i <= NF; i++) s = s " " $i; print s }' <<<"$e"
    done
  }
  CENSUS_LINE_RE='^[[:space:]]*\(cd[[:space:]]+"\$\(git rev-parse --show-toplevel\)"[[:space:]]+&&[[:space:]]+\{[[:space:]]+\[[[:space:]]+![[:space:]]+-f[[:space:]]+plugins/soleur/test/harness-parity-tree\.test\.ts[[:space:]]+\][[:space:]]+\|\|[[:space:]]+bun[[:space:]]+test[[:space:]]+plugins/soleur/test/harness-parity-tree\.test\.ts;[[:space:]]+\}\)[[:space:]]*(#.*)?$'
  if want G-A1; then R="$WORK/row-ga1"; mkdir -p "$R"
    noncomment "$BLK/guards.sh" > "$R/nc"
    grep -vE "$CENSUS_LINE_RE" "$R/nc" > "$R/nc-no-census" || true
    n="$(grep -c 'ready-repo-scanning-guards\.sh' "$R/nc")"
    [[ "$n" == 1 ]] && grep -qE "$WRAP_LINE_RE" < <(grep -E 'ready-repo-scanning-guards\.sh' "$R/nc") \
      && ! grep -qF -e '${CLAUDE_PLUGIN_ROOT}/test/' -e '${CLAUDE_PLUGIN_ROOT}/scripts/lint-ratchet.py' "$BLK/guards.sh" \
      && ! grep -qF 'plugins/soleur/test/' "$R/nc-no-census"
    rc=$?; OUT="$(cat "$BLK/guards.sh")"; row "G-A1 the guards block runs the wrapper by its top-level path, once, on a non-comment line; no repo-scanning suite under the plugin root" $rc; fi
  if want G-A2; then R="$WORK/row-ga2"; mkdir -p "$R"
    noncomment "$BLK/guards.sh" > "$R/nc"
    n="$(grep -c 'harness-parity-tree\.test\.ts' "$R/nc")"
    [[ "$n" == 1 ]] && grep -qE "$CENSUS_LINE_RE" < <(grep -F 'harness-parity-tree.test.ts' "$R/nc")
    rc=$?; OUT="$(cat "$BLK/guards.sh")"; row "G-A2 the guards block runs plugins/soleur/test/harness-parity-tree.test.ts from git rev-parse --show-toplevel with an absent guard, once, on a non-comment line" $rc; fi
  LIST_TESTS_LINE_RE='^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*bash[[:space:]]+"\$\(git rev-parse --show-toplevel\)/scripts/run-list-tests\.sh"[[:space:]]*(#.*)?$'
  if want G-A3; then R="$WORK/row-ga3"; mkdir -p "$R"
    noncomment "$BLK/guards.sh" > "$R/nc"
    n="$(grep -c 'run-list-tests\.sh' "$R/nc")"
    [[ "$n" == 1 ]] && grep -qE "$LIST_TESTS_LINE_RE" < <(grep -F 'run-list-tests.sh' "$R/nc") \
      && ! grep -qF 'test/repo-wide-containment.test.ts' "$R/nc" \
      && grep -qF 'test/plugin-root-anchoring.test.ts' "$R/nc"
    rc=$?; OUT="$(cat "$BLK/guards.sh")"; row "G-A3 the guards block runs scripts/run-list-tests.sh by its top-level path, once, on a non-comment line, and narrows the vitest line to plugin-root-anchoring.test.ts" $rc; fi
  if want G-D1; then R="$WORK/row-gd1"; mkdir -p "$R"
    python3 -I - "$DOC" "$R/doc-nc" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
s = re.sub(r"<!--.*?-->", "", s, flags=re.S)
open(sys.argv[2], "w").write(s)
PY
    pre_bullet="$(awk '/^## Before `gh pr ready`:/{on=1} /^### Last guard:/{on=0} on && /Read every red job on the draft run/{print}' "$R/doc-nc")"
    pre_step1="$(awk '/^### Last guard:/{on=1} /^1\. Launch, one Bash call:/{on=0} on{print}' "$R/doc-nc")"
    pre_sents="$(python3 -I - "$pre_bullet" <<'PY'
import re, sys
line = re.sub(r"^\s*-\s+", "", sys.argv[1]).strip()
for s in re.split(r"(?<=[.!?])\s+", line):
    s = s.strip()
    if s:
        print(s)
PY
)"
    WANT_DRAFT_S1='Read every red job on the draft run other than `test`, from every `ci.y''ml` `pull_request` run of the exact head you ready (`gh run list --commit "$(git rev-parse HEAD)" --workflow ci.y''ml --event pull_request`), and only after that run has ended (`status` = `completed`).'
    WANT_DRAFT_S2='Pending jobs are unread, not passed.'
    [[ "$(grep -c . <<<"$pre_bullet")" == 1 ]] \
      && grep -qF -- '--commit "$(git rev-parse HEAD)"' <<<"$pre_bullet" \
      && grep -qF -- 'other than `test`' <<<"$pre_bullet" \
      && grep -qF -- '--workflow ci.y''ml' <<<"$pre_bullet" \
      && [[ "$(grep -cxF "$WANT_DRAFT_S1" <<<"$pre_sents")" == 1 ]] \
      && [[ "$(grep -cxF "$WANT_DRAFT_S2" <<<"$pre_sents")" == 1 ]] \
      && grep -qxF 'Before every launch, apply the draft-run rule above.' <<<"$pre_step1"
    rc=$?; OUT="bullet: $pre_bullet"$'\n'"pre-step1: $pre_step1"
    row "G-D1 pre-ready bullet requires reading the draft CI run only after that run has ended (not pending) and step 1 is preceded by the draft-run pointer" $rc; fi
  if want G-W1; then
    first="$(grep -m1 '[^[:space:]]' "$BLK/guards.sh")"
    ! grep -q '^[^[:space:]]' "$BLK/guards.sh" && ! grep -qF 'git diff --quiet origin/main...HEAD' "$BLK/guards.sh" \
      && [[ "${first#"${first%%[![:space:]]*}"}" != 'OUT=$(mktemp)'* ]]
    rc=$?; OUT="$(cat "$BLK/guards.sh")"; row "G-W1 the guards block is indented, holds no git diff --quiet origin/main...HEAD and does not open with OUT=\$(mktemp) (R11/W16t untouched)" $rc; fi
  if want G-P1; then R="$WORK/row-gp1"; mkdir -p "$R"
    ROWS="$(bash "$WRAPPER" --print-rows 2>&1)"; prc=$?
    enum_argvs > "$R/enum"; erc=$?; ok=1; k=0
    [[ "$prc" == 0 && "$erc" == 0 && -n "$ROWS" ]] && grep -q '[^[:space:]]' "$R/enum" || ok=0
    while IFS='|' read -r gn ga; do
      [[ -n "$gn" ]] || continue; k=$((k + 1))
      grep -qxF -- "$ga" "$R/enum" || { ok=0; echo "  no CI registration runs: $ga"; }
    done <<<"$ROWS"
    OUT="$ROWS"; (( ok == 1 && k >= 1 )); row "G-P1 every wrapper row's argv is a CI registration (test-all.sh --enumerate-commands, every group)" $?; fi
  if want G-P2; then
    ROWS="$(bash "$WRAPPER" --print-rows 2>&1)"; prc=$?
    MEMB="$(cd "$REPO_ROOT" && env -u SCRIPTS_SHARD -u TEST_GROUP "$REAL_TIMEOUT" 120 bash scripts/pre-push-ratchet-lane.sh --print-members 2>&1)"; mrc=$?
    ok=1; k=0
    [[ "$prc" == 0 && "$mrc" == 0 ]] || ok=0
    while IFS='|' read -r gn ga; do
      [[ -n "$gn" ]] || continue
      la="$(awk -F'|' -v n="$gn" '$1 == n { print $3 }' <<<"$MEMB")"
      [[ -n "$la" ]] || continue
      k=$((k + 1)); [[ "$la" == "$ga" ]] || { ok=0; echo "  $gn: wrapper '$ga' != lane '$la'"; }
    done <<<"$ROWS"
    OUT="$ROWS"; (( ok == 1 && k >= 1 )); row "G-P2 a wrapper row that is also a lane member has the lane member's argv byte for byte" $?; fi
  if want G-B1; then R="$WORK/row-gb1"; G="$R/scratch"; mkdir -p "$R"
    mk_guard_repo "$G" && mk_decoy_root "$R/decoy" || fail "G-B1 fixture build"
    GP="$(cd -P "$G" && pwd -P)"
    noncomment "$BLK/guards.sh" | grep -E "$GUARD_RE" > "$R/lines.sh"
    OUT="$(cd "$G" && CLAUDE_PLUGIN_ROOT="$R/decoy" bash "$R/lines.sh" 2>&1)"; RC=$?
    ctl="$(bash "$R/decoy/test/fixture-relative-assert.test.sh")"
    [[ "$RC" == 0 && "$ctl" == SCANNED=DECOY ]] && scanned_ok "$OUT" "$GP"
    row "G-B1 the block's guard lines, run in a scratch repo under a decoy plugin root, scan the scratch tree (3 SCANNED=<scratch>, 0 DECOY)" $?; fi
  if want G-B2; then R="$WORK/row-gb2"; G="$R/scratch"; mkdir -p "$R"
    mk_guard_repo "$G" nostubs || fail "G-B2 fixture build"; GP="$(cd -P "$G" && pwd -P)"
    OUT="$(cd "$G" && bash scripts/ready-repo-scanning-guards.sh 2>&1)"; RC=$?
    [[ "$RC" == 0 ]] && grep -qx "READY_REPO_GUARDS verdict=SKIP reason=absent tree=$GP" <<<"$OUT" && ! grep -q 'SCANNED=' <<<"$OUT"
    row "G-B2 no plugins/soleur/test/ in the tree -> verdict=SKIP reason=absent, rc 0" $?; fi
  if want G-B3; then R="$WORK/row-gb3"; G="$R/scratch"; mkdir -p "$R"
    mk_guard_repo "$G" || fail "G-B3 fixture build"; GP="$(cd -P "$G" && pwd -P)"; touch "$G/red.fixture-relative-assert"
    OUT="$(cd "$G" && bash scripts/ready-repo-scanning-guards.sh 2>&1)"; RC=$?
    [[ "$RC" == 1 ]] && grep -qx 'READY_REPO_GUARD name=fixture-relative-assert verdict=RED rc=1' <<<"$OUT" \
      && grep -qx 'READY_REPO_GUARD name=fixture-env-adoption verdict=PASS rc=0' <<<"$OUT" \
      && grep -qx 'READY_REPO_GUARD name=lint-ratchet-ruff verdict=PASS rc=0' <<<"$OUT" \
      && grep -qx "READY_REPO_GUARDS verdict=RED ran=3 tree=$GP" <<<"$OUT"
    row "G-B3 the first guard red -> rc 1, the second and third still run, terminal verdict=RED ran=3" $?; fi
  if want G-B4; then R="$WORK/row-gb4"; G="$R/scratch"; mkdir -p "$R"
    mk_guard_repo "$G" || fail "G-B4 fixture build"
    python3 -I - "$G/scripts/ready-repo-scanning-guards.sh" <<'PY'
import re, sys
p = sys.argv[1]; s = open(p).read()
t = re.sub(r"(# __READY_GUARDS_BEGIN__\n).*?(# __READY_GUARDS_END__)", r'\1READY_GUARDS=(\n  "a-row-with-no-separator"\n)\n\2', s, flags=re.S)
if t == s: sys.exit(7)
open(p, "w").write(t)
PY
    mrc=$?; OUT="$(cd "$G" && bash scripts/ready-repo-scanning-guards.sh 2>&1)"; RC=$?
    [[ "$mrc" == 0 && "$RC" == 2 ]] && grep -q '^READY_REPO_GUARDS verdict=RED ran=0 ' <<<"$OUT"
    row "G-B4 a non-empty table that parses to zero rows -> rc 2, ran=0 (vacuity)" $?; fi
  if want G-B5; then R="$WORK/row-gb5"; G="$R/scratch"; D="$R/decoy-cwd"; mkdir -p "$R"
    mk_guard_repo "$G" && mk_guard_repo "$D" nostubs || fail "G-B5 fixture build"; GP="$(cd -P "$G" && pwd -P)"
    OUT="$(cd "$D" && bash "$G/scripts/ready-repo-scanning-guards.sh" 2>&1)"; RC=$?
    [[ "$RC" == 0 ]] && scanned_ok "$OUT" "$GP" && grep -qx "READY_REPO_GUARDS verdict=PASS ran=3 tree=$GP" <<<"$OUT"
    row "G-B5 the wrapper run by absolute path from another repo's cwd scans its own tree, not the caller's" $?; fi
  # G-B6: an argv outside the allowlist is refused before ANY row runs. The offender is the SECOND row (a safe row
  # first), in two spellings a metacharacter denylist let through (`;` and `||`), so a check that only reads the
  # first row, or the old ' " $ * ? \ denylist, stays green on neither.
  if want G-B6; then R="$WORK/row-gb6"; ok=1; k6=0
    for form in 'bash plugins/soleur/test/fixture-env-adoption.test.sh; true' 'bash plugins/soleur/test/fixture-env-adoption.test.sh || true' \
                'READY_X=1 bash plugins/soleur/test/fixture-env-adoption.test.sh'; do
      G="$R/scratch-$((++k6))"; mkdir -p "$R"; mk_guard_repo "$G" || { fail "G-B6 fixture build"; ok=0; break; }; GP="$(cd -P "$G" && pwd -P)"
      python3 -I - "$G/scripts/ready-repo-scanning-guards.sh" "$form" <<'PY'
import re, sys
p, form = sys.argv[1:3]; s = open(p).read()
t = re.sub(r"(# __READY_GUARDS_BEGIN__\n).*?(# __READY_GUARDS_END__)", lambda m: m.group(1) + 'READY_GUARDS=(\n  "fixture-relative-assert|bash plugins/soleur/test/fixture-relative-assert.test.sh"\n  "unsafe|' + form + '"\n)\n' + m.group(2), s, flags=re.S)
if t == s: sys.exit(7)
open(p, "w").write(t)
PY
      mrc=$?; OUT="$(cd "$G" && bash scripts/ready-repo-scanning-guards.sh 2>&1)"; RC=$?
      [[ "$mrc" == 0 && "$RC" == 2 ]] && grep -qx "READY_REPO_GUARDS verdict=RED ran=0 tree=$GP reason=argv-unsafe row=unsafe" <<<"$OUT" \
        && ! grep -q -e '^READY_REPO_GUARD ' -e 'SCANNED=' <<<"$OUT" || { ok=0; break; }
    done
    (( ok == 1 )); row "G-B6 a second row whose argv carries ; or || or a leading NAME=value -> rc 2, reason=argv-unsafe row=unsafe, ran=0, nothing ran" $?; fi
fi

# ---------------------------------------------------------------------------------------------------------------------
# Guard 4 mutation matrix (driver run only): each mutant doc runs ONE row and must go RED on it; row 6 deletes the
# markers and must FAIL extraction, never skip.
# ---------------------------------------------------------------------------------------------------------------------
if [[ -z "$ONLY" && -z "${RLF_DOC:-}" && -z "${RLF_WRAPPER:-}" ]]; then
  MUT="$WORK/mut"; mkdir -p "$MUT"
  mrow() {  # <n> <row> <desc> <python expression over s>
    local n="$1" target="$2" desc="$3" expr="$4" m="$MUT/m$1.md" out rc=0 lbl
    cp "$DOC" "$m" || { fail "G4-$n: copy failed"; return; }
    if ! python3 -I - "$m" "$expr" <<'PY'
import sys
p, expr = sys.argv[1:3]
s = open(p).read(); orig = s
env = {"s": s}; exec("s = " + expr, {}, env); s = env["s"]
if s == orig: sys.exit(7)
open(p, "w").write(s)
PY
    then fail "G4-$n ($desc): the mutation did not land (the expression no longer matches the doc)"; return; fi
    out="$(RLF_DOC="$m" RLF_ONLY="$target" bash "${BASH_SOURCE[0]}" 2>&1)" || rc=$?
    lbl="$target "; [[ "$target" == extraction ]] && lbl="extraction:"
    if (( rc != 0 )) && grep -q "^\[FAIL\] $lbl" <<<"$out"; then pass "G4-$n ($desc): RED on $target"
    else fail "G4-$n ($desc): survived or failed elsewhere (rc=$rc), want [FAIL] $target"; dump "$(grep -E '^\[(FAIL|pass)\]' <<<"$out" | head -6)"; fi
  }
  mrow 1 R07 "match the first verdict line instead of the last" \
    's.replace("grep '"'"'^RATCHET_LANE verdict='"'"' \"$D/out\" | tail -n 1", "grep -m1 '"'"'^RATCHET_LANE verdict='"'"' \"$D/out\"")'
  mrow 2 R01 "require the exact line RATCHET_LANE verdict=PASS" \
    's.replace("\"RATCHET_LANE verdict=PASS\"|\"RATCHET_LANE verdict=PASS \"*)", "\"RATCHET_LANE verdict=PASS\")")'
  mrow 3 R08 "ignore rc" 's.replace("if [ \"$RC\" != 0 ]; then", "if false; then")'
  mrow 4 R14 "run the lane before the HEAD check" \
    's.replace("if [ -z \"$R\" ]; then", "bash \"$LANE\" >/dev/null 2>&1; if [ -z \"$R\" ]; then", 1)'
  mrow 5 R06 "treat a missing verdict line as pass" 's.replace("echo \"READY_LANE refuse: no verdict line (rc=$RC)\"", "echo \"READY_LANE ok\"")'
  mrow 6 extraction "delete the markers" 's.replace("<!-- ready-ratchet-lane-", "<!-- deleted-")'
  mrow 7 R17 "resolve the lane path relative to the cwd" \
    's.replace("LANE=\"$(git rev-parse --show-toplevel)/scripts/pre-push-ratchet-lane.sh\"", "LANE=\"scripts/pre-push-ratchet-lane.sh\"")'
  mrow 8 R12 "treat a missing rc file as pass" 's.replace("echo \"READY_LANE refuse: no verdict line (killed or reaped)\"", "echo \"READY_LANE ok\"")'
  mrow 9 R13 "launcher does not clear an earlier head's rc file" 's.replace("rm -f \"$D/state\" \"$D/out\" \"$D/rc\" \"$D/rc.tmp\"", "rm -f \"$D/state\"")'
  mrow 10 R13 "verdict block skips the recorded-head check" 's.replace("\"launched head=$H\")", "launched*)")'
  mrow 11 R16 "wait only for the rc file and the pid (ignore the state file)" \
    's.replace(" || ! grep -q '"'"'^launched'"'"' \"$D/state\" 2>/dev/null || {", " || {")'
  mrow 12 R09 "accept ABORT" 's.replace("\"RATCHET_LANE verdict=ABORT\"*) echo \"READY_LANE refuse: lane ABORT", "\"RATCHET_LANE verdict=ABORT\"*) echo \"READY_LANE ok; lane ABORT")'
  mrow 13 R10 "skip main's CI check on RED" 's.replace("LOG=\"$(gh run view \"${MAIN%% *}\" --log-failed 2>/dev/null)\"", ":")'
  mrow 14 R03 "treat a merge=skipped:fetch-failed PASS as a refusal" 's.replace("lane_ok \" stale-base\"", "echo \"READY_LANE refuse: stale-base\"")'
  mrow 15 R18 "call setsid unconditionally" 's.replace("DET=(nohup); command -v setsid >/dev/null 2>&1 && DET=(setsid nohup)", "DET=(setsid nohup)")'
  # The argv-exact gh mock: each mutant changes one modelled argv, and only the exact mock reds it.
  mrow 16 R10 "drop --log-failed from main's failed-log read" 's.replace("\"${MAIN%% *}\" --log-failed 2>/dev/null", "\"${MAIN%% *}\" 2>/dev/null")'
  mrow 17 R10 "read a feature branch's runs instead of main's" 's.replace("gh run list --branch main --workflow", "gh run list --branch feat --workflow")'
  mrow 18 R01 "read headRefName instead of headRefOid in the launcher" 's.replace("--json headRefOid -q .headRefOid", "--json headRefName -q .headRefName", 1)'
  mrow 19 R10 "drop --status completed (an in-progress run is the latest)" 's.replace(" --status completed --limit 1", " --limit 1")'
  mrow 20 R20 "match a member as a substring of main's log" 's.replace("grep -qwF -- \"$M\"", "grep -qF -- \"$M\"")'
  mrow 21 R19 "classify only RED members (drop TIMEOUT)" 's.replace("verdict=(RED|TIMEOUT)( .*)?$", "verdict=(RED)( .*)?$")'
  mrow 22 R21 "echo the lane's hint= unstripped" 's.replace("; V=\"${V%% hint=*}\"", "")'
  mrow 23 R22 "launch beside a live prior lane" 's.replace("then REFUSED=\"refused:lane-running pid=$P\"", "then :; fi; if false; then :")'
  mrow 24 R23 "wait without the pid liveness exit" 's.replace(" || { [ -s \"$D/pid\" ] && ! alive \"$(cat \"$D/pid\")\"; }", "")'
  mrow 25 R24 "read a live lane with no rc file as killed" \
    's.replace("if [ -n \"$P\" ] && alive \"$P\"; then echo \"READY_LANE refuse: lane still running", "if false; then echo \"READY_LANE refuse: lane still running")'
  mrow 26 R25 "drop the PR digits guard" 's.replace("[[ $PR =~ ^[0-9]+$ ]] ||", "true ||")'
  # 27, 28 and 36 are retired with the gate fence's own predicate (one owner: ci-head-verdict.sh ready-count --lane).
  mrow 29 G5 "verdict block keeps an earlier verdict file" 's.replace("; rm -f \"$D/verdict\" || exit 2\n", "\n")'
  mrow 30 G1 "READY_LANE ok writes no verdict file" 's.replace("echo \"ok head=$H\" > \"$D/verdict\"; }", ":; }")'
  mrow 31 T2 "token sweep skips the parsed-count check" 's.replace("if [ -z \"$n\" ] || [ \"$k\" != \"$n\" ]; then", "if false; then")'
  mrow 32 T3 "token sweep skips the preflight-missing check" 's.replace("[ -f \"$PF\" ] || {", "true || {")'
  mrow 33 T4 "token sweep ignores a red suite" 's.replace("echo \"TOKEN_SWEEP red: $run\"; red=1; }", "echo \"TOKEN_SWEEP red: $run\"; }")'
  mrow 34 extraction "delete the token-sweep markers" 's.replace("<!-- ready-token-sweep:", "<!-- deleted-")'
  mrow 35 R12 "the launcher writes no pid" 's.replace("bash -c '"'"'echo $$ > \"$4\"; bash \"$1\"", "bash -c '"'"'bash \"$1\"")'
  mrow 37 T10 "token sweep keeps an earlier token-sweep file on a refusal before the run" 's.replace("mkdir -p \"$D\" && rm -f \"$D/token-sweep\" || exit 2", "mkdir -p \"$D\" || exit 2")'
  mrow 38 T6 "TOKEN_SWEEP ok writes no token-sweep file" 's.replace("echo \"ok head=$H\" > \"$D/token-sweep\" || exit 2; ", "")'
  mrow 39 T7 "token sweep ignores a failed origin/main fetch" 's.replace("git fetch --no-tags --quiet origin main || {", "git fetch --no-tags --quiet origin main || true || {")'
  mrow 40 T8 "token sweep skips the plugin-root check" 's.replace("[ -n \"${CLAUDE_PLUGIN_ROOT}\" ] || {", "true || {")'
  mrow 41 G7 "the gate fence drops --lane" 's.replace("ready-count PR_NUMBER --lane >/dev/null", "ready-count PR_NUMBER >/dev/null")'
  mrow 42 R12 "the launcher records pid 1 instead of the wrapper" 's.replace("echo $$ > \"$4\"", "echo 1 > \"$4\"")'
  # EQ2: the process-group liveness, degraded to the plain pid in the launcher, the wait and the verdict (1st/2nd/3rd copy).
  A='kill -0 -- -"$1"'; mrow 43 R12b "the launcher tests the wrapper pid, not the group" "s.replace('$A', 'kill -0 \"\$1\"', 1)"
  mrow 44 R12b "the wait tests the wrapper pid, not the group" "s.replace('$A', '@@', 1).replace('$A', 'kill -0 \"\$1\"', 1).replace('@@', '$A')"
  mrow 45 R12b "the verdict tests the wrapper pid, not the group" "s.replace('$A', '@@', 2).replace('$A', 'kill -0 \"\$1\"', 1).replace('@@', '$A')"
  mrow 46 R12b "the launcher never records pg=1" 's.replace("    if [ \"${DET[0]}\" = setsid ]; then echo pg=1 > \"$D/pg\" || exit 2; fi\n", "")'
  mrow 47 R22 "liveness always tests a process group (the nohup fallback has none)" 's.replace("if [ -f \"$D/pg\" ]; then kill -0 -- -\"$1\"; else kill -0 \"$1\"; fi", "kill -0 -- -\"$1\"")'
  mrow 48 R18 "the launcher keeps an earlier run's pg file" 's.replace(" \"$D/verdict\" \"$D/pg\" || exit 2", " \"$D/verdict\" || exit 2")'
  mrow 49 T9 "token sweep skips the origin/main fetch" 's.replace("git fetch --no-tags --quiet origin main || {", "true || {")'
  mrow 50 T10 "token sweep runs on a dirty tree" 's.replace("commit or remove them, then run this block again\"; exit 1; }", "commit or remove them, then run this block again\"; }")'
  mrow 51 T11 "token sweep ignores untracked files" 's.replace("git status --porcelain --untracked-files=all", "git status --porcelain --untracked-files=no")'
  mrow 52 T12 "token sweep writes the receipt after HEAD moved" 's.replace("[ \"$(git rev-parse HEAD)\" = \"$H\" ] || {", "true || {")'
  mrow 54 T14 "token sweep ignores a tracked file the sweep changed" 's.replace("[ -z \"$GS\" ] || { printf", "true || { printf")'
  mrow 55 T15 "token sweep fails open when git status fails before the run" 's.replace("GS=\"$(git status --porcelain --untracked-files=all)\" || {", "GS=\"$(git status --porcelain --untracked-files=all)\"; true || {")'
  mrow 57 T17 "token sweep keeps a receipt a suite wrote" 's.replace("  rm -f \"$D/token-sweep\" || exit 2\n  [ \"$red\"", "  [ \"$red\"")'
  mrow 58 T1 "token sweep refuses the scratch files a suite leaves" 's.replace("--untracked-files=no)\" ||", "--untracked-files=all)\" ||")'
  mrow 56 T16 "token sweep fails open when git status fails after the run" 's.replace("GS=\"$(git status --porcelain --untracked-files=no)\" || {", "GS=\"$(git status --porcelain --untracked-files=no)\"; true || {")'
  mrow 53 T13 "token sweep counts ignored files as dirty" 's.replace("git status --porcelain --untracked-files=all", "git status --porcelain --untracked-files=all --ignored")'
  # Guard 1 mutation matrix. gmrow <id> <doc|wrapper|lane> <row> <red|pass> <desc> <old> <new>: replaces the literal <old>
  # once in a copy of the doc (RLF_DOC), the wrapper (RLF_WRAPPER) or the lane source (RLF_LANE), runs ONE row on it,
  # and wants it [FAIL] (red) or [pass] (a must-pass non-canonical form; a one-row run exits non-zero on the floor by design, so only the labels score).
  # <old> must occur exactly once: a literal that also matches a second copy (the retry and load-wait lines share a tail)
  # would mutate whichever copy comes first, so an ambiguous literal is a FAIL, never a silent first-match.
  gmrow() {
    local id="$1" kind="$2" target="$3" want_v="$4" desc="$5" old="$6" new="$7" src m out rc=0 lbl prc=0
    src="$DOC"; [[ "$kind" == wrapper ]] && src="$WRAPPER"; [[ "$kind" == lane ]] && src="$LANE_SRC"
    m="$MUT/$id.${kind}"; cp "$src" "$m" || { fail "$id: copy failed"; return; }
    python3 -I - "$m" "$old" "$new" <<'PY' || prc=$?
import sys
p, old, new = sys.argv[1:4]
s = open(p).read()
if old not in s: sys.exit(7)
if s.count(old) != 1: sys.exit(8)
open(p, "w").write(s.replace(old, new, 1))
PY
    if (( prc == 8 )); then fail "$id ($desc): the literal is not unique in the ${kind} (count != 1); lengthen it"; return; fi
    if (( prc != 0 )); then fail "$id ($desc): the mutation did not land (the literal no longer matches the ${kind})"; return; fi
    if [[ "$kind" == wrapper ]]; then out="$(RLF_WRAPPER="$m" RLF_ONLY="$target" bash "${BASH_SOURCE[0]}" 2>&1)" || rc=$?
    elif [[ "$kind" == lane ]]; then out="$(RLF_LANE="$m" RLF_ONLY="$target" bash "${BASH_SOURCE[0]}" 2>&1)" || rc=$?
    else out="$(RLF_DOC="$m" RLF_ONLY="$target" bash "${BASH_SOURCE[0]}" 2>&1)" || rc=$?; fi
    lbl="$target "; [[ "$target" == extraction ]] && lbl="extraction:"
    if [[ "$want_v" == red ]] && (( rc != 0 )) && grep -q "^\[FAIL\] $lbl" <<<"$out"; then pass "$id ($desc): RED on $target"
    elif [[ "$want_v" == pass ]] && grep -q "^\[pass\] $lbl" <<<"$out" && ! grep -q '^\[FAIL\]' <<<"$out"; then pass "$id ($desc): $target still passes"
    else fail "$id ($desc): want $want_v on $target, got rc=$rc"; dump "$(grep -E '^\[(FAIL|pass)\]' <<<"$out" | head -6)"; fi
  }
  WL='  bash "$(git rev-parse --show-toplevel)/scripts/ready-repo-scanning-guards.sh"'
  OLD3='  bash "${CLAUDE_PLUGIN_ROOT}/test/fixture-relative-assert.test.sh"
  bash "${CLAUDE_PLUGIN_ROOT}/test/fixture-env-adoption.test.sh"
  python3 "${CLAUDE_PLUGIN_ROOT}/scripts/lint-ratchet.py" ruff --check'
  gmrow GM1a doc G-A1 red "restore the plugin-root guard lines" "$WL" "$OLD3"
  gmrow GM1b doc G-B1 red "restore the plugin-root guard lines (behaviour sees DECOY)" "$WL" "$OLD3"
  gmrow GM1c doc G-A1 red "the canonical wrapper line only in a comment" "$WL" "  # bash \"\$(git rev-parse --show-toplevel)/scripts/ready-repo-scanning-guards.sh\""
  gmrow GM2a wrapper G-P2 red "append --quick to the wrapper's fixture-relative-assert argv" \
    '"fixture-relative-assert|bash plugins/soleur/test/fixture-relative-assert.test.sh"' '"fixture-relative-assert|bash plugins/soleur/test/fixture-relative-assert.test.sh --quick"'
  gmrow GM2b wrapper G-P1 red "append --quick to the wrapper's fixture-relative-assert argv" \
    '"fixture-relative-assert|bash plugins/soleur/test/fixture-relative-assert.test.sh"' '"fixture-relative-assert|bash plugins/soleur/test/fixture-relative-assert.test.sh --quick"'
  gmrow GM3 doc extraction red "delete the ready-repo-guards markers" '<!-- ready-repo-guards:start -->' '<!-- deleted-guards:start -->'
  gmrow GM4 wrapper G-B3 red "the wrapper stops after the first row" '  ran=$((ran + 1))' '  ran=$((ran + 1)); break'
  gmrow GM5 wrapper G-B5 red "the wrapper derives its top from the caller's cwd" \
    'TOP="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"' 'TOP="$(git rev-parse --show-toplevel)"'
  gmrow GM6 wrapper G-B1 red "empty the wrapper table" 'READY_GUARDS=(' 'READY_GUARDS=(); _UNUSED=('
  gmrow GM7 wrapper G-B4 red "drop the ran=0 vacuity exit" 'if (( ran == 0 )); then' 'if false; then'
  ARE="ARGV_SAFE_RE='^[A-Za-z0-9_./:+,@%-]+( [A-Za-z0-9_./:=+,@%-]+)*\$'"
  gmrow GM8 wrapper G-B6 red "the argv allowlist accepts anything" "$ARE" "ARGV_SAFE_RE='.*'"
  gmrow GM9 wrapper G-B6 red "the argv check reverts to the quote/expansion denylist" "$ARE" 'ARGV_SAFE_RE='"'"'^[^"$*?\\]*$'"'"
  gmrow GP1 doc G-A1 pass "a prefixed assignment before the wrapper line" "$WL" "  READY_X=1 bash \"\$(git rev-parse --show-toplevel)/scripts/ready-repo-scanning-guards.sh\""
  gmrow GP2 doc G-A1 pass "extra whitespace and a trailing comment on the wrapper line" "$WL" "  bash   \"\$(git rev-parse --show-toplevel)/scripts/ready-repo-scanning-guards.sh\"   # repo-scanning guards"
  gmrow GP3 doc G-B1 pass "a prefixed assignment before the wrapper line" "$WL" "  READY_X=1 bash \"\$(git rev-parse --show-toplevel)/scripts/ready-repo-scanning-guards.sh\""
  CL='  (cd "$(git rev-parse --show-toplevel)" && { [ ! -f plugins/soleur/test/harness-parity-tree.test.ts ] || bun test plugins/soleur/test/harness-parity-tree.test.ts; })'
  gmrow GM10 doc G-A2 red "delete the harness-parity-tree.test.ts census line" "$CL" ""
  gmrow GM11 doc G-A2 red "comment out the harness-parity-tree.test.ts census line" "$CL" "  # $CL"
  gmrow GM12 doc G-A1 red "add a direct .test.sh repo-scanning suite beside the wrapper" "$WL" "$WL"$'\n'"  bash plugins/soleur/test/fixture-relative-assert.test.sh"
  gmrow GM13 doc G-D1 red "drop 'only after that run has ended' from the draft-run bullet" 'and only after that run has ended' 'and before that run finishes'
  gmrow GM14 doc G-D1 red "drop the draft-run pointer before lane step 1" 'Before every launch, apply the draft-run rule above.' ''
  gmrow GM15 doc G-D1 red "drop --commit HEAD from the draft-run bullet" '--commit "$(git rev-parse HEAD)" --workflow ci.y''ml' '--workflow ci.y''ml'
  gmrow GM16 doc G-D1 red "drop 'other than test' from the draft-run bullet" 'Read every red job on the draft run other than `test`,' 'Read every red job on the draft run,'
  gmrow GM17 doc G-D1 red "prefix-negate 'Pending jobs are unread, not passed.'" 'Pending jobs are unread, not passed.' 'Ignore: Pending jobs are unread, not passed.'
  gmrow GM18 doc G-D1 red "suffix-exempt 'Pending jobs are unread, not passed.'" 'Pending jobs are unread, not passed.' 'Pending jobs are unread, not passed, except on drafts.'
  gmrow GM19 doc G-D1 red "wrap 'Pending jobs are unread, not passed.' in an HTML comment" 'Pending jobs are unread, not passed.' '<!-- Pending jobs are unread, not passed. -->'
  LTL='  bash "$(git rev-parse --show-toplevel)/scripts/run-list-tests.sh"'
  gmrow GM20 doc G-A3 red "delete the scripts/run-list-tests.sh line" "$LTL" ""
  gmrow GM21 doc G-A3 red "comment out the scripts/run-list-tests.sh line" "$LTL" "  # $LTL"
  gmrow GM22 doc G-A3 red "repoint scripts/run-list-tests.sh to a CWD-relative path" "$LTL" "  bash scripts/run-list-tests.sh"
  # Guard 3 mutation rows on the verdict block.
  gmrow GU1 doc R26 red "UNMEASURED writes the ok verdict receipt" '"RATCHET_LANE verdict=UNMEASURED"*) echo "READY_LANE refuse: $V"' '"RATCHET_LANE verdict=UNMEASURED"*) lane_ok'
  gmrow GU2 doc R27 red "an overloaded TIMEOUT member is read as branch-red" 'if [ -n "$UL" ]; then' 'if false; then'
  gmrow GU3 doc R30 red "the ABORT retry line drops its retry=load condition" '*" reason=budget-exceeded retry=load"|*" reason=budget-exceeded retry=load "*) echo "$RETRY" ;;' '*) echo "$RETRY" ;;'
  gmrow GU4 doc R26 red "UNMEASURED falls to the catch-all refusal with no retry line" '"RATCHET_LANE verdict=UNMEASURED"*)' '"RATCHET_LANE verdict=UNMEASURED-x"*)'
  gmrow GU5 doc R38 red "a load-gated run still prints the retry line" 'RETRY="READY_LANE retry spent: leave the PR a draft"' ':'
  gmrow GU6 doc R32 red "the launcher stops recording its bounds" 'echo "${RATCHET_READY_MODE:+$RATCHET_READY_MODE:}${PREPUSH_LANE_BUDGET:-default}" > "$D/bounds"' ':'
  gmrow GU7 doc R34 red "the member-line read is not line-anchored" \
    "awk '/^RATCHET_LANE member=[^ ]* tier=[^ ]* verdict=(RED|TIMEOUT)( .*)?\$/ {" \
    "awk '\$1 == \"RATCHET_LANE\" && \$2 ~ /^member=/ && \$3 ~ /^tier=/ && \$4 ~ /^verdict=(RED|TIMEOUT)\$/ {"
  gmrow GU8 doc R35 red "the retry line's budget drifts from the lane hint" 'PREPUSH_LANE_BUDGET=3600 in the same Bash call; on lane still running' 'PREPUSH_LANE_BUDGET=3601 in the same Bash call; on lane still running'
  gmrow GU9 doc R36 red "the launcher's refusal overwrites the running run's state" 'then REFUSED="refused:lane-running pid=$P"' 'then REFUSED="refused:lane-running pid=$P"; echo "$REFUSED" > "$D/state"'
  gmrow GU10 doc R37 red "an ABORT with red members prints no member lines" '*" red="[1-9]*) members ;;' '*" red="[1-9]*) : ;;'
  # Guard 3 (plan 2026-12-17) mutation matrix, rows 1-4 and 7-9, plus the H1-H3 harness rows.
  gmrow GU11 doc R32 red "row 1: every non-default bounds value maps to the retry-spent line" '  *:*) RETRY="READY_LANE retry spent' '  *) RETRY="READY_LANE retry spent'
  gmrow GU12 doc R38 red "row 2: the verdict fence ignores the : marker (load-gated:3600 read like 3600)" '  *:*) RETRY="READY_LANE retry spent' '  *::never::*) RETRY="READY_LANE retry spent'
  gmrow GU13 doc R38 red "row 3: the launch fence drops RATCHET_READY_MODE from the bounds file" '${RATCHET_READY_MODE:+$RATCHET_READY_MODE:}${PREPUSH_LANE_BUDGET:-default}' '${PREPUSH_LANE_BUDGET:-default}'
  gmrow GU14 doc R39 red "row 4: the ABORT retry=load shape under load-gated prints the load-wait line again" '  *:*) RETRY="READY_LANE retry spent' '  *::never::*) RETRY="READY_LANE retry spent'
  gmrow GU15 doc L1 red "row 7: the load-wait fence drops its poll cap" '[ "$n" -ge 29 ] && break; ' ''
  gmrow GU16 doc L1 red "row 7: the load-wait fence reads load1 (field 1)" '{ print $2; exit }' '{ print $1; exit }'
  gmrow GU17 doc R41 red "row 8: the step-2 wait fence appends the lane's raw lines" 'done; echo "RATCHET_READY settled"' "done; echo \"RATCHET_READY settled\"; grep '^RATCHET_LANE' \"\$D/out\""
  gmrow GU18 doc R35 red "row 9: one copy of the bounds (the load-wait line's) drifts" \
    'PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600 in the same Bash call; on load-timeout leave the PR a draft' \
    'PREPUSH_LANE_MEMBER_TIMEOUT=900 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600 in the same Bash call; on load-timeout leave the PR a draft'
  gmrow GU19 doc extraction red "H1: delete the load-wait markers" '<!-- ready-ratchet-lane-loadwait:start -->' '<!-- deleted-loadwait:start -->'
  gmrow GU20 doc L3 red "H2: the load comparison is <= (equal load reads as ok)" 'exit !(l < c)' 'exit !(l <= c)'
  gmrow GU21 doc L2 red "H2: the load-wait fence never stops early (always waits out the cap)" 'then V=load-ok; break; fi' 'then :; fi'
  gmrow GU22 doc L4 red "H3: a non-numeric load5 is compared (it sorts below the cores as a string)" '[[ $l =~ ^[0-9]+([.][0-9]+)?$ ]] && ' ''
  gmrow GU23 doc L5 red "H3: a non-numeric core count is compared" '[[ $C =~ ^[0-9]+$ ]] && ' ''
  gmrow GU24 doc L6 red "PAT-1: the load-wait default load source is mistyped" 'PREPUSH_LANE_LOADAVG_FILE:-/proc/loadavg}' 'PREPUSH_LANE_LOADAVG_FILE:-/proc/loadav}'
  gmrow GU25 doc L7 red "AN-2: the load-wait block stops recording load-timeout" 'then echo "load-timeout:$B" > "$D/bounds"; fi' 'then :; fi'
  gmrow GU26 doc LS1 red "AN-2: the launcher drops the ladder-spent refusal" 'in *:*) true ;;' 'in *::never::*) true ;;'
  gmrow GU27 doc W2 red "AN-1: the launcher stops recording the start time" 'date +%s > "$D/at"; ' ''
  gmrow GU28 doc W1 red "AN-1: the raised cap reads as the first-run cap" 'C=7200; case' 'C=3600; case'
  gmrow GU29 doc LS3 red "TD2-1: the ladder-spent check refuses every same-head relaunch" 'in *:*) true ;;' 'in ?*) true ;;'
  gmrow GU30 doc LS4 red "AN-7: a spent ladder's non-ok answers lose the stop line" 'in *:*) echo "READY_LANE retry spent: leave the PR a draft" ;; esac; }' 'in *::never::*) echo "READY_LANE retry spent: leave the PR a draft" ;; esac; }'
  gmrow GU31 doc W3 red "CQ-3: a negative elapsed time keeps waiting" 'if (( E < 0 || E >= C ))' 'if (( E >= C ))'
  # Guard 3 (plan 2026-12-21, #14462) mutation matrix rows 1-9, with the producer/consumer pair (row 7: GU32 mutates the
  # lane's emitter through RLF_LANE, GU33/GU34 the verdict block's read) and the T5 bounds write and prose pins.
  gmrow GU32 lane R49 red "row 7 producer: the lane spells the class field baseline= (main=\$_mc -> baseline=\$_mc)" 'main=$_mc' 'baseline=$_mc'
  gmrow GU33 doc R49 red "row 7 consumer: the verdict block reads baseline= instead of main=" '$NF ~ /^main=/) mc = substr($NF, 6)' '$NF ~ /^baseline=/) mc = substr($NF, 10)'
  gmrow GU34 doc R49 red "row 7 consumer: the class offset drifts from the main= token (substr 5)" 'mc = substr($NF, 6)' 'mc = substr($NF, 5)'
  gmrow GU35 doc R42 red "row 1: delete the main=timeout (host-slow) branch" 'elif [ "$MC" = timeout ]; then' 'elif false; then'
  gmrow GU36 doc R43 red "row 2: main=unchecked prints the host-slow line" \
    'then echo "READY_LANE unmeasured member=$M main=unchecked: not measured; it runs again with the branch fix, no retry now"' \
    'then echo "READY_LANE host-slow member=$M: main also exceeds its bound on this host; not a branch defect"'
  gmrow GU37 doc R44 red "row 3: main=unavailable prints the plain branch-red line" \
    'echo "READY_LANE branch-red member=$M: fix it on the branch (the main comparison could not run: see the main-baseline=degraded line)"' \
    'echo "READY_LANE branch-red member=$M: fix it on the branch"'
  gmrow GU38 doc R45 red "row 4: the class is read from any field, not \$NF" \
    ' && $NF ~ /^main=/) mc = substr($NF, 6)' ') for (i = 5; i <= NF; i++) if ($i ~ /^main=/) mc = substr($i, 6)'
  gmrow GU39 doc R46 red "row 5: the loop stops after the first host-slow member" 'on this host; not a branch defect"' 'on this host; not a branch defect"; break'
  gmrow GU40 doc R47 red "row 6: main=pass is read as host-slow" 'elif [ "$MC" = timeout ]; then' 'elif [ "$MC" = timeout ] || [ "$MC" = pass ]; then'
  gmrow GU41 doc R46b red "row 8: the host-slow branch moves above red-on-main" \
    '    elif grep -qwF -- "$M" <<<"$LOG"; then' \
    '    elif [ "$MC" = timeout ]; then echo "READY_LANE host-slow member=$M: moved above red-on-main"
    elif grep -qwF -- "$M" <<<"$LOG"; then'
  gmrow GU42 doc R50 red "row 9: drop the T5 host-slow short-circuit" '*" timeout=0 host_slow="[1-9]*) echo' '*::never::*) echo'
  gmrow GU43 doc R50 red "row 9: the T5 short-circuit also fires on default bounds" '""|default) echo "$RETRY" ;;' '::never::) echo "$RETRY" ;;'
  gmrow GU44 doc R50 red "T5: the short-circuit stops recording host-slow: in the bounds file" 'echo "host-slow:$BD" > "$D/bounds"' ':'
  gmrow GU45 doc R48 red "5.3: the ABORT bullet's member-line list drops host-slow" '`branch-red`, `host-slow`, `red-on-main`' '`branch-red`, `red-on-main`'
  # Review round 1: line iteration (SEC-1/S1) and the hard classes (TD-2).
  gmrow GU46 doc R52 red "TD-2: main=red and main=absent are read as host-slow" 'elif [ "$MC" = timeout ]; then' 'elif [ "$MC" = timeout ] || [ "$MC" = red ] || [ "$MC" = absent ]; then'
  gmrow GU47 doc R51 red "SEC-1: member lines are keyed by name (a repeated name keeps only its first line)" '{ m = substr($2, 8); ' '{ m = substr($2, 8); if (m in seen) next; seen[m] = 1; '
fi

# Anti-vacuity floor, reported without the helpers it backstops. SELFTEST_PASSES is the instrument self-test's pass.
# 7 extraction rows (+ loadwait) + 96 behaviour rows (52 R incl. R26-R50 and R46b, L1-L7, LS1-LS4, W1-W3, G1, G5, G7,
# T1-T17, G-A1, G-W1, G-P1, G-P2, G-B1..B6) + 115 mutation rows (55 G4-*, 15 Guard 1 GM*/GP*, 45 Guard 3 GU*) = 218.
# #14462 added 24: 10 behaviour rows (R42-R50 with R46b) and 14 mutation rows (GU32-GU45); its review round 1 added 6:
# 3 behaviour rows (R51, R51b, R52) and 3 mutation rows (GU46-GU48); its review round 2 dropped GU48 (-1: the same
# mutant text as GU47, one axis reported twice). PR 2 (15081-02 & 15081-03) added 12: 2 behaviour rows (G-A2, G-D1)
# and 10 mutation rows (GM10-GM19). PR 3 (14839-06) added 4: 1 behaviour row (G-A3) and 3 mutation rows (GM20-GM22).
# A mutant run (RLF_ONLY)
# executes one row and ends here by design: mutation rows score on the named [FAIL] label, never on this exit code.
SELFTEST_PASSES=1
TOTAL=$((PASSES + FAILS - SELFTEST_PASSES))
FLOOR=239
if (( TOTAL < FLOOR )); then
  printf '[FATAL] only %d assertions ran (floor %d) — the suite is not exercising what it claims\n' "$TOTAL" "$FLOOR"
  exit 1
fi
echo ""
echo "=== ready-ratchet-lane-fence: $((PASSES - SELFTEST_PASSES)) passed, $FAILS failed ==="
(( FAILS == 0 )) || exit 1
exit 0
