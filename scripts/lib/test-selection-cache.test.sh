#!/usr/bin/env bash
# test-selection-cache.test.sh — Guard Contract & mutation battery for #14437:
#   - Guard 2: shared tree-keyed selection cache (scripts/lib/test-selection-cache.sh)
#   - Guard 3: signal-exit hygiene (scripts/test-affected-kb-consumers.test.sh) and
#              --print-selection deadline watchdog (scripts/test-all.sh)
#
# PROPERTY.
#   1. Clean-tree, branch-scope, non-CI, non-VITEST_SHARD, non-SOLEUR_INCIDENT_SKIP,
#      non-GLOBIGNORE, non-BASH_ENV, canonical-runner `test-all.sh --print-selection
#      --paths=<P>` (`TEST_GROUP=all`, non-fallback) caches its stdout under
#      `<git-common-dir>/soleur-cache/selection/v1/` keyed on (schema, HEAD^{tree},
#      paths, envfp). Linked worktrees and distinct merge commits over the same tree
#      hit with byte-identical stdout, skipping enumerate/derive. Dirty trees,
#      untracked files, dirty submodules, gitignored SUITE_GLOBS files, cross-env
#      flags, out-of-tree runners (even with SOLEUR_SELECTION_CACHE_DIR), corrupt/
#      truncated/symlinked records, fallback runs, and kill switches all fail closed
#      to fresh derivation without poisoning the cache.
#   2. `scripts/test-affected-kb-consumers.test.sh` exits immediately on HUP/INT/TERM
#      (129/130/143), running cleanup once and executing zero post-kill lines, and
#      captures Row 1 stderr to surface `SELECTION_CACHE` telemetry.
#   3. `scripts/test-all.sh --print-selection` arms `_ENUM_WD_PID` so stalled runs
#      terminate via SIGKILL (killing grandchildren too) even under masked SIGTERM,
#      while normal captured runs disarm cleanly via `_provisional_scratch_exit`.
#
# AUTHORING (work/SKILL.md): never `producer | grep -q` under pipefail; capture rc on
# its own line; `cases` is incremented at the call site; canonical `assert_fixture_dir`.

# shellcheck disable=SC2016 # fixture text is single-quoted on purpose
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
RUNNER="$REPO_ROOT/scripts/test-all.sh"
CACHELIB="$REPO_ROOT/scripts/lib/test-selection-cache.sh"
KB_SUITE="$REPO_ROOT/scripts/test-affected-kb-consumers.test.sh"
BENCH="$REPO_ROOT/scripts/affected-prepass-bench.sh"

export TMPDIR="${TMPDIR:-/var/tmp}"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
TESTROOT="$(mktemp -d -t selection-cache.XXXXXXXX)" || exit 2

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
cleanup() { rm -rf "$TESTROOT"; }
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
trap cleanup EXIT

PASS=0; FAIL=0; cases=0
pass() { PASS=$((PASS + 1)); echo "  [ok] $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  [FAIL] $1" >&2; }

# Instrument self-test: both verdict helpers must move their counters.
_sp=$PASS; _sf=$FAIL
pass "instrument self-test" >/dev/null 2>&1
fail "instrument self-test" >/dev/null 2>&1
if (( PASS != _sp + 1 )) || (( FAIL != _sf + 1 )); then
  echo "[FATAL] instrument self-test failed" >&2; exit 1
fi
PASS=$_sp; FAIL=$_sf

echo "== test-selection-cache: Guard 2 (selection cache) + Guard 3 (kb-consumers signal exit & watchdog) =="

# Array form avoids SC2086 word-splitting warnings and scrubs all git/CI/runner vars.
ENV_SCRUB=(
  -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_COMMON_DIR
  -u GIT_OBJECT_DIRECTORY -u GIT_ALTERNATE_OBJECT_DIRECTORIES
  -u GIT_CONFIG -u GIT_CONFIG_COUNT -u GIT_CONFIG_PARAMETERS
  -u GIT_EXTERNAL_DIFF -u GIT_DIFF_OPTS
  -u CI -u GITHUB_EVENT_NAME -u TEST_GROUP -u SCRIPTS_SHARD -u VITEST_SHARD
  -u GLOBIGNORE -u BASH_ENV -u _ENUM_WD_PID
  -u SOLEUR_TEST_FORCE_ALL -u SOLEUR_INCIDENT_SKIP
  -u SOLEUR_AFFECTED_DERIVE_CACHE -u SOLEUR_SELECTION_CACHE
  -u SOLEUR_SELECTION_CACHE_DIR -u SOLEUR_ENUM_DEADLINE_S
)

# Helper: git with synthetic identity.
g() { git -C "$1" -c user.email=suite@example.com -c user.name=suite "${@:2}"; }

# Build a miniature canonical fixture repo at <dir> using a trimmed copy of the REAL
# scripts/test-all.sh (preamble + watchdog + affected pre-pass + selection-cache wiring)
# and the LIVE scripts/lib/test-selection-cache.sh.
make_mini_repo() {
  local dir="$1"
  assert_fixture_dir "$dir"
  mkdir -p "$dir/scripts/lib"
  git init -q -b main "$dir"

  cp "$REPO_ROOT/scripts/lib/affected-glob.sh" "$dir/scripts/lib/"
  cp "$REPO_ROOT/scripts/lib/scratch-root.sh" "$dir/scripts/lib/"
  cp "$REPO_ROOT/scripts/lib/strip-log-injection.sh" "$dir/scripts/lib/"
  cp "$REPO_ROOT/scripts/lib/repo-write-boundary.sh" "$dir/scripts/lib/"
  cp "$REPO_ROOT/scripts/lib/test-contention.sh" "$dir/scripts/lib/"
  cp "$REPO_ROOT/scripts/lib/test-weight-drift.sh" "$dir/scripts/lib/"
  cp "$REPO_ROOT/scripts/lib/test-suite-lanes.sh" "$dir/scripts/lib/"
  cp "$REPO_ROOT/scripts/lib/test-affected-derive-cache.sh" "$dir/scripts/lib/"
  if [[ -f "$CACHELIB" ]]; then
    cp "$CACHELIB" "$dir/scripts/lib/test-selection-cache.sh"
  fi

  cat > "$dir/scripts/lib/test-relevance-paths.sh" <<'EOF'
RELEVANCE_PATHS_LOADED=1
# never empty in the real lib; bash before 4.4 calls an empty array unbound under set -u
TEST_RELEVANCE_PREFIXES=(scripts/)
EOF
  cat > "$dir/scripts/lib/test-affected-paths.sh" <<'EOF'
ALWAYS_ON_SUITES=(
  "always-a"
  "always-b"
)
AFFECTED_CONSUMED_EDGES=()
CLOSURE_LEAF_FILES=()
AFFECTED_FOO_EDGE_PATHS=(
  "scripts/foo.sh"
  "scripts/foo.test.sh"
)
EOF

  printf '.soleur/\n' > "$dir/.gitignore"
  printf 'readme\n' > "$dir/README.md"
  printf '#!/usr/bin/env bash\necho foo\n' > "$dir/scripts/foo.sh"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/scripts/foo.test.sh"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/scripts/always-a.test.sh"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/scripts/always-b.test.sh"

  python3 - "$RUNNER" "$dir/scripts/test-all.sh" <<'PY'
import sys
src_path, dst_path = sys.argv[1], sys.argv[2]
lines = open(src_path, "r", encoding="utf-8").readlines()
out = []
found_exit = False
for ln in lines:
    if ln.startswith("_MIN_ALWAYS_ON_DECLARED="):
        out.append("_MIN_ALWAYS_ON_DECLARED=${MINI_MIN_ALWAYS_ON:-2}\n")
        continue
    out.append(ln)
    if ln.strip() == "_aff_ordinal=0":
        out.append('      if [[ -n "${MINI_PARENT_SLEEP:-}" ]]; then if [[ "${MINI_GRACE_TRAP_TERM:-0}" == "1" ]]; then bash -c "trap \x27\x27 TERM; sleep ${MINI_PARENT_SLEEP}; :"; else bash -c "sleep ${MINI_PARENT_SLEEP}; :"; fi; fi\n')
    if ln.strip() == "if (( _PRINT_SELECTION == 1 )); then exit 0; fi":
        found_exit = True
        break
assert found_exit, "could not find _PRINT_SELECTION exit anchor in scripts/test-all.sh"
out.append("fi\n")
out.append(r'''
if (( _ENUMERATE == 1 )); then
  if [[ -n "${MINI_ENUM_SLEEP:-}" ]]; then
    bash -c "sleep ${MINI_ENUM_SLEEP}; :"
  fi
  if [[ -n "${MINI_ENUM_MARKER:-}" ]]; then
    printf 'ENUM_RAN\n' >> "$MINI_ENUM_MARKER"
  fi
  if [[ -n "${MINI_FOO_FIRST:-}" ]]; then printf 'SUITE_COMMAND\tfoo-edge\tbash\tscripts/foo.test.sh\n'; fi
  printf 'SUITE_COMMAND\talways-a\tbash\tscripts/always-a.test.sh\n'
  printf 'SUITE_COMMAND\talways-b\tbash\tscripts/always-b.test.sh\n'
  if [[ -z "${MINI_FOO_FIRST:-}" ]]; then printf 'SUITE_COMMAND\tfoo-edge\tbash\tscripts/foo.test.sh\n'; fi
  _enum_wd_disarm
  exit 0
fi
exit 0
''')
with open(dst_path, "w", encoding="utf-8") as f:
    f.writelines(out)
PY
  chmod +x "$dir/scripts/test-all.sh"

  g "$dir" add -A
  g "$dir" commit -qm "seed mini repo"
}

