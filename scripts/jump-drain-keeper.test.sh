#!/usr/bin/env bash
# jump-drain-keeper.test.sh (#12867 J-b2, R13): unit tests for scripts/jump-drain-keeper.sh and
# .github/workflows/jump-drain-keeper.yml covering the inert path, initial flip transition, happy path,
# all three failure paths (conflict, empty diff, red checks), fork-PR spoofing, multiple drain PRs,
# draft PR, empty/STALE checks, trusted-author issue deduplication, workflow-command sanitization,
# xtrace credential refusal (#7797), and workflow shape.
set -uo pipefail
export LC_ALL=C

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
SCRIPT="$ROOT/scripts/jump-drain-keeper.sh"
WF="$ROOT/.github/workflows/jump-drain-keeper.yml"

TMP="$(mktemp -d /tmp/jump-drain-keeper-test.XXXXXXXX)"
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
assert_not_contains() {
  cases=$((cases + 1))
  if grep -qF -- "$3" <<< "$2"; then fail "$1 (unexpected [$3] in [$2])"; else pass "$1"; fi
}

# Build a stub `gh` that logs every invocation (with token label) and runs REAL `jq -r` over JSON fixtures
# when `--jq <expr>` is passed, so the script's actual jq filters are exercised under test.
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
  jq_expr=""
  endpoint=""
  shift
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --jq) jq_expr="$2"; shift 2 ;;
      --paginate) shift ;;
      -*) shift ;;
      *) endpoint="$1"; shift ;;
    esac
  done
  src=""
  if [[ "$endpoint" == *"/files?"* ]]; then
    src="${STUB_DIR}/pr_files.json"
  elif [[ "$endpoint" == *"/issues?state=open"* ]]; then
    src="${STUB_DIR}/open_issues.json"
  else
    echo "unexpected stub api endpoint: $endpoint" >&2; exit 98
  fi
  if [[ -n "$jq_expr" ]]; then
    jq -r "$jq_expr" "$src"
  else
    cat "$src"
  fi
  exit $?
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
  mkdir -p "$1/apps/web-platform/infra" "$1/scripts/lib" "$1/plugins/soleur/scripts"
  cp "$ROOT/scripts/lib/jump-holder.sh" "$1/scripts/lib/jump-holder.sh"
  printf 'locals {\n  jump_holder = "%s"\n}\n' "$2" > "$1/apps/web-platform/infra/tunnel.tf"
  cat > "$1/plugins/soleur/scripts/ci-head-verdict.sh" <<'VERDICT'
#!/usr/bin/env bash
printf 'SOLEUR_CI_HEAD_VERDICT state=%s pr=%s sha=deadbeef run=1 reason=%s\n' \
  "${STUB_VERDICT_STATE:-full-decided}" "${2:-0}" "${STUB_VERDICT_REASON:-ok}"
exit "${STUB_VERDICT_RC:-0}"
VERDICT
  chmod +x "$1/plugins/soleur/scripts/ci-head-verdict.sh"
}

run_case() { # <repo-dir> <stub-dir> <log-name> [extra-args...]
  local rdir="$1" sdir="$2" lname="$3"; shift 3
  local lfile="$TMP/${lname}"
  : > "$lfile"
  OUT="$(PATH="$STUB_BIN:$PATH" JDK_TEST=1 JDK_ROOT="$rdir" STUB_DIR="$sdir" STUB_LOG="$lfile" \
    APP_GH_TOKEN="APP_TOK" ISSUE_GH_TOKEN="ISSUE_TOK" KEEPER_RUN_URL="https://example.invalid/run/1" \
    GITHUB_EVENT_NAME="${CASE_EVENT:-workflow_dispatch}" \
    bash "$SCRIPT" "$@" 2>&1)"; RC=$?
}

DRAIN_VAL='web-1'

