#!/usr/bin/env bash
# Self-test for the `kb-archive` member step of the `guards-ruleset` required umbrella (#13123; ADR-032
# addendum 2026-11-29).
#
# WHAT THIS PROVES. scripts/ci-kb-archive-gate.sh is RUN (never grepped) over synthesized git repositories with a
# stubbed `gh` on a private PATH prefix: no network, no credential, no real PR. Groups:
#   A  census rows, each run through the CI script AND the real hook (.claude/hooks/ship-kb-archive-gate.sh) over the
#      same commit: the two must agree (deny iff exit 1) and each must give the expected verdict for the expected reason
#   A2 rows where the CI step is stricter than the hook by ruling (gitlink, `origin/main` tag), plus decoy heads
#   B  event arms    C  fail-closed arms    D  label arms    E  output hygiene
#   F  workflow wiring, from a PyYAML parse, with one mutated copy per pinned property
#   G  the two documentary indirection shapes the hook cannot see
#   H  script mutants, one targeted probe per Guard Contract matrix row (Guard 1 rows 1 to 13)
#
# Needs bash >= 4.4, git, jq, python3 + PyYAML. SC2046/SC2086 are off file-wide: the env helpers print fixed
# `KEY=value` words (hex, digits, a queue ref) and the word split is how they hand assignments to `env`.
# SC2319 is off too: `[ … ]; verdict $?` hands a condition's status on, which is the intent.
# shellcheck disable=SC2046,SC2086,SC2319
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/ci-kb-archive-gate.sh"
HOOK="$ROOT/.claude/hooks/ship-kb-archive-gate.sh"
PARKED="$ROOT/scripts/ci-parked-hold.sh"
WORKFLOW="$ROOT/.github/workflows/ci.yml"
ORIG_PATH="$PATH"

for v in GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR GIT_PREFIX; do unset "$v"; done
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

# Byte-equal copy of the canonical assert_fixture_dir in
# plugins/soleur/test/test-helpers.sh; pinned by
# fixture-dir-operand-assert.test.sh. Do not reword it in one file only. #7652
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

WORK="$(mktemp -d)"
assert_fixture_dir "$WORK"
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
TOTAL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$1" >&2; }
# verdict <0|1> <label> [detail]: the only caller of ok/bad, so TOTAL moves apart from the verdict counters.
verdict() { TOTAL=$((TOTAL + 1)); if [ "$1" -eq 0 ]; then ok "$2"; else bad "$2${3:+ ($3)}"; fi; }

# instrument self-test: both helpers must move their own counter (reported without them)
ok "instrument self-test: pass path" >/dev/null
bad "instrument self-test: fail path" 2>/dev/null
if [ "$PASS" -ne 1 ] || [ "$FAIL" -ne 1 ]; then printf 'kb-archive selftest FAILED: instrument self-test (PASS=%d FAIL=%d)\n' "$PASS" "$FAIL" >&2; exit 1; fi
PASS=0
FAIL=0

[ -f "$SCRIPT" ] || { echo "kb-archive selftest FAILED: scripts/ci-kb-archive-gate.sh is missing" >&2; exit 1; }

# ─── stubs: gh, plus a git/mktemp shim that fails one named operation ────────────────────────────
STUB="$WORK/stub"
SHIM="$WORK/shim"
STUB_DIR="$WORK/state"
mkdir -p "$STUB" "$SHIM" "$STUB_DIR"
cat >"$STUB/gh" <<'STUBEOF'
#!/usr/bin/env bash
# Accepts EXACTLY `api repos/jikig-ai/soleur/pulls/<N>`; any other argv is refused and logged. Response file: line 1 rc,
# line 2 stderr, rest stdout; resp.N for the Nth call, else resp.last.
: "${STUB_DIR:?}"
printf '%s\n' "$*" >>"$STUB_DIR/calls.log"
if [ "$#" -ne 2 ] || [ "$1" != "api" ] || ! [[ "$2" =~ ^repos/jikig-ai/soleur/pulls/[1-9][0-9]*$ ]]; then
  echo "stub gh: unexpected argv" >&2
  exit 64
fi
n=$(cat "$STUB_DIR/count" 2>/dev/null || echo 0)
n=$((n + 1))
printf '%s' "$n" >"$STUB_DIR/count"
f="$STUB_DIR/resp.$n"
[ -f "$f" ] || f="$STUB_DIR/resp.last"
[ -f "$f" ] || { echo "stub gh: no response configured" >&2; exit 99; }
rc=$(sed -n '1p' "$f")
sed -n '2p' "$f" >&2
sed -n '3,$p' "$f"
exit "$rc"
STUBEOF
cat >"$SHIM/git" <<'SHIMEOF'
#!/usr/bin/env bash
case "${SHIM_MODE:-}:$1" in
  diff-fails:diff) exit 129 ;;
  diff-loses-file:diff) "$REAL_GIT" "$@"; rc=$?; rm -f "$(readlink "/proc/$$/fd/1")"; exit "$rc" ;;
  toplevel-fails:rev-parse) exit 128 ;;
  toplevel-gone:rev-parse) echo /nonexistent-kb-archive-selftest; exit 0 ;;
esac
exec "$REAL_GIT" "$@"
SHIMEOF
cat >"$SHIM/mktemp" <<'SHIMEOF'
#!/usr/bin/env bash
[ "${SHIM_MODE:-}" = mktemp-fails ] && exit 1
exec "$REAL_MKTEMP" "$@"
SHIMEOF
chmod +x "$STUB/gh" "$SHIM/git" "$SHIM/mktemp"
REAL_GIT="$(command -v git)"
REAL_MKTEMP="$(command -v mktemp)"

set_resp() { printf '%s\n%s\n%s\n' "$2" "$3" "$4" >"$STUB_DIR/resp.$1"; }
reset_stub() { rm -f "$STUB_DIR"/resp.* "$STUB_DIR/count" "$STUB_DIR/calls.log"; }
body() { # body <number> <label,label>
  local j="[]"
  [ -n "${2:-}" ] && j=$(printf '%s' "$2" | jq -R 'split(",") | map({name: .})')
  jq -nc --argjson n "$1" --argjson l "$j" '{number: $n, labels: $l}'
}
no_label() { reset_stub; set_resp last 0 "" "$(body "${1:-7}" 'enhancement')"; }
calls() { cat "$STUB_DIR/calls.log" 2>/dev/null; }

SHA40="0123456789abcdef0123456789abcdef01234567"
QREF7="refs/heads/gh-readonly-queue/main/pr-7-$SHA40"

