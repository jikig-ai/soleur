#!/usr/bin/env bash
# #13384 / Guard 3 — `cleanup-merged` must never lose a run-health ledger.
#
# The defect: the run ledger (`.soleur/runs/<run>/run_health.json`) lives in the feature
# worktree, which is gitignored state. Ship's close-out runs from a DETACHED origin/main
# worktree, so between the merge and the seal a cleanup run in another session reaped the
# merged feature worktree and the ledger with it (PR #13348, 2026-12-02: the close-out had
# nothing to seal).
#
# Property: after `cleanup-merged` removes a worktree, every `.soleur/runs/*` directory that
# existed in it exists byte-identical under the shared root `$(_session_state_root)/runs/`,
# and no ledger already there was overwritten (a name collision is moved as `<name>-dup-<N>`,
# CTO B-6). A worktree whose ledger cannot be moved is NOT removed.
#
# Harness attribution: the reap fixture, the `reaper-armed` PRE-STAMP, the suite-wide `gh`
# stub and the `build_mutant` technique are copied from
# worktree-manager-cleanup-merged-no-worktree.test.sh (its header explains why each is
# load-bearing; the pre-stamp in particular — without it nothing is ever reaped and every
# must-PASS row is vacuous).
#
# Row 6 runs the one-shot seal step's RUN_DIR resolution, extracted verbatim from
# plugins/soleur/skills/one-shot/references/run-health-schema.md (the `resolve-run-dir` block),
# against a ledger this suite relocated.
#
# Fixtures synthesized per cq-test-fixtures-synthesized-only.
# Run: bash plugins/soleur/test/worktree-manager-cleanup-merged-run-ledger.test.sh

set -uo pipefail

for _v in GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY \
          GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_TEMPLATE_DIR GIT_EXEC_PATH; do
  if [[ -n "${!_v:-}" && "${SOLEUR_GIT_TRIPWIRE_ALLOW:-0}" != "1" ]]; then
    printf 'FATAL: %s started with an inherited git-location environment (%s=%s).\n' \
      "${BASH_SOURCE[0]}" "$_v" "${!_v}" >&2
    printf 'Fix the ENTRY POINT: unset %s && <runner>\n' "$_v" >&2
    exit 97
  fi
done
unset _v

export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SCRIPT="$REPO_ROOT/plugins/soleur/skills/git-worktree/scripts/worktree-manager.sh"
SCHEMA_MD="$REPO_ROOT/plugins/soleur/skills/one-shot/references/run-health-schema.md"
[[ -f "$SCRIPT" ]] || { printf 'FATAL: worktree-manager.sh not found at %s\n' "$SCRIPT" >&2; exit 2; }
[[ -f "$SCHEMA_MD" ]] || { printf 'FATAL: run-health-schema.md not found at %s\n' "$SCHEMA_MD" >&2; exit 2; }

PASS=0; FAIL=0
ASSERTED=0
declare -a FAILURES=()
pass() { ASSERTED=$((ASSERTED+1)); PASS=$((PASS+1)); printf '  pass: %s\n' "$1"; }
fail() { ASSERTED=$((ASSERTED+1)); FAIL=$((FAIL+1)); FAILURES+=("$1"); printf '  FAIL: %s\n' "$1"; }

TMP="$(mktemp -d)" || {
  printf 'FATAL: mktemp -d failed — refusing to run with an empty $TMP, every fixture path would resolve against /\n' >&2
  exit 2
}
trap 'rm -rf "$TMP"' EXIT

# Canonical guard, copied byte-for-byte (plugins/soleur/test/fixture-dir-operand-assert.test.sh
# asserts every inline copy is byte-equal to this body; an inline `case` of my own is NOT
# recognised by fixture-scan.py's `_rel_guarded`).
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
assert_fixture_dir "$TMP"

# --- fixture ------------------------------------------------------------------------------
# shellcheck source=plugins/soleur/test/lib/git-fixture-env.sh
source "$REPO_ROOT/plugins/soleur/test/lib/git-fixture-env.sh"
FIXTURE_GIT_ENV=(
  GIT_CONFIG_GLOBAL=/dev/null
  GIT_CONFIG_SYSTEM=/dev/null
  GIT_AUTHOR_NAME=soleur-fixture
  GIT_AUTHOR_EMAIL=fixture@soleur.invalid
  GIT_COMMITTER_NAME=soleur-fixture
  GIT_COMMITTER_EMAIL=fixture@soleur.invalid
)
fgit() { env "${FIXTURE_GIT_ENV[@]}" git "$@"; }

