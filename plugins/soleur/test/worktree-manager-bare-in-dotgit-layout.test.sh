#!/usr/bin/env bash

# Tests for the bare-repo-in-`.git` layout defect (#7394).
#
# THE DEFECT. `ensure_bare_config`'s round-6 non-bare guard treats "`git_dir` is a
# `.git` DIRECTORY" as a pure-filesystem proof of a normal clone and returns early.
# That is true for the Concierge workspace layout it was written for (#5934 round 6),
# but the operator's CLI repo is a BARE repo stored in a `.git` subdirectory:
# `<root>/.git` is a real directory AND `core.bare = true`. The guard matches, the
# surgery is skipped, and `ensure_bare_config` is DEAD CODE on that layout.
#
# THE CONSEQUENCE. Nothing breaks the config pair that wedges worktrees:
# `core.bare = true` in the SHARED `.git/config` together with
# `extensions.worktreeConfig = true`. Under that extension git resolves `core.bare`
# per-worktree, and a linked worktree that does not set `bare = false` in its OWN
# `config.worktree` inherits `true` from the shared config — so git considers a
# perfectly valid worktree BARE. `git rev-parse --show-toplevel` then fatals, the
# script's `IS_IN_WORKTREE` is false, and every `require_working_tree`-gated
# subcommand (`draft-pr`, …) refuses with "Cannot run from bare repo root".
#
# VERIFIED REPRODUCTION CONDITION (git 2.53.0). The wedge requires the CONJUNCTION of
#   (i)   `extensions.worktreeConfig = true` in the shared `.git/config`,
#   (ii)  `core.bare = true` in the shared `.git/config`, and
#   (iii) the linked worktree's own `config.worktree` not setting `bare = false`.
# Removing (i) alone fixes it. The issue as filed names (ii) and (iii) but NOT (i),
# so its root cause is correct-but-incomplete: on a clone where the extension is
# absent the bug is LATENT, not absent — `worktree-manager.sh` is the only in-repo
# production setter of that key.
#
# THE FIX UNDER TEST (three surfaces):
#   Phase 2  — decide bare-ness from `core.bare` read out of the shared config FILE
#              rather than from the gitdir's SHAPE, still defaulting to SKIP. The
#              round-6 mask protection is preserved because a masked config read
#              degrades to "absent", which routes to SKIP.
#   Phase 3  — REVERSE the polarity: stop enabling `extensions.worktreeConfig`,
#              defensively remove it, and KEEP `core.bare` in the shared config.
#   Phase 4/5 — seed `core.bare = false` into each worktree's own `config.worktree`
#              at create time, and self-heal an already-poisoned worktree at
#              detection time (blast radius 1 — the shared config is NOT touched).
#
# Fixtures are synthesized with `git init` / `git clone --bare`
# (`cq-test-fixtures-synthesized-only`). Cases that need a DIFFERENT detection state
# source the script in a FRESH SUBSHELL from inside the fixture: `IS_BARE`,
# `IS_IN_WORKTREE`, `GIT_ROOT` and `WORKTREE_DIR` are computed at SOURCE time, so
# re-sourcing in the same shell silently reuses the first computation.
#
# Run: bash plugins/soleur/test/worktree-manager-bare-in-dotgit-layout.test.sh

set -euo pipefail

# Clear ALL git env vars that leak when this test runs inside a git hook/worktree.
while IFS= read -r var; do
  unset "$var" 2>/dev/null || true
done < <(env | grep -oP '^GIT_\w+' || true)

# ...then re-pin config isolation. These must come AFTER the loop above: the
# loop unsets every GIT_* var, so an override exported by the caller is wiped.
# A host with `commit.gpgsign=true` (+ an ssh agent that declines) fails every
# fixture `git commit` with "failed to write commit object"; `git clone` then
# only warns "you appear to have cloned an empty repository", so the arms go red
# for a missing fixture while reading as genuine SUT failures.
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_SYSTEM=/dev/null

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEST_SUITE_FILE="$SCRIPT_DIR/$(basename -- "${BASH_SOURCE[0]}")"

source "$SCRIPT_DIR/test-helpers.sh"
# One EXIT trap for the suite, installed AFTER the helper is sourced, so it replaces the helper's own and calls the helper's
# sandbox cleanup itself, last (#8659). The background half (cases 1-26) must be stopped, and what it printed shown, before
# $TMP goes: otherwise a stopped run leaves it running and loses its lines.
EARLY_PID=""
# shellcheck disable=SC2329  # invoked by the EXIT trap
suite_exit() {
  trap '' TERM
  if [[ -n "$EARLY_PID" ]]; then
    kill "$EARLY_PID" 2>/dev/null || true; wait "$EARLY_PID" 2>/dev/null || true
    printf '\n[stopped before the join] cases 1-26 so far:\n' >&2; cat "$TMP/early.out" >&2 || true
  fi
  cd /  # the last case leaves the shell inside $TMP
  if [[ -n "${TMP:-}" ]]; then chmod -R u+w "$TMP" 2>/dev/null || true; rm -rf "$TMP" || true; fi
  if declare -F _soleur_sb_cleanup >/dev/null; then _soleur_sb_cleanup; fi
}
trap suite_exit EXIT
# `timeout` sends TERM twice; without a trap of its own the second one ends bash in the middle of suite_exit.
trap 'exit 143' TERM
SCRIPT="$SCRIPT_DIR/../skills/git-worktree/scripts/worktree-manager.sh"

# CASES counts assertions DISPATCHED, incremented at the CALL SITE and never
# inside assert_eq() or any other verdict helper. That placement is the whole
# substance of the accounting-conservation check at the bottom of this file: a
# counter that moves inside the verdict helper moves WITH the verdict, so
# stubbing that helper drops the row and its count together and
# PASS+FAIL == CASES still holds under the exact fault it exists to catch.
#
# Never increment inside `$( )` — a subshell discards it. `$((` is arithmetic and
# is fine; `$(` is command substitution and is not.
CASES=0

# `/tmp` is a machine-global 4 GiB tmpfs shared by every parallel worktree; a direct
# invocation of this suite (the inner loop while editing the thing under test) would
# otherwise inherit it and make verdicts a function of another session's disk usage.
export TMPDIR="${TMPDIR:-/var/tmp}"

echo "=== worktree-manager.sh — bare-repo-in-.git layout (#7394) ==="
echo ""

TMP=$(mktemp -d)
# cleanup_merged_worktrees (T-C4) sweeps the machine-wide /tmp and /var/tmp by default.
mkdir -p "$TMP/sweep"
export SOLEUR_SWEEP_BASES="$TMP/sweep" SOLEUR_SANDBOX_TMP_ROOT="$TMP/sweep" XDG_STATE_HOME="$TMP/state"

GIT_VERSION="$(git --version)"
echo "  (git: $GIT_VERSION)"
echo ""

# --- shared seed: a normal repo with one commit, the source for every clone --------
SEED="$TMP/seed"
git init -q -b main "$SEED" >/dev/null 2>&1
git -C "$SEED" config maintenance.auto false
git -C "$SEED" config user.email "test@test.local"
git -C "$SEED" config user.name "Test"
git -C "$SEED" commit -q --allow-empty -m "init"

# ---------------------------------------------------------------------------------
# Fixture builders
# ---------------------------------------------------------------------------------

# new_bare_in_dotgit <root> — the operator's layout: a BARE repo whose gitdir IS
# <root>/.git (a real directory) with core.bare=true. This is ADR-099 row 3's root
# and is exactly what `[[ -d <root>/.git ]]` cannot discriminate from a normal clone.
new_bare_in_dotgit() {
  local root="$1"
  mkdir -p "$root"
  git clone -q --bare "$SEED" "$root/.git" >/dev/null 2>&1
  git config --file "$root/.git/config" user.email "test@test.local"
  git config --file "$root/.git/config" user.name "Test"
}

# new_genuine_bare <dir> — the classic bare layout: gitdir IS the root (repo.git).
new_genuine_bare() {
  git clone -q --bare "$SEED" "$1" >/dev/null 2>&1
  git config --file "$1/config" user.email "test@test.local"
  git config --file "$1/config" user.name "Test"
}

# poison_pair <shared-config> — install the wedging pair. `extensions.*` is only
# honoured at repositoryformatversion 1, so both keys are required to reproduce.
poison_pair() {
  git config --file "$1" core.repositoryformatversion 1
  git config --file "$1" extensions.worktreeConfig true
}

# add_worktree <root> <name> — raw `git worktree add`, NO worktree-manager involvement.
add_worktree() {
  assert_fixture_dir "${1}"
  git -C "$1" worktree add -q "$1/.worktrees/$2" -b "$2" main >/dev/null 2>&1
}

# new_normal_clone <dir> — a standard non-bare repo with one initial commit on main.
new_normal_clone() {
  assert_fixture_dir "${1}"
  git init -q -b main "$1" >/dev/null 2>&1
  git -C "$1" config user.email "test@test.local"
  git -C "$1" config user.name "Test"
  git -C "$1" config commit.gpgsign false
  git -C "$1" commit -q --allow-empty -m "init"
}

# porcelain_has_worktree <repo_dir> <expected_path> — returns 0 iff
# `git -C <repo_dir> worktree list --porcelain -z` registers exact `worktree <expected_path>`.
porcelain_has_worktree() {
  local repo="$1" expected="$2" rec=""
  while IFS= read -r -d '' rec || [[ -n "$rec" ]]; do
    [[ "$rec" == "worktree $expected" ]] && return 0
  done < <(git -C "$repo" worktree list --porcelain -z 2>/dev/null)
  return 1
}

# run_sourced_with <script_path> <cwd> <code> — source an arbitrary script copy fresh.
run_sourced_with() {
  local sc="$1" cwd="$2" code="$3"
  (
    cd "$cwd" || exit 90
    # shellcheck source=/dev/null
    source "$sc"
    eval "$code"
  )
}

# run_cli <cwd> [args...] — execute $SCRIPT directly as a CLI from <cwd>.
run_cli() {
  local cwd="$1"; shift
  (
    cd "$cwd" || exit 90
    bash "$SCRIPT" "$@"
  )
}

# admin_dir <root> <name> — the worktree's own admin dir (holds config.worktree).
admin_dir() { echo "$1/.git/worktrees/$2"; }

# run_sourced <cwd> <code> — source worktree-manager.sh FRESH in a subshell at <cwd>
# so init-time detection (IS_BARE / IS_IN_WORKTREE / GIT_ROOT / WORKTREE_DIR) is
# recomputed for that fixture, then eval <code>.
#
# Source-time output is deliberately NOT discarded. The detection-time self-heal runs
# DURING the source, so both its success marker and its failure diagnostics are emitted
# there — redirecting the source to /dev/null would make every assertion about those
# messages unable to fail, which is the vacuous-green shape this suite exists to prevent.
# Assertions anchor on their own literals (`RWT_OK`, `^WTDIR=`), so the extra lines are
# inert. A `exit` inside the sourced script terminates this subshell before <code> runs —
# which is the behaviour Case 12 asserts.
run_sourced() {
  local cwd="$1" code="$2"
  (
    cd "$cwd" || exit 90
    # shellcheck source=/dev/null
    source "$SCRIPT"
    eval "$code"
  )
}

# Source once in a normal checkout for the cases that drive ensure_bare_config
# directly by overriding GIT_ROOT (the Test-17 convention in the sibling suite).
# The BASH_SOURCE[0] == $0 guard means main() does NOT run on source.
HOSTWS="$TMP/hostws"
git init -q -b main "$HOSTWS" >/dev/null 2>&1
git -C "$HOSTWS" config user.email "test@test.local"
git -C "$HOSTWS" config user.name "Test"
cd "$HOSTWS"
# shellcheck source=/dev/null
source "$SCRIPT"

_SAVED_GIT_ROOT="$GIT_ROOT"
restore_root() { GIT_ROOT="$_SAVED_GIT_ROOT"; }

