#!/usr/bin/env bash
# ship-local-merge-no-remote.test.sh -- ship's path for a repository with NO git remote.
#
# Covers plugins/soleur/skills/ship/scripts/local-merge-no-remote.sh (detect, merge in headless and
# both interactive answers, both layouts, every refusal), the zero-remote arms of worktree-manager.sh
# draft-pr, pr-overlap-preflight.sh and completion-floor.sh, and the SKILL.md / reference wiring.
# Deterministic: temporary repositories, no network, a gh stub that records every call.
# Output contract: knowledge-base/project/plans/2026-11-26-fix-ship-local-merge-no-remote-plan.md
# (### Output Contract).
#
# Run: bash plugins/soleur/test/ship-local-merge-no-remote.test.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The scratch root is bound by mktemp BEFORE the owning trap, and the trap BEFORE sourcing
# test-helpers.sh: it composes its sandbox cleanup over an existing EXIT trap, whereas a trap
# installed afterwards would replace it (#8659).
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT
# shellcheck source=test-helpers.sh
source "$SCRIPT_DIR/test-helpers.sh"

PLUGIN="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$PLUGIN/../.." && pwd)"
SUT="$PLUGIN/skills/ship/scripts/local-merge-no-remote.sh"
WTM="$PLUGIN/skills/git-worktree/scripts/worktree-manager.sh"
OVERLAP="$PLUGIN/skills/ship/scripts/pr-overlap-preflight.sh"
FLOOR="$PLUGIN/scripts/completion-floor.sh"
SKILL="$PLUGIN/skills/ship/SKILL.md"
REF="$PLUGIN/skills/ship/references/no-remote-local-merge.md"
HOOK="$REPO_ROOT/.claude/hooks/pre-merge-rebase.sh"

assert_fixture_dir "$TEST_DIR"
git_fixture_env "$TEST_DIR" || { printf '[FATAL] git_fixture_env refused %s\n' "$TEST_DIR" >&2; exit 2; }

# gh stub: records every call and answers nothing. Any call at all fails the zero-remote arms.
STUB="$TEST_DIR/stub"
mkdir -p "$STUB"
cat > "$STUB/gh" <<'STUBEOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${GH_STUB_LOG:?}"
exit 64
STUBEOF
chmod +x "$STUB/gh"
export GH_STUB_LOG="$STUB/gh.log"
: > "$GH_STUB_LOG"

OUT=""
RC=0
run_in() { # run_in <dir> <cmd...> -> OUT (stdout+stderr), RC
  local d="$1"
  shift
  RC=0
  OUT="$(cd "$d" && PATH="$STUB:$PATH" "$@" 2>&1)" || RC=$?
}
nlines() { if [[ -z "$1" ]]; then printf '0'; else printf '%s\n' "$1" | wc -l | tr -d ' '; fi; }
tip() { git -C "$1" rev-parse --verify --quiet "refs/heads/$2" || printf 'none'; }
gh_calls() { nlines "$(cat "$GH_STUB_LOG")"; }

commit_file() { # commit_file <worktree> <file> <content> <subject>
  assert_fixture_dir "$1"
  printf '%s\n' "$3" > "$1/$2"
  git -C "$1" add "$2"
  git -C "$1" commit -q -m "$4"
}
review_evidence() { # the trailer plugins/soleur/skills/review/scripts/emit-review-trailer.sh writes
  assert_fixture_dir "$1"
  git -C "$1" commit -q --allow-empty -m "chore: review ran" -m "Reviewed-By-Soleur: test-review"
}

# mk_nonbare <dir> [reviewed=1] -> <dir>/repo with main checked out, <dir>/wt on feat
mk_nonbare() {
  local d="$1" reviewed="${2:-1}"
  assert_fixture_dir "$d"
  mkdir -p "$d"
  git init -q -b main "$d/repo"
  commit_file "$d/repo" base.txt base "chore: base"
  git -C "$d/repo" worktree add -q -b feat "$d/wt" main
  commit_file "$d/wt" f.txt feature "feat: add f"
  if [[ "$reviewed" == 1 ]]; then review_evidence "$d/wt"; fi
}
# mk_bare <dir> [base-commits=1] -> <dir>/b.git (bare, HEAD main, no remote), <dir>/wt on feat;
# main is checked out nowhere.
mk_bare() {
  local d="$1" n="${2:-1}" i
  assert_fixture_dir "$d"
  mkdir -p "$d"
  git init -q -b main "$d/seed"
  for ((i = 1; i <= n; i++)); do commit_file "$d/seed" base.txt "base $i" "chore: base $i"; done
  git clone -q --bare "$d/seed" "$d/b.git"
  git -C "$d/b.git" remote remove origin
  git -C "$d/b.git" worktree add -q -b feat "$d/wt" main
  commit_file "$d/wt" f.txt feature "feat: add f"
  review_evidence "$d/wt"
}

