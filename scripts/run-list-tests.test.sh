#!/usr/bin/env bash
# Unit suite for scripts/list-tests-registry.tsv and scripts/run-list-tests.sh (proposal 14839-06).
#
# Deps-free (runs in test-scripts without apps/web-platform/node_modules): validates the live TSV
# registry invariants and exercises scripts/run-list-tests.sh over synthesized scratch trees with
# stubbed bunx/shell runners. Real end-to-end execution over the live 26-member registry lives in
# apps/web-platform/test/run-list-tests-e2e.test.sh.
#
# shellcheck disable=SC2016,SC2319
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd -P)"
# shellcheck source=../plugins/soleur/test/test-helpers.sh
source "$REPO_ROOT/plugins/soleur/test/test-helpers.sh" || { printf 'FATAL: could not source test-helpers.sh\n' >&2; exit 2; }
set +e -uo pipefail

SUT="$REPO_ROOT/scripts/run-list-tests.sh"
REG="$REPO_ROOT/scripts/list-tests-registry.tsv"
LANE="$REPO_ROOT/scripts/pre-push-ratchet-lane.sh"

CASES_RUN=0; passes=0; fails=0; FAILED=()
pass() { passes=$((passes + 1)); printf '  [ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); FAILED+=("$1"); printf '  [FAIL] %s\n' "$1" >&2; [[ -n "${2:-}" ]] && printf '        %s\n' "$2" >&2; return 0; }
chk() { CASES_RUN=$((CASES_RUN + 1)); if [[ "${1:-1}" -eq 0 ]]; then pass "$2"; else fail "$2" "${3:-}"; fi; }

# Instrument self-test (ADR-193): helpers must move their own counters before any test row runs.
pass "selftest" >/dev/null; fail "selftest" >/dev/null 2>&1
[[ "$passes" -eq 1 && "$fails" -eq 1 && "${#FAILED[@]}" -eq 1 ]] || { printf '[FATAL] pass()/fail() do not move their own counters\n' >&2; exit 1; }
chk 0 "selftest" >/dev/null; chk 1 "selftest" >/dev/null 2>&1
[[ "$passes" -eq 2 && "$fails" -eq 2 && "$CASES_RUN" -eq 2 ]] || { printf '[FATAL] chk() does not route by its status\n' >&2; exit 1; }
CASES_RUN=0; passes=0; fails=0; FAILED=()

ROOT="$(mktemp -d "$TMPDIR/run-list-tests-unit.XXXXXXXX")" || { printf 'FATAL: mktemp failed\n' >&2; exit 2; }
assert_fixture_dir "$ROOT"
trap 'rm -rf "$ROOT"' EXIT
git_fixture_env "$ROOT" || { printf 'FATAL: git_fixture_env refused %s\n' "$ROOT" >&2; exit 2; }

# ── 1. Live registry & runner invariants ──
[[ -r "$REG" ]]; chk $? "live: scripts/list-tests-registry.tsv exists and is readable" "$REG"
[[ -x "$SUT" ]]; chk $? "live: scripts/run-list-tests.sh exists and is executable" "$SUT"

if [[ -r "$REG" && -r "$SUT" ]]; then
  first_nc="$(awk '!/^[[:space:]]*$/ && !/^[[:space:]]*#/ { print; exit }' "$REG")"
  want_hdr=$'id\tkind\tsuite_path\tcommand'
  [[ "$first_nc" == "$want_hdr" ]]; chk $? "live: exact TSV header (id\\tkind\\tsuite_path\\tcommand)" "got=[$first_nc]"

  grep -q '#13898' "$REG"; chk $? "live: registry header documents #13898 infra exclusion" ""

  rc=0; printed="$(bash "$SUT" --print-rows 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 0 ]]; chk $? "live: --print-rows exits 0" "rc=$rc out=[$printed]"

  row_count="$(printf '%s\n' "$printed" | awk 'NF > 0 { n++ } END { print n + 0 }')"
  [[ "$row_count" -eq 26 ]]; chk $? "live: registry has exact 26 v1 rows" "got=$row_count"

  vitest_count="$(printf '%s\n' "$printed" | awk -F'\t' '$2 == "vitest" { n++ } END { print n + 0 }')"
  shell_count="$(printf '%s\n' "$printed" | awk -F'\t' '$2 == "shell" { n++ } END { print n + 0 }')"
  bun_count="$(printf '%s\n' "$printed" | awk -F'\t' '$2 == "bun" { n++ } END { print n + 0 }')"
  [[ "$vitest_count" -eq 22 && "$shell_count" -eq 3 && "$bun_count" -eq 1 ]]
  chk $? "live: v1 kind breakdown is 22 vitest + 3 shell + 1 bun" "vitest=$vitest_count shell=$shell_count bun=$bun_count"

  grep -q '^c4-render-argv-fixture	vitest	' <<<"$printed"
  chk $? "live: --print-rows includes c4-render-argv-fixture" ""
  grep -q '^harness-parity-tree	bun	' <<<"$printed"
  chk $? "live: --print-rows includes harness-parity-tree" ""

  # Verify every live row: unique id, unique suite_path, exists, no infra/, no LANE_MEMBERS overlap, safe argv.
  lane_paths=""
  if [[ -r "$LANE" ]]; then
    lane_paths="$(bash "$LANE" --print-members 2>/dev/null | awk -F'|' '{ print $3 }')"
  fi
  ARGV_SAFE_RE='^[A-Za-z0-9_./:+,@%-]+( [A-Za-z0-9_./:=+,@%-]+)*$'
  ids_seen=$'\n'; paths_seen=$'\n'
  bad_live=""
  while IFS=$'\t' read -r rid rkind rpath rcmd; do
    [[ -n "$rid" ]] || continue
    case "$ids_seen" in *$'\n'"$rid"$'\n'*) bad_live="${bad_live}dup-id:$rid; " ;; esac
    ids_seen="${ids_seen}${rid}"$'\n'
    case "$paths_seen" in *$'\n'"$rpath"$'\n'*) bad_live="${bad_live}dup-path:$rpath; " ;; esac
    paths_seen="${paths_seen}${rpath}"$'\n'
    [[ -f "$REPO_ROOT/$rpath" ]] || bad_live="${bad_live}missing:$rpath; "
    [[ "$rpath" != apps/web-platform/infra/* ]] || bad_live="${bad_live}infra:$rpath; "
    if [[ -n "$lane_paths" ]] && grep -qF -- "$rpath" <<<"$lane_paths"; then
      bad_live="${bad_live}lane-dup:$rpath; "
    fi
    if [[ "$rkind" != "vitest" ]] && [[ ! "$rcmd" =~ $ARGV_SAFE_RE ]]; then
      bad_live="${bad_live}argv:$rid; "
    fi
  done <<<"$printed"
  [[ -z "$bad_live" ]]; chk $? "live: all 26 rows unique, present on disk, non-infra, non-LANE_MEMBERS, argv-safe" "$bad_live"
else
  chk 1 "live: skipped remaining live checks because registry or runner is absent" ""
fi

# ── 2. Scratch fixture builder for behavioral & refusal rows ──
mk_scratch() {
  local name="$1"
  local d="$ROOT/s-$name"
  assert_fixture_dir "$d"
  mkdir -p "$d/scripts" "$d/apps/web-platform/test" "$d/apps/web-platform/node_modules/vitest" "$d/bin" || return 1
  if [[ -r "$SUT" ]]; then
    cp "$SUT" "$d/scripts/run-list-tests.sh" && chmod +x "$d/scripts/run-list-tests.sh" || return 1
  fi
  printf '{}\n' > "$d/apps/web-platform/node_modules/vitest/package.json"
  printf '// v1\n' > "$d/apps/web-platform/test/v1.test.ts"
  printf '// v2\n' > "$d/apps/web-platform/test/v2.test.ts"
  cat > "$d/scripts/s1.sh" <<'SH'
#!/usr/bin/env bash
printf 's1 pwd=%s git_dir=%s\n' "$PWD" "${GIT_DIR:-unset}" >> "${RUN_LOG:?}"
exit "${STUB_S1_RC:-0}"
SH
  cat > "$d/scripts/s2.sh" <<'SH'
#!/usr/bin/env bash
printf 's2 pwd=%s git_prefix=%s\n' "$PWD" "${GIT_PREFIX:-unset}" >> "${RUN_LOG:?}"
exit "${STUB_S2_RC:-0}"
SH
  chmod +x "$d/scripts/s1.sh" "$d/scripts/s2.sh"
  cat > "$d/scripts/pre-push-ratchet-lane.sh" <<'LANE'
#!/usr/bin/env bash
# __LANE_MEMBERS_BEGIN__
LANE_MEMBERS=(
  "existing-lane|fast|bash scripts/existing-lane.sh"
)
# __LANE_MEMBERS_END__
LANE
  printf '#!/usr/bin/env bash\nexit 0\n' > "$d/scripts/existing-lane.sh"
  cat > "$d/bin/bunx" <<'BUNX'
#!/usr/bin/env bash
printf 'bunx pwd=%s args=%s git_dir=%s git_wt=%s git_idx=%s git_common=%s git_obj=%s git_alt=%s git_ns=%s git_prefix=%s\n' \
  "$PWD" "$*" \
  "${GIT_DIR:-unset}" "${GIT_WORK_TREE:-unset}" "${GIT_INDEX_FILE:-unset}" "${GIT_COMMON_DIR:-unset}" \
  "${GIT_OBJECT_DIRECTORY:-unset}" "${GIT_ALTERNATE_OBJECT_DIRECTORIES:-unset}" "${GIT_NAMESPACE:-unset}" "${GIT_PREFIX:-unset}" \
  >> "${RUN_LOG:?}"
exit "${STUB_VITEST_RC:-0}"
BUNX
  chmod +x "$d/bin/bunx"
  cat > "$d/scripts/list-tests-registry.tsv" <<'TSV'
# scratch registry
id	kind	suite_path	command
v1	vitest	apps/web-platform/test/v1.test.ts	-
v2	vitest	apps/web-platform/test/v2.test.ts	-
s1	shell	scripts/s1.sh	bash scripts/s1.sh
s2	shell	scripts/s2.sh	bash scripts/s2.sh
TSV
  printf '%s' "$d"
}

if [[ -r "$SUT" ]]; then
  # Row B1: happy path + single batched bunx vitest run
  D="$(mk_scratch b1)"; DP="$(cd -P "$D" && pwd -P)"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  vitest_calls="$(grep -c '^bunx ' "$D/run.log" 2>/dev/null || true)"
  [[ "$rc" -eq 0 && "$vitest_calls" -eq 1 ]] \
    && grep -q "bunx pwd=$DP/apps/web-platform args=vitest run test/v1.test.ts test/v2.test.ts " "$D/run.log" \
    && grep -q '^LIST_TEST id=vitest-batch kind=vitest verdict=PASS rc=0$' <<<"$out" \
    && grep -q '^LIST_TEST id=s1 kind=shell verdict=PASS rc=0$' <<<"$out" \
    && grep -q '^LIST_TEST id=s2 kind=shell verdict=PASS rc=0$' <<<"$out" \
    && grep -qE "^LIST_TESTS verdict=PASS ran=4 failed=0 seconds=[0-9]+ tree=$DP$" <<<"$out"
  chk $? "B1 happy path batches all vitest files into 1 bunx call and runs shell rows" "rc=$rc calls=$vitest_calls out=[$out] log=[$(cat "$D/run.log" 2>/dev/null)]"

  # Row B2: non-short-circuiting when vitest AND s1 fail -> s2 still runs
  D="$(mk_scratch b2)"; DP="$(cd -P "$D" && pwd -P)"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" STUB_VITEST_RC=1 STUB_S1_RC=1 bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 1 ]] \
    && grep -q '^s2 ' "$D/run.log" \
    && grep -q '^LIST_TEST id=vitest-batch kind=vitest verdict=RED rc=1$' <<<"$out" \
    && grep -q '^LIST_TEST id=s1 kind=shell verdict=RED rc=1$' <<<"$out" \
    && grep -q '^LIST_TEST id=s2 kind=shell verdict=PASS rc=0$' <<<"$out" \
    && grep -qE "^LIST_TESTS verdict=RED ran=4 failed=2 seconds=[0-9]+ tree=$DP$" <<<"$out"
  chk $? "B2 non-short-circuiting: vitest RED + s1 RED still runs s2 and reports failed=2" "rc=$rc out=[$out]"

  # Row B3: git-location env vars are scrubbed before dispatching vitest and shell suites
  D="$(mk_scratch b3)"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" \
    GIT_DIR=/nonexistent/dir GIT_WORK_TREE=/nonexistent/wt GIT_INDEX_FILE=/nonexistent/idx \
    GIT_COMMON_DIR=/nonexistent/common GIT_OBJECT_DIRECTORY=/nonexistent/obj \
    GIT_ALTERNATE_OBJECT_DIRECTORIES=/nonexistent/alt GIT_NAMESPACE=evil GIT_PREFIX=sub/ \
    bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 0 ]] \
    && grep -q 'git_dir=unset git_wt=unset git_idx=unset git_common=unset git_obj=unset git_alt=unset git_ns=unset git_prefix=unset' "$D/run.log" \
    && grep -q 's1 .*git_dir=unset' "$D/run.log" \
    && grep -q 's2 .*git_prefix=unset' "$D/run.log"
  chk $? "B3 git-location env vars are scrubbed before vitest and shell suites run" "rc=$rc log=[$(cat "$D/run.log" 2>/dev/null)]"

  # Row B4: --tree <abs-dir> runs trusted registry against target tree
  D="$(mk_scratch b4)"; T="$(mk_scratch b4-target)"; TP="$(cd -P "$T" && pwd -P)"
  rm -f "$T/scripts/list-tests-registry.tsv" "$T/scripts/run-list-tests.sh"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" --tree "$T" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 0 ]] \
    && grep -q "bunx pwd=$TP/apps/web-platform " "$D/run.log" \
    && grep -q "s1 pwd=$TP " "$D/run.log" \
    && grep -qE "^LIST_TESTS verdict=PASS ran=4 failed=0 seconds=[0-9]+ tree=$TP$" <<<"$out"
  chk $? "B4 --tree <abs-dir> runs caller registry against target tree" "rc=$rc out=[$out] log=[$(cat "$D/run.log" 2>/dev/null)]"

  # Row R1: bad header -> exit 2, reason=bad-header, 0 suites run
  D="$(mk_scratch r1)"
  printf 'name\tkind\tpath\tcmd\ns1\tshell\tscripts/s1.sh\tbash scripts/s1.sh\n' > "$D/scripts/list-tests-registry.tsv"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$D/run.log" ]] && grep -q 'reason=bad-header$' <<<"$out"
  chk $? "R1 bad header -> exit 2 reason=bad-header, 0 suites ran" "rc=$rc out=[$out]"

  # Row R2: empty registry (header only) -> exit 2, reason=no-rows
  D="$(mk_scratch r2)"
  printf '# only header\nid\tkind\tsuite_path\tcommand\n' > "$D/scripts/list-tests-registry.tsv"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$D/run.log" ]] && grep -q 'reason=no-rows$' <<<"$out"
  chk $? "R2 zero data rows -> exit 2 reason=no-rows" "rc=$rc out=[$out]"

  # Row R3: malformed row (missing column) -> exit 2, reason=malformed-row
  D="$(mk_scratch r3)"
  printf 'id\tkind\tsuite_path\tcommand\ns1\tshell\tscripts/s1.sh\n' > "$D/scripts/list-tests-registry.tsv"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$D/run.log" ]] && grep -q 'reason=malformed-row$' <<<"$out"
  chk $? "R3 malformed row (3 cols) -> exit 2 reason=malformed-row" "rc=$rc out=[$out]"

  # Row R4: duplicate id -> exit 2, reason=dup-id
  D="$(mk_scratch r4)"
  printf 'id\tkind\tsuite_path\tcommand\ns1\tshell\tscripts/s1.sh\tbash scripts/s1.sh\ns1\tshell\tscripts/s2.sh\tbash scripts/s2.sh\n' > "$D/scripts/list-tests-registry.tsv"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$D/run.log" ]] && grep -q 'reason=dup-id$' <<<"$out"
  chk $? "R4 duplicate id -> exit 2 reason=dup-id" "rc=$rc out=[$out]"

  # Row R5: duplicate suite_path -> exit 2, reason=dup-suite
  D="$(mk_scratch r5)"
  printf 'id\tkind\tsuite_path\tcommand\ns1\tshell\tscripts/s1.sh\tbash scripts/s1.sh\ns2\tshell\tscripts/s1.sh\tbash scripts/s1.sh\n' > "$D/scripts/list-tests-registry.tsv"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$D/run.log" ]] && grep -q 'reason=dup-suite$' <<<"$out"
  chk $? "R5 duplicate suite_path -> exit 2 reason=dup-suite" "rc=$rc out=[$out]"

  # Row R6: apps/web-platform/infra/ exclusion -> exit 2, reason=infra-excluded
  D="$(mk_scratch r6)"; assert_fixture_dir "$D"
  mkdir -p "$D/apps/web-platform/infra"; printf '#!/usr/bin/env bash\nexit 0\n' > "$D/apps/web-platform/infra/x.test.sh"
  printf 'id\tkind\tsuite_path\tcommand\ninf\tshell\tapps/web-platform/infra/x.test.sh\tbash apps/web-platform/infra/x.test.sh\n' > "$D/scripts/list-tests-registry.tsv"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$D/run.log" ]] && grep -q 'reason=infra-excluded$' <<<"$out"
  chk $? "R6 apps/web-platform/infra/ path refused -> exit 2 reason=infra-excluded" "rc=$rc out=[$out]"

  # Row R7: LANE_MEMBERS duplicate -> exit 2, reason=lane-duplicate
  D="$(mk_scratch r7)"
  printf 'id\tkind\tsuite_path\tcommand\ndup\tshell\tscripts/existing-lane.sh\tbash scripts/existing-lane.sh\n' > "$D/scripts/list-tests-registry.tsv"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$D/run.log" ]] && grep -q 'reason=lane-duplicate$' <<<"$out"
  chk $? "R7 LANE_MEMBERS duplicate refused -> exit 2 reason=lane-duplicate" "rc=$rc out=[$out]"

  # Row R8: missing suite file -> exit 2, reason=missing-suite
  D="$(mk_scratch r8)"
  printf 'id\tkind\tsuite_path\tcommand\ngone\tshell\tscripts/no-such-file.sh\tbash scripts/no-such-file.sh\n' > "$D/scripts/list-tests-registry.tsv"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$D/run.log" ]] && grep -q 'reason=missing-suite$' <<<"$out"
  chk $? "R8 missing suite file -> exit 2 reason=missing-suite" "rc=$rc out=[$out]"

  # Row R9: unsafe argv (;, ||, leading FOO=1) refused before ANY suite runs
  ok_argv=1; bad_argv_detail=""
  for bad_cmd in 'bash scripts/s2.sh; true' 'bash scripts/s2.sh || true' 'FOO=1 bash scripts/s2.sh'; do
    D="$(mk_scratch "r9-${RANDOM}")"
    printf 'id\tkind\tsuite_path\tcommand\ns1\tshell\tscripts/s1.sh\tbash scripts/s1.sh\ns2\tshell\tscripts/s2.sh\t%s\n' "$bad_cmd" > "$D/scripts/list-tests-registry.tsv"
    rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
    if [[ "$rc" -ne 2 || -s "$D/run.log" ]] || ! grep -q 'reason=argv-unsafe$' <<<"$out"; then
      ok_argv=0; bad_argv_detail="cmd=[$bad_cmd] rc=$rc out=[$out]"
      break
    fi
  done
  [[ "$ok_argv" -eq 1 ]]; chk $? "R9 unsafe argv (;, ||, leading NAME=val) -> exit 2 reason=argv-unsafe, 0 suites ran" "$bad_argv_detail"

  # Row R10: bad --tree (relative path and nonexistent dir) -> exit 2 reason=bad-tree
  D="$(mk_scratch r10)"
  rc1=0; out1="$(bash "$D/scripts/run-list-tests.sh" --tree relative/path 2>&1 </dev/null)" || rc1=$?
  rc2=0; out2="$(bash "$D/scripts/run-list-tests.sh" --tree /nonexistent/dir/14839 2>&1 </dev/null)" || rc2=$?
  [[ "$rc1" -eq 2 && "$rc2" -eq 2 ]] && grep -q 'reason=bad-tree$' <<<"$out1" && grep -q 'reason=bad-tree$' <<<"$out2"
  chk $? "R10 bad --tree (relative or nonexistent) -> exit 2 reason=bad-tree" "rc1=$rc1 out1=[$out1] rc2=$rc2 out2=[$out2]"

  # Row R11: missing apps/web-platform/node_modules/vitest/package.json -> exit 2 reason=vitest-missing
  D="$(mk_scratch r11)"
  rm -f "$D/apps/web-platform/node_modules/vitest/package.json"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$D/run.log" ]] && grep -q 'reason=vitest-missing$' <<<"$out"
  chk $? "R11 missing vitest/package.json -> exit 2 reason=vitest-missing, 0 suites ran" "rc=$rc out=[$out]"

  # Row R12: unknown option -> exit 2 reason=usage
  D="$(mk_scratch r12)"
  rc=0; out="$(bash "$D/scripts/run-list-tests.sh" --bogus 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 ]] && grep -q 'reason=usage$' <<<"$out"
  chk $? "R12 unknown option -> exit 2 reason=usage" "rc=$rc out=[$out]"

  # Row R13: invalid kind -> exit 2 reason=bad-kind
  D="$(mk_scratch r13)"
  printf 'id\tkind\tsuite_path\tcommand\ns1\truby\tscripts/s1.sh\tbash scripts/s1.sh\n' > "$D/scripts/list-tests-registry.tsv"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$D/run.log" ]] && grep -q 'reason=bad-kind$' <<<"$out"
  chk $? "R13 invalid kind -> exit 2 reason=bad-kind" "rc=$rc out=[$out]"
fi

# ── Totals and anti-vacuity floor ──
echo ""
echo "cases_run=$CASES_RUN passes=$passes fails=$fails"
FLOOR=27
if [[ "$CASES_RUN" -lt "$FLOOR" ]]; then
  printf '[FATAL] assertion floor: only %s case(s) ran, floor is %s\n' "$CASES_RUN" "$FLOOR" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$CASES_RUN" || "${#FAILED[@]}" -ne "$fails" ]]; then
  printf '[FATAL] counters disagree: cases=%s passes=%s fails=%s ledger=%s\n' "$CASES_RUN" "$passes" "$fails" "${#FAILED[@]}" >&2
  exit 1
fi
if [[ "${#FAILED[@]}" -ne 0 ]]; then
  printf '[FATAL] %s failing assertion(s):\n' "${#FAILED[@]}" >&2
  printf '  - %s\n' "${FAILED[@]}" >&2
  exit 1
fi
echo "run-list-tests: all $passes assertions passed"
