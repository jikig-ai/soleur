#!/usr/bin/env bash
# Real end-to-end verification for scripts/run-list-tests.sh (proposal 14839-06).
#
# Materializes one throwaway git repository copy of HEAD via read-only alternates (0 loose objects)
# with symlinked apps/web-platform/node_modules and runs the real scripts/run-list-tests.sh
# --tree "$SCRATCH" over the full registry:
#   Row 1: adding apps/web-platform/server/__list_test_probe_bwrap.ts naming /usr/bin/bwrap -> FAIL (exit 1)
#   Row 2: replacing it with apps/web-platform/server/__list_test_probe_ordinary.ts -> PASS (exit 0)
#
# Registered explicitly in scripts/test-all.sh under want_webplat (last shard) because it requires
# apps/web-platform/node_modules/vitest and runs once per CI without extending shard 1's critical path.
#
# shellcheck disable=SC2016,SC2319
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../.." && pwd -P)"
# shellcheck source=../../../plugins/soleur/test/test-helpers.sh
source "$REPO_ROOT/plugins/soleur/test/test-helpers.sh" || { printf 'FATAL: could not source test-helpers.sh\n' >&2; exit 2; }
set +e -uo pipefail

SUT="$REPO_ROOT/scripts/run-list-tests.sh"
REG="$REPO_ROOT/scripts/list-tests-registry.tsv"

