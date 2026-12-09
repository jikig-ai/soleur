#!/usr/bin/env bash
# Tests for apps/web-platform/scripts/rename-guard.sh.
#
# The guard exists because gitleaks evaluates its path allowlist against the
# rename DESTINATION and does not re-scan content against the SOURCE path, so
# `git mv server/secrets.ts <allowlisted>/x.md` launders a real secret past the
# scan (#3160).
#
# That laundering requires the SOURCE to be OUTSIDE the allowlist. When both
# source and destination are allowlisted — precisely what compound's archive-kb
# step does on every one-shot run, `git mv` -ing plans/specs into their own
# `archive/` subdirectory — the content was ALREADY unscanned before the rename.
# No new unscanned surface is created, so there is nothing to launder, and the
# guard firing there is a false positive by construction.
#
# The previously-filed remedy (pre-apply the `secret-scan-allow-rename` label,
# #5095) disarms the guard for the ENTIRE pull request, including a genuine
# outside->allowlist rename that happens to share the PR. The source-allowlist
# exemption is evaluated per rename pair and preserves the guard's real
# property. See #5095 / #5097.
#
# Fixtures are synthesized git repos under mktemp (cq-test-fixtures-synthesized-only)
# carrying the REAL .gitleaks.toml + parser, so the allowlist regexes under test
# are the ones that actually ship.
#
# Exit contract of the SUT: 0 no violation / override, 1 violation, 2 input error.

set -euo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SUT="$REPO_ROOT/apps/web-platform/scripts/rename-guard.sh"
PARSER_REL="apps/web-platform/scripts/parse-gitleaks-allowlists.mjs"

PASS=0
FAIL=0
TOTAL=0

pass() { echo "PASS: $1"; PASS=$((PASS + 1)); TOTAL=$((TOTAL + 1)); }
fail() {
  echo "FAIL: $1"
  echo "  detail: ${2:-}"
  FAIL=$((FAIL + 1))
  TOTAL=$((TOTAL + 1))
}

# Sourcing the library ARMS the git-location tripwire and supplies git_fixture_env.
# shellcheck source=/dev/null
source "$REPO_ROOT/plugins/soleur/test/lib/git-fixture-env.sh"

# The body below is the CANONICAL copy, asserted byte-for-byte against every other copy by
# plugins/soleur/test/fixture-dir-operand-assert.test.sh. Do not reword it in one file only. #7652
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

