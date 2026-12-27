#!/usr/bin/env bash
#
# Tests for ci-red-reduced-eligible.sh — the eligibility gate for the CI-red reduced
# review round (ADR-267 addendum 2026-12-08; CTO amendments A1-A7, rulings D4/R6).
#
# WHY THIS SUITE EXISTS. The reduced round is the one place the review pipeline spends
# LESS coverage on a fix than item 4 of references/risk-tier-and-fix-rounds.md otherwise
# demands. Every way the gate can be wrong is wrong in the unsafe direction: a skipped
# predicate prints `eligible` and a fix the full panel owed gets one verification seat.
# So every reason in the script's REASONS constant has a row that reaches it, and a
# closing row proves the observed reason set equals REASONS (a reason with no row would
# be a predicate no mutation can redden).
#
# EVERY ROW RUNS AGAINST A THROWAWAY REPO built under git_fixture_env. The replay rows
# against the REAL repository are read-only and run only when the commit objects exist
# (a shallow CI checkout lacks them): an absent object prints a counted SKIP, never a
# silent pass.
#
# Mutation targets (plan Guard 5). THIS MATRIX IS APPLIED BY HAND: nothing in this suite
# or in CI applies these mutations, so a later edit can silently let one survive until
# someone re-applies the matrix. Procedure: copy the script, apply one mutation, point a
# copy of this suite's SUT= at it, run it, and expect rc 1 with at least the named rows
# red. Each item is the mutation that should redden at least the named rows.
# LAST APPLICATION: 2026-12-08. Items 1-15: all 22 mutants reddened their named rows (19
# for items 1-14, where items 11-14 hold two or three mutants each, plus the three of
# item 15); the control run was green at 75 assertions, 0 failed. Item 16 (EQ1, applied
# when its rows landed): all 7 mutants reddened their named rows; the control run was
# green at 83 assertions, 0 failed.
#   1 skip added-words              -> 77ac470c4e/5f073f2417 twins, added-words row
#   2 skip the (P[1-3]) subject     -> f914b39541/c45b5c187f twins, closes-finding row
#   3 drop a prohibition word       -> prohibition-word rows (+ review-tier-parity pin 4)
#   4 drift SENSITIVE_PATH_RE       -> review-tier-parity pin 2 (this suite's sensitive row
#                                      only reddens on a drift that unmatches its path)
#   5 skip uncovered-commit         -> uncovered-commit row, second-reduced-round row
#   6 map a git failure to eligible -> git-error rows
#   7 walk anchor..V without --first-parent -> sync-merge row (false uncovered-commit)
#   8 skip no-full-panel            -> no-full-panel rows
#   9 count the +++ b/... header    -> eligible control rows turn ineligible
#  10 anchor on the EARLIEST panel  -> two-panels row (false uncovered-commit)
#  11 drop a hermetic diff flag (--no-ext-diff) -> hermetic-diff rows
#     skip the per-path -U0 no-hunk fail-closed (`_hunks -gt 0`) -> mode-only row. It is
#     the script's ONLY no-hunk check: a files-level count on the word diff caught the
#     same inputs (both reads share V..F, DIFF_FLAGS and --no-renames) and its mutant
#     left every row green, so it was removed (2026-12-08) rather than given a row.
#  12 skip contraction folding / code-text -> contraction rows, code-text rows
#  13 count `full` as the escalation, or let `full` cover a CI-Red-Fix commit -> RV4 rows
#  14 skip the merge ancestry or `diff-tree --cc` check -> side-branch / resolution rows
#  15 let `degraded` cover -> 'degraded 2/3 agents' row; let `reduced` cover -> 'reduced
#     2/2 agents' row; let `degraded` cover AND count as the escalation -> both of those
#     plus the 'degraded 8/9 agents' escalation row (values as the trailer writer derives)
#  16 whitespace moves (EQ1), seven mutants: drop the word-diff no-`-`-token hunk check ->
#     trailing hard-break row; drop the -U0 indent check -> un-indent-beside-a-deletion
#     row; drop the -U0 count check -> join-beside-a-deletion row; drop the -U0 blank-only
#     check -> blank-line-beside-a-deletion row; drop the -U0 verdict -> those three rows;
#     drop both the word-diff and -U0 verdicts -> all seven whitespace rows; compare whole
#     lines instead of leading whitespace -> indented-word-deletion eligible row (and the
#     other eligible rows)
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# ../scripts/ — the suite lives in skills/review/test/ because scripts/test-all.sh
# discovers `plugins/soleur/skills/*/test/*.test.sh`, never `skills/*/scripts/*.test.sh`.
SUT="$(cd "${DIR}/../scripts" && pwd)/ci-red-reduced-eligible.sh"
REPO_ROOT="$(cd "${DIR}/../../../../.." && pwd)"

# shellcheck source=../../../test/test-helpers.sh
source "${DIR}/../../../test/test-helpers.sh" || { echo "FATAL: test-helpers.sh" >&2; exit 2; }
set +e  # the helper sets -e; restore this suite's verdict-counting contract