CASES_RUN=0; passes=0; fails=0; FAILED=()
pass() { passes=$((passes + 1)); printf '  [ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); FAILED+=("$1"); printf '  [FAIL] %s\n' "$1" >&2; [[ -n "${2:-}" ]] && printf '        %s\n' "$2" >&2; return 0; }
chk() { CASES_RUN=$((CASES_RUN + 1)); if [[ "${1:-1}" -eq 0 ]]; then pass "$2"; else fail "$2" "${3:-}"; fi; }

# Instrument self-test (ADR-193).
pass "selftest" >/dev/null; fail "selftest" >/dev/null 2>&1
[[ "$passes" -eq 1 && "$fails" -eq 1 && "${#FAILED[@]}" -eq 1 ]] || { printf '[FATAL] pass()/fail() do not move their own counters\n' >&2; exit 1; }
chk 0 "selftest" >/dev/null; chk 1 "selftest" >/dev/null 2>&1
[[ "$passes" -eq 2 && "$fails" -eq 2 && "$CASES_RUN" -eq 2 ]] || { printf '[FATAL] chk() does not route by its status\n' >&2; exit 1; }
CASES_RUN=0; passes=0; fails=0; FAILED=()

ROOT="$(mktemp -d "$TMPDIR/run-list-tests-e2e.XXXXXXXX")" || { printf 'FATAL: mktemp failed\n' >&2; exit 2; }
assert_fixture_dir "$ROOT"
trap 'rm -rf "$ROOT"; declare -F _soleur_sb_cleanup >/dev/null && _soleur_sb_cleanup' EXIT

[[ -x "$SUT" && -r "$REG" ]]; chk $? "setup: scripts/run-list-tests.sh and scripts/list-tests-registry.tsv exist" ""
[[ -f "$REPO_ROOT/apps/web-platform/node_modules/vitest/package.json" ]]
chk $? "setup: apps/web-platform/node_modules/vitest/package.json exists" ""

if [[ -x "$SUT" && -r "$REG" && -f "$REPO_ROOT/apps/web-platform/node_modules/vitest/package.json" ]]; then
  expected_rows="$(bash "$SUT" --print-rows 2>/dev/null | awk 'NF > 0 { n++ } END { print n + 0 }')"
  head_oid="$(git -C "$REPO_ROOT" rev-parse --verify HEAD)" || { printf 'FATAL: rev-parse HEAD failed\n' >&2; exit 2; }
  obj_dir="$(git -C "$REPO_ROOT" rev-parse --path-format=absolute --git-path objects)" || { printf 'FATAL: git-path objects failed\n' >&2; exit 2; }
  obj_fmt="$(git -C "$REPO_ROOT" rev-parse --show-object-format)" || { printf 'FATAL: show-object-format failed\n' >&2; exit 2; }

  SCRATCH="$ROOT/repo"
  assert_fixture_dir "$SCRATCH"
  mkdir -p "$SCRATCH" || { printf 'FATAL: mkdir failed\n' >&2; exit 2; }

  # Isolate git environment and materialize HEAD via read-only alternates borrow (0 loose objects).
  git_fixture_env "$ROOT" || { printf 'FATAL: git_fixture_env refused %s\n' "$ROOT" >&2; exit 2; }
  git -C "$SCRATCH" init -q --template= --object-format="$obj_fmt" || { printf 'FATAL: git init failed\n' >&2; exit 2; }
  mkdir -p "$SCRATCH/.git/objects/info" || { printf 'FATAL: mkdir alternates dir failed\n' >&2; exit 2; }
  printf '%s\n' "$obj_dir" > "$SCRATCH/.git/objects/info/alternates" || { printf 'FATAL: write alternates failed\n' >&2; exit 2; }
  git -C "$SCRATCH" update-ref HEAD "$head_oid" || { printf 'FATAL: update-ref HEAD failed\n' >&2; exit 2; }
  git -C "$SCRATCH" read-tree "$head_oid" || { printf 'FATAL: read-tree failed\n' >&2; exit 2; }
  git -C "$SCRATCH" checkout-index -a -f || { printf 'FATAL: checkout-index failed\n' >&2; exit 2; }

  ln -s "$REPO_ROOT/apps/web-platform/node_modules" "$SCRATCH/apps/web-platform/node_modules"
  # plugins/soleur/test/harness-parity-tree.test.ts imports yaml via bun resolution up to repo-root node_modules;
  # prefer root node_modules when present, else reuse apps/web-platform/node_modules (which test-webplat CI installs).
  if [[ -d "$REPO_ROOT/node_modules" && ! -e "$SCRATCH/node_modules" ]]; then
    ln -s "$REPO_ROOT/node_modules" "$SCRATCH/node_modules"
  elif [[ -d "$REPO_ROOT/apps/web-platform/node_modules" && ! -e "$SCRATCH/node_modules" ]]; then
    ln -s "$REPO_ROOT/apps/web-platform/node_modules" "$SCRATCH/node_modules"
  fi
  SCRATCH_P="$(cd -P "$SCRATCH" && pwd -P)"

  # Row 1: adding a server file naming /usr/bin/bwrap MUST FAIL (and non-vitest suites still run)
  PROBE_BWRAP="$SCRATCH/apps/web-platform/server/__list_test_probe_bwrap.ts"
  printf 'export const PROBE = "/usr/bin/bwrap";\n' > "$PROBE_BWRAP"
  rc1=0; out1="$(bash "$SUT" --tree "$SCRATCH" 2>&1 </dev/null)" || rc1=$?
  [[ "$rc1" -eq 1 ]]; chk $? "Row 1 (/usr/bin/bwrap probe): exits 1" "rc=$rc1"
  grep -q 'unexpected bwrap site in server/__list_test_probe_bwrap\.ts' <<<"$out1"
  chk $? "Row 1 (/usr/bin/bwrap probe): c4-render-argv-fixture reports unexpected bwrap site" "$(printf '%s\n' "$out1" | tail -n 30)"
  grep -qE "^LIST_TESTS verdict=RED ran=${expected_rows} failed=1 seconds=[0-9]+ tree=${SCRATCH_P}$" <<<"$out1"
  chk $? "Row 1 (/usr/bin/bwrap probe): terminal line reports exact ran=${expected_rows} failed=1 tree=${SCRATCH_P}" "$(printf '%s\n' "$out1" | tail -n 10)"
  grep -q '^LIST_TEST id=harness-parity-tree kind=bun verdict=PASS rc=0$' <<<"$out1"
  chk $? "Row 1 (/usr/bin/bwrap probe): non-vitest harness-parity-tree still executes and passes" "$(printf '%s\n' "$out1" | tail -n 10)"

  # Row 2: replacing with an ordinary server file MUST PASS
  rm -f "$PROBE_BWRAP"
  PROBE_ORD="$SCRATCH/apps/web-platform/server/__list_test_probe_ordinary.ts"
  printf 'export const PROBE_ORDINARY = 42;\n' > "$PROBE_ORD"
  rc2=0; out2="$(bash "$SUT" --tree "$SCRATCH" 2>&1 </dev/null)" || rc2=$?
  [[ "$rc2" -eq 0 ]]; chk $? "Row 2 (ordinary file probe): exits 0" "rc=$rc2 tail=[$(printf '%s\n' "$out2" | tail -n 20)]"
  grep -qE "^LIST_TESTS verdict=PASS ran=${expected_rows} failed=0 seconds=[0-9]+ tree=${SCRATCH_P}$" <<<"$out2"
  chk $? "Row 2 (ordinary file probe): terminal line reports exact ran=${expected_rows} failed=0 tree=${SCRATCH_P}" "$(printf '%s\n' "$out2" | tail -n 10)"
  ! grep -q 'unexpected bwrap site' <<<"$out2"
  chk $? "Row 2 (ordinary file probe): no unexpected bwrap site reported" ""
fi

echo ""
echo "cases_run=$CASES_RUN passes=$passes fails=$fails"
FLOOR=9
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
echo "run-list-tests-e2e: all $passes assertions passed"
