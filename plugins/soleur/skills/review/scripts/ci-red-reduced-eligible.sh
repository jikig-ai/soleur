#!/usr/bin/env bash
# ci-red-reduced-eligible.sh — decides whether a CI-red fix commit may take the
# REDUCED review round (one fresh verification seat plus the path-map seats)
# instead of the full class panel that item 4 of
# references/risk-tier-and-fix-rounds.md otherwise owes a fix made after the
# verification pass (ADR-267, addendum 2026-12-08; CTO amendments A1-A7).
#
# Usage:
#   ci-red-reduced-eligible.sh --head <F>
#
# F is the CI-red fix commit; V := F^1. The caller passes neither V nor a panel
# sha (ruling R6): the ANCHOR is the LATEST first-parent commit in
# merge-base(refs/remotes/origin/main, F)..F whose trailers carry
# `Reviewed-Coverage: full` — that commit also covers the main panel's inline
# fixes, and a caller-supplied panel sha could be wrong.
#
# stdout (exactly one line):
#   ci-red-reduced: eligible                  rc 0
#   ci-red-reduced: ineligible:<reason>       rc 1   (first failing reason wins)
#   (nothing; usage on stderr)                rc 2   usage error
# Any git failure prints `ineligible:git-error` — never `eligible`.
#
# Reasons, in check order (REASONS below is the single constant;
# review-tier-parity.test.ts pins it to item 4's `ineligible:<reason>` list):
#   no-full-panel      no `Reviewed-Coverage: full` commit on the branch
#   not-single-commit  F is a merge or a root commit
#   closes-finding     F's subject ends `(P1)`/`(P2)`/`(P3)`: it closes a review finding (A4)
#   status-not-modify  V..F lists anything but `M`, or nothing at all (A1)
#   non-md-path        a changed path is not `.md` (A2)
#   sensitive-path     a changed path matches SENSITIVE_PATH_RE (A2)
#   legal-path         a changed path is under docs/legal/ or knowledge-base/legal/ (A2)
#   test-path          a changed path is a test or fixture path (A2)
#   added-words        the word diff V..F adds any word: rewording is not eligible (A1)
#   prohibition-word   a removed word is a prohibition word (A3)
#   test-file-changed  the test the trailer names differs between the anchor and F (A2)
#   trailer            F carries no well-formed `CI-Red-Fix:` trailer (A6)
#   uncovered-commit   a first-parent, non-merge commit in anchor..V is not covered by a
#                      `Reviewed-Fix-Round: full` attestation (A4) — a commit covered only
#                      by a REDUCED round is uncovered, so a second CI-red fix after a
#                      reduced round always lands here
#   escalation-owed    no `Reviewed-Fix-Round: full` attestation exists in anchor..V: the
#                      CI-red fix would be the first fix round over the range, and the
#                      reduced round never replaces the first escalation (A4)
#   git-error          any git read failed
#
# The `CI-Red-Fix:` trailer (A6; local-pass names F's TREE, not a commit sha,
# because a commit cannot name its own sha — ruled deviation):
#   CI-Red-Fix: check=<check> test=<test-file> row=<row-id> token=<token> local-pass=<F^{tree}>
# All five keys exactly once, values without whitespace; the test file must exist
# at F and contain the token; local-pass must equal `git rev-parse F^{tree}`.
#
# Read-only: never writes to the repository.
# Portability: POSIX/bash only — no timeout, sed -i, readlink -f, stat -c, date -d.
set -uo pipefail

REASONS='no-full-panel not-single-commit closes-finding status-not-modify non-md-path sensitive-path legal-path test-path added-words prohibition-word test-file-changed trailer uncovered-commit escalation-owed git-error'

# A3's prohibition words. review-tier-parity.test.ts pins this list to item 4.
PROHIBITION_WORDS='never not no only must unless except always refuse deny block forbid cannot'

