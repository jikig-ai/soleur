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
# STALE origin/main (K2): the merge-base is read from the LOCAL
# refs/remotes/origin/main. After a rebase onto a newer main, a stale ref puts
# main's squash commits (which carry `Reviewed-Coverage: full`) inside MB..F,
# and another PR's panel could become the anchor. The caller runs
# `git fetch --quiet origin main` first and treats a failed fetch as the full
# class panel (item 4's invocation fence); this script never fetches.
#
# stdout (exactly one line):
#   ci-red-reduced: eligible                  rc 0
#   ci-red-reduced: ineligible:<reason>       rc 1   (first failing reason wins)
#   (nothing; usage on stderr)                rc 2   usage error, or bash < 4
# Any git failure prints `ineligible:git-error` — never `eligible`. Only
# `eligible` with rc 0 allows the reduced round; anything else is the full panel.
#
# Reasons, in check order (REASONS below is the single constant;
# review-tier-parity.test.ts checks that every `ineligible:<reason>` item 4
# names is one of them):
#   no-full-panel      no `Reviewed-Coverage: full` commit on the branch
#   not-single-commit  F is a merge or a root commit
#   closes-finding     F's subject ends `(P1)`/`(P2)`/`(P3)`: it closes a review finding (A4)
#   status-not-modify  V..F lists anything but `M`, or nothing at all (A1)
#   non-md-path        a changed path is not `.md` (A2)
#   sensitive-path     a changed path matches SENSITIVE_PATH_RE (A2)
#   legal-path         a changed path is under docs/legal/ or knowledge-base/legal/ (A2)
#   test-path          a changed path is a test or fixture path (A2)
#   added-words        the word diff V..F adds any word: rewording is not eligible (A1);
#                      a fix that moves or re-indents text is not a pure word deletion
#                      either (a hunk with no removed token, a line join or split, an
#                      inserted line, a deleted blank-only line, a changed indent)
#                      Known residual: trailing or inner spacing changed beside a word
#                      deletion still reads eligible (rendering-only); a whole-line plus
#                      word deletion reads added-words (fails closed, wrong reason).
#   prohibition-word   a removed word is a prohibition word; `n't` reads as ` not` (A3)
#   code-text          a changed old-side line sits inside a fenced block (``` or ~~~,
#                      fence lines included) in V's copy, or a removed token is not a
#                      plain word (`!`, `||`, backticked code, `--flag`, `$VAR`, paths,
#                      numbers) (A3, ruling RV1)
#   test-file-changed  the test the trailer names differs between the anchor and F (A2)
#   trailer            F carries no well-formed `CI-Red-Fix:` trailer (A6)
#   uncovered-commit   a first-parent commit in anchor..V is not covered by a
#                      `Reviewed-Fix-Round: full` or `escalated` attestation (A4); a
#                      commit carrying `CI-Red-Fix:` is covered only by an `escalated`
#                      one; a first-parent merge is uncovered unless every non-first
#                      parent is an ancestor of origin/main and `git diff-tree --cc` of
#                      it is empty (no resolution content). A second CI-red fix after a
#                      reduced round is always ineligible (`uncovered-commit` unless an
#                      earlier reason fails)
#   escalation-owed    no `Reviewed-Fix-Round: escalated` attestation exists in anchor..V:
#                      the reduced round never replaces the first escalation (A4, RV4)
#   git-error          any git read failed, or a changed path's diff parsed no hunk
#                      (a hostile diff config or a mode-only change: fail closed)
#
# HERMETIC DIFFS: every `git diff` here passes --no-color --no-ext-diff
# --no-textconv --text --no-relative, so user config (color.diff=always,
# diff.external, GIT_EXTERNAL_DIFF, a `-diff`/`binary`/textconv attribute,
# diff.relative) cannot empty the diff the predicates read.
#
# The `CI-Red-Fix:` trailer (A6; local-pass names F's TREE, not a commit sha,
# because a commit cannot name its own sha — ruled deviation):
#   CI-Red-Fix: check=<check> test=<test-file> row=<row-id> token=<token> local-pass=<F^{tree}>
# All five keys exactly once, values without whitespace; the test file must exist
# at F and contain the token; local-pass must equal `git rev-parse F^{tree}`.
# `local-pass=` attests only that the author named F's tree; nothing here re-runs the test.
#
# Read-only: never writes to the repository.
# Portability: POSIX/bash only — no timeout, sed -i, readlink -f, stat -c, date -d.
set -uo pipefail

REASONS='no-full-panel not-single-commit closes-finding status-not-modify non-md-path sensitive-path legal-path test-path added-words prohibition-word code-text test-file-changed trailer uncovered-commit escalation-owed git-error'

