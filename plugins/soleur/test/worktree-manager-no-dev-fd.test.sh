#!/usr/bin/env bash

# worktree-manager.sh must work where /proc is empty. A hosted session's sandbox mounts an empty /proc, so
# /dev/fd (a link to /proc/self/fd) is dead and every `< <(…)` fails with "/dev/fd/63: No such file or
# directory". #14575 put that form on the path every verb takes, and hosted sessions could create no worktree.
#
# An empty /proc also hides every process, so a cleanup that asks "is the owner alive?" must answer yes there.
#
# T1 bans the form in the script and T2 checks the classifier (both always run). T3 to T9 run the script with
# an empty /proc, an empty /tmp and no usable TMPDIR in a private mount namespace; where the machine refuses
# one, they are counted as skipped, and fail in CI.
#
# Run: bash plugins/soleur/test/worktree-manager-no-dev-fd.test.sh

set -euo pipefail

while IFS= read -r var; do
  unset "$var" 2>/dev/null || true
done <<< "$(env | grep -oP '^GIT_\w+' || true)"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export TMPDIR=/var/tmp # the namespace below hides /tmp
TEST_DIR=$(mktemp -d)
trap 'rm -rf "$TEST_DIR"' EXIT
source "$SCRIPT_DIR/test-helpers.sh"
SCRIPT="$SCRIPT_DIR/../skills/git-worktree/scripts/worktree-manager.sh"
git_fixture_env "$TEST_DIR" || exit 2

echo "=== worktree-manager.sh with an empty /proc ==="

# --- T1: no process substitution in the script's code ------------------------
psub_lines() { grep -nE '[<>]\(|/dev/(fd|std)|/proc/self' "$1" | grep -vE '^[0-9]+:[[:space:]]*#' || true; }
assert_fixture_dir "$TEST_DIR"
printf '%s\n' '# prose: < <(x)' 'done < <(ls)' 'cat <(ls)' 'ls > >(cat)' 'cat<(ls)' 'cat /dev/stdin' > "$TEST_DIR/control.sh"
assert_eq "5" "$(psub_lines "$TEST_DIR/control.sh" | wc -l)" "T1 control: the pattern finds each form and skips comments"
assert_eq "" "$(psub_lines "$SCRIPT")" "T1: worktree-manager.sh opens no /dev/fd path"
assert_eq "" "$(grep -nE 'exec \{[a-z_]+\}[^;]*2>/dev/null' "$SCRIPT" || true)" \
  "T1: no bare exec silences the script's own error output"

# --- T2: with no process entries in /proc the classifier proves nothing dead ---
CLASSIFIER="$SCRIPT_DIR/../scripts/lib/tmp-classify.sh"
mkdir -p "$TEST_DIR/empty-proc" "$TEST_DIR/one-proc/1" "$TEST_DIR/victim"
verdicts() { # $1 = procfs root
  TMP_CLASSIFY_PROC="$1" bash -c 'source "$1"; dir="$2"
    v() { if "$@"; then printf "yes "; else printf "no "; fi; }
    v tc_build_inuse_map "${dir%/*}"; v tc_owner_alive 999999999; v tc_tree_has_live_handles "$dir"
    v tc_tree_has_live_handles_now "$dir"; v tc_file_in_use "$dir/f"' _ "$CLASSIFIER" "$TEST_DIR/victim"
}
assert_eq "yes no no no no " "$(verdicts "$TEST_DIR/one-proc")" "T2 control: a /proc with a process proves an unused directory dead"
assert_eq "no yes yes yes yes " "$(verdicts "$TEST_DIR/empty-proc")" "T2: an empty /proc builds no map and reports everything live"

# --- T3 to T9: the real script, /proc empty ----------------------------------
# shellcheck disable=SC2016 # expanded by the inner shell
NO_PROC='mount -t tmpfs none /proc && mount -t tmpfs none /tmp && exec "$@"'
no_proc() { unshare -rm bash -c "$NO_PROC" _ "$@"; }
if ! no_proc test -r "$SCRIPT" 2>/dev/null; then
  echo "  SKIP: T3 to T9 (no private mount namespace here, or this checkout lies under /tmp)"
  SKIPPED=$((SKIPPED + 1))
  # CI turns the namespaces on; without them there this suite would be green and check almost nothing.
  assert_eq "" "${CI:-}" "a CI run does not skip T3 to T9"
  print_results
  exit
