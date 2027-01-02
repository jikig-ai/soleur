#!/usr/bin/env bash
# run-list-tests.sh — run every central-list / census test registered in scripts/list-tests-registry.tsv.
#
# Usage:
#   bash scripts/run-list-tests.sh [--help] [--print-rows] [--tree <abs-dir>]
#
# Contract:
#   - Reads <tree>/scripts/list-tests-registry.tsv when --tree <abs-dir> has one (falling back to
#     the registry adjacent to this script when the target tree has no registry yet).
#   - Validates all rows before running any suite (header, schema, canonical non-symlink paths inside
#     <tree>, uniqueness, non-infra exclusion for #13898, non-overlap with LANE_MEMBERS, exact
#     kind-to-interpreter+path argv allowlist, apps/web-platform/node_modules/vitest/package.json).
#   - Scrubs git-location environment variables before dispatching any suite.
#   - Batches all vitest rows into one `bunx vitest run` inside `<tree>/apps/web-platform`, then
#     runs non-vitest rows sequentially with `< /dev/null`, never short-circuiting on failure.
#   - Prints `LIST_TEST id=<id> kind=<kind> verdict=PASS|RED rc=<rc>` per execution unit (`vitest-batch`
#     counts as 1 failed unit even if multiple vitest files fail; consult vitest output for details)
#     and a terminal `LIST_TESTS verdict=PASS|RED ran=<rows> failed=<units> seconds=<s> tree=<top>[ reason=<r>[ ...]]`.
#   - Exit: 0 all passed · 1 at least one suite failed · 2 unmeasured / malformed / unsafe / usage.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)" || {
  printf 'LIST_TESTS verdict=RED ran=0 failed=0 seconds=0 tree=unresolved reason=no-top\n'
  exit 2
}
SCRIPT_TOP="$(cd "$SCRIPT_DIR/.." && pwd -P)" || {
  printf 'LIST_TESTS verdict=RED ran=0 failed=0 seconds=0 tree=unresolved reason=no-top\n'
  exit 2
}
TOP="$SCRIPT_TOP"
PRINT_ROWS=0
SAW_TREE=0

die_unmeasured() {
  local reason="$1" detail="${2:-}" tree="${3:-$TOP}"
  printf 'LIST_TESTS verdict=RED ran=0 failed=0 seconds=0 tree=%s reason=%s%s\n' \
    "$tree" "$reason" "${detail:+ $detail}"
  exit 2
}

if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
  cat <<'EOF'
usage: bash scripts/run-list-tests.sh [--help] [--print-rows] [--tree <abs-dir>]
  --print-rows      validate the registry and print id<TAB>kind<TAB>suite_path<TAB>command rows
  --tree <abs-dir>  run against an alternate checkout (uses <tree>/scripts/list-tests-registry.tsv if present)
Output:
  LIST_TEST id=<id> kind=<vitest|shell|bun|python> verdict=PASS|RED rc=<rc>
  LIST_TESTS verdict=PASS|RED ran=<rows> failed=<failed-units> seconds=<s> tree=<top>[ reason=<r>[ row=<id>|line=<n>]]
