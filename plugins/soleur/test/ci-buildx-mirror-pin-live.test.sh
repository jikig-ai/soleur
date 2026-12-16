#!/usr/bin/env bash
# Guard 1 LIVE suite (#14288, plan 2026-12-16-ci-eliminate-unauthenticated-docker-hub-pulls, Guard Contract):
# over the TRACKED tree, every docker/setup-buildx-action step bootstraps BuildKit only from the one pinned
# mirror.gcr.io image, no file hand-rolls a `buildx create` builder, and nothing under .github/ overrides
# BuildKit's registry configuration.
#
# The verdict is a property of the whole tree, so this is the label in ALWAYS_ON_SUITES
# (scripts/lib/test-affected-paths.sh); the synthetic-fixture unit suite ci-buildx-mirror-pin.test.sh is
# edge-selected. Both source the one checker, plugins/soleur/test/lib/check-buildx-pins.sh.
#
# POPULATION. The checker decides; git only narrows what it reads, and each narrowing is a superset of what
# a clause can match:
#   - clauses 1-4 and 6: every tracked file under .github/ (the checker keeps .github/workflows/ and
#     .github/actions/ *.yml|*.yaml for 1-4, and drops .github/scripts/test/fixtures-* for 6);
#   - clause 5: every tracked text file containing `buildx` (git grep -lI), since `buildx[[:space:]]+create`,
#     even split across a trailing backslash, cannot match a file without that token.
# Fails when it finds no setup-buildx step (the checker's step-total floor) and prints `<N> setup-buildx
# steps checked`. Today's population: 4 steps (ci.yml, reusable-release.yml, build-inngest-config-bundle.yml,
# egress-chain-measure.yml).
#
# Run: bash plugins/soleur/test/ci-buildx-mirror-pin-live.test.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
CHECKER="$SCRIPT_DIR/lib/check-buildx-pins.sh"

case "$REPO_ROOT" in
  /?*) : ;;
  *) echo "FATAL: REPO_ROOT is not absolute: ${REPO_ROOT:-<empty>}" >&2; exit 2 ;;
esac

# shellcheck source=plugins/soleur/test/test-helpers.sh
source "$SCRIPT_DIR/test-helpers.sh"
[[ -f "$CHECKER" ]] || { echo "FATAL: checker missing at $CHECKER" >&2; exit 2; }
# shellcheck source=plugins/soleur/test/lib/check-buildx-pins.sh
source "$CHECKER"

echo "=== ci-buildx-mirror-pin-live (Guard 1, tracked tree) ==="

gh_rc=0
gh_files="$(git -C "$REPO_ROOT" ls-files -- .github)" || gh_rc=$?
[[ "$gh_rc" -eq 0 ]] || { echo "FATAL: git ls-files .github failed (rc $gh_rc); this suite asserted nothing" >&2; exit 2; }

# git grep: rc 1 is "no file matched" (an answer); anything above is an error.
bx_rc=0
bx_files="$(git -C "$REPO_ROOT" grep -lI -e buildx)" || bx_rc=$?
[[ "$bx_rc" -le 1 ]] || { echo "FATAL: git grep buildx failed (rc $bx_rc); this suite asserted nothing" >&2; exit 2; }

mapfile -t FILES < <(printf '%s\n%s\n' "$gh_files" "$bx_files" | sed '/^$/d' | LC_ALL=C sort -u)

# Population witnesses: each narrowing really ran over the tree. reusable-release.yml is tracked under
# .github/ and carries `setup-buildx-action`, so it must sit in BOTH populations. Reported as yes/no, never
# by echoing the (unbounded) population.
in_list() { [[ $'\n'"$1"$'\n' == *$'\n'"$2"$'\n'* ]] && echo yes || echo no; }
assert_eq yes "$(in_list "$gh_files" .github/workflows/reusable-release.yml)" ".github/ population (git ls-files) includes reusable-release.yml"
assert_eq yes "$(in_list "$bx_files" .github/workflows/reusable-release.yml)" "clause-5 population (git grep buildx) includes reusable-release.yml"

rc=0
chk_out="$(check_buildx_pins "$REPO_ROOT" "${FILES[@]}")" || rc=$?
printf '%s\n' "$chk_out"

last="${chk_out##*$'\n'}"
steps=""
if [[ "$last" =~ ^([0-9]+)\ setup-buildx\ steps\ checked$ ]]; then steps="${BASH_REMATCH[1]}"; fi

assert_eq 0 "$rc" "checker exits 0 over ${#FILES[@]} tracked file(s)"
assert_eq "$last" "$chk_out" "no violation line (output is only the step count)"
assert_eq yes "$([[ -n "$steps" && "$steps" -ge 1 ]] && echo yes || echo no)" "at least one setup-buildx step found (found: ${steps:-none})"

echo ""
print_results 5