# ---------------------------------------------------------------------------------
# Cases 1-26 run in a background subshell while this shell runs cases 27-37 (not indented). Every case builds
# its own directories under $TMP and no case reads the other half's. Case 38 runs after both. The subshell
# counts from zero and writes its counts as its LAST act, so a half that dies, is killed or stops early
# leaves no tally and the suite aborts at the join.
(
PASS=0; FAIL=0; SKIPPED=0; CASES=0
# ---------------------------------------------------------------------------------
echo "Case 1: [R8] a row-3 POISONED worktree — require_working_tree SUCCEEDS from inside it"
# Attributed to PHASE 5 (detection-time self-heal), NOT to ensure_bare_config: the
# recovery must work for a worktree that already exists, without any create-path run.
C1="$TMP/c1"
new_bare_in_dotgit "$C1"
poison_pair "$C1/.git/config"
add_worktree "$C1" "feat-a"
C1_WT="$C1/.worktrees/feat-a"

# Precondition: the fixture really is wedged (guards against a vacuous PASS).
C1_PRE="$(git -C "$C1_WT" rev-parse --is-bare-repository 2>/dev/null || echo ERR)"
CASES=$((CASES + 1)); assert_eq "true" "$C1_PRE" "fixture precondition: the poisoned worktree really does report bare"

set +e
C1_OUT="$(run_sourced "$C1_WT" 'require_working_tree && echo RWT_OK' 2>&1)"
C1_RC=$?
set -e
CASES=$((CASES + 1))
if (( C1_RC == 0 )) && printf '%s' "$C1_OUT" | grep -cF >/dev/null 'RWT_OK'; then
  echo "  PASS: require_working_tree succeeds from inside the poisoned worktree"; PASS=$((PASS + 1))
else
  echo "  FAIL: require_working_tree refused from inside a VALID worktree (the #7394 symptom)"
  printf '%s\n' "$C1_OUT" | sed 's/^/    /'
  FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 2: bare-in-.git, CLEAN — ensure_bare_config NORMALIZES instead of returning early"
# The dead-code proof. Today the `*/.git && -d` guard returns 0 before any work.
C2="$TMP/c2"
new_bare_in_dotgit "$C2"
git config --file "$C2/.git/config" core.worktree "/stale/path"   # the row-3 leftover
GIT_ROOT="$C2"
set +e; C2_OUT="$(ensure_bare_config 2>&1)"; C2_RC=$?; set -e
restore_root
CASES=$((CASES + 1)); assert_eq "0" "$C2_RC" "ensure_bare_config returns 0 on the bare-in-.git layout"
CASES=$((CASES + 1)); assert_eq "true" "$(git config --file "$C2/.git/config" --get core.bare 2>/dev/null || echo __ABSENT__)" \
  "shared core.bare RETAINED (reversed polarity — it is no longer unset)"
CASES=$((CASES + 1)); assert_eq "__ABSENT__" "$(git config --file "$C2/.git/config" --get extensions.worktreeConfig 2>/dev/null || echo __ABSENT__)" \
  "extensions.worktreeConfig ABSENT (never enabled; defensively removed)"
CASES=$((CASES + 1)); assert_eq "__ABSENT__" "$(git config --file "$C2/.git/config" --get core.worktree 2>/dev/null || echo __ABSENT__)" \
  "stale core.worktree removed (this step is retained from the old behaviour)"
CASES=$((CASES + 1))
if printf '%s' "$C2_OUT" | grep -cF >/dev/null 'SOLEUR_GIT_BARE_POISON' && printf '%s' "$C2_OUT" | grep -cF >/dev/null 'branch=healed'; then
  echo "  PASS: SOLEUR_GIT_BARE_POISON … branch=healed emitted (work was done)"; PASS=$((PASS + 1))
else
  echo "  FAIL: expected branch=healed when normalization actually changed something"
  printf '%s\n' "$C2_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 3: bare-in-.git + row-3 POISON — the pair is BROKEN, post-state matches row 1"
C3="$TMP/c3"
new_bare_in_dotgit "$C3"
poison_pair "$C3/.git/config"
add_worktree "$C3" "feat-b"
GIT_ROOT="$C3"
set +e; C3_OUT="$(ensure_bare_config 2>&1)"; C3_RC=$?; set -e
restore_root
CASES=$((CASES + 1)); assert_eq "0" "$C3_RC" "ensure_bare_config returns 0 on the poisoned bare-in-.git layout"
CASES=$((CASES + 1)); assert_eq "__ABSENT__" "$(git config --file "$C3/.git/config" --get extensions.worktreeConfig 2>/dev/null || echo __ABSENT__)" \
  "the poisoning half of the pair is REMOVED"
CASES=$((CASES + 1)); assert_eq "true" "$(git config --file "$C3/.git/config" --get core.bare 2>/dev/null || echo __ABSENT__)" \
  "core.bare RETAINED — the bare root must keep reporting bare (fact 7)"
C3_WT_BARE="$(git -C "$C3/.worktrees/feat-b" rev-parse --is-bare-repository 2>/dev/null || echo ERR)"
CASES=$((CASES + 1)); assert_eq "false" "$C3_WT_BARE" "the linked worktree no longer reports bare"
CASES=$((CASES + 1))
if printf '%s' "$C3_OUT" | grep -cF >/dev/null 'branch=healed'; then
  echo "  PASS: branch=healed emitted for the poisoned fixture"; PASS=$((PASS + 1))
else
  echo "  FAIL: expected branch=healed on a poisoned fixture"; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 4: GENUINE bare (gitdir IS the root) + linked worktree — same invariant"
C4="$TMP/c4/repo.git"
mkdir -p "$TMP/c4"
new_genuine_bare "$C4"
poison_pair "$C4/config"
git -C "$C4" worktree add -q "$TMP/c4/wt-a" -b "wt-a" main >/dev/null 2>&1
GIT_ROOT="$C4"
set +e; C4_OUT="$(ensure_bare_config 2>&1)"; C4_RC=$?; set -e
restore_root
CASES=$((CASES + 1)); assert_eq "0" "$C4_RC" "ensure_bare_config returns 0 on a genuine bare repo"
CASES=$((CASES + 1)); assert_eq "__ABSENT__" "$(git config --file "$C4/config" --get extensions.worktreeConfig 2>/dev/null || echo __ABSENT__)" \
  "genuine-bare path also removes the extension (polarity is layout-independent)"
CASES=$((CASES + 1)); assert_eq "false" "$(git -C "$TMP/c4/wt-a" rev-parse --is-bare-repository 2>/dev/null || echo ERR)" \
  "genuine-bare linked worktree no longer reports bare"
CASES=$((CASES + 1))
if printf '%s' "$C4_OUT" | grep -cF >/dev/null 'branch=healed'; then
  echo "  PASS: branch=healed emitted on the genuine-bare layout too"; PASS=$((PASS + 1))
else
  echo "  FAIL: expected branch=healed on the genuine-bare fixture"; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 5: NEGATIVE — a normal non-bare clone gets ZERO config writes (pins #6184)"
C5="$TMP/c5"
git init -q -b main "$C5" >/dev/null 2>&1
git -C "$C5" config user.email "test@test.local"
git -C "$C5" config user.name "Test"
cp -p "$C5/.git/config" "$TMP/c5-config.before"
GIT_ROOT="$C5"
set +e; C5_OUT="$(ensure_bare_config 2>&1)"; C5_RC=$?; set -e
restore_root
CASES=$((CASES + 1)); assert_eq "0" "$C5_RC" "ensure_bare_config returns 0 on a normal clone"
CASES=$((CASES + 1))
if cmp -s "$TMP/c5-config.before" "$C5/.git/config"; then
  echo "  PASS: .git/config is BYTE-IDENTICAL (no write of any kind)"; PASS=$((PASS + 1))
else
  echo "  FAIL: normal clone's .git/config was modified — #6184 regression"
  diff -u "$TMP/c5-config.before" "$C5/.git/config" | sed 's/^/    /' || true
  FAIL=$((FAIL + 1))
fi
# The guard SKIPS before the normalization block, so no POISON marker may be emitted.
# Without this, a future change that falls through on a non-bare clone would be silent.
CASES=$((CASES + 1))
if printf '%s' "$C5_OUT" | grep -cF >/dev/null 'branch=guard-skip'; then
  echo "  PASS: the skip is OBSERVABLE (branch=guard-skip), not silent"; PASS=$((PASS + 1))
else
  echo "  FAIL: the guard declined to act and said nothing — the exact unobservable-no-op"
  echo "        class that let the round-6 guard stay dead code for months"
  printf '%s\n' "$C5_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi
# …and it must still be a SKIP: no healed/clean normalization marker on a non-bare clone.
CASES=$((CASES + 1))
if printf '%s' "$C5_OUT" | grep -cE >/dev/null 'branch=(healed|clean)'; then
  echo "  FAIL: ran the normalization on a NON-bare clone (guard fell through)"; FAIL=$((FAIL + 1))
else
  echo "  PASS: normalization not entered on a non-bare clone"; PASS=$((PASS + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 6: NEGATIVE — MASKED shared config still short-circuits (pins #5934 round 6)"
# The mask-safety argument for reading core.bare out of the config FILE: the read
# degrades to "absent", which routes to SKIP — the same branch as before.
C6="$TMP/c6"
git init -q -b main "$C6" >/dev/null 2>&1
rm -f "$C6/.git/config"
ln -s /dev/null "$C6/.git/config"      # char device by dereference == the live mask
GIT_ROOT="$C6"
set +e; C6_OUT="$(ensure_bare_config 2>&1)"; C6_RC=$?; set -e
restore_root
CASES=$((CASES + 1)); assert_eq "0" "$C6_RC" "masked-config clone still returns 0 (graceful degrade, not a wedge)"
CASES=$((CASES + 1))
if printf '%s' "$C6_OUT" | grep -cF >/dev/null 'SOLEUR_GIT_CONFIG_MASK_SKIP' \
   && printf '%s' "$C6_OUT" | grep -cF >/dev/null 'branch=non-bare-skip'; then
  echo "  PASS: benign SOLEUR_GIT_CONFIG_MASK_SKIP … branch=non-bare-skip emitted"; PASS=$((PASS + 1))
else
  echo "  FAIL: expected the benign mask-skip diagnostic on a masked config"
  printf '%s\n' "$C6_OUT" | sed 's/^/    /'
  FAIL=$((FAIL + 1))
fi
CASES=$((CASES + 1))
if printf '%s' "$C6_OUT" | grep -cE >/dev/null 'worktree wedge|soleur-tmp|mv:'; then
  echo "  FAIL: attempted a write against a masked config"; FAIL=$((FAIL + 1))
else
  echo "  PASS: no write attempted against the masked config"; PASS=$((PASS + 1))
fi
CASES=$((CASES + 1))
if [[ -L "$C6/.git/config" ]]; then
  echo "  PASS: the masked node itself was left untouched"; PASS=$((PASS + 1))
else
  echo "  FAIL: the masked config node was clobbered"; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 7: INVARIANT — no reachable state leaves extension ENABLED while shared core.bare is present"
# Asserted across every fixture this suite has driven ensure_bare_config over, so a
# future change that re-introduces the pair anywhere reds here rather than in prod.
C7_VIOLATIONS=0
for cfg in "$C2/.git/config" "$C3/.git/config" "$C4/config" "$C5/.git/config"; do
  [[ -f "$cfg" ]] || continue
  _ext="$(git config --file "$cfg" --get extensions.worktreeConfig 2>/dev/null || echo __ABSENT__)"
  _bare="$(git config --file "$cfg" --get core.bare 2>/dev/null || echo __ABSENT__)"
  if [[ "$_ext" == "true" && "$_bare" != "__ABSENT__" ]]; then
    echo "    VIOLATION: $cfg has extension=true AND core.bare=$_bare"
    C7_VIOLATIONS=$((C7_VIOLATIONS + 1))
  fi
done
CASES=$((CASES + 1)); assert_eq "0" "$C7_VIOLATIONS" "zero (extension-enabled + shared core.bare) states across all driven fixtures"

# ---------------------------------------------------------------------------------
echo "Case 8: already-poisoned worktree, ensure_bare_config NOT called — self-heal alone recovers"
# Proves the Phase 5 recovery is independent of the create path AND that its blast
# radius is exactly 1: the SHARED config must come out byte-unchanged.
C8="$TMP/c8"
new_bare_in_dotgit "$C8"
poison_pair "$C8/.git/config"
add_worktree "$C8" "feat-c"
C8_WT="$C8/.worktrees/feat-c"
cp -p "$C8/.git/config" "$TMP/c8-shared.before"
set +e
C8_OUT="$(run_sourced "$C8_WT" 'require_working_tree && echo RWT_OK' 2>&1)"
C8_RC=$?
set -e
CASES=$((CASES + 1))
if (( C8_RC == 0 )) && printf '%s' "$C8_OUT" | grep -cF >/dev/null 'RWT_OK'; then
  echo "  PASS: self-heal alone makes require_working_tree succeed"; PASS=$((PASS + 1))
else
  echo "  FAIL: self-heal did not recover the already-poisoned worktree"
  printf '%s\n' "$C8_OUT" | sed 's/^/    /'
  FAIL=$((FAIL + 1))
fi
CASES=$((CASES + 1))
if cmp -s "$TMP/c8-shared.before" "$C8/.git/config"; then
  echo "  PASS: SHARED config byte-unchanged (blast radius stays at 1 worktree)"; PASS=$((PASS + 1))
else
  echo "  FAIL: self-heal touched the SHARED config — blast radius exceeded"
  diff -u "$TMP/c8-shared.before" "$C8/.git/config" | sed 's/^/    /' || true
  FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 9: after create — the new worktree's own config.worktree carries core.bare=false"
C9="$TMP/c9"
new_bare_in_dotgit "$C9"

# [R-fact4] Baseline FIRST, in this same case: a raw `git worktree add` creates NO
# config.worktree at all. The plan originally claimed an EMPTY one; measured false.
# Assert NON-EXISTENCE (`! -e`) — never "exists and is 0 bytes".
add_worktree "$C9" "raw-baseline"
CASES=$((CASES + 1))
if [[ ! -e "$(admin_dir "$C9" raw-baseline)/config.worktree" ]]; then
  echo "  PASS: baseline — raw 'git worktree add' creates NO config.worktree"; PASS=$((PASS + 1))
else
  echo "  FAIL: baseline falsified — raw worktree add DID create a config.worktree"; FAIL=$((FAIL + 1))
fi

set +e
C9_OUT="$(run_sourced "$C9" 'YES_FLAG=true; create_worktree "feat-seeded" "main"' 2>&1)"
C9_RC=$?
set -e
CASES=$((CASES + 1)); assert_eq "0" "$C9_RC" "Case 9 create_worktree exits 0"
CASES=$((CASES + 1))
if printf '%s' "$C9_OUT" | grep -cE >/dev/null 'SOLEUR_GIT_WORKTREE_VERIFY_FAILED|SOLEUR_WORKTREE_LEASE_ACQUIRE_FAILED'; then
  echo "  FAIL: Case 9 create emitted verify/lease failure marker"
  printf '%s\n' "$C9_OUT" | sed 's/^/    /'
  FAIL=$((FAIL + 1))
else
  echo "  PASS: Case 9 create emitted zero verify/lease failure markers"; PASS=$((PASS + 1))
fi
CASES=$((CASES + 1))
if porcelain_has_worktree "$C9" "$C9/.worktrees/feat-seeded"; then
  echo "  PASS: Case 9 feat-seeded registered in git worktree list --porcelain -z"; PASS=$((PASS + 1))
else
  echo "  FAIL: Case 9 feat-seeded missing from git worktree list --porcelain -z"; FAIL=$((FAIL + 1))
fi
C9_SEEDED="$(admin_dir "$C9" feat-seeded)/config.worktree"
CASES=$((CASES + 1))
if [[ -f "$C9_SEEDED" ]]; then
  echo "  PASS: create seeded a config.worktree for the new worktree"; PASS=$((PASS + 1))
else
  echo "  FAIL: create did not seed the new worktree's config.worktree ($C9_SEEDED)"
  printf '%s\n' "$C9_OUT" | sed 's/^/    /'
  FAIL=$((FAIL + 1))
fi
CASES=$((CASES + 1)); assert_eq "false" "$(git config --file "$C9_SEEDED" --get core.bare 2>/dev/null || echo __ABSENT__)" \
  "seeded config.worktree pins core.bare=false"

# ---------------------------------------------------------------------------------
echo "Case 10: after ensure_bare_config on a clean fixture, the ROOT still reports bare (fact 7)"
# Pins the retired end state: the issue's hand workaround (unset core.bare) makes the
# bare ROOT report as a normal working tree, which is why the polarity was reversed
# rather than the workaround being codified.
CASES=$((CASES + 1)); assert_eq "true" "$(git -C "$C2" rev-parse --is-bare-repository 2>/dev/null || echo ERR)" \
  "the bare ROOT still reports bare after normalization"

# ---------------------------------------------------------------------------------
echo "Case 11: [R1] already-CLEAN fixture — returns 0, emits branch=clean, no wedge"
# RED against today's atomic_git_config: the defensive removal uses --unset-all, whose
# FR2 read-first fast path currently matches only the literal '--unset', so it falls
# through to the native writer and `--unset-all` on an ABSENT key exits 5 — which
# would wedge every already-healthy repo.
C11="$TMP/c11"
new_bare_in_dotgit "$C11"    # core.bare=true, extension ABSENT == already clean
GIT_ROOT="$C11"
set +e; C11_OUT="$(ensure_bare_config 2>&1)"; C11_RC=$?; set -e
restore_root
CASES=$((CASES + 1)); assert_eq "0" "$C11_RC" "already-clean bare-in-.git returns 0 (does NOT wedge on --unset-all)"
CASES=$((CASES + 1))
if printf '%s' "$C11_OUT" | grep -cF >/dev/null 'SOLEUR_GIT_BARE_POISON' \
   && printf '%s' "$C11_OUT" | grep -cF >/dev/null 'branch=clean'; then
  echo "  PASS: SOLEUR_GIT_BARE_POISON … branch=clean emitted"; PASS=$((PASS + 1))
else
  echo "  FAIL: expected SOLEUR_GIT_BARE_POISON … branch=clean on an already-clean repo"
  printf '%s\n' "$C11_OUT" | sed 's/^/    /'
  FAIL=$((FAIL + 1))
fi
CASES=$((CASES + 1))
if printf '%s' "$C11_OUT" | grep -cF >/dev/null 'worktree wedge:'; then
  echo "  FAIL: emitted a wedge give-up on an already-healthy repo"; FAIL=$((FAIL + 1))
else
  echo "  PASS: no 'worktree wedge:' give-up on an already-healthy repo"; PASS=$((PASS + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 12: [R5] self-heal target UNWRITABLE — fails loud with an actionable message"
C12="$TMP/c12"
new_bare_in_dotgit "$C12"
poison_pair "$C12/.git/config"
add_worktree "$C12" "feat-d"
C12_ADMIN="$(admin_dir "$C12" feat-d)"
if [[ "$(id -u)" == "0" ]]; then
  echo "  SKIP: running as root — chmod a-w does not deny the owner"
  SKIPPED=$((SKIPPED + 1))
else
  chmod a-w "$C12_ADMIN"
  set +e
  C12_OUT="$(run_sourced "$C12/.worktrees/feat-d" 'require_working_tree && echo RWT_OK' 2>&1)"
  C12_RC=$?
  set -e
  chmod u+w "$C12_ADMIN"
  CASES=$((CASES + 1))
  if (( C12_RC != 0 )); then
    echo "  PASS: exits non-zero instead of proceeding into git commands that will fatal"; PASS=$((PASS + 1))
  else
    echo "  FAIL: returned success despite being unable to write the recovery config"; FAIL=$((FAIL + 1))
  fi
  CASES=$((CASES + 1))
  if printf '%s' "$C12_OUT" | grep -cF >/dev/null 'SOLEUR_GIT_BARE_SELFHEAL' \
     && printf '%s' "$C12_OUT" | grep -cF >/dev/null 'branch=failed'; then
    echo "  PASS: SOLEUR_GIT_BARE_SELFHEAL … branch=failed emitted"; PASS=$((PASS + 1))
  else
    echo "  FAIL: expected SOLEUR_GIT_BARE_SELFHEAL … branch=failed"
    printf '%s\n' "$C12_OUT" | sed 's/^/    /'
    FAIL=$((FAIL + 1))
  fi
  # Anchor on THIS SCRIPT's literals. `grep "$C12_ADMIN"` and a generic
  # permission|ownership|read-only|disk match are both satisfied by git's own stderr
  # ("error: could not lock config file <abs path>: Permission denied"), which
  # run_sourced now surfaces — so deleting every guidance line below left this case green.
  CASES=$((CASES + 1))
  if printf '%s' "$C12_OUT" | grep -cF >/dev/null 'Could not write:'; then
    echo "  PASS: message names the file it could not write (script literal)"; PASS=$((PASS + 1))
  else
    echo "  FAIL: the script's own 'Could not write:' line is absent"; FAIL=$((FAIL + 1))
  fi
  CASES=$((CASES + 1))
  if printf '%s' "$C12_OUT" | grep -cF >/dev/null 'Likely causes:'; then
    echo "  PASS: message names likely causes (script literal)"; PASS=$((PASS + 1))
  else
    echo "  FAIL: the script's own 'Likely causes:' line is absent"; FAIL=$((FAIL + 1))
  fi
  CASES=$((CASES + 1))
  if printf '%s' "$C12_OUT" | grep -cF >/dev/null 'Next step: run  ls -ld'; then
    echo "  PASS: message names one concrete next step (script literal)"; PASS=$((PASS + 1))
  else
    echo "  FAIL: the script's own 'Next step:' line is absent"; FAIL=$((FAIL + 1))
  fi
  CASES=$((CASES + 1))
  if printf '%s' "$C12_OUT" | grep -cF >/dev/null "$C12_ADMIN"; then
    echo "  PASS: message names the ABSOLUTE path"; PASS=$((PASS + 1))
  else
    echo "  FAIL: message does not name the absolute unwritable path"; FAIL=$((FAIL + 1))
  fi
  # The message this replaces — do NOT fall back to it (the plan's Third defect).
  CASES=$((CASES + 1))
  if printf '%s' "$C12_OUT" | grep -cF >/dev/null 'Run from an existing worktree'; then
    echo "  FAIL: fell back to the uninformative 'Run from an existing worktree' text"; FAIL=$((FAIL + 1))
  else
    echo "  PASS: did not fall back to the uninformative bare-root text"; PASS=$((PASS + 1))
  fi
fi

# ---------------------------------------------------------------------------------
echo "Case 13: [R3] after self-heal, WORKTREE_DIR is <root>/.worktrees and create lands there"
# Asserting require_working_tree returns 0 is NOT sufficient: if the recovery runs
# AFTER the WORKTREE_DIR assignment, GIT_ROOT is still the pre-heal value
# (<common>/worktrees/<name>) and every subsequent create lands in the admin dir.
C13="$TMP/c13"
new_bare_in_dotgit "$C13"
poison_pair "$C13/.git/config"
add_worktree "$C13" "feat-e"
set +e
C13_WTDIR="$(run_sourced "$C13/.worktrees/feat-e" 'echo "WTDIR=$WORKTREE_DIR"' 2>&1 | grep -oP '(?<=^WTDIR=).*' || true)"
set -e
CASES=$((CASES + 1)); assert_eq "$C13/.worktrees" "$C13_WTDIR" "WORKTREE_DIR resolves to <root>/.worktrees after the heal"
set +e
C13_CREATE_OUT="$(run_sourced "$C13/.worktrees/feat-e" 'YES_FLAG=true; create_worktree "feat-f" "main"' 2>&1)"
C13_CREATE_RC=$?
set -e
CASES=$((CASES + 1)); assert_eq "0" "$C13_CREATE_RC" "Case 13 post-heal create_worktree exits 0"
CASES=$((CASES + 1))
if printf '%s' "$C13_CREATE_OUT" | grep -cE >/dev/null 'SOLEUR_GIT_WORKTREE_VERIFY_FAILED|SOLEUR_WORKTREE_LEASE_ACQUIRE_FAILED'; then
  echo "  FAIL: Case 13 post-heal create emitted verify/lease failure marker"
  printf '%s\n' "$C13_CREATE_OUT" | sed 's/^/    /'
  FAIL=$((FAIL + 1))
else
  echo "  PASS: Case 13 post-heal create emitted zero verify/lease failure markers"; PASS=$((PASS + 1))
fi
CASES=$((CASES + 1))
if [[ -d "$C13/.worktrees/feat-f" ]] && porcelain_has_worktree "$C13" "$C13/.worktrees/feat-f"; then
  echo "  PASS: a subsequent create lands under <root>/.worktrees and is porcelain-registered"; PASS=$((PASS + 1))
else
  echo "  FAIL: subsequent create did not land under <root>/.worktrees or missing from porcelain"
  printf '%s\n' "$C13_CREATE_OUT" | sed 's/^/    /'
  FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 14: [R-arch2] NEGATIVE — normal .git-DIRECTORY clone whose shared config says core.bare=true"
# The state the Phase 2 guard newly falls through on. Intended behaviour, asserted
# EXPLICITLY: the reversed polarity makes the fall-through HARMLESS — both remaining
# operations are unsets of ABSENT keys, so the run performs zero writes and the
# config comes out byte-identical. (This is the same fixture shape as the sibling
# suite's Test 23, which must stay green.)
C14="$TMP/c14"
git init -q -b main "$C14" >/dev/null 2>&1
git -C "$C14" config user.email "test@test.local"
git -C "$C14" config user.name "Test"
git -C "$C14" config core.bare true
cp -p "$C14/.git/config" "$TMP/c14-config.before"
GIT_ROOT="$C14"
set +e; C14_OUT="$(ensure_bare_config 2>&1)"; C14_RC=$?; set -e
restore_root
CASES=$((CASES + 1)); assert_eq "0" "$C14_RC" "corrupted-non-bare clone returns 0 (no refusal, no wedge)"
CASES=$((CASES + 1))
if cmp -s "$TMP/c14-config.before" "$C14/.git/config"; then
  echo "  PASS: .git/config byte-identical — the fall-through performs zero writes"; PASS=$((PASS + 1))
else
  echo "  FAIL: the corrupted non-bare clone's config was modified"
  diff -u "$TMP/c14-config.before" "$C14/.git/config" | sed 's/^/    /' || true
  FAIL=$((FAIL + 1))
fi
CASES=$((CASES + 1)); assert_eq "__ABSENT__" "$(git config --file "$C14/.git/config" --get extensions.worktreeConfig 2>/dev/null || echo __ABSENT__)" \
  "extension still absent (never enabled under the reversed polarity)"
# [R-arch2] The intended behaviour on this fall-through, asserted rather than implied:
# the run reaches the normalization block, finds nothing to do, and says so.
CASES=$((CASES + 1))
if printf '%s' "$C14_OUT" | grep -cF >/dev/null 'branch=clean'; then
  echo "  PASS: falls through and reports branch=clean (nothing to heal)"; PASS=$((PASS + 1))
else
  echo "  FAIL: expected branch=clean on the corrupted non-bare clone"
  printf '%s\n' "$C14_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 15: [V1] RETIRED-POLARITY repo — extension ON, shared core.bare ABSENT — is healed"
# The quadrant no fixture covered. The PREVIOUS release's normalization produced exactly
# this state (it unset shared core.bare and left the extension on), and so does the issue's
# documented hand workaround. Deciding only on `core.bare == true` skipped it forever, so
# the entire installed base would have stayed poisoned while every test passed.
C15="$TMP/c15"
new_bare_in_dotgit "$C15"
git config --file "$C15/.git/config" core.repositoryformatversion 1
git config --file "$C15/.git/config" extensions.worktreeConfig true
git config --file "$C15/.git/config" --unset core.bare
git config --file "$C15/.git/config.worktree" core.bare true   # what keeps the root bare today
add_worktree "$C15" "feat-old"
GIT_ROOT="$C15"
set +e; C15_OUT="$(ensure_bare_config 2>&1)"; C15_RC=$?; set -e
restore_root
CASES=$((CASES + 1)); assert_eq "0" "$C15_RC" "retired-polarity repo returns 0"
CASES=$((CASES + 1)); assert_eq "__ABSENT__" "$(git config --file "$C15/.git/config" --get extensions.worktreeConfig 2>/dev/null || echo __ABSENT__)" \
  "the wedging extension is REMOVED (this repo was previously unreachable)"
CASES=$((CASES + 1)); assert_eq "true" "$(git config --file "$C15/.git/config" --get core.bare 2>/dev/null || echo __ABSENT__)" \
  "shared core.bare RESTORED before the extension was dropped (root must stay bare)"
CASES=$((CASES + 1)); assert_eq "true" "$(git -C "$C15" rev-parse --is-bare-repository 2>/dev/null || echo ERR)" \
  "the bare ROOT still reports bare after migration"
CASES=$((CASES + 1)); assert_eq "false" "$(git -C "$C15/.worktrees/feat-old" rev-parse --is-bare-repository 2>/dev/null || echo ERR)" \
  "the linked worktree is no longer bare"

# ---------------------------------------------------------------------------------
echo "Case 16: [V2] DOUBLY-poisoned key — --unset-all is required, --unset would wedge"
# Every other fixture sets the key exactly once, so `--unset` and `--unset-all` were
# indistinguishable and the comment justifying --unset-all had a population of zero.
C16="$TMP/c16"
new_bare_in_dotgit "$C16"
git config --file "$C16/.git/config" core.repositoryformatversion 1
git config --file "$C16/.git/config" --add extensions.worktreeConfig true
git config --file "$C16/.git/config" --add extensions.worktreeConfig true
GIT_ROOT="$C16"
set +e; C16_OUT="$(ensure_bare_config 2>&1)"; C16_RC=$?; set -e
restore_root
CASES=$((CASES + 1)); assert_eq "0" "$C16_RC" "doubly-poisoned repo returns 0 (a plain --unset exits 5 here)"
CASES=$((CASES + 1)); assert_eq "__ABSENT__" "$(git config --file "$C16/.git/config" --get-all extensions.worktreeConfig 2>/dev/null || echo __ABSENT__)" \
  "ALL values removed, not just the last"

# ---------------------------------------------------------------------------------
echo "Case 17: [V4] core.bare written as '1' — --type=bool normalization is load-bearing"
# git accepts 1/yes/on/True. Every other fixture writes the literal string 'true', so
# dropping --type=bool changed no verdict and the repo would be silently skipped.
C17="$TMP/c17"
new_bare_in_dotgit "$C17"
git config --file "$C17/.git/config" core.bare 1
git config --file "$C17/.git/config" core.repositoryformatversion 1
git config --file "$C17/.git/config" extensions.worktreeConfig true
GIT_ROOT="$C17"
set +e; C17_OUT="$(ensure_bare_config 2>&1)"; C17_RC=$?; set -e
restore_root
CASES=$((CASES + 1)); assert_eq "0" "$C17_RC" "core.bare=1 repo returns 0"
CASES=$((CASES + 1)); assert_eq "__ABSENT__" "$(git config --file "$C17/.git/config" --get extensions.worktreeConfig 2>/dev/null || echo __ABSENT__)" \
  "a truthy-but-not-'true' core.bare still reaches the normalization"

# ---------------------------------------------------------------------------------
echo "Case 18: [V3] create_for_feature seeds too — the second call site had no coverage"
# Deleting the seed from create_for_feature reddened nothing; only create_worktree was driven.
C18="$TMP/c18"
new_bare_in_dotgit "$C18"
set +e
C18_OUT="$(run_sourced "$C18" 'YES_FLAG=true; create_for_feature "second" "main"' 2>&1)"
C18_RC=$?
set -e
CASES=$((CASES + 1)); assert_eq "0" "$C18_RC" "Case 18 create_for_feature exits 0"
CASES=$((CASES + 1))
if printf '%s' "$C18_OUT" | grep -cE >/dev/null 'SOLEUR_GIT_WORKTREE_VERIFY_FAILED|SOLEUR_WORKTREE_LEASE_ACQUIRE_FAILED'; then
  echo "  FAIL: Case 18 create_for_feature emitted verify/lease failure marker"
  printf '%s\n' "$C18_OUT" | sed 's/^/    /'
  FAIL=$((FAIL + 1))
else
  echo "  PASS: Case 18 create_for_feature emitted zero verify/lease failure markers"; PASS=$((PASS + 1))
fi
CASES=$((CASES + 1))
if porcelain_has_worktree "$C18" "$C18/.worktrees/feat-second"; then
  echo "  PASS: Case 18 feat-second registered in git worktree list --porcelain -z"; PASS=$((PASS + 1))
else
  echo "  FAIL: Case 18 feat-second missing from git worktree list --porcelain -z"; FAIL=$((FAIL + 1))
fi
C18_SEEDED="$(admin_dir "$C18" feat-second)/config.worktree"
CASES=$((CASES + 1)); assert_eq "false" "$(git config --file "$C18_SEEDED" --get core.bare 2>/dev/null || echo __ABSENT__)" \
  "create_for_feature also pins core.bare=false in the new worktree"

# ---------------------------------------------------------------------------------
echo "Case 19: [V6] the branch= vocabulary is pinned against the EMITTER, not hand-typed"
# The TS drift guard derives marker NAMES from this script but never their branch values,
# so branch=ok / seed-failed could drift with every suite still green.
C19_SCRIPT="$SCRIPT"
# Two shapes: literal `branch=<v>` tokens, and the one indirection `branch=$_branch`,
# whose values are the `_branch="<v>"` assignments. Missing the second is how `clean` and
# `healed` would have slipped a naive grep.
C19_VALUES="$( { grep -oE 'branch=[a-z-]+' "$C19_SCRIPT" | sed 's/^branch=//'
                 grep -oE '_branch="[a-z-]+"' "$C19_SCRIPT" | sed 's/^_branch="//; s/"$//'
               } | sort -u | tr '\n' ' ')"
C19_EXPECTED="bare-disagree bare-fail clean failed guard-skip healed non-bare-skip ok seed-failed skipped target-masked-precheck "
CASES=$((CASES + 1)); assert_eq "$C19_EXPECTED" "$C19_VALUES" \
  "the emitter's branch= vocabulary is exactly the documented set (a new value must be classified)"

# ---------------------------------------------------------------------------------
echo "Case 20: [F2] a SYMLINKED config.worktree is REFUSED, not written through"
# atomic_git_config deliberately follows symlinks (correct for the shared config, whose
# indirection must be preserved). At this call site that turns a per-worktree pin into a
# SHARED-config write: measured, `git config --file <link>` wrote bare=false straight into
# the shared config, which both breaks the blast-radius invariant and — by setting shared
# core.bare=false — permanently disables the guard that removes the extension.
C20="$TMP/c20"
new_bare_in_dotgit "$C20"
poison_pair "$C20/.git/config"
add_worktree "$C20" "feat-link"
C20_ADMIN="$(admin_dir "$C20" feat-link)"
ln -s ../../config "$C20_ADMIN/config.worktree"
cp -p "$C20/.git/config" "$TMP/c20-shared.before"
set +e
C20_OUT="$(run_sourced "$C20/.worktrees/feat-link" 'require_working_tree && echo RWT_OK' 2>&1)"
set -e
CASES=$((CASES + 1))
if printf '%s' "$C20_OUT" | grep -cF >/dev/null 'reason=config-worktree-symlink'; then
  echo "  PASS: refused to write through the symlink (marker names the reason)"; PASS=$((PASS + 1))
else
  echo "  FAIL: no symlink refusal — the write followed the link"
  printf '%s\n' "$C20_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi
CASES=$((CASES + 1))
if cmp -s "$TMP/c20-shared.before" "$C20/.git/config"; then
  echo "  PASS: SHARED config byte-unchanged (blast radius held)"; PASS=$((PASS + 1))
else
  echo "  FAIL: the SHARED config was written through the symlink"
  diff -u "$TMP/c20-shared.before" "$C20/.git/config" | sed 's/^/    /' || true
  FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 21: [user-impact F1] a successful heal must NEVER downgrade IS_BARE"
# The self-heal re-derives globals after healing. An earlier revision set IS_BARE=false
# unconditionally and restored it only if a re-probe returned "true" — but that probe is
# the one this file documents as degrading under the config mask. A degraded answer left
# IS_BARE=false with GIT_ROOT pointing at a real working tree, and cleanup_merged_worktrees'
# NON-bare tail runs `git -C "$GIT_ROOT" reset --hard HEAD`. That is destruction of the
# operator's uncommitted work, reachable from a read-only-looking session-start command.
C21="$TMP/c21"
new_bare_in_dotgit "$C21"
poison_pair "$C21/.git/config"
add_worktree "$C21" "feat-flag"
set +e
C21_OUT="$(run_sourced "$C21/.worktrees/feat-flag" 'echo "ISBARE=$IS_BARE GITROOT=$GIT_ROOT"' 2>&1)"
set -e
C21_ISBARE="$(printf '%s' "$C21_OUT" | grep -oP '(?<=^ISBARE=)[a-z]+' || true)"
C21_ROOT="$(printf '%s' "$C21_OUT" | grep -oP '(?<=GITROOT=).*' || true)"
CASES=$((CASES + 1)); assert_eq "true" "$C21_ISBARE" "IS_BARE stays true after a heal (never downgraded)"
CASES=$((CASES + 1)); assert_eq "$C21" "$C21_ROOT" "GIT_ROOT resolves to the bare root, not the admin dir"

# ---------------------------------------------------------------------------------
echo "Case 22: STRUCTURAL — the self-heal never downgrades IS_BARE, and re-probes before ok"
# These two are pinned STRUCTURALLY, not behaviourally, and the reason is worth stating:
# both defects manifest only when `git rev-parse --is-bare-repository` DEGRADES (the
# char-device config mask this file has hardened against twice) or when a write lands
# without taking effect. Neither state is portably synthesizable in a fixture, and Case 21
# demonstrates why a naive fixture is not enough — there the re-probe succeeds, so the
# downgrade is invisible. A source-shape assertion is the honest instrument here; it is
# anchored on the assignment/call syntax so a comment mentioning either cannot satisfy it.
C22_BODY="$(awk '/^_selfheal_bare_worktree_override\(\) \{/,/^\}/' "$SCRIPT")"
CASES=$((CASES + 1))
if [[ -z "$C22_BODY" ]]; then
  echo "  FAIL: could not extract _selfheal_bare_worktree_override — the anchor moved"; FAIL=$((FAIL + 1))
else
  echo "  PASS: extracted the self-heal body ($(printf '%s\n' "$C22_BODY" | wc -l) lines)"; PASS=$((PASS + 1))
  CASES=$((CASES + 1))
  if printf '%s\n' "$C22_BODY" | grep -cE >/dev/null '^[[:space:]]*IS_BARE=false'; then
    echo "  FAIL: the self-heal assigns IS_BARE=false — a degraded re-probe then leaves it"
    echo "        false with GIT_ROOT on a real working tree, and cleanup-merged's non-bare"
    echo "        tail runs 'git reset --hard HEAD' there. Upgrade-only, like the init block."
    FAIL=$((FAIL + 1))
  else
    echo "  PASS: IS_BARE is never assigned false in the self-heal (upgrade-only)"; PASS=$((PASS + 1))
  fi
  # Anchor on the BARE `git rev-parse` form: the IS_BARE re-derivation below uses
  # `git -C "$common_dir" rev-parse …` and would otherwise satisfy this, which it did on
  # the first attempt — the mutation survived until the pattern excluded it.
  CASES=$((CASES + 1))
  if printf '%s\n' "$C22_BODY" | grep -cE >/dev/null '\$\(git rev-parse --is-bare-repository[^)]*\)"[[:space:]]*==[[:space:]]*"true"[[:space:]]*\]\]; then'; then
    echo "  PASS: a post-write re-probe gates the success claim"; PASS=$((PASS + 1))
  else
    echo "  FAIL: nothing re-probes before emitting branch=ok — atomic_git_config returns 0"
    echo "        on its no-write fast path, so ok would name an unmeasured outcome"
    FAIL=$((FAIL + 1))
  fi
fi

# CASE23-START
C23_COUNT_BEFORE=$((PASS + FAIL))
# ---------------------------------------------------------------------------------
echo "Case 23: [#14419] clean bare-in-.git with core.bare=false — unpinned refuses, pinned creates under SHARED_ROOT"
C23="$TMP/c23"
C23_OUTSIDE="$TMP/c23-outside"
mkdir -p "$C23_OUTSIDE"
printf 'SENTINEL-C23\n' > "$C23_OUTSIDE/sentinel.txt"
new_bare_in_dotgit "$C23"
git config --file "$C23/.git/config" core.bare false
add_worktree "$C23" "wt-start"
C23_WT="$C23/.worktrees/wt-start"
printf 'keep-linked-ignore\n' > "$C23_WT/.gitignore"
cp -p "$C23_WT/.gitignore" "$TMP/c23-wt-gitignore.before"

# Unpinned linked worktree must refuse nonzero before first write
set +e
C23_UNPIN_OUT="$(run_cli "$C23_WT" --yes create feat-unpinned main 2>&1)"
C23_UNPIN_RC=$?
set -e
CASES=$((CASES + 1))
if (( C23_UNPIN_RC != 0 )); then
  echo "  PASS: Case 23 unpinned linked worktree refuses create nonzero (rc=$C23_UNPIN_RC)"; PASS=$((PASS + 1))
else
  echo "  FAIL: Case 23 unpinned linked worktree allowed create without pin"
  printf '%s\n' "$C23_UNPIN_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi
CASES=$((CASES + 1))
if printf '%s' "$C23_UNPIN_OUT" | grep -cF >/dev/null 'SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=mainworktree-unpinned verb=create mode=refused' \
   && printf '%s' "$C23_UNPIN_OUT" | grep -cF >/dev/null 'Remedy:'; then
  echo "  PASS: Case 23 emits SOLEUR_WORKTREE_ROOT_UNRESOLVED mode=refused + stdout Remedy"; PASS=$((PASS + 1))
else
  echo "  FAIL: Case 23 missing expected unresolved marker or Remedy"
  printf '%s\n' "$C23_UNPIN_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi
CASES=$((CASES + 1))
if [[ ! -e "$C23_WT/.worktrees" && ! -e "$C23/.worktrees/feat-unpinned" ]] && cmp -s "$C23_WT/.gitignore" "$TMP/c23-wt-gitignore.before" && [[ "$(cat "$C23_OUTSIDE/sentinel.txt")" == "SENTINEL-C23" ]]; then
  echo "  PASS: Case 23 unpinned refusal wrote nothing and preserved sentinels"; PASS=$((PASS + 1))
else
  echo "  FAIL: Case 23 unpinned refusal mutated filesystem"; FAIL=$((FAIL + 1))
fi

# Pin soleur.mainworktree to $C23 — create from linked worktree succeeds under $C23/.worktrees
git config --file "$C23/.git/config" soleur.mainworktree "$C23"
set +e
C23_PIN_OUT="$(run_cli "$C23_WT" --yes create feat-from-linked main 2>&1)"
C23_PIN_RC=$?
set -e
CASES=$((CASES + 1)); assert_eq "0" "$C23_PIN_RC" "Case 23 pinned linked-worktree create exits 0"
CASES=$((CASES + 1))
if printf '%s' "$C23_PIN_OUT" | grep -cE >/dev/null 'SOLEUR_GIT_WORKTREE_VERIFY_FAILED|SOLEUR_WORKTREE_LEASE_ACQUIRE_FAILED'; then
  echo "  FAIL: Case 23 pinned create emitted verify/lease failure marker"
  printf '%s\n' "$C23_PIN_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
else
  echo "  PASS: Case 23 pinned create emitted zero verify/lease failure markers"; PASS=$((PASS + 1))
fi
CASES=$((CASES + 1))
if [[ -d "$C23/.worktrees/feat-from-linked" && ! -e "$C23_WT/.worktrees" ]] && porcelain_has_worktree "$C23" "$C23/.worktrees/feat-from-linked"; then
  echo "  PASS: Case 23 pinned create landed in SHARED_ROOT/.worktrees with zero nesting"; PASS=$((PASS + 1))
else
  echo "  FAIL: Case 23 pinned create nested or missing from porcelain"
  printf '%s\n' "$C23_PIN_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi
CASES=$((CASES + 1))
if cmp -s "$C23_WT/.gitignore" "$TMP/c23-wt-gitignore.before" && grep -qxF '.worktrees' "$C23/.gitignore"; then
  echo "  PASS: Case 23 linked .gitignore byte-identical and SHARED_ROOT/.gitignore updated"; PASS=$((PASS + 1))
else
  echo "  FAIL: Case 23 .gitignore ownership wrong"; FAIL=$((FAIL + 1))
fi
C23_ASSERTIONS=$((PASS + FAIL - C23_COUNT_BEFORE))
# CASE23-END

# ---------------------------------------------------------------------------------
echo "Case 24: [T-L1] Normal main clone + linked worktree + Concierge masked-config pin skip"
C24="$TMP/c24"
new_normal_clone "$C24"
set +e
C24_MAIN_OUT="$(run_cli "$C24" --yes create feat-first main 2>&1)"
C24_MAIN_RC=$?
set -e
CASES=$((CASES + 1)); assert_eq "0" "$C24_MAIN_RC" "T-L1 main clone create exits 0"
CASES=$((CASES + 1)); assert_eq "$C24" "$(git config --file "$C24/.git/config" --get soleur.mainworktree 2>/dev/null || echo __ABSENT__)" \
  "T-L1 main create auto-pins soleur.mainworktree in shared config"
CASES=$((CASES + 1))
if porcelain_has_worktree "$C24" "$C24/.worktrees/feat-first"; then
  echo "  PASS: T-L1 feat-first registered in porcelain -z"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L1 feat-first missing from porcelain -z"; FAIL=$((FAIL + 1))
fi

# Create sibling from inside linked worktree
printf 'linked-only\n' > "$C24/.worktrees/feat-first/.gitignore"
cp -p "$C24/.worktrees/feat-first/.gitignore" "$TMP/c24-linked-gi.before"
set +e
C24_LINK_OUT="$(run_cli "$C24/.worktrees/feat-first" --yes create feat-second main 2>&1)"
C24_LINK_RC=$?
set -e
CASES=$((CASES + 1)); assert_eq "0" "$C24_LINK_RC" "T-L1 linked-worktree create succeeds using pinned main checkout"
CASES=$((CASES + 1))
if [[ -d "$C24/.worktrees/feat-second" && ! -e "$C24/.worktrees/feat-first/.worktrees" ]] \
   && porcelain_has_worktree "$C24" "$C24/.worktrees/feat-second" \
   && cmp -s "$C24/.worktrees/feat-first/.gitignore" "$TMP/c24-linked-gi.before"; then
  echo "  PASS: T-L1 sibling landed in main/.worktrees, zero nesting, linked .gitignore untouched"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L1 linked create nested or dirtied linked .gitignore"
  printf '%s\n' "$C24_LINK_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi

# Concierge masked config (`ln -s /dev/null`) stays main-checkout (NOT genuine-bare), skips
# _pin_shared_mainworktree non-fatally, creates in $C24_MASK/.worktrees, and refuses unpinned linked WT.
C24_MASK="$TMP/c24-masked"
new_normal_clone "$C24_MASK"
rm -f "$C24_MASK/.git/config"
ln -s /dev/null "$C24_MASK/.git/config"
set +e
C24_MASK_STATE="$(run_sourced "$C24_MASK" 'echo "ROOT=$SHARED_ROOT KIND=$SHARED_ROOT_KIND BARE=$IS_BARE WT=$WORKTREE_DIR"; _pin_shared_mainworktree' 2>&1)"
C24_MASK_RC=$?
set -e
CASES=$((CASES + 1)); assert_eq "0" "$C24_MASK_RC" "T-L1 Concierge masked .git/config skips _pin_shared_mainworktree non-fatally"
CASES=$((CASES + 1))
if printf '%s' "$C24_MASK_STATE" | grep -cF >/dev/null "ROOT=$C24_MASK KIND=main-checkout BARE=false WT=$C24_MASK/.worktrees"; then
  echo "  PASS: T-L1 masked normal clone resolves as main-checkout (IS_BARE=false, NOT genuine-bare at .git)"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L1 masked normal clone misclassified"
  printf '%s\n' "$C24_MASK_STATE" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi
CASES=$((CASES + 1))
if printf '%s' "$C24_MASK_STATE" | grep -cE >/dev/null 'SOLEUR_GIT_CONFIG_TARGET_MASKED|SOLEUR_GIT_LOCK_TEMP_WEDGED'; then
  echo "  FAIL: T-L1 masked config pin skip emitted wedge marker"
  printf '%s\n' "$C24_MASK_STATE" | sed 's/^/    /'; FAIL=$((FAIL + 1))
else
  echo "  PASS: T-L1 masked config pin skip emitted zero wedge markers"; PASS=$((PASS + 1))
fi
set +e
C24_MASK_CREATE="$(run_cli "$C24_MASK" --yes create feat-masked main 2>&1)"
C24_MASK_CREATE_RC=$?
set -e
CASES=$((CASES + 1))
if (( C24_MASK_CREATE_RC == 0 )) && [[ -d "$C24_MASK/.worktrees/feat-masked" && ! -e "$C24_MASK/.git/.worktrees" ]]; then
  echo "  PASS: T-L1 masked normal clone create lands in repo/.worktrees (never .git/.worktrees)"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L1 masked normal clone create failed or landed in .git/.worktrees (rc=$C24_MASK_CREATE_RC)"
  printf '%s\n' "$C24_MASK_CREATE" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi
set +e
C24_MASK_LINK="$(run_cli "$C24_MASK/.worktrees/feat-masked" --yes create feat-masked2 main 2>&1)"
C24_MASK_LINK_RC=$?
set -e
CASES=$((CASES + 1))
if (( C24_MASK_LINK_RC != 0 )) && printf '%s' "$C24_MASK_LINK" | grep -cF >/dev/null 'SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=mainworktree-unpinned verb=create mode=refused' \
   && [[ ! -e "$C24_MASK/.git/.worktrees" ]]; then
  echo "  PASS: T-L1 linked worktree of masked normal clone fails closed with mainworktree-unpinned"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L1 linked worktree of masked normal clone bypassed unpinned refusal (rc=$C24_MASK_LINK_RC)"
  printf '%s\n' "$C24_MASK_LINK" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 25: [T-L3] Genuine bare repo skips .gitignore creation with explicit marker"
C25="$TMP/c25/repo.git"
mkdir -p "$TMP/c25"
new_genuine_bare "$C25"
set +e
C25_OUT="$(run_cli "$C25" --yes create feat-gen main 2>&1)"
C25_RC=$?
set -e
CASES=$((CASES + 1)); assert_eq "0" "$C25_RC" "T-L3 genuine bare create exits 0"
CASES=$((CASES + 1))
if printf '%s' "$C25_OUT" | grep -cF >/dev/null 'SOLEUR_WORKTREE_GITIGNORE_SKIPPED reason=genuine-bare-admin-dir' \
   && [[ ! -e "$C25/.gitignore" ]] && porcelain_has_worktree "$C25" "$C25/.worktrees/feat-gen"; then
  echo "  PASS: T-L3 genuine bare emitted GITIGNORE_SKIPPED, created no .gitignore, registered worktree"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L3 genuine bare .gitignore skip failed"
  printf '%s\n' "$C25_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 26: [T-L4] --separate-git-dir (ending /.git and non-/.git) before/after pinning + invalid pins"
C26="$TMP/c26"
mkdir -p "$C26/decoy" "$C26/real" "$C26/real2" "$C26/other-repo" "$C26/non-git"
printf 'SENTINEL-DECOY\n' > "$C26/decoy/sentinel.txt"
new_normal_clone "$C26/other-repo"
git init -q -b main --separate-git-dir "$C26/decoy/.git" "$C26/real" >/dev/null 2>&1
git -C "$C26/real" config user.email "test@test.local"
git -C "$C26/real" config user.name "Test"
git -C "$C26/real" config commit.gpgsign false
git -C "$C26/real" commit -q --allow-empty -m "init"
git -C "$C26/real" worktree add -q "$C26/real/.worktrees/wt-sep" -b wt-sep main >/dev/null 2>&1

# Before pinning: linked worktree refuses nonzero and does NOT touch decoy
set +e
C26_UNPIN_OUT="$(run_cli "$C26/real/.worktrees/wt-sep" --yes create feat-nope main 2>&1)"
C26_UNPIN_RC=$?
set -e
CASES=$((CASES + 1))
if (( C26_UNPIN_RC != 0 )) && printf '%s' "$C26_UNPIN_OUT" | grep -cF >/dev/null 'SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=mainworktree-unpinned verb=create mode=refused' \
   && [[ ! -e "$C26/decoy/.worktrees" && "$(cat "$C26/decoy/sentinel.txt")" == "SENTINEL-DECOY" ]]; then
  echo "  PASS: T-L4 unpinned separate-git-dir (/.git) linked worktree refuses without touching decoy"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L4 unpinned separate-git-dir (/.git) linked worktree leaked to decoy"
  printf '%s\n' "$C26_UNPIN_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi

# From main checkout $C26/real: create pins soleur.mainworktree and lands under $C26/real/.worktrees
set +e
C26_MAIN_OUT="$(run_cli "$C26/real" --yes create feat-real1 main 2>&1)"
C26_MAIN_RC=$?
set -e
CASES=$((CASES + 1)); assert_eq "0" "$C26_MAIN_RC" "T-L4 separate-git-dir (/.git) main checkout create exits 0"
CASES=$((CASES + 1))
if [[ -d "$C26/real/.worktrees/feat-real1" && ! -e "$C26/decoy/.worktrees" ]] \
   && [[ "$(git config --file "$C26/decoy/.git/config" --get soleur.mainworktree 2>/dev/null || true)" == "$C26/real" ]]; then
  echo "  PASS: T-L4 separate-git-dir main create pinned real checkout and landed under real/.worktrees"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L4 separate-git-dir main create targeted wrong root"
  printf '%s\n' "$C26_MAIN_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi

# From linked worktree after pinning: succeeds under $C26/real/.worktrees
set +e
C26_LINK_OUT="$(run_cli "$C26/real/.worktrees/wt-sep" --yes create feat-real2 main 2>&1)"
C26_LINK_RC=$?
set -e
CASES=$((CASES + 1)); assert_eq "0" "$C26_LINK_RC" "T-L4 pinned separate-git-dir linked create exits 0"
CASES=$((CASES + 1))
if [[ -d "$C26/real/.worktrees/feat-real2" && ! -e "$C26/decoy/.worktrees" ]]; then
  echo "  PASS: T-L4 pinned separate-git-dir linked create landed under real/.worktrees"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L4 pinned separate-git-dir linked create failed"; FAIL=$((FAIL + 1))
fi

# Invalid pins (unrelated repo, non-git dir, linked worktree itself, relative path, missing dir, CR/LF)
C26_BAD_FAILS=0
for bad_pin in "$C26/other-repo" "$C26/non-git" "$C26/real/.worktrees/wt-sep" "../real" "$C26/missing-dir" $'/tmp/bad\nline'; do
  git config --file "$C26/decoy/.git/config" soleur.mainworktree "$bad_pin"
  set +e
  _bp_out="$(run_cli "$C26/real/.worktrees/wt-sep" --yes create feat-badpin main 2>&1)"
  _bp_rc=$?
  set -e
  if (( _bp_rc == 0 )) || ! printf '%s' "$_bp_out" | grep -cF >/dev/null 'SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=mainworktree-pin-invalid verb=create mode=refused'; then
    echo "    BAD PIN NOT REFUSED: $bad_pin (rc=$_bp_rc)"
    C26_BAD_FAILS=$((C26_BAD_FAILS + 1))
  fi
done
CASES=$((CASES + 1)); assert_eq "0" "$C26_BAD_FAILS" "T-L4 all 6 invalid soleur.mainworktree pins refused with mainworktree-pin-invalid"

# Non-/.git separate-git-dir ($C26/admin-dir + $C26/real2)
git init -q -b main --separate-git-dir "$C26/admin-dir" "$C26/real2" >/dev/null 2>&1
printf 'SENTINEL-ADMIN\n' > "$C26/admin-dir/sentinel.txt"
git -C "$C26/real2" config user.email "test@test.local"
git -C "$C26/real2" config user.name "Test"
git -C "$C26/real2" config commit.gpgsign false
git -C "$C26/real2" commit -q --allow-empty -m "init"
git -C "$C26/real2" worktree add -q "$C26/real2/.worktrees/wt-sep2" -b wt-sep2 main >/dev/null 2>&1
set +e
C26_N2_UNPIN="$(run_cli "$C26/real2/.worktrees/wt-sep2" --yes create feat-n2 main 2>&1)"
C26_N2_UNPIN_RC=$?
set -e
CASES=$((CASES + 1))
if (( C26_N2_UNPIN_RC != 0 )) && printf '%s' "$C26_N2_UNPIN" | grep -cF >/dev/null 'reason=mainworktree-unpinned' \
   && [[ ! -e "$C26/admin-dir/.worktrees" && "$(cat "$C26/admin-dir/sentinel.txt")" == "SENTINEL-ADMIN" ]]; then
  echo "  PASS: T-L4 unpinned non-/.git separate-git-dir refuses and preserves admin-dir sentinel"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L4 unpinned non-/.git separate-git-dir did not refuse"; FAIL=$((FAIL + 1))
fi
git config --file "$C26/admin-dir/config" soleur.mainworktree "$C26/admin-dir"
set +e
C26_N2_ADMINPIN="$(run_cli "$C26/real2/.worktrees/wt-sep2" --yes create feat-n2b main 2>&1)"
C26_N2_ADMINPIN_RC=$?
set -e
CASES=$((CASES + 1))
if (( C26_N2_ADMINPIN_RC != 0 )) && printf '%s' "$C26_N2_ADMINPIN" | grep -cF >/dev/null 'reason=mainworktree-pin-invalid'; then
  echo "  PASS: T-L4 pin pointing at admin-dir itself refused with mainworktree-pin-invalid"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L4 pin pointing at admin-dir was not refused"; FAIL=$((FAIL + 1))
fi
git config --file "$C26/admin-dir/config" --unset soleur.mainworktree
set +e
C26_N2_MAIN_OUT="$(run_cli "$C26/real2" --yes create feat-n2-ok main 2>&1)"
C26_N2_MAIN_RC=$?
set -e
CASES=$((CASES + 1)); assert_eq "0" "$C26_N2_MAIN_RC" "T-L4 non-/.git separate-git-dir main create pins & succeeds"
set +e
C26_N2_LINK_OUT="$(run_cli "$C26/real2/.worktrees/wt-sep2" --yes create feat-n2-link main 2>&1)"
C26_N2_LINK_RC=$?
set -e
CASES=$((CASES + 1))
if (( C26_N2_LINK_RC == 0 )) && [[ -d "$C26/real2/.worktrees/feat-n2-link" && ! -e "$C26/admin-dir/.worktrees" ]]; then
  echo "  PASS: T-L4 pinned non-/.git separate-git-dir linked create lands under real2/.worktrees"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L4 pinned non-/.git separate-git-dir linked create failed"
  printf '%s\n' "$C26_N2_LINK_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi

echo "$PASS $FAIL $SKIPPED $CASES ${C23_ASSERTIONS:-0}" > "$TMP/early.tally"
) > "$TMP/early.out" 2>&1 &
EARLY_PID=$!

# ---------------------------------------------------------------------------------
echo "Case 27: [T-L5] Spaces, glob chars [a*b], and symlinked parent above S_phys"
C27_REAL="$TMP/c27-real/dir with [a*b] space/repo"
C27_LINK_PARENT="$TMP/c27-link-parent"
mkdir -p "$C27_REAL"
ln -s "$TMP/c27-real" "$C27_LINK_PARENT"
C27_VIA_LINK="$C27_LINK_PARENT/dir with [a*b] space/repo"
new_normal_clone "$C27_REAL"
printf 'FOO=bar\n' > "$C27_REAL/.env.local"
set +e
C27_CREATE_OUT="$(run_cli "$C27_VIA_LINK" --yes create feat-glob main 2>&1)"
C27_CREATE_RC=$?
set -e
CASES=$((CASES + 1)); assert_eq "0" "$C27_CREATE_RC" "T-L5 create under symlinked parent with spaces and [a*b] exits 0"
mkdir -p "$C27_REAL/.worktrees/feat-glob/sub/dir"
rm -f "$C27_REAL/.worktrees/feat-glob/.env.local"
set +e
C27_ENV_OUT="$(run_cli "$C27_VIA_LINK/.worktrees/feat-glob/sub/dir" --yes copy-env 2>&1)"
C27_ENV_RC=$?
set -e
CASES=$((CASES + 1))
if (( C27_ENV_RC == 0 )) && [[ -f "$C27_REAL/.worktrees/feat-glob/.env.local" ]]; then
  echo "  PASS: T-L5 copy-env from subdirectory inside [a*b] worktree succeeded"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L5 copy-env from subdirectory failed (rc=$C27_ENV_RC)"
  printf '%s\n' "$C27_ENV_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi
set +e
C27_LIST_OUT="$(run_cli "$C27_VIA_LINK/.worktrees/feat-glob" list 2>&1)"
C27_LIST_RC=$?
set -e
CASES=$((CASES + 1))
if (( C27_LIST_RC == 0 )) && printf '%s' "$C27_LIST_OUT" | grep -cF >/dev/null "$C27_REAL"; then
  echo "  PASS: T-L5 list canonicalized physical S_phys with spaces and [a*b]"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L5 list failed (rc=$C27_LIST_RC)"; FAIL=$((FAIL + 1))
fi
mkdir -p "$C27_REAL/.worktrees/orphan-[a*b]"
set +e
C27_ORPHAN_OUT="$(run_sourced "$C27_VIA_LINK" 'cleanup_orphan_worktree_dirs true' 2>&1)"
C27_ORPHAN_RC=$?
set -e
CASES=$((CASES + 1))
if (( C27_ORPHAN_RC == 0 )) && [[ ! -d "$C27_REAL/.worktrees/orphan-[a*b]" && -d "$C27_REAL/.worktrees/feat-glob" ]]; then
  echo "  PASS: T-L5 cleanup_orphan_worktree_dirs reaped [a*b] orphan while keeping registered worktree"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-L5 cleanup_orphan_worktree_dirs failed (rc=$C27_ORPHAN_RC)"
  printf '%s\n' "$C27_ORPHAN_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 28: [T-C1] Symlinked .worktrees root (live & dangling) refused across all mutation sites, outside sentinel intact"
C28="$TMP/c28"
C28_OUT="$TMP/c28-outside"
mkdir -p "$C28_OUT/feat-reenter"
printf 'SENTINEL-C28\n' > "$C28_OUT/sentinel.txt"
printf 'SENTINEL-C28-REENTER\n' > "$C28_OUT/feat-reenter/sentinel.txt"
new_normal_clone "$C28"
printf 'SECRET=1\n' > "$C28/.env.local"
ln -s "$C28_OUT" "$C28/.worktrees"
# Verify same-device sentinel
CASES=$((CASES + 1)); assert_eq "$(stat -c%d "$C28")" "$(stat -c%d "$C28_OUT")" "T-C1 outside sentinel is on the same filesystem device"

C28_FAILS=0
for _c28_cmd in \
  'YES_FLAG=true; create_worktree "feat-reenter" "main"' \
  'copy_env_files "$WORKTREE_DIR/feat-reenter"' \
  'verify_worktree_created "$WORKTREE_DIR/feat-reenter" "feat-reenter" "main"' \
  'YES_FLAG=true; cleanup_worktrees' \
  'cleanup_orphan_worktree_dirs true' \
  'cleanup_merged_worktrees'; do
  set +e
  _out="$(run_sourced "$C28" "$_c28_cmd" 2>&1)"
  _rc=$?
  set -e
  if (( _rc == 0 )) || ! printf '%s' "$_out" | grep -cF >/dev/null 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED' \
     || ! printf '%s' "$_out" | grep -cF >/dev/null 'No files were modified or deleted'; then
    echo "    T-C1 LIVE SYMLINK NOT REFUSED: $_c28_cmd (rc=$_rc)"
    printf '%s\n' "$_out" | head -n 5 | sed 's/^/      /'
    C28_FAILS=$((C28_FAILS + 1))
  fi
done
CASES=$((CASES + 1)); assert_eq "0" "$C28_FAILS" "T-C1 all 6 mutation surfaces refuse live symlinked .worktrees nonzero with CPO no-mutation line"
CASES=$((CASES + 1))
if [[ "$(cat "$C28_OUT/sentinel.txt")" == "SENTINEL-C28" && "$(cat "$C28_OUT/feat-reenter/sentinel.txt")" == "SENTINEL-C28-REENTER" ]]; then
  echo "  PASS: T-C1 same-device outside sentinels completely intact"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C1 outside sentinel was modified or deleted!"; FAIL=$((FAIL + 1))
fi

# Dangling .worktrees symlink
rm -f "$C28/.worktrees"
ln -s "$TMP/c28-does-not-exist" "$C28/.worktrees"
C28_DANG_FAILS=0
for _c28_dcmd in \
  'YES_FLAG=true; create_worktree "feat-d" "main"' \
  'cleanup_orphan_worktree_dirs true' \
  'cleanup_merged_worktrees'; do
  set +e
  _out="$(run_sourced "$C28" "$_c28_dcmd" 2>&1)"
  _rc=$?
  set -e
  if (( _rc == 0 )) || ! printf '%s' "$_out" | grep -cF >/dev/null 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=worktree-dir-symlink'; then
    echo "    T-C1 DANGLING SYMLINK NOT REFUSED: $_c28_dcmd (rc=$_rc)"
    C28_DANG_FAILS=$((C28_DANG_FAILS + 1))
  fi
done
CASES=$((CASES + 1)); assert_eq "0" "$C28_DANG_FAILS" "T-C1 dangling .worktrees symlink refused across create/orphan/merged"

# ---------------------------------------------------------------------------------
echo "Case 29: [T-C2] Symlinked candidate (live, trailing /, dangling, two-candidate batch) refused, sentinel intact"
C29="$TMP/c29"
C29_OUT="$TMP/c29-outside"
mkdir -p "$C29_OUT"
printf 'SENTINEL-C29\n' > "$C29_OUT/sentinel.txt"
new_normal_clone "$C29"
printf 'SECRET=2\n' > "$C29/.env.local"
mkdir -p "$C29/.worktrees"
ln -s "$C29_OUT" "$C29/.worktrees/wt-link"

C29_FAILS=0
for _c29_cmd in \
  'YES_FLAG=true; create_worktree "wt-link" "main"' \
  'copy_env_files "$WORKTREE_DIR/wt-link"' \
  'verify_worktree_created "$WORKTREE_DIR/wt-link" "wt-link" "main"' \
  'verify_worktree_created "$WORKTREE_DIR/wt-link/" "wt-link" "main"' \
  'YES_FLAG=true; cleanup_worktrees' \
  'cleanup_orphan_worktree_dirs true'; do
  set +e
  _out="$(run_sourced "$C29" "$_c29_cmd" 2>&1)"
  _rc=$?
  set -e
  if (( _rc == 0 )) || ! printf '%s' "$_out" | grep -cF >/dev/null 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED'; then
    echo "    T-C2 CANDIDATE SYMLINK NOT REFUSED: $_c29_cmd (rc=$_rc)"
    C29_FAILS=$((C29_FAILS + 1))
  fi
done
CASES=$((CASES + 1)); assert_eq "0" "$C29_FAILS" "T-C2 live symlinked candidate (incl. trailing /) refused across all surfaces"
CASES=$((CASES + 1)); assert_eq "SENTINEL-C29" "$(cat "$C29_OUT/sentinel.txt")" "T-C2 outside sentinel intact after live candidate symlink tests"

# Two-candidate batch (compliant first child + live symlink + dangling symlink):
# pre-scan must refuse BOTH symlinks before deleting a-good-orphan (so "No files were modified or deleted" holds).
mkdir -p "$C29/.worktrees/a-good-orphan"
ln -s "$TMP/c29-missing" "$C29/.worktrees/z-dangling"
set +e
C29_BATCH_OUT="$(run_sourced "$C29" 'cleanup_orphan_worktree_dirs true' 2>&1)"
C29_BATCH_RC=$?
set -e
C29_REFUSAL_COUNT="$(printf '%s\n' "$C29_BATCH_OUT" | grep -cF 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=candidate-symlink op=orphan-reap' || true)"
CASES=$((CASES + 1))
if (( C29_BATCH_RC != 0 && C29_REFUSAL_COUNT == 2 )) \
   && [[ -d "$C29/.worktrees/a-good-orphan" && "$(cat "$C29_OUT/sentinel.txt")" == "SENTINEL-C29" ]]; then
  echo "  PASS: T-C2 mixed batch refused both symlinks (count=2) before deleting a-good-orphan and preserved sentinel"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C2 mixed batch failed (rc=$C29_BATCH_RC count=$C29_REFUSAL_COUNT)"
  printf '%s\n' "$C29_BATCH_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi
# Isolate dangling symlink alone (remove wt-link) so dangling-symlink refusal is independently pinned
rm -f "$C29/.worktrees/wt-link"
set +e
C29_DANG_ONLY="$(run_sourced "$C29" 'cleanup_orphan_worktree_dirs true' 2>&1)"
C29_DANG_ONLY_RC=$?
set -e
CASES=$((CASES + 1))
if (( C29_DANG_ONLY_RC != 0 )) && printf '%s' "$C29_DANG_ONLY" | grep -cF >/dev/null 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=candidate-symlink op=orphan-reap' \
   && [[ -d "$C29/.worktrees/a-good-orphan" ]]; then
  echo "  PASS: T-C2 isolated dangling child symlink refused nonzero before any deletion"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C2 isolated dangling child symlink was not refused (rc=$C29_DANG_ONLY_RC)"; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 30: [T-C3] Mountpoint at .worktrees or candidate refused via deterministic stat bind-mount shim"
C30="$TMP/c30"
C30_SHIM="$TMP/c30-shim"
mkdir -p "$C30_SHIM"
new_normal_clone "$C30"
mkdir -p "$C30/.worktrees/wt-bind"
printf 'SENTINEL-C30-ROOT\n' > "$C30/.worktrees/sentinel.txt"
printf 'SENTINEL-C30-CHILD\n' > "$C30/.worktrees/wt-bind/sentinel.txt"
REAL_STAT="$(command -v stat)"
cat > "$C30_SHIM/stat" <<STATSHIM
#!/usr/bin/env bash
if [[ "\${1:-}" == "-c%m" ]]; then
  target="\${*: -1}"
  if [[ -n "\${SOLEUR_TEST_FAKE_MOUNT:-}" && "\$target" == "\$SOLEUR_TEST_FAKE_MOUNT" ]]; then
    printf '%s\n' "\$target"
    exit 0
  fi
fi
exec "$REAL_STAT" "\$@"
STATSHIM
chmod +x "$C30_SHIM/stat"

# Fake bind-mount on .worktrees itself
C30_MNT_ROOT_FAILS=0
for _c30_cmd in 'YES_FLAG=true; create_worktree "feat-m" "main"' 'cleanup_orphan_worktree_dirs true' 'YES_FLAG=true; cleanup_worktrees'; do
  set +e
  _out="$(PATH="$C30_SHIM:$PATH" SOLEUR_TEST_FAKE_MOUNT="$C30/.worktrees" run_sourced "$C30" "$_c30_cmd" 2>&1)"
  _rc=$?
  set -e
  if (( _rc == 0 )) || ! printf '%s' "$_out" | grep -cF >/dev/null 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=worktree-dir-mountpoint'; then
    echo "    T-C3 MOUNTPOINT .worktrees NOT REFUSED: $_c30_cmd (rc=$_rc)"
    C30_MNT_ROOT_FAILS=$((C30_MNT_ROOT_FAILS + 1))
  fi
done
CASES=$((CASES + 1)); assert_eq "0" "$C30_MNT_ROOT_FAILS" "T-C3 mountpoint .worktrees refused across create/orphan/cleanup"

# Fake bind-mount on child candidate .worktrees/wt-bind
C30_MNT_CHILD_FAILS=0
for _c30_cmd in 'cleanup_orphan_worktree_dirs true' 'verify_worktree_created "$WORKTREE_DIR/wt-bind" "wt-bind" "main"'; do
  set +e
  _out="$(PATH="$C30_SHIM:$PATH" SOLEUR_TEST_FAKE_MOUNT="$C30/.worktrees/wt-bind" run_sourced "$C30" "$_c30_cmd" 2>&1)"
  _rc=$?
  set -e
  if (( _rc == 0 )) || ! printf '%s' "$_out" | grep -cF >/dev/null 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=candidate-mountpoint'; then
    echo "    T-C3 MOUNTPOINT CHILD NOT REFUSED: $_c30_cmd (rc=$_rc)"
    C30_MNT_CHILD_FAILS=$((C30_MNT_CHILD_FAILS + 1))
  fi
done
CASES=$((CASES + 1)); assert_eq "0" "$C30_MNT_CHILD_FAILS" "T-C3 mountpoint candidate refused across orphan-reap and verify-cleanup"
CASES=$((CASES + 1))
if [[ "$(cat "$C30/.worktrees/sentinel.txt")" == "SENTINEL-C30-ROOT" && "$(cat "$C30/.worktrees/wt-bind/sentinel.txt")" == "SENTINEL-C30-CHILD" ]]; then
  echo "  PASS: T-C3 mountpoint sentinels intact"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C3 mountpoint sentinel modified or deleted"; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 31: [T-C4] worktrees-evil prefix-sibling & out-of-root target refused, sentinels intact"
C31="$TMP/c31"
C31_ORIGIN="$TMP/c31-origin.git"
C31_OUT="$TMP/c31-outside"
mkdir -p "$C31_OUT/victim"
printf 'SENTINEL-OUT\n' > "$C31_OUT/victim/sentinel.txt"
git clone -q --bare "$SEED" "$C31_ORIGIN" >/dev/null 2>&1
git clone -q "$C31_ORIGIN" "$C31" >/dev/null 2>&1
git -C "$C31" config user.email "test@test.local"
git -C "$C31" config user.name "Test"
git -C "$C31" config commit.gpgsign false
mkdir -p "$C31/.worktrees" "$C31/.worktrees-evil/victim"
printf 'SENTINEL-EVIL\n' > "$C31/.worktrees-evil/victim/sentinel.txt"

# verify_worktree_created on .worktrees-evil and $C31_OUT/victim
set +e
C31_V1="$(run_sourced "$C31" "verify_worktree_created '$C31/.worktrees-evil/victim' 'feat-evil' 'main'" 2>&1)"; C31_V1_RC=$?
C31_V2="$(run_sourced "$C31" "verify_worktree_created '$C31_OUT/victim' 'feat-out' 'main'" 2>&1)"; C31_V2_RC=$?
# cleanup_orphan_worktree_dirs with tampered WORKTREE_DIR=$C31/.worktrees-evil
C31_O1="$(run_sourced "$C31" "WORKTREE_DIR='$C31/.worktrees-evil'; cleanup_orphan_worktree_dirs true" 2>&1)"; C31_O1_RC=$?
set -e
CASES=$((CASES + 1))
if (( C31_V1_RC != 0 && C31_V2_RC != 0 && C31_O1_RC != 0 )) \
   && printf '%s' "$C31_V1" | grep -cF >/dev/null 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED' \
   && printf '%s' "$C31_V2" | grep -cF >/dev/null 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED' \
   && printf '%s' "$C31_O1" | grep -cF >/dev/null 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=worktree-dir-mismatch'; then
  echo "  PASS: T-C4 worktrees-evil and outside targets refused by verify and orphan-reap"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C4 prefix-sibling or outside target not refused (rc=$C31_V1_RC/$C31_V2_RC/$C31_O1_RC)"; FAIL=$((FAIL + 1))
fi

# cleanup_merged_worktrees with a registered CLEAN merged worktree OUTSIDE .worktrees
# Backdate the commit >10min so the recent-commit safety window does not skip it, and put
# sentinel.txt in .git/info/exclude so `git status --porcelain` reads clean and reap reaches containment.
# Run once to pass the one-time arming hold dry-pass, then run armed so the real reap path exercises containment.
GIT_AUTHOR_DATE="2020-01-01T00:00:00Z" GIT_COMMITTER_DATE="2020-01-01T00:00:00Z" \
  git -C "$C31" commit -q --allow-empty -m "old-base"
git -C "$C31" push -q origin main >/dev/null 2>&1
printf 'sentinel.txt\n' >> "$C31/.git/info/exclude"
git -C "$C31" worktree add -q "$C31_OUT/merged-outside" -b feat-merged-out main >/dev/null 2>&1
printf 'SENTINEL-MERGED-OUT\n' > "$C31_OUT/merged-outside/sentinel.txt"
set +e
run_sourced "$C31" 'cleanup_claude_tmp() { :; }; cleanup_runaway_processes() { :; }; cleanup_merged_worktrees' >/dev/null 2>&1 || true
C31_M1="$(run_sourced "$C31" 'cleanup_claude_tmp() { :; }; cleanup_runaway_processes() { :; }; cleanup_merged_worktrees' 2>&1)"
C31_M1_RC=$?
set -e
CASES=$((CASES + 1))
if (( C31_M1_RC != 0 )) && printf '%s' "$C31_M1" | grep -cF >/dev/null 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED' \
   && [[ "$(cat "$C31_OUT/merged-outside/sentinel.txt")" == "SENTINEL-MERGED-OUT" ]] \
   && [[ "$(cat "$C31/.worktrees-evil/victim/sentinel.txt")" == "SENTINEL-EVIL" ]] \
   && [[ "$(cat "$C31_OUT/victim/sentinel.txt")" == "SENTINEL-OUT" ]]; then
  echo "  PASS: T-C4 cleanup_merged_worktrees refuses outside merged worktree and preserves all sentinels"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C4 cleanup_merged_worktrees failed to refuse or touched outside sentinel (rc=$C31_M1_RC)"
  printf '%s\n' "$C31_M1" | head -n 10 | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 32: [T-C5] Post-init swap caught by pre-mutation revalidation, sentinel intact"
C32="$TMP/c32"
C32_OUT="$TMP/c32-outside"
mkdir -p "$C32_OUT/victim"
printf 'SENTINEL-C32\n' > "$C32_OUT/victim/sentinel.txt"
new_normal_clone "$C32"
mkdir -p "$C32/.worktrees"
# Source while .worktrees is a real directory, then swap to symlink BEFORE calling mutations
set +e
C32_SWAP_OUT="$(run_sourced "$C32" "
  rmdir '$C32/.worktrees'
  ln -s '$C32_OUT' '$C32/.worktrees'
  rc_o=0; cleanup_orphan_worktree_dirs true || rc_o=\$?
  rc_c=0; YES_FLAG=true; cleanup_worktrees || rc_c=\$?
  rc_k=0; (YES_FLAG=true; create_worktree 'feat-swapped' 'main') || rc_k=\$?
  echo \"RCS=\$rc_o:\$rc_c:\$rc_k\"
" 2>&1)"
set -e
C32_RCS="$(printf '%s\n' "$C32_SWAP_OUT" | grep -oP '(?<=^RCS=).*' || true)"
CASES=$((CASES + 1))
if [[ "$C32_RCS" == "1:1:1" ]] && [[ "$(cat "$C32_OUT/victim/sentinel.txt")" == "SENTINEL-C32" ]]; then
  echo "  PASS: T-C5 post-init swap refused by pre-mutation revalidation (1:1:1), sentinel intact"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C5 post-init swap not caught (RCS=$C32_RCS)"
  printf '%s\n' "$C32_SWAP_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 33: [T-C6] Symlinked .gitignore, live/dangling .env, and .env.backup refused"
C33="$TMP/c33"
C33_OUT="$TMP/c33-outside"
mkdir -p "$C33_OUT"
printf 'SENTINEL-GI\n' > "$C33_OUT/gi-sentinel.txt"
printf 'SENTINEL-ENV\n' > "$C33_OUT/env-sentinel.txt"
new_normal_clone "$C33"
printf 'SECRET=3\n' > "$C33/.env.local"
ln -s "$C33_OUT/gi-sentinel.txt" "$C33/.gitignore"
set +e
C33_GI_OUT="$(run_sourced "$C33" 'ensure_gitignore' 2>&1)"
C33_GI_RC=$?
set -e
CASES=$((CASES + 1))
if (( C33_GI_RC != 0 )) && printf '%s' "$C33_GI_OUT" | grep -cF >/dev/null 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED reason=gitignore-not-regular-child op=ensure-gitignore' \
   && [[ "$(cat "$C33_OUT/gi-sentinel.txt")" == "SENTINEL-GI" ]]; then
  echo "  PASS: T-C6 symlinked .gitignore refused and sentinel byte-identical"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C6 symlinked .gitignore not refused (rc=$C33_GI_RC)"; FAIL=$((FAIL + 1))
fi
rm -f "$C33/.gitignore"
add_worktree "$C33" "wt-env"
# Live symlink dest .env.local
ln -s "$C33_OUT/env-sentinel.txt" "$C33/.worktrees/wt-env/.env.local"
set +e
C33_E1="$(run_sourced "$C33" "copy_env_files '$C33/.worktrees/wt-env'" 2>&1)"; C33_E1_RC=$?
set -e
# Dangling symlink dest .env.local
rm -f "$C33/.worktrees/wt-env/.env.local"
ln -s "$C33_OUT/dangling-target" "$C33/.worktrees/wt-env/.env.local"
set +e
C33_E2="$(run_sourced "$C33" "copy_env_files '$C33/.worktrees/wt-env'" 2>&1)"; C33_E2_RC=$?
set -e
# Symlink .env.local.backup
rm -f "$C33/.worktrees/wt-env/.env.local"
printf 'OLD=1\n' > "$C33/.worktrees/wt-env/.env.local"
ln -s "$C33_OUT/env-sentinel.txt" "$C33/.worktrees/wt-env/.env.local.backup"
set +e
C33_E3="$(run_sourced "$C33" "copy_env_files '$C33/.worktrees/wt-env'" 2>&1)"; C33_E3_RC=$?
set -e
CASES=$((CASES + 1))
if (( C33_E1_RC != 0 && C33_E2_RC != 0 && C33_E3_RC != 0 )) \
   && printf '%s' "$C33_E1" | grep -cF >/dev/null 'reason=env-symlink-or-nonregular' \
   && printf '%s' "$C33_E2" | grep -cF >/dev/null 'reason=env-symlink-or-nonregular' \
   && printf '%s' "$C33_E3" | grep -cF >/dev/null 'reason=env-symlink-or-nonregular' \
   && [[ "$(cat "$C33_OUT/env-sentinel.txt")" == "SENTINEL-ENV" && ! -e "$C33_OUT/dangling-target" ]]; then
  echo "  PASS: T-C6 live/dangling .env and .env.backup symlinks all refused with sentinels intact"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C6 symlinked .env/.env.backup not refused (rc=$C33_E1_RC/$C33_E2_RC/$C33_E3_RC)"; FAIL=$((FAIL + 1))
fi
# Plain non-symlink .env/ directory in SHARED_ROOT is skipped cleanly (never falsely aborts create/copy-env)
rm -f "$C33/.worktrees/wt-env/.env.local" "$C33/.worktrees/wt-env/.env.local.backup"
mkdir -p "$C33/.env"
set +e
C33_ENVDIR_OUT="$(run_sourced "$C33" "copy_env_files '$C33/.worktrees/wt-env'" 2>&1)"
C33_ENVDIR_RC=$?
set -e
CASES=$((CASES + 1))
if (( C33_ENVDIR_RC == 0 )) && [[ -f "$C33/.worktrees/wt-env/.env.local" ]]; then
  echo "  PASS: T-C6 plain non-symlink .env/ directory skipped cleanly while copying regular .env.local"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C6 plain .env/ directory falsely aborted copy_env_files (rc=$C33_ENVDIR_RC)"
  printf '%s\n' "$C33_ENVDIR_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 34: [T-C7] switch_worktree traversal guard, leading-dash branch/from refusal, CR/LF create refusal, legacy nested switch"
C34="$TMP/c34"
new_normal_clone "$C34"
mkdir -p "$C34/.worktrees/ci/legacy"
set +e
C34_SW_BAD="$(run_cli "$C34" switch '../../../etc' 2>&1)"; C34_SW_BAD_RC=$?
C34_DASH1="$(run_cli "$C34" --yes create -flag main 2>&1)"; C34_DASH1_RC=$?
C34_DASH2="$(run_cli "$C34" --yes feature -flag main 2>&1)"; C34_DASH2_RC=$?
C34_FROM_DASH="$(run_cli "$C34" --yes create feat-ok --upload-pack=evil 2>&1)"; C34_FROM_DASH_RC=$?
C34_SW_OK="$(run_sourced "$C34" 'switch_worktree "ci/legacy" >/dev/null 2>&1 && pwd -P' 2>&1)"; C34_SW_OK_RC=$?
set -e
CASES=$((CASES + 1))
if (( C34_SW_BAD_RC != 0 )) && printf '%s' "$C34_SW_BAD" | grep -cF >/dev/null 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED'; then
  echo "  PASS: T-C7 switch ../../../etc refused with CONTAINMENT_REFUSED"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C7 switch traversal was not refused (rc=$C34_SW_BAD_RC)"; FAIL=$((FAIL + 1))
fi
CASES=$((CASES + 1))
if (( C34_DASH1_RC != 0 && C34_DASH2_RC != 0 )) \
   && grep -qF "cannot start with '-'" <<<"$C34_DASH1" \
   && grep -qF "cannot start with '-'" <<<"$C34_DASH2"; then
  echo "  PASS: T-C7 leading-dash branch/feature names refused with explicit guard message"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C7 leading-dash branch names not refused by guard (rc=$C34_DASH1_RC/$C34_DASH2_RC)"; FAIL=$((FAIL + 1))
fi
CASES=$((CASES + 1))
if (( C34_FROM_DASH_RC != 0 )) && grep -qF 'Base branch name is invalid' <<<"$C34_FROM_DASH"; then
  echo "  PASS: T-C7 leading-dash from_branch (--upload-pack=evil) refused before git fetch"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C7 leading-dash from_branch not refused (rc=$C34_FROM_DASH_RC)"; FAIL=$((FAIL + 1))
fi
# CR/LF branch name refused before first write on a fresh repo without .worktrees/
C34_CRLF="$TMP/c34-crlf"
new_normal_clone "$C34_CRLF"
set +e
C34_CRLF_OUT="$(run_cli "$C34_CRLF" --yes create $'bad\nSOLEUR_FAKE=1' main 2>&1)"
C34_CRLF_RC=$?
set -e
CASES=$((CASES + 1))
if (( C34_CRLF_RC != 0 )) && grep -qF 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED' <<<"$C34_CRLF_OUT" \
   && [[ ! -e "$C34_CRLF/.worktrees" && ! -e "$C34_CRLF/.gitignore" ]]; then
  echo "  PASS: T-C7 CR/LF branch name refused by containment before creating .worktrees or .gitignore"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C7 CR/LF branch name bypassed creatable containment (rc=$C34_CRLF_RC)"
  printf '%s\n' "$C34_CRLF_OUT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi
CASES=$((CASES + 1))
if (( C34_SW_OK_RC == 0 )) && printf '%s' "$C34_SW_OK" | grep -cF >/dev/null "$C34/.worktrees/ci/legacy"; then
  echo "  PASS: T-C7 legitimate legacy-nested switch ci/legacy still succeeds"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-C7 legitimate legacy-nested switch failed (rc=$C34_SW_OK_RC)"; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 35: [T-D1] Stubbed failed/empty/relative/CR-LF/non-dir Git queries fail closed before first write"
C35="$TMP/c35"
C35_SHIM="$TMP/c35-shim"
C35_CR_DIR="$TMP/c35-real-"$'\r'"-dir"
mkdir -p "$C35_SHIM" "$C35_CR_DIR"
new_normal_clone "$C35"
REAL_GIT="$(command -v git)"
cat > "$C35_SHIM/git" <<GITSHIM
#!/usr/bin/env bash
if [[ "\$*" == *"--git-common-dir"* ]]; then
  case "\${SOLEUR_GIT_FAULT:-}" in
    fail) exit 128 ;;
    empty) exit 0 ;;
    relative) printf '.git\n'; exit 0 ;;
    crlf) printf '%s\n' "$C35_CR_DIR"; exit 0 ;;
    nodir) printf '/tmp/definitely-missing-dir-14419\n'; exit 0 ;;
  esac