# run_gate <script> <cwd> VAR=VAL ... -> OUT, RC
run_gate() {
  local script="$1" cwd="$2"; shift 2
  assert_fixture_dir "$cwd"
  OUT=$(cd "$cwd" && env -i HOME="$WORK" PATH="$SHIM:$STUB:$ORIG_PATH" TMPDIR="$TMPDIR" STUB_DIR="$STUB_DIR" REAL_GIT="$REAL_GIT" \
    REAL_MKTEMP="$REAL_MKTEMP" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null KB_ARCHIVE_RETRY_SLEEP=0 \
    REPO=jikig-ai/soleur GH_TOKEN=stub-token-not-real "$@" bash "$script" 2>&1)
  RC=$?
}
pr_env() { printf 'EVENT_NAME=pull_request PR_NUMBER=7 PR_DRAFT=%s PR_HEAD_SHA=%s' "${2:-false}" "$1"; }
mg_env() { printf 'EVENT_NAME=merge_group MG_HEAD_REF=%s MG_HEAD_SHA=%s MG_BASE_SHA=%s' "$QREF7" "$1" "$2"; }

# run_hook <cwd> <command> -> HOUT (stdout), HERR, HDEC (decision or empty), HREASON
run_hook() {
  local cwd="$1" inc="$WORK/incidents"
  assert_fixture_dir "$cwd"
  rm -rf "$inc"; mkdir -p "$inc"
  HOUT=$(jq -nc --arg c "$cwd" --arg x "$2" '{tool_name: "Bash", tool_input: {command: $x}, cwd: $c}' \
    | env -i HOME="$WORK" PATH="$ORIG_PATH" TMPDIR="$TMPDIR" INCIDENTS_REPO_ROOT="$inc" GIT_CONFIG_GLOBAL=/dev/null \
      GIT_CONFIG_SYSTEM=/dev/null bash "$HOOK" 2>"$WORK/hook.err")
  HERR=$(cat "$WORK/hook.err")
  HDEC=$(jq -r '.hookSpecificOutput.permissionDecision // ""' <<<"${HOUT:-null}" 2>/dev/null)
  HREASON=$(jq -r '.hookSpecificOutput.permissionDecisionReason // ""' <<<"${HOUT:-null}" 2>/dev/null)
}

# ─── fixtures ────────────────────────────────────────────────────────────────────────────────────
KB_ROOT="knowledge-base"
KB="$KB_ROOT/project"
g() { # g <dir> <git args...>
  local d="$1"; shift
  assert_fixture_dir "$d"
  git -C "$d" "$@"
}
put() { # put <work> <rel path> <content>
  local f="$1/$2"
  assert_fixture_dir "$f"
  mkdir -p "$(dirname "$f")"
  printf '%s\n' "$3" >"$f"
}
git_mv() { # git_mv <work> <rel src> <rel dst>
  local d="$1"
  assert_fixture_dir "$d"
  git -C "$d" mv "$d/$2" "$d/$3"
}
commit_all() { g "$1" add -A && g "$1" commit -q --allow-empty -m "$2"; }
new_repo() { # new_repo <dir>: <dir>/origin.git and <dir>/work on main with the shared base commit
  assert_fixture_dir "$1"
  mkdir -p "$1/work"
  git init -q --bare -b main "$1/origin.git"
  git init -q -b main "$1/work"
  g "$1/work" config user.email selftest@example.invalid
  g "$1/work" config user.name selftest
  g "$1/work" config commit.gpgsign false
  put "$1/work" "$KB/specs/live-sib/spec.md" "a sibling feature's live spec, long enough to be a rename source"
  put "$1/work" "$KB/plans/live-old.md" "a live plan that was already on main, long enough to be a rename source"
  put "$1/work" "$KB/specs/archive/old/spec.md" "an archived spec, long enough to be a rename source for a git mv"
  put "$1/work" "code.txt" "not knowledge base content, long enough to be a rename source for a git mv"
  commit_all "$1/work" base
  g "$1/work" remote add origin "$1/origin.git"
  g "$1/work" push -q origin main
  g "$1/work" fetch -q origin
}
new_repo "$WORK/shared"
SW="$WORK/shared/work"
BASE="$(g "$SW" rev-parse main)"