# refused <run-dir> <refs-repo> <want-rc> <reason-substring> <label> <merge args...>
refused() {
  local d="$1" r="$2" want="$3" why="$4" label="$5"
  shift 5
  local m0 f0
  m0="$(tip "$r" main)"
  f0="$(tip "$r" feat)"
  run_in "$d" bash "$SUT" merge "$@"
  assert_eq "$want" "$RC" "$label: exit $want"
  assert_contains "$OUT" "LOCAL-MERGE: not merged - " "$label: says not merged"
  assert_contains "$OUT" "$why" "$label: names the reason"
  assert_contains "$OUT" " Next: " "$label: names one next step"
  assert_eq "1" "$(nlines "$OUT")" "$label: exactly one line"
  assert_eq "$m0" "$(tip "$r" main)" "$label: main unchanged"
  assert_eq "$f0" "$(tip "$r" feat)" "$label: feat unchanged"
}

echo "=== detect ==="
D="$TEST_DIR/detect"
mk_nonbare "$D"
run_in "$D/wt" bash "$SUT" detect
assert_eq "0" "$RC" "detect: exit 0 with zero remotes"
assert_eq "SHIP_REMOTE=none base=main" "$OUT" "detect: zero remotes -> the whole line, base=main"
git -C "$D/repo" remote add upstream https://example.invalid/u.git
run_in "$D/wt" bash "$SUT" detect
assert_eq "SHIP_REMOTE=present" "$OUT" "detect: any remote (even one not named origin) -> present"
NOREPO="$TEST_DIR/not-a-repo"
mkdir -p "$NOREPO"
run_in "$NOREPO" bash "$SUT" detect
assert_eq "2" "$RC" "detect: outside a repository -> exit 2"
assert_contains "$OUT" "local-merge-no-remote: " "detect: outside a repository -> one plain line"

M="$TEST_DIR/master"
assert_fixture_dir "$M"
mkdir -p "$M"
git init -q -b master "$M/repo"
commit_file "$M/repo" base.txt base "chore: base"
run_in "$M/repo" bash "$SUT" detect
assert_eq "SHIP_REMOTE=none base=master" "$OUT" "detect: master-only repository -> base=master"
git -C "$M/repo" branch main
run_in "$M/repo" bash "$SUT" detect
assert_eq "SHIP_REMOTE=none base=unresolved" "$OUT" "detect: main AND master -> base=unresolved"
git -C "$M/repo" config init.defaultBranch main
run_in "$M/repo" bash "$SUT" detect
assert_eq "SHIP_REMOTE=none base=main" "$OUT" "detect: main AND master, init.defaultBranch=main -> base=main"
BD="$TEST_DIR/baredetect"
mk_bare "$BD"
git -C "$BD/b.git" branch master main
run_in "$BD/wt" bash "$SUT" detect
assert_eq "SHIP_REMOTE=none base=main" "$OUT" "detect: bare root HEAD decides when main and master both exist"

echo "=== merge: headless, non-bare layout (main checked out in the main worktree) ==="
H="$TEST_DIR/headless"
mk_nonbare "$H"
FEAT="$(tip "$H/repo" feat)"
OLD="$(tip "$H/repo" main)"
run_in "$H/wt" bash "$SUT" merge --headless
assert_eq "0" "$RC" "headless: exit 0"
assert_eq "$FEAT" "$(tip "$H/repo" main)" "headless: main fast-forwarded to the feature tip"
assert_file_exists "$H/repo/f.txt" "headless: the main checkout's files moved with the branch"
assert_contains "$OUT" "LOCAL-MERGE: merged feat into main (${OLD:0:7}..${FEAT:0:7}, fast-forward). Undo: git -C $H/repo reset --keep $OLD." "headless: says what happened, with the checked-out undo"
assert_contains "$OUT" "Cleanup when done: git worktree remove $H/wt" "headless: names the cleanup"
assert_eq "1" "$(nlines "$OUT")" "headless: exactly one line"
run_in "$H/wt" bash "$SUT" merge --headless
assert_eq "0" "$RC" "re-run after a merge: exit 0"
assert_contains "$OUT" "LOCAL-MERGE: already merged - main already contains feat." "re-run after a merge: already merged, not a refusal"

