#!/usr/bin/env bash
# jump-drain-keeper.test.sh (#12867 J-b2, R13): unit tests for scripts/jump-drain-keeper.sh and
# .github/workflows/jump-drain-keeper.yml covering the inert path, happy path, all three failure paths
# (conflict, empty diff, red checks), action-required issue deduplication, and workflow shape.
set -uo pipefail
export LC_ALL=C

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
SCRIPT="$ROOT/scripts/jump-drain-keeper.sh"
WF="$ROOT/.github/workflows/jump-drain-keeper.yml"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/jump-drain-keeper-test.XXXXXXXX")"
trap 'rm -rf "${TMP:?}"' EXIT

passes=0
fails=0
cases=0
pass() { passes=$((passes + 1)); printf '[ok] %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '[FAIL] %s\n' "$1" >&2; }
assert_eq() {
  cases=$((cases + 1))
  if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (got [$2], want [$3])"; fi
}
assert_contains() {
  cases=$((cases + 1))
  if grep -qF -- "$3" <<< "$2"; then pass "$1"; else fail "$1 (missing [$3] in [$2])"; fi
}

# Build a stub `gh` that logs every invocation (with token label) and responds from fixture files in $STUB_DIR.
STUB_BIN="$TMP/bin"
mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/gh" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
tok_tag="none"
if [[ "${GH_TOKEN:-}" == "APP_TOK" ]]; then tok_tag="APP"; elif [[ "${GH_TOKEN:-}" == "ISSUE_TOK" ]]; then tok_tag="ISSUE"; fi
printf '%s %s\n' "$tok_tag" "$*" >> "${STUB_LOG:?}"
if [[ "${1:-}" == "pr" && "${2:-}" == "list" ]]; then
  cat "${STUB_DIR}/pr_list.json"
  exit 0
elif [[ "${1:-}" == "pr" && "${2:-}" == "view" ]]; then
  cat "${STUB_DIR}/pr_view.json"
  exit 0
elif [[ "${1:-}" == "pr" && "${2:-}" == "update-branch" ]]; then
  rc="$(cat "${STUB_DIR}/update_rc" 2>/dev/null || echo 0)"
  cat "${STUB_DIR}/update_out" 2>/dev/null || true
  exit "$rc"
elif [[ "${1:-}" == "api" ]]; then
  args="$*"
  if [[ "$args" == *"/files?"* ]]; then
    cat "${STUB_DIR}/pr_files.txt"
    exit 0
  elif [[ "$args" == *"/issues?state=open"* ]]; then
    cat "${STUB_DIR}/open_issues.txt"
    exit 0
  fi
elif [[ "${1:-}" == "issue" && "${2:-}" == "create" ]]; then
  echo "https://github.com/jikig-ai/soleur/issues/99999"
  exit 0
elif [[ "${1:-}" == "issue" && "${2:-}" == "comment" ]]; then
  echo "commented"
  exit 0
fi
echo "unexpected stub gh args: $*" >&2
exit 99
STUB
chmod +x "$STUB_BIN/gh"

make_repo() { # <dir> <holder>
  mkdir -p "$1/apps/web-platform/infra" "$1/scripts/lib"
  cp "$ROOT/scripts/lib/jump-holder.sh" "$1/scripts/lib/jump-holder.sh"
  printf 'locals {\n  jump_holder = "%s"\n}\n' "$2" > "$1/apps/web-platform/infra/tunnel.tf"
}

run_case() { # <repo-dir> <stub-dir> <log-file> [extra-args...]
  local rdir="$1" sdir="$2" lfile="$3"; shift 3
  : > "$lfile"
  OUT="$(PATH="$STUB_BIN:$PATH" JDK_TEST=1 JDK_ROOT="$rdir" STUB_DIR="$sdir" STUB_LOG="$lfile" \
    APP_GH_TOKEN="APP_TOK" ISSUE_GH_TOKEN="ISSUE_TOK" KEEPER_RUN_URL="https://example.invalid/run/1" \
    bash "$SCRIPT" "$@" 2>&1)"; RC=$?
}