fi
if [[ "\$*" == *"worktree list --porcelain -z"* && "\${SOLEUR_GIT_FAULT:-}" == "porcelain-fail" ]]; then
  exit 128
fi
exec "$REAL_GIT" "\$@"
GITSHIM
chmod +x "$C35_SHIM/git"

C35_FAILS=0
for fault in fail empty relative crlf nodir porcelain-fail; do
  set +e
  _out="$(PATH="$C35_SHIM:$PATH" SOLEUR_GIT_FAULT="$fault" run_cli "$C35" --yes create "feat-$fault" main 2>&1)"
  _rc=$?
  set -e
  if (( _rc == 0 )) || ! printf '%s' "$_out" | grep -cF >/dev/null 'SOLEUR_WORKTREE_ROOT_UNRESOLVED' \
     || ! printf '%s' "$_out" | grep -cF >/dev/null 'mode=refused' || [[ -e "$C35/.worktrees" ]]; then
    echo "    T-D1 FAULT NOT REFUSED CLEANLY: $fault (rc=$_rc)"
    printf '%s\n' "$_out" | head -n 5 | sed 's/^/      /'
    C35_FAILS=$((C35_FAILS + 1))
  fi
done
CASES=$((CASES + 1)); assert_eq "0" "$C35_FAILS" "T-D1 all 6 Git discovery faults refuse nonzero before first write with mode=refused"

