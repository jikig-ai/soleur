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
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_SYSTEM=/dev/null

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEST_DIR=$(mktemp -d)
trap 'rm -rf "$TEST_DIR"' EXIT
source "$SCRIPT_DIR/test-helpers.sh"
SCRIPT="$SCRIPT_DIR/../skills/git-worktree/scripts/worktree-manager.sh"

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
assert_eq "$(git -C "$WS" rev-parse origin/main)" "$(branch_at feat-a)" "branch starts at origin/main"
assert_eq "" "$(git -C "$WS" config branch.feat-a.merge || true)" "branch does not track main"
assert_eq "main" "$(git -C "$WS" symbolic-ref --short HEAD)" "main checkout keeps its branch"
assert_eq "false" "$([[ -e "$WS/.worktrees/feat-a" ]] && echo true || echo false)" "no half-made worktree"
assert_eq "true" "$([[ -f "$WS/.git/soleur-session-state/leases/feat-a.lease" ]] && echo true || echo false)" "lease is taken"
assert_eq "true" "$(git -C "$WS" check-ignore -q .claude/worktrees/feat-a/x && echo true || echo false)" ".claude/worktrees is ignored"
run "$WS" "$RO" create feat-a
assert_eq "75" "$RC" "a second create hands over again"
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
done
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

echo "Cleanup leaves everything alone"
git -C "$WS" worktree add -q "$WS/.worktrees/feat-done" -b feat-done origin/main
before="$(git -C "$WS" worktree list --porcelain; git -C "$WS" for-each-ref; find "$WS/.worktrees" "$WS/.claude" -type f | sort)"
for verb in cleanup-merged cleanup; do
  run "$WS" "$RO" "$verb"
  assert_eq "0" "$RC" "$verb exits 0"
  assert_eq "true" "$(has 'SOLEUR_WORKTREE_CLEANUP_SKIPPED reason=admin-readonly')" "$verb says that it skipped"
done
after="$(git -C "$WS" worktree list --porcelain; git -C "$WS" for-each-ref; find "$WS/.worktrees" "$WS/.claude" -type f | sort)"
assert_eq "$before" "$after" "worktrees, branches and files are unchanged"
echo ""

print_results