# mk_repo <dir> — an origin bare repo plus a clone on `main` with one commit. `.soleur/` is
# excluded as it is in the real repository (.gitignore), or the worktree's ledger would read as
# "uncommitted changes" and the reaper would skip the worktree before reaching the code under test.
mk_repo() {
  local dir="$1"
  assert_fixture_dir "$dir"
  mkdir -p "$dir" || { printf 'FATAL: mkdir failed for %s\n' "$dir" >&2; exit 2; }
  git_fixture_env "$dir" || { printf 'FATAL: git_fixture_env refused %s\n' "$dir" >&2; exit 2; }
  fgit init -q --bare "$dir/origin.git" || { printf 'FATAL: bare init failed\n' >&2; exit 2; }
  fgit clone -q "$dir/origin.git" "$dir/clone" || { printf 'FATAL: clone failed\n' >&2; exit 2; }
  fgit -C "$dir/clone" commit -q --allow-empty -m init || { printf 'FATAL: seed commit failed\n' >&2; exit 2; }
  fgit -C "$dir/clone" branch -M main || { printf 'FATAL: branch -M main failed\n' >&2; exit 2; }
  fgit -C "$dir/clone" push -q -u origin main || { printf 'FATAL: seed push failed\n' >&2; exit 2; }
  printf '.soleur/\n' >> "$dir/clone/.git/info/exclude" || { printf 'FATAL: exclude write failed\n' >&2; exit 2; }
}

# mk_merged_wt <dir> <branch> — a branch merged (--no-ff, an ancestor of main), pushed, its
# commit backdated past the commit-age grace, checked out in a worktree at <dir>/wt-<branch>.
mk_merged_wt() {
  local dir="$1" branch="$2" when
  assert_fixture_dir "$dir"
  when="$(( $(date +%s) - 100000 ))"
  fgit -C "$dir/clone" checkout -q -b "$branch" || { printf 'FATAL: checkout -b failed\n' >&2; exit 2; }
  env "${FIXTURE_GIT_ENV[@]}" GIT_COMMITTER_DATE="$when" GIT_AUTHOR_DATE="$when" \
    git -C "$dir/clone" commit -q --allow-empty -m "work on $branch" || { printf 'FATAL: commit failed\n' >&2; exit 2; }
  fgit -C "$dir/clone" push -q -u origin "$branch" || { printf 'FATAL: push failed\n' >&2; exit 2; }
  fgit -C "$dir/clone" checkout -q main || { printf 'FATAL: checkout main failed\n' >&2; exit 2; }
  fgit -C "$dir/clone" merge -q --no-ff "$branch" -m "merge $branch" || { printf 'FATAL: merge failed\n' >&2; exit 2; }
  fgit -C "$dir/clone" push -q origin main || { printf 'FATAL: push main failed\n' >&2; exit 2; }
  assert_fixture_dir "$dir/wt-$branch"
  fgit -C "$dir/clone" worktree add -q "$dir/wt-$branch" "$branch" || { printf 'FATAL: worktree add failed\n' >&2; exit 2; }
}

# put_ledger <worktree> <run> <sealed: true|false> — a synthesized run-health ledger plus a
# nested file, so "byte-identical" covers more than one top-level JSON file.
put_ledger() {
  local wt="$1" run="$2" sealed="$3"
  assert_fixture_dir "$wt/.soleur/runs/$run"
  mkdir -p "$wt/.soleur/runs/$run/phases" || { printf 'FATAL: ledger mkdir failed\n' >&2; exit 2; }
  printf '{"schema_version":1,"status":"%s","sealed":%s,"run":"%s"}\n' \
    "$([[ "$sealed" == true ]] && echo completed || echo started)" "$sealed" "$run" \
    > "$wt/.soleur/runs/$run/run_health.json" || { printf 'FATAL: ledger write failed\n' >&2; exit 2; }
  printf 'phase 0d\n' > "$wt/.soleur/runs/$run/phases/0d.txt" || { printf 'FATAL: ledger write failed\n' >&2; exit 2; }
}