# ---------------------------------------------------------------------------------
echo "Case 36: [T-D2] Degraded-mode approved read-only verbs, global-flag ordering, hostile newline verb"
C36="$TMP/c36"
new_normal_clone "$C36"
add_worktree "$C36" "wt-deg"
C36_WT="$C36/.worktrees/wt-deg"

# Approved read-only verbs (including global-flag prefixes & empty args -> verb=list)
C36_RO_FAILS=0
for spec in \
  "list|list" \
  "ls|ls" \
  "help|help" \
  "space-report|space-report" \
  "|list" \
  "--yes list|list" \
  "--no-install space-report|space-report"; do
  _args="${spec%%|*}"
  _exp_v="${spec#*|}"
  set +e
  if [[ -z "$_args" ]]; then
    _out="$(run_cli "$C36_WT" 2>&1)"
  else
    # shellcheck disable=SC2086
    _out="$(run_cli "$C36_WT" $_args 2>&1)"
  fi
  _rc=$?
  set -e
  if (( _rc != 0 )) || ! printf '%s' "$_out" | grep -cF >/dev/null "SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=mainworktree-unpinned verb=$_exp_v mode=degraded"; then
    echo "    T-D2 DEGRADED RO FAILED: args='$_args' expected_verb='$_exp_v' (rc=$_rc)"
    printf '%s\n' "$_out" | head -n 5 | sed 's/^/      /'
    C36_RO_FAILS=$((C36_RO_FAILS + 1))
  fi
  if [[ "$_exp_v" == "list" || "$_exp_v" == "ls" ]]; then
    if printf '%s' "$_out" | grep -cE >/dev/null 'Main repository:|Bare root'; then
      echo "    T-D2 DEGRADED LIST CLAIMED MAIN/BARE ROOT: args='$_args'"
      C36_RO_FAILS=$((C36_RO_FAILS + 1))
    fi
  fi