echo "=== merge: interactive answers ==="
Y="$TEST_DIR/yes"
mk_nonbare "$Y"
FEAT="$(tip "$Y/repo" feat)"
run_in "$Y/wt" bash "$SUT" merge --answer yes
assert_eq "0" "$RC" "answer yes: exit 0"
assert_eq "$FEAT" "$(tip "$Y/repo" main)" "answer yes: merged"
assert_contains "$OUT" "LOCAL-MERGE: merged feat into main" "answer yes: says merged"
N="$TEST_DIR/no"
mk_nonbare "$N"
OLD="$(tip "$N/repo" main)"
FEAT="$(tip "$N/repo" feat)"
run_in "$N/wt" bash "$SUT" merge --answer no
assert_eq "0" "$RC" "answer no: exit 0"
assert_eq "$OLD" "$(tip "$N/repo" main)" "answer no: main unchanged"
assert_eq "$FEAT" "$(tip "$N/repo" feat)" "answer no: feat unchanged"
assert_contains "$OUT" "LOCAL-MERGE: declined - feat left unmerged; main unchanged at ${OLD:0:7}. To merge later: " "answer no: the declined line"
assert_eq "1" "$(nlines "$OUT")" "answer no: exactly one line"
run_in "$N/wt" bash "$SUT" merge --answer maybe
assert_eq "2" "$RC" "answer maybe: usage error"
run_in "$N/wt" bash "$SUT" merge
assert_eq "2" "$RC" "no mode: usage error"

echo "=== merge: default branch checked out nowhere ==="
B="$TEST_DIR/bare"
mk_bare "$B"
FEAT="$(tip "$B/b.git" feat)"
OLD="$(tip "$B/b.git" main)"
run_in "$B/wt" bash "$SUT" merge --headless
assert_eq "0" "$RC" "bare: exit 0"
assert_eq "$FEAT" "$(tip "$B/b.git" main)" "bare: main moved"
assert_contains "$OUT" "Undo: git update-ref refs/heads/main $OLD $FEAT." "bare: compare-and-swap undo"
PK="$TEST_DIR/parked"
mk_nonbare "$PK"
git -C "$PK/repo" checkout -q -b other
FEAT="$(tip "$PK/repo" feat)"
run_in "$PK/wt" bash "$SUT" merge --headless
assert_eq "0" "$RC" "main worktree parked on another branch: merged"
assert_eq "$FEAT" "$(tip "$PK/repo" main)" "parked: main moved"
assert_eq "other" "$(git -C "$PK/repo" symbolic-ref --short HEAD)" "parked: the main worktree stays on its branch"
# A worktree path holding a newline + `branch refs/heads/main` must not forge a checkout of main:
# unframed porcelain would aim `git -C <decoy> merge` at the separate repository at $FG/decoy.
FG="$TEST_DIR/forged"
mk_bare "$FG"
git init -q -b main "$FG/decoy"
commit_file "$FG/decoy" d.txt decoy "chore: decoy"
DECOY0="$(tip "$FG/decoy" main)"
git -C "$FG/b.git" worktree add -q -b side "$FG/decoy"$'\n'"branch refs/heads/main" main
FEAT="$(tip "$FG/b.git" feat)"
OLD="$(tip "$FG/b.git" main)"
run_in "$FG/wt" bash "$SUT" merge --headless
assert_eq "0" "$RC" "forged worktree path: merged"
assert_eq "$FEAT" "$(tip "$FG/b.git" main)" "forged worktree path: the real main moved"
assert_eq "$DECOY0" "$(tip "$FG/decoy" main)" "forged worktree path: the decoy repository is untouched"
assert_contains "$OUT" "Undo: git update-ref refs/heads/main $OLD $FEAT." "forged worktree path: main read as checked out nowhere"