# digest <dir> — one line per file (relative path + sha256), sorted: the byte-identity witness.
digest() {
  local d="$1"
  [[ -d "$d" ]] || { printf 'ABSENT\n'; return 0; }
  ( cd "$d" && find . -type f -print0 | sort -z | xargs -0 sha256sum )
}

arm_reaper() {
  local root="$1"
  assert_fixture_dir "$root"
  mkdir -p "$root" || { printf 'FATAL: mkdir %s failed\n' "$root" >&2; exit 2; }
  : > "$root/reaper-armed"
}

# Suite-wide `gh` stub, same contract as the no-worktree suite: it answers ONLY the reaper's
# `gh pr list --head <b> --state merged …` call shape (exit 64 on drift) with an empty list —
# every fixture here is an ancestor merge, so `git branch --merged` is the evidence.
GH_BIN="$TMP/gh-bin"
assert_fixture_dir "$GH_BIN"
mkdir -p "$GH_BIN" || { printf 'FATAL: cannot create gh stub dir\n' >&2; exit 2; }
cat > "$GH_BIN/gh" <<'GH_EOF'
#!/usr/bin/env bash
if [ "$#" -ne 12 ] || [ "$1" != pr ] || [ "$2" != list ] || [ "$3" != --head ] \
   || [ "$5" != --state ] || [ "$6" != merged ] || [ "$9" != --json ] || [ "${11}" != --jq ]; then
  echo "gh stub: call shape drift: $*" >&2
  exit 64
fi
printf '[]' | jq -r "${12}"
GH_EOF
chmod +x "$GH_BIN/gh" || { printf 'FATAL: chmod gh stub failed\n' >&2; exit 2; }
export PATH="$GH_BIN:$PATH"

# run_reaper <script> <cwd> <state-root|-> <logfile>. `-` = do NOT set SOLEUR_SESSION_STATE_ROOT,
# so the shared root resolves from the fixture's git-common-dir (row H).
RC=0
run_reaper() {
  local script="$1" cwd="$2" root="$3" log="$4"
  assert_fixture_dir "$cwd"
  assert_fixture_dir "${log%/*}"
  if [[ "$root" == "-" ]]; then
    ( cd "$cwd" && env -u SOLEUR_SESSION_STATE_ROOT "${FIXTURE_GIT_ENV[@]}" bash "$script" cleanup-merged ) > "$log" 2>&1
  else
    ( cd "$cwd" && env "${FIXTURE_GIT_ENV[@]}" SOLEUR_SESSION_STATE_ROOT="$root" bash "$script" cleanup-merged ) > "$log" 2>&1
  fi
  RC=$?
}

local_branch_exists() { fgit -C "$1" show-ref --verify --quiet "refs/heads/$2"; }

# --- mutant construction (no-worktree suite's technique) ----------------------------------
MUT_DIR="$TMP/mutants"
mkdir -p "$MUT_DIR" || { printf 'FATAL: cannot create mutant dir\n' >&2; exit 2; }
# M1 — delete the relocation call.
m_delete_call() {
  perl -0pi -e 's/# SOLEUR-GUARD-RUNLEDGER-START.*?# SOLEUR-GUARD-RUNLEDGER-END/:/ms' "$1"
}
# M2 — move the relocation AFTER `git worktree remove` (the property is about the window).
m_after_remove() {
  perl -0pi -e 'if (s/(# SOLEUR-GUARD-RUNLEDGER-START.*?# SOLEUR-GUARD-RUNLEDGER-END)//ms) { my $c = $1; s/(    # Delete remote branch if it still exists)/$c\n$1/ms }' "$1"
}
# M3 — relocate only the first `.soleur/runs/*` dir.
m_first_only() {
  perl -0pi -e 's/(    printf .SOLEUR_RUN_LEDGER_RELOCATED[^\n]*\n)/$1    break\n/ms' "$1"
}
# M4 — allow overwrite: no -dup-N search, `mv -f` onto the existing name.
m_overwrite() {
  perl -0pi -e 's/while \[\[ -e "\$dest" \|\| -L "\$dest" \]\]; do/while false; do/; s/mv -n -- "\$src" "\$dest"/mv -f -- "\$src" "\$dest"/' "$1"
}
# M5 — on a failed move, still remove the worktree.
m_remove_anyway() {
  perl -0pi -e 's/(echo "\(skip\) \$branch - run ledger not relocatable: [^\n]*\n)\s*continue\n/$1/ms' "$1"
}
mutant_root() { printf '%s' "$MUT_DIR/$1/skills/git-worktree/scripts"; }
build_mutant() {
  local name="$1"; shift
  local dir; dir="$(mutant_root "$name")"
  local out="$dir/worktree-manager.sh"
  assert_fixture_dir "$dir"
  mkdir -p "$dir" "$MUT_DIR/$name/scripts" || { printf 'FATAL: mkdir failed for %s\n' "$name" >&2; exit 2; }
  ln -sfn "$REPO_ROOT/plugins/soleur/scripts/lib" "$MUT_DIR/$name/scripts/lib" \
    || { printf 'FATAL: could not link the lease library for %s\n' "$name" >&2; exit 2; }
  cp "$SCRIPT" "$out" || { printf 'FATAL: cp failed for %s\n' "$name" >&2; exit 2; }
  local fn
  for fn in "$@"; do
    cp "$out" "$out.before" || { printf 'FATAL: snapshot failed\n' >&2; exit 2; }
    "$fn" "$out"
    if diff -q "$out.before" "$out" >/dev/null 2>&1; then
      printf 'FATAL: mutation %s did not land in mutant %s (anchor drifted?)\n' "$fn" "$name" >&2
      exit 2
    fi
    rm -f "$out.before"
  done
  bash -n "$out" || { printf 'FATAL: mutant %s is not valid bash\n' "$name" >&2; exit 2; }
  [[ -e "$dir/../../../scripts/lib/session-state.sh" ]] \
    || { printf 'FATAL: mutant %s cannot resolve session-state.sh\n' "$name" >&2; exit 2; }
  printf '%s' "$out"
}

