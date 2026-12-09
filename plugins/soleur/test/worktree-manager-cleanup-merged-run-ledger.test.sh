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
  ( cd "$d" && find ./ -type f -print0 | sort -z | xargs -0 sha256sum )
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
  perl -0pi -e 's/while \[\[ -e "\$dest" \|\| -L "\$dest" \]\]; do/while false; do/; s/mv -n -T -- "\$src" "\$dest"/mv -f -T -- "\$src" "\$dest"/' "$1"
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
  # A trailing slash still names the run; a RUN_DIR whose last component is empty, `.` or `..`
  # names no run and must never resolve to the shared root itself (or its parent).
  S_OUT="$(cd "$S_CWD" && env SOLEUR_SESSION_STATE_ROOT="$L1/state" CLAUDE_PLUGIN_ROOT="$REPO_ROOT/plugins/soleur" \
      RUN_DIR=".soleur/runs/run-open/" bash -c "$SEAL_BLOCK"$'\nprintf "RESOLVED=%s\\n" "$RUN_DIR"' 2>&1)"
  if grep -qxF "RESOLVED=$L1/state/runs/run-open" <<<"$S_OUT"; then
    pass "S4: a RUN_DIR with a trailing slash resolves to the run, not the shared root"
  else
    fail "S4: trailing-slash RUN_DIR (got: $(tail -1 <<<"$S_OUT"))"
  fi
  for rd in "" "nope/." "nope/.." ".soleur/runs/run-open//"; do
    S_OUT="$(cd "$S_CWD" && env SOLEUR_SESSION_STATE_ROOT="$L1/state" CLAUDE_PLUGIN_ROOT="$REPO_ROOT/plugins/soleur" \
        RUN_DIR="$rd" bash -c "$SEAL_BLOCK"$'\nprintf "RESOLVED=%s\\n" "$RUN_DIR"' 2>&1)"
    res="$(sed -n 's/^RESOLVED=//p' <<<"$S_OUT")"
    case "$rd" in
      *run-open//) want="$L1/state/runs/run-open" ;;
      *) want="" ;;
    esac
    s5_ok=0
    if [[ -n "$want" ]]; then
      [[ "$res" == "$want" ]] && s5_ok=1
    elif [[ "$res" == "$rd" ]] && grep -q '^RUN_HEALTH_LEDGER_MISSING ' <<<"$S_OUT"; then
      s5_ok=1
    fi
    if [[ "$s5_ok" == 1 ]]; then
      pass "S5: RUN_DIR '${rd:-<empty>}' -> ${want:-RUN_HEALTH_LEDGER_MISSING, left as given}"
    else
      fail "S5: RUN_DIR '${rd:-<empty>}' resolved to '$res' (out: $S_OUT)"
    fi
  done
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
# U — unit rows over the relocation functions, extracted from worktree-manager.sh and run in a
# clean `bash -c` (no reap fixture needed): every refusal arm of _run_ledger_shared_root, the
# symlinked `.soleur` / `.soleur/runs` refusal, and the cross-filesystem copy-then-rename path
# (forced by overriding _run_ledger_same_fs, since a fixture cannot count on two filesystems).
# ===========================================================================================
echo "U. relocation functions in isolation"
fn_src() { # <function> <file> — the function's text, `name() {` through the first `}` at column 0
  awk -v f="$1" 'index($0, f "() {") == 1 {p=1} p {print} p && /^}$/ {exit}' "$2"
}
U_FNS="$(grep -E '^RUN_LEDGER_SHARED_SUBDIR=' "$SCRIPT")"
for _f in _run_ledger_shared_root _run_ledger_same_fs _run_ledger_rename _run_ledger_move _relocate_run_ledgers; do
  U_FNS+=$'\n'"$(fn_src "$_f" "$SCRIPT")"
