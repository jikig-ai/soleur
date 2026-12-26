#!/usr/bin/env bash

# Tests for worktree-manager.sh when `<git-common-dir>/worktrees` is read-only.
# From CLI 2.1.323 the Claude Code sandbox mounts it so: `git worktree add` always fails, and the
# built-in EnterWorktree tool has to create the worktree. The script then hands over with a marker
# and exit 75, and `adopt` finishes the job inside the new worktree (ADR-099 addendum, #14551).
#
# The read-only mount is simulated by a `mktemp` and `mkdir` on PATH that fail the way the kernel does, because
# a real one needs a mount namespace. The real sandbox is covered by
# apps/web-platform/test/worktree-enter-sandbox.test.ts.
# Run: bash plugins/soleur/test/worktree-manager-readonly-admin.test.sh

set -euo pipefail

while IFS= read -r var; do
  unset "$var" 2>/dev/null || true
done < <(env | grep -oP '^GIT_\w+' || true)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEST_DIR=$(mktemp -d)
trap 'rm -rf "$TEST_DIR"' EXIT
source "$SCRIPT_DIR/test-helpers.sh"
SCRIPT="$SCRIPT_DIR/../skills/git-worktree/scripts/worktree-manager.sh"
git_fixture_env "$TEST_DIR" || exit 2

echo "=== worktree-manager.sh with a read-only .git/worktrees ==="
echo ""

