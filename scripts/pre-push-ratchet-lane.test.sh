#!/usr/bin/env bash
# pre-push-ratchet-lane.test.sh — Guard Contract battery for the #9400 pre-push
# ratchet lane (scripts/pre-push-ratchet-lane.sh).
#
# WHAT IS UNDER TEST. The lane's dispatch contract — every member produces
# exactly one receipt line and one verdict; merged-tree evaluation (members run
# AFTER the in-scratch merge, never on the operator's tree); the degrade/abort
# arms; scratch-worktree lifecycle and cleanup; the git-location env scrub. The
# lane's MEMBERS are not re-verified here (each carries its own suite); the
# member PARITY arm asserts the lane's argv equals the registration's argv.
#
# HOW. Fixture git repos under $TESTROOT (synthesized, cq-test-fixtures-
# synthesized-only): a bare `origin` remote, a `feat-x` branch one commit
# ahead. The member table is substituted wholesale through the shipped
# PREPUSH_LANE_MEMBERS_FILE seam, so the battery drives stub members and never
# runs a real ratchet over a fixture tree. The reorder arm splices the shipped
# script's own marker comments (__MERGE_BLOCK__ / __DISPATCH_BLOCK__) — a
# content anchor the file carries deliberately, not a line-shape guess.
#
# AUTHORING CONSTRAINTS honoured here (each cost a debug cycle somewhere):
#   - never `producer | grep -q` under pipefail — grep a FILE instead
#   - a deliberately-nonzero command gets `rc=0; cmd || rc=$?` on its own line
#   - counters move at the CALL SITE, never inside a verdict helper
#   - assert_fixture_dir is the byte-identical canonical copy
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SUT="$SCRIPT_DIR/pre-push-ratchet-lane.sh"
# Bound isolation: run_lane passes `env "$@"`, so the caller's environment reaches the SUT. A shell holding the ready
# path's retry exports would turn every default-bounds row into a false RED (or a false GREEN); start from none.
unset PREPUSH_LANE_MEMBER_TIMEOUT PREPUSH_LANE_CONDITIONAL_TIMEOUT PREPUSH_LANE_BUDGET PREPUSH_LANE_LOAD_SAMPLE_INTERVAL

PASS=0; FAIL=0; ASSERTED=0
TESTROOT="$(mktemp -d "${TMPDIR:-/tmp}/prepush-lane-suite.XXXXXXXX")" || exit 2

# BYTE-IDENTICAL to plugins/soleur/test/test-helpers.sh's assert_fixture_dir() —
# copied, not sourced, per the suite-side precedent
# (scripts/check-tom4-rls-posture.test.sh). Two repo-global ratchets police the
# fixture-write discipline this enforces.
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
assert_fixture_dir "$TESTROOT"
trap 'rm -rf "$TESTROOT"' EXIT

pass() { printf '  PASS: %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '  FAIL: %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

# Instrument self-test — a suite whose verdict helpers cannot move both counters
# certifies nothing. The probes are subtracted afterwards.
_p0=$PASS; _f0=$FAIL
pass "__selftest-ok" >/dev/null
fail "__selftest-no" >/dev/null 2>&1
if (( PASS != _p0 + 1 || FAIL != _f0 + 1 )); then
  printf 'FATAL: instrument self-test did not move both counters\n' >&2; exit 2
fi
PASS=$_p0; FAIL=$_f0
printf '  (instrument verified; counters reset)\n\n'

[[ -f "$SUT" ]] || { printf 'FATAL: SUT not found: %s\n' "$SUT" >&2; exit 1; }
ASSERTED=$((ASSERTED + 1))

# Hermetic git for every fixture build below — a developer's global config
# (init.templateDir, commit.gpgsign, hooksPath) must not reach the fixtures.
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null

# --- helpers -------------------------------------------------------------------

# g <repo> <git args...> — fixture git with a fixed identity.
g() { git -C "$1" -c user.email=suite@example.com -c user.name=suite "${@:2}"; }

# new_fixture <name> — a fixture repo at $TESTROOT/<name>/repo with a bare origin
# at <name>/origin.git and a `feat-x` branch one commit ahead of origin/main.
# Sets F (repo path) and FD (case dir) — global by name, because printing the
# pair breaks under a whitespace TMPDIR.
new_fixture() {
  local d="$TESTROOT/$1"
  assert_fixture_dir "$d"
  [[ -d "$TESTROOT/tmpl.plain" ]] || _fixture_build "$TESTROOT/tmpl.plain"
  _fixture_copy "$TESTROOT/tmpl.plain" "$d"
  F="$d/repo"; FD="$d"
}
# _fixture_copy <template> <case dir> — the template's repo and origin copied whole, origin's url re-pointed at the copy's own
# bare repo (a copy still naming the template's origin would let one case push into the next).
# The template's checksum is taken before its first copy and compared at the end of the suite.
_tmpl_sum() { ( cd "$1" && { find . -printf '%P %m %y %l\n'; find . -type f -exec cksum {} +; } | LC_ALL=C sort ) | cksum; }
_fixture_copy() {
  local t="$1" d="$2"
  assert_fixture_dir "$t"
  [[ -e "$t.sum" ]] || _tmpl_sum "$t" > "$t.sum"
  assert_fixture_dir "$d"
  mkdir -p "$d"
  cp -a "$t/." "$d/"
  git -C "$d/repo" remote set-url origin "$d/origin.git"
}
# _fixture_build <dir> — the one real build the copies come from.
_fixture_build() {
  local d="$1"
  assert_fixture_dir "$d"
  mkdir -p "$d"
  git init -q -b main "$d/repo"; git -C "$d/repo" config maintenance.auto false  # no background git in a checksummed template
  git init -q --bare "$d/origin.git"; git -C "$d/origin.git" config receive.autogc false  # nor after a push into it
  g "$d/repo" remote add origin "$d/origin.git"
  printf 'seed\n' > "$d/repo/seed.txt"
  g "$d/repo" add seed.txt
  g "$d/repo" commit -qm seed
  g "$d/repo" push -q origin main
  g "$d/repo" fetch -q origin
  g "$d/repo" checkout -qb feat-x
  printf 'branch\n' > "$d/repo/branch-file.txt"
  g "$d/repo" add branch-file.txt
  g "$d/repo" commit -qm branch-work
}

# write_members <file> — stub member table from stdin rows `name|tier|argv`.
write_members() {
  local f="$1"
  assert_fixture_dir "$f"
  cat > "$f"
}

# stub <path> <body-lines...> — write an executable stub member script.
stub() {
  local f="$1"; shift
  assert_fixture_dir "$f"
  printf '#!/usr/bin/env bash\n' > "$f"
  printf '%s\n' "$@" >> "$f"
  chmod +x "$f"
}

SEQ=0
LANE_RC=0; LANE_OUT=""
# run_lane <repo> <members-file> [ENV=val ...] — runs the SUT with cwd=<repo>.
run_lane() {
  local repo="$1" mf="$2"; shift 2
  LANE_OUT="$TESTROOT/lane-out.$((SEQ))"; SEQ=$((SEQ + 1))
  assert_fixture_dir "$LANE_OUT"
  LANE_RC=0
  ( cd "$repo" && env "$@" PREPUSH_LANE_MEMBERS_FILE="$mf" SOLEUR_SCRATCH_ROOT="$TESTROOT/scratchbase" bash "$SUT" ) \
    >"$LANE_OUT" 2>&1 || LANE_RC=$?
}

worktree_count() { git -C "$1" worktree list | grep -c .; }

# grep wrapper for receipt assertions — file operand, never a pipe.
has() { grep -qF "$1" "$LANE_OUT"; }

# _wf <name> <on-block> — writes $F/.github/workflows/<name>.yml: one workflow
# whose single run: step executes test-<name>.sh (arm 13o).
_wf() {
  assert_fixture_dir "$F"
  printf '%s\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: bash tests/scripts/test-%s.sh\n' \
    "$2" "$1" > "$F/.github/workflows/$1.yml"
}

# _steps <name> <steps body> — writes $F/.github/workflows/<name>.yml: one
# pull_request workflow with that steps: list (arm 13r).
_steps() {
  assert_fixture_dir "$F"
  printf 'on: pull_request\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n%s\n' "$2" > "$F/.github/workflows/$1.yml"
}

# Re-emit the operand guard AFTER the last function definition: the provenance
# scanner's guard window opens at the nearest enclosing function head, so the
# assertion beside the TESTROOT binding above is invisible to the arm code
# below and every $TESTROOT-chained write in the arms would read unguarded.
assert_fixture_dir "$TESTROOT"

# --- Arm 1: --print-members is a pure print ------------------------------------
# Runs OUTSIDE any repository: any hidden fetch/worktree/git dependence would
# exit non-zero. The member table must name the conditional member.
printf '== arm 1: --print-members\n'
PRC=0
( cd "$TESTROOT" && bash "$SUT" --print-members ) > "$TESTROOT/pm.out" 2>&1 || PRC=$?
if [[ $PRC -eq 0 ]] && grep -qF 'test-affected-kb-consumers' "$TESTROOT/pm.out" \
   && grep -qF 'grep-q-pipe-guard' "$TESTROOT/pm.out" \
   && grep -qF 'lint-trap-tempfile-ownership' "$TESTROOT/pm.out"; then
  pass "print-members exits 0 outside a repo and names the member set"
else
  fail "print-members rc=$PRC; out: $(head -5 "$TESTROOT/pm.out")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 2: clean branch, all stubs pass ---------------------------------------
printf '== arm 2: clean run PASS + non-mutation\n'
new_fixture a2
write_members "$FD/members.txt" <<'EOF'
stub-a|fast|bash STUBDIR/stub-a.sh
stub-b|fast|bash STUBDIR/stub-b.sh
EOF
sed -i "s|STUBDIR|$FD|g" "$FD/members.txt"
stub "$FD/stub-a.sh" 'exit 0'
stub "$FD/stub-b.sh" 'exit 0'
_head_before="$(g "$F" rev-parse HEAD)"
_status_before="$(git -C "$F" status --porcelain)"
_wt_before="$(worktree_count "$F")"
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'member=stub-a' && has 'member=stub-b' \
   && has 'merge=ok' && grep -qE 'RATCHET_LANE verdict=PASS' "$LANE_OUT"; then
  pass "clean run: exit 0, per-member receipt, merge=ok, verdict=PASS"
else
  fail "clean run rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if [[ "$(g "$F" rev-parse HEAD)" == "$_head_before" ]] \
   && [[ "$(git -C "$F" status --porcelain)" == "$_status_before" ]] \
   && [[ "$(worktree_count "$F")" == "$_wt_before" ]]; then
  pass "non-mutation: branch tip, working tree and worktree list are identical after a run"
else
  fail "non-mutation: HEAD/status/worktree-list changed across the lane run"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 3: merged-tree evaluation (F1) + reorder mutant -----------------------
printf '== arm 3: merged-tree evaluation + reorder mutant\n'
new_fixture a3
# main gains a marker AFTER the branch forked — invisible to the unmerged tree.
g "$F" checkout -q main
printf 'trip\n' > "$F/main-marker.txt"
g "$F" add main-marker.txt
g "$F" commit -qm main-marker
g "$F" push -q origin main
g "$F" checkout -q feat-x
stub "$FD/hw-stub.sh" '[[ -f main-marker.txt ]] && exit 1; exit 0'
write_members "$FD/members.txt" <<EOF
highwater-stub|fast|bash $FD/hw-stub.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'member=highwater-stub' && has 'verdict=RED'; then
  pass "merged-tree eval: member reds only where main's marker landed — F1 class covered"
else
  fail "merged-tree eval: rc=$LANE_RC expected 1; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# Reorder mutant: dispatch members BEFORE the in-scratch merge — the shipped
# order is the mechanism under test, so the mutant must MISS the marker. The
# splice is anchored on the marker comments the SUT carries deliberately.
_mbs="$(grep -nF '__MERGE_BLOCK_BEGIN__' "$SUT" | cut -d: -f1 || true)"
_mbe="$(grep -nF '__MERGE_BLOCK_END__' "$SUT" | cut -d: -f1 || true)"
_dbs="$(grep -nF '__DISPATCH_BLOCK_BEGIN__' "$SUT" | cut -d: -f1 || true)"
_dbe="$(grep -nF '__DISPATCH_BLOCK_END__' "$SUT" | cut -d: -f1 || true)"
if [[ -z "$_mbs" || -z "$_mbe" || -z "$_dbs" || -z "$_dbe" ]] \
   || ! (( _mbs < _mbe && _mbe < _dbs && _dbs < _dbe )); then
  printf 'FATAL: SUT marker layout changed (mbs=%s mbe=%s dbs=%s dbe=%s) — the reorder arm cannot splice\n' \
    "$_mbs" "$_mbe" "$_dbs" "$_dbe" >&2
  exit 2
fi
MUT="$FD/lane-mutant.sh"
{
  head -n "$((_mbs - 1))" "$SUT"
  sed -n "${_dbs},${_dbe}p" "$SUT"
  sed -n "${_mbs},${_mbe}p" "$SUT"
  tail -n "+$((_dbe + 1))" "$SUT"
} > "$MUT"
# The mutant resolves its scratch lib relative to its own path — give it one.
mkdir -p "$FD/lib"
cp "$REPO_ROOT/scripts/lib/scratch-root.sh" "$FD/lib/scratch-root.sh"
MRC=0
( cd "$F" && env PREPUSH_LANE_MEMBERS_FILE="$FD/members.txt" SOLEUR_SCRATCH_ROOT="$TESTROOT/scratchbase" bash "$MUT" ) \
  > "$TESTROOT/mut.out" 2>&1 || MRC=$?
if [[ $MRC -eq 0 ]] && grep -qF 'verdict=PASS' "$TESTROOT/mut.out"; then
  pass "reorder mutant misses the merged-only marker — dispatch-after-merge is load-bearing"
else
  fail "reorder mutant rc=$MRC (expected 0+PASS — a RED mutant proves the row never tested ordering); $(tail -8 "$TESTROOT/mut.out")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 4: conditional tier triggers (F2) --------------------------------------
printf '== arm 4: conditional tier\n'
# (a) branch touches a suite file carrying a knowledge-base/ literal -> fires.
new_fixture a4a
mkdir -p "$F/scripts"
cat > "$F/scripts/kb-reader.test.sh" <<'LEAF'
#!/usr/bin/env bash
# reads knowledge-base/ paths
echo kb
LEAF
g "$F" add scripts/kb-reader.test.sh
g "$F" commit -qm kb-suite
stub "$FD/kbc.sh" 'echo stub-kb-consumers; exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'member=test-affected-kb-consumers' && has 'verdict=RED'; then
  pass "conditional tier fires on a kb-reading suite in the branch diff — F2 class covered"
else
  fail "conditional trigger (a): rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (b) the merge delta adds a scripts/*.baseline.txt -> trigger fires.
new_fixture a4b
mkdir -p "$F/scripts"
g "$F" checkout -q main
printf '42\n' > "$F/scripts/new.baseline.txt"
g "$F" add scripts/new.baseline.txt
g "$F" commit -qm new-baseline
g "$F" push -q origin main
g "$F" checkout -q feat-x
stub "$FD/kbc.sh" 'exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'member=test-affected-kb-consumers' && has 'verdict=RED'; then
  pass "conditional tier fires on a new baseline arriving via the merge delta"
else
  fail "conditional trigger (b): rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (c) branch touches a declared input of the ratchet -> trigger fires.
new_fixture a4c
mkdir -p "$F/scripts"
printf '#!/usr/bin/env bash\n# touched by the branch\n' > "$F/scripts/test-all.sh"
g "$F" add scripts/test-all.sh
g "$F" commit -qm touch-runner
stub "$FD/kbc.sh" 'exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'member=test-affected-kb-consumers'; then
  pass "conditional tier fires when the ratchet's declared inputs moved"
else
  fail "conditional trigger (c): rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (d) no trigger -> SKIP receipt, lane still PASS.
new_fixture a4d
stub "$FD/kbc.sh" 'exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'member=test-affected-kb-consumers' && has 'verdict=SKIP' \
   && has 'verdict=PASS'; then
  pass "conditional tier prints SKIP with a reason when no trigger fired"
else
  fail "conditional skip arm: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (e) a NON-suite file carrying a knowledge-base/ literal must NOT fire the
# trigger — the pre-narrowing any-file grep fired on ~73% of commits (every
# docs/plan/spec touch) and collapsed the lane's 1-2 min cost contract.
new_fixture a4e
mkdir -p "$F/docs"
printf '# Notes\nsee knowledge-base/ for conventions\n' > "$F/docs/notes.md"
g "$F" add docs/notes.md
g "$F" commit -qm docs-kb-literal
stub "$FD/kbc.sh" 'exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'member=test-affected-kb-consumers' && has 'reason=no-trigger' \
   && has 'verdict=PASS'; then
  pass "conditional tier ignores kb/ literals in non-suite files"
else
  fail "conditional trigger (e) non-suite kb literal: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (f) a suite whose kb/ read ALREADY exists at the merge base must NOT fire —
# that read is already counted in the consumer baseline; only a NEW read in
# the diff can newly fail it. The branch edits an unrelated line.
new_fixture a4f
g "$F" checkout -q main
mkdir -p "$F/scripts"
cat > "$F/scripts/kb-reader.test.sh" <<'LEAF'
#!/usr/bin/env bash
# reads knowledge-base/ paths
echo kb
LEAF
g "$F" add scripts/kb-reader.test.sh
g "$F" commit -qm kb-suite-on-main
g "$F" push -q origin main
g "$F" checkout -q feat-x
g "$F" reset -q --hard origin/main
printf '# touched by the branch\n' >> "$F/scripts/kb-reader.test.sh"
g "$F" add scripts/kb-reader.test.sh
g "$F" commit -qm tweak-suite-comment
stub "$FD/kbc.sh" 'exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'member=test-affected-kb-consumers' && has 'reason=no-trigger' \
   && has 'verdict=PASS'; then
  pass "conditional tier ignores a kb/ read that already existed at the merge base"
else
  fail "conditional trigger (f) pre-existing kb read: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (g) the narrowing's positive arm: a suite that GAINS a knowledge-base/ read in
# the branch diff fires the member — (e)/(f) are only safe because the added-
# lines predicate still sees this shape.
new_fixture a4g
g "$F" checkout -q main
mkdir -p "$F/scripts"
printf '#!/usr/bin/env bash\necho plain\n' > "$F/scripts/plain.test.sh"
g "$F" add scripts/plain.test.sh
g "$F" commit -qm plain-suite
g "$F" push -q origin main
g "$F" checkout -q feat-x
g "$F" reset -q --hard origin/main
printf '# now also reads knowledge-base/ state\n' >> "$F/scripts/plain.test.sh"
g "$F" add scripts/plain.test.sh
g "$F" commit -qm suite-gains-kb-read
stub "$FD/kbc.sh" 'echo stub-kb-consumers; exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'member=test-affected-kb-consumers' && has 'verdict=RED'; then
  pass "conditional tier fires when a branch diff adds a kb/ read to a suite"
else
  fail "conditional trigger (g) suite gaining kb read: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (h) the added-lines predicate's REMOVAL side: a suite whose branch diff only
# deletes a kb/ read must not fire — a "grep all diff lines" mutant would see
# the `-` line and falsely fire.
new_fixture a4h
g "$F" checkout -q main
mkdir -p "$F/scripts"
cat > "$F/scripts/kb-reader.test.sh" <<'LEAF'
#!/usr/bin/env bash
# reads knowledge-base/ paths
echo kb
LEAF
g "$F" add scripts/kb-reader.test.sh
g "$F" commit -qm kb-suite-on-main
g "$F" push -q origin main
g "$F" checkout -q feat-x
g "$F" reset -q --hard origin/main
sed -i '/knowledge-base/d' "$F/scripts/kb-reader.test.sh"
g "$F" add scripts/kb-reader.test.sh
g "$F" commit -qm suite-drops-kb-read
stub "$FD/kbc.sh" 'exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'member=test-affected-kb-consumers' && has 'reason=no-trigger' \
   && has 'verdict=PASS'; then
  pass "conditional tier ignores a suite whose diff only removes a kb/ read"
else
  fail "conditional trigger (h) kb-read removal: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (i)-(l) the declared inputs follow the RUNNER's entry grammar (a trailing `/`
# is a directory prefix, `glob:` a pattern through scripts/lib/affected-glob.sh,
# anything else an exact path). The lane once matched every entry by whole line
# (`grep -qxF`), so no `glob:` entry could ever fire (#13336 follow-up).
# (i) branch side: a path matching a `glob:` entry fires input-moved.
new_fixture a4i
mkdir -p "$F/scripts"
printf '#!/usr/bin/env bash\necho floor\n' > "$F/scripts/guard-vacuity-floor.test.sh"
g "$F" add scripts/guard-vacuity-floor.test.sh
g "$F" commit -qm glob-input-on-branch
stub "$FD/kbc.sh" 'exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'trigger=input-moved:glob:scripts/*guard-vacuity-floor.test*.sh' \
  && ! has 'kb-trigger=degraded'; then
  pass "conditional tier fires on a branch path matching a glob: input"
else
  fail "conditional trigger (i) branch glob input: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# (l) mutant: the whole-line matcher this replaced must MISS (i)'s fixture, or
# (i) never tested the grammar. Same fixture and members as (i).
MUT="$FD/lane-mutant.sh"
# shellcheck disable=SC2016 # the $f/$BRANCH_ALL text is the literal call site, not an expansion
sed -e 's/kb_input_hit "\$f" "\$BRANCH_ALL" || kb_input_hit "\$f" "\$MAIN_CHANGES"/grep -qxF "$f" "$BRANCH_ALL" || grep -qxF "$f" "$MAIN_CHANGES"/' \
  "$SUT" > "$MUT"
if cmp -s "$SUT" "$MUT"; then
  printf 'FATAL: matcher call site not found — the (l) mutant cannot splice\n' >&2
  exit 2
fi
mkdir -p "$FD/lib"
cp "$REPO_ROOT/scripts/lib/scratch-root.sh" "$FD/lib/scratch-root.sh"
cp "$REPO_ROOT/scripts/lib/affected-glob.sh" "$FD/lib/affected-glob.sh"
MRC=0
( cd "$F" && env PREPUSH_LANE_MEMBERS_FILE="$FD/members.txt" SOLEUR_SCRATCH_ROOT="$TESTROOT/scratchbase" bash "$MUT" ) \
  > "$TESTROOT/mut-l.out" 2>&1 || MRC=$?
if [[ $MRC -eq 0 ]] && grep -qF 'reason=no-trigger' "$TESTROOT/mut-l.out"; then
  pass "whole-line matcher mutant misses the glob input — the grammar is load-bearing"
else
  fail "(l) mutant rc=$MRC (expected 0 + no-trigger); $(tail -8 "$TESTROOT/mut-l.out")"
fi
ASSERTED=$((ASSERTED + 1))
# (l2) the classifier absent: the unmodified lane still fires on (i)'s fixture
# (fail WIDE) and says so in a line of its own, so a fail-wide match is never
# indistinguishable from a real hit.
mkdir -p "$FD/nolib/lib"
cp "$SUT" "$FD/nolib/lane.sh"
cp "$REPO_ROOT/scripts/lib/scratch-root.sh" "$FD/nolib/lib/"
NRC=0
( cd "$F" && env PREPUSH_LANE_MEMBERS_FILE="$FD/members.txt" SOLEUR_SCRATCH_ROOT="$TESTROOT/scratchbase" bash "$FD/nolib/lane.sh" ) \
  > "$TESTROOT/nolib-l2.out" 2>&1 || NRC=$?
if [[ $NRC -eq 1 ]] && grep -qF 'RATCHET_LANE kb-trigger=degraded reason=no-glob-classifier' "$TESTROOT/nolib-l2.out" \
  && grep -qF 'trigger=input-moved:' "$TESTROOT/nolib-l2.out"; then
  pass "no classifier: the trigger fails wide and the receipt marks it degraded"
else
  fail "(l2) no-classifier rc=$NRC (expected 1 + degraded marker); $(tail -8 "$TESTROOT/nolib-l2.out")"
fi
ASSERTED=$((ASSERTED + 1))

# (j) main side: the same glob-matching path arriving on main fires too.
new_fixture a4j
g "$F" checkout -q main
mkdir -p "$F/scripts"
printf '#!/usr/bin/env bash\necho floor\n' > "$F/scripts/guard-vacuity-floor.test.sh"
g "$F" add scripts/guard-vacuity-floor.test.sh
g "$F" commit -qm glob-input-on-main
g "$F" push -q origin main
g "$F" checkout -q feat-x
stub "$FD/kbc.sh" 'exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'trigger=input-moved:glob:scripts/*guard-vacuity-floor.test*.sh'; then
  pass "conditional tier fires on a main-side path matching a glob: input"
else
  fail "conditional trigger (j) main glob input: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (k) the named exclusion: a knowledge-base/-only change on BOTH sides does not
# fire. 102 of 109 main commits (UTC days 2026-11-26..12-02, at 9c4d5188f6) touched
# knowledge-base/, so matching it would run the 4-11 min member on nearly every push (CTO ruling,
# option B); CI's runner still matches it.
new_fixture a4k
g "$F" checkout -q main
mkdir -p "$F/knowledge-base/project"
printf '# main note\n' > "$F/knowledge-base/project/main-note.md"
g "$F" add knowledge-base/project/main-note.md
g "$F" commit -qm kb-on-main
g "$F" push -q origin main
g "$F" checkout -q feat-x
mkdir -p "$F/knowledge-base/project"
printf '# branch note\n' > "$F/knowledge-base/project/branch-note.md"
g "$F" add knowledge-base/project/branch-note.md
g "$F" commit -qm kb-on-branch
stub "$FD/kbc.sh" 'exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'member=test-affected-kb-consumers' && has 'reason=no-trigger' \
   && has 'verdict=PASS'; then
  pass "a knowledge-base/-only change does not fire the conditional tier (named exclusion)"
else
  fail "conditional trigger (k) kb exclusion: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (m) kb_input_hit grammar rows, driven directly: exact, directory prefix, and
# each glob class, each with a hit AND a miss so neither "always" nor "never"
# survives an arm. The prefix arm has no live non-excluded entry today, so only
# these rows pin it. A verdict other than rc 0/1 is recorded as-is and reds.
KIH="$TESTROOT/kih.sh"
{
  printf '# shellcheck shell=bash\n'
  sed -n '/^kb_input_hit() {/,/^}/p' "$SUT"
} > "$KIH"
grep -q '^kb_input_hit() {' "$KIH" || { printf 'FATAL: kb_input_hit not found in SUT\n' >&2; exit 2; }
LST="$TESTROOT/kih-list.txt"
printf '%s\n' 'a/b.txt' 'dir/sub/x.md' 'scripts/x-floor.test.sh' 'root.test.sh' 'foo/x' > "$LST"
_kih_rows=0; _kih_bad=""
while IFS='|' read -r _want _entry; do
  _got=0
  # shellcheck source=/dev/null
  ( source "$REPO_ROOT/scripts/lib/affected-glob.sh"; source "$KIH"; kb_input_hit "$_entry" "$LST" ) || _got=$?
  _kih_rows=$((_kih_rows + 1))
  [[ "$_got" == "$_want" ]] || _kih_bad+=" [$_entry want=$_want got=$_got]"
done <<'ROWS'
0|a/b.txt
1|a/b
0|dir/
1|di/
0|glob:scripts/*floor.test*.sh
1|glob:scripts/*nope*.sh
0|glob:*.test.sh
1|glob:*.md
0|glob:a/b.txt
1|glob:zz/absent.txt
1|sub/
0|glob:scripts/?x.sh
0|glob:foo/
ROWS
if [[ $_kih_rows -eq 13 && -z "$_kih_bad" ]]; then
  pass "kb_input_hit follows the runner grammar on all 13 rows"
else
  fail "kb_input_hit grammar rows ($_kih_rows/13):$_kih_bad"
fi
ASSERTED=$((ASSERTED + 1))
# (m2) classifier absent: without affected-glob.sh every glob entry must match
# (fail WIDE), never silently go dead.
_got=0
# shellcheck source=/dev/null
( unset -f _affected_glob_split 2>/dev/null; source "$KIH"; kb_input_hit 'glob:zz/*.nope' "$LST" ) || _got=$?
if [[ "$_got" == 0 ]]; then
  pass "kb_input_hit matches every glob entry when the classifier is absent"
else
  fail "kb_input_hit with no classifier: rc=$_got (want 0, fail-wide)"
fi
ASSERTED=$((ASSERTED + 1))
# (m3) (m) drives the EXTRACTED text, so a second definition later in the SUT
# would win at runtime unseen. Exactly one definition, in either syntax.
if [[ "$(grep -cE '^[[:space:]]*(function[[:space:]]+)?kb_input_hit[[:space:]]*(\(\))?[[:space:]]*[{(]' "$SUT")" -eq 1 ]]; then
  pass "kb_input_hit is defined exactly once in the SUT"
else
  fail "kb_input_hit definition count != 1 — (m) would test a shadowed copy"
fi
ASSERTED=$((ASSERTED + 1))
# (m4) DIFFERENTIAL against the runner itself, on every live KB_CONSUMERS_INPUTS
# entry: the runner's own `_affected_add_declared_edge` mints the edges (live
# tree, so its directory probes are real) and its own `_diff_edge_hit` matches
# them, both EXTRACTED from scripts/test-all.sh, never restated. Each entry is
# probed with synthesized hit and miss paths; any verdict split reds. A new
# entry whose shape the lane reads differently fails here first.
RUNNER="$REPO_ROOT/scripts/test-all.sh"
DIFF_SRC="$TESTROOT/kih-diff.sh"
{
  printf '# shellcheck shell=bash\n'
  awk '/^_affected_in_list\(\) \{/{f=1} f{print} f && /^_affected_add_edge\(\) \{/{g=1} g && /^\}/{exit}' "$RUNNER"
  sed -n '/^_diff_edge_hit() {/,/^}/p' "$RUNNER"
  cat "$KIH"
  cat <<'DIFFBODY'
_NL=$'\n'
lst="$1"; shift
bad=""; n=0
for e in "$@"; do
  case "$e" in
    glob:*) p="${e#glob:}"; cands=("${p//\*/zz}" "${p//\*/a\/b}" "${p%%\**}zz-miss.none" "zz/${p//\*/zz}") ;;
    */)     cands=("${e}x.sh" "${e%/}x/y.sh" "zz/${e}x.sh") ;;
    *)      cands=("$e" "${e}.orig" "zz/$e" "${e%/*}/zz-miss.none") ;;
  esac
  _AC_EDGES=(); _AC_ESET=""
  _affected_add_declared_edge "$e"
  for c in "${cands[@]}"; do
    printf '%s\n' "$c" > "$lst"
    _diff_names="$c"; _DEH_SRC=$'\001'
    r=1
    for ed in "${_AC_EDGES[@]}"; do _diff_edge_hit "${ed#^}" && { r=0; break; }; done
    l=0; kb_input_hit "$e" "$lst" || l=$?
    n=$((n + 1))
    [[ "$r" == "$l" ]] || bad+=" [$e <- $c runner=$r lane=$l]"
  done
done
printf 'rows=%s\n' "$n"
[[ -z "$bad" ]] || { printf 'split:%s\n' "$bad"; exit 1; }
DIFFBODY
} > "$DIFF_SRC"
mapfile -t _live_inputs < <(sed -n '/^KB_CONSUMERS_INPUTS=(/,/^)/p' "$SUT" | grep -oE '"[^"]+"' | tr -d '"')
_drc=0
_dout="$(cd "$REPO_ROOT" && bash -c 'source scripts/lib/affected-glob.sh; source "$0" "$@"' \
  "$DIFF_SRC" "$TESTROOT/kih-diff-list.txt" "${_live_inputs[@]}" 2>&1)" || _drc=$?
_drows="$(sed -n 's/^rows=\([0-9][0-9]*\)$/\1/p' <<<"$_dout")"
if [[ "$_drc" == 0 && ${#_live_inputs[@]} -ge 40 && "${_drows:-0}" -ge $(( ${#_live_inputs[@]} * 3 )) ]]; then
  pass "kb_input_hit agrees with the runner's extracted mint+hit on ${_drows} live-input rows"
else
  fail "kb_input_hit vs runner differential (rc=$_drc inputs=${#_live_inputs[@]} rows=${_drows:-?}): $(tail -c 600 <<<"$_dout")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 5: dispatch vacuity ----------------------------------------------------
printf '== arm 5: dispatch vacuity\n'
new_fixture a5
: > "$FD/members.txt"
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -ne 0 ]] && has 'verdict=RED'; then
  pass "an empty member table cannot pass — dispatch refuses to certify nothing"
else
  fail "vacuity: rc=$LANE_RC expected non-zero+RED; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 6: two failing members, both reported ---------------------------------
printf '== arm 6: stop-at-first is the defect\n'
new_fixture a6
stub "$FD/f1.sh" 'exit 1'
stub "$FD/f2.sh" 'exit 1'
write_members "$FD/members.txt" <<EOF
first|fast|bash $FD/f1.sh
second|fast|bash $FD/f2.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'member=first' && has 'member=second' \
   && [[ "$(grep -c 'verdict=RED' "$LANE_OUT")" -ge 2 ]]; then
  pass "both failing members are reported — no stop-at-first dispatch"
else
  fail "stop-at-first: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 7: fetch failure degrades, members still run ---------------------------
printf '== arm 7: fetch failure degrade\n'
new_fixture a7
g "$F" remote set-url origin "$FD/does-not-exist.git"
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'merge=skipped' && has 'member=stub-pass' && has 'verdict=PASS'; then
  pass "fetch failure: merge=skipped receipt, members still evaluate the unmerged tree"
else
  fail "fetch degrade: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 8: worktree-add failure is an ABORT, never a pass ----------------------
printf '== arm 8: worktree-add failure\n'
new_fixture a8
mkdir -p "$FD/notempty"
printf 'x\n' > "$FD/notempty/occupied"
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
LANE_OUT="$TESTROOT/lane-out.$((SEQ))"; SEQ=$((SEQ + 1))
LANE_RC=0
( cd "$F" && env PREPUSH_LANE_MEMBERS_FILE="$FD/members.txt" SOLEUR_SCRATCH_ROOT="$TESTROOT/scratchbase" \
    PREPUSH_LANE_WORKTREE_DIR="$FD/notempty" bash "$SUT" ) >"$LANE_OUT" 2>&1 || LANE_RC=$?
if [[ $LANE_RC -eq 2 ]] && has 'verdict=ABORT'; then
  pass "worktree-add failure exits 2 with verdict=ABORT — infra abort is not a pass"
else
  fail "worktree-add failure: rc=$LANE_RC expected 2+ABORT; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 9: PASS text with non-zero rc is RED ----------------------------------
printf '== arm 9: verdict is the exit code, never the banner\n'
new_fixture a9
stub "$FD/liar.sh" 'echo PASS; exit 1'
write_members "$FD/members.txt" <<EOF
liar|fast|bash $FD/liar.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'member=liar' && has 'verdict=RED'; then
  pass "a member printing PASS and exiting 1 is scored RED — verdicts read rc, not banners"
else
  fail "banner-vs-rc: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 10: must-PASS non-canonical member order --------------------------------
printf '== arm 10: must-pass, non-canonical order\n'
new_fixture a10
stub "$FD/p1.sh" 'exit 0'
stub "$FD/p2.sh" 'exit 0'
stub "$FD/p3.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
zz-last|fast|bash $FD/p3.sh
aa-first|fast|bash $FD/p1.sh
mm-mid|fast|bash $FD/p2.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'verdict=PASS'; then
  pass "all-green run on a non-canonical member order — the lane is not a reject-everything stub"
else
  fail "must-pass: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 11: merge conflict -> distinct verdict, cleanup -------------------------
printf '== arm 11: merge conflict\n'
new_fixture a11
g "$F" checkout -q main
printf 'main-side\n' > "$F/conflict.txt"
g "$F" add conflict.txt
g "$F" commit -qm main-conflict
g "$F" push -q origin main
g "$F" checkout -q feat-x
printf 'branch-side\n' > "$F/conflict.txt"
g "$F" add conflict.txt
g "$F" commit -qm branch-conflict
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
_wt_before="$(worktree_count "$F")"
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 2 ]] && has 'verdict=MERGE_CONFLICT'; then
  pass "merge conflict: exit 2 with verdict=MERGE_CONFLICT — distinct from member RED"
else
  fail "merge conflict: rc=$LANE_RC expected 2+MERGE_CONFLICT; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if [[ "$(worktree_count "$F")" == "$_wt_before" ]]; then
  pass "merge-conflict arm leaves no scratch worktree behind"
else
  fail "merge-conflict arm leaked a scratch worktree"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 12: git-location + ambient env scrub reaches members -------------------