# Byte-identical mirror (the FIFTH copy) of preflight Check 6 Step 6.1's
# SENSITIVE_PATH_RE; review-tier-parity.test.ts pins it against
# fix-round-seats.sh's copy — edit every copy together or none.
SENSITIVE_PATH_RE='^(apps/web-platform/(server|supabase|app/api|middleware\.ts$)|apps/web-platform/lib/(stripe|auth|byok|security-headers|csp|log-sanitize|safe-session|safe-return-to|supabase)|apps/web-platform/lib/(legal|auth)/|apps/[^/]+/infra/|.+/doppler[^/]*\.(yml|yaml|sh)$|\.github/workflows/.*(doppler|secret|token|deploy|release|version-bump|web-platform|infra-validation|cla|cf-token|linkedin-token).*\.ya?ml$)'

LEGAL_PATH_RE='(^|/)(docs|knowledge-base)/legal/'
TEST_PATH_RE='(\.test\.|\.spec\.|_test\.|_spec\.|__tests__/|(^|/)tests?/|(^|/)spec/|(^|/)e2e/|(^|/)__fixtures__/|(^|/)fixtures?/|(^|/)testdata/)'
FINDING_SUBJECT_RE='\(P[1-3]\)$'
FULL_COVERAGE_RE='^Reviewed-Coverage: full( |$)'
FULL_ROUND_RE='^full( |$)'
RANGE_RE='^[0-9a-f]{40}\.\.[0-9a-f]{40}$'

usage() {
  cat <<'EOF'
Usage: ci-red-reduced-eligible.sh --head <F>

Prints `ci-red-reduced: eligible` (rc 0) when the CI-red fix commit F may take
the reduced review round, else `ci-red-reduced: ineligible:<reason>` (rc 1).
Usage errors exit 2. See references/risk-tier-and-fix-rounds.md item 4.
EOF
}

ineligible() {
  case " $REASONS " in
    *" $1 "*) ;;
    *) printf 'ci-red-reduced-eligible: internal: unknown reason %s\n' "$1" >&2; set -- git-error ;;
  esac
  printf 'ci-red-reduced: ineligible:%s\n' "$1"
  exit 1
}
git_error() {
  printf 'ci-red-reduced-eligible: git read failed: %s\n' "$1" >&2
  ineligible git-error
}

HEAD_ARG=""
case "$#" in
  1)
    case "$1" in
      -h|--help) usage; exit 0 ;;
    esac
    usage >&2; exit 2 ;;
  2)
    if [[ "$1" != "--head" || -z "$2" || "$2" == -* ]]; then usage >&2; exit 2; fi
    HEAD_ARG="$2" ;;
  *) usage >&2; exit 2 ;;
esac

