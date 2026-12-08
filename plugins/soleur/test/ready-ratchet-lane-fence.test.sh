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
# ASSEMBLY. The three marker-delimited blocks of skills/ship/references/ready-run-wait.md (launch, the Monitor wait,
# verdict) are extracted VERBATIM and executed — only the literal PR_NUMBER is substituted, as R11 does — so the doc
# and this suite cannot diverge. A missing or empty extraction is a FAIL, never a skip. Each row runs in a scratch
# repo whose core.hooksPath holds only `pre-commit`, under a PATH of symlinked tools plus a mock `gh`, a stub lane
# and a fast `sleep`.
#
#   bash ready-ratchet-lane-fence.test.sh       driver: 18 rows + the extraction harness row + the mutation matrix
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

# extract <doc> <name> <out>: the fenced body between <!-- ready-ratchet-lane-<name>:start --> and :end, fence lines
# dropped, PR_NUMBER substituted. Non-zero when the markers are missing or the body is empty.
extract() {
  awk -v s="<!-- ready-ratchet-lane-$2:start -->" -v e="<!-- ready-ratchet-lane-$2:end -->" '
    index($0, s) { on = 1; next }
    index($0, e) { on = 0; next }
    on && /^[[:space:]]*```/ { next }
    on { print }
  ' "$1" | sed 's/PR_NUMBER/4242/g' > "$3"
  grep -q '[^[:space:]]' "$3"
}
BLK="$WORK/blocks"; mkdir -p "$BLK"
EXTRACT_OK=1
for b in launch wait verdict; do
  if extract "$DOC" "$b" "$BLK/$b.sh"; then
    [[ -n "$ONLY" ]] || pass "extraction: the $b block is present between its markers and non-empty"
  else fail "extraction: the $b block is missing or empty (markers ready-ratchet-lane-$b:start/:end in ${DOC##*/})"; EXTRACT_OK=0; fi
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
  cat > "$d/gh" <<'GH'
#!/usr/bin/env bash
echo "gh $*" >> "$GH_DIR/calls"
case "${1:-} ${2:-}" in
  "pr view")  [ -f "$GH_DIR/head" ] || exit 1; cat "$GH_DIR/head" ;;
  "run list") cat "$GH_DIR/runlist" 2>/dev/null ;;
  "run view") cat "$GH_DIR/log-${3:-}" 2>/dev/null ;;
  *) exit 1 ;;
esac
GH
  chmod +x "$d/sleep" "$d/gh"
}
BIN="$WORK/bin"; BIN_NOSETSID="$WORK/bin-nosetsid"
mk_bin "$BIN" 1 && mk_bin "$BIN_NOSETSID" 0 || { echo "FATAL: sandbox bin build failed" >&2; exit 2; }

# mk_row <name> [nolane]: a scratch repo (hooksPath holding only pre-commit), its gh dir and lane files.
mk_row() {
  R="$WORK/row-$1"; REPO="$R/repo"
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
# run_block <block> [cwd] [bin] [timeout-s]: runs an extracted block in the row's sandbox; sets OUT and RC.
run_block() {
  local blk="$1" cwd="${2:-$REPO}" bin="${3:-$BIN}" to="${4:-20}"
  OUT="$(cd "$cwd" && "$REAL_TIMEOUT" "$to" env PATH="$bin" GH_DIR="$R/gh" LANE_CALLS="$R/calls" LANE_OUT_FILE="$R/lane.out" \
    LANE_RC_FILE="$R/lane.rc" REAL_SLEEP="$REAL_SLEEP" LANE_DELAY="${LANE_DELAY:-}" LANE_KILL="${LANE_KILL:-}" \
    bash "$BLK/$blk.sh" 2>&1)"; RC=$?
}
# full <cwd> <bin> <wait-timeout>: launch, bounded wait, verdict. Sets VERDICT and WAIT_RC.
full() {
  local cwd="${1:-$REPO}" bin="${2:-$BIN}" wt="${3:-20}"
  run_block launch "$cwd" "$bin"; LAUNCH_OUT="$OUT"
  run_block wait "$cwd" "$bin" "$wt"; WAIT_RC=$RC
  run_block verdict "$cwd" "$bin"; VERDICT="$OUT"
}
calls() { grep -c '^called$' "$R/calls"; }
ok_line() { grep -q '^READY_LANE ok' <<<"$VERDICT"; }
want() { [[ -z "$ONLY" || "$ONLY" == "$1" ]]; }
row() {  # <label> <condition-rc> <detail>
  if [[ "$2" == 0 ]]; then pass "$1"; else fail "$1"; dump "launch: $LAUNCH_OUT"; dump "wait rc=$WAIT_RC"; dump "verdict: $VERDICT"; fi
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
    full "$REPO" "$BIN" 3; LANE_KILL=""
    ! ok_line && grep -q '^READY_LANE refuse: no verdict line (killed or reaped)' <<<"$VERDICT" && [[ ! -e "$STATE_DIR/rc" ]]
    row "R12 killed run (launched, no rc file once the lane is gone) -> refuse 'no verdict line'" $?; fi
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
  mrow 11 R16 "wait only for the rc file (ignore the state file)" \
    's.replace("until [ -s \"$D/rc\" ] || ! grep -q '"'"'^launched'"'"' \"$D/state\" 2>/dev/null; do", "until [ -s \"$D/rc\" ]; do")'
  mrow 12 R09 "accept ABORT" 's.replace("\"RATCHET_LANE verdict=ABORT\"*) echo \"READY_LANE refuse: lane ABORT", "\"RATCHET_LANE verdict=ABORT\"*) echo \"READY_LANE ok; lane ABORT")'
  mrow 13 R10 "skip main's CI check on RED" 's.replace("LOG=\"$(gh run view \"${MAIN%% *}\" --log-failed 2>/dev/null)\"", ":")'
  mrow 14 R03 "treat a merge=skipped:fetch-failed PASS as a refusal" 's.replace("echo \"READY_LANE ok stale-base\"", "echo \"READY_LANE refuse: stale-base\"")'
  mrow 15 R18 "call setsid unconditionally" 's.replace("DET=(nohup); command -v setsid >/dev/null 2>&1 && DET=(setsid nohup)", "DET=(setsid nohup)")'
fi

# Anti-vacuity floor, reported without the helpers it backstops. SELFTEST_PASSES is the instrument self-test's pass.
# 3 extraction rows + 18 behaviour rows + 15 mutation rows = 36. A mutant run (RLF_ONLY) executes one row and ends
# here by design: mutation rows score on the named [FAIL] label, never on this exit code.
SELFTEST_PASSES=1
TOTAL=$((PASSES + FAILS - SELFTEST_PASSES))
FLOOR=36
if (( TOTAL < FLOOR )); then
  printf '[FATAL] only %d assertions ran (floor %d) — the suite is not exercising what it claims\n' "$TOTAL" "$FLOOR"
  exit 1
fi
echo ""
echo "=== ready-ratchet-lane-fence: $((PASSES - SELFTEST_PASSES)) passed, $FAILS failed ==="
(( FAILS == 0 )) || exit 1
exit 0