# ── 1. Inert branch (non-bastion holder) ─────────────────────────────────────────────────────
R_INERT="$TMP/repo-inert"; make_repo "$R_INERT" "web-3"
S_INERT="$TMP/stub-inert"; mkdir -p "$S_INERT"
run_case "$R_INERT" "$S_INERT" "log-inert"
assert_eq "inert: exits 0 when committed holder is not bastion" "$RC" 0
assert_contains "inert: emits status=inert holder=web-3" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=inert holder=web-3"
assert_eq "inert: makes zero gh calls" "$(wc -l < "$TMP/log-inert" | tr -d ' ')" 0

# ── 1b. Initial flip push transition (HEAD~1 != bastion, HEAD == bastion) ────────────────────
R_FLIP="$TMP/repo-flip"; make_repo "$R_FLIP" "web-3"
(
  cd "$R_FLIP" || exit 1
  git init -q
  git config user.name "Test"
  git config user.email "test@example.com"
  git add .
  git commit -q -m "before flip"
  printf 'locals {\n  jump_holder = "bastion"\n}\n' > apps/web-platform/infra/tunnel.tf
  git add apps/web-platform/infra/tunnel.tf
  git commit -q -m "J-b2 flip"
)
CASE_EVENT=push run_case "$R_FLIP" "$S_INERT" "log-flip"
assert_eq "initial-flip: exits 0 on push transitioning non-bastion -> bastion" "$RC" 0
assert_contains "initial-flip: emits awaiting_initial_rebase" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=awaiting_initial_rebase holder=bastion prev_holder=web-3"
assert_eq "initial-flip: makes zero gh calls" "$(wc -l < "$TMP/log-flip" | tr -d ' ')" 0

# Helper to seed a clean bastion fixture dir (with real JSON for --jq)
seed_happy() { # <dir>
  mkdir -p "$1"
  cat > "$1/pr_list.json" <<'JSON'
[{"number":14100,"headRefName":"feat-12867-jump-c-drain","baseRefName":"main","isCrossRepository":false,"headRepository":{"name":"soleur"},"headRepositoryOwner":{"login":"jikig-ai"}}]
JSON
  cat > "$1/pr_view.json" <<'JSON'
{"state":"OPEN","baseRefName":"main","headRefName":"feat-12867-jump-c-drain","mergeable":"MERGEABLE","isDraft":false,"isCrossRepository":false,"headRepository":{"name":"soleur"},"headRepositoryOwner":{"login":"jikig-ai"},"statusCheckRollup":[{"name":"CI","conclusion":"SUCCESS","status":"COMPLETED"}]}
JSON
  jq -nc --arg dv "$DRAIN_VAL" '[{"filename":"apps/web-platform/infra/tunnel.tf","patch":("@@ -40,1 +40,1 @@\n-  jump_holder            = \"bastion\"\n+  jump_holder            = \"" + $dv + "\"\n")}]' > "$1/pr_files.json"
  echo '[]' > "$1/open_issues.json"
  echo 0 > "$1/update_rc"
  echo "Updated branch" > "$1/update_out"
}

R_BAST="$TMP/repo-bastion"; make_repo "$R_BAST" "bastion"

# ── 2. Happy path (bastion holder, valid J-c PR on main) ─────────────────────────────────────
S_OK="$TMP/stub-ok"; seed_happy "$S_OK"
run_case "$R_BAST" "$S_OK" "log-ok"
assert_eq "happy: exits 0" "$RC" 0
assert_contains "happy: emits status=ok pr=14100 action=updated" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=ok pr=14100 action=updated"
assert_contains "happy: update-branch uses APP token" "$(cat "$TMP/log-ok")" "APP pr update-branch 14100"
assert_eq "happy: opens no issue" "$(grep -c 'issue create' "$TMP/log-ok" || true)" 0

