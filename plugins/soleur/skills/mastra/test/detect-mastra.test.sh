#!/usr/bin/env bash
# plugins/soleur/skills/mastra/test/detect-mastra.test.sh — contract tests for detect-mastra.sh and
# for its wiring into soleur:plan's built-in stack-skills step.
#
# Fixtures live under mktemp -d. The detector runs no git, so no git environment is touched.
# Every check goes through check(), which counts both the checks run and the checks passed; the
# suite fails unless every check ran and passed (no hand-written floor to drift).

set -u

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DETECTOR="$TEST_DIR/../scripts/detect-mastra.sh"
PLUGIN_ROOT="$(cd "$TEST_DIR/../../.." && pwd)"
REF="$PLUGIN_ROOT/skills/plan/references/plan-community-discovery.md"

checks=0
pass=0
fail=0
check() {  # check <label> <0|1 result of the predicate>
  checks=$((checks + 1))
  if [[ "$2" -eq 0 ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi
}

WORK="$(mktemp -d)" || { echo "FAIL: mktemp"; exit 1; }
[[ -n "$WORK" && -d "$WORK" ]] || { echo "FAIL: mktemp returned no directory"; exit 1; }
trap 'rm -rf "${WORK:?}"' EXIT


expect() {  # expect <label> <expected-stdout> <dir>
  local got
  got="$(bash "$DETECTOR" "$3" 2>/dev/null)"
  [[ "$got" == "$2" ]]; local r=$?
  [[ "$r" -eq 0 ]] || echo "  expected [$2] got [$got]"
  check "$1" "$r"
}

YES_ROOT="$(printf 'stack=mastra\ndirs=.')"
NONE="$(printf 'stack=none\ndirs=')"

# --- positive shapes -----------------------------------------------------------------------------
p="$WORK/root-dep"; mkdir -p "$p"
printf '{\n  "name": "a",\n  "dependencies": {\n    "@mastra/core": "^1.86.0"\n  }\n}\n' > "$p/package.json"
expect "root dependencies" "$YES_ROOT" "$p"

p="$WORK/dev-dep-crlf"; mkdir -p "$p"
printf '{\r\n  "devDependencies": { "@mastra/core"  :  "1.0.0" }\r\n}\r\n' > "$p/package.json"
expect "devDependencies, CRLF, spaces before the colon" "$YES_ROOT" "$p"

p="$WORK/minified"; mkdir -p "$p"
printf '{"name":"m","dependencies":{"@mastra/core":"1"}}' > "$p/package.json"
expect "minified json" "$YES_ROOT" "$p"

p="$WORK/malformed"; mkdir -p "$p"
printf '{ "dependencies": { "@mastra/core": "1", }\n' > "$p/package.json"
expect "malformed json naming the key" "$YES_ROOT" "$p"

p="$WORK/workspace"; mkdir -p "$p"
mkdir -p "$p/apps/agent" "$p/apps/web"
printf '{ "name": "root", "private": true, "workspaces": ["apps/*"] }\n' > "$p/package.json"
printf '{ "dependencies": { "next": "16" } }\n' > "$p/apps/web/package.json"
printf '{ "dependencies": { "@mastra/core": "1" } }\n' > "$p/apps/agent/package.json"
expect "only one workspace package uses Mastra" "$(printf 'stack=mastra\ndirs=apps/agent')" "$p"

p="$WORK/three-workspaces"; mkdir -p "$p"
# Created in reverse order, so the listing order cannot pass the sort check by luck.
for m in c b a; do
  mkdir -p "$p/$m"
  printf '{ "dependencies": { "@mastra/core": "1" } }\n' > "$p/$m/package.json"
done
expect "every declaring package is listed, sorted (second and third members)" "$(printf 'stack=mastra\ndirs=a b c')" "$p"

p="$WORK/big-file"; mkdir -p "$p"
{ printf '{\n  "dependencies": {\n    "@mastra/core": "1",\n'; seq 1 100000 | sed 's/.*/    "pkg-&": "1",/'; printf '    "last": "1"\n  }\n}\n'; } > "$p/package.json"
# ~2.5 MB, far past any pipe buffer, so a piped grep -q that exits early always SIGPIPEs the writer.
expect "early match in a large file (no SIGPIPE false negative)" "$YES_ROOT" "$p"

# --- negative shapes -----------------------------------------------------------------------------
p="$WORK/mention-only"; mkdir -p "$p"
printf '{ "name": "b", "description": "may use \\"@mastra/core\\": later" }\n' > "$p/package.json"
expect "key mentioned inside a string value" "$NONE" "$p"

p="$WORK/similar-names"; mkdir -p "$p"
printf '{ "dependencies": { "@mastra/core-utils": "1", "mastra": "1", "@mastra/evals": "1" } }\n' > "$p/package.json"
expect "similar package names" "$NONE" "$p"

p="$WORK/node-modules-only"; mkdir -p "$p"
mkdir -p "$p/node_modules/x"
printf '{ "name": "c" }\n' > "$p/package.json"
printf '{ "dependencies": { "@mastra/core": "1" } }\n' > "$p/node_modules/x/package.json"
expect "dependency only under node_modules" "$NONE" "$p"

p="$WORK/examples-only"; mkdir -p "$p"
mkdir -p "$p/examples/demo"
printf '{ "name": "d" }\n' > "$p/package.json"
printf '{ "dependencies": { "@mastra/core": "1" } }\n' > "$p/examples/demo/package.json"
expect "dependency only under examples/" "$NONE" "$p"

p="$WORK/dot-folder-only"; mkdir -p "$p"
mkdir -p "$p/.cache/x"
printf '{ "dependencies": { "@mastra/core": "1" } }\n' > "$p/.cache/x/package.json"
expect "dependency only under a dot folder" "$NONE" "$p"

# One negative per skipped build/sample folder name (node_modules and examples are above).
for skipped in dist build coverage fixtures templates __fixtures__; do
  p="$WORK/skip-$skipped"; mkdir -p "$p/$skipped/x"
  printf '{ "dependencies": { "@mastra/core": "1" } }\n' > "$p/$skipped/x/package.json"
  expect "dependency only under $skipped/" "$NONE" "$p"
done

p="$WORK/depth-five"; mkdir -p "$p/a/b/c/d"
printf '{ "dependencies": { "@mastra/core": "1" } }\n' > "$p/a/b/c/d/package.json"
expect "package at the deepest scanned level" "$(printf 'stack=mastra\ndirs=a/b/c/d')" "$p"

p="$WORK/too-deep"; mkdir -p "$p"
mkdir -p "$p/a/b/c/d/e"
printf '{ "dependencies": { "@mastra/core": "1" } }\n' > "$p/a/b/c/d/e/package.json"
expect "package deeper than five levels" "$NONE" "$p"

p="$WORK/empty"; mkdir -p "$p"
expect "no package.json" "$NONE" "$p"

# --- usage ---------------------------------------------------------------------------------------
out="$(bash "$DETECTOR" --bogus 2>/dev/null)"; rc=$?
[[ "$rc" -eq 1 && -z "$out" ]]; check "unknown option: exit 1 and no stack= line (rc=$rc out=[$out])" $?
err="$(bash "$DETECTOR" "$WORK/does-not-exist" 2>&1 >/dev/null)"; rc=$?
[[ "$rc" -eq 1 && "$err" == *"not a directory"* ]]; check "missing root: exit 1 with a reason (rc=$rc)" $?

# --- wiring: plan's built-in stack-skills step ---------------------------------------------------
grep -q -F '**Plugin root in this file:**' "$REF"; check "reference carries the plugin-root notice" $?
grep -q -E '^\|.*detect-mastra\.sh.*\| `soleur:mastra` \|$' "$REF"; check "Step 0 table has a soleur:mastra row keyed on the detector" $?
grep -q -E '^[[:space:]]*bash "\$\{CLAUDE_PLUGIN_ROOT\}/skills/mastra/scripts/detect-mastra\.sh" \.$' "$REF"
check "Step 0 runs detect-mastra.sh with the bare plugin-root form" $?
grep -q -E '^[[:space:]]*bash "\$\{CLAUDE_PLUGIN_ROOT\}/skills/mastra/scripts/privacy-check\.sh" \.$' "$REF"
check "Step 0 runs privacy-check.sh with the bare plugin-root form" $?
grep -q -F -- '- soleur:mastra (stack=mastra; dirs=' "$REF"; check "Step 0 pins the bullet schema" $?
grep -q -x -F '## Built-in stack skills (always runs)' "$REF"; check "the stack-skills section heading says it always runs" $?

echo "detect-mastra: PASS=$pass FAIL=$fail CHECKS=$checks"
[[ "$fail" -eq 0 && "$pass" -eq "$checks" && "$checks" -ge 1 ]]
