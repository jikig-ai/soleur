#!/usr/bin/env bash
#
# Tests for emit-review-trailer.sh's coverage field (#7066 follow-up).
#
# WHY THIS SUITE EXISTS. The script's whole value is that a downstream consumer can tell a
# full review from a degraded one. Every way that can silently stop being true looks like
# success: a value that does not parse as a trailer is invisible to `git log
# --format='%(trailers:...)'` while reading fine to a human; an absent measurement defaulting
# to the strongest value makes the field decorative; and a caller-supplied `--mode full`
# alongside 2-of-10 counts overclaims in the one direction that matters.
#
# EVERY ARM RUNS AGAINST A THROWAWAY REPO, never the real one — the script COMMITS, so a
# suite that ran in-tree would leave empty commits on whatever branch invoked it.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# ../scripts/ — this suite deliberately lives in skills/review/test/ and not beside the SUT
# in skills/review/scripts/, because scripts/test-all.sh discovers
# `plugins/soleur/skills/*/test/*.test.sh` and NOT `skills/*/scripts/*.test.sh`. Placed next
# to the SUT it would be silent AND green: never run, never red (#3366).
SUT="$(cd "${DIR}/../scripts" && pwd)/emit-review-trailer.sh"

# assert_fixture_dir — the operand guard for the fixture repos below
# (fixture-dir-operand-assert.test.sh scans this file).
# shellcheck source=../../../test/test-helpers.sh
source "${DIR}/../../../test/test-helpers.sh" || { echo "FATAL: test-helpers.sh" >&2; exit 2; }
set +e  # the helper sets -e; restore this suite's verdict-counting contract