# ── 2b. Already up to date ───────────────────────────────────────────────────────────────────
S_UP="$TMP/stub-up"; seed_happy "$S_UP"
echo 1 > "$S_UP/update_rc"
echo "Branch is already up to date" > "$S_UP/update_out"
run_case "$R_BAST" "$S_UP" "log-up"
assert_eq "already-up-to-date: exits 0" "$RC" 0
assert_contains "already-up-to-date: emits action=already_up_to_date" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=ok pr=14100 action=already_up_to_date"

# ── 2c. Fork PR spoofing: higher-numbered cross-repo PR is ignored; real J-c PR wins ─────────
S_FORK="$TMP/stub-fork"; seed_happy "$S_FORK"
cat > "$S_FORK/pr_list.json" <<'JSON'
[
  {"number":14100,"headRefName":"feat-12867-jump-c-drain","baseRefName":"main","isCrossRepository":false,"headRepository":{"name":"soleur"},"headRepositoryOwner":{"login":"jikig-ai"}},
  {"number":14999,"headRefName":"feat-12867-jump-c-drain","baseRefName":"main","isCrossRepository":true,"headRepository":{"name":"soleur"},"headRepositoryOwner":{"login":"attacker"}}
]
JSON
run_case "$R_BAST" "$S_FORK" "log-fork"
assert_eq "fork-spoof: ignores cross-repo PR and updates real PR 14100" "$RC" 0
assert_contains "fork-spoof: emits status=ok pr=14100" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=ok pr=14100"

# ── 2d. Multiple same-repo drain PRs fail closed ─────────────────────────────────────────────
S_MULTI="$TMP/stub-multi"; seed_happy "$S_MULTI"
cat > "$S_MULTI/pr_list.json" <<'JSON'
[
  {"number":14100,"headRefName":"feat-12867-jump-c-drain","baseRefName":"main","isCrossRepository":false,"headRepository":{"name":"soleur"},"headRepositoryOwner":{"login":"jikig-ai"}},
  {"number":14101,"headRefName":"feat-12867-jump-e-drain","baseRefName":"main","isCrossRepository":false,"headRepository":{"name":"soleur"},"headRepositoryOwner":{"login":"jikig-ai"}}
]
JSON
run_case "$R_BAST" "$S_MULTI" "log-multi"
assert_eq "multiple-prs: exits 1" "$RC" 1
assert_contains "multiple-prs: fails closed as conflict" "$OUT" "reason=conflict pr=none detail=multiple-open-jump-drain-prs"

# ── 3. Failure path 1: conflict (update-branch failure) ──────────────────────────────────────
S_CONF="$TMP/stub-conf"; seed_happy "$S_CONF"
echo 1 > "$S_CONF/update_rc"
echo "merge conflict between base and head" > "$S_CONF/update_out"
run_case "$R_BAST" "$S_CONF" "log-conf"
assert_eq "conflict: exits 1" "$RC" 1
assert_contains "conflict: emits reason=conflict" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=conflict pr=14100"
assert_contains "conflict: opens action-required issue via ISSUE token" "$(cat "$TMP/log-conf")" "ISSUE issue create"

# ── 3b. Failure path 1b: wrong base branch (via --jc-pr) ─────────────────────────────────────
S_BASE="$TMP/stub-base"; seed_happy "$S_BASE"
sed -i 's/"baseRefName":"main"/"baseRefName":"feat-12867-jump-b2-flip"/' "$S_BASE/pr_view.json"
run_case "$R_BAST" "$S_BASE" "log-base" --jc-pr 14100
assert_eq "wrong-base: exits 1" "$RC" 1
assert_contains "wrong-base: emits reason=conflict" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=conflict pr=14100"
assert_eq "wrong-base: does not call update-branch" "$(grep -c 'pr update-branch' "$TMP/log-base" || true)" 0