TMP="$(mktemp -d -t cired.XXXXXXXX)" || { echo "mktemp failed" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/fx" || { echo "mkdir failed" >&2; exit 2; }
# Hermetic env for every fixture write: identity, discovery ceiling, config isolation.
git_fixture_env "$TMP/fx/_anchor" || { echo "FATAL: git_fixture_env refused $TMP/fx/_anchor" >&2; exit 2; }

passes=0
fails=0
skips=0
# INDEPENDENT case counter (ADR-193): moves in assert(), never in pass()/fail().
CASES=0

pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() {
  fails=$((fails + 1))
  printf '  FAIL %s\n' "$1"
  [[ -n "${2:-}" ]] && printf '       %s\n' "$2"
  return 0
}
assert() {
  CASES=$((CASES + 1))
  if eval "$2"; then
    pass "$1"
  else
    fail "$1" "${3:-$2}"
  fi
}

printf '\n=== ci-red-reduced-eligible ===\n\n'

# ── Instrument self-test ──────────────────────────────────────────────────────────
# Drive the assertion helper once per verdict and refuse to continue unless BOTH verdict
# counters and the case counter moved. The expected failure is subtracted at the end.
assert "instrument self-test (pass)" 'true'
assert "instrument self-test (fail) — EXPECTED, subtracted below" 'false'
if [[ "$passes" -ne 1 || "$fails" -ne 1 || "$CASES" -ne 2 ]]; then
  printf 'INSTRUMENT BROKEN: self-test left passes=%d fails=%d CASES=%d, expected 1/1/2.\n' \
    "$passes" "$fails" "$CASES" >&2
  exit 2
fi

[[ -f "$SUT" ]] || {
  printf '\n[FATAL] SUT missing at %s — nothing to test.\n' "$SUT" >&2
  exit 1
}

# ── Fixture machinery ─────────────────────────────────────────────────────────────
# R is the current row's repository; every git write goes through gx(), which guards
# the operand first (a `git -C ""` silently retargets the caller's repository).
R=""
gx() { assert_fixture_dir "$R"; git -C "$R" "$@"; }

TEST_FILE="plugins/x/test/guide.test.sh"
RSQ=$'\342\200\231'   # U+2019, the curly apostrophe, as bytes (locale-independent)
GUIDE_V1=$'# Guide\n\nThe guide explains alpha beta gamma delta epsilon.\nA rule: you must never skip the zeta step.\nReaders `cannot` see the eta note.\nSecond line with GUIDE_TOKEN here.\nWriters don\'t touch theta and can'"$RSQ"$'t touch iota.\nThe check refused kappa.\n- A list item rho.\n  - a nested item sigma tau.\nRun `lint-fast` then lambda ! mu || nu.\n\n```bash\necho omicron pi\n```\n'

wfile() {  # $1 = repo-relative path, $2 = content
  assert_fixture_dir "$R"
  mkdir -p "$R/$(dirname "$1")" && printf '%s' "$2" > "$R/$1"
}

# commit_msg <subject> <trailer-lines...> — an empty commit whose final paragraph is trailers.
ecommit() {
  local subject="$1"; shift
  local trailers="" t
  for t in "$@"; do trailers="${trailers}${t}"$'\n'; done
  if [[ -n "$trailers" ]]; then
    gx commit -q --allow-empty -m "$subject" -m "Fixture body." -m "${trailers%$'\n'}"
  else
    gx commit -q --allow-empty -m "$subject"
  fi
}
# wcommit <subject> <trailer-lines...> — commit the current worktree changes.
wcommit() {
  local subject="$1"; shift
  gx add -A
  local trailers="" t
  for t in "$@"; do trailers="${trailers}${t}"$'\n'; done
  if [[ -n "$trailers" ]]; then
    gx commit -q -m "$subject" -m "Fixture body." -m "${trailers%$'\n'}"
  else
    gx commit -q -m "$subject"
  fi
}

# new_repo <name> — main with the seed tree, origin/main at its tip, feature branch checked out.
new_repo() {
  R="$TMP/fx/$1"
  assert_fixture_dir "$R"
  mkdir -p "$R" || { echo "FATAL: mkdir $R" >&2; exit 2; }
  gx init -q -b main
  gx config commit.gpgsign false
  wfile docs/guide.md "$GUIDE_V1"
  wfile docs/notes.txt $'notes alpha beta gamma\n'
  wfile docs/legal/terms.md $'# Terms\n\nThe terms say alpha beta gamma.\n'
  wfile apps/web-platform/server/notes.md $'# Server notes\n\nalpha beta gamma\n'
  wfile plugins/x/test/fixtures/sample.md $'# Sample\n\nalpha beta gamma\n'
  wfile "$TEST_FILE" $'#!/usr/bin/env bash\ngrep -q GUIDE_TOKEN docs/guide.md\n'
  wfile src/app.sh $'echo v1\n'
  wfile other.md $'# Other\n\nmain-owned text\n'
  wcommit "seed"
  gx update-ref refs/remotes/origin/main HEAD
  gx checkout -q -b feat
  wfile src/app.sh $'echo v2\n'
  wcommit "feat: the feature work"
}

# panel <coverage-value> — the main panel's attestation commit (the script's anchor when the
# value is `full …`); sets PANEL_SNAP, the dispatch-time HEAD a fix round's --since names.
panel() {
  PANEL_SNAP="$(gx rev-parse HEAD)"
  ecommit "review: 3 finding(s) triaged" "Reviewed-By-Soleur: soleur:review" "Reviewed-Coverage: $1"
}
# fix_commit <n> — a targeted-round fix commit touching src/app.sh.
fix_commit() {
  wfile src/app.sh "echo fix-$1"$'\n'
  wcommit "review: fix finding $1 (P2)"
}
# attest <value> <since> <head> — a fix-round attestation commit.
attest() {
  ecommit "review-fix-round: targeted fix-commit round" \
    "Reviewed-Fix-Round: $1" "Reviewed-Commit: $(gx rev-parse HEAD)" "Reviewed-Fix-Range: $2..$3"
}

# standard_prefix <name> — panel, one fix with a targeted `full` attestation, then the fix
# after the verification pass with its `escalated` attestation over the cumulative range:
# the shape after the first escalation, ready for the CI-red candidate (RV4).
standard_prefix() {
  new_repo "$1"
  panel "full 9/9 agents"
  fix_commit 1
  local c1 c2; c1="$(gx rev-parse HEAD)"
  attest "full 3/3 agents" "$PANEL_SNAP" "$c1"
  fix_commit 2
  c2="$(gx rev-parse HEAD)"
  attest "escalated 9/9 agents" "$PANEL_SNAP" "$c2"
}

# A word-deletion edit with no prohibition word: "gamma delta" leaves the first line.
edit_delete_words() {
  wfile docs/guide.md "${GUIDE_V1/gamma delta /}"
}

# candidate <subject> [trailer-mode] — stage the worktree edit and commit it as F with a
# CI-Red-Fix trailer naming F's own tree (A6, local-pass=<F^{tree}>). trailer-mode:
#   ok (default) | none | badtree | nokey | badtoken | notest | two | dupkey
candidate() {
  local subject="$1" mode="${2:-ok}" tree tr
  gx add -A
  tree="$(gx write-tree)" || { echo "FATAL: write-tree" >&2; exit 2; }
  case "$mode" in
    ok)       tr="CI-Red-Fix: check=test-scripts test=$TEST_FILE row=G1 token=GUIDE_TOKEN local-pass=$tree" ;;
    two)      tr="CI-Red-Fix: check=test-scripts test=$TEST_FILE row=G1 token=GUIDE_TOKEN local-pass=$tree"$'\n'"CI-Red-Fix: check=test-scripts test=$TEST_FILE row=G2 token=GUIDE_TOKEN local-pass=$tree" ;;
    dupkey)   tr="CI-Red-Fix: check=test-scripts test=$TEST_FILE row=G1 row=G2 token=GUIDE_TOKEN local-pass=$tree" ;;
    badtree)  tr="CI-Red-Fix: check=test-scripts test=$TEST_FILE row=G1 token=GUIDE_TOKEN local-pass=0000000000000000000000000000000000000000" ;;
    nokey)    tr="CI-Red-Fix: check=test-scripts test=$TEST_FILE token=GUIDE_TOKEN local-pass=$tree" ;;
    badtoken) tr="CI-Red-Fix: check=test-scripts test=$TEST_FILE row=G1 token=NOT_IN_THE_TEST local-pass=$tree" ;;
    notest)   tr="CI-Red-Fix: check=test-scripts test=plugins/x/test/absent.test.sh row=G1 token=GUIDE_TOKEN local-pass=$tree" ;;
    none)     tr="" ;;
  esac
  if [[ -n "$tr" ]]; then
    gx commit -q -m "$subject" -m "Fixture CI-red fix." -m "$tr"$'\n'"Co-Authored-By: Fixture <fixture@example.invalid>"
  else
    gx commit -q -m "$subject" -m "Fixture CI-red fix." -m "Co-Authored-By: Fixture <fixture@example.invalid>"
  fi
  F="$(gx rev-parse HEAD)"
}

