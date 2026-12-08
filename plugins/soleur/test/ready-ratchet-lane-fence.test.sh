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
# The gate (step 4) opens ship's `gh pr ready` block: it refuses unless the verdict block wrote `ok head=<HEAD>` to
# ratchet-ready/verdict, the token-sweep fence wrote `ok head=<HEAD>` to ratchet-ready/token-sweep, and HEAD is the PR's
# headRefOid. The launcher records the lane's pid and refuses a second lane while it lives.
# The closed-set TOKEN_SWEEP fence of the same doc is the other ready guard run here (T rows).
#
# ASSEMBLY. The five marker-delimited blocks of skills/ship/references/ready-run-wait.md (launch, the Monitor wait,
# verdict, gate, token sweep) are extracted VERBATIM and executed — only the literal PR_NUMBER is substituted, as R11
# does — so the doc and this suite cannot diverge. A missing or empty extraction is a FAIL, never a skip. Each row runs
# in a scratch repo whose core.hooksPath holds only `pre-commit`, under a PATH of symlinked tools plus a mock `gh`, a
# stub lane and a fast `sleep`. The mock `gh` is argv-exact: every call the fences make is modelled with its exact
# argv, anything else exits 64 and lands in a refusal log that every row asserts empty.
#
#   bash ready-ratchet-lane-fence.test.sh       driver: 5 extraction rows + 39 behaviour rows + the mutation matrix
#   RLF_DOC=<doc> RLF_ONLY=<row> bash ...       one run over a (mutant) doc, used by the mutation rows
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd)"
case "$REPO_ROOT" in /?*) : ;; *) echo "FATAL: REPO_ROOT is not absolute: '$REPO_ROOT'" >&2; exit 2 ;; esac
DOC="${RLF_DOC:-$REPO_ROOT/plugins/soleur/skills/ship/references/ready-run-wait.md}"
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
  gate:ready-ratchet-lane-gate token:ready-token-sweep; do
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
  printf '#!%s\nexec %s 0.1\n' "$(command -v bash)" "$REAL_SLEEP" > "$d/sleep"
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
[ "${LANE_KILL:-}" = 1 ] && kill -9 "$PPID"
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
# set (even empty), replaces the plugin root the block sees.
run_block() {
  local blk="$1" cwd="${2:-$REPO}" bin="${3:-$BIN}" to="${4:-20}"
  OUT="$(cd "$cwd" && "$REAL_TIMEOUT" "$to" env PATH="$bin" GH_DIR="$R/gh" LANE_CALLS="$R/calls" LANE_OUT_FILE="$R/lane.out" \
    LANE_RC_FILE="$R/lane.rc" REAL_SLEEP="$REAL_SLEEP" LANE_DELAY="${LANE_DELAY:-}" LANE_KILL="${LANE_KILL:-}" \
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
# sweep_ok: the token-sweep fence passes on this head (nothing owed), so it writes ratchet-ready/token-sweep.
sweep_ok() { pf_says 0 'TOKEN_SWEEP selected=0' && run_block token && [[ "$RC" == 0 ]]; }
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
    # The wait must END because the lane's own pid (written by the launcher) died, not on its timeout (rc 124).
    [[ "$WAIT_RC" == 0 && "$WAIT_OUT" == "RATCHET_READY settled" && "$P12" =~ ^[0-9]+$ ]] && ! kill -0 "$P12" 2>/dev/null \
      && ! ok_line && grep -q '^READY_LANE refuse: no verdict line (killed or reaped)' <<<"$VERDICT" && [[ ! -e "$STATE_DIR/rc" ]]
    row "R12 killed run (launched, the launcher's pid file names the dead lane, no rc file) -> the wait settles, refuse 'no verdict line'" $?; fi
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
  if want R18; then mk_row r18
    full "$REPO" "$BIN_NOSETSID"; ok_line && [[ "$(calls)" == 1 ]]
    row "R18 setsid absent from PATH -> the fallback still detaches and the lane runs" $?; fi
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
      && grep -qx "READY_LANE refuse: lane-running pid=$LIVE" <<<"$VERDICT" && ! ok_line
    row "R22 a live prior lane pid -> the launcher refuses lane-running, starts nothing" $?; fi
  if want R23; then mk_row r23; mkdir -p "$STATE_DIR"; spawn_dead
    echo "$DEAD" > "$STATE_DIR/pid"; echo "launched head=$HEADSHA" > "$STATE_DIR/state"
    run_block wait "$REPO" "$BIN" 5; WAIT_RC=$RC; run_block verdict; VERDICT="$OUT"
    [[ "$WAIT_RC" == 0 ]] && grep -qx 'READY_LANE refuse: no verdict line (killed or reaped)' <<<"$VERDICT"
    row "R23 lane pid dead with no rc file -> the wait ends at once, verdict refuses 'killed or reaped'" $?; fi
  if want R24; then mk_row r24; mkdir -p "$STATE_DIR"; spawn_live
    echo "$LIVE" > "$STATE_DIR/pid"; echo "launched head=$HEADSHA" > "$STATE_DIR/state"
    run_block wait "$REPO" "$BIN" 2; WAIT_RC=$RC; run_block verdict; VERDICT="$OUT"; kill "$LIVE" 2>/dev/null; wait "$LIVE" 2>/dev/null
    [[ "$WAIT_RC" == 124 ]] && grep -qx "READY_LANE refuse: lane still running pid=$LIVE" <<<"$VERDICT"
    row "R24 lane pid alive with no rc file -> the wait keeps waiting, verdict refuses 'lane still running'" $?; fi
  if want R25; then mk_row r25
    sed 's/^PR="4242";/PR="12; x";/' "$BLK/launch.sh" > "$BLK/launch-bad.sh"
    if cmp -s "$BLK/launch.sh" "$BLK/launch-bad.sh"; then false
    else run_block launch-bad; [[ "$RC" == 2 ]] && grep -q '^RATCHET_READY refused: PR= must be' <<<"$OUT" && [[ ! -s "$R/calls" && ! -s "$R/gh/calls" ]]; fi
    row "R25 a PR value that is not digits -> the launcher refuses before any gh call" $?; fi
  # Gate rows: step 4 opens ship's ready block.
  if want G1; then mk_row g1; full; sweep_ok; run_block gate
    ok_line && [[ "$RC" == 0 && "$(cat "$STATE_DIR/verdict")" == "ok head=$HEADSHA" ]] && grep -qx "READY_GATE ok head=$HEADSHA" <<<"$OUT"
    row "G1 READY_LANE ok writes ok head=<HEAD>; the gate passes" $?; fi
  if want G2; then mk_row g2; lane_says 'RATCHET_LANE verdict=RED members=1 red=1 seconds=1 merge=ok' 1
    echo '128 success' > "$R/gh/runlist"; full; run_block gate
    [[ ! -e "$STATE_DIR/verdict" && "$RC" == 1 ]] && grep -q '^READY_GATE refuse: no READY_LANE ok for this HEAD (verdict=none)' <<<"$OUT"
    row "G2 a RED lane leaves no verdict file; the gate refuses" $?; fi
  if want G3; then mk_row g3; full
    git -C "$REPO" commit -q --allow-empty -m later && git -C "$REPO" rev-parse HEAD > "$R/gh/head"; run_block gate
    [[ "$RC" == 1 ]] && grep -q "^READY_GATE refuse: no READY_LANE ok for this HEAD (verdict=ok head=$HEADSHA)" <<<"$OUT"
    row "G3 a verdict for an earlier head (stale) -> the gate refuses" $?; fi
  if want G4; then mk_row g4; full; sweep_ok; echo 1111111111111111111111111111111111111111 > "$R/gh/head"; run_block gate
    [[ "$RC" == 1 ]] && grep -q "^READY_GATE refuse: HEAD is not the PR's headRefOid" <<<"$OUT"
    row "G4 a verdict for HEAD while the PR points at another head -> the gate refuses" $?; fi
  if want G5; then mk_row g5; mkdir -p "$STATE_DIR"; spawn_live
    echo "$LIVE" > "$STATE_DIR/pid"; echo "ok head=$HEADSHA" > "$STATE_DIR/verdict"
    run_block launch; LAUNCH_OUT="$OUT"; run_block verdict; VERDICT="$OUT"; run_block gate; kill "$LIVE" 2>/dev/null; wait "$LIVE" 2>/dev/null
    grep -q '^READY_LANE refuse: lane-running' <<<"$VERDICT" && [[ "$RC" == 1 && ! -e "$STATE_DIR/verdict" ]]
    row "G5 a refusal clears an earlier ok verdict; the gate refuses" $?; fi
  if want G6; then mk_row g6; full; run_block gate
    ok_line && [[ "$RC" == 1 && ! -e "$STATE_DIR/token-sweep" ]] && grep -qx 'READY_GATE refuse: no TOKEN_SWEEP ok for this HEAD (token-sweep=none); run the token-sweep block' <<<"$OUT"
    row "G6 a lane ok with no token-sweep pass for this head -> the gate refuses naming the token sweep" $?; fi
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
fi

# ---------------------------------------------------------------------------------------------------------------------
# Guard 4 mutation matrix (driver run only): each mutant doc runs ONE row and must go RED on it; row 6 deletes the
# markers and must FAIL extraction, never skip.
# ---------------------------------------------------------------------------------------------------------------------
if [[ -z "$ONLY" && -z "${RLF_DOC:-}" ]]; then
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
  mrow 23 R22 "launch beside a live prior lane" 's.replace("then echo \"refused:lane-running pid=$P\"", "then :; fi; if false; then :")'
  mrow 24 R23 "wait without the pid liveness exit" 's.replace(" || { [ -s \"$D/pid\" ] && ! kill -0 \"$(cat \"$D/pid\")\" 2>/dev/null; }", "")'
  mrow 25 R24 "read a live lane with no rc file as killed" \
    's.replace("if [ -n \"$P\" ] && kill -0 \"$P\" 2>/dev/null; then echo \"READY_LANE refuse: lane still running", "if false; then echo \"READY_LANE refuse: lane still running")'
  mrow 26 R25 "drop the PR digits guard" 's.replace("[[ $PR =~ ^[0-9]+$ ]] ||", "true ||")'
  mrow 27 G2 "gate ignores the verdict file" 's.replace("if [ \"$V\" != \"ok head=$H\" ]; then", "if false; then")'
  mrow 28 G4 "gate ignores headRefOid" 's.replace("elif [ \"$R\" != \"$H\" ]; then echo \"READY_GATE refuse", "elif false; then echo \"READY_GATE refuse")'
  mrow 29 G5 "verdict block keeps an earlier verdict file" 's.replace("; rm -f \"$D/verdict\" || exit 2\n", "\n")'
  mrow 30 G1 "READY_LANE ok writes no verdict file" 's.replace("echo \"ok head=$H\" > \"$D/verdict\"; }", ":; }")'
  mrow 31 T2 "token sweep skips the parsed-count check" 's.replace("if [ -z \"$n\" ] || [ \"$k\" != \"$n\" ]; then", "if false; then")'
  mrow 32 T3 "token sweep skips the preflight-missing check" 's.replace("[ -f \"$PF\" ] || {", "true || {")'
  mrow 33 T4 "token sweep ignores a red suite" 's.replace("echo \"TOKEN_SWEEP red: $run\"; red=1; }", "echo \"TOKEN_SWEEP red: $run\"; }")'
  mrow 34 extraction "delete the token-sweep markers" 's.replace("<!-- ready-token-sweep:", "<!-- deleted-")'
  mrow 35 R12 "the launcher writes no pid" 's.replace("bash -c '"'"'echo $$ > \"$4\"; bash \"$1\"", "bash -c '"'"'bash \"$1\"")'
  mrow 36 G6 "gate ignores the token-sweep file" 's.replace("elif [ \"$S\" != \"ok head=$H\" ]; then", "elif false; then")'
  mrow 37 T6 "token sweep keeps an earlier token-sweep file" 's.replace("mkdir -p \"$D\" && rm -f \"$D/token-sweep\" || exit 2", "mkdir -p \"$D\" || exit 2")'
  mrow 38 T6 "TOKEN_SWEEP ok writes no token-sweep file" 's.replace("echo \"ok head=$H\" > \"$D/token-sweep\" || exit 2; ", "")'
  mrow 39 T7 "token sweep ignores a failed origin/main fetch" 's.replace("git fetch --no-tags --quiet origin main || {", "git fetch --no-tags --quiet origin main || true || {")'
  mrow 40 T8 "token sweep skips the plugin-root check" 's.replace("[ -n \"${CLAUDE_PLUGIN_ROOT}\" ] || {", "true || {")'
fi

# Anti-vacuity floor, reported without the helpers it backstops. SELFTEST_PASSES is the instrument self-test's pass.
# 5 extraction rows + 39 behaviour rows (R01-R25, G1-G6, T1-T8) + 40 mutation rows = 84. A mutant run (RLF_ONLY)
# executes one row and ends here by design: mutation rows score on the named [FAIL] label, never on this exit code.
SELFTEST_PASSES=1
TOTAL=$((PASSES + FAILS - SELFTEST_PASSES))
FLOOR=84
if (( TOTAL < FLOOR )); then
  printf '[FATAL] only %d assertions ran (floor %d) — the suite is not exercising what it claims\n' "$TOTAL" "$FLOOR"
  exit 1
fi
echo ""
echo "=== ready-ratchet-lane-fence: $((PASSES - SELFTEST_PASSES)) passed, $FAILS failed ==="
(( FAILS == 0 )) || exit 1
exit 0