done
# The helper reads the readonly _SOLEUR_ORPHAN_ROOT constant, so the extracted body carries that line too.
SS_ORPHAN_LINE="$(grep -m1 '^readonly _SOLEUR_ORPHAN_ROOT=' "$REPO_ROOT/plugins/soleur/scripts/lib/session-state.sh")"
SS_ROOT_FN="$(fn_src _session_state_root "$REPO_ROOT/plugins/soleur/scripts/lib/session-state.sh")"
[[ -n "$SS_ROOT_FN" && -n "$SS_ORPHAN_LINE" ]] || { printf 'FATAL: _session_state_root or _SOLEUR_ORPHAN_ROOT not found in session-state.sh\n' >&2; exit 2; }
SS_ROOT_FN="$SS_ORPHAN_LINE"$'\n'"$SS_ROOT_FN"
U="$TMP/u"
assert_fixture_dir "$U"
mkdir -p "$U/nogit" "$U/abs" || { printf 'FATAL: mkdir failed\n' >&2; exit 2; }
U_OUT=""; U_RC=0
u_run() { # <cwd> <bash after the definitions> [VAR=value ...]
  local cwd="$1" body="$2"; shift 2
  U_OUT="$(cd "$cwd" && env -u SOLEUR_SESSION_STATE_ROOT GIT_CEILING_DIRECTORIES="$U" "$@" \
    bash -c "_SS_LIB_MISSING=false"$'\n'"$SS_ROOT_FN"$'\n'"$U_FNS"$'\n'"$body" 2>&1)"; U_RC=$?
}
root_refused() { # <label> <cwd> <bash prelude> [VAR=value ...]
  local label="$1" cwd="$2" pre="$3"; shift 3
  u_run "$cwd" "$pre"$'\n''_run_ledger_shared_root' "$@"
  if [[ "$U_RC" -eq 1 && -z "$U_OUT" ]]; then pass "$label: refused (rc 1, nothing printed)"
  else fail "$label: not refused (rc=$U_RC out=$U_OUT)"; fi
}
u_run "$U/nogit" '_run_ledger_shared_root' SOLEUR_SESSION_STATE_ROOT="$U/abs"
if [[ "$U_RC" -eq 0 && "$U_OUT" == "$U/abs/runs" ]]; then
  pass "U1: must-PASS — an absolute root prints <root>/runs"
else
  fail "U1: an absolute root did not resolve (rc=$U_RC out=$U_OUT)"
fi
root_refused "U2: the session-state library is missing" "$U/nogit" '_SS_LIB_MISSING=true' SOLEUR_SESSION_STATE_ROOT="$U/abs"
root_refused "U3: _session_state_root is not defined" "$U/nogit" 'unset -f _session_state_root' SOLEUR_SESSION_STATE_ROOT="$U/abs"
# Harness check for U4: outside any repository the real helper falls back to its /tmp orphan path.
u_run "$U/nogit" '_session_state_root'
if [[ "$U_OUT" == /tmp/soleur-session-state-orphan ]]; then
  pass "U4-harness: outside a repository _session_state_root prints the /tmp orphan path"
else
  fail "U4-harness: the orphan fallback was not reached (got: $U_OUT) — U4 would be vacuous"
fi
root_refused "U4: the /tmp orphan fallback (no git-common-dir)" "$U/nogit" ':'
root_refused "U5: a relative SOLEUR_SESSION_STATE_ROOT" "$U/nogit" ':' SOLEUR_SESSION_STATE_ROOT=rel/state
root_refused "U6: an empty root (a failed cd -P)" "$U/nogit" '_session_state_root() { return 0; }'

# u_wt <name> — a worktree-shaped dir holding one ledger; prints its path.
u_wt() {
  local w="$U/$1"
  assert_fixture_dir "$w"
  put_ledger "$w" run-u false
  printf '%s' "$w"
}
relocate_body='_relocate_run_ledgers "$WT"; rc=$?; printf "WHY=%s\n" "$RUN_LEDGER_WHY"; exit "$rc"'
W="$(u_wt lib-missing)"; digest "$W/.soleur/runs/run-u" > "$U/lm.dg"
u_run "$U/nogit" '_SS_LIB_MISSING=true'$'\n'"$relocate_body" WT="$W" SOLEUR_SESSION_STATE_ROOT="$U/abs"
if [[ "$U_RC" -eq 1 && "$U_OUT" == *"WHY=shared root unavailable"* && "$(digest "$W/.soleur/runs/run-u")" == "$(cat "$U/lm.dg")" ]]; then
  pass "U7: with the library missing the ledger stays in the worktree and the reason is set"