SEEN=""   # reasons observed across rows, for the closing REASONS-coverage row
OUT=""; RC=0
run_sut() {  # run in the current row repo (read-only); sets OUT/RC
  OUT="$(cd "$R" && bash "$SUT" "$@" 2>"$TMP/err")"; RC=$?
}
# expect <row label> <expected: eligible | reason>
expect() {
  run_sut --head "$F"
  verdict "$1" "$2"
}
# expect_env <row label> <expected> <NAME=value...> — the SUT alone runs with the extra
# environment (a hostile diff config); the fixture's own git writes never see it.
expect_env() {
  local label="$1" want="$2"; shift 2
  OUT="$(cd "$R" && env "$@" bash "$SUT" --head "$F" 2>"$TMP/err")"; RC=$?
  verdict "$label" "$want"
}
verdict() {
  local label="$1" want="$2"
  if [[ "$want" == eligible ]]; then
    assert "$label -> eligible" \
      '[[ "$RC" -eq 0 && "$OUT" == "ci-red-reduced: eligible" ]]' \
      "rc=$RC out='$OUT' err='$(cat "$TMP/err")'"
  else
    assert "$label -> ineligible:$want" \
      '[[ "$RC" -eq 1 && "$OUT" == "ci-red-reduced: ineligible:$want" ]]' \
      "rc=$RC out='$OUT' err='$(cat "$TMP/err")'"
    [[ "$OUT" == "ci-red-reduced: ineligible:"* ]] && SEEN="$SEEN ${OUT#ci-red-reduced: ineligible:}"
  fi
}

# ── Eligible control ──────────────────────────────────────────────────────────────
standard_prefix eligible
edit_delete_words
candidate "review: drop the stale words the CI check cites (CI red)"
expect "eligible control (word deletion, .md only, covered range)" eligible
# Exactly one stdout line — a consumer greps the verdict line.
assert "eligible output is exactly one line" '[[ "$(printf "%s\n" "$OUT" | wc -l)" -eq 1 ]]' "out='$OUT'"

# Second eligible control: the deletion spans a whole sentence on its own line.
standard_prefix eligible_line
wfile docs/guide.md "${GUIDE_V1/The guide explains alpha beta gamma delta epsilon.$'\n'/}"
candidate "review: drop the stale sentence (CI red)"
expect "eligible control (whole-line deletion)" eligible

# ── no-full-panel ─────────────────────────────────────────────────────────────────
new_repo nopanel_degraded
panel "degraded 2/9 agents (missing: security-sentinel)"
fix_commit 1; c1="$(gx rev-parse HEAD)"; attest "full 3/3 agents" "$PANEL_SNAP" "$c1"
edit_delete_words; candidate "review: drop words (CI red)"
expect "panel attested degraded only" no-full-panel

