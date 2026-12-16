#!/usr/bin/env bash
# test-suite-lanes.test.sh — census over the concurrency-lane table (#8231).
#
# Auto-registered via the scripts/lib/*.test.sh glob. Asserts:
#   1. Every label --enumerate-commands emits resolves to a token set — the
#      classifier never leaves a registration unclassifiable (an unclassifiable
#      suite would either guess a lane or, worse, run independent by default).
#   2. Every override-table entry names an EMITTED label — a stale override
#      silently protects nothing, which is the exact drift class the exclusion
#      shape exists to catch.
#   3. Every override carries a non-empty reason.
#   4. No label appears in the override table twice.
#   5. The two contract edges: lane_tokens_conflict says `*` conflicts with
#      everything (the drain barrier) and disjoint token sets do not conflict.
#   6. Empty-token override masking guard (#12013 pattern, restored by #14136):
#      empty-token overrides only mask comment-only lock:test-all hits.
#   7. Python interpreter option-skipping & fail-closed contract in
#      _lane_suite_file (#14131): skips safe leading flags (-I, -B, etc.) while
#      failing closed to empty (`*`) on -c, unknown flags, and bare `-m pytest`.

set -euo pipefail

cd "$(dirname "$0")/../.."
REPO_ROOT="$(pwd)"

PASSES=0; FAILURES=0
pass() { PASSES=$((PASSES + 1)); printf '[pass] %s\n' "$1"; }
fail() { FAILURES=$((FAILURES + 1)); printf '[FAIL] %s\n' "$1"; }

# shellcheck source=scripts/lib/test-suite-lanes.sh
source "scripts/lib/test-suite-lanes.sh"

# The label set, read through the SAME channel the scheduler's input flows
# through: --enumerate-commands SUITE_COMMAND records (label + argv).
ENUM_OUT="$(TEST_TIMING_LOG=/dev/null timeout 300 bash scripts/test-all.sh --enumerate-commands all 2>/dev/null || true)"
mapfile -t rows < <(grep '^SUITE_COMMAND\b' <<<"$ENUM_OUT" || true)

