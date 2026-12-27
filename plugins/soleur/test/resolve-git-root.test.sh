#!/usr/bin/env bash

# Tests for resolve-git-root.sh helper
# Run: bash plugins/soleur/test/resolve-git-root.test.sh

set -euo pipefail
SUITE_TMP=$(mktemp -d)
[[ "$SUITE_TMP" == /* ]] || { echo "FATAL: SUITE_TMP is not absolute: $SUITE_TMP" >&2; exit 2; }
trap 'rm -rf "$SUITE_TMP"' EXIT

# Clear ALL git env vars that leak when this test runs inside a git hook.
# lefthook sets GIT_INDEX_FILE; core.bare=true leaks from the parent repo config
# and overrides detection in freshly-created test repos.
while IFS= read -r var; do
  unset "$var" 2>/dev/null || true
done < <(env | grep -oP '^GIT_\w+' || true)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/test-helpers.sh"
HELPER="$SCRIPT_DIR/../scripts/resolve-git-root.sh"

echo "=== resolve-git-root.sh Tests ==="
echo ""

# --- Tests ---

# Test 1: Normal (non-bare) repo sets GIT_ROOT and IS_BARE=false
echo "Test 1: Normal repo sets GIT_ROOT and IS_BARE=false"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
assert_fixture_dir "$TEST_DIR"
git -C "$TEST_DIR" init -q
RESULT=$(cd "$TEST_DIR" && source "$HELPER" && echo "GIT_ROOT=$GIT_ROOT IS_BARE=$IS_BARE")
assert_contains "$RESULT" "GIT_ROOT=$TEST_DIR" "GIT_ROOT points to repo root"
assert_contains "$RESULT" "IS_BARE=false" "IS_BARE is false for normal repo"
rm -rf "$TEST_DIR"
echo ""

# Test 2: Bare repo sets GIT_ROOT and IS_BARE=true
echo "Test 2: Bare repo sets GIT_ROOT and IS_BARE=true"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
git init --bare -q "$TEST_DIR/bare.git"
RESULT=$(cd "$TEST_DIR/bare.git" && source "$HELPER" && echo "GIT_ROOT=$GIT_ROOT IS_BARE=$IS_BARE")
assert_contains "$RESULT" "IS_BARE=true" "IS_BARE is true for bare repo"
assert_contains "$RESULT" "GIT_ROOT=" "GIT_ROOT is set"
rm -rf "$TEST_DIR"
echo ""

# Test 3: Non-git directory returns error (return 1, not exit)
echo "Test 3: Non-git directory returns 1"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
# Run in subshell to catch the return code without exiting this script
STDERR=$(cd "$TEST_DIR" && source "$HELPER" 2>&1) && EXIT=0 || EXIT=$?
assert_eq "1" "$EXIT" "returns 1 outside a git repo"
assert_contains "$STDERR" "Not inside a git repository" "error message mentions git repository"
rm -rf "$TEST_DIR"
echo ""

# Test 4: Direct execution (not sourced) prints error and exits 1
echo "Test 4: Direct execution prints usage error"
STDERR=$(bash "$HELPER" 2>&1) && EXIT=0 || EXIT=$?
assert_eq "1" "$EXIT" "exits 1 when executed directly"
assert_contains "$STDERR" "must be sourced" "error mentions sourcing"
echo ""

# Test 5: GIT_ROOT points to an existing directory
echo "Test 5: GIT_ROOT points to an existing directory"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
assert_fixture_dir "$TEST_DIR"
git -C "$TEST_DIR" init -q
EXISTS=$(cd "$TEST_DIR" && source "$HELPER" && [[ -d "$GIT_ROOT" ]] && echo "yes" || echo "no")
assert_eq "yes" "$EXISTS" "GIT_ROOT is a valid directory"
rm -rf "$TEST_DIR"
echo ""

# Test 6: Subdirectory resolves GIT_ROOT to repo root
echo "Test 6: Subdirectory resolves GIT_ROOT to repo root"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
assert_fixture_dir "$TEST_DIR"
git -C "$TEST_DIR" init -q
mkdir -p "$TEST_DIR/a/b/c"
RESULT=$(cd "$TEST_DIR/a/b/c" && source "$HELPER" && echo "$GIT_ROOT")
assert_eq "$TEST_DIR" "$RESULT" "GIT_ROOT from subdirectory equals repo root"
rm -rf "$TEST_DIR"
echo ""

# Test 7: Helper does not modify shell options (no set -e/u/o)
echo "Test 7: Helper does not modify caller's shell options"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
assert_fixture_dir "$TEST_DIR"
git -C "$TEST_DIR" init -q
# Capture shell options before and after sourcing
OPTS=$(cd "$TEST_DIR" && set +euo pipefail 2>/dev/null; BEFORE=$(set +o); source "$HELPER"; AFTER=$(set +o); [[ "$BEFORE" == "$AFTER" ]] && echo "unchanged" || echo "changed")
assert_eq "unchanged" "$OPTS" "shell options unchanged after sourcing"
rm -rf "$TEST_DIR"
echo ""

# Test 8: GIT_COMMON_ROOT equals GIT_ROOT in normal (non-worktree) repo
echo "Test 8: GIT_COMMON_ROOT equals GIT_ROOT in normal repo"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
assert_fixture_dir "$TEST_DIR"
git -C "$TEST_DIR" init -q
COMMON=$(cd "$TEST_DIR" && source "$HELPER" && echo "$GIT_COMMON_ROOT")
ROOT=$(cd "$TEST_DIR" && source "$HELPER" && echo "$GIT_ROOT")
assert_eq "$ROOT" "$COMMON" "GIT_COMMON_ROOT equals GIT_ROOT in normal repo"
rm -rf "$TEST_DIR"
echo ""

# Test 9: GIT_COMMON_ROOT points to parent repo in worktree
echo "Test 9: GIT_COMMON_ROOT points to parent repo in worktree"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
assert_fixture_dir "$TEST_DIR"
git -C "$TEST_DIR" init -q
# CI runners may lack user identity; configure for this temp repo only
git -C "$TEST_DIR" config user.email "test@test.local"
git -C "$TEST_DIR" config user.name "Test"
# Need an initial commit for worktree creation
git -C "$TEST_DIR" commit --allow-empty -m "init" -q
git -C "$TEST_DIR" worktree add -q "$TEST_DIR/wt" -b test-wt
COMMON=$(cd "$TEST_DIR/wt" && source "$HELPER" && echo "$GIT_COMMON_ROOT")
ROOT=$(cd "$TEST_DIR/wt" && source "$HELPER" && echo "$GIT_ROOT")
assert_eq "$TEST_DIR" "$COMMON" "GIT_COMMON_ROOT points to parent repo root"
assert_eq "$TEST_DIR/wt" "$ROOT" "GIT_ROOT points to worktree root"
git -C "$TEST_DIR" worktree remove "$TEST_DIR/wt" 2>/dev/null || true
rm -rf "$TEST_DIR"
echo ""

# Test 10: GIT_COMMON_ROOT is set correctly in bare repo
echo "Test 10: GIT_COMMON_ROOT in bare repo"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
git init --bare -q "$TEST_DIR/bare.git"
COMMON=$(cd "$TEST_DIR/bare.git" && source "$HELPER" && echo "$GIT_COMMON_ROOT")
ROOT=$(cd "$TEST_DIR/bare.git" && source "$HELPER" && echo "$GIT_ROOT")
assert_eq "$ROOT" "$COMMON" "GIT_COMMON_ROOT equals GIT_ROOT in bare repo"
rm -rf "$TEST_DIR"
echo ""

# Test 11: _resolve_* internals are not leaked into caller namespace (rc=0 and rc=1)
echo "Test 11: _resolve_* vars/functions are not leaked"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
assert_fixture_dir "$TEST_DIR"
git -C "$TEST_DIR" init -q
LEAKED=$(cd "$TEST_DIR" && source "$HELPER" && { compgen -v _resolve_; compgen -A function _resolve_; } || true)
assert_eq "" "$LEAKED" "zero _resolve_* vars or functions leaked on rc=0"
TEST_NOGIT=$(mktemp -d -p "$SUITE_TMP")
assert_fixture_dir "$TEST_NOGIT"
LEAKED_ERR=$(cd "$TEST_NOGIT" && { source "$HELPER" 2>/dev/null || true; } && { compgen -v _resolve_; compgen -A function _resolve_; } || true)
assert_eq "" "$LEAKED_ERR" "zero _resolve_* vars or functions leaked on rc=1"
rm -rf "$TEST_DIR" "$TEST_NOGIT"
echo ""

# Test 12: --separate-git-dir ending in /.git (main + linked pinned + invalid pins)
echo "Test 12: --separate-git-dir ending in /.git (main + linked pinned + invalid pins)"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
assert_fixture_dir "$TEST_DIR"
mkdir -p "$TEST_DIR/decoy" "$TEST_DIR/real"
git init -q -b main --separate-git-dir "$TEST_DIR/decoy/.git" "$TEST_DIR/real"
git -C "$TEST_DIR/real" config user.email "test@test.local"
git -C "$TEST_DIR/real" config user.name "Test"
git -C "$TEST_DIR/real" config commit.gpgsign false
git -C "$TEST_DIR/real" commit -q --allow-empty -m "init"
MAIN_RES=$(cd "$TEST_DIR/real" && source "$HELPER" && echo "ROOT=$GIT_ROOT COMMON=$GIT_COMMON_ROOT BARE=$IS_BARE")
assert_eq "ROOT=$TEST_DIR/real COMMON=$TEST_DIR/real BARE=false" "$MAIN_RES" "separate-git-dir main checkout resolves to real checkout, not decoy"
git -C "$TEST_DIR/real" worktree add -q "$TEST_DIR/real/.worktrees/wt1" -b wt1
git config --file "$TEST_DIR/decoy/.git/config" soleur.mainworktree "$TEST_DIR/real"
WT_PINNED=$(cd "$TEST_DIR/real/.worktrees/wt1" && source "$HELPER" && echo "ROOT=$GIT_ROOT COMMON=$GIT_COMMON_ROOT BARE=$IS_BARE")
assert_eq "ROOT=$TEST_DIR/real/.worktrees/wt1 COMMON=$TEST_DIR/real BARE=false" "$WT_PINNED" "pinned separate-git-dir linked worktree resolves GIT_COMMON_ROOT to real checkout"
# Invalid pins (unrelated repo, non-git dir, linked worktree itself, relative path) must fail closed
mkdir -p "$TEST_DIR/other-repo" "$TEST_DIR/non-git"
git -C "$TEST_DIR/other-repo" init -q -b main
for bad_pin in "$TEST_DIR/other-repo" "$TEST_DIR/non-git" "$TEST_DIR/real/.worktrees/wt1" "../real"; do
  git config --file "$TEST_DIR/decoy/.git/config" soleur.mainworktree "$bad_pin"
  BAD_RC=0
  (cd "$TEST_DIR/real/.worktrees/wt1" && source "$HELPER") >/dev/null 2>&1 || BAD_RC=$?
  assert_eq "1" "$BAD_RC" "invalid soleur.mainworktree pin ($bad_pin) fails closed with return 1"
done
rm -rf "$TEST_DIR"
echo ""

# Test 13: --separate-git-dir NOT ending in /.git (main works, unpinned linked fails closed, pinned succeeds)
echo "Test 13: --separate-git-dir NOT ending in /.git"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
assert_fixture_dir "$TEST_DIR"
mkdir -p "$TEST_DIR/real2"
git init -q -b main --separate-git-dir "$TEST_DIR/admin-dir" "$TEST_DIR/real2"
git -C "$TEST_DIR/real2" config user.email "test@test.local"
git -C "$TEST_DIR/real2" config user.name "Test"
git -C "$TEST_DIR/real2" config commit.gpgsign false
git -C "$TEST_DIR/real2" commit -q --allow-empty -m "init"
MAIN2=$(cd "$TEST_DIR/real2" && source "$HELPER" && echo "ROOT=$GIT_ROOT COMMON=$GIT_COMMON_ROOT")
assert_eq "ROOT=$TEST_DIR/real2 COMMON=$TEST_DIR/real2" "$MAIN2" "non-/.git separate-git-dir main resolves to real2"
git -C "$TEST_DIR/real2" worktree add -q "$TEST_DIR/real2/.worktrees/wt2" -b wt2
UNPIN_RC=0
(cd "$TEST_DIR/real2/.worktrees/wt2" && source "$HELPER") >/dev/null 2>&1 || UNPIN_RC=$?
assert_eq "1" "$UNPIN_RC" "unpinned non-/.git separate-git-dir linked worktree fails closed"
# Pin pointing at admin-dir itself must fail closed
git config --file "$TEST_DIR/admin-dir/config" soleur.mainworktree "$TEST_DIR/admin-dir"
ADMIN_PIN_RC=0
(cd "$TEST_DIR/real2/.worktrees/wt2" && source "$HELPER") >/dev/null 2>&1 || ADMIN_PIN_RC=$?
assert_eq "1" "$ADMIN_PIN_RC" "pin pointing at separate admin-dir fails closed with return 1"
git config --file "$TEST_DIR/admin-dir/config" soleur.mainworktree "$TEST_DIR/real2"
PIN2=$(cd "$TEST_DIR/real2/.worktrees/wt2" && source "$HELPER" && echo "ROOT=$GIT_ROOT COMMON=$GIT_COMMON_ROOT")
assert_eq "ROOT=$TEST_DIR/real2/.worktrees/wt2 COMMON=$TEST_DIR/real2" "$PIN2" "pinned non-/.git separate-git-dir linked worktree resolves to real2"
rm -rf "$TEST_DIR"
echo ""

# Test 14: Linked worktree of genuine bare repo & bare-in-.git repo
echo "Test 14: Linked worktree of genuine bare & bare-in-.git repos"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
assert_fixture_dir "$TEST_DIR"
git init -q -b main "$TEST_DIR/seed"
git -C "$TEST_DIR/seed" config user.email "test@test.local"
git -C "$TEST_DIR/seed" config user.name "Test"
git -C "$TEST_DIR/seed" config commit.gpgsign false
git -C "$TEST_DIR/seed" commit -q --allow-empty -m "init"
git clone -q --bare "$TEST_DIR/seed" "$TEST_DIR/gen.git"
git -C "$TEST_DIR/gen.git" worktree add -q "$TEST_DIR/gen.git/.worktrees/wt-g" -b wt-g main
GEN_WT=$(cd "$TEST_DIR/gen.git/.worktrees/wt-g" && source "$HELPER" && echo "ROOT=$GIT_ROOT COMMON=$GIT_COMMON_ROOT BARE=$IS_BARE")
assert_eq "ROOT=$TEST_DIR/gen.git/.worktrees/wt-g COMMON=$TEST_DIR/gen.git BARE=false" "$GEN_WT" "linked worktree of genuine bare repo sets GIT_COMMON_ROOT to bare dir"
mkdir -p "$TEST_DIR/bdot"
git clone -q --bare "$TEST_DIR/seed" "$TEST_DIR/bdot/.git"
git -C "$TEST_DIR/bdot" worktree add -q "$TEST_DIR/bdot/.worktrees/wt-b" -b wt-b main
BDOT_ROOT=$(cd "$TEST_DIR/bdot" && source "$HELPER" && echo "ROOT=$GIT_ROOT COMMON=$GIT_COMMON_ROOT BARE=$IS_BARE")
assert_eq "ROOT=$TEST_DIR/bdot COMMON=$TEST_DIR/bdot BARE=true" "$BDOT_ROOT" "bare-in-.git root resolves above .git with IS_BARE=true"
BDOT_WT=$(cd "$TEST_DIR/bdot/.worktrees/wt-b" && source "$HELPER" && echo "ROOT=$GIT_ROOT COMMON=$GIT_COMMON_ROOT BARE=$IS_BARE")
assert_eq "ROOT=$TEST_DIR/bdot/.worktrees/wt-b COMMON=$TEST_DIR/bdot BARE=false" "$BDOT_WT" "linked worktree of bare-in-.git sets GIT_COMMON_ROOT to bare-in-.git root"
rm -rf "$TEST_DIR"
echo ""

# Test 15: Symlinked parent canonicalized via pwd -P and caller set -euo pipefail preserved
echo "Test 15: Symlink canonicalization and strict caller shell options"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
assert_fixture_dir "$TEST_DIR"
mkdir -p "$TEST_DIR/real-parent/repo"
git -C "$TEST_DIR/real-parent/repo" init -q
ln -s "$TEST_DIR/real-parent" "$TEST_DIR/link-parent"
SYM_RES=$(set -euo pipefail; cd "$TEST_DIR/link-parent/repo" && source "$HELPER" && echo "ROOT=$GIT_ROOT COMMON=$GIT_COMMON_ROOT")
assert_eq "ROOT=$TEST_DIR/real-parent/repo COMMON=$TEST_DIR/real-parent/repo" "$SYM_RES" "symlinked parent canonicalized to physical path under set -euo pipefail"
rm -rf "$TEST_DIR"
echo ""

# Test 16: Masked .git/config on normal clone + linked worktree does NOT misclassify as bare (#5934 / #14419)
echo "Test 16: Masked .git/config on normal clone + linked worktree"
TEST_DIR=$(mktemp -d -p "$SUITE_TMP")
assert_fixture_dir "$TEST_DIR"
git -C "$TEST_DIR" init -q -b main
git -C "$TEST_DIR" config user.email "test@test.local"
git -C "$TEST_DIR" config user.name "Test"
git -C "$TEST_DIR" config commit.gpgsign false
git -C "$TEST_DIR" commit -q --allow-empty -m "init"
git -C "$TEST_DIR" worktree add -q "$TEST_DIR/.worktrees/wt-mask" -b wt-mask main
rm -f "$TEST_DIR/.git/config"
ln -s /dev/null "$TEST_DIR/.git/config"
MASK_MAIN=$(cd "$TEST_DIR" && source "$HELPER" && echo "ROOT=$GIT_ROOT COMMON=$GIT_COMMON_ROOT BARE=$IS_BARE")
assert_eq "ROOT=$TEST_DIR COMMON=$TEST_DIR BARE=false" "$MASK_MAIN" "masked normal main clone resolves to repo root with IS_BARE=false"
MASK_WT=$(cd "$TEST_DIR/.worktrees/wt-mask" && source "$HELPER" && echo "ROOT=$GIT_ROOT COMMON=$GIT_COMMON_ROOT BARE=$IS_BARE")
assert_eq "ROOT=$TEST_DIR/.worktrees/wt-mask COMMON=$TEST_DIR BARE=false" "$MASK_WT" "linked worktree of masked normal clone resolves GIT_COMMON_ROOT to repo root (not .git)"
rm -rf "$TEST_DIR"
echo ""

# --- Results ---

print_results