echo "=== merge: default moved, then the sync ==="
MV="$TEST_DIR/moved"
mk_bare "$MV"
TREE="$(git -C "$MV/wt" rev-parse 'main^{tree}')"
MOVED="$(git -C "$MV/wt" commit-tree -p main -m "chore: main moves on" "$TREE")"
git -C "$MV/wt" update-ref refs/heads/main "$MOVED"
refused "$MV/wt" "$MV/b.git" 4 "main has moved since feat branched" "default moved (bare layout)" --headless
git -C "$MV/wt" merge -q --no-edit refs/heads/main
run_in "$MV/wt" bash "$SUT" merge --headless
assert_eq "0" "$RC" "default moved: after the sync merge, the merge lands"
ANC=0
git -C "$MV/wt" merge-base --is-ancestor "$MOVED" refs/heads/main || ANC=$?
assert_eq "0" "$ANC" "default moved: the moved commit is kept"

echo "=== merge: review evidence ==="
NR="$TEST_DIR/noreview"
mk_nonbare "$NR" 0
refused "$NR/wt" "$NR/repo" 3 "no review evidence on feat" "no review evidence" --headless
RS="$TEST_DIR/reviewsubject"
mk_nonbare "$RS" 0
commit_file "$RS/wt" g.txt g "review(item): fix the findings"
commit_file "$RS/wt" h.txt h "feat: one more"
run_in "$RS/wt" bash "$SUT" merge --headless
assert_eq "0" "$RC" "evidence only as a review(scope): subject on a middle commit: merged"
RF="$TEST_DIR/reviewlegacy"
mk_nonbare "$RF" 0
commit_file "$RF/wt" g.txt g "refactor: add code review findings"
run_in "$RF/wt" bash "$SUT" merge --headless
assert_eq "0" "$RC" "evidence as the legacy findings subject: merged"
PATTERN='(refactor: add code review findings|review(\([^)]*\))?: )'
assert_eq "1" "$(grep -cF -- "$PATTERN" "$SUT")" "review regex: the script carries Signal 2 exactly once"
assert_contains "$(cat "$HOOK")" "$PATTERN" "review regex: parity with .claude/hooks/pre-merge-rebase.sh"

echo "=== merge: checkouts that are busy or would lose changes ==="
BZ="$TEST_DIR/busy"
mk_nonbare "$BZ"
GD="$(git -C "$BZ/repo" rev-parse --absolute-git-dir)"
assert_fixture_dir "$GD"
git -C "$BZ/repo" rev-parse HEAD > "$GD/MERGE_HEAD"
refused "$BZ/wt" "$BZ/repo" 3 "has a merge in progress" "default checkout mid-merge" --headless
rm -f "$GD/MERGE_HEAD"
mkdir -p "$GD/sequencer"
refused "$BZ/wt" "$BZ/repo" 3 "in progress" "default checkout with a paused sequencer" --headless
rm -rf "${GD:?}/sequencer"
printf 'local edit\n' > "$BZ/repo/base.txt"
run_in "$BZ/wt" bash "$SUT" merge --headless
assert_eq "0" "$RC" "dirty but untouched tracked file in the default checkout: merged"
assert_eq "local edit" "$(cat "$BZ/repo/base.txt")" "dirty but untouched tracked file: kept"

OV="$TEST_DIR/overlap"
mk_nonbare "$OV" 0
commit_file "$OV/wt" base.txt "feature edit" "feat: change base"
review_evidence "$OV/wt"
printf 'operator edit\n' > "$OV/repo/base.txt"
refused "$OV/wt" "$OV/repo" 3 "git refused to fast-forward main" "dirty file the fast-forward would change" --headless
assert_eq "operator edit" "$(cat "$OV/repo/base.txt")" "dirty overlapping file: untouched"
git -C "$OV/repo" config merge.autoStash true
refused "$OV/wt" "$OV/repo" 3 "git refused to fast-forward main" "same, with merge.autoStash=true" --headless
assert_eq "operator edit" "$(cat "$OV/repo/base.txt")" "merge.autoStash=true: the dirty file is still untouched"