new_repo nopanel_fullish
panel "full-ish 9/9 agents"
fix_commit 1; c1="$(gx rev-parse HEAD)"; attest "full 3/3 agents" "$PANEL_SNAP" "$c1"
edit_delete_words; candidate "review: drop words (CI red)"
expect "'full-ish' does not match ^Reviewed-Coverage: full( |\$)" no-full-panel

new_repo nopanel_none
fix_commit 1
edit_delete_words; candidate "review: drop words (CI red)"
expect "no panel commit at all" no-full-panel

# A full panel that sits on MAIN (below the merge-base) is not this branch's panel.
new_repo nopanel_onmain
gx checkout -q main
ecommit "review: main's own panel" "Reviewed-By-Soleur: soleur:review" "Reviewed-Coverage: full 9/9 agents"
gx update-ref refs/remotes/origin/main HEAD
gx checkout -q feat
gx merge -q --no-edit main
edit_delete_words; candidate "review: drop words (CI red)"
expect "a full panel reachable only from origin/main" no-full-panel

# ── not-single-commit ─────────────────────────────────────────────────────────────
standard_prefix merge_head
gx checkout -q -b side
edit_delete_words; wcommit "side: drop words"
gx checkout -q feat
wfile docs/notes.txt $'notes alpha beta gamma\nmore\n'; wcommit "feat: unrelated"
gx merge -q --no-ff --no-edit side
F="$(gx rev-parse HEAD)"
expect "F is a merge commit" not-single-commit

# ── closes-finding ────────────────────────────────────────────────────────────────
standard_prefix closes_p2
edit_delete_words; candidate "review: drop words the finding named (P2)"
expect "subject ends (P2)" closes-finding

# ── status-not-modify ─────────────────────────────────────────────────────────────
standard_prefix status_add
wfile docs/new.md $'# New\n'; candidate "review: add a note (CI red)"
expect "an added .md file (A)" status-not-modify

standard_prefix status_del
gx rm -q docs/legal/terms.md; candidate "review: delete a doc (CI red)"
expect "a deleted .md file (D)" status-not-modify

standard_prefix status_empty
candidate "review: nothing at all (CI red)"
expect "an empty diff lists no M" status-not-modify

# ── non-md-path ───────────────────────────────────────────────────────────────────
standard_prefix nonmd
wfile docs/notes.txt $'notes alpha beta\n'; candidate "review: trim notes (CI red)"
expect "a .txt deletion" non-md-path

standard_prefix nonmd_second
edit_delete_words; wfile docs/notes.txt $'notes alpha beta\n'
candidate "review: trim guide and notes (CI red)"
expect "a .md plus a .txt (second member)" non-md-path

# ── sensitive-path ────────────────────────────────────────────────────────────────
standard_prefix sensitive
wfile apps/web-platform/server/notes.md $'# Server notes\n\nalpha beta\n'
candidate "review: trim server notes (CI red)"
expect "an .md under apps/web-platform/server/ (SENSITIVE_PATH_RE)" sensitive-path

# ── legal-path ────────────────────────────────────────────────────────────────────
standard_prefix legal
wfile docs/legal/terms.md $'# Terms\n\nThe terms say alpha beta.\n'
candidate "review: trim terms (CI red)"
expect "an .md under docs/legal/" legal-path

# ── test-path ─────────────────────────────────────────────────────────────────────
standard_prefix testpath
wfile plugins/x/test/fixtures/sample.md $'# Sample\n\nalpha beta\n'
candidate "review: trim the fixture (CI red)"
expect "an .md under a test/fixtures/ directory" test-path

# ── added-words ───────────────────────────────────────────────────────────────────
standard_prefix added
wfile docs/guide.md "${GUIDE_V1/gamma/omega}"
candidate "review: reword the cited line (CI red)"
expect "a one-word rewording" added-words

# EQ1: a fix that moves or re-indents text deletes no word, so it is not eligible either.
# Isolated whitespace changes: the word diff shows a hunk with no `-` token (and the -U0
# read refuses the join, the un-indent and the blank-only deletion as well).
standard_prefix ws_unindent
wfile docs/guide.md "${GUIDE_V1/$'\n'"  - a nested"/$'\n'"- a nested"}"
candidate "review: un-indent the nested item (CI red)"
expect "an un-indented line (no word removed)" added-words

standard_prefix ws_join
wfile docs/guide.md "${GUIDE_V1/"rho."$'\n'"  - a"/"rho. - a"}"
candidate "review: join two lines (CI red)"
expect "two lines joined into one (no word removed)" added-words

standard_prefix ws_blank
wfile docs/guide.md "${GUIDE_V1/"# Guide"$'\n\n'/"# Guide"$'\n'}"
candidate "review: drop a blank line (CI red)"
expect "a deleted blank line (no word removed)" added-words

# Only the word-diff check sees this one: trailing spaces (a markdown hard break) keep the
# line count and the indent.
standard_prefix ws_trailing
wfile docs/guide.md "${GUIDE_V1/"zeta step."/"zeta step.  "}"
candidate "review: add a hard break (CI red)"
expect "trailing hard-break spaces added (word-diff hunk with no '-' token)" added-words

# Only the -U0 read sees these: a word deletion in the same word-diff hunk hides the
# whitespace change from the no-`-`-token check.
standard_prefix ws_unindent_del
wfile docs/guide.md "${GUIDE_V1/"  - a nested item sigma tau."/"- a nested item tau."}"
candidate "review: un-indent and drop a word (CI red)"
expect "an un-indent beside a word deletion (-U0 indent check)" added-words