printf '== arm 12: env scrub\n'
new_fixture a12
stub "$FD/env-probe.sh" \
  'if env | grep -cE >/dev/null "^(GIT_DIR|GIT_INDEX_FILE|GIT_WORK_TREE|GIT_COMMON_DIR|GIT_OBJECT_DIRECTORY|GIT_ALTERNATE_OBJECT_DIRECTORIES|GIT_NAMESPACE|GIT_TEMPLATE_DIR|GIT_EXEC_PATH|SSH_ASKPASS|CI|GITHUB_ACTIONS|LEFTHOOK|GIT_TRACE)="; then exit 1; fi' \
  'exit 0'
write_members "$FD/members.txt" <<EOF
env-probe|fast|bash $FD/env-probe.sh
EOF
LANE_OUT="$TESTROOT/lane-out.$((SEQ))"; SEQ=$((SEQ + 1))
LANE_RC=0
( cd "$F" && env PREPUSH_LANE_MEMBERS_FILE="$FD/members.txt" SOLEUR_SCRATCH_ROOT="$TESTROOT/scratchbase" \
    GIT_DIR="$F/.git" GIT_INDEX_FILE="$F/.git/index" GIT_TRACE=1 CI=1 GITHUB_ACTIONS=true \
    LEFTHOOK=1 SSH_ASKPASS=/bin/false bash "$SUT" ) >"$LANE_OUT" 2>&1 || LANE_RC=$?
if [[ $LANE_RC -eq 0 ]] && has 'verdict=PASS'; then
  pass "members see none of the git-location/ambient vars the hook runtime exports"
else
  fail "env scrub: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 13: branch-touched tier env shaping (F4/F5 shape) ----------------------
printf '== arm 13: branch-touched tier\n'
# (i) a branch-added suite file runs inside the deps-free, disk-backed-TMPDIR
# scratch: the leaf asserts the shape it was promised and exits 0 only there.
new_fixture a13a
mkdir -p "$F/tests/scripts"
cat > "$F/tests/scripts/test-envleaf.sh" <<'LEAF'
#!/usr/bin/env bash
set -euo pipefail
[[ -z "${CI:-}" ]] || { echo "CI leaked into branch tier" >&2; exit 1; }
[[ -z "${GITHUB_ACTIONS:-}" ]] || { echo "GITHUB_ACTIONS leaked" >&2; exit 1; }
[[ ! -d apps/web-platform/node_modules ]] || { echo "node_modules present in scratch" >&2; exit 1; }
# TMPDIR is pinned to the scratch's SIBLING dir — disk-backed but outside the
# worktree, so a fixture's mktemp root does not resolve git against the scratch.
[[ "$TMPDIR" == "$(dirname "$PWD")/lane-tmp" ]] || { echo "TMPDIR not pinned to the lane scratch sibling: $TMPDIR" >&2; exit 1; }
# and the pin must be outside any repository:
git -C "$TMPDIR" rev-parse --git-dir >/dev/null 2>&1 && { echo "TMPDIR resolves inside a repo" >&2; exit 1; }
exit 0
LEAF
g "$F" add tests/scripts/test-envleaf.sh
g "$F" commit -qm env-leaf
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
LANE_OUT="$TESTROOT/lane-out.$((SEQ))"; SEQ=$((SEQ + 1))
LANE_RC=0
( cd "$F" && env PREPUSH_LANE_MEMBERS_FILE="$FD/members.txt" SOLEUR_SCRATCH_ROOT="$TESTROOT/scratchbase" \
    CI=1 GITHUB_ACTIONS=true bash "$SUT" ) >"$LANE_OUT" 2>&1 || LANE_RC=$?
# The member's own verdict must be pinned — `member=test-envleaf` + a terminal
# `verdict=PASS` is satisfied by a SKIP receipt + green member (the "skip every
# branch member" mutant survives that shape), so assert the branch-tier PASS.
if [[ $LANE_RC -eq 0 ]] && has 'member=test-envleaf tier=branch verdict=PASS' \
   && has 'verdict=PASS'; then
  pass "branch tier runs the diff's suite in a scrubbed, deps-free, TMPDIR-pinned scratch"
else
  fail "branch-tier shaping: rc=$LANE_RC; out: $(tail -12 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# The fixture carries no scripts/test-all.sh, so the membership probe degrades
# — the receipt must say so, and the suite above still ran (fail toward
# coverage, never silently toward skip).
if has 'membership-probe=degraded'; then
  pass "a missing runner degrades the membership probe with a named receipt"
else
  fail "enumerate-degrade receipt missing; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# (ii) a branch-touched suite that fails there reds the lane and is named.
new_fixture a13b
mkdir -p "$F/tests/scripts"
printf '#!/usr/bin/env bash\nexit 1\n' > "$F/tests/scripts/test-redleaf.sh"
# T8 (#14096): no runner, so membership is degraded — a workflow that runs the
# suite must not license a ci-step-only SKIP; the suite still dispatches.
mkdir -p "$F/.github/workflows"
printf 'on: pull_request\njobs:\n  a:\n    steps:\n      - run: bash tests/scripts/test-redleaf.sh\n' > "$F/.github/workflows/ci-step.yml"
g "$F" add tests/scripts/test-redleaf.sh .github/workflows/ci-step.yml
g "$F" commit -qm red-leaf
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'member=test-redleaf tier=branch verdict=RED' \
   && ! has 'reason=ci-step-only'; then
  pass "a failing branch-touched suite reds the lane and is named in the receipt (degraded membership: no ci-step-only skip)"
else
  fail "branch-tier red: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# (ii-b) a branch that touches only sourced fragments of the split sweep runs its driver, once (#13099).
new_fixture a13frag
mkdir -p "$F/tests/scripts/argv-bearer-sweep"
printf '#!/usr/bin/env bash\nexit 0\n' > "$F/tests/scripts/test-argv-bearer-sweep.sh"
g "$F" add tests/scripts/test-argv-bearer-sweep.sh
g "$F" commit -qm sweep-driver
g "$F" push -q origin HEAD:main
g "$F" fetch -q origin
printf 'true\n' > "$F/tests/scripts/argv-bearer-sweep/01-a.sh"
printf 'true\n' > "$F/tests/scripts/argv-bearer-sweep/02-b.sh"
g "$F" add tests/scripts/argv-bearer-sweep/01-a.sh tests/scripts/argv-bearer-sweep/02-b.sh
g "$F" commit -qm sweep-fragments
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && [[ "$(grep -c 'member=test-argv-bearer-sweep tier=branch verdict=PASS' "$LANE_OUT")" == 1 ]]; then
  pass "a fragment-only branch runs the split suite's driver once"
else
  fail "fragment-only branch: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# (ii-c) a knowledge-base read added in such a fragment fires the conditional member, as it did in the driver.
printf 'cat knowledge-base/x.md\n' >> "$F/tests/scripts/argv-bearer-sweep/01-a.sh"
g "$F" commit -qam fragment-kb-read
stub "$FD/cond.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
test-affected-kb-consumers|conditional|bash $FD/cond.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'kb-reading-suite:tests/scripts/argv-bearer-sweep/01-a.sh'; then
  pass "a knowledge-base read added in a fragment fires the conditional tier"
else
  fail "fragment kb read: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# (iii) the runner and lib files are NOT suites: a branch touching
# scripts/test-all.sh or a lib-side test-*.sh must not see either dispatched as
# a branch member (the dogfood caught test-all's rc=4 refusal reading as RED).
new_fixture a13c
mkdir -p "$F/scripts/lib"
printf '#!/usr/bin/env bash\n# runner stub\n' > "$F/scripts/test-all.sh"
printf '# lib helper\n' > "$F/scripts/lib/test-helper.sh"
g "$F" add scripts/test-all.sh scripts/lib/test-helper.sh
g "$F" commit -qm touch-runner-and-lib
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
# Neither dispatches — but the exclusion now carries a named SKIP receipt
# rather than a silent drop (the lane's honest-verdict contract).
if [[ $LANE_RC -eq 0 ]] \
   && has 'member=test-all tier=branch verdict=SKIP' && has 'reason=not-a-suite' \
   && has 'member=test-helper tier=branch verdict=SKIP' && has 'reason=lib-not-registered' \
   && has 'verdict=PASS'; then
  pass "branch tier declines the runner and lib files — only registered suites dispatch"
else
  fail "branch-tier exclusions: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (iv) a branch-touched suite registered to a deps/heavy TEST_GROUP SKIPS in
# the deps-free tier rather than false-RED blocking the push — the membership
# probe reads the runner's own --enumerate-commands in the merged scratch. The
# fixture's stub runner enumerates the leaf under `webplat`.
new_fixture a13d
mkdir -p "$F/scripts" "$F/tests/webplat"
cat > "$F/scripts/test-all.sh" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "--enumerate-commands" ]]; then
  case "${2:-}" in
    webplat)
      printf 'SUITE_COMMAND\ttests/webplat/test-depsleaf\tbash\ttests/webplat/test-depsleaf.sh\n'
      # A DECLINED row's third field is a free-text rerun string, NOT a suite
      # path — the parser must not fold it into the skip set.
      printf 'SUITE_COMMAND_DECLINED\ttests/scripts/test-declined\tbash\ttests/scripts/test-declined.sh\n'
      ;;
  esac
  exit 0
fi
exit 0
STUB
cat > "$F/tests/webplat/test-depsleaf.sh" <<'LEAF'
#!/usr/bin/env bash
echo "SHOULD-NOT-DISPATCH" >&2
exit 1
LEAF
mkdir -p "$F/tests/scripts"
cat > "$F/tests/scripts/test-declined.sh" <<'LEAF'
#!/usr/bin/env bash
echo declined-ran
exit 0
LEAF
g "$F" add scripts/test-all.sh tests/webplat/test-depsleaf.sh tests/scripts/test-declined.sh
g "$F" commit -qm deps-suite
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
# No .github/workflows here: an empty workflow glob is "no workflow names it",
# never a scan failure (#14096). test-declined (in no group) is the leaf that
# takes that path; the next row pins that it dispatched.
if [[ $LANE_RC -eq 0 ]] && has 'member=test-depsleaf' && has 'reason=needs-deps' \
   && has 'verdict=PASS' && ! grep -qF 'SHOULD-NOT-DISPATCH' "$LANE_OUT" \
   && ! has 'ci-step-scan=degraded'; then
  pass "branch tier skips deps-group suites instead of false-RED blocking the push"
else
  fail "branch-tier deps skip: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# And the DECLINED-row sibling ran — a `SUITE_COMMAND*`-glob parser would have
# folded the free-text rerun path into the skip set.
if has 'member=test-declined tier=branch verdict=PASS'; then
  pass "SUITE_COMMAND_DECLINED rows do not enter the deps-skip set"
else
  fail "DECLINED parse: out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (v) a branch-touched suite already evaluated via the member table does not
# run twice — the branch tier skips it with an in-member-table reason.
new_fixture a13e
mkdir -p "$F/tests/scripts"
cat > "$F/tests/scripts/test-dupleaf.sh" <<'LEAF'
#!/usr/bin/env bash
echo dup-ran
exit 0
LEAF
g "$F" add tests/scripts/test-dupleaf.sh
g "$F" commit -qm dup-suite
write_members "$FD/members.txt" <<EOF
dup-member|fast|bash tests/scripts/test-dupleaf.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'member=dup-member' \
   && has 'member=test-dupleaf tier=branch verdict=SKIP' \
   && has 'reason=in-member-table' && has 'verdict=PASS'; then
  pass "branch tier skips suites already evaluated as members"
else
  fail "branch-tier member dedup: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (vi) a lib-path suite REGISTERED under the `scripts` group dispatches — the
# is_suite_file */lib/* rejection is only safe for unregistered helpers
# (SUITE_GLOBS registers real suites under lib/ dirs; ~17 exist today).
new_fixture a13f
mkdir -p "$F/scripts/lib"
cat > "$F/scripts/test-all.sh" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "--enumerate-commands" ]]; then
  case "${2:-}" in
    scripts) printf 'SUITE_COMMAND\ttests/lib-suite\tbash\tscripts/lib/test-libsuite.sh\n' ;;
  esac
  exit 0
fi
exit 0
STUB
cat > "$F/scripts/lib/test-libsuite.sh" <<'LEAF'
#!/usr/bin/env bash
echo lib-suite-ran
exit 0
LEAF
g "$F" add scripts/test-all.sh scripts/lib/test-libsuite.sh
g "$F" commit -qm lib-suite
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'member=test-libsuite tier=branch verdict=PASS' \
   && has 'verdict=PASS'; then
  pass "branch tier dispatches a lib-path suite the runner registers under scripts"
else
  fail "lib-suite dispatch: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (vii) --rows-split suites registered under `scripts` SKIP with reason=rows-split
# (matching scripts-heavy timeout rationale); non-matching --rows shapes still
# dispatch, SOLEUR_TEST_FORCE_ALL=1 stays scoped to the enumerate probe, degraded
# enumerate disables the skip, and MEMBER_FILES retains precedence.
new_fixture a13g
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
mkdir -p "$F/scripts/lib"
cat > "$F/scripts/test-all.sh" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "--enumerate-commands" ]]; then
  case "${2:-}" in
    scripts)
      if [[ "${SOLEUR_TEST_FORCE_ALL:-}" == "1" ]]; then
        printf 'SUITE_COMMAND\tscripts/rowsleaf-a\tbash\tscripts/test-rowsleaf.sh\t--rows\t1-5\n'
        printf 'SUITE_COMMAND\tscripts/rowsleaf-b\tbash\tscripts/test-rowsleaf.sh\t--rows\t6-10\n'
        printf 'SUITE_COMMAND\tscripts/lib-rowsleaf-a\tbash\tscripts/lib/test-librows.sh\t--rows\t1-4\n'
        printf 'SUITE_COMMAND\tscripts/membro-a\tbash\tscripts/test-membro.sh\t--rows\t1-3\n'
      fi
      printf 'SUITE_COMMAND\tscripts/boolrows\tbash\tscripts/test-boolrows.sh\t--rows\n'
      printf 'SUITE_COMMAND\t--rows\tbash\tscripts/test-labelrows.sh\n'
      printf 'SUITE_COMMAND\tscripts/suffixrows\tbash\tscripts/test-suffixrows.sh\t--foo--rows\t1\n'
      printf 'SUITE_COMMAND_DECLINED\tscripts/declrows-a\tbash scripts/test-declrows.sh --rows 1-5\n'
      ;;
  esac
  exit 0
fi
exit 0
STUB
cat > "$F/scripts/test-rowsleaf.sh" <<'LEAF'
#!/usr/bin/env bash
echo "SHOULD-NOT-DISPATCH-ROWSLEAF" >&2
exit 1
LEAF
cat > "$F/scripts/lib/test-librows.sh" <<'LEAF'
#!/usr/bin/env bash
echo "SHOULD-NOT-DISPATCH-LIBROWS" >&2
exit 1
LEAF
cat > "$F/scripts/test-membro.sh" <<'LEAF'
#!/usr/bin/env bash
echo membro-ran
exit 0
LEAF
cat > "$F/scripts/test-boolrows.sh" <<'LEAF'
#!/usr/bin/env bash
if [[ -n "${SOLEUR_TEST_FORCE_ALL:-}" ]]; then
  echo "LEAKED-FORCE-ALL=${SOLEUR_TEST_FORCE_ALL}" >&2
  exit 1
fi
exit 0
LEAF
cat > "$F/scripts/test-labelrows.sh" <<'LEAF'
#!/usr/bin/env bash
exit 0
LEAF
cat > "$F/scripts/test-suffixrows.sh" <<'LEAF'
#!/usr/bin/env bash
exit 0
LEAF
cat > "$F/scripts/test-declrows.sh" <<'LEAF'
#!/usr/bin/env bash
exit 0
LEAF
g "$F" add scripts/test-all.sh scripts/test-rowsleaf.sh scripts/lib/test-librows.sh \
  scripts/test-membro.sh scripts/test-boolrows.sh scripts/test-labelrows.sh \
  scripts/test-suffixrows.sh scripts/test-declrows.sh
g "$F" commit -qm rows-split-controls
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
membro-member|fast|bash scripts/test-membro.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] \
   && has 'member=test-rowsleaf tier=branch verdict=SKIP seconds=0 reason=rows-split' \
   && has 'verdict=PASS' && ! grep -qF 'SHOULD-NOT-DISPATCH-ROWSLEAF' "$LANE_OUT"; then
  pass "branch tier skips --rows-split scripts suites with reason=rows-split without dispatching"
else
  fail "arm 13g regular rows-split skip: rc=$LANE_RC; out: $(tail -12 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-librows tier=branch verdict=SKIP seconds=0 reason=rows-split' \
   && ! grep -qF 'SHOULD-NOT-DISPATCH-LIBROWS' "$LANE_OUT"; then
  pass "branch tier skips --rows-split lib suites with reason=rows-split"
else
  fail "arm 13g lib rows-split skip: out: $(tail -12 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-membro tier=branch verdict=SKIP seconds=0 reason=in-member-table'; then
  pass "MEMBER_FILES retains precedence over ROWS_SPLIT_FILES (reason=in-member-table)"
else
  fail "arm 13g member-table precedence: out: $(tail -12 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-boolrows tier=branch verdict=PASS' \
   && has 'member=test-labelrows tier=branch verdict=PASS' \
   && has 'member=test-suffixrows tier=branch verdict=PASS' \
   && has 'member=test-declrows tier=branch verdict=PASS' \
   && ! grep -qF 'LEAKED-FORCE-ALL' "$LANE_OUT"; then
  pass "non-matching --rows shapes still dispatch and SOLEUR_TEST_FORCE_ALL does not leak into members"
else
  fail "arm 13g non-matching controls: rc=$LANE_RC; out: $(tail -12 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# Degraded enumerate fails toward coverage: a --rows-split suite dispatches when MEMBERSHIP_OK=0.
new_fixture a13h
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
mkdir -p "$F/scripts"
cat > "$F/scripts/test-all.sh" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "--enumerate-commands" ]]; then
  case "${2:-}" in
    scripts)
      printf 'SUITE_COMMAND\tscripts/rowsleaf-a\tbash\tscripts/test-rowsleaf.sh\t--rows\t1-5\n'
      exit 0
      ;;
    webplat) exit 1 ;;
  esac
  exit 0
fi
exit 0
STUB
cat > "$F/scripts/test-rowsleaf.sh" <<'LEAF'
#!/usr/bin/env bash
echo "DISPATCHED-ON-DEGRADED" >&2
exit 1
LEAF
g "$F" add scripts/test-all.sh scripts/test-rowsleaf.sh
g "$F" commit -qm rows-degraded
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'membership-probe=degraded' \
   && has 'member=test-rowsleaf tier=branch verdict=RED'; then
  pass "degraded enumerate disables --rows-split skipping (fails toward coverage)"
else
  fail "arm 13h degraded rows-split: rc=$LANE_RC; out: $(tail -12 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# Live scripts/test-all.sh producer parity: verify both live --rows suites emit
# SUITE_COMMAND records carrying <TAB>--rows<TAB> under SOLEUR_TEST_FORCE_ALL=1
# (scrubbing ambient TEST_GROUP/SCRIPTS_SHARD/SOLEUR_SHARD_MANIFEST so sharded CI
# legs never filter out either battery).
LIVE_ENUM="$TESTROOT/live-scripts-enum.txt"
assert_fixture_dir "$LIVE_ENUM"
LIVE_ENUM_RC=0
( cd "$REPO_ROOT" && env -u TEST_GROUP -u SCRIPTS_SHARD -u SOLEUR_SHARD_MANIFEST \
    SOLEUR_TEST_FORCE_ALL=1 bash scripts/test-all.sh --enumerate-commands scripts ) \
  >"$LIVE_ENUM" 2>/dev/null || LIVE_ENUM_RC=$?
if [[ $LIVE_ENUM_RC -eq 0 ]] \
   && grep -qE $'^SUITE_COMMAND\t[^\t]+\t.*scripts/test-all-affected\.test\.sh\t--rows\t' "$LIVE_ENUM" \
   && grep -qE $'^SUITE_COMMAND\t[^\t]+\t.*scripts/lint-orphan-test-suites\.test\.sh\t--rows\t' "$LIVE_ENUM"; then
  pass "live test-all.sh --enumerate-commands scripts emits TAB--rowsTAB for live split batteries"
else
  fail "arm 13i live producer parity: rc=$LIVE_ENUM_RC lines=$(wc -l < "$LIVE_ENUM"); sample: $(tail -5 "$LIVE_ENUM")"
fi
ASSERTED=$((ASSERTED + 1))

# (ix) ci-step-only (#14096): a branch-touched suite in no test-all group whose
# path a pull_request/merge_group workflow runs in command position SKIPs with a
# receipt; a registered suite, an unnamed suite, and every non-exec mention
# still dispatch. Leaves that must not run print SHOULD-NOT-DISPATCH-* and exit 1.
# T-numbers in the #14096 rows are that plan's test IDs.
# Fixture a13j: one lane run with MEMBERSHIP_OK=1. Ordering note: test-wfonly2
# sorts after suites whose scans return 1, so a scan rc not reset per iteration
# reds T2.
new_fixture a13j
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
mkdir -p "$F/scripts" "$F/tests/scripts" "$F/apps/x/infra" "$F/.github/workflows" "$F/.github/scripts/test"
cat > "$F/scripts/test-all.sh" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "--enumerate-commands" ]]; then
  case "${2:-}" in
    scripts) printf 'SUITE_COMMAND\ttests/scripts/test-registered\tbash\ttests/scripts/test-registered.sh\n' ;;
    scripts-heavy) printf 'SUITE_COMMAND\t.github/scripts/test/run-all.sh\tbash\t.github/scripts/test/run-all.sh\n' ;;
  esac
  exit 0
fi
exit 0
STUB
# The commented step's `#` is in column 0, so only the whole-line filter (not
# the trailing strip) can drop it, and the text behind each `#` is itself an exec
# shape (`&& bash <path>`), so T5/T6 red if either comment filter is removed.
cat > "$F/.github/workflows/ci-step.yml" <<'WF'
name: ci-step
"on":
  pull_request:
    paths:
      - "tests/scripts/test-pathsonly.sh"
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: sudo bash apps/x/infra/wfonly.test.sh
      - run: bash ./tests/scripts/test-wfonly2.sh --binary $X
      - run: bash tests/scripts/test-registered.sh
#      - run: true && bash tests/scripts/test-commented.sh
      - run: echo hi  # then: true && bash tests/scripts/test-trailing.sh
      - run: bash tests/scripts/test-prefix.sh.bak
      - run: bash .github/scripts/test/test-child.sh
      - run: bash tests/scripts/test-memb.sh
WF
printf '#!/usr/bin/env bash\necho SHOULD-NOT-DISPATCH-WFONLY >&2\nexit 1\n' > "$F/apps/x/infra/wfonly.test.sh"
printf '#!/usr/bin/env bash\necho SHOULD-NOT-DISPATCH-WFONLY2 >&2\nexit 1\n' > "$F/tests/scripts/test-wfonly2.sh"
for _l in registered neither commented trailing prefix pathsonly memb; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$F/tests/scripts/test-$_l.sh"
done
printf '#!/usr/bin/env bash\nexit 0\n' > "$F/.github/scripts/test/test-child.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$F/.github/scripts/test/run-all.sh"
g "$F" add scripts/test-all.sh .github apps tests
g "$F" commit -qm ci-step-only-fixture
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
memb-member|fast|bash tests/scripts/test-memb.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] \
   && has 'RATCHET_LANE member=wfonly.test tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=ci-step.yml' \
   && ! grep -qF 'SHOULD-NOT-DISPATCH' "$LANE_OUT" && ! has 'ci-step-scan=degraded' \
   && ! has 'branch-tier truncated' && has 'verdict=PASS'; then
  pass "T1: a workflow-only suite (sudo bash <path>) SKIPs with reason=ci-step-only and its receipt"
else
  fail "T1 ci-step-only skip: rc=$LANE_RC; out: $(tail -16 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-wfonly2 tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=ci-step.yml'; then
  pass "T2: a second workflow-only suite (bash ./<path> + trailing args) also SKIPs"
else
  fail "T2 second ci-step-only skip: out: $(tail -16 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-registered tier=branch verdict=PASS'; then
  pass "T3: a registered suite that a workflow also runs still dispatches"
else
  fail "T3 registered dispatch: out: $(tail -16 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-neither tier=branch verdict=PASS'; then
  pass "T4: a suite in no group and no workflow still dispatches bare"
else
  fail "T4 neither dispatch: out: $(tail -16 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-commented tier=branch verdict=PASS'; then
  pass "T5: a path named only on a column-0 comment line does not SKIP"
else
  fail "T5 commented: out: $(tail -16 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-trailing tier=branch verdict=PASS'; then
  pass "T6: a path named only after a trailing # does not SKIP"
else
  fail "T6 trailing comment: out: $(tail -16 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-prefix tier=branch verdict=PASS'; then
  pass "T7: a workflow naming <path>.bak does not SKIP <path> (whole-token match)"
else
  fail "T7 prefix collision: out: $(tail -16 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-pathsonly tier=branch verdict=PASS'; then
  pass "T7b: a path named only in an on.paths list does not SKIP"
else
  fail "T7b paths-list: out: $(tail -16 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-child tier=branch verdict=PASS'; then
  pass "T10: a direct run-all.sh child stays exempt while run-all.sh is registered"
else
  fail "T10 run-all child: out: $(tail -16 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-memb tier=branch verdict=SKIP seconds=0 reason=in-member-table'; then
  pass "T11: member-table precedence holds over a ci-step-only candidate"
else
  fail "T11 member-table precedence: out: $(tail -16 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (x) Fixture a13l: block-body path, occurrence loop, left boundary, nested
# run-all path, needs-deps precedence, and the shapes that are mentions rather
# than executions (quoted path, assignment, echo) or that sit in workflows no PR
# runs (schedule-only, pull_request_target). A separate run keeps a13j under cap.
new_fixture a13l
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
mkdir -p "$F/scripts" "$F/tests/scripts" "$F/mytests/scripts" "$F/apps/y/test/infra" \
  "$F/.github/workflows" "$F/.github/scripts/test/test-fixtures"
cat > "$F/scripts/test-all.sh" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "--enumerate-commands" ]]; then
  case "${2:-}" in
    infra) printf 'SUITE_COMMAND\ttests/scripts/test-infrareg\tbash\ttests/scripts/test-infrareg.sh\n' ;;
    scripts-heavy) printf 'SUITE_COMMAND\t.github/scripts/test/run-all.sh\tbash\t.github/scripts/test/run-all.sh\n' ;;
  esac
  exit 0