DRAIN_VAL='web-1'

# ── 1. Inert branch (non-bastion holder) ─────────────────────────────────────────────────────
R_INERT="$TMP/repo-inert"; make_repo "$R_INERT" "web-3"
S_INERT="$TMP/stub-inert"; mkdir -p "$S_INERT"
run_case "$R_INERT" "$S_INERT" "$TMP/log-inert"
assert_eq "inert: exits 0 when committed holder is not bastion" "$RC" 0
assert_contains "inert: emits status=inert holder=web-3" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=inert holder=web-3"
assert_eq "inert: makes zero gh calls" "$(wc -l < "$TMP/log-inert" | tr -d ' ')" 0

# Helper to seed a clean bastion fixture dir
seed_happy() { # <dir>
  mkdir -p "$1"
  cat > "$1/pr_list.json" <<'JSON'
[{"number":14100,"headRefName":"feat-12867-jump-c-drain","baseRefName":"main"}]
JSON
  cat > "$1/pr_view.json" <<'JSON'
{"state":"OPEN","baseRefName":"main","headRefName":"feat-12867-jump-c-drain","mergeable":"MERGEABLE","isDraft":false,"statusCheckRollup":[{"name":"CI","conclusion":"SUCCESS"}]}
JSON
  printf '@@ -40,1 +40,1 @@\n-  jump_holder            = "bastion"\n+  jump_holder            = "%s"\n' "$DRAIN_VAL" > "$1/pr_files.txt"
  : > "$1/open_issues.txt"
  echo 0 > "$1/update_rc"
  echo "Updated branch" > "$1/update_out"
}

R_BAST="$TMP/repo-bastion"; make_repo "$R_BAST" "bastion"

# ── 2. Happy path (bastion holder, valid J-c PR on main) ─────────────────────────────────────
S_OK="$TMP/stub-ok"; seed_happy "$S_OK"
run_case "$R_BAST" "$S_OK" "$TMP/log-ok"
assert_eq "happy: exits 0" "$RC" 0
assert_contains "happy: emits status=ok pr=14100 action=updated" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=ok pr=14100 action=updated"
assert_contains "happy: update-branch uses APP token" "$(cat "$TMP/log-ok")" "APP pr update-branch 14100"
assert_eq "happy: opens no issue" "$(grep -c 'issue create' "$TMP/log-ok" || true)" 0

# ── 2b. Already up to date ───────────────────────────────────────────────────────────────────
S_UP="$TMP/stub-up"; seed_happy "$S_UP"
echo 1 > "$S_UP/update_rc"
echo "Branch is already up to date" > "$S_UP/update_out"
run_case "$R_BAST" "$S_UP" "$TMP/log-up"
assert_eq "already-up-to-date: exits 0" "$RC" 0
assert_contains "already-up-to-date: emits action=already_up_to_date" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=ok pr=14100 action=already_up_to_date"

# ── 3. Failure path 1: conflict (update-branch failure) ──────────────────────────────────────
S_CONF="$TMP/stub-conf"; seed_happy "$S_CONF"
echo 1 > "$S_CONF/update_rc"
echo "merge conflict between base and head" > "$S_CONF/update_out"
run_case "$R_BAST" "$S_CONF" "$TMP/log-conf"
assert_eq "conflict: exits 1" "$RC" 1
assert_contains "conflict: emits reason=conflict" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=conflict pr=14100"
assert_contains "conflict: opens action-required issue via ISSUE token" "$(cat "$TMP/log-conf")" "ISSUE issue create"