# A3's prohibition words, inflected forms listed explicitly (no stemming; ruling RV1).
# review-tier-parity.test.ts pins this list to item 4.
PROHIBITION_WORDS='never not no nor none nothing neither only must unless except always without refuse refuses refused refusing deny denies denied denying block blocks blocked blocking forbid forbids forbade forbidden forbidding cannot'

# Byte-identical mirror (the FIFTH copy) of preflight Check 6 Step 6.1's
# SENSITIVE_PATH_RE; review-tier-parity.test.ts pins it against
# fix-round-seats.sh's copy — edit every copy together or none.
SENSITIVE_PATH_RE='^(apps/web-platform/(server|supabase|app/api|middleware\.ts$)|apps/web-platform/lib/(stripe|auth|byok|security-headers|csp|log-sanitize|safe-session|safe-return-to|supabase)|apps/web-platform/lib/(legal|auth)/|apps/[^/]+/infra/|.+/doppler[^/]*\.(yml|yaml|sh)$|\.github/workflows/.*(doppler|secret|token|deploy|release|version-bump|web-platform|infra-validation|cla|cf-token|linkedin-token).*\.ya?ml$)'

LEGAL_PATH_RE='(^|/)(docs|knowledge-base)/legal/'
TEST_PATH_RE='(\.test\.|\.spec\.|_test\.|_spec\.|__tests__/|(^|/)tests?/|(^|/)spec/|(^|/)e2e/|(^|/)__fixtures__/|(^|/)fixtures?/|(^|/)testdata/)'
FINDING_SUBJECT_RE='\(P[1-3]\)$'
FULL_COVERAGE_RE='^Reviewed-Coverage: full( |$)'
COVER_ROUND_RE='^(full|escalated)( |$)'
ESCALATED_ROUND_RE='^escalated( |$)'
RANGE_RE='^[0-9a-f]{40}\.\.[0-9a-f]{40}$'
# Every `git diff` / `git diff-tree` read goes through these (E1, see the header).
DIFF_FLAGS=(--no-color --no-ext-diff --no-textconv --text --no-relative)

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

# `declare -A` below needs bash >= 4 (macOS ships 3.2): refuse as an environment error.
if (( BASH_VERSINFO[0] < 4 )); then
  printf 'ci-red-reduced-eligible: bash %s lacks associative arrays; run it with bash >= 4\n' "$BASH_VERSION" >&2
  exit 2
fi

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
git -c core.quotePath=false diff "${DIFF_FLAGS[@]}" --name-status -z --no-renames --ignore-submodules=none "$V" "$F" \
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

# ── added-words / prohibition-word / code-text tokens: one word-diff read ─────────
# Header lines (`diff --git` up to the first `@@`) are skipped by STATE, not by a
# `^\+\+\+ ` prefix test: a content line whose added token run starts `++ ` would
# render `+++ …` and be dropped by a prefix test — an undercount in the unsafe
# direction. Measured on 77ac470c4e: 4 `+` lines, one of them the `+++ b/…` header.
# No-hunk fail-closed: the per-path `_hunks` check below; both reads share DIFF_FLAGS.
# A hunk with no `-` token changed only whitespace (an un-indent, a line join, a deleted
# blank line): that moves text, it deletes no word, so it counts as added-words (WS).
# LC_ALL=C: byte semantics, so the curly-quote byte sequences below match literally.
git -c core.quotePath=false diff "${DIFF_FLAGS[@]}" --word-diff=porcelain --word-diff-regex='[^[:space:]]+' \
  --no-renames "$V" "$F" >"$TMPD/words" || git_error "word diff ${V} ${F}"
WORDS="$(LC_ALL=C awk -v pw="$PROHIBITION_WORDS" '
  BEGIN {
    n = split(pw, w, " "); for (i = 1; i <= n; i++) P[w[i]] = 1
    hdr = 0; added = 0; hit = 0; code = 0; inh = 0; minus = 0; ws = 0
    q = "\047"; ldq = "\342\200\234"; rdq = "\342\200\235"; lsq = "\342\200\230"; rsq = "\342\200\231"
    # A plain word: optional opening quote/paren, a letter, letters/apostrophes/hyphens,
    # optional closing punctuation (ruling RV1). Curly quotes are folded to ASCII first.
    word_re = "^[(\"" q "]*[A-Za-z][A-Za-z" q "-]*[)\"" q ".,;:!?]*$"
  }
  /^diff --git / { if (inh && !minus) ws = 1; inh = 0; hdr = 1; next }
  /^@@/ && (hdr || inh) { if (inh && !minus) ws = 1; hdr = 0; inh = 1; minus = 0; next }
  hdr           { next }
  /^\+/ { s = substr($0, 2); added += split(s, a, " "); next }
  /^-/  { minus = 1; s = substr($0, 2); m = split(s, t, " ")
          for (i = 1; i <= m; i++) {
            tok = t[i]; gsub(ldq "|" rdq, "\"", tok); gsub(lsq "|" rsq, q, tok)
            if (tok !~ word_re) code = 1
          }
          # Contractions first (E2): n + ASCII or curly apostrophe + t reads as " not".
          s = tolower(s); gsub("n(" q "|" rsq ")t", " not", s)
          gsub(/[^a-z]+/, " ", s); m = split(s, t, " ")
          for (i = 1; i <= m; i++) if (t[i] in P) hit = 1; next }
  END { if (inh && !minus) ws = 1; print added " " hit " " code " " ws }' "$TMPD/words")" || git_error "word diff scan"