# Helper: compute the exact `.sel` cache path for (<repo_dir>, <paths>, <cache_dir>) via
# a script file (not `bash -c`, which adds `c` to `$-`) under `set -euo pipefail` + ENV_SCRUB
# so `$-` matches `bash scripts/test-all.sh` byte-for-byte in `_sc_envfp()`.
seed_valid_sel() {
  local repo="$1" paths="$2" cdir="$3"
  assert_fixture_dir "$cdir"
  mkdir -p "$cdir/v1"
  local seed_sh="$cdir/seed-sel.sh"
  assert_fixture_dir "$seed_sh"
  cat > "$seed_sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
repo="$1"; paths="$2"; cdir="$3"
# shellcheck source=/dev/null
source "$repo/scripts/lib/test-selection-cache.sh"
_SC_ROOT="$repo"
_t="$(_sc_tree_oid)"
_k="$(_sc_key "$_t" "$paths")"
_rec="$cdir/v1/${_k}.sel"
assert_fixture_dir "$_rec"
{
  printf 'schema\tv1\n'
  printf 'tree\t%s\n' "$_t"
  printf 'paths\t%s\n' "$paths"
  printf '%s\n' '---BODY---'
  printf 'AFFECTED_SELECTED\talways-a\t1\talways_on\t\n'
  printf 'AFFECTED_SUMMARY selected=1 of=1 always_on=1 edge=0 fallback=none\n'
  printf '%s\n' '---END-BODY---'
} > "$_rec"
_s="$(cksum < "$_rec")"
printf 'sum\t%s\nend\n' "$_s" >> "$_rec"
printf '%s\n' "$_rec"
SH
  ( cd "$repo" && env "${ENV_SCRUB[@]}" bash "$seed_sh" "$repo" "$paths" "$cdir" )
  rm -f "$seed_sh"
}

# ---- Row 1: Floor & Bash 3.2 static hygiene ---------------------------------------------------------
cases=$((cases + 1))
if [[ -f "$CACHELIB" ]]; then
  _r1_err=""
  _r1_rc=0; bash -n "$CACHELIB" 2>/dev/null || _r1_rc=$?
  (( _r1_rc == 0 )) || _r1_err="${_r1_err}bash-n-rc=$_r1_rc "
  _r1_code="$TESTROOT/r1-code.sh"
  awk '!/^[[:space:]]*#/' "$CACHELIB" > "$_r1_code"
  if grep -nE '^[[:space:]]*declare[[:space:]]+-[An]' "$_r1_code" >/dev/null 2>&1; then _r1_err="${_r1_err}bash4-declare "; fi
  if grep -nE '\$\{[A-Za-z0-9_]+,,' "$_r1_code" >/dev/null 2>&1; then _r1_err="${_r1_err}bash4-lowercase "; fi
  if grep -nE '(^|[^A-Za-z0-9_])mktemp([^A-Za-z0-9_]|$)' "$_r1_code" >/dev/null 2>&1; then _r1_err="${_r1_err}uses-mktemp "; fi
  if grep -nE '^[[:space:]]*(export[[:space:]]+)?TEST_GROUP=' "$_r1_code" >/dev/null 2>&1; then _r1_err="${_r1_err}writes-TEST_GROUP "; fi
  if [[ -z "$_r1_err" ]]; then
    pass "1: test-selection-cache.sh exists, passes bash -n, is Bash 3.2-safe, zero mktemp, read-only TEST_GROUP"
  else
    fail "1: test-selection-cache.sh static checks failed: $_r1_err"
  fi
else
  fail "1: $CACHELIB does not exist"
fi

