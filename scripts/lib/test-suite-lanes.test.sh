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
#   6. Empty-token override admissibility (#12013 pattern, rewritten by #14252):
#      an empty override may only clear a NAMED non-lock false positive — its
#      suite's RAW derivation (_lane_derive on the file, bypassing the table) is
#      non-empty, carries no lock:test-all, and the reason names a token the raw
#      derivation produced. Checked over the real table AND synthetic fixtures.
#   7. Python interpreter option-skipping & fail-closed contract in
#      _lane_suite_file (#14131): skips safe leading flags (-I, -B, etc.) while
#      failing closed to empty (`*`) on -c, unknown flags, and bare `-m pytest`.
#   8. Comment-only test-all.sh mentions derive no lock:test-all (#14252 AC3):
#      seven synthetic fixtures (comment-only, indented, tabbed -> none; code,
#      trailing comment, mixed, ~1 MiB large under pipefail -> lock).
#   8b. Population census: _lane_derive over every section-1 label prints
#      `lock_census locked=<n> total=<m>`; locked >= 1, total == section-1 count.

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

# One scratch root for every synthetic fixture below (sections 6, 7, 8), owned by the file's ONE EXIT trap: a second
# `trap ... EXIT` would replace this one and leak the earlier directory.
_LANE_FX_DIR="$(mktemp -d)"
trap 'rm -rf "$_LANE_FX_DIR"' EXIT

# 6. Empty-token override admissibility (#12013 pattern; rewritten by #14252, CTO S1). lane_declare REPLACES the full
#    derived token set, so an empty override silences everything the classifier saw. It is admissible only when it
#    clears a NAMED non-lock false positive: the suite's RAW derivation — _lane_derive on the file itself, never
#    lane_tokens_for, which honours the override and would hide the very derivation under test — is non-empty
#    (else the override is redundant), carries no lock:test-all (after #14252 a lock is a code-line mention of
#    test-all.sh by definition, so masking it hides a real dependency), and the entry's reason names a token the raw
#    derivation produced (repo:index, cpu:pool or artifact:_site).
# s6_check <label> <tokens> <reason> <file> — prints the entry's violation, nothing when it is admissible.
s6_check() {
  local label="$1" tokens="$2" reason="$3" file="$4" raw t named=0
  local -a raw_toks
  [[ -z "${tokens//[[:space:]]/}" ]] || return 0
  raw="$(_lane_derive bash "$file")"
  if [[ -z "$raw" ]]; then printf '%s:redundant(raw derivation empty)' "$label"; return 0; fi
  if [[ " $raw " == *" lock:test-all "* ]]; then printf '%s:lock-masking(raw=[%s])' "$label" "$raw"; return 0; fi
  read -ra raw_toks <<<"$raw"
  for t in "${raw_toks[@]}"; do
    case "$t" in
      repo:index|cpu:pool|artifact:_site) [[ "$reason" == *"$t"* ]] && named=1 ;;
    esac
  done
  (( named == 1 )) || printf '%s:reason-names-no-raw-token(raw=[%s] reason=%q)' "$label" "$raw" "$reason"
  return 0
}
empty_mask_bad=()
declare -A argv_of=()
for r in "${rows[@]}"; do
  IFS=$'\t' read -ra fields <<<"$r"
  [[ -n "${argv_of[${fields[1]}]:-}" ]] && continue
  argv_of[${fields[1]}]="$r"
