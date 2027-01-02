#!/usr/bin/env bash
#
# Tests for fix-round-cap.sh — the escalation cap of ADR-267 (addendum 2026-12-10,
# #13922). The script decides whether a post-verification fix round takes ONE
# verification seat (`capped`, rc 0) or another full class panel (`escalate`, rc 1);
# every unmeasurable count is `unknown` (rc 2), which routes to the full panel.
#
# Every wrong answer that matters is `capped` where `escalate` was owed, so each Guard 1
# mutation (plan 2026-12-10-feat-fix-round-cap-and-shared-hcl-lexer-plan.md) has a row:
#   1 `>=` -> `>`                     -> "2 escalations, cap 2 -> capped"
#   2 git failure -> capped / no line -> the not-a-repo / no-origin-main rows
#   3 stop at the first member        -> "two separate escalated commits"
#   4 drop the Reviewed-Fix-Panel key -> "degraded round + Panel key counts"
#   5 count reduced/capped rounds     -> "1 escalated + 1 reduced + 1 capped -> escalate"
#   6 accept --cap 0                  -> the --cap rejection rows
#   7 prefer the tally over argv      -> "tally 3, --cap 1 -> source=argv"
#   8 drop --first-parent             -> "side-branch escalation is not counted"
#   9 read a ledger behind UNKNOWN    -> "tally UNKNOWN with persisted cap 5 -> default"
#  10 count trailer lines             -> "one commit, two escalated trailers -> 1"
#  11 match body text                 -> "body paragraph quoting the key counts 0"
#  12 count a seatless escalation     -> "bare / 0-seat escalated value counts 0"
#  13 count any commit's trailers     -> rows 13a (subject), 13b (lowercase key), 13c (file-changing)
#  14 drop the post-cap count         -> "2 escalations + 1 seated capped round -> post_cap=1"
#  15 emitter and counter disagree    -> "an emit-review-trailer.sh escalation counts", row 15b (capped)
#  16 trust a parsed sha              -> "a forged record counts nothing", "creates no file"
#  17 count a merge commit            -> "an -s ours merge carrying the Panel key -> 0"
#  18 unbounded seated value          -> "ran > expected or trailing text -> counts 0"
#  19 empty range read as unknown     -> "HEAD at the merge-base -> escalate, escalations=0"
#  20 sha read as a path              -> "a same-named file in the cwd -> still counted"
# Harness rows: H1 (applied by hand) — a builder that commits no trailers reddens every
# capped row; H2 — must-pass inputs that are not the canonical; H3 — print_results ends
# the suite with an exact floor, so a deleted row reds the run.
#
# Run: bash plugins/soleur/skills/review/test/fix-round-cap.test.sh
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$(cd "${DIR}/../scripts" && pwd)/fix-round-cap.sh"
EMIT="$(cd "${DIR}/../scripts" && pwd)/emit-review-trailer.sh"
TALLY="$(cd "${DIR}/../../../scripts" && pwd)/pipeline-tally.sh"

