#!/usr/bin/env bash
# test-selection-cache.test.sh — Guard Contract & mutation battery for #14437:
#   - Guard 2: shared tree-keyed selection cache (scripts/lib/test-selection-cache.sh)
#   - Guard 3: signal-exit hygiene (scripts/test-affected-kb-consumers.test.sh) and
#              --print-selection deadline watchdog (scripts/test-all.sh)
#
# PROPERTY.
#   1. Clean-tree, branch-scope, non-CI, non-VITEST_SHARD, non-SOLEUR_INCIDENT_SKIP,
#      canonical-runner `test-all.sh --print-selection --paths=<P>` (`TEST_GROUP=all`,
#      non-fallback) caches its stdout under `<git-common-dir>/soleur-cache/selection/v1/`
#      keyed on (schema, HEAD^{tree}, paths, envfp). Linked worktrees and distinct merge
#      commits over the same tree hit with byte-identical stdout, skipping enumerate/derive.
#      Dirty trees, untracked files, dirty submodules, cross-env flags, out-of-tree runners,
#      corrupt/truncated/symlinked records, fallback runs, and kill switches all fail closed
#      to fresh derivation without poisoning the cache.
#   2. `scripts/test-affected-kb-consumers.test.sh` exits immediately on HUP/INT/TERM
#      (129/130/143), running cleanup once and executing zero post-kill lines, and captures
#      Row 1 stderr to surface `SELECTION_CACHE` telemetry.
#   3. `scripts/test-all.sh --print-selection` arms `_ENUM_WD_PID` so stalled runs terminate
#      via SIGKILL even under masked SIGTERM, while normal captured runs disarm cleanly
#      without holding stdout pipes open.
#
# AUTHORING (work/SKILL.md): never `producer | grep -q` under pipefail; capture rc on its own
# line; `cases` is incremented at the call site; canonical `assert_fixture_dir`.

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
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' "$1" >&2; exit 2 ;;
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

# Helper: scrub ambient git/CI/runner env vars when invoking a fixture runner.
ENV_SCRUB="-u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_COMMON_DIR -u GIT_OBJECT_DIRECTORY -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_CONFIG -u GIT_CONFIG_COUNT -u GIT_CONFIG_PARAMETERS -u CI -u GITHUB_EVENT_NAME -u TEST_GROUP -u SCRIPTS_SHARD -u VITEST_SHARD -u SOLEUR_TEST_FORCE_ALL -u SOLEUR_INCIDENT_SKIP -u SOLEUR_AFFECTED_DERIVE_CACHE -u SOLEUR_SELECTION_CACHE -u SOLEUR_SELECTION_CACHE_DIR -u SOLEUR_ENUM_DEADLINE_S"

# Helper: git with synthetic identity.
g() { git -C "$1" -c user.email=suite@example.com -c user.name=suite "${@:2}"; }