TMP="$(mktemp -d -t emitrt.XXXXXXXX)" || { echo "mktemp failed" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT

passes=0
fails=0
# The INDEPENDENT case counter (ADR-193 #2). It moves in assert() — the ASSERTION helper —
# and NEVER in pass()/fail(), the VERDICT helpers. That split is the whole point: a counter
# incremented inside the verdict helpers moves WITH the verdict, so stubbing fail() drops the
# row and its count together and the conservation identity below holds under the exact fault
# it exists to catch. Never increment this inside `$( )`; a subshell discards it.
CASES=0

# VERDICT helpers — they own passes/fails and nothing else.
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() {
  fails=$((fails + 1))
  printf '  FAIL %s\n' "$1"
  [[ -n "${2:-}" ]] && printf '       %s\n' "$2"
  return 0
}

# ASSERTION helper — owns CASES. $1 = description, $2 = condition (eval'd), $3 = failure detail.
assert() {
  CASES=$((CASES + 1))
  if eval "$2"; then
    pass "$1"
  else
    fail "$1" "${3:-$2}"
  fi
}

printf '\n=== emit-review-trailer coverage field ===\n\n'

# Reported DIRECTLY, not through fail(): with the SUT absent there is nothing to assert, so a
# verdict-helper report here would be a row in a suite that never ran.
[[ -f "$SUT" ]] || {
  printf '\n[FATAL] SUT missing at %s — nothing to test.\n' "$SUT" >&2
  exit 1
}

# A fresh repo on a feature branch with a `main` to scope against. The script refuses to run
# on main/master, and its idempotence check scopes to `origin/main..HEAD`-equivalent, so both
# refs have to exist for the arms below to exercise the real paths.
new_repo() {
  local d="$TMP/$1"; mkdir -p "$d"
  git -C "$d" init -q -b main
  # LOCAL config, not `-c` on our own commits. The SUT runs its OWN `git commit`, so an
  # identity supplied only via `-c` on the fixture's setup commits does not reach it — it
  # inherits whatever the ambient environment has. On a developer laptop that is the global
  # config and every arm passes; on a bare CI runner there is none and the SUT dies with
  # "Please tell me who you are", which surfaces as `git commit failed` and 8 of 12 arms red.
  # Measured: this suite was 12/12 locally and 4/8 in CI on its first run (#7070).
  git -C "$d" config user.email soleur-test@example.invalid
  git -C "$d" config user.name  "Soleur Test"
  # Some runners set commit.gpgsign globally; a throwaway repo has no key.
  git -C "$d" config commit.gpgsign false
  git -C "$d" commit -q --allow-empty -m "base"
  git -C "$d" checkout -q -b feat-x
  printf '%s' "$d"
}

coverage_of() {  # $1 = repo dir -> the parsed Reviewed-Coverage trailer value
  git -C "$1" log -1 --format='%(trailers:key=Reviewed-Coverage,valueonly)' | tr -d '\n'
}

# ── ARM 1: full coverage ──────────────────────────────────────────────────────────
d="$(new_repo full)"
out="$(cd "$d" && bash "$SUT" --findings 0 --agents-ran 9 --agents-expected 9 2>&1)"; rc=$?
assert "full coverage exits 0" '[[ "$rc" -eq 0 ]]' "rc=$rc out=$out"
cov="$(coverage_of "$d")"
assert "records 'full 9/9 agents'" '[[ "$cov" == *"full 9/9 agents"* ]]' "got: '$cov'"

# ── ARM 2: degraded coverage, with the missing agents NAMED ───────────────────────
#
# This is the shape measured on PR #7066 (7 of 9 died on 529s). The named list is the part a
# reader needs: "2/9" says how much ran, not WHICH lens is absent, and the agents that die
# are not the ones you needed least.
d="$(new_repo degraded)"
out="$(cd "$d" && bash "$SUT" --findings 3 --agents-ran 2 --agents-expected 9 \
        --agents-missing security-sentinel,test-design-reviewer 2>&1)"; rc=$?
cov="$(coverage_of "$d")"
assert "records 'degraded 2/9 agents'" \
  '[[ "$rc" -eq 0 && "$cov" == *"degraded 2/9 agents"* ]]' "rc=$rc got: '$cov'"
assert "names the missing agents in the trailer value" \
  '[[ "$cov" == *"security-sentinel"* && "$cov" == *"test-design-reviewer"* ]]' "got: '$cov'"

# ── ARM 3: zero agents => inline-fallback ─────────────────────────────────────────
d="$(new_repo zero)"
(cd "$d" && bash "$SUT" --findings 1 --agents-ran 0 --agents-expected 8 >/dev/null 2>&1)
cov="$(coverage_of "$d")"
assert "zero agents records 'inline-fallback'" \
  '[[ "$cov" == *"inline-fallback 0/8 agents"* ]]' "got: '$cov'"

# ── ARM 4: THE COUNTS OVERRIDE A CALLER'S LABEL ───────────────────────────────────
#
# A caller passing `--mode full` with 2-of-10 counts is either confused or overclaiming.
# Deriving the mode from the counts is what makes the field non-forgeable by accident.
d="$(new_repo overclaim)"
(cd "$d" && bash "$SUT" --agents-ran 2 --agents-expected 10 --mode full >/dev/null 2>&1)
cov="$(coverage_of "$d")"
assert "counts override an overclaiming --mode full" \
  '[[ "$cov" == *degraded* && "$cov" != *full* ]]' "got: '$cov'"

# ── ARM 5: ABSENT measurement is 'unknown', NOT 'full' ────────────────────────────
#
# The load-bearing default. Every legacy call site omits the flags, so defaulting an absent
# measurement to the strongest value would make the field decorative on exactly the calls
# that predate it — and would read as a full review having run.
d="$(new_repo legacy)"
(cd "$d" && bash "$SUT" --findings 0 >/dev/null 2>&1)
cov="$(coverage_of "$d")"
assert "absent measurement records 'unknown', not 'full'" '[[ "$cov" == "unknown" ]]' "got: '$cov'"

# ── ARM 6: the coverage trailer PARSES (it is last, so it splits first) ───────────
#
# git needs the whole final paragraph to be `Key: value` lines. Reviewed-Coverage sits LAST,
# so it is the first casualty of a split — and a value that does not parse is invisible to
# every consumer while looking like evidence in `git log`.
d="$(new_repo parse)"
(cd "$d" && bash "$SUT" --agents-ran 4 --agents-expected 4 >/dev/null 2>&1)
cov="$(coverage_of "$d")"
# shellcheck disable=SC2034  # consumed via `eval "$condition"` in assert()
by="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-By-Soleur,valueonly)' | tr -d '[:space:]')"
assert "both Reviewed-By-Soleur and Reviewed-Coverage parse as trailers" \
  '[[ -n "$cov" && -n "$by" ]]' "$(git -C "$d" log -1 --format=%B)"

# ── ARM 7: malformed input is REFUSED before any commit ───────────────────────────
#
# A bad count must not land in main's permanent history as an unparseable coverage claim.
# Asserting "no commit was created" is the load-bearing half: exiting 2 while having already
# committed would be strictly worse than accepting the value.
for bad in "--agents-ran abc --agents-expected 5" \
           "--agents-ran 5 --agents-expected 2" \
           "--agents-ran 08 --agents-expected 5" \
           "--agents-ran 007 --agents-expected 9" \
           "--agents-ran 1 --agents-expected 12345678901234567890" \
           "--agents-ran 18446744073709551621 --agents-expected 5" \
           "--agents-ran 1 --agents-expected 1234567" \
           "--mode enthusiastic"; do
  d="$(new_repo "bad$(echo "$bad" | tr -cd 'a-z0-9')")"
  : "${d:?fixture dir is empty; git -C <empty> would retarget this write}"
  before="$(git -C "$d" rev-parse HEAD)"
  # shellcheck disable=SC2086
  out="$(cd "$d" && bash "$SUT" $bad 2>&1)"; rc=$?
  after="$(git -C "$d" rev-parse HEAD)"
  # CASES moves here, once per loop iteration, because assert() is called once per iteration —
  # the counter has to track the arms that actually run, not the arms written in the source.
  assert "refuses '$bad' with no commit" '[[ "$rc" -eq 2 && "$before" == "$after" ]]' \
    "rc=$rc committed=$([[ "$before" != "$after" ]] && echo yes || echo no) out=$out"
done

# The accepted edge of the same predicate (PR-E1): a 4 to 6 digit count passes, so narrowing the
# `{0,5}` cap reds here (the refusal rows above red a widened cap).
for _row in "1234 1234|full 1234/1234 agents" "100000 999999|degraded 100000/999999 agents"; do
  _args="${_row%%|*}"; _want="${_row#*|}"
  d="$(new_repo "edge$(echo "$_args" | tr -cd '0-9')")"
  assert_fixture_dir "$d"
  # shellcheck disable=SC2086
  set -- $_args
  out="$(cd "$d" && bash "$SUT" --findings 0 --agents-ran "$1" --agents-expected "$2" 2>&1)"; rc=$?
  cov="$(coverage_of "$d")"
  assert "emit accepts the 4-6 digit count '$_args' as '$_want'" \
    '[[ "$rc" -eq 0 && "$cov" == "$_want" ]]' "rc=$rc cov='$cov' out=$out"
done
# The refusal message never echoes the raw value (pattern E4): control characters and quotes are stripped.
d="$(new_repo sanitize)"
assert_fixture_dir "$d"
out="$(cd "$d" && bash "$SUT" --agents-ran $'7\x1b[31m;"x' --agents-expected 9 2>&1)"; rc=$?
# shellcheck disable=SC2034  # consumed via `eval "$condition"` in assert()
raw_esc=$([[ "$out" == *$'\x1b'* ]] && echo yes || echo no)
# shellcheck disable=SC2034  # consumed via `eval "$condition"` in assert()
want_got="(got '731mx')"
assert "the count refusal prints a sanitized value, never the raw escape or quote" \
  '[[ "$rc" -eq 2 && "$raw_esc" == no && "$out" == *"$want_got"* ]]' "rc=$rc out=$out"

# ── ARM 9: sequential-fallback SURVIVES the count derivation ────────────────────
#
# sequential-fallback is not a count axis — it attests the plugin subagent
# surface was absent (Devin Cloud) and the roles ran sequentially inline. A
# cloud review that ran all N roles sequentially passes N/N; letting the
# derivation "upgrade" that to `full` would emit a trailer claiming
# independent-agent coverage that never ran, and the /ship gate (which keys on
# the sequential-fallback PREFIX) would never fire. The explicit mode must win.
d="$(new_repo seqfallback)"
out="$(cd "$d" && bash "$SUT" --agents-ran 9 --agents-expected 9 \
        --mode sequential-fallback 2>&1)"; rc=$?
cov="$(coverage_of "$d")"
assert "explicit sequential-fallback + N/N counts is NOT upgraded to full" \
  '[[ "$rc" -eq 0 && "$cov" == sequential-fallback* && "$cov" == *"9/9 agents"* ]]' \
  "rc=$rc got: '$cov'"
assert "ship-gate prefix still matches (starts-with sequential-fallback)" \
  '[[ "$cov" == sequential-fallback* ]]' "got: '$cov'"

d="$(new_repo seqfallback_partial)"
out="$(cd "$d" && bash "$SUT" --agents-ran 5 --agents-expected 9 \
        --mode sequential-fallback 2>&1)"; rc=$?
cov="$(coverage_of "$d")"
assert "explicit sequential-fallback + partial counts is NOT rewritten to degraded" \
  '[[ "$rc" -eq 0 && "$cov" == sequential-fallback* && "$cov" == *"5/9 agents"* ]]' \
  "rc=$rc got: '$cov'"

# ── ARM 8: still refuses to run on main ──────────────────────────────────────────
# Guards against the coverage plumbing having disturbed the pre-existing branch guard.
d="$(new_repo onmain)"
: "${d:?fixture dir is empty; git -C <empty> would retarget this write}"
git -C "$d" checkout -q main
out="$(cd "$d" && bash "$SUT" --agents-ran 1 --agents-expected 1 2>&1)"; rc=$?
assert "still skips on main (pre-existing guard intact)" \
  '[[ "$rc" -eq 0 && "$out" == *"nothing to mark, skipping"* ]]' "rc=$rc out=$out"

# ── Guard 2 (ADR-267): --risk-tier emits Reviewed-Risk-Tier from the resolved enum only ──
tier_of() {  # $1 = repo dir -> the parsed Reviewed-Risk-Tier trailer value
  git -C "$1" log -1 --format='%(trailers:key=Reviewed-Risk-Tier,valueonly)' | tr -d '\n'
}

# Every resolved-tier value produces a trailer that PARSES — a value that does not parse is
# invisible to `git log --format=%(trailers:...)` while looking like evidence to a human.
for tier in "none" "single-user incident" "aggregate pattern"; do
  d="$(new_repo "tier$(printf '%s' "$tier" | tr -cd 'a-z0-9')")"
  : "${d:?fixture dir is empty; git -C <empty> would retarget this write}"
  out="$(cd "$d" && bash "$SUT" --risk-tier "$tier" 2>&1)"; rc=$?
  t="$(tier_of "$d")"
  assert "--risk-tier '$tier' emits a parseable trailer" \
    '[[ "$rc" -eq 0 && "$t" == "$tier" ]]' "rc=$rc parsed='$t' out=$out"
done

# `undeclared` is a classifier parse state, never a resolved tier — rejected like any other
# invalid value, BEFORE any commit exists to carry it.
for bad in "bogus" "undeclared" "Full"; do
  d="$(new_repo "badtier$(printf '%s' "$bad" | tr -cd 'a-z0-9')")"
  : "${d:?fixture dir is empty; git -C <empty> would retarget this write}"
  before="$(git -C "$d" rev-parse HEAD)"
  out="$(cd "$d" && bash "$SUT" --risk-tier "$bad" 2>&1)"; rc=$?
  after="$(git -C "$d" rev-parse HEAD)"
  assert "--risk-tier '$bad' refused, no commit" \
    '[[ "$rc" -eq 2 && "$before" == "$after" ]]' \
    "rc=$rc committed=$([[ "$before" != "$after" ]] && echo yes || echo no) out=$out"
done

# Absent flag → absent field. A fabricated `unknown` literal would be a claim the caller
# never measured (same honesty rule as Reviewed-Coverage's 'unknown').
d="$(new_repo notier)"
(cd "$d" && bash "$SUT" --findings 0 >/dev/null 2>&1)
t="$(tier_of "$d")"
assert "no --risk-tier → field absent, not 'unknown'" '[[ -z "$t" ]]' "parsed='$t'"

# Coverage must remain the LAST trailer line — it is the first casualty of a
# split trailers paragraph, and RISK_TIER_LINE now interpolates above it.
d="$(new_repo lastline)"
(cd "$d" && bash "$SUT" --risk-tier none --agents-ran 3 --agents-expected 3 >/dev/null 2>&1)
last="$(git -C "$d" log -1 --format=%B | git interpret-trailers --parse | tail -1)"
assert "Reviewed-Coverage stays the last trailer line" \
  '[[ "$last" == "Reviewed-Coverage:"* ]]' "last='$last'"

# ── Guard 3 (ADR-267): --fix-round emits fix-scoped keys, never Reviewed-Coverage ──
#
# The whole point of the separate keys: a targeted round covering `full` over the
# fix range would misread as branch-level coverage on ship's gate, and the main
# trailer's idempotence skip would swallow the emission anyway.

# --fix-round requires --since; --since requires --fix-round — an orphaned flag is a
# scope error, not a default to the whole branch.
for bad in "--fix-round" "--since HEAD"; do
  d="$(new_repo "frbad$(printf '%s' "$bad" | tr -cd 'a-z0-9')")"
  : "${d:?fixture dir is empty; git -C <empty> would retarget this write}"
  before="$(git -C "$d" rev-parse HEAD)"
  out="$(cd "$d" && bash "$SUT" $bad 2>&1)"; rc=$?
  after="$(git -C "$d" rev-parse HEAD)"
  assert "refuses '$bad' with no commit" \
    '[[ "$rc" -eq 2 && "$before" == "$after" ]]' \
    "rc=$rc committed=$([[ "$before" != "$after" ]] && echo yes || echo no) out=$out"
done

# --since must resolve to a commit — an unresolvable sha cannot land in a range trailer.
d="$(new_repo frbadsha)"
before="$(git -C "$d" rev-parse HEAD)"
out="$(cd "$d" && bash "$SUT" --fix-round --since 'not-a-sha' 2>&1)"; rc=$?
after="$(git -C "$d" rev-parse HEAD)"
assert "--fix-round --since <unresolvable> refused, no commit" \
  '[[ "$rc" -eq 2 && "$before" == "$after" ]]' "rc=$rc out=$out"

# A resolvable-but-not-ancestor --since (stale post-rebase sha) must refuse —
# otherwise the recorded range spans unrelated history.
d="$(new_repo frnonancestor)"
assert_fixture_dir "$d"
git -C "$d" checkout -qb sideline main
git -C "$d" commit -q --allow-empty -m "work not on this branch"
stale="$(git -C "$d" rev-parse HEAD)"
git -C "$d" checkout -q feat-x
before="$(git -C "$d" rev-parse HEAD)"
out="$(cd "$d" && bash "$SUT" --fix-round --since "$stale" 2>&1)"; rc=$?
after="$(git -C "$d" rev-parse HEAD)"
assert "--fix-round --since <non-ancestor> refused, no commit" \
  '[[ "$rc" -eq 2 && "$out" == *"not an ancestor"* && "$before" == "$after" ]]' "rc=$rc out=$out"

# The load-bearing arm: branch already carries the MAIN trailer (the normal
# post-panel state) — a fix round must still emit, with the fix keys, WITHOUT a
# second Reviewed-Coverage claim.
d="$(new_repo frhappy)"
base="$(git -C "$d" rev-parse HEAD)"
(cd "$d" && bash "$SUT" --agents-ran 7 --agents-expected 7 >/dev/null 2>&1)   # main-panel trailer
out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --agents-ran 3 --agents-expected 3 \
        --risk-tier none 2>&1)"; rc=$?