done
CASES=$((CASES + 1)); assert_eq "0" "$C36_RO_FAILS" "T-D2 all 7 degraded read-only invocations succeed in mode=degraded without Main/Bare claim"

# Hostile newline-bearing verb must sanitize into single-line marker (zero forged marker lines)
set +e
C36_HOSTILE="$(run_cli "$C36_WT" $'bad\nSOLEUR_FORGED=1' 2>&1)"
C36_HOSTILE_RC=$?
set -e
CASES=$((CASES + 1))
if (( C36_HOSTILE_RC != 0 )) \
   && ! grep -qE '^SOLEUR_FORGED=' <<<"$C36_HOSTILE" \
   && grep -qF 'SOLEUR_WORKTREE_ROOT_UNRESOLVED reason=mainworktree-unpinned verb=bad_SOLEUR_FORGED_1 mode=refused' <<<"$C36_HOSTILE"; then
  echo "  PASS: T-D2 hostile newline verb sanitized to single-line marker with zero forged lines"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-D2 hostile newline verb was not sanitized cleanly (rc=$C36_HOSTILE_RC)"
  printf '%s\n' "$C36_HOSTILE" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi

# ---------------------------------------------------------------------------------
echo "Case 37: [T-O1] list_worktrees ownership with and without .worktrees/ existing"
C37="$TMP/c37"
new_normal_clone "$C37"
git -C "$C37" worktree add -q "$TMP/c37-ext-wt" -b feat-x main >/dev/null 2>&1
git config --file "$C37/.git/config" soleur.mainworktree "$C37"
# Without $C37/.worktrees existing:
set +e
C37_NO_WT="$(run_cli "$TMP/c37-ext-wt" list 2>&1)"
C37_NO_WT_RC=$?
set -e
CASES=$((CASES + 1))
if (( C37_NO_WT_RC == 0 )) \
   && grep -qF "Main repository:" <<<"$C37_NO_WT" \
   && grep -qF "Branch: main" <<<"$C37_NO_WT" \
   && grep -qF "Path: $C37" <<<"$C37_NO_WT" \
   && grep -qF "Current worktree:" <<<"$C37_NO_WT" \
   && grep -qF "Branch: feat-x" <<<"$C37_NO_WT" \
   && grep -qF "Path: $TMP/c37-ext-wt" <<<"$C37_NO_WT"; then
  echo "  PASS: T-O1 list prints Main repository + Current worktree even when .worktrees/ does not exist"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-O1 list without .worktrees/ missing Main or Current block (rc=$C37_NO_WT_RC)"
  printf '%s\n' "$C37_NO_WT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi
# With $C37/.worktrees existing:
mkdir -p "$C37/.worktrees"
git -C "$C37" worktree add -q "$C37/.worktrees/feat-y" -b feat-y main >/dev/null 2>&1
set +e
C37_WITH_WT="$(run_cli "$C37/.worktrees/feat-y" list 2>&1)"
C37_WITH_WT_RC=$?
set -e
CASES=$((CASES + 1))
if (( C37_WITH_WT_RC == 0 )) \
   && grep -qF "Branch: main" <<<"$C37_WITH_WT" \
   && grep -qF "Path: $C37" <<<"$C37_WITH_WT" \
   && grep -qF "Current worktree:" <<<"$C37_WITH_WT" \
   && grep -qF "Branch: feat-y" <<<"$C37_WITH_WT" \
   && grep -qF "(current)" <<<"$C37_WITH_WT"; then
  echo "  PASS: T-O1 list with .worktrees/ labels Main, Current, and (current) accurately"; PASS=$((PASS + 1))
else
  echo "  FAIL: T-O1 list with .worktrees/ mislabeled ownership (rc=$C37_WITH_WT_RC)"
  printf '%s\n' "$C37_WITH_WT" | sed 's/^/    /'; FAIL=$((FAIL + 1))
fi

# The join: cases 1-26 are printed and counted here.
early_rc=0; wait "$EARLY_PID" || early_rc=$?
EARLY_PID=""
cat "$TMP/early.out"
early_tally="$(cat "$TMP/early.tally" 2>/dev/null || true)"
if (( early_rc != 0 )) || [[ ! "$early_tally" =~ ^([0-9]+)\ ([0-9]+)\ ([0-9]+)\ ([0-9]+)\ ([0-9]+)$ ]]; then
  printf '\n[FATAL] cases 1-26 did not run to their end (rc=%s, tally "%s").\n' "$early_rc" "$early_tally" >&2
  exit 1