git rev-parse --git-dir >/dev/null 2>&1 || git_error "not a git repository"
F="$(git rev-parse --verify --quiet "${HEAD_ARG}^{commit}")" || git_error "--head ${HEAD_ARG} names no commit"
[[ -n "$F" ]] || git_error "--head ${HEAD_ARG} resolved empty"
git rev-parse --verify --quiet refs/remotes/origin/main >/dev/null || git_error "refs/remotes/origin/main is absent"
MB="$(git merge-base refs/remotes/origin/main "$F")" || git_error "no merge-base of origin/main and ${F}"
TMPD="$(mktemp -d -t cired.XXXXXXXX)" || git_error "mktemp failed"
# shellcheck disable=SC2329  # invoked by the EXIT trap below
cleanup() { [[ -n "$TMPD" && -d "$TMPD" ]] && rm -rf "$TMPD"; }
trap cleanup EXIT
[[ "$TMPD" == /* ]] || git_error "mktemp returned a relative path '${TMPD}' (TMPDIR is relative)"

# ── no-full-panel: the LATEST first-parent `Reviewed-Coverage: full` commit ──────
git log --first-parent --format='%x1e%H%n%(trailers:key=Reviewed-Coverage)' "${MB}..${F}" \
  >"$TMPD/panel" || git_error "log ${MB}..${F}"
ANCHOR="$(awk -v re="$FULL_COVERAGE_RE" 'BEGIN { RS = "\036" }
  NF && !found { n = split($0, l, "\n"); for (i = 2; i <= n; i++) if (l[i] ~ re) { found = l[1] } }
  END { print found }' "$TMPD/panel")" || git_error "panel scan"
[[ -n "$ANCHOR" ]] || ineligible no-full-panel

# ── not-single-commit ─────────────────────────────────────────────────────────────
PARENTS="$(git rev-list --parents -n 1 "$F")" || git_error "parents of ${F}"
read -ra _p <<<"$PARENTS"
[[ "${#_p[@]}" -eq 2 ]] || ineligible not-single-commit
V="${_p[1]}"

# ── closes-finding ────────────────────────────────────────────────────────────────
SUBJECT="$(git log -1 --format=%s "$F")" || git_error "subject of ${F}"
if [[ "$SUBJECT" =~ $FINDING_SUBJECT_RE ]]; then ineligible closes-finding; fi

# ── changed paths (NUL-framed: never captured through $(...)) ─────────────────────
git -c core.quotePath=false diff --name-status -z --no-renames --ignore-submodules=none "$V" "$F" \
  >"$TMPD/paths" || git_error "diff --name-status ${V} ${F}"
STATUSES=(); PATHS=()
while IFS= read -r -d '' _st; do
  IFS= read -r -d '' _path || git_error "truncated --name-status record"
  STATUSES+=("$_st"); PATHS+=("$_path")
done <"$TMPD/paths"

[[ "${#PATHS[@]}" -gt 0 ]] || ineligible status-not-modify
for _st in "${STATUSES[@]}"; do [[ "$_st" == M ]] || ineligible status-not-modify; done
for _path in "${PATHS[@]}"; do [[ "$_path" == *.md ]] || ineligible non-md-path; done
for _path in "${PATHS[@]}"; do if [[ "$_path" =~ $SENSITIVE_PATH_RE ]]; then ineligible sensitive-path; fi; done
for _path in "${PATHS[@]}"; do if [[ "$_path" =~ $LEGAL_PATH_RE ]]; then ineligible legal-path; fi; done
for _path in "${PATHS[@]}"; do if [[ "$_path" =~ $TEST_PATH_RE ]]; then ineligible test-path; fi; done

# ── added-words / prohibition-word: one word-diff read ────────────────────────────
# Header lines (`diff --git` up to the first `@@`) are skipped by STATE, not by a
# `^\+\+\+ ` prefix test: a content line whose added token run starts `++ ` would
# render `+++ …` and be dropped by a prefix test — an undercount in the unsafe
# direction. Measured on 77ac470c4e: 4 `+` lines, one of them the `+++ b/…` header.
git -c core.quotePath=false diff --word-diff=porcelain --word-diff-regex='[^[:space:]]+' --no-renames \
  "$V" "$F" >"$TMPD/words" || git_error "word diff ${V} ${F}"
WORDS="$(awk -v pw="$PROHIBITION_WORDS" '
  BEGIN { n = split(pw, w, " "); for (i = 1; i <= n; i++) P[w[i]] = 1; hdr = 0; added = 0; hit = 0 }
  /^diff --git / { hdr = 1; next }
  hdr && /^@@/  { hdr = 0; next }
  hdr           { next }
  /^\+/ { s = substr($0, 2); added += split(s, a, " "); next }
  /^-/  { s = tolower(substr($0, 2)); gsub(/[^a-z]+/, " ", s); m = split(s, t, " ")
          for (i = 1; i <= m; i++) if (t[i] in P) hit = 1; next }
  END { print added " " hit }' "$TMPD/words")" || git_error "word diff scan"
read -r ADDED HIT <<<"$WORDS"
[[ "${ADDED:-x}" =~ ^[0-9]+$ && "${HIT:-x}" =~ ^[01]$ ]] || git_error "word diff scan output '${WORDS}'"
[[ "$ADDED" -eq 0 ]] || ineligible added-words
[[ "$HIT" -eq 0 ]] || ineligible prohibition-word

# ── the CI-Red-Fix trailer (parsed once; checked after test-file-changed) ─────────
TRAILER_OK=1
T_CHECK=""; T_TEST=""; T_ROW=""; T_TOKEN=""; T_PASS=""
TVAL="$(git log -1 --format='%(trailers:key=CI-Red-Fix,valueonly)' "$F")" || git_error "trailers of ${F}"
TLINES=()
while IFS= read -r _l; do [[ -n "$_l" ]] && TLINES+=("$_l"); done <<<"$TVAL"
if [[ "${#TLINES[@]}" -ne 1 ]]; then
  TRAILER_OK=0
else
  read -ra _kv <<<"${TLINES[0]}"
  for _pair in "${_kv[@]}"; do
    _k="${_pair%%=*}"; _v="${_pair#*=}"
    if [[ "$_pair" != *=* || -z "$_v" ]]; then TRAILER_OK=0; continue; fi
    case "$_k" in
      check)      [[ -z "$T_CHECK" ]] && T_CHECK="$_v" || TRAILER_OK=0 ;;
      test)       [[ -z "$T_TEST"  ]] && T_TEST="$_v"  || TRAILER_OK=0 ;;
      row)        [[ -z "$T_ROW"   ]] && T_ROW="$_v"   || TRAILER_OK=0 ;;
      token)      [[ -z "$T_TOKEN" ]] && T_TOKEN="$_v" || TRAILER_OK=0 ;;
      local-pass) [[ -z "$T_PASS"  ]] && T_PASS="$_v"  || TRAILER_OK=0 ;;
      *)          TRAILER_OK=0 ;;
    esac
  done
  [[ -n "$T_CHECK" && -n "$T_TEST" && -n "$T_ROW" && -n "$T_TOKEN" && -n "$T_PASS" ]] || TRAILER_OK=0
fi

# ── test-file-changed: the named test is byte-identical across anchor..F (A2) ─────
if [[ -n "$T_TEST" ]]; then
  git diff --quiet "$ANCHOR" "$F" -- ":(literal)${T_TEST}"; _rc=$?
  case "$_rc" in
    0) ;;
    1) ineligible test-file-changed ;;
    *) git_error "diff ${ANCHOR} ${F} -- ${T_TEST}" ;;
  esac
fi

# ── trailer ───────────────────────────────────────────────────────────────────────
[[ "$TRAILER_OK" -eq 1 ]] || ineligible trailer
FTREE="$(git rev-parse "${F}^{tree}")" || git_error "tree of ${F}"
[[ "$T_PASS" == "$FTREE" ]] || ineligible trailer
if ! git cat-file -e "${F}:${T_TEST}" 2>/dev/null; then ineligible trailer; fi
git cat-file -p "${F}:${T_TEST}" >"$TMPD/testfile" || git_error "read ${T_TEST} at ${F}"
grep -qF -- "$T_TOKEN" "$TMPD/testfile"; _rc=$?
case "$_rc" in
  0) ;;
  1) ineligible trailer ;;
  *) git_error "grep ${T_TEST}" ;;
esac

# ── uncovered-commit / escalation-owed: walk the anchor..V first-parent line ──────
git rev-list --first-parent "${ANCHOR}..${V}" >"$TMPD/line" || git_error "rev-list ${ANCHOR}..${V}"
declare -A COVERED=()
FULL_ROUNDS=0
while IFS= read -r _c; do
  [[ -n "$_c" ]] || continue
  _fr="$(git log -1 --format='%(trailers:key=Reviewed-Fix-Round,valueonly)' "$_c")" || git_error "trailers of ${_c}"
  _full=0
  while IFS= read -r _l; do if [[ "$_l" =~ $FULL_ROUND_RE ]]; then _full=1; fi; done <<<"$_fr"
  [[ "$_full" -eq 1 ]] || continue
  FULL_ROUNDS=$((FULL_ROUNDS + 1))
  COVERED["$_c"]=1
  _rng="$(git log -1 --format='%(trailers:key=Reviewed-Fix-Range,valueonly)' "$_c")" || git_error "trailers of ${_c}"
  while IFS= read -r _r; do
    [[ "$_r" =~ $RANGE_RE ]] || continue
    git rev-list "$_r" >"$TMPD/range" || git_error "rev-list ${_r}"
    while IFS= read -r _m; do [[ -n "$_m" ]] && COVERED["$_m"]=1; done <"$TMPD/range"
  done <<<"$_rng"
done <"$TMPD/line"

git rev-list --first-parent --no-merges "${ANCHOR}..${V}" >"$TMPD/walk" || git_error "rev-list --no-merges ${ANCHOR}..${V}"
while IFS= read -r _c; do
  [[ -n "$_c" ]] || continue
  [[ -n "${COVERED[$_c]:-}" ]] || ineligible uncovered-commit
done <"$TMPD/walk"

[[ "$FULL_ROUNDS" -gt 0 ]] || ineligible escalation-owed

printf 'ci-red-reduced: eligible\n'
exit 0