# ── 4. Failure path 2: empty diff / does not set web-1 ───────────────────────────────────────
S_EMPTY="$TMP/stub-empty"; seed_happy "$S_EMPTY"
echo '[]' > "$S_EMPTY/pr_files.json"
run_case "$R_BAST" "$S_EMPTY" "log-empty"
assert_eq "empty-diff: exits 1" "$RC" 1
assert_contains "empty-diff: emits reason=empty_diff" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=empty_diff pr=14100"
assert_contains "empty-diff: opens action-required issue via ISSUE token" "$(cat "$TMP/log-empty")" "ISSUE issue create"
assert_eq "empty-diff: does not call update-branch" "$(grep -c 'pr update-branch' "$TMP/log-empty" || true)" 0

# ── 5. Failure path 3: red checks + workflow-command injection sanitization ────────────────────
S_RED="$TMP/stub-red"; seed_happy "$S_RED"
cat > "$S_RED/pr_view.json" <<'JSON'
{"state":"OPEN","baseRefName":"main","headRefName":"feat-12867-jump-c-drain","mergeable":"MERGEABLE","isDraft":false,"isCrossRepository":false,"headRepository":{"name":"soleur"},"headRepositoryOwner":{"login":"jikig-ai"},"statusCheckRollup":[{"name":"CI","conclusion":"SUCCESS","status":"COMPLETED"},{"name":"infra-validation\n::error::pwn","conclusion":"FAILURE","status":"COMPLETED"}]}
JSON
run_case "$R_BAST" "$S_RED" "log-red"
assert_eq "red-checks: exits 1" "$RC" 1
assert_contains "red-checks: emits reason=red_checks" "$OUT" "SOLEUR_JUMP_DRAIN_KEEPER status=failed reason=red_checks pr=14100"
assert_not_contains "red-checks: strips workflow-command ::error:: injection" "$OUT" "::error::pwn"
assert_contains "red-checks: opens action-required issue via ISSUE token" "$(cat "$TMP/log-red")" "ISSUE issue create"
assert_eq "red-checks: does not call update-branch" "$(grep -c 'pr update-branch' "$TMP/log-red" || true)" 0

# ── 5b. Draft PR, empty rollup, and STALE check all fail closed ──────────────────────────────
S_DRAFT="$TMP/stub-draft"; seed_happy "$S_DRAFT"
sed -i 's/"isDraft":false/"isDraft":true/' "$S_DRAFT/pr_view.json"
run_case "$R_BAST" "$S_DRAFT" "log-draft"
assert_eq "draft-pr: exits 1" "$RC" 1
assert_contains "draft-pr: fails closed as pr-is-draft" "$OUT" "reason=red_checks pr=14100 detail=pr-is-draft"

S_ZERO="$TMP/stub-zero"; seed_happy "$S_ZERO"
sed -i 's/"statusCheckRollup":\[.*\]/"statusCheckRollup":[]/' "$S_ZERO/pr_view.json"
run_case "$R_BAST" "$S_ZERO" "log-zero"
assert_eq "empty-rollup: exits 1" "$RC" 1
assert_contains "empty-rollup: fails closed as no-checks-reported" "$OUT" "detail=no-checks-reported"

S_STALE="$TMP/stub-stale"; seed_happy "$S_STALE"
sed -i 's/"conclusion":"SUCCESS"/"conclusion":"STALE"/' "$S_STALE/pr_view.json"
run_case "$R_BAST" "$S_STALE" "log-stale"
assert_eq "stale-check: exits 1" "$RC" 1
assert_contains "stale-check: fails closed on STALE conclusion" "$OUT" "reason=red_checks pr=14100 detail=red-CI"

STUB_VERDICT_STATE=stalled STUB_VERDICT_REASON=stale-head run_case "$R_BAST" "$S_OK" "log-stalled"
assert_eq "stalled-verdict: exits 1" "$RC" 1
assert_contains "stalled-verdict: fails closed when ci-head-verdict reports stalled" "$OUT" "reason=red_checks pr=14100 detail=ci-verdict-stalled-stale-head"