fi
PASS=$((PASS + BASH_REMATCH[1])); FAIL=$((FAIL + BASH_REMATCH[2])); SKIPPED=$((SKIPPED + BASH_REMATCH[3]))
CASES=$((CASES + BASH_REMATCH[4])); C23_ASSERTIONS="${BASH_REMATCH[5]}"

# CASE38-START
# ---------------------------------------------------------------------------------
echo "Case 38: [T-M1] Automated mutation verification (Case 23 deletion + all resolver/containment guards)"
C38_MUT="$TMP/c38-mut"
mkdir -p "$C38_MUT"
THIS_SUITE="$TEST_SUITE_FILE"

# M1: Deleting Case 23 drives the exact anti-vacuity floor RED (while unmutated baseline passes)
C38_SELF_ASSERTIONS=7
C38_ORIG_FLOOR="$(grep -oP '^MIN_ASSERTIONS=\K[0-9]+' "$THIS_SUITE" || true)"
C38_INNER_FLOOR=$((C38_ORIG_FLOOR - C38_SELF_ASSERTIONS))
C38_ORIG_TEST_DIR="$(dirname -- "$THIS_SUITE")"
# The cases above ARE the base suite, already run by this process: reuse their count instead of
# running the whole file twice more. The real ending (floor, accounting check, print_results) runs whole,
# so a floor that is wrapped, skipped or moved after print_results goes red here.
C38_BASE_TOTAL=$((PASS + FAIL)); C38_BASE_FAIL=$FAIL
_c38_floor() { # <total> -- run everything after CASE38-END at <total> assertions
  { printf 'set -euo pipefail\nsource "%s/test-helpers.sh"\nPASS=%s FAIL=0 CASES=%s\n' "$C38_ORIG_TEST_DIR" "$1" "$1"
    sed '1,/^# CASE38-END$/d' "$THIS_SUITE" | sed "s/^MIN_ASSERTIONS=.*/MIN_ASSERTIONS=${C38_INNER_FLOOR}/"
  } > "$C38_MUT/floor.sh"
  bash "$C38_MUT/floor.sh" 2>&1
}
set +e
M1_BASE_OUT="$(_c38_floor "$C38_BASE_TOTAL")"; M1_BASE_RC=$?
M1_DEL_OUT="$(_c38_floor "$((C38_BASE_TOTAL - ${C23_ASSERTIONS:-0}))")"; M1_DEL_RC=$?
set -e
CASES=$((CASES + 1))
if (( C38_BASE_FAIL == 0 && C38_BASE_TOTAL == C38_INNER_FLOOR && ${C23_ASSERTIONS:-0} > 0 && M1_BASE_RC == 0 && M1_DEL_RC != 0 )) && printf '%s' "$M1_DEL_OUT" | grep -cF >/dev/null 'anti-vacuity floor'; then
  echo "  PASS: M1 deleting Case 23 trips exact anti-vacuity floor (base_rc=0, del_rc=$M1_DEL_RC)"; PASS=$((PASS + 1))
