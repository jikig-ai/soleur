#!/usr/bin/env bash

# worktree-manager.sh must work where /proc is empty. A hosted session's sandbox mounts an empty /proc, so
# /dev/fd (a link to /proc/self/fd) is dead and every `< <(…)` fails with "/dev/fd/63: No such file or
# directory". #14575 put that form on the path every verb takes, and hosted sessions could create no worktree.
#
# T1 bans the form in the script (always runs). T2 to T5 run the script with an empty /proc in a private
# mount namespace; where the machine refuses one, they are reported as not run.
#
# Run: bash plugins/soleur/test/worktree-manager-no-dev-fd.test.sh

set -euo pipefail

while IFS= read -r var; do
  unset "$var" 2>/dev/null || true
done <<< "$(env | grep -oP '^GIT_\w+' || true)"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export TMPDIR="${TMPDIR:-/var/tmp}"
TEST_DIR=$(mktemp -d)
trap 'rm -rf "$TEST_DIR"' EXIT
source "$SCRIPT_DIR/test-helpers.sh"
SCRIPT="$SCRIPT_DIR/../skills/git-worktree/scripts/worktree-manager.sh"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

echo "=== worktree-manager.sh with an empty /proc ==="

# --- T1: no process substitution in the script's code ------------------------
psub_lines() { grep -nE '(^|[[:space:]<>])[<>]\(' "$1" | grep -vE '^[0-9]+:[[:space:]]*#' || true; }
assert_fixture_dir "$TEST_DIR"
printf '%s\n' '# prose: < <(x)' 'done < <(ls)' 'cat <(ls)' 'ls > >(cat)' 'x=$(( 1 <(2) ))' > "$TEST_DIR/control.sh"
assert_eq "4" "$(psub_lines "$TEST_DIR/control.sh" | wc -l)" "T1 control: the pattern finds each form and skips comments"
assert_eq "" "$(psub_lines "$SCRIPT")" "T1: worktree-manager.sh opens no /dev/fd path"

# --- T2 to T5: the real script, /proc empty ----------------------------------
# shellcheck disable=SC2016 # expanded by the inner shell
NO_PROC='mount -t tmpfs none /proc && exec "$@"'
if ! unshare -rm bash -c "$NO_PROC" _ true 2>/dev/null; then
  echo "  NOT RUN: T2 to T5 (this machine allows no private mount namespace)"
  print_results
  exit
fi
no_proc() { unshare -rm bash -c "$NO_PROC" _ "$@"; }

control_rc=0
no_proc bash -c 'cat <(echo x)' > "$TEST_DIR/control.out" 2>&1 || control_rc=$?
assert_eq "1" "$control_rc" "T2 control: process substitution fails with an empty /proc"

REPO="$TEST_DIR/repo"
git init -q -b main "$REPO"
git -C "$REPO" config user.email t@example.invalid
git -C "$REPO" config user.name t
echo one > "$REPO/README.md"
git -C "$REPO" add README.md
git -C "$REPO" commit -qm one
git init -q --bare -b main "$TEST_DIR/origin.git"
git -C "$REPO" remote add origin "$TEST_DIR/origin.git"
git -C "$REPO" push -q origin main

run_wm() {
  assert_fixture_dir "$TEST_DIR"
  (cd "$REPO" && no_proc bash "$SCRIPT" --yes "$@") > "$TEST_DIR/out" 2>&1
}

rc=0; run_wm --no-install create feat-x || rc=$?
assert_eq "0" "$rc" "T3: create exits 0"
assert_eq "feat-x" "$(git -C "$REPO/.worktrees/feat-x" branch --show-current 2>/dev/null || true)" "T3: create leaves a worktree on the branch"
[[ "$rc" == 0 ]] || tail -5 "$TEST_DIR/out"

rc=0; run_wm list || rc=$?
assert_eq "0" "$rc" "T4: list exits 0"
assert_eq "1" "$(grep -c 'feat-x' "$TEST_DIR/out" | sed 's/^[1-9][0-9]*$/1/')" "T4: list names the worktree"

rc=0; run_wm cleanup-merged || rc=$?
assert_eq "0" "$rc" "T5: cleanup-merged exits 0"
assert_eq "0" "$(grep -c '/dev/fd' "$TEST_DIR/out" || true)" "T5: cleanup-merged reports no /dev/fd error"
assert_eq "README.md" "$(ls "$REPO/.worktrees/feat-x")" "T5: cleanup-merged keeps the unmerged worktree"

print_results