fr="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-Round,valueonly)' | tr -d '\n')"
rng="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-Range,valueonly)' | tr -d '\n')"
cov2="$(coverage_of "$d")"
by2="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-By-Soleur,valueonly)' | tr -d '\n')"
t2="$(tier_of "$d")"
assert "fix round emits after main trailer (not swallowed by idempotence)" \
  '[[ "$rc" -eq 0 && "$fr" == *"3/3"* ]]' "rc=$rc fr='$fr' out=$out"
assert "fix round records the range and carries NO Reviewed-Coverage" \
  '[[ "$rng" == "$base"..* && -z "$cov2" ]]' "rng='$rng' cov='$cov2'"
assert "fix round does not re-emit Reviewed-By-Soleur" \
  '[[ -z "$by2" ]]' "by='$by2'"
assert "fix round still records the risk tier" \
  '[[ "$t2" == "none" ]]' "t='$t2'"

# Same range twice → idempotent skip (the range is the dedup key, not the branch).
out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --agents-ran 3 --agents-expected 3 2>&1)"; rc=$?
n_commits="$(git -C "$d" rev-list --count main..feat-x)"
assert "repeat fix round over the same range skips" \
  '[[ "$rc" -eq 0 && "$out" == *"already exists"* && "$n_commits" -eq 2 ]]' \
  "rc=$rc commits=$n_commits out=$out"