WORK="$(mktemp -d -t renameguard.XXXXXXXX)" || { echo "harness: mktemp -d failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
trap 'rm -rf "$WORK"' EXIT

[[ -f "$SUT" ]] || { echo "FAIL: TS-0 SUT missing at $SUT"; exit 1; }
[[ -f "$REPO_ROOT/$PARSER_REL" ]] || { echo "harness: parser missing" >&2; exit 2; }
[[ -f "$REPO_ROOT/.gitleaks.toml" ]] || { echo "harness: .gitleaks.toml missing" >&2; exit 2; }

# mk_repo <name> — a git repo carrying the real parser + gitleaks config.
# Echoes the repo path.
mk_repo() {
  local d="$WORK/$1"
  assert_fixture_dir "$d"
  mkdir -p "$d/apps/web-platform/scripts" || return 1
  git_fixture_env "$d" || return 1
  cp "$REPO_ROOT/$PARSER_REL" "$d/$PARSER_REL" || return 1
  cp "$REPO_ROOT/.gitleaks.toml" "$d/.gitleaks.toml" || return 1
  git -C "$d" init -q -b main || return 1
  git -C "$d" config user.email t@t.invalid || return 1
  git -C "$d" config user.name tester || return 1
  git -C "$d" add -A >/dev/null 2>&1 || return 1
  git -C "$d" commit -q -m "base" || return 1
  printf '%s' "$d"
}

# commit_rename <repo> <from> <to> — stage a rename as its own commit.
commit_rename() {
  local d="$1" from="$2" to="$3"
  mkdir -p "$d/$(dirname "$to")" || return 1
  git -C "$d" mv "$from" "$to" || return 1
  git -C "$d" commit -q -m "rename $from -> $to" || return 1
}

# seed_file <repo> <path> <content>
seed_file() {
  local d="$1" p="$2" c="$3"
  mkdir -p "$d/$(dirname "$p")" || return 1
  printf '%s\n' "$c" > "$d/$p" || return 1
  git -C "$d" add "$p" >/dev/null 2>&1 || return 1
  git -C "$d" commit -q -m "seed $p" || return 1
}

# run_guard <repo> <sut-path> [labels] — echoes "rc=<n>\n<output>"
run_guard() {
  local d="$1" sut="$2" labels="${3:-[]}"
  local base head out rc
  base="$(git -C "$d" rev-list --max-parents=0 HEAD)"
  head="$(git -C "$d" rev-parse HEAD)"
  set +e
  out="$(cd "$d" && BASE_SHA="$base" HEAD_SHA="$head" PR_LABELS="$labels" bash "$sut" 2>&1)"
  rc=$?
  set -e
  printf 'rc=%s\n%s\n' "$rc" "$out"
}

assert_guard() {
  local label="$1" want_rc="$2" dir="$3" sut="$4" labels="${5:-[]}"
  local combined rc body
  combined="$(run_guard "$dir" "$sut" "$labels")"
  rc="${combined%%$'\n'*}"; rc="${rc#rc=}"
  body="${combined#*$'\n'}"
  if [[ "$rc" == "$want_rc" ]]; then
    pass "$label"
  else
    fail "$label" "expected rc=$want_rc got rc=$rc; output: $(printf '%s' "$body" | head -4 | tr '\n' ' ')"
  fi
}

# ---------------------------------------------------------------------------
# TS-1 (matrix row 1): OUTSIDE -> allowlist, no override -> exit 1.
# The guard's real property must survive the exemption.
# ---------------------------------------------------------------------------
R1="$(mk_repo outside)" || { echo "harness: setup failed" >&2; exit 2; }
seed_file "$R1" "apps/web-platform/server/secrets.ts" "const token = 'synthetic';"
commit_rename "$R1" "apps/web-platform/server/secrets.ts" "knowledge-base/project/plans/laundered.md"
assert_guard "TS-1 outside->allowlist rename is a violation" 1 "$R1" "$SUT"

# ---------------------------------------------------------------------------
# TS-2 (matrix row 2): allowlist -> allowlist -> exit 0. The archive-kb shape.
# ---------------------------------------------------------------------------
R2="$(mk_repo archival)" || exit 2
seed_file "$R2" "knowledge-base/project/plans/2026-08-11-a-plan.md" "# a plan"
commit_rename "$R2" "knowledge-base/project/plans/2026-08-11-a-plan.md" \
  "knowledge-base/project/plans/archive/20260811-000000-2026-08-11-a-plan.md"
assert_guard "TS-2 allowlist->allowlist archival rename is exempt" 0 "$R2" "$SUT"

# ---------------------------------------------------------------------------
# TS-3: a MIXED PR — one archival rename AND one laundering rename — still
# fails. This is what pre-applying the label cannot do: the label suppresses the
# whole PR, the exemption is per rename pair.
# ---------------------------------------------------------------------------
R3="$(mk_repo mixed)" || exit 2
seed_file "$R3" "knowledge-base/project/plans/2026-08-11-b-plan.md" "# b plan"
commit_rename "$R3" "knowledge-base/project/plans/2026-08-11-b-plan.md" \
  "knowledge-base/project/plans/archive/20260811-000000-2026-08-11-b-plan.md"
seed_file "$R3" "apps/web-platform/server/creds.ts" "const k = 'synthetic';"
commit_rename "$R3" "apps/web-platform/server/creds.ts" "knowledge-base/project/plans/sneaky.md"
assert_guard "TS-3 mixed PR: archival exempt but laundering still fails" 1 "$R3" "$SUT"

# ---------------------------------------------------------------------------
# TS-4: the label override still works on a genuine violation.
# ---------------------------------------------------------------------------
assert_guard "TS-4 label override still suppresses a real violation" 0 "$R1" "$SUT" '["secret-scan-allow-rename"]'

# ---------------------------------------------------------------------------
# TS-5: a PR with no renames at all -> exit 0.
# ---------------------------------------------------------------------------
R5="$(mk_repo norenames)" || exit 2
seed_file "$R5" "docs/readme.md" "hello"
assert_guard "TS-5 no renames is a clean pass" 0 "$R5" "$SUT"

# ---------------------------------------------------------------------------
# TS-6 (matrix row 5): parser failure -> exit 2, fail-closed, unchanged.
# ---------------------------------------------------------------------------
R6="$(mk_repo brokenparser)" || exit 2
seed_file "$R6" "knowledge-base/project/plans/2026-08-11-c-plan.md" "# c"
commit_rename "$R6" "knowledge-base/project/plans/2026-08-11-c-plan.md" \
  "knowledge-base/project/plans/archive/20260811-000000-c.md"
printf 'process.exit(3);\n' > "$R6/$PARSER_REL"
assert_guard "TS-6 parser failure still exits 2 (fail-closed preserved)" 2 "$R6" "$SUT"

# ---------------------------------------------------------------------------
# TS-7 (R-A): a rename PLUS a content edit in the same commit drops below git's
# default similarity threshold, so git reports D+A rather than R and the pair
# never reaches the chokepoint. One extra line defeated the whole guard.
# ---------------------------------------------------------------------------
R7="$(mk_repo subthreshold)" || exit 2
seed_file "$R7" "apps/web-platform/server/creds2.ts" "$(for i in $(seq 1 40); do echo "const k$i = 'synthetic$i';"; done)"
mkdir -p "$R7/knowledge-base/project/plans"
git -C "$R7" mv apps/web-platform/server/creds2.ts knowledge-base/project/plans/laundered2.md
# A REALISTIC edit-while-moving: enough to fall below git's ~50% default, well
# above the 5% floor the guard now sets. A total rewrite (similarity ~0) is
# genuinely D+A rather than a rename and is a documented residual limit.
# 40 original lines + 60 added ~= 40% similarity: BELOW git's ~50% default
# (so the unguarded form misses it) and well ABOVE the 5% floor the guard
# now sets. That band is exactly what MB-3 proves is load-bearing.
for i in $(seq 1 200); do echo "added filler content line number $i here" >> "$R7/knowledge-base/project/plans/laundered2.md"; done
git -C "$R7" add -A >/dev/null 2>&1
git -C "$R7" commit -q -m "move and edit"
assert_guard "TS-7 rename+edit below similarity threshold is still a violation" 1 "$R7" "$SUT"

# ---------------------------------------------------------------------------
# TS-8 (G7): git quotes non-ASCII paths under core.quotePath=true, so the
# trailing quote defeats every `$`-anchored allowlist regex and the target reads
# as un-allowlisted -> exempt.
# ---------------------------------------------------------------------------
R8="$(mk_repo nonascii)" || exit 2
seed_file "$R8" "apps/web-platform/server/creds3.ts" "const b = 'synthetic';"
commit_rename "$R8" "apps/web-platform/server/creds3.ts" "knowledge-base/project/plans/café.md"
assert_guard "TS-8 non-ASCII destination is still a violation (quotePath)" 1 "$R8" "$SUT"

# ---------------------------------------------------------------------------
# TS-9 (G3): `git log --name-status` prints NO diff for merge commits by
# default, so a rename introduced during conflict resolution is invisible.
# ---------------------------------------------------------------------------
R9="$(mk_repo evilmerge)" || exit 2
seed_file "$R9" "apps/web-platform/server/creds4.ts" "const c = 'synthetic';"
git -C "$R9" checkout -q -b side
seed_file "$R9" "docs/side.md" "side"
git -C "$R9" checkout -q main
seed_file "$R9" "docs/mainline.md" "mainline"
git -C "$R9" merge -q --no-ff side -m "merge side" >/dev/null 2>&1
mkdir -p "$R9/knowledge-base/project/plans"
git -C "$R9" mv apps/web-platform/server/creds4.ts knowledge-base/project/plans/viamerge.md
git -C "$R9" commit -q --amend --no-edit
assert_guard "TS-9 rename inside a merge commit is still a violation" 1 "$R9" "$SUT"

# ---------------------------------------------------------------------------
# TS-10 (G8 — THE P1): the source is allowlisted for SOME rules only. gitleaks
# still scans it under every other rule, so moving it to a GLOBALLY allowlisted
# path converts scanned content into unscanned content. Laundering does not
# require source-outside; it requires scope(dest) NOT subset-of scope(source).
# ---------------------------------------------------------------------------
R10="$(mk_repo perrule)" || exit 2
seed_file "$R10" "knowledge-base/project/learnings/2026-01-01-x.md" "a learning"
commit_rename "$R10" "knowledge-base/project/learnings/2026-01-01-x.md" "knowledge-base/plans/x.md"
assert_guard "TS-10 per-rule-allowlisted source -> globally allowlisted dest is a violation" 1 "$R10" "$SUT"

# ---------------------------------------------------------------------------
# TS-11 (R-C): an allowlist parser that succeeds but returns an EMPTY array
# currently disarms the whole gate and exits 0. Absence of an allowlist must be
# fail-closed, not a clean pass.
# ---------------------------------------------------------------------------
R11="$(mk_repo emptyallow)" || exit 2
seed_file "$R11" "apps/web-platform/server/creds5.ts" "const d = 'synthetic';"
commit_rename "$R11" "apps/web-platform/server/creds5.ts" "knowledge-base/project/plans/empty.md"
printf 'console.log("[]");\n' > "$R11/$PARSER_REL"
assert_guard "TS-11 empty allowlist fails closed (exit 2), never a clean pass" 2 "$R11" "$SUT"

# ---------------------------------------------------------------------------
# TS-12 (r1): the Rename-Allowed-By trailer override had NO fixture at all —
# 12 lines including the log-injection strip were deletable at full green.
# ---------------------------------------------------------------------------
R12="$(mk_repo trailer)" || exit 2
seed_file "$R12" "apps/web-platform/server/creds6.ts" "const e = 'synthetic';"
mkdir -p "$R12/knowledge-base/project/plans"
git -C "$R12" mv apps/web-platform/server/creds6.ts knowledge-base/project/plans/trailered.md
git -C "$R12" commit -q -m "move it

Rename-Allowed-By: Tester"
assert_guard "TS-12 Rename-Allowed-By trailer suppresses a real violation" 0 "$R12" "$SUT"

# ---------------------------------------------------------------------------
# D7-remainder rows (CTO G1): the capture of `git log --name-status` is FAIL-CLOSED (a git failure is exit 2, never
# "no renames in PR"), a path git C-quotes (tab, `"`, backslash, control, newline: leading `"`) is refused with exit 2
# (the quoted form defeats every `$`-anchored allowlist regex, so it would read as un-allowlisted), and the
# allowlist matching runs under LC_ALL=C so a name holding an invalid UTF-8 byte cannot slip past `grep -P`.
# ---------------------------------------------------------------------------
# guard_rc <repo> <base> <head> [locale] — sets G_RC / G_OUT. A locale is EXPORTED to the guard process (the
# fixtures below must hold under whatever locale the CI runner or an operator shell carries).
guard_rc() {
  local d="$1" base="$2" head="$3" loc="${4:-}"
  assert_fixture_dir "$d"
  local lcenv=()
  [[ -n "$loc" ]] && lcenv=(LC_ALL="$loc")
  set +e
  G_OUT="$(cd "$d" && env "${lcenv[@]}" BASE_SHA="$base" HEAD_SHA="$head" PR_LABELS='[]' bash "$SUT" 2>&1)"
  G_RC=$?
  set -e
}
ROWS_D7=0
d7_expect() { # label want-rc
  ROWS_D7=$((ROWS_D7 + 1))
  if [[ "$G_RC" == "$2" ]]; then pass "$1"; else fail "$1" "expected rc=$2 got rc=$G_RC; output: $(printf '%s' "$G_OUT" | head -4 | tr '\n' ' ')"; fi
}

# (a) a bad BASE_SHA makes `git log` fail: exit 2, not "no renames in PR; nothing to guard" at exit 0.
guard_rc "$R1" "0000000000000000000000000000000000000001" "$(git -C "$R1" rev-parse HEAD)"
d7_expect "TS-13a a failing git log exits 2 (never 'no renames')" 2

# (b) a C-quoted name in the SOURCE or the TARGET, separately -> exit 2 (refused, cause named).
mk_quoted_case() { # <name> <source-rel> <target-rel>
  local d
  d="$(mk_repo "$1")" || { echo "harness: setup failed" >&2; exit 2; }
  seed_file "$d" "$2" "const q = 'synthetic';"
  commit_rename "$d" "$2" "$3"
  printf '%s' "$d"
}
TAB="$(printf '\t')"
RB1="$(mk_quoted_case quotesrctab "apps/web-platform/server/a${TAB}b.ts" "knowledge-base/project/plans/plain-target.md")"
guard_rc "$RB1" "$(git -C "$RB1" rev-list --max-parents=0 HEAD)" "$(git -C "$RB1" rev-parse HEAD)"
d7_expect "TS-13b1 a tab in the SOURCE name exits 2" 2
RB2="$(mk_quoted_case quotetgttab "apps/web-platform/server/plain-source.ts" "knowledge-base/project/plans/a${TAB}b.md")"
guard_rc "$RB2" "$(git -C "$RB2" rev-list --max-parents=0 HEAD)" "$(git -C "$RB2" rev-parse HEAD)"
d7_expect "TS-13b2 a tab in the TARGET name exits 2" 2
RB3="$(mk_quoted_case quotesrcdq 'apps/web-platform/server/a"b.ts' "knowledge-base/project/plans/plain-target2.md")"
guard_rc "$RB3" "$(git -C "$RB3" rev-list --max-parents=0 HEAD)" "$(git -C "$RB3" rev-parse HEAD)"
d7_expect "TS-13b3 a double quote in the SOURCE name exits 2" 2
RB4="$(mk_quoted_case quotetgtdq "apps/web-platform/server/plain-source2.ts" 'knowledge-base/project/plans/a"b.md')"
guard_rc "$RB4" "$(git -C "$RB4" rev-list --max-parents=0 HEAD)" "$(git -C "$RB4" rev-parse HEAD)"
d7_expect "TS-13b4 a double quote in the TARGET name exits 2" 2

# (c) a \xff laundering rename into knowledge-base/plans/, run under an exported UTF-8 locale. Under a UTF-8 locale
# `grep -qP '^knowledge-base/plans/.*\.md$'` cannot match a name with an invalid UTF-8 byte, so the target read as
# un-allowlisted and the laundering rename passed. LC_ALL=C on every `grep -P` closes it; removing it reddens this row.
UTF8_LOC=""
for cand in C.utf8 C.UTF-8 en_US.utf8 en_US.UTF-8; do
  if grep -qix -- "$cand" < <(locale -a 2>/dev/null); then UTF8_LOC="$cand"; break; fi
done
if [[ -z "$UTF8_LOC" ]]; then
  fail "TS-13c needs a UTF-8 locale on the host" "none of C.utf8/en_US.utf8 is installed; the \\xff row would be vacuous"
else
  BADNAME="bad$(printf '\377').md"
  RC1="$(mk_repo xffloc)" || exit 2
  seed_file "$RC1" "apps/web-platform/server/creds-xff.ts" "const x = 'synthetic';"
  mkdir -p "$RC1/knowledge-base/plans"
  git -C "$RC1" mv apps/web-platform/server/creds-xff.ts "knowledge-base/plans/$BADNAME"
  git -C "$RC1" commit -q -m "launder through an invalid-UTF-8 name"
  guard_rc "$RC1" "$(git -C "$RC1" rev-list --max-parents=0 HEAD)" "$(git -C "$RC1" rev-parse HEAD)" "$UTF8_LOC"
  d7_expect "TS-13c a \\xff laundering rename is flagged under $UTF8_LOC" 1
fi

# (d) a rename in the SECOND commit of a range (the first commit is a plain add) is still seen.
RD="$(mk_repo secondcommit)" || exit 2
seed_file "$RD" "apps/web-platform/server/creds-d.ts" "const d = 'synthetic';"
seed_file "$RD" "docs/unrelated-d.md" "unrelated"
commit_rename "$RD" "apps/web-platform/server/creds-d.ts" "knowledge-base/project/plans/second.md"
guard_rc "$RD" "$(git -C "$RD" rev-list --max-parents=0 HEAD)" "$(git -C "$RD" rev-parse HEAD)"
d7_expect "TS-13d a rename in a later commit of the range is a violation" 1

# (e) a COPY (status C) into an allowlisted path is seen: the source is edited in the same commit so git reports C.
RE="$(mk_repo copyrow)" || exit 2
seed_file "$RE" "apps/web-platform/server/creds-e.ts" "$(for i in $(seq 1 30); do echo "const e$i = 'synthetic$i';"; done)"
mkdir -p "$RE/knowledge-base/project/plans"
cp "$RE/apps/web-platform/server/creds-e.ts" "$RE/knowledge-base/project/plans/copied.md"
echo "// edited" >> "$RE/apps/web-platform/server/creds-e.ts"
git -C "$RE" add -A >/dev/null 2>&1
git -C "$RE" commit -q -m "copy into the allowlist and edit the source"
if ! grep -q '^C' < <(git -C "$RE" log --diff-filter=RC --find-copies=5% --name-status --pretty=format: -1); then
  fail "TS-13e fixture sanity" "git did not report a C row for the copy fixture"
fi
guard_rc "$RE" "$(git -C "$RE" rev-list --max-parents=0 HEAD)" "$(git -C "$RE" rev-parse HEAD)"
d7_expect "TS-13e a copy into an allowlisted path is a violation" 1

# ---------------------------------------------------------------------------
# Sync-merge rows (#8348). A PR branch that syncs `main` by MERGE carries a merge commit whose FIRST-parent diff is
# everything main changed since the fork. Scanned with --diff-merges=first-parent, main's own renames and copies read
# as the PR's, so the guard blamed the PR for main's history. The guard now scans every merge with
# --diff-merges=remerge (the merge's tree against git's own re-merge of its parents): only what the merge itself
# introduced is listed, so an evil merge still fires (TS-9, TS-17), and the guard exits 2 when it cannot compute
# that diff exactly (TS-19a..d). BASE_SHA is main's tip, the merge's second parent, as GitHub sends `base.sha`.
# ---------------------------------------------------------------------------
# sync_rc <sut> <repo> <base> <head> [VAR=value ...] — sets G_RC / G_OUT; the extra pairs go to the guard's env.
sync_rc() {
  local sut="$1" d="$2" base="$3" head="$4"
  shift 4
  assert_fixture_dir "$d"
  set +e
  G_OUT="$(cd "$d" && env "$@" BASE_SHA="$base" HEAD_SHA="$head" PR_LABELS='[]' bash "$sut" 2>&1)"
  G_RC=$?
  set -e
}
ROWS_SYNC=0
# sync_expect <label> <want-rc> [must-contain] [must-not-contain] — judges the last sync_rc. The substrings pin the
# REASON, so an exit 2 from some unrelated failure cannot pass a fail-closed row.
sync_expect() {
  local label="$1" want="$2" has="${3:-}" hasnt="${4:-}" why=""
  ROWS_SYNC=$((ROWS_SYNC + 1))
  [[ "$G_RC" == "$want" ]] || why="expected rc=$want got rc=$G_RC"
  if [[ -z "$why" && -n "$has" ]] && ! grep -qF -- "$has" <<<"$G_OUT"; then why="output lacks '$has'"; fi
  if [[ -z "$why" && -n "$hasnt" ]] && grep -qF -- "$hasnt" <<<"$G_OUT"; then why="output names '$hasnt'"; fi
  if [[ -z "$why" ]]; then pass "$label"; else fail "$label" "$why; output: $(printf '%s' "$G_OUT" | head -4 | tr '\n' ' ')"; fi
}
# fork_pr <repo> — branch `pr` off main's current tip and commit one unrelated file on it; leaves `pr` checked out.
fork_pr() {
  local d="$1"
  git -C "$d" checkout -q -b pr || return 1
  seed_file "$d" "docs/pr-own-$(basename "$d").md" "a PR change" || return 1
}
# sync_main <repo> — on `pr`, merge `main` (a clean sync merge).
sync_main() {
  local d="$1"
  git -C "$d" checkout -q pr || return 1
  git -C "$d" merge -q --no-ff --no-edit main >/dev/null 2>&1 || return 1
}

# TS-14: main renames an OUTSIDE file into an allowlisted path in its OWN commit (a violation had the PR made it); the
# PR syncs main by merge. That rename is main's history, reachable from BASE_SHA, so the PR must not answer for it.
R14="$(mk_repo syncrename)" || exit 2
seed_file "$R14" "apps/web-platform/server/creds-14.ts" "const s = 'synthetic';"
fork_pr "$R14"
git -C "$R14" checkout -q main
commit_rename "$R14" "apps/web-platform/server/creds-14.ts" "knowledge-base/project/plans/main-moved-14.md"
sync_main "$R14"
sync_rc "$SUT" "$R14" "$(git -C "$R14" rev-parse main)" "$(git -C "$R14" rev-parse pr)"
sync_expect "TS-14 a sync merge bringing main's own rename into an allowlisted path exits 0" 0

# TS-15: the real #8348 replay (secret-scan run 47772648758). Its head commit is on no remote ref (the PR branch is
# deleted and actions/checkout fetches branches and tags only), so the objects are absent from every CI checkout:
# the row prints SKIP there and is NOT counted toward EXPECTED_MIN. TS-16 carries the regression protection.
REPLAY_BASE="c6cdcd7e5429124fbbde7b93489d6ad8c603bec2"
REPLAY_HEAD="b6e1f412a3c88347380336c1a378acb7ec182113"
if git -C "$REPO_ROOT" cat-file -e "${REPLAY_BASE}^{commit}" 2>/dev/null \
   && git -C "$REPO_ROOT" cat-file -e "${REPLAY_HEAD}^{commit}" 2>/dev/null; then
  sync_rc "$SUT" "$REPO_ROOT" "$REPLAY_BASE" "$REPLAY_HEAD"
  ROWS_SYNC=$((ROWS_SYNC - 1)) # uncounted: sync_expect adds it back, so MIN_SYNC_ROWS never depends on it
  sync_expect "TS-15 the b6e1f412a3 replay (#8348) exits 0" 0
else
  echo "SKIP: TS-15 the b6e1f412a3 replay objects are absent here (absent in every CI checkout); not counted"
fi

# TS-16 (synthetic replay shape): main edits a file the PR also edited AND adds an allowlisted file >= 5% similar to
# it, so the sync merge's first-parent diff shows a C pair (source modified, destination added) into the allowlist.
R16="$(mk_repo synccopy)" || exit 2
seed_file "$R16" "apps/web-platform/server/shared-16.ts" "$(for i in $(seq 1 40); do echo "const v$i = 'synthetic$i';"; done)"
git -C "$R16" checkout -q -b pr
sed -i '1s/.*/const v1 = "pr edit";/' "$R16/apps/web-platform/server/shared-16.ts"
git -C "$R16" commit -q -am "pr edits the shared file"
git -C "$R16" checkout -q main
sed -i '40s/.*/const v40 = "main edit";/' "$R16/apps/web-platform/server/shared-16.ts"
mkdir -p "$R16/knowledge-base/project/plans"
head -30 "$R16/apps/web-platform/server/shared-16.ts" > "$R16/knowledge-base/project/plans/main-copy-16.md"
git -C "$R16" add -A >/dev/null 2>&1
git -C "$R16" commit -q -m "main edits the shared file and adds a similar allowlisted file"
sync_main "$R16"
if ! grep -q '^C' < <(git -C "$R16" log --diff-merges=first-parent --diff-filter=RC --find-renames=5% --find-copies=5% \
     --name-status --pretty=format: -1 pr); then
  fail "TS-16 fixture sanity" "the sync merge's first-parent diff shows no C pair, so the row would not reproduce #8348"
fi
sync_rc "$SUT" "$R16" "$(git -C "$R16" rev-parse main)" "$(git -C "$R16" rev-parse pr)"
sync_expect "TS-16 a sync merge whose first-parent diff shows main's copy into the allowlist exits 0" 0

# TS-17: an evil merge that ALSO brings main's rename. The merge's own resolution renames a secret into the allowlist:
# that rename is reported, and main's rename (base history) is not.
R17="$(mk_repo evilsync)" || exit 2
seed_file "$R17" "apps/web-platform/server/creds-17m.ts" "const m = 'synthetic';"
seed_file "$R17" "apps/web-platform/server/creds-17p.ts" "const p = 'synthetic';"
fork_pr "$R17"
git -C "$R17" checkout -q main
commit_rename "$R17" "apps/web-platform/server/creds-17m.ts" "knowledge-base/project/plans/main-moved-17.md"
sync_main "$R17"
mkdir -p "$R17/knowledge-base/project/plans"
git -C "$R17" mv apps/web-platform/server/creds-17p.ts knowledge-base/project/plans/evil-17.md
git -C "$R17" commit -q --amend --no-edit
sync_rc "$SUT" "$R17" "$(git -C "$R17" rev-parse main)" "$(git -C "$R17" rev-parse pr)"
sync_expect "TS-17 an evil sync merge's own rename is a violation, and main's rename is not blamed" 1 \
  "knowledge-base/project/plans/evil-17.md" "main-moved-17.md"

# TS-18 (must-PASS non-canonical input): the sync merge CONFLICTS and is resolved by taking main's side verbatim; main
# also carries a would-be-violation rename. The resolution introduces nothing of its own.
R18="$(mk_repo syncconflict)" || exit 2
seed_file "$R18" "docs/conflict-18.md" "base line"
seed_file "$R18" "apps/web-platform/server/creds-18.ts" "const c = 'synthetic';"
git -C "$R18" checkout -q -b pr
printf 'pr line\n' > "$R18/docs/conflict-18.md"
git -C "$R18" commit -q -am "pr side"
git -C "$R18" checkout -q main
printf 'main line\n' > "$R18/docs/conflict-18.md"
git -C "$R18" commit -q -am "main side"
commit_rename "$R18" "apps/web-platform/server/creds-18.ts" "knowledge-base/project/plans/main-moved-18.md"
git -C "$R18" checkout -q pr
git -C "$R18" config rerere.enabled false # an operator's global rerere must not pre-resolve the conflict
if git -C "$R18" merge -q --no-ff --no-edit main >/dev/null 2>&1; then
  fail "TS-18 fixture sanity" "the sync merge did not conflict"
fi
git -C "$R18" checkout -q --theirs docs/conflict-18.md
git -C "$R18" add docs/conflict-18.md
git -C "$R18" commit -q --no-edit >/dev/null 2>&1
sync_rc "$SUT" "$R18" "$(git -C "$R18" rev-parse main)" "$(git -C "$R18" rev-parse pr)"
sync_expect "TS-18 a conflicted sync merge resolved to main's side verbatim exits 0" 0

# TS-20 (#13709 review): the case the old first-parent comment was written for (a88b146b29 / #7438). A sync merge
# CONFLICTS on a secret-bearing file and the resolution `git mv`s it into the allowlist: reported under remerge.
R20="$(mk_repo conflictmv)" || exit 2
seed_file "$R20" "apps/web-platform/server/creds-20.ts" "$(printf 'const a = 1;\nconst c = "synthetic";\n')"
git -C "$R20" checkout -q -b pr
printf 'const a = 2;\nconst c = "synthetic";\n' > "$R20/apps/web-platform/server/creds-20.ts"
git -C "$R20" commit -q -am "pr side"
git -C "$R20" checkout -q main
printf 'const a = 3;\nconst c = "synthetic";\n' > "$R20/apps/web-platform/server/creds-20.ts"
git -C "$R20" commit -q -am "main side"
git -C "$R20" checkout -q pr
git -C "$R20" config rerere.enabled false
if git -C "$R20" merge -q --no-ff --no-edit main >/dev/null 2>&1; then
  fail "TS-20 fixture sanity" "the sync merge did not conflict"
fi
git -C "$R20" checkout -q --theirs apps/web-platform/server/creds-20.ts
git -C "$R20" add apps/web-platform/server/creds-20.ts
mkdir -p "$R20/knowledge-base/project/plans"
git -C "$R20" mv apps/web-platform/server/creds-20.ts knowledge-base/project/plans/evil-20.md
git -C "$R20" commit -q --no-edit >/dev/null 2>&1
sync_rc "$SUT" "$R20" "$(git -C "$R20" rev-parse main)" "$(git -C "$R20" rev-parse pr)"
sync_expect "TS-20 a conflicted sync merge whose resolution renames into the allowlist is a violation" 1 \
  "knowledge-base/project/plans/evil-20.md"

# TS-21 (#13709 review): a rename split across two commits (delete, then add the same bytes under an allowlisted path)
# is a D and an A per commit; the net-diff scan pairs it, as the squash that lands it would.
R21="$(mk_repo splitmv)" || exit 2
seed_file "$R21" "apps/web-platform/server/creds-21.ts" "$(for i in $(seq 1 20); do echo "const v$i = 'synthetic$i';"; done)"
git -C "$R21" checkout -q -b pr
cp "$R21/apps/web-platform/server/creds-21.ts" "$WORK/creds-21.keep"
git -C "$R21" rm -q apps/web-platform/server/creds-21.ts
git -C "$R21" commit -q -m "pr deletes the file"
mkdir -p "$R21/knowledge-base/project/plans"
cp "$WORK/creds-21.keep" "$R21/knowledge-base/project/plans/evil-21.md"
git -C "$R21" add -A >/dev/null 2>&1
git -C "$R21" commit -q -m "pr adds its bytes under an allowlisted path"
sync_rc "$SUT" "$R21" "$(git -C "$R21" rev-parse main)" "$(git -C "$R21" rev-parse pr)"
sync_expect "TS-21 a rename split across two commits is a violation (net-diff scan)" 1 \
  "knowledge-base/project/plans/evil-21.md"

# TS-22: a merge of an unrelated history has no merge base, so remerge cannot re-merge it: exit 2, never a pass.
R22="$(mk_repo unrelated)" || exit 2
seed_file "$R22" "docs/a-22.md" "a"
git -C "$R22" checkout -q -b pr
git -C "$R22" checkout -q --orphan other
git -C "$R22" rm -rq --cached . >/dev/null 2>&1
printf 'b\n' > "$R22/b-22.md"
git -C "$R22" add b-22.md
git -C "$R22" commit -q -m "unrelated root"
git -C "$R22" checkout -q -f pr
git -C "$R22" merge -q --no-edit --allow-unrelated-histories other >/dev/null 2>&1 \
  || fail "TS-22 fixture sanity" "the unrelated merge failed"
sync_rc "$SUT" "$R22" "$(git -C "$R22" rev-parse main)" "$(git -C "$R22" rev-parse pr)"
sync_expect "TS-22 a merge with no merge base exits 2" 2 "no merge base"

# TS-23: an evil sync merge's rename that a LATER commit removes. The net diff no longer shows it, but the secret sat in
# an allowlisted path in history; only the per-merge remerge scan sees it (MB-9b pins that).
R23="$(mk_repo transient)" || exit 2
seed_file "$R23" "apps/web-platform/server/creds-23.ts" "const p = 'synthetic';"
fork_pr "$R23"
git -C "$R23" checkout -q main
seed_file "$R23" "docs/main-23.md" "main moves on"
sync_main "$R23"
mkdir -p "$R23/knowledge-base/project/plans"
git -C "$R23" mv apps/web-platform/server/creds-23.ts knowledge-base/project/plans/evil-23.md
git -C "$R23" commit -q --amend --no-edit
git -C "$R23" rm -q knowledge-base/project/plans/evil-23.md
git -C "$R23" commit -q -m "pr removes the moved file"
sync_rc "$SUT" "$R23" "$(git -C "$R23" rev-parse main)" "$(git -C "$R23" rev-parse pr)"
sync_expect "TS-23 an evil sync merge's rename removed by a later commit is still a violation" 1 \
  "knowledge-base/project/plans/evil-23.md"

# TS-24 (#13709 fix round 1, CTO ruling H3): the 5% floor can pair two UNRELATED files that share only a license
# header. That false positive is a violation like any other, and the override label or trailer clears it.
R24="$(mk_repo falsepair)" || exit 2
hdr24="// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Example Project Authors. All rights reserved.
// Licensed under the Apache License, Version 2.0 (see LICENSE).
"
seed_file "$R24" "apps/web-platform/server/util-24.ts" \
  "$hdr24$(for i in $(seq 1 20); do printf '\nexport const handler%s = () => compute(%s);' "$i" "$i"; done)"
git -C "$R24" rm -q apps/web-platform/server/util-24.ts
mkdir -p "$R24/knowledge-base/project/plans"
printf '%s%s\n' "$hdr24" "$(for i in $(seq 1 20); do printf '\nMeeting note %s: discussed the roadmap item number %s.' "$i" "$i"; done)" \
  > "$R24/knowledge-base/project/plans/notes-24.md"
git -C "$R24" add -A >/dev/null 2>&1
git -C "$R24" commit -q -m "replace a util with unrelated notes"
# Captured first, never `git diff | grep -q` (#9217): grep -q exits at the first match and a SIGPIPE'd git reads as a
# miss under pipefail. The capture keeps git's own status, so a failed diff is a named failure, not "no pair".
if ! ns24=$(git -C "$R24" diff --name-status -M HEAD~1 HEAD); then
  fail "TS-24 fixture sanity" "git diff --name-status -M HEAD~1 HEAD failed in the fixture"
elif grep -q '^R' <<<"$ns24"; then
  fail "TS-24 fixture sanity" "the two files pair at git's default threshold, so they are not a 5%-only false positive"
fi
sync_rc "$SUT" "$R24" "$(git -C "$R24" rev-list --max-parents=0 HEAD)" "$(git -C "$R24" rev-parse HEAD)"
sync_expect "TS-24a two unrelated files paired at the 5% floor are a violation" 1 \
  "apps/web-platform/server/util-24.ts -> knowledge-base/project/plans/notes-24.md"
assert_guard "TS-24b the override label clears the false-positive pair" 0 "$R24" "$SUT" '["secret-scan-allow-rename"]'
git -C "$R24" commit -q --allow-empty -m "acknowledge the false pair" -m "Rename-Allowed-By: tester"
assert_guard "TS-24c the Rename-Allowed-By trailer clears the false-positive pair" 0 "$R24" "$SUT"

# TS-25: both rename-detection calls share ONE time budget (420 s; the second gets what the first left), and a timeout,
# an exhausted budget, or git saying it skipped detection exits 2, never 0, naming a next step. R5 has no renames, so an
# unbounded or unchecked call would read as a clean pass. A `timeout` shim stands in for a slow scan (exit 124 on the
# named git subcommand). It REFUSES (exit 64, logged) unless it is given `-k 10 <n>` with <n> within 20 s below the
# expected budget (RG_BUDGET, default 420), so a bound of 0 (GNU: no limit) or a per-call 600 cannot pass. RG_SLOW_LOG
# makes the log call take that many seconds before running. A `git` shim prints git's own skipped-detection warnings.
SHIM25="$WORK/shim25"
assert_fixture_dir "$SHIM25"
mkdir -p "$SHIM25"
REAL_TIMEOUT="$(command -v timeout)"
TO_REFUSED="$SHIM25/timeout-refused.log"
cat > "$SHIM25/timeout" <<SHIM
#!/usr/bin/env bash
want="\${RG_BUDGET:-420}"
if [[ "\${1:-}" != -k || "\${2:-}" != 10 || ! "\${3:-}" =~ ^[0-9]+\$ ]] || (( \$3 > want || \$3 < want - 20 || \$3 < 1 )); then
  echo "refused: \$*" >> "$TO_REFUSED"; exit 64
fi
for a in "\$@"; do case "\$a" in log|diff)
  [[ "\$a" == "\${RG_TIMEOUT_ON:-}" ]] && exit 124
  [[ "\$a" == log && -n "\${RG_SLOW_LOG:-}" ]] && sleep "\$RG_SLOW_LOG"
  break ;; esac; done