fi
exit 0
STUB
cat > "$F/.github/workflows/more.yml" <<'WF'
'on': pull_request
jobs:
  b:
    runs-on: ubuntu-latest
    steps:
      - name: block body (the #13857 measure.test.sh shape)
        run: |
          set -e
          bash apps/y/test/infra/blockonly.test.sh --binary $B
          UB_FILE=tests/scripts/test-ubfile.sh
          echo pin tests/scripts/test-echo.sh
          timeout 60 bash tests/scripts/test-timeout.sh
      - run: bash tests/scripts/test-multi.sh.bak; bash tests/scripts/test-multi.sh
      - run: bash mytests/scripts/test-preb.sh
      - run: bash .github/scripts/test/test-fixtures/test-nested.sh
      - run: bash tests/scripts/test-infrareg.sh
      - run: bash "tests/scripts/test-quoted.sh"
WF
cat > "$F/.github/workflows/sched.yml" <<'WF'
on: { schedule: [ { cron: '0 0 * * *' } ], workflow_dispatch: }
jobs:
  c:
    runs-on: ubuntu-latest
    steps:
      - run: bash tests/scripts/test-schedonly.sh
WF
cat > "$F/.github/workflows/prt.yml" <<'WF'
"on":
  pull_request_target:
    types: [opened]
jobs:
  d:
    runs-on: ubuntu-latest
    steps:
      - run: bash tests/scripts/test-prt.sh
WF
for _l in apps/y/test/infra/blockonly.test.sh tests/scripts/test-multi.sh \
    .github/scripts/test/test-fixtures/test-nested.sh tests/scripts/test-infrareg.sh; do
  printf '#!/usr/bin/env bash\necho SHOULD-NOT-DISPATCH-%s >&2\nexit 1\n' "${_l##*/}" > "$F/$_l"
done
for _l in tests/scripts/test-preb.sh tests/scripts/test-quoted.sh tests/scripts/test-ubfile.sh tests/scripts/test-timeout.sh \
    tests/scripts/test-echo.sh tests/scripts/test-schedonly.sh tests/scripts/test-prt.sh; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$F/$_l"
done
printf '#!/usr/bin/env bash\nexit 0\n' > "$F/.github/scripts/test/run-all.sh"
g "$F" add scripts/test-all.sh .github apps tests
g "$F" commit -qm ci-step-only-shapes
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
_a13l_clean=0
if [[ $LANE_RC -eq 0 ]] && ! grep -qF 'SHOULD-NOT-DISPATCH' "$LANE_OUT" \
   && ! has 'branch-tier truncated' && ! has 'ci-step-scan=degraded'; then _a13l_clean=1; fi
if [[ $_a13l_clean -eq 1 ]] \
   && has 'member=blockonly.test tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=more.yml'; then
  pass "T2b: a path run inside a run: | block body SKIPs (the #13857 measure.test.sh shape)"
else
  fail "T2b block body: rc=$LANE_RC; out: $(tail -20 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if [[ $_a13l_clean -eq 1 ]] && has 'member=test-multi tier=branch verdict=SKIP seconds=0 reason=ci-step-only'; then
  pass "T13: every occurrence on a line is tried (a .bak prefix then the real path)"
else
  fail "T13 occurrence loop: out: $(tail -20 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-preb tier=branch verdict=PASS'; then
  pass "T14: a workflow naming mytests/<path> does not SKIP tests/<path> (left boundary)"
else
  fail "T14 left boundary: out: $(tail -20 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if [[ $_a13l_clean -eq 1 ]] && has 'member=test-nested tier=branch verdict=SKIP seconds=0 reason=ci-step-only'; then
  pass "T15: the run-all exemption covers direct children only"
else
  fail "T15 nested run-all path: out: $(tail -20 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if [[ $_a13l_clean -eq 1 ]] && has 'member=test-infrareg tier=branch verdict=SKIP seconds=0 reason=needs-deps'; then
  pass "T16: needs-deps keeps precedence over ci-step-only"
else
  fail "T16 needs-deps precedence: out: $(tail -20 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-quoted tier=branch verdict=PASS'; then
  pass "T2q: a quoted path is not an execution shape and dispatches"
else
  fail "T2q quoted path: out: $(tail -20 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-ubfile tier=branch verdict=PASS' && has 'member=test-timeout tier=branch verdict=PASS'; then
  pass "T17: an assigned path (UB_FILE=<path>) and a wrapped command (timeout N bash <path>) dispatch"
else
  fail "T17 assignment: out: $(tail -20 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-echo tier=branch verdict=PASS'; then
  pass "T18: a path echoed inside a string dispatches"
else
  fail "T18 echo: out: $(tail -20 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-schedonly tier=branch verdict=PASS'; then
  pass "T19: a schedule/workflow_dispatch-only workflow does not license a SKIP"
else
  fail "T19 schedule-only trigger: out: $(tail -20 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-prt tier=branch verdict=PASS'; then
  pass "T20: a pull_request_target-only workflow does not license a SKIP"
else
  fail "T20 pull_request_target trigger: out: $(tail -20 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (xi) Fixture a13m: a non-regular entry named *.yml in the workflows dir is a
# scan failure — the suite dispatches and the receipt says so, whatever the
# scanner (gawk skips a directory operand and exits 0/1).
new_fixture a13m
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
mkdir -p "$F/scripts" "$F/tests/scripts" "$F/.github/workflows/d.yml"
# shellcheck disable=SC2016  # a literal stub script, expanded when it runs
printf '#!/usr/bin/env bash\n[[ "${1:-}" == "--enumerate-commands" ]] && exit 0\nexit 0\n' > "$F/scripts/test-all.sh"
printf 'keep\n' > "$F/.github/workflows/d.yml/keep"
printf 'on: pull_request\njobs:\n  a:\n    steps:\n      - run: bash tests/scripts/test-wfdir.sh\n' > "$F/.github/workflows/ci-step.yml"
printf '#!/usr/bin/env bash\nexit 1\n' > "$F/tests/scripts/test-wfdir.sh"
g "$F" add scripts/test-all.sh .github tests
g "$F" commit -qm ci-step-wfdir
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'RATCHET_LANE ci-step-scan=degraded member=test-wfdir reason=scan-failed skip=disabled' \
   && has 'member=test-wfdir tier=branch verdict=RED'; then
  pass "T9b: a directory named *.yml is a scan failure — the suite runs and the receipt says so"
else
  fail "T9b non-regular workflow entry: rc=$LANE_RC; out: $(tail -12 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (xii) Fixture a13k: scan failure runs the suite; run-all children are not
# exempt when run-all.sh is unregistered; the scan reads the MERGED scratch (a
# workflow committed on main after feat-x forked is absent from the checkout).
new_fixture a13k
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
g "$F" checkout -q main
mkdir -p "$F/.github/workflows"
printf 'on:\n  pull_request:\njobs:\n  m:\n    steps:\n      - run: bash tests/scripts/test-wfmain.sh\n' > "$F/.github/workflows/main-only.yml"
g "$F" add .github/workflows/main-only.yml
g "$F" commit -qm main-only-workflow
g "$F" push -q origin main
g "$F" fetch -q origin
g "$F" checkout -q feat-x
mkdir -p "$F/scripts" "$F/tests/scripts" "$F/.github/workflows" "$F/.github/scripts/test"
# shellcheck disable=SC2016  # a literal stub script, expanded when it runs
printf '#!/usr/bin/env bash\n[[ "${1:-}" == "--enumerate-commands" ]] && exit 0\nexit 0\n' > "$F/scripts/test-all.sh"
printf 'on: [pull_request]\njobs:\n  a:\n    steps:\n      - run: bash tests/scripts/test-wfscan.sh\n      - run: bash .github/scripts/test/test-child2.sh\n' > "$F/.github/workflows/ci-step.yml"
for _l in tests/scripts/test-wfscan.sh tests/scripts/test-wfmain.sh .github/scripts/test/test-child2.sh; do
  printf '#!/usr/bin/env bash\nexit 1\n' > "$F/$_l"
done
g "$F" add scripts/test-all.sh .github tests
g "$F" commit -qm ci-step-scan-fixture
[[ ! -e "$F/.github/workflows/main-only.yml" ]] || { printf 'FATAL: a13k main-only.yml leaked into the feat-x checkout\n' >&2; exit 2; }
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
# A PATH-shadowed awk exits 2 when any operand is a workflow file and otherwise
# execs the real awk (the lane's dedup awk has no file operand).
_RAWK="$(command -v awk)"
mkdir -p "$FD/shadow-awk"
# shellcheck disable=SC2016  # the shadow body expands when the shadow runs
stub "$FD/shadow-awk/awk" 'for _a in "$@"; do case "$_a" in */.github/workflows/*.yml) exit 2 ;; esac; done' "exec $_RAWK \"\$@\""
run_lane "$F" "$FD/members.txt" "PATH=$FD/shadow-awk:$PATH"
_a13k_ok=0
if [[ $LANE_RC -eq 1 ]] && has 'RATCHET_LANE ci-step-scan=degraded member=test-wfscan reason=scan-failed skip=disabled' \
   && has 'member=test-wfscan tier=branch verdict=RED'; then _a13k_ok=1; fi
_a13k_out="$(tail -12 "$LANE_OUT")"
run_lane "$F" "$FD/members.txt"
if [[ $_a13k_ok -eq 1 ]] \
   && has 'member=test-wfscan tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=ci-step.yml' \
   && ! has 'ci-step-scan=degraded'; then
  pass "T9: a failed workflow scan runs the suite with a degraded receipt (twin without the shadow SKIPs)"
else
  fail "T9 scan failure: shadowed ok=$_a13k_ok out: $_a13k_out; twin rc=$LANE_RC out: $(tail -12 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-child2 tier=branch verdict=SKIP seconds=0 reason=ci-step-only'; then
  pass "T10b: with run-all.sh unregistered a run-all child is not exempt"
else
  fail "T10b run-all unregistered: out: $(tail -12 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-wfmain tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=main-only.yml'; then
  pass "T12: the scan reads the merged scratch, not the operator checkout"
else
  fail "T12 merged-scratch scan: out: $(tail -12 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (xiii) Fixture a13n: only a run: value is a command (#14096 review rulings).
# exec bash, `cd . && bash` and a leading ./ SKIP; a quoted `&& bash <path>`, a
# with: path:/script: block, a folded run: >, a backslash-continued line, a
# `2>&1 || true` tail, a `<path>-old` sibling and a `- bash <path>` line inside
# a run block all dispatch. The backslash row has its own block, since a backslash
# refuses every line of its block.
# The run: | block sits right before the with: blocks, so a block that never
# ends at a shallower line would read their ./<path> and bash <path> lines.
new_fixture a13n
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
mkdir -p "$F/scripts" "$F/tests/scripts" "$F/.github/workflows"
# shellcheck disable=SC2016  # a literal stub script, expanded when it runs
printf '#!/usr/bin/env bash\n[[ "${1:-}" == "--enumerate-commands" ]] && exit 0\nexit 0\n' > "$F/scripts/test-all.sh"
cat > "$F/.github/workflows/shapes.yml" <<'WF'
on: pull_request
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: exec bash tests/scripts/test-exec.sh
      - run: cd . && bash tests/scripts/test-cdand.sh
      - run: ./tests/scripts/test-dotslash.sh
      - run: echo "x && bash tests/scripts/test-qecho.sh"
      - run: |
          chmod +x \
            ./tests/scripts/test-bscont.sh
      - run: |
          bash tests/scripts/test-ortrue.sh 2>&1 || true
          bash tests/scripts/test-dashold.sh-old
          - bash tests/scripts/test-dashblk.sh
      - uses: actions/upload-artifact@v4
        with:
          path: |
            ./tests/scripts/test-pathblk.sh
      - uses: actions/github-script@v7
        with:
          script: |
            bash tests/scripts/test-bodyblk.sh
      - run: >
          bash tests/scripts/test-folded.sh
WF
for _l in exec cdand dotslash; do
  printf '#!/usr/bin/env bash\necho SHOULD-NOT-DISPATCH-%s >&2\nexit 1\n' "$_l" > "$F/tests/scripts/test-$_l.sh"
done
for _l in qecho pathblk bodyblk folded bscont ortrue dashold dashblk; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$F/tests/scripts/test-$_l.sh"
done
g "$F" add scripts/test-all.sh .github tests
g "$F" commit -qm ci-step-run-scope
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
_a13n_clean=0
if [[ $LANE_RC -eq 0 ]] && ! grep -qF 'SHOULD-NOT-DISPATCH' "$LANE_OUT" \
   && ! has 'branch-tier truncated' && ! has 'ci-step-scan=degraded'; then _a13n_clean=1; fi
for _l in exec cdand dotslash; do
  if [[ $_a13n_clean -eq 1 ]] \
     && has "member=test-$_l tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=shapes.yml"; then
    pass "arm 13n: the run: $_l shape executes the suite and SKIPs"
  else
    fail "arm 13n $_l skip: rc=$LANE_RC; out: $(tail -20 "$LANE_OUT")"
  fi
  ASSERTED=$((ASSERTED + 1))
done
for _l in qecho pathblk bodyblk folded bscont ortrue dashold dashblk; do
  if has "member=test-$_l tier=branch verdict=PASS"; then
    pass "arm 13n: the $_l shape is not a qualifying execution and dispatches"
  else
    fail "arm 13n $_l dispatch: rc=$LANE_RC; out: $(tail -20 "$LANE_OUT")"
  fi
  ASSERTED=$((ASSERTED + 1))
done

# (xiv) Fixture a13o: only pull_request and merge_group license a SKIP, read from
# top-level on: keys alone. push-to-main, a job or an input named pull_request,
# a flow pull_request_target, a commented trigger word and a nested flow input
# dispatch; merge_group, the block-sequence form and a flow map whose top-level
# key is pull_request SKIP.
new_fixture a13o
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
mkdir -p "$F/scripts" "$F/tests/scripts" "$F/.github/workflows"
# shellcheck disable=SC2016  # a literal stub script, expanded when it runs
printf '#!/usr/bin/env bash\n[[ "${1:-}" == "--enumerate-commands" ]] && exit 0\nexit 0\n' > "$F/scripts/test-all.sh"
_wf mg 'on: merge_group'
_wf seq $'on:\n  - pull_request'
_wf flowpr 'on: { pull_request: { branches: [main] }, workflow_dispatch: }'
_wf pushmain $'on:\n  push:\n    branches: [main]'
_wf pushscalar 'on: push'
_wf inputpr $'on:\n  workflow_dispatch:\n    inputs:\n      pull_request:\n        type: string'
_wf prtflow 'on: [pull_request_target]'
_wf cmtpr 'on: workflow_dispatch  # pull_request'
_wf flownest 'on: {workflow_dispatch: {inputs: {pull_request: {type: string}}}}'
printf 'on:\n  workflow_dispatch:\njobs:\n  pull_request:\n    steps:\n      - run: bash tests/scripts/test-jobpr.sh\n' \
  > "$F/.github/workflows/jobpr.yml"
for _l in mg seq flowpr; do
  printf '#!/usr/bin/env bash\necho SHOULD-NOT-DISPATCH-%s >&2\nexit 1\n' "$_l" > "$F/tests/scripts/test-$_l.sh"
done
for _l in pushmain pushscalar jobpr inputpr prtflow cmtpr flownest; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$F/tests/scripts/test-$_l.sh"
done
g "$F" add scripts/test-all.sh .github tests
g "$F" commit -qm ci-step-triggers
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
_a13o_clean=0
if [[ $LANE_RC -eq 0 ]] && ! grep -qF 'SHOULD-NOT-DISPATCH' "$LANE_OUT" \
   && ! has 'branch-tier truncated' && ! has 'ci-step-scan=degraded'; then _a13o_clean=1; fi
for _l in mg seq flowpr; do
  if [[ $_a13o_clean -eq 1 ]] \
     && has "member=test-$_l tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=$_l.yml"; then
    pass "arm 13o: the $_l trigger licenses a SKIP"
  else
    fail "arm 13o $_l skip: rc=$LANE_RC; out: $(tail -20 "$LANE_OUT")"
  fi
  ASSERTED=$((ASSERTED + 1))
done
for _l in pushmain pushscalar jobpr inputpr prtflow cmtpr flownest; do
  if has "member=test-$_l tier=branch verdict=PASS"; then
    pass "arm 13o: the $_l trigger shape licenses no SKIP and dispatches"
  else
    fail "arm 13o $_l dispatch: rc=$LANE_RC; out: $(tail -20 "$LANE_OUT")"
  fi
  ASSERTED=$((ASSERTED + 1))
done

# (xv) Fixture a13p: the text after the path must be plain arguments, and a run:
# key counts only at its step key column (#14096 fix round). A quote anywhere in
# the value, a run: key under a with: mapping, a pipe, a background &, a ;
# separator or a > redirect after the path, a run: line inside a script: block, a
# sibling key that ends a run: | block, a `nice` wrapper, and <path>_x, <path>/y
# and <path>z siblings all dispatch. A `run: |-` block still SKIPs. (The
# quoting, backslash and backtick refusals each have their own block in a13q.)
new_fixture a13p
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
mkdir -p "$F/scripts" "$F/tests/scripts" "$F/.github/workflows"
# shellcheck disable=SC2016  # a literal stub script, expanded when it runs
printf '#!/usr/bin/env bash\n[[ "${1:-}" == "--enumerate-commands" ]] && exit 0\nexit 0\n' > "$F/scripts/test-all.sh"
cat > "$F/.github/workflows/tails.yml" <<'WF'
on: pull_request
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - run: |-
          bash tests/scripts/test-chomp.sh
      - run: echo "a" && bash tests/scripts/test-qand.sh
      - uses: actions/github-script@v7
        with:
          run: bash tests/scripts/test-withrun.sh
      - run: |
          echo a
        env:
          X: |
            ./tests/scripts/test-sibling.sh
      - run: bash tests/scripts/test-tee.sh | tee log
      - run: bash tests/scripts/test-bg.sh &
      - run: bash tests/scripts/test-semi.sh; echo done
      - run: bash tests/scripts/test-redirout.sh > log
      - run: |
          nice bash tests/scripts/test-nice.sh
          bash tests/scripts/test-rb.sh_x
          bash tests/scripts/test-rb.sh/y
          bash tests/scripts/test-rb.shz
      - uses: actions/github-script@v7
        with:
          script: |
            run: bash tests/scripts/test-rununder.sh
WF
printf '#!/usr/bin/env bash\necho SHOULD-NOT-DISPATCH-chomp >&2\nexit 1\n' > "$F/tests/scripts/test-chomp.sh"
for _l in qand withrun sibling tee bg semi redirout nice rb rununder; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$F/tests/scripts/test-$_l.sh"
done
g "$F" add scripts/test-all.sh .github tests
g "$F" commit -qm ci-step-tails
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
_a13p_clean=0
if [[ $LANE_RC -eq 0 ]] && ! grep -qF 'SHOULD-NOT-DISPATCH' "$LANE_OUT" \
   && ! has 'branch-tier truncated' && ! has 'ci-step-scan=degraded'; then _a13p_clean=1; fi
if [[ $_a13p_clean -eq 1 ]] \
   && has "member=test-chomp tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=tails.yml"; then
  pass "arm 13p: the chomp shape executes the suite and SKIPs"
else
  fail "arm 13p chomp skip: rc=$LANE_RC; out: $(tail -24 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
for _l in qand withrun sibling tee bg semi redirout nice rb rununder; do
  if has "member=test-$_l tier=branch verdict=PASS"; then
    pass "arm 13p: the $_l shape is not a qualifying execution and dispatches"
  else
    fail "arm 13p $_l dispatch: rc=$LANE_RC; out: $(tail -24 "$LANE_OUT")"
  fi
  ASSERTED=$((ASSERTED + 1))
done

# (xvi) Fixture a13q: a run: | block is read only when every line of it is in
# the subset (#14096 escalated rounds). A block holding a double quote (an open
# string with the hit inside it, or an unclosed quote after the hit), a single
# quote, an escaped quote, a backslash or a backtick drops its hit; a line after
# one ending in || is not a command start; `cmd || bash <path>` never runs the
# suite; a `- run:` line inside a script: | block is skipped whole. Each refusal
# sits in its own block, so a row reds only when its own guard is removed. An
# inline hit followed by a sibling key still SKIPs, in a file that also holds an
# apostrophe in a plain name: and a # inside a quoted name: (neither opens a scalar).
new_fixture a13q
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
mkdir -p "$F/scripts" "$F/tests/scripts" "$F/.github/workflows"
# shellcheck disable=SC2016  # a literal stub script, expanded when it runs
printf '#!/usr/bin/env bash\n[[ "${1:-}" == "--enumerate-commands" ]] && exit 0\nexit 0\n' > "$F/scripts/test-all.sh"
cat > "$F/.github/workflows/held.yml" <<'WF'
on: pull_request
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - name: it's a plain scalar
        run: echo hi
      - name: "the sibling-key shape, #1"
        run: bash tests/scripts/test-envsib.sh
        env:
          A: b
      - run: |
          echo "start
          bash tests/scripts/test-mlquote.sh
          end"
      - run: |
          bash tests/scripts/test-unclosed.sh
          echo "unclosed
      - run: |
          echo 'x && bash tests/scripts/test-sqecho.sh'
      - run: |
          echo "x\" && bash tests/scripts/test-escq.sh "y"
      - run: |
          bash tests/scripts/test-bshit.sh \
            --flag
      - run: |
          echo `date` && bash tests/scripts/test-bt.sh
      - run: |
          true ||
          bash tests/scripts/test-splitor.sh
      - run: true || bash tests/scripts/test-orbefore.sh
      - uses: actions/github-script@v7
        with:
          script: |
            - run: bash tests/scripts/test-dashscript.sh
WF
printf '#!/usr/bin/env bash\necho SHOULD-NOT-DISPATCH-envsib >&2\nexit 1\n' > "$F/tests/scripts/test-envsib.sh"
for _l in mlquote unclosed sqecho escq bshit bt splitor orbefore dashscript; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$F/tests/scripts/test-$_l.sh"
done
g "$F" add scripts/test-all.sh .github tests
g "$F" commit -qm ci-step-held
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && ! grep -qF 'SHOULD-NOT-DISPATCH' "$LANE_OUT" \
   && ! has 'branch-tier truncated' && ! has 'ci-step-scan=degraded' \
   && has "member=test-envsib tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=held.yml"; then
  pass "arm 13q: an inline hit followed by a sibling key SKIPs"
else
  fail "arm 13q envsib skip: rc=$LANE_RC; out: $(tail -24 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
for _l in mlquote unclosed sqecho escq bshit bt splitor orbefore dashscript; do
  if has "member=test-$_l tier=branch verdict=PASS"; then
    pass "arm 13q: the $_l shape is not read as a command and dispatches"
  else
    fail "arm 13q $_l dispatch: rc=$LANE_RC; out: $(tail -24 "$LANE_OUT")"
  fi
  ASSERTED=$((ASSERTED + 1))
done

# (xvii) Fixture a13r: the scan reads only a YAML subset, and a run: key counts
# only on an item of a job's steps: list (#14096 escalated round 2). Each row is
# its own workflow, since a line outside the subset refuses its whole file: an
# inline run: value continued on a more-indented line (here `- || true`, itself a
# valid item line), a plain value holding ": ", a single-quoted name: followed by
# more text, an open double-quoted with: scalar, an inline run: value that opens a
# quoted string continued at the step key column, a quoted key opening a string, a
# folded run: > block and a run: | under with: (both holding a `- run:` line), a
# keyless `- |` step holding a run: line at the step key column, a run: key of an
# item in an action input list, and a `- run:` item under
# strategy.matrix.include all dispatch. The
# plain control okr.yml in the same tree still SKIPs: refusal is per file.
new_fixture a13r
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
mkdir -p "$F/scripts" "$F/tests/scripts" "$F/.github/workflows"
# shellcheck disable=SC2016  # a literal stub script, expanded when it runs
printf '#!/usr/bin/env bash\n[[ "${1:-}" == "--enumerate-commands" ]] && exit 0\nexit 0\n' > "$F/scripts/test-all.sh"
_steps okr '      - run: bash tests/scripts/test-okr.sh'
_steps fold $'      - run: bash tests/scripts/test-fold.sh\n          - || true'
_steps colon '      - run: echo a: && bash tests/scripts/test-colon.sh'
_steps qfirst $'      - name: \'a\' b\n        run: bash tests/scripts/test-qfirst.sh'
_steps dqscalar $'      - uses: actions/github-script@v7\n        with:\n          script: "a\n            b"\n      - run: bash tests/scripts/test-dqscalar.sh'
_steps inlineopen $'      - run: "echo a\n        run: bash tests/scripts/test-inlineopen.sh\n        x: b"'
_steps quotedkey $'      - name: x\n        "k": "a\n        - run: bash tests/scripts/test-quotedkey.sh\n        b"'
_steps foldedrun $'      - run: >\n          echo\n          - run: bash tests/scripts/test-foldedrun.sh'
_steps offcol $'      - uses: actions/github-script@v7\n        with:\n          run: |\n            - run: bash tests/scripts/test-offcol.sh'
_steps keyless $'      - |\n        run: bash tests/scripts/test-keyless.sh'
_steps nested $'      - uses: actions/github-script@v7\n        with:\n          commands:\n            - name: x\n              run: bash tests/scripts/test-nested.sh'
printf 'on: pull_request\njobs:\n  a:\n    runs-on: ubuntu-latest\n    strategy:\n      matrix:\n        include:\n          - run: bash tests/scripts/test-matrix.sh\n    steps:\n      - run: echo hi\n' \
  > "$F/.github/workflows/matrix.yml"
printf '#!/usr/bin/env bash\necho SHOULD-NOT-DISPATCH-okr >&2\nexit 1\n' > "$F/tests/scripts/test-okr.sh"
for _l in fold colon qfirst dqscalar inlineopen quotedkey foldedrun offcol keyless nested matrix; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$F/tests/scripts/test-$_l.sh"
done
g "$F" add scripts/test-all.sh .github tests
g "$F" commit -qm ci-step-subset
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && ! grep -qF 'SHOULD-NOT-DISPATCH' "$LANE_OUT" \
   && ! has 'branch-tier truncated' && ! has 'ci-step-scan=degraded' \
   && has "member=test-okr tier=branch verdict=SKIP seconds=0 reason=ci-step-only workflow=okr.yml"; then
  pass "arm 13r: a plain workflow beside refused ones still SKIPs"
else
  fail "arm 13r okr skip: rc=$LANE_RC; out: $(tail -24 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
for _l in fold colon qfirst dqscalar inlineopen quotedkey foldedrun offcol keyless nested matrix; do
  if has "member=test-$_l tier=branch verdict=PASS"; then
    pass "arm 13r: the $_l shape is outside the subset or the steps: list and dispatches"
  else
    fail "arm 13r $_l dispatch: rc=$LANE_RC; out: $(tail -24 "$LANE_OUT")"
  fi
  ASSERTED=$((ASSERTED + 1))
done

# --- Arm 14: no-diff early exit --------------------------------------------------
printf '== arm 14: no-diff early exit\n'
new_fixture a14
g "$F" checkout -q main   # HEAD == origin/main tip — nothing to gate
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
_wt_before="$(worktree_count "$F")"
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'verdict=PASS' && has 'no-diff' \
   && [[ "$(worktree_count "$F")" == "$_wt_before" ]]; then
  pass "a branch carrying no diff exits 0 early and materializes no scratch"
else
  fail "no-diff arm: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 15: member timeout -------------------------------------------------------
printf '== arm 15: member timeout\n'
new_fixture a15
stub "$FD/slow.sh" 'sleep 30'
write_members "$FD/members.txt" <<EOF
slow|fast|bash $FD/slow.sh
EOF
LANE_OUT="$TESTROOT/lane-out.$((SEQ))"; SEQ=$((SEQ + 1))
LANE_RC=0
# The load at the timeout is pinned low (PREPUSH_LANE_LOADAVG_FILE / PREPUSH_LANE_CORES): read live, a loaded host
# would score this TIMEOUT as UNMEASURED (Guard 3, arm 27) and the row would flake.
printf '1.00 1.00 1.00 1/1 1\n' > "$FD/loadavg-low"
( cd "$F" && env PREPUSH_LANE_MEMBERS_FILE="$FD/members.txt" SOLEUR_SCRATCH_ROOT="$TESTROOT/scratchbase" \
    PREPUSH_LANE_LOADAVG_FILE="$FD/loadavg-low" PREPUSH_LANE_CORES=16 \
    PREPUSH_LANE_MEMBER_TIMEOUT=2 bash "$SUT" ) >"$LANE_OUT" 2>&1 || LANE_RC=$?
if command -v timeout >/dev/null 2>&1 || command -v gtimeout >/dev/null 2>&1; then
  if [[ $LANE_RC -eq 1 ]] && has 'member=slow' && has 'verdict=RED'; then
    pass "a member exceeding its bound is scored RED (timeout), not waited on forever"
  else
    fail "member timeout: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
  fi
else
  # No timeout binary on this host — the documented bare-fallback arm; the slow
  # member would run to completion, so skip it there rather than park the suite.
  if [[ $LANE_RC -eq 0 ]]; then
    pass "no timeout binary: bare fallback ran the member unbounded (documented arm)"
  else
    fail "bare-timeout arm: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
  fi
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 15(b): run_bounded() -k 10 argv contract, mutant kill, and rc=137 -------
printf '== arm 15b: run_bounded -k 10 and rc=137 escalation\n'
new_fixture a15b
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
mkdir -p "$FD/bin"
cat > "$FD/bin/timeout" <<'SHIM'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$PREPUSH_TEST_TIMEOUT_LOG"
if [[ "${1:-}" == "-k" ]]; then shift 2; fi
shift
exec "$@"
SHIM
chmod +x "$FD/bin/timeout"
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
TO_LOG="$FD/timeout.argv"
assert_fixture_dir "$TO_LOG"
: > "$TO_LOG"
run_lane "$F" "$FD/members.txt" \
  PREPUSH_LANE_MEMBER_TIMEOUT=7 \
  PREPUSH_TEST_TIMEOUT_LOG="$TO_LOG" \
  PATH="$FD/bin:$PATH"
if [[ $LANE_RC -eq 0 ]] && has 'verdict=PASS' && grep -qE '^-k 10 7 ' "$TO_LOG"; then
  pass "run_bounded passes -k 10 before duration to timeout binary"
else
  fail "arm 15b -k 10 argv: rc=$LANE_RC; argv: $(head -5 "$TO_LOG"); out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# Mutant kill: stripping `-k 10 ` from run_bounded() must fail the argv check.
MUT_NOK="$FD/lane-nok-mutant.sh"
assert_fixture_dir "$MUT_NOK"
# shellcheck disable=SC2016
sed '/^run_bounded()/,/^}/s/"\$TO_BIN" -k 10 "\$_secs"/"\$TO_BIN" "\$_secs"/' "$SUT" > "$MUT_NOK"
if cmp -s "$SUT" "$MUT_NOK"; then
  fail "arm 15b mutant splice did not modify SUT (run_bounded -k 10 anchor missing)"
else
  mkdir -p "$FD/lib"
  cp "$REPO_ROOT/scripts/lib/scratch-root.sh" "$FD/lib/scratch-root.sh"
  cp "$REPO_ROOT/scripts/lib/affected-glob.sh" "$FD/lib/affected-glob.sh"
  TO_MUT_LOG="$FD/timeout-mut.argv"
  assert_fixture_dir "$TO_MUT_LOG"
  : > "$TO_MUT_LOG"
  MUT_NOK_OUT="$TESTROOT/mut-nok.out"
  assert_fixture_dir "$MUT_NOK_OUT"
  MUT_NOK_RC=0
  ( cd "$F" && env PREPUSH_LANE_MEMBERS_FILE="$FD/members.txt" SOLEUR_SCRATCH_ROOT="$TESTROOT/scratchbase" \
      PREPUSH_LANE_MEMBER_TIMEOUT=7 PREPUSH_TEST_TIMEOUT_LOG="$TO_MUT_LOG" PATH="$FD/bin:$PATH" \
      bash "$MUT_NOK" ) >"$MUT_NOK_OUT" 2>&1 || MUT_NOK_RC=$?
  if [[ $MUT_NOK_RC -eq 0 ]] && grep -qF 'verdict=PASS' "$MUT_NOK_OUT" \
     && grep -qE '^7 ' "$TO_MUT_LOG" && ! grep -qE '^-k 10 7 ' "$TO_MUT_LOG"; then
    pass "mutant without -k 10 in run_bounded still dispatches member (7 ...) and fails -k 10 check"
  else
    fail "arm 15b mutant kill: rc=$MUT_NOK_RC; argv: $(head -5 "$TO_MUT_LOG")"
  fi
fi
ASSERTED=$((ASSERTED + 1))

# SIGKILL escalation (rc=137 from timeout -k 10) scores verdict=TIMEOUT -> lane RED
# across both member-table and branch-touched dispatches.
new_fixture a15c
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
mkdir -p "$FD/bin" "$F/scripts"
cat > "$FD/bin/timeout" <<'SHIM'
#!/usr/bin/env bash
if [[ "${1:-}" == "-k" ]]; then shift 2; fi
shift
case " $* " in
  *slow-kill.sh*|*test-branch-kill.sh*) exit 137 ;;
esac
exec "$@"
SHIM
chmod +x "$FD/bin/timeout"
stub "$FD/slow-kill.sh" 'exit 0'
cat > "$F/scripts/test-branch-kill.sh" <<'LEAF'
#!/usr/bin/env bash
exit 0
LEAF
g "$F" add scripts/test-branch-kill.sh
g "$F" commit -qm branch-kill
write_members "$FD/members.txt" <<EOF
slow-kill|fast|bash $FD/slow-kill.sh
EOF
printf '1.00 1.00 1.00 1/1 1\n' > "$FD/loadavg-low"
run_lane "$F" "$FD/members.txt" PATH="$FD/bin:$PATH" PREPUSH_LANE_LOADAVG_FILE="$FD/loadavg-low" PREPUSH_LANE_CORES=16
if [[ $LANE_RC -eq 1 ]] && has 'member=slow-kill tier=fast verdict=TIMEOUT' && has 'verdict=RED'; then
  pass "SIGKILL escalation (rc=137) scores member verdict=TIMEOUT and terminal verdict=RED"
else
  fail "arm 15c member rc=137 escalation: rc=$LANE_RC; out: $(tail -10 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if has 'member=test-branch-kill tier=branch verdict=TIMEOUT'; then
  pass "SIGKILL escalation (rc=137) scores branch-touched verdict=TIMEOUT"
else
  fail "arm 15c branch rc=137 escalation: rc=$LANE_RC; out: $(tail -10 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 16: member-table parity with the registrations ---------------------------
printf '== arm 16: member parity\n'
# Extract the shipped member table between its marker comments.
LANE_TABLE="$TESTROOT/lane-table.txt"
sed -n '/^# __LANE_MEMBERS_BEGIN__$/,/^# __LANE_MEMBERS_END__$/p' "$SUT" \
  | grep -oE '"[^"]+\|[^"]+\|[^"]+"' | tr -d '"' > "$LANE_TABLE"
if [[ -s "$LANE_TABLE" ]] && (( $(grep -c . "$LANE_TABLE") >= 8 )); then
  pass "member table extracted non-empty ($(grep -c . "$LANE_TABLE") rows)"
else
  fail "member table extraction returned nothing — marker comments moved?"
fi
ASSERTED=$((ASSERTED + 1))

# Expected rows: name|tier|argv|registration-source. argv uses the __BASE__
# placeholder exactly as the lane's table spells it.
EXPECTED="$TESTROOT/expected-members.txt"
cat > "$EXPECTED" <<'EOF'
lint-trap-tempfile-ownership|fast|python3 scripts/lint-trap-tempfile-ownership.py --check-highwater|ci:.github/workflows/ci.yml
lint-supabase-deprecated-endpoints|fast|bash scripts/lint-supabase-deprecated-endpoints.sh --check-highwater|ci:.github/workflows/ci.yml
lint-diagnosis-claims|fast|bash scripts/lint-diagnosis-claims.test.sh|suite:scripts/lint-diagnosis-claims
lint-cve-safe-status-live|fast|python3 -I scripts/lint-cve-safe-status.py|suite:scripts/lint-cve-safe-status-live
alarm-issue-filing-guard|fast|bash scripts/alarm-issue-filing-guard.test.sh|suite:scripts/alarm-issue-filing-guard
lint-workflow-step-env-refs|fast|python3 scripts/lint-workflow-step-env-refs.py|suite:scripts/lint-workflow-step-env-refs-live
plugin-root-anchor-debt|fast|bash scripts/plugin-root-anchor-debt.sh|probe:scripts/plugin-root-anchor-debt.sh
fixture-relative-assert|fast|bash plugins/soleur/test/fixture-relative-assert.test.sh|glob:plugins/soleur/test/
fixture-dir-operand-assert|fast|bash plugins/soleur/test/fixture-dir-operand-assert.test.sh|glob:plugins/soleur/test/
fixture-cd-containment|fast|bash plugins/soleur/test/fixture-cd-containment.test.sh|glob:plugins/soleur/test/
skill-body-budget|fast|python3 scripts/lint-skill-body-budget.py --base __BASE__|ci:.github/workflows/ci.yml
rule-bodies|fast|python3 scripts/lint-rule-bodies.py --check --base __BASE__|ci:.github/workflows/ci.yml
test-all-corpus-weight-budget|fast|bash scripts/test-all-corpus-weight-budget.test.sh|suite:scripts/test-all-corpus-weight-budget
context-sanitize|fast|bash .claude/hooks/lib/context-sanitize.test.sh|glob:.claude/hooks/lib/
test-affected-kb-consumers|conditional|bash scripts/test-affected-kb-consumers.test.sh|suite:scripts/test-affected-kb-consumers
grep-q-pipe-guard|conditional|bash .claude/hooks/grep-q-pipe-guard.test.sh|glob:.claude/hooks/
workflow-consumers|conditional|bash scripts/workflow-consumer-suites.sh --changed-from __BRANCH_ALL__ --run --cap 12|probe:scripts/workflow-consumer-suites.sh
check10-manifest|conditional|bash plugins/soleur/test/preflight-check10-suite-integrity.test.sh --manifest-only|probe:plugins/soleur/test/preflight-check10-suite-integrity.test.sh
EOF

# Every shipped row must match an expected row verbatim (name|tier|argv); every
# expected row must be shipped. Both directions are asserted — a parity check
# that only looks one way is blind to the member someone added without telling it.
while IFS= read -r row; do
  if grep -qF "$row" "$EXPECTED"; then
    pass "parity: shipped member [${row%%|*}] matches its expected row"
  else
    fail "parity: shipped member row has no expected entry (unclassified): $row"
  fi
  ASSERTED=$((ASSERTED + 1))
done < "$LANE_TABLE"
while IFS= read -r erow; do
  ekey="${erow%%|*}"
  if grep -q "^${ekey}|" "$LANE_TABLE"; then
    pass "parity: expected member [$ekey] is shipped"
  else
    fail "parity: expected member [$ekey] missing from the shipped table"
  fi
  ASSERTED=$((ASSERTED + 1))
done < "$EXPECTED"

# Registration anchoring: each expected row's argv must be anchored where its
# verdict is registered — a CI step, a run_suite line, a SUITE_GLOB, or the
# standalone probe file itself.
SUITE_GLOBS="$(bash "$REPO_ROOT/scripts/test-all.sh" --print-suite-globs 2>/dev/null || true)"
while IFS= read -r erow; do
  IFS='|' read -r ename _ eargv espec <<<"$erow"
  src="${espec%%:*}"; rest="${espec#*:}"
  case "$src" in
    ci)
      file="$rest"
      # FULL-ARGV anchor, not a substring needle: the member's argv (with
      # __BASE__ wildcarded to the CI-side token) must be the ENTIRE run:
      # command — a CI step that gains or drops a flag while retaining the
      # prefix must not stay green.
      ci_pat="$(printf '%s' "$eargv" | sed -e 's/[][()\\.^$*?+{|]/\\&/g' -e 's/__BASE__/[^[:space:]]+/g')"
      # Two CI shapes: `run: <argv>` inline, or `<argv>` as a line inside a
      # `run: |` block — either way the argv must terminate the line.
      if grep -qE "^[[:space:]]*(run:[[:space:]]+)?${ci_pat}[[:space:]]*$" "$REPO_ROOT/$file"; then
        pass "anchor: $ename argv is the complete run: command in $file"
      else
        fail "anchor: $ename argv is not a complete run: line in $file (argv: $eargv)"
      fi
      ;;
    suite)
      # Registration AND argv — `run_suite "<label>"` alone pins existence;
      # appending the member argv pins that CI runs the same command.
      if grep -qF "run_suite \"$rest\" $eargv" "$REPO_ROOT/scripts/test-all.sh"; then
        pass "anchor: $ename registered via run_suite \"$rest\" with matching argv"
      else
        fail "anchor: $ename registration run_suite \"$rest\" $eargv not found in test-all.sh"
      fi
      ;;
    glob)
      member_file="$(printf '%s\n' "$eargv" | awk '{print $NF}')"
      if printf '%s\n' "$SUITE_GLOBS" | grep -cF >/dev/null "${rest}*.test.sh" \
         && [[ -f "$REPO_ROOT/$member_file" ]]; then
        pass "anchor: $ename covered by a SUITE_GLOB and its file exists"
      else
        fail "anchor: $ename — glob ${rest}*.test.sh absent from --print-suite-globs or $member_file missing"
      fi
      ;;
    probe)
      if [[ -f "$REPO_ROOT/$rest" ]]; then
        pass "anchor: $ename is the standalone probe $rest (no registration — documented residual)"
      else
        fail "anchor: $ename probe $rest missing"
      fi
      ;;
    *) fail "anchor: unknown source class '$src' for $ename" ;;
  esac
  ASSERTED=$((ASSERTED + 1))
done < "$EXPECTED"

# --- Arm 17: scrub-list parity ----------------------------------------------------
printf '== arm 17: scrub-list parity\n'
# The lane's unset line must cover the canonical GIT_LOCATION_VARS set plus
# SSH_ASKPASS. Derive the source of truth from the TS lib — the same derivation
# git-env-list-parity.test.sh performs.
TS_LIST="$(sed -n '/^export const GIT_LOCATION_VARS = \[/,/^\] as const;/p' \
  "$REPO_ROOT/plugins/soleur/test/lib/git-fixture-env.ts" | grep -oE '"GIT_[A-Z_]+"' | tr -d '"' | LC_ALL=C sort || true)"
if [[ -z "$TS_LIST" ]]; then
  printf 'FATAL: could not derive GIT_LOCATION_VARS from the TS source\n' >&2; exit 2
fi
LANE_UNSET="$(grep -E '^unset GIT_DIR' "$SUT" | tr ' ' '\n' | grep -E '^[A-Z_]+$' | LC_ALL=C sort -u || true)"
missing_scrub="$(LC_ALL=C comm -23 <(printf '%s\n' "$TS_LIST"; printf 'SSH_ASKPASS\n') <(printf '%s\n' "$LANE_UNSET") | tr '\n' ' ')"
if [[ -z "${missing_scrub// }" ]]; then
  pass "the lane's scrub covers the whole GIT_LOCATION_VARS set plus SSH_ASKPASS"
else
  fail "the lane's scrub misses: $missing_scrub"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 18: receipt wording ------------------------------------------------------
printf '== arm 18: receipt wording\n'
if grep -nE 'tests verified|all green' "$SUT" >/dev/null; then
  fail "receipt wording: SUT contains 'tests verified'/'all green' — CLO wording rule"
else
  pass "receipt wording: no 'tests verified'/'all green' phrasing in the lane"
fi
ASSERTED=$((ASSERTED + 1))
if grep -qE 'RATCHET_LANE verdict=' "$SUT"; then
  pass "receipt emits the RATCHET_LANE verdict= terminal marker"
else
  fail "receipt emits no RATCHET_LANE verdict= marker"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 19: the lane takes no runner lock (ADR-133 interplay) ---------------------
printf '== arm 19: no runner lock\n'
if grep -nE 'tc_acquire|flock' "$SUT" >/dev/null; then
  fail "the lane acquires the test-all advisory lock — it must stay a narrow gate"
else
  pass "the lane takes no test-all flock/tc_acquire (ADR-133)"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 20: whole-lane budget --------------------------------------------------
printf '== arm 20: whole-lane budget\n'
# A zero budget stops dispatch before the first member and reports ABORT — a
# lane that evaluated only a prefix cannot certify PASS.
new_fixture a20
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt" PREPUSH_LANE_BUDGET=0
if [[ $LANE_RC -eq 2 ]] && has 'budget=exceeded' && has 'verdict=ABORT'; then
  pass "a budget-exhausted lane aborts rather than passing on a partial sweep"
else
  fail "budget arm: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 21: restated-list parity pins -----------------------------------------