# A SECOND round after more fix commits is a different range — the left edge
# alone must not suppress it (idempotence keys on the full since..head).
assert_fixture_dir "$d"
git -C "$d" commit -q --allow-empty -m "fix: second round commit"
out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --agents-ran 1 --agents-expected 1 2>&1)"; rc=$?
fr2="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-Range,valueonly)' | tr -d '\n')"
assert "second round over an extended range still emits" \
  '[[ "$rc" -eq 0 && "$fr2" == "$base"..* ]]' "rc=$rc range='$fr2' out=$out"

# A `review:`-subjected FIX commit is a real fix (SKILL.md's own convention),
# not an attestation — it must extend the effective range, not be excluded.
assert_fixture_dir "$d"
git -C "$d" commit -q --allow-empty -m "review: fix finding (P2)"
out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --agents-ran 2 --agents-expected 2 2>&1)"; rc=$?
fr3="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-Range,valueonly)' | tr -d '\n')"
fixsha="$(git -C "$d" rev-parse 'HEAD^')"
assert "a review:-subjected fix commit extends the range (not excluded)" \
  '[[ "$rc" -eq 0 && "$fr3" == "$base".."$fixsha" ]]' "rc=$rc range='$fr3' want-end=$fixsha out=$out"

# ── Guard 7 (ADR-267 addendum 2026-12-08): --mode reduced is fix-round only ──────
#
# The CI-red reduced round attests as `Reviewed-Fix-Round: reduced`. Without --fix-round it
# would land on the main trailer as `Reviewed-Coverage: reduced` — refused before any commit.
d="$(new_repo reducednofr)"
assert_fixture_dir "$d"
before="$(git -C "$d" rev-parse HEAD)"
out="$(cd "$d" && bash "$SUT" --mode reduced --agents-ran 2 --agents-expected 2 2>&1)"; rc=$?
after="$(git -C "$d" rev-parse HEAD)"
assert "--mode reduced without --fix-round refused, no commit" \
  '[[ "$rc" -eq 2 && "$out" == *"requires --fix-round"* && "$before" == "$after" ]]' \
  "rc=$rc committed=$([[ "$before" != "$after" ]] && echo yes || echo no) out=$out"