exec "$REAL_TIMEOUT" "\$@"
SHIM
cat > "$SHIM25/git" <<SHIM
#!/usr/bin/env bash
if [[ -n "\${RG_WARN:-}" && " \$* " == *" log "* && " \$* " == *" --diff-filter=RC "* ]]; then
  case "\$RG_WARN" in
    copies) echo "warning: only found copies from modified paths due to too many files." >&2 ;;
    *) echo "warning: exhaustive rename detection was skipped due to too many files." >&2 ;;
  esac
fi
exec "$(command -v git)" "\$@"
SHIM
chmod +x "$SHIM25/timeout" "$SHIM25/git"
: > "$TO_REFUSED"
R5_BASE="$(git -C "$R5" rev-list --max-parents=0 HEAD)"
R5_HEAD="$(git -C "$R5" rev-parse HEAD)"
sync_rc "$SUT" "$R5" "$R5_BASE" "$R5_HEAD" PATH="$SHIM25:$PATH" RG_TIMEOUT_ON=log
sync_expect "TS-25a the per-commit rename scan timing out exits 2 and names the next step" 2 \
  "::error::rename-guard: git log $R5_BASE..$R5_HEAD timed out after " "no renames in PR"
sync_expect "TS-25a' the timeout line names the shared budget and a next step" 2 \
  "(both scans share a 420s budget); cannot tell whether the PR renames anything. Next step: re-run the job"