else
  fail "U7: library-missing relocation (rc=$U_RC out=$U_OUT)"
fi

# Symlinked .soleur / .soleur/runs: the target is outside the worktree and must not be touched.
for which in dot-soleur runs; do
  T="$U/target-$which"; W="$U/wt-link-$which"
  assert_fixture_dir "$T"; assert_fixture_dir "$W"
  put_ledger "$T" run-t false
  mkdir -p "$W" || { printf 'FATAL: mkdir failed\n' >&2; exit 2; }
  if [[ "$which" == dot-soleur ]]; then
    ln -s "$T/.soleur" "$W/.soleur"
  else
    mkdir -p "$W/.soleur" && ln -s "$T/.soleur/runs" "$W/.soleur/runs"
  fi
  digest "$T/.soleur/runs/run-t" > "$U/$which.dg"
  u_run "$U/nogit" "$relocate_body" WT="$W" SOLEUR_SESSION_STATE_ROOT="$U/abs-$which"
  if [[ "$U_RC" -eq 1 && "$U_OUT" == *"WHY="*symlink* && "$(digest "$T/.soleur/runs/run-t")" == "$(cat "$U/$which.dg")" \
        && ! -e "$U/abs-$which/runs/run-t" ]]; then
    pass "U8 ($which): a symlinked ${which/dot-soleur/.soleur} refuses and the link target is untouched"
  else
    fail "U8 ($which): a symlinked ${which/dot-soleur/.soleur} was followed (rc=$U_RC out=$U_OUT)"
  fi
done

# Cross-filesystem: copy to <root>/.<name>.partial-<pid>, rename into place, then drop the source.
XFS='_run_ledger_same_fs() { return 1; }'
CP_LOG='cp() { printf "cp %s\n" "$*" | command tee -a -- "$CPLOG" >/dev/null; command cp "$@"; }'
W="$(u_wt xfs-ok)"; digest "$W/.soleur/runs/run-u" > "$U/xok.dg"; : > "$U/xok.cplog"
u_run "$U/nogit" "$XFS"$'\n'"$CP_LOG"$'\n'"$relocate_body" WT="$W" SOLEUR_SESSION_STATE_ROOT="$U/xok" CPLOG="$U/xok.cplog"
if [[ "$U_RC" -eq 0 && -s "$U/xok.cplog" && "$(digest "$U/xok/runs/run-u")" == "$(cat "$U/xok.dg")" \
      && ! -e "$W/.soleur/runs/run-u" ]] && ! compgen -G "$U/xok/runs/.*partial*" >/dev/null; then
  pass "U9: a cross-filesystem move copies, renames into place byte-identical, drops the source, leaves no partial"
else
  fail "U9: cross-filesystem move (rc=$U_RC out=$U_OUT cp=$(cat "$U/xok.cplog"))"
fi
if grep -qE "cp .*-- .*/run-u $U/xok/runs/\.run-u\.partial-[0-9]+$" "$U/xok.cplog"; then
  pass "U10: the copy lands at <root>/.<name>.partial-<pid>, never at the final name"
else
  fail "U10: the copy did not target a .<name>.partial-<pid> path ($(cat "$U/xok.cplog"))"