# The reduced round runs all of ITS seats; N/N must not be derived up to `full`.
d="$(new_repo reducednn)"
base="$(git -C "$d" rev-parse HEAD)"
(cd "$d" && bash "$SUT" --agents-ran 7 --agents-expected 7 >/dev/null 2>&1)   # main-panel trailer
assert_fixture_dir "$d"
git -C "$d" commit -q --allow-empty -m "review: drop stale words (CI red)"
out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --mode reduced \
        --agents-ran 2 --agents-expected 2 2>&1)"; rc=$?
frr="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-Round,valueonly)' | tr -d '\n')"
assert "--fix-round --mode reduced with N/N seats records 'reduced 2/2 agents', not full" \
  '[[ "$rc" -eq 0 && "$frr" == "reduced 2/2 agents" ]]' "rc=$rc fr='$frr' out=$out"
# Coverage-absent: no commit the reduced run made carries Reviewed-Coverage: reduced, and the
# branch's only Reviewed-Coverage value is still the main panel's.
covs="$(git -C "$d" log main..HEAD --format='%(trailers:key=Reviewed-Coverage,valueonly)' | grep -v '^$' | tr '\n' '|')"
assert "the reduced round writes no Reviewed-Coverage (branch keeps only 'full 7/7 agents')" \
  '[[ "$covs" == "full 7/7 agents|" ]]' "Reviewed-Coverage values on the branch: '$covs'"

