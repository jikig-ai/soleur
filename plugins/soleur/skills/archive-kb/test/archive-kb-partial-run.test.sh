#!/usr/bin/env bash
# Pins the partial-run warning in archive-kb.sh (#8416).
#
# The gap: `discover_artifacts` derives ONE slug per run, and a feature's plan
# and spec routinely carry different slugs. The unmatched class is then silently
# absent while the run prints `Archived N artifact(s)` and exits 0. SKILL.md had
# documented that in prose since it was first hit; it was hit again on #8325,
# which is what makes a committed harness the fix rather than more prose
# (`wg-when-a-workflow-gap-causes-a-mistake-fix`).
#
# Coverage is by STATE, not by count: all four plan/spec combinations run, so the
# suite sees over-warning (the two silent states) as well as under-warning. A
# suite carrying only the two must-warn states could not distinguish this guard
# from one that warns unconditionally.
#
# It also covers archive-commit-check.sh (retro #13543 item 3, CTO G5): rows A1-A19
# below build hermetic fixture repos, run the REAL archive-kb.sh, commit, and assert
# the checker's FULL last line and rc. A1/A1b/A1c/A5 are the must-pass inputs; every
# other row is one way a commit after the Review-Evidence head stops being a pure
# archive move. A17 pins the checker's literal copies of archive-kb's two perl
# link-rewrite programs (CTO G7), so a change to either program fails here.
set -uo pipefail

SUT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)/archive-kb.sh"
[[ -x "$SUT" ]] || { printf 'FATAL: SUT not executable at %s\n' "$SUT" >&2; exit 2; }
# Not existence-checked here: a missing checker must surface as failing rows (RED),
# not as a FATAL before any row runs.
CHECK="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)/archive-commit-check.sh"

# Arms the git-location tripwire before anything runs, and provides the
# git_fixture_env builder the archive-commit rows use (Test Fixture Conventions,
# plugins/soleur/AGENTS.md).
# shellcheck source=SCRIPTDIR/../../../test/lib/git-fixture-env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../test/lib" && pwd)/git-fixture-env.sh"

# Copied byte-identical from plugins/soleur/test/test-helpers.sh (not sourced:
# this suite lives outside that tree). plugins/soleur/test/fixture-dir-operand-assert.test.sh
# compares every copy.
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

# `cases` is incremented at every CALL SITE, never inside pass()/fail(). That is
# what keeps the conservation identity below non-tautological: a verdict helper
# rewritten to always-pass, or one whose counter is redirected, still leaves
# `cases` where the call sites put it, so `PASS + FAIL == cases` breaks. A counter
# incremented inside the helpers would move with them and prove nothing.
PASS=0; FAIL=0; cases=0
pass() { PASS=$((PASS + 1)); printf '  [ok] %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  [FAIL] %s\n' "$1"; }

# Instrument self-test: drive BOTH verdict helpers once, require each counter to
# move, then unwind. Reported via printf + exit, never through the helpers under
# test. Runs before any real row (ADR-193).
_p0=$PASS; _f0=$FAIL
pass "instrument self-test (pass arm)" >/dev/null
fail "instrument self-test (fail arm) — expected, unwound" >/dev/null
[[ $PASS -eq $((_p0 + 1)) && $FAIL -eq $((_f0 + 1)) ]] || {
  printf '[FATAL] verdict helpers do not both record; the suite cannot report.\n' >&2; exit 2; }
PASS=$_p0; FAIL=$_f0

ROOT="$(mktemp -d -p "${TMPDIR:-/var/tmp}" archive-kb-partial.XXXXXXXX)"
trap 'rm -rf "$ROOT"' EXIT
assert_fixture_dir "$ROOT"

# `want` is the expected warning count, so each row asserts a DIRECTION rather
# than merely that something was printed.
run_case() {
  local name="$1" mkplan="$2" mkspec="$3" want="$4"
  local d="$ROOT/$name"
  mkdir -p "$d/knowledge-base/project/plans" "$d/knowledge-base/project/specs"
  assert_fixture_dir "$d"
  git -C "$d" init -q
  git -C "$d" config user.email t@example.invalid
  git -C "$d" config user.name t
  [[ "$mkplan" == yes ]] && printf 'x\n' > "$d/knowledge-base/project/plans/2026-01-01-feat-demo-plan.md"
  if [[ "$mkspec" == yes ]]; then
    mkdir -p "$d/knowledge-base/project/specs/feat-demo"
    printf 'x\n' > "$d/knowledge-base/project/specs/feat-demo/tasks.md"
  fi
  local out rc got
  out="$( cd "$d" && bash "$SUT" --dry-run demo 2>&1 )"; rc=$?
  got="$(printf '%s' "$out" | grep -c 'WARNING: found a' || true)"
  cases=$((cases + 1))
  if [[ "$rc" -eq 0 && "$got" -eq "$want" ]]; then
    pass "$name: rc=0, warnings=$want"
  else
    fail "$name: rc=$rc warnings=$got (want $want) out='$out'"
  fi
}

run_case both      yes yes 0   # both classes present — must stay silent
run_case plan-only yes no  1   # spec missing
run_case spec-only no  yes 1   # the #8325 shape: plan named for its topic, not the branch
run_case neither   no  no  0   # nothing discovered — the pre-existing message, not a warning

# The warning must NAME the absent class, or it cannot tell the operator which
# slug to re-run with. Anchored on the emitted sentence, not a bare token.
d="$ROOT/spec-only"
out="$( cd "$d" && bash "$SUT" --dry-run demo 2>&1 )"
cases=$((cases + 1))
if printf '%s' "$out" | grep -c >/dev/null 'but NO plan\.'; then
  pass "spec-only warning names the missing class (plan)"
else
  fail "spec-only warning does not name the missing class: '$out'"
fi
d="$ROOT/plan-only"
out="$( cd "$d" && bash "$SUT" --dry-run demo 2>&1 )"
cases=$((cases + 1))
if printf '%s' "$out" | grep -c >/dev/null 'but NO spec\.'; then
  pass "plan-only warning names the missing class (spec)"
else
  fail "plan-only warning does not name the missing class: '$out'"
fi

# Anchor pin (#9091 review): the stamp this script mints at TIMESTAMP
# (date +%Y%m%d-%H%M%S) is the FORMAT REFERENCE every worktree-manager reap
# assertion cites, yet until this row nothing pinned the produced name — a
# revert of the literal to the dashed form would have reintroduced the exact
# divergence class of #9091 with every guard green. A real (non-dry) run is
# required: --dry-run prints paths but writes nothing.
d="$ROOT/stamp"
mkdir -p "$d/knowledge-base/project/plans"
assert_fixture_dir "$d"
git -C "$d" init -q
git -C "$d" config user.email t@example.invalid
git -C "$d" config user.name t
printf 'x\n' > "$d/knowledge-base/project/plans/2026-01-01-feat-demo-plan.md"
out="$( cd "$d" && bash "$SUT" demo 2>&1 )"; rc=$?
entry=""
for f in "$d/knowledge-base/project/plans/archive/"*; do
  [[ -f "$f" ]] || continue
  entry="$(basename "$f")"
done
cases=$((cases + 1))
if [[ "$rc" -eq 0 && -n "$entry" \
      && "$entry" =~ ^[0-9]{8}-[0-9]{6}-2026-01-01-feat-demo-plan\.md$ ]]; then
  pass "stamp: produced plans/archive basename carries the compact YYYYMMDD-HHMMSS stamp"
else
  fail "stamp: rc=$rc produced entry missing or not compact (got: '${entry:-<none>}') out='$out'"
fi

# --- Branch-diff axis (#9803): fixtures need origin/main + a real merge-base ---
# Exercises the three shapes the slug axis cannot reach: a topic-named plan
# (glob miss), a spec dir whose name isn't feat-<slug> (probe miss), and the
# specs collapse emitting the DIRECTORY (the cut bug archived `knowledge-base`
# itself — the regression the collapse row pins).