sync_rc "$SUT" "$R5" "$R5_BASE" "$R5_HEAD" PATH="$SHIM25:$PATH" RG_TIMEOUT_ON=diff
sync_expect "TS-25b the net-diff rename scan timing out exits 2" 2 \
  "::error::rename-guard: git diff $R5_BASE...$R5_HEAD timed out after " "no renames in PR"
sync_rc "$SUT" "$R5" "$R5_BASE" "$R5_HEAD" PATH="$SHIM25:$PATH" RG_WARN=1
sync_expect "TS-25c git's 'rename detection was skipped' warning exits 2" 2 \
  "git skipped part of rename detection" "no renames in PR"
sync_rc "$SUT" "$R5" "$R5_BASE" "$R5_HEAD" PATH="$SHIM25:$PATH" RG_WARN=copies
sync_expect "TS-25e git's 'only found copies from modified paths' warning exits 2" 2 \
  "git skipped part of rename detection" "no renames in PR"
# TS-25f: the budget is SHARED. With it shortened to 3 s and the log call taking 4 s, the diff call has no time left:
# exit 2 with the named out-of-budget error (a per-call bound would give the diff its own 3 s and pass).
sync_rc "$SUT" "$R5" "$R5_BASE" "$R5_HEAD" PATH="$SHIM25:$PATH" RENAME_SCAN_BUDGET_S=3 RG_BUDGET=3 RG_SLOW_LOG=4
sync_expect "TS-25f the second scan gets only what the first left: out of budget exits 2, named" 2 \
  "::error::rename-guard: git diff $R5_BASE...$R5_HEAD: the 3s rename-scan budget ran out before it could start" "no renames in PR"