RB="$TEST_DIR/rebasing"
mk_bare "$RB" 2
git -C "$RB/b.git" worktree add -q "$RB/mainwt" main
# test-helpers.sh runs under `set -e`; the rebase stops on purpose (rc 1), leaving it in progress.
git -C "$RB/mainwt" rebase -q --exec false HEAD~1 > /dev/null 2>&1 || true
assert_eq "detached" "$(git -C "$RB/b.git" worktree list --porcelain | grep -A2 "^worktree $RB/mainwt$" | tail -n 1)" "rebase fixture: main's worktree reads detached"
refused "$RB/wt" "$RB/b.git" 3 "git refused" "main under rebase in another worktree" --headless

BI="$TEST_DIR/bisecting"
mk_bare "$BI" 3
git -C "$BI/b.git" worktree add -q "$BI/mainwt" main
git -C "$BI/mainwt" bisect start main main~2 > /dev/null 2>&1 || true
assert_eq "detached" "$(git -C "$BI/b.git" worktree list --porcelain | grep -A2 "^worktree $BI/mainwt$" | tail -n 1)" "bisect fixture: main's worktree reads detached"
refused "$BI/wt" "$BI/b.git" 3 "git refused" "main under bisect in another worktree" --headless

MS="$TEST_DIR/missing"
mk_bare "$MS"
git -C "$MS/b.git" worktree add -q "$MS/mainwt" main
rm -rf "${MS:?}/mainwt"
refused "$MS/wt" "$MS/b.git" 3 "no longer exists" "registered checkout of main is missing" --headless

echo "=== merge: other refusals ==="
RP="$TEST_DIR/remote"
mk_nonbare "$RP"
git -C "$RP/repo" remote add origin https://example.invalid/o.git
refused "$RP/wt" "$RP/repo" 3 "has a git remote" "remote present" --headless
DT="$TEST_DIR/dirty"
mk_nonbare "$DT"
printf 'uncommitted\n' > "$DT/wt/f.txt"
refused "$DT/wt" "$DT/repo" 3 "uncommitted changes" "dirty feature worktree" --headless
DH="$TEST_DIR/detached"
mk_nonbare "$DH"
git -C "$DH/wt" checkout -q --detach
refused "$DH/wt" "$DH/repo" 3 "not on a branch" "detached HEAD" --headless
OM="$TEST_DIR/onmain"
mk_nonbare "$OM"
refused "$OM/repo" "$OM/repo" 3 "is the default branch" "run from the default branch" --headless
AM="$TEST_DIR/ambiguous"
mk_nonbare "$AM"
git -C "$AM/repo" branch master main
refused "$AM/wt" "$AM/repo" 3 "git config init.defaultBranch" "main and master both exist" --headless
EB="$TEST_DIR/empty"
mk_nonbare "$EB" 0
git -C "$EB/wt" reset -q --hard main
OLD="$(tip "$EB/repo" main)"
run_in "$EB/wt" bash "$SUT" merge --headless
assert_eq "0" "$RC" "zero-commit branch: exit 0 (nothing is left unshipped)"
assert_eq "LOCAL-MERGE: already merged - main already contains feat." "$OUT" "zero-commit branch: already merged"
assert_eq "$OLD" "$(tip "$EB/repo" main)" "zero-commit branch: main unchanged"

echo "=== remote-only entry points skip in one line ==="
DP="$TEST_DIR/draftpr"
mk_nonbare "$DP"
C0="$(git -C "$DP/wt" rev-list --count HEAD)"
: > "$GH_STUB_LOG"
run_in "$DP/wt" bash "$WTM" draft-pr
assert_eq "0" "$RC" "draft-pr: exit 0"
# worktree-manager.sh prints its own SOLEUR_WORKTREE_* startup markers before any subcommand runs;
# everything else draft-pr prints must be the one skip line.
DP_OUT="$(printf '%s\n' "$OUT" | grep -v '^SOLEUR_WORKTREE_' || true)"
assert_eq "SKIPPED (no git remote): draft PR" "$DP_OUT" "draft-pr: exactly the one skip line"
assert_eq "$C0" "$(git -C "$DP/wt" rev-list --count HEAD)" "draft-pr: no commit made"
assert_eq "0" "$(gh_calls)" "draft-pr: zero gh calls"