# Without counts the value is the bare mode.
d="$(new_repo reducedbare)"
base="$(git -C "$d" rev-parse HEAD)"
assert_fixture_dir "$d"
git -C "$d" commit -q --allow-empty -m "review: drop stale words (CI red)"
out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --mode reduced 2>&1)"; rc=$?
frr="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-Round,valueonly)' | tr -d '\n')"
cov3="$(coverage_of "$d")"
assert "--fix-round --mode reduced without counts records 'reduced' and no Reviewed-Coverage" \
  '[[ "$rc" -eq 0 && "$frr" == "reduced" && -z "$cov3" ]]' "rc=$rc fr='$frr' cov='$cov3' out=$out"

# ── RV4 (ADR-267 addendum 2026-12-08): --mode escalated is fix-round only ─────────
# The escalation round attests `escalated`, distinct from a targeted round's `full`, so the
# CI-red eligibility gate can tell whether the first escalation already ran.
d="$(new_repo escnofr)"
assert_fixture_dir "$d"
before="$(git -C "$d" rev-parse HEAD)"
out="$(cd "$d" && bash "$SUT" --mode escalated --agents-ran 9 --agents-expected 9 2>&1)"; rc=$?
after="$(git -C "$d" rev-parse HEAD)"
assert "--mode escalated without --fix-round refused, no commit" \
  '[[ "$rc" -eq 2 && "$out" == *"requires --fix-round"* && "$before" == "$after" ]]' \
  "rc=$rc committed=$([[ "$before" != "$after" ]] && echo yes || echo no) out=$out"

# Derivation: N/N keeps `escalated`, fewer is `degraded`, 0 is `inline-fallback`.
for _row in "9 9|escalated 9/9 agents" "8 9|degraded 8/9 agents" "0 9|inline-fallback 0/9 agents"; do
  _counts="${_row%%|*}"; _want="${_row#*|}"
  read -r _ran _exp <<<"$_counts"
  d="$(new_repo "esc${_ran}of${_exp}")"
  base="$(git -C "$d" rev-parse HEAD)"
  assert_fixture_dir "$d"
  git -C "$d" commit -q --allow-empty -m "review: the fix after the verification pass (P2)"
  out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --mode escalated \
          --agents-ran "$_ran" --agents-expected "$_exp" 2>&1)"; rc=$?
  frr="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-Round,valueonly)' | tr -d '\n')"
  assert "--fix-round --mode escalated with ${_ran}/${_exp} seats records '${_want}'" \
    '[[ "$rc" -eq 0 && "$frr" == "$_want" ]]' "rc=$rc fr='$frr' out=$out"
done

# ── #13922: --mode capped (post-cap verification seat) and Reviewed-Fix-Panel ───────────
# `capped` is fix-round only and survives N/N (else `full 1/1` reads as coverage to
# COVER_ROUND_RE); 0 seats is `inline-fallback`. An escalation where >=1 seat ran writes
# `Reviewed-Fix-Panel: escalated` whatever the counts derive; none ran -> no Panel line.
d="$(new_repo capnofr)"
assert_fixture_dir "$d"
before="$(git -C "$d" rev-parse HEAD)"
out="$(cd "$d" && bash "$SUT" --mode capped --agents-ran 1 --agents-expected 1 2>&1)"; rc=$?
after="$(git -C "$d" rev-parse HEAD)"
assert "--mode capped without --fix-round refused, no commit" \
  '[[ "$rc" -eq 2 && "$out" == *"requires --fix-round"* && "$before" == "$after" ]]' \
  "rc=$rc out=$out"
for _row in "1 1|capped 1/1 agents" "0 1|inline-fallback 0/1 agents"; do
  _counts="${_row%%|*}"; _want="${_row#*|}"
  read -r _ran _exp <<<"$_counts"
  d="$(new_repo "cap${_ran}of${_exp}")"
  base="$(git -C "$d" rev-parse HEAD)"
  assert_fixture_dir "$d"
  git -C "$d" commit -q --allow-empty -m "review: post-cap fix (P1)"
  out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --mode capped \
          --agents-ran "$_ran" --agents-expected "$_exp" 2>&1)"; rc=$?
  frr="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-Round,valueonly)' | tr -d '\n')"
  cov4="$(coverage_of "$d")"
  assert "--fix-round --mode capped with ${_ran}/${_exp} seats records '${_want}' and no Reviewed-Coverage" \
    '[[ "$rc" -eq 0 && "$frr" == "$_want" && -z "$cov4" ]]' "rc=$rc fr='$frr' cov='$cov4' out=$out"