d="$ROOT/diff-axis"
mkdir -p "$d/knowledge-base/project/plans" "$d/knowledge-base/project/specs"
assert_fixture_dir "$d"
git -C "$d" init -q -b main
git -C "$d" config user.email t@example.invalid
git -C "$d" config user.name t
# a main-side commit carrying an already-archived artifact — must NOT be seen
mkdir -p "$d/knowledge-base/project/specs/archive/20260101-000000-feat-old" \
         "$d/knowledge-base/project/plans/archive"
printf 'old\n' > "$d/knowledge-base/project/specs/archive/20260101-000000-feat-old/tasks.md"
git -C "$d" add -A && git -C "$d" commit -qm base
# bare "origin/main" ref — merge-base resolution, no network
git -C "$d" branch -f origin/main 2>/dev/null || git -C "$d" update-ref refs/remotes/origin/main main
git -C "$d" update-ref refs/remotes/origin/main main
git -C "$d" checkout -qb feat-mything
# branch-side adds: a TOPIC-named plan (slug glob can't see it) and a spec dir
printf 'plan\n' > "$d/knowledge-base/project/plans/2026-01-02-topic-named-plan.md"
mkdir -p "$d/knowledge-base/project/specs/fix-mything"
printf 'tasks\n' > "$d/knowledge-base/project/specs/fix-mything/tasks.md"
git -C "$d" add -A && git -C "$d" commit -qm work

out="$( cd "$d" && bash "$SUT" --dry-run mything 2>&1 )"; rc=$?
cases=$((cases + 1))
if [[ "$rc" -eq 0 ]] \
  && grep -q 'plans/archive/.*-2026-01-02-topic-named-plan.md' <<<"$out" \
  && grep -q 'specs/archive/.*-fix-mything' <<<"$out"; then
  pass "diff-axis: topic-named plan + non-feat spec dir discovered"
else
  fail "diff-axis discovery missed: rc=$rc out='$out'"
fi

# The collapse must emit the spec DIR, never a truncated prefix — the bug
# archived the literal path `knowledge-base` (whole-tree git mv). Pin both
# directions: dir present in output, bare `knowledge-base` artifact absent.
cases=$((cases + 1))
if grep -q 'knowledge-base/project/specs/archive/.*-fix-mything$' <<<"$out" \
  && ! grep -qE '(^| )archive/.*-knowledge-base$' <<<"$out"; then
  pass "diff-axis: specs collapse emits the dir, not the tree root"
else
  fail "diff-axis collapse emitted a wrong artifact: '$out'"
fi

# An M row on a SIBLING feature's spec dir must NOT collapse it — mid-flight
# work is not this branch's to archive.
d="$ROOT/diff-axis-mrow"
mkdir -p "$d/knowledge-base/project/specs"
assert_fixture_dir "$d"
git -C "$d" init -q -b main
git -C "$d" config user.email t@example.invalid
git -C "$d" config user.name t
mkdir -p "$d/knowledge-base/project/specs/feat-sibling"
printf 'sibling tasks\n' > "$d/knowledge-base/project/specs/feat-sibling/tasks.md"
git -C "$d" add -A && git -C "$d" commit -qm base
git -C "$d" update-ref refs/remotes/origin/main main
git -C "$d" checkout -qb feat-other
printf 'edited\n' >> "$d/knowledge-base/project/specs/feat-sibling/tasks.md"   # M row
mkdir -p "$d/knowledge-base/project/plans"
printf 'mine\n' > "$d/knowledge-base/project/plans/feat-other-plan.md"
git -C "$d" add -A && git -C "$d" commit -qm work

out="$( cd "$d" && bash "$SUT" --dry-run other 2>&1 )"; rc=$?
cases=$((cases + 1))
if [[ "$rc" -eq 0 ]] \
  && grep -q 'plans/archive/.*-feat-other-plan.md' <<<"$out" \
  && ! grep -q 'feat-sibling' <<<"$out"; then
  pass "diff-axis: M row on a sibling spec dir does NOT collapse it"
else
  fail "diff-axis M-row over-collection: rc=$rc out='$out'"
fi

# --- Untracked axis (#7383 residual): `??` rows union in ---------------------
# An UNCOMMITTED artifact is invisible to both prior axes — no guaranteed
# filename match, no commit provenance. Only `git status --porcelain` `??` rows
# see it. The same row asserts the two negative controls: a lone ROOT-LEVEL
# specs file must not collapse (there is no dir to collapse to), and a staged
# `A ` row must not leak through the `??`-only filter — tracked-file state is
# branch-diff's axis.
d="$ROOT/untracked-axis"
mkdir -p "$d/knowledge-base/project/plans" "$d/knowledge-base/project/specs"
assert_fixture_dir "$d"
git -C "$d" init -q -b main
git -C "$d" config user.email t@example.invalid
git -C "$d" config user.name t
printf 'base\n' > "$d/README.md"
mkdir -p "$d/knowledge-base/project/specs/feat-tracked"
printf 'tracked\n' > "$d/knowledge-base/project/specs/feat-tracked/tasks.md"
git -C "$d" add -A && git -C "$d" commit -qm base
git -C "$d" update-ref refs/remotes/origin/main main
git -C "$d" checkout -qb feat-probe
mkdir -p "$d/knowledge-base/project/specs/tmp-untracked-probe"
printf 'spec\n' > "$d/knowledge-base/project/specs/tmp-untracked-probe/spec.md"
printf 'plan\n' > "$d/knowledge-base/project/plans/9999-99-99-zz-probe-topic-plan.md"
printf 'root\n' > "$d/knowledge-base/project/specs/probe-root-file.md"   # lone root file — must NOT fire
mkdir -p "$d/knowledge-base/project/specs/feat-staged"
printf 'staged\n' > "$d/knowledge-base/project/specs/feat-staged/tasks.md"
git -C "$d" add "$d/knowledge-base/project/specs/feat-staged"            # `A ` row — must NOT fire
printf 'edit\n' >> "$d/knowledge-base/project/specs/feat-tracked/tasks.md" # ` M` row — must NOT fire

out="$( cd "$d" && bash "$SUT" --dry-run probe 2>&1 )"; rc=$?
cases=$((cases + 1))
if [[ "$rc" -eq 0 ]] \
  && grep -q 'specs/archive/.*-tmp-untracked-probe$' <<<"$out" \
  && grep -q 'plans/archive/.*-9999-99-99-zz-probe-topic-plan\.md' <<<"$out" \
  && ! grep -q 'probe-root-file' <<<"$out" \
  && ! grep -q 'feat-staged' <<<"$out" \
  && ! grep -q 'feat-tracked' <<<"$out"; then
  pass "untracked-axis: ?? rows find uncommitted spec dir + topic plan; root file + staged/modified rows do not fire"
else
  fail "untracked-axis discovery wrong: rc=$rc out='$out'"
fi

# An untracked SLUG-named file is reachable by two axes (slug glob + `??`) —
# the union must still emit it exactly once.
printf 'p\n' > "$d/knowledge-base/project/plans/2026-01-03-feat-probe-plan.md"
out="$( cd "$d" && bash "$SUT" --dry-run probe 2>&1 )"
cases=$((cases + 1))
if [[ "$(grep -c 'feat-probe-plan' <<<"$out")" -eq 1 ]]; then
  pass "untracked-axis: slug+?? double-hit dedupes to a single row"
else
  fail "untracked-axis dedupe emitted a dup or none: '$out'"
fi

# --- archive-commit-check.sh (retro #13543 item 3) ---------------------------
# Ship Phase 6.45's archive commit lands after the Review-Evidence head, so the
# arm check refuses it. The checker decides, from the evidence line and git
# objects alone, whether that one commit is a pure archive-kb move. Every row
# below asserts the FULL last line and the rc; a fixture repo per row, all under
# a constructed git environment (ceiling at $ROOT, no global/system config).
ACROOT="$ROOT/acc"
# Repo-relative INSIDE each fixture repo (used with git -C "$D"), never the real tree.
FIXTURE_KBP="knowledge-base/project"
mkdir -p "$ACROOT"
assert_fixture_dir "$ACROOT"
git_fixture_env "$ACROOT" || { printf '[FATAL] git_fixture_env refused %s\n' "$ACROOT" >&2; exit 2; }