read -r ADDED HIT CODE WS <<<"$WORDS"
[[ "${ADDED:-x}" =~ ^[0-9]+$ && "${HIT:-x}" =~ ^[01]$ && "${CODE:-x}" =~ ^[01]$ && "${WS:-x}" =~ ^[01]$ ]] \
  || git_error "word diff scan output '${WORDS}'"

# ── code-text: a changed old-side line inside a fenced block in V's copy (RV1) ────
# Old-side lines come from the `@@ -a,b` headers of a -U0 diff (b omitted = 1; b = 0
# is a pure insertion after line a, so line a is checked). A line matching
# ^[[:space:]]*(```|~~~) opens or closes a fence and itself counts as inside.
# `_hunks -gt 0` is the script's only no-hunk fail-closed (see the word-diff comment):
# a changed path whose diff parsed no hunk means something emptied the reads.
# The same read feeds added-words (EQ1): a word deletion keeps each line (new count =
# old count, same leading whitespace) or drops whole lines (new count 0, not only blank
# ones); any other hunk joins, splits, inserts or re-indents text.
U0_WS=0; U0_FENCE=0
for _path in "${PATHS[@]}"; do
  git cat-file -p "${V}:${_path}" >"$TMPD/vblob" || git_error "read ${_path} at ${V}"
  git -c core.quotePath=false diff "${DIFF_FLAGS[@]}" -U0 --no-renames "$V" "$F" -- ":(literal)${_path}" \
    >"$TMPD/u0" || git_error "diff -U0 ${V} ${F} -- ${_path}"
  _fence="$(LC_ALL=C awk -v vblob="$TMPD/vblob" '
    function count(r,   c) { c = 1; if (index(r, ",")) c = substr(r, index(r, ",") + 1); return c + 0 }
    function lead(x) { match(x, /^[[:space:]]*/); return substr(x, 1, RLENGTH) }
    function fin(   i, blank) {
      if (!inh) return
      inh = 0
      if (nb == 0) { blank = 1; for (i = 1; i <= nr; i++) if (rm[i] ~ /[^[:space:]]/) blank = 0; if (blank) ws = 1 }
      else if (nb != ob) ws = 1
      else for (i = 1; i <= nr; i++) if (lead(rm[i]) != lead(ad[i])) ws = 1
    }
    BEGIN {
      open = 0; nl = 0
      while ((getline line < vblob) > 0) {
        nl++; f = (line ~ /^[[:space:]]*(```|~~~)/)
        if (f) open = !open
        inside[nl] = (f || open)
      }
      close(vblob); hunks = 0; hit = 0; ws = 0; inh = 0
    }
    /^diff --git / { fin(); next }
    /^@@ -[0-9]+(,[0-9]+)? / {
      fin(); hunks++; inh = 1; nr = 0; na = 0
      o = $2; sub(/^-/, "", o); n = $3; sub(/^\+/, "", n)
      ob = count(o); nb = count(n)
      a = o; if (index(o, ",")) a = substr(o, 1, index(o, ",") - 1)
      a += 0; b = ob
      if (b == 0) { if (inside[a]) hit = 1 }
      else for (i = a; i < a + b; i++) if (inside[i]) hit = 1
      next
    }
    inh && /^-/  { rm[++nr] = substr($0, 2); next }
    inh && /^\+/ { ad[++na] = substr($0, 2); next }
    END { fin(); print hunks " " hit " " ws }' "$TMPD/u0")" || git_error "fence scan ${_path}"
  read -r _hunks _fhit _ws <<<"$_fence"
  [[ "${_hunks:-x}" =~ ^[0-9]+$ && "${_fhit:-x}" =~ ^[01]$ && "${_ws:-x}" =~ ^[01]$ ]] \
    || git_error "fence scan output '${_fence}'"
  [[ "$_hunks" -gt 0 ]] || git_error "diff -U0 parsed no hunk for ${_path}"
  [[ "$_ws" -eq 0 ]] || U0_WS=1
  [[ "$_fhit" -eq 0 ]] || U0_FENCE=1
done

# The token verdicts, in REASONS order, after both reads.
[[ "$ADDED" -eq 0 && "$WS" -eq 0 && "$U0_WS" -eq 0 ]] || ineligible added-words
[[ "$HIT" -eq 0 ]] || ineligible prohibition-word
[[ "$CODE" -eq 0 && "$U0_FENCE" -eq 0 ]] || ineligible code-text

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
  git diff "${DIFF_FLAGS[@]}" --quiet "$ANCHOR" "$F" -- ":(literal)${T_TEST}"; _rc=$?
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
# COVERED: by a `full` or `escalated` attestation (itself or its Reviewed-Fix-Range).
# ESC_COVERED: by an `escalated` one only — the only cover a `CI-Red-Fix:` commit takes (RV4).
git rev-list --first-parent "${ANCHOR}..${V}" >"$TMPD/line" || git_error "rev-list ${ANCHOR}..${V}"
declare -A COVERED=() ESC_COVERED=()
ESC_ROUNDS=0
while IFS= read -r _c; do
  [[ -n "$_c" ]] || continue
  _fr="$(git log -1 --format='%(trailers:key=Reviewed-Fix-Round,valueonly)' "$_c")" || git_error "trailers of ${_c}"
  _cover=0; _esc=0
  while IFS= read -r _l; do
    if [[ "$_l" =~ $COVER_ROUND_RE ]]; then _cover=1; fi
    if [[ "$_l" =~ $ESCALATED_ROUND_RE ]]; then _esc=1; fi
  done <<<"$_fr"
  [[ "$_cover" -eq 1 ]] || continue
  COVERED["$_c"]=1
  if [[ "$_esc" -eq 1 ]]; then ESC_ROUNDS=$((ESC_ROUNDS + 1)); ESC_COVERED["$_c"]=1; fi
  _rng="$(git log -1 --format='%(trailers:key=Reviewed-Fix-Range,valueonly)' "$_c")" || git_error "trailers of ${_c}"
  while IFS= read -r _r; do
    [[ "$_r" =~ $RANGE_RE ]] || continue
    git rev-list "$_r" >"$TMPD/range" || git_error "rev-list ${_r}"
    while IFS= read -r _m; do
      [[ -n "$_m" ]] || continue
      COVERED["$_m"]=1
      if [[ "$_esc" -eq 1 ]]; then ESC_COVERED["$_m"]=1; fi
    done <"$TMPD/range"
  done <<<"$_rng"
done <"$TMPD/line"

git rev-list --first-parent --no-merges "${ANCHOR}..${V}" >"$TMPD/walk" || git_error "rev-list --no-merges ${ANCHOR}..${V}"
while IFS= read -r _c; do
  [[ -n "$_c" ]] || continue
  _crf="$(git log -1 --format='%(trailers:key=CI-Red-Fix,valueonly)' "$_c")" || git_error "trailers of ${_c}"
  if [[ -n "${_crf//[[:space:]]/}" ]]; then
    [[ -n "${ESC_COVERED[$_c]:-}" ]] || ineligible uncovered-commit
  else
    [[ -n "${COVERED[$_c]:-}" ]] || ineligible uncovered-commit
  fi
done <"$TMPD/walk"

# A first-parent merge brings in content no fix round read unless it is a plain sync:
# every non-first parent already on origin/main, and no resolution content (K1).
git rev-list --first-parent --merges "${ANCHOR}..${V}" >"$TMPD/merges" || git_error "rev-list --merges ${ANCHOR}..${V}"
while IFS= read -r _c; do
  [[ -n "$_c" ]] || continue
  _pp="$(git rev-list --parents -n 1 "$_c")" || git_error "parents of ${_c}"
  read -ra _mp <<<"$_pp"
  for ((_i = 2; _i < ${#_mp[@]}; _i++)); do
    git merge-base --is-ancestor "${_mp[_i]}" refs/remotes/origin/main; _rc=$?
    case "$_rc" in
      0) ;;
      1) ineligible uncovered-commit ;;
      *) git_error "merge-base --is-ancestor ${_mp[_i]} origin/main" ;;
    esac
  done
  git diff-tree "${DIFF_FLAGS[@]}" --cc --no-commit-id "$_c" >"$TMPD/cc" || git_error "diff-tree --cc ${_c}"
  [[ -s "$TMPD/cc" ]] && ineligible uncovered-commit
done <"$TMPD/merges"

[[ "$ESC_ROUNDS" -gt 0 ]] || ineligible escalation-owed

printf 'ci-red-reduced: eligible\n'
exit 0