# ---- Row 2: Cold miss -> warm hit across TWO linked worktrees (structural skip + cmp -s) ------------
cases=$((cases + 1))
R2_DIR="$TESTROOT/r2"
R2_WT="$TESTROOT/r2-wtb"
make_mini_repo "$R2_DIR"
g "$R2_DIR" worktree add -q --detach "$R2_WT" HEAD
R2_MARKER="$TESTROOT/r2-enum-marker.txt"
R2_OUT1="$TESTROOT/r2-1.out"; R2_ERR1="$TESTROOT/r2-1.err"
R2_OUT2="$TESTROOT/r2-2.out"; R2_ERR2="$TESTROOT/r2-2.err"
_r2_rc1=0
( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 MINI_ENUM_MARKER="$R2_MARKER" \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$R2_OUT1" 2>"$R2_ERR1" || _r2_rc1=$?
_r2_runs1=0; [[ -f "$R2_MARKER" ]] && _r2_runs1=$(wc -l < "$R2_MARKER" | tr -d ' ')
_r2_rc2=0
( cd "$R2_WT" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 MINI_ENUM_MARKER="$R2_MARKER" \
    bash "$R2_WT/scripts/test-all.sh" --print-selection --paths=README.md ) >"$R2_OUT2" 2>"$R2_ERR2" || _r2_rc2=$?
_r2_runs2=0; [[ -f "$R2_MARKER" ]] && _r2_runs2=$(wc -l < "$R2_MARKER" | tr -d ' ')
if (( _r2_rc1 == 0 && _r2_rc2 == 0 )) \
   && cmp -s "$R2_OUT1" "$R2_OUT2" \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=miss[[:space:]]+stored=1' "$R2_ERR1" \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=hit' "$R2_ERR2" \
   && ! grep -q '^SELECTION_CACHE' "$R2_OUT1" \
   && ! grep -q '^SELECTION_CACHE' "$R2_OUT2" \
   && (( _r2_runs1 == 1 && _r2_runs2 == 1 )); then
  pass "2: cross-worktree cache miss->hit skips enumerate/derive (runs=$_r2_runs1->$_r2_runs2), stdout byte-identical, telemetry stderr-only"
else
  fail "2: rc1=$_r2_rc1 rc2=$_r2_rc2 runs=$_r2_runs1->$_r2_runs2 err1=[$(cat "$R2_ERR1")] err2=[$(cat "$R2_ERR2")]"
fi

# ---- Row 3: Distinct commits (different timestamps) with identical HEAD^{tree} hit same cache -------
cases=$((cases + 1))
R3_WT="$TESTROOT/r2-wtc"
g "$R2_DIR" worktree add -q --detach "$R3_WT" HEAD
g "$R3_WT" commit --allow-empty -qm "second merge commit same tree"
_r3_h1="$(g "$R2_DIR" rev-parse HEAD)"
_r3_h2="$(g "$R3_WT" rev-parse HEAD)"
_r3_t1="$(g "$R2_DIR" rev-parse 'HEAD^{tree}')"
_r3_t2="$(g "$R3_WT" rev-parse 'HEAD^{tree}')"
R3_OUT="$TESTROOT/r3.out"; R3_ERR="$TESTROOT/r3.err"
_r3_rc=0
( cd "$R3_WT" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 MINI_ENUM_MARKER="$R2_MARKER" \
    bash "$R3_WT/scripts/test-all.sh" --print-selection --paths=README.md ) >"$R3_OUT" 2>"$R3_ERR" || _r3_rc=$?
_r3_runs=0; [[ -f "$R2_MARKER" ]] && _r3_runs=$(wc -l < "$R2_MARKER" | tr -d ' ')
if (( _r3_rc == 0 )) && [[ "$_r3_h1" != "$_r3_h2" && "$_r3_t1" == "$_r3_t2" ]] \
   && cmp -s "$R2_OUT1" "$R3_OUT" \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=hit' "$R3_ERR" \
   && (( _r3_runs == 1 )); then
  pass "3: distinct HEAD commit with identical HEAD^{tree} hits shared cache (skipping enumerate)"
else
  fail "3: rc=$_r3_rc h1=$_r3_h1 h2=$_r3_h2 runs=$_r3_runs err=[$(cat "$R3_ERR")]"
fi

# ---- Row 4: Key separation by --paths (second-member mutation) --------------------------------------
cases=$((cases + 1))
R4_OUT="$TESTROOT/r4.out"; R4_ERR="$TESTROOT/r4.err"
_r4_rc=0
( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=scripts/foo.sh ) >"$R4_OUT" 2>"$R4_ERR" || _r4_rc=$?
if (( _r4_rc == 0 )) \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=miss[[:space:]]+stored=1' "$R4_ERR" \
   && grep -qE $'^AFFECTED_SELECTED\tfoo-edge\t1\t' "$R4_OUT" \
   && grep -qE $'^AFFECTED_SELECTED\tfoo-edge\t0\t' "$R2_OUT1"; then
  pass "4: distinct --paths=scripts/foo.sh misses README.md cache and selects foo-edge=1 (README had 0)"
else
  fail "4: rc=$_r4_rc err=[$(cat "$R4_ERR")] out=[$(cat "$R4_OUT")]"
fi

# ---- Row 5: Dirty tracked edit bypasses cache (result=skip reason=dirty-tree) -----------------------
cases=$((cases + 1))
printf '# dirty edit\n' >> "$R2_WT/scripts/foo.sh"
R5_OUT="$TESTROOT/r5.out"; R5_ERR="$TESTROOT/r5.err"
_r5_rc=0
( cd "$R2_WT" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R2_WT/scripts/test-all.sh" --print-selection --paths=README.md ) >"$R5_OUT" 2>"$R5_ERR" || _r5_rc=$?
g "$R2_WT" checkout -- scripts/foo.sh
if (( _r5_rc == 0 )) && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=dirty-tree' "$R5_ERR"; then
  pass "5: uncommitted tracked edit bypasses selection cache (result=skip reason=dirty-tree)"
else
  fail "5: rc=$_r5_rc err=[$(cat "$R5_ERR")]"
fi

# ---- Row 6: Untracked file bypasses cache (result=skip reason=dirty-tree) ---------------------------
cases=$((cases + 1))
printf 'untracked\n' > "$R2_WT/new-untracked.txt"
R6_OUT="$TESTROOT/r6.out"; R6_ERR="$TESTROOT/r6.err"
_r6_rc=0
( cd "$R2_WT" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R2_WT/scripts/test-all.sh" --print-selection --paths=README.md ) >"$R6_OUT" 2>"$R6_ERR" || _r6_rc=$?
rm -f "$R2_WT/new-untracked.txt"
if (( _r6_rc == 0 )) && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=dirty-tree' "$R6_ERR"; then
  pass "6: untracked file bypasses selection cache (result=skip reason=dirty-tree)"
else
  fail "6: rc=$_r6_rc err=[$(cat "$R6_ERR")]"
fi

# ---- Row 7: Dirty submodule bypasses cache (--ignore-submodules=none) -------------------------------
cases=$((cases + 1))
R7_SUB="$TESTROOT/r7-sub"
R7_DIR="$TESTROOT/r7-repo"
assert_fixture_dir "$R7_SUB"
mkdir -p "$R7_SUB"
git init -q -b main "$R7_SUB"
printf 'sub\n' > "$R7_SUB/sub.txt"
g "$R7_SUB" add sub.txt
g "$R7_SUB" commit -qm "seed sub"
make_mini_repo "$R7_DIR"
g "$R7_DIR" -c protocol.file.allow=always submodule add -q "$R7_SUB" vendor-sub
g "$R7_DIR" commit -qm "add submodule"
R7_OUT1="$TESTROOT/r7-1.out"; R7_ERR1="$TESTROOT/r7-1.err"
_r7_rc1=0
( cd "$R7_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R7_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$R7_OUT1" 2>"$R7_ERR1" || _r7_rc1=$?
printf 'sub-dirty\n' > "$R7_DIR/vendor-sub/dirty.txt"
R7_OUT2="$TESTROOT/r7-2.out"; R7_ERR2="$TESTROOT/r7-2.err"
_r7_rc2=0
( cd "$R7_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R7_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$R7_OUT2" 2>"$R7_ERR2" || _r7_rc2=$?
if (( _r7_rc1 == 0 && _r7_rc2 == 0 )) \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=miss[[:space:]]+stored=1' "$R7_ERR1" \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=dirty-tree' "$R7_ERR2"; then
  pass "7: dirty submodule bypasses selection cache (--ignore-submodules=none -> result=skip reason=dirty-tree)"
else
  fail "7: rc1=$_r7_rc1 rc2=$_r7_rc2 err1=[$(cat "$R7_ERR1")] err2=[$(cat "$R7_ERR2")]"
fi

# ---- Row 8: Cross-env & runner-identity isolation (incl. cold CI=1 zero-store & GLOBIGNORE) ---------
cases=$((cases + 1))
R8_FAIL=""
R8_CI_CACHE="$TESTROOT/r8-ci-cache"
assert_fixture_dir "$R8_CI_CACHE"
mkdir -p "$R8_CI_CACHE"
# (a) Cold CI=1 writes zero .sel files, skips cache, and subsequent env -u CI misses cleanly (Guard 2 #3)
_r8_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" CI=1 SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R8_CI_CACHE" \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r8-ci.out" 2>"$TESTROOT/r8-ci.err" || _r8_rc=$?
_r8_ci_files="$(find "$R8_CI_CACHE" -name '*.sel' 2>/dev/null || true)"
(( _r8_rc == 0 )) && [[ -z "$_r8_ci_files" ]] \
  && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=env$' "$TESTROOT/r8-ci.err" \
  || R8_FAIL="${R8_FAIL}CI=1(rc=$_r8_rc,files=$_r8_ci_files,err=$(cat "$TESTROOT/r8-ci.err")) "
_r8_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R8_CI_CACHE" \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r8-noci.out" 2>"$TESTROOT/r8-noci.err" || _r8_rc=$?
(( _r8_rc == 0 )) && cmp -s "$R2_OUT1" "$TESTROOT/r8-noci.out" \
  && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=miss[[:space:]]+stored=1' "$TESTROOT/r8-noci.err" \
  || R8_FAIL="${R8_FAIL}post-CI(rc=$_r8_rc) "
# (b) VITEST_SHARD=2/2
_r8_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" VITEST_SHARD=2/2 SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r8-vs.out" 2>"$TESTROOT/r8-vs.err" || _r8_rc=$?
(( _r8_rc == 0 )) && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=env$' "$TESTROOT/r8-vs.err" || R8_FAIL="${R8_FAIL}VITEST_SHARD(rc=$_r8_rc) "
# (c) SOLEUR_INCIDENT_SKIP=1
_r8_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_INCIDENT_SKIP=1 SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r8-inc.out" 2>"$TESTROOT/r8-inc.err" || _r8_rc=$?
(( _r8_rc == 0 )) && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=env$' "$TESTROOT/r8-inc.err" || R8_FAIL="${R8_FAIL}INCIDENT_SKIP(rc=$_r8_rc) "
# (d) --affected-scope=staged (must emit AFFECTED_SCOPE and skip cache)
_r8_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --affected-scope=staged --paths=README.md ) >"$TESTROOT/r8-st.out" 2>"$TESTROOT/r8-st.err" || _r8_rc=$?
(( _r8_rc == 0 )) && grep -qE '^AFFECTED_SCOPE[[:space:]]+scope=staged$' "$TESTROOT/r8-st.out" \
  && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=scope$' "$TESTROOT/r8-st.err" || R8_FAIL="${R8_FAIL}staged(rc=$_r8_rc) "
# (e) Relocated out-of-tree copy of runner (must skip BOTH with and without SOLEUR_SELECTION_CACHE_DIR)
R8_OOT="$TESTROOT/r8-oot"
assert_fixture_dir "$R8_OOT"
mkdir -p "$R8_OOT/scripts/lib"
cp -R "$R2_DIR/scripts/." "$R8_OOT/scripts/"
_r8_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R8_OOT/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r8-oot.out" 2>"$TESTROOT/r8-oot.err" || _r8_rc=$?
(( _r8_rc == 0 )) && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=non-canonical-runner$' "$TESTROOT/r8-oot.err" || R8_FAIL="${R8_FAIL}oot(rc=$_r8_rc) "
_r8_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R8_CI_CACHE" \
    bash "$R8_OOT/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r8-oot2.out" 2>"$TESTROOT/r8-oot2.err" || _r8_rc=$?
(( _r8_rc == 0 )) && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=non-canonical-runner$' "$TESTROOT/r8-oot2.err" || R8_FAIL="${R8_FAIL}oot-dir(rc=$_r8_rc) "
# (f) GLOBIGNORE set skips cache (prevents glob-truncated poison)
_r8_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" GLOBIGNORE='*.sh' SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r8-gi.out" 2>"$TESTROOT/r8-gi.err" || _r8_rc=$?
(( _r8_rc == 0 )) && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=env$' "$TESTROOT/r8-gi.err" || R8_FAIL="${R8_FAIL}GLOBIGNORE(rc=$_r8_rc) "
# (g) BASH_ENV set skips cache
_r8_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" BASH_ENV=/dev/null SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r8-be.out" 2>"$TESTROOT/r8-be.err" || _r8_rc=$?
(( _r8_rc == 0 )) && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=env$' "$TESTROOT/r8-be.err" || R8_FAIL="${R8_FAIL}BASH_ENV(rc=$_r8_rc) "
# (h) Symlinked out-of-tree runner dir pairing canonical inodes with custom sibling libs must skip
R8_SYM="$TESTROOT/r8-sym"
assert_fixture_dir "$R8_SYM"
mkdir -p "$R8_SYM/scripts/lib"
cp -R "$R2_DIR/scripts/lib/." "$R8_SYM/scripts/lib/"
rm -f "$R8_SYM/scripts/lib/test-selection-cache.sh"
ln -s "$R2_DIR/scripts/test-all.sh" "$R8_SYM/scripts/test-all.sh"
ln -s "$R2_DIR/scripts/lib/test-selection-cache.sh" "$R8_SYM/scripts/lib/test-selection-cache.sh"
_r8_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R8_SYM/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r8-sym.out" 2>"$TESTROOT/r8-sym.err" || _r8_rc=$?
(( _r8_rc == 0 )) && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=non-canonical-runner$' "$TESTROOT/r8-sym.err" || R8_FAIL="${R8_FAIL}sym-dir(rc=$_r8_rc) "
if [[ -z "$R8_FAIL" ]]; then
  pass "8: CI=1 (zero-store), VITEST_SHARD, SOLEUR_INCIDENT_SKIP, GLOBIGNORE, BASH_ENV, --affected-scope=staged, and out-of-tree/symlink-dir runners all skip cache"
else
  fail "8: cross-env/runner isolation failures: $R8_FAIL"
fi

# ---- Row 9: Corrupt / crafted / truncated / symlinked cache records rejected cleanly ----------------
cases=$((cases + 1))
R9_CACHE="$TESTROOT/r9-cache"
assert_fixture_dir "$R9_CACHE"
mkdir -p "$R9_CACHE"
_r9_rc=0
( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R9_CACHE" \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r9-base.out" 2>"$TESTROOT/r9-base.err" || _r9_rc=$?
R9_SEL="$(find "$R9_CACHE/v1" -maxdepth 1 -name '*.sel' 2>/dev/null | head -n 1)"
R9_FAIL=""
if [[ -z "$R9_SEL" || ! -f "$R9_SEL" ]]; then
  R9_FAIL="no-.sel-created "
else
  assert_fixture_dir "$R9_SEL"
  cp "$R9_SEL" "$TESTROOT/r9-good.sel"
  # (a) 1-byte flip in body (cksum mismatch)
  python3 - "$R9_SEL" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read().replace("foo-edge\t0\t", "foo-edge\t1\t", 1)
open(p, "w").write(s)
PY
  _r9_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R9_CACHE" \
      bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r9-a.out" 2>"$TESTROOT/r9-a.err" || _r9_rc=$?
  (( _r9_rc == 0 )) && cmp -s "$TESTROOT/r9-base.out" "$TESTROOT/r9-a.out" \
    && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=miss[[:space:]]+stored=1' "$TESTROOT/r9-a.err" || R9_FAIL="${R9_FAIL}bitflip "
  # (b) crafted `sum<TAB>` line inside body WITH trailer cksum matching the pre-injection
  # prefix (`header + ---BODY---\n`), which is what `_sc_lookup`'s `index($0, "sum\t") == 1 {exit}`
  # hashes — so a framing-relaxed mutant passes cksum and ONLY strict framing rejects it!
  python3 - "$TESTROOT/r9-good.sel" "$R9_SEL" <<'PY'
import subprocess, sys
src, dst = sys.argv[1], sys.argv[2]
lines = open(src).readlines()
pre_inject = []
full_body = []
seen_body = False
for ln in lines:
    if ln.startswith("sum\t"):
        break
    full_body.append(ln)
    if not seen_body:
        pre_inject.append(ln)
        if ln.startswith("---BODY---"):
            seen_body = True
            full_body.append("sum\t0 0\n")
ck = subprocess.check_output(["cksum"], input="".join(pre_inject).encode("utf-8")).decode("utf-8").strip()
with open(dst, "wb") as f:
    f.write("".join(full_body).encode("utf-8"))
    f.write(f"sum\t{ck}\nend\n".encode("utf-8"))
PY
  _r9_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R9_CACHE" \
      bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r9-b.out" 2>"$TESTROOT/r9-b.err" || _r9_rc=$?
  (( _r9_rc == 0 )) && cmp -s "$TESTROOT/r9-base.out" "$TESTROOT/r9-b.out" \
    && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=miss[[:space:]]+stored=1' "$TESTROOT/r9-b.err" || R9_FAIL="${R9_FAIL}crafted-sum "
  # (c) truncated file missing `end`
  grep -v '^end$' "$TESTROOT/r9-good.sel" > "$R9_SEL"
  _r9_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R9_CACHE" \
      bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r9-c.out" 2>"$TESTROOT/r9-c.err" || _r9_rc=$?
  (( _r9_rc == 0 )) && cmp -s "$TESTROOT/r9-base.out" "$TESTROOT/r9-c.out" \
    && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=miss[[:space:]]+stored=1' "$TESTROOT/r9-c.err" || R9_FAIL="${R9_FAIL}truncated "
  # (d) symlinked `.sel` file
  rm -f "$R9_SEL"
  ln -s "$TESTROOT/r9-good.sel" "$R9_SEL"
  _r9_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R9_CACHE" \
      bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r9-d.out" 2>"$TESTROOT/r9-d.err" || _r9_rc=$?
  (( _r9_rc == 0 )) && cmp -s "$TESTROOT/r9-base.out" "$TESTROOT/r9-d.out" \
    && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=miss[[:space:]]+stored=1' "$TESTROOT/r9-d.err" || R9_FAIL="${R9_FAIL}symlink "
fi
if [[ -z "$R9_FAIL" ]]; then
  pass "9: bitflip, cksum-valid crafted sum-in-body, truncated record, and symlinked .sel are all rejected cleanly"
else
  fail "9: integrity/framing failures: $R9_FAIL"
fi

# ---- Row 10: Pre-warmed cache NEVER bypasses runner-changed or _MIN_ALWAYS_ON_DECLARED (Guard 2 #6) -
cases=$((cases + 1))
R10_CACHE="$TESTROOT/r10-cache"
R10_SEEDED="$(seed_valid_sel "$R2_DIR" "scripts/test-all.sh" "$R10_CACHE")"
R10_OUT="$TESTROOT/r10.out"; R10_ERR="$TESTROOT/r10.err"
_r10_rc=0
( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R10_CACHE" \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=scripts/test-all.sh ) >"$R10_OUT" 2>"$R10_ERR" || _r10_rc=$?
# Also test pre-warmed cache for README.md: first verify positive-control HIT with normal floor
# (proving seed_valid_sel's key matches test-all.sh's exact `$-` / envfp), then verify refusal
# (rc=4, never serving the cache) when _MIN_ALWAYS_ON_DECLARED floor is breached.
R10_CACHE2="$TESTROOT/r10-cache2"
R10_SEEDED2="$(seed_valid_sel "$R2_DIR" "README.md" "$R10_CACHE2")"
_r10_ctrl_rc=0
( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R10_CACHE2" \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r10ctrl.out" 2>"$TESTROOT/r10ctrl.err" || _r10_ctrl_rc=$?
_r10_rc2=0
( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R10_CACHE2" MINI_MIN_ALWAYS_ON=99 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r10b.out" 2>"$TESTROOT/r10b.err" || _r10_rc2=$?
if [[ -f "$R10_SEEDED" && -f "$R10_SEEDED2" ]] && (( _r10_ctrl_rc == 0 && _r10_rc == 0 && _r10_rc2 == 4 )) \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=hit' "$TESTROOT/r10ctrl.err" \
   && grep -qE '^AFFECTED_FALLBACK[[:space:]]+reason=runner-changed$' "$R10_OUT" \
   && ! grep -q '^SELECTION_CACHE' "$R10_ERR" \
   && grep -qE '^AFFECTED_UNRESOLVED[[:space:]]+reason=below-floor' "$TESTROOT/r10b.out" \
   && ! grep -q '^SELECTION_CACHE' "$TESTROOT/r10b.err"; then
  pass "10: pre-warmed caches (key parity verified via HIT control) never bypass runner-changed or _MIN_ALWAYS_ON_DECLARED"
else
  fail "10: ctrl_rc=$_r10_ctrl_rc rc=$_r10_rc rc2=$_r10_rc2 ctrl_err=[$(cat "$TESTROOT/r10ctrl.err")] out1=[$(cat "$R10_OUT")] out2=[$(cat "$TESTROOT/r10b.out")]"
fi

# ---- Row 11: Kill switches (SOLEUR_SELECTION_CACHE=0 and SOLEUR_AFFECTED_DERIVE_CACHE=0) ------------
cases=$((cases + 1))
_r11a_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE=0 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r11a.out" 2>"$TESTROOT/r11a.err" || _r11a_rc=$?
_r11b_rc=0; ( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_AFFECTED_DERIVE_CACHE=0 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r11b.out" 2>"$TESTROOT/r11b.err" || _r11b_rc=$?
if (( _r11a_rc == 0 && _r11b_rc == 0 )) \
   && cmp -s "$R2_OUT1" "$TESTROOT/r11a.out" \
   && cmp -s "$R2_OUT1" "$TESTROOT/r11b.out" \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=off[[:space:]]+reason=disabled$' "$TESTROOT/r11a.err" \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=off[[:space:]]+reason=disabled$' "$TESTROOT/r11b.err"; then
  pass "11: SOLEUR_SELECTION_CACHE=0 and SOLEUR_AFFECTED_DERIVE_CACHE=0 bypass cache (state=off)"
else
  fail "11: rc_a=$_r11a_rc rc_b=$_r11b_rc err_a=[$(cat "$TESTROOT/r11a.err")] err_b=[$(cat "$TESTROOT/r11b.err")]"
fi

# ---- Row 12: Read-only / unwritable cache dir degrades advisably ------------------------------------
cases=$((cases + 1))
R12_CACHE="$TESTROOT/r12-ro"
assert_fixture_dir "$R12_CACHE"
mkdir -p "$R12_CACHE"
chmod 500 "$R12_CACHE"
_r12_rc=0
( cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R12_CACHE" \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r12.out" 2>"$TESTROOT/r12.err" || _r12_rc=$?
chmod 700 "$R12_CACHE"
_r12_notes=$(grep -c '^\[selection-cache\]' "$TESTROOT/r12.err" 2>/dev/null || true)
if (( _r12_rc == 0 )) && cmp -s "$R2_OUT1" "$TESTROOT/r12.out" \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=miss[[:space:]]+stored=0[[:space:]]+reason=unwritable' "$TESTROOT/r12.err" \
   && (( _r12_notes == 1 )); then
  pass "12: read-only cache dir degrades advisably (rc=0, byte-identical stdout, stored=0, notes=$_r12_notes)"
else
  fail "12: rc=$_r12_rc notes=$_r12_notes err=[$(cat "$TESTROOT/r12.err")]"
fi

# ---- Row 13: Mid-flight TOCTOU protection before atomic commit & unset/empty SUITE_GLOBS under set -u
cases=$((cases + 1))
R13_CACHE="$TESTROOT/r13-cache"
assert_fixture_dir "$R13_CACHE"
mkdir -p "$R13_CACHE"
_r13_rc=0
_r13_err="$TESTROOT/r13.err"
_r13_sh="$TESTROOT/r13-run.sh"
cat > "$_r13_sh" <<'SH'
#!/usr/bin/env bash
set -uo pipefail
R2_WT="$1"
R13_CACHE="$2"
cd "$R2_WT" || exit 2
# shellcheck source=/dev/null
source "$R2_WT/scripts/lib/test-selection-cache.sh" || exit 2
# Verify unset AND empty SUITE_GLOBS under set -euo pipefail return 1 cleanly without aborting.
# Explicit sentinel exit 42 discriminates clean return 1 from a set -u abort (which exits 1).
_u_rc=0
( set -euo pipefail; unset SUITE_GLOBS; _SC_ROOT="$R2_WT"; if _sc_is_clean; then exit 92; else exit 42; fi ) || _u_rc=$?
(( _u_rc == 42 )) || exit 91
_e_rc=0
( set -euo pipefail; SUITE_GLOBS=(); _SC_ROOT="$R2_WT"; if _sc_is_clean; then exit 94; else exit 42; fi ) || _e_rc=$?
(( _e_rc == 42 )) || exit 93
# shellcheck disable=SC2034 # consumed by sourced _sc_try_serve/_sc_store
_PRINT_SELECTION=1; _PRINT_PATHS_REQ=1; _PRINT_PATHS="README.md"
# shellcheck disable=SC2034
TEST_GROUP="all"; _PRINT_AFFECTED=0; _FULL_GATE=0; _AFF_SCOPE="branch"
# shellcheck disable=SC2034
_aff_fallback=""; _aff_ready=1; _aff_cmd_records=1
# shellcheck disable=SC2034
SUITE_GLOBS=( "scripts/lib/*.test.sh" )
# shellcheck disable=SC2329 # invoked indirectly by sourced _sc_store
_aff_print_selection_stream() {
  printf 'AFFECTED_SELECTED\talways-a\t1\talways_on\t\n'
  printf 'AFFECTED_SUMMARY selected=1 of=1 always_on=1 edge=0 fallback=none\n'
}
export SOLEUR_SELECTION_CACHE_DIR="$R13_CACHE"
# shellcheck disable=SC2034
_SC_RUNNER="$R2_WT/scripts/test-all.sh"
_sc_try_serve >/dev/null || true
printf 'mid-flight\n' > "$R2_WT/toctou-dirty.txt"
_sc_store
SH
env "${ENV_SCRUB[@]}" bash "$_r13_sh" "$R2_WT" "$R13_CACHE" 2>"$_r13_err" || _r13_rc=$?
rm -f "$R2_WT/toctou-dirty.txt"
_r13_files="$(find "$R13_CACHE" -type f 2>/dev/null || true)"
if (( _r13_rc == 0 )) && [[ -z "$_r13_files" ]] \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=miss[[:space:]]+stored=0[[:space:]]+reason=toctou' "$_r13_err"; then
  pass "13: mid-flight TOCTOU aborts commit (stored=0 reason=toctou) and unset/empty SUITE_GLOBS return 1 cleanly under set -euo pipefail"
else
  fail "13: rc=$_r13_rc files=[$_r13_files] err=[$(cat "$_r13_err")]"
fi

# ---- Row 14: affected-prepass-bench.sh protects ADR-242 Decision 16 (comment-stripped anchor) -------
cases=$((cases + 1))
_r14_code="$TESTROOT/r14-bench.sh"
awk '!/^[[:space:]]*#/' "$BENCH" > "$_r14_code"
if grep -qE '^[[:space:]]*env\["SOLEUR_SELECTION_CACHE"\][[:space:]]*=[[:space:]]*"0"' "$_r14_code"; then
  pass "14: affected-prepass-bench.sh disables selection cache (SOLEUR_SELECTION_CACHE=0) in run_timed"
else
  fail "14: affected-prepass-bench.sh missing SOLEUR_SELECTION_CACHE=0 assignment"
fi

# ---- Row 15 (Guard 3): test-affected-kb-consumers.test.sh signal-exit traps -------------------------
cases=$((cases + 1))
R15_FAIL=""
R15_TRAP_SNIP="$TESTROOT/r15-traps.sh"
awk '
  /^assert_fixture_dir "\$TESTROOT"$/ { in_blk=1; next }
  in_blk && /^$/ { exit }
  in_blk { print }
' "$KB_SUITE" > "$R15_TRAP_SNIP"
if [[ ! -s "$R15_TRAP_SNIP" ]]; then
  R15_FAIL="trap-extract-empty "
else
  for _sig_pair in "TERM:143" "INT:130" "HUP:129"; do
    _sig="${_sig_pair%%:*}"
    _want="${_sig_pair##*:}"
    _r15_ready="$TESTROOT/r15-${_sig}.ready"
    _r15_out="$TESTROOT/r15-${_sig}.out"
    _r15_root="$TESTROOT/r15-${_sig}.root"
    assert_fixture_dir "$_r15_root"
    mkdir -p "$_r15_root"
    printf 'sentinel\n' > "$_r15_root/oracle.py"
    _r15_script="$TESTROOT/r15-${_sig}.sh"
    cat > "$_r15_script" <<'SH'
#!/usr/bin/env bash
set -uo pipefail
TESTROOT="$1"
READY="$2"
SH
    cat "$R15_TRAP_SNIP" >> "$_r15_script"
    cat >> "$_r15_script" <<'SH'
printf 'ready\n' > "$READY"
sleep 10 &
_sp=$!
wait "$_sp" || true
printf 'CONTINUED_AFTER_SIGNAL\n'
SH
    _r15_rc=0
    python3 - "$_r15_script" "$_r15_root" "$_r15_ready" "$_r15_out" "$_sig" <<'PY' || _r15_rc=$?
import os, signal, subprocess, sys, time
script, root, ready, out_p, sig_name = sys.argv[1:6]
sig = getattr(signal, "SIG" + sig_name)
# Reset inherited SIG_IGN / masks (e.g. when the test suite itself is launched via
# `setsid nohup ... &` in ready-ratchet-lane-launch): POSIX bash refuses to trap
# a signal that was ignored on entry.
for s in (signal.SIGINT, signal.SIGHUP, signal.SIGTERM):
    signal.signal(s, signal.SIG_DFL)
signal.pthread_sigmask(signal.SIG_UNBLOCK, {signal.SIGINT, signal.SIGHUP, signal.SIGTERM})
with open(out_p, "wb") as o:
    p = subprocess.Popen(["bash", script, root, ready], stdout=o, stderr=subprocess.STDOUT, start_new_session=True)
    try:
        ready_ok = False
        for _ in range(50):
            if os.path.exists(ready):
                ready_ok = True
                break
            time.sleep(0.1)
        if not ready_ok:
            sys.exit(97)
        p.send_signal(sig)
        rc = p.wait(timeout=10)
    finally:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        if p.poll() is None:
            p.wait()
sys.exit(rc if rc >= 0 else 128 - rc)
PY
    if (( _r15_rc != _want )) || [[ -d "$_r15_root" ]] || grep -q '^CONTINUED_AFTER_SIGNAL$' "$_r15_out"; then
      R15_FAIL="${R15_FAIL}${_sig}(rc=$_r15_rc,want=$_want,dir=$([[ -d "$_r15_root" ]] && echo exists || echo gone),out=$(cat "$_r15_out")) "
    fi
  done
fi
if [[ -z "$R15_FAIL" ]]; then
  pass "15: test-affected-kb-consumers.test.sh traps exit cleanly on TERM(143)/INT(130)/HUP(129), delete TESTROOT, zero continuation"
else
  fail "15: signal-exit trap failures: $R15_FAIL"
fi

# ---- Row 16 (Guard 3): --print-selection watchdog kills stalled run + real grandchild (masked, unmasked, & --enumerate-commands stall)
cases=$((cases + 1))
R16_OUT="$TESTROOT/r16.out"; R16_ERR="$TESTROOT/r16.err"
R16B_OUT="$TESTROOT/r16b.out"; R16B_ERR="$TESTROOT/r16b.err"
R16C_OUT="$TESTROOT/r16c.out"; R16C_ERR="$TESTROOT/r16c.err"
R16C_CACHE="$TESTROOT/r16c-cache"
assert_fixture_dir "$R16C_CACHE"
mkdir -p "$R16C_CACHE"
_r16_t0="$(date +%s)"
_r16_rc=0
env "${ENV_SCRUB[@]}" python3 - "$R2_DIR" "$R16_OUT" "$R16_ERR" "$R16B_OUT" "$R16B_ERR" "$R16C_OUT" "$R16C_ERR" "$R16C_CACHE" <<'PY' || _r16_rc=$?
import os, signal, subprocess, sys, time
repo, out_a, err_a, out_b, err_b, out_c, err_c, cache_c = sys.argv[1:9]

def run_case(name, mask_term, extra_env, out_p, err_p, want_rcs):
    base_env = dict(os.environ)
    base_env["SOLEUR_DISABLE_SESSION_STATE"] = "1"
    base_env["SOLEUR_ENUM_DEADLINE_S"] = "2"
    base_env.update(extra_env)
    if mask_term:
        signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGTERM})
        sigblk_hex = None
        with open("/proc/self/status", "r", encoding="utf-8") as f:
            for ln in f:
                if ln.startswith("SigBlk:"):
                    sigblk_hex = ln.split(":", 1)[1].strip()
                    break
        if sigblk_hex is None or (int(sigblk_hex, 16) & (1 << (signal.SIGTERM - 1))) == 0:
            sys.stderr.write(f"FATAL: SigBlk did not mask SIGTERM (got {sigblk_hex})\n")
            sys.exit(99)
    else:
        signal.pthread_sigmask(signal.SIG_UNBLOCK, {signal.SIGTERM})
    with open(out_p, "wb") as o, open(err_p, "wb") as e:
        p = subprocess.Popen(
            ["bash", os.path.join(repo, "scripts/test-all.sh"), "--print-selection", "--paths=README.md"],
            cwd=repo, stdout=o, stderr=e, env=base_env, start_new_session=True
        )
        try:
            rc = p.wait(timeout=25)
        except subprocess.TimeoutExpired:
            os.killpg(p.pid, signal.SIGKILL)
            p.wait()
            sys.exit(124)
    pg_alive = False
    for _ in range(30):
        try:
            os.killpg(p.pid, 0)
            pg_alive = True
            time.sleep(0.05)
        except ProcessLookupError:
            pg_alive = False
            break
    if pg_alive:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    if rc not in want_rcs:
        sys.stderr.write(f"{name}: expected rc in {want_rcs}, got {rc}\n")
        sys.exit(88)
    if pg_alive:
        sys.stderr.write(f"{name}: grandchild process survived watchdog SIGKILL\n")
        sys.exit(89)

# (a) Masked SIGTERM on parent: watchdog SIGSTOPs parent, SIGKILLs real grandchild (bash -> sleep), SIGKILLs parent (rc == -9)
run_case("masked", True, {"SOLEUR_SELECTION_CACHE": "0", "MINI_PARENT_SLEEP": "120"}, out_a, err_a, {-signal.SIGKILL})
# (b) Unmasked SIGTERM on parent with TERM-resistant grandchild: SIGSTOP prevents 143/137 disarm race -> rc == -9
run_case("unmasked-term-resistant", False, {"SOLEUR_SELECTION_CACHE": "0", "MINI_PARENT_SLEEP": "120", "MINI_GRACE_TRAP_TERM": "1"}, out_b, err_b, {-signal.SIGKILL})
# (c) Unmasked SIGTERM with TERM-receptive --enumerate-commands stall (`|| _aff_enum_rc=$?`):
# SIGSTOP prevents parent from unwinding to fallback=enumerate-unavailable + exit 0 or writing cache
run_case("enum-stall", False, {"SOLEUR_SELECTION_CACHE_DIR": cache_c, "MINI_ENUM_SLEEP": "120"}, out_c, err_c, {-signal.SIGKILL})
sys.exit(0)
PY
_r16_dt=$(( $(date +%s) - _r16_t0 ))
_r16c_files="$(find "$R16C_CACHE" -name '*.sel' 2>/dev/null || true)"
if (( _r16_rc == 0 && _r16_dt < 60 )) \
   && [[ -z "$_r16c_files" ]] \
   && grep -q '^ERROR: enumerate deadline exceeded' "$R16_ERR" \
   && grep -q '^ERROR: enumerate deadline exceeded' "$R16B_ERR" \
   && grep -q '^ERROR: enumerate deadline exceeded' "$R16C_ERR"; then
  pass "16: --print-selection watchdog killed stalled runs + grandchildren (masked, unmasked TERM-resistant, and --enumerate-commands stall; zero cache write) in ${_r16_dt}s"
else
  fail "16: rc=$_r16_rc dt=${_r16_dt}s c_files=[$_r16c_files] err_a=[$(cat "$R16_ERR")] err_b=[$(cat "$R16B_ERR")] err_c=[$(cat "$R16C_ERR")]"
fi

# ---- Row 17 (Guard 3): _provisional_scratch_exit disarms _ENUM_WD_PID & clean $() capture -----------
cases=$((cases + 1))
_r17_t0="$(date +%s)"
_r17_rc=0
_r17_cap=""
_r17_cap="$(cd "$R2_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_ENUM_DEADLINE_S=30 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md 2>/dev/null)" || _r17_rc=$?
_r17_dt=$(( $(date +%s) - _r17_t0 ))
_r17_code="$TESTROOT/r17-runner.sh"
awk '!/^[[:space:]]*#/' "$RUNNER" > "$_r17_code"
if (( _r17_rc == 0 && _r17_dt < 15 )) \
   && grep -qE '^AFFECTED_SUMMARY selected=' <<<"$_r17_cap" \
   && grep -qE '^_provisional_scratch_exit\(\)[[:space:]]*\{.*_enum_wd_disarm.*\}' "$_r17_code" \
   && grep -qE '^trap _provisional_scratch_exit EXIT$' "$_r17_code"; then
  pass "17: _provisional_scratch_exit invokes _enum_wd_disarm (keeping EXIT anchor intact) and \$() capture finishes in ${_r17_dt}s"
else
  fail "17: rc=$_r17_rc dt=${_r17_dt}s cap=[$_r17_cap]"
fi

# ---- Row 18: test-affected-kb-consumers.test.sh Row 1 captures stderr & parses SELECTION_CACHE ------
cases=$((cases + 1))
_r18_code="$TESTROOT/r18-kb.sh"
awk '!/^[[:space:]]*#/' "$KB_SUITE" > "$_r18_code"
if grep -qE 'ROWS_ERR="\$TESTROOT/rows\.err"' "$_r18_code" \
   && grep -qE 'awk .*SELECTION_CACHE.*"\$ROWS_ERR"' "$_r18_code"; then
  pass "18: test-affected-kb-consumers.test.sh captures Row 1 stderr to rows.err and parses SELECTION_CACHE"
else
  fail "18: test-affected-kb-consumers.test.sh missing ROWS_ERR / SELECTION_CACHE parser"
fi

# ---- Row 19 (Structural P2-2): gitignored file matching real SUITE_GLOBS bypasses cache -------------
cases=$((cases + 1))
R19_DIR="$TESTROOT/r19"
make_mini_repo "$R19_DIR"
mkdir -p "$R19_DIR/.claude/hooks"
printf '.claude/hooks/ignored-*.test.sh\n' >> "$R19_DIR/.gitignore"
g "$R19_DIR" add .gitignore
g "$R19_DIR" commit -qm "ignore real SUITE_GLOBS pattern"
# Warm cache cleanly first
_r19_rc1=0
( cd "$R19_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R19_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r19-1.out" 2>"$TESTROOT/r19-1.err" || _r19_rc1=$?
# Plant a gitignored *.test.sh file matching real SUITE_GLOBS entry `.claude/hooks/*.test.sh`
printf '#!/usr/bin/env bash\nexit 0\n' > "$R19_DIR/.claude/hooks/ignored-extra.test.sh"
_r19_rc2=0
( cd "$R19_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R19_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r19-2.out" 2>"$TESTROOT/r19-2.err" || _r19_rc2=$?
rm -f "$R19_DIR/.claude/hooks/ignored-extra.test.sh"
if (( _r19_rc1 == 0 && _r19_rc2 == 0 )) \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=miss[[:space:]]+stored=1' "$TESTROOT/r19-1.err" \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=dirty-tree$' "$TESTROOT/r19-2.err"; then
  pass "19: gitignored .claude/hooks/*.test.sh matching real SUITE_GLOBS bypasses selection cache (result=skip reason=dirty-tree)"
else
  fail "19: rc1=$_r19_rc1 rc2=$_r19_rc2 err1=[$(cat "$TESTROOT/r19-1.err")] err2=[$(cat "$TESTROOT/r19-2.err")]"
fi

# ---- Row 20 (#13221): the compatibility level is part of the key ------------------------------------
# BASH_COMPAT changes what the extraction patterns match, so a selection made under one level is not served to another.
cases=$((cases + 1))
_r20="$( unset BASH_COMPAT
  # shellcheck source=/dev/null
  source "$CACHELIB"; _SC_ROOT="$R2_DIR"
  _a="$(_sc_key tree README.md)"; _b="$(_sc_key tree README.md)"; BASH_COMPAT=4.2; _c="$(_sc_key tree README.md)"
  [[ -n "$_a" && "$_a" == "$_b" && -n "$_c" ]] || { echo "no stable key: '$_a' '$_b' '$_c'"; exit 0; }
  [[ "$_a" != "$_c" ]] && echo differs || echo same )"
if [[ "$_r20" == "differs" ]]; then pass "20: another BASH_COMPAT gives another selection key"; else fail "20: ${_r20:0:200}"; fi

# ---- Rows 21-30 (#14651): a tool that dies under the affected walk ends in the full battery ---------------
# The real runner, with its own errexit, in the mini repository. The stand-in kills itself ONCE, on the call that carries the
# target feed's arguments, and says so in a log outside the repository; every other call reaches the real tool. A `grep` that
# died on its very first call would be spent in the runner's bare-repository check.
KB="$TESTROOT/kill-bin"
standin_once() { # standin_once <tool> <match> <command to run on the one hit>
  local _real; _real="$(command -v "$1")" || return 1
  assert_fixture_dir "$KB"
  rm -rf "$KB"; mkdir -p "$KB"
  { printf '#!/usr/bin/env bash\ncase "$*" in *%q*) if [ ! -e %q ]; then echo hit > %q; %s; fi ;; esac\nexec %q "$@"\n' \
      "$2" "$KB/log" "$KB/log" "$3" "$_real"; } > "$KB/$1"
  chmod +x "$KB/$1"
}
mini_sel() { # mini_sel <out> <err> <dir> [env...] : one --print-selection run; prints its status
  local _o="$1" _e="$2" _d="$3" _rc=0; shift 3
  assert_fixture_dir "$_o"
  ( cd "$_d" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 "$@" \
      bash "$_d/scripts/test-all.sh" --print-selection --paths=README.md ${MINI_ARGV:+"$MINI_ARGV"} ) >"$_o" 2>"$_e" || _rc=$?
  printf '%s' "$_rc"
}
# How many derive records name the suite whose file breaks. The two suites classified before it store theirs, and should.
rec_count() { { grep -rlx --include='*.rec' $'label\tfoo-edge' "$1/.soleur" 2>/dev/null || true; } | wc -l | tr -d ' '; }
_kill='kill -KILL $$'
K_DIR="$TESTROOT/rk"; make_mini_repo "$K_DIR"
assert_fixture_dir "$K_DIR"
k_reset() { rm -rf "$K_DIR/.soleur" "$K_DIR/.git/soleur-cache"; }   # both caches of the fixture repository
KO="$TESTROOT/k.out"; KE="$TESTROOT/k.err"
kill_row() { # kill_row <id> <tool> <match> <on hit> <status> <text on stderr>
  local _rc _rc2 _n _n2 _fb _bad
  k_reset
  standin_once "$2" "$3" "$4" || { fail "$1: no $2 on PATH"; return 0; }
  _rc="$(mini_sel "$KO" "$KE" "$K_DIR" PATH="$KB:$PATH")"; _n="$(rec_count "$K_DIR")"
  _fb="$(grep 'AFFECTED_FALLBACK' "$KO" || true)"
  _rc2="$(mini_sel "$KO.2" "$KE.2" "$K_DIR")"; _n2="$(rec_count "$K_DIR")"
  # Each condition has a name, so that a red row says which one failed.
  _bad=""
  ok() { local _w="$1"; shift; "$@" || _bad+=" $_w"; }
  no() { local _w="$1"; shift; if "$@"; then _bad+=" $_w"; fi; }
  ok stand-in-hit test -s "$KB/log"
  ok status test "$_rc" == 0
  ok fallback-line test "$_fb" == $'AFFECTED_FALLBACK\treason=extraction-failed\tstatus='"$5"$'\tat=scripts/foo.test.sh'
  ok summary grep -qE '^AFFECTED_SUMMARY selected=all .*fallback=extraction-failed$' "$KO"
  no selected-rows grep -q '^AFFECTED_SELECTED' "$KO"
  ok file-on-stderr grep -qF "scripts/foo.test.sh" "$KE"
  ok advice grep -qF "$6" "$KE"
  # Words that battery-refusal-wait.sh reads as "do not wait".
  no stop-words grep -qE 'AFFECTED_FALLBACK|AFFECTED_UNRESOLVED|\[FAIL\]|\[KILLED\]|command not found|mise ERROR' "$KE"
  no staged-advice grep -qF 'commit again' "$KE"
  no goes-on-advice grep -qF 'goes on as the full battery' "$KE"
  ok selection-not-stored grep -qE '^SELECTION_CACHE.*stored=0.*reason=not-ready' "$KE"
  ok no-record test "$_n" == 0
  ok next-status test "$_rc2" == 0
  ok next-record test "$_n2" == 1
  ok next-stored grep -qE '^SELECTION_CACHE.*result=miss.*stored=1' "$KE.2"
  ok next-fallback grep -qE '^AFFECTED_SUMMARY .*fallback=none$' "$KO.2"
  ok next-selected grep -q '^AFFECTED_SELECTED' "$KO.2"
  if [[ -z "$_bad" ]]; then
    pass "$1: $2 ($4) degrades to the full battery, stores nothing, and the next run selects normally"
  else
    fail "$1: failed:$_bad; rc=$_rc/$_rc2 records=$_n/$_n2 out=[$(cat "$KO")] err=[$(tail -6 "$KE")] next=[$(tail -2 "$KE.2")]"
  fi
}
_t_sig='run the same command again, once'; _t_oth='(status 2); run the same command once more. If the same status and file come back, it is a real fault'
cases=$((cases + 1)); kill_row 21 grep 'load[[:space:]]+' "$_kill" 137 "$_t_sig"
cases=$((cases + 1)); kill_row 22 sed '(require|import)' "$_kill" 137 "$_t_sig"
cases=$((cases + 1)); kill_row 23 sort '-u' "$_kill" 137 "$_t_sig"
cases=$((cases + 1)); kill_row 24 grep 'load[[:space:]]+' 'exit 2' 2 "$_t_oth"

# 25: the broken suite comes FIRST in the stream, so nothing is selected yet: that must not read as "zero selected" (exit 4).
cases=$((cases + 1))
k_reset; standin_once grep 'load[[:space:]]+' "$_kill"
_r25="$(mini_sel "$KO" "$KE" "$K_DIR" PATH="$KB:$PATH" MINI_FOO_FIRST=1)"
_r25b="$(mini_sel "$KO.2" "$KE.2" "$K_DIR" MINI_FOO_FIRST=1)"
if [[ -s "$KB/log" && "$_r25" == 0 && "$_r25b" == 0 ]] && grep -qF 'reason=extraction-failed' "$KO" && ! grep -q 'zero-selected' "$KO" \
   && [[ "$(grep -c '^\[affected\] scripts/foo.test.sh: ' "$KE")" == 1 ]] && grep -qE 'fallback=none$' "$KO.2"; then
  pass "25: a broken read before the first selected suite is a fallback, not a zero-selected refusal, and is reported once"
else
  fail "25: rc=$_r25/$_r25b out=[$(cat "$KO")] err=[$(tail -4 "$KE")]"
fi

# 26: the line about the commit is there under the staged scope only (rows 21-24 check that it is absent under `branch`).
cases=$((cases + 1))
_r26=""
for _hit in "$_kill" 'exit 2'; do
  k_reset; standin_once grep 'load[[:space:]]+' "$_hit"
  MINI_ARGV=--affected-scope=staged mini_sel "$KO" "$KE" "$K_DIR" PATH="$KB:$PATH" >/dev/null
  _r26+="$(grep -oE 'If a commit hook started this run: (nothing is wrong with the commit; stop this run and commit again|stop this run and commit again, once; if the same status and file come back, fix that first)' "$KE" | tr '\n' ';')"
done
if [[ "$_r26" == 'If a commit hook started this run: nothing is wrong with the commit; stop this run and commit again;If a commit hook started this run: stop this run and commit again, once; if the same status and file come back, fix that first;' ]]; then
  pass "26: under the staged scope the message says what to do with the commit"
else
  fail "26: '$_r26' err=[$(tail -4 "$KE")]"
fi

# 27: both caches off changes nothing about the answer.
cases=$((cases + 1))
k_reset; standin_once sort '-u' "$_kill"
_r27="$(mini_sel "$KO" "$KE" "$K_DIR" PATH="$KB:$PATH" SOLEUR_SELECTION_CACHE=0 SOLEUR_AFFECTED_DERIVE_CACHE=0)"
_r27b="$(mini_sel "$KO.2" "$KE.2" "$K_DIR" SOLEUR_SELECTION_CACHE=0 SOLEUR_AFFECTED_DERIVE_CACHE=0)"
if [[ -s "$KB/log" && "$_r27" == 0 && "$_r27b" == 0 && "$(rec_count "$K_DIR")" == 0 ]] && grep -qF 'reason=extraction-failed' "$KO" && grep -qE 'fallback=none$' "$KO.2"; then
  pass "27: with both caches off a killed tool degrades and a healthy run selects"
else
  fail "27: rc=$_r27/$_r27b out=[$(cat "$KO")] next=[$(cat "$KO.2")]"
fi

# 28: a cache hit whose last awk prints one row and dies must be a miss: the fresh selection is printed, whole, and the
# partial row is seen nowhere. The healthy hit before it shows that the record was served.
cases=$((cases + 1))
k_reset
mini_sel "$KO" "$KE" "$K_DIR" >/dev/null
mini_sel "$KO.2" "$KE.2" "$K_DIR" >/dev/null
standin_once awk '/^---BODY---$/ {p=1' "printf 'AFFECTED_SELECTED\\tpartial-row\\n'; $_kill"
_r28="$(mini_sel "$KO.3" "$KE.3" "$K_DIR" PATH="$KB:$PATH")"
if [[ -s "$KB/log" && "$_r28" == 0 ]] && grep -qE '^SELECTION_CACHE.*result=hit' "$KE.2" && cmp -s "$KO" "$KO.2" && cmp -s "$KO" "$KO.3" \
   && grep -qE '^SELECTION_CACHE.*result=miss' "$KE.3"; then
  pass "28: a hit whose replay dies is a miss and prints a fresh, whole selection"
else
  fail "28: rc=$_r28 hits=$(cat "$KB/log" 2>/dev/null) out=[$(cat "$KO.3")] err=[$(tail -3 "$KE.3")]"
fi

# 30 (stands here because it uses the cache that 28 filled): the same awk that ends well and prints nothing. bash can also hand back an empty text with status 0 when it gets no
# descriptor for the capture, so an empty body is a miss, whatever the status says.
cases=$((cases + 1))
standin_once awk '/^---BODY---$/ {p=1' 'exit 0'
_r30="$(mini_sel "$KO.4" "$KE.4" "$K_DIR" PATH="$KB:$PATH")"
if [[ -s "$KB/log" && "$_r30" == 0 ]] && cmp -s "$KO" "$KO.4" && grep -qE '^SELECTION_CACHE.*result=miss' "$KE.4"; then
  pass "30: a hit whose replay is empty is a miss"
else
  fail "30: rc=$_r30 hits=$(cat "$KB/log" 2>/dev/null) out=[$(cat "$KO.4")] err=[$(tail -3 "$KE.4")]"
fi

# 29: a commit hook runs the affected tests under the staged scope, without the print flag. There the advice is to stop this run,
# so the sentence "let it finish" must be absent (the fan-out suite checks that a branch run has it).
cases=$((cases + 1))
k_reset; standin_once grep 'load[[:space:]]+' "$_kill"
printf 'changed\n' >> "$K_DIR/README.md"; g "$K_DIR" add README.md
_r29=0
( cd "$K_DIR" && env "${ENV_SCRUB[@]}" SOLEUR_DISABLE_SESSION_STATE=1 PATH="$KB:$PATH" \
    bash scripts/test-all.sh --affected --affected-scope=staged ) >"$KO" 2>"$KE" || _r29=$?
if [[ -s "$KB/log" ]] && grep -qF 'nothing is wrong with the commit; stop this run and commit again' "$KE" && ! grep -qF 'goes on as the full battery' "$KE"; then
  pass "29: under the staged scope the run is not told to finish"
else
  fail "29: rc=$_r29 hits=$(cat "$KB/log" 2>/dev/null) out=[$(tail -3 "$KO")] err=[$(tail -6 "$KE")]"
fi

printf '\n=== Results: %s passed, %s failed (%s cases) ===\n' "$PASS" "$FAIL" "$cases"

# ANTI-VACUITY FLOOR (AP-023) — call-site `cases` count; raise in lockstep when adding rows.
MIN_CASES=30
if (( cases < MIN_CASES )); then
  printf 'FAIL: only %s cases ran (expected >= %s)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
(( FAIL == 0 ))