# Build a miniature canonical fixture repo at <dir> that uses a real trimmed copy of scripts/test-all.sh
# (containing the live pre-pass + watchdog + selection-cache wiring) and the LIVE scripts/lib/test-selection-cache.sh.
# Why trimmed? Running all 879 live registrations in every fixture case would take minutes; trimming the
# registration tail while keeping the real runner preamble, watchdog, affected pre-pass, and selection-cache
# lib tests the EXACT shipped code paths in < 1 s per case.
make_mini_repo() {
  local dir="$1"
  assert_fixture_dir "$dir"
  mkdir -p "$dir/scripts/lib"
  git init -q -b main "$dir"

  # Copy live libs needed by the pre-pass.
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

  # Minimal declarations libs: keep _MIN_ALWAYS_ON_DECLARED satisfied via 2 always-on + lowered floor in the
  # trimmed runner copy (and 1 edge suite for scripts/foo.sh).
  cat > "$dir/scripts/lib/test-relevance-paths.sh" <<'EOF'
RELEVANCE_PATHS_LOADED=1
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

  # Synthesized suite files, .gitignore (.soleur/ matches real repo), and probe targets.
  printf '.soleur/\n' > "$dir/.gitignore"
  printf 'readme\n' > "$dir/README.md"
  printf '#!/usr/bin/env bash\necho foo\n' > "$dir/scripts/foo.sh"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/scripts/foo.test.sh"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/scripts/always-a.test.sh"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/scripts/always-b.test.sh"

  # Build the trimmed runner from the REAL scripts/test-all.sh:
  # - keep everything from line 1 through the `--print-selection` exit line (`if (( _PRINT_SELECTION == 1 )); then exit 0; fi`)
  # - lower `_MIN_ALWAYS_ON_DECLARED=2` so our 2-suite mini index passes the floor check
  # - replace the 879-registration tail with 3 synthetic `run_suite` registrations + enumerate terminator
  # - optionally honor `MINI_ENUM_SLEEP` inside `--enumerate-commands` (used by Guard 3 watchdog test)
  #   and `MINI_ENUM_MARKER` (writes a file when `--enumerate-commands` actually runs, proving cache hit skips it!)
  python3 - "$RUNNER" "$dir/scripts/test-all.sh" <<'PY'
import re, sys
src_path, dst_path = sys.argv[1], sys.argv[2]
lines = open(src_path, "r", encoding="utf-8").readlines()
out = []
found_exit = False
for ln in lines:
    if ln.startswith("_MIN_ALWAYS_ON_DECLARED="):
        out.append("_MIN_ALWAYS_ON_DECLARED=2\n")
        continue
    out.append(ln)
    if ln.strip() == "_aff_ordinal=0":
        out.append('      if [[ -n "${MINI_PARENT_SLEEP:-}" ]]; then bash -c "sleep ${MINI_PARENT_SLEEP}"; fi\n')
    if ln.strip() == "if (( _PRINT_SELECTION == 1 )); then exit 0; fi":
        found_exit = True
        break
assert found_exit, "could not find _PRINT_SELECTION exit anchor in scripts/test-all.sh"
# Append the closing `fi` for the enclosing `if (( _AFFECTED == 1 && _ENUMERATE == 0 ))` block,
# plus a minimal enumerate block for the 3 synthetic suites.
out.append("fi\n")
out.append(r'''
if (( _ENUMERATE == 1 )); then
  if [[ -n "${MINI_ENUM_MARKER:-}" ]]; then
    printf 'ENUM_RAN\n' >> "$MINI_ENUM_MARKER"
  fi
  if [[ -n "${MINI_ENUM_SLEEP:-}" ]]; then
    bash -c "sleep ${MINI_ENUM_SLEEP}"
  fi
  printf 'SUITE_COMMAND\talways-a\tbash\tscripts/always-a.test.sh\n'
  printf 'SUITE_COMMAND\talways-b\tbash\tscripts/always-b.test.sh\n'
  printf 'SUITE_COMMAND\tfoo-edge\tbash\tscripts/foo.test.sh\n'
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
( cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 MINI_ENUM_MARKER="$R2_MARKER" \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$R2_OUT1" 2>"$R2_ERR1" || _r2_rc1=$?
_r2_runs1=0; [[ -f "$R2_MARKER" ]] && _r2_runs1=$(wc -l < "$R2_MARKER" | tr -d ' ')
_r2_rc2=0
( cd "$R2_WT" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 MINI_ENUM_MARKER="$R2_MARKER" \
    bash "$R2_WT/scripts/test-all.sh" --print-selection --paths=README.md ) >"$R2_OUT2" 2>"$R2_ERR2" || _r2_rc2=$?
_r2_runs2=0; [[ -f "$R2_MARKER" ]] && _r2_runs2=$(wc -l < "$R2_MARKER" | tr -d ' ')
if (( _r2_rc1 == 0 && _r2_rc2 == 0 )) \
   && cmp -s "$R2_OUT1" "$R2_OUT2" \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=miss[[:space:]]+stored=1' "$R2_ERR1" \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=hit' "$R2_ERR2" \
   && ! grep -q 'SELECTION_CACHE' "$R2_OUT1" \
   && ! grep -q 'SELECTION_CACHE' "$R2_OUT2" \
   && (( _r2_runs1 == 1 && _r2_runs2 == 1 )); then
  pass "2: cross-worktree cache miss->hit skips enumerate/derive (runs=$_r2_runs1->$_r2_runs2), stdout byte-identical, telemetry stderr-only"
else
  fail "2: rc1=$_r2_rc1 rc2=$_r2_rc2 runs=$_r2_runs1->$_r2_runs2 err1=[$(cat "$R2_ERR1")] err2=[$(cat "$R2_ERR2")]"
fi

# ---- Row 3: Distinct commits (different timestamps) with identical HEAD^{tree} hit same cache -------
cases=$((cases + 1))
R3_WT="$TESTROOT/r2-wtc"
g "$R2_DIR" worktree add -q --detach "$R3_WT" HEAD
# Create an empty commit (new HEAD commit OID, identical HEAD^{tree} OID).
g "$R3_WT" commit --allow-empty -qm "second merge commit same tree"
_r3_h1="$(g "$R2_DIR" rev-parse HEAD)"
_r3_h2="$(g "$R3_WT" rev-parse HEAD)"
_r3_t1="$(g "$R2_DIR" rev-parse 'HEAD^{tree}')"
_r3_t2="$(g "$R3_WT" rev-parse 'HEAD^{tree}')"
R3_OUT="$TESTROOT/r3.out"; R3_ERR="$TESTROOT/r3.err"
_r3_rc=0
( cd "$R3_WT" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 MINI_ENUM_MARKER="$R2_MARKER" \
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
( cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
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
( cd "$R2_WT" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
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
( cd "$R2_WT" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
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
# Warm cache while clean
R7_OUT1="$TESTROOT/r7-1.out"; R7_ERR1="$TESTROOT/r7-1.err"
_r7_rc1=0
( cd "$R7_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R7_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$R7_OUT1" 2>"$R7_ERR1" || _r7_rc1=$?
# Dirty the submodule with an untracked file inside it
printf 'sub-dirty\n' > "$R7_DIR/vendor-sub/dirty.txt"
R7_OUT2="$TESTROOT/r7-2.out"; R7_ERR2="$TESTROOT/r7-2.err"
_r7_rc2=0
( cd "$R7_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R7_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$R7_OUT2" 2>"$R7_ERR2" || _r7_rc2=$?
if (( _r7_rc1 == 0 && _r7_rc2 == 0 )) \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=miss[[:space:]]+stored=1' "$R7_ERR1" \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=dirty-tree' "$R7_ERR2"; then
  pass "7: dirty submodule bypasses selection cache (--ignore-submodules=none -> result=skip reason=dirty-tree)"
else
  fail "7: rc1=$_r7_rc1 rc2=$_r7_rc2 err1=[$(cat "$R7_ERR1")] err2=[$(cat "$R7_ERR2")]"
fi

# ---- Row 8: Cross-env & runner-identity isolation ---------------------------------------------------
cases=$((cases + 1))
R8_FAIL=""
# (a) CI=1
_r8_rc=0; ( cd "$R2_DIR" && env $ENV_SCRUB CI=1 SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r8-ci.out" 2>"$TESTROOT/r8-ci.err" || _r8_rc=$?
(( _r8_rc == 0 )) && ! grep -q 'result=hit' "$TESTROOT/r8-ci.err" || R8_FAIL="${R8_FAIL}CI=1(rc=$_r8_rc) "
# (b) VITEST_SHARD=2/2
_r8_rc=0; ( cd "$R2_DIR" && env $ENV_SCRUB VITEST_SHARD=2/2 SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r8-vs.out" 2>"$TESTROOT/r8-vs.err" || _r8_rc=$?
(( _r8_rc == 0 )) && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip' "$TESTROOT/r8-vs.err" || R8_FAIL="${R8_FAIL}VITEST_SHARD(rc=$_r8_rc) "
# (c) SOLEUR_INCIDENT_SKIP=1
_r8_rc=0; ( cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_INCIDENT_SKIP=1 SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r8-inc.out" 2>"$TESTROOT/r8-inc.err" || _r8_rc=$?
(( _r8_rc == 0 )) && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip' "$TESTROOT/r8-inc.err" || R8_FAIL="${R8_FAIL}INCIDENT_SKIP(rc=$_r8_rc) "
# (d) --affected-scope=staged (must emit AFFECTED_SCOPE and skip cache)
_r8_rc=0; ( cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --affected-scope=staged --paths=README.md ) >"$TESTROOT/r8-st.out" 2>"$TESTROOT/r8-st.err" || _r8_rc=$?
(( _r8_rc == 0 )) && grep -qE '^AFFECTED_SCOPE[[:space:]]+scope=staged$' "$TESTROOT/r8-st.out" \
  && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip' "$TESTROOT/r8-st.err" || R8_FAIL="${R8_FAIL}staged(rc=$_r8_rc) "
# (e) Relocated out-of-tree copy of runner (must NOT read or poison shared cache)
R8_OOT="$TESTROOT/r8-oot"
assert_fixture_dir "$R8_OOT"
mkdir -p "$R8_OOT/scripts/lib"
cp -R "$R2_DIR/scripts/." "$R8_OOT/scripts/"
_r8_rc=0; ( cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 \
    bash "$R8_OOT/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r8-oot.out" 2>"$TESTROOT/r8-oot.err" || _r8_rc=$?
(( _r8_rc == 0 )) && grep -qE '^SELECTION_CACHE[[:space:]]+state=on[[:space:]]+result=skip[[:space:]]+reason=non-canonical-runner' "$TESTROOT/r8-oot.err" || R8_FAIL="${R8_FAIL}oot(rc=$_r8_rc,err=$(cat "$TESTROOT/r8-oot.err")) "
if [[ -z "$R8_FAIL" ]]; then
  pass "8: CI=1, VITEST_SHARD, SOLEUR_INCIDENT_SKIP, --affected-scope=staged, and out-of-tree runner all skip cache safely"
else
  fail "8: cross-env/runner isolation failures: $R8_FAIL"
fi

# ---- Row 9: Corrupt / crafted / truncated / symlinked cache records rejected cleanly ----------------
cases=$((cases + 1))
R9_CACHE="$TESTROOT/r9-cache"
assert_fixture_dir "$R9_CACHE"
mkdir -p "$R9_CACHE"
_r9_rc=0
( cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R9_CACHE" \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r9-base.out" 2>"$TESTROOT/r9-base.err" || _r9_rc=$?
R9_SEL="$(find "$R9_CACHE/v1" -maxdepth 1 -name '*.sel' 2>/dev/null | head -n 1)"
R9_FAIL=""
if [[ -z "$R9_SEL" || ! -f "$R9_SEL" ]]; then
  R9_FAIL="no-.sel-created "
else
  cp "$R9_SEL" "$TESTROOT/r9-good.sel"
  # (a) 1-byte flip in body (cksum mismatch)
  python3 - "$R9_SEL" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read().replace("foo-edge\t0\t", "foo-edge\t1\t", 1)
open(p, "w").write(s)
PY
  _r9_rc=0; ( cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R9_CACHE" \
      bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r9-a.out" 2>"$TESTROOT/r9-a.err" || _r9_rc=$?
  (( _r9_rc == 0 )) && cmp -s "$TESTROOT/r9-base.out" "$TESTROOT/r9-a.out" && grep -q 'result=miss' "$TESTROOT/r9-a.err" || R9_FAIL="${R9_FAIL}bitflip "
  # (b) crafted `sum<TAB>` line inside body (re-checksummed would still violate framing)
  python3 - "$TESTROOT/r9-good.sel" "$R9_SEL" <<'PY'
import sys
src, dst = sys.argv[1], sys.argv[2]
lines = open(src).readlines()
out = []
for ln in lines:
    out.append(ln)
    if ln.startswith("---BODY---"):
        out.append("sum\t0 0\n")
open(dst, "w").writelines(out)
PY
  _r9_rc=0; ( cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R9_CACHE" \
      bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r9-b.out" 2>"$TESTROOT/r9-b.err" || _r9_rc=$?
  (( _r9_rc == 0 )) && cmp -s "$TESTROOT/r9-base.out" "$TESTROOT/r9-b.out" && grep -q 'result=miss' "$TESTROOT/r9-b.err" || R9_FAIL="${R9_FAIL}crafted-sum "
  # (c) truncated file missing `end`
  grep -v '^end$' "$TESTROOT/r9-good.sel" > "$R9_SEL"
  _r9_rc=0; ( cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R9_CACHE" \
      bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r9-c.out" 2>"$TESTROOT/r9-c.err" || _r9_rc=$?
  (( _r9_rc == 0 )) && cmp -s "$TESTROOT/r9-base.out" "$TESTROOT/r9-c.out" && grep -q 'result=miss' "$TESTROOT/r9-c.err" || R9_FAIL="${R9_FAIL}truncated "
  # (d) symlinked `.sel` file
  rm -f "$R9_SEL"
  ln -s "$TESTROOT/r9-good.sel" "$R9_SEL"
  _r9_rc=0; ( cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R9_CACHE" \
      bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r9-d.out" 2>"$TESTROOT/r9-d.err" || _r9_rc=$?
  (( _r9_rc == 0 )) && cmp -s "$TESTROOT/r9-base.out" "$TESTROOT/r9-d.out" && grep -q 'result=miss' "$TESTROOT/r9-d.err" || R9_FAIL="${R9_FAIL}symlink "
fi
if [[ -z "$R9_FAIL" ]]; then
  pass "9: bitflip, crafted sum-in-body, truncated record, and symlinked .sel are all rejected cleanly"
else
  fail "9: integrity/framing failures: $R9_FAIL"
fi

# ---- Row 10: Fallback non-caching (runner-changed runs BEFORE cache lookup and stores nothing) ------
cases=$((cases + 1))
R10_CACHE="$TESTROOT/r10-cache"
assert_fixture_dir "$R10_CACHE"
mkdir -p "$R10_CACHE"
R10_OUT="$TESTROOT/r10.out"; R10_ERR="$TESTROOT/r10.err"
_r10_rc=0
( cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R10_CACHE" \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=scripts/test-all.sh ) >"$R10_OUT" 2>"$R10_ERR" || _r10_rc=$?
_r10_files="$(find "$R10_CACHE" -name '*.sel' 2>/dev/null || true)"
if (( _r10_rc == 0 )) \
   && grep -qE '^AFFECTED_FALLBACK[[:space:]]+reason=runner-changed$' "$R10_OUT" \
   && [[ -z "$_r10_files" ]]; then
  pass "10: runner-changed fallback fires before selection cache and stores zero .sel files"
else
  fail "10: rc=$_r10_rc files=[$_r10_files] out=[$(cat "$R10_OUT")] err=[$(cat "$R10_ERR")]"
fi

# ---- Row 11: Kill switches (SOLEUR_SELECTION_CACHE=0 and SOLEUR_AFFECTED_DERIVE_CACHE=0) ------------
cases=$((cases + 1))
_r11a_rc=0; ( cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE=0 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r11a.out" 2>"$TESTROOT/r11a.err" || _r11a_rc=$?
_r11b_rc=0; ( cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_AFFECTED_DERIVE_CACHE=0 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r11b.out" 2>"$TESTROOT/r11b.err" || _r11b_rc=$?
if (( _r11a_rc == 0 && _r11b_rc == 0 )) \
   && cmp -s "$R2_OUT1" "$TESTROOT/r11a.out" \
   && cmp -s "$R2_OUT1" "$TESTROOT/r11b.out" \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=off' "$TESTROOT/r11a.err" \
   && grep -qE '^SELECTION_CACHE[[:space:]]+state=off' "$TESTROOT/r11b.err"; then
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
( cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_SELECTION_CACHE_DIR="$R12_CACHE" \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md ) >"$TESTROOT/r12.out" 2>"$TESTROOT/r12.err" || _r12_rc=$?
chmod 700 "$R12_CACHE"
_r12_notes=$(grep -c '^\[selection-cache\]' "$TESTROOT/r12.err" 2>/dev/null || true)
if (( _r12_rc == 0 )) && cmp -s "$R2_OUT1" "$TESTROOT/r12.out" \
   && grep -q 'stored=0' "$TESTROOT/r12.err" && (( _r12_notes == 1 )); then
  pass "12: read-only cache dir degrades advisably (rc=0, byte-identical stdout, stored=0, notes=$_r12_notes)"
else
  fail "12: rc=$_r12_rc notes=$_r12_notes err=[$(cat "$TESTROOT/r12.err")]"
fi

# ---- Row 13: Mid-flight TOCTOU protection before atomic commit --------------------------------------
cases=$((cases + 1))
R13_CACHE="$TESTROOT/r13-cache"
assert_fixture_dir "$R13_CACHE"
mkdir -p "$R13_CACHE"
# Unit-drive _sc_store directly after dirtying R2_WT between _sc_init/_sc_key and _sc_store.
_r13_rc=0
_r13_err="$TESTROOT/r13.err"
(
  cd "$R2_WT" || exit 2
  set -uo pipefail
  # shellcheck source=/dev/null
  source "$CACHELIB" || exit 2
  _PRINT_SELECTION=1; _PRINT_PATHS_REQ=1; _PRINT_PATHS="README.md"
  TEST_GROUP="all"; _PRINT_AFFECTED=0; _FULL_GATE=0; _AFF_SCOPE="branch"
  _aff_fallback=""; _aff_ready=1; _aff_ordinal=1; _aff_selected=1; _aff_cmd_records=1
  _aff_n_always=1; _aff_n_edge=0
  _aff_label=( "" "always-a" ); _aff_sel=( "" "1" ); _aff_cls=( "" "always_on" ); _aff_edges=( "" "" )
  export SOLEUR_SELECTION_CACHE_DIR="$R13_CACHE"
  _SC_RUNNER="$R2_WT/scripts/test-all.sh"
  _sc_try_serve >/dev/null || true
  # Mutate the worktree mid-flight before _sc_store runs!
  printf 'mid-flight\n' > "$R2_WT/toctou-dirty.txt"
  _sc_store
) 2>"$_r13_err" || _r13_rc=$?
rm -f "$R2_WT/toctou-dirty.txt"
_r13_files="$(find "$R13_CACHE" -type f 2>/dev/null || true)"
if (( _r13_rc == 0 )) && [[ -z "$_r13_files" ]] && grep -q 'stored=0' "$_r13_err"; then
  pass "13: mid-flight worktree dirtying before _sc_store aborts commit (stored=0, zero .sel or .tmp files)"
else
  fail "13: rc=$_r13_rc files=[$_r13_files] err=[$(cat "$_r13_err")]"
fi

# ---- Row 14: affected-prepass-bench.sh protects ADR-242 Decision 16 (SOLEUR_SELECTION_CACHE=0) ------
cases=$((cases + 1))
if grep -qE 'SOLEUR_SELECTION_CACHE["'\'']?\]?[[:space:]]*=[[:space:]]*["'\'']?0' "$BENCH"; then
  pass "14: affected-prepass-bench.sh disables selection cache (SOLEUR_SELECTION_CACHE=0) in run_timed"
else
  fail "14: affected-prepass-bench.sh missing SOLEUR_SELECTION_CACHE=0"
fi

# ---- Row 15 (Guard 3): test-affected-kb-consumers.test.sh signal-exit traps -------------------------
cases=$((cases + 1))
R15_FAIL=""
# Extract the exact cleanup + trap lines right below `assert_fixture_dir "$TESTROOT"` from the live suite.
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
wait $! || true
printf 'CONTINUED_AFTER_SIGNAL\n'
SH
    # Launch via Python (not bash `&`) so POSIX async-list SIGINT=SIG_IGN does not mask INT.
    _r15_rc=0
    python3 - "$_r15_script" "$_r15_root" "$_r15_ready" "$_r15_out" "$_sig" <<'PY' || _r15_rc=$?
import os, signal, subprocess, sys, time
script, root, ready, out_p, sig_name = sys.argv[1:6]
sig = getattr(signal, "SIG" + sig_name)
with open(out_p, "wb") as o:
    p = subprocess.Popen(["bash", script, root, ready], stdout=o, stderr=subprocess.STDOUT)
    for _ in range(50):
        if os.path.exists(ready):
            break
        time.sleep(0.1)
    p.send_signal(sig)
    rc = p.wait(timeout=10)
sys.exit(rc if rc >= 0 else 128 - rc)
PY
    if (( _r15_rc != _want )) || [[ -d "$_r15_root" ]] || grep -q 'CONTINUED_AFTER_SIGNAL' "$_r15_out"; then
      R15_FAIL="${R15_FAIL}${_sig}(rc=$_r15_rc,want=$_want,dir=$([[ -d "$_r15_root" ]] && echo exists || echo gone),out=$(cat "$_r15_out")) "
    fi
  done
fi
if [[ -z "$R15_FAIL" ]]; then
  pass "15: test-affected-kb-consumers.test.sh traps exit cleanly on TERM(143)/INT(130)/HUP(129), delete TESTROOT, zero continuation"
else
  fail "15: signal-exit trap failures: $R15_FAIL"
fi

# ---- Row 16 (Guard 3): --print-selection watchdog kills stalled run under verified masked SIGTERM ---
cases=$((cases + 1))
R16_OUT="$TESTROOT/r16.out"; R16_ERR="$TESTROOT/r16.err"
_r16_t0="$(date +%s)"
_r16_rc=0
python3 - "$R2_DIR" "$R16_OUT" "$R16_ERR" <<'PY' || _r16_rc=$?
import os, signal, subprocess, sys
repo, out_p, err_p = sys.argv[1:4]
# Block SIGTERM in this process so the child inherits SIGTERM masked (SigBlk bit 15 = 0x4000).
signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGTERM})
# Verify SigBlk actually masks bit 15 (SIGTERM) before spawning (Guard 3 mutation row 5).
sigblk_hex = None
with open("/proc/self/status", "r", encoding="utf-8") as f:
    for ln in f:
        if ln.startswith("SigBlk:"):
            sigblk_hex = ln.split(":", 1)[1].strip()
            break
if sigblk_hex is None or (int(sigblk_hex, 16) & (1 << (signal.SIGTERM - 1))) == 0:
    sys.stderr.write(f"FATAL: SigBlk did not mask SIGTERM (got {sigblk_hex})\n")
    sys.exit(99)
env = {k: v for k, v in os.environ.items() if k not in (
    "CI", "TEST_GROUP", "SOLEUR_TEST_FORCE_ALL", "SOLEUR_AFFECTED_DERIVE_CACHE",
    "SOLEUR_SELECTION_CACHE", "SOLEUR_SELECTION_CACHE_DIR", "SOLEUR_ENUM_DEADLINE_S"
)}
env["SOLEUR_DISABLE_SESSION_STATE"] = "1"
env["SOLEUR_SELECTION_CACHE"] = "0"
env["SOLEUR_ENUM_DEADLINE_S"] = "2"
env["MINI_PARENT_SLEEP"] = "120"
with open(out_p, "wb") as o, open(err_p, "wb") as e:
    p = subprocess.Popen(
        ["bash", os.path.join(repo, "scripts/test-all.sh"), "--print-selection", "--paths=README.md"],
        cwd=repo, stdout=o, stderr=e, env=env
    )
    try:
        rc = p.wait(timeout=25)
    except subprocess.TimeoutExpired:
        p.kill()
        p.wait()
        sys.exit(124)
sys.exit(0 if rc != 0 else 88)
PY
_r16_dt=$(( $(date +%s) - _r16_t0 ))
if (( _r16_rc == 0 && _r16_dt < 25 )) && grep -q 'ERROR: enumerate deadline exceeded' "$R16_ERR"; then
  pass "16: --print-selection watchdog killed stalled run under masked SIGTERM in ${_r16_dt}s (< 25s)"
else
  fail "16: rc=$_r16_rc dt=${_r16_dt}s err=[$(cat "$R16_ERR")] out=[$(cat "$R16_OUT")]"
fi

# ---- Row 17 (Guard 3): clean disarm on normal --print-selection captured in $() ---------------------
cases=$((cases + 1))
_r17_t0="$(date +%s)"
_r17_rc=0
_r17_cap=""
_r17_cap="$(cd "$R2_DIR" && env $ENV_SCRUB SOLEUR_DISABLE_SESSION_STATE=1 SOLEUR_ENUM_DEADLINE_S=30 \
    bash "$R2_DIR/scripts/test-all.sh" --print-selection --paths=README.md 2>/dev/null)" || _r17_rc=$?
_r17_dt=$(( $(date +%s) - _r17_t0 ))
if (( _r17_rc == 0 && _r17_dt < 15 )) && grep -q 'AFFECTED_SUMMARY' <<<"$_r17_cap"; then
  pass "17: normal --print-selection captured via \$() disarms watchdog cleanly in ${_r17_dt}s (< 15s, deadline=30s)"
else
  fail "17: rc=$_r17_rc dt=${_r17_dt}s cap=[$_r17_cap]"
fi

# ---- Row 18: test-affected-kb-consumers.test.sh Row 1 captures stderr & surfaces SELECTION_CACHE ----
cases=$((cases + 1))
if grep -q 'rows\.err' "$KB_SUITE" && grep -q 'SELECTION_CACHE' "$KB_SUITE"; then
  pass "18: test-affected-kb-consumers.test.sh captures Row 1 stderr to rows.err and surfaces SELECTION_CACHE"
else
  fail "18: test-affected-kb-consumers.test.sh does not capture rows.err / SELECTION_CACHE"
fi

printf '\n=== Results: %s passed, %s failed (%s cases) ===\n' "$PASS" "$FAIL" "$cases"

# ANTI-VACUITY FLOOR (AP-023) — call-site `cases` count; raise in lockstep when adding rows.
MIN_CASES=18
if (( cases < MIN_CASES )); then
  printf 'FAIL: only %s cases ran (expected >= %s)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
(( FAIL == 0 ))