done
for _row in "9 9|escalated" "8 9|escalated" "0 9|"; do
  _counts="${_row%%|*}"; _want="${_row#*|}"
  read -r _ran _exp <<<"$_counts"
  d="$(new_repo "panel${_ran}of${_exp}")"
  base="$(git -C "$d" rev-parse HEAD)"
  assert_fixture_dir "$d"
  git -C "$d" commit -q --allow-empty -m "review: escalation fix (P1)"
  out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --mode escalated \
          --risk-tier none --agents-ran "$_ran" --agents-expected "$_exp" 2>&1)"; rc=$?
  fpn="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-Panel,valueonly)' | tr -d '\n')"
  rtier="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Risk-Tier,valueonly)' | tr -d '\n')"
  assert "--mode escalated with ${_ran}/${_exp} seats writes Reviewed-Fix-Panel '${_want}' in the parsed trailer block" \
    '[[ "$rc" -eq 0 && "$fpn" == "$_want" && "$rtier" == "none" ]]' "rc=$rc panel='$fpn' tier='$rtier' out=$out"
done
# A non-escalated targeted round never writes the Panel key.
d="$(new_repo panelfull)"
base="$(git -C "$d" rev-parse HEAD)"
assert_fixture_dir "$d"
git -C "$d" commit -q --allow-empty -m "review: targeted fix (P2)"
out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --agents-ran 3 --agents-expected 3 2>&1)"; rc=$?
fpn="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-Panel,valueonly)' | tr -d '\n')"
assert "a plain targeted round writes no Reviewed-Fix-Panel" \
  '[[ "$rc" -eq 0 && -z "$fpn" ]]' "rc=$rc panel='$fpn' out=$out"

# ── Guard 8 (proposal 14958-01, ADR-267 addendum 2027-01-02): --p1-findings and --mode targeted-p2 ──
d="$(new_repo feat-p1-zero)"
base="$(git -C "$d" rev-parse HEAD)"
assert_fixture_dir "$d"
git -C "$d" commit -q --allow-empty -m "review: fix round (P2)"
out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --mode escalated --agents-ran 9 --agents-expected 9 --p1-findings 0 2>&1)"; rc=$?
fp1="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-P1,valueonly)' | tr -d '\n')"
assert "--fix-round --mode escalated --p1-findings 0 writes Reviewed-Fix-P1: 0" \
  '[[ "$rc" -eq 0 && "$fp1" == "0" ]]' "rc=$rc fp1='$fp1' out=$out"

d="$(new_repo feat-p1-two)"
base="$(git -C "$d" rev-parse HEAD)"
assert_fixture_dir "$d"
git -C "$d" commit -q --allow-empty -m "review: fix round (P1)"
out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --mode escalated --agents-ran 9 --agents-expected 9 --p1-findings 2 2>&1)"; rc=$?
fp1="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-P1,valueonly)' | tr -d '\n')"
assert "--fix-round --mode escalated --p1-findings 2 writes Reviewed-Fix-P1: 2" \
  '[[ "$rc" -eq 0 && "$fp1" == "2" ]]' "rc=$rc fp1='$fp1' out=$out"

d="$(new_repo feat-p1-reject-main)"
out="$(cd "$d" && bash "$SUT" --agents-ran 9 --agents-expected 9 --p1-findings 0 2>&1)"; rc=$?
assert "--p1-findings without --fix-round --mode escalated is rejected (rc 2)" \
  '[[ "$rc" -eq 2 ]]' "rc=$rc out=$out"

d="$(new_repo feat-p1-reject-non-esc)"
base="$(git -C "$d" rev-parse HEAD)"
out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --mode reduced --agents-ran 2 --agents-expected 2 --p1-findings 0 2>&1)"; rc=$?
assert "--p1-findings with --mode reduced is rejected (rc 2)" \
  '[[ "$rc" -eq 2 ]]' "rc=$rc out=$out"

d="$(new_repo feat-p1-reject-bad)"
base="$(git -C "$d" rev-parse HEAD)"
out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --mode escalated --agents-ran 9 --agents-expected 9 --p1-findings 08 2>&1)"; rc=$?
assert "--p1-findings with leading zero is rejected (rc 2)" \
  '[[ "$rc" -eq 2 ]]' "rc=$rc out=$out"

d="$(new_repo feat-p1-zero-seats)"
base="$(git -C "$d" rev-parse HEAD)"
assert_fixture_dir "$d"
git -C "$d" commit -q --allow-empty -m "review: zero seats"
out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --mode escalated --agents-ran 0 --agents-expected 9 --p1-findings 0 2>&1)"; rc=$?
fp1="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-P1,valueonly)' | tr -d '\n')"
assert "0-seat escalated round writes no Reviewed-Fix-P1" \
  '[[ "$rc" -eq 0 && -z "$fp1" ]]' "rc=$rc fp1='$fp1' out=$out"

