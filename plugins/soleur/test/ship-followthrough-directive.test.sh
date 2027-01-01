#!/usr/bin/env bash
# Tests for /ship Phase 7 Step 3.5 sweeper-parseable follow-through directive.
# Run: bash plugins/soleur/test/ship-followthrough-directive.test.sh
#
# Verifies the rewrite from issue #4190:
#   1. The golden issue body parses via the same awk parser used in
#      scripts/sweep-followthroughs.sh:36-48 — extracted script path begins
#      with scripts/followthroughs/ and earliest is a parseable ISO-8601 UTC.
#   2. The stub template carries the # soleur:followthrough-stub vN sentinel.
#   3. SKILL.md Phase 7 Step 3.5 emits the new directive shape and contains
#      no OLD-convention type: keyed YAML keys (manual, http-200, dns-txt,
#      dns-a, sql-query, api-curl) at a YAML key position.
#   4. SKILL.md cross-references the canonical runbook path.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
FIXTURE_DIR="$SCRIPT_DIR/fixtures/followthrough-directive"
SKILL_MD="$REPO_ROOT/plugins/soleur/skills/ship/SKILL.md"
STUB="$REPO_ROOT/plugins/soleur/skills/ship/references/followthrough-stub-template.sh"

echo "=== ship-followthrough-directive tests ==="

# THE PARSER IS NO LONGER MIRRORED HERE -- it is the sweeper's own, sourced.
#
# This file used to carry a hand-copied `parse_directive`, with a header instructing future
# authors to mirror edits into it and an assertion 5 that diff-checked the copy against the
# real one. #7490 is the proof that both failed: the sweeper's predicate was widened (CommonMark
# fences, `~~~`, fence-length tracking, CRLF, two new END metas) and this copy was not touched,
# while assertion 5 stayed GREEN -- because its only fixture, `expected-issue-body.md`, contains
# ZERO fence lines, so the comparison was blind to every property that changed.
#
# A copy that must be manually synced plus a comparison that cannot see the difference is worse
# than no guard: it reports agreement. Sourcing the shipped function removes the copy, so
# assertion 5 below is now a tautology and is replaced by a REACHABILITY check -- the thing that
# can actually fail is the function no longer loading.
# shellcheck disable=SC1090
source "$REPO_ROOT/scripts/sweep-followthroughs.sh" >/dev/null 2>&1 || true
if ! declare -F parse_directive >/dev/null; then
  echo "FAIL: parse_directive did not load from scripts/sweep-followthroughs.sh" >&2
  exit 1
fi
run_parser() { parse_directive < "$1"; }


fail() { echo "FAIL: $*" >&2; exit 1; }

# --- Assertion 1: golden issue body parses into valid script + earliest ---
[[ -f "$FIXTURE_DIR/expected-issue-body.md" ]] \
  || fail "fixture missing: $FIXTURE_DIR/expected-issue-body.md"

parsed=$(run_parser "$FIXTURE_DIR/expected-issue-body.md")
script_path=$(echo "$parsed" | awk '/^script /{print $2}')
earliest=$(echo "$parsed" | awk '/^earliest /{print $2}')

