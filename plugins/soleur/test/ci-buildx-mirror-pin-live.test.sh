#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# Guard 1 LIVE suite (#14288, plan 2026-12-16-ci-eliminate-unauthenticated-docker-hub-pulls, Guard Contract):
# over the TRACKED tree, every docker/setup-buildx-action step bootstraps BuildKit only from the one pinned
# mirror.gcr.io image, no file hand-rolls a builder (`buildx`/`builder` ... `create`), and nothing under .github/ overrides
# BuildKit's registry configuration.
#
# The verdict is a property of the whole tree, so this is the label in ALWAYS_ON_SUITES
# (scripts/lib/test-affected-paths.sh); the synthetic-fixture unit suite ci-buildx-mirror-pin.test.sh is
# edge-selected. Both source the one checker, plugins/soleur/test/lib/check-buildx-pins.sh.
#
# POPULATION. The checker decides; git only narrows what it reads, and each narrowing is a superset of what
# a clause can match:
#   - clauses 1-4 and 6: every tracked file under .github/ (the checker keeps .github/workflows/ and
#     .github/actions/ *.yml|*.yaml for 1-4, and drops .github/scripts/test/fixtures-* for 6), plus every
#     tracked action.yml|action.yaml anywhere in the repo (a composite action outside .github/);
#   - clause 5: every tracked text file containing `buildx` or `builder` (git grep -lI), since
#     BX_CREATE_RE, even split across a trailing backslash, cannot match a file without one of them.
# Fails when it finds no setup-buildx step (the checker's step-total floor) and prints `<N> setup-buildx
# steps checked`. Today's population: ci.yml, reusable-release.yml, build-inngest-config-bundle.yml,
# egress-chain-measure.yml (three steps) and the injector image's mirror workflow.
# CONSERVATION. N must EQUAL an independent grep count: non-comment lines holding `setup-buildx-action@`
# across the clause 1-4 files, so a step the checker's step parser misses (e.g. a folded `uses: >-`)
# cannot drop out of the census silently. It and the assertion floor report via printf + exit 1, never
# through the assert helpers (ADR-193); an instrument self-test proves the helpers move both counters.
# YAML CROSS-CHECK. Both counts above key on the literal `setup-buildx-action@` on one line, so a spelling a
# YAML parser decodes (a quoted or `? ` key, `uses :`, a folded `uses: >-`, `\x40`/`\x2d` escapes, a pin
# swallowed by a sibling's multi-line quoted value, a folded `run: >` create) escapes both. The PyYAML
# enumerator lib/buildx-pins-yaml.py reads the same population from the DECODED documents: it must exit 0
# AND its step count must equal the checker's AND the grep count (all three agree). PyYAML not importable
# under python3 -I is FATAL (exit 2), never a skip.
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

# shellcheck source=test-helpers.sh
source "$SCRIPT_DIR/test-helpers.sh"
[[ -f "$CHECKER" ]] || { echo "FATAL: checker missing at $CHECKER" >&2; exit 2; }
YAML_EN="$SCRIPT_DIR/lib/buildx-pins-yaml.py"
[[ -f "$YAML_EN" ]] || { echo "FATAL: YAML enumerator missing at $YAML_EN" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "FATAL: python3 not on PATH; the YAML cross-check cannot run, so this suite asserts nothing" >&2; exit 2; }
python3 -I -c 'import yaml' 2>/dev/null || { echo "FATAL: PyYAML is not importable under python3 -I; the YAML cross-check cannot run, so this suite asserts nothing (install python3-yaml)" >&2; exit 2; }
# shellcheck source=lib/check-buildx-pins.sh
source "$CHECKER"

# Instrument self-test (ADR-193): a known pass and a known fail must each move their counter, so an
# assert helper forced to always pass (or always fail) cannot report this suite green. Reset after.
assert_eq instrument instrument "instrument self-test: known pass" >/dev/null
assert_eq instrument tampered "instrument self-test: known fail" >/dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then
  printf 'INSTRUMENT SELF-TEST FAILED: known pass/fail moved PASS=%s FAIL=%s (want 1/1); the assert helpers are broken\n' "$PASS" "$FAIL" >&2
  exit 1
fi
PASS=0; FAIL=0

echo "=== ci-buildx-mirror-pin-live (Guard 1, tracked tree) ==="

gh_rc=0
gh_files="$(git -C "$REPO_ROOT" ls-files -- .github)" || gh_rc=$?
[[ "$gh_rc" -eq 0 ]] || { echo "FATAL: git ls-files .github failed (rc $gh_rc); this suite asserted nothing" >&2; exit 2; }