else
  echo "  FAIL: M1 Case 23 deletion did not trip floor (base_rc=$M1_BASE_RC, del_rc=$M1_DEL_RC, total=$C38_BASE_TOTAL inner=$C38_INNER_FLOOR c23=${C23_ASSERTIONS:-unset} base_fail=$C38_BASE_FAIL)"; FAIL=$((FAIL + 1))
  printf '    base tail: %s\n    del tail: %s\n' "$(printf '%s' "$M1_BASE_OUT" | tail -n 5)" "$(printf '%s' "$M1_DEL_OUT" | tail -n 5)"
fi

# M2: Restoring 5dd8c2c */.git suffix-strip fallback makes real CLI `create` leak into decoy/.worktrees
C38_M2="$TMP/c38-m2"
mkdir -p "$C38_M2/decoy" "$C38_M2/real"
git init -q -b main --separate-git-dir "$C38_M2/decoy/.git" "$C38_M2/real" >/dev/null 2>&1
git -C "$C38_M2/real" config user.email "test@test.local"
git -C "$C38_M2/real" config user.name "Test"
git -C "$C38_M2/real" config commit.gpgsign false
git -C "$C38_M2/real" commit -q --allow-empty -m "init"
git -C "$C38_M2/real" worktree add -q "$C38_M2/real/.worktrees/wt-m2" -b wt-m2 main >/dev/null 2>&1
perl -0777 -pe 's/SHARED_ROOT_REASON="mainworktree-unpinned"/SHARED_ROOT="\${common_phys%\/.git}"; SHARED_ROOT_KIND="main-checkout"; SHARED_ROOT_STATE="resolved"; WORKTREE_DIR="\$SHARED_ROOT\/.worktrees"/' \
  "$SCRIPT" > "$C38_MUT/wm-m2.sh"
CASES=$((CASES + 1))
if ! cmp -s "$SCRIPT" "$C38_MUT/wm-m2.sh"; then
  set +e
  M2_OUT="$(cd "$C38_M2/real/.worktrees/wt-m2" && bash "$C38_MUT/wm-m2.sh" --yes create feat-m2 main 2>&1)"
  M2_RC=$?
  set -e
  if (( M2_RC == 0 )) && [[ -d "$C38_M2/decoy/.worktrees/feat-m2" ]]; then
    echo "  PASS: M2 restoring 5dd8c2c suffix-strip leaks real CLI create into decoy/.worktrees (proving T-L4 kills it)"; PASS=$((PASS + 1))
  else
    echo "  FAIL: M2 suffix-strip mutant did not leak create into decoy (rc=$M2_RC)"
    printf '%s\n' "$M2_OUT" | tail -n 5 | sed 's/^/    /'; FAIL=$((FAIL + 1))
  fi
else
  echo "  FAIL: M2 mutation did not land"; FAIL=$((FAIL + 1))
fi

# M3: Disabling _require_resolved_shared_root lets a sourced mutating verb skip SOLEUR_WORKTREE_ROOT_UNRESOLVED
C38_M3="$TMP/c38-m3"
new_normal_clone "$C38_M3"
add_worktree "$C38_M3" "wt-m3"
perl -0777 -pe 's/_require_resolved_shared_root\(\) \{/_require_resolved_shared_root() { return 0;/s' \
  "$SCRIPT" > "$C38_MUT/wm-m3.sh"
CASES=$((CASES + 1))
if ! cmp -s "$SCRIPT" "$C38_MUT/wm-m3.sh"; then
  set +e
  M3_OUT="$(run_sourced_with "$C38_MUT/wm-m3.sh" "$C38_M3/.worktrees/wt-m3" 'cleanup_orphan_worktree_dirs true' 2>&1)"
  set -e
  if ! printf '%s' "$M3_OUT" | grep -cF >/dev/null 'SOLEUR_WORKTREE_ROOT_UNRESOLVED'; then
    echo "  PASS: M3 disabling _require_resolved_shared_root drops ROOT_UNRESOLVED on sourced orphan-reap (proving T-D1/T-D2 kill it)"; PASS=$((PASS + 1))
  else
    echo "  FAIL: M3 mutant still emitted SOLEUR_WORKTREE_ROOT_UNRESOLVED"; FAIL=$((FAIL + 1))
  fi
else
  echo "  FAIL: M3 mutation did not land"; FAIL=$((FAIL + 1))
fi

# M4: Disabling -L check in _validate_shared_worktree_dir lets a dangling .worktrees symlink pass orphan-reap rc=0
C38_M4="$TMP/c38-m4"
new_normal_clone "$C38_M4"
ln -s "$TMP/c38-m4-missing-target" "$C38_M4/.worktrees"
perl -0777 -pe 's/if \[\[ -L "\$w_clean" \]\]; then\n\s+_emit_containment_refused worktree-dir-symlink/if false; then\n    _emit_containment_refused worktree-dir-symlink/s' \
  "$SCRIPT" > "$C38_MUT/wm-m4.sh"
CASES=$((CASES + 1))
if ! cmp -s "$SCRIPT" "$C38_MUT/wm-m4.sh"; then
  set +e
  M4_OUT="$(run_sourced_with "$C38_MUT/wm-m4.sh" "$C38_M4" 'cleanup_orphan_worktree_dirs true' 2>&1)"
  M4_RC=$?
  set -e
  if (( M4_RC == 0 )) && ! printf '%s' "$M4_OUT" | grep -cF >/dev/null 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED'; then
    echo "  PASS: M4 removing -L check lets dangling .worktrees symlink exit 0 without refusal (proving T-C1 kills it)"; PASS=$((PASS + 1))
  else
    echo "  FAIL: M4 mutant still refused dangling .worktrees symlink (rc=$M4_RC)"; FAIL=$((FAIL + 1))
  fi
else
  echo "  FAIL: M4 mutation did not land"; FAIL=$((FAIL + 1))
fi

# M5: Disabling _validate_worktree_child_path lets verify_worktree_created delete .worktrees-evil/victim/sentinel.txt
C38_M5="$TMP/c38-m5"
new_normal_clone "$C38_M5"
mkdir -p "$C38_M5/.worktrees-evil/victim"
printf 'M5-EVIL\n' > "$C38_M5/.worktrees-evil/victim/sentinel.txt"
perl -0777 -pe 's/_validate_worktree_child_path\(\) \{/_validate_worktree_child_path() { _VALIDATED_CHILD_PHYS="\$2"; return 0;/s' \
  "$SCRIPT" > "$C38_MUT/wm-m5.sh"
CASES=$((CASES + 1))
if ! cmp -s "$SCRIPT" "$C38_MUT/wm-m5.sh"; then
  set +e
  M5_OUT="$(run_sourced_with "$C38_MUT/wm-m5.sh" "$C38_M5" "verify_worktree_created '$C38_M5/.worktrees-evil/victim' 'feat-evil' 'main'" 2>&1)"
  set -e
  if ! printf '%s' "$M5_OUT" | grep -cF >/dev/null 'SOLEUR_WORKTREE_CONTAINMENT_REFUSED' \
     && [[ ! -e "$C38_M5/.worktrees-evil/victim/sentinel.txt" ]]; then
    echo "  PASS: M5 neutering _validate_worktree_child_path lets verify_worktree_created delete worktrees-evil sentinel (proving T-C4 kills it)"; PASS=$((PASS + 1))
  else
    echo "  FAIL: M5 mutant did not delete worktrees-evil sentinel via verify_worktree_created"; FAIL=$((FAIL + 1))
  fi
else
  echo "  FAIL: M5 mutation did not land"; FAIL=$((FAIL + 1))
fi

# M6: Removing pre-mutation revalidation in cleanup_orphan_worktree_dirs lets post-init swap delete sentinel
C38_M6_REPO="$TMP/c38-m6-repo"
C38_M6_OUT="$TMP/c38-m6-outside"
mkdir -p "$C38_M6_OUT/victim"
printf 'M6-VICTIM\n' > "$C38_M6_OUT/victim/sentinel.txt"
new_normal_clone "$C38_M6_REPO"
mkdir -p "$C38_M6_REPO/.worktrees"
perl -0777 -pe 's/_validate_shared_worktree_dir orphan-reap \|\| return 1/_VALIDATED_WORKTREE_DIR_PHYS="\$WORKTREE_DIR"/g; s/_validate_worktree_child_path orphan-reap "\$dir" existing/_VALIDATED_CHILD_PHYS="\$dir"/g' \
  "$SCRIPT" > "$C38_MUT/wm-m6.sh"
CASES=$((CASES + 1))
if ! cmp -s "$SCRIPT" "$C38_MUT/wm-m6.sh"; then
  set +e
  run_sourced_with "$C38_MUT/wm-m6.sh" "$C38_M6_REPO" "
    rmdir '$C38_M6_REPO/.worktrees'
    ln -s '$C38_M6_OUT' '$C38_M6_REPO/.worktrees'
    cleanup_orphan_worktree_dirs true
  " >/dev/null 2>&1
  set -e
  if [[ ! -e "$C38_M6_OUT/victim/sentinel.txt" ]]; then
    echo "  PASS: M6 removing orphan-reap revalidation deletes outside sentinel (proving T-C5 kills it)"; PASS=$((PASS + 1))
  else
    echo "  FAIL: M6 mutant failed to reproduce outside-sentinel deletion"; FAIL=$((FAIL + 1))
  fi
else
  echo "  FAIL: M6 mutation did not land"; FAIL=$((FAIL + 1))
fi

# M7: Regressing ensure_gitignore back to $GIT_ROOT/.gitignore dirties linked worktree
C38_M7_REPO="$TMP/c38-m7-repo"
new_normal_clone "$C38_M7_REPO"
add_worktree "$C38_M7_REPO" "wt-m7"
git config --file "$C38_M7_REPO/.git/config" soleur.mainworktree "$C38_M7_REPO"
printf 'clean\n' > "$C38_M7_REPO/.worktrees/wt-m7/.gitignore"
cp -p "$C38_M7_REPO/.worktrees/wt-m7/.gitignore" "$C38_MUT/m7-gi.before"
perl -0777 -pe 's/local ignore_file="\$_VALIDATED_SHARED_PHYS\/\.gitignore"/local ignore_file="\$GIT_ROOT\/.gitignore"/' \
  "$SCRIPT" > "$C38_MUT/wm-m7.sh"
CASES=$((CASES + 1))
if ! cmp -s "$SCRIPT" "$C38_MUT/wm-m7.sh"; then
  set +e
  run_sourced_with "$C38_MUT/wm-m7.sh" "$C38_M7_REPO/.worktrees/wt-m7" 'ensure_gitignore' >/dev/null 2>&1
  set -e
  if ! cmp -s "$C38_M7_REPO/.worktrees/wt-m7/.gitignore" "$C38_MUT/m7-gi.before"; then
    echo "  PASS: M7 regressing ensure_gitignore to GIT_ROOT dirties linked .gitignore (proving Case 23/T-L1 kill it)"; PASS=$((PASS + 1))
  else
    echo "  FAIL: M7 mutant did not dirty linked .gitignore"; FAIL=$((FAIL + 1))
  fi
else
  echo "  FAIL: M7 mutation did not land"; FAIL=$((FAIL + 1))
fi
# CASE38-END

# ---------------------------------------------------------------------------------
# ANTI-VACUITY FLOOR. Deleting a whole case block left the suite reporting
# "ALL TESTS PASSED" at a lower count with exit 0 — assertions are the thing being
# counted, so the count itself needs a floor. Mirrors net-issue-flow.test.sh.
#
# Reported with `printf >&2` + `exit 1` DIRECTLY, never by bumping FAIL. FAIL is
# exactly what the exit status reads, so a floor that reports itself through FAIL
# is enforced THROUGH the machinery it exists to survive: neuter assert_eq() and
# every row goes quiet AND so does the floor that exists to notice the quiet —
# the suite prints a total and exits 0. A floor enforced through the suspect
# cannot witness the suspect.
MIN_ASSERTIONS=140
_total=$((PASS + FAIL))
if (( _total < MIN_ASSERTIONS )); then
  printf '\n[FATAL] anti-vacuity floor: only %d assertion(s) ran, expected >= %d.\n' \
    "$_total" "$MIN_ASSERTIONS" >&2
  printf '        (did a case block get dropped, or was a verdict helper neutered?)\n' >&2
  echo "=== Results: $PASS passed, $FAIL failed ($CASES assertions dispatched) ==="
  exit 1
fi
CASES=$((CASES + 1))
echo "  PASS: assertion floor met ($_total >= $MIN_ASSERTIONS)"; PASS=$((PASS + 1))

# ---------------------------------------------------------------------------------
# ACCOUNTING CONSERVATION. The arm that catches what the floor cannot. The floor
# above catches "no assertions RAN"; it cannot catch "assertions ran and their
# verdicts were DISCARDED", because CASES keeps its full value when assert_eq() is
# stubbed to a no-op. Every dispatched assertion records exactly one verdict, so
# PASS+FAIL MUST equal CASES. Reported directly, for the same reason as the floor.
if [[ $((PASS + FAIL)) -ne "$CASES" ]]; then
  printf '\n[FATAL] accounting: PASS+FAIL (%d) != CASES (%d).\n' \
    "$((PASS + FAIL))" "$CASES" >&2
  if [[ $((PASS + FAIL)) -lt "$CASES" ]]; then
    printf '  An assertion was dispatched but its verdict was not recorded — that is what a neutered assert helper looks like.\n' >&2
  else
    printf '  A verdict was recorded at a call site with no `CASES=$((CASES + 1))` before it. This is a harness bug, not a product failure: add the increment at that call site.\n' >&2
  fi
  echo "=== Results: $PASS passed, $FAIL failed ($CASES assertions dispatched) ==="
  exit 1
fi

echo ""
print_results
