#!/usr/bin/env bash
# Unit suite for scripts/list-tests-registry.tsv and scripts/run-list-tests.sh (proposal 14839-06).
#
# Deps-free (runs in test-scripts without apps/web-platform/node_modules): validates the live TSV
# registry invariants and exercises scripts/run-list-tests.sh over synthesized scratch trees with
# stubbed bunx/shell runners. Real end-to-end execution over the live registry lives in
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
trap 'rm -rf "$ROOT"; declare -F _soleur_sb_cleanup >/dev/null && _soleur_sb_cleanup' EXIT
git_fixture_env "$ROOT" || { printf 'FATAL: git_fixture_env refused %s\n' "$ROOT" >&2; exit 2; }

# ── 1. Live registry & runner invariants ──
[[ -r "$REG" ]]; chk $? "live: scripts/list-tests-registry.tsv exists and is readable" "$REG"
[[ -x "$SUT" ]]; chk $? "live: scripts/run-list-tests.sh exists and is executable" "$SUT"

if [[ -r "$REG" && -r "$SUT" ]]; then
  rc_help=0; help_out="$(bash "$SUT" --help 2>&1 </dev/null)" || rc_help=$?
  [[ "$rc_help" -eq 0 ]] && grep -q '^usage: bash scripts/run-list-tests.sh ' <<<"$help_out"
  chk $? "live: --help exits 0 and prints usage contract" "rc=$rc_help"

  first_nc="$(awk '!/^[[:space:]]*$/ && !/^[[:space:]]*#/ { print; exit }' "$REG")"
  want_hdr=$'id\tkind\tsuite_path\tcommand'
  [[ "$first_nc" == "$want_hdr" ]]; chk $? "live: exact TSV header (id\\tkind\\tsuite_path\\tcommand)" "got=[$first_nc]"

  grep -q '#13898' "$REG"; chk $? "live: registry header documents #13898 infra exclusion" ""

  rc=0; printed="$(bash "$SUT" --print-rows 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 0 ]]; chk $? "live: --print-rows exits 0" "rc=$rc out=[$printed]"

  row_count="$(printf '%s\n' "$printed" | awk 'NF > 0 { n++ } END { print n + 0 }')"
  [[ "$row_count" -ge 26 ]]; chk $? "live: registry has at least 26 rows (v1 non-regression floor)" "got=$row_count"

  vitest_count="$(printf '%s\n' "$printed" | awk -F'\t' '$2 == "vitest" { n++ } END { print n + 0 }')"
  shell_count="$(printf '%s\n' "$printed" | awk -F'\t' '$2 == "shell" { n++ } END { print n + 0 }')"
  bun_count="$(printf '%s\n' "$printed" | awk -F'\t' '$2 == "bun" { n++ } END { print n + 0 }')"
  [[ "$vitest_count" -ge 22 && "$shell_count" -ge 3 && "$bun_count" -ge 1 ]]
  chk $? "live: kind breakdown meets v1 floors (>=22 vitest, >=3 shell, >=1 bun)" "vitest=$vitest_count shell=$shell_count bun=$bun_count"

  grep -q '^c4-render-argv-fixture	vitest	' <<<"$printed"
  chk $? "live: --print-rows includes c4-render-argv-fixture" ""
  grep -q '^harness-parity-tree	bun	' <<<"$printed"
  chk $? "live: --print-rows includes harness-parity-tree" ""

  # Verify every live row: unique id, unique suite_path, exists, no infra/, non-empty LANE_MEMBERS non-overlap, safe argv.
  lane_tokens=$'\n'
  if [[ -r "$LANE" ]]; then
    lane_raw="$(bash "$LANE" --print-members 2>/dev/null | awk -F'|' '{ m = split($3, t, /[[:space:]]+/); for (k = 1; k <= m; k++) if (t[k] != "") print t[k] }')"
    [[ -n "$lane_raw" ]] && lane_tokens=$'\n'"$lane_raw"$'\n'
  fi
  ARGV_SAFE_RE='^[A-Za-z0-9_./:+,@%-]+( [A-Za-z0-9_./:=+,@%-]+)*$'
  ids_seen=$'\n'; paths_seen=$'\n'
  bad_live=""
  [[ "$lane_tokens" != $'\n' ]] || bad_live="${bad_live}lane-members-empty; "
  while IFS=$'\t' read -r rid rkind rpath rcmd; do
    [[ -n "$rid" ]] || continue
    case "$ids_seen" in *$'\n'"$rid"$'\n'*) bad_live="${bad_live}dup-id:$rid; " ;; esac
    ids_seen="${ids_seen}${rid}"$'\n'
    case "$paths_seen" in *$'\n'"$rpath"$'\n'*) bad_live="${bad_live}dup-path:$rpath; " ;; esac
    paths_seen="${paths_seen}${rpath}"$'\n'
    [[ -f "$REPO_ROOT/$rpath" && ! -L "$REPO_ROOT/$rpath" ]] || bad_live="${bad_live}missing-or-symlink:$rpath; "
    [[ "$rpath" != apps/web-platform/infra/* ]] || bad_live="${bad_live}infra:$rpath; "
    case "$lane_tokens" in
      *$'\n'"$rpath"$'\n'*) bad_live="${bad_live}lane-dup:$rpath; " ;;
    esac
    if [[ "$rkind" == "vitest" ]]; then
      [[ "$rcmd" == "-" ]] || bad_live="${bad_live}vitest-cmd:$rid; "
    elif [[ ! "$rcmd" =~ $ARGV_SAFE_RE ]]; then
      bad_live="${bad_live}argv:$rid; "
    fi
  done <<<"$printed"
  [[ -z "$bad_live" ]]; chk $? "live: all rows unique, regular files on disk, non-infra, non-LANE_MEMBERS, argv-safe" "$bad_live"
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
printf 'bunx pwd=%s args=%s git_dir=%s git_wt=%s git_idx=%s git_common=%s git_obj=%s git_alt=%s git_ns=%s git_tpl=%s git_exec=%s git_prefix=%s\n' \
  "$PWD" "$*" \
  "${GIT_DIR:-unset}" "${GIT_WORK_TREE:-unset}" "${GIT_INDEX_FILE:-unset}" "${GIT_COMMON_DIR:-unset}" \
  "${GIT_OBJECT_DIRECTORY:-unset}" "${GIT_ALTERNATE_OBJECT_DIRECTORIES:-unset}" "${GIT_NAMESPACE:-unset}" \
  "${GIT_TEMPLATE_DIR:-unset}" "${GIT_EXEC_PATH:-unset}" "${GIT_PREFIX:-unset}" \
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

expect_refuse() {
  local name="$1" reason="$2" label="$3" tsv="$4"
  local d rc=0 out
  d="$(mk_scratch "$name")"
  printf '%b' "$tsv" > "$d/scripts/list-tests-registry.tsv"
  out="$(PATH="$d/bin:$PATH" RUN_LOG="$d/run.log" bash "$d/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$d/run.log" ]] && grep -qE "reason=${reason}( |$)" <<<"$out"
  chk $? "$label" "rc=$rc out=[$out]"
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

  # Row B3: all 10 git-location env vars are scrubbed before dispatching vitest and shell suites
  D="$(mk_scratch b3)"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" \
    GIT_DIR=/nonexistent/dir GIT_WORK_TREE=/nonexistent/wt GIT_INDEX_FILE=/nonexistent/idx \
    GIT_COMMON_DIR=/nonexistent/common GIT_OBJECT_DIRECTORY=/nonexistent/obj \
    GIT_ALTERNATE_OBJECT_DIRECTORIES=/nonexistent/alt GIT_NAMESPACE=evil \
    GIT_TEMPLATE_DIR=/nonexistent/tpl GIT_EXEC_PATH=/nonexistent/exec GIT_PREFIX=sub/ \
    bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 0 ]] \
    && grep -q 'git_dir=unset git_wt=unset git_idx=unset git_common=unset git_obj=unset git_alt=unset git_ns=unset git_tpl=unset git_exec=unset git_prefix=unset' "$D/run.log" \
    && grep -q 's1 .*git_dir=unset' "$D/run.log" \
    && grep -q 's2 .*git_prefix=unset' "$D/run.log"
  chk $? "B3 all 10 git-location env vars are scrubbed before vitest and shell suites run" "rc=$rc log=[$(cat "$D/run.log" 2>/dev/null)]"

  # Row B4a: --tree <abs-dir> falls back to caller's registry when target tree has no registry yet
  D="$(mk_scratch b4a)"; T="$(mk_scratch b4a-target)"; TP="$(cd -P "$T" && pwd -P)"
  rm -f "$T/scripts/list-tests-registry.tsv" "$T/scripts/run-list-tests.sh"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" --tree "$T" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 0 ]] \
    && grep -q "bunx pwd=$TP/apps/web-platform " "$D/run.log" \
    && grep -q "s1 pwd=$TP " "$D/run.log" \
    && grep -qE "^LIST_TESTS verdict=PASS ran=4 failed=0 seconds=[0-9]+ tree=$TP$" <<<"$out"
  chk $? "B4a --tree falls back to caller registry when target tree lacks scripts/list-tests-registry.tsv" "rc=$rc out=[$out] log=[$(cat "$D/run.log" 2>/dev/null)]"

  # Row B4b: --tree <abs-dir> reads target tree's registry when present (picks up ahead-PR additions & avoids LANE_MEMBERS split-brain)
  D="$(mk_scratch b4b)"; T="$(mk_scratch b4b-target)"; TP="$(cd -P "$T" && pwd -P)"
  rm -f "$T/scripts/run-list-tests.sh"
  cat > "$T/scripts/s3.sh" <<'SH'
#!/usr/bin/env bash
printf 's3-target-added pwd=%s\n' "$PWD" >> "${RUN_LOG:?}"
exit 0
SH
  chmod +x "$T/scripts/s3.sh"
  # Simulate target tree promoting s2 into LANE_MEMBERS and adding s3 to its registry:
  cat > "$T/scripts/pre-push-ratchet-lane.sh" <<'LANE'
#!/usr/bin/env bash
# __LANE_MEMBERS_BEGIN__
LANE_MEMBERS=(
  "existing-lane|fast|bash scripts/existing-lane.sh"
  "promoted-s2|fast|bash scripts/s2.sh"
)
# __LANE_MEMBERS_END__
LANE
  cat > "$T/scripts/list-tests-registry.tsv" <<'TSV'
id	kind	suite_path	command
v1	vitest	apps/web-platform/test/v1.test.ts	-
s1	shell	scripts/s1.sh	bash scripts/s1.sh
s3	shell	scripts/s3.sh	bash scripts/s3.sh
TSV
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" --tree "$T" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 0 ]] \
    && grep -q "s3-target-added pwd=$TP" "$D/run.log" \
    && ! grep -q '^s2 ' "$D/run.log" \
    && grep -qE "^LIST_TESTS verdict=PASS ran=3 failed=0 seconds=[0-9]+ tree=$TP$" <<<"$out"
  chk $? "B4b --tree uses target tree registry (runs target-added s3 and avoids LANE_MEMBERS split-brain on s2)" "rc=$rc out=[$out] log=[$(cat "$D/run.log" 2>/dev/null)]"

  # Refusal rows R1..R17
  expect_refuse r1 bad-header "R1 bad header -> exit 2 reason=bad-header, 0 suites ran" \
    'name\tkind\tpath\tcmd\ns1\tshell\tscripts/s1.sh\tbash scripts/s1.sh\n'
  expect_refuse r2 no-rows "R2 zero data rows -> exit 2 reason=no-rows" \
    '# only header\nid\tkind\tsuite_path\tcommand\n'
  expect_refuse r3 malformed-row "R3 malformed row (3 cols) -> exit 2 reason=malformed-row" \
    'id\tkind\tsuite_path\tcommand\ns1\tshell\tscripts/s1.sh\n'
  expect_refuse r4 dup-id "R4 duplicate id -> exit 2 reason=dup-id" \
    'id\tkind\tsuite_path\tcommand\ns1\tshell\tscripts/s1.sh\tbash scripts/s1.sh\ns1\tshell\tscripts/s2.sh\tbash scripts/s2.sh\n'
  expect_refuse r5 dup-suite "R5 duplicate suite_path -> exit 2 reason=dup-suite" \
    'id\tkind\tsuite_path\tcommand\ns1\tshell\tscripts/s1.sh\tbash scripts/s1.sh\ns2\tshell\tscripts/s1.sh\tbash scripts/s1.sh\n'

  # Row R6: apps/web-platform/infra/ exclusion (direct and non-canonical /./infra/ bypass)
  D="$(mk_scratch r6)"; assert_fixture_dir "$D"
  mkdir -p "$D/apps/web-platform/infra"; printf '#!/usr/bin/env bash\nexit 0\n' > "$D/apps/web-platform/infra/x.test.sh"
  printf 'id\tkind\tsuite_path\tcommand\ninf\tshell\tapps/web-platform/infra/x.test.sh\tbash apps/web-platform/infra/x.test.sh\n' > "$D/scripts/list-tests-registry.tsv"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$D/run.log" ]] && grep -q 'reason=infra-excluded row=inf$' <<<"$out"
  chk $? "R6 apps/web-platform/infra/ path refused -> exit 2 reason=infra-excluded row=inf" "rc=$rc out=[$out]"

  expect_refuse r7 lane-duplicate "R7 LANE_MEMBERS duplicate refused -> exit 2 reason=lane-duplicate" \
    'id\tkind\tsuite_path\tcommand\ndup\tshell\tscripts/existing-lane.sh\tbash scripts/existing-lane.sh\n'
  expect_refuse r8 missing-suite "R8 missing suite file -> exit 2 reason=missing-suite" \
    'id\tkind\tsuite_path\tcommand\ngone\tshell\tscripts/no-such-file.sh\tbash scripts/no-such-file.sh\n'

  # Row R9: unsafe argv (metacharacters, leading NAME=val, env bypass, -c flag, abs path, wrong target path, non-'-' vitest cmd)
  ok_argv=1; bad_argv_detail=""; r9_i=0
  for bad_cmd in \
    'bash scripts/s2.sh; true' \
    'bash scripts/s2.sh || true' \
    'FOO=1 bash scripts/s2.sh' \
    'env FOO=1 bash scripts/s2.sh' \
    'bash -c scripts/s2.sh' \
    '/bin/bash scripts/s2.sh' \
    'bash scripts/s1.sh'; do
    r9_i=$((r9_i + 1))
    D="$(mk_scratch "r9-$r9_i")"
    printf 'id\tkind\tsuite_path\tcommand\ns1\tshell\tscripts/s1.sh\tbash scripts/s1.sh\ns2\tshell\tscripts/s2.sh\t%s\n' "$bad_cmd" > "$D/scripts/list-tests-registry.tsv"
    rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
    if [[ "$rc" -ne 2 || -s "$D/run.log" ]] || ! grep -q 'reason=argv-unsafe row=s2$' <<<"$out"; then
      ok_argv=0; bad_argv_detail="cmd=[$bad_cmd] rc=$rc out=[$out]"
      break
    fi
  done
  [[ "$ok_argv" -eq 1 ]]; chk $? "R9 unsafe argv (;, ||, NAME=val, env, -c, /bin/bash, mismatched path) -> exit 2 reason=argv-unsafe, 0 suites ran" "$bad_argv_detail"

  expect_refuse r9b argv-unsafe "R9b vitest row with non-'-' command -> exit 2 reason=argv-unsafe" \
    'id\tkind\tsuite_path\tcommand\nv1\tvitest\tapps/web-platform/test/v1.test.ts\t--config=evil.ts\n'

  # Row R10: bad --tree (relative path, nonexistent dir, newline injection) -> exit 2 reason=bad-tree
  D="$(mk_scratch r10)"
  rc1=0; out1="$(bash "$D/scripts/run-list-tests.sh" --tree relative/path 2>&1 </dev/null)" || rc1=$?
  rc2=0; out2="$(bash "$D/scripts/run-list-tests.sh" --tree /nonexistent/dir/14839 2>&1 </dev/null)" || rc2=$?
  rc3=0; out3="$(bash "$D/scripts/run-list-tests.sh" --tree $'/tmp/ok\nLIST_TESTS verdict=PASS' 2>&1 </dev/null)" || rc3=$?
  [[ "$rc1" -eq 2 && "$rc2" -eq 2 && "$rc3" -eq 2 ]] \
    && grep -q 'reason=bad-tree$' <<<"$out1" \
    && grep -q 'reason=bad-tree$' <<<"$out2" \
    && [[ "$(printf '%s\n' "$out3" | wc -l)" -eq 1 ]] && grep -q 'tree=unresolved reason=bad-tree$' <<<"$out3"
  chk $? "R10 bad --tree (relative, nonexistent, newline) -> exit 2 single-line reason=bad-tree" "rc1=$rc1 rc2=$rc2 rc3=$rc3 out3=[$out3]"

  # Row R11: missing apps/web-platform/node_modules/vitest/package.json -> exit 2 reason=vitest-missing + hint
  D="$(mk_scratch r11)"
  rm -f "$D/apps/web-platform/node_modules/vitest/package.json"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$D/run.log" ]] && grep -q 'reason=vitest-missing$' <<<"$out" && grep -q 'npm ci --ignore-scripts' <<<"$out"
  chk $? "R11 missing vitest/package.json -> exit 2 reason=vitest-missing + install hint, 0 suites ran" "rc=$rc out=[$out]"

  # Row R12: unknown option -> exit 2 reason=usage
  D="$(mk_scratch r12)"
  rc=0; out="$(bash "$D/scripts/run-list-tests.sh" --bogus 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 ]] && grep -q 'reason=usage$' <<<"$out"
  chk $? "R12 unknown option -> exit 2 reason=usage" "rc=$rc out=[$out]"

  expect_refuse r13 bad-kind "R13 invalid kind -> exit 2 reason=bad-kind" \
    'id\tkind\tsuite_path\tcommand\ns1\truby\tscripts/s1.sh\tbash scripts/s1.sh\n'
  expect_refuse r14 bad-vitest-path "R14 vitest path outside apps/web-platform/ -> exit 2 reason=bad-vitest-path" \
    'id\tkind\tsuite_path\tcommand\nv1\tvitest\tscripts/v1.test.ts\t-\n'

  # Row R15: non-canonical paths (leading '-', '/./', '../', '//') -> exit 2 reason=malformed-row
  ok_path=1; bad_path_detail=""; r15_i=0
  for bad_path in \
    'apps/web-platform/--config=evil.ts' \
    'apps/web-platform/./infra/x.test.ts' \
    'apps/web-platform//test/v1.test.ts' \
    '../outside.sh'; do
    r15_i=$((r15_i + 1))
    D="$(mk_scratch "r15-$r15_i")"
    printf 'id\tkind\tsuite_path\tcommand\nbadp\tvitest\t%s\t-\n' "$bad_path" > "$D/scripts/list-tests-registry.tsv"
    rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
    if [[ "$rc" -ne 2 || -s "$D/run.log" ]] || ! grep -q 'reason=malformed-row row=badp$' <<<"$out"; then
      ok_path=0; bad_path_detail="path=[$bad_path] rc=$rc out=[$out]"
      break
    fi
  done
  [[ "$ok_path" -eq 1 ]]; chk $? "R15 non-canonical suite_path (leading -, /./, //, ../) -> exit 2 reason=malformed-row" "$bad_path_detail"

  # Row R16: symlinked suite_path escaping $TOP -> exit 2 reason=symlink-escape
  D="$(mk_scratch r16)"; assert_fixture_dir "$D"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$ROOT/outside-suite.sh"
  ln -sf "$ROOT/outside-suite.sh" "$D/scripts/s1.sh"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$D/run.log" ]] && grep -q 'reason=symlink-escape row=s1$' <<<"$out"
  chk $? "R16 symlinked suite_path escaping tree -> exit 2 reason=symlink-escape" "rc=$rc out=[$out]"

  # Row R17: symlinked target registry escaping $TOP under --tree -> exit 2 reason=symlink-escape
  D="$(mk_scratch r17)"; T="$(mk_scratch r17-target)"; assert_fixture_dir "$T"
  printf 'id\tkind\tsuite_path\tcommand\ns1\tshell\tscripts/s1.sh\tbash scripts/s1.sh\n' > "$ROOT/outside-reg.tsv"
  ln -sf "$ROOT/outside-reg.tsv" "$T/scripts/list-tests-registry.tsv"
  rc=0; out="$(PATH="$D/bin:$PATH" RUN_LOG="$D/run.log" bash "$D/scripts/run-list-tests.sh" --tree "$T" 2>&1 </dev/null)" || rc=$?
  [[ "$rc" -eq 2 && ! -s "$D/run.log" ]] && grep -q 'reason=symlink-escape row=registry$' <<<"$out"
  chk $? "R17 symlinked target registry under --tree -> exit 2 reason=symlink-escape" "rc=$rc out=[$out]"
fi

# ── Totals and anti-vacuity floor ──
echo ""
echo "cases_run=$CASES_RUN passes=$passes fails=$fails"
FLOOR=34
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