printf '== arm 21: restated-list parity\n'
# Two literals in the SUT restate system-owned lists. Both drifts fail SILENTLY
# (a missing input never triggers; a missing group is never skipped), so they
# are pinned here against the system's own enumerations.
# (a) KB_CONSUMERS_INPUTS ≡ AFFECTED_SCRIPTS_TEST_AFFECTED_KB_CONSUMERS_PATHS —
# the trigger evaluates the same set the ratchet's own selection declares.
DECLARED="$(sed -n '/^AFFECTED_SCRIPTS_TEST_AFFECTED_KB_CONSUMERS_PATHS=(/,/^)/p' \
  "$REPO_ROOT/scripts/lib/test-affected-paths.sh" | grep -oE '"[^"]+"' | tr -d '"' | sort || true)"
SUT_INPUTS="$(sed -n '/^KB_CONSUMERS_INPUTS=(/,/^)/p' "$SUT" \
  | grep -oE '"[^"]+"' | tr -d '"' | sort || true)"
if [[ -n "$DECLARED" && "$DECLARED" == "$SUT_INPUTS" ]]; then
  pass "parity: KB_CONSUMERS_INPUTS matches the runner's declared-inputs array"
else
  fail "KB_CONSUMERS_INPUTS drift: $(diff <(printf '%s\n' "$DECLARED") <(printf '%s\n' "$SUT_INPUTS") | tr '\n' ' ')"
fi
ASSERTED=$((ASSERTED + 1))
# (b) the deps-skip group probe ≡ the runner's TEST_GROUP enum minus the
# runnable classes (all/scripts/affected). A new deps-bearing group the enum
# gains must join the probe or its suites false-RED in the deps-free scratch.
REAL_ENUM="$(sed -n 's/.*TEST_GROUP must be one of: \([a-z, -]*\).*/\1/p' "$REPO_ROOT/scripts/test-all.sh" \
  | head -1 | tr -d ',')"
EXPECTED_SKIP="$(tr ' ' '\n' <<<"$REAL_ENUM" | grep -vE '^(all|scripts|affected)?$' | sort || true)"
SUT_SKIP="$(grep -oE 'for _grp in [^;]+; do' "$SUT" | head -1 \
  | sed -e 's/for _grp in //' -e 's/;.*//' | tr ' ' '\n' | grep -v '^scripts$' | sort || true)"
if [[ -n "$EXPECTED_SKIP" && "$EXPECTED_SKIP" == "$SUT_SKIP" ]]; then
  pass "parity: deps-skip probe covers every non-scripts TEST_GROUP the runner knows"
else
  fail "deps-skip group drift: $(diff <(printf '%s\n' "$EXPECTED_SKIP") <(printf '%s\n' "$SUT_SKIP") | tr '\n' ' ')"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 22: unknown tier fails visibly ------------------------------------------
printf '== arm 22: unknown tier\n'
# A seam-supplied row with an unrecognized tier must SKIP with a named reason —
# never silently run as fast.
new_fixture a22
stub "$FD/x.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
bogus|weird-tier|bash $FD/x.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'reason=unknown-tier' && has 'verdict=RED'; then
  pass "an unknown member tier SKIPs with a named reason — never dispatches silently"
else
  fail "unknown-tier arm: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 23: changed-path readers are NUL-delimited, rename-free, submodule-honest -
printf '== arm 23: changed-path reader hazards\n'
CONSUMER_REL=".github/workflows/ci.yml"
seed_consumer() {
  # seed_consumer — on main, add a ci.yml (a KB_CONSUMERS_INPUTS entry) with
  # enough body to survive rename detection; push; put feat-x on top.
  assert_fixture_dir "$F"
  g "$F" checkout -q main
  mkdir -p "$F/.github/workflows"
  printf 'name: ci\non: push\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo one\n      - run: echo two\n' \
    > "$F/$CONSUMER_REL"
  g "$F" add "$CONSUMER_REL"
  g "$F" commit -qm add-consumer
  g "$F" push -q origin main
  g "$F" fetch -q origin
  g "$F" checkout -q feat-x
  g "$F" rebase -q main
}

# (a) the BRANCH renames a declared input away: the old path must still be read
# as touched (rename detection would show only the destination).
new_fixture a23a
assert_fixture_dir "$F"
seed_consumer
mkdir -p "$F/.github/workflows-old"
g "$F" mv "$CONSUMER_REL" .github/workflows-old/ci-renamed.yml
g "$F" commit -qm rename-consumer-away
stub "$FD/kbc.sh" 'exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'member=test-affected-kb-consumers' && has 'verdict=RED'; then
  pass "branch-side rename-away from a declared input fires the conditional tier"
else
  fail "arm 23a: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (b) the MERGE DELTA (main) renames a declared input away after the fork.
new_fixture a23b
assert_fixture_dir "$F"
seed_consumer
g "$F" checkout -q main
g "$F" mv "$CONSUMER_REL" .github/workflows/ci-renamed.yml
g "$F" commit -qm main-renames-consumer
g "$F" push -q origin main
g "$F" fetch -q origin
g "$F" checkout -q feat-x
stub "$FD/kbc.sh" 'exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'member=test-affected-kb-consumers' && has 'verdict=RED'; then
  pass "main-side rename-away from a declared input fires the conditional tier"
else
  fail "arm 23b: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (c) a branch-touched suite whose NAME carries a tab (git C-quotes it, so the
# basename suite test never matched) and that gains a knowledge-base/ read.
new_fixture a23c
assert_fixture_dir "$F"
mkdir -p "$F/scripts"
TABNAME="$(printf 'scripts/tab\tname.test.sh')"
printf '#!/usr/bin/env bash\n# reads knowledge-base/ paths\necho kb\n' > "$F/$TABNAME"
g "$F" add -- "$TABNAME"
g "$F" commit -qm tab-named-kb-suite
stub "$FD/kbc.sh" 'exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'member=test-affected-kb-consumers' && has 'kb-reading-suite:'; then
  pass "a tab-named kb-reading suite is selected (raw bytes, not the C-quoted name)"
else
  fail "arm 23c: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (d) a branch whose ONLY change is a gitlink, under a .gitmodules ignore=all,
# is not an empty diff: the early PASS must not swallow it.
new_fixture a23d
assert_fixture_dir "$F"
g "$F" checkout -q main
printf '[submodule "sub"]\n\tpath = sub\n\turl = ./nowhere\n\tignore = all\n' > "$F/.gitmodules"
g "$F" add .gitmodules
g "$F" commit -qm gitmodules-ignore-all
g "$F" push -q origin main
g "$F" fetch -q origin
g "$F" checkout -q feat-x
g "$F" reset -q --hard main
g "$F" update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,sub
g "$F" commit -qm gitlink-only
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'member=stub-pass' && ! has 'no-diff'; then
  pass "a gitlink-only branch does not take the no-diff early PASS"
else
  fail "arm 23d: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# (e) a baseline renamed inside scripts/*.baseline.txt on main is a new
# baseline in the delta (rename detection would report R, not A).
new_fixture a23e
assert_fixture_dir "$F"
g "$F" checkout -q main
mkdir -p "$F/scripts"
printf 'one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\n' > "$F/scripts/old.baseline.txt"
g "$F" add scripts/old.baseline.txt
g "$F" commit -qm add-baseline
g "$F" push -q origin main
g "$F" fetch -q origin
g "$F" checkout -q feat-x
g "$F" rebase -q main
g "$F" checkout -q main
g "$F" mv scripts/old.baseline.txt scripts/renamed.baseline.txt
g "$F" commit -qm rename-baseline
g "$F" push -q origin main
g "$F" fetch -q origin
g "$F" checkout -q feat-x
stub "$FD/kbc.sh" 'exit 1'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && has 'member=test-affected-kb-consumers'; then
  pass "a baseline renamed within scripts/ on main fires as a new baseline"
else
  fail "arm 23e: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 24: scripts/hooks/pre-push emptiness diff is submodule-honest -----------
printf '== arm 24: pre-push hook emptiness diff\n'
HOOK_SUT="$SCRIPT_DIR/hooks/pre-push"
# hook_run <repo> — run the real hook with cwd=<repo>; the lane and the battery
# it delegates to are stubs that leave a marker, so "the lane ran" is observable.
hook_run() {
  local repo="$1"
  assert_fixture_dir "$repo"
  mkdir -p "$repo/scripts"
  printf '#!/usr/bin/env bash\ntouch "%s/lane-ran"\n' "$repo" > "$repo/scripts/pre-push-ratchet-lane.sh"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$repo/scripts/test-all.sh"
  rm -f "$repo/lane-ran"
  HOOK_RC=0
  ( cd "$repo" && env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE bash "$HOOK_SUT" ) \
    >"$repo/hook.out" 2>&1 || HOOK_RC=$?
}

# (a) control: a branch that carries a plain file change reaches the lane.
new_fixture a24a
assert_fixture_dir "$F"
hook_run "$F"
if [[ $HOOK_RC -eq 0 && -f "$F/lane-ran" ]]; then
  pass "pre-push hook: a branch with a plain change reaches the lane"
else
  fail "arm 24a: rc=$HOOK_RC; out: $(tail -5 "$F/hook.out")"
fi
ASSERTED=$((ASSERTED + 1))

# (b) control: a truly empty branch exits before the lane.
new_fixture a24b
assert_fixture_dir "$F"
g "$F" checkout -q main
hook_run "$F"
if [[ $HOOK_RC -eq 0 && ! -f "$F/lane-ran" ]]; then
  pass "pre-push hook: an empty branch skips the lane"
else
  fail "arm 24b: rc=$HOOK_RC; out: $(tail -5 "$F/hook.out")"
fi
ASSERTED=$((ASSERTED + 1))

# (c) a branch whose ONLY change is a gitlink under .gitmodules ignore=all is
# not empty: the hook must not skip the lane.
new_fixture a24c
assert_fixture_dir "$F"
g "$F" checkout -q main
printf '[submodule "sub"]\n\tpath = sub\n\turl = ./nowhere\n\tignore = all\n' > "$F/.gitmodules"
g "$F" add .gitmodules
g "$F" commit -qm gitmodules-ignore-all
g "$F" push -q origin main
g "$F" fetch -q origin
g "$F" checkout -q feat-x
g "$F" reset -q --hard main
g "$F" update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,sub
g "$F" commit -qm gitlink-only
hook_run "$F"
if [[ $HOOK_RC -eq 0 && -f "$F/lane-ran" ]]; then
  pass "pre-push hook: a gitlink-only branch reaches the lane"
else
  fail "arm 24c: rc=$HOOK_RC; out: $(tail -5 "$F/hook.out")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 25: the corpus-weight and context-sanitize members go red on their defect --
printf '== arm 25: corpus-weight and context-sanitize members go red on their defect\n'
# A throwaway repo seeded from a SCOPED `git archive HEAD` and committed (corpus-weight's infra
# enumerate resolves HEAD and exits 2 without a commit). No `git worktree add`, so nothing outlives the
# TESTROOT trap. Every git call in the seed, and each member run, goes through the shared builder
# (git_fixture_env: prefix sweep, discovery ceiling, pinned identity, commit.gpgsign=false). Both
# members find their root from their own script path, so a run from the seed checks the seeded tree.
# Each argv is read from the SHIPPED member table (Arm 16's extraction) by name, never restated here.
# The pathspec list is the seed's width: if the control row fails, widen it, never drop the row.
# The seed is COMMITTED HEAD, not the working tree: a local run with uncommitted member edits
# checks the committed copy, and an unweighted suite already on main reds the control row too.
A25="$TESTROOT/a25"; SEED="$A25/repo"; FENV="$REPO_ROOT/plugins/soleur/test/lib/git-fixture-env.sh"
assert_fixture_dir "$A25"
assert_fixture_dir "$SEED"
mkdir -p "$SEED"
SEED_RC=0
git -C "$REPO_ROOT" archive -o "$A25/seed.tar" HEAD -- scripts plugins/soleur .claude \
  apps/web-platform/infra apps/web-platform/scripts apps/cla-evidence >"$A25/seed.log" 2>&1 || SEED_RC=$?
if [[ $SEED_RC -eq 0 ]]; then
  tar -xf "$A25/seed.tar" -C "$SEED" >>"$A25/seed.log" 2>&1 || SEED_RC=$?
  rm -f "$A25/seed.tar"
fi
if [[ $SEED_RC -eq 0 ]]; then
  ( source "$FENV" && git_fixture_env "$SEED" || exit 9
    cd "$SEED" || exit 9
    git init -q -b main . && git add -A -f && git commit -qm seed \
      && git ls-files | grep -c . > "$A25/seed.count" ) >>"$A25/seed.log" 2>&1 || SEED_RC=$?
fi
if [[ $SEED_RC -eq 0 && -f "$SEED/scripts/test-all-corpus-weight-budget.test.sh" \
      && -f "$SEED/.claude/hooks/lib/context-sanitize.test.sh" ]]; then
  pass "seed: scoped archive of HEAD extracted and committed ($(cat "$A25/seed.count") files)"
else
  fail "seed: rc=$SEED_RC; $(tail -5 "$A25/seed.log")"
fi
ASSERTED=$((ASSERTED + 1))

CW_ARGV="$(awk -F'|' '$1 == "test-all-corpus-weight-budget" { print $3; exit }' "$LANE_TABLE")"
CS_ARGV="$(awk -F'|' '$1 == "context-sanitize" { print $3; exit }' "$LANE_TABLE")"
for _pair in "test-all-corpus-weight-budget|$CW_ARGV" "context-sanitize|$CS_ARGV"; do
  if [[ -n "${_pair#*|}" ]]; then
    pass "arm 25: [${_pair%%|*}] argv read from the shipped member table (${_pair#*|})"
  else
    fail "arm 25: [${_pair%%|*}] has no row in the shipped member table"
  fi
  ASSERTED=$((ASSERTED + 1))
done

# a25_run <argv> <out>: run one member (argv word-split from the shipped row) from the seed's
# root; sets A25_RC. Harness codes, never a member verdict: 8 = no argv, 9 = the fixture env or
# the cd into the seed failed. The RED rows exclude both, so a broken harness cannot pass as red.
a25_run() {
  A25_RC=0
  ( source "$FENV" && git_fixture_env "$SEED" || exit 9
    cd "$SEED" || exit 9
    read -ra _argv <<<"$1"; (( ${#_argv[@]} > 0 )) || exit 8
    "${_argv[@]}" ) >"$2" 2>&1 || A25_RC=$?
}
a25_run "$CW_ARGV" "$A25/cw-control.out"
if [[ $A25_RC -eq 0 ]]; then
  pass "arm 25 control: corpus-weight passes on the clean seed"
else
  fail "arm 25 control: corpus-weight rc=$A25_RC on the clean seed (seed too narrow?); $(tail -5 "$A25/cw-control.out")"
fi
ASSERTED=$((ASSERTED + 1))
a25_run "$CS_ARGV" "$A25/cs-control.out"
if [[ $A25_RC -eq 0 ]]; then
  pass "arm 25 control: context-sanitize passes on the clean seed"
else
  fail "arm 25 control: context-sanitize rc=$A25_RC on the clean seed; $(tail -5 "$A25/cs-control.out")"
fi
ASSERTED=$((ASSERTED + 1))

# Defect class 1: a registered suite with no committed weight row.
CW_PROBE="$SEED/plugins/soleur/test/zz-lane-probe-unweighted.test.sh"
assert_fixture_dir "$CW_PROBE"
printf '#!/usr/bin/env bash\nexit 0\n' > "$CW_PROBE" 2>/dev/null || true
A25_LOG="$A25/seed.log"
assert_fixture_dir "$A25_LOG"
A25_RC=0
( source "$FENV" && git_fixture_env "$SEED" || exit 9
  cd "$SEED" || exit 9
  git add plugins/soleur/test/zz-lane-probe-unweighted.test.sh && git commit -qm probe-unweighted \
    && git ls-files --error-unmatch plugins/soleur/test/zz-lane-probe-unweighted.test.sh ) \
  >>"$A25_LOG" 2>&1 || A25_RC=$?
if [[ $A25_RC -eq 0 && -f "$CW_PROBE" ]]; then
  pass "arm 25 (precondition) the unweighted probe suite exists and is committed"
else
  fail "arm 25 (precondition) unweighted probe not committed: rc=$A25_RC; $(tail -3 "$A25/seed.log")"
fi
ASSERTED=$((ASSERTED + 1))
a25_run "$CW_ARGV" "$A25/cw-red.out"
if [[ $A25_RC -ne 0 && $A25_RC -ne 8 && $A25_RC -ne 9 ]] && grep -qF 'zz-lane-probe-unweighted' "$A25/cw-red.out"; then
  pass "arm 25: corpus-weight goes red on an unweighted registration and names it"
else
  fail "arm 25: corpus-weight rc=$A25_RC on an unweighted registration (expected non-zero naming the probe); $(tail -5 "$A25/cw-red.out")"
fi
ASSERTED=$((ASSERTED + 1))

# Defect class 2: an undispositioned NUL-strip site. Not *.test.sh: the sentinel skips those.
CS_PROBE="$SEED/plugins/soleur/scripts/zz-lane-probe-strip.sh"
assert_fixture_dir "$CS_PROBE"
{ cat > "$CS_PROBE"; } 2>/dev/null <<'PROBE' || true
#!/usr/bin/env bash
printf 'x' | tr -d '\0'
PROBE
if [[ -f "$CS_PROBE" ]] && grep -qF "tr -d '\\0'" "$CS_PROBE"; then
  pass "arm 25 (precondition) the strip-site probe exists and carries the raw strip"
else
  fail "arm 25 (precondition) strip-site probe missing or empty"
fi
ASSERTED=$((ASSERTED + 1))
a25_run "$CS_ARGV" "$A25/cs-red.out"
if [[ $A25_RC -ne 0 && $A25_RC -ne 8 && $A25_RC -ne 9 ]] \
   && grep -qF 'undispositioned strip site: plugins/soleur/scripts/zz-lane-probe-strip.sh' "$A25/cs-red.out"; then
  pass "arm 25: context-sanitize goes red on an undispositioned strip site and names it"
else
  fail "arm 25: context-sanitize rc=$A25_RC on an undispositioned strip site (expected non-zero naming it); $(tail -5 "$A25/cs-red.out")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 26: the grep-q-pipe-guard conditional member (proposal 13751-02) ----------------------
printf '== arm 26: grep-q-pipe-guard conditional member\n'
# The member is conditional: it runs when the branch ADDS a suite file, DELETES a suite-shaped path, or
# a MODIFIED suite gains a line that defines a doppler/ssh/gh/terraform stub. Trigger rows go through
# the stub-member seam (a stub named grep-q-pipe-guard that exits 1 when it runs). Rows labelled
# "documented blind spot" assert the SKIP the lane header disclaims (the lane does not claim the sweep
# verdict; CI runs the guard) so a future widening shows up as a deliberate row change. The verb names
# in the near-miss and helper lines are assembled from split literals (_VD, _VG) so this file does not
# itself read as a stub of those verbs. EVERY miss row has a positive-control
# twin built from the same fixture shape whose one defining line is live, and the twin must have
# fired earlier in the table; a miss is asserted positively (verdict=SKIP reason=no-trigger), never
# by the absence of a line. The defining lines live in variables that are applied to the fixture,
# not written as statements of this file, so this suite does not itself read as a stub of those verbs.
# Miss-row lines must also EXIT 0 when the fixture suite runs: since #13930 the branch-touched tier runs the
# modified fixture suite itself (membership probe degraded in the fixture), so a miss line that fails would turn
# the lane RED for a reason unrelated to the member under test. Hence `|| true` on NEARSTUB and PIPEGREP; the
# trigger reads the line's prefix, which the suffix does not change.
_VD='dopp''ler'; _VG='g''h'; _GQ='gre''p'
# _GT spells the redirect operator so the fixture-relative-assert scanner does not read these
# fixture strings as redirects of this file; the applied fixture text is unchanged.
_GT='>'
declare -A A26_LINE=(
  [MKSTUB]="mk_stub ${_VD} x"
  [MYSTUB]="my_stub ${_VG} x"
  [CONDSTUB]="true && stub ${_VD} x"
  [CONDSTUBCMD]="true && stub_cmd ${_VD} x"
  # near misses: a longer identifier must not read as the verb (TD-5)
  [GHOST]='ghost() { :; }'
  [GHOSTPATH]="true || printf x ${_GT} \"\$d/ghost\""
  [GHWRAP]='stub "$d/gh-wrapper"'
  [NEARSTUB]="mk_stub ${_VD}_x x || true"
  # documented blind spot (G1-5): a bare pipe into a quiet grep mints no stub definition
  [PIPEGREP]="echo x | ${_GQ} -q y || true"
  [EXIT1]='exit 1'
  [FN]='doppler() { :; }'
  [FN2]='function ssh { :; }'
  [HELP]='stub "$d/terraform"'
  [PATHLIT]="true || printf x ${_GT} \"\$d/doppler\""
  [LIVEGH]='gh() { :; }'
  [CMT]='# gh() { :; }'
  [ECHO]='echo more'
  [KB]='echo knowledge-base/x'
  # loop-built shim: no literal verb at the definition line (the documented blind spot)
  [LOOP]="for v in doppler gh; do true || printf x ${_GT} \"\$d/\$v\"; done"
)

# a26_build <case> <variant> — a fixture whose main carries two registered suites (mod, other) and
# whose feat-x is one commit ahead. <variant> is space-separated words: add:<path> (new file),
# app:<suite>:<KEY> (append that A26_LINE entry to scripts/<suite>), rep:<suite> / del:<suite>
# (edit / delete the stub line the base carries; those two put the line on main first), nul:<suite>:<KEY>
# (as app, plus a trailing NUL byte so git treats the file as binary), gattr (a .gitattributes marking
# *.test.sh -diff), rm:<repo-path> (delete a tracked path), adds:<path>:<KEY> (a new non-suite file whose
# one line is that A26_LINE entry), `-` (none).
a26_build() {
  local n="$1" v="$2" w k f var
  local -a paths=()
  [[ "$v" == "-" ]] && v=""
  local t="$TESTROOT/tmpl.a26"
  [[ "$v" == *del:* || "$v" == *rep:* ]] && t="$TESTROOT/tmpl.a26fn"
  assert_fixture_dir "$t"
  if [[ ! -d "$t" ]]; then
  new_fixture "${t##*/}"
  assert_fixture_dir "$F"
  g "$F" checkout -q main
  mkdir -p "$F/scripts/lib"
  for f in mod other; do
    printf '%s\n' '#!/usr/bin/env bash' 'stub() { :; }' 'd=/tmp' "echo base-$f" > "$F/scripts/$f.test.sh"
  done
  if [[ "$t" == *fn ]]; then
    printf '%s\n' "${A26_LINE[FN]}" >> "$F/scripts/mod.test.sh"
  fi
  # a tracked suite under lib/ for the deleted-arm row that fires only through the `plain` term (L17b)
  printf '%s\n' '#!/usr/bin/env bash' 'echo lib-x' > "$F/scripts/lib/x.test.sh"
  g "$F" add scripts/mod.test.sh scripts/other.test.sh scripts/lib/x.test.sh
  g "$F" commit -qm a26-base
  g "$F" push -q origin main
  g "$F" fetch -q origin
  g "$F" checkout -q feat-x
  g "$F" rebase -q main
  fi
  _fixture_copy "$t" "$TESTROOT/$n"
  F="$TESTROOT/$n/repo"; FD="$TESTROOT/$n"
  assert_fixture_dir "$F"
  for w in $v; do
    k="${w%%:*}"; f="${w#*:}"
    case "$k" in
      add)
        mkdir -p "$F/${f%/*}"
        printf '#!/usr/bin/env bash\necho new\n' > "$F/$f"
        paths+=("$f") ;;
      app)
        var="${f#*:}"; f="${f%%:*}"
        printf '%s\n' "${A26_LINE[$var]}" >> "$F/scripts/$f"
        paths+=("scripts/$f") ;;
      nul)
        var="${f#*:}"; f="${f%%:*}"
        printf '%s\n' "${A26_LINE[$var]}" >> "$F/scripts/$f"
        printf '\0' >> "$F/scripts/$f"
        paths+=("scripts/$f") ;;
      gattr)
        printf '*.test.sh -diff\n' > "$F/.gitattributes"
        paths+=(".gitattributes") ;;
      rm)
        rm -f "$F/$f"
        paths+=("$f") ;;
      adds)
        var="${f#*:}"; f="${f%%:*}"
        mkdir -p "$F/${f%/*}"
        printf '%s\n' "${A26_LINE[$var]}" > "$F/$f"
        paths+=("$f") ;;
      rep)
        sed -i 's/^doppler() { :; }$/doppler() { echo edited; }/' "$F/scripts/$f"
        paths+=("scripts/$f") ;;
      del)
        sed -i '/^doppler() { :; }$/d' "$F/scripts/$f"
        paths+=("scripts/$f") ;;
      *)
        # an unknown variant word would be silently skipped and leave an EMPTY branch, on which every
        # miss row passes for the wrong reason (TD-4): fail the suite instead.
        fail "arm 26 fixture $n: unknown variant word '$w' (a26_build builds nothing for it)" ;;
    esac
  done
  if (( ${#paths[@]} > 0 )); then
    g "$F" add -- "${paths[@]}"
    g "$F" commit -qm a26-variant
    # every path the variant names must be in the branch diff, or a miss row proves nothing.
    local _names _p
    _names="$(g "$F" diff --name-only main HEAD)"
    for _p in "${paths[@]}"; do
      grep -qxF -- "$_p" <<<"$_names" || fail "arm 26 fixture $n: variant path '$_p' is not in the branch diff (git diff --name-only main HEAD)"
    done
  fi
}
# a26_members — the default stub table: a passing fast member plus both conditional members,
# each conditional stub red when it runs (so a fire is an exit-1 lane, a miss an exit-0 lane).
a26_members() {
  assert_fixture_dir "$FD"
  stub "$FD/pass.sh" 'exit 0'
  stub "$FD/pg.sh" 'echo stub-pipe-guard-ran; exit 1'
  stub "$FD/kbc.sh" 'echo stub-kb-consumers-ran; exit 1'
  write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
grep-q-pipe-guard|conditional|bash $FD/pg.sh
EOF
}
# verdict probes — file-operand greps over the receipt, never a pipe
a26_fired() { grep -qE "member=grep-q-pipe-guard tier=conditional verdict=RED seconds=[0-9]+ trigger=$1" "$LANE_OUT"; }
a26_skipped() { grep -qF 'member=grep-q-pipe-guard tier=conditional verdict=SKIP seconds=0 reason=no-trigger' "$LANE_OUT"; }
a26_kb_skipped() { grep -qF 'member=test-affected-kb-consumers tier=conditional verdict=SKIP seconds=0 reason=no-trigger' "$LANE_OUT"; }

# id|mode|variant|reason-regex|twin|label  — a miss row names the fire row that is its twin.
declare -A A26_FIRED=()
while IFS='|' read -r -u 3 _id _mode _variant _reason _twin _label; do
  [[ -z "$_id" ]] && continue
  a26_build "a26$_id" "$_variant"
  a26_members
  run_lane "$F" "$FD/members.txt"
  case "$_mode" in
    fire)
      if [[ $LANE_RC -eq 1 ]] && a26_fired "$_reason"; then
        pass "arm 26 $_id: $_label — fires ($_reason)"
        A26_FIRED["$_id"]=1
      else
        fail "arm 26 $_id: $_label — expected RED trigger=$_reason; rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
      fi ;;
    miss)
      if [[ $LANE_RC -eq 0 ]] && a26_skipped && [[ -n "${A26_FIRED[$_twin]:-}" ]]; then
        pass "arm 26 $_id: $_label — SKIP no-trigger (twin $_twin fires on the same fixture shape)"
      else
        fail "arm 26 $_id: $_label — expected SKIP no-trigger with a fired twin $_twin; rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
      fi ;;
    *) fail "arm 26 $_id: unknown mode $_mode" ;;
  esac
  ASSERTED=$((ASSERTED + 1))
done 3<<'TABLE'
l1|fire|add:scripts/brand-new.test.sh|new-test-suite:scripts/brand-new\.test\.sh|-|L1 added suite
l0|miss|-|-|l1|L0 baseline branch (no variant commit: only the fixture's non-suite branch-file.txt differs)
l1b|fire|add:scripts/lib/lib-new.test.sh|new-test-suite:scripts/lib/lib-new\.test\.sh|-|L1b added *.test.sh under a lib/ dir
l2|fire|app:mod.test.sh:FN adds:scripts/lib/stub-bins.sh:FN|stubbed-verb:scripts/mod\.test\.sh|-|L2 modified suite adds a function-opener stub
l3|fire|app:mod.test.sh:FN2|stubbed-verb:scripts/mod\.test\.sh|-|L3 modified suite adds a function-keyword stub
l4|fire|app:mod.test.sh:HELP|stubbed-verb:scripts/mod\.test\.sh|-|L4 modified suite adds a stub-helper call on a .../terraform path
l4b|fire|app:mod.test.sh:PATHLIT|stubbed-verb:scripts/mod\.test\.sh|-|L4b modified suite adds a redirect writing .../doppler
l5t|fire|app:mod.test.sh:LIVEGH|stubbed-verb:scripts/mod\.test\.sh|-|L5 twin: the stub line is live
l5|miss|app:mod.test.sh:CMT|-|l5t|L5 comment-only stub line
l6t|fire|rep:mod.test.sh|stubbed-verb:scripts/mod\.test\.sh|-|L6 twin: the stub line is edited (an added line)
l6|miss|del:mod.test.sh|-|l6t|L6 deletion-only edit of the stub line
l7t|fire|add:scripts/helper-notes.test.sh|new-test-suite:scripts/helper-notes\.test\.sh|-|L7 twin: the same file named as a suite
l7|miss|add:scripts/helper-notes.txt|-|l7t|L7 non-suite added file
l8|fire|add:scripts/a-notes.txt add:scripts/z-new.test.sh|new-test-suite:scripts/z-new\.test\.sh|-|L8 two added files, only the second is a suite
l8b|fire|app:mod.test.sh:ECHO app:other.test.sh:FN|stubbed-verb:scripts/other\.test\.sh|-|L8b two modified suites, only the second adds a stub
l8bm|miss|app:mod.test.sh:ECHO app:other.test.sh:CMT|-|l8b|L8b two modified suites, the second adds only a comment
l10|miss|app:mod.test.sh:LOOP|-|l4b|L10 loop-built shim (documented blind spot: no literal definition line)
l17|fire|rm:scripts/mod.test.sh|deleted-suite:scripts/mod\.test\.sh|-|L17 a deleted registered suite
l17m|miss|rm:seed.txt|-|l17|L17 a deleted non-suite path
l17b|fire|rm:scripts/lib/x.test.sh|deleted-suite:scripts/lib/x\.test\.sh|-|L17b a deleted *.test.sh under a lib/ dir fires through the plain term (is_suite_file rejects it)
l18|fire|app:mod.test.sh:MKSTUB|stubbed-verb:scripts/mod\.test\.sh|-|L18 a prefixed helper (mk_ plus stub) taking the verb as its first argument
l18b|fire|app:mod.test.sh:MYSTUB|stubbed-verb:scripts/mod\.test\.sh|-|L18b another prefixed helper taking the verb first
l18c|fire|app:mod.test.sh:CONDSTUB|stubbed-verb:scripts/mod\.test\.sh|-|L18c a helper call that follows a conditional on the same line
l18d|fire|app:mod.test.sh:CONDSTUBCMD|stubbed-verb:scripts/mod\.test\.sh|-|L18d a stub_cmd helper call that follows a conditional on the same line (the guard's HELPRE is unanchored)
l18m|miss|app:mod.test.sh:GHOST|-|l2|L18 near miss: a function whose name only starts with a verb
l18n|miss|app:mod.test.sh:GHOSTPATH|-|l4b|L18 near miss: a redirect target whose name only starts with a verb
l18o|miss|app:mod.test.sh:GHWRAP|-|l4|L18 near miss: a helper path whose basename is the verb plus a dash suffix
l18p|miss|app:mod.test.sh:NEARSTUB|-|l18|L18 near miss: a prefixed helper whose first argument continues the verb name
l19|miss|adds:scripts/lib/stub-bins.sh:FN|-|l2|L19 documented blind spot (G1-2): a stub defined in a sourced non-suite helper
l20|fire|nul:mod.test.sh:FN|stubbed-verb:scripts/mod\.test\.sh|-|L20 a suite carrying a NUL byte (git reads it as binary) still fires
l21|fire|app:mod.test.sh:FN gattr|stubbed-verb:scripts/mod\.test\.sh|-|L21 a branch .gitattributes marking suites -diff still fires
l22|miss|app:mod.test.sh:PIPEGREP|-|l2|L22 documented blind spot (G1-5): a bare pipe into a quiet grep mints no stub line
l23|miss|adds:apps/web-platform/infra/ci-deploy-test-04-x.sh:FN|-|l2|L23 documented blind spot: a stub in a ci-deploy-test-NN fragment is not admitted
l24|miss|adds:scripts/lib/test-y.sh:FN|-|l2|L24 documented blind spot: a stub in a lib/test-*.sh helper (suite_shaped rejects it under lib/)
l25|miss|adds:plugins/x/test/gh-stub.sh:FN|-|l2|L25 documented blind spot: a stub in a /test/ helper whose name is not suite-shaped
TABLE

# L9 isolation, both directions: each trigger fires its own member and leaves the other SKIPped.
a26_build a26l9a 'app:mod.test.sh:FN'
a26_members
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && a26_fired 'stubbed-verb:scripts/mod\.test\.sh' && a26_kb_skipped; then
  pass "arm 26 L9a: a stub definition fires grep-q-pipe-guard and leaves kb-consumers SKIPped"
else
  fail "arm 26 L9a: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
a26_build a26l9b 'app:mod.test.sh:KB'
a26_members
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && a26_skipped \
   && grep -qE 'member=test-affected-kb-consumers tier=conditional verdict=RED seconds=[0-9]+ trigger=kb-reading-suite:scripts/mod\.test\.sh' "$LANE_OUT"; then
  pass "arm 26 L9b: a kb read fires kb-consumers and leaves grep-q-pipe-guard SKIPped"
else
  fail "arm 26 L9b: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# L13 (LM-1): a conditional member that SKIPs must not hide its OWN suite file from the branch-touched
# tier. The member's argv names scripts/mod.test.sh; the branch edits that file. The twin adds a live stub
# line (the member dispatches, so the branch tier dedups the file: in-member-table); the miss row adds a
# line that is no trigger (the member SKIPs no-trigger, and the branch tier runs the file itself).
a26_modfile_members() {
  assert_fixture_dir "$FD"
  stub "$FD/pass.sh" 'exit 0'
  stub "$FD/kbc.sh" 'echo stub-kb-consumers-ran; exit 1'
  write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
test-affected-kb-consumers|conditional|bash $FD/kbc.sh
grep-q-pipe-guard|conditional|bash scripts/mod.test.sh
EOF
}
a26_build a26l13t 'app:mod.test.sh:FN'
a26_modfile_members
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] \
   && grep -qE 'member=grep-q-pipe-guard tier=conditional verdict=PASS seconds=[0-9]+ trigger=stubbed-verb:scripts/mod\.test\.sh' "$LANE_OUT" \
   && has 'member=mod.test tier=branch verdict=SKIP seconds=0 reason=in-member-table'; then
  A26_FIRED[l13t]=1
  pass "arm 26 L13 twin: a dispatched member's own suite file is skipped in the branch tier as in-member-table"
else
  fail "arm 26 L13 twin: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
a26_build a26l13 'app:mod.test.sh:ECHO'
a26_modfile_members
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 && -n "${A26_FIRED[l13t]:-}" ]] && a26_skipped \
   && has 'member=mod.test tier=branch verdict=PASS' \
   && ! has 'member=mod.test tier=branch verdict=SKIP seconds=0 reason=in-member-table'; then
  pass "arm 26 L13: a SKIPped conditional member does not hide its own edited suite from the branch tier (it runs there, PASS)"
else
  fail "arm 26 L13: rc=$LANE_RC (twin fired: ${A26_FIRED[l13t]:-no}); out: $(tail -10 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# L13 RED (TD-6/S4): a member that goes RED registers in DISPATCHED too (the mark precedes the run), so
# its own suite file is still skipped in the branch tier as in-member-table. The edited suite ends in
# `exit 1`, so the member run is RED.
a26_build a26l13r 'app:mod.test.sh:FN app:mod.test.sh:EXIT1'
a26_modfile_members
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 && -n "${A26_FIRED[l13t]:-}" ]] \
   && grep -qE 'member=grep-q-pipe-guard tier=conditional verdict=RED seconds=[0-9]+ trigger=stubbed-verb:scripts/mod\.test\.sh' "$LANE_OUT" \
   && has 'member=mod.test tier=branch verdict=SKIP seconds=0 reason=in-member-table'; then
  pass "arm 26 L13 RED: a RED member's own suite file is still skipped in the branch tier as in-member-table"
else
  fail "arm 26 L13 RED: rc=$LANE_RC; out: $(tail -10 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# L14 (LD-1): dispatch fails toward coverage. A conditional name with no trigger of its own fires and
# says so; an empty merge base fires the pipe-guard member as no-merge-base (not a silent no-trigger).
a26_build a26l14u '-'
stub "$FD/pass.sh" 'exit 0'
stub "$FD/unk.sh" 'echo stub-unknown-ran; exit 0'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
zz-unknown-cond|conditional|bash $FD/unk.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] \
   && grep -qE 'member=zz-unknown-cond tier=conditional verdict=PASS seconds=[0-9]+ trigger=unknown-member-trigger:zz-unknown-cond' "$LANE_OUT"; then
  pass "arm 26 L14: an unknown conditional member name fires as unknown-member-trigger (fail toward coverage)"
else
  fail "arm 26 L14 unknown name: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
a26_build a26l14b '-'
g "$F" remote set-url origin "$FD/does-not-exist.git"
g "$F" update-ref -d refs/remotes/origin/main
a26_members
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && a26_fired 'no-merge-base' \
   && has 'member=test-affected-kb-consumers tier=conditional verdict=SKIP seconds=0 reason=no-merge-base'; then
  pass "arm 26 L14: an empty merge base fires grep-q-pipe-guard as no-merge-base (kb-consumers still SKIPs, receipt names no-merge-base)"
else
  fail "arm 26 L14 empty base: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# every conditional member the lane SHIPS resolves to a named trigger: built from the shipped table's
# conditional names with stub argv, on a branch with no trigger, each must SKIP no-trigger, never the unknown arm.
a26_build a26l14s '-'
assert_fixture_dir "$FD"
stub "$FD/pass.sh" 'exit 0'
stub "$FD/shipped.sh" 'echo stub-shipped-conditional-ran; exit 1'
{ printf 'stub-pass|fast|bash %s/pass.sh\n' "$FD"
  awk -F'|' -v fd="$FD" '$2 == "conditional" { printf "%s|conditional|bash %s/shipped.sh\n", $1, fd }' "$LANE_TABLE"
} > "$FD/members.txt"
run_lane "$F" "$FD/members.txt"
L14_NAMES="$(awk -F'|' '$2 == "conditional" { print $1 }' "$LANE_TABLE")"
L14_OK=1; L14_N=0
for _n in $L14_NAMES; do
  L14_N=$((L14_N + 1))
  has "member=$_n tier=conditional verdict=SKIP seconds=0 reason=no-trigger" || L14_OK=0