d="$(new_repo feat-targeted-p2)"
base="$(git -C "$d" rev-parse HEAD)"
assert_fixture_dir "$d"
git -C "$d" commit -q --allow-empty -m "review: p2 cleanup (P2)"
out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --mode targeted-p2 --agents-ran 3 --agents-expected 3 2>&1)"; rc=$?
fr="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-Round,valueonly)' | tr -d '\n')"
fpn="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-Panel,valueonly)' | tr -d '\n')"
cov="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Coverage,valueonly)' | tr -d '\n')"
assert "--mode targeted-p2 seated writes targeted-p2 3/3 agents without Panel or Coverage" \
  '[[ "$rc" -eq 0 && "$fr" == "targeted-p2 3/3 agents" && -z "$fpn" && -z "$cov" ]]' "rc=$rc fr='$fr' fpn='$fpn' cov='$cov' out=$out"

d="$(new_repo feat-targeted-p2-zero)"
base="$(git -C "$d" rev-parse HEAD)"
assert_fixture_dir "$d"
git -C "$d" commit -q --allow-empty -m "review: p2 cleanup zero seats"
out="$(cd "$d" && bash "$SUT" --fix-round --since "$base" --mode targeted-p2 --agents-ran 0 --agents-expected 3 2>&1)"; rc=$?
fr="$(git -C "$d" log -1 --format='%(trailers:key=Reviewed-Fix-Round,valueonly)' | tr -d '\n')"
assert "--mode targeted-p2 with 0 seats derives inline-fallback" \
  '[[ "$rc" -eq 0 && "$fr" == "inline-fallback 0/3 agents" ]]' "rc=$rc fr='$fr' out=$out"

d="$(new_repo feat-targeted-p2-no-fix)"
out="$(cd "$d" && bash "$SUT" --mode targeted-p2 --agents-ran 3 --agents-expected 3 2>&1)"; rc=$?
assert "--mode targeted-p2 without --fix-round is rejected (rc 2)" \
  '[[ "$rc" -eq 2 ]]' "rc=$rc out=$out"

# ── Accounting conservation (ADR-193 #3) ─────────────────────────────────────────
# Ordered BEFORE the floor per ADR-193 #4: a neutered fail() deflates the verdict counts, so
# a floor reading them would ALSO trip and would report the misleading "arms were deleted".
# This says "a verdict was discarded" instead. Reported with printf >&2 + exit 1 DIRECTLY,
# never through pass()/fail(): a check that reports by calling a verdict helper increments the
# very counter the exit status reads, so neutering the helper silences the rows AND the check
# meant to notice the silence. The literal `[FATAL] accounting` is load-bearing —
# guard-vacuity-floor's ARM 10 builds its conservation population by grepping that string.
if [[ $((passes + fails)) -ne "$CASES" ]]; then
  printf '\n[FATAL] accounting: passes+fails (%d) != CASES (%d).\n' \
    "$((passes + fails))" "$CASES" >&2
  if [[ $((passes + fails)) -lt "$CASES" ]]; then
    printf '  An assertion was counted but its verdict was discarded — that is what a neutered pass()/fail() looks like.\n' >&2
  else
    printf '  A verdict was recorded at a call site with no `CASES=$((CASES + 1))` before it. This is a harness bug, not a product failure: add the increment at that call site.\n' >&2
  fi
  printf '\n=== emit-review-trailer coverage: %d passed, %d failed (%d assertions) ===\n\n' \
    "$passes" "$fails" "$CASES"
  exit 1
fi

# ── Anti-vacuity floor (ADR-193 #1) ──────────────────────────────────────────────
# Reads the INDEPENDENT case counter, and reports with printf >&2 + exit 1 DIRECTLY. It
# previously read `passes + fails` and reported via `fails=$((fails + 1))` — a tautology on
# both counts: the operand moved WITH the verdict, and the report went into a counter that a
# neutered fail() had already stopped feeding. Stub the assertion machinery and the suite
# printed a clean total and exited 0.
#
# A floor, not equality: developer-incremented, so `-eq` would redden the suite on every added
# arm. Ratchet when adding arms; read a floor failure on an otherwise-green run as "you added
# assertions, update this number".
# 34 on main + 4 Guard 7 (--mode reduced) rows + 4 RV4 (--mode escalated) rows + 5 count-class
# refusals (08, 007, 20 digits, 2^64+5, 7 digits) + 2 accepted 4-6 digit counts + 1 sanitized
# refusal message + 7 #13922 rows (3 --mode capped, 4 Reviewed-Fix-Panel) + 9 Guard 8 (14958-01) = 66.
TRAILER_MIN_ASSERTIONS=66
if (( CASES < TRAILER_MIN_ASSERTIONS )); then
  printf '\n[FATAL] anti-vacuity floor: only %d assertion(s) ran, expected >= %d.\n' \
    "$CASES" "$TRAILER_MIN_ASSERTIONS" >&2
  printf '  Arms were deleted or skipped; a green run here would be a coverage loss.\n' >&2
  printf '\n=== emit-review-trailer coverage: %d passed, %d failed (%d assertions) ===\n\n' \
    "$passes" "$fails" "$CASES"
  exit 1
fi

printf '\n=== emit-review-trailer coverage: %d passed, %d failed (%d assertions) ===\n\n' \
  "$passes" "$fails" "$CASES"
[[ "$fails" -eq 0 ]]