TMP="$(mktemp -d -t frcap.XXXXXXXX)" || { echo "mktemp failed" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT

# shellcheck source=../../../test/test-helpers.sh
source "${DIR}/../../../test/test-helpers.sh" || { echo "FATAL: test-helpers.sh" >&2; exit 2; }
set +e -uo pipefail
unset SOLEUR_DISABLE_SESSION_STATE 2>/dev/null || true
mkdir -p "$TMP/fx" || { echo "mkdir failed" >&2; exit 2; }
git_fixture_env "$TMP/fx/_anchor" || { echo "FATAL: git_fixture_env refused $TMP/fx/_anchor" >&2; exit 2; }

echo ""
echo "=== fix-round-cap ==="
[[ -f "$SUT" ]] || { printf '\n[FATAL] SUT missing at %s\n' "$SUT" >&2; exit 1; }

# ── Fixture machinery ─────────────────────────────────────────────────────────────
R=""
gx() { assert_fixture_dir "$R"; git -C "$R" "$@"; }

# ecommit <subject> [trailer-lines...] — an empty commit whose final paragraph is trailers.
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

# new_repo <name> — main with one seed commit, origin/main at its tip, branch `feat` out.
new_repo() {
  R="$TMP/fx/$1"
  assert_fixture_dir "$R"
  mkdir -p "$R" || { echo "FATAL: mkdir $R" >&2; exit 2; }
  gx init -q -b main
  gx config commit.gpgsign false
  ecommit "seed"
  gx update-ref refs/remotes/origin/main HEAD
  gx checkout -q -b feat
  ecommit "feat: the feature work"
}

ESC_PANEL="Reviewed-Fix-Panel: escalated"
esc() { ecommit "review-fix-round: escalation $1" "Reviewed-Fix-Round: escalated 9/9 agents" "$ESC_PANEL"; }

# run_cap [args...] — run the SUT in $R with the tally rooted in the row's own state dir.
run_cap() {
  local ef="$TMP/last-stderr"
  assert_fixture_dir "$R"
  OUT=$(cd "$R" && SOLEUR_SESSION_STATE_ROOT="$R.state" bash "$SUT" "$@" 2>"$ef")
  RC=$?
}
run_tally() {
  assert_fixture_dir "$R"
  (cd "$R" && SOLEUR_SESSION_STATE_ROOT="$R.state" bash "$TALLY" "$@" >/dev/null 2>&1)
}

line_count() { if [[ -z "$1" ]]; then echo 0; else printf '%s\n' "$1" | wc -l | tr -d ' '; fi; }

# ── Rows ──────────────────────────────────────────────────────────────────────────
echo "Row 1: 2 escalations at the default cap 2 -> capped (mutation 1)"
new_repo r1; esc 1; esc 2
run_cap
assert_eq "0" "$RC" "2 escalations, cap 2 -> rc 0"
assert_contains "$OUT" "fix-round-cap: capped escalations=2 cap=2 source=default shas=" "2 escalations, cap 2 -> capped source=default"
assert_eq "1" "$(line_count "$OUT")" "exactly one stdout line"

echo "Row 1b: 1 escalation at the default cap -> escalate"
new_repo r1b; esc 1
run_cap
assert_eq "1" "$RC" "1 escalation, cap 2 -> rc 1"
assert_contains "$OUT" "fix-round-cap: escalate escalations=1 cap=2 source=default shas=" "1 escalation -> escalate"

echo "Row 1c: no escalation -> escalate escalations=0 with an empty shas="
new_repo r1c
run_cap
assert_eq "1" "$RC" "0 escalations -> rc 1"
assert_eq "fix-round-cap: escalate escalations=0 cap=2 source=default shas= post_cap=0" "$OUT" "0 escalations -> escalate, empty shas"

echo "Row 1d: shas= names the escalated commits"
new_repo r1d; esc 1; S1=$(gx rev-parse --short HEAD); esc 2; S2=$(gx rev-parse --short HEAD)
run_cap
assert_contains "$OUT" "$S1" "shas= names the first escalated commit"
assert_contains "$OUT" "$S2" "shas= names the second escalated commit"

echo "Row 2: git errors -> unknown rc 2, never capped (mutation 2)"
R="$TMP/fx/notarepo"; assert_fixture_dir "$R"; mkdir -p "$R"
run_cap
assert_eq "2" "$RC" "not a repository -> rc 2"
assert_contains "$OUT" "fix-round-cap: unknown " "not a repository -> unknown"
assert_eq "1" "$(line_count "$OUT")" "not a repository -> still exactly one stdout line"
new_repo r2b; esc 1; esc 2
gx update-ref -d refs/remotes/origin/main
run_cap
assert_eq "2" "$RC" "no origin/main -> rc 2"
assert_contains "$OUT" "fix-round-cap: unknown " "no origin/main -> unknown, never capped"

echo "Row 3: two separate escalated commits both count (mutation 3)"
new_repo r3; esc 1; ecommit "fix: unrelated"; esc 2
run_cap --cap 2
assert_contains "$OUT" "fix-round-cap: capped escalations=2 cap=2 source=argv" "two separate escalated commits -> capped"

echo "Row 4: a short escalation that derived degraded but carries the Panel key counts (mutation 4)"
new_repo r4; esc 1
ecommit "review-fix-round: short escalation" "Reviewed-Fix-Round: degraded 8/9 agents" "$ESC_PANEL"
run_cap
assert_contains "$OUT" "fix-round-cap: capped escalations=2" "degraded round + Panel key counts as an escalation"

echo "Row 5: reduced and capped rounds are not escalations (mutation 5)"
new_repo r5; esc 1
ecommit "review-fix-round: reduced" "Reviewed-Fix-Round: reduced 2/2 agents"
ecommit "review-fix-round: capped" "Reviewed-Fix-Round: capped 1/1 agents"
run_cap
assert_eq "1" "$RC" "1 escalated + 1 reduced + 1 capped -> rc 1"
assert_contains "$OUT" "fix-round-cap: escalate escalations=1" "1 escalated + 1 reduced + 1 capped -> escalate"

echo "Row 6: --cap must be a positive integer (mutation 6)"
new_repo r6; esc 1; esc 2
for BAD in 0 08 -1 abc "" 99999999999; do
  run_cap --cap "$BAD"
  assert_eq "2" "$RC" "--cap '$BAD' -> rc 2"
  assert_contains "$OUT" "fix-round-cap: unknown " "--cap '$BAD' -> unknown"
done
run_cap --cap
assert_eq "2" "$RC" "--cap with no value -> rc 2"
run_cap --bogus
assert_eq "2" "$RC" "an unknown flag -> rc 2"

echo "Row 7: argv beats the tally (mutation 7)"
new_repo r7; esc 1
run_tally init --max-escalations 3
run_cap
assert_contains "$OUT" "fix-round-cap: escalate escalations=1 cap=3 source=tally" "the tally cap is read when no argv"
run_cap --cap 1
assert_eq "0" "$RC" "tally 3, --cap 1, 1 escalation -> rc 0"
assert_contains "$OUT" "fix-round-cap: capped escalations=1 cap=1 source=argv" "argv beats the tally"

echo "Row 8: an escalation reachable only through a merged side branch is not counted (mutation 8)"
new_repo r8; esc 1
gx checkout -q -b side
esc side
gx checkout -q feat
gx merge -q --no-ff --no-edit side
run_cap
assert_contains "$OUT" "fix-round-cap: escalate escalations=1" "second-parent escalation is not counted"

echo "Row 9: an UNKNOWN tally falls back to the default even with a persisted cap (mutation 9)"
new_repo r9; esc 1; esc 2
run_tally init --max-escalations 5
LEDGER9="$(ls "$R.state"/counters/* 2>/dev/null | head -1)"
assert_eq "1" "$([[ -f "$LEDGER9" ]] && echo 1 || echo 0)" "the fixture ledger exists"
assert_fixture_dir "$R.state"
sed -i 's/^capped=$/capped=nosuchdim/' "$LEDGER9"
run_cap
assert_contains "$OUT" "fix-round-cap: capped escalations=2 cap=2 source=default" "UNKNOWN tally with persisted cap 5 -> cap=2 source=default"

echo "Row 10: one commit carrying both escalated trailers counts once (mutation 10)"
new_repo r10
ecommit "review-fix-round: escalation" "Reviewed-Fix-Panel: escalated" "Reviewed-Fix-Round: escalated 3/3 agents"
run_cap
assert_contains "$OUT" "fix-round-cap: escalate escalations=1" "two escalated trailers on one commit -> escalations=1"

echo "Row 11: body text quoting the key is not a trailer (mutation 11)"
new_repo r11
gx commit -q --allow-empty -m "docs: explain the cap" -m "The label is Reviewed-Fix-Panel: escalated, written by emit-review-trailer.sh." -m "Signed-off-by: Fixture <f@example.invalid>"
run_cap
assert_contains "$OUT" "fix-round-cap: escalate escalations=0" "body paragraph quoting the key counts 0"

echo "H2: must-pass inputs that are not the canonical"
new_repo h2a; esc 1; esc 2; esc 3
run_cap --cap 5
assert_contains "$OUT" "fix-round-cap: escalate escalations=3 cap=5 source=argv" "3 escalations under --cap 5 -> escalate"
new_repo h2b
ecommit "review-fix-round: e1" "Reviewed-Fix-Round: escalated 10/10 agents (missing: none)"
ecommit "review-fix-round: e2" "Reviewed-Fix-Round: escalated 10/10 agents (missing: none)"
run_cap
assert_contains "$OUT" "fix-round-cap: capped escalations=2" "escalated values carrying extra text still count"

echo "Row 12: a seatless escalation value never counts (mutation 12)"
new_repo r12
ecommit "review-fix-round: bare" "Reviewed-Fix-Round: escalated"
ecommit "review-fix-round: zero" "Reviewed-Fix-Round: escalated 0/9 agents"
run_cap --cap 1
assert_contains "$OUT" "fix-round-cap: escalate escalations=0" "bare / 0-seat escalated value counts 0"

echo "Row 13a: a commit whose subject is not an attestation's never counts (mutation 13)"
new_repo r13a
gx commit -q --allow-empty -m "fix(review): count the panel key" -m "Body." -m "$ESC_PANEL
Co-Authored-By: Fixture <f@example.invalid>"
run_cap --cap 1
assert_contains "$OUT" "fix-round-cap: escalate escalations=0" "non-attestation subject with the exact Panel trailer -> 0"

echo "Row 13b: a lowercase key is not the emitter's key (mutation 13)"
new_repo r13b
ecommit "review-fix-round: lowercase" "reviewed-fix-panel: escalated"
run_cap --cap 1
assert_contains "$OUT" "fix-round-cap: escalate escalations=0" "lowercase key -> 0"

echo "Row 13c: an attestation-shaped commit that changes a file never counts (mutation 13)"
new_repo r13c
printf 'x\n' >"$R/changed.txt"; gx add changed.txt
gx commit -q -m "review-fix-round: not empty" -m "Fixture body." -m "$ESC_PANEL"
run_cap --cap 1
assert_contains "$OUT" "fix-round-cap: escalate escalations=0" "file-changing attestation -> 0"

echo "Row 14: capped rounds are counted as post_cap, apart from escalations (mutation 14)"
new_repo r14; esc 1; esc 2
S14="$(gx rev-parse --short HEAD),$(gx rev-parse --short HEAD~1)"   # newest first, as git lists them
ecommit "review-fix-round: capped 1" "Reviewed-Fix-Round: capped 1/1 agents"
ecommit "review-fix-round: capped 0" "Reviewed-Fix-Round: capped"
run_cap
assert_eq "fix-round-cap: capped escalations=2 cap=2 source=default shas=$S14 post_cap=1" "$OUT" "2 escalations + 1 seated capped round -> post_cap=1 (whole line)"
run_cap --cap 3
assert_eq "fix-round-cap: escalate escalations=2 cap=3 source=argv shas=$S14 post_cap=1" "$OUT" "the escalate arm carries post_cap too (whole line)"

echo "Row 15: an escalation written by emit-review-trailer.sh counts (mutation 15)"
new_repo r15
B15="$(gx rev-parse HEAD)"
ecommit "fix: a fix commit"
(cd "$R" && bash "$EMIT" --fix-round --since "$B15" --mode escalated --agents-ran 8 --agents-expected 9 >/dev/null 2>&1)
assert_eq "0" "$?" "the emitter wrote the escalation"
run_cap --cap 1
assert_contains "$OUT" "fix-round-cap: capped escalations=1" "an emit-review-trailer.sh escalation counts"

echo "Row 15b: capped rounds written by emit-review-trailer.sh count as post_cap (mutation 15)"
new_repo r15b; esc 1; esc 2
for k in 1 2; do
  B="$(gx rev-parse HEAD)"; ecommit "fix: capped fix $k"
  (cd "$R" && bash "$EMIT" --fix-round --since "$B" --mode capped --agents-ran 1 --agents-expected 1 >/dev/null 2>&1)
  assert_eq "0" "$?" "the emitter wrote capped round $k"
done
run_cap
assert_contains "$OUT" "escalations=2 " "emitter capped rounds are not escalations"
assert_contains "$OUT" " post_cap=2" "two emitter capped rounds -> post_cap=2"

echo "Row 16: a subject carrying the record bytes cannot forge a count or reach git as an option (mutation 16)"
new_repo r16
ecommit "review-fix-round: the one real escalation" "$ESC_PANEL"
A16="$(gx rev-parse --short HEAD)"
printf 'a\n' >"$R/a.txt"; gx add a.txt
gx commit -q -m "fix: ordinary"$'\x1e'"$A16"$'\t'"review-fix-round: x" -m "Fixture body." -m "$ESC_PANEL"
P16="$TMP/r16-pwned"
printf 'b\n' >"$R/b.txt"; gx add b.txt
gx commit -q -m "fix: two"$'\x1e'"--output=$P16"$'\t'"review-fix-round: x" -m "Fixture body." -m "$ESC_PANEL"
run_cap
assert_eq "fix-round-cap: escalate escalations=1 cap=2 source=default shas=$A16 post_cap=0" "$OUT" "a forged record counts nothing"
assert_eq "absent" "$([[ -e "$P16" || -e "$P16^1" ]] && echo present || echo absent)" "a forged --output= sha creates no file"

echo "Row 17: a merge commit is never an attestation (mutation 17)"
new_repo r17
gx checkout -q -b side17; ecommit "side work"; gx checkout -q feat
gx merge -q -s ours --no-edit -m "review-fix-round: merged" -m "$ESC_PANEL" side17
run_cap --cap 1
assert_contains "$OUT" "fix-round-cap: escalate escalations=0" "an -s ours merge carrying the Panel key -> 0"

echo "Row 18: a seated value must be ran <= expected with nothing after but (missing: ...) (mutation 18)"
new_repo r18
ecommit "review-fix-round: over" "Reviewed-Fix-Round: escalated 9/1 agents"
ecommit "review-fix-round: tail" "Reviewed-Fix-Round: escalated 9/9 agents and more"
ecommit "review-fix-round: capped over" "Reviewed-Fix-Round: capped 2/1 agents"
ecommit "review-fix-round: forged" "Reviewed-Fix-Round: escalated 9/9 agents (forged)"
ecommit "review-fix-round: missing tail" "Reviewed-Fix-Round: escalated 9/9 agents (missing: a) tail"
run_cap --cap 1
assert_eq "fix-round-cap: escalate escalations=0 cap=1 source=argv shas= post_cap=0" "$OUT" "ran > expected or trailing text -> counts 0"

echo "Row 19: an empty range is a measured zero, not unknown (mutation 19)"
new_repo r19
gx update-ref refs/remotes/origin/main HEAD
run_cap
assert_eq "fix-round-cap: escalate escalations=0 cap=2 source=default shas= post_cap=0 rc=1" "$OUT rc=$RC" "HEAD at the merge-base -> escalate, escalations=0"

echo "Row 20: a file named after an attestation's sha does not break the count (mutation 20)"
new_repo r20; esc 1
printf 'x\n' >"$R/$(gx rev-parse HEAD)"
run_cap --cap 1
assert_contains "$OUT" "fix-round-cap: capped escalations=1" "a same-named file in the cwd -> still counted"

echo "Row 21: full 0-P1 escalation unlocks targeted-p2 (rc 3), fail-closed on non-zero/missing/degraded/duplicate/reused (proposal 14958-01)"
new_repo r21a
ecommit "review-fix-round: esc 0-p1" "Reviewed-Fix-Round: escalated 9/9 agents" "$ESC_PANEL" "Reviewed-Fix-P1: 0"
P21A="$(gx rev-parse --short HEAD)"
run_cap
assert_eq "3" "$RC" "1 full escalated panel with Reviewed-Fix-P1: 0 -> rc 3"
assert_eq "fix-round-cap: targeted-p2 escalations=1 cap=2 source=default shas=$P21A post_cap=0 p1_sha=$P21A" "$OUT" "targeted-p2 whole line with p1_sha"

new_repo r21b
ecommit "review-fix-round: esc 1-p1" "Reviewed-Fix-Round: escalated 9/9 agents" "$ESC_PANEL" "Reviewed-Fix-P1: 1"
run_cap
assert_eq "1" "$RC" "1 full escalated panel with Reviewed-Fix-P1: 1 -> escalate rc 1"
assert_contains "$OUT" "fix-round-cap: escalate escalations=1" "non-zero P1 -> escalate"

new_repo r21c
ecommit "review-fix-round: esc degraded 0-p1" "Reviewed-Fix-Round: degraded 8/9 agents" "$ESC_PANEL" "Reviewed-Fix-P1: 0"
run_cap
assert_eq "1" "$RC" "degraded escalation with Reviewed-Fix-P1: 0 -> escalate rc 1"
assert_contains "$OUT" "fix-round-cap: escalate escalations=1" "degraded escalation never unlocks targeted-p2"

new_repo r21d
ecommit "review-fix-round: esc dup p1" "Reviewed-Fix-Round: escalated 9/9 agents" "$ESC_PANEL" "Reviewed-Fix-P1: 0" "Reviewed-Fix-P1: 0"
run_cap
assert_eq "1" "$RC" "duplicate Reviewed-Fix-P1 trailer -> escalate rc 1"

new_repo r21e
B21E="$(gx rev-parse HEAD)"; ecommit "fix: f1"
(cd "$R" && bash "$EMIT" --fix-round --since "$B21E" --mode escalated --agents-ran 9 --agents-expected 9 --p1-findings 0 >/dev/null 2>&1)
assert_eq "0" "$?" "emitter wrote 0-P1 escalation"
run_cap
assert_eq "3" "$RC" "emitter 0-P1 escalation -> targeted-p2 rc 3"
B21E2="$(gx rev-parse HEAD)"; ecommit "fix: p2 cleanup"
(cd "$R" && bash "$EMIT" --fix-round --since "$B21E2" --mode targeted-p2 --agents-ran 3 --agents-expected 3 >/dev/null 2>&1)
assert_eq "0" "$?" "emitter wrote targeted-p2 attestation"
run_cap
assert_eq "1" "$RC" "after targeted-p2 attestation, next check returns escalate rc 1 (single-use)"
assert_contains "$OUT" "fix-round-cap: escalate escalations=1" "targeted-p2 does not increment escalations"

new_repo r21f; esc 1
ecommit "review-fix-round: esc2 0-p1" "Reviewed-Fix-Round: escalated 9/9 agents" "$ESC_PANEL" "Reviewed-Fix-P1: 0"
run_cap
assert_eq "0" "$RC" "N >= CAP wins over targeted-p2 -> capped rc 0"
assert_contains "$OUT" "fix-round-cap: capped escalations=2" "capped wins at cap=2"

# H3: an exact floor — a deleted row reds the run.
print_results 74