Exit: 0 all passed, 1 at least one suite failed, 2 unmeasured / malformed / unsafe / usage
EOF
  exit 0
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --print-rows)
      [[ "$PRINT_ROWS" -eq 0 ]] || die_unmeasured usage
      PRINT_ROWS=1
      shift
      ;;
    --tree)
      [[ "$SAW_TREE" -eq 0 && $# -ge 2 ]] || die_unmeasured usage
      SAW_TREE=1
      raw_tree="$2"
      case "$raw_tree" in
        *$'\n'*|*$'\r'*) die_unmeasured bad-tree "" "unresolved" ;;
        /*) ;;
        *) die_unmeasured bad-tree "" "${raw_tree:-unresolved}" ;;
      esac
      [[ -d "$raw_tree" ]] || die_unmeasured bad-tree "" "$raw_tree"
      TOP="$(cd -P -- "$raw_tree" 2>/dev/null && pwd -P)" || die_unmeasured bad-tree "" "$raw_tree"
      case "$TOP" in
        *$'\n'*|*$'\r'*) die_unmeasured bad-tree "" "unresolved" ;;
      esac
      shift 2
      ;;
    *)
      die_unmeasured usage
      ;;
  esac
done

# When --tree is passed and the target tree carries its own registry, read that registry so
# registry, suite files, and LANE_MEMBERS stay coherent across branches/combined trees.
REG="$SCRIPT_DIR/list-tests-registry.tsv"
if [[ "$SAW_TREE" -eq 1 && ( -e "$TOP/scripts/list-tests-registry.tsv" || -L "$TOP/scripts/list-tests-registry.tsv" ) ]]; then
  reg_cand="$TOP/scripts/list-tests-registry.tsv"
  [[ ! -L "$reg_cand" ]] || die_unmeasured symlink-escape "row=registry"
  [[ -f "$reg_cand" && -r "$reg_cand" ]] || die_unmeasured registry-missing
  reg_dir_real="$(cd -P -- "$(dirname "$reg_cand")" 2>/dev/null && pwd -P)" || die_unmeasured registry-missing
  [[ "$reg_dir_real/list-tests-registry.tsv" == "$TOP/scripts/list-tests-registry.tsv" ]] || die_unmeasured symlink-escape "row=registry"
  REG="$reg_cand"
fi

[[ -r "$REG" ]] || die_unmeasured registry-missing

ARGV_SAFE_RE='^[A-Za-z0-9_./:+,@%-]+( [A-Za-z0-9_./:=+,@%-]+)*$'
ID_SAFE_RE='^[A-Za-z0-9_.-]+$'
PATH_SAFE_RE='^[A-Za-z0-9_][A-Za-z0-9_.-]*(/[A-Za-z0-9_][A-Za-z0-9_.-]*)*$'
WANT_HEADER=$'id\tkind\tsuite_path\tcommand'

saw_header=0
lineno=0
ids_seen=$'\n'
paths_seen=$'\n'
ROW_IDS=()
ROW_KINDS=()
ROW_PATHS=()
ROW_CMDS=()
VITEST_REL=()

while IFS= read -r line || [[ -n "$line" ]]; do
  lineno=$((lineno + 1))
  # Strip optional trailing CR for safety.
  line="${line%$'\r'}"
  # Skip blank lines and comment lines.
  [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue

  if [[ "$saw_header" -eq 0 ]]; then
    [[ "$line" == "$WANT_HEADER" ]] || die_unmeasured bad-header "line=$lineno"
    saw_header=1
    continue
  fi

  # Verify exact 4 tab-separated columns (exactly 3 tabs in the line).
  t1="${line#*$'\t'}"
  [[ "$t1" != "$line" ]] || die_unmeasured malformed-row "line=$lineno"
  t2="${t1#*$'\t'}"
  [[ "$t2" != "$t1" ]] || die_unmeasured malformed-row "line=$lineno"
  t3="${t2#*$'\t'}"
  [[ "$t3" != "$t2" ]] || die_unmeasured malformed-row "line=$lineno"
  [[ "$t3" != *$'\t'* ]] || die_unmeasured malformed-row "line=$lineno"

  IFS=$'\t' read -r rid rkind rpath rcmd <<<"$line"
  [[ -n "$rid" && -n "$rkind" && -n "$rpath" && -n "$rcmd" ]] || die_unmeasured malformed-row "line=$lineno"
  [[ "$rid" =~ $ID_SAFE_RE ]] || die_unmeasured malformed-row "line=$lineno"

  case "$ids_seen" in
    *$'\n'"$rid"$'\n'*) die_unmeasured dup-id "row=$rid" ;;
  esac
  ids_seen="${ids_seen}${rid}"$'\n'

  case "$rkind" in
    vitest|shell|bun|python) ;;
    *) die_unmeasured bad-kind "row=$rid" ;;
  esac

  # Canonical relative path only: no leading '-', no '.', no '..', no '//', no whitespace/backslashes.
  [[ "$rpath" =~ $PATH_SAFE_RE ]] || die_unmeasured malformed-row "row=$rid"
  case "/$rpath/" in
    */./*|*/../*) die_unmeasured malformed-row "row=$rid" ;;
  esac

  case "$paths_seen" in
    *$'\n'"$rpath"$'\n'*) die_unmeasured dup-suite "row=$rid" ;;
  esac
  paths_seen="${paths_seen}${rpath}"$'\n'

  case "$rpath" in
    apps/web-platform/infra/*) die_unmeasured infra-excluded "row=$rid" ;;
  esac

  if [[ "$rkind" == "vitest" ]]; then
    case "$rpath" in
      apps/web-platform/*) ;;
      *) die_unmeasured bad-vitest-path "row=$rid" ;;
    esac
    [[ "$rcmd" == "-" ]] || die_unmeasured argv-unsafe "row=$rid"
    VITEST_REL+=("${rpath#apps/web-platform/}")
  else
    [[ "$rcmd" =~ $ARGV_SAFE_RE ]] || die_unmeasured argv-unsafe "row=$rid"
    IFS=' ' read -r -a rargs <<<"$rcmd"
    case "$rkind" in
      shell)
        [[ "${#rargs[@]}" -eq 2 && "${rargs[0]}" == "bash" && "${rargs[1]}" == "$rpath" ]] || die_unmeasured argv-unsafe "row=$rid"
        ;;
      bun)
        [[ "${#rargs[@]}" -eq 3 && "${rargs[0]}" == "bun" && "${rargs[1]}" == "test" && "${rargs[2]}" == "$rpath" ]] || die_unmeasured argv-unsafe "row=$rid"
        ;;
      python)
        [[ "${#rargs[@]}" -eq 2 && ( "${rargs[0]}" == "python3" || "${rargs[0]}" == "python" ) && "${rargs[1]}" == "$rpath" ]] || die_unmeasured argv-unsafe "row=$rid"
        ;;
    esac
  fi

  ROW_IDS+=("$rid")
  ROW_KINDS+=("$rkind")
  ROW_PATHS+=("$rpath")
  ROW_CMDS+=("$rcmd")
done < "$REG"

[[ "$saw_header" -eq 1 ]] || die_unmeasured bad-header
[[ "${#ROW_IDS[@]}" -ge 1 ]] || die_unmeasured no-rows

if [[ "$PRINT_ROWS" -eq 1 ]]; then
  for i in "${!ROW_IDS[@]}"; do
    printf '%s\t%s\t%s\t%s\n' "${ROW_IDS[$i]}" "${ROW_KINDS[$i]}" "${ROW_PATHS[$i]}" "${ROW_CMDS[$i]}"
  done
  exit 0
fi

# Verify every registered suite exists as a regular non-symlink file physically inside $TOP.
for i in "${!ROW_PATHS[@]}"; do
  rid="${ROW_IDS[$i]}"
  rpath="${ROW_PATHS[$i]}"
  suite_abs="$TOP/$rpath"
  [[ ! -L "$suite_abs" ]] || die_unmeasured symlink-escape "row=$rid"
  [[ -f "$suite_abs" ]] || die_unmeasured missing-suite "row=$rid"
  suite_dir_real="$(cd -P -- "$(dirname "$suite_abs")" 2>/dev/null && pwd -P)" || die_unmeasured missing-suite "row=$rid"
  [[ "$suite_dir_real/$(basename "$suite_abs")" == "$TOP/$rpath" ]] || die_unmeasured symlink-escape "row=$rid"
done

# Cross-check against LANE_MEMBERS in $TOP/scripts/pre-push-ratchet-lane.sh (single-pass token parse, zero overlap).
LANE_FILE="$TOP/scripts/pre-push-ratchet-lane.sh"
if [[ -r "$LANE_FILE" ]]; then
  lane_tokens=$'\n'"$(awk '
    /^# __LANE_MEMBERS_BEGIN__/ { on = 1; next }
    /^# __LANE_MEMBERS_END__/ { on = 0; next }
    on && /\|/ {
      s = $0
      sub(/^[[:space:]]*"/, "", s)
      sub(/"[[:space:]]*$/, "", s)
      n = split(s, a, "|")
      if (n >= 3) {
        m = split(a[3], t, /[[:space:]]+/)
        for (k = 1; k <= m; k++) if (t[k] != "") print t[k]
      }
    }
  ' "$LANE_FILE")"$'\n'
  if [[ "$lane_tokens" != $'\n\n' ]]; then
    for i in "${!ROW_PATHS[@]}"; do
      rpath="${ROW_PATHS[$i]}"
      case "$lane_tokens" in
        *$'\n'"$rpath"$'\n'*) die_unmeasured lane-duplicate "row=${ROW_IDS[$i]}" ;;
      esac
    done
  fi
fi

# Fail closed before dispatching anything if vitest rows exist and vitest is not installed in $TOP.
if [[ "${#VITEST_REL[@]}" -gt 0 ]]; then
  if [[ ! -f "$TOP/apps/web-platform/node_modules/vitest/package.json" ]]; then
    printf 'hint: run (cd %s/apps/web-platform && npm ci --ignore-scripts)\n' "$TOP" >&2
    die_unmeasured vitest-missing
  fi
fi

# Scrub inherited git-location environment variables before running any suite.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_TEMPLATE_DIR GIT_EXEC_PATH GIT_PREFIX

t0=$SECONDS
ran=0
failed=0

if [[ "${#VITEST_REL[@]}" -gt 0 ]]; then
  vrc=0
  ( cd "$TOP/apps/web-platform" && bunx vitest run "${VITEST_REL[@]}" ) < /dev/null || vrc=$?
  vverdict=PASS
  if (( vrc != 0 )); then
    vverdict=RED
    failed=$((failed + 1))
  fi
  printf 'LIST_TEST id=vitest-batch kind=vitest verdict=%s rc=%d\n' "$vverdict" "$vrc"
  ran=$((ran + ${#VITEST_REL[@]}))
fi

for i in "${!ROW_IDS[@]}"; do
  rkind="${ROW_KINDS[$i]}"
  [[ "$rkind" != "vitest" ]] || continue
  rid="${ROW_IDS[$i]}"
  rcmd="${ROW_CMDS[$i]}"
  IFS=' ' read -r -a args <<<"$rcmd"
  rc=0
  ( cd "$TOP" && "${args[@]}" ) < /dev/null || rc=$?
  rverdict=PASS
  if (( rc != 0 )); then
    rverdict=RED
    failed=$((failed + 1))
  fi
  printf 'LIST_TEST id=%s kind=%s verdict=%s rc=%d\n' "$rid" "$rkind" "$rverdict" "$rc"
  ran=$((ran + 1))
done

elapsed=$((SECONDS - t0))
if (( failed == 0 )); then
  printf 'LIST_TESTS verdict=PASS ran=%d failed=0 seconds=%d tree=%s\n' "$ran" "$elapsed" "$TOP"
  exit 0
fi
printf 'LIST_TESTS verdict=RED ran=%d failed=%d seconds=%d tree=%s\n' "$ran" "$failed" "$elapsed" "$TOP"
exit 1