# ── 3b. Failure path 1b: wrong base branch ───────────────────────────────────────────────────
S_BASE="$TMP/stub-base"; seed_happy "$S_BASE"
sed -i 's/"baseRefName":"main"/"baseRefName":"feat-12867-jump-b2-flip"/' "$S_BASE/pr_view.json"
run_case "$R_BAST" "$S_BASE" "$TMP/log-base"
assert_eq "wrong-base: exits 1" "$RC" 1
assert_contains "wrong-base: emits reason=conflict" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=conflict pr=14100"
assert_eq "wrong-base: does not call update-branch" "$(grep -c 'pr update-branch' "$TMP/log-base" || true)" 0

# ── 4. Failure path 2: empty diff / does not set web-1 ───────────────────────────────────────
S_EMPTY="$TMP/stub-empty"; seed_happy "$S_EMPTY"
: > "$S_EMPTY/pr_files.txt"
run_case "$R_BAST" "$S_EMPTY" "$TMP/log-empty"
assert_eq "empty-diff: exits 1" "$RC" 1
assert_contains "empty-diff: emits reason=empty_diff" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=empty_diff pr=14100"
assert_contains "empty-diff: opens action-required issue via ISSUE token" "$(cat "$TMP/log-empty")" "ISSUE issue create"
assert_eq "empty-diff: does not call update-branch" "$(grep -c 'pr update-branch' "$TMP/log-empty" || true)" 0

# ── 5. Failure path 3: red checks ────────────────────────────────────────────────────────────
S_RED="$TMP/stub-red"; seed_happy "$S_RED"
cat > "$S_RED/pr_view.json" <<'JSON'
{"state":"OPEN","baseRefName":"main","headRefName":"feat-12867-jump-c-drain","mergeable":"MERGEABLE","isDraft":false,"statusCheckRollup":[{"name":"CI","conclusion":"SUCCESS"},{"name":"infra-validation","conclusion":"FAILURE"}]}
JSON
run_case "$R_BAST" "$S_RED" "$TMP/log-red"
assert_eq "red-checks: exits 1" "$RC" 1
assert_contains "red-checks: emits reason=red_checks" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=red_checks pr=14100"
assert_contains "red-checks: names failing check" "$OUT" "red:infra-validation"
assert_contains "red-checks: opens action-required issue via ISSUE token" "$(cat "$TMP/log-red")" "ISSUE issue create"
assert_eq "red-checks: does not call update-branch" "$(grep -c 'pr update-branch' "$TMP/log-red" || true)" 0

# ── 6. Deduplication: existing open action-required issue gets commented, not duplicated ─────
S_DUP="$TMP/stub-dup"; seed_happy "$S_DUP"
: > "$S_DUP/pr_files.txt"
echo "14199" > "$S_DUP/open_issues.txt"
run_case "$R_BAST" "$S_DUP" "$TMP/log-dup"
assert_eq "dedupe: exits 1" "$RC" 1
assert_contains "dedupe: comments on existing issue 14199" "$(cat "$TMP/log-dup")" "ISSUE issue comment 14199"
assert_eq "dedupe: does not open a duplicate issue" "$(grep -c 'issue create' "$TMP/log-dup" || true)" 0

# ── 7. Workflow shape contract ───────────────────────────────────────────────────────────────
WF_TEXT="$(cat "$WF")"
assert_contains "workflow: triggers on push to main" "$WF_TEXT" "branches:"
assert_contains "workflow: binds main-only infra-privileged environment" "$WF_TEXT" "environment: infra-privileged"
assert_contains "workflow: uses mint-infra-app-token" "$WF_TEXT" "uses: ./.github/actions/mint-infra-app-token"
assert_contains "workflow: checks committed jump holder before mint" "$WF_TEXT" "jump_holder_committed"
assert_contains "workflow: executes scripts/jump-drain-keeper.sh" "$WF_TEXT" "scripts/jump-drain-keeper.sh"

MIN_CASES=28
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'jump-drain-keeper: FAIL (only %d assertions ran; floor %d)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'jump-drain-keeper: FAIL (%d of %d assertions failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf 'jump-drain-keeper: PASS (%d assertions, 0 failed)\n' "$cases"