fi
# A copy that dies part-way (some files written, then a failure) leaves nothing behind but the source.
for arm in cp mv; do
  W="$(u_wt "xfs-fail-$arm")"; digest "$W/.soleur/runs/run-u" > "$U/xf-$arm.dg"
  if [[ "$arm" == cp ]]; then brk='cp() { command cp "$@"; return 1; }'; else brk='mv() { return 1; }'; fi
  u_run "$U/nogit" "$XFS"$'\n'"$brk"$'\n'"$relocate_body" WT="$W" SOLEUR_SESSION_STATE_ROOT="$U/xf-$arm"
  if [[ "$U_RC" -eq 1 && "$(digest "$W/.soleur/runs/run-u")" == "$(cat "$U/xf-$arm.dg")" && ! -e "$U/xf-$arm/runs/run-u" ]] \
     && ! compgen -G "$U/xf-$arm/runs/.*partial*" >/dev/null; then
    pass "U11 ($arm fails): the partial copy is removed, the source is intact, the call refuses"
  else
    fail "U11 ($arm fails): rc=$U_RC partial=$(compgen -G "$U/xf-$arm/runs/.*partial*") out=$U_OUT"
  fi
done
# -T: a destination directory that appears between the name pick and the move must not swallow the
# ledger as <dest>/<name> (plain `mv src dir` would move INTO it and the checks would pass).
W="$(u_wt race)"; digest "$W/.soleur/runs/run-u" > "$U/race.dg"
# The wrapper skips the `mv --version` probe (it would otherwise mkdir a `--version` dir in the cwd).
RACE='mv() { [[ "${1:-}" == --version ]] && { command mv "$@"; return; }; local a; for a in "$@"; do :; done; mkdir -p -- "$a"; command mv "$@"; }'
u_run "$U/nogit" "$RACE"$'\n'"$relocate_body" WT="$W" SOLEUR_SESSION_STATE_ROOT="$U/race"
if [[ "$U_RC" -eq 1 && "$(digest "$W/.soleur/runs/run-u")" == "$(cat "$U/race.dg")" && ! -e "$U/race/runs/run-u/run-u" ]]; then
  pass "U12: a destination created in the race window refuses (mv -T), the ledger is not nested inside it"
else
  fail "U12: a raced destination swallowed the ledger (rc=$U_RC nested=$([[ -e "$U/race/runs/run-u/run-u" ]] && echo yes))"