if [[ ! -s "$TO_REFUSED" ]]; then pass "TS-25d every scan call got the shared budget's bound (-k 10, <= 420 s and > 0)"
else fail "TS-25d the timeout shim refused a bound" "$(head -3 "$TO_REFUSED" | tr '\n' ' ')"; fi

# TS-19a: remerge-diff needs git >= 2.36. A git that cannot do it must not be trusted to have scanned the merges.
FAKEGIT_DIR="$WORK/fakegit"
assert_fixture_dir "$FAKEGIT_DIR"
mkdir -p "$FAKEGIT_DIR"
REAL_GIT="$(command -v git)"
cat > "$FAKEGIT_DIR/git" <<EOF
#!/usr/bin/env bash
case "\${1:-}" in version|--version) echo "git version 2.35.8"; exit 0 ;; esac
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$FAKEGIT_DIR/git"
sync_rc "$SUT" "$R5" "$(git -C "$R5" rev-list --max-parents=0 HEAD)" "$(git -C "$R5" rev-parse HEAD)" \
  PATH="$FAKEGIT_DIR:$PATH"
sync_expect "TS-19a git 2.35 (no remerge-diff) exits 2" 2 "git >= 2.36"

# TS-19b: an octopus merge in range. remerge-diff does not cover more than two parents.
R19B="$(mk_repo octopus)" || exit 2
git -C "$R19B" checkout -q -b side-a
seed_file "$R19B" "docs/a.md" "a"
git -C "$R19B" checkout -q main
git -C "$R19B" checkout -q -b side-b
seed_file "$R19B" "docs/b.md" "b"
git -C "$R19B" checkout -q main
seed_file "$R19B" "docs/m.md" "m"
git -C "$R19B" merge -q --no-ff --no-edit side-a side-b >/dev/null 2>&1
sync_rc "$SUT" "$R19B" "$(git -C "$R19B" rev-list --max-parents=0 HEAD)" "$(git -C "$R19B" rev-parse HEAD)"
sync_expect "TS-19b an octopus merge in range exits 2" 2 "octopus"