done
if [[ $LANE_RC -eq 0 && $L14_OK == 1 && $L14_N -ge 2 ]] && ! has 'unknown-member-trigger'; then
  pass "arm 26 L14: all $L14_N shipped conditional member names resolve to a named trigger (none reaches the unknown arm)"
else
  fail "arm 26 L14 shipped names: rc=$LANE_RC n=$L14_N ok=$L14_OK; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# L15 (PV-1): the lane trigger's stub-helper list must equal the guard's HELPCALL list.
PV_GUARD_FILE="$REPO_ROOT/.claude/hooks/grep-q-pipe-guard.test.sh"
PV_LANE_LIST="$(sed -nE 's/^[[:space:]]*pat_help="[^(]*\(([A-Za-z_|]+)\).*/\1/p' "$SUT")"
PV_GUARD_LIST="$(sed -nE 's/^[[:space:]]*HELPCALL = "[^(]*\(([A-Za-z_|]+)\).*/\1/p' "$PV_GUARD_FILE")"
PV_LANE_SET="$(tr '|' '\n' <<<"$PV_LANE_LIST" | LC_ALL=C sort | tr '\n' ' ')"
PV_GUARD_SET="$(tr '|' '\n' <<<"$PV_GUARD_LIST" | LC_ALL=C sort | tr '\n' ' ')"
if [[ -n "$PV_LANE_LIST" && -n "$PV_GUARD_LIST" && "$PV_LANE_SET" == "$PV_GUARD_SET" ]]; then
  pass "arm 26 L15: pat_help in scripts/pre-push-ratchet-lane.sh and HELPCALL in .claude/hooks/grep-q-pipe-guard.test.sh name the same helpers ($PV_LANE_SET)"
else
  fail "arm 26 L15: stub-helper lists drifted — scripts/pre-push-ratchet-lane.sh pat_help = [${PV_LANE_SET}] vs .claude/hooks/grep-q-pipe-guard.test.sh HELPCALL = [${PV_GUARD_SET}] (empty means the extraction anchor moved); update the lane trigger to match the guard"
fi
ASSERTED=$((ASSERTED + 1))

# L27 (TD-3, ESC-6): the diff-read hardening is pinned by reading the shipped script, comment-stripped: every
# `git ... diff -U0` read of added lines carries --literal-pathspecs --text --no-ext-diff --no-textconv, every grep
# over diff text is `grep -a` under LC_ALL=C, and the read-error arms exist. Dropping any one reds its row.
# Whole-line comments are dropped first, then each line loses everything after an UNQUOTED ` #` (a trailing comment
# naming the flags, a grep or an error token must not satisfy a pin). The awk tracks single/double quote state and
# backslash escapes; a `#` that is quoted or not preceded by whitespace (`$#`, `${#x}`, `*#'`) is kept.
_L27_STRIP='{o="";q="";n=length($0);for(i=1;i<=n;i++){c=substr($0,i,1);if(q==""){if(c=="\\"){o=o c substr($0,i+1,1);i++;continue}if(c=="\047"||c=="\042"){q=c}else if(c=="#"&&i>1&&substr($0,i-1,1)~/[ \t]/){break}}else{if(q=="\042"&&c=="\\"){o=o c substr($0,i+1,1);i++;continue}if(c==q){q=""}}o=o c}print o}'
LANE_RAW="$(sed -n '/^pipe_guard_reason() {/,/^# __MERGE_BLOCK_BEGIN__$/p' "$SUT" | grep -vE '^[[:space:]]*#' | awk "$_L27_STRIP" || true)"
LANE_DIFFS="$(grep -E 'diff -U0' <<<"$LANE_RAW" || true)"
LANE_ND="$(grep -c . <<<"$LANE_DIFFS" || true)"
LANE_GREPS="$(grep -E '(^|[^A-Za-z0-9_])grep ' <<<"$LANE_RAW" | grep -v 'baselines\.txt' || true)"
LANE_NG="$(grep -c . <<<"$LANE_GREPS" || true)"
# TD3-3: a flag counts only inside the git command's own argv: the line's first token is `git` (after an optional
# `if`/`!` and any VAR=val prefixes) and the flag sits before the first ` -- ` pathspec separator, so a quoted
# no-op (`; then : '--text ...'`) or any later text on the line cannot satisfy a pin.
_L27_GITRE='^[[:space:]]*((if|elif|while|until)[[:space:]]+)?(![[:space:]]+)?([A-Za-z_][A-Za-z_0-9]*=[^[:space:]]*[[:space:]]+)*git[[:space:]]'
LANE_GITARGV="$(grep -E "$_L27_GITRE" <<<"$LANE_DIFFS" | sed 's/ -- .*//' || true)"
for _fl in --literal-pathspecs --text --no-ext-diff --no-textconv; do
  _nf="$(grep -cF -- "$_fl" <<<"$LANE_GITARGV" || true)"
  if [[ "$LANE_ND" -eq 2 && "$_nf" -eq 2 ]]; then
    pass "arm 26 L27: both added-line diff reads (pipe-guard modified loop, kb arm) carry $_fl"
  else
    fail "arm 26 L27: expected 2 diff -U0 reads each carrying $_fl; reads=$LANE_ND with the flag=$_nf"
  fi
  ASSERTED=$((ASSERTED + 1))
done
if [[ "$LANE_ND" -eq 2 && "$LANE_NG" -eq 6 ]]; then
  pass "arm 26 L27: exactly two added-line diff reads and six greps over their text (a new read must be added to these pins)"
else
  fail "arm 26 L27: diff reads=$LANE_ND (want 2), greps over diff text=$LANE_NG (want 6)"
fi
ASSERTED=$((ASSERTED + 1))
_na="$(grep -cE 'grep -a' <<<"$LANE_GREPS" || true)"
if [[ "$LANE_NG" -eq 6 && "$_na" -eq 6 ]]; then
  pass "arm 26 L27: every grep over diff text is grep -a (a NUL byte must not blind it)"
else
  fail "arm 26 L27: $_na of $LANE_NG greps over diff text carry -a"
fi
ASSERTED=$((ASSERTED + 1))
_nc="$(grep -cF 'LC_ALL=C grep' <<<"$LANE_GREPS" || true)"
if [[ "$LANE_NG" -eq 6 && "$_nc" -eq 6 ]]; then
  pass "arm 26 L27: every grep over diff text runs under LC_ALL=C (an invalid byte must not defeat a negated class)"
else
  fail "arm 26 L27: $_nc of $LANE_NG greps over diff text run under LC_ALL=C"
fi
ASSERTED=$((ASSERTED + 1))
_ne1="$(grep -cF "stub-diff-error:" <<<"$LANE_RAW" || true)"
_ne2="$(grep -cF "kb-diff-error:" <<<"$LANE_RAW" || true)"
if [[ "$_ne1" -ge 3 && "$_ne2" -ge 3 ]]; then
  pass "arm 26 L27: each added-line read fires on a failed diff, a failed write and a grep error (stub-diff-error x$_ne1, kb-diff-error x$_ne2)"
else
  fail "arm 26 L27: read-error arms dropped: stub-diff-error x$_ne1 (want >= 3), kb-diff-error x$_ne2 (want >= 3)"
fi
ASSERTED=$((ASSERTED + 1))

# L28 (TD2-2): the read-error arms are exercised, not counted. A PATH-shadowed `grep` execs the real grep except
# when its last operand ends in /pdiff.txt (pipe-guard modified-suite read) or /bdiff.txt (kb arm read), where it
# exits 2 (an unreadable file). Each member must then FIRE with stub-diff-error: / kb-diff-error: (a read error never
# reads as "no trigger"); the unshadowed run of the same fixture is the twin and fires with its real trigger. This
# also pins the first-stage `|| [[ $? -eq 1 ]]` discrimination (rc 2 is an error, rc 1 is no match).
_RG="$(command -v grep)"
a26_shadow() { # a26_shadow <dir> <suffix> — a grep wrapper failing rc 2 on a file operand ending <suffix>
  mkdir -p "$1"
  stub "$1/grep" 'last="${!#}"' "case \"\$last\" in */$2) exit 2 ;; esac" "exec $_RG \"\$@\""
}
a26_build a26l28a 'app:mod.test.sh:FN'
a26_members
a26_shadow "$FD/shadow-pd" pdiff.txt
run_lane "$F" "$FD/members.txt" "PATH=$FD/shadow-pd:$PATH"
_l28a_rc=$LANE_RC; _l28a_ok=0
if [[ $_l28a_rc -eq 1 ]] && a26_fired 'stub-diff-error:scripts/mod\.test\.sh'; then _l28a_ok=1; fi
run_lane "$F" "$FD/members.txt"
if [[ $_l28a_ok -eq 1 && $LANE_RC -eq 1 ]] && a26_fired 'stubbed-verb:scripts/mod\.test\.sh'; then
  pass "arm 26 L28a: a grep error (rc 2) reading pdiff.txt fires grep-q-pipe-guard as stub-diff-error (twin without the shadow fires stubbed-verb)"
else
  fail "arm 26 L28a: shadowed rc=$_l28a_rc ok=$_l28a_ok; twin rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
a26_build a26l28b 'app:mod.test.sh:KB'
a26_members
a26_shadow "$FD/shadow-bd" bdiff.txt
run_lane "$F" "$FD/members.txt" "PATH=$FD/shadow-bd:$PATH"
_l28b_rc=$LANE_RC; _l28b_ok=0
if [[ $_l28b_rc -eq 1 ]] \
   && grep -qE 'member=test-affected-kb-consumers tier=conditional verdict=RED seconds=[0-9]+ trigger=kb-diff-error:scripts/mod\.test\.sh' "$LANE_OUT"; then _l28b_ok=1; fi
run_lane "$F" "$FD/members.txt"
if [[ $_l28b_ok -eq 1 && $LANE_RC -eq 1 ]] \
   && grep -qE 'member=test-affected-kb-consumers tier=conditional verdict=RED seconds=[0-9]+ trigger=kb-reading-suite:scripts/mod\.test\.sh' "$LANE_OUT"; then
  pass "arm 26 L28b: a grep error (rc 2) reading bdiff.txt fires test-affected-kb-consumers as kb-diff-error (twin without the shadow fires kb-reading-suite)"
else
  fail "arm 26 L28b: shadowed rc=$_l28b_rc ok=$_l28b_ok; twin rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# L28c/L28d (TD3-4): the second-stage `*)` rc arms. The shadow keys on the file operand of the FINAL `grep -q` read
# (pg-added-lines.txt / added-lines.txt; `*/added-lines.txt` does not match `pg-added-lines.txt`, so each row reaches only
# its own member), making that grep exit 2. The member must FIRE with its *-diff-error token; the twin is the unshadowed run.
a26_build a26l28c 'app:mod.test.sh:FN'
a26_members
a26_shadow "$FD/shadow-pg" pg-added-lines.txt
run_lane "$F" "$FD/members.txt" "PATH=$FD/shadow-pg:$PATH"
_l28c_rc=$LANE_RC; _l28c_ok=0
if [[ $_l28c_rc -eq 1 ]] && a26_fired 'stub-diff-error:scripts/mod\.test\.sh'; then _l28c_ok=1; fi
run_lane "$F" "$FD/members.txt"
if [[ $_l28c_ok -eq 1 && $LANE_RC -eq 1 ]] && a26_fired 'stubbed-verb:scripts/mod\.test\.sh'; then
  pass "arm 26 L28c: a grep error (rc 2) on the final pg-added-lines.txt read fires grep-q-pipe-guard as stub-diff-error via the case arm (twin fires stubbed-verb)"
else
  fail "arm 26 L28c: shadowed rc=$_l28c_rc ok=$_l28c_ok; twin rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
a26_build a26l28d 'app:mod.test.sh:KB'
a26_members
a26_shadow "$FD/shadow-al" added-lines.txt
run_lane "$F" "$FD/members.txt" "PATH=$FD/shadow-al:$PATH"
_l28d_rc=$LANE_RC; _l28d_ok=0
if [[ $_l28d_rc -eq 1 ]] \
   && grep -qE 'member=test-affected-kb-consumers tier=conditional verdict=RED seconds=[0-9]+ trigger=kb-diff-error:scripts/mod\.test\.sh' "$LANE_OUT"; then _l28d_ok=1; fi
run_lane "$F" "$FD/members.txt"
if [[ $_l28d_ok -eq 1 && $LANE_RC -eq 1 ]] \
   && grep -qE 'member=test-affected-kb-consumers tier=conditional verdict=RED seconds=[0-9]+ trigger=kb-reading-suite:scripts/mod\.test\.sh' "$LANE_OUT"; then
  pass "arm 26 L28d: a grep error (rc 2) on the final added-lines.txt read fires test-affected-kb-consumers as kb-diff-error via the case arm (twin fires kb-reading-suite)"
else
  fail "arm 26 L28d: shadowed rc=$_l28d_rc ok=$_l28d_ok; twin rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# L28e (TD3-4): the `git diff -U0` failure arm of BOTH members in one run. A PATH-shadowed `git` fails (rc 128) only when
# its argv carries -U0 (the added-line reads; the name-only/name-status diffs and every other git call pass through).
# The FN fixture's suite is suite-shaped for both members, so both read it: pipe-guard must fire stub-diff-error, and
# the kb-consumers member (which SKIPs with no-trigger in the twin) must fire kb-diff-error.
_RGIT="$(command -v git)"
a26_build a26l28e 'app:mod.test.sh:FN'
a26_members
mkdir -p "$FD/shadow-git"
stub "$FD/shadow-git/git" 'for a in "$@"; do [ "$a" = -U0 ] && exit 128; done' "exec $_RGIT \"\$@\""
run_lane "$F" "$FD/members.txt" "PATH=$FD/shadow-git:$PATH"
_l28e_rc=$LANE_RC; _l28e_ok=0
if [[ $_l28e_rc -eq 1 ]] && a26_fired 'stub-diff-error:scripts/mod\.test\.sh' \
   && grep -qE 'member=test-affected-kb-consumers tier=conditional verdict=RED seconds=[0-9]+ trigger=kb-diff-error:scripts/mod\.test\.sh' "$LANE_OUT"; then _l28e_ok=1; fi
run_lane "$F" "$FD/members.txt"
if [[ $_l28e_ok -eq 1 && $LANE_RC -eq 1 ]] && a26_fired 'stubbed-verb:scripts/mod\.test\.sh' && a26_kb_skipped; then
  pass "arm 26 L28e: a failing git diff -U0 fires grep-q-pipe-guard as stub-diff-error and test-affected-kb-consumers as kb-diff-error (twin: stubbed-verb, kb skipped)"
else
  fail "arm 26 L28e: shadowed rc=$_l28e_rc ok=$_l28e_ok; twin rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# L11 all three together: one run, three members red at once. The added suite sits under lib/ so the
# branch tier reports it as not-a-suite and the member count stays the table's three.
a26_build a26l11 'add:scripts/lib/lib-new.test.sh'
assert_fixture_dir "$FD"
stub "$FD/cw.sh" 'echo stub-corpus-weight-red; exit 1'
stub "$FD/fra.sh" 'echo stub-fixture-relative-assert-red; exit 1'
stub "$FD/pg.sh" 'echo stub-pipe-guard-red; exit 1'
write_members "$FD/members.txt" <<EOF
test-all-corpus-weight-budget|fast|bash $FD/cw.sh
fixture-relative-assert|fast|bash $FD/fra.sh
grep-q-pipe-guard|conditional|bash $FD/pg.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] \
   && grep -qE 'member=test-all-corpus-weight-budget tier=fast verdict=RED' "$LANE_OUT" \
   && grep -qE 'member=fixture-relative-assert tier=fast verdict=RED' "$LANE_OUT" \
   && grep -qE 'member=grep-q-pipe-guard tier=conditional verdict=RED' "$LANE_OUT" \
   && grep -qE 'RATCHET_LANE verdict=RED members=3 red=3 ' "$LANE_OUT" \
   && has 'stub-corpus-weight-red' && has 'stub-fixture-relative-assert-red' && has 'stub-pipe-guard-red'; then
  pass "arm 26 L11: corpus-weight, fixture-relative-assert and grep-q-pipe-guard go red together (members=3 red=3)"
else
  fail "arm 26 L11: rc=$LANE_RC; out: $(tail -12 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if grep -qxF 'grep-q-pipe-guard|conditional|bash .claude/hooks/grep-q-pipe-guard.test.sh' "$LANE_TABLE" \
   && grep -qE '^test-all-corpus-weight-budget\|fast\|' "$LANE_TABLE" \
   && grep -qE '^fixture-relative-assert\|fast\|' "$LANE_TABLE"; then
  pass "arm 26 L11: the shipped table names all three members, grep-q-pipe-guard in the conditional tier"
else
  fail "arm 26 L11: the shipped table misses one of the three members or the tier is not conditional"
fi
ASSERTED=$((ASSERTED + 1))

# L12 real RED: the member argv READ FROM the shipped table runs the real suite against a seed that
# carries a probe suite which stubs doppler and names a workflow (as text) that pipes into doppler; the
# suite must go non-zero and print the unlisted-pair line. The seed is the whole committed tree minus
# knowledge-base (a scoped seed aborts the suite: `UNRESOLVED: no swept file under tests/`). Only the
# RED run executes; the GREEN direction is covered by the plumbing rows above.
A26="$TESTROOT/a26"; SEED26="$A26/repo"
assert_fixture_dir "$A26"
assert_fixture_dir "$SEED26"
mkdir -p "$SEED26"
A26_LOG="$A26/seed.log"
assert_fixture_dir "$A26_LOG"
SEED_RC=0
git -C "$REPO_ROOT" archive -o "$A26/seed.tar" HEAD -- . ':(exclude)knowledge-base' >"$A26_LOG" 2>&1 || SEED_RC=$?
if [[ $SEED_RC -eq 0 ]]; then
  tar -xf "$A26/seed.tar" -C "$SEED26" >>"$A26_LOG" 2>&1 || SEED_RC=$?
  rm -f "$A26/seed.tar"
fi
A26_PROBE="$SEED26/plugins/soleur/test/zz-lane-probe-doppler.test.sh"
assert_fixture_dir "$A26_PROBE"
A26_PROBE_FN='doppler() { cat >/dev/null; }'
if [[ $SEED_RC -eq 0 ]]; then
  printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' "$A26_PROBE_FN" \
    'WF=.github/workflows/apply-web-platform-infra.yml' '[[ -f "$WF" ]]' > "$A26_PROBE" 2>>"$A26_LOG" || SEED_RC=$?
fi
if [[ $SEED_RC -eq 0 ]]; then
  ( source "$FENV" && git_fixture_env "$SEED26" || exit 9
    cd "$SEED26" || exit 9
    git init -q -b main . && git add -A -f && git commit -qm seed \
      && git ls-files --error-unmatch plugins/soleur/test/zz-lane-probe-doppler.test.sh \
      && git ls-files | grep -c . > "$A26/seed.count" ) >>"$A26_LOG" 2>&1 || SEED_RC=$?
fi
if [[ $SEED_RC -eq 0 && -f "$A26_PROBE" && -f "$SEED26/.claude/hooks/grep-q-pipe-guard.test.sh" \
      && -f "$SEED26/.github/workflows/apply-web-platform-infra.yml" ]]; then
  pass "arm 26 L12 (precondition) whole-tree seed and the doppler probe suite are committed ($(cat "$A26/seed.count") files)"
else
  fail "arm 26 L12 (precondition) seed rc=$SEED_RC; $(tail -5 "$A26_LOG")"
fi
ASSERTED=$((ASSERTED + 1))

PG_ARGV="$(awk -F'|' '$1 == "grep-q-pipe-guard" { print $3; exit }' "$LANE_TABLE")"
if [[ -n "$PG_ARGV" ]]; then
  pass "arm 26 L12: grep-q-pipe-guard argv read from the shipped member table ($PG_ARGV)"
else
  fail "arm 26 L12: grep-q-pipe-guard has no row in the shipped member table"
fi
ASSERTED=$((ASSERTED + 1))

# a26_guard_run <argv> <out> — run the member argv from the seed root; harness codes 8 (no argv) and
# 9 (fixture env or cd failed) are excluded from the RED row, as Arm 25 does.
a26_guard_run() {
  A26_RC=0
  ( source "$FENV" && git_fixture_env "$SEED26" || exit 9
    cd "$SEED26" || exit 9
    read -ra _argv <<<"$1"; (( ${#_argv[@]} > 0 )) || exit 8
    "${_argv[@]}" ) >"$2" 2>&1 || A26_RC=$?
}
a26_guard_run "$PG_ARGV" "$A26/guard-red.out"
if [[ $A26_RC -ne 0 && $A26_RC -ne 8 && $A26_RC -ne 9 ]] \
   && grep -qF "unlisted pair: plugins/soleur/test/zz-lane-probe-doppler.test.sh stubs 'doppler'" "$A26/guard-red.out"; then
  pass "arm 26 L12: the member argv goes red on an unlisted doppler stub and names the probe suite"
else
  fail "arm 26 L12: rc=$A26_RC on a seed with an unlisted doppler stub (expected non-zero naming the probe); $(tail -8 "$A26/guard-red.out")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 27: a TIMEOUT on an overloaded host is UNMEASURED, never branch-red (Guard 3, #13762 retro) ----------
# Overloaded = load1 strictly greater than the core count, sampled when the member was killed. Every row pins BOTH
# seams (PREPUSH_LANE_LOADAVG_FILE, PREPUSH_LANE_CORES) and asserts the load= value it pinned, so a row that read the
# live host is visible. A timeout shim scores every argv naming a `*-to.sh` stub as rc 124 AFTER the stub ran, so a
# killed member's own output exists (and must not be printed).
printf '== arm 27: TIMEOUT under load -> UNMEASURED\n'
a27_fixture() {  # <name> -> F, FD, a timeout shim in $FD/bin, and $FD/load (the pinned loadavg file)
  new_fixture "$1"
  assert_fixture_dir "$FD"
  mkdir -p "$FD/bin"
  cat > "$FD/bin/timeout" <<'SHIM'
#!/usr/bin/env bash
if [[ "${1:-}" == "-k" ]]; then shift 2; fi
shift
case " $* " in
  *-to.sh*) "$@"; exit 124 ;;
esac
exec "$@"
SHIM
  chmod +x "$FD/bin/timeout"
  LOADF="$FD/load"
  assert_fixture_dir "$LOADF"
}
# a27_clock — a `date` shim in $FD/bin: `date +%s` is the real clock plus the seconds in $FD/skew (absent: 0). A member that
# writes 7 there spends 7 s of the lane's budget without 7 s passing.
a27_clock() {
  assert_fixture_dir "$FD/bin/date"
  printf '#!/usr/bin/env bash\n_r=%q; _s=%q\nif [[ "${1:-}" == +%%s && -s "$_s" ]]; then printf "%%s\\n" "$(( $("$_r" +%%s) + $(cat "$_s") ))"; exit 0; fi\nexec "$_r" "$@"\n' \
    "$(command -v date)" "$FD/skew" > "$FD/bin/date"
  chmod +x "$FD/bin/date"
}
a27_run() {  # <load1> <cores> [ENV=val ...]
  local l="$1" c="$2"; shift 2
  assert_fixture_dir "$LOADF"
  printf '%s 1.00 1.00 1/1 1\n' "$l" > "$LOADF"
  run_lane "$F" "$FD/members.txt" PATH="$FD/bin:$PATH" PREPUSH_LANE_LOADAVG_FILE="$LOADF" PREPUSH_LANE_CORES="$c" "$@"
}
# U1: one fast member killed at load 32.00/16 -> UNMEASURED, exit 3, retry hint naming all three bounds.
a27_fixture a27u1
stub "$FD/hot-to.sh" 'echo SENTINEL-A27-U1' 'exit 0'
write_members "$FD/members.txt" <<EOF
hot|fast|bash $FD/hot-to.sh
EOF
a27_run 32.00 16
if [[ $LANE_RC -eq 3 ]] && grep -qE '^RATCHET_LANE verdict=UNMEASURED members=1 timeout=1 seconds=[0-9]+ merge=ok hint=' "$LANE_OUT" \
   && has 'PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600'; then
  pass "arm 27 U1: the only non-PASS member is an overloaded TIMEOUT -> verdict=UNMEASURED, exit 3, the retry names all three bounds"
else
  fail "arm 27 U1: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if grep -qE '^RATCHET_LANE member=hot tier=fast verdict=TIMEOUT seconds=[0-9]+ load=32\.00/16 overloaded=yes$' "$LANE_OUT"; then
  pass "arm 27 U1: the member line carries load=32.00/16 overloaded=yes"
else
  fail "arm 27 U1 member line: $(grep 'member=hot' "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if ! has 'SENTINEL-A27-U1' && grep -qF '    (killed at its 300s timeout; its output is not a verdict — log retained)' "$LANE_OUT"; then
  pass "arm 27 U1: a killed member's log tail is not printed; the line says it was killed and the log kept"
else
  fail "arm 27 U1 log tail: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
U1_LOG="$(sed -n 's/^RATCHET_LANE member=hot retained-log=//p' "$LANE_OUT" | head -n 1)"
if [[ -n "$U1_LOG" && -f "$U1_LOG" ]] && grep -qF 'SENTINEL-A27-U1' "$U1_LOG"; then
  pass "arm 27 U1: the killed member's output is in its retained log"
else
  fail "arm 27 U1 retained log: [$U1_LOG]"
fi
ASSERTED=$((ASSERTED + 1))
# U2-U4: at or below the core count (and 9.00 vs 16, where a string comparison says "greater") the TIMEOUT stays RED.
for _l in 1.00 16.00 9.00; do
  a27_fixture "a27low-${_l%%.*}"
  stub "$FD/hot-to.sh" 'exit 0'
  write_members "$FD/members.txt" <<EOF
hot|fast|bash $FD/hot-to.sh
EOF
  a27_run "$_l" 16
  if [[ $LANE_RC -eq 1 ]] && has 'RATCHET_LANE verdict=RED' && ! has 'UNMEASURED' \
     && grep -qE "^RATCHET_LANE member=hot tier=fast verdict=TIMEOUT seconds=[0-9]+ load=${_l//./\\.}/16 overloaded=no\$" "$LANE_OUT"; then
    pass "arm 27: a TIMEOUT at load $_l/16 (not above the core count) stays RED"
  else
    fail "arm 27 load $_l/16: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
  fi
  ASSERTED=$((ASSERTED + 1))
done
# U5: an unreadable core count, or an unreadable loadavg, is not "overloaded".
a27_fixture a27u5
stub "$FD/hot-to.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
hot|fast|bash $FD/hot-to.sh
EOF
a27_run 32.00 not-a-number
if [[ $LANE_RC -eq 1 ]] && has 'RATCHET_LANE verdict=RED' && has 'load=32.00/unknown overloaded=no'; then
  pass "arm 27 U5: an unreadable core count -> load=<x>/unknown, the TIMEOUT stays RED"
else
  fail "arm 27 U5 cores: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
run_lane "$F" "$FD/members.txt" PATH="$FD/bin:$PATH" PREPUSH_LANE_LOADAVG_FILE="$FD/no-such-loadavg" PREPUSH_LANE_CORES=16
if [[ $LANE_RC -eq 1 ]] && has 'RATCHET_LANE verdict=RED' && has 'load=unknown/16 overloaded=no'; then
  pass "arm 27 U5: an unreadable loadavg -> load=unknown/<n>, the TIMEOUT stays RED"
else
  fail "arm 27 U5 loadavg: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# U6: the branch tier follows the same rule (one PASS member, one overloaded branch-tier TIMEOUT).
a27_fixture a27u6
assert_fixture_dir "$F"
mkdir -p "$F/scripts"
printf '#!/usr/bin/env bash\nexit 0\n' > "$F/scripts/test-branch-hot-to.sh"
g "$F" add scripts/test-branch-hot-to.sh
g "$F" commit -qm branch-hot
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
ok|fast|bash $FD/pass.sh
EOF
a27_run 40.00 16
if [[ $LANE_RC -eq 3 ]] && has 'verdict=UNMEASURED members=2 timeout=1' \
   && grep -qE '^RATCHET_LANE member=test-branch-hot-to tier=branch verdict=TIMEOUT seconds=[0-9]+ load=40\.00/16 overloaded=yes$' "$LANE_OUT"; then
  pass "arm 27 U6: an overloaded branch-tier TIMEOUT -> UNMEASURED (one rule for every tier)"
else
  fail "arm 27 U6: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# U7: an overloaded TIMEOUT beside a RED member is RED (the RED member is a branch defect).
a27_fixture a27u7
stub "$FD/hot-to.sh" 'exit 0'
stub "$FD/red.sh" 'exit 1'
write_members "$FD/members.txt" <<EOF
hot|fast|bash $FD/hot-to.sh
red|fast|bash $FD/red.sh
EOF
a27_run 32.00 16
if [[ $LANE_RC -eq 1 ]] && has 'RATCHET_LANE verdict=RED' && ! has 'UNMEASURED' && has 'load=32.00/16 overloaded=yes'; then
  pass "arm 27 U7: an overloaded TIMEOUT plus a RED member -> RED"
else
  fail "arm 27 U7: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# U8: two TIMEOUTs, one sampled high and one low (`a` lowers the pinned load before `b` starts so `b`'s entire
# window is low) -> RED.
a27_fixture a27u8
stub "$FD/a-to.sh" "printf '2.00 1.00 1.00 1/1 1\\n' > '$LOADF'" 'exit 0'
stub "$FD/b-to.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
a|fast|bash $FD/a-to.sh
b|fast|bash $FD/b-to.sh
EOF
a27_run 32.00 16
if [[ $LANE_RC -eq 1 ]] && has 'RATCHET_LANE verdict=RED' && ! has 'UNMEASURED' \
   && has 'member=a tier=fast verdict=TIMEOUT' && grep -qE 'member=a .* load=32\.00/16 overloaded=yes$' "$LANE_OUT" \
   && grep -qE 'member=b .* load=2\.00/16 overloaded=no$' "$LANE_OUT"; then
  pass "arm 27 U8: one TIMEOUT overloaded and one not -> RED (not 'any TIMEOUT overloaded')"
else
  fail "arm 27 U8: rc=$LANE_RC; out: $(tail -10 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# U9/U10: a budget stop after an overloaded TIMEOUT carries retry=load; without one it carries no retry field.
for _case in high low; do
  a27_fixture "a27b-$_case"
  a27_clock; stub "$FD/slow-to.sh" "echo 7 > '$FD/skew'" 'exit 0'
  stub "$FD/pass.sh" 'exit 0'
  write_members "$FD/members.txt" <<EOF
slow|fast|bash $FD/slow-to.sh
later|fast|bash $FD/pass.sh
EOF
  if [[ "$_case" == high ]]; then a27_run 32.00 16 PREPUSH_LANE_BUDGET=6; else a27_run 1.00 16 PREPUSH_LANE_BUDGET=6; fi
  V27="$(grep '^RATCHET_LANE verdict=' "$LANE_OUT" | tail -n 1)" || true
  if [[ "$_case" == high ]]; then
    if [[ $LANE_RC -eq 2 ]] && grep -qE '^RATCHET_LANE verdict=ABORT .* reason=budget-exceeded retry=load( |$)' <<<"$V27" && [[ "${V27%% hint=*}" == *" retry=load"* ]]; then
      pass "arm 27 U9: a budget ABORT after an overloaded TIMEOUT carries retry=load before any hint="
    else
      fail "arm 27 U9: rc=$LANE_RC; verdict: $V27"
    fi
  else
    if [[ $LANE_RC -eq 2 ]] && grep -qE '^RATCHET_LANE verdict=ABORT .* reason=budget-exceeded' <<<"$V27" && [[ "$V27" != *retry=* ]]; then
      pass "arm 27 U10: a budget ABORT with no overloaded TIMEOUT carries no retry field"
    else
      fail "arm 27 U10: rc=$LANE_RC; verdict: $V27"
    fi
  fi
  ASSERTED=$((ASSERTED + 1))
done
# U9b (AN-3): an overloaded TIMEOUT that spends the budget after a hard-RED member -> ABORT with no retry=load
# (the RED member is a branch defect; a load retry would only re-run it red).
a27_fixture a27b-hardred
stub "$FD/red.sh" 'exit 1'
a27_clock; stub "$FD/slow-to.sh" "echo 7 > '$FD/skew'" 'exit 0'
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
red|fast|bash $FD/red.sh
slow|fast|bash $FD/slow-to.sh
later|fast|bash $FD/pass.sh
EOF
a27_run 32.00 16 PREPUSH_LANE_BUDGET=6
V27="$(grep '^RATCHET_LANE verdict=' "$LANE_OUT" | tail -n 1)" || true
if [[ $LANE_RC -eq 2 ]] && grep -qE '^RATCHET_LANE verdict=ABORT .* reason=budget-exceeded' <<<"$V27" && [[ "$V27" != *retry=* ]] \
   && has 'member=red tier=fast verdict=RED' && grep -qE 'member=slow .* load=32\.00/16 overloaded=yes$' "$LANE_OUT"; then
  pass "arm 27 U9b: a budget ABORT after an overloaded TIMEOUT AND a hard-RED member carries no retry=load"
else
  fail "arm 27 U9b: rc=$LANE_RC; verdict: $V27; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# U11: a conditional member follows the same rule, and keeps its trigger field.
a27_fixture a27u11
stub "$FD/zz-cond-to.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
zz-cond|conditional|bash $FD/zz-cond-to.sh
EOF
a27_run 32.00 16
if [[ $LANE_RC -eq 3 ]] && has 'verdict=UNMEASURED' \
   && grep -qE '^RATCHET_LANE member=zz-cond tier=conditional verdict=TIMEOUT seconds=[0-9]+ trigger=unknown-member-trigger:zz-cond load=32\.00/16 overloaded=yes$' "$LANE_OUT" \
   && has '(killed at its 900s timeout;'; then
  pass "arm 27 U11: an overloaded conditional TIMEOUT -> UNMEASURED, its trigger kept, killed at the conditional bound"
else
  fail "arm 27 U11: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# U12a (#14437 Guard 1): mid-run spike (1.00 -> 32.00 held 3s -> 2.00 at kill) is caught by the window sampler -> UNMEASURED.
a27_fixture a27u12a
stub "$FD/spike-to.sh" \
  "printf '32.00 1.00 1.00 1/1 1\\n' > '$LOADF'" \
  'sleep 3' \
  "printf '2.00 1.00 1.00 1/1 1\\n' > '$LOADF'" \
  'exit 0'
write_members "$FD/members.txt" <<EOF
spike|fast|bash $FD/spike-to.sh
EOF
a27_run 1.00 16 PREPUSH_LANE_LOAD_SAMPLE_INTERVAL=1
if [[ $LANE_RC -eq 3 ]] && has 'verdict=UNMEASURED' \
   && grep -qE '^RATCHET_LANE member=spike tier=fast verdict=TIMEOUT seconds=[0-9]+ load=32\.00/16 overloaded=yes$' "$LANE_OUT"; then
  pass "arm 27 U12a: mid-run load spike (1.00->32.00->2.00) caught by window sampler -> load=32.00/16 overloaded=yes, UNMEASURED"
else
  fail "arm 27 U12a: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# U12b (#14437 Guard 1): start-spike caught even on a fast kill (32.00 at start, immediately lowered to 2.00).
a27_fixture a27u12b
stub "$FD/startspike-to.sh" \
  "printf '2.00 1.00 1.00 1/1 1\\n' > '$LOADF'" \
  'exit 0'
write_members "$FD/members.txt" <<EOF
startspike|fast|bash $FD/startspike-to.sh
EOF
a27_run 32.00 16 PREPUSH_LANE_LOAD_SAMPLE_INTERVAL=5
if [[ $LANE_RC -eq 3 ]] && has 'verdict=UNMEASURED' \
   && grep -qE '^RATCHET_LANE member=startspike tier=fast verdict=TIMEOUT seconds=[0-9]+ load=32\.00/16 overloaded=yes$' "$LANE_OUT"; then
  pass "arm 27 U12b: start-spike (32.00->2.00) caught by initial sample -> load=32.00/16 overloaded=yes, UNMEASURED"
else
  fail "arm 27 U12b: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# U12c (#14437 Guard 1, negative control): peak <= cores throughout (1.00 -> 14.00 -> 2.00 on 16 cores) stays RED.
a27_fixture a27u12c
stub "$FD/lowwin-to.sh" \
  "printf '14.00 1.00 1.00 1/1 1\\n' > '$LOADF'" \
  'sleep 3' \
  "printf '2.00 1.00 1.00 1/1 1\\n' > '$LOADF'" \
  'exit 0'
write_members "$FD/members.txt" <<EOF
lowwin|fast|bash $FD/lowwin-to.sh
EOF
a27_run 1.00 16 PREPUSH_LANE_LOAD_SAMPLE_INTERVAL=1
if [[ $LANE_RC -eq 1 ]] && has 'RATCHET_LANE verdict=RED' && ! has 'UNMEASURED' \
   && grep -qE '^RATCHET_LANE member=lowwin tier=fast verdict=TIMEOUT seconds=[0-9]+ load=14\.00/16 overloaded=no$' "$LANE_OUT"; then
  pass "arm 27 U12c: uncontended window peak (1.00->14.00->2.00 <= 16) reports load=14.00/16 overloaded=no and stays RED"
else
  fail "arm 27 U12c: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# U12d (#14437 Guard 1): sampler disarms promptly on PASS with a huge interval and leaves no peak file or orphan.
a27_fixture a27u12d
_u12d_scratch="$FD/scratch-root"
assert_fixture_dir "$_u12d_scratch"
mkdir -p "$_u12d_scratch"
stub "$FD/fastpass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
fastpass|fast|bash $FD/fastpass.sh
EOF
_u12d_int=$(( 30000 + $$ ))
_u12d_t0="$(date +%s)"
a27_run 1.00 16 PREPUSH_LANE_LOAD_SAMPLE_INTERVAL="$_u12d_int" SOLEUR_SCRATCH_ROOT="$_u12d_scratch"
_u12d_dt=$(( $(date +%s) - _u12d_t0 ))
_u12d_leftover="$(find "$_u12d_scratch" -name 'member-load-peak.txt' 2>/dev/null || true)"
if [[ $LANE_RC -eq 0 ]] && (( _u12d_dt < 15 )) && [[ -z "$_u12d_leftover" ]]; then
  pass "arm 27 U12d: sampler disarms immediately on PASS (${_u12d_dt}s < 15s with interval=${_u12d_int}) and scratch is clean"
else
  fail "arm 27 U12d: rc=$LANE_RC dt=${_u12d_dt}s leftover=[$_u12d_leftover]; out: $(tail -6 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# U12e (#14437 Guard 1): branch-tier loop also wires window-peak sampling (1.00 -> 32.00 -> 2.00 -> UNMEASURED).
a27_fixture a27u12e
assert_fixture_dir "$F"
mkdir -p "$F/scripts"
cat > "$F/scripts/test-branch-spike-to.sh" <<EOF
#!/usr/bin/env bash
printf '32.00 1.00 1.00 1/1 1\\n' > '$LOADF'
sleep 3
printf '2.00 1.00 1.00 1/1 1\\n' > '$LOADF'
exit 0
EOF
g "$F" add scripts/test-branch-spike-to.sh
g "$F" commit -qm branch-spike
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
ok|fast|bash $FD/pass.sh
EOF
a27_run 1.00 16 PREPUSH_LANE_LOAD_SAMPLE_INTERVAL=1
if [[ $LANE_RC -eq 3 ]] && has 'verdict=UNMEASURED members=2 timeout=1' \
   && grep -qE '^RATCHET_LANE member=test-branch-spike-to tier=branch verdict=TIMEOUT seconds=[0-9]+ load=32\.00/16 overloaded=yes$' "$LANE_OUT"; then
  pass "arm 27 U12e: branch-tier mid-run spike (1.00->32.00->2.00) caught by window sampler -> load=32.00/16 overloaded=yes, UNMEASURED"
else
  fail "arm 27 U12e: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 28: the workflow-consumers conditional member (Guard 2, #13762 retro) ----------------
printf '== arm 28: workflow-consumers conditional member\n'
# Trigger rows (W1-W4) go through the stub-member seam. W5 runs the SHIPPED selector inside the merged scratch
# (the branch edits A.yml while main edits B.yml: only A's consumer may run). K rows bound the member at 5 s and
# prove nothing it started outlives the lane's kill; S21 proves the __BRANCH_ALL__ path survives a space.
A28_TOKEN="wcs-kill-${TESTROOT##*/}"
a28_line() { grep -qE "member=workflow-consumers tier=conditional verdict=$1 seconds=[0-9]+ ?$2" "$LANE_OUT"; }
# a28_publish <message> — commit everything on main and publish it to the fixture origin.
a28_publish() {
  g "$F" add -A && g "$F" commit -qm "$1" && g "$F" push -q origin main && g "$F" fetch -q origin
}
# a28_plain <case> — new_fixture plus a published main carrying .github/workflows/old.yml, feat-x rebased onto it.
a28_plain() {
  new_fixture "$1"
  assert_fixture_dir "$F"
  g "$F" checkout -q main
  mkdir -p "$F/.github/workflows" "$F/scripts"
  printf 'name: old\n' > "$F/.github/workflows/old.yml"
  a28_publish "main: old.yml"
  g "$F" checkout -q feat-x && g "$F" rebase -q main
  stub "$FD/wc.sh" 'echo "WORKFLOW_CONSUMERS done: stub.test.sh rc=0 seconds=0"; exit 0'
  stub "$FD/pass.sh" 'exit 0'
  # a passing fast member, so a SKIPped conditional row does not leave the lane dispatch=nothing-ran
  write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
workflow-consumers|conditional|bash $FD/wc.sh
EOF
}
# a28_infra <case> <a-kind> [mutant] — the shipped selector, a stub runner and two suites on
# main (tests/a names A.yml, tests/b names B.yml and exits 1). <a-kind>: mark (a touches $FD/ran.a), hang (a
# records itself and a tokened child, then waits), setsid (as hang, the child escapes the group via setsid).
# [mutant]: the selector returns 0 one second before its run loop (a self-imposed budget).
a28_infra() {
  local n="$1" kind="$2" mut="${3:-}" pre=""
  new_fixture "$n"
  assert_fixture_dir "$F"
  g "$F" checkout -q main
  mkdir -p "$F/scripts" "$F/.github/workflows" "$F/tests"
  cp "$REPO_ROOT/scripts/workflow-consumer-suites.sh" "$F/scripts/workflow-consumer-suites.sh"
  # the selector's pool needs the lanes library (#14136, R3): without it the member would exercise the
  # `blocked reason=lanes-lib-missing` path, not the pool
  mkdir -p "$F/scripts/lib"; cp "$REPO_ROOT/scripts/lib/test-suite-lanes.sh" "$F/scripts/lib/test-suite-lanes.sh"
  if [[ -n "$mut" ]]; then
    python3 -I - "$F/scripts/workflow-consumer-suites.sh" <<'PY' || fail "arm 28 mutant selector: the edit did not land"
import sys
p = sys.argv[1]; s = open(p).read(); old = '(( run )) || exit 0\n'
if old not in s: sys.exit(7)
open(p, 'w').write(s.replace(old, old + 'sleep 1; exit 0\n', 1))
PY
  fi
  printf 'kind\tsuite\twhy\n' > "$F/scripts/workflow-consumer-census.tsv"
  printf 'name: A\n' > "$F/.github/workflows/A.yml"
  printf 'name: B\n' > "$F/.github/workflows/B.yml"
  cat > "$F/scripts/test-all.sh" <<EOF
#!/usr/bin/env bash
[ "\${1:-}" = --enumerate-commands ] || exit 64
if [ "\$2" = scripts ] && [ -f "$FD/enum.hang" ] && mkdir "$FD/enum.hung" 2>/dev/null; then
  echo "\$\$ $A28_TOKEN" >> "$FD/started.b"; exec bash -c 'sleep 300; :' "$A28_TOKEN"
fi
case "\$2" in
  scripts) printf 'SUITE_COMMAND\ttests/a\tbash\ttests/a.test.sh\nSUITE_COMMAND\ttests/b\tbash\ttests/b.test.sh\n' ;;
  *) printf 'SUITE_COMMAND\tdummy-%s\tbash\ttests/dummy.test.sh\n' "\$2" ;;
esac
EOF
  case "$kind" in
    mark) printf '#!/usr/bin/env bash\n# reads .github/workflows/A.yml\ntouch "%s/ran.a"\nexit 0\n' "$FD" > "$F/tests/a.test.sh" ;;
    hang|setsid)
      [[ "$kind" == setsid ]] && pre="setsid "
      printf '#!/usr/bin/env bash\n# reads .github/workflows/A.yml\necho "$$ tests/a.test.sh" >> "%s/started.a"\n%sbash -c '"'"'sleep 300; :'"'"' "%s" &\necho "$! %s" >> "%s/started.a"\nwait\n' \
        "$FD" "$pre" "$A28_TOKEN" "$A28_TOKEN" "$FD" > "$F/tests/a.test.sh" ;;
  esac
  printf '#!/usr/bin/env bash\n# reads .github/workflows/B.yml\nexit 1\n' > "$F/tests/b.test.sh"
  # the other groups' record names a tracked file: a fileless argv (`true`) is `blocked unresolved` since FR1-F1
  printf '#!/usr/bin/env bash\nexit 0\n' > "$F/tests/dummy.test.sh"
  a28_publish "main: selector fixture"
  g "$F" checkout -q feat-x && g "$F" rebase -q main
  printf 'step: a\n' >> "$F/.github/workflows/A.yml"
  g "$F" add -A && g "$F" commit -qm "branch: edit A.yml"
  write_members "$FD/members.txt" <<'EOF'