# Row builders: each edits the tree of $1 on a fresh branch from main.
r_spec()      { put "$1" "$KB/specs/feat-x/spec.md" s; }
r_plan()      { put "$1" "$KB/plans/2026-01-01-x-plan.md" p; }
r_storm()     { put "$1" "$KB/brainstorms/2026-01-01-x.md" b; }
r_flat()      { put "$1" "$KB/specs/x.md" s; }
r_sibling()   { put "$1" "$KB/specs/live-sib/spec.md" "edited by another feature"; }
r_type()      { rm -f "$1/$KB/plans/live-old.md"; ln -s ../../../code.txt "$1/$KB/plans/live-old.md"; }
r_archive()   { mkdir -p "$1/$KB/plans/archive"; git_mv "$1" "$KB/plans/live-old.md" "$KB/plans/archive/1-live-old.md"; }
r_unarchive() { mkdir -p "$1/$KB/specs/back"; git_mv "$1" "$KB/specs/archive/old/spec.md" "$KB/specs/back/spec.md"; }
r_renamein()  { git_mv "$1" code.txt "$KB/plans/moved-in.md"; }
r_nested()    { put "$1" "$KB/specs/feat-x/archive/x.md" s; }
r_gitkeep()   { put "$1" "$KB/specs/.gitkeep" ""; }
r_delete()    { g "$1" rm -q "$KB/plans/live-old.md"; }
r_other()     { put "$1" "$KB/learnings/x.md" l; put "$1" "$KB_ROOT/engineering/x.md" e; }
r_arconly()   { put "$1" "$KB/specs/archive/1-x/spec.md" s; put "$1" "$KB/plans/archive/1-x.md" p; put "$1" "$KB/brainstorms/archive/1-x.md" b; }
r_nllive()    { put "$1" "$KB/plans/a
b.md" p; }
r_u8live()    { put "$1" "$KB/plans/é.md" p; }
r_nlarc()     { put "$1" "$KB/plans/archive/a
b.md" p; }
r_u8arc()     { put "$1" "$KB/plans/archive/é.md" p; }
r_mixed()     { put "$1" "$KB/plans/archive/a" a; put "$1" "$KB/plans/z.md" z; }
r_clean()     { put "$1" other.txt o; }

build() { # build <name>: a pushed branch feat-<name> whose tree is r_<name> over main; sets HEAD_SHA
  g "$SW" checkout -q -f -B "feat-$1" main
  g "$SW" clean -q -fd
  "r_$1" "$SW"
  commit_all "$SW" "$1"
  g "$SW" push -q -f -u origin "feat-$1" 2>/dev/null
  HEAD_SHA="$(g "$SW" rev-parse HEAD)"
}

LIVE_MSG='::error::kb-archive: '
HOOK_MSG='lands KB artifacts at live paths'
CLEAN_MSG='kb-archive: no live KB rows'

# parity <label> <cwd> <fail|pass> <mg base>: CI first, then the hook, over the checked-out branch head of <cwd>
parity() {
  local label="$1" cwd="$2" want="$3" base="$4" head ci hook
  head="$(g "$cwd" rev-parse HEAD)"
  no_label
  run_gate "$SCRIPT" "$cwd" $(mg_env "$head" "$base")
  ci=odd
  [ "$RC" -eq 1 ] && [[ "$OUT" == *"$LIVE_MSG"*'would land at live paths'* ]] && ci=fail
  [ "$RC" -eq 0 ] && [[ "$OUT" == *"$CLEAN_MSG"* ]] && ci=pass
  run_hook "$cwd" 'gh pr merge --squash'
  hook=odd
  [ "$HDEC" = deny ] && [[ "$HREASON" == *"$HOOK_MSG"* ]] && hook=fail
  [ -z "$HOUT" ] && [ -z "$HERR" ] && hook=pass
  [ "$ci" = "$want" ]; verdict $? "A $label: CI $want" "got $ci rc=$RC: $OUT"
  [ "$hook" = "$want" ]; verdict $? "A $label: hook $want" "got $hook: $HOUT $HERR"
  [ "$ci" = "$hook" ]; verdict $? "A $label: verdicts agree" "CI $ci, hook $hook"
}

# ─── A. census and parity ────────────────────────────────────────────────────────────────────────
for row in spec:fail plan:fail storm:fail flat:fail sibling:fail type:fail archive:pass unarchive:fail renamein:fail nested:fail \
  gitkeep:pass delete:pass other:pass arconly:pass nllive:fail u8live:fail nlarc:pass u8arc:pass mixed:fail clean:pass; do
  build "${row%%:*}"
  parity "${row%%:*}" "$SW" "${row##*:}" "$BASE"
done

# Rows that move main get their own origin and clone.
new_repo "$WORK/ahead"
AW="$WORK/ahead/work"
g "$AW" checkout -q -b feat-ahead main
r_clean "$AW"; commit_all "$AW" work
g "$AW" push -q -u origin feat-ahead 2>/dev/null
g "$AW" checkout -q main
put "$AW" "$KB/plans/main-gained.md" m
put "$AW" "$KB/specs/live-sib/spec.md" "main edited the sibling"
commit_all "$AW" "main gained live rows"
g "$AW" push -q origin main
AHEAD_TIP="$(g "$AW" rev-parse main)"
g "$AW" checkout -q feat-ahead
parity "behind a main that gained live rows" "$AW" pass "$AHEAD_TIP"
AHEAD_HEAD="$(g "$AW" rev-parse HEAD)"

new_repo "$WORK/moved"
MW="$WORK/moved/work"
g "$MW" checkout -q -b feat-moved main
r_clean "$MW"; commit_all "$MW" work
g "$MW" push -q -u origin feat-moved 2>/dev/null
g "$MW" checkout -q main
put "$MW" "$KB/specs/live-sib/spec.md" "main edited the sibling"
r_archive "$MW"
commit_all "$MW" "main modified one live file and archived another"
g "$MW" push -q origin main
MOVED_TIP="$(g "$MW" rev-parse main)"
g "$MW" checkout -q feat-moved
parity "behind a main that modified and archived live files" "$MW" pass "$MOVED_TIP"
MOVED_HEAD="$(g "$MW" rev-parse HEAD)"

# ─── A2. CI-only rows ────────────────────────────────────────────────────────────────────────────
expect_rc() { # expect_rc <label> <rc> [substring]
  local r=1
  if [ "$RC" -eq "$2" ] && { [ -z "${3:-}" ] || [[ "$OUT" == *"$3"* ]]; }; then r=0; fi
  verdict "$r" "$1" "want rc $2 and text [${3:-}], got rc $RC: $OUT"
}
no_call() { local r=0; [ -s "$STUB_DIR/calls.log" ] && r=1; verdict "$r" "$1" "calls: $(calls)"; }

g "$SW" checkout -q -f -B feat-gitlink main
g "$SW" clean -q -fd
printf '[submodule "m"]\n\tpath = %s/specs/m\n\turl = https://example.invalid/m\n\tignore = all\n' "$KB" >"$SW/.gitmodules"
g "$SW" add .gitmodules
g "$SW" update-index --add --cacheinfo "160000,$BASE,$KB/specs/m"
g "$SW" commit -q -m gitlink
LINK_HEAD="$(g "$SW" rev-parse HEAD)"
no_label; run_gate "$SCRIPT" "$SW" $(mg_env "$LINK_HEAD" "$BASE"); expect_rc "A2 gitlink under ignore = all fails" 1 'would land at live paths'

new_repo "$WORK/tagged"
TW="$WORK/tagged/work"
g "$TW" checkout -q -b feat-tag main
r_spec "$TW"; commit_all "$TW" live
TAG_HEAD="$(g "$TW" rev-parse HEAD)"
g "$TW" tag origin/main
no_label; run_gate "$SCRIPT" "$TW" $(pr_env "$TAG_HEAD"); expect_rc "A2 a tag named origin/main does not hide live rows" 1 'would land at live paths'

no_label; run_gate "$SCRIPT" "$AW" $(pr_env "$AHEAD_HEAD"); expect_rc "A2 pull_request behind main (gained) passes" 0 "$CLEAN_MSG"
no_label; run_gate "$SCRIPT" "$MW" $(pr_env "$MOVED_HEAD"); expect_rc "A2 pull_request behind main (moved) passes" 0 "$CLEAN_MSG"

build spec
LIVE_SHA="$HEAD_SHA"
build clean
CLEAN_SHA="$HEAD_SHA"
g "$SW" checkout -q -f main
no_label; run_gate "$SCRIPT" "$SW" $(pr_env "$LIVE_SHA"); expect_rc "A2 the PR head is judged, not the checkout (pull_request)" 1 'would land at live paths'
no_label; run_gate "$SCRIPT" "$SW" $(mg_env "$LIVE_SHA" "$BASE"); expect_rc "A2 the queue head is judged, not the checkout (merge_group)" 1 'would land at live paths'

# ─── B. event arms ───────────────────────────────────────────────────────────────────────────────
no_label; run_gate "$SCRIPT" "$SW" $(pr_env "$LIVE_SHA" false); expect_rc "B non-draft enforces" 1 'would land at live paths'
no_label; run_gate "$SCRIPT" "$SW" $(pr_env "$LIVE_SHA" true); expect_rc "B draft passes with a counted notice" 0 '::notice::kb-archive: draft: 1 '
no_call "B draft makes no gh call"
for d in "" TRUE 1 false True; do
  no_label; run_gate "$SCRIPT" "$SW" EVENT_NAME=pull_request PR_NUMBER=7 "PR_DRAFT=$d" "PR_HEAD_SHA=$LIVE_SHA"
  expect_rc "B PR_DRAFT '$d' enforces" 1 'would land at live paths'
done
no_label; run_gate "$SCRIPT" "$SW" $(mg_env "$LIVE_SHA" "$BASE") PR_DRAFT=true; expect_rc "B merge_group ignores draft" 1 'would land at live paths'
for e in push workflow_dispatch schedule ""; do
  no_label; run_gate "$SCRIPT" "$SW" "EVENT_NAME=$e" "PR_HEAD_SHA=$LIVE_SHA"; expect_rc "B event '$e' is a no-op" 0 'nothing to evaluate'
  no_call "B event '$e' makes no gh call"
done
no_label; run_gate "$SCRIPT" "$SW/$KB/plans" $(pr_env "$LIVE_SHA"); expect_rc "B a subdirectory cwd gives the same verdict" 1 'would land at live paths'
no_label; run_gate "$SCRIPT" "$SW" $(mg_env "$BASE" "$BASE"); expect_rc "B merge_group base equals head fails" 1 'base equals the head'
no_label; run_gate "$SCRIPT" "$SW" $(pr_env "$BASE"); expect_rc "B pull_request base equals head passes" 0 "$CLEAN_MSG"
no_label; run_gate "$SCRIPT" "$SW" $(pr_env "$CLEAN_SHA"); expect_rc "B clean head passes" 0 "$CLEAN_MSG"
no_call "B clean head makes no gh call"
no_label; run_gate "$SCRIPT" "$SW" $(mg_env "$CLEAN_SHA" "$BASE"); expect_rc "B clean queue head passes" 0 "$CLEAN_MSG"
no_call "B clean queue head makes no gh call"

# ─── C. fail closed ──────────────────────────────────────────────────────────────────────────────
UNKNOWN="ffffffffffffffffffffffffffffffffffffffff"
for s in "" "${LIVE_SHA:0:12}" "${LIVE_SHA^^}" "$UNKNOWN" "HEAD" "--help"; do
  no_label; run_gate "$SCRIPT" "$SW" EVENT_NAME=pull_request PR_NUMBER=7 PR_DRAFT=false "PR_HEAD_SHA=$s"
  expect_rc "C pull_request head '$s' fails" 1 'head sha'
  no_label; run_gate "$SCRIPT" "$SW" EVENT_NAME=merge_group "MG_HEAD_REF=$QREF7" "MG_HEAD_SHA=$s" "MG_BASE_SHA=$BASE"
  expect_rc "C merge_group head '$s' fails" 1 'head sha'
  no_label; run_gate "$SCRIPT" "$SW" EVENT_NAME=merge_group "MG_HEAD_REF=$QREF7" "MG_HEAD_SHA=$CLEAN_SHA" "MG_BASE_SHA=$s"
  expect_rc "C merge_group base '$s' fails" 1 'base sha'
done
new_repo "$WORK/noref"
g "$WORK/noref/work" update-ref -d refs/remotes/origin/main
no_label; run_gate "$SCRIPT" "$WORK/noref/work" $(pr_env "$(g "$WORK/noref/work" rev-parse main)"); expect_rc "C missing origin/main fails" 1 'refs/remotes/origin/main'
g "$SW" checkout -q -f --orphan unrelated
r_clean "$SW"; commit_all "$SW" orphan
ORPHAN="$(g "$SW" rev-parse HEAD)"
g "$SW" checkout -q -f main
no_label; run_gate "$SCRIPT" "$SW" $(pr_env "$ORPHAN"); expect_rc "C no merge base fails (pull_request)" 1 'no merge base'
no_label; run_gate "$SCRIPT" "$SW" $(mg_env "$ORPHAN" "$BASE"); expect_rc "C no merge base fails (merge_group)" 1 'no merge base'
no_label; run_gate "$SCRIPT" "$SW" $(pr_env "$CLEAN_SHA") SHIM_MODE=diff-fails; expect_rc "C git diff failure fails" 1 'census diff failed'
no_label; run_gate "$SCRIPT" "$SW" $(pr_env "$CLEAN_SHA") SHIM_MODE=diff-loses-file; expect_rc "C unreadable census file fails" 1 'census file could not be read'
no_label; run_gate "$SCRIPT" "$SW" $(pr_env "$CLEAN_SHA") SHIM_MODE=mktemp-fails; expect_rc "C mktemp failure fails" 1 'temporary file'
no_label; run_gate "$SCRIPT" "$SW" $(pr_env "$CLEAN_SHA") SHIM_MODE=toplevel-fails; expect_rc "C rev-parse failure fails" 1 'repository root'
no_label; run_gate "$SCRIPT" "$SW" $(pr_env "$CLEAN_SHA") SHIM_MODE=toplevel-gone; expect_rc "C cd failure fails" 1 'repository root'
for r in "" "evil" "a/b;x" "a/b/c"; do
  no_label; run_gate "$SCRIPT" "$SW" $(pr_env "$LIVE_SHA") "REPO=$r"; expect_rc "C REPO '$r' fails" 1 'REPO is not owner/name'
  no_call "C REPO '$r' makes no gh call"
done
for n in "" abc 12x '7;id' -1; do
  no_label; run_gate "$SCRIPT" "$SW" $(pr_env "$LIVE_SHA") "PR_NUMBER=$n"; expect_rc "C PR_NUMBER '$n' fails" 1 'PR_NUMBER is not a number'
  no_call "C PR_NUMBER '$n' makes no gh call"
done
for h in "" refs/heads/main "refs/heads/gh-readonly-queue/main/pr-7" "refs/heads/gh-readonly-queue/main/pr-x-$SHA40" \
  "refs/heads/gh-readonly-queue/other/pr-7-$SHA40" "$QREF7/x" "${QREF7}0"; do
  no_label; run_gate "$SCRIPT" "$SW" $(mg_env "$LIVE_SHA" "$BASE") "MG_HEAD_REF=$h"; expect_rc "C head_ref '$h' fails" 1 'queue ref pattern'
  no_call "C head_ref '$h' makes no gh call"
done

# ─── D. label arms ───────────────────────────────────────────────────────────────────────────────
for a in "pr:$(pr_env "$LIVE_SHA")" "mg:$(mg_env "$LIVE_SHA" "$BASE")"; do
  n="${a%%:*}"; e="${a#*:}"
  reset_stub; set_resp last 0 "" "$(body 7 'bug,kb-archive-exempt')"
  run_gate "$SCRIPT" "$SW" $e; expect_rc "D $n: label present passes with a warning" 0 '::warning::kb-archive: '
  [ "$(calls)" = "api repos/jikig-ai/soleur/pulls/7" ]; verdict $? "D $n: exactly one read of pulls/7" "$(calls)"
  for l in "" enhancement kb-archive-exempt-x KB-archive-exempt x-kb-archive-exempt kb-archive-exemp; do
    reset_stub; set_resp last 0 "" "$(body 7 "$l")"
    run_gate "$SCRIPT" "$SW" $e; expect_rc "D $n: labels '$l' fail" 1 'would land at live paths'
  done
  reset_stub; set_resp last 1 "gh: Bad Gateway (HTTP 502)" ""
  run_gate "$SCRIPT" "$SW" $e; expect_rc "D $n: persistent API failure fails" 1 'label state unreadable (HTTP 502)'
  [ "$(cat "$STUB_DIR/count" 2>/dev/null)" = 2 ]; verdict $? "D $n: exactly two attempts"
  reset_stub; set_resp 1 1 "gh: Bad Gateway (HTTP 502)" ""; set_resp last 0 "" "$(body 7 kb-archive-exempt)"
  run_gate "$SCRIPT" "$SW" $e; expect_rc "D $n: fail then exempt passes" 0 '::warning::kb-archive: '
  reset_stub; set_resp 1 1 "gh: Bad Gateway (HTTP 502)" ""; set_resp last 0 "" "$(body 7 '')"
  run_gate "$SCRIPT" "$SW" $e; expect_rc "D $n: fail then unlabelled fails" 1 'would land at live paths'
  for b in "$(body 8 kb-archive-exempt)" '{"number":7}' '{"number":7,"labels":null}' '{"number":7,"labels":{}}' \
    '{"number":7,"labels":"kb-archive-exempt"}' '{"number":"7","labels":[{"name":"kb-archive-exempt"}]}' '<html>' ''; do
    reset_stub; set_resp last 0 "" "$b"
    run_gate "$SCRIPT" "$SW" $e; expect_rc "D $n: body '$b' fails" 1 'label state unreadable (unexpected response body)'
  done
  reset_stub; set_resp last 0 "" '{"number":7,"labels":[1,{"name":"kb-archive-exempt"}]}'
  run_gate "$SCRIPT" "$SW" $e; expect_rc "D $n: unevaluable label list fails" 1 'label state unreadable'
done
reset_stub; set_resp last 0 "" "$(body 7 kb-archive-exempt)"
run_gate "$SCRIPT" "$SW" $(pr_env "$LIVE_SHA") PR_NUMBER=0007; expect_rc "D zero-padded PR_NUMBER is normalised" 0 '::warning::kb-archive: '
qre() { sed -E -e '/^[[:space:]]*#/d' "$1" | grep -oE '\^refs/heads/gh-readonly-queue/main/pr-[^ ]*\$' ; }
[ -n "$(qre "$SCRIPT")" ] && [ "$(qre "$SCRIPT")" = "$(qre "$PARKED")" ]; verdict $? "D queue-ref regex equals the one in ci-parked-hold.sh" "$(qre "$SCRIPT")"

# ─── E. output hygiene ───────────────────────────────────────────────────────────────────────────
g "$SW" checkout -q -f -B feat-many main
for i in 01 02 03 04 05 06 07 08 09 10 11 12; do put "$SW" "$KB/plans/z$i.md" z; done
commit_all "$SW" many
MANY="$(g "$SW" rev-parse HEAD)"
no_label; run_gate "$SCRIPT" "$SW" $(pr_env "$MANY")
[ "$(grep -c '^kb-archive row: ' <<<"$OUT")" -eq 10 ]; verdict $? "E at most 10 rows" "$OUT"
[[ "$OUT" == *'+2 more'* ]]; verdict $? "E the remainder is counted" "$OUT"
[[ "$OUT" == *'::error::kb-archive: 12 '* ]]; verdict $? "E the annotation carries the full count" "$OUT"
[[ "$OUT" == *'re-run the failed job'* && "$OUT" != *'re-queue the PR'* ]]; verdict $? "E pull_request text says re-run" "$OUT"
for t in 'plugins/soleur/skills/archive-kb/scripts/archive-kb.sh' 'git mv' 'kb-archive-exempt' 'sibling'; do
  [[ "$OUT" == *"$t"* ]]; verdict $? "E failure text names '$t'"
done
no_label; run_gate "$SCRIPT" "$SW" $(mg_env "$MANY" "$BASE")
[[ "$OUT" == *'re-queue the PR'* && "$OUT" != *'re-run the failed job'* ]]; verdict $? "E merge_group text says re-queue" "$OUT"

g "$SW" checkout -q -f -B feat-nasty main
put "$SW" "$KB/plans/n1%0A::error::pwn.md" z
put "$SW" "$KB/plans/n2##[error]pwn.md" z
put "$SW" "$KB/plans/n3###[error]pwn.md" z
put "$SW" "$KB/plans/n4
::error::pwn.md" z
put "$SW" "$KB/plans/n5é$(printf '\033')[31m.md" z
put "$SW" "$KB/plans/n6$(printf 'x%.0s' {1..150}).md" z
commit_all "$SW" nasty
NASTY="$(g "$SW" rev-parse HEAD)"
for how in fail exempt; do
  reset_stub
  if [ "$how" = exempt ]; then set_resp last 0 "" "$(body 7 kb-archive-exempt)"; else set_resp last 0 "" "$(body 7 '')"; fi
  run_gate "$SCRIPT" "$SW" $(pr_env "$NASTY")
  [ "$(grep -c '^kb-archive row: ' <<<"$OUT")" -eq 6 ]; verdict $? "E $how: one line per path" "$OUT"
  ! LC_ALL=C grep -q '[^ -~]' <<<"$OUT"; verdict $? "E $how: output is printable ASCII" "$OUT"
  ! grep -qE '^[[:space:]]*::[a-z]+::pwn' <<<"$OUT"; verdict $? "E $how: no injected command at line start"
  [[ "$OUT" != *'##['* ]]; verdict $? "E $how: no ##[ sequence survives" "$OUT"
  ! grep -q '%' <<<"$OUT"; verdict $? "E $how: no percent survives" "$OUT"
  ! grep -E '^::' <<<"$OUT" | grep -qE 'plans/|pwn'; verdict $? "E $how: no path text in an annotation" "$OUT"
  [ "$(awk '{ if (length($0) > m) m = length($0) } END { print m }' <<<"$(grep '^kb-archive row: ' <<<"$OUT")")" -le 96 ]; verdict $? "E $how: rows are capped at 80 characters"
done
[[ "$OUT" == *'::warning::kb-archive: 6 '* ]]; verdict $? "E exempt annotation carries the count" "$OUT"
OUT=$(cd "$SW" && env -i HOME="$WORK" PATH="$STUB:$ORIG_PATH" STUB_DIR="$STUB_DIR" GH_TOKEN=zz-live-token EVENT_NAME=push bash -x "$SCRIPT" 2>&1); RC=$?
[ "$RC" -eq 78 ]; verdict $? "E refuses under set -x with a live GH_TOKEN" "rc $RC"
[[ "$OUT" != *zz-live-token* ]]; verdict $? "E no token value in the trace" "$OUT"
g "$SW" checkout -q -f main

# ─── G. documentary indirection: the hook emits no deny, the CI script fails ─────────────────────
g "$SW" checkout -q -f feat-spec
run_hook "$SW" 'gh pr merge --squash'
[ "$HDEC" = deny ]; verdict $? "G positive control: a direct merge on this head is denied" "$HOUT"
for cmd in "bash -c 'gh pr merge 7 --squash'" "gh api -X PUT repos/o/r/pulls/7/merge"; do
  run_hook "$SW" "$cmd"
  [ -z "$HOUT" ]; verdict $? "G the hook does not see: $cmd (a known residual; update this row if the hook improves)" "$HOUT"
done
no_label; run_gate "$SCRIPT" "$SW" $(mg_env "$LIVE_SHA" "$BASE"); expect_rc "G the CI step fails that head whatever the merge command is" 1 'would land at live paths'
g "$SW" checkout -q -f main

# ─── F. wiring ───────────────────────────────────────────────────────────────────────────────────
wiring() { # wiring <workflow file>: prints one finding per broken pin, rc 0 iff none
  python3 -I - "$1" <<'PYEOF'
import sys

import yaml

errs = []
job = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["jobs"]["guards-ruleset"]
steps = job["steps"]
ids = [s.get("id") for s in steps]
COND = "${{ !cancelled() && (github.event_name == 'pull_request' || github.event_name == 'merge_group') }}"
ENV = {
    "EVENT_NAME": "${{ github.event_name }}",
    "REPO": "${{ github.repository }}",
    "PR_NUMBER": "${{ github.event.pull_request.number }}",
    "PR_DRAFT": "${{ github.event.pull_request.draft }}",
    "PR_HEAD_SHA": "${{ github.event.pull_request.head.sha }}",
    "MG_HEAD_SHA": "${{ github.event.merge_group.head_sha }}",
    "MG_BASE_SHA": "${{ github.event.merge_group.base_sha }}",
    "MG_HEAD_REF": "${{ github.event.merge_group.head_ref }}",
    "GH_TOKEN": "${{ github.token }}",
}
ROW = ("member kb-archive 'pull_request,merge_group' 'kb-archive' '${{ steps.kb-archive.conclusion }}' "
       "'${{ steps.kb-archive.outcome }}' || failed=1")
if "if" in job:
    errs.append("job-if")
if job.get("permissions") != {"contents": "read", "pull-requests": "read"}:
    errs.append("permissions")
if ids.count("kb-archive") != 1:
    errs.append("step-count")
else:
    i = ids.index("kb-archive")
    s = steps[i]
    if sorted(s) != ["env", "id", "if", "name", "run"]:
        errs.append("step-keys")
    if s.get("if") != COND:
        errs.append("step-if")
    if s.get("run") != "bash scripts/ci-kb-archive-gate.sh":
        errs.append("step-run")
    if s.get("env") != ENV:
        errs.append("step-env")
    if i == 0 or ids[i - 1] != "cve-safe-status":
        errs.append("step-order")
others = [s for s in steps if s.get("id") != "kb-archive"]
if any("GH_TOKEN" in (s.get("env") or {}) or "ci-kb-archive-gate.sh" in str(s.get("run")) for s in others) \
        or "GH_TOKEN" in (job.get("env") or {}):
    errs.append("token-elsewhere")
agg = next((str(s.get("run")) for s in steps if s.get("id") == "aggregate"), "")
if [l.strip() for l in agg.split("\n")].count(ROW) != 1:
    errs.append("member-row")
print(" ".join(errs))
sys.exit(1 if errs else 0)
PYEOF
}
F_OUT="$(wiring "$WORKFLOW")"; verdict $? "F the workflow wiring holds" "$F_OUT"
[ "$(sed -n 's/^        run: bash \(scripts\/ci-kb-archive-gate\.sh\)$/\1/p' "$WORKFLOW")" = "${SCRIPT#"$ROOT"/}" ]; verdict $? "F the run line names the file this suite executes"
wmut() { # wmut <Guard 2 matrix row>-<name> <expected finding> <python expression over s>
  local f="$WORK/wf-$1.yml" out
  if ! python3 -I - "$WORKFLOW" "$f" "$3" <<'PYEOF'
import re
import sys

s = open(sys.argv[1], encoding="utf-8").read()
out = eval(sys.argv[3], {"re": re, "s": s})
if out == s:
    sys.exit("mutation did not land")
open(sys.argv[2], "w", encoding="utf-8").write(out)
PYEOF
  then verdict 1 "F mutant $1" "mutation did not land"; return; fi
  out="$(wiring "$f")"
  [[ " $out " == *" $2 "* ]]; verdict $? "F mutant $1 rejected as $2" "got '$out'"
}
ROWRE="steps.kb-archive.outcome }}' || failed=1"
wmut 1-drop-failed-1 member-row "s.replace(\"$ROWRE\", \"steps.kb-archive.outcome }}'\")"
wmut 2-continue-on-error step-keys "s.replace('      - id: kb-archive\n', '      - id: kb-archive\n        continue-on-error: true\n')"
wmut 3-drop-member-row member-row "re.sub(r'\n *member kb-archive [^\n]*', '', s)"
wmut 4-narrow-scope member-row "s.replace(\"member kb-archive 'pull_request,merge_group'\", \"member kb-archive 'pull_request'\")"
wmut 4-narrow-if step-if "re.sub(r\"(- id: kb-archive\n        if: \\\$\{\{ !cancelled\(\) && )\([^)]*\)\", r\"\1github.event_name == 'pull_request'\", s)"
wmut 5-second-run token-elsewhere "s.replace('      - id: adr-ordinals\n', '      - id: kb-archive-2\n        if: \${{ !cancelled() }}\n        name: again\n        env:\n          GH_TOKEN: \${{ github.token }}\n        run: bash scripts/ci-kb-archive-gate.sh\n\n      - id: adr-ordinals\n', 1)"
wmut 6-reorder step-order "(lambda m: s.replace(m.group(0), '').replace('      - id: cve-safe-status\n', m.group(0) + '      - id: cve-safe-status\n', 1))(re.search(r'      - id: kb-archive\n(?:        [^\n]*\n)+', s))"
wmut 7-mg-base-remapped step-env "s.replace('MG_BASE_SHA: \${{ github.event.merge_group.base_sha }}', 'MG_BASE_SHA: \${{ github.event.merge_group.head_sha }}')"
wmut 7-pr-head-remapped step-env "s.replace('PR_HEAD_SHA: \${{ github.event.pull_request.head.sha }}', 'PR_HEAD_SHA: \${{ github.sha }}')"
wmut 7-draft-remapped step-env "s.replace('PR_DRAFT: \${{ github.event.pull_request.draft }}', 'PR_DRAFT: true')"
wmut job-if job-if "s.replace('  guards-ruleset:\n', '  guards-ruleset:\n    if: \${{ false }}\n', 1)"
wmut permissions-widened permissions "re.sub(r'(  guards-ruleset:\n(?:    [^\n]*\n)*?      pull-requests: )read', r'\1write', s)"
# must-PASS: an unrelated extra member step does not trip the checker
python3 -I - "$WORKFLOW" "$WORK/wf-extra.yml" <<'PYEOF'
import sys

s = open(sys.argv[1], encoding="utf-8").read()
open(sys.argv[2], "w", encoding="utf-8").write(s.replace("      - id: adr-ordinals\n", "      - id: extra\n        if: ${{ !cancelled() }}\n        name: extra\n        run: 'true'\n\n      - id: adr-ordinals\n", 1))
PYEOF
F_OUT="$(wiring "$WORK/wf-extra.yml")"; verdict $? "F must-pass: an unrelated extra step" "$F_OUT"

# ─── H. script mutants ───────────────────────────────────────────────────────────────────────────
# One targeted probe per mutant: 0 iff the script behaves correctly. The probe must hold on the pristine script.
probe_row() { # probe_row <script> <branch> <want rc>
  local h; h="$(g "$SW" rev-parse "feat-$2")"
  no_label; run_gate "$1" "$SW" $(mg_env "$h" "$BASE"); [ "$RC" -eq "$3" ]
}
p_spec() { probe_row "$1" spec 1; }
p_plan() { probe_row "$1" plan 1; }
p_storm() { probe_row "$1" storm 1; }
p_nested() { probe_row "$1" nested 1; }
p_unarch() { probe_row "$1" unarchive 1; }
p_sibling() { probe_row "$1" sibling 1; }
p_type() { probe_row "$1" type 1; }
p_mixed() { probe_row "$1" mixed 1; }
p_nlarc() { probe_row "$1" nlarc 0; }
p_gitkeep() { probe_row "$1" gitkeep 0; }
p_prtip() { no_label; run_gate "$1" "$MW" $(pr_env "$MOVED_HEAD"); [ "$RC" -eq 0 ]; }
p_mgtip() { no_label; run_gate "$1" "$MW" $(mg_env "$MOVED_HEAD" "$MOVED_TIP"); [ "$RC" -eq 0 ]; }
p_diffrc() { no_label; run_gate "$1" "$SW" $(pr_env "$CLEAN_SHA") SHIM_MODE=diff-fails; [ "$RC" -eq 1 ]; }
p_mktemp() { no_label; run_gate "$1" "$SW" $(pr_env "$CLEAN_SHA") SHIM_MODE=mktemp-fails; [ "$RC" -eq 1 ] && [[ "$OUT" == *'temporary file'* ]]; }
p_readrc() { no_label; run_gate "$1" "$SW" $(pr_env "$CLEAN_SHA") SHIM_MODE=diff-loses-file; [ "$RC" -eq 1 ]; }
p_draft1() { no_label; run_gate "$1" "$SW" $(pr_env "$LIVE_SHA" 1); [ "$RC" -eq 1 ]; }
p_mgdraft() { no_label; run_gate "$1" "$SW" $(mg_env "$LIVE_SHA" "$BASE") PR_DRAFT=true; [ "$RC" -eq 1 ]; }
p_prspec() { no_label; run_gate "$1" "$SW" $(pr_env "$LIVE_SHA"); [ "$RC" -eq 1 ]; }
p_sub() { reset_stub; set_resp last 0 "" "$(body 7 kb-archive-exempt-x)"; run_gate "$1" "$SW" $(pr_env "$LIVE_SHA"); [ "$RC" -eq 1 ]; }
p_casefold() { reset_stub; set_resp last 0 "" "$(body 7 KB-Archive-Exempt)"; run_gate "$1" "$SW" $(pr_env "$LIVE_SHA"); [ "$RC" -eq 1 ]; }
p_number() { reset_stub; set_resp last 0 "" "$(body 8 kb-archive-exempt)"; run_gate "$1" "$SW" $(pr_env "$LIVE_SHA"); [ "$RC" -eq 1 ]; }
p_apifail() { reset_stub; set_resp last 1 "gh: (HTTP 500)" ""; run_gate "$1" "$SW" $(pr_env "$LIVE_SHA"); [ "$RC" -eq 1 ]; }
p_nocall() { no_label; run_gate "$1" "$SW" $(pr_env "$CLEAN_SHA"); [ "$RC" -eq 0 ] && [ ! -s "$STUB_DIR/calls.log" ]; }
p_tag() { no_label; run_gate "$1" "$TW" $(pr_env "$TAG_HEAD"); [ "$RC" -eq 1 ]; }
# The submodule config comes from the checkout's .gitmodules, so this probe checks the gitlink head out (as CI does).
p_link() { g "$SW" checkout -q -f feat-gitlink; no_label; run_gate "$1" "$SW" $(mg_env "$LINK_HEAD" "$BASE"); g "$SW" checkout -q -f main; [ "$RC" -eq 1 ]; }
p_self() { no_label; run_gate "$1" "$SW" $(mg_env "$BASE" "$BASE"); [ "$RC" -eq 1 ]; }

mutant() { # mutant <matrix row> <name> <probe> <python expression over s>
  local f="$WORK/mutant-$2.sh"
  if ! python3 -I - "$SCRIPT" "$f" "$4" <<'PYEOF'
import re
import sys

s = open(sys.argv[1], encoding="utf-8").read()
out = eval(sys.argv[3], {"re": re, "s": s})
if out == s:
    sys.exit(1)
open(sys.argv[2], "w", encoding="utf-8").write(out)
PYEOF
  then verdict 1 "H$1 mutant $2" "anchor drifted: the script did not change"; return; fi
  if ! bash -n "$f"; then verdict 1 "H$1 mutant $2" "the mutant does not parse"; return; fi
  if ! "$3" "$SCRIPT"; then verdict 1 "H$1 mutant $2" "the probe fails on the pristine script: $OUT"; return; fi
  if "$3" "$f"; then verdict 1 "H$1 mutant $2" "survived"; else verdict 0 "H$1 mutant $2 driven RED"; fi
}
mutant 1 drop-specs-root p_spec "s.replace('knowledge-base/project/specs \\\\\n', '', 1)"
mutant 1 drop-plans-root p_plan "s.replace('knowledge-base/project/plans \\\\\n', '', 1)"
mutant 1 drop-brainstorms-root p_storm "re.sub(r'(plans) \\\\\n *knowledge-base/project/brainstorms', r'\1', s, count=1)"
mutant 2 widen-exemption p_nested "s.replace('knowledge-base/project/specs/archive/*', '*/archive/*', 1)"
mutant 2 drop-gitkeep p_gitkeep "re.sub(r' *\| *knowledge-base/project/specs/\.gitkeep', '', s)"
mutant 3 rename-detection p_unarch "s.replace('--no-renames', '--find-renames')"
mutant 4 drop-M p_sibling "s.replace('--diff-filter=AMT', '--diff-filter=AT')"
mutant 4 drop-T p_type "s.replace('--diff-filter=AMT', '--diff-filter=AM')"
mutant 5 first-path-only p_mixed "s.replace('mapfile -d', 'mapfile -n 1 -d')"
mutant 6 pr-main-tip p_prtip "s.replace('base=\"\$(git merge-base \"\$against\" \"\$head\")\"', 'base=\"\$(git rev-parse \"\$against\")\"')"
mutant 6 mg-base-direct p_mgtip "s.replace('base=\"\$(git merge-base \"\$against\" \"\$head\")\"', 'base=\"\$(git rev-parse \"\$against\")\"')"
mutant 7 drop-z p_nlarc "s.replace('git diff -z ', 'git diff ').replace(\"mapfile -d '' \", 'mapfile ')"
mutant 7 read-by-line p_mixed "s.replace(\"mapfile -d '' \", 'mapfile ')"
mutant 8 ignore-diff-rc p_diffrc "s.replace('|| fail \"the census diff failed', '|| : \"the census diff failed')"
mutant 8 ignore-mktemp-rc p_mktemp "s.replace('|| fail \"could not create a temporary file', '|| : \"could not create a temporary file')"
mutant 8 ignore-read-rc p_readrc "s.replace('|| fail \"the census file could not be read', '|| : \"the census file could not be read')"
mutant 9 any-draft p_draft1 "s.replace('[ \"\${PR_DRAFT:-}\" = true ]', '[ -n \"\${PR_DRAFT:-}\" ]')"
mutant 9 draft-on-merge-group p_mgdraft "s.replace('[ \"\$EVENT_NAME\" = pull_request ] && [ \"\${PR_DRAFT:-}\"', '[ \"\${PR_DRAFT:-}\"')"
mutant 10 unconditional-exit p_spec "s.replace('root=\"\$(git', 'exit 0\nroot=\"\$(git', 1)"
mutant 10 merge-group-noop p_spec "s.replace('pull_request | merge_group) ;;', 'pull_request) ;;')"
mutant 10 pull-request-noop p_prspec "s.replace('pull_request | merge_group) ;;', 'merge_group) ;;')"
mutant 11 substring-label p_sub "s.replace('any(. == \"kb-archive-exempt\")', 'any(startswith(\"kb-archive-exempt\"))')"
mutant 11 casefold-label p_casefold "s.replace('any(. == \"kb-archive-exempt\")', 'any(ascii_downcase == \"kb-archive-exempt\")')"
mutant 11 no-number-binding p_number "s.replace('(.number == \$pr) and ', '')"
mutant 11 api-failure-passes p_apifail "s.replace('[ \"\$fetched\" -eq 1 ] || fail', '[ \"\$fetched\" -eq 1 ] || exit 0; false && fail')"
mutant 12 label-before-census p_nocall "s.replace('root=\"\$(git', 'gh api \"repos/\${REPO}/pulls/\${PR_NUMBER:-7}\" >/dev/null 2>&1\nroot=\"\$(git', 1)"
mutant 13 short-main-ref p_tag "s.replace('against=refs/remotes/origin/main', 'against=origin/main')"
mutant 13 no-ignore-submodules p_link "s.replace('--ignore-submodules=none ', '')"
mutant 13 no-self-compare-arm p_self "re.sub(r'\[ \"\\\$EVENT_NAME\" = merge_group \] && \[ \"\\\$base\" = \"\\\$head\" \]', 'false', s)"

# ─── accounting, floor, verdict ──────────────────────────────────────────────────────────────────
if [ "$((PASS + FAIL))" -ne "$TOTAL" ]; then printf 'kb-archive selftest FAILED: PASS %d + FAIL %d != TOTAL %d\n' "$PASS" "$FAIL" "$TOTAL" >&2; exit 1; fi
# The actual row count (272) minus two; it stays on the line directly above the `if` (guard-vacuity-floor.test.sh binds it).
MIN_ROWS=270
if [ "$TOTAL" -lt "$MIN_ROWS" ]; then
  printf 'kb-archive selftest FAILED: anti-vacuity floor: only %d rows ran (minimum %d)\n' "$TOTAL" "$MIN_ROWS" >&2
  exit 1
fi
printf '%d rows, %d failed\n' "$TOTAL" "$FAIL"
[ "$FAIL" -eq 0 ] || { echo "kb-archive selftest FAILED" >&2; exit 1; }
echo "kb-archive selftest ok"