# A passing evidence line, in the template's field order (review-evidence-comment.md).
evl() {
  printf 'Review-Evidence: head=%s; soleur:review ran; coverage=%s; tier=standard; seats=a,b; missing=none; domain-ruling=none; unresolved-P1-P2=%s; merge gate = agent review + green CI; no human approval required for non-production-mutating changes' \
    "$1" "${2:-full}" "${3:-0}"
}

# ac_new <name>: an empty KB-shaped repo; sets D.
ac_new() {
  D="$ACROOT/$1"
  assert_fixture_dir "$D"
  mkdir -p "$D/knowledge-base/project/plans" "$D/knowledge-base/project/specs" \
           "$D/knowledge-base/project/learnings"
  git -C "$D" init -q -b main
  printf 'base\n' > "$D/README.md"
}

# The 0419a90bf1 SHAPE (synthesized): a plan with two relative links (one of them
# through a literal ${CLAUDE_PLUGIN_ROOT}), a scheme link and an anchor that stay,
# plus a spec dir of three files, plus a KB prose reference to a moved path (which
# must NOT count as a code read, A16).
ac_demo_files() {
  assert_fixture_dir "$D"
  # shellcheck disable=SC2016  # the literal ${CLAUDE_PLUGIN_ROOT} is the fixture
  printf '%s\n' '# Demo plan' \
    'Run [the repo-wide guards](../${CLAUDE_PLUGIN_ROOT}/skills/ship/references/ready-run-wait.md#before) first.' \
    'Watch per [monitor-hygiene.md](../references/monitor-hygiene.md), at most 3 windows.' \
    'See [the site](https://example.com/docs) and [below](#notes).' \
    'Siblings [a](a.md) and [b](./b.md) gain one ../ only under the lone-file program.' \
    > "$D/knowledge-base/project/plans/2026-12-04-chore-demo-plan.md"
  mkdir -p "$D/knowledge-base/project/specs/feat-demo"
  printf '| G1 | technical | ruled |\n' > "$D/knowledge-base/project/specs/feat-demo/decision-challenges.md"
  printf 'state: see [tasks](tasks.md)\n' > "$D/knowledge-base/project/specs/feat-demo/session-state.md"
  printf -- '- [x] one\n' > "$D/knowledge-base/project/specs/feat-demo/tasks.md"
  printf 'Archived: %s/specs/feat-demo/tasks.md\n' "$FIXTURE_KBP" \
    > "$D/knowledge-base/project/learnings/2026-12-04-demo.md"
}

# ac_commit <msg>: stage everything, commit; sets HEADSHA (full).
ac_commit() {
  assert_fixture_dir "$D"
  git -C "$D" add -A && git -C "$D" commit -qm "$1" --allow-empty
  HEADSHA="$(git -C "$D" rev-parse HEAD)"
}
# ac_ev: record the current HEAD as the reviewed evidence head; sets EV (full, as the template posts it) and EVSHORT.
ac_ev() { assert_fixture_dir "$D"; EV="$(git -C "$D" rev-parse HEAD)"; EVFULL="$EV"; EVSHORT="$(git -C "$D" rev-parse --short=12 HEAD)"; }
# ac_archive: run the REAL archive-kb.sh for slug demo; it stages, never commits.
ac_archive() { assert_fixture_dir "$D"; ( cd "$D" && bash "$SUT" demo ) >/dev/null 2>&1; }

# ac_expect <label> <evidence-line> <H> <want-rc> <want-last-line>
ac_expect() {
  assert_fixture_dir "$D"
  local label="$1" ev="$2" h="$3" wrc="$4" want="$5" out rc last
  out="$( cd "$D" && bash "$CHECK" --evidence-line "$ev" "$h" 2>&1 )"; rc=$?
  last="${out##*$'\n'}"
  cases=$((cases + 1))
  if [[ "$rc" -eq "$wrc" && "$last" == "$want" ]]; then
    pass "$label: rc=$wrc '$want'"
  else
    fail "$label: rc=$rc (want $wrc) last='$last' (want '$want') out='$out'"
  fi
}

# A1 pure archive, replay of 0419a90bf1's shape (plan R099 + three spec files R100).
ac_new a1; assert_fixture_dir "$D"; ac_demo_files; ac_commit base; ac_ev
ac_archive; ac_commit archive
ac_expect "A1 pure archive (0419a90bf1 shape)" "$(evl "$EV")" "$HEADSHA" 0 \
  "ARCHIVE_COMMIT_PURE=1 commit=$HEADSHA renames=4 rewrites=1"
A1_D="$D"; A1_EV="$EV"; A1_EVFULL="$EVFULL"; A1_EVSHORT="$EVSHORT"; A1_C="$HEADSHA"

# A1b a lone plan with no relative link: zero rewrites is still pure (must-pass).
ac_new a1b; assert_fixture_dir "$D"
printf '# Plan\nNo links here.\n' > "$D/knowledge-base/project/plans/2026-12-04-chore-demo-plan.md"
ac_commit base; ac_ev; ac_archive; ac_commit archive
ac_expect "A1b lone plan, no links" "$(evl "$EV")" "$HEADSHA" 0 \
  "ARCHIVE_COMMIT_PURE=1 commit=$HEADSHA renames=1 rewrites=0"

# A1c the depth-aware program inside a moved spec dir: a link that climbs out of
# the dir gains one ../, a link that stays inside it does not (must-pass).
ac_new a1c; assert_fixture_dir "$D"
mkdir -p "$D/knowledge-base/project/specs/feat-demo/sub"
printf 'Up [x](../../learnings/x.md), [o](../other/x.md) and [in](tasks.md)\n' > "$D/knowledge-base/project/specs/feat-demo/spec.md"
printf 'Sib [s](../spec.md) out [o](../../../x.md)\n' > "$D/knowledge-base/project/specs/feat-demo/sub/inner.md"
printf 'Stay [s](../spec.md)\n' > "$D/knowledge-base/project/specs/feat-demo/sub/keep.md"
ac_commit base; ac_ev; ac_archive; ac_commit archive
ac_expect "A1c depth-aware rewrite in a moved spec dir" "$(evl "$EV")" "$HEADSHA" 0 \
  "ARCHIVE_COMMIT_PURE=1 commit=$HEADSHA renames=3 rewrites=2"