# shallow_clone <src> <dst> <depth> [extra-ref] — a SHALLOW clone of `pr`, plus <extra-ref> at depth 1. In a shallow
# repo the boundary commit is grafted: git log treats it as a root, so a merge there shows NO merge diff at all.
shallow_clone() {
  local src="$1" dst="$2" depth="$3" extra="${4:-}"
  assert_fixture_dir "$dst"
  (
    git_fixture_env "$dst" || exit 1
    git clone -q --depth="$depth" --branch pr "file://$src" "$dst" >/dev/null 2>&1 || exit 1
    if [[ -n "$extra" ]]; then git -C "$dst" fetch -q --no-tags --depth=1 origin "$extra" >/dev/null 2>&1 || exit 1; fi
  )
}

# TS-19c: the sync merge sits at the shallow boundary, so its PR-side parent object is missing. The merge carries an
# evil rename, which a grafted (parentless) merge hides: the guard must refuse, not pass.
R19C="$(mk_repo shallowsrc)" || exit 2
seed_file "$R19C" "apps/web-platform/server/creds-19c.ts" "const g = 'synthetic';"
fork_pr "$R19C"
git -C "$R19C" checkout -q main
seed_file "$R19C" "docs/main-19c.md" "main"
sync_main "$R19C"
mkdir -p "$R19C/knowledge-base/project/plans"
git -C "$R19C" mv apps/web-platform/server/creds-19c.ts knowledge-base/project/plans/evil-19c.md
git -C "$R19C" commit -q --amend --no-edit
seed_file "$R19C" "docs/after-19c.md" "after"
S19C="$WORK/shallow19c"
shallow_clone "$R19C" "$S19C" 2 main || { echo "harness: shallow clone failed" >&2; exit 2; }
if git -C "$S19C" cat-file -e "$(git -C "$R19C" rev-parse pr~1^1)^{commit}" 2>/dev/null; then
  fail "TS-19c fixture sanity" "the merge's PR-side parent is present in the shallow clone"