# --- shared scenarios (each takes the script under test and a fresh dir) ------------------
# scenario_two_runs <script> <dir> — one sealed and one unsealed run in one merged worktree.
# Echoes nothing; leaves "$dir/before-<run>.dg", "$dir/state" and "$dir/run.log".
scenario_two_runs() {
  local script="$1" d="$2"
  mk_repo "$d"; mk_merged_wt "$d" feat-two
  put_ledger "$d/wt-feat-two" run-sealed true
  put_ledger "$d/wt-feat-two" run-open false
  digest "$d/wt-feat-two/.soleur/runs/run-sealed" > "$d/before-run-sealed.dg"
  digest "$d/wt-feat-two/.soleur/runs/run-open" > "$d/before-run-open.dg"
  arm_reaper "$d/state"
  run_reaper "$script" "$d/clone" "$d/state" "$d/run.log"
}
two_runs_ok() { # <dir> -> 0 when both ledgers sit byte-identical under the shared root
  local d="$1"
  [[ "$(digest "$d/state/runs/run-sealed")" == "$(cat "$d/before-run-sealed.dg")" ]] \
    && [[ "$(digest "$d/state/runs/run-open")" == "$(cat "$d/before-run-open.dg")" ]]
}
# scenario_collision <script> <dir> — the shared root already holds run-a AND run-a-dup-1.
scenario_collision() {
  local script="$1" d="$2"
  mk_repo "$d"; mk_merged_wt "$d" feat-coll
  put_ledger "$d/wt-feat-coll" run-a false
  digest "$d/wt-feat-coll/.soleur/runs/run-a" > "$d/incoming.dg"
  arm_reaper "$d/state"
  mkdir -p "$d/state/runs/run-a" "$d/state/runs/run-a-dup-1" || { printf 'FATAL: seed failed\n' >&2; exit 2; }
  printf '{"pre":"existing-a"}\n' > "$d/state/runs/run-a/run_health.json"
  printf '{"pre":"existing-dup-1"}\n' > "$d/state/runs/run-a-dup-1/run_health.json"
  digest "$d/state/runs/run-a" > "$d/pre-a.dg"
  digest "$d/state/runs/run-a-dup-1" > "$d/pre-dup1.dg"
  run_reaper "$script" "$d/clone" "$d/state" "$d/run.log"
}
collision_ok() {
  local d="$1"
  [[ "$(digest "$d/state/runs/run-a")" == "$(cat "$d/pre-a.dg")" ]] \
    && [[ "$(digest "$d/state/runs/run-a-dup-1")" == "$(cat "$d/pre-dup1.dg")" ]] \
    && [[ "$(digest "$d/state/runs/run-a-dup-2")" == "$(cat "$d/incoming.dg")" ]]
}
# scenario_unmovable <script> <dir> — the shared `runs` path is a regular FILE, so the move
# cannot happen (works as root too, unlike a chmod-based fixture).
scenario_unmovable() {
  local script="$1" d="$2"
  mk_repo "$d"; mk_merged_wt "$d" feat-stuck
  put_ledger "$d/wt-feat-stuck" run-s false
  arm_reaper "$d/state"
  printf 'not a directory\n' > "$d/state/runs" || { printf 'FATAL: seed failed\n' >&2; exit 2; }
  run_reaper "$script" "$d/clone" "$d/state" "$d/run.log"
}