# ── 6. Trusted-author deduplication (bot/member matches; outsider-authored marker ignored) ───
S_DUP="$TMP/stub-dup"; seed_happy "$S_DUP"
echo '[]' > "$S_DUP/pr_files.json"
cat > "$S_DUP/open_issues.json" <<'JSON'
[
  {"number":14198,"user":{"login":"outsider","type":"User"},"author_association":"NONE","body":"<!-- soleur:jump-drain-keeper --> spoof"},
  {"number":14199,"user":{"login":"github-actions[bot]","type":"Bot"},"author_association":"NONE","body":"<!-- soleur:jump-drain-keeper --> real"}
]
JSON
run_case "$R_BAST" "$S_DUP" "log-dup"
assert_eq "dedupe: exits 1" "$RC" 1
assert_contains "dedupe: comments on bot-authored issue 14199, skipping outsider 14198" "$(cat "$TMP/log-dup")" "ISSUE issue comment 14199"
assert_eq "dedupe: does not open a duplicate issue" "$(grep -c 'issue create' "$TMP/log-dup" || true)" 0

S_OUT="$TMP/stub-out"; seed_happy "$S_OUT"
echo '[]' > "$S_OUT/pr_files.json"
cat > "$S_OUT/open_issues.json" <<'JSON'
[{"number":14198,"user":{"login":"outsider","type":"User"},"author_association":"NONE","body":"<!-- soleur:jump-drain-keeper --> spoof"}]
JSON
run_case "$R_BAST" "$S_OUT" "log-out"
assert_eq "dedupe-outsider: exits 1" "$RC" 1
assert_contains "dedupe-outsider: ignores outsider issue and creates fresh issue" "$(cat "$TMP/log-out")" "ISSUE issue create"
assert_eq "dedupe-outsider: does not comment on outsider issue" "$(grep -c 'issue comment' "$TMP/log-out" || true)" 0

# ── 6b. Input validation & xtrace refusal (#7797) ────────────────────────────────────────────
run_case "$R_BAST" "$S_OK" "log-badrepo" --repo "bad/repo/extra"
assert_eq "bad-repo: exits 2" "$RC" 2

XOUT="$(APP_GH_TOKEN="LIVE_TOK" bash -x "$SCRIPT" 2>&1)"; XRC=$?
assert_eq "xtrace-guard: refuses with exit 78 when token set under bash -x" "$XRC" 78
assert_contains "xtrace-guard: prints #7797 refusal message" "$XOUT" "refusing to trace with a live credential set"

# ── 7. Workflow shape contract ───────────────────────────────────────────────────────────────
WF_TEXT="$(cat "$WF")"
assert_contains "workflow: triggers on push to main" "$WF_TEXT" "branches:"
assert_contains "workflow: carries workflow_dispatch trigger" "$WF_TEXT" "workflow_dispatch:"
assert_contains "workflow: checks out fetch-depth 2 for initial flip detection" "$WF_TEXT" "fetch-depth: 2"
assert_contains "workflow: binds main-only infra-privileged environment" "$WF_TEXT" "environment: infra-privileged"
assert_contains "workflow: uses mint-infra-app-token" "$WF_TEXT" "uses: ./.github/actions/mint-infra-app-token"
assert_contains "workflow: checks committed jump holder before mint" "$WF_TEXT" "jump_holder_committed"
assert_contains "workflow: executes scripts/jump-drain-keeper.sh" "$WF_TEXT" "scripts/jump-drain-keeper.sh"
assert_contains "workflow: revokes App token on exit" "$WF_TEXT" "https://api.github.com/installation/token"

MIN_CASES=50
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'jump-drain-keeper: FAIL (only %d assertions ran; floor %d)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'jump-drain-keeper: FAIL (%d of %d assertions failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf 'jump-drain-keeper: PASS (%d assertions, 0 failed)\n' "$cases"