workflow-consumers|conditional|bash scripts/workflow-consumer-suites.sh --changed-from __BRANCH_ALL__ --run --cap 12
EOF
}
# a28_survivors <started-file> — polls up to 5 s; prints how many recorded `pid token` pairs are still a live
# process whose /proc cmdline carries the token (PID-reuse safe; never a command-line pattern search).
a28_survivors() {
  local f="$1" n pid tok
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    n=0
    while read -r pid tok; do
      [[ -r "/proc/$pid/cmdline" ]] && grep -qaF -- "$tok" "/proc/$pid/cmdline" && n=$((n + 1))
    done < "$f"
    (( n == 0 )) && break
    sleep 0.5
  done
  printf '%s' "$n"
}
a28_reap() {
  local pid tok
  while read -r pid tok; do
    [[ -r "/proc/$pid/cmdline" ]] && grep -qaF -- "$tok" "/proc/$pid/cmdline" && kill -9 "$pid" 2>/dev/null
  done < "$1"
  return 0
}

# W1 a branch-added workflow fires the member, naming the path
a28_plain a28w1; assert_fixture_dir "$F"; assert_fixture_dir "$FD"
printf 'name: x\n' > "$F/.github/workflows/x.yml"; g "$F" add -A && g "$F" commit -qm "branch: x.yml"
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && a28_line PASS 'trigger=workflow-moved:\.github/workflows/x\.yml'; then
  pass "arm 28 W1: a branch adding .github/workflows/x.yml fires workflow-consumers trigger=workflow-moved:<path>"