# ===========================================================================================
# L1 — two runs (sealed + unsealed) in one merged worktree: reaped, both ledgers relocated
# byte-identical. Covers Guard 3 rows 1-3 on the shipped script.
# ===========================================================================================
echo "L1. merged worktree with a sealed and an unsealed ledger -> reaped, ledgers relocated"
L1="$TMP/l1"; scenario_two_runs "$SCRIPT" "$L1"
if [[ ! -d "$L1/wt-feat-two" ]] && ! local_branch_exists "$L1/clone" feat-two; then
  pass "L1a: the merged worktree was reaped (rc=$RC)"
else
  fail "L1a: the merged worktree was NOT reaped (rc=$RC) — $(grep -m1 'feat-two' "$L1/run.log")"
fi
if [[ "$(digest "$L1/state/runs/run-sealed")" == "$(cat "$L1/before-run-sealed.dg")" ]]; then
  pass "L1b: the sealed ledger exists byte-identical under the shared root"
else
  fail "L1b: the sealed ledger is missing or changed under the shared root"
fi
if [[ "$(digest "$L1/state/runs/run-open")" == "$(cat "$L1/before-run-open.dg")" ]]; then
  pass "L1c: the UNSEALED ledger exists byte-identical under the shared root (a run that died before sealing is not lost)"
else
  fail "L1c: the unsealed ledger is missing or changed under the shared root"
fi
if grep -qE '^SOLEUR_RUN_LEDGER_RELOCATED .*run-open' "$L1/run.log"; then
  pass "L1d: the relocation is reported on stdout (no tty needed)"
else
  fail "L1d: no SOLEUR_RUN_LEDGER_RELOCATED line on stdout"
fi

# ===========================================================================================
# L2 — CTO B-6: a ledger name that already exists at the shared root is never overwritten; the
# incoming one takes the first free `<name>-dup-<N>` and the worktree is still removed.
# ===========================================================================================
echo "L2. name collision at the shared root -> moved as -dup-2, nothing overwritten"
L2="$TMP/l2"; scenario_collision "$SCRIPT" "$L2"
if [[ "$(digest "$L2/state/runs/run-a")" == "$(cat "$L2/pre-a.dg")" ]] \
   && [[ "$(digest "$L2/state/runs/run-a-dup-1")" == "$(cat "$L2/pre-dup1.dg")" ]]; then
  pass "L2a: the pre-existing ledgers (run-a, run-a-dup-1) are unchanged"
else
  fail "L2a: a pre-existing ledger at the shared root was overwritten or changed"
fi
if [[ "$(digest "$L2/state/runs/run-a-dup-2")" == "$(cat "$L2/incoming.dg")" ]]; then
  pass "L2b: the incoming ledger took the first free name, run-a-dup-2, byte-identical"
else
  fail "L2b: the incoming ledger is not at run-a-dup-2 byte-identical"
fi
if [[ ! -d "$L2/wt-feat-coll" ]]; then
  pass "L2c: the worktree is still removed after a collision (skipping would pin it forever)"
else
  fail "L2c: a name collision pinned the worktree"
fi

# ===========================================================================================
# L3 — Guard 3 row 5: the move fails -> the worktree is NOT removed, and the skip is visible.
# ===========================================================================================
echo "L3. ledger cannot be moved -> worktree kept, skip reported"
L3="$TMP/l3"; scenario_unmovable "$SCRIPT" "$L3"
if [[ -f "$L3/wt-feat-stuck/.soleur/runs/run-s/run_health.json" ]] && local_branch_exists "$L3/clone" feat-stuck; then
  pass "L3a: the worktree, its ledger and its branch survive a failed move"
else
  fail "L3a: the worktree (or its ledger) was removed although the ledger could not be moved"
