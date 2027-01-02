#!/usr/bin/env bash
# run-list-tests.sh — run every central-list / census test registered in scripts/list-tests-registry.tsv.
#
# Usage:
#   bash scripts/run-list-tests.sh [--print-rows] [--tree <abs-dir>]
#
# Contract:
#   - Reads the trusted registry adjacent to this script (scripts/list-tests-registry.tsv).
#   - Validates all rows before running any suite (header, schema, uniqueness, non-infra exclusion
#     for #13898, non-overlap with scripts/pre-push-ratchet-lane.sh LANE_MEMBERS, file existence,
#     non-vitest argv allowlist, apps/web-platform/node_modules/vitest/package.json presence).
#   - Scrubs git-location environment variables before dispatching any suite.
#   - Batches all vitest rows into one `bunx vitest run` inside `<tree>/apps/web-platform`, then
#     runs non-vitest rows sequentially with `< /dev/null`, never short-circuiting on failure.
#   - Prints `LIST_TEST id=<id> kind=<kind> verdict=PASS|RED rc=<rc>` per unit and a terminal
#     `LIST_TESTS verdict=PASS|RED ran=<n> failed=<f> seconds=<s> tree=<top>[ reason=<r>]`.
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
REG="$SCRIPT_DIR/list-tests-registry.tsv"
TOP="$SCRIPT_TOP"
PRINT_ROWS=0
SAW_TREE=0

die_unmeasured() {
  local reason="$1" tree="${2:-$TOP}"
  printf 'LIST_TESTS verdict=RED ran=0 failed=0 seconds=0 tree=%s reason=%s\n' "$tree" "$reason"
  exit 2
}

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
        /*) ;;
        *) die_unmeasured bad-tree "${raw_tree:-unresolved}" ;;
      esac
      [[ -d "$raw_tree" ]] || die_unmeasured bad-tree "$raw_tree"
      TOP="$(cd -P "$raw_tree" 2>/dev/null && pwd -P)" || die_unmeasured bad-tree "$raw_tree"
      shift 2
      ;;
    *)
      die_unmeasured usage
      ;;
  esac
done

[[ -r "$REG" ]] || die_unmeasured registry-missing

ARGV_SAFE_RE='^[A-Za-z0-9_./:+,@%-]+( [A-Za-z0-9_./:=+,@%-]+)*$'
ID_SAFE_RE='^[A-Za-z0-9_.-]+$'
WANT_HEADER=$'id\tkind\tsuite_path\tcommand'

saw_header=0
ids_seen=$'\n'
paths_seen=$'\n'
ROW_IDS=()
ROW_KINDS=()
ROW_PATHS=()
ROW_CMDS=()
VITEST_REL=()

while IFS= read -r line || [[ -n "$line" ]]; do
  # Strip optional trailing CR for safety.
  line="${line%$'\r'}"
  # Skip blank lines and comment lines.
  case "$line" in
    ""|"#"*) continue ;;
  esac
  if [[ "$line" =~ ^[[:space:]]*$ ]] || [[ "$line" =~ ^[[:space:]]*# ]]; then
    continue
  fi

  if [[ "$saw_header" -eq 0 ]]; then
    [[ "$line" == "$WANT_HEADER" ]] || die_unmeasured bad-header
    saw_header=1
    continue
  fi

  # Verify exact 4 tab-separated columns (exactly 3 tabs in the line).
  t1="${line#*$'\t'}"
  [[ "$t1" != "$line" ]] || die_unmeasured malformed-row
  t2="${t1#*$'\t'}"
  [[ "$t2" != "$t1" ]] || die_unmeasured malformed-row
  t3="${t2#*$'\t'}"
  [[ "$t3" != "$t2" ]] || die_unmeasured malformed-row
  [[ "$t3" != *$'\t'* ]] || die_unmeasured malformed-row

  IFS=$'\t' read -r rid rkind rpath rcmd <<<"$line"
  [[ -n "$rid" && -n "$rkind" && -n "$rpath" && -n "$rcmd" ]] || die_unmeasured malformed-row
  [[ "$rid" =~ $ID_SAFE_RE ]] || die_unmeasured malformed-row

  case "$ids_seen" in
    *$'\n'"$rid"$'\n'*) die_unmeasured dup-id ;;
  esac
  ids_seen="${ids_seen}${rid}"$'\n'

  case "$rkind" in
    vitest|shell|bun|python) ;;
    *) die_unmeasured bad-kind ;;
  esac

  case "$rpath" in
    /*|..|../*|*/..|*/../*) die_unmeasured malformed-row ;;
  esac

  case "$paths_seen" in
    *$'\n'"$rpath"$'\n'*) die_unmeasured dup-suite ;;
  esac
  paths_seen="${paths_seen}${rpath}"$'\n'

  case "$rpath" in
    apps/web-platform/infra/*) die_unmeasured infra-excluded ;;
  esac

  if [[ "$rkind" == "vitest" ]]; then
    case "$rpath" in
      apps/web-platform/*) ;;
      *) die_unmeasured bad-vitest-path ;;
    esac
    VITEST_REL+=("${rpath#apps/web-platform/}")
  else
    [[ "$rcmd" =~ $ARGV_SAFE_RE ]] || die_unmeasured argv-unsafe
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

# Verify every registered suite exists in $TOP before running anything.
for i in "${!ROW_PATHS[@]}"; do
  [[ -f "$TOP/${ROW_PATHS[$i]}" ]] || die_unmeasured missing-suite
done

# Cross-check against LANE_MEMBERS in $TOP/scripts/pre-push-ratchet-lane.sh (read-only parse, zero overlap).
LANE_FILE="$TOP/scripts/pre-push-ratchet-lane.sh"
if [[ -r "$LANE_FILE" ]]; then
  lane_argvs="$(awk '
    /^# __LANE_MEMBERS_BEGIN__/ { on = 1; next }
    /^# __LANE_MEMBERS_END__/ { on = 0; next }
    on && /\|/ {
      s = $0
      sub(/^[[:space:]]*"/, "", s)
      sub(/"[[:space:]]*$/, "", s)
      n = split(s, a, "|")
      if (n >= 3) print a[3]
    }
  ' "$LANE_FILE")"
  if [[ -n "$lane_argvs" ]]; then
    for i in "${!ROW_PATHS[@]}"; do
      rpath="${ROW_PATHS[$i]}"
      if awk -v p="$rpath" '{ for (j = 1; j <= NF; j++) if ($j == p) { found = 1; exit } } END { exit !found }' <<<"$lane_argvs"; then
        die_unmeasured lane-duplicate
      fi
    done
  fi
fi

# Fail closed before dispatching anything if vitest rows exist and vitest is not installed in $TOP.
if [[ "${#VITEST_REL[@]}" -gt 0 ]]; then
  [[ -f "$TOP/apps/web-platform/node_modules/vitest/package.json" ]] || die_unmeasured vitest-missing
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
  read -r -a args <<<"$rcmd"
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