: > "$GH_STUB_LOG"
run_in "$DP/wt" bash "$OVERLAP" --mode merge --vehicle 123
assert_eq "0" "$RC" "overlap: exit 0"
assert_eq "2" "$(nlines "$OUT")" "overlap: one plain line plus the machine line"
assert_eq "There is no remote here, so no other open work can overlap with this change." "$(printf '%s\n' "$OUT" | head -n 1)" "overlap: the plain line"
assert_eq "SOLEUR_OVERLAP exit=0 prs=none vehicle=none skipped=no-remote" "$(printf '%s\n' "$OUT" | tail -n 1)" "overlap: machine line carries skipped=no-remote"
assert_eq "0" "$(gh_calls)" "overlap: zero gh calls"

echo "=== completion floor, zero remotes ==="
FL="$TEST_DIR/floor"
mk_nonbare "$FL"
run_in "$FL/wt" bash "$FLOOR" --phase work
assert_eq "0" "$RC" "work floor: the local base counts the branch's commits"
run_in "$FL/wt" bash "$FLOOR" --phase ship
assert_eq "1" "$RC" "ship floor before the merge: exit 1"
assert_eq "SOLEUR_FLOOR_GATE phase=ship status=fail missing=local-merge" "$OUT" "ship floor before the merge: missing=local-merge"
printf 'x\n' >> "$FL/wt/f.txt"
run_in "$FL/wt" bash "$FLOOR" --phase ship
assert_contains "$OUT" "uncommitted-changes" "ship floor: tracked changes are named"
git -C "$FL/wt" checkout -q -- f.txt
run_in "$FL/wt" bash "$SUT" merge --headless
run_in "$FL/wt" bash "$FLOOR" --phase ship
assert_eq "0" "$RC" "ship floor after the merge: exit 0"
assert_eq "SOLEUR_FLOOR_GATE phase=ship status=pass missing=" "$OUT" "ship floor after the merge: pass"
commit_file "$FL/wt" late.txt late "chore: a late commit"
run_in "$FL/wt" bash "$FLOOR" --phase ship
assert_contains "$OUT" "missing=local-merge" "ship floor: a commit after the merge is not shipped"
run_in "$FL/repo" bash "$FLOOR" --phase ship
assert_contains "$OUT" "missing=local-merge" "ship floor on the default branch itself: never passes"
FD="$TEST_DIR/floordecl"
mk_nonbare "$FD"
run_in "$FD/wt" bash "$SUT" merge --answer no
run_in "$FD/wt" bash "$FLOOR" --phase ship
assert_contains "$OUT" "missing=local-merge" "ship floor after a decline: halts"
FA="$TEST_DIR/floorambig"
mk_nonbare "$FA"
git -C "$FA/repo" branch master main
run_in "$FA/wt" bash "$FLOOR" --phase ship
assert_eq "2" "$RC" "ship floor with an undecidable base: exit 2"
assert_eq "SOLEUR_FLOOR_GATE phase=ship status=fail missing=base-unresolved" "$OUT" "ship floor with an undecidable base: says so"

echo "=== wiring: SKILL.md section and the reference ==="
SEC="$(awk '/^## No-Remote Local Merge$/{f=1;print;next} f&&/^## /{exit} f' "$SKILL")"
assert_eq "1" "$(grep -c '^## No-Remote Local Merge$' "$SKILL")" "SKILL.md: exactly one section heading"
assert_contains "$SEC" 'skills/ship/scripts/local-merge-no-remote.sh" detect' "SKILL.md section: runs detect"
assert_contains "$SEC" '(./references/no-remote-local-merge.md)' "SKILL.md section: links the reference"
for label in 'draft PR' 'overlap check' 'push' 'pull request' 'merge poll'; do
  assert_eq "1" "$(grep -cE "^\| .* \| skip: \`$label\` \|\$" "$REF")" "reference: one skip row for $label"
done
assert_eq "1" "$(grep -cE '^- \*\*Headless:\*\* run `merge --headless`' "$REF")" "reference: headless rule"
assert_eq "1" "$(grep -cE '^- \*\*Interactive:\*\* ask with AskUserQuestion' "$REF")" "reference: interactive rule"

print_results 180