fi
if grep -qE '^\(skip\) feat-stuck - run ledger not relocatable: ' "$L3/run.log"; then
  pass "L3b: '(skip) … run ledger not relocatable: <reason>' is printed on stdout"
else
  fail "L3b: the failed move was silent on stdout"
fi

# ===========================================================================================
# L4 — must-PASS (not the canonical input): a merged worktree with NO `.soleur/runs` is reaped
# exactly as before, with no relocation line.
# ===========================================================================================
echo "L4. merged worktree without ledgers -> reaped normally"
L4="$TMP/l4"; mk_repo "$L4"; mk_merged_wt "$L4" feat-plain
arm_reaper "$L4/state"
run_reaper "$SCRIPT" "$L4/clone" "$L4/state" "$L4/run.log"
if [[ ! -d "$L4/wt-feat-plain" ]] && ! local_branch_exists "$L4/clone" feat-plain; then
  pass "L4a: a ledger-less merged worktree is still reaped (no blanket refusal)"
else
  fail "L4a: a ledger-less merged worktree was NOT reaped — $(grep -m1 'feat-plain' "$L4/run.log")"
fi
if ! grep -q 'SOLEUR_RUN_LEDGER_RELOCATED\|run ledger not relocatable' "$L4/run.log"; then
  pass "L4b: no relocation noise for a worktree with nothing to move"
else
  fail "L4b: relocation lines printed for a worktree with no ledger"
fi

# ===========================================================================================
# H — harness row: with NO SOLEUR_SESSION_STATE_ROOT the shared root is the fixture's
# git-common-dir (`<clone>/.git/soleur-session-state/runs`). A fixture whose common dir were the
# worktree itself would put the "shared" copy inside the tree being removed, and this row reds.
# ===========================================================================================
echo "H. shared root resolves from git-common-dir"
H="$TMP/h"; mk_repo "$H"; mk_merged_wt "$H" feat-common
put_ledger "$H/wt-feat-common" run-c true
digest "$H/wt-feat-common/.soleur/runs/run-c" > "$H/before.dg"
H_ROOT="$(cd -P "$H/clone/.git" && pwd -P)/soleur-session-state"
arm_reaper "$H_ROOT"
run_reaper "$SCRIPT" "$H/clone" - "$H/run.log"
if [[ ! -d "$H/wt-feat-common" ]] && [[ "$(digest "$H_ROOT/runs/run-c")" == "$(cat "$H/before.dg")" ]]; then
  pass "H1: the ledger sits byte-identical at <git-common-dir>/soleur-session-state/runs, outside every worktree"
else
  fail "H1: the ledger is not at <git-common-dir>/soleur-session-state/runs/run-c after the reap"
fi

# ===========================================================================================
# S — Guard 3 row 6: the one-shot seal step resolves RUN_DIR at the shared root when the
# worktree copy is gone. The block is extracted from run-health-schema.md and executed, so a
# doc edit that drops the resolution reds here.
# ===========================================================================================
echo "S. seal step resolves a relocated RUN_DIR"
SEAL_BLOCK="$(awk '/^# resolve-run-dir \(#13384\)/{f=1} f{print} f&&/^fi$/{exit}' "$SCHEMA_MD")"
if [[ -z "$SEAL_BLOCK" ]]; then
  fail "S1: run-health-schema.md carries no '# resolve-run-dir (#13384)' block"
  fail "S2: (no block to run)"