REAL_MKTEMP="$(command -v mktemp)"
REAL_MKDIR="$(command -v mkdir)"
mkdir -p "$TEST_DIR/bin"
cat > "$TEST_DIR/bin/mktemp" <<'SHIM'
#!/usr/bin/env bash
# Installed as mktemp and as mkdir. Fails at or below a path listed in $RO_LIST, with the kernel's wording.
last="${!#}"
tool="$(basename "$0")"
while IFS= read -r ro; do
  [[ -n "$ro" && ( "$last" == "$ro" || "$last" == "$ro"/* ) ]] || continue
  echo "$tool: cannot create directory '$last': ${RO_ERR:-Read-only file system}" >&2
  exit 1
done <<< "${RO_LIST:-}"
if [[ "$tool" == mkdir ]]; then exec "$REAL_MKDIR" "$@"; fi
exec "$REAL_MKTEMP" "$@"
SHIM
chmod +x "$TEST_DIR/bin/mktemp"
cp "$TEST_DIR/bin/mktemp" "$TEST_DIR/bin/mkdir"
export REAL_MKTEMP REAL_MKDIR

git init -q -b main "$TEST_DIR/seed"
git -C "$TEST_DIR/seed" config user.email "test@test.local"
git -C "$TEST_DIR/seed" config user.name "Test"
mkdir -p "$TEST_DIR/seed/knowledge-base/project/specs"
touch "$TEST_DIR/seed/knowledge-base/.gitkeep"
git -C "$TEST_DIR/seed" add .
git -C "$TEST_DIR/seed" commit -q -m "seed"
git clone -q --bare "$TEST_DIR/seed" "$TEST_DIR/origin.git"

# A hosted workspace is a normal clone. One fresh clone per case keeps the cases independent.
new_ws() {
  WS="$TEST_DIR/ws-$1"
  git clone -q "$TEST_DIR/origin.git" "$WS"
  git -C "$WS" config user.email "test@test.local"
  git -C "$WS" config user.name "Test"
}
# run <dir> <ro-list> <args...>: sets RC and OUT.
run() {
  local dir="$1" ro="$2"
  shift 2
  RC=0
  OUT="$(cd "$dir" && RO_LIST="$ro" PATH="$TEST_DIR/bin:$PATH" SOLEUR_WORKTREE_SKIP_INSTALL=1 bash "$SCRIPT" --yes "$@" 2>&1)" || RC=$?
}
has() { [[ "$OUT" == *"$1"* ]] && echo true || echo false; }
branch_at() { git -C "$WS" rev-parse --verify --quiet "refs/heads/$1" || echo none; }

echo "Writable: today's path is unchanged"
new_ws writable
run "$WS" "" create feat-a
assert_eq "0" "$RC" "create exits 0"
assert_eq "true" "$([[ -e "$WS/.worktrees/feat-a/.git" ]] && echo true || echo false)" "worktree exists"
assert_eq "false" "$(has SOLEUR_WORKTREE_ENTER_REQUIRED)" "no hand-over marker"
assert_eq "0" "$(find "$WS/.git/worktrees" -maxdepth 1 -name '.soleur-probe*' | wc -l)" "no probe directory left"
assert_eq "false" "$(grep -q 'claude/worktrees' "$WS/.gitignore" && echo true || echo false)" ".gitignore gets no new line"
echo ""

echo "Read-only: create hands over"
new_ws create
RO="$WS/.git/worktrees"
run "$WS" "$RO" create feat-a
assert_eq "75" "$RC" "create exits 75"
assert_eq "true" "$(has 'SOLEUR_WORKTREE_ENTER_REQUIRED name=feat-a branch=feat-a')" "marker names worktree and branch"
assert_eq "true" "$(has "adopt feat-a create $WS")" "next step names adopt and the main checkout"
assert_eq "true" "$(has '1. If this session already works in a worktree, call ExitWorktree with {"action": "keep"} first.')" "the first step leaves an entered worktree"
assert_eq "$(git -C "$WS" rev-parse origin/main)" "$(branch_at feat-a)" "branch starts at origin/main"
assert_eq "" "$(git -C "$WS" config branch.feat-a.merge || true)" "branch does not track main"
assert_eq "main" "$(git -C "$WS" symbolic-ref --short HEAD)" "main checkout keeps its branch"
assert_eq "false" "$([[ -e "$WS/.worktrees/feat-a" ]] && echo true || echo false)" "no half-made worktree"
assert_eq "true" "$([[ -f "$WS/.git/soleur-session-state/leases/feat-a.lease" ]] && echo true || echo false)" "lease is taken"
assert_eq "true" "$(git -C "$WS" check-ignore -q .claude/worktrees/feat-a/x && echo true || echo false)" ".claude/worktrees is ignored"
assert_eq "" "$(git -C "$WS" status --porcelain)" "the main checkout stays clean"
assert_eq "true" "$([[ "$(git -C "$WS" check-ignore -v .claude/worktrees/feat-a/x)" == .git/info/exclude:* ]] && echo true || echo false)" "the entry is in info/exclude"
run "$WS" "$RO" create feat-a
assert_eq "75" "$RC" "a second create hands over again"
# A repository that un-ignores the directory never passes check-ignore; the entry is still written once.
printf '!.claude/worktrees/\n' > "$WS/.gitignore"
run "$WS" "$RO" create feat-a
assert_eq "1" "$(grep -cxF '.claude/worktrees/' "$WS/.git/info/exclude")" "one entry, however often it runs"
new_ws ignored
printf '.claude/worktrees/\n' > "$WS/.gitignore"
run "$WS" "$WS/.git/worktrees" create feat-a
assert_eq "0" "$(grep -cF '.claude/worktrees' "$WS/.git/info/exclude" || true)" "nothing is added when .gitignore has it"
new_ws no-newline
printf '*.log' > "$WS/.git/info/exclude"
run "$WS" "$WS/.git/worktrees" create feat-a
assert_eq "true" "$(git -C "$WS" check-ignore -q x.log && git -C "$WS" check-ignore -q .claude/worktrees/feat-a/x && echo true || echo false)" "a last line without a newline survives"
echo ""

echo "Read-only: feature hands over and keeps its kind"
new_ws feature
run "$WS" "$WS/.git/worktrees" feature acme
assert_eq "75" "$RC" "feature exits 75"
assert_eq "true" "$(has 'SOLEUR_WORKTREE_ENTER_REQUIRED name=feat-acme branch=feat-acme')" "marker"
assert_eq "true" "$(has "adopt feat-acme feature $WS")" "adopt is told that this is a feature"
echo ""

echo "Read-only: names that the tool rejects are refused before a branch exists"
new_ws names
long="feat-$(printf 'a%.0s' {1..70})"
for bad in "ci/foo" "feat+x" "$long"; do
  run "$WS" "$WS/.git/worktrees" create "$bad"
  assert_eq "1" "$RC" "refused: ${bad:0:12}"
  assert_eq "none" "$(branch_at "$bad")" "no branch: ${bad:0:12}"
  assert_eq "true" "$(has 'Use a shorter name without a slash')" "says what works: ${bad:0:12}"
done
echo ""

echo "Read-only: a branch that already has commits is reused, and the output says so"
new_ws reuse
git -C "$WS" branch --no-track feat-r origin/main
old="$(git -C "$WS" commit-tree -p feat-r -m "old work" 'feat-r^{tree}')"
git -C "$WS" update-ref refs/heads/feat-r "$old"
run "$WS" "$WS/.git/worktrees" create feat-r main
assert_eq "75" "$RC" "create exits 75"
assert_eq "$old" "$(branch_at feat-r)" "the commits are kept"
assert_eq "true" "$(has "Branch 'feat-r' already exists and is 1 commit(s) ahead of origin/main")" "says how far ahead it is"
assert_eq "true" "$(has "'main' is not used as its base")" "says that the base is not used"
echo ""

echo "Any other probe error is not a read-only sandbox"
new_ws denied
RC=0
OUT="$(cd "$WS" && RO_ERR="Permission denied" RO_LIST="$WS/.git/worktrees" PATH="$TEST_DIR/bin:$PATH" SOLEUR_WORKTREE_SKIP_INSTALL=1 bash "$SCRIPT" --yes create feat-a 2>&1)" || RC=$?
assert_eq "0" "$RC" "today's path runs"
assert_eq "false" "$(has SOLEUR_WORKTREE_ENTER_REQUIRED)" "no marker"
echo ""

echo "adopt finishes the worktree"
new_ws adopt
RO="$WS/.git/worktrees"
printf 'SECRET=1\n' > "$WS/.env"
run "$WS" "$RO" feature acme
# What EnterWorktree({name}) does: its own directory and its own branch.
git -C "$WS" worktree add -q "$WS/.claude/worktrees/feat-acme" -b worktree-feat-acme origin/main
IN="$WS/.claude/worktrees/feat-acme"
# The hosted shared config can be masked; then only the argument names the main checkout.
git -C "$WS" config --unset soleur.mainworktree
run "$IN" "" adopt feat-acme feature "$TEST_DIR/seed"
assert_eq "1" "$RC" "a main checkout of another repository is refused"
assert_eq "worktree-feat-acme" "$(git -C "$IN" symbolic-ref --short HEAD)" "and nothing is switched"
run "$IN" "" adopt feat-acme feature "$WS"
assert_eq "0" "$RC" "adopt exits 0"
assert_eq "feat-acme" "$(git -C "$IN" symbolic-ref --short HEAD)" "worktree is on the feature branch"
assert_eq "none" "$(branch_at worktree-feat-acme)" "placeholder branch is gone"
assert_eq "true" "$([[ -d "$IN/knowledge-base/project/specs/feat-acme" ]] && echo true || echo false)" "spec directory"
assert_eq "true" "$([[ -f "$IN/.env" ]] && echo true || echo false)" "environment file copied"
assert_eq "refs/heads/feat-acme" "$(git -C "$WS" ls-remote --heads origin feat-acme | cut -f2)" "feature branch is pushed"
run "$IN" "" adopt feat-acme feature "$WS"
assert_eq "0" "$RC" "adopt can run twice"
assert_eq "false" "$([[ -e "$IN/.env.backup" ]] && echo true || echo false)" "an unchanged environment file needs no backup"
# Every version the user had stays, whatever changes between the runs.
printf 'mine\n' > "$IN/.env"
for main_env in SECRET=1 SECRET=1 SECRET=2 SECRET=2; do
  printf '%s\n' "$main_env" > "$WS/.env"
  run "$IN" "" adopt feat-acme feature "$WS"
  assert_eq "0 $main_env" "$RC $(cat "$IN/.env")" "adopt brings the main checkout's file ($main_env)"
  assert_eq "mine" "$(cat "$IN/.env.backup")" "the user's version is still in the backup"
done
assert_eq "SECRET=1" "$(cat "$IN/.env.backup.1")" "a second version gets its own backup"
assert_eq "" "$(git -C "$IN" ls-files --others --exclude-standard -- '.env*backup*')" "git ignores the backups, so 'git add -A' leaves them"
# A full disk: only the copies to a backup fail.
mkdir -p "$TEST_DIR/full"
# shellcheck disable=SC2016 # the stub expands these
printf '#!/usr/bin/env bash\ncase "${!#}" in *.backup*) echo "cp: No space left on device" >&2; exit 1 ;; esac\nexec %q "$@"\n' "$(command -v cp)" > "$TEST_DIR/full/cp"
chmod +x "$TEST_DIR/full/cp"
printf 'mine again\n' > "$IN/.env"
PATH="$TEST_DIR/full:$PATH" run "$IN" "" adopt feat-acme feature "$WS"
assert_eq "mine again" "$(cat "$IN/.env")" "without a backup the user's version is not replaced"
assert_eq "true false" "$(has 'No space left on device') $(has 'Copied .env')" "and the output says so"
echo ""

echo "adopt without a usable main checkout says how to call it"
new_ws unpinned
RO="$WS/.git/worktrees"
run "$WS" "$RO" create feat-p
git -C "$WS" worktree add -q --no-track "$WS/.claude/worktrees/feat-p" -b worktree-feat-p origin/main
git -C "$WS" config --unset soleur.mainworktree || true
for main_arg in "" "$TEST_DIR/no-such-dir"; do
  # shellcheck disable=SC2086 # empty means no argument
  run "$WS/.claude/worktrees/feat-p" "$RO" adopt feat-p create $main_arg
  assert_eq "1 true false" "$RC $(has "Remedy: run 'adopt <branch> <create|feature> <main-checkout>' here again") $(has 'not needed')" "refused, with the right call (${main_arg:-no argument})"
done
run "$WS/.claude/worktrees/feat-p" "$RO" list
assert_eq "0 false" "$RC $(has 'works only from the main checkout')" "list runs, and does not say that it cannot"
echo ""

# entered <case> <base>: a prepared feat-p and, in the worktree IN, EnterWorktree's own branch, started at <base>.
entered() {
  new_ws "$1"
  RO="$WS/.git/worktrees"
  run "$WS" "$RO" create feat-p
  git -C "$WS" worktree add -q --no-track "$WS/.claude/worktrees/feat-p" -b worktree-feat-p "$2"
  IN="$WS/.claude/worktrees/feat-p"
}
work() {
  printf 'work\n' > "$IN/user-work.txt"
  git -C "$IN" add user-work.txt
  git -C "$IN" commit -q -m "user work"
  printf 'unsaved\n' > "$IN/unsaved.txt"
  printf 'staged\n' > "$IN/staged.txt"
  git -C "$IN" add staged.txt
}

echo "adopt brings commits on the placeholder along"
# The commits may be on origin already, under any name: the prepared branch still needs them.
for pushed in no worktree-feat-p feat-p wip; do
  entered "carry-$pushed" origin/main
  git clone -q --bare "$TEST_DIR/seed" "$TEST_DIR/origin-$pushed.git"
  git -C "$WS" remote set-url origin "$TEST_DIR/origin-$pushed.git"
  work
  [[ "$pushed" == no ]] || git -C "$IN" push -q -u origin "HEAD:$pushed"
  tip="$(branch_at worktree-feat-p)"
  run "$IN" "" adopt feat-p create "$WS"
  assert_eq "0" "$RC" "adopt exits 0 (pushed: $pushed)"
  assert_eq "feat-p" "$(git -C "$IN" symbolic-ref --short HEAD)" "on the prepared branch"
  assert_eq "$tip" "$(branch_at feat-p)" "the prepared branch has the commit"
  assert_eq "true" "$(has "Moved 1 commit(s) from 'worktree-feat-p' to 'feat-p'")" "and the output says so"
  assert_eq "work unsaved staged" "$(cat "$IN/user-work.txt" "$IN/unsaved.txt" "$IN/staged.txt" | xargs)" "committed, unsaved and staged files are there"
  assert_eq "A  staged.txt" "$(git -C "$IN" status --porcelain staged.txt)" "the staged file is still staged"
done
echo ""

echo "adopt leaves commits that the placeholder only started from"
# The prepared branch has its own commit, and the placeholder starts at a newer or another branch.
for start in with-head no-head other; do
  new_ws "start-$start"
  git clone -q --bare "$TEST_DIR/seed" "$TEST_DIR/origin-$start.git"
  git -C "$TEST_DIR/origin-$start.git" branch -q -m main develop
  git -C "$WS" remote set-url origin "$TEST_DIR/origin-$start.git"
  git -C "$WS" fetch -q --no-tags --prune origin
  git -C "$WS" remote set-head origin develop >/dev/null
  git -C "$WS" switch -q --no-track -c feat-p origin/develop
  git -C "$WS" commit -q --allow-empty -m "own work"
  own="$(branch_at feat-p)"
  git -C "$WS" switch -q --no-track -c next origin/develop
  git -C "$WS" commit -q --allow-empty -m "newer"
  if [[ "$start" == other ]]; then git -C "$WS" push -q origin next; else git -C "$WS" push -q origin next:develop; fi
  [[ "$start" == with-head ]] || git -C "$WS" remote set-head origin -d
  git -C "$WS" worktree add -q --no-track "$WS/.claude/worktrees/feat-p" -b worktree-feat-p next
  IN="$WS/.claude/worktrees/feat-p"
  # Without its reflog, only origin/HEAD tells that the newer commit is not the user's.
  [[ "$start" != with-head ]] || rm "$WS/.git/logs/refs/heads/worktree-feat-p"
  run "$IN" "" adopt feat-p create "$WS"
  assert_eq "0" "$RC" "adopt exits 0 ($start)"
  assert_eq "$own" "$(branch_at feat-p)" "the prepared branch is unchanged"
  assert_eq "feat-p" "$(git -C "$IN" symbolic-ref --short HEAD)" "and checked out"
done
echo ""

echo "adopt does not take the user's first commit for the starting point"
# The entry that says where the placeholder started can be gone from its reflog (expired, or never written).
entered expired origin/main
work
tip="$(branch_at worktree-feat-p)"
sed -i 1d "$WS/.git/logs/refs/heads/worktree-feat-p"
assert_eq "1" "$(wc -l < "$WS/.git/logs/refs/heads/worktree-feat-p")" "only the commit is in the reflog"
run "$IN" "" adopt feat-p create "$WS"
assert_eq "0 $tip" "$RC $(branch_at feat-p)" "the prepared branch has the commit"
assert_eq "true" "$(has "Moved 1 commit(s)")" "and the output says so"
echo ""

echo "adopt refuses when the two branches went different ways"
entered diverged origin/main
work
other="$(git -C "$WS" commit-tree -p feat-p -m "other work" 'feat-p^{tree}')"
git -C "$WS" update-ref refs/heads/feat-p "$other"
tip="$(branch_at worktree-feat-p)"
run "$IN" "" adopt feat-p create "$WS"
assert_eq "1" "$RC" "adopt exits 1"
assert_eq "true" "$(has "'worktree-feat-p' has 1 commit(s)")" "names the placeholder and the count"
assert_eq "true" "$(has "git switch --no-overwrite-ignore feat-p")" "the printed switch keeps ignored files too"
assert_eq "worktree-feat-p" "$(git -C "$IN" symbolic-ref --short HEAD)" "nothing is switched"
assert_eq "$tip $other" "$(branch_at worktree-feat-p) $(branch_at feat-p)" "both branches are where they were"
assert_eq "work unsaved staged" "$(cat "$IN/user-work.txt" "$IN/unsaved.txt" "$IN/staged.txt" | xargs)" "every file is still there"
echo ""

echo "adopt does not overwrite an ignored file that the prepared branch tracks"
entered ignored-file origin/main
blob="$(printf 'tracked\n' | git -C "$WS" hash-object -w --stdin)"
tree="$( { git -C "$WS" ls-tree feat-p; printf '100644 blob %s\tlocal.cfg\n' "$blob"; } | git -C "$WS" mktree)"
git -C "$WS" update-ref refs/heads/feat-p "$(git -C "$WS" commit-tree -p feat-p -m "tracks local.cfg" "$tree")"
printf 'local.cfg\n' >> "$WS/.git/info/exclude"
printf 'mine\n' > "$IN/local.cfg"
run "$IN" "" adopt feat-p create "$WS"
assert_eq "1" "$RC" "adopt exits 1"
assert_eq "mine" "$(cat "$IN/local.cfg")" "the file keeps the user's text"
assert_eq "worktree-feat-p" "$(git -C "$IN" symbolic-ref --short HEAD)" "nothing is switched"
echo ""

echo "adopt keeps a placeholder that git calls unmerged"
entered newer origin/main
newer="$(git -C "$WS" commit-tree -p origin/main -m "newer main" 'origin/main^{tree}')"
git -C "$WS" update-ref refs/remotes/origin/main "$newer"
git -C "$IN" reset -q --hard "$newer"
run "$IN" "" adopt feat-p create "$WS"
assert_eq "0" "$RC" "a newer origin/main is not work of its own"
assert_eq "feat-p" "$(git -C "$IN" symbolic-ref --short HEAD)" "on the prepared branch"
assert_eq "$newer" "$(branch_at worktree-feat-p)" "the placeholder is not deleted by force"
echo ""

echo "EnterWorktree was called before create: the branch does not exist yet"
for verb in "adopt feat-p create" "create feat-p"; do
  entered "early-${verb%% *}" origin/main
  work
  tip="$(branch_at worktree-feat-p)"
  git -C "$WS" branch -q -D feat-p
  git -C "$WS" config soleur.mainworktree "$WS"
  # shellcheck disable=SC2086 # words on purpose
  run "$IN" "$([[ "$verb" == create* ]] && echo "$WS/.git/worktrees/other")" $verb
  assert_eq "0" "$RC" "$verb exits 0"
  assert_eq "feat-p $tip" "$(git -C "$IN" symbolic-ref --short HEAD) $(branch_at feat-p)" "$verb: the branch starts from the work in the worktree"
  assert_eq "work unsaved staged" "$(cat "$IN/user-work.txt" "$IN/unsaved.txt" "$IN/staged.txt" | xargs)" "$verb: every file is still there"
done
echo ""

echo "adopt refuses the wrong place"
run "$WS" "" adopt feat-acme
assert_eq "1" "$RC" "main checkout"
assert_eq "main" "$(git -C "$WS" symbolic-ref --short HEAD)" "main checkout keeps its branch"
git -C "$WS" worktree add -q "$WS/.claude/worktrees/other" -b feat-other origin/main
git -C "$WS" branch --no-track feat-b origin/main
run "$WS/.claude/worktrees/other" "" adopt feat-b create "$WS"
assert_eq "1" "$RC" "a worktree that holds another feature"
assert_eq "feat-other" "$(git -C "$WS/.claude/worktrees/other" symbolic-ref --short HEAD)" "it keeps its branch"
git -C "$WS" worktree add -q "$WS/.claude/worktrees/feat-c" -b worktree-feat-c origin/main
run "$WS/.claude/worktrees/feat-c" "" adopt feat-nope create "$WS"
assert_eq "1" "$RC" "a branch that does not exist"
git -C "$WS" worktree add -q "$TEST_DIR/outside" -b worktree-outside origin/main
run "$TEST_DIR/outside" "" adopt feat-b create "$WS"
assert_eq "1" "$RC" "a worktree outside the workspace"
assert_eq "worktree-outside" "$(git -C "$TEST_DIR/outside" symbolic-ref --short HEAD)" "it keeps its branch too"
echo ""

echo "Existing worktrees: the marker carries the path"
new_ws existing
git -C "$WS" worktree add -q "$WS/.worktrees/feat-old" -b feat-old origin/main
printf 'unsaved\n' > "$WS/.worktrees/feat-old/dirty.txt"
RO="$WS/.git/worktrees"
for verb in "create feat-old" "feature old" "switch feat-old"; do
  # shellcheck disable=SC2086 # two words on purpose
  run "$WS" "$RO" $verb
  assert_eq "75" "$RC" "$verb exits 75"
  assert_eq "true" "$(has "SOLEUR_WORKTREE_ENTER_REQUIRED path=$WS/.worktrees/feat-old branch=feat-old")" "$verb prints the path"
  assert_eq "true" "$(has "Worktree already exists: $WS/.worktrees/feat-old")" "$verb says that it exists"
  # The first of the three calls takes the lease.
  assert_eq "$([[ "$verb" == "create feat-old" ]] && echo false || echo true)" "$(has 'has an active lease')" "$verb: lease warning"
done
assert_eq "true" "$(has "cd $WS")" "the shell is sent to the workspace root first"
git -C "$WS" worktree add -q "$WS/.claude/worktrees/feat-new" -b worktree-feat-new origin/main
git -C "$WS" branch --no-track feat-new origin/main
run "$WS" "$RO" create feat-new
assert_eq "true" "$(has "path=$WS/.claude/worktrees/feat-new branch=feat-new")" "a worktree that was entered but not adopted"
assert_eq "true" "$(has 'adopt feat-new')" "it still needs adopt"
# Entered: this worktree's own admin directory is writable again, the shared one is not.
for verb in "switch feat-old" "create feat-old" "feature old"; do
  # shellcheck disable=SC2086 # two words on purpose
  run "$WS" "$RO/feat-new" $verb
  assert_eq "0" "$RC" "an entered worktree needs no hand-over: $verb"
done
git -C "$WS" worktree add -q "$WS/.claude/worktrees/feat-in" -b feat-in origin/main
run "$WS/.claude/worktrees/feat-in" "$RO" create feat-next
assert_eq "true" "$(has "cd $WS"$'\n')" "from inside a worktree, the root is still the main checkout"
echo ""

# The hosted shared config can be masked; then a command inside a worktree cannot find the main checkout.
git -C "$WS" config --unset soleur.mainworktree
run "$WS/.claude/worktrees/feat-in" "$RO" create feat-next
assert_eq "1" "$RC" "from inside a worktree, without the pin"
assert_eq "true" "$(has 'If this session already works in a worktree, call ExitWorktree with {"action": "keep"} first.')" "the remedy leaves the worktree first"
run "$WS/.claude/worktrees/feat-in" "" create feat-next
assert_eq "false" "$(has ExitWorktree)" "no such remedy outside the sandbox"
run "$WS/.claude/worktrees/feat-in" "$RO/feat-old" create feat-in
assert_eq "0" "$RC" "the branch this session is in needs nothing, even without the pin"
assert_eq "true" "$(has "Worktree already exists: $WS/.claude/worktrees/feat-in")" "and its path is named"
echo ""

echo "A worktree that a hosted session cannot enter comes with a way out"
new_ws odd
RO="$WS/.git/worktrees"
git -C "$WS" worktree add -q "$WS/.worktrees/plain" -b plain origin/main
git -C "$WS" worktree add -q "$WS/other/odd" -b feat/odd origin/main
git -C "$WS" worktree add -q "$WS/.worktrees/rel" -b rel origin/main
printf 'gitdir: ../../.git/worktrees/rel\n' > "$WS/.worktrees/rel/.git"
for row in "plain false" "feat/odd true" "rel true"; do
  run "$WS" "$RO" create "${row% *}"
  assert_eq "75 ${row#* }" "$RC $(has "run 'git merge ${row% *}' in it")" "way out for ${row% *}: ${row#* }"
done
echo ""

echo "Worktrees outside .worktrees are found"
new_ws elsewhere
printf 'SECRET=1\n' > "$WS/.env"
git -C "$WS" worktree add -q "$WS/.claude/worktrees/feat-in" -b feat-in origin/main
git -C "$WS" worktree add -q "$WS/.claude/worktrees/feat-half" -b worktree-feat-half origin/main
git -C "$WS" worktree add -q "$TEST_DIR/far" -b feat-far origin/main
IN="$WS/.claude/worktrees/feat-in"
run "$WS" "" list
assert_eq "true" "$(has "feat-in → branch: feat-in ($IN)")" "list shows .claude/worktrees with its path"
assert_eq "true" "$(has "branch: feat-far ($TEST_DIR/far)")" "list shows a worktree outside the repository"
assert_eq "true" "$(has 'Total: 3 worktree(s)')" "list counts each once, without the main checkout"
assert_eq "false" "$(has 'No worktrees found')" "list does not say that there are none"
git -C "$WS" worktree add -q "$WS/.worktrees/feat-old" -b feat-old origin/main
run "$WS" "" list
assert_eq "true" "$(has 'Total: 4 worktree(s)')" "both directories are counted"
run "$WS" "" switch feat-in
assert_eq "0" "$RC" "switch finds it"
assert_eq "true" "$(has "Now in: $IN")" "switch names its path"
run "$WS" "$WS/.git/worktrees" switch feat-in
assert_eq "75" "$RC" "switch hands over in the sandbox"
assert_eq "true" "$(has "SOLEUR_WORKTREE_ENTER_REQUIRED path=$IN branch=feat-in")" "with its path"
run "$WS" "" switch feat-nope
assert_eq "1" "$RC" "switch still refuses an unknown name"
run "$WS" "" switch main
assert_eq "1" "$RC" "the main checkout is not a worktree to switch to"
run "$WS" "" copy-env feat-in
assert_eq "0 true" "$RC $([[ -f "$IN/.env" ]] && echo true || echo false)" "copy-env by name"
rm "$IN/.env"
run "$IN" "" copy-env
assert_eq "0 true" "$RC $([[ -f "$IN/.env" ]] && echo true || echo false)" "copy-env from inside"
run "$WS" "" copy-env feat-far
assert_eq "1 false" "$RC $([[ -e "$TEST_DIR/far/.env" ]] && echo true || echo false)" "copy-env does not write outside the repository"
refs="$(git -C "$WS" for-each-ref; git -C "$WS" worktree list)"
for verb in "create feat-in" "feature in"; do
  # Entered in the sandbox: only this worktree's admin directory is writable, so the shared one still reads read-only.
  for ro in "" "$WS/.git/worktrees/.soleur-probe.XXXXXX"; do
    for dir in "$WS" "$IN"; do
      # shellcheck disable=SC2086 # two words on purpose
      run "$dir" "$ro" $verb
      assert_eq "0" "$RC" "$verb from ${dir##*/} (shared read-only: ${ro:+yes})"
      assert_eq "true" "$(has "Worktree already exists: $IN")" "it names the path"
      assert_eq "false" "$(has SOLEUR_WORKTREE_ENTER_REQUIRED)" "and does not hand over"
    done
  done
done
assert_eq "$refs" "$(git -C "$WS" for-each-ref; git -C "$WS" worktree list)" "no branch and no worktree was made"
git -C "$WS" switch -q -c feat-main
run "$WS" "$WS/.git/worktrees" create feat-main
assert_eq "1" "$RC" "a branch that the main checkout holds is refused"
assert_eq "true" "$(has "'feat-main' is checked out in the main checkout: $WS")" "and the output says where"
git -C "$WS" switch -q main
git -C "$WS" branch --no-track feat-half origin/main
run "$WS/.claude/worktrees/feat-half" "$WS/.git/worktrees/.soleur-probe.XXXXXX" create feat-half
assert_eq "0" "$RC" "create inside an entered worktree finishes it"
assert_eq "feat-half" "$(git -C "$WS/.claude/worktrees/feat-half" symbolic-ref --short HEAD)" "it is on the branch now"
echo ""

echo "The main checkout is not listed as a worktree when its git directory is elsewhere"
WS="$TEST_DIR/ws-separate"
mkdir -p "$TEST_DIR/admin"
git clone -q --separate-git-dir "$TEST_DIR/admin/.git" "$TEST_DIR/origin.git" "$WS"
git -C "$WS" worktree add -q "$WS/.claude/worktrees/feat-in" -b feat-in origin/main
run "$WS" "" list
assert_eq "true" "$(has 'Total: 1 worktree(s)')" "only the linked worktree is counted"
run "$WS" "" create main
assert_eq "1" "$RC" "a branch that the main checkout holds is refused"
assert_eq "true" "$(has "'main' is checked out in the main checkout: $WS")" "with its real path"
echo ""

echo "cleanup-merged outside the sandbox skips .claude/worktrees"
new_ws reap
# Its own origin: this case rewrites main there.
git clone -q --bare "$TEST_DIR/seed" "$TEST_DIR/origin-reap.git"
git -C "$WS" remote set-url origin "$TEST_DIR/origin-reap.git"
printf '.claude/worktrees/\n.worktrees\n' > "$WS/.git/info/exclude"
SS="$WS/.git/soleur-session-state"
mkdir -p "$SS"
touch "$SS/reaper-armed"
old_date="2020-01-01T00:00:00Z"
base="$(GIT_COMMITTER_DATE="$old_date" GIT_AUTHOR_DATE="$old_date" git -C "$WS" commit-tree -m old 'main^{tree}')"
git -C "$WS" reset -q --hard "$base"
git -C "$WS" push -q -f origin main
for wt in .claude/worktrees/feat-in .worktrees/feat-old; do
  git -C "$WS" worktree add -q --no-track "$WS/$wt" -b "${wt##*/}" main
done
run "$WS" "" cleanup-merged
assert_eq "0" "$RC" "it exits 0"
assert_eq "true" "$(grep -qF "(skip) feat-in" <<<"$OUT" && has "$WS/.claude/worktrees/feat-in")" "a skip line names the path"
assert_eq "false" "$(has SOLEUR_WORKTREE_CONTAINMENT_REFUSED)" "no containment failure"
assert_eq "true" "$([[ -e "$WS/.claude/worktrees/feat-in/.git" ]] && echo true || echo false)" "the worktree stays"
assert_eq "none" "$(branch_at feat-old)" "a merged worktree in .worktrees is still removed"
git -C "$WS" worktree add -q --no-track "$WS/away" -b feat-away main
run "$WS" "" cleanup-merged
assert_eq "1" "$RC" "any other place still fails"
assert_eq "true" "$(has 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=candidate-outside-root')" "with the containment marker"
assert_eq "true" "$([[ -e "$WS/away/.git" ]] && echo true || echo false)" "and stays"
echo ""

echo "Cleanup leaves everything alone"
new_ws cleanup
RO="$WS/.git/worktrees"
git -C "$WS" worktree add -q "$WS/.claude/worktrees/feat-new" -b feat-new origin/main
git -C "$WS" worktree add -q "$WS/.worktrees/feat-done" -b feat-done origin/main
before="$(git -C "$WS" worktree list --porcelain; git -C "$WS" for-each-ref; find "$WS/.worktrees" "$WS/.claude" -type f | sort)"
for verb in cleanup-merged cleanup; do
  run "$WS" "$RO" "$verb"
  assert_eq "0" "$RC" "$verb exits 0"
  assert_eq "true" "$(has 'SOLEUR_WORKTREE_CLEANUP_SKIPPED reason=admin-readonly')" "$verb says that it skipped"
done
# Inside an entered worktree the main checkout is unknown. There is nothing to clean up here either, and leaving would not help.
git -C "$WS" config --unset soleur.mainworktree || true
for verb in cleanup-merged cleanup clean; do
  run "$WS/.claude/worktrees/feat-new" "$RO" "$verb"
  assert_eq "0 true false" "$RC $(has 'SOLEUR_WORKTREE_CLEANUP_SKIPPED reason=admin-readonly') $(has ExitWorktree)" "$verb inside a worktree skips too, and does not send the session out"
done
for verb in copy-env env; do
  run "$WS/.claude/worktrees/feat-new" "$RO" "$verb"
  assert_eq "1 true false" "$RC $(has 'reason=mainworktree-unpinned') $(has ExitWorktree)" "$verb refuses, and does not send the session out"
  assert_eq "true" "$(has "Remedy: run 'adopt <branch> create <main-checkout>' here instead")" "$verb names adopt"
done
after="$(git -C "$WS" worktree list --porcelain; git -C "$WS" for-each-ref; find "$WS/.worktrees" "$WS/.claude" -type f | sort)"
assert_eq "$before" "$after" "worktrees, branches and files are unchanged"
echo ""

print_results