fi

control_rc=0
no_proc bash -c 'cat <(echo x)' > "$TEST_DIR/control.out" 2>&1 || control_rc=$?
assert_eq "1" "$control_rc" "T3 control: process substitution fails with an empty /proc"
# shellcheck disable=SC2016 # expanded by the inner shell
NO_DEV_FD='mount -t tmpfs none /dev && source "$1" && if tc_build_inuse_map /var/tmp; then echo built; else echo refused; fi'
assert_eq "refused" "$(unshare -rm bash -c "$NO_DEV_FD" _ "$CLASSIFIER" 2>&1)" "T3: the classifier builds no map without /dev/fd"

REPO="$TEST_DIR/repo"
git init -q -b main "$REPO"
echo one > "$REPO/README.md"
git -C "$REPO" add README.md
# Two days old: cleanup-merged keeps a worktree with a younger commit for that reason alone.
OLD_DATE="$(($(date +%s) - 172800)) +0000"
GIT_AUTHOR_DATE="$OLD_DATE" GIT_COMMITTER_DATE="$OLD_DATE" git -C "$REPO" commit -qm one
git init -q --bare -b main "$TEST_DIR/origin.git"
git -C "$REPO" remote add origin "$TEST_DIR/origin.git"
git -C "$REPO" push -q origin main

# The sweeps get their own roots: their defaults are the machine's /tmp and /var/tmp.
SWEEP="$TEST_DIR/sweep"
mkdir -p "$SWEEP" "$TEST_DIR/state"
export SOLEUR_SWEEP_BASES="$SWEEP" SOLEUR_SANDBOX_TMP_ROOT="$SWEEP" XDG_STATE_HOME="$TEST_DIR/state"
run_wm() {
  assert_fixture_dir "$TEST_DIR"
  (cd "$REPO" && TMPDIR=/nonexistent no_proc bash "$SCRIPT" --yes "$@") > "$TEST_DIR/out" 2>&1
}

rc=0; run_wm --no-install create feat-x || rc=$?
assert_eq "0" "$rc" "T4: create exits 0"
assert_eq "feat-x" "$(git -C "$REPO/.worktrees/feat-x" branch --show-current 2>/dev/null || true)" "T4: create leaves a worktree on the branch"
[[ "$rc" == 0 ]] || tail -5 "$TEST_DIR/out"

rc=0; run_wm list || rc=$?
assert_eq "0" "$rc" "T5: list exits 0"
assert_eq "yes" "$(grep -q 'feat-x' "$TEST_DIR/out" && echo yes)" "T5: list names the worktree"

# Three days old: a run directory of a live process (this one; the suffix needs eight characters), a sandbox
# directory with content, and an empty one.
LIVE="$SWEEP/soleur-run.$$.live0001"
FILLED="$SWEEP/FiLlEdGhIjKlMnOpQr"
STALE="$SWEEP/AbCdEfGhIjKlMnOpQr"
mkdir -p "$LIVE" "$FILLED/ssr" "$STALE"
echo x > "$LIVE/f"
touch -d '3 days ago' "$LIVE/f" "$LIVE" "$FILLED/ssr" "$FILLED" "$STALE"
rc=0; run_wm cleanup-merged || rc=$?
assert_eq "0" "$rc" "T6: cleanup-merged exits 0"
assert_eq "0" "$(grep -c '/dev/fd' "$TEST_DIR/out" || true)" "T6: cleanup-merged reports no /dev/fd error"
assert_eq "yes" "$(grep -q 'note: /proc lists no process' "$TEST_DIR/out" && echo yes)" "T6: it says why it keeps every scratch directory"
assert_eq "x" "$(cat "$LIVE/f" 2>/dev/null || true)" "T7: cleanup-merged keeps a live process's run directory"
assert_eq "ssr" "$(ls "$FILLED" 2>/dev/null || true)" "T7: cleanup-merged keeps a sandbox directory that may be in use"
assert_eq "gone" "$([[ -d "$STALE" ]] || echo gone)" "T7: cleanup-merged still removes a stale empty directory"