else
  S_CWD="$TMP/s-cwd"; mkdir -p "$S_CWD" || { printf 'FATAL: mkdir failed\n' >&2; exit 2; }
  S_OUT="$(cd "$S_CWD" && env SOLEUR_SESSION_STATE_ROOT="$L1/state" CLAUDE_PLUGIN_ROOT="$REPO_ROOT/plugins/soleur" \
      RUN_DIR=".soleur/runs/run-open" bash -c "$SEAL_BLOCK"$'\nprintf "RESOLVED=%s\\n" "$RUN_DIR"' 2>&1)"
  if grep -qxF "RESOLVED=$L1/state/runs/run-open" <<<"$S_OUT"; then
    pass "S1: a relocated RUN_DIR resolves to the shared root"
  else
    fail "S1: the seal step did not resolve the relocated ledger (got: $(tail -1 <<<"$S_OUT"))"
  fi
  S_OUT="$(cd "$S_CWD" && env SOLEUR_SESSION_STATE_ROOT="$L1/state" CLAUDE_PLUGIN_ROOT="$REPO_ROOT/plugins/soleur" \
      RUN_DIR=".soleur/runs/run-nowhere" bash -c "$SEAL_BLOCK" 2>&1)"
  if grep -q '^RUN_HEALTH_LEDGER_MISSING ' <<<"$S_OUT"; then
    pass "S2: a ledger found nowhere is named (RUN_HEALTH_LEDGER_MISSING), never sealed into a fresh dir"
  else
    fail "S2: a missing ledger was not named (got: $S_OUT)"
  fi
  # Mutation row 6: the seal reads only the worktree-relative RUN_DIR.
  S_MUT="$(sed 's/^if \[\[ ! -d "\$RUN_DIR" \]\]; then$/if false; then/' <<<"$SEAL_BLOCK")"
  if [[ "$S_MUT" == "$SEAL_BLOCK" ]]; then
    fail "S3 (mutant 6): the mutation did not land (anchor drifted)"
  else
    S_OUT="$(cd "$S_CWD" && env SOLEUR_SESSION_STATE_ROOT="$L1/state" CLAUDE_PLUGIN_ROOT="$REPO_ROOT/plugins/soleur" \
        RUN_DIR=".soleur/runs/run-open" bash -c "$S_MUT"$'\nprintf "RESOLVED=%s\\n" "$RUN_DIR"' 2>&1)"
    if grep -qxF "RESOLVED=$L1/state/runs/run-open" <<<"$S_OUT"; then
      fail "S3 (mutant 6): a worktree-relative-only seal step still resolved — S1 cannot see the defect"
    else
      pass "S3 (mutant 6): a worktree-relative-only seal step finds no ledger (killed)"
    fi
  fi
fi

# ===========================================================================================
# M — Guard 3 mutation matrix rows 1-5, each on a fresh fixture against a mutant copy.
# ===========================================================================================
echo "M. mutation matrix"
mut_row() { # <id> <scenario> <ok-fn> <desc> <mutator...>
  local id="$1" scen="$2" okfn="$3" desc="$4"; shift 4
  local m d
  # build_mutant runs in a subshell, so its FATAL exits only that subshell: re-raise here.
  m="$(build_mutant "$id" "$@")" && [[ -f "$m" ]] \
    || { printf 'FATAL: mutant %s could not be built — refusing to score it\n' "$id" >&2; exit 2; }
  d="$TMP/mut-$id"
  "$scen" "$m" "$d"
  if "$okfn" "$d"; then
    fail "$id ($desc): the property still holds under the mutation — the rows cannot see it"
  else
    pass "$id ($desc): killed"
  fi
}
unmovable_ok() { [[ -f "$1/wt-feat-stuck/.soleur/runs/run-s/run_health.json" ]]; }
mut_row M1 scenario_two_runs two_runs_ok "relocation call deleted" m_delete_call
mut_row M2 scenario_two_runs two_runs_ok "relocation moved after git worktree remove" m_after_remove
mut_row M3 scenario_two_runs two_runs_ok "only the first runs/* dir relocated" m_first_only
mut_row M4 scenario_collision collision_ok "overwrite allowed at the destination" m_overwrite
mut_row M5 scenario_unmovable unmovable_ok "worktree removed after a failed move" m_remove_anyway

# ===========================================================================================
# ANTI-VACUITY FLOOR. Declared on the line IMMEDIATELY above its `if` (guard-vacuity-floor's
# mutant slices the `if` plus its contiguous simple assignments).
# ===========================================================================================
MIN_ASSERTIONS=20
if [[ "$ASSERTED" -lt "$MIN_ASSERTIONS" ]]; then
  printf 'FATAL: only %s assertions executed, floor is %s — rows were removed or an arm aborted early.\n' \
    "$ASSERTED" "$MIN_ASSERTIONS" >&2
  exit 1
fi

printf 'worktree-manager-cleanup-merged-run-ledger.test.sh: %s passed, %s failed, %s assertion(s) executed (floor %s)\n' \
  "$PASS" "$FAIL" "$ASSERTED" "$MIN_ASSERTIONS"
if [[ "$FAIL" -gt 0 ]]; then
  printf 'Failed rows:\n' >&2
  printf '  - %s\n' "${FAILURES[@]}" >&2
  exit 1
fi
exit 0