else fail "arm 28 W1: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"; fi
ASSERTED=$((ASSERTED + 1))
# R8 (#14136): the workflow-consumers member's log survives a PASS (its `done:` lines carry the measured per-suite
# times), retained under the fixture's git common dir; a PASS member under any other name (stub-pass) keeps none
_r8="$(sed -n 's/^RATCHET_LANE member=workflow-consumers retained-log=//p' "$LANE_OUT" | head -n 1)"
_r8d="$(git -C "$F" rev-parse --path-format=absolute --git-common-dir)/ratchet-lane"
if [[ $LANE_RC -eq 0 && -n "$_r8" && -f "$_r8" && "$_r8" == "$_r8d"/*-workflow-consumers.log ]] \
   && grep -qxF 'WORKFLOW_CONSUMERS done: stub.test.sh rc=0 seconds=0' "$_r8" && a28_line PASS '' \
   && ! grep -q '^RATCHET_LANE member=stub-pass retained-log=' "$LANE_OUT" \
   && [[ -z "$(find "$_r8d" -maxdepth 1 -name '*-stub-pass.log' -print -quit 2>/dev/null)" ]]; then
  pass "arm 28 R8: a PASS workflow-consumers member's log is retained under ratchet-lane/; a PASS member of another name is not"
else fail "arm 28 R8: rc=$LANE_RC retained=[$_r8] dir=[$_r8d]; out: $(tail -8 "$LANE_OUT")"; fi
ASSERTED=$((ASSERTED + 1))
# W2 a scripts-only diff SKIPs no-trigger
a28_plain a28w2; assert_fixture_dir "$F"; assert_fixture_dir "$FD"
printf 'echo x\n' > "$F/scripts/helper.sh"; g "$F" add -A && g "$F" commit -qm "branch: scripts only"
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'member=workflow-consumers tier=conditional verdict=SKIP seconds=0 reason=no-trigger'; then
  pass "arm 28 W2: a scripts/-only diff SKIPs workflow-consumers reason=no-trigger"
else fail "arm 28 W2: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"; fi
ASSERTED=$((ASSERTED + 1))
# W3 a workflow deleted on the branch fires
a28_plain a28w3; assert_fixture_dir "$F"; assert_fixture_dir "$FD"
g "$F" rm -q .github/workflows/old.yml && g "$F" commit -qm "branch: delete old.yml"
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && a28_line PASS 'trigger=workflow-moved:\.github/workflows/old\.yml'; then
  pass "arm 28 W3: a workflow deleted on the branch fires workflow-consumers"
else fail "arm 28 W3: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"; fi
ASSERTED=$((ASSERTED + 1))
# W4 a workflow moved only on main does not fire (the documented blind spot: branch side only)
a28_plain a28w4; assert_fixture_dir "$F"; assert_fixture_dir "$FD"
g "$F" checkout -q main
printf 'name: m\n' > "$F/.github/workflows/m.yml"; a28_publish "main: m.yml"
g "$F" checkout -q feat-x
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'member=workflow-consumers tier=conditional verdict=SKIP seconds=0 reason=no-trigger'; then
  pass "arm 28 W4: a workflow moved only on main does not fire workflow-consumers (branch side only)"
else fail "arm 28 W4: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"; fi
ASSERTED=$((ASSERTED + 1))
# W5 branch edits A.yml, main edits B.yml: in the merged scratch only A's consumer runs (b exits 1)
a28_infra a28w5 mark; assert_fixture_dir "$F"; assert_fixture_dir "$FD"
g "$F" checkout -q main
printf 'step: b\n' >> "$F/.github/workflows/B.yml"; a28_publish "main: edit B.yml"
g "$F" checkout -q feat-x
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 && -f "$FD/ran.a" ]] && a28_line PASS 'trigger=workflow-moved:\.github/workflows/A\.yml'; then
  pass "arm 28 W5: branch edits A.yml, main edits B.yml -> only A's consumer runs in the merged scratch"
else fail "arm 28 W5: rc=$LANE_RC ran.a=$([[ -f "$FD/ran.a" ]] && echo yes || echo no); out: $(tail -10 "$LANE_OUT")"; fi
ASSERTED=$((ASSERTED + 1))
# W5m mutation 9: the member diffs the merged scratch (--base __BASE__) instead of the branch list -> B's red
# consumer is selected too, so the member must go RED (W5's expectation would fail on it)
write_members "$FD/members.txt" <<'EOF'
workflow-consumers|conditional|bash scripts/workflow-consumer-suites.sh --base __BASE__ --run --cap 12
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 1 ]] && a28_line RED 'trigger=workflow-moved:'; then
  pass "arm 28 W5m: fed the merged-HEAD diff, the member selects main's B consumer and goes RED (W5 is load-bearing)"
else fail "arm 28 W5m: the merged-diff mutant did not go RED: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"; fi
ASSERTED=$((ASSERTED + 1))
# K rows: the member killed at a 5 s bound leaves no survivor, and its line reads TIMEOUT
for _k in a b; do
  if [[ "$_k" == a ]]; then a28_infra a28ka hang; else a28_infra a28kb mark; fi
  assert_fixture_dir "$F"; assert_fixture_dir "$FD"
  [[ "$_k" == b ]] && : > "$FD/enum.hang"
  : > "$FD/started.$_k"
  run_lane "$F" "$FD/members.txt" PREPUSH_LANE_CONDITIONAL_TIMEOUT=5
  _ns="$(grep -c . "$FD/started.$_k" || true)"; _sv="$(a28_survivors "$FD/started.$_k")"
  # K-a also proves the composed kill path ran the POOL (#14136): its retained member log carries the `pool jobs=`
  # line. K-b's enum.hang kills the selector in its enumerate probe, before selection, so it never prints one.
  _pool=1
  if [[ "$_k" == a ]]; then
    _klog="$(sed -n 's/^RATCHET_LANE member=workflow-consumers retained-log=//p' "$LANE_OUT" | head -n 1)"
    [[ -n "$_klog" && -f "$_klog" ]] && grep -q '^WORKFLOW_CONSUMERS pool jobs=' "$_klog" || _pool=0
  fi
  if (( _ns >= 1 && _sv == 0 && _pool == 1 )) && a28_line TIMEOUT 'trigger=workflow-moved:\.github/workflows/A\.yml load=' \
     && has '(killed at its 5s timeout'; then
    pass "arm 28 K-$_k: the member killed at its 5 s bound scores TIMEOUT and leaves no survivor ($_ns recorded)"
  else fail "arm 28 K-$_k: started=$_ns survivors=$_sv pool-line=$_pool rc=$LANE_RC (started=0 is vacuous: the bound expired before dispatch); out: $(tail -8 "$LANE_OUT")"; fi
  ASSERTED=$((ASSERTED + 1))
  a28_reap "$FD/started.$_k"
done
# K-control: a child that escapes the group via setsid IS seen as a survivor (the check can fail)
a28_infra a28kc setsid; assert_fixture_dir "$F"; assert_fixture_dir "$FD"
: > "$FD/started.a"
run_lane "$F" "$FD/members.txt" PREPUSH_LANE_CONDITIONAL_TIMEOUT=5
_sv="$(a28_survivors "$FD/started.a")"
if (( _sv >= 1 )); then
  pass "arm 28 K-control: a setsid escapee is reported as a survivor (the survivor check is not vacuous)"
else fail "arm 28 K-control: no survivor seen for a setsid child: started=$(grep -c . "$FD/started.a"); out: $(tail -6 "$LANE_OUT")"; fi
ASSERTED=$((ASSERTED + 1))
a28_reap "$FD/started.a"
# K-mut mutation 10: a selector with a self-imposed budget returns 0 before running -> the member PASSes in about
# a second, which K-a's TIMEOUT expectation rejects
a28_infra a28km hang mutant; assert_fixture_dir "$F"; assert_fixture_dir "$FD"
: > "$FD/started.a"
run_lane "$F" "$FD/members.txt" PREPUSH_LANE_CONDITIONAL_TIMEOUT=5
if a28_line PASS 'trigger=workflow-moved:' && ! a28_line TIMEOUT ''; then
  pass "arm 28 K-mut: a selector that stops early PASSes (K-a's TIMEOUT expectation is load-bearing)"
else fail "arm 28 K-mut: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"; fi
ASSERTED=$((ASSERTED + 1))
a28_reap "$FD/started.a"
# S21 __BRANCH_ALL__ reaches the member as ONE argument under a scratch root containing a space and a `&` (SEC-E1)
a28_plain a28s21; assert_fixture_dir "$F"; assert_fixture_dir "$FD"
printf 'name: x\n' > "$F/.github/workflows/x.yml"; g "$F" add -A && g "$F" commit -qm "branch: x.yml"
stub "$FD/argcheck.sh" '[ "$#" = 2 ] && [ "$1" = --changed-from ] && [ -f "$2" ] && grep -qx ".github/workflows/x.yml" "$2"'
write_members "$FD/members.txt" <<EOF
workflow-consumers|conditional|bash $FD/argcheck.sh --changed-from __BRANCH_ALL__
EOF
mkdir -p "$TESTROOT/scratch &base"
a28_s21() {  # <lane-script> <out>
  local rc=0
  ( cd "$F" && env PREPUSH_LANE_MEMBERS_FILE="$FD/members.txt" SOLEUR_SCRATCH_ROOT="$TESTROOT/scratch &base" bash "$1" ) > "$2" 2>&1 || rc=$?
  printf '%s' "$rc"
}
_r="$(a28_s21 "$SUT" "$TESTROOT/a28s21.out")"
if [[ "$_r" == 0 ]] && grep -qE 'member=workflow-consumers tier=conditional verdict=PASS ' "$TESTROOT/a28s21.out"; then
  pass "arm 28 S21: __BRANCH_ALL__ expands printf %q-quoted (one argument, readable) under a scratch root with a space and a &"
else fail "arm 28 S21: rc=$_r; out: $(tail -8 "$TESTROOT/a28s21.out")"; fi
ASSERTED=$((ASSERTED + 1))
assert_fixture_dir "$FD"
mkdir -p "$FD/s21mut/lib"
cp "$REPO_ROOT/scripts/lib/scratch-root.sh" "$FD/s21mut/lib/"
python3 -I - "$SUT" "$FD/s21mut/lane.sh" <<'PY' || fail "arm 28 S21m: the mutation did not land"
import sys
s = open(sys.argv[1]).read(); old = '__BRANCH_ALL__/"$_ba_q"}'
if old not in s: sys.exit(7)
open(sys.argv[2], 'w').write(s.replace(old, '__BRANCH_ALL__/$BRANCH_ALL}', 1))
PY
_r="$(a28_s21 "$FD/s21mut/lane.sh" "$TESTROOT/a28s21m.out")"
if [[ "$_r" == 1 ]] && grep -qE 'member=workflow-consumers tier=conditional verdict=RED ' "$TESTROOT/a28s21m.out"; then
  pass "arm 28 S21m: the unquoted expansion splits the path and the member goes RED (the %q quoting is load-bearing)"
else fail "arm 28 S21m: rc=$_r; out: $(tail -8 "$TESTROOT/a28s21m.out")"; fi
ASSERTED=$((ASSERTED + 1))
# S21m2: the %q value spliced UNQUOTED into the replacement (bash 5.2+ patsub_replacement turns the escaped & into the match)
mkdir -p "$FD/s21mut2/lib"; cp "$REPO_ROOT/scripts/lib/scratch-root.sh" "$FD/s21mut2/lib/"
python3 -I - "$SUT" "$FD/s21mut2/lane.sh" <<'PY' || fail "arm 28 S21m2: the mutation did not land"
import sys
s = open(sys.argv[1]).read(); old = '__BRANCH_ALL__/"$_ba_q"}'
if old not in s: sys.exit(7)
open(sys.argv[2], 'w').write(s.replace(old, '__BRANCH_ALL__/$_ba_q}', 1))
PY
_r="$(a28_s21 "$FD/s21mut2/lane.sh" "$TESTROOT/a28s21m2.out")"
if (( BASH_VERSINFO[0] * 100 + BASH_VERSINFO[1] < 502 )); then
  pass "arm 28 S21m2: bash ${BASH_VERSION} predates patsub_replacement; the unquoted form is equivalent here (SKIP)"
elif [[ "$_r" == 1 ]] && grep -qE 'member=workflow-consumers tier=conditional verdict=RED ' "$TESTROOT/a28s21m2.out"; then
  pass "arm 28 S21m2: an unquoted replacement loses the escaped & and the member goes RED (the quoted replacement is load-bearing)"
else fail "arm 28 S21m2: rc=$_r; out: $(tail -8 "$TESTROOT/a28s21m2.out")"; fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 29: the selector's probe bound is derived by the lane (FR1-F2) ---------------
# env -i strips any caller value, so the lane sets WORKFLOW_CONSUMERS_PROBE_TIMEOUT to a tenth of the conditional bound:
# 90 s by default, 180 s on the ready block's retry (PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800). P1 also sets the caller's
# own value, which must NOT reach the member.
printf '== arm 29: probe bound\n'
for _pc in "default|90|" "retry|180|PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800"; do
  IFS='|' read -r _pn _pw _pe <<<"$_pc"
  new_fixture "a29$_pn"
  stub "$FD/probe-env.sh" "[[ \"\${WORKFLOW_CONSUMERS_PROBE_TIMEOUT:-}\" == $_pw ]] || { echo \"probe=\${WORKFLOW_CONSUMERS_PROBE_TIMEOUT:-unset}\"; exit 1; }" 'exit 0'
  write_members "$FD/members.txt" <<EOF
probe-env|fast|bash $FD/probe-env.sh
EOF
  run_lane "$F" "$FD/members.txt" WORKFLOW_CONSUMERS_PROBE_TIMEOUT=7 $_pe
  if [[ $LANE_RC -eq 0 ]] && has 'verdict=PASS'; then pass "arm 29 P1 ($_pn): members see WORKFLOW_CONSUMERS_PROBE_TIMEOUT=$_pw, not the caller's 7"
  else fail "arm 29 P1 ($_pn): rc=$LANE_RC; out: $(tail -6 "$LANE_OUT")"; fi
  ASSERTED=$((ASSERTED + 1))
done
# P2: a member that stopped itself at its probe bound is not described as killed at the lane's timeout.
new_fixture a29t
stub "$FD/probe-stop.sh" 'echo "WORKFLOW_CONSUMERS blocked reason=probe-timeout group=scripts bound=90s"' 'exit 124'
write_members "$FD/members.txt" <<EOF
probe-stop|fast|bash $FD/probe-stop.sh
EOF
run_lane "$F" "$FD/members.txt"
if has 'member=probe-stop' && has '(stopped itself: its enumerate probe hit the 90s bound inside its 300s timeout' && ! has 'killed at its 300s timeout'; then
  pass "arm 29 P2: a self-stopped probe is worded 'stopped itself', not 'killed at its timeout'"
else fail "arm 29 P2: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"; fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 30: a branch-tier member's bound is derived from its measured duration (Guard 2, #14319) -------
# A branch member with a `measured` row in the MERGED tree's scripts/suite-durations.tsv runs under
# min(COND_TIMEOUT, max(B, ceil(1.5 x measured_s))) at default bounds, and min(COND_TIMEOUT, max(B, 3 x measured_s))
# when any of the three bounds is non-default (#14462); measured_s = ms/1000 truncated; B is MEMBER_TIMEOUT, or an explicit
# PREPUSH_LANE_MEMBER_TIMEOUT at or above the default (an explicit value below it runs verbatim). The row is found by
# exact repo path, then by the member's run_suite label. The timeout shim appends its whole argv ($*, the arm-15b form)
# and scores a `*-to.sh` argv as rc 124 after running it (the arm-27 form). Every bound assertion reads the ONE shim
# line ending `-- <member path>`: run_bounded "$MEMBER_TIMEOUT" also wraps `worktree add` and the enumerate probes log
# 90, so an unscoped "logs N" check would pass or fail on the wrong call. That ONE line holds because no Arm 30 row kills
# a measured member at overloaded=no: the only `*-to.sh` member runs at load 32.00/16, so the #14462 main comparison
# (a second ` -- <path>` dispatch, from the main-baseline worktree) never fires here. Arm 32 owns that comparison.
printf '== arm 30: derived branch-tier member bound\n'
a30_fixture() {  # <name> -> F, FD, the logging timeout shim in $FD/bin, LOADF and TO_LOG
  new_fixture "$1"
  assert_fixture_dir "$FD"
  mkdir -p "$FD/bin" "$F/scripts"
  cat > "$FD/bin/timeout" <<'SHIM'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$PREPUSH_TEST_TIMEOUT_LOG"
if [[ "${1:-}" == "-k" ]]; then shift 2; fi
shift
case " $* " in
  *-to.sh*) "$@"; exit 124 ;;
esac
exec "$@"
SHIM
  chmod +x "$FD/bin/timeout"
  LOADF="$FD/load"; TO_LOG="$FD/timeout.argv"
  assert_fixture_dir "$LOADF"
  assert_fixture_dir "$TO_LOG"
  stub "$FD/pass.sh" 'exit 0'
  write_members "$FD/members.txt" <<EOF
ok|fast|bash $FD/pass.sh
EOF
}
a30_suite() {  # <repo path> ... — a passing branch-tier suite file per path, staged (its parent dir is created)
  local p
  for p in "$@"; do
    assert_fixture_dir "$F/$p"
    mkdir -p "$(dirname "$F/$p")"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$F/$p"
    g "$F" add -- "$p"
  done
}
a30_table() {  # <rows: key<TAB>ms<TAB>kind per line> [table repo path] — writes the table (default
  # scripts/suite-durations.tsv) with a comment header; the caller stages it
  local t="${2:-scripts/suite-durations.tsv}"
  assert_fixture_dir "$F/$t"
  mkdir -p "$(dirname "$F/$t")"
  { printf '# suite-durations fixture\n# group=fixture\n'; printf '%b' "$1"; } > "$F/$t"
}
a30_run() {  # <load1> [ENV=val ...]
  local l="$1"; shift
  printf '%s 1.00 1.00 1/1 1\n' "$l" > "$LOADF"
  : > "$TO_LOG"
  run_lane "$F" "$FD/members.txt" PATH="$FD/bin:$PATH" PREPUSH_LANE_LOADAVG_FILE="$LOADF" PREPUSH_LANE_CORES=16 \
    PREPUSH_TEST_TIMEOUT_LOG="$TO_LOG" "$@"
}
a30_bound() {  # <member repo path> -> the bound the shim saw for that member's one dispatch, else `lines=<n>`
  awk -v m=" -- $1" '
    length($0) > length(m) && substr($0, length($0) - length(m) + 1) == m { n++; b = ($1 == "-k") ? $3 : $1 }
    END { if (n == 1) print b; else print "lines=" n + 0 }' "$TO_LOG"
}
a30_check() {  # <label> <member repo path> <expected bound>
  local got; got="$(a30_bound "$2")"
  if [[ "$got" == "$3" ]]; then pass "arm 30 $1: $2 ran under bound $3"
  else fail "arm 30 $1: $2 ran under [$got], expected $3; shim log: $(grep -F -- " -- $2" "$TO_LOG" | head -3)"; fi
  ASSERTED=$((ASSERTED + 1))
}

# One shared fixture, default bounds, load pinned 32.00/16 (only the *-to.sh member is killed; the rest PASS). The
# member with no row sorts first, so a helper that caches its first result gives every later member 300 (row 3).
# The stub test-all.sh makes MEMBERSHIP_OK=1 and names a run_suite label per member; only the label rows of
# a4-label and a5-both carry durations.
a30_fixture a30s
a30_suite scripts/a0-norow.test.sh scripts/a1-row.test.sh scripts/a2-ceil.test.sh scripts/a3-floor.test.sh \
  scripts/a4-label.test.sh scripts/a5-both.test.sh scripts/a6-round.test.sh scripts/test-a7-hot-to.sh
cat > "$F/scripts/test-all.sh" <<'STUB'
#!/usr/bin/env bash
[[ "${1:-}" == --enumerate-commands ]] || exit 4
if [[ "${2:-}" == scripts ]]; then
  for _p in a0-norow a1-row a2-ceil a3-floor a4-label a5-both a6-round; do
    printf 'SUITE_COMMAND\tscripts/%s\tbash\tscripts/%s.test.sh\n' "$_p" "$_p"
  done
  printf 'SUITE_COMMAND\tscripts/a7-hot\tbash\tscripts/test-a7-hot-to.sh\n'
fi
exit 0
STUB
a30_table 'scripts/a1-row.test.sh\t363000\tmeasured\nscripts/a2-ceil.test.sh\t900000\tmeasured\nscripts/a3-floor.test.sh\t600000\tfloor\nscripts/a4-label\t400000\tmeasured\nscripts/a5-both\t600000\tmeasured\nscripts/a5-both.test.sh\t363000\tmeasured\nscripts/a6-round.test.sh\t363400\tmeasured\nscripts/test-a7-hot-to.sh\t363000\tmeasured\n'
g "$F" add scripts/test-all.sh scripts/suite-durations.tsv
g "$F" commit -qm a30-shared
a30_run 32.00
# H1: a shim that is not on PATH logs nothing, and every bound row below would read `lines=0` for a reason unrelated
# to the bound; name that cause on its own row.
if [[ -s "$TO_LOG" ]]; then pass "arm 30 H1: the timeout shim ran and logged its argv"
else fail "arm 30 H1: the shim log is missing or empty (shim not on PATH?); out: $(tail -6 "$LANE_OUT")"; fi
ASSERTED=$((ASSERTED + 1))
a30_check "row 3 (no row, sorts first)" scripts/a0-norow.test.sh 300
a30_check "row 1 (363000 ms measured)" scripts/a1-row.test.sh 545
a30_check "row 4 (ceiling: 900000 ms)" scripts/a2-ceil.test.sh 900
a30_check "row 5 (a floor row is not a measurement)" scripts/a3-floor.test.sh 300
a30_check "row 6 (run_suite label key)" scripts/a4-label.test.sh 600
a30_check "row 11 (path row wins over label row)" scripts/a5-both.test.sh 545
a30_check "row 13 (ms truncated to s)" scripts/a6-round.test.sh 545
# Rows 1 and 13: the separate bound line, exact, once per derived member; none for a member left at MEMBER_TIMEOUT.
if grep -qFx 'RATCHET_LANE bound member=a1-row.test measured_s=363 bound_s=545' "$LANE_OUT" \
   && grep -qFx 'RATCHET_LANE bound member=a6-round.test measured_s=363 bound_s=545' "$LANE_OUT" \
   && grep -qFx 'RATCHET_LANE bound member=a2-ceil.test measured_s=900 bound_s=900' "$LANE_OUT" \
   && [[ "$(grep -c '^RATCHET_LANE bound ' "$LANE_OUT")" == 6 ]] \
   && ! grep -qE '^RATCHET_LANE bound member=(a0-norow|a3-floor)\.test ' "$LANE_OUT"; then
  pass "arm 30 rows 1/13: one 'RATCHET_LANE bound member=<m> measured_s=<s> bound_s=<b>' line per derived member, none at the flat bound"
else
  fail "arm 30 bound lines: $(grep '^RATCHET_LANE bound' "$LANE_OUT" | head -8)"
fi
ASSERTED=$((ASSERTED + 1))
# Row 8: the bound is not a member_line field (the ready verdict awk reads $4 and $NF), and tally_member gets it.
if [[ $LANE_RC -eq 3 ]] \
   && grep -qE '^RATCHET_LANE member=test-a7-hot-to tier=branch verdict=TIMEOUT seconds=[0-9]+ load=32\.00/16 overloaded=yes$' "$LANE_OUT" \
   && grep -qF '    (killed at its 545s timeout; its output is not a verdict — log retained)' "$LANE_OUT"; then
  pass "arm 30 row 8: a killed derived-bound member keeps the 7-field member line and is 'killed at its 545s timeout'"
else
  fail "arm 30 row 8: rc=$LANE_RC; $(grep -E 'test-a7-hot-to|killed at' "$LANE_OUT" | head -4)"
fi
ASSERTED=$((ASSERTED + 1))
# Guard 3 row 6 (lane side): at default bounds the UNMEASURED hint is the existing text, byte for byte, and the source
# carries exactly one line matching the ready fence's R35 grep.
if grep -qE "^RATCHET_LANE verdict=UNMEASURED .* hint='host overloaded at the timeout: re-launch once with PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600'\$" "$LANE_OUT" \
   && [[ "$(grep -cE '^[[:space:]]*verdict_out "UNMEASURED .*host overloaded at the timeout' "$SUT")" == 1 ]]; then
  pass "arm 30 G3 row 6: the default-bounds UNMEASURED hint is byte-identical and is the only R35-matching source line"
else
  fail "arm 30 G3 row 6: $(grep '^RATCHET_LANE verdict=' "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# Row 2: the table is read from the merged scratch, never the operator's tree. Main gains a 363000 ms row after the
# branch forked; the working tree holds an UNTRACKED table saying 900000 ms. `worktree add HEAD` does not carry
# untracked files, so only a $SCRATCH lookup gives 545 (a repo-root lookup gives the 900 ceiling).
a30_fixture a30m
g "$F" checkout -q main
assert_fixture_dir "$F/scripts"
mkdir -p "$F/scripts"
a30_table 'scripts/b-row.test.sh\t363000\tmeasured\n'
g "$F" add scripts/suite-durations.tsv
g "$F" commit -qm main-table
g "$F" push -q origin main
g "$F" checkout -q feat-x
mkdir -p "$F/scripts"
a30_suite scripts/b-row.test.sh
g "$F" commit -qm b-row
a30_table 'scripts/b-row.test.sh\t900000\tmeasured\n'
a30_run 1.00
a30_check "row 2 (merged-tree table, not the untracked working copy)" scripts/b-row.test.sh 545

# No table in the merged tree: the flat bound, and no bound line. Two members: an awk run with no table operand
# reads the branch loop's stdin (the member list) and swallows the second member's dispatch (#14399).
a30_fixture a30n
a30_suite scripts/n-row.test.sh scripts/n-row2.test.sh
g "$F" commit -qm n-row
a30_run 1.00
a30_check "no table" scripts/n-row.test.sh 300
a30_check "no table, second member still dispatched" scripts/n-row2.test.sh 300
if ! grep -q '^RATCHET_LANE bound ' "$LANE_OUT"; then pass "arm 30 no table: no bound line"
else fail "arm 30 no table printed: $(grep '^RATCHET_LANE bound' "$LANE_OUT")"; fi
ASSERTED=$((ASSERTED + 1))

# Rows 7, 9, 10, 12: the explicit PREPUSH_LANE_MEMBER_TIMEOUT rule, one lane run per value. Since #14462 a run with ANY
# bound non-default derives 3 x measured_s (not 1.5x), still floored at B and capped at COND_TIMEOUT (Guard 2): e-250
# (250 s) separates 3x (750) from 1.5x (375) under the 900 cap, e-466 is the AC4 suite (466423 ms -> 1398 at 1800).
a30_fixture a30e
a30_suite scripts/e-row.test.sh scripts/e-509.test.sh scripts/e-250.test.sh scripts/e-466.test.sh scripts/e-150.test.sh
a30_table 'scripts/e-row.test.sh\t363000\tmeasured\nscripts/e-509.test.sh\t509000\tmeasured\nscripts/e-250.test.sh\t250000\tmeasured\nscripts/e-466.test.sh\t466423\tmeasured\nscripts/e-150.test.sh\t150000\tmeasured\n'
g "$F" add scripts/suite-durations.tsv
g "$F" commit -qm e-rows
a30_run 1.00 PREPUSH_LANE_MEMBER_TIMEOUT=2
a30_check "row 7 (explicit 2 is verbatim)" scripts/e-row.test.sh 2
if ! grep -q '^RATCHET_LANE bound ' "$LANE_OUT"; then pass "arm 30 row 7: an explicit bound below the default prints no bound line"
else fail "arm 30 row 7 printed: $(grep '^RATCHET_LANE bound' "$LANE_OUT")"; fi
ASSERTED=$((ASSERTED + 1))
# Row 9, re-baselined by #14462 (ruling T1): explicit 600 with COND 1800 is a non-default run, so 3x. Two members in one
# run, so a derived bound reused from the first member (Guard 2 row 7) reads 1527 twice.
a30_run 1.00 PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800
a30_check "row 9 (#14462: explicit 600 + COND 1800 is non-default: 509000 ms gives 3x = 1527)" scripts/e-509.test.sh 1527
a30_check "row 9 (#14462: explicit 600 + COND 1800, 363000 ms gives 3x = 1089)" scripts/e-row.test.sh 1089
# Guard 2 row 3: each single non-default export selects 3x on its own (the Arm 31 loop form). e-250 gives 750, never 375.
for _ex in PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600; do
  a30_run 1.00 "$_ex"
  a30_check "#14462 ($_ex alone is non-default: 250000 ms gives 3x = 750)" scripts/e-250.test.sh 750
done
# Guard 2 row 6: explicit 600 alone keeps COND at its default 900, which caps the 3x arm (509 x 3 = 1527 -> 900).
a30_run 1.00 PREPUSH_LANE_MEMBER_TIMEOUT=600
a30_check "#14462 G2 row 6 (explicit 600 only: 3x capped at the default COND 900)" scripts/e-509.test.sh 900
a30_check "#14462 (explicit 600 only: 250000 ms gives 3x = 750 above the 600 floor)" scripts/e-250.test.sh 750
# PAT-1 (review round 1): the floor B still raises a 3x derivation below it. 150000 ms gives 3 x 150 = 450, floored at the
# explicit 600; deleting branch_bound's floor line gives 450. Every other derived-bound row derives at or above B.
a30_check "#14462 floor (explicit 600 only: 150000 ms gives 3x = 450, floored at B = 600)" scripts/e-150.test.sh 600
# Guard 2 row 1 / AC4: the ready path's retry exports run a 466423 ms suite under 1398 s.
a30_run 1.00 PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600
a30_check "#14462 G2 row 1 (retry exports 600/1800/3600: 466423 ms gives 1398)" scripts/e-466.test.sh 1398
a30_run 1.00 PREPUSH_LANE_MEMBER_TIMEOUT=
a30_check "row 10 (an exported empty value is not explicit)" scripts/e-row.test.sh 545
a30_run 1.00 PREPUSH_LANE_MEMBER_TIMEOUT=300
a30_check "row 12 (explicit 300 equals the default: a floor)" scripts/e-row.test.sh 545

# Fixtures (a)-(f), #14399: the lookup reads every readable table of the lane's declared array (scripts, then infra,
# then heavy); an exact path row in ANY table wins over every label row; duplicate keys resolve in declared order.
# Each fixture is its own repo, so a30s's six-bound-line count is untouched. INFRA_T and HEAVY_T name the two
# non-scripts tables; the expected bounds derive from the fixture ms values via (s*3+1)/2, floored at 300.
INFRA_T=apps/web-platform/infra/suite-durations.tsv
HEAVY_T=scripts/suite-durations-heavy.tsv
# a30_stub_enum <label> <path> — a stub runner whose `scripts` group names one SUITE_COMMAND; every group exits 0, so
# the membership probe stays whole.
a30_stub_enum() {
  assert_fixture_dir "$F/scripts/test-all.sh"
  {
    cat <<'STUB'
#!/usr/bin/env bash
[[ "${1:-}" == --enumerate-commands ]] || exit 4
STUB
    printf 'if [[ "${2:-}" == scripts ]]; then printf %%s %q; fi\nexit 0\n' "SUITE_COMMAND"$'\t'"$1"$'\t'"bash"$'\t'"$2"$'\n'
  } > "$F/scripts/test-all.sh"
}
# (a) The actual group-less shape (CTO ruling 2): an infra suite no SUITE_COMMAND names, whole probe. The scripts table
# carries only an unrelated label row; the infra table carries the member's exact path. Before the fix the lane read
# only the scripts table and fell back to 300.
a30_fixture a30a
a30_suite apps/web-platform/infra/a8-infra-only.test.sh
a30_stub_enum scripts/inngest-provision-unit-8562 scripts/followthroughs/inngest-provision-unit-8562.test.sh
a30_table 'scripts/inngest-provision-unit-8562\t769\tmeasured\n'
a30_table 'apps/web-platform/infra/a8-infra-only.test.sh\t369500\tmeasured\n' "$INFRA_T"
g "$F" add scripts/test-all.sh scripts/suite-durations.tsv "$INFRA_T"
g "$F" commit -qm a30a
a30_run 1.00
a30_check "(a) group-less infra member, whole probe" apps/web-platform/infra/a8-infra-only.test.sh 554
if grep -qFx 'RATCHET_LANE bound member=a8-infra-only.test measured_s=369 bound_s=554' "$LANE_OUT" \
   && ! grep -q 'membership-probe=degraded' "$LANE_OUT"; then
  pass "arm 30 (a): the receipt reads measured_s=369 bound_s=554 and the membership probe stayed whole"
else
  fail "arm 30 (a): $(grep -E '^RATCHET_LANE bound|membership-probe' "$LANE_OUT" | head -4)"
fi
ASSERTED=$((ASSERTED + 1))
# (b) Cross-table precedence: the member's scripts-table LABEL row says 400000 ms (600 if it were used), its infra
# exact PATH row says 369500 ms. The path wins across tables.
a30_fixture a30b
a30_suite apps/web-platform/infra/b8-both.test.sh
a30_stub_enum scripts/b8-both apps/web-platform/infra/b8-both.test.sh
a30_table 'scripts/b8-both\t400000\tmeasured\n'
a30_table 'apps/web-platform/infra/b8-both.test.sh\t369500\tmeasured\n' "$INFRA_T"
g "$F" add scripts/test-all.sh scripts/suite-durations.tsv "$INFRA_T"
g "$F" commit -qm a30b
a30_run 1.00
a30_check "(b) infra path row wins over a scripts label row" apps/web-platform/infra/b8-both.test.sh 554
if grep -qFx 'RATCHET_LANE bound member=b8-both.test measured_s=369 bound_s=554' "$LANE_OUT"; then
  pass "arm 30 (b): the receipt names the path row's 369 measured seconds, not the label's 400"
else
  fail "arm 30 (b): $(grep '^RATCHET_LANE bound' "$LANE_OUT" | head -4)"
fi
ASSERTED=$((ASSERTED + 1))
# (c) Scripts table present WITHOUT the row (CTO ruling R6), degraded probe (no runner): the infra member's row is in
# the infra table only, and a heavy-only member's row is in the heavy table only (CTO ruling R3).
a30_fixture a30c
a30_suite apps/web-platform/infra/c8-infra.test.sh scripts/a8-heavy-only.test.sh
a30_table 'scripts/unrelated.test.sh\t363000\tmeasured\n'
a30_table 'apps/web-platform/infra/c8-infra.test.sh\t363000\tmeasured\n' "$INFRA_T"
a30_table 'scripts/a8-heavy-only.test.sh\t337082\tmeasured\n' "$HEAVY_T"
g "$F" add scripts/suite-durations.tsv "$INFRA_T" "$HEAVY_T"
g "$F" commit -qm a30c
a30_run 1.00
a30_check "(c) row only in the infra table" apps/web-platform/infra/c8-infra.test.sh 545
a30_check "(c) row only in the heavy table" scripts/a8-heavy-only.test.sh 506
# (d) Duplicate exact path: scripts says 363000 ms, infra says 900000 ms. Declared order (scripts first) gives 545; a
# reversed order gives the 900 ceiling.
a30_fixture a30d
a30_suite apps/web-platform/infra/d8-dup.test.sh
a30_table 'apps/web-platform/infra/d8-dup.test.sh\t363000\tmeasured\n'
a30_table 'apps/web-platform/infra/d8-dup.test.sh\t900000\tmeasured\n' "$INFRA_T"
g "$F" add scripts/suite-durations.tsv "$INFRA_T"
g "$F" commit -qm a30d
a30_run 1.00
a30_check "(d) duplicate exact path resolves in declared order" apps/web-platform/infra/d8-dup.test.sh 545
# (e) A scripts exact path (363000 ms) against an infra LABEL row (400000 ms) for the same member: the path wins; a
# per-table lookup that tried infra first would return the label's 600.
a30_fixture a30e2
a30_suite scripts/e8-path.test.sh
a30_stub_enum scripts/e8-path scripts/e8-path.test.sh
a30_table 'scripts/e8-path.test.sh\t363000\tmeasured\n'
a30_table 'scripts/e8-path\t400000\tmeasured\n' "$INFRA_T"
g "$F" add scripts/test-all.sh scripts/suite-durations.tsv "$INFRA_T"
g "$F" commit -qm a30e2
a30_run 1.00
a30_check "(e) scripts path row wins over an infra label row" scripts/e8-path.test.sh 545
# (g) No scripts table at all, infra table present: an absent table ahead of a present one hides nothing.
a30_fixture a30g
a30_suite apps/web-platform/infra/g8-noscripts.test.sh
a30_table 'apps/web-platform/infra/g8-noscripts.test.sh\t363000\tmeasured\n' "$INFRA_T"
g "$F" add "$INFRA_T"
g "$F" commit -qm a30g
a30_run 1.00
a30_check "(g) absent scripts table does not hide the infra table" apps/web-platform/infra/g8-noscripts.test.sh 545
# (h) A label row read from a non-scripts table: the scripts table lacks the member, the infra table carries only its
# run_suite label (whole probe), so the label is honoured whichever table holds it.
a30_fixture a30h
a30_suite scripts/h8-lbl.test.sh
a30_stub_enum scripts/h8-lbl scripts/h8-lbl.test.sh
a30_table 'scripts/unrelated.test.sh\t900000\tmeasured\n'
a30_table 'scripts/h8-lbl\t363000\tmeasured\n' "$INFRA_T"
g "$F" add scripts/test-all.sh scripts/suite-durations.tsv "$INFRA_T"
g "$F" commit -qm a30h
a30_run 1.00
a30_check "(h) label row in the infra table" scripts/h8-lbl.test.sh 545
# (i) Declared order past the first pair: a duplicate LABEL (scripts 363000, infra 900000) resolves to the first, and a
# duplicate PATH between infra (363000) and heavy (900000) resolves to infra. Last-label-wins or a heavy-before-infra
# order gives the 900 ceiling.
a30_fixture a30i
a30_suite scripts/i8-lbl.test.sh apps/web-platform/infra/i8-dup.test.sh
a30_stub_enum scripts/i8-lbl scripts/i8-lbl.test.sh
a30_table 'scripts/i8-lbl\t363000\tmeasured\n'
a30_table 'scripts/i8-lbl\t900000\tmeasured\napps/web-platform/infra/i8-dup.test.sh\t363000\tmeasured\n' "$INFRA_T"
a30_table 'apps/web-platform/infra/i8-dup.test.sh\t900000\tmeasured\n' "$HEAVY_T"
g "$F" add scripts/test-all.sh scripts/suite-durations.tsv "$INFRA_T" "$HEAVY_T"
g "$F" commit -qm a30i
a30_run 1.00
a30_check "(i) duplicate label resolves to the first table" scripts/i8-lbl.test.sh 545
a30_check "(i) duplicate path resolves infra before heavy" apps/web-platform/infra/i8-dup.test.sh 545
# (f) Table parity (CTO ruling R4): every tracked *suite-durations*.tsv in this repository is in the lane's declared
# array, and the array names nothing untracked. The exclusion list is empty; a table deliberately not read would be
# listed here with its reason.
A30F_EXCLUDED=()
_decl="$(grep -E '^SUITE_DURATION_TABLES=\(' "$SUT")" || _decl=""
_decl="${_decl#SUITE_DURATION_TABLES=(}"; _decl="${_decl%)*}"
read -r -a _declared <<< "$_decl"
_tracked="$( for _v in $(compgen -e); do [[ "$_v" == GIT_* ]] && unset "$_v"; done
  git -C "$REPO_ROOT" ls-files -- '*suite-durations*.tsv' )" || _tracked=""
_missing=""; _extra=""
while IFS= read -r _t; do
  [[ -n "$_t" ]] || continue
  case " ${_declared[*]} ${A30F_EXCLUDED[*]-} " in *" $_t "*) ;; *) _missing="$_missing $_t" ;; esac
done <<< "$_tracked"
for _t in ${_declared[@]+"${_declared[@]}"}; do
  case $'\n'"$_tracked"$'\n' in *$'\n'"$_t"$'\n'*) ;; *) _extra="$_extra $_t" ;; esac
done
if (( ${#_declared[@]} >= 3 )) && [[ -n "$_tracked" && -z "$_missing" && -z "$_extra" ]]; then
  pass "arm 30 (f): the declared table array (${#_declared[@]}) equals the tracked *suite-durations*.tsv set"
else
  fail "arm 30 (f): declared=[${_declared[*]}] unlisted=[${_missing# }] untracked=[${_extra# }]"
fi
ASSERTED=$((ASSERTED + 1))
# (f2) Cross-table key uniqueness (CTO ruling, 2026-12-20): no key appears in more than one tracked table, so
# branch_bound's declared order and scripts/workflow-consumer-suites.sh's glob order can never return different values.
_dups=""
if (( ${#_declared[@]} > 0 )); then
  _dups="$( cd "$REPO_ROOT" && LC_ALL=C awk -F'\t' '
    FNR == 1 { f++ } $1 == "" || $1 ~ /^#/ { next }
    !(($1, f) in seen) { seen[$1, f] = 1; n[$1]++; where[$1] = where[$1] " " FILENAME }
    END { for (k in n) if (n[k] > 1) print k " in" where[k] }' "${_declared[@]}" 2>/dev/null )" || _dups="unreadable"
fi
if (( ${#_declared[@]} >= 3 )) && [[ -z "$_dups" ]]; then
  pass "arm 30 (f2): no key appears in more than one suite-durations table"
else
  fail "arm 30 (f2): a key may live in exactly one suite-durations table; delete the stale row: ${_dups:-no tables parsed}"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 31: no lane-side relaunch hint once the bounds are non-default (Guard 3 row 5, #14319) ----------------
# The ready path owns the one retry. A lane run with ANY of the three bounds raised must not name a PREPUSH_LANE_
# assignment in its UNMEASURED hint; one export per run, so an "all defaults" test that reads only MEMBER_TIMEOUT fails.
printf '== arm 31: non-default bounds -> no relaunch hint\n'
for _ex in PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600; do
  a27_fixture "a31-${_ex%%=*}"
  stub "$FD/hot-to.sh" 'exit 0'
  write_members "$FD/members.txt" <<EOF
hot|fast|bash $FD/hot-to.sh
EOF
  a27_run 32.00 16 "$_ex"
  V31="$(grep '^RATCHET_LANE verdict=' "$LANE_OUT" | tail -n 1)" || true
  if [[ $LANE_RC -eq 3 && "$V31" == "RATCHET_LANE verdict=UNMEASURED "*" hint='bounds already non-default: no lane-side retry; the READY_LANE verdict block decides'" \
        && "$V31" != *PREPUSH_LANE_* ]]; then
    pass "arm 31 ($_ex): UNMEASURED at raised bounds points at the READY_LANE verdict block and names no PREPUSH_LANE_ assignment"
  else
    fail "arm 31 ($_ex): rc=$LANE_RC; verdict: $V31"
  fi
  ASSERTED=$((ASSERTED + 1))
done

# --- Arm 32: a measured branch TIMEOUT that main also hits is host-slow, not branch-red (Guard 1, #14462) ----------
# A branch-tier member killed at its measured-derived bound with overloaded=no runs once more from a detached origin/main
# worktree (main-baseline) under the same bound and env; main=timeout|unchecked is soft, main=pass|red|absent|unavailable
# is hard. The content-keyed timeout shim logs `$PWD<TAB>$*` (so a scratch dispatch and a main dispatch differ), runs an
# `env ...` argv and scores it rc 124 when its output carries SLOW-MARKER, else its own rc. A32_FAIL_MAIN_ADD=1 fails the
# comparison's `worktree add` without running it; A32_KILL_MAIN_ADD=1 runs it and then TERMs the lane;
# A32_TIMEOUT_MAIN_ADD=1 scores it rc 124 without running it (an add killed at its bound); A32_ADD_SKEW=<s> runs it and
# then moves the fixture clock <s> seconds ahead (the a32_clock `date` shim reads $A32_LOG.skew); A32_TIMEOUT_SKEW=<s>
# moves it <s> seconds ahead when a branch (non-main-baseline) dispatch times out. The branch copy
# of each suite prints the marker; the main copy (committed on origin/main, the arm-3 shape) prints it or not, per row.
# The measured row is 466423 ms, so the default-bound BB_BOUND (699) differs from MEMBER_TIMEOUT (300). One load file per
# run, and at most one deliberately hard member per soft-verdict run (the plan's run-to-row map, R1-R13; R5 is split
# into R5 and R5b because row 18's hard `main=absent` member would drop row 6's retry=load; R12 and R13 are review
# round 1's budget rows: the post-add re-check and the budget-killed add).
printf '== arm 32: main comparison for a measured branch-tier TIMEOUT\n'
export A32_LANE_SUT="$SUT"  # the timeout shim TERMs its parent only when that parent's argv names the lane under test
a32_fixture() {  # <name> -> F, FD, the content-keyed shim in $FD/bin, LOADF, A32_LOG and a passing fast member
  new_fixture "$1"
  assert_fixture_dir "$FD"
  mkdir -p "$FD/bin" "$F/scripts"
  cat > "$FD/bin/timeout" <<'SHIM'
#!/usr/bin/env bash
printf '%s\t%s\n' "$PWD" "$*" >> "$A32_LOG"
if [[ "${1:-}" == "-k" ]]; then shift 2; fi
shift
case " $* " in
  *" worktree add "*main-baseline*)
    if [[ "${A32_FAIL_MAIN_ADD:-}" == 1 ]]; then exit 1; fi
    if [[ "${A32_KILL_MAIN_ADD:-}" == 1 ]]; then "$@"; c=$(tr '\0' ' ' < "/proc/$PPID/cmdline" 2>/dev/null) || c=; if [[ -n "${A32_LANE_SUT:-}" && "$c" == *"$A32_LANE_SUT"* ]]; then kill -TERM "$PPID"; else echo "A32 REFUSED kill: parent is not the lane under test" >> "$A32_LOG"; exit 125; fi; exit 124; fi
    if [[ "${A32_TIMEOUT_MAIN_ADD:-}" == 1 ]]; then exit 124; fi
    if [[ -n "${A32_ADD_SKEW:-}" ]]; then "$@"; printf '%s\n' "$A32_ADD_SKEW" > "$A32_LOG.skew"; exit 0; fi
    exec "$@" ;;
esac
[[ "${1:-}" == env ]] || exec "$@"
_o="$A32_LOG.out.$$"; _rc=0
"$@" > "$_o" 2>&1 || _rc=$?
cat "$_o"
if grep -q SLOW-MARKER "$_o"; then
  _rc=124
  if [[ -n "${A32_TIMEOUT_SKEW:-}" && "$PWD" != *main-baseline* ]]; then printf '%s\n' "$A32_TIMEOUT_SKEW" > "$A32_LOG.skew"; fi
fi
rm -f "$_o"
exit "$_rc"
SHIM
  chmod +x "$FD/bin/timeout"
  LOADF="$FD/load"; A32_LOG="$FD/timeout.log"
  assert_fixture_dir "$LOADF"
  assert_fixture_dir "$A32_LOG"
  stub "$FD/pass.sh" 'exit 0'
  write_members "$FD/members.txt" <<EOF
ok|fast|bash $FD/pass.sh
EOF
}
a32_file() {  # <repo path> <body lines...> — writes and stages one suite file on the checked-out branch
  local p="$1"; shift
  assert_fixture_dir "$F/$p"
  mkdir -p "$(dirname "$F/$p")"
  { printf '#!/usr/bin/env bash\n'; printf '%s\n' "$@"; } > "$F/$p"
  g "$F" add -- "$p"
}
a32_publish_main() {  # commit the staged main copies on main, push them, and rebase feat-x onto them
  g "$F" commit -qm a32-main
  g "$F" push -q origin main
  g "$F" checkout -q feat-x
  g "$F" rebase -q main
}
a32_branch() {  # <table rows> — writes the scripts table and commits the staged branch copies
  a30_table "$1"
  g "$F" add scripts/suite-durations.tsv
  g "$F" commit -qm a32-branch
}
a32_run() {  # <load1> [ENV=val ...]
  local l="$1"; shift
  assert_fixture_dir "$LOADF"; assert_fixture_dir "$A32_LOG"
  printf '%s 1.00 1.00 1/1 1\n' "$l" > "$LOADF"
  : > "$A32_LOG"; rm -f "$A32_LOG.skew"
  run_lane "$F" "$FD/members.txt" PATH="$FD/bin:$PATH" PREPUSH_LANE_LOADAVG_FILE="$LOADF" PREPUSH_LANE_CORES=16 \
    A32_LOG="$A32_LOG" A32_REAL_DATE="$A32_REAL_DATE" "$@"
}
a32_line() {  # <member name> -> its member receipt line (a name may hold dots, so no regex)
  awk -v m="member=$1" '$1 == "RATCHET_LANE" && $2 == m && $3 ~ /^tier=/' "$LANE_OUT"
}
a32_ends() {  # <member name> <suffix> — rc 0 when the member's one line is `... verdict=TIMEOUT ... <suffix>` at its end
  local l; l="$(a32_line "$1")"
  [[ "$(grep -c . <<<"$l")" == 1 && "$l" == *" verdict=TIMEOUT "* && "$l" == *" $2" ]]
}
a32_n() {  # <cwd suffix> <repo path> -> how many shim lines ran that suite from a cwd ending <cwd suffix>
  awk -F'\t' -v w="$1" -v m=" -- $2" '
    function ends(s, t) { return length(s) >= length(t) && substr(s, length(s) - length(t) + 1) == t }
    ends($1, w) && ends($2, m) { n++ } END { print n + 0 }' "$A32_LOG"
}
a32_b() {  # <cwd suffix> <repo path> -> the bound of the first such dispatch
  awk -F'\t' -v w="$1" -v m=" -- $2" '
    function ends(s, t) { return length(s) >= length(t) && substr(s, length(s) - length(t) + 1) == t }
    ends($1, w) && ends($2, m) { split($2, a, " "); print (a[1] == "-k") ? a[3] : a[1]; exit }' "$A32_LOG"
}
a32_main_adds() {  # -> how many shim lines ran the comparison's worktree add
  awk -F'\t' 'index($2, " worktree add ") && index($2, "main-baseline") { n++ } END { print n + 0 }' "$A32_LOG"
}
a32_add_bound() {  # -> the bound the comparison's first worktree add ran under (empty when it never ran)
  awk -F'\t' 'index($2, " worktree add ") && index($2, "main-baseline") { split($2, a, " "); print (a[1] == "-k") ? a[3] : a[1]; exit }' "$A32_LOG"
}
a32_clock() {  # installs a `date` shim in $FD/bin: `date +%s` is the real clock, or the frozen A32_FROZEN=<epoch> when
  # set, plus the seconds in $A32_LOG.skew (absent: 0); the rest is the real date. Only the budget rows (R12, R13)
  # install it; A32_REAL_DATE names the real binary. A frozen clock makes `remaining` exact: elapsed is the skew alone.
  assert_fixture_dir "$FD/bin/date"
  cat > "$FD/bin/date" <<'SHIM'
#!/usr/bin/env bash
if [[ "${1:-}" == +%s && ( -n "${A32_FROZEN:-}" || -s "$A32_LOG.skew" ) ]]; then
  _sk=0; if [[ -s "$A32_LOG.skew" ]]; then _sk="$(cat "$A32_LOG.skew")"; fi
  printf '%s\n' "$(( ${A32_FROZEN:-$("$A32_REAL_DATE" +%s)} + _sk ))"; exit 0
fi
exec "$A32_REAL_DATE" "$@"
SHIM
  chmod +x "$FD/bin/date"
}
A32_REAL_DATE="$(command -v date)"
a32_no_main_wt() {  # rc 0 when the fixture holds no main-baseline worktree, registered or on disk
  local wl="$FD/wt-list.txt"
  assert_fixture_dir "$wl"
  git -C "$F" worktree list --porcelain > "$wl"
  ! grep -qF 'main-baseline' "$wl" && ! compgen -G "$F/.git/worktrees/main-baseline*" >/dev/null
}
A32_ROW='466423\tmeasured'
A32_HINT="hint='host overloaded at the timeout: re-launch once with PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800 PREPUSH_LANE_BUDGET=3600'"

# R1 — rows 1, 15, the must-PASS non-canonical input, and row 14's normal-exit half. Both members time out on main too.
# a.b-c_d.test.sh is dot-and-dash heavy and keyed by its run_suite label (the stub runner names it), run at 0.50/16.
a32_fixture a32r1
assert_fixture_dir "$F"
g "$F" checkout -q main
a32_file scripts/r1-host.test.sh 'echo SENTINEL-A32-R1-MAIN' 'echo SLOW-MARKER'
a32_file scripts/a.b-c_d.test.sh 'echo SLOW-MARKER'
a32_publish_main
a32_file scripts/r1-host.test.sh 'echo SENTINEL-A32-R1-BRANCH' 'echo SLOW-MARKER'
a32_file scripts/a.b-c_d.test.sh 'echo branch' 'echo SLOW-MARKER'
cat > "$F/scripts/test-all.sh" <<'STUB'
#!/usr/bin/env bash
[[ "${1:-}" == --enumerate-commands ]] || exit 4
if [[ "${2:-}" == scripts ]]; then
  printf 'SUITE_COMMAND\tscripts/r1-host\tbash\tscripts/r1-host.test.sh\n'
  printf 'SUITE_COMMAND\tscripts/abcd-label\tbash\tscripts/a.b-c_d.test.sh\n'
fi
exit 0
STUB
g "$F" add scripts/test-all.sh
a32_branch "scripts/r1-host.test.sh\t$A32_ROW\nscripts/abcd-label\t$A32_ROW\n"
a32_run 0.50
if [[ $LANE_RC -eq 3 ]] \
   && grep -qxF "RATCHET_LANE verdict=UNMEASURED members=3 timeout=0 host_slow=2 seconds=$(sed -n 's/^RATCHET_LANE verdict=UNMEASURED .* seconds=\([0-9]*\) .*/\1/p' "$LANE_OUT") merge=ok $A32_HINT" "$LANE_OUT" \
   && a32_ends r1-host.test 'load=0.50/16 overloaded=no main=timeout'; then
  pass "arm 32 row 1: branch TIMEOUT + main TIMEOUT -> main=timeout, UNMEASURED exit 3 with host_slow=2 ahead of an unchanged hint"
else
  fail "arm 32 row 1: rc=$LANE_RC; $(grep -E '^RATCHET_LANE (verdict|member=r1-host)' "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if a32_ends a.b-c_d.test 'load=0.50/16 overloaded=no main=timeout' \
   && grep -qxF 'RATCHET_LANE bound member=a.b-c_d.test measured_s=466 bound_s=699' "$LANE_OUT"; then
  pass "arm 32 must-PASS: a dot-and-dash suite keyed by its run_suite label is still main=timeout under its 699 bound"
else
  fail "arm 32 must-PASS: $(grep -F 'a.b-c_d' "$LANE_OUT" | head -4)"
fi
ASSERTED=$((ASSERTED + 1))
A32_BL="$(sed -n 's/^RATCHET_LANE member=r1-host\.test retained-log=//p' "$LANE_OUT")"
A32_ML="$(sed -n 's/^RATCHET_LANE member=r1-host\.test\.main-baseline retained-log=//p' "$LANE_OUT")"
if [[ -n "$A32_BL" && -n "$A32_ML" && "$A32_BL" != "$A32_ML" && -f "$A32_BL" && -f "$A32_ML" ]] \
   && grep -qF SENTINEL-A32-R1-BRANCH "$A32_BL" && grep -qF SENTINEL-A32-R1-MAIN "$A32_ML" \
   && [[ "$(grep -c ' retained-log=' "$LANE_OUT")" == 4 ]]; then
  pass "arm 32 row 15: a main=timeout member retains two different logs, the branch copy's and the main copy's"
else
  fail "arm 32 row 15: branch=[$A32_BL] main=[$A32_ML]; $(grep ' retained-log=' "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if grep -qxF '    (killed at its 699s timeout; main also timed out under it — logs retained)' "$LANE_OUT" \
   && ! grep -qF SENTINEL-A32 "$LANE_OUT"; then
  pass "arm 32 row 1: the killed line says main also timed out, and neither copy's output is printed"
else
  fail "arm 32 row 1 tail: $(grep -F 'killed at' "$LANE_OUT"; grep -F SENTINEL-A32 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if [[ "$(a32_n /main-baseline scripts/r1-host.test.sh)" == 1 && "$(a32_main_adds)" == 1 ]] && a32_no_main_wt; then
  pass "arm 32 row 14: the comparison worktree was created (one add, one main dispatch) and is gone after a normal exit"
else
  fail "arm 32 row 14: adds=$(a32_main_adds) main-dispatch=$(a32_n /main-baseline scripts/r1-host.test.sh); $(cat "$FD/wt-list.txt")"
fi
ASSERTED=$((ASSERTED + 1))

# R2 — row 9: member A (main=timeout) then member B, a later branch member killed at the flat 300 s bound (no row).
a32_fixture a32r2
g "$F" checkout -q main
a32_file scripts/r2-a.test.sh 'echo SLOW-MARKER'
a32_file scripts/r2-b.test.sh 'exit 0'
a32_publish_main
# TD-1 (review round 1): local `main` lags origin/main, so the suite exists only on origin/main. A comparison that read
# local `main` (or the merge-base's ref name) would say main=absent where origin/main says main=timeout.
g "$F" branch -f main main~1
a32_file scripts/r2-a.test.sh 'echo b' 'echo SLOW-MARKER'
a32_file scripts/r2-b.test.sh 'echo b' 'echo SLOW-MARKER'
a32_branch "scripts/r2-a.test.sh\t$A32_ROW\n"
a32_run 1.00
if [[ $LANE_RC -eq 1 ]] && grep -qE '^RATCHET_LANE verdict=RED members=3 red=2 ' "$LANE_OUT" \
   && a32_ends r2-a.test 'overloaded=no main=timeout' \
   && grep -qE '^RATCHET_LANE member=r2-b\.test tier=branch verdict=TIMEOUT seconds=[0-9]+ load=1\.00/16 overloaded=no$' "$LANE_OUT" \
   && grep -qxF '    (killed at its 300s timeout; its output is not a verdict — log retained)' "$LANE_OUT"; then
  pass "arm 32 row 9: a flat-bound member after a main=timeout member stays hard (no main=, RED exit 1)"
else
  fail "arm 32 row 9: rc=$LANE_RC; $(grep -E '^RATCHET_LANE (verdict|member=r2)' "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if ! git -C "$F" cat-file -e main:scripts/r2-a.test.sh 2>/dev/null \
   && git -C "$F" cat-file -e origin/main:scripts/r2-a.test.sh 2>/dev/null \
   && a32_ends r2-a.test 'overloaded=no main=timeout' && [[ "$(a32_n /main-baseline scripts/r2-a.test.sh)" == 1 ]]; then
  pass "arm 32 TD-1: with local main behind origin/main the comparison still reads origin/main (main=timeout, one main dispatch)"
else
  fail "arm 32 TD-1: $(a32_line r2-a.test); main dispatches=$(a32_n /main-baseline scripts/r2-a.test.sh)"
fi
ASSERTED=$((ASSERTED + 1))

# R3 — rows 2, 3, 4, 10, 11, 12 in one RED run, each read from its own member's main= field.
a32_fixture a32r3
g "$F" checkout -q main
a32_file scripts/test-r3-pass-to.sh 'exit 0'
a32_file scripts/test-r3-red.sh 'exit 1'
a32_file scripts/test-r3-slow.sh 'echo SLOW-MARKER'
a32_publish_main
for _p in test-r3-absent test-r3-pass-to test-r3-red test-r3-slow; do a32_file "scripts/$_p.sh" 'echo b' 'echo SLOW-MARKER'; done
a32_branch "scripts/test-r3-absent.sh\t$A32_ROW\nscripts/test-r3-pass-to.sh\t$A32_ROW\nscripts/test-r3-red.sh\t$A32_ROW\nscripts/test-r3-slow.sh\t$A32_ROW\n"
a32_run 1.00
if [[ $LANE_RC -eq 1 ]] && grep -qE '^RATCHET_LANE verdict=RED members=5 red=4 ' "$LANE_OUT" \
   && a32_ends test-r3-pass-to 'load=1.00/16 overloaded=no main=pass'; then
  pass "arm 32 row 2: a branch-only slowdown (main finishes) -> main=pass, RED exit 1; the comparison is not a member"
else
  fail "arm 32 row 2: rc=$LANE_RC; $(grep -E '^RATCHET_LANE (verdict|member=test-r3)' "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if a32_ends test-r3-absent 'overloaded=no main=absent' && [[ "$(a32_n /main-baseline scripts/test-r3-absent.sh)" == 0 ]]; then
  pass "arm 32 row 3: a suite added on the branch -> main=absent (hard), with no main dispatch"
else
  fail "arm 32 row 3: $(a32_line test-r3-absent); main dispatches=$(a32_n /main-baseline scripts/test-r3-absent.sh)"
fi
ASSERTED=$((ASSERTED + 1))
if a32_ends test-r3-red 'overloaded=no main=red'; then
  pass "arm 32 row 4: the main copy exits 1 -> main=red (hard)"
else
  fail "arm 32 row 4: $(a32_line test-r3-red)"
fi
ASSERTED=$((ASSERTED + 1))
if a32_ends test-r3-slow 'overloaded=no main=timeout' \
   && [[ "$(a32_n /main-baseline scripts/test-r3-slow.sh)" == 1 && "$(a32_n /main-baseline scripts/test-r3-red.sh)" == 1 \
         && "$(a32_n /main-baseline scripts/test-r3-pass-to.sh)" == 1 && "$(a32_main_adds)" == 1 ]]; then
  pass "arm 32 row 10: every qualifying member is compared (three main dispatches, one worktree add)"
else
  fail "arm 32 row 10: $(a32_line test-r3-slow); adds=$(a32_main_adds); $(grep -F main-baseline "$A32_LOG" | head -6)"
fi
ASSERTED=$((ASSERTED + 1))
if [[ "$(a32_n /scratch scripts/test-r3-pass-to.sh)" == 1 && "$(a32_n /main-baseline scripts/test-r3-pass-to.sh)" == 1 ]]; then
  pass "arm 32 row 11: the comparison dispatch runs from the main-baseline worktree, the member from the scratch"
else
  fail "arm 32 row 11: $(grep -F 'test-r3-pass-to' "$A32_LOG")"
fi
ASSERTED=$((ASSERTED + 1))
if [[ "$(a32_b /scratch scripts/test-r3-slow.sh)" == 699 && "$(a32_b /main-baseline scripts/test-r3-slow.sh)" == 699 ]]; then
  pass "arm 32 row 12: the comparison runs under the member's own derived bound (699), not MEMBER_TIMEOUT"
else
  fail "arm 32 row 12: scratch=$(a32_b /scratch scripts/test-r3-slow.sh) main=$(a32_b /main-baseline scripts/test-r3-slow.sh)"
fi
ASSERTED=$((ASSERTED + 1))

# R4 — row 5: the comparison's worktree add fails; two measured TIMEOUT members, one add attempt, one degraded line.
a32_fixture a32r4
g "$F" checkout -q main
a32_file scripts/r4-a.test.sh 'echo SLOW-MARKER'
a32_file scripts/r4-b.test.sh 'echo SLOW-MARKER'
a32_publish_main
a32_file scripts/r4-a.test.sh 'echo b' 'echo SLOW-MARKER'
a32_file scripts/r4-b.test.sh 'echo b' 'echo SLOW-MARKER'
a32_branch "scripts/r4-a.test.sh\t$A32_ROW\nscripts/r4-b.test.sh\t$A32_ROW\n"
a32_run 1.00 A32_FAIL_MAIN_ADD=1
if [[ "$(a32_main_adds)" == 1 && "$(grep -c '^RATCHET_LANE main-baseline=degraded reason=worktree-add$' "$LANE_OUT")" == 1 ]]; then
  pass "arm 32 row 5: a failed comparison add is tried once and reported once (main-baseline=degraded reason=worktree-add)"
else
  fail "arm 32 row 5 add: adds=$(a32_main_adds); $(grep -F 'main-baseline' "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if [[ $LANE_RC -eq 1 ]] && has 'RATCHET_LANE verdict=RED' \
   && a32_ends r4-a.test 'overloaded=no main=unavailable' && a32_ends r4-b.test 'overloaded=no main=unavailable'; then
  pass "arm 32 row 5: main=unavailable on both members is hard (RED exit 1)"
else
  fail "arm 32 row 5: rc=$LANE_RC; $(grep -E '^RATCHET_LANE (verdict|member=r4)' "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# R5 — rows 6 and 16: PREPUSH_LANE_BUDGET=600 (non-default, so the bound is min(900, 1398) = 900; 600 < 900).
a32_fixture a32r5
g "$F" checkout -q main
a32_file scripts/r5-a.test.sh 'echo SLOW-MARKER'
a32_publish_main
a32_file scripts/r5-a.test.sh 'echo b' 'echo SLOW-MARKER'
a32_file scripts/r5-z.test.sh 'exit 0'
a32_branch "scripts/r5-a.test.sh\t$A32_ROW\n"
a32_run 1.00 PREPUSH_LANE_BUDGET=600
if [[ $LANE_RC -eq 2 ]] && grep -qE '^RATCHET_LANE verdict=ABORT members=2 red=1 seconds=[0-9]+ reason=budget-exceeded retry=load$' "$LANE_OUT" \
   && a32_ends r5-a.test 'overloaded=no main=unchecked' \
   && grep -qxF '    (killed at its 900s timeout; main comparison not run: budget — log retained)' "$LANE_OUT"; then
  pass "arm 32 row 6: a budget too short for the comparison -> main=unchecked (soft), ABORT exit 2 with retry=load"
else
  fail "arm 32 row 6: rc=$LANE_RC; $(grep -E '^RATCHET_LANE (verdict|member=r5)|killed at' "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
if grep -qxF 'RATCHET_LANE budget=exceeded cap=600s — main comparison not run; remaining branch members not dispatched' "$LANE_OUT" \
   && [[ -z "$(a32_line r5-z.test)" && "$(a32_main_adds)" == 0 && "$(a32_n /main-baseline scripts/r5-a.test.sh)" == 0 \
         && "$(a32_n /scratch scripts/r5-a.test.sh)" == 1 ]]; then
  pass "arm 32 row 16: the unchecked stop prints its budget=exceeded line and dispatches nothing after it (no add, no main run)"
else
  fail "arm 32 row 16: $(grep -E 'budget=|member=r5' "$LANE_OUT"); adds=$(a32_main_adds)"
fi
ASSERTED=$((ASSERTED + 1))

# R5b — row 18: the same short budget, but the suite was added on the branch: absent is decided before the budget.
a32_fixture a32r5b
a32_file scripts/r5b-new.test.sh 'echo SLOW-MARKER'
a32_branch "scripts/r5b-new.test.sh\t$A32_ROW\n"
a32_run 1.00 PREPUSH_LANE_BUDGET=600
if [[ $LANE_RC -eq 1 ]] && has 'RATCHET_LANE verdict=RED' && a32_ends r5b-new.test 'overloaded=no main=absent' \
   && ! has 'budget=exceeded' && [[ "$(a32_main_adds)" == 0 && "$(a32_n /scratch scripts/r5b-new.test.sh)" == 1 ]]; then
  pass "arm 32 row 18: an impossible comparison reads main=absent (RED exit 1) even under a short budget, with no worktree add"
else
  fail "arm 32 row 18: rc=$LANE_RC; $(grep -E '^RATCHET_LANE (verdict|member=r5b|budget)' "$LANE_OUT"); adds=$(a32_main_adds)"
fi
ASSERTED=$((ASSERTED + 1))

# R6 — row 19 (ruling T3, review round 1): PREPUSH_LANE_BUDGET=1000, bound 900. The remaining budget (about 1000) holds
# the bound, so the comparison runs; the first worktree add is bounded by min(MEMBER_TIMEOUT, remaining - bound), about
# 100 s here, not by a MEMBER_TIMEOUT reserved on top of the bound (which would make this member main=unchecked).
a32_fixture a32r6
g "$F" checkout -q main
a32_file scripts/r6.test.sh 'echo SLOW-MARKER'
a32_publish_main
a32_file scripts/r6.test.sh 'echo b' 'echo SLOW-MARKER'
a32_branch "scripts/r6.test.sh\t$A32_ROW\n"
a32_run 1.00 PREPUSH_LANE_BUDGET=1000
_a32_ab="$(a32_add_bound)"
if [[ $LANE_RC -eq 3 ]] && a32_ends r6.test 'overloaded=no main=timeout' && [[ "$(a32_main_adds)" == 1 ]] \
   && [[ "$_a32_ab" =~ ^[0-9]+$ ]] && (( _a32_ab >= 1 && _a32_ab <= 100 )) \
   && [[ "$(a32_n /main-baseline scripts/r6.test.sh)" == 1 && "$(a32_b /main-baseline scripts/r6.test.sh)" == 900 ]]; then
  pass "arm 32 row 19: remaining >= bound runs the comparison; its add is bounded by the budget left over the bound (${_a32_ab}s)"
else
  fail "arm 32 row 19: rc=$LANE_RC add-bound=[$_a32_ab]; $(grep -E '^RATCHET_LANE (verdict|member=r6)' "$LANE_OUT"); adds=$(a32_main_adds)"
fi
ASSERTED=$((ASSERTED + 1))

# R12 — row 19b: the budget is re-checked after a successful add. The same 1000 s budget, but the add moves the fixture
# clock 200 s ahead (A32_ADD_SKEW), so the remaining budget (about 795) no longer holds the 900 s bound.
a32_fixture a32r12
a32_clock
g "$F" checkout -q main
a32_file scripts/r12.test.sh 'echo SLOW-MARKER'
a32_publish_main
a32_file scripts/r12.test.sh 'echo b' 'echo SLOW-MARKER'
a32_branch "scripts/r12.test.sh\t$A32_ROW\n"
a32_run 1.00 PREPUSH_LANE_BUDGET=1000 A32_ADD_SKEW=200
if [[ $LANE_RC -eq 2 ]] && grep -qE '^RATCHET_LANE verdict=ABORT members=2 red=1 seconds=[0-9]+ reason=budget-exceeded retry=load$' "$LANE_OUT" \
   && a32_ends r12.test 'overloaded=no main=unchecked' && [[ "$(a32_main_adds)" == 1 ]] \
   && [[ "$(a32_n /main-baseline scripts/r12.test.sh)" == 0 ]] && ! has 'main-baseline=degraded'; then
  pass "arm 32 row 19b: an add that leaves less than the bound -> main=unchecked with no main dispatch (ABORT retry=load)"
else
  fail "arm 32 row 19b: rc=$LANE_RC; $(grep -E '^RATCHET_LANE (verdict|member=r12|main-baseline)' "$LANE_OUT"); adds=$(a32_main_adds) main=$(a32_n /main-baseline scripts/r12.test.sh)"
fi
ASSERTED=$((ASSERTED + 1))

# R13 — row 19c: an add killed at its BUDGET-derived bound (rc 124 under the ~100 s allowance) is the budget running
# out, so main=unchecked (soft), never unavailable; the same rc at the full MEMBER_TIMEOUT allowance (default budget) is
# a failed add (main=unavailable plus the degraded line).
a32_fixture a32r13
g "$F" checkout -q main
a32_file scripts/r13.test.sh 'echo SLOW-MARKER'
a32_publish_main
a32_file scripts/r13.test.sh 'echo b' 'echo SLOW-MARKER'
a32_branch "scripts/r13.test.sh\t$A32_ROW\n"
a32_run 1.00 PREPUSH_LANE_BUDGET=1000 A32_TIMEOUT_MAIN_ADD=1
if [[ $LANE_RC -eq 2 ]] && grep -qE '^RATCHET_LANE verdict=ABORT members=2 red=1 seconds=[0-9]+ reason=budget-exceeded retry=load$' "$LANE_OUT" \
   && a32_ends r13.test 'overloaded=no main=unchecked' && [[ "$(a32_main_adds)" == 1 ]] && ! has 'main-baseline=degraded'; then
  pass "arm 32 row 19c: an add killed at its budget-derived bound -> main=unchecked (soft), no degraded line"
else
  fail "arm 32 row 19c: rc=$LANE_RC; $(grep -E '^RATCHET_LANE (verdict|member=r13|main-baseline)' "$LANE_OUT"); adds=$(a32_main_adds)"
fi
ASSERTED=$((ASSERTED + 1))
a32_run 1.00 A32_TIMEOUT_MAIN_ADD=1
if [[ $LANE_RC -eq 1 ]] && has 'RATCHET_LANE verdict=RED' && a32_ends r13.test 'overloaded=no main=unavailable' \
   && [[ "$(a32_add_bound)" == 300 ]] && grep -qx 'RATCHET_LANE main-baseline=degraded reason=worktree-add' "$LANE_OUT"; then
  pass "arm 32 row 19c: the same kill at the full MEMBER_TIMEOUT allowance is a failed add (main=unavailable, degraded line)"
else
  fail "arm 32 row 19c (default budget): rc=$LANE_RC add-bound=$(a32_add_bound); $(grep -E '^RATCHET_LANE (verdict|member=r13|main-baseline)' "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
# Review round 2 (TD2-1, TD2-3): the two halves of the budget-kill test vary one at a time, on a frozen clock
# (a32_clock, A32_FROZEN) so the allowance is exact. (a) A non-timeout add failure (rc 1) under the same 100 s budget
# allowance stays hard: only a KILL at a budget-derived allowance is the budget running out. (b) A kill at the full
# MEMBER_TIMEOUT allowance under a non-default budget (3600: bound 900, allowance min(300, 2700) = 300) stays hard: the
# test keys on the allowance, not on the bounds mode. (c) remaining == bound leaves an allowance of 0: unchecked with
# no add (`timeout 0` would be no limit at all).
a32_clock
a32_run 1.00 PREPUSH_LANE_BUDGET=1000 A32_FROZEN="$(date +%s)" A32_FAIL_MAIN_ADD=1
if [[ $LANE_RC -eq 1 ]] && has 'RATCHET_LANE verdict=RED' && a32_ends r13.test 'overloaded=no main=unavailable' \
   && [[ "$(a32_add_bound)" == 100 && "$(a32_main_adds)" == 1 ]] \
   && grep -qx 'RATCHET_LANE main-baseline=degraded reason=worktree-add' "$LANE_OUT"; then
  pass "arm 32 row 19c (a): a non-timeout add failure under a budget-derived allowance is hard (main=unavailable, degraded line)"
else
  fail "arm 32 row 19c (a): rc=$LANE_RC add-bound=$(a32_add_bound) adds=$(a32_main_adds); $(grep -E '^RATCHET_LANE (verdict|member=r13|main-baseline)' "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
a32_run 1.00 PREPUSH_LANE_BUDGET=3600 A32_TIMEOUT_MAIN_ADD=1
if [[ $LANE_RC -eq 1 ]] && has 'RATCHET_LANE verdict=RED' && a32_ends r13.test 'overloaded=no main=unavailable' \
   && [[ "$(a32_add_bound)" == 300 ]] && grep -qx 'RATCHET_LANE main-baseline=degraded reason=worktree-add' "$LANE_OUT"; then
  pass "arm 32 row 19c (b): a kill at the full MEMBER_TIMEOUT allowance under a non-default budget is hard (main=unavailable)"
else
  fail "arm 32 row 19c (b): rc=$LANE_RC add-bound=$(a32_add_bound); $(grep -E '^RATCHET_LANE (verdict|member=r13|main-baseline)' "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))