done
# 6a. The real table (zero empty entries after #14252 — so the fixtures below are what keep the check honest).
for (( i = 0; i < ${#LANE_OVERRIDE_LABELS[@]}; i++ )); do
  [[ -z "${LANE_OVERRIDE_TOKENS[i]//[[:space:]]/}" ]] || continue
  lbl="${LANE_OVERRIDE_LABELS[i]}"
  rec="${argv_of[$lbl]:-}"
  if [[ -z "$rec" ]]; then empty_mask_bad+=("$lbl:not-enumerated"); continue; fi
  IFS=$'\t' read -ra fields <<<"$rec"
  sf="$(_lane_suite_file "${fields[@]:2}")"
  v="$(s6_check "$lbl" "${LANE_OVERRIDE_TOKENS[i]}" "${LANE_OVERRIDE_REASONS[i]}" "$sf")"
  [[ -z "$v" ]] || empty_mask_bad+=("$v")
done
# 6b. Fixtures, bypassing argv_of. Each is DECLARED as an empty override (inside the subshell, so the real table is
#     untouched) — a check that read tokens through lane_tokens_for would then see "" for every fixture and fail the
#     must-PASS one. The repo:index body is built so this file's own source carries no repo:index signal.
_S6_REPO_INDEX_LINE="# git -C \"\$""REPO_ROOT\" status --porcelain  (comment-only: still derives repo:index)"
s6_fx_n=0
# A refused fixture names the rule that must refuse it (<class>), and each body is built so that rule is the ONLY one
# that can: lock-masking carries a code-line test-all.sh AND the repo:index line with a reason naming repo:index, so
# deleting the lock branch admits it; deleting the redundant branch leaves reason-names-no-raw-token, the wrong class.
s6_fixture() {  # <want: pass|fail> <name> <body> <reason> [<class>: redundant|lock-masking|reason-names-no-raw-token]
  local want="$1" name="$2" body="$3" reason="$4" class="${5:-}" f got
  f="$_LANE_FX_DIR/s6-$name.sh"
  printf '%s\n' "$body" > "$f"
  got="$(lane_declare "s6fx/$name" "" "$reason"; s6_check "s6fx/$name" "" "$reason" "$f")"
  s6_fx_n=$((s6_fx_n + 1))
  if [[ "$want" == pass && -n "$got" ]]; then
    empty_mask_bad+=("fixture $name must PASS, got: $got")
  elif [[ "$want" == fail && -z "$got" ]]; then
    empty_mask_bad+=("fixture $name must FAIL, the check admitted it")
  elif [[ "$want" == fail && "$got" != "s6fx/$name:$class("* ]]; then
    empty_mask_bad+=("fixture $name must be refused by $class, got: $got")
  fi
}
s6_fixture pass comment-repo-index "$_S6_REPO_INDEX_LINE"                 "clears the repo:index comment false positive"
s6_fixture fail redundant          'echo independent'                     "clears the repo:index comment false positive" redundant
# shellcheck disable=SC2016  # a literal fixture body: $REPO_ROOT must stay unexpanded
s6_fixture fail lock-masking       'bash "$REPO_ROOT/scripts/test-all.sh" --enumerate'$'\n'"$_S6_REPO_INDEX_LINE" \
  "clears the repo:index comment false positive" lock-masking
s6_fixture fail reasonless         "$_S6_REPO_INDEX_LINE"                 "harmless read-only suite" reason-names-no-raw-token
s6_fixture fail wrong-token        "$_S6_REPO_INDEX_LINE"                 "clears the cpu:pool comment false positive" reason-names-no-raw-token
(( s6_fx_n == 5 )) || empty_mask_bad+=("section 6 checked $s6_fx_n fixtures, expected 5")
if (( ${#empty_mask_bad[@]} == 0 )); then
  pass "empty-token overrides clear only a named non-lock false positive (real table + 5 fixtures: 1 admitted, 4 rejected)"
else
  fail "empty-token override violation: ${empty_mask_bad[*]}"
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
_PY_S7_DIR="$_LANE_FX_DIR/s7"   # under the one EXIT-trapped scratch root
mkdir "$_PY_S7_DIR"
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

# 8. Comment-only test-all.sh mentions derive no lock:test-all (#14252 AC3; CTO Q5, S2). Only a FULL-LINE comment
#    (`^[[:space:]]*#`) is stripped: a code line with a trailing comment still locks, and so does any file whose
#    comment mention is followed by a code mention. tabbed kills a spaces-only predicate; large (~1 MiB of filler
#    after the code mention on line 2, derived under pipefail) kills a `grep -v | grep -q` pipe, which SIGPIPEs its
#    producer once the consumer exits early (a small fixture fits the pipe buffer and never trips it).
s8_ok=1
s8_n=0
_S8_DIR="$_LANE_FX_DIR/s8"
mkdir "$_S8_DIR"
printf '#!/usr/bin/env bash\n# Auto-globbed by test-all.sh\necho ok\n'           > "$_S8_DIR/comment-only.sh"
printf '#!/usr/bin/env bash\n    # see scripts/test-all.sh\necho ok\n'           > "$_S8_DIR/indented.sh"
printf '#!/usr/bin/env bash\n\t# test-all.sh\necho ok\n'                         > "$_S8_DIR/tabbed.sh"
# shellcheck disable=SC2016  # a literal fixture body: $REPO_ROOT must stay unexpanded
printf '#!/usr/bin/env bash\nbash "$REPO_ROOT/scripts/test-all.sh" --enumerate\n' > "$_S8_DIR/code.sh"
printf '#!/usr/bin/env bash\necho hi  # test-all.sh\n'                          > "$_S8_DIR/trailing.sh"
# mixed.sh's code line STARTS with the mention, so a predicate that demands a non-`#` character ahead of the match
# (`^[[:space:]]*[^[:space:]#].*test-all`) misses it and this row goes red.
printf '#!/usr/bin/env bash\n# drives test-all.sh below\ntest-all.sh --enumerate\n' > "$_S8_DIR/mixed.sh"
{
  printf '#!/usr/bin/env bash\nbash scripts/test-all.sh --enumerate\n'
  awk 'BEGIN { for (i = 0; i < 16384; i++) print ": filler line padding the body past any pipe buffer ......" }'
} > "$_S8_DIR/large.sh"
# invalid-utf8.sh: a raw 0xff byte ahead of the code-line mention. Its row derives under LC_ALL=C.UTF-8, where `.*`
# cannot cross an invalid byte, so a predicate that drops its own LC_ALL=C loses the lock and this row goes red
# (#14252 S5). On a host without C.UTF-8 the locale falls back to C and the row only checks the plain lock.
printf '#!/usr/bin/env bash\necho "\xff" ; bash scripts/test-all.sh --enumerate\n'  > "$_S8_DIR/invalid-utf8.sh"
s8_row() {  # <want: none|lock> <fixture> [<LC_ALL for the derivation>]
  local want="$1" fx="$2" loc="${3:-}" got
  got="$(set -o pipefail; [[ -z "$loc" ]] || export LC_ALL="$loc"; _lane_derive bash "$_S8_DIR/$fx")"
  s8_n=$((s8_n + 1))
  if [[ "$want" == none && -n "$got" ]] || { [[ "$want" == lock ]] && [[ " $got " != *" lock:test-all "* ]]; }; then
    printf '  8 row wrong: fixture=%s want=%s got=[%s]\n' "$fx" "$want" "$got"
    s8_ok=0
  fi
}
s8_row none comment-only.sh
s8_row none indented.sh
s8_row none tabbed.sh
s8_row lock code.sh
s8_row lock trailing.sh
s8_row lock mixed.sh
s8_row lock large.sh
s8_row lock invalid-utf8.sh C.UTF-8
if (( s8_n != 8 )); then
  printf '  8 checked %s fixtures, expected 8\n' "$s8_n"
  s8_ok=0
fi
if (( s8_ok == 1 )); then
  pass "full-line comment mentions of test-all.sh derive no lock; code, trailing-comment, mixed, 1 MiB and invalid-UTF-8 bodies keep lock:test-all (8 fixtures)"
else
  fail "comment-only lock:test-all contract violated"
fi

# 8b. Population census (no second copy of the predicate): _lane_derive over every label section 1 resolved. The
#     printed line is the PR-body evidence; locked >= 1 proves the derivation still fires on the real population.
lc_locked=0; lc_total=0
for lbl in "${!argv_of[@]}"; do
  lc_total=$((lc_total + 1))
  # lane_tokens_for already derived this label in section 1 unless an override answered for it. A non-overridden label
  # whose set had no lock then has none now; every other label is derived here, so each lock counted is a direct one.
  if [[ -n "${tok_of[$lbl]+x}" && -z "${dup_check[$lbl]:-}" && " ${tok_of[$lbl]} " != *" lock:test-all "* ]]; then continue; fi
  IFS=$'\t' read -ra fields <<<"${argv_of[$lbl]}"
  d="$(_lane_derive "${fields[@]:2}")"
  [[ " $d " == *" lock:test-all "* ]] && lc_locked=$((lc_locked + 1))
done
# The skip above must not swallow a lock: the count is at least the locked, non-overridden sets of section 1.
lc_seen=0
for lbl in "${!tok_of[@]}"; do
  [[ -z "${dup_check[$lbl]:-}" && " ${tok_of[$lbl]} " == *" lock:test-all "* ]] && lc_seen=$((lc_seen + 1))
done
printf 'lock_census locked=%s total=%s\n' "$lc_locked" "$lc_total"
# Folded into a flag first: this is a census property, not the file's anti-vacuity floor (that is the PASSES floor
# below), and guard-vacuity-floor reads an `if` comparing an incremented counter by `>=` as one.
lc_ok=0
(( lc_locked > 0 && lc_locked >= lc_seen && lc_total == ${#tok_of[@]} )) && lc_ok=1
if (( lc_ok == 1 )); then
  pass "lock census: $lc_locked of $lc_total enumerated labels derive lock:test-all (total matches section 1)"
else
  fail "lock census: locked=$lc_locked (want >= 1 and >= $lc_seen, the locks section 1 saw), total=$lc_total (want section-1 count ${#tok_of[@]})"
fi

# Dispatch floor, reported directly (never through fail()): deleting a block of assertions lowers PASSES.
# 11 assertions from sections 0-8b (census + ten lane contracts).
(( PASSES < 11 )) && { printf '[FATAL] only %s assertions passed, expected at least 11\n' "$PASSES"; exit 1; }
echo ""
echo "=== test-suite-lanes: $PASSES passed, $FAILURES failed ==="
(( FAILURES == 0 )) || exit 1
exit 0