[[ -n "$script_path" ]] || fail "parser extracted empty script path from golden body"
case "$script_path" in
  scripts/followthroughs/*) : ;;
  *) fail "script path '$script_path' not under scripts/followthroughs/" ;;
esac
[[ -n "$earliest" ]] || fail "parser extracted empty earliest from golden body"
date -u -d "$earliest" +%s >/dev/null 2>&1 \
  || fail "earliest '$earliest' is not parseable by date -u -d"
echo "  PASS: golden issue body parses (script=$script_path earliest=$earliest)"

# --- Assertion 2: stub template carries the sentinel line ---
[[ -f "$STUB" ]] || fail "stub template missing: $STUB"
grep -qE '^# soleur:followthrough-stub v[0-9]+$' "$STUB" \
  || fail "stub template missing sentinel line '# soleur:followthrough-stub vN'"
echo "  PASS: stub template carries sentinel"

# --- Assertion 3: SKILL.md no longer carries OLD-convention type: keys ---
[[ -f "$SKILL_MD" ]] || fail "SKILL.md missing: $SKILL_MD"
if grep -nE '^[[:space:]]+type:[[:space:]]*(manual|http-200|dns-txt|dns-a|sql-query|api-curl)[[:space:]]*$' "$SKILL_MD"; then
  fail "SKILL.md still emits OLD-convention type: keyed YAML — must use <!-- soleur:followthrough --> directive"
fi
echo "  PASS: SKILL.md contains no OLD-convention type: YAML keys"

# --- Assertion 4: SKILL.md references the canonical runbook ---
grep -qF 'knowledge-base/engineering/operations/runbooks/followthrough-convention.md' "$SKILL_MD" \
  || fail "SKILL.md Step 3.5 does not reference the canonical runbook"
echo "  PASS: SKILL.md references canonical runbook"

# --- Assertion 5: the sourced parser actually SKIPS a fenced directive ---
# The old assertion compared this file's copy of the parser against the sweeper's. With the
# copy gone that is `x == x`. What is still worth pinning -- and what the old assertion could
# never see, because its fixture had no fence -- is the BEHAVIOUR the ship template depends on:
# a directive inside a fence must yield no `script=`, and must be reported as fenced.
SUITE_TMP=$(mktemp -d)   # owning trap: lint-trap-tempfile-ownership rule (c), ADR-129
trap 'rm -rf "$SUITE_TMP"' EXIT
fenced_body=$(mktemp -p "$SUITE_TMP")
{
  printf '## Verification\n\n```html\n'
  grep -m1 '^<!-- soleur:followthrough' "$FIXTURE_DIR/expected-issue-body.md" \
    || printf '<!-- soleur:followthrough script=scripts/followthroughs/x.sh earliest=2020-01-01T00:00:00Z -->\n'
  printf '```\n'
} > "$fenced_body"
fenced_out=$(run_parser "$fenced_body")
rm -f "$fenced_body"
grep -q '^script ' <<<"$fenced_out" \
  && fail "a FENCED directive yielded a script= -- the sweeper's fence skip is not in effect"
grep -q 'fenced_directive_count' <<<"$fenced_out" \
  || fail "a FENCED directive did not emit fenced_directive_count -- the tracker would rot silently"
echo "  PASS: a fenced directive yields no script= and is reported as fenced"

# --- Assertion 6: the optional autoclose= attribute parses and defaults safely ---
# Added with the PR #15103 escalated-panel consensus: autoclose=never keeps exit 0 as a
# PASS signal but the sweeper leaves the issue open for human closure. The attribute is
# optional (default auto) and an unrecognized value must not fail open.
ac_body=$(mktemp -p "$SUITE_TMP")
printf '<!-- soleur:followthrough script=scripts/followthroughs/x.sh earliest=2027-01-31T00:00:00Z autoclose=never -->\n' > "$ac_body"
ac_out=$(run_parser "$ac_body")
grep -q '^autoclose never$' <<<"$ac_out" \
  || fail "autoclose=never did not parse — got: $(echo "$ac_out" | tr '\n' '|')"
grep -q '^script scripts/followthroughs/x.sh$' <<<"$ac_out" \
  || fail "autoclose directive lost its script= field"
rm -f "$ac_body"

ac_body2=$(mktemp -p "$SUITE_TMP")
printf '<!-- soleur:followthrough script=scripts/followthroughs/x.sh earliest=2027-01-31T00:00:00Z -->\n' > "$ac_body2"
ac_out2=$(run_parser "$ac_body2")
grep -q '^autoclose ' <<<"$ac_out2" \
  && fail "a directive WITHOUT autoclose= emitted an autoclose field — the default must stay implicit (auto)"
rm -f "$ac_body2"
echo "  PASS: autoclose=never parses; omitted attribute stays implicit (default auto)"

# --- Assertion 7: rc=0 MECHANICS honor autoclose (DRY_RUN drive of run_one) ---
# Assertion 6 pins only the parse layer; the verifier (PR #15103 verification pass) flagged
# that the rc=0 honor path had no automated pin. Drive run_one directly under DRY_RUN=1
# (no gh writes): a tmp probe under the scripts/followthroughs/ allowlist root (dotfile name
# so the exec-bit *.sh glob never sees it) that exits 0, once with autoclose=never and once
# without. The dotfile is removed by the trap below even on failure.
PIN_PROBE="$REPO_ROOT/scripts/followthroughs/.autoclose-pin-$$.sh"
trap 'rm -rf "$SUITE_TMP"; rm -f "$PIN_PROBE"' EXIT
cat > "$PIN_PROBE" <<'EOS'
#!/usr/bin/env bash
echo "cure positively demonstrated"
exit 0
EOS
chmod 755 "$PIN_PROBE"
rel_probe="scripts/followthroughs/$(basename "$PIN_PROBE")"
body_never="<!-- soleur:followthrough script=$rel_probe earliest=2020-01-01T00:00:00Z autoclose=never -->"
body_auto="<!-- soleur:followthrough script=$rel_probe earliest=2020-01-01T00:00:00Z -->"
out_never=$(DRY_RUN=1 run_one 4242 "$body_never" open 2>&1)
grep -q 'would comment with verdict=PASS' <<<"$out_never" \
  || fail "autoclose=never rc=0 did not route to comment — got: $(echo "$out_never" | tail -n 3)"
grep -q 'would close' <<<"$out_never" \
  && fail "autoclose=never rc=0 still routes to close — got: $(echo "$out_never" | tail -n 3)"
out_auto=$(DRY_RUN=1 run_one 4243 "$body_auto" open 2>&1)
grep -q 'would close with verdict=PASS' <<<"$out_auto" \
  || fail "default (auto) rc=0 did not route to close — got: $(echo "$out_auto" | tail -n 3)"
rm -f "$PIN_PROBE"
echo "  PASS: rc=0 honors autoclose=never (comment, issue stays open) vs default (close)"

# --- Assertion 8: an UNRECOGNIZED autoclose value fails safe to never (verifier-2 P3) ---
# Assertion 7 mutation-proved the honor path; the fail-safe validation branch was still
# unpinned (mutation -> green). Drive run_one with autoclose=bogus under DRY_RUN: the log
# must carry the fail-safe warning and the action must route to comment, never close.
body_bogus="<!-- soleur:followthrough script=$rel_probe earliest=2020-01-01T00:00:00Z autoclose=bogus -->"
cat > "$PIN_PROBE" <<'EOS'
#!/usr/bin/env bash
echo "cure positively demonstrated"
exit 0
EOS
chmod 755 "$PIN_PROBE"
out_bogus=$(DRY_RUN=1 run_one 4244 "$body_bogus" open 2>&1)
grep -q "unrecognized autoclose='bogus'" <<<"$out_bogus" \
  || fail "unrecognized autoclose value did not log the fail-safe warning — got: $(echo "$out_bogus" | tail -n 3)"
grep -q 'would comment with verdict=PASS' <<<"$out_bogus" \
  || fail "unrecognized autoclose value did not fail safe to comment — got: $(echo "$out_bogus" | tail -n 3)"
grep -q 'would close' <<<"$out_bogus" \
  && fail "unrecognized autoclose value routed to close — the safety attribute failed OPEN"
rm -f "$PIN_PROBE"
echo "  PASS: unrecognized autoclose value fails safe to never (warning + comment, never close)"

echo ""
echo "PASS: ship-followthrough-directive contract"