standard_prefix ws_join_del
# Both lines are unindented, so only the count check (2 old lines, 1 new) can see it.
wfile docs/guide.md "${GUIDE_V1/"the zeta step."$'\n'"Readers"/"the step. Readers"}"
candidate "review: join and drop a word (CI red)"
expect "a line join beside a word deletion (-U0 count check)" added-words

standard_prefix ws_blank_del
_g="${GUIDE_V1/"# Guide"$'\n\n'/"# Guide"$'\n'}"
wfile docs/guide.md "${_g/"the zeta step"/"the step"}"
candidate "review: drop a blank line and a word (CI red)"
expect "a blank-line deletion beside a word deletion (-U0 blank-only check)" added-words

# Green control: a word deleted from an indented line keeps its indent and stays eligible.
standard_prefix ws_indented_ok
wfile docs/guide.md "${GUIDE_V1/"  - a nested item sigma tau."/"  - a nested item tau."}"
candidate "review: drop a word from the nested item (CI red)"
expect "a word deletion on an indented line (indent kept)" eligible

# ── hermetic diffs (E1): user diff config must not empty the word diff ────────────
# Each row runs the SUT on a one-word rewording (it ADDS a word) under a config that,
# without --no-ext-diff/--no-color/--text/--no-textconv, leaves the word diff with no
# parsable hunk and the scan read nothing.
standard_prefix hermetic
wfile docs/guide.md "${GUIDE_V1/gamma/omega}"
candidate "review: reword the cited line (CI red)"
expect_env "GIT_EXTERNAL_DIFF set" added-words GIT_EXTERNAL_DIFF=true
expect_env "diff.external via GIT_CONFIG_COUNT/KEY/VALUE" added-words \
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=diff.external GIT_CONFIG_VALUE_0=true
expect_env "color.diff=always" added-words \
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=color.diff GIT_CONFIG_VALUE_0=always
ATTR="$(gx rev-parse --git-path info/attributes)"; [[ "$ATTR" == /* ]] || ATTR="$R/$ATTR"
assert_fixture_dir "$ATTR"
mkdir -p "$(dirname "$ATTR")"
printf '*.md diff=flat\n' >"$ATTR"
expect_env "a textconv driver that prints nothing" added-words \
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=diff.flat.textconv GIT_CONFIG_VALUE_0=true
printf '*.md -diff\n' >"$ATTR"
expect "'*.md -diff' in .git/info/attributes" added-words

# ── prohibition-word ──────────────────────────────────────────────────────────────
standard_prefix prohib
wfile docs/guide.md "${GUIDE_V1/must never skip/must skip}"
candidate "review: drop a word (CI red)"
expect "deleting 'never'" prohibition-word

standard_prefix prohib_punct
wfile docs/guide.md "${GUIDE_V1/Readers \`cannot\` see/Readers see}"
candidate "review: drop a word (CI red)"
expect "deleting a backticked \`cannot\` (punctuation stripped)" prohibition-word

# Contractions (E2): the tokenizer split "don't" into "don" + "t"; n't now reads " not".
standard_prefix prohib_dont
wfile docs/guide.md "${GUIDE_V1/"don't "/}"
candidate "review: drop a word (CI red)"
expect "deleting \"don't\"" prohibition-word

standard_prefix prohib_cant
wfile docs/guide.md "${GUIDE_V1/"can${RSQ}t "/}"
candidate "review: drop a word (CI red)"
expect "deleting \"can't\" with a curly apostrophe" prohibition-word

# Inflected forms are listed explicitly (RV1): "refused" is not "refuse".
standard_prefix prohib_inflected
wfile docs/guide.md "${GUIDE_V1/"refused "/}"
candidate "review: drop a word (CI red)"
expect "deleting the inflected 'refused'" prohibition-word

# ── code-text (RV1) ───────────────────────────────────────────────────────────────
standard_prefix code_fence
wfile docs/guide.md "${GUIDE_V1/"omicron pi"/omicron}"
candidate "review: drop a word (CI red)"
expect "deleting a plain word on a line inside a fenced block" code-text

standard_prefix code_inline
wfile docs/guide.md "${GUIDE_V1/"\`lint-fast\` "/}"
candidate "review: drop a word (CI red)"
expect "deleting an inline-code token" code-text

standard_prefix code_bang
wfile docs/guide.md "${GUIDE_V1/"! "/}"
candidate "review: drop a token (CI red)"
expect "deleting a bare '!'" code-text

standard_prefix code_oror
wfile docs/guide.md "${GUIDE_V1/"|| "/}"
candidate "review: drop a token (CI red)"
expect "deleting a bare '||'" code-text

# ── test-file-changed ─────────────────────────────────────────────────────────────
# The named test changed earlier in the range (a covered fix round edited it): the test
# is not byte-identical across anchor..F, so the reduced round is refused.
new_repo testchanged
panel "full 9/9 agents"
wfile "$TEST_FILE" $'#!/usr/bin/env bash\ngrep -q GUIDE_TOKEN docs/guide.md\ntrue\n'
wcommit "review: harden the test (P2)"
c1="$(gx rev-parse HEAD)"; attest "full 3/3 agents" "$PANEL_SNAP" "$c1"
edit_delete_words; candidate "review: drop words (CI red)"
expect "the named test file differs between the anchor and F" test-file-changed

# ── trailer ───────────────────────────────────────────────────────────────────────
standard_prefix trailer_none
edit_delete_words; candidate "review: drop words (CI red)" none
expect "no CI-Red-Fix trailer" trailer

standard_prefix trailer_badtree
edit_delete_words; candidate "review: drop words (CI red)" badtree
expect "local-pass is not F^{tree}" trailer

standard_prefix trailer_nokey
edit_delete_words; candidate "review: drop words (CI red)" nokey
expect "the row= key is missing" trailer

standard_prefix trailer_badtoken
edit_delete_words; candidate "review: drop words (CI red)" badtoken
expect "the cited token is not in the named test" trailer

standard_prefix trailer_notest
edit_delete_words; candidate "review: drop words (CI red)" notest
expect "the named test file does not exist at F" trailer

standard_prefix trailer_two
edit_delete_words; candidate "review: drop words (CI red)" two
expect "two CI-Red-Fix trailers" trailer

standard_prefix trailer_dupkey
edit_delete_words; candidate "review: drop words (CI red)" dupkey
expect "a duplicate key inside one CI-Red-Fix trailer" trailer

# ── uncovered-commit ──────────────────────────────────────────────────────────────
standard_prefix uncovered
fix_commit 3   # a fix commit after the escalated attestation, read by no seat
edit_delete_words; candidate "review: drop words (CI red)"
expect "a fix commit no full round covers" uncovered-commit

# Second CI-red fix after a reduced round: the first CI-red fix is covered only by a
# `Reviewed-Fix-Round: reduced` attestation, which is not a full round.
standard_prefix second_reduced
edit_delete_words; candidate "review: drop words (CI red)"
f1="$F"
attest "reduced 2/2 agents" "$PANEL_SNAP" "$f1"
wfile docs/guide.md "$(printf '%s' "${GUIDE_V1/gamma delta /}" | sed 's/ beta//')"$'\n'
candidate "review: drop another word (CI red)"
expect "a second CI-red fix after a reduced round" uncovered-commit

# ── escalation-owed ───────────────────────────────────────────────────────────────
# The CI-red fix is the first fix after the panel: no full fix round has run over the
# range, and the reduced round never replaces the first escalation (A4).
new_repo escalation
panel "full 9/9 agents"
edit_delete_words; candidate "review: drop words (CI red)"
expect "no full fix round since the anchor" escalation-owed

# Only targeted `full` rounds since the anchor: the first escalation is still owed (RV4).
new_repo esc_fullonly
panel "full 9/9 agents"
fix_commit 1; c1="$(gx rev-parse HEAD)"; attest "full 3/3 agents" "$PANEL_SNAP" "$c1"
edit_delete_words; candidate "review: drop words (CI red)"
expect "targeted full rounds only, no escalated attestation" escalation-owed

# A commit carrying CI-Red-Fix: is covered only by an `escalated` attestation (RV4).
standard_prefix crf_full
edit_delete_words; candidate "review: drop words (CI red)"
f1="$F"; attest "full 3/3 agents" "$PANEL_SNAP" "$f1"
wfile docs/guide.md "$(printf '%s' "${GUIDE_V1/gamma delta /}" | sed 's/ beta//')"$'\n'
candidate "review: drop another word (CI red)"
expect "an earlier CI-red fix covered only by a full attestation" uncovered-commit

standard_prefix crf_escalated
edit_delete_words; candidate "review: drop words (CI red)"
f1="$F"; attest "escalated 9/9 agents" "$PANEL_SNAP" "$f1"
wfile docs/guide.md "$(printf '%s' "${GUIDE_V1/gamma delta /}" | sed 's/ beta//')"$'\n'
candidate "review: drop another word (CI red)"
expect "an earlier CI-red fix covered by an escalated attestation" eligible

# Attestation values the trailer writer derives (N2): an escalation that ran fewer seats
# than expected is recorded `degraded N/M agents`, never `escalated`, and the reduced
# round records `reduced N/N agents`. Neither is coverage (^(full|escalated)( |$)), and
# `degraded` is not the escalation.
# (a) The escalation ran 8 of 9 seats; a later targeted `full` round covers every commit,
# so the only thing missing is an `escalated` attestation.
new_repo esc_degraded
panel "full 9/9 agents"
fix_commit 1; c1="$(gx rev-parse HEAD)"; attest "full 3/3 agents" "$PANEL_SNAP" "$c1"
fix_commit 2; c2="$(gx rev-parse HEAD)"; attest "degraded 8/9 agents" "$PANEL_SNAP" "$c2"
attest "full 3/3 agents" "$PANEL_SNAP" "$(gx rev-parse HEAD)"
edit_delete_words; candidate "review: drop words (CI red)"
expect "the escalation attested 'degraded 8/9 agents'" escalation-owed

# (b) A targeted fix commit after the escalation whose round ran 2 of 3 seats.
standard_prefix cover_degraded
fix_commit 3; c3="$(gx rev-parse HEAD)"; attest "degraded 2/3 agents" "$PANEL_SNAP" "$c3"
edit_delete_words; candidate "review: drop words (CI red)"
expect "a fix commit covered only by 'degraded 2/3 agents'" uncovered-commit

# (c) A plain (non-CI-red) fix commit inside a `reduced` attestation's range.
standard_prefix cover_reduced
fix_commit 3; c3="$(gx rev-parse HEAD)"; attest "reduced 2/2 agents" "$PANEL_SNAP" "$c3"
edit_delete_words; candidate "review: drop words (CI red)"
expect "a plain fix commit inside a 'reduced 2/2 agents' range" uncovered-commit

# ── sync-merge: main's commits inside the range are not branch commits ────────────
standard_prefix syncmerge
gx checkout -q main
wfile other.md $'# Other\n\nmain-owned text, revised on main\n'; wcommit "main: someone else's change"
gx update-ref refs/remotes/origin/main HEAD
gx checkout -q feat
gx merge -q --no-edit main
edit_delete_words; candidate "review: drop words (CI red)"
expect "a sync merge of origin/main inside anchor..V (first-parent walk)" eligible

# K1: a first-parent merge of a side branch not on origin/main brings in a commit no
# round read (the merge itself is clean, so only the ancestry check can catch it).
standard_prefix sidemerge
gx checkout -q -b side
wfile docs/notes.txt $'notes alpha beta gamma\nunreviewed side text\n'; wcommit "side: unreviewed change"
gx checkout -q feat
gx merge -q --no-ff --no-edit side
edit_delete_words; candidate "review: drop words (CI red)"
expect "a first-parent merge of a side branch not on origin/main" uncovered-commit

# K1: a sync merge of origin/main whose commit carries a resolution edit (the parent is
# on origin/main, so only the `diff-tree --cc` check can catch it).
standard_prefix syncresolve
gx checkout -q main
wfile other.md $'# Other\n\nmain-owned text, revised on main\n'; wcommit "main: someone else's change"
gx update-ref refs/remotes/origin/main HEAD
gx checkout -q feat
gx merge -q --no-ff --no-commit main
wfile docs/notes.txt $'notes alpha beta gamma\nslipped in during the merge\n'
gx add -A; gx commit -q --no-edit
edit_delete_words; candidate "review: drop words (CI red)"
expect "a sync merge carrying a resolution edit" uncovered-commit

# ── two panels: the LATEST Reviewed-Coverage: full commit is the anchor ───────────
new_repo twopanels
panel "full 9/9 agents"
fix_commit 0   # an inline fix the SECOND panel read; no fix round covers it
panel "full 9/9 agents"
fix_commit 1; c1="$(gx rev-parse HEAD)"; attest "escalated 9/9 agents" "$PANEL_SNAP" "$c1"
edit_delete_words; candidate "review: drop words (CI red)"
expect "two full panels, anchored on the latest" eligible

# ── Replay twins (synthesized shapes of the motivating real commits) ──────────────
# 77ac470c4e / 5f073f2417: a (CI red) rewording of one .md — words were ADDED.
standard_prefix twin_77ac470c4e
wfile docs/guide.md "${GUIDE_V1/alpha beta gamma/the token-aware wrapper (the same command the review lead gate runs)}"
candidate "review: keep risk-tier-and-fix-rounds.md off the Read-surface set (CI red)" none
expect "twin of 77ac470c4e" added-words

standard_prefix twin_5f073f2417
wfile docs/guide.md "${GUIDE_V1/alpha beta gamma delta/the wrapper that the review lead gate runs}"
candidate "review: point the fix-round gate bullet at review's lead-gate command (CI red)" none
expect "twin of 5f073f2417" added-words

# f914b39541: a (P2) finding fix over a .tsv and a test.
standard_prefix twin_f914b39541
wfile scripts/suite-durations.tsv $'a\t1\n'; wfile tests/scripts/test-x.sh $'true\n'
candidate "review: close the wiring suite's write-escape class and state its residuals (P2)" none
expect "twin of f914b39541" closes-finding

# c45b5c187f: a (P3) finding fix that only touched an .md.
standard_prefix twin_c45b5c187f
edit_delete_words
candidate "review: quote the masked-field glob in the ruling row so the markdown linter reads it as text (P3)" none
expect "twin of c45b5c187f" closes-finding

# ── git-error ─────────────────────────────────────────────────────────────────────
standard_prefix giterr_head
F="0123456789abcdef0123456789abcdef01234567"
expect "--head names no commit" git-error

standard_prefix giterr_noorigin
edit_delete_words; candidate "review: drop words (CI red)"
gx update-ref -d refs/remotes/origin/main
expect "no refs/remotes/origin/main" git-error

# A mode-only .md change is status M with no hunk: the scan read nothing, so fail closed.
standard_prefix giterr_modeonly
chmod +x "$R/docs/guide.md"
candidate "review: mode only (CI red)"
expect "a mode-only .md change parses no hunk" git-error

R="$TMP/fx/notarepo"; mkdir -p "$R"
F="HEAD"
expect "not a git repository" git-error

# ── usage (rc 2, nothing on stdout) ───────────────────────────────────────────────
R="$TMP/fx/eligible"
for argv in "" "--head" "--panel abc --head HEAD" "--head HEAD extra" "--bogus"; do
  # shellcheck disable=SC2086  # word-split argv on purpose
  run_sut $argv
  assert "usage: '$argv' -> rc 2, empty stdout" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out='$OUT'"
done
run_sut --help
assert "--help -> rc 0 with a Usage line" '[[ "$RC" -eq 0 && "$OUT" == *Usage:* ]]' "rc=$RC out='$OUT'"

# ── bash >= 4 guard (declare -A): run the guard block itself with a faked major ───
guard="$(awk '/^if \(\( BASH_VERSINFO\[0\] < 4 \)\); then$/ { on = 1 } on { print } on && /^fi$/ { exit }' "$SUT")"
g_line="$(grep -n '^if (( BASH_VERSINFO\[0\] < 4 )); then$' "$SUT" | head -1 | cut -d: -f1)"
d_line="$(grep -n '^declare -A ' "$SUT" | head -1 | cut -d: -f1)"
guard_fake="${guard//BASH_VERSINFO\[0\]/FAKE_MAJOR}"
g3_out="$(FAKE_MAJOR=3 bash -c "$guard_fake" 2>/dev/null)"; g3_rc=$?
g5_out="$(FAKE_MAJOR=5 bash -c "$guard_fake; echo through" 2>/dev/null)"; g5_rc=$?
assert "bash < 4 exits 2 with empty stdout, before the first declare -A" \
  '[[ -n "$guard" && "$g3_rc" -eq 2 && -z "$g3_out" && "$g5_rc" -eq 0 && "$g5_out" == through && -n "$g_line" && -n "$d_line" && "$g_line" -lt "$d_line" ]]' \
  "guard='$guard' g3=$g3_rc/'$g3_out' g5=$g5_rc/'$g5_out' lines=$g_line<$d_line"

# ── Every REASONS token has a row ─────────────────────────────────────────────────
# Derived from the script, never restated: a 17th reason with no row reddens here.
reasons_line="$(grep -E "^REASONS='[^']+'$" "$SUT")"
REASONS="${reasons_line#REASONS=\'}"; REASONS="${REASONS%\'}"
# shellcheck disable=SC2034  # consumed via `eval "$condition"` in assert()
n_reasons="$(wc -w <<<"$REASONS" | tr -d ' ')"
assert "the script declares exactly 16 REASONS tokens" '[[ "$n_reasons" -eq 16 ]]' "REASONS='$REASONS'"
missing=""
for r in $REASONS; do
  [[ " $SEEN " == *" $r "* ]] || missing="$missing $r"
done
assert "every REASONS token was reached by a row" '[[ -z "$missing" ]]' "no row reached:$missing"
extra=""
for r in $SEEN; do
  [[ " $REASONS " == *" $r "* ]] || extra="$extra $r"
done
assert "no row printed a reason outside REASONS" '[[ -z "$extra" ]]' "outside REASONS:$extra"

# ── Real-SHA replays (read-only, against this repository) ─────────────────────────
# Each runs only when the commit object AND its merge-base with origin/main resolve
# here; otherwise a counted SKIP. Expected verdicts per the CTO ruling: the two (CI red)
# rewordings are added-words; the finding fixes are ineligible (their reason is printed).
replay() {  # $1 = sha, $2 = expected reason or "any"
  local sha="$1" want="$2" out rc
  assert_fixture_dir "$REPO_ROOT"   # read-only below, but an empty operand would retarget git -C
  if ! git -C "$REPO_ROOT" cat-file -e "${sha}^{commit}" 2>/dev/null \
     || ! git -C "$REPO_ROOT" merge-base refs/remotes/origin/main "$sha" >/dev/null 2>&1; then
    skips=$((skips + 1))
    printf '  SKIP real-SHA replay %s: object or merge-base absent in this checkout\n' "$sha"
    return 3  # not a pass: the replay asserted nothing; counted in the summary's skipped total
  fi
  out="$(cd "$REPO_ROOT" && bash "$SUT" --head "$sha" 2>/dev/null)"; rc=$?
  printf '  replay %s: %s (rc %d)\n' "$sha" "$out" "$rc"
  if [[ "$want" == any ]]; then
    assert "real replay $sha is ineligible (not a git-error)" \
      '[[ "$rc" -eq 1 && "$out" == "ci-red-reduced: ineligible:"* && "$out" != *git-error ]]' "rc=$rc out='$out'"
  else
    assert "real replay $sha -> ineligible:$want" \
      '[[ "$rc" -eq 1 && "$out" == "ci-red-reduced: ineligible:$want" ]]' "rc=$rc out='$out'"
  fi
}
replay 77ac470c4ee28f262e51db58b704b572681f7222 added-words
replay 5f073f241774218a3cc4323e2770935b3f0a757a added-words
replay f914b3954122f248dfe795a19e34055e66b003c7 any
replay c45b5c187f861eaad7cc8af78a5f95722003c84e any

# ── Accounting conservation (ADR-193 #3) ─────────────────────────────────────────
# Before the floor (ADR-193 #4); reported directly, never through pass()/fail().
if [[ $((passes + fails)) -ne "$CASES" ]]; then
  printf '\n[FATAL] accounting: passes+fails (%d) != CASES (%d).\n' \
    "$((passes + fails))" "$CASES" >&2
  printf '\n=== ci-red-reduced-eligible: %d passed, %d failed (%d assertions) ===\n\n' \
    "$passes" "$fails" "$CASES" >&2
  exit 1
fi

# ── Anti-vacuity floor (ADR-193 #1) — reads the INDEPENDENT counter ───────────────
# The subtrahend is a literal ADJACENT to the floor (guard-vacuity-floor slices the `if`
# plus its contiguous assignments); the self-test above proves CASES was 2 there.
# The floor counts only rows that always run: the 4 real-SHA replays are conditional.
SELFTEST_CASES=2
REAL=$((CASES - SELFTEST_CASES))
CIRED_MIN_ASSERTIONS=79
if (( REAL < CIRED_MIN_ASSERTIONS )); then
  printf '\n[FATAL] anti-vacuity floor: only %d real assertion(s) ran, expected >= %d.\n' \
    "$REAL" "$CIRED_MIN_ASSERTIONS" >&2
  printf '\n=== ci-red-reduced-eligible: %d passed, %d failed (%d assertions) ===\n\n' \
    "$passes" "$fails" "$CASES" >&2
  exit 1
fi

SELFTEST_PASSES=1
SELFTEST_FAILS=1
printf '\n=== ci-red-reduced-eligible: %d passed, %d failed (%d assertions, %d real-SHA replay(s) skipped) ===\n\n' \
  "$((passes - SELFTEST_PASSES))" "$((fails - SELFTEST_FAILS))" "$((CASES - 2))" "$skips"
[[ $((fails - SELFTEST_FAILS)) -eq 0 ]]