fi
# The BSD/macOS arm (no `mv -T`): `mv --version` prints nothing there, which this stub reproduces on
# Linux. The race fires on the FIRST rename only (the undo's own move must not be raced). `mv -n` then
# nests the ledger at <dest>/<name>; the post-check must move it back to <src> before refusing, or the
# next cleanup sees no runs and removes the worktree with the ledger stranded where nothing looks.
# The stub models exactly three argv shapes: the `--version` probe, the raced rename
# `-n -- <src> <SOLEUR_SESSION_STATE_ROOT/runs/...>`, and the move-back `-n -- <dest>/<basename of src>
# <src>`. BSD_UNDO_FAILS=1 makes the move-back return 1. Any other mv exits 64 and is appended to
# $REFUSALS, which every row asserts empty; each modelled call is appended to $CALLS.
# shellcheck disable=SC2016  # bash source for the u_run child, expanded there
BSD_RACE='_raced=0; _race_src=""; _race_dest=""
mv() {
  [[ $# -eq 1 && "$1" == --version ]] && return 0
  if [[ $# -eq 4 && "$1" == -n && "$2" == -- ]]; then
    if [[ "$_raced" == 0 && "$4" == "$SOLEUR_SESSION_STATE_ROOT"/runs/* ]]; then
      _raced=1; _race_src="$3"; _race_dest="$4"
      printf "race %s\n" "${3##*/}" >> "$CALLS"
      mkdir -p -- "$4"; command mv "$@"; return
    fi
    if [[ "$_raced" == 1 && "$3" == "$_race_dest/${_race_src##*/}" && "$4" == "$_race_src" ]]; then
      _raced=2
      if [[ "${BSD_UNDO_FAILS:-0}" == 1 ]]; then printf "undo-refused\n" >> "$CALLS"; return 1; fi
      printf "undo\n" >> "$CALLS"; command mv "$@"; return
    fi
  fi
  printf "mv %s\n" "$*" >> "$REFUSALS"; return 64
}'
# stub_logs <tag> creates empty <tag>.refusals and <tag>.calls files; stub_clean <tag> is 0 when no call was refused.
stub_logs() { : > "$U/$1.refusals"; : > "$U/$1.calls"; }
stub_clean() { [[ ! -s "$U/$1.refusals" ]]; }
W="$(u_wt race-bsd)"; digest "$W/.soleur/runs/run-u" > "$U/race-bsd.dg"; stub_logs race-bsd
u_run "$U/nogit" "$BSD_RACE"$'\n'"$relocate_body" WT="$W" SOLEUR_SESSION_STATE_ROOT="$U/race-bsd" \
  REFUSALS="$U/race-bsd.refusals" CALLS="$U/race-bsd.calls"
if [[ "$U_RC" -eq 1 && "$(digest "$W/.soleur/runs/run-u")" == "$(cat "$U/race-bsd.dg")" \
      && ! -e "$U/race-bsd/runs/run-u/run-u" && ! -L "$U/race-bsd/runs/run-u/run-u" \
      && "$(cat "$U/race-bsd.calls")" == $'race run-u\nundo' ]] && stub_clean race-bsd; then
  pass "U12b (BSD arm): a raced destination refuses and the nested ledger is moved back to its source"
else
  fail "U12b (BSD arm): rc=$U_RC src=$([[ -e "$W/.soleur/runs/run-u" ]] && echo present || echo gone) nested=$([[ -e "$U/race-bsd/runs/run-u/run-u" ]] && echo yes) calls=$(tr '\n' ' ' < "$U/race-bsd.calls") refused=$(tr '\n' ' ' < "$U/race-bsd.refusals") out=$U_OUT"
fi
# Same race on the cross-filesystem path: the partial copy nests as <dest>/.<name>.partial-<pid>. It is
# moved back and removed, so no partial is left inside <dest> or beside it, and the source is intact.
W="$(u_wt race-bsd-xfs)"; digest "$W/.soleur/runs/run-u" > "$U/race-bsd-xfs.dg"; stub_logs race-bsd-xfs
u_run "$U/nogit" "$XFS"$'\n'"$BSD_RACE"$'\n'"$relocate_body" WT="$W" SOLEUR_SESSION_STATE_ROOT="$U/race-bsd-xfs" \
  REFUSALS="$U/race-bsd-xfs.refusals" CALLS="$U/race-bsd-xfs.calls"
if [[ "$U_RC" -eq 1 && "$(digest "$W/.soleur/runs/run-u")" == "$(cat "$U/race-bsd-xfs.dg")" ]] \
   && [[ "$(cat "$U/race-bsd-xfs.calls")" == $'race .run-u.partial-'*$'\nundo' ]] && stub_clean race-bsd-xfs \
   && ! compgen -G "$U/race-bsd-xfs/runs/run-u/.*partial*" >/dev/null \
   && ! compgen -G "$U/race-bsd-xfs/runs/.*partial*" >/dev/null; then
  pass "U12c (BSD arm, cross-filesystem): a raced destination refuses and leaves no nested or sibling partial"
else
  fail "U12c (BSD arm, cross-filesystem): rc=$U_RC nested=$(compgen -G "$U/race-bsd-xfs/runs/run-u/.*partial*") sibling=$(compgen -G "$U/race-bsd-xfs/runs/.*partial*") calls=$(tr '\n' ' ' < "$U/race-bsd-xfs.calls") refused=$(tr '\n' ' ' < "$U/race-bsd-xfs.refusals") out=$U_OUT"
fi
# U12d: the same cross-filesystem race, and the move-back ALSO refuses. The partial copy is then still
# nested at <dest>/.<name>.partial-<pid>; _run_ledger_move removes it there by its own unique name, so
# no nested partial is left, nothing beside <dest> either, and the source is unchanged.
W="$(u_wt race-bsd-xfs-undo)"; digest "$W/.soleur/runs/run-u" > "$U/race-bsd-xfs-undo.dg"; stub_logs race-bsd-xfs-undo
u_run "$U/nogit" "$XFS"$'\n'"$BSD_RACE"$'\n'"$relocate_body" WT="$W" SOLEUR_SESSION_STATE_ROOT="$U/race-bsd-xfs-undo" \
  REFUSALS="$U/race-bsd-xfs-undo.refusals" CALLS="$U/race-bsd-xfs-undo.calls" BSD_UNDO_FAILS=1
if [[ "$U_RC" -eq 1 && "$(digest "$W/.soleur/runs/run-u")" == "$(cat "$U/race-bsd-xfs-undo.dg")" ]] \
   && [[ "$(cat "$U/race-bsd-xfs-undo.calls")" == $'race .run-u.partial-'*$'\nundo-refused' ]] && stub_clean race-bsd-xfs-undo \
   && [[ -d "$U/race-bsd-xfs-undo/runs/run-u" ]] \
   && ! compgen -G "$U/race-bsd-xfs-undo/runs/run-u/.*partial*" >/dev/null \
   && ! compgen -G "$U/race-bsd-xfs-undo/runs/.*partial*" >/dev/null; then
  pass "U12d (BSD arm, cross-filesystem, move-back refused): the nested partial is removed, the source is unchanged"
else
  fail "U12d (BSD arm, cross-filesystem, move-back refused): rc=$U_RC nested=$(compgen -G "$U/race-bsd-xfs-undo/runs/run-u/.*partial*") sibling=$(compgen -G "$U/race-bsd-xfs-undo/runs/.*partial*") calls=$(tr '\n' ' ' < "$U/race-bsd-xfs-undo.calls") refused=$(tr '\n' ' ' < "$U/race-bsd-xfs-undo.refusals") out=$U_OUT"
fi
# Cross-filesystem source removal that dies part-way (one file removed, then a failure). The source is
# renamed aside on its own filesystem first, so the failed delete leaves nothing under .soleur/runs/: a
# second relocation finds no half ledger to move to the shared root as <name>-dup-1.
# The rm stub models exactly one argv, the trash delete `rm -rf -- <WT>/.soleur/.run-u.trash-<pid>`:
# it removes one file there and returns 1. Any other rm exits 64 and is appended to $REFUSALS.
W="$(u_wt xfs-rm-partial)"; digest "$W/.soleur/runs/run-u" > "$U/xrm.dg"; stub_logs xrm
# shellcheck disable=SC2016  # bash source for the u_run child, expanded there
RM_PARTIAL='rm() {
  if [[ $# -eq 3 && "$1" == -rf && "$2" == -- && "$3" == "$WT"/.soleur/.run-u.trash-* ]]; then
    printf "trash-delete-partial\n" >> "$CALLS"
    command rm -f -- "$3/run_health.json"; return 1
  fi
  printf "rm %s\n" "$*" >> "$REFUSALS"; return 64
}'
# shellcheck disable=SC2016  # bash source for the u_run child, expanded there
u_run "$U/nogit" "$XFS"$'\n'"$RM_PARTIAL"$'\n''_relocate_run_ledgers "$WT"; rc1=$?
unset -f rm
_relocate_run_ledgers "$WT"; rc2=$?
printf "rc1=%s rc2=%s\n" "$rc1" "$rc2"' WT="$W" SOLEUR_SESSION_STATE_ROOT="$U/xrm" \
  REFUSALS="$U/xrm.refusals" CALLS="$U/xrm.calls"
if [[ "$U_OUT" == *"rc1=0 rc2=0"* && "$(digest "$U/xrm/runs/run-u")" == "$(cat "$U/xrm.dg")" \
      && ! -e "$W/.soleur/runs/run-u" && ! -e "$U/xrm/runs/run-u-dup-1" \
      && "$(cat "$U/xrm.calls")" == "trash-delete-partial" ]] && stub_clean xrm; then
  pass "U13: a source delete that fails part-way leaves no half ledger for a later cleanup to relocate as -dup-1"
else
  fail "U13: partial source delete (out=$U_OUT src=$([[ -e "$W/.soleur/runs/run-u" ]] && echo present || echo gone) dup1=$([[ -e "$U/xrm/runs/run-u-dup-1" ]] && echo yes || echo no) calls=$(tr '\n' ' ' < "$U/xrm.calls") refused=$(tr '\n' ' ' < "$U/xrm.refusals"))"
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