fi
sync_rc "$SUT" "$S19C" "$(git -C "$S19C" rev-parse FETCH_HEAD)" "$(git -C "$S19C" rev-parse HEAD)"
# The message names the missing parent's SHA (batch-check prints `<sha> missing`, so the SHA is the first field).
sync_expect "TS-19c a merge whose parent object is missing (shallow) exits 2, naming the parent" 2 \
  "parent $(git -C "$R19C" rev-parse pr~1^1) is missing"

# TS-19d: two merges in range, and only the OLDER one (the second the guard reaches, newest first) has a missing
# parent. The newer merge is whole (both parents and their merge base present), so a check that stops at the first
# merge passes the range. Shape: Xb = sync merge (boundary, PR-side parent absent) -> P1 -> {P2, Q} -> Xa = merge(P2, Q).
R19D="$(mk_repo shallowtwo)" || exit 2
fork_pr "$R19D"
git -C "$R19D" checkout -q main
seed_file "$R19D" "docs/main-19d.md" "m1"
sync_main "$R19D"
seed_file "$R19D" "docs/pr-19d-1.md" "p1"
git -C "$R19D" checkout -q -b q
seed_file "$R19D" "docs/q-19d.md" "q"
git -C "$R19D" checkout -q pr
seed_file "$R19D" "docs/pr-19d-2.md" "p2"
git -C "$R19D" merge -q --no-ff --no-edit q >/dev/null 2>&1
S19D="$WORK/shallow19d"
shallow_clone "$R19D" "$S19D" 4 main || { echo "harness: shallow clone failed" >&2; exit 2; }
if git -C "$S19D" cat-file -e "$(git -C "$R19D" rev-parse pr~2~1^1)^{commit}" 2>/dev/null; then
  fail "TS-19d fixture sanity" "the older merge's PR-side parent is present in the shallow clone"
fi
if ! git -C "$S19D" merge-base "$(git -C "$R19D" rev-parse pr^1)" "$(git -C "$R19D" rev-parse pr^2)" >/dev/null 2>&1; then
  fail "TS-19d fixture sanity" "the newer merge is not whole in the shallow clone, so the row does not isolate the second merge"
fi
sync_rc "$SUT" "$S19D" "$(git -C "$S19D" rev-parse FETCH_HEAD)" "$(git -C "$S19D" rev-parse HEAD)"
sync_expect "TS-19d two merges, only the second has a missing parent: exits 2" 2 "missing"

# ---------------------------------------------------------------------------
# MB — mutation battery. Each mutant is proven landed with `diff -q` against a
# PRISTINE BACKUP, never against HEAD.
# ---------------------------------------------------------------------------
PRISTINE="$WORK/pristine-rename-guard.sh"
cp "$SUT" "$PRISTINE" || { echo "harness: cp failed" >&2; exit 2; }

mb_delete() {
  local label="$1" marker="$2" dir="$3" want_rc="$4"
  local mutant="$WORK/mutant-$marker.sh"
  cp "$PRISTINE" "$mutant" || { fail "$label" "cp failed"; return; }
  grep -v "# MUT:${marker}\b" "$mutant" > "$mutant.new" 2>/dev/null || true
  mv "$mutant.new" "$mutant"
  if diff -q "$PRISTINE" "$mutant" >/dev/null 2>&1; then
    fail "$label" "marker '$marker' matched nothing"
    return
  fi
  # POSITIVE CONTROL (H-2): a mutant destroyed by the deletion (0 bytes, syntax
  # error) also "changes the verdict", so a landing check alone cannot tell a
  # load-bearing branch from a wrecked program. Require the mutant to still BE
  # the guard: it must run and still emit its own banner on an unrelated fixture.
  local ctl
  ctl="$(cd "$R5" && BASE_SHA="$(git -C "$R5" rev-list --max-parents=0 HEAD)" \
        HEAD_SHA="$(git -C "$R5" rev-parse HEAD)" PR_LABELS='[]' bash "$mutant" 2>&1)"
  if ! grep -qF 'rename-guard:' <<<"$ctl"; then
    fail "$label" "mutant is not a working program (no banner on the no-rename control): $(printf '%s' "$ctl" | head -2 | tr '\n' ' ')"
    return
  fi
  assert_guard "$label" "$want_rc" "$dir" "$mutant"
}

# MB-1 (matrix row 3): delete the source-allowlist check -> TS-2 reverts to a
# violation, proving the exemption is load-bearing rather than decorative.
mb_delete "MB-1 deleting the scope-subset exemption reverts TS-2 to a violation" scopesubset "$R2" 1
# MB-3 (r5): narrowing the rename matcher to exact-R100 must redden TS-7.
mb_delete "MB-3 deleting the low-similarity rename flag reverts TS-7" renamethresh "$R7" 0
# MB-4 (r1): the trailer override block was entirely unfixtured.
mb_delete "MB-4 deleting the trailer override reverts TS-12 to a violation" trailer "$R12" 1
# MB-6 (G1 f): deleting the C-quoted-name refusal reverts the TS-13b2 target-tab row to a silent pass.
mb_delete "MB-6 deleting the quoted-name refusal reverts TS-13b2 to a pass" quotecheck "$RB2" 0
# MB-7 (G1): deleting the LC_ALL=C guard on the allowlist matcher reverts TS-13c to a pass under a UTF-8 locale.
if [[ -n "$UTF8_LOC" ]]; then
  MUT7="$WORK/mutant-lcall.sh"
  cp "$PRISTINE" "$MUT7" || { echo "harness: cp failed" >&2; exit 2; }
  sed -i 's/LC_ALL=C grep -qP/grep -qP/' "$MUT7"
  if diff -q "$PRISTINE" "$MUT7" >/dev/null 2>&1; then
    fail "MB-7 mutation" "the LC_ALL=C removal did not land"
  else
    SUT_SAVE="$SUT"; SUT="$MUT7"
    guard_rc "$RC1" "$(git -C "$RC1" rev-list --max-parents=0 HEAD)" "$(git -C "$RC1" rev-parse HEAD)" "$UTF8_LOC"
    SUT="$SUT_SAVE"
    d7_expect "MB-7 without LC_ALL=C the \\xff laundering rename passes (TS-13c turns red)" 0
  fi