act_rc=0
act_files="$(git -C "$REPO_ROOT" ls-files -- ':(glob)**/action.yml' ':(glob)**/action.yaml')" || act_rc=$?
[[ "$act_rc" -eq 0 ]] || { echo "FATAL: git ls-files action.yml failed (rc $act_rc); this suite asserted nothing" >&2; exit 2; }

# git grep: rc 1 is "no file matched" (an answer); anything above is an error.
bx_rc=0
bx_files="$(git -C "$REPO_ROOT" grep -lI -e buildx -e builder)" || bx_rc=$?
[[ "$bx_rc" -le 1 ]] || { echo "FATAL: git grep buildx/builder failed (rc $bx_rc); this suite asserted nothing" >&2; exit 2; }

mapfile -t FILES < <(printf '%s\n%s\n%s\n' "$gh_files" "$act_files" "$bx_files" | sed '/^$/d' | LC_ALL=C sort -u)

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

# Conservation (TD-4): the checker's step count EQUALS an independent grep count over the same clause 1-4
# files -- the path rule is the checker's, the counting is not (no step parser, just matching lines).
wf_files=()
for f in "${FILES[@]}"; do
  if [[ ( ( "$f" == .github/workflows/* || "$f" == .github/actions/* ) && ( "$f" == *.yml || "$f" == *.yaml ) ) \
        || "${f##*/}" == action.yml || "${f##*/}" == action.yaml ]]; then
    [[ -f "$REPO_ROOT/$f" ]] && wf_files+=("$REPO_ROOT/$f")
  fi
done
uses_lines=0
if (( ${#wf_files[@]} > 0 )); then
  uses_lines=$(cat -- "${wf_files[@]}" | grep -iE 'setup-buildx-action@' | grep -cvE '^[[:space:]]*#' || true)
fi
if [[ -z "$steps" || "$steps" -ne "$uses_lines" ]]; then
  printf 'CONSERVATION FAILED: checker counted %s setup-buildx step(s) but %s non-comment line(s) hold setup-buildx-action@ across %s workflow/action file(s); a step escaped the step parser (or a stray reference sits outside a uses: key)\n' "${steps:-none}" "$uses_lines" "${#wf_files[@]}" >&2
  exit 1
fi
echo "  conservation: $steps setup-buildx steps == $uses_lines setup-buildx-action@ lines over ${#wf_files[@]} workflow/action files"

# YAML cross-check: the decoded documents, an enumerator that shares no matcher with the two counts above.
yrc=0
yaml_out="$(python3 -I "$YAML_EN" "$REPO_ROOT" "${FILES[@]}")" || yrc=$?
printf '%s\n' "$yaml_out"
if (( yrc == 2 )); then
  echo "FATAL: YAML enumerator usage/PyYAML error (rc 2); this suite asserted nothing about the decoded tree" >&2
  exit 2
fi
ylast="${yaml_out##*$'\n'}"
ysteps=""
if [[ "$ylast" =~ ^([0-9]+)\ setup-buildx\ steps\ \(yaml\)$ ]]; then ysteps="${BASH_REMATCH[1]}"; fi
assert_eq 0 "$yrc" "YAML enumerator exits 0 over the same ${#FILES[@]} tracked file(s)"
assert_eq "$ylast" "$yaml_out" "YAML enumerator: no violation line (output is only the step count)"
if [[ -z "$ysteps" || "$ysteps" -ne "$steps" || "$ysteps" -ne "$uses_lines" ]]; then
  printf 'YAML CROSS-CHECK FAILED: the YAML enumerator decoded %s setup-buildx step(s), the line checker counted %s and the grep census %s; a step is spelled so that only a YAML parser sees it (or the reverse)\n' "${ysteps:-none}" "$steps" "$uses_lines" >&2
  exit 1
fi
echo "  yaml cross-check: $ysteps decoded steps == $steps checker steps == $uses_lines grep lines"

# Assertion floor (ADR-193): reported directly, never through the assert helpers.
LIVE_FLOOR=7
if (( PASS + FAIL < LIVE_FLOOR )); then
  printf 'ANTI-VACUITY FLOOR TRIPPED: %s assertion(s) ran, expected %s\n' "$((PASS + FAIL))" "$LIVE_FLOOR" >&2
  exit 1
fi

echo ""
print_results "$LIVE_FLOOR"