# A2 A1 plus one added prose line in the archived plan.
ac_new a2; assert_fixture_dir "$D"; ac_demo_files; ac_commit base; ac_ev; ac_archive
for f in "$D"/knowledge-base/project/plans/archive/*-2026-12-04-chore-demo-plan.md; do
  assert_fixture_dir "$f"
  printf 'An added prose line.\n' >> "$f"
done
ac_commit archive
A2_D="$D"; A2_EV="$EV"; A2_C="$HEADSHA"
ac_expect "A2 added prose line" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=content-change"

# A3 A1 plus an unrelated KB file staged into the same commit.
ac_new a3; assert_fixture_dir "$D"; ac_demo_files; ac_commit base; ac_ev; ac_archive
printf 'unrelated\n' > "$D/knowledge-base/project/learnings/x.md"
ac_commit archive
ac_expect "A3 unrelated staged KB file" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=not-archive-path"

# A3b a stray file that sorts AFTER every pair in diff-tree order.
ac_new a3b; assert_fixture_dir "$D"; ac_demo_files; ac_commit base; ac_ev; ac_archive
mkdir -p "$D/plugins"; printf 'stray\n' > "$D/plugins/zz.md"
ac_commit archive
ac_expect "A3b stray file sorted after the pairs" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=not-archive-path"

# A4 two non-merge commits after the evidence head.
ac_new a4; assert_fixture_dir "$D"; ac_demo_files; ac_commit base; ac_ev; ac_archive; ac_commit archive
printf 'more\n' >> "$D/README.md"; ac_commit second
ac_expect "A4 two commits after the evidence head" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=- reason=not-one-commit"

# A5 archive commit, then a main-sync merge: the merge is "Not covered" exactly as
# the arm check treats it; purity is judged on the archive commit (CTO G4).
ac_new a5; assert_fixture_dir "$D"; ac_demo_files; ac_commit base; ac_ev
git -C "$D" checkout -qb side
printf 'from main\n' > "$D/side.txt"; ac_commit side
git -C "$D" checkout -q main
ac_archive; ac_commit archive; A5_C="$HEADSHA"
git -C "$D" merge -q --no-ff side -m sync
ac_expect "A5 archive then main-sync merge" "$(evl "$EV")" "$(git -C "$D" rev-parse HEAD)" 0 \
  "ARCHIVE_COMMIT_PURE=1 commit=$A5_C renames=4 rewrites=1"

# A5b two non-merge commits with a merge between them.
printf 'after the merge\n' >> "$D/README.md"; ac_commit after
ac_expect "A5b commit, merge, commit" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=- reason=not-one-commit"

# A6 a rename into archive/ whose stamp has no hyphen.
ac_new a6; assert_fixture_dir "$D"
printf '# Plan\n' > "$D/knowledge-base/project/plans/2026-12-04-chore-demo-plan.md"
ac_commit base; ac_ev
mkdir -p "$D/knowledge-base/project/plans/archive"
git -C "$D" mv "$FIXTURE_KBP/plans/2026-12-04-chore-demo-plan.md" \
  "$FIXTURE_KBP/plans/archive/20261204171612-2026-12-04-chore-demo-plan.md"
ac_commit archive
ac_expect "A6 stamp without a hyphen" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=not-archive-path"

# A6b two moves with two different stamps: archive-kb mints ONE stamp per run.
ac_new a6b; assert_fixture_dir "$D"
printf '# Plan\n' > "$D/knowledge-base/project/plans/2026-12-04-chore-demo-plan.md"
printf '# Brainstorm\n' > "$D/knowledge-base/project/plans/2026-12-04-demo-brainstorm.md"
ac_commit base; ac_ev
mkdir -p "$D/knowledge-base/project/plans/archive"
git -C "$D" mv "$FIXTURE_KBP/plans/2026-12-04-chore-demo-plan.md" \
  "$FIXTURE_KBP/plans/archive/20261204-171612-2026-12-04-chore-demo-plan.md"
git -C "$D" mv "$FIXTURE_KBP/plans/2026-12-04-demo-brainstorm.md" \
  "$FIXTURE_KBP/plans/archive/20261204-171613-2026-12-04-demo-brainstorm.md"
ac_commit archive
ac_expect "A6b two different stamps" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=not-archive-path"

# A7b a KB artifact deleted outright beside a real move: an unpaired D.
ac_new a7b; assert_fixture_dir "$D"; ac_demo_files
printf '# Other\n' > "$D/knowledge-base/project/plans/2026-12-04-other-plan.md"
ac_commit base; ac_ev; ac_archive
git -C "$D" rm -q "$FIXTURE_KBP/plans/2026-12-04-other-plan.md"
ac_commit archive
ac_expect "A7b unpaired deletion" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=not-rename"

# A7 a never-committed artifact archived: an unpaired A under <kind>/archive/<TS>-.
ac_new a7; assert_fixture_dir "$D"; ac_commit base; ac_ev
printf '# Plan\n' > "$D/knowledge-base/project/plans/2026-12-04-chore-demo-plan.md"
ac_archive; ac_commit archive
ac_expect "A7 never-committed artifact" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=not-rename"

# A8 a non-.md file renamed into archive with one changed byte.
ac_new a8; assert_fixture_dir "$D"; ac_demo_files
printf 'a\tb\n' > "$D/knowledge-base/project/specs/feat-demo/data.tsv"
ac_commit base; ac_ev; ac_archive
for f in "$D"/knowledge-base/project/specs/archive/*-feat-demo/data.tsv; do assert_fixture_dir "$f"; printf 'a\tc\n' > "$f"; done
ac_commit archive
ac_expect "A8 non-.md byte change" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=content-change"

# A8b a non-.md file changed by EXACTLY the link rewrite: archive-kb rewrites .md
# files only, so on a .txt that rewrite is a content change.
ac_new a8b; assert_fixture_dir "$D"
printf 'See [a](a.md).\n' > "$D/knowledge-base/project/plans/2026-12-04-demo-notes.txt"
ac_commit base; ac_ev; ac_archive
for f in "$D"/knowledge-base/project/plans/archive/*-2026-12-04-demo-notes.txt; do
  assert_fixture_dir "$f"
  printf 'See [a](../a.md).\n' > "$f"
done
ac_commit archive
ac_expect "A8b link rewrite on a non-.md file" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=content-change"

# A9 one link retargeted (](a.md) -> ](../b.md)), which is not archive-kb's rewrite.
ac_new a9; assert_fixture_dir "$D"
printf 'See [a](a.md).\n' > "$D/knowledge-base/project/plans/2026-12-04-chore-demo-plan.md"
ac_commit base; ac_ev; ac_archive
for f in "$D"/knowledge-base/project/plans/archive/*-2026-12-04-chore-demo-plan.md; do
  assert_fixture_dir "$f"
  printf 'See [a](../b.md).\n' > "$f"
done
ac_commit archive
ac_expect "A9 retargeted link" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=content-change"

# A10 usage and ancestry (rc 2).
D="$A1_D"; assert_fixture_dir "$D"
out="$( cd "$D" && bash "$CHECK" 2>&1 )"; rc=$?
cases=$((cases + 1))
if [[ "$rc" -eq 2 && "${out##*$'\n'}" == "ARCHIVE_COMMIT_PURE=0 commit=- reason=usage" ]]; then
  pass "A10 no args: rc=2 reason=usage"
else
  fail "A10 no args: rc=$rc out='$out'"
fi
out="$( cd "$D" && bash "$CHECK" "$A1_C" 2>&1 )"; rc=$?
cases=$((cases + 1))
if [[ "$rc" -eq 2 && "${out##*$'\n'}" == "ARCHIVE_COMMIT_PURE=0 commit=- reason=usage" ]]; then
  pass "A10 missing --evidence-line: rc=2 reason=usage"
else
  fail "A10 missing --evidence-line: rc=$rc out='$out'"
fi
# An unrelated root commit is never an ancestor of the PR head.
NR="$(git -C "$D" commit-tree "$A1_EVFULL^{tree}" -m unrelated)"
ac_expect "A10 evidence head not an ancestor" "$(evl "$NR")" "$A1_C" 2 \
  "ARCHIVE_COMMIT_PURE=0 commit=- reason=not-ancestor"
ac_expect "A10b unresolvable PR head" "$(evl "$A1_EV")" "0000000000000000000000000000000000000001" 2 \
  "ARCHIVE_COMMIT_PURE=0 commit=- reason=git-error"

# A11 evidence head == H: an empty range is never pure.
ac_expect "A11 empty range" "$(evl "$A1_EV")" "$A1_EVFULL" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=- reason=not-one-commit"

# A12 an empty commit after the evidence head: at least one pair is required.
ac_new a12; assert_fixture_dir "$D"; ac_commit base; ac_ev; ac_commit empty
ac_expect "A12 empty commit" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=no-archive"

# A13 an archived .sh whose mode flips 100644 -> 100755.
ac_new a13; assert_fixture_dir "$D"; ac_demo_files
printf 'echo hi\n' > "$D/knowledge-base/project/specs/feat-demo/run.sh"
ac_commit base; ac_ev; ac_archive
for f in "$D"/knowledge-base/project/specs/archive/*-feat-demo/run.sh; do
  assert_fixture_dir "$f"
  git -C "$D" update-index --chmod=+x "${f#"$D"/}"
done
git -C "$D" commit -qm archive; HEADSHA="$(git -C "$D" rev-parse HEAD)"
ac_expect "A13 exec bit flipped" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=mode"

# A14 an archive destination that is a symlink whose blob equals the source bytes.
ac_new a14; assert_fixture_dir "$D"
printf 'x' > "$D/knowledge-base/project/plans/2026-12-04-chore-demo-plan.md"
ac_commit base; ac_ev
blob="$(git -C "$D" rev-parse HEAD:$FIXTURE_KBP/plans/2026-12-04-chore-demo-plan.md)"
git -C "$D" rm -q "$FIXTURE_KBP/plans/2026-12-04-chore-demo-plan.md"
git -C "$D" update-index --add --cacheinfo \
  "120000,$blob,$FIXTURE_KBP/plans/archive/20261204-171612-2026-12-04-chore-demo-plan.md"
git -C "$D" commit -qm archive; HEADSHA="$(git -C "$D" rev-parse HEAD)"
ac_expect "A14 symlink destination" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=mode"

# A15 a submodule entry (160000) inside the archived spec dir.
ac_new a15; assert_fixture_dir "$D"; ac_demo_files; ac_commit base; ac_ev; ac_archive
for f in "$D"/knowledge-base/project/specs/archive/*-feat-demo; do
  assert_fixture_dir "$f"
  git -C "$D" update-index --add --cacheinfo "160000,$EVFULL,${f#"$D"/}/sub"
done
git -C "$D" commit -qm archive; HEADSHA="$(git -C "$D" rev-parse HEAD)"
ac_expect "A15 submodule entry" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=mode"

# A16 a moved spec file whose old path a workflow reads (CTO G8); A1's KB prose
# reference to the same path did not count.
ac_new a16; assert_fixture_dir "$D"; ac_demo_files
mkdir -p "$D/.github/workflows"
printf 'jobs:\n  x:\n    steps:\n      - run: cat %s/specs/feat-demo/tasks.md\n' "$FIXTURE_KBP" \
  > "$D/.github/workflows/x.yml"
ac_commit base; ac_ev; ac_archive; ac_commit archive
ac_expect "A16 old path read by a workflow" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=referenced-path"

# A16b only the moved DIRECTORY's prefix is read by code.
ac_new a16b; assert_fixture_dir "$D"; ac_demo_files
mkdir -p "$D/scripts"
printf 'ls %s/specs/feat-demo\n' "$FIXTURE_KBP" > "$D/scripts/read.sh"
ac_commit base; ac_ev; ac_archive; ac_commit archive
ac_expect "A16b moved dir prefix read by a script" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=referenced-path"

# A16c the same check run from a SUBDIRECTORY: `git grep` scopes a tree search to the
# cwd unless told otherwise, and the scripts/ hit is outside knowledge-base/.
out="$( cd "$D/knowledge-base" && bash "$CHECK" --evidence-line "$(evl "$EV")" "$HEADSHA" 2>&1 )"; rc=$?
cases=$((cases + 1))
if [[ "$rc" -eq 1 && "${out##*$'\n'}" == "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=referenced-path" ]]; then
  pass "A16c reference census from a subdirectory cwd: rc=1 reason=referenced-path"
else
  fail "A16c reference census from a subdirectory cwd: rc=$rc out='$out'"
fi

# A17 literal parity (CTO G7): each archive-kb perl program appears exactly once in
# archive-kb.sh and exactly once in the checker. A one-character drift in either
# copy (or a #13272 change to archive-kb.sh) fails here.
# shellcheck disable=SC2016  # perl source, single-quoted on purpose
PROG_LONE='s{(\]\()(?![a-zA-Z][a-zA-Z0-9+.-]*:|#|/|<|\)|\s)(?:\./)?}{$1../}g'
# shellcheck disable=SC2016
PROG_DEPTH='BEGIN{$d=shift} s{(\]\()((?:\.\./)+)}{(length($2)/3 > $d) ? "$1../$2" : "$1$2"}ge'
for pair in "lone:$PROG_LONE" "depth:$PROG_DEPTH"; do
  pname="${pair%%:*}"; prog="${pair#*:}"
  n_sut="$(grep -v '^[[:space:]]*#' "$SUT" | grep -cF -- "$prog")"; n_sut="${n_sut:-0}"
  n_chk="$(grep -v '^[[:space:]]*#' "$CHECK" | grep -cF -- "$prog")"; n_chk="${n_chk:-0}"
  cases=$((cases + 1))
  if [[ "$n_sut" == 1 && "$n_chk" == 1 ]]; then
    pass "A17 $pname program: one literal copy in archive-kb.sh and one in the checker"
  else
    fail "A17 $pname program: archive-kb.sh=$n_sut checker=$n_chk (want 1 and 1)"
  fi
done

# A18 an evidence line that would not pass the arm check (rc 2).
D="$A1_D"; assert_fixture_dir "$D"
ac_expect "A18 coverage=degraded" "$(evl "$A1_EV" degraded)" "$A1_C" 2 \
  "ARCHIVE_COMMIT_PURE=0 commit=- reason=bad-evidence"
ac_expect "A18 unresolved-P1-P2=1" "$(evl "$A1_EV" full 1)" "$A1_C" 2 \
  "ARCHIVE_COMMIT_PURE=0 commit=- reason=bad-evidence"
ac_expect "A18 coverage= field twice" "$(evl "$A1_EV"); coverage=degraded" "$A1_C" 2 \
  "ARCHIVE_COMMIT_PURE=0 commit=- reason=bad-evidence"
ac_expect "A18 unresolved-P1-P2= field twice" "$(evl "$A1_EV"); unresolved-P1-P2=2" "$A1_C" 2 \
  "ARCHIVE_COMMIT_PURE=0 commit=- reason=bad-evidence"
# A18b a CRLF comment body: the arm check's split keeps the CR and still passes, so the checker does too.
ac_expect "A18b evidence line ending in CR" "$(evl "$A1_EV")"$'\r' "$A1_C" 0 \
  "ARCHIVE_COMMIT_PURE=1 commit=$A1_C renames=4 rewrites=1"
# A18c a short head, even one that resolves to the reviewed commit: a short head can name a prefix-colliding
# commit (a shadowing ref, or the reviewed one absent locally), so only a full 40-hex head is read. Two guards hold
# this row: the 40-hex regex and the resolved-equals-typed check; reverting one alone leaves it green by design.
ac_expect "A18c short evidence head" "$(evl "$A1_EVSHORT")" "$A1_C" 2 \
  "ARCHIVE_COMMIT_PURE=0 commit=- reason=bad-evidence"
# A18e a branch named like the full head does not shadow it: a 40-hex name resolves to the object itself.
assert_fixture_dir "$A1_D"
git -C "$A1_D" branch -q "$A1_EV" "$A1_C" 2>/dev/null
ac_expect "A18e full head with a same-named branch" "$(evl "$A1_EV")" "$A1_C" 0 \
  "ARCHIVE_COMMIT_PURE=1 commit=$A1_C renames=4 rewrites=1"
git -C "$A1_D" branch -q -D "$A1_EV" 2>/dev/null
# A18f a local refs/replace entry must not substitute the archive commit's objects.
git -C "$A1_D" replace -f "$A1_C" "$A1_EV"
ac_expect "A18f refs/replace ignored" "$(evl "$A1_EV")" "$A1_C" 0 \
  "ARCHIVE_COMMIT_PURE=1 commit=$A1_C renames=4 rewrites=1"
git -C "$A1_D" replace -d "$A1_C" >/dev/null
# A18d a CR right after a final `unresolved-P1-P2=0`: the arm check's `([; ]|$)` refuses it, so the checker does too.
ac_expect "A18d CR after a final unresolved-P1-P2=0" "Review-Evidence: head=$A1_EV; coverage=full; unresolved-P1-P2=0"$'\r' "$A1_C" 2 \
  "ARCHIVE_COMMIT_PURE=0 commit=- reason=bad-evidence"

# A19 perl absent from PATH: the content gate cannot measure, so it refuses.
NOPERL="$ROOT/noperl-bin"
mkdir -p "$NOPERL"
ln -s "$(command -v git)" "$NOPERL/git"
out="$( cd "$A1_D" && PATH="$NOPERL" "$BASH" "$CHECK" --evidence-line "$(evl "$A1_EV")" "$A1_C" 2>&1 )"; rc=$?
cases=$((cases + 1))
if [[ "$rc" -eq 1 && "${out##*$'\n'}" == "ARCHIVE_COMMIT_PURE=0 commit=$A1_C reason=no-perl" ]]; then
  pass "A19 perl absent: rc=1 reason=no-perl"
else
  fail "A19 perl absent: rc=$rc out='$out'"
fi

# --help names every verdict token (the route's reader and the agent read it).
out="$( bash "$CHECK" --help 2>&1 )"; rc=$?
missing=""
for tok in not-one-commit not-archive-path not-rename mode content-change referenced-path \
           no-archive no-perl usage bad-evidence not-ancestor git-error; do
  grep -qF -- "$tok" <<<"$out" || missing="$missing $tok"
done
cases=$((cases + 1))
if [[ "$rc" -eq 0 && -z "$missing" ]]; then
  pass "--help: rc=0 and names every reason token"
else
  fail "--help: rc=$rc missing tokens:${missing:- none}"
fi

# A16d a moved LONE plan whose path a workflow reads (lone files are what archive-kb moves most).
ac_new a16d; assert_fixture_dir "$D"
printf '# Plan\n' > "$D/knowledge-base/project/plans/2026-12-04-chore-demo-plan.md"
mkdir -p "$D/.github/workflows"
printf 'run: cat %s/plans/2026-12-04-chore-demo-plan.md\n' "$FIXTURE_KBP" > "$D/.github/workflows/x.yml"
ac_commit base; ac_ev; ac_archive; ac_commit archive
ac_expect "A16d lone plan read by a workflow" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=referenced-path"

# A16e a script naming a SIBLING dir that shares the prefix (feat-demo-other) is not a read of feat-demo.
ac_new a16e; assert_fixture_dir "$D"; ac_demo_files
mkdir -p "$D/scripts"
printf 'cat %s/specs/feat-demo-other/a.json\n' "$FIXTURE_KBP" > "$D/scripts/read.sh"
ac_commit base; ac_ev; ac_archive; ac_commit archive
ac_expect "A16e sibling dir sharing the prefix" "$(evl "$EV")" "$HEADSHA" 0 \
  "ARCHIVE_COMMIT_PURE=1 commit=$HEADSHA renames=4 rewrites=1"

# A16f a project-relative read (no knowledge-base/project/ prefix) still names the <kind>/<name> tail.
ac_new a16f; assert_fixture_dir "$D"; ac_demo_files
mkdir -p "$D/scripts"
printf 'cd knowledge-base/project && cat plans/2026-12-04-chore-demo-plan.md\n' > "$D/scripts/read.sh"
ac_commit base; ac_ev; ac_archive; ac_commit archive
ac_expect "A16f project-relative read" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=referenced-path"

# A16i color.ui=always in the repo's own config (the fixture env sweep cannot remove it): coloured -l names must not
# empty the candidate set and pass a referenced move.
ac_new a16i; assert_fixture_dir "$D"
git -C "$D" config color.ui always
printf '# Plan\n' > "$D/knowledge-base/project/plans/2026-12-04-chore-demo-plan.md"
mkdir -p "$D/scripts"
printf 'cat %s/plans/2026-12-04-chore-demo-plan.md\n' "$FIXTURE_KBP" > "$D/scripts/read.sh"
ac_commit base; ac_ev; ac_archive; ac_commit archive
ac_expect "A16i color.ui=always still finds the read" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=referenced-path"

# A16g a moved name with ERE metacharacters (c++) is still found: the tail is regex-escaped.
ac_new a16g; assert_fixture_dir "$D"
printf '# Plan\n' > "$D/knowledge-base/project/plans/2026-12-04-c++-demo-plan.md"
mkdir -p "$D/scripts"
printf 'cat %s/plans/2026-12-04-c++-demo-plan.md\n' "$FIXTURE_KBP" > "$D/scripts/read.sh"
ac_commit base; ac_ev; ac_archive; ac_commit archive
ac_expect "A16g metacharacters in a moved name" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=referenced-path"

# A16h a path character before <kind>/ (oldplans/...) is not a read of plans/... (left boundary).
ac_new a16h; assert_fixture_dir "$D"; ac_demo_files
mkdir -p "$D/scripts"
printf 'cat oldplans/2026-12-04-chore-demo-plan.md\n' > "$D/scripts/read.sh"
ac_commit base; ac_ev; ac_archive; ac_commit archive
ac_expect "A16h left boundary: oldplans/ is not plans/" "$(evl "$EV")" "$HEADSHA" 0 \
  "ARCHIVE_COMMIT_PURE=1 commit=$HEADSHA renames=4 rewrites=1"

# A20 a moved file whose name carries a non-ASCII byte: the path-shape gate refuses it.
ac_new a20; assert_fixture_dir "$D"
printf '# P\n' > "$D/knowledge-base/project/plans/caf"$'\xc3\xa9'".md"
ac_commit base; ac_ev
mkdir -p "$D/knowledge-base/project/plans/archive"
git -C "$D" mv "$D/$FIXTURE_KBP/plans/caf"$'\xc3\xa9'".md" "$D/$FIXTURE_KBP/plans/archive/20261204-171612-caf"$'\xc3\xa9'".md"
git -C "$D" commit -qm archive; HEADSHA="$(git -C "$D" rev-parse HEAD)"
ac_expect "A20 non-ASCII byte in a moved path" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=not-archive-path"

# A21 an already-archived file moved again under a new stamp: never archive-kb's move.
ac_new a21; assert_fixture_dir "$D"
mkdir -p "$D/knowledge-base/project/plans/archive"
printf '# Old\n' > "$D/knowledge-base/project/plans/archive/20260101-000000-old.md"
ac_commit base; ac_ev
mkdir -p "$D/knowledge-base/project/plans/archive/20261204-171612-archive"
git -C "$D" mv "$FIXTURE_KBP/plans/archive/20260101-000000-old.md" \
  "$FIXTURE_KBP/plans/archive/20261204-171612-archive/20260101-000000-old.md"
git -C "$D" commit -qm archive; HEADSHA="$(git -C "$D" rev-parse HEAD)"
ac_expect "A21 re-archived archive file" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=not-archive-path"

# A21b a spec dir that holds its own archive/ subfolder is still archive-kb's move (only <kind>/archive/... is refused).
ac_new a21b; assert_fixture_dir "$D"
mkdir -p "$D/knowledge-base/project/specs/feat-demo/archive"
printf 'old\n' > "$D/knowledge-base/project/specs/feat-demo/archive/old.md"
printf 'spec\n' > "$D/knowledge-base/project/specs/feat-demo/spec.md"
ac_commit base; ac_ev; ac_archive; ac_commit archive
ac_expect "A21b spec dir with its own archive/ subfolder" "$(evl "$EV")" "$HEADSHA" 0 \
  "ARCHIVE_COMMIT_PURE=1 commit=$HEADSHA renames=2 rewrites=0"

# A22 a working-tree .gitmodules with ignore = all must not hide a gitlink from the census.
ac_new a22; assert_fixture_dir "$D"; ac_demo_files; ac_commit base; ac_ev; ac_archive
for f in "$D"/knowledge-base/project/specs/archive/*-feat-demo; do
  assert_fixture_dir "$f"
  git -C "$D" update-index --add --cacheinfo "160000,$EVFULL,${f#"$D"/}/sub"
  printf '[submodule "s"]\n\tpath = %s/sub\n\turl = ./x\n\tignore = all\n' "${f#"$D"/}" > "$D/.gitmodules"
done
git -C "$D" commit -qm archive; HEADSHA="$(git -C "$D" rev-parse HEAD)"
ac_expect "A22 gitlink under .gitmodules ignore=all" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=mode"
rm -f "$D/.gitmodules"

# A23 a partial spec-dir move: archive-kb.sh moves a directory whole, so a file left behind is not its move.
ac_new a23; assert_fixture_dir "$D"; ac_demo_files; ac_commit base; ac_ev
mkdir -p "$D/knowledge-base/project/specs/archive/20261204-000000-feat-demo"
git -C "$D" mv knowledge-base/project/specs/feat-demo/tasks.md knowledge-base/project/specs/archive/20261204-000000-feat-demo/tasks.md
ac_commit archive
ac_expect "A23 one file of a spec dir moved, the rest left" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=not-rename"

# A24 a tracked symlink outside the KB whose target names a moved plan: git grep never reads it.
ac_new a24; assert_fixture_dir "$D"; ac_demo_files; mkdir -p "$D/scripts"
ln -s ../knowledge-base/project/plans/2026-12-04-chore-demo-plan.md "$D/scripts/current-plan"
ac_commit base; ac_ev; ac_archive; ac_commit archive
ac_expect "A24 symlink naming a moved plan" "$(evl "$EV")" "$HEADSHA" 1 \
  "ARCHIVE_COMMIT_PURE=0 commit=$HEADSHA reason=referenced-path"
# A24b control: a symlink naming a sibling that only shares the prefix is not a hit.
ac_new a24b; assert_fixture_dir "$D"; ac_demo_files; mkdir -p "$D/scripts"
ln -s ../knowledge-base/project/plans/2026-12-04-chore-demo-plan.md-other "$D/scripts/current-plan"
ac_commit base; ac_ev; ac_archive; ac_commit archive
ac_expect "A24b symlink naming a prefix-sharing sibling" "$(evl "$EV")" "$HEADSHA" 0 \
  "ARCHIVE_COMMIT_PURE=1 commit=$HEADSHA renames=4 rewrites=1"

# R0-R10 the `## Evidence route after the archive commit` block of SKILL.md, run verbatim against a
# stub gh (real jq evaluates each --jq program over a JSON fixture). The block is the only reader of
# the checker's success line and the only writer of a carried-forward evidence comment.
SKILL_MD="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/SKILL.md"
PLUGIN_ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
REF_MD="$PLUGIN_ROOT_DIR/skills/review/references/review-evidence-comment.md"
ROUTE="$(awk '/^## Evidence route after the archive commit/{f=1} f&&/^```bash$/{g=1;next} g&&/^```$/{exit} g' "$SKILL_MD")"
ROUTE="${ROUTE//PR_NUMBER/7}"
ARMQ="$(sed -n "s/^EV=[$](gh pr view PR_NUMBER --json comments --jq '\(.*\)') [\\\\]\$/\1/p" "$REF_MD")"
ROUTEQ="$(sed -n "s/^q='\(.*\)'\$/\1/p" <<<"$ROUTE")"
STUB="$ROOT/ghstub"; mkdir -p "$STUB"; assert_fixture_dir "$STUB"
cat > "$STUB/gh" <<'STUBEOF'
#!/usr/bin/env bash
# Answers ONLY the route's own three calls, for PR 7; any other call is logged to $STUB_REFUSED and exits 64,
# and every route_run asserts that log is empty (a call to another PR, field or selector reds the row).
#   pr view 7 --json comments --jq "$STUB_Q"     -> jq -r over $STUB_JSON ($STUB_JSON2 from the 2nd read on,
#                                                   when set; the read numbered $STUB_FAIL_CNT fails)
#   pr view 7 --json headRefOid --jq .headRefOid -> jq -r over $STUB_JSON
#   pr comment 7 --body B                        -> B into $STUB_POSTED, rc $STUB_COMMENT_RC
refuse() { printf 'gh %s\n' "$*" >> "$STUB_REFUSED"; exit 64; }
if [[ $# == 7 && "$1 $2 $3 $4 $6" == "pr view 7 --json --jq" ]]; then
  [[ "${STUB_VIEW_RC:-0}" == 0 ]] || exit "$STUB_VIEW_RC"
  src="$STUB_JSON"
  case "$5" in
    comments)
      [[ "$7" == "$STUB_Q" ]] || refuse "$@"
      n=$(( $(cat "$STUB_CNT" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$STUB_CNT"
      [[ "$n" -ge 2 && -n "${STUB_JSON2:-}" ]] && src="$STUB_JSON2"
      [[ "$n" == "${STUB_FAIL_CNT:-0}" ]] && { echo "HTTP 502 stub" >&2; exit 1; } ;;
    headRefOid) [[ "$7" == .headRefOid ]] || refuse "$@" ;;
    *) refuse "$@" ;;
  esac
  jq -r "$7" "$src"
elif [[ $# == 5 && "$1 $2 $3 $4" == "pr comment 7 --body" ]]; then
  printf '%s' "$5" > "$STUB_POSTED"; exit "${STUB_COMMENT_RC:-0}"
else
  refuse "$@"
fi
STUBEOF
chmod +x "$STUB/gh"
mkjson() { # mkjson <authorAssociation> <evidence body> <head>
  jq -n --arg a "$1" --arg b "$2" --arg h "$3" \
    '{comments:[{authorAssociation:"OWNER",body:"LGTM"},{authorAssociation:$a,body:$b}],headRefOid:$h}'
}
# route_run <label> <dir> <json-file> <want-last-line> [VAR=value ...]: run the block; sets R_OUT.
route_run() {
  local label="$1" d="$2" json="$3" want="$4" last; shift 4
  assert_fixture_dir "$d"
  rm -f "$ROOT/posted" "$ROOT/cnt" "$ROOT/refused"
  R_OUT="$( cd "$d" && env CLAUDE_PLUGIN_ROOT="$PLUGIN_ROOT_DIR" PATH="$STUB:$PATH" STUB_JSON="$json" STUB_Q="$ROUTEQ" \
            STUB_POSTED="$ROOT/posted" STUB_CNT="$ROOT/cnt" STUB_REFUSED="$ROOT/refused" "$@" bash -c "$ROUTE" 2>&1 )"
  last="${R_OUT##*$'\n'}"
  cases=$((cases + 1))
  if [[ "$last" == "$want" && ! -e "$ROOT/refused" ]]; then pass "$label: '$want'"
  else fail "$label: last='$last' (want '$want') stub-refused='$(cat "$ROOT/refused" 2>/dev/null)' out='$R_OUT'"; fi
}
cases=$((cases + 1))
if [[ "$ROUTE" == *archive-commit-check.sh* && -n "$ARMQ" && -n "$ROUTEQ" ]]; then pass "R0 route block, its selector and the arm-check filter extracted"
else fail "R0 extraction: route=${#ROUTE} bytes, route selector=${#ROUTEQ} bytes, arm filter=${#ARMQ} bytes"; fi
# Re-assert at top level: the fixture scanner's guard window for the redirects below starts at route_run's head.
assert_fixture_dir "$ROOT"

mkjson OWNER "$(evl "$A1_EV")" "$A1_C" > "$ROOT/r1.json"
route_run "R1 pure archive posts" "$A1_D" "$ROOT/r1.json" "ARCHIVE_ROUTE posted head=$A1_C: re-run the arm check"
POSTED="$(cat "$ROOT/posted" 2>/dev/null)"
cases=$((cases + 1))
want1="Review-Evidence: head=$A1_C; archive-commit route; coverage=full; unresolved-P1-P2=0; carried-from=$A1_EV"
want2="ARCHIVE_COMMIT_PURE=1 commit=$A1_C renames=4 rewrites=1"
if [[ "$POSTED" == "$want1"$'\n'"$want2" ]]; then pass "R1 posted body: rebuilt evidence line plus the checker's line"
else fail "R1 posted body='$POSTED'"; fi
# The posted line must pass the arm check's own filter and name the archive commit.
got="$(jq --arg b "$POSTED" '.comments += [{authorAssociation:"OWNER",body:$b}]' "$ROOT/r1.json" | jq -r "$ARMQ")"
cases=$((cases + 1))
if [[ "$got" == "$A1_C" ]]; then pass "R1 the arm check's filter accepts the posted line: head=$got"
else fail "R1 arm-check filter over the posted line gave '$got' (want $A1_C)"; fi

mkjson CONTRIBUTOR "$(evl "$A1_EV")" "$A1_C" > "$ROOT/r2.json"
route_run "R2 evidence from a non-member is never carried" "$A1_D" "$ROOT/r2.json" \
  "ARCHIVE_ROUTE refused: ARCHIVE_COMMIT_PURE=0 commit=- reason=bad-evidence; run soleur:review"
cases=$((cases + 1))
if [[ ! -e "$ROOT/posted" ]]; then pass "R2 nothing posted"; else fail "R2 posted '$(cat "$ROOT/posted")'"; fi

# R2b CTO R7: a member's passing line followed by a newer failing re-review from a non-member is never revived.
jq --arg b "$(evl "$A1_EV" full 2)" '.comments += [{authorAssociation:"COLLABORATOR",body:$b}]' "$ROOT/r1.json" > "$ROOT/r2b.json"
route_run "R2b older member pass under a newer non-member fail" "$A1_D" "$ROOT/r2b.json" \
  "ARCHIVE_ROUTE refused: ARCHIVE_COMMIT_PURE=0 commit=- reason=bad-evidence; run soleur:review"
cases=$((cases + 1))
if [[ ! -e "$ROOT/posted" ]]; then pass "R2b nothing posted"; else fail "R2b posted '$(cat "$ROOT/posted")'"; fi

mkjson MEMBER "$(evl "$A1_EV")" "$A1_C" > "$ROOT/r2c.json"
# R2d selector parity (CTO R7): a newer lowercase, indented failing line is the latest comment for the arm check's
# filter too, so the route must refuse rather than fall back to the older passing line.
jq --arg b "  review-evidence: head=$A1_EV; coverage=full; unresolved-P1-P2=3" '.comments += [{authorAssociation:"OWNER",body:$b}]' "$ROOT/r1.json" > "$ROOT/r2d.json"
route_run "R2d newer lowercase indented failing line" "$A1_D" "$ROOT/r2d.json" \
  "ARCHIVE_ROUTE refused: ARCHIVE_COMMIT_PURE=0 commit=- reason=bad-evidence; run soleur:review"
got="$(jq -r "$ARMQ" "$ROOT/r2d.json")"
cases=$((cases + 1))
if [[ -z "$got" && ! -e "$ROOT/posted" ]]; then pass "R2d the arm check's filter also refuses it, and nothing posted"
else fail "R2d arm filter gave '$got', posted='$(cat "$ROOT/posted" 2>/dev/null)'"; fi

route_run "R2c evidence from a MEMBER is carried" "$A1_D" "$ROOT/r2c.json" "ARCHIVE_ROUTE posted head=$A1_C: re-run the arm check"

mkjson OWNER "$(evl "$A2_EV")" "$A2_C" > "$ROOT/r3.json"
route_run "R3 checker refusal" "$A2_D" "$ROOT/r3.json" \
  "ARCHIVE_ROUTE refused: ARCHIVE_COMMIT_PURE=0 commit=$A2_C reason=content-change; run soleur:review"

route_run "R4 post fails after a pass" "$A1_D" "$ROOT/r1.json" \
  "ARCHIVE_ROUTE post-failed: $want2; re-run the arm check first, and if it refuses, re-run this block" STUB_COMMENT_RC=1

route_run "R5 read fails" "$A1_D" "$ROOT/r1.json" \
  "ARCHIVE_ROUTE read-failed: re-run this block once; if it fails again, run soleur:review" STUB_VIEW_RC=1

jq --arg b "$(evl "$A1_EV" full 2)" '.comments += [{authorAssociation:"OWNER",body:$b}]' "$ROOT/r1.json" > "$ROOT/r6.json"
route_run "R6 a re-review lands during the check" "$A1_D" "$ROOT/r1.json" \
  "ARCHIVE_ROUTE refused: the latest evidence comment changed during the check; run soleur:review" STUB_JSON2="$ROOT/r6.json"
cases=$((cases + 1))
if [[ ! -e "$ROOT/posted" ]]; then pass "R6 nothing posted"; else fail "R6 posted '$(cat "$ROOT/posted")'"; fi

RW="; re-run with CLAUDE_PLUGIN_ROOT=<installed plugin root> in the same call, or run soleur:review"
route_run "R7 checker missing" "$A1_D" "$ROOT/r1.json" \
  "ARCHIVE_ROUTE refused: plugin root unset, relative, not a Soleur install or inside this checkout ($ROOT/nowhere/skills/archive-kb/scripts/archive-commit-check.sh)$RW" CLAUDE_PLUGIN_ROOT="$ROOT/nowhere"
cases=$((cases + 1))
if [[ ! -e "$ROOT/posted" ]]; then pass "R7 nothing posted"; else fail "R7 posted '$(cat "$ROOT/posted")'"; fi
# R9/R10 a complete plugin copy INSIDE the checkout, absolute or relative: the commit under check could have
# edited that copy, so the route never runs it (the same guard as settle-then-admin-merge.md).
PLUG="$A1_D/plug"; assert_fixture_dir "$PLUG"
mkdir -p "$PLUG/.claude-plugin" "$PLUG/skills/archive-kb/scripts"
cp "$PLUGIN_ROOT_DIR/.claude-plugin/plugin.json" "$PLUG/.claude-plugin/"
cp "$CHECK" "$PLUG/skills/archive-kb/scripts/"
route_run "R9 plugin root inside the checkout" "$A1_D" "$ROOT/r1.json" \
  "ARCHIVE_ROUTE refused: plugin root unset, relative, not a Soleur install or inside this checkout ($PLUG/skills/archive-kb/scripts/archive-commit-check.sh)$RW" CLAUDE_PLUGIN_ROOT="$PLUG"
# R10 is relative but resolves OUTSIDE the checkout to the real plugin, so only the `/*` clause refuses it.
RELROOT="$(realpath --relative-to="$A1_D" "$PLUGIN_ROOT_DIR")"
route_run "R10 relative plugin root" "$A1_D" "$ROOT/r1.json" \
  "ARCHIVE_ROUTE refused: plugin root unset, relative, not a Soleur install or inside this checkout ($RELROOT/skills/archive-kb/scripts/archive-commit-check.sh)$RW" CLAUDE_PLUGIN_ROOT="$RELROOT"
cases=$((cases + 1))
if [[ ! -e "$ROOT/posted" ]]; then pass "R9-R10 nothing posted"; else fail "R9-R10 posted '$(cat "$ROOT/posted")'"; fi
rm -rf "$PLUG"

# R8 the pre-post re-read fails: a failed read, not a changed comment (no review is owed).
route_run "R8 re-read fails" "$A1_D" "$ROOT/r1.json" \
  "ARCHIVE_ROUTE read-failed: re-run this block once; if it fails again, run soleur:review" STUB_FAIL_CNT=2
cases=$((cases + 1))
if [[ ! -e "$ROOT/posted" ]]; then pass "R8 nothing posted"; else fail "R8 posted '$(cat "$ROOT/posted")'"; fi

# Conservation first, then the floor. Both emitted by printf + exit 1 and never
# routed through the pass()/fail() they backstop (ADR-193) — a floor dispatched
# through the helper it protects is disarmed by the same one-line edit.
if [[ $((PASS + FAIL)) -ne "$cases" ]]; then
  printf '[FATAL] accounting conservation: %s + %s != %s\n' "$PASS" "$FAIL" "$cases" >&2
  exit 1
fi
MIN_ASSERTIONS=89
if [[ "$cases" -lt "$MIN_ASSERTIONS" ]]; then
  printf '[FATAL] anti-vacuity floor: only %s case(s) ran, floor is %s\n' "$cases" "$MIN_ASSERTIONS" >&2
  exit 1
fi

printf '%s passed, %s failed (%s cases)\n' "$PASS" "$FAIL" "$cases"
[[ "$FAIL" -eq 0 ]] || exit 1