# The first run only names what it would remove; the second one removes it.
rc=0; run_wm cleanup-merged || rc=$?
assert_eq "0" "$rc" "T6: a second cleanup-merged exits 0"
assert_eq "README.md" "$(ls "$REPO/.worktrees/feat-x" 2>/dev/null || true)" "T6: it keeps a leased worktree"

# T8: task output of session $2 in a private /tmp. "--resume <id>" in this shell's own command line makes it
# that session's process, and the pgrep stand-in answers with it, finds none, or fails. The ps stand-in keeps
# the runaway-process check off this machine's own processes.
SESSION=00000000-0000-4000-8000-000000000000
mkdir -p "$TEST_DIR/pgrep-ok" "$TEST_DIR/pgrep-none" "$TEST_DIR/pgrep-broken"
# shellcheck disable=SC2016 # expanded by the stand-in
printf '#!/usr/bin/env bash\necho "$SESSION_PID"\n' > "$TEST_DIR/pgrep-ok/pgrep"
printf '#!/usr/bin/env bash\nexit 3\n' > "$TEST_DIR/pgrep-broken/pgrep"
printf '#!/usr/bin/env bash\nexit 1\n' | tee "$TEST_DIR/pgrep-none/pgrep" "$TEST_DIR"/pgrep-{ok,none,broken}/ps >/dev/null
chmod +x "$TEST_DIR"/pgrep-{ok,none,broken}/{pgrep,ps}
# shellcheck disable=SC2016 # expanded by the inner shell
CLEAN_TMP='out=/tmp/claude-0/project/$2/tasks/x.output; export SESSION_PID=$$
  mkdir -p "${out%/*}" && truncate -s 2M "$out" && bash "$1" cleanup-tmp >/dev/null || echo "failed $?"
  if [[ -e "$out" ]]; then echo kept; else echo removed; fi'
clean_tmp() { # $1 = mounts, $2 = directory put first on PATH, $3 = session that owns the output
  (cd "$REPO" && PATH="$2:$PATH" unshare -rm bash -c "$1"' && exec "$@"' _ \
    bash -c "$CLEAN_TMP" _ "$SCRIPT" "$3" --resume "$SESSION" 2>&1) || true
}
PRIVATE_TMP='mount -t tmpfs none /tmp'
OK="$TEST_DIR/pgrep-ok"
assert_eq "removed" "$(clean_tmp "$PRIVATE_TMP" "$OK" finished)" "T8 control: cleanup-tmp removes a finished session's task output"
assert_eq "kept" "$(clean_tmp "$PRIVATE_TMP" "$OK" "$SESSION")" "T8: it keeps a running session's"
assert_eq "removed" "$(clean_tmp "$PRIVATE_TMP" "$TEST_DIR/pgrep-none" finished)" "T8: it removes the output when no session runs at all"
assert_eq "kept" "$(clean_tmp "$PRIVATE_TMP" "$TEST_DIR/pgrep-broken" finished)" "T8: it keeps everything when pgrep fails"
assert_eq "kept" "$(clean_tmp "mount -t tmpfs none /proc && $PRIVATE_TMP" "$OK" finished)" "T8: it keeps everything when /proc is empty"

# A `git worktree list` that dies half way: the records it printed look like the whole registry.
mkdir -p "$TEST_DIR/bin"
cat > "$TEST_DIR/bin/git" <<STUB
#!/usr/bin/env bash
"$(command -v git)" "\$@" || exit
[[ "\$*" != *"worktree list --porcelain -z"* ]] || exit 1
STUB
chmod +x "$TEST_DIR/bin/git"
rc=0; PATH="$TEST_DIR/bin:$PATH" run_wm cleanup-merged || rc=$?
assert_eq "1" "$rc" "T9: cleanup-merged refuses when the worktree listing fails"
assert_eq "yes" "$(grep -q 'porcelain-query-failed' "$TEST_DIR/out" && echo yes)" "T9: the refusal names the failed listing"

print_results