fi
# MB-5 (G8): deleting the scope-subset check reverts TS-10 to a pass.


# ---------------------------------------------------------------------------
# MB-2 (matrix row 4): SOURCE and TARGET resolved against DIFFERENT sets.
#
# The dangerous direction is a source set WIDER than the target set: every
# source then reads as "already allowlisted", so a genuine laundering rename is
# exempted and the guard fails OPEN. Injecting that divergence must flip TS-1
# from a violation (1) to a clean pass (0) — which is exactly the regression the
# shared-resolver design prevents. A mutant that changes the verdict on the
# security case is the proof that source and target must share one assembly.
# ---------------------------------------------------------------------------
MUT2="$WORK/mutant-widesource.sh"
cp "$PRISTINE" "$MUT2" || { echo "harness: cp failed" >&2; exit 2; }
python3 - "$MUT2" <<'PYEOF'
import sys, pathlib
p = pathlib.Path(sys.argv[1]); s = p.read_text()
needle = '  src_res="$(matched_allow_res "${source}")"'
assert needle in s, "MB-2 anchor drifted"
# Give the SOURCE a set that matches EVERYTHING: the subset test then always
# holds and every rename is exempt — the two-assemblies fail-open.
s = s.replace(needle, '  src_res="$(printf \'%s\\n\' "${ALLOW_RES[@]}")"', 1)
p.write_text(s)
PYEOF
if diff -q "$PRISTINE" "$MUT2" >/dev/null 2>&1; then
  fail "MB-2 wide-source mutation" "mutation did not land"
else
  assert_guard "MB-2 a source set matching EVERYTHING fails the guard open on TS-1" 0 "$R1" "$MUT2"
fi

# ---------------------------------------------------------------------------
# MB-5: revert the scope-subset test to the OLD boolean ("is the source
# allowlisted at ALL?"). That is the exact defect this guard shipped with, so
# TS-10 must flip from a violation back to a clean pass. A DELETION cannot prove
# this — deleting the exemption makes the guard stricter, not weaker.
# ---------------------------------------------------------------------------
MUT5="$WORK/mutant-oldboolean.sh"
cp "$PRISTINE" "$MUT5" || { echo "harness: cp failed" >&2; exit 2; }
python3 - "$MUT5" <<'PYEOF'
import sys, pathlib
p = pathlib.Path(sys.argv[1]); s = p.read_text()
needle = '  subset=1'
assert needle in s, "MB-5 anchor drifted"
i = s.index(needle)
j = s.index('  matched_re=', i)
s = s[:i] + '  if [[ -n "${src_res}" ]]; then\n    continue\n  fi\n\n' + s[j:]
p.write_text(s)
PYEOF
if diff -q "$PRISTINE" "$MUT5" >/dev/null 2>&1; then
  fail "MB-5 old-boolean mutation" "mutation did not land"
else
  assert_guard "MB-5 reverting to the old boolean re-opens TS-10 (the shipped defect)" 0 "$R10" "$MUT5"
fi

# ---------------------------------------------------------------------------
# MB-8 / MB-9 (#8348, Guard 1 mutation rows 1-2): the merge-diff mode is load-bearing in BOTH directions.
# first-parent re-blames the PR for main's history (TS-14, TS-16 turn red); off hides an evil merge (TS-9, TS-17).
# ---------------------------------------------------------------------------
# mb_sync <label> <want-rc> <mutant> <repo> <base> <head>
mb_sync() {
  sync_rc "$3" "$4" "$5" "$6"
  if [[ "$G_RC" == "$2" ]]; then pass "$1"; else fail "$1" "expected rc=$2 got rc=$G_RC; output: $(printf '%s' "$G_OUT" | head -4 | tr '\n' ' ')"; fi
}
for mode in first-parent off; do
  MUTM="$WORK/mutant-diffmerges-$mode.sh"
  sed "s/--diff-merges=remerge \\\\\$/--diff-merges=$mode \\\\/" "$PRISTINE" > "$MUTM" || { echo "harness: sed failed" >&2; exit 2; }
  if diff -q "$PRISTINE" "$MUTM" >/dev/null 2>&1; then
    fail "MB-diffmerges-$mode mutation" "the --diff-merges=remerge substitution did not land"
    continue
  fi
  if [[ "$mode" == first-parent ]]; then
    mb_sync "MB-8a first-parent re-blames the PR for main's rename (TS-14 turns red)" 1 "$MUTM" \
      "$R14" "$(git -C "$R14" rev-parse main)" "$(git -C "$R14" rev-parse pr)"
    mb_sync "MB-8b first-parent re-blames the PR for main's copy (TS-16 turns red)" 1 "$MUTM" \
      "$R16" "$(git -C "$R16" rev-parse main)" "$(git -C "$R16" rev-parse pr)"
  else
    mb_sync "MB-9a off hides the rename inside a merge (TS-9 turns red)" 0 "$MUTM" \
      "$R9" "$(git -C "$R9" rev-list --max-parents=0 HEAD)" "$(git -C "$R9" rev-parse HEAD)"
    # TS-23, not TS-17: since the #13709 net-diff scan, a merge rename that survives to the head is caught twice, so
    # only a rename a later commit removes still depends on the merge-diff mode.
    mb_sync "MB-9b off hides an evil sync merge's transient rename (TS-23 turns red)" 0 "$MUTM" \
      "$R23" "$(git -C "$R23" rev-parse main)" "$(git -C "$R23" rev-parse pr)"
  fi
done

# ---------------------------------------------------------------------------
# Anti-vacuity floor on this harness's own dispatch. 28 = 16 + 12 (#8348: TS-14, TS-16, TS-17, TS-18,
# TS-19a-d, MB-8a/b, MB-9a/b), + 4 of the #13709 review (TS-20..TS-23) = 32, + 6 of the #13709 fix round (TS-24a-c,
# TS-25a-c) = 38, + 4 of the #13709 panel round (TS-25a', TS-25d, TS-25e, TS-25f) = 42. TS-15 is not counted: its
# objects are absent from every CI checkout.
# ---------------------------------------------------------------------------
EXPECTED_MIN=42
if [[ "$TOTAL" -lt "$EXPECTED_MIN" ]]; then
  echo "FAIL: harness dispatched only $TOTAL assertions (expected >= $EXPECTED_MIN) — vacuous run" >&2
  exit 1
fi

MIN_D7_ROWS=9
if [ "$ROWS_D7" -lt "$MIN_D7_ROWS" ]; then
  echo "FAIL: only $ROWS_D7 D7-remainder rows ran (expected >= $MIN_D7_ROWS) — vacuous run" >&2
  exit 1
fi

# TS-15 is excluded: its objects are absent from every CI checkout (it prints SKIP there).
MIN_SYNC_ROWS=19
if [ "$ROWS_SYNC" -lt "$MIN_SYNC_ROWS" ]; then
  echo "FAIL: only $ROWS_SYNC sync-merge rows ran (expected >= $MIN_SYNC_ROWS) — vacuous run" >&2
  exit 1
fi

echo
echo "rename-guard: $PASS passed, $FAIL failed, $TOTAL total"
[[ "$FAIL" -eq 0 ]] || exit 1