if (( ${#rows[@]} < 100 )); then
  fail "enumerate returned only ${#rows[@]} SUITE_COMMAND records — the census needs the real population"
else
  pass "census covers ${#rows[@]} emitted registrations"
fi

# 1. Every emitted label resolves — lane_tokens_for must always answer.
unresolvable=0
declare -A seen_label=()
declare -A tok_of=()   # label -> token set, kept for section 7 (no second fork per label)
for r in "${rows[@]}"; do
  # TAB-split, not whitespace: labels like `apps/web-platform [unit]` contain
  # spaces and are one field in the SUITE_COMMAND record.
  IFS=$'\t' read -ra fields <<<"$r"
  label="${fields[1]}"
  [[ -n "${seen_label[$label]:-}" ]] && continue
  seen_label[$label]=1
  toks="$(lane_tokens_for "$label" "${fields[@]:2}" 2>/dev/null)" || { unresolvable=$((unresolvable + 1)); continue; }
  tok_of[$label]="$toks"
done
# Union in every `run_suite` literal in the runner source: conditionally
# emitted registrations (`apps/web-platform [unit]` relevance-declines to a
# skip_suite in this diff state; the infra runner's leg gating can do the
# same) are real labels the override table may legitimately name even when
# this run's enumerate output does not emit them.
while IFS= read -r lit; do
  seen_label["$lit"]=1
done < <(grep -oE 'run_suite "[^"]+"' scripts/test-all.sh | sed 's/run_suite "//; s/"$//')
if (( unresolvable == 0 )); then
  pass "every emitted label resolves to a token set (unclassifiable → *, never unresolvable)"
else
  fail "$unresolvable labels did not resolve"
fi

# 2. Overrides name emitted labels only.
stale=()
for l in "${LANE_OVERRIDE_LABELS[@]}"; do
  [[ -n "${seen_label[$l]:-}" ]] || stale+=("$l")
done
if (( ${#stale[@]} == 0 )); then
  pass "every override entry names a label --enumerate emits (${#LANE_OVERRIDE_LABELS[@]} entries)"
else
  fail "stale override labels: ${stale[*]}"
fi

# 3. Every override carries a non-empty reason.
empty_reason=0
for (( i = 0; i < ${#LANE_OVERRIDE_REASONS[@]}; i++ )); do
  [[ -n "${LANE_OVERRIDE_REASONS[i]:-}" ]] || empty_reason=$((empty_reason + 1))
done
(( ${#LANE_OVERRIDE_REASONS[@]} == ${#LANE_OVERRIDE_LABELS[@]} )) || empty_reason=999
if (( empty_reason == 0 )); then
  pass "every override carries a non-empty machine-checkable reason"
else
  fail "$empty_reason override entries have a missing/empty reason"
fi

# 4. No label in the override table twice.
declare -A dup_check=()
dups=0
for l in "${LANE_OVERRIDE_LABELS[@]}"; do
  [[ -n "${dup_check[$l]:-}" ]] && dups=$((dups + 1))
  dup_check[$l]=1
done
if (( dups == 0 )); then
  pass "no label declared twice in the override table"
else
  fail "$dups duplicate override labels"
fi

# 5. The conflict contract.
c_ok=1
lane_tokens_conflict "*" "" || c_ok=0
lane_tokens_conflict "*" "lock:test-all" || c_ok=0
lane_tokens_conflict "artifact:_site" "artifact:_site" || c_ok=0
lane_tokens_conflict "artifact:_site" "lock:test-all" && c_ok=0
lane_tokens_conflict "" "" && c_ok=0
if (( c_ok == 1 )); then
  pass "lane_tokens_conflict: * drains everything, shared tokens intersect, disjoint sets do not"
else
  fail "lane_tokens_conflict contract violated"
fi

# 5b. The star predicate (#12231): one tokenizer for the park and the conflict rule. `*` as any whitespace-separated word is a star
#     (space, tab, newline-first-line like lane_tokens_conflict's read -ra); a token merely containing `*`, or an empty set, is not.
h_ok=1
star_row() {  # <expect star: 1|0> <set> — has_star must match AND lane_tokens_conflict must agree against an unrelated set
  local want="$1" set="$2" got=0 conf=0
  lane_tokens_has_star "$set" && got=1
  lane_tokens_conflict "$set" "zzz:unrelated" && conf=1
  lane_tokens_conflict "zzz:unrelated" "$set" && conf=$(( conf + 1 ))
  if (( got != want )) || (( conf != want * 2 )); then
    printf '  5b row wrong: set=%q want-star=%s has_star=%s conflict-hits=%s (want %s)\n' "$set" "$want" "$got" "$conf" "$(( want * 2 ))"
    h_ok=0
  fi
}
star_row 1 "*"
star_row 1 "artifact:x *"
star_row 1 "* artifact:x"
star_row 1 $'artifact:x\t*'
star_row 1 $'*\nartifact:x'          # a star on the first line is a star
star_row 0 ""
star_row 0 "artifact:x lock:y"
star_row 0 "a*b"
star_row 0 "artifact:*"
star_row 0 "*x"                       # a token merely STARTING with * is not the star token
star_row 0 "**"
star_row 0 $'artifact:x\n*'          # read -ra reads the first line only: a later-line star is invisible to BOTH functions
if (( h_ok == 1 )); then
  pass "lane_tokens_has_star: a * word in any whitespace position (first line) is a star; a token containing or starting with * and an empty set are not; it agrees with lane_tokens_conflict row by row"
else
  fail "lane_tokens_has_star contract violated"
fi

# 6. Empty-token override masking guard (#12013 pattern, restored by #14136): because lane_declare replaces the full
#    derived token set, every entry declaring `""` must derive strictly `lock:test-all` (no repo:index, cpu:pool,
#    artifact:_site, or `*`) and its suite file's non-comment lines must contain no `test-all.sh` reference.
empty_mask_bad=()
declare -A argv_of=()
for r in "${rows[@]}"; do
  IFS=$'\t' read -ra fields <<<"$r"
  [[ -n "${argv_of[${fields[1]}]:-}" ]] && continue
  argv_of[${fields[1]}]="$r"
done
for (( i = 0; i < ${#LANE_OVERRIDE_LABELS[@]}; i++ )); do
  [[ -z "${LANE_OVERRIDE_TOKENS[i]//[[:space:]]/}" ]] || continue
  lbl="${LANE_OVERRIDE_LABELS[i]}"
  rec="${argv_of[$lbl]:-}"
  if [[ -z "$rec" ]]; then empty_mask_bad+=("$lbl:not-enumerated"); continue; fi
  IFS=$'\t' read -ra fields <<<"$rec"
  derived="$(_lane_derive "${fields[@]:2}")"
  if [[ "$derived" != "lock:test-all" ]]; then
    empty_mask_bad+=("$lbl:derived=[$derived]")
    continue
  fi
  sf="$(_lane_suite_file "${fields[@]:2}")"
  if [[ -z "$sf" || ! -r "$sf" ]]; then
    empty_mask_bad+=("$lbl:unreadable($sf)")
  else
    _body="$(grep -v '^[[:space:]]*#' "$sf" || true)"
    if grep -qE 'test-all\.sh' <<<"$_body"; then
      empty_mask_bad+=("$lbl:non-comment-test-all-hit($sf)")
    fi
  fi
done
if (( ${#empty_mask_bad[@]} == 0 )); then
  pass "empty-token overrides mask only comment-only lock:test-all false positives (no other derived tokens or code hits)"
else
  fail "empty-token override masking violation: ${empty_mask_bad[*]}"
fi

# 7. Python interpreter flag-skipping & fail-closed contract in _lane_suite_file (#14131).
py_ok=1
py_check() {  # <want> <argv...>
  local want="$1"; shift
  local got
  got="$(_lane_suite_file "$@")"
  if [[ "$got" != "$want" ]]; then
    printf '  7 row wrong: argv=(%s) got=%q want=%q\n' "$*" "$got" "$want"
    py_ok=0
  fi
}
for _pf in -I -B -u -s -S -E -O -OO; do
  py_check "scripts/synthetic-py-target.py" python3 "$_pf" scripts/synthetic-py-target.py
done
py_check "scripts/synthetic-py-target.py" python3 -I -B scripts/synthetic-py-target.py
py_check "scripts/synthetic-py-target.py" python -B scripts/synthetic-py-target.py
py_check "scripts/foo.py" python3 -I -m unittest scripts.foo
py_check "tests/foo.py" python3 -m pytest tests/foo.py
py_check "tests/foo.py" python3 -I -m pytest -q tests/foo.py
py_check "tests/foo.py" python3 -m pytest tests/foo.py -q
py_check "" python3 -c "pass"
py_check "" python3 -W ignore scripts/foo.py
py_check "" python3 -I
py_check "" python3 -- scripts/foo.py
py_check "" python3 -m http.server
py_check "" python3 -m pytest
py_check "" python3 -m pytest -q
py_check "" python3 -m pytest -c pyproject.toml
py_check "" python3 -m pytest tests/a.py tests/b.py
# Use Section 1's enumerated tok_of entry rather than spelling the script path literal
# (a path literal would pull its knowledge-base/ reads into test-affected-kb-consumers).
if [[ -z "${seen_label[scripts/lint-cve-safe-status-live]:-}" ]]; then
  printf '  7 row wrong: scripts/lint-cve-safe-status-live absent from enumerated census\n'
  py_ok=0
elif lane_tokens_has_star "${tok_of[scripts/lint-cve-safe-status-live]-*}"; then
  printf '  7 row wrong: scripts/lint-cve-safe-status-live derived star tokens=%q\n' "${tok_of[scripts/lint-cve-safe-status-live]-}"
  py_ok=0
fi
# Real readable empty file so any parser leak derives "" instead of passing vacuously on ! -r.
_PY_S7_DIR="$(mktemp -d)"
trap 'rm -rf "$_PY_S7_DIR"' EXIT
_PY_S7_FILE="$_PY_S7_DIR/clean.py"
: > "$_PY_S7_FILE"
for bad_case in "c" "W" "bare" "pt-c" "pt-multi"; do
  case "$bad_case" in
    c)        bad_toks="$(lane_tokens_for "synthetic/py-c" python3 -c "$_PY_S7_FILE")" ;;
    W)        bad_toks="$(lane_tokens_for "synthetic/py-W" python3 -W ignore "$_PY_S7_FILE")" ;;
    bare)     bad_toks="$(lane_tokens_for "synthetic/py-bare" python3 -m pytest)" ;;
    pt-c)     bad_toks="$(lane_tokens_for "synthetic/py-pt-c" python3 -m pytest -c "$_PY_S7_FILE")" ;;
    pt-multi) bad_toks="$(lane_tokens_for "synthetic/py-pt-multi" python3 -m pytest "$_PY_S7_FILE" "$_PY_S7_FILE")" ;;
  esac
  if ! lane_tokens_has_star "$bad_toks"; then
    printf '  7 row wrong: fail-closed case %s did not derive * (got=%q)\n' "$bad_case" "$bad_toks"
    py_ok=0
  fi
done
if (( py_ok == 1 )); then
  pass "_lane_suite_file skips all 8 safe python3 flags and fails closed to * on -c, unknown flags, and unsafe -m pytest shapes"
else
  fail "_lane_suite_file python3 flag-skipping / fail-closed contract violated"
fi

# Dispatch floor, reported directly (never through fail()): deleting a block of assertions lowers PASSES.
# 9 assertions from sections 0-7 (census + seven lane contracts).
(( PASSES < 9 )) && { printf '[FATAL] only %s assertions passed, expected at least 9\n' "$PASSES"; exit 1; }
echo ""
echo "=== test-suite-lanes: $PASSES passed, $FAILURES failed ==="
(( FAILURES == 0 )) || exit 1
exit 0