a32_run 1.00 PREPUSH_LANE_BUDGET=1000 A32_FROZEN="$(date +%s)" A32_TIMEOUT_SKEW=100
if [[ $LANE_RC -eq 2 ]] && grep -qE '^RATCHET_LANE verdict=ABORT members=2 red=1 seconds=[0-9]+ reason=budget-exceeded retry=load$' "$LANE_OUT" \
   && a32_ends r13.test 'overloaded=no main=unchecked' && [[ "$(a32_main_adds)" == 0 ]] \
   && [[ "$(a32_n /main-baseline scripts/r13.test.sh)" == 0 ]] && ! has 'main-baseline=degraded'; then
  pass "arm 32 row 19c (c): remaining == bound leaves no add allowance -> main=unchecked with no add (never an unbounded add)"
else
  fail "arm 32 row 19c (c): rc=$LANE_RC adds=$(a32_main_adds) add-bound=$(a32_add_bound); $(grep -E '^RATCHET_LANE (verdict|member=r13|main-baseline|budget)' "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

# R7 — row 7: a MEASURED member killed at 32.00/16 is overloaded; no comparison runs for it.
a32_fixture a32r7
g "$F" checkout -q main
a32_file scripts/r7.test.sh 'echo SLOW-MARKER'
a32_publish_main
a32_file scripts/r7.test.sh 'echo b' 'echo SLOW-MARKER'
a32_branch "scripts/r7.test.sh\t$A32_ROW\n"
a32_run 32.00
if [[ $LANE_RC -eq 3 ]] && grep -qE '^RATCHET_LANE verdict=UNMEASURED members=2 timeout=1 seconds=' "$LANE_OUT" \
   && grep -qE '^RATCHET_LANE member=r7\.test tier=branch verdict=TIMEOUT seconds=[0-9]+ load=32\.00/16 overloaded=yes$' "$LANE_OUT" \
   && [[ "$(a32_n '' scripts/r7.test.sh)" == 1 && "$(a32_main_adds)" == 0 ]]; then
  pass "arm 32 row 7: an overloaded measured TIMEOUT ends overloaded=yes with no main= and exactly one dispatch"
else
  fail "arm 32 row 7: rc=$LANE_RC; $(grep -E '^RATCHET_LANE (verdict|member=r7)' "$LANE_OUT"); $(grep -F r7.test "$A32_LOG")"
fi
ASSERTED=$((ASSERTED + 1))

# R8 — rows 8 and 13 (behaviour): an unmeasured branch member and a fast member, both killed at 1.00/16.
a32_fixture a32r8
g "$F" checkout -q main
a32_file scripts/r8-flat.test.sh 'echo SLOW-MARKER'
a32_publish_main
a32_file scripts/r8-flat.test.sh 'echo b' 'echo SLOW-MARKER'
a32_branch 'scripts/unrelated.test.sh\t466423\tmeasured\n'
stub "$FD/fast-slow.sh" 'echo SLOW-MARKER'
write_members "$FD/members.txt" <<EOF
fastslow|fast|bash $FD/fast-slow.sh
EOF
a32_run 1.00
if [[ $LANE_RC -eq 1 ]] && has 'RATCHET_LANE verdict=RED' \
   && grep -qE '^RATCHET_LANE member=r8-flat\.test tier=branch verdict=TIMEOUT seconds=[0-9]+ load=1\.00/16 overloaded=no$' "$LANE_OUT" \
   && [[ "$(a32_n /scratch scripts/r8-flat.test.sh)" == 1 && "$(a32_n /main-baseline scripts/r8-flat.test.sh)" == 0 && "$(a32_main_adds)" == 0 ]]; then
  pass "arm 32 row 8: an unmeasured (flat-bound) branch TIMEOUT gets no comparison and no main= field"
else
  fail "arm 32 row 8: rc=$LANE_RC; $(grep -E '^RATCHET_LANE (verdict|member=r8)' "$LANE_OUT"); adds=$(a32_main_adds)"
fi
ASSERTED=$((ASSERTED + 1))
if grep -qE '^RATCHET_LANE member=fastslow tier=fast verdict=TIMEOUT seconds=[0-9]+ load=1\.00/16 overloaded=no$' "$LANE_OUT" \
   && [[ "$(grep -cF 'fast-slow.sh' "$A32_LOG")" == 1 ]]; then
  pass "arm 32 row 13: a fast member killed at overloaded=no gets no comparison and no main= field"
else
  fail "arm 32 row 13: $(grep -F fastslow "$LANE_OUT"); $(grep -F fast-slow.sh "$A32_LOG")"
fi
ASSERTED=$((ASSERTED + 1))
# Row 13 (source pin): exactly one main_baseline call site, in the branch-touched loop (after `branch_bound "$bf"`, before
# __DISPATCH_BLOCK_END__). The fast loop runs before BB_MEASURED is ever set, so only the source can pin it.
_a32_sites="$(awk '/^[[:space:]]*#/ { next } /main_baseline "/ { print NR }' "$SUT")"
_a32_bb="$(grep -nE '^[[:space:]]*branch_bound "\$bf"$' "$SUT" | cut -d: -f1)" || _a32_bb=""
_a32_de="$(grep -nF '# __DISPATCH_BLOCK_END__' "$SUT" | cut -d: -f1)" || _a32_de=""
if [[ "$(grep -c . <<<"$_a32_sites")" == 1 && "$(grep -c . <<<"$_a32_bb")" == 1 && "$(grep -c . <<<"$_a32_de")" == 1 ]] \
   && (( _a32_bb < _a32_sites && _a32_sites < _a32_de )); then
  pass "arm 32 row 13: one main_baseline call site, inside the branch-touched loop"
else
  fail "arm 32 row 13 source: call sites=[$_a32_sites] branch_bound=[$_a32_bb] block end=[$_a32_de]"
fi
ASSERTED=$((ASSERTED + 1))
# Discoverability (the plan's Observability test) and the single producer of the field the ready block reads at $NF.
_a32_code="$TESTROOT/a32-lane-code.txt"
assert_fixture_dir "$_a32_code"
grep -v '^[[:space:]]*#' "$SUT" > "$_a32_code" || true
if [[ "$(grep -c 'say "main-baseline=degraded reason=' "$SUT")" == 1 ]] \
   && [[ "$(grep -cE '[A-Za-z_]+=\$_mc([^A-Za-z0-9_]|$)' "$_a32_code")" == 1 ]] \
   && grep -qF ' main=$_mc"' "$_a32_code"; then
  pass "arm 32: one main-baseline=degraded emitter and one main=\$_mc emitter in the lane"
else
  fail "arm 32 emitters: $(grep -nE 'main-baseline=degraded|=\$_mc' "$SUT")"
fi
ASSERTED=$((ASSERTED + 1))

# R9 — row 14 (TERM): the main copy touches a file and sleeps; TERM the lane once it exists. No worktree may remain.
a32_fixture a32r9
g "$F" checkout -q main
a32_file scripts/r9.test.sh "touch '$FD/main-started'" 'sleep 2' 'exit 0'
a32_publish_main
a32_file scripts/r9.test.sh 'echo b' 'echo SLOW-MARKER'
a32_branch "scripts/r9.test.sh\t$A32_ROW\n"
assert_fixture_dir "$LOADF"; assert_fixture_dir "$A32_LOG"
printf '1.00 1.00 1.00 1/1 1\n' > "$LOADF"
: > "$A32_LOG"
LANE_OUT="$TESTROOT/lane-out.$((SEQ))"; SEQ=$((SEQ + 1))
assert_fixture_dir "$LANE_OUT"
( cd "$F" && exec env PATH="$FD/bin:$PATH" PREPUSH_LANE_LOADAVG_FILE="$LOADF" PREPUSH_LANE_CORES=16 A32_LOG="$A32_LOG" \
    PREPUSH_LANE_MEMBERS_FILE="$FD/members.txt" SOLEUR_SCRATCH_ROOT="$TESTROOT/scratchbase" bash "$SUT" ) >"$LANE_OUT" 2>&1 &
_a32_pid=$!
_a32_w=0
while [[ ! -e "$FD/main-started" ]] && (( _a32_w < 300 )); do sleep 0.1; _a32_w=$((_a32_w + 1)); done
kill -TERM "$_a32_pid" 2>/dev/null || true
LANE_RC=0; wait "$_a32_pid" || LANE_RC=$?
if [[ -e "$FD/main-started" && $LANE_RC -eq 143 ]] && a32_no_main_wt; then
  pass "arm 32 row 14: a lane TERMed while the comparison runs leaves no main-baseline worktree or registration"
else
  fail "arm 32 row 14 (TERM): rc=$LANE_RC started=$([[ -e "$FD/main-started" ]] && echo yes || echo no); $(cat "$FD/wt-list.txt" 2>/dev/null)"
fi
ASSERTED=$((ASSERTED + 1))

# R10 — row 17: the shim runs the comparison's add, then TERMs the lane, so the state is `attempted`, never `failed`.
a32_fixture a32r10
g "$F" checkout -q main
a32_file scripts/r10.test.sh 'echo SLOW-MARKER'
a32_publish_main
a32_file scripts/r10.test.sh 'echo b' 'echo SLOW-MARKER'
a32_branch "scripts/r10.test.sh\t$A32_ROW\n"
a32_run 1.00 A32_KILL_MAIN_ADD=1
if [[ $LANE_RC -eq 143 && "$(a32_main_adds)" == 1 ]] && a32_no_main_wt; then
  pass "arm 32 row 17: a TERM right after the comparison's add still prunes its registration"
else
  fail "arm 32 row 17: rc=$LANE_RC adds=$(a32_main_adds); $(cat "$FD/wt-list.txt" 2>/dev/null); $(ls "$F/.git/worktrees" 2>/dev/null)"
fi
ASSERTED=$((ASSERTED + 1))

# R11 — harness RED: R3's row-2 member under Arm 27's always-124 shim. Both copies really time out (`*-to.sh`), so the
# member reads main=timeout where row 2 requires main=pass: row 2 holds only because the shim tells the trees apart.
a27_fixture a32r11
mkdir -p "$F/scripts"
g "$F" checkout -q main
a32_file scripts/test-r3-pass-to.sh 'exit 0'
a32_publish_main
a32_file scripts/test-r3-pass-to.sh 'echo b'
a32_branch "scripts/test-r3-pass-to.sh\t$A32_ROW\n"
stub "$FD/pass.sh" 'exit 0'
write_members "$FD/members.txt" <<EOF
ok|fast|bash $FD/pass.sh
EOF
a27_run 1.00 16
if a32_ends test-r3-pass-to 'overloaded=no main=timeout'; then
  pass "arm 32 harness: under the always-124 shim row 2's member reads main=timeout, so row 2 needs the content-keyed shim"
else
  fail "arm 32 harness: $(a32_line test-r3-pass-to)"
fi
ASSERTED=$((ASSERTED + 1))

# --- Arm 33: check10-manifest conditional member (proposal 14990-03) ------------------
printf '== arm 33: check10-manifest conditional member\n'
A33_INTEGRITY="$REPO_ROOT/plugins/soleur/test/preflight-check10-suite-integrity.test.sh"
A33_WANT="$({ sed -n '/^SUITES=(/,/^)/p' "$A33_INTEGRITY" | grep -oE 'plugins/soleur/test/[^[:space:]")]+' || true
  sed -nE 's/^MANIFEST="([^"]+)"$/\1/p' "$A33_INTEGRITY"
  printf 'plugins/soleur/test/preflight-check10-suite-integrity.test.sh\n'; } | LC_ALL=C sort -u)"
A33_GOT="$({ sed -n '/^check10_manifest_reason() {/,/^}/p' "$SUT" \
  | grep -oE 'plugins/soleur/test/[A-Za-z0-9_./-]+' || true; } | LC_ALL=C sort -u)"
if [[ -n "$A33_WANT" && -n "$A33_GOT" && "$A33_WANT" == "$A33_GOT" ]] \
   && (( $(grep -c . <<<"$A33_GOT") == 6 )); then
  pass "arm 33 C1: check10_manifest_reason() paths match SUITES + MANIFEST + integrity suite (6 paths)"
else
  fail "arm 33 C1: check10_manifest_reason() drifted — want=[$A33_WANT] got=[$A33_GOT]"
fi
ASSERTED=$((ASSERTED + 1))

_a33_idx=0
while IFS= read -r _c10p; do
  [[ -n "$_c10p" ]] || continue
  _a33_idx=$((_a33_idx + 1))
  new_fixture "a33_hit_${_a33_idx}"
  assert_fixture_dir "$F"
  assert_fixture_dir "$FD"
  mkdir -p "$F/${_c10p%/*}"
  if [[ "$_c10p" == *.sh ]]; then
    printf '#!/usr/bin/env bash\nexit 0\n' > "$F/$_c10p"
  else
    printf '// check10 change %s\n' "$_a33_idx" > "$F/$_c10p"
  fi
  g "$F" add "$_c10p" && g "$F" commit -qm "touch $_c10p"
  stub "$FD/pass.sh" 'exit 0'
  stub "$FD/c10.sh" 'echo check10-manifest-ran; exit 0'
  write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
check10-manifest|conditional|bash $FD/c10.sh
EOF
  run_lane "$F" "$FD/members.txt"
  if [[ $LANE_RC -eq 0 ]] \
     && grep -qE "^RATCHET_LANE member=check10-manifest tier=conditional verdict=PASS seconds=[0-9]+ trigger=check10-moved:${_c10p//./\\.}$" "$LANE_OUT"; then
    pass "arm 33 C2.${_a33_idx}: touching $_c10p fires check10-manifest"
  else
    fail "arm 33 C2.${_a33_idx} ($_c10p): rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
  fi
  ASSERTED=$((ASSERTED + 1))
done <<<"$A33_WANT"

new_fixture a33_miss
assert_fixture_dir "$FD"
stub "$FD/pass.sh" 'exit 0'
stub "$FD/c10.sh" 'echo should-not-run; exit 1'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
check10-manifest|conditional|bash $FD/c10.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'member=check10-manifest tier=conditional verdict=SKIP seconds=0 reason=no-trigger'; then
  pass "arm 33 C3: unrelated diff skips check10-manifest reason=no-trigger"
else
  fail "arm 33 C3: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

new_fixture a33_nobase
assert_fixture_dir "$FD"
g "$F" remote set-url origin "$FD/does-not-exist.git"
g "$F" update-ref -d refs/remotes/origin/main
stub "$FD/pass.sh" 'exit 0'
stub "$FD/c10.sh" 'echo should-not-run; exit 1'
write_members "$FD/members.txt" <<EOF
stub-pass|fast|bash $FD/pass.sh
check10-manifest|conditional|bash $FD/c10.sh
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] && has 'member=check10-manifest tier=conditional verdict=SKIP seconds=0 reason=no-merge-base'; then
  pass "arm 33 C3b: empty merge base skips check10-manifest reason=no-merge-base"
else
  fail "arm 33 C3b: rc=$LANE_RC; out: $(tail -8 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

new_fixture a33_branch_tier
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
mkdir -p "$F/plugins/soleur/test"
cat > "$F/plugins/soleur/test/preflight-check10-suite-integrity.test.sh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--manifest-only" ]]; then
  echo "manifest-only-ok"
  exit 0
fi
echo "full-suite-branch-tier-ok"
exit 0
EOF
chmod +x "$F/plugins/soleur/test/preflight-check10-suite-integrity.test.sh"
g "$F" add plugins/soleur/test/preflight-check10-suite-integrity.test.sh
g "$F" commit -qm "edit integrity suite"
write_members "$FD/members.txt" <<'EOF'
check10-manifest|conditional|bash plugins/soleur/test/preflight-check10-suite-integrity.test.sh --manifest-only
EOF
run_lane "$F" "$FD/members.txt"
if [[ $LANE_RC -eq 0 ]] \
   && grep -qE '^RATCHET_LANE member=check10-manifest tier=conditional verdict=PASS seconds=[0-9]+ trigger=check10-moved:plugins/soleur/test/preflight-check10-suite-integrity\.test\.sh$' "$LANE_OUT" \
   && grep -qE '^RATCHET_LANE member=preflight-check10-suite-integrity\.test tier=branch verdict=PASS seconds=[0-9]+$' "$LANE_OUT" \
   && ! has 'reason=in-member-table'; then
  pass "arm 33 C4: editing preflight-check10-suite-integrity.test.sh runs BOTH check10-manifest and full branch-tier suite (not suppressed by MEMBER_FILES)"
else
  fail "arm 33 C4: rc=$LANE_RC; out: $(tail -10 "$LANE_OUT")"
fi
ASSERTED=$((ASSERTED + 1))

new_fixture a33_manifest_only
assert_fixture_dir "$F"
assert_fixture_dir "$FD"
mkdir -p "$F/plugins/soleur/test/fixtures" "$FD/fakebin"
assert_fixture_dir "$FD/fakebin"
cp "$A33_INTEGRITY" "$F/plugins/soleur/test/preflight-check10-suite-integrity.test.sh"
cp "$REPO_ROOT/plugins/soleur/test/fixtures/check10-test-manifest.txt" "$F/plugins/soleur/test/fixtures/check10-test-manifest.txt"
while IFS= read -r _s; do
  [[ -n "$_s" ]] || continue
  cp "$REPO_ROOT/$_s" "$F/$_s"
done < <(sed -n '/^SUITES=(/,/^)/p' "$A33_INTEGRITY" | grep -oE 'plugins/soleur/test/[^[:space:]")]+')
stub "$FD/fakebin/bun" "touch '$FD/bun-called'; exit 99"
_c5_out="$FD/c5-clean.out"
assert_fixture_dir "$_c5_out"
_c5_rc=0
( cd "$F" && PATH="$FD/fakebin:$PATH" bash "$F/plugins/soleur/test/preflight-check10-suite-integrity.test.sh" --manifest-only ) >"$_c5_out" 2>&1 || _c5_rc=$?
if [[ $_c5_rc -eq 0 && ! -e "$FD/bun-called" ]] && grep -qE 'all [0-9]+ manifest tests still declared' "$_c5_out"; then
  pass "arm 33 C5a: --manifest-only passes on clean Check 10 copy without invoking bun"
else
  fail "arm 33 C5a: rc=$_c5_rc bun_called=$(test -e "$FD/bun-called" && echo yes || echo no); out: $(cat "$_c5_out")"
fi
ASSERTED=$((ASSERTED + 1))

sed -i 's/the gate script exists and answers --self-check inside its 15s bound/renamed gate script test/' \
  "$F/plugins/soleur/test/fullsuite-merge-gate.test.ts"
_c5d_out="$FD/c5-drift.out"
assert_fixture_dir "$_c5d_out"
_c5d_rc=0
( cd "$F" && PATH="$FD/fakebin:$PATH" bash "$F/plugins/soleur/test/preflight-check10-suite-integrity.test.sh" --manifest-only ) >"$_c5d_out" 2>&1 || _c5d_rc=$?
if [[ $_c5d_rc -ne 0 && ! -e "$FD/bun-called" ]] \
   && grep -qF 'missing: the gate script exists and answers --self-check inside its 15s bound' "$_c5d_out"; then
  pass "arm 33 C5b: --manifest-only fails RED on planted test-name drift with missing: line and zero bun calls"
else
  fail "arm 33 C5b: rc=$_c5d_rc bun_called=$(test -e "$FD/bun-called" && echo yes || echo no); out: $(cat "$_c5d_out")"
fi
ASSERTED=$((ASSERTED + 1))

_c5u_rc=0
( cd "$F" && bash "$F/plugins/soleur/test/preflight-check10-suite-integrity.test.sh" --bogus-flag ) >/dev/null 2>&1 || _c5u_rc=$?
if [[ $_c5u_rc -eq 2 ]]; then
  pass "arm 33 C5c: preflight-check10-suite-integrity.test.sh rejects unknown flag with exit 2"
else
  fail "arm 33 C5c: expected exit 2 on unknown flag, got $_c5u_rc"
fi
ASSERTED=$((ASSERTED + 1))

printf '\n=== Results: %s passed, %s failed ===\n' "$PASS" "$FAIL"

# ANTI-VACUITY FLOOR — raise in lockstep when adding assertions. The floor
# counts ASSERTED (call-site increments), not pass/fail, so a verdict-helper
# mutation cannot satisfy it.
# 303 = the exact dynamic count of ASSERTED increments: 92 straight-line call sites (82 + the 10 #13930 added on main) + 3 x 16 (the three
# member-table parity loops, one per shipped member row) + 2 (the arm 25 argv pair loop) + 8 (the L27 static
# pins: one loop site run over 4 flags, plus the read count, the grep -a pin, the LC_ALL=C pin and the
# read-error-arm pin) + 35 (Arm 26 table rows: the 34 before L18d plus l18d) + 5 (L28a-L28e: the PATH-shadowed grep/git read-error rows)
# + 16 (Arm 27, Guard 3: U1 x4, the 3-load loop, U5 x2, U6, U7, U8, the 2-case budget loop, U9b, U11)
# + 3 (the workflow-consumers member row, once per parity loop) + 12 (Arm 28, Guard 2: W1-W5, W5m, the 2-case K loop,
# K-control, K-mut, S21, S21m; + 1 R8 for #14136's retain-on-PASS row) + 3 (Arm 29: the 2-case probe-bound loop, P2) + 1 (measured, not itemized: the merged
# tree counts 303, one above these #13966 terms; #13966's own comment summed to 221 against its floor of 224)
# + 24 (#14096 ci-step-only rows: 10 in a13j, 10 in a13l, 1 in a13m, 3 in a13k) + 19 (#14096 review rows:
# the a13n loops over 3 + 7 shapes and the a13o loops over 3 + 6 triggers) + 17 (#14096 fix round: the a13p
# loops over 2 + 12 shapes, pushscalar in a13o, and qfirst + dashblk in a13n) + 9 (#14096 escalated round:
# a13q, 1 SKIP row + a loop over 8 held shapes) + 9 (#14096 escalated round 2: qfirst leaves a13n (-1); a13p
# loops over 1 + 10 shapes (-3); a13q 1 + 9 (+1); a13r 1 + 11 (+12)) + 20 (#14319 Arm 30, Guard 2: H1, the 7 shared-
# fixture bound checks, the bound-line row, row 8, Guard 3 row 6, row 2, the 2 no-table rows, rows 7 x2, 9 x2, 10, 12)
# + 3 (#14319 Arm 31, Guard 3 row 5: the 3-export loop) + 9 (#14399 Arm 30 declared-table fixtures: (a) bound +
# receipt/whole-probe row, (b) bound + receipt row, (c) infra and heavy bounds, (d), (e), (f) parity) + 6 (#14399
# review round: a30n's second member, (g), (h), (i) x2, (f2) key uniqueness) + 31 (#14462: Arm 30 +5 — row 9 re-baselined
# in place (net 0), the 2-export loop x1 check, the explicit-600-only pair, the retry-exports 1398 row; Arm 32 +26 straight-
# line sites — R1 x5, R2, R3 x6, R4 x2, R5 x2, R5b, R6, R7, R8 x2, the row-13 source pin, the emitter pin, R9, R10, R11)
# + 5 (#14462 review round 1: Arm 30's floor row (PAT-1); Arm 32's TD-1 row in R2, R12 (post-add re-check) and R13 x2
# (the budget-killed add, and the same kill at the full MEMBER_TIMEOUT allowance); R6 rewritten in place (net 0))
# + 3 (#14462 review round 2: R13's (a) rc-1 add under a budget allowance, (b) a kill at 300 under budget 3600, (c) the
# zero allowance) + 5 (#14437 Arm 27 window-peak sampling: U12a, U12b, U12c, U12d, U12e)
# + 16 (proposal 14990-03: Arm 16 check10-manifest parity x3 + Arm 33 C1, C2 x6, C3, C3b, C4, C5a, C5b, C5c).
# Recount when a row, loop or the shipped member count changes.
for _t in "$TESTROOT"/tmpl.*.sum; do
  [[ -e "$_t" ]] || continue
  if [[ "$(_tmpl_sum "${_t%.sum}")" != "$(<"$_t")" ]]; then
    printf 'FAIL: the fixture template %s changed during the run: a case wrote outside its own copy\n' "${_t##*/}" >&2
    exit 1
  fi
done
MIN_ASSERTED=402
if (( ASSERTED < MIN_ASSERTED )); then
  printf 'FAIL: only %s assertions ran (expected >= %s) — a suite that measured less certifies less\n' \
    "$ASSERTED" "$MIN_ASSERTED" >&2
  exit 1
fi
(( FAIL == 0 ))
