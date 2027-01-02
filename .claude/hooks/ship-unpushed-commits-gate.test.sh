#!/usr/bin/env bash
# Fixture-based tests for ship-unpushed-commits-gate.sh. Asserts the hook
# blocks `gh pr merge` when local commits are ahead of origin/<branch> and
# fail-opens on every infra/edge case.
#
# Isolation pattern matches pre-merge-rebase.test.sh: each test builds its own
# tmp work-tree + tmp incidents root; INCIDENTS_REPO_ROOT redirects the jsonl
# off the operator's real .claude/.rule-incidents.jsonl.

set -euo pipefail
SUITE_TMP=$(mktemp -d)
[[ "$SUITE_TMP" == /* ]] || { echo "FATAL: SUITE_TMP is not absolute: $SUITE_TMP" >&2; exit 2; }
trap 'rm -rf "$SUITE_TMP"' EXIT

# Redirect incident telemetry into a per-suite sandbox BEFORE any case runs.
# Inline per-call `INCIDENTS_REPO_ROOT=… bash "$HOOK"` is what leaked here:
# it was set on some invocations and missed on others, which greps identically
# to full isolation. See the helper header.
# shellcheck disable=SC1091
. "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib/test-incident-sandbox.sh"

# Refuse before writing, rather than let an empty operand retarget a git write at whatever
# repository the caller happens to be standing in. `git -C ""` does NOT error — it silently
# operates on the current directory, which under TEST_GROUP=scripts is the developer's live
# worktree, whose `.git/config` is the SHARED file every worktree on the machine inherits.
#
# Rejects, beyond empty: bare `/` AND its aliases `//` and `/.` (a `/*` arm accepts all three, and
# `rm -rf "/"/*` is the worst outcome in this corpus — a one-character bypass of a stated
# rejection); any path containing `..`, which can resolve back inside the real repo; and
# /proc, /sys, /dev, because `/proc/self/cwd` is absolute, passes every other arm, and resolves
# to precisely "whatever repository the caller happens to be standing in".
#
# Still no `realpath`: it breaks on a symlinked /tmp, which this corpus uses. So a symlink to
# $HOME is ACCEPTED — stated here rather than left implied, because the arms above make this
# look like a containment check and it is not.
#
# The body below is a COPY. The canonical definition lives in
# plugins/soleur/test/test-helpers.sh; plugins/soleur/test/fixture-dir-operand-assert.test.sh
# asserts this copy is byte-equal to it. Do not reword it in one file only. #7652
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

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$SCRIPT_DIR/ship-unpushed-commits-gate.sh"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

PASS=0
FAIL=0
TOTAL=0

command -v jq >/dev/null 2>&1 || { echo "UNRESOLVED: jq missing — this suite asserted nothing; install jq"; exit 3; }
command -v git >/dev/null 2>&1 || { echo "UNRESOLVED: git missing — this suite asserted nothing; install git"; exit 3; }

init_git_repo() {
  local dir="$1"
  assert_fixture_dir "$dir"
  git -C "$dir" init -q; git -C "$dir" config maintenance.auto false  # no background git in a checksummed template
  git -C "$dir" symbolic-ref HEAD refs/heads/main
  git -C "$dir" config user.email test@test.local
  git -C "$dir" config user.name "Test User"
  git -C "$dir" config commit.gpgsign false
}

# Build a work-tree cloned from a fresh bare origin, on a feature branch
# tracking origin/<branch>, under <tmp>.
_build_synced_branch() {
  local tmp="$1" branch="$2"
  local work="$tmp/work" origin="$tmp/origin.git" incidents="$tmp/incidents"
  assert_fixture_dir "$tmp"
  mkdir -p "$work" "$incidents"
  git init -q --bare "$origin"; git -C "$origin" config receive.autogc false  # nor after a push into it
  init_git_repo "$work"
  echo "base" > "$work/file.txt"
  git -C "$work" add file.txt
  git -C "$work" commit -q -m "init"
  git -C "$work" remote add origin "$origin"
  git -C "$work" push -q origin main
  git -C "$work" checkout -q -b "$branch"
  echo "feature" > "$work/feat.txt"
  git -C "$work" add feat.txt
  git -C "$work" commit -q -m "feature work"
  # Push so origin/<branch> exists and tracking is current.
  git -C "$work" push -qu origin "$branch"
}

# Give <tmp> its own synced branch. Echoes "$work $origin $incidents" to stdout.
# The build costs about 15 git commands, and the table cases ask for the same branch once per row, so the
# last build is kept in $tpl, which no case ever sees: every row gets a private copy, whose origin URL (the
# only absolute path in it) is pointed at its own bare repo. `branch` is written last, so a build that died
# half way is never copied. Kept in files because every caller runs this in a subshell.
# A row that writes to the template would change every later row: _tpl_check notes that in $SUITE_TMP/tpl-changed
# (before a rebuild and at the end of the suite), and the suite then fails.
_tpl_sum() { ( cd "$1/tree" && { find . -printf '%P %m %y %l\n'; find . -type f -exec cksum {} +; } | LC_ALL=C sort ) | cksum; }
_tpl_check() { [[ ! -f "$1/branch" || "$(_tpl_sum "$1")" == "$(<"$1/sum")" ]] || : > "$SUITE_TMP/tpl-changed"; }
make_synced_branch() {
  local tmp="$1" branch="$2" tpl="$SUITE_TMP/synced-template"
  local work="$tmp/work" origin="$tmp/origin.git" incidents="$tmp/incidents"
  assert_fixture_dir "$tmp"
  assert_fixture_dir "$tpl"
  if [[ ! -f "$tpl/branch" || "$(<"$tpl/branch")" != "$branch" ]]; then
    _tpl_check "$tpl"
    rm -rf "$tpl"
    mkdir -p "$tpl/tree"
    _build_synced_branch "$tpl/tree" "$branch"
    rm -f "$tpl/tree/work/.git/hooks/"*.sample "$tpl/tree/origin.git/hooks/"*.sample  # inert; 28 files a copy
    _tpl_sum "$tpl" > "$tpl/sum"
    printf '%s\n' "$branch" > "$tpl/branch"
  fi
  cp -a "$tpl/tree/." "$tmp/"
  git -C "$work" remote set-url origin "$origin"
  echo "$work $origin $incidents"
}


# The canonical graph depends on <hints_json> alone, so node runs again only when that value changes, not
# on every call. The caller's shell holds the key and hash; the bytes are in $SUITE_TMP/approved-graph.json.
_GRAPH_HINTS=""
_GRAPH_HASH=""
write_orchestrated_authority() {
  local work="$1" branch="$2" hints_json="$3"
  local state="$work/.git/soleur-session-state/feature-orchestrator/run-test"
  local graph_hash envelope_hash
  envelope_hash="abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789"
  mkdir -p "$state" "$work/.soleur"
  cat > "$state/candidate-graph.json" <<JSON
{"schema_version":1,"origin":{"design_path":"test/design.md","design_sha256":"175d5be0fedfc5eda4816b64eafc4607265eef1daae98755e5f4364f55a8ce2f","parent_issue":null},"nodes":[{"id":"x","title":"x","scope":"x","exclusions":[],"depends_on":[],"file_hints":$hints_json,"acceptance":["x"],"shared_resources":[]}]}
JSON
  if [[ -z "$_GRAPH_HASH" || "$_GRAPH_HINTS" != "$hints_json" ]]; then
    _GRAPH_HASH=""
    node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/feature-orchestrator.mjs" canonicalize --graph "$state/candidate-graph.json" --out "$SUITE_TMP/approved-graph.json" >/dev/null
    _GRAPH_HASH=$(sha256sum "$SUITE_TMP/approved-graph.json" | awk '{print $1}')
    _GRAPH_HINTS="$hints_json"
  fi
  local approved="$state/approved-graph.json"
  assert_fixture_dir "$approved"
  [[ "$(sha256sum < "$SUITE_TMP/approved-graph.json")" == "$_GRAPH_HASH "* ]] || : > "$SUITE_TMP/tpl-changed"
  cp "$SUITE_TMP/approved-graph.json" "$approved"
  graph_hash="$_GRAPH_HASH"
  cat > "$state/journal.json" <<JSON
{"schema_version":1,"run_id":"run-test","graph_hash":"$graph_hash","graph_path":"$state/approved-graph.json","nodes":{"x":{"id":"x","state":"active","branch":"$branch","dispatch_id":"fixture-dispatch","dispatch_envelope_sha256":"$envelope_hash"}},"ledger":{"active_slots_reserved":1,"approved_dispatch_count":1},"reconciliation_events":[],"terminal_receipts":[]}
JSON
  cat > "$work/.soleur/orchestrated-child.json" <<JSON
{"schema_version":1,"orchestrator_run_id":"run-test","orchestrator_node_id":"x","orchestrator_dispatch_id":"fixture-dispatch","orchestrator_envelope_sha256":"$envelope_hash","orchestrator_graph_hash":"$graph_hash","orchestrator_branch":"$branch","orchestrator_file_hints":$hints_json,"orchestrator_exclusions":[]}
JSON
}

write_mock_gh_pr_view() {
  local tmp="$1" branch="$2" base="${3:-main}"
  local head
  head=$(git -C "$tmp/work" rev-parse HEAD)
  mkdir -p "$tmp/bin"
  cat > "$tmp/bin/gh" <<SH
#!/usr/bin/env bash
if [[ "\$1" == "pr" && "\$2" == "view" ]]; then
  printf '%s\n' '{"headRefName":"$branch","headRefOid":"$head","baseRefName":"$base"}'
  exit 0
fi
exit 1
SH
  chmod +x "$tmp/bin/gh"
}

make_payload() {
  local cwd="$1" cmd="$2"
  jq -nc --arg c "$cwd" --arg x "$cmd" '{tool_input: {command: $x}, cwd: $c}'
}

# assert_deny <name> <incidents_root> <stdout> <exit_code>
assert_deny() {
  local name="$1" incidents="$2" out="$3" exit_code="$4"
  local decision jsonl seen_rule seen_event count
  decision=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // ""' 2>/dev/null || echo "")
  jsonl="$incidents/.claude/.rule-incidents.jsonl"
  if [[ ! -f "$jsonl" ]]; then
    echo "FAIL: $name (no incidents jsonl at $jsonl; exit=$exit_code decision=$decision)"
    FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); return
  fi
  count=$(wc -l < "$jsonl")
  count="${count//[[:space:]]/}"  # BSD wc pads
  # One jq for both fields of the first row, then builtins: this runs once per deny row.
  { read -r seen_rule; read -r seen_event; } < <(jq -r '.rule_id, .event_type' < "$jsonl") || true
  if [[ "$exit_code" -eq 0 && "$decision" == "deny" && "$count" == "1" \
        && "$seen_rule" == "wg-ship-push-before-merge" && "$seen_event" == "deny" ]]; then
    echo "PASS: $name"
    PASS=$((PASS + 1))
  else
    echo "FAIL: $name"
    echo "  exit=$exit_code decision=$decision count=$count rule=$seen_rule event=$seen_event"
    echo "  expected: rule=wg-ship-push-before-merge event=deny count=1 decision=deny"
    FAIL=$((FAIL + 1))
  fi
  TOTAL=$((TOTAL + 1))
}

# assert_pass <name> <incidents_root> <stdout> <exit_code>
# Hook exits 0 with EITHER empty output OR additionalContext JSON (no deny).
assert_pass() {
  local name="$1" incidents="$2" out="$3" exit_code="$4"
  local decision jsonl
  decision=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // ""' 2>/dev/null || echo "")
  jsonl="$incidents/.claude/.rule-incidents.jsonl"
  local denied_rows=0
  if [[ -f "$jsonl" ]]; then
    denied_rows=$(grep -c '"event_type":"deny"' "$jsonl" 2>/dev/null || true)
  fi
  if [[ "$exit_code" -eq 0 && "$decision" != "deny" && "$denied_rows" -eq 0 ]]; then
    echo "PASS: $name"
    PASS=$((PASS + 1))
  else
    echo "FAIL: $name"
    echo "  exit=$exit_code decision=$decision denied_rows=$denied_rows"
    FAIL=$((FAIL + 1))
  fi
  TOTAL=$((TOTAL + 1))
}

# _reason <stdout> — the deny reason, or empty.
_reason() { jq -r '.hookSpecificOutput.permissionDecisionReason // ""' <<<"$1" 2>/dev/null || true; }

# _check <name> <ok:0|1> <detail> — one extra assertion row beside assert_pass/assert_deny.
_check() {
  if [[ "$2" == 1 ]]; then
    echo "PASS: $1"; PASS=$((PASS + 1))
  else
    echo "FAIL: $1: $3"; FAIL=$((FAIL + 1))
  fi
  TOTAL=$((TOTAL + 1))
}

run_hook() {
  local incidents="$1" payload="$2"
  INCIDENTS_REPO_ROOT="$incidents" printf '%s' "$payload" | "$HOOK" 2>/dev/null
}

# --- T1: unpushed commits → DENY -----------------------------------------
# --- T18: deterministic orchestrated branch without metadata → DENY -------
t18_orchestrated_missing_metadata_deny() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-missing-metadata")
  assert_fixture_dir "$work"
  write_mock_gh_pr_view "$tmp" "feat-orc-missing-metadata"
  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 135 --squash --auto")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T18 orchestrated branch missing metadata" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T19: orchestrated PR with non-main base → DENY ------------------------
t19_orchestrated_wrong_base_deny() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-wrong-base")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orc-wrong-base" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orc-wrong-base" "release"
  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 136 --squash --auto")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T19 orchestrated non-main base" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

t1_unpushed_commits_deny() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-unpushed")
  assert_fixture_dir "$work"
  # Add a local commit AFTER the initial push; do not push.
  echo "fix" > "$work/fix.txt"
  git -C "$work" add fix.txt
  git -C "$work" commit -q -m "the actual fix"

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 123 --squash --auto")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T1 unpushed commits" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T2: clean state → PASS ----------------------------------------------
t2_clean_state_pass() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-clean")
  assert_fixture_dir "$work"
  # No local commits ahead of origin/<branch>.

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 124 --squash --auto")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_pass "T2 clean state" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T3: on main → PASS (fail-open) --------------------------------------
t3_on_main_pass() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  git -C "$work" commit -q --allow-empty -m "init"
  # Stay on main.

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 125 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_pass "T3 on main" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T4: detached HEAD → PASS (fail-open) --------------------------------
t4_detached_head_pass() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  echo a > "$work/a"
  git -C "$work" add a
  git -C "$work" commit -q -m "first"
  echo b > "$work/b"
  git -C "$work" add b
  git -C "$work" commit -q -m "second"
  # Detach.
  local sha
  sha=$(git -C "$work" rev-parse HEAD)
  git -C "$work" checkout -q "$sha"

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 126 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_pass "T4 detached HEAD" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T5: no upstream tracking → PASS (fail-open) -------------------------
t5_no_upstream_pass() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  git -C "$work" commit -q --allow-empty -m "init"
  git -C "$work" checkout -q -b feat-lonely
  # No remote, no upstream.

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 127 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_pass "T5 no upstream" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T6: non-merge command → PASS (no-op early exit) ---------------------
t6_non_merge_command_pass() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-status")
  assert_fixture_dir "$work"
  echo "x" > "$work/x.txt"
  git -C "$work" add x.txt
  git -C "$work" commit -q -m "local only"

  local payload out exit_code=0
  payload=$(make_payload "$work" "git status")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_pass "T6 non-merge command (unpushed but irrelevant)" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T7: chained command form → DENY -------------------------------------
t7_chained_command_deny() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-chained")
  assert_fixture_dir "$work"
  echo "fix" > "$work/fix.txt"
  git -C "$work" add fix.txt
  git -C "$work" commit -q -m "the fix"

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr ready 128 && gh pr merge 128 --squash --auto")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T7 chained && gh pr merge" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T7b: rtk-prefixed merge → DENY (#10248) --------------------------------
t7b_rtk_prefixed_merge_deny() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-rtk")
  assert_fixture_dir "$work"
  echo "fix" > "$work/fix.txt"
  git -C "$work" add fix.txt
  git -C "$work" commit -q -m "the fix"

  local payload out exit_code=0
  payload=$(make_payload "$work" "rtk gh pr merge 128 --squash --auto")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T7b rtk gh pr merge denies (#10248)" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T8: substring false-positive in echo string → PASS ------------------
t8_substring_false_positive_pass() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-echoes")
  assert_fixture_dir "$work"
  echo "fix" > "$work/fix.txt"
  git -C "$work" add fix.txt
  git -C "$work" commit -q -m "local commit"

  local payload out exit_code=0
  # The literal `gh pr merge` is INSIDE an echo string, not at start-of-cmd.
  payload=$(make_payload "$work" "echo 'gh pr merge example'")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_pass "T8 substring not anchored" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T9: fetch network failure → DENY (fail-closed) ----------------------
# The fail-open path here would re-introduce the silent-miss class this gate
# exists to prevent (stale tracking ref → rev-list = 0 → unpushed merge).
# The deny prompts the operator to fetch manually.
t9_fetch_failure_deny() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-no-net")
  assert_fixture_dir "$work"
  echo "fix" > "$work/fix.txt"
  git -C "$work" add fix.txt
  git -C "$work" commit -q -m "local commit"
  # Repoint origin to an unreachable URL so `git fetch origin <branch>` fails.
  git -C "$work" remote set-url origin /nonexistent/path/to/repo.git

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 129 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T9 fetch failure fail-closed" "$incidents" "$out" "$exit_code"
  # Additionally verify the deny reason references fetch — distinguishes the
  # fetch-fail deny path from the unpushed-commits deny path.
  local reason
  reason=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""' 2>/dev/null || echo "")
  if [[ "$reason" == *"git fetch"* ]]; then
    echo "  (T9 deny reason cites fetch failure)"
  else
    echo "  FAIL: T9 deny reason does not cite fetch failure: '$reason'"
    FAIL=$((FAIL + 1))
  fi
  rm -rf "$tmp"
}

# --- T10: settings.json structural validity (integration) ----------------
# settings.json and the hook's registration are repo-owned: their absence is a
# defect in the tree, so it FAILs rather than skips (#8616 taxonomy).
t10_settings_json_valid() {
  local settings="$REPO_ROOT/.claude/settings.json"
  if [[ ! -f "$settings" ]]; then
    echo "FAIL: T10 settings.json not found"
    FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1))
    return
  fi
  if ! grep -q "ship-unpushed-commits-gate.sh" "$settings"; then
    echo "FAIL: T10 ship-unpushed-commits-gate.sh is not registered in settings.json"
    FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1))
    return
  fi
  if jq . "$settings" > /dev/null 2>&1; then
    echo "PASS: T10 settings.json structural validity"
    PASS=$((PASS + 1))
  else
    echo "FAIL: T10 settings.json failed jq parse"
    FAIL=$((FAIL + 1))
  fi
  TOTAL=$((TOTAL + 1))
}

# --- T11: hook ordering (integration) ------------------------------------
# Confirms the unpushed-commits-gate hook is listed AFTER pre-merge-rebase.sh.
t11_hook_ordering() {
  local settings="$REPO_ROOT/.claude/settings.json"
  if [[ ! -f "$settings" ]]; then
    echo "FAIL: T11 settings.json not found"
    FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1))
    return
  fi
  if ! grep -q "ship-unpushed-commits-gate.sh" "$settings"; then
    echo "FAIL: T11 ship-unpushed-commits-gate.sh is not registered in settings.json"
    FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1))
    return
  fi
  # Extract Bash-matcher hook commands in document order.
  local order
  order=$(jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[].command' "$settings" 2>/dev/null)
  local rebase_line ship_line
  rebase_line=$(printf '%s\n' "$order" | grep -n "pre-merge-rebase.sh" | head -1 | cut -d: -f1) || true
  ship_line=$(printf '%s\n' "$order" | grep -n "ship-unpushed-commits-gate.sh" | head -1 | cut -d: -f1) || true
  if [[ -n "$rebase_line" && -n "$ship_line" && "$ship_line" -gt "$rebase_line" ]]; then
    echo "PASS: T11 hook ordering (ship-unpushed-commits-gate after pre-merge-rebase)"
    PASS=$((PASS + 1))
  else
    echo "FAIL: T11 hook ordering rebase=$rebase_line ship=$ship_line"
    FAIL=$((FAIL + 1))
  fi
  TOTAL=$((TOTAL + 1))

  # Same ordering obligation in the Devin registry (#8205): the ^exec$ block
  # mirrors the settings Bash set and must keep the same sequence. Absence of
  # the registration is a FAIL, not a skip — T2 in devin-matcher-parity covers
  # presence, but inside this suite a silent skip would read as green.
  local devin_cfg="$REPO_ROOT/.devin/config.json"
  if [[ ! -f "$devin_cfg" ]] || ! grep -q "ship-unpushed-commits-gate.sh" "$devin_cfg"; then
    echo "FAIL: T11b ship-unpushed-commits-gate.sh missing from .devin/config.json"
    FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1))
  else
    order=$(jq -r '.hooks.PreToolUse[] | select(.matcher == "^exec$") | .hooks[].command' "$devin_cfg" 2>/dev/null)
    rebase_line=$(printf '%s\n' "$order" | grep -n "pre-merge-rebase.sh" | head -1 | cut -d: -f1) || true
    ship_line=$(printf '%s\n' "$order" | grep -n "ship-unpushed-commits-gate.sh" | head -1 | cut -d: -f1) || true
    if [[ -n "$rebase_line" && -n "$ship_line" && "$ship_line" -gt "$rebase_line" ]]; then
      echo "PASS: T11b .devin hook ordering (ship-unpushed-commits-gate after pre-merge-rebase)"
      PASS=$((PASS + 1))
    else
      echo "FAIL: T11b .devin hook ordering rebase=$rebase_line ship=$ship_line"
      FAIL=$((FAIL + 1))
    fi
    TOTAL=$((TOTAL + 1))
  fi
}

# --- T12: emit_incident prefix length ≤50 chars --------------------------
t12_emit_incident_prefix_length() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-prefix")
  assert_fixture_dir "$work"
  echo "fix" > "$work/fix.txt"
  git -C "$work" add fix.txt
  git -C "$work" commit -q -m "local"

  local payload exit_code=0
  payload=$(make_payload "$work" "gh pr merge 130 --squash")
  printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" >/dev/null 2>/dev/null || exit_code=$?
  local jsonl="$incidents/.claude/.rule-incidents.jsonl"
  if [[ -f "$jsonl" ]]; then
    local plen
    plen=$(jq -r '.rule_text_prefix | length' < "$jsonl" | head -1)
    if [[ "$plen" -le 50 ]]; then
      echo "PASS: T12 emit_incident prefix length ($plen ≤ 50)"
      PASS=$((PASS + 1))
    else
      echo "FAIL: T12 emit_incident prefix length ($plen > 50)"
      FAIL=$((FAIL + 1))
    fi
  else
    echo "FAIL: T12 no incidents jsonl"
    FAIL=$((FAIL + 1))
  fi
  TOTAL=$((TOTAL + 1))
  rm -rf "$tmp"
}

# --- T13: emit_incident INCIDENTS_REPO_ROOT redirect ---------------------
t13_incidents_redirect() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-redirect")
  assert_fixture_dir "$work"
  echo "fix" > "$work/fix.txt"
  git -C "$work" add fix.txt
  git -C "$work" commit -q -m "local"

  local payload exit_code=0
  payload=$(make_payload "$work" "gh pr merge 131 --squash")
  printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" >/dev/null 2>/dev/null || exit_code=$?
  if [[ -f "$incidents/.claude/.rule-incidents.jsonl" ]]; then
    echo "PASS: T13 INCIDENTS_REPO_ROOT redirect lands in tmp"
    PASS=$((PASS + 1))
  else
    echo "FAIL: T13 jsonl not at $incidents/.claude/.rule-incidents.jsonl"
    FAIL=$((FAIL + 1))
  fi
  TOTAL=$((TOTAL + 1))
  rm -rf "$tmp"
}

# --- T14: stdout JSON not corrupted by git progress (R5) -----------------
t14_stdout_json_clean() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-clean-stdout")
  assert_fixture_dir "$work"
  echo "fix" > "$work/fix.txt"
  git -C "$work" add fix.txt
  git -C "$work" commit -q -m "local"

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 132 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  # Validate stdout is exactly one JSON object.
  if printf '%s' "$out" | jq -e . >/dev/null 2>&1; then
    echo "PASS: T14 stdout is valid JSON (no git progress leak)"
    PASS=$((PASS + 1))
  else
    echo "FAIL: T14 stdout failed jq parse"
    echo "  stdout='${out:0:200}...'"
    FAIL=$((FAIL + 1))
  fi
  TOTAL=$((TOTAL + 1))
  rm -rf "$tmp"
}

# --- T15 (#5192): commit-body `gh pr merge` does NOT fire → PASS ----------
# Unpushed commits exist (gate WOULD deny if the trigger grep ran on the raw
# command), but the trigger phrase lives only inside the -m message body, which
# the strip blanks before detection.
t15_commit_body_fp_pass() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-fp")
  assert_fixture_dir "$work"
  echo "fix" > "$work/fix.txt"
  git -C "$work" add fix.txt
  git -C "$work" commit -q -m "the actual fix"

  local payload out exit_code=0
  payload=$(make_payload "$work" $'git add . && git commit -m "ship note\ngh pr merge must not be hand-rolled\n"')
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_pass "T15 commit-body gh pr merge does not fire (#5192)" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T16/T17: `gh pr merge --disable-auto` is not a merge (#13441 retrospective, proposal w1) ---------
# Disarming auto-merge BEFORE pushing a CI fix is the order review-evidence-comment.md requires, so a disarm
# must pass with unpushed commits. Only an invocation whose sole flag is `--disable-auto` (plus -R/--repo
# <value>) is a disarm; a merge flag beside it, a value-taking flag swallowing it, or a second real merge keeps
# the gate live.
_t16_unpushed_fixture() {
  local tmp="$1" branch="$2"
  read -r work origin incidents < <(make_synced_branch "$tmp" "$branch")
  assert_fixture_dir "$work"
  echo "fix" > "$work/fix.txt"
  git -C "$work" add fix.txt
  git -C "$work" commit -q -m "the actual fix"
  echo "$work $incidents"
}

t16_disarm_with_unpushed_pass() {
  local cmd
  for cmd in "gh pr merge 123 --disable-auto" \
             "gh pr merge --disable-auto" \
             "gh pr merge 123 --disable-auto -R jikig-ai/soleur" \
             "gh pr merge 123 --disable-auto; gh pr merge 124 --disable-auto"; do
    local tmp work incidents out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work incidents < <(_t16_unpushed_fixture "$tmp" "feat-disarm")
    out=$(printf '%s' "$(make_payload "$work" "$cmd")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    assert_pass "T16 disarm with unpushed commits [$cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}

t17_disarm_lookalikes_deny() {
  local cmd
  # shellcheck disable=SC2016  # command rows are literal inputs, never expanded here
  for cmd in "gh pr merge 123 --subject --disable-auto" \
             "gh pr merge 123 --disable-auto --squash" \
             "gh pr merge 123 --disable-auto && gh pr merge 123 --squash" \
             "gh pr merge 123 --squash # --disable-auto" \
             "gh pr merge 123 --disable-auto & gh pr merge 123 --squash" \
             "gh pr merge 123 --disable-auto; (gh pr merge 123 --squash)" \
             "gh pr merge 123 --disable-auto; bash -c 'gh pr merge 123 --squash'" \
             "gh pr merge 123 '--squash' '--subject' --disable-auto" \
             'gh pr merge 123 --disable-auto "$(gh pr merge 124 --squash)"' \
             "gh pr merge 123 --disable-auto -R a&gh pr merge 123 --squash" \
             "git status && gh pr merge 123 --disable-auto"; do
    local tmp work incidents out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work incidents < <(_t16_unpushed_fixture "$tmp" "feat-disarm-lookalike")
    out=$(printf '%s' "$(make_payload "$work" "$cmd")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    assert_deny "T17 disarm lookalike still gated [$cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}

# --- T17b: a refused command carrying `--disable-auto` names the bare disarm (r13707 proposal P1) --------
# "before queuing auto-merge" read as "a disarm needs a pushed branch", so an agent pushed with auto-merge
# armed. The sentence comes from lib/incidents.sh merge_disarm_hint and sits between the base reason and
# the `Unpushed commits:` list; the WHOLE sentence is pinned so a hook that drops the call is caught.
# Rows: (a) piped disarm -> deny + sentence; (b) `--squash --auto` -> deny, no sentence; (c') `$PR`
# disarm -> deny + sentence. The bare disarm staying allowed is T16.
T17B_HINT=' A disarm passes this gate only as a command of its own: `gh pr merge <N> --disable-auto` with a literal PR number (no `$`), optionally `-R owner/repo`, `>/dev/null`, `2>&1`. No pipe, no quotes, no other command on the line. Run that alone first; do not commit or push to get past this.'
t17b_disarm_hint() {
  local cmd want tmp work incidents out exit_code reason
  # shellcheck disable=SC2016  # command rows are literal inputs, never expanded here
  for cmd in "gh pr merge 7 --disable-auto 2>&1 | grep -v x" \
             "gh pr merge 7 --squash --auto" \
             'gh pr merge $PR --disable-auto'; do
    want=1; [[ "$cmd" == *"--squash --auto" ]] && want=0
    exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work incidents < <(_t16_unpushed_fixture "$tmp" "feat-disarm-hint")
    out=$(printf '%s' "$(make_payload "$work" "$cmd")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    assert_deny "T17b refused with an unpushed commit [$cmd]" "$incidents" "$out" "$exit_code"
    reason=$(jq -r '.hookSpecificOutput.permissionDecisionReason // ""' <<<"$out" 2>/dev/null || true)
    if [[ "$want" == 1 ]]; then
      if [[ "$reason" == *"before queuing auto-merge.${T17B_HINT}"$'\n\nUnpushed commits:\n'* \
            && "$reason" == *"local commit(s) not pushed"* ]]; then
        echo "PASS: T17b reason carries the full disarm sentence before the commit list [$cmd]"; PASS=$((PASS + 1))
      else
        echo "FAIL: T17b reason lacks the full disarm sentence [$cmd]: $reason"; FAIL=$((FAIL + 1))
      fi
    else
      if [[ "$reason" == *"local commit(s) not pushed"* && "$reason" != *"as a command of its own"* ]]; then
        echo "PASS: T17b reason carries no disarm sentence [$cmd]"; PASS=$((PASS + 1))
      else
        echo "FAIL: T17b reason carries the disarm sentence or lost its base text [$cmd]: $reason"; FAIL=$((FAIL + 1))
      fi
    fi
    TOTAL=$((TOTAL + 1))
    rm -rf "$tmp"
  done
}

# --- T17c: the fetch-failed deny carries the disarm sentence too (F4) ------------------------------------
# origin/<branch> exists but origin is unreachable: the gate denies with "git fetch ... && git push
# manually". A piped disarm refused there must learn the bare disarm, or it pushes with auto-merge armed.
# Control: the same fixture with `--squash` (no `--disable-auto`) carries no sentence.
t17c_fetch_failed_disarm_hint() {
  local cmd tmp work origin incidents out exit_code reason ok
  for cmd in "gh pr merge 7 --disable-auto 2>&1 | grep -v x" \
             "gh pr merge 7 --squash 2>&1 | grep -v x"; do
    exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-no-net-hint")
    assert_fixture_dir "$work"
    git -C "$work" remote set-url origin /nonexistent/path/to/repo.git
    out=$(printf '%s' "$(make_payload "$work" "$cmd")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    assert_deny "T17c fetch failure refused [$cmd]" "$incidents" "$out" "$exit_code"
    reason=$(jq -r '.hookSpecificOutput.permissionDecisionReason // ""' <<<"$out" 2>/dev/null || true)
    ok=0
    if [[ "$cmd" == *"--disable-auto"* ]]; then
      [[ "$reason" == *"git fetch origin feat-no-net-hint"*"failed"* && "$reason" == *"${T17B_HINT}" ]] && ok=1
      echo "$([[ $ok == 1 ]] && echo PASS || echo FAIL): T17c fetch-failed deny ends with the full disarm sentence [$cmd]$([[ $ok == 1 ]] || echo ": $reason")"
    else
      [[ "$reason" == *"git fetch origin feat-no-net-hint"*"failed"* && "$reason" != *"as a command of its own"* ]] && ok=1
      echo "$([[ $ok == 1 ]] && echo PASS || echo FAIL): T17c fetch-failed deny carries no sentence without --disable-auto [$cmd]$([[ $ok == 1 ]] || echo ": $reason")"
    fi
    if [[ $ok == 1 ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); fi
    TOTAL=$((TOTAL + 1))
    rm -rf "$tmp"
  done
}

# --- T17d: every deny in the hook is built by _deny_json, the one site that appends the hint (F4) ---------
# On the comment-stripped hook source: exactly one `permissionDecisionReason` and one `permissionDecision:`
# key, both inside the `_deny_json() {` body, which also calls merge_disarm_hint; every deny site is a
# `_deny_json '…'` call (7 today: orchestrated state, fetch failed, remote branch gone, missing metadata,
# binding, scope, unpushed commits).
t17d_every_deny_uses_helper() {
  local src body_start body_end n_reason reason_ln n_dec dec_ln n_calls n_hint ok
  src=$(sed -E 's/^[[:space:]]*#.*$//' "$HOOK")
  body_start=$(grep -nE '^_deny_json\(\) \{$' <<<"$src" | head -1 | cut -d: -f1 || true)
  body_end=""
  [[ -n "$body_start" ]] && body_end=$(awk -v s="$body_start" 'NR > s && /^\}$/ { print NR; exit }' <<<"$src")
  n_reason=$(grep -c 'permissionDecisionReason' <<<"$src" || true)
  reason_ln=$(grep -n 'permissionDecisionReason' <<<"$src" | head -1 | cut -d: -f1 || true)
  n_dec=$(grep -cE 'permissionDecision:' <<<"$src" || true)
  dec_ln=$(grep -nE 'permissionDecision:' <<<"$src" | head -1 | cut -d: -f1 || true)
  n_hint=$(awk -v s="${body_start:-0}" -v e="${body_end:-0}" 'NR > s && NR < e && /merge_disarm_hint "\$CMD"/' <<<"$src" | grep -c . || true)
  n_calls=$(grep -cE "^[[:space:]]*_deny_json '" <<<"$src" || true)
  ok=0
  if [[ -n "$body_start" && -n "$body_end" \
        && "$n_reason" == 1 && "$reason_ln" -gt "$body_start" && "$reason_ln" -lt "$body_end" \
        && "$n_dec" == 1 && "$dec_ln" -gt "$body_start" && "$dec_ln" -lt "$body_end" \
        && "$n_hint" == 1 && "$n_calls" == 7 ]]; then
    ok=1
  fi
  if [[ $ok == 1 ]]; then
    echo "PASS: T17d every deny is a _deny_json call (7) and the helper alone emits the reason + hint"; PASS=$((PASS + 1))
  else
    echo "FAIL: T17d deny assembly: body=$body_start-$body_end reason=$n_reason@$reason_ln decision=$n_dec@$dec_ln hint=$n_hint calls=$n_calls"
    FAIL=$((FAIL + 1))
  fi
  TOTAL=$((TOTAL + 1))
}

# --- T20: orchestrated-child out-of-scope diff → DENY --------------------
t20_orchestrated_scope_deny() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-deny")
  assert_fixture_dir "$work"
  mkdir -p "$work/.soleur"
  cat > "$work/.soleur/orchestrated-child.json" <<'JSON'
{"schema_version":1,"orchestrator_run_id":"run-test","orchestrator_node_id":"x","orchestrator_graph_hash":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","orchestrator_branch":"feat-orchestrated-deny","orchestrator_file_hints":["x/"],"orchestrator_exclusions":[]}
JSON
  write_orchestrated_authority "$work" "feat-orchestrated-deny" '["x/"]'
  write_mock_gh_pr_view "$tmp" "feat-orchestrated-deny"
  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 133 --squash --auto")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T20 orchestrated out-of-scope diff" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T21: orchestrated-child in-scope diff → PASS + artifact --------------
t21_orchestrated_scope_pass() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-pass")
  assert_fixture_dir "$work"
  mkdir -p "$work/.soleur"
  cat > "$work/.soleur/orchestrated-child.json" <<'JSON'
{"schema_version":1,"orchestrator_run_id":"run-test","orchestrator_node_id":"x","orchestrator_graph_hash":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","orchestrator_branch":"feat-orchestrated-pass","orchestrator_file_hints":["feat.txt"],"orchestrator_exclusions":[]}
JSON
  write_orchestrated_authority "$work" "feat-orchestrated-pass" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orchestrated-pass"
  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 134 --squash --auto")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_pass "T21 orchestrated in-scope diff" "$incidents" "$out" "$exit_code"
  if [[ -f "$work/.soleur/orchestrated-scope-verification.json" ]] && grep -q '"ok":true' "$work/.soleur/orchestrated-scope-verification.json"; then
    echo "PASS: T21 scope verification artifact"
    PASS=$((PASS + 1))
  else
    echo "FAIL: T21 scope verification artifact missing/not ok"
    FAIL=$((FAIL + 1))
  fi
  TOTAL=$((TOTAL + 1))
  rm -rf "$tmp"
}

# --- T22: orchestrated-child chained merge target → DENY -------------------
# A valid child merge named last must not validate an unrelated merge earlier in
# the same shell command. Conservative denial is required whenever one command
# carries more than one merge target.
t22_orchestrated_chained_target_deny() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-chain")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orchestrated-chain" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orchestrated-chain"
  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 999 --squash --auto; gh pr merge 134 --squash --auto")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T22 orchestrated chained merge target" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T23: non-numeric chained merge target → DENY --------------------------
# Counting only numeric targets is insufficient: a non-numeric first merge is
# still a merge invocation and must make the whole command unbindable.
t23_orchestrated_nonnumeric_chain_deny() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-nonnumeric")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orchestrated-nonnumeric" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orchestrated-nonnumeric"
  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge victim-branch --squash --auto; gh pr merge 134 --squash --auto")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T23 orchestrated non-numeric chained target" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T24: numeric-looking non-number merge target → DENY -------------------
# `134x` must not validate as PR 134: the numeric target needs a shell-token
# boundary, not merely a digit prefix.
t24_orchestrated_numeric_prefix_deny() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-numeric-prefix")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orchestrated-numeric-prefix" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orchestrated-numeric-prefix"
  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 134x --squash --auto")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T24 orchestrated numeric-prefix target" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T25: chained globally-qualified gh merge target → DENY ----------------
# Counting literal `gh pr merge` text cannot prove what a chained command will
# execute: global gh flags can move `pr merge` later in the invocation. An
# orchestrated merge must be a single unchained command.
t25_orchestrated_global_flag_chain_deny() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-global-chain")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orchestrated-global-chain" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orchestrated-global-chain"
  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 134 --squash --auto; gh --repo jikig-ai/soleur pr merge 999 --squash --auto")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T25 orchestrated global-flag chained target" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T26: process-substitution merge target → DENY --------------------------
# Process substitution is command execution too. A globally-qualified inner gh
# invocation must not ride alongside the validated child merge.
t26_orchestrated_process_substitution_deny() {
  local tmp; tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-procsub")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orchestrated-procsub" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orchestrated-procsub"
  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 134 --squash --auto <(gh --repo jikig-ai/soleur pr merge 999 --squash --auto)")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T26 orchestrated process-substitution target" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T27: globally-qualified single gh merge target → DENY ------------------
# Global -R/--repo spellings are valid gh syntax. They must not bypass the
# trigger; because they are not the canonical exactly-bindable shape, an
# orchestrated child fails closed rather than silently skipping the gate.
t27_orchestrated_global_single_target_deny() {
  local repo_flag
  for repo_flag in "--repo jikig-ai/soleur" "--repo=jikig-ai/soleur" "-R jikig-ai/soleur" "-Rjikig-ai/soleur"; do
    local tmp work origin incidents payload out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-global-single")
    assert_fixture_dir "$work"
    write_orchestrated_authority "$work" "feat-orchestrated-global-single" '["feat.txt"]'
    write_mock_gh_pr_view "$tmp" "feat-orchestrated-global-single"
    payload=$(make_payload "$work" "gh $repo_flag pr merge 134 --squash --auto")
    out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    exit_code=${exit_code:-0}
    assert_deny "T27 orchestrated global single target [$repo_flag]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}

# --- T28: piped orchestrated merge target → DENY ----------------------------
# A pipeline executes every command in it. The trigger must not miss a merge
# merely because it is not the first command in the pipeline.
t28_orchestrated_pipe_target_deny() {
  local tmp work origin incidents payload out exit_code=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-pipe")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orchestrated-pipe" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orchestrated-pipe"
  payload=$(make_payload "$work" 'true | gh pr merge 134 --squash --auto')
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T28 orchestrated piped target" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T29: quoted substitution in orchestrated merge argv → DENY -------------
# Command substitution still executes inside double quotes. The strict shape
# must inspect the raw command, not only the quote-stripped scan.
t29_orchestrated_quoted_substitution_deny() {
  local tmp work origin incidents payload out exit_code=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-quoted-substitution")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orchestrated-quoted-substitution" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orchestrated-quoted-substitution"
  # shellcheck disable=SC2016  # the substitution row is literal input, never expanded here
  payload=$(make_payload "$work" 'gh pr merge 134 --squash --auto --body "$(gh pr merge 999 --squash --auto)"')
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T29 orchestrated quoted-substitution target" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T30: substitution-only orchestrated merge target → DENY ----------------
# A merge executed only inside command substitution is still a merge. The raw
# trigger backup must catch substitution forms even when the quote-stripped
# scan has no boundary-anchored merge command.
t30_orchestrated_substitution_only_deny() {
  local merge_cmd
  # shellcheck disable=SC2016  # substitution rows are literal inputs, never expanded here
  for merge_cmd in \
    'echo $(gh pr merge 134 --squash --auto)' \
    'echo `gh pr merge 134 --squash --auto`' \
    'echo "$(gh pr merge 134 --squash --auto)"'; do
    local tmp work origin incidents payload out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-substitution-only")
    assert_fixture_dir "$work"
    write_orchestrated_authority "$work" "feat-orchestrated-substitution-only" '["feat.txt"]'
    write_mock_gh_pr_view "$tmp" "feat-orchestrated-substitution-only"
    payload=$(make_payload "$work" "$merge_cmd")
    out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    exit_code=${exit_code:-0}
    assert_deny "T30 orchestrated substitution-only target [$merge_cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}

# --- T31: process-substitution-only orchestrated merge target → DENY --------
# Process substitution is execution even when no boundary-anchored merge command
# appears in the stripped scan.
t31_orchestrated_process_substitution_only_deny() {
  local merge_cmd
  for merge_cmd in \
    'cat <(gh pr merge 134 --squash --auto)' \
    'cat >(gh pr merge 134 --squash --auto)'; do
    local tmp work origin incidents payload out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-process-only")
    assert_fixture_dir "$work"
    write_orchestrated_authority "$work" "feat-orchestrated-process-only" '["feat.txt"]'
    write_mock_gh_pr_view "$tmp" "feat-orchestrated-process-only"
    payload=$(make_payload "$work" "$merge_cmd")
    out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    exit_code=${exit_code:-0}
    assert_deny "T31 orchestrated process-substitution-only target [$merge_cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}

# --- T32: repo-retargeted orchestrated merge target → DENY -------------------
t32_orchestrated_repo_retarget_deny() {
  local merge_cmd
  for merge_cmd in \
    'gh pr merge 134 --squash --auto -R other/repo' \
    'gh pr merge 134 --squash --auto --repo=other/repo' \
    'gh pr merge 134 --squash --auto -sR other/repo' \
    'gh pr merge 134 --squash --auto -dRother/repo' \
    'GH_REPO=other/repo gh pr merge 134 --squash --auto'; do
    local tmp work origin incidents payload out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-repo-retarget")
    assert_fixture_dir "$work"
    write_orchestrated_authority "$work" "feat-orchestrated-repo-retarget" '["feat.txt"]'
    write_mock_gh_pr_view "$tmp" "feat-orchestrated-repo-retarget"
    payload=$(make_payload "$work" "$merge_cmd")
    out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    exit_code=${exit_code:-0}
    assert_deny "T32 orchestrated repo-retarget [$merge_cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}

# --- T33: shell-expanded orchestrated merge argv → DENY ----------------------
t33_orchestrated_shell_expansion_deny() {
  local merge_cmd
  # shellcheck disable=SC2016  # expansion rows are literal inputs, never expanded here
  for merge_cmd in \
    'gh pr merge 13"4" --squash --auto' \
    "gh pr merge 13'4' --squash --auto" \
    'gh pr merge 134 --squash --auto $REPO_FLAGS' \
    'gh pr merge 134 --squash --auto *'; do
    local tmp work origin incidents payload out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-shell-expansion")
    assert_fixture_dir "$work"
    write_orchestrated_authority "$work" "feat-orchestrated-shell-expansion" '["feat.txt"]'
    write_mock_gh_pr_view "$tmp" "feat-orchestrated-shell-expansion"
    payload=$(make_payload "$work" "$merge_cmd")
    out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    exit_code=${exit_code:-0}
    assert_deny "T33 orchestrated shell-expansion [$merge_cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}

# --- T34: heredoc merge mention in orchestrated child → PASS ----------------
t34_orchestrated_heredoc_mention_pass() {
  local tmp work origin incidents payload out exit_code=0 cmd
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-heredoc-mention")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orchestrated-heredoc-mention" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orchestrated-heredoc-mention"
  # shellcheck disable=SC2016  # heredoc row is literal input, never expanded here
  cmd=$(printf '%s
' 'git commit -m "$(cat <<'"'"'EOF'"'"'' 'note: gh pr merge 134 --squash --auto' 'EOF' ')"')
  payload=$(make_payload "$work" "$cmd")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_pass "T34 orchestrated heredoc merge mention" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T35: control/wrapper merge shapes still enter the gate → DENY ----------
# Use a wrong-base binding so a trigger miss is visible as a false pass.
t35_orchestrated_control_wrapper_trigger_deny() {
  local merge_cmd
  for merge_cmd in \
    '(gh pr merge 136 --squash --auto)' \
    '{ gh pr merge 136 --squash --auto; }' \
    'if true; then gh pr merge 136 --squash --auto; fi' \
    'timeout 60 gh pr merge 136 --squash --auto' \
    'nohup gh pr merge 136 --squash --auto' \
    'time gh pr merge 136 --squash --auto'; do
    local tmp work origin incidents payload out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-control-wrapper")
    assert_fixture_dir "$work"
    write_orchestrated_authority "$work" "feat-orc-control-wrapper" '["feat.txt"]'
    write_mock_gh_pr_view "$tmp" "feat-orc-control-wrapper" "release"
    payload=$(make_payload "$work" "$merge_cmd")
    out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    exit_code=${exit_code:-0}
    assert_deny "T35 orchestrated control/wrapper trigger [$merge_cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}

# --- T36: shell-payload merge shapes still enter the gate → DENY -------------
t36_orchestrated_shell_payload_trigger_deny() {
  local merge_cmd
  # shellcheck disable=SC2016  # payload rows are literal inputs, never expanded here
  for merge_cmd in \
    "bash -c 'gh pr merge 136 --squash --auto'" \
    'sh -c "gh pr merge 136 --squash --auto"' \
    "eval 'gh pr merge 136 --squash --auto'"; do
    local tmp work origin incidents payload out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-shell-payload")
    assert_fixture_dir "$work"
    write_orchestrated_authority "$work" "feat-orc-shell-payload" '["feat.txt"]'
    write_mock_gh_pr_view "$tmp" "feat-orc-shell-payload" "release"
    payload=$(make_payload "$work" "$merge_cmd")
    out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    exit_code=${exit_code:-0}
    assert_deny "T36 orchestrated shell-payload trigger [$merge_cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}

# --- T37: backticked merge documentation → PASS ------------------------------
t37_orchestrated_backticked_mention_pass() {
  local tmp work origin incidents payload out exit_code=0 cmd
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-backticked-mention")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orchestrated-backticked-mention" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orchestrated-backticked-mention"
  # shellcheck disable=SC2016  # backtick documentation is literal input, never expanded here
  cmd=$(printf '%s
' 'git commit -m "$(cat <<'"'"'EOF'"'"'' 'use `gh pr merge 136 --squash` after review' 'EOF' ')"')
  payload=$(make_payload "$work" "$cmd")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_pass "T37 orchestrated heredoc backtick mention" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"

  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orchestrated-single-quote-mention")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orchestrated-single-quote-mention" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orchestrated-single-quote-mention"
  cmd="git commit -m 'docs: use \`gh pr merge 136 --squash\` after review'"
  payload=$(make_payload "$work" "$cmd")
  exit_code=0
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_pass "T37 orchestrated single-quote backtick mention" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}


# --- T38: hidden executable merge shapes still enter the gate → DENY ----------
# Use a wrong-base binding so a trigger miss is visible as a false pass.
t38_orchestrated_hidden_executable_trigger_deny() {
  local merge_cmd
  # shellcheck disable=SC2016  # payload rows are literal inputs, never expanded here
  for merge_cmd in \
    '/usr/bin/gh pr merge 140 --squash --auto' \
    '"gh" pr merge 140 --squash --auto' \
    '\gh pr merge 140 --squash --auto' \
    'bash -lc "gh pr merge 140 --squash --auto"' \
    'zsh -c "gh pr merge 140 --squash --auto"' \
    'bash -c "cd /tmp && gh pr merge 140 --squash --auto"' \
    'GH_REPO="other/repo" gh pr merge 140 --squash --auto'; do
    local tmp work origin incidents payload out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-hidden-executable")
    assert_fixture_dir "$work"
    write_orchestrated_authority "$work" "feat-orc-hidden-executable" '["feat.txt"]'
    write_mock_gh_pr_view "$tmp" "feat-orc-hidden-executable" "release"
    payload=$(make_payload "$work" "$merge_cmd")
    out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    exit_code=${exit_code:-0}
    assert_deny "T38 orchestrated hidden executable trigger [$merge_cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}

# --- T39: launcher/environment repo-context prefixes → DENY -------------------
t39_orchestrated_prefix_retarget_deny() {
  local merge_cmd
  for merge_cmd in \
    'env -C /tmp gh pr merge 141 --squash --auto' \
    'GIT_DIR=/tmp/other/.git gh pr merge 141 --squash --auto' \
    'sudo -D /tmp gh pr merge 141 --squash --auto'; do
    local tmp work origin incidents payload out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-prefix-retarget")
    assert_fixture_dir "$work"
    write_orchestrated_authority "$work" "feat-orc-prefix-retarget" '["feat.txt"]'
    write_mock_gh_pr_view "$tmp" "feat-orc-prefix-retarget"
    payload=$(make_payload "$work" "$merge_cmd")
    out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    exit_code=${exit_code:-0}
    assert_deny "T39 orchestrated prefix retarget [$merge_cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}

# --- T40: substitution inside an unquoted heredoc → DENY ----------------------
t40_orchestrated_unquoted_heredoc_substitution_deny() {
  local tmp work origin incidents payload out exit_code=0 cmd
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-unquoted-heredoc")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orc-unquoted-heredoc" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orc-unquoted-heredoc" "release"
  # shellcheck disable=SC2016  # the fixture is data for the hook; bash must not execute it here
  cmd=$'cat <<EOF\n$(gh pr merge 142 --squash --auto)\nEOF'
  payload=$(make_payload "$work" "$cmd")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T40 orchestrated unquoted-heredoc substitution" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}


# --- T41: env -S shell payload still enters the gate → DENY -------------------
t41_orchestrated_env_s_payload_deny() {
  local tmp work origin incidents payload out exit_code=0 merge_cmd
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-env-s-payload")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orc-env-s-payload" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orc-env-s-payload" "release"
  # shellcheck disable=SC2016  # payload row is literal input, never expanded here
  merge_cmd="env -S 'bash -c \"gh pr merge 143 --squash --auto\"'"
  payload=$(make_payload "$work" "$merge_cmd")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T41 orchestrated env -S shell payload" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}


# --- T42: expansion-hidden executable merge shapes → DENY ---------------------
t42_orchestrated_expansion_trigger_deny() {
  local merge_cmd
  # shellcheck disable=SC2016  # payload rows are literal inputs, never expanded here
  for merge_cmd in \
    'g=gh; $g pr merge 144 --squash --auto' \
    'x=merge; gh pr $x 144 --squash --auto' \
    'gh pr $(printf merge) 144 --squash --auto' \
    'M="gh pr merge"; exec $M 144 --squash --auto' \
    'M="gh pr merge"; timeout 5 $M 144 --squash --auto' \
    'M="gh pr merge"; sh -c "$M 144 --squash --auto"' \
    'exec {gh,} pr merge 144 --squash --auto'; do
    local tmp work origin incidents payload out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-expansion-trigger")
    assert_fixture_dir "$work"
    write_orchestrated_authority "$work" "feat-orc-expansion-trigger" '["feat.txt"]'
    write_mock_gh_pr_view "$tmp" "feat-orc-expansion-trigger" "release"
    payload=$(make_payload "$work" "$merge_cmd")
    out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    exit_code=${exit_code:-0}
    assert_deny "T42 orchestrated expansion trigger [$merge_cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}

# --- T43: interpreter, alias, and stdin-shell merge payloads → DENY -----------
t43_orchestrated_interpreter_stdin_trigger_deny() {
  local merge_cmd
  for merge_cmd in \
    "printf 'gh pr merge 145 --squash --auto' | sh" \
    "printf 'gh pr merge 145 --squash --auto' | /bin/sh" \
    "printf 'gh pr merge 145 --squash --auto' | env /bin/sh" \
    "printf 'gh pr merge 145 --squash --auto' | timeout 5 sh" \
    "printf 'gh pr merge 145 --squash --auto' | nice -n1 bash" \
    "printf 'gh pr merge 145 --squash --auto' | stdbuf -oL sh" \
    "printf 'gh pr merge 145 --squash --auto' | setsid sh" \
    "printf 'gh pr merge 145 --squash --auto' | flock /tmp/soleur-gate-lock sh" \
    "source <(printf 'gh pr merge 145 --squash --auto')" \
    ". <(printf 'gh pr merge 145 --squash --auto')" \
    "printf 'gh pr merge 145 --squash --auto' | source /dev/stdin" \
    "printf 'gh pr merge 145 --squash --auto' | . /dev/stdin" \
    "echo g''h p''r mer''ge 145 --squash --auto | bash" \
    "bash<<<\"gh pr merge 145 --squash --auto\"" \
    'echo "g\h pr merge 145 --squash --auto" | bash' \
    "X=\"gh pr merge\"; \$X/echo 145 --squash --auto" \
    "X=\"gh pr merge\"; \$X/echo 145 --squash --auto" \
    "printf 'gh pr merge 145 --squash --auto' | sh;" \
    "(printf 'gh pr merge 145 --squash --auto' | bash)" \
    "printf 'gh pr merge 145 --squash --auto' |bash&" \
    "git -c alias.m='!gh pr merge 145 --squash --auto' m" \
    "perl -e 'system(\"gh pr merge 145 --squash --auto\")'" \
    "awk 'BEGIN{system(\"gh pr merge 145 --squash --auto\")}'"; do
    local tmp work origin incidents payload out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-interpreter-payload")
    assert_fixture_dir "$work"
    write_orchestrated_authority "$work" "feat-orc-interpreter-payload" '["feat.txt"]'
    write_mock_gh_pr_view "$tmp" "feat-orc-interpreter-payload" "release"
    payload=$(make_payload "$work" "$merge_cmd")
    out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    exit_code=${exit_code:-0}
    assert_deny "T43 orchestrated interpreter/stdin payload [$merge_cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done

  local tmp work origin incidents payload out exit_code=0 cmd
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-stdin-heredoc")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orc-stdin-heredoc" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orc-stdin-heredoc" "release"
  local shell_prefix shell_idx=0 incident_case
  for shell_prefix in "bash <<'EOF'" "/bin/bash --posix <<'EOF'" "/bin/bash -o pipefail <<'EOF'" "bash --norc <<'EOF'" "bash -s -- <<'EOF'" "bash<<'EOF'" "bash -s<<'EOF'" "bash 0<<'EOF'" "exec sh<<'EOF'"; do
    shell_idx=$((shell_idx + 1))
    incident_case="$incidents/case-$shell_idx"
    cmd=$(printf '%s\n' "$shell_prefix" 'gh pr merge 145 --squash --auto' 'EOF')
    payload=$(make_payload "$work" "$cmd")
    exit_code=0
    out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incident_case" "$HOOK" 2>/dev/null) || exit_code=$?
    exit_code=${exit_code:-0}
    assert_deny "T43 orchestrated stdin heredoc shell payload [$shell_prefix]" "$incident_case" "$out" "$exit_code"
  done

  incident_case="$incidents/case-quoted-split"
  cmd=$(printf '%s
' "bash <<'EOF'" 'gh pr mer""ge 145 --squash --auto' 'EOF')
  payload=$(make_payload "$work" "$cmd")
  exit_code=0
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incident_case" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T43 orchestrated stdin heredoc shell payload [quote-split body]" "$incident_case" "$out" "$exit_code"

  incident_case="$incidents/case-norc-quoted-split"
  cmd=$(printf '%s
' "bash --norc <<EOF" 'g""h pr merge 145 --squash --auto' 'EOF')
  payload=$(make_payload "$work" "$cmd")
  exit_code=0
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incident_case" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T43 orchestrated stdin heredoc shell payload [--norc quote-split body]" "$incident_case" "$out" "$exit_code"

  incident_case="$incidents/case-backslash-split"
  cmd=$(printf '%s
' "bash <<EOF" 'g\h pr merge 145 --squash --auto' 'EOF')
  payload=$(make_payload "$work" "$cmd")
  exit_code=0
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incident_case" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T43 orchestrated stdin heredoc shell payload [backslash-split body]" "$incident_case" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T44: merge documentation in application arguments → PASS -----------------
t44_orchestrated_application_documentation_pass() {
  local doc_cmd
  for doc_cmd in \
    'gh pr create --body "use gh pr merge 146 after review"' \
    'gh issue comment 5 --body "use gh pr merge 146 after review"' \
    'git log --grep "gh pr merge 146 documentation"' \
    'bd create "document gh pr merge 146 usage"' \
    'node script.mjs "document gh pr merge 146 usage"' \
    "git commit -m 'alias.m=!gh pr merge 146 usage documentation'"; do
    local tmp work origin incidents payload out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-application-docs")
    assert_fixture_dir "$work"
    write_orchestrated_authority "$work" "feat-orc-application-docs" '["feat.txt"]'
    write_mock_gh_pr_view "$tmp" "feat-orc-application-docs"
    payload=$(make_payload "$work" "$doc_cmd")
    out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    exit_code=${exit_code:-0}
    assert_pass "T44 orchestrated application documentation [$doc_cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}


# --- T45: orchestrated detached HEAD does not fail open → DENY ----------------
t45_orchestrated_detached_head_deny() {
  local tmp work origin incidents payload out exit_code=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-detached-state")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orc-detached-state" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orc-detached-state"
  git -C "$work" checkout -q --detach HEAD
  payload=$(make_payload "$work" "gh pr merge 147 --squash --auto")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T45 orchestrated detached HEAD" "$incidents" "$out" "$exit_code"
  mkdir -p "$work/subdir"
  payload=$(make_payload "$work/subdir" "gh pr merge 147 --squash --auto")
  exit_code=0
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents/subdir-cwd" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T45 orchestrated detached HEAD subdirectory cwd" "$incidents/subdir-cwd" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T46: orchestrated missing upstream does not fail open → DENY -------------
t46_orchestrated_missing_upstream_deny() {
  local tmp work origin incidents payload out exit_code=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-no-upstream")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orc-no-upstream" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orc-no-upstream"
  git -C "$work" push -q origin ":feat-orc-no-upstream"
  git -C "$work" update-ref -d refs/remotes/origin/feat-orc-no-upstream
  payload=$(make_payload "$work" "gh pr merge 148 --squash --auto")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T46 orchestrated missing upstream" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}


# --- T47: lexer-visible flag/expansion indirection → DENY ---------------------
t47_orchestrated_lexer_indirection_deny() {
  local merge_cmd
  # shellcheck disable=SC2016  # payload rows are literal inputs, never expanded here
  for merge_cmd in \
    'gh $F pr merge 149 --squash --auto' \
    'env $G pr merge 149 --squash --auto' \
    'V=/x/echo "g"h pr merge 149 --squash --auto' \
    'bash -c '\''gh -R other/repo pr merge 149 --squash --auto'\''' \
    "env '-Sgh pr merge 149 --squash --auto'" \
    "env '--split-string=gh pr merge 149 --squash --auto'" \
    "env '--split=gh pr merge 149 --squash --auto'" \
    "env -iS'gh pr merge 149 --squash --auto'" \
    'gh pr -R other/repo merge 149 --squash --auto' \
    'gh pr --repo=other/repo merge 149 --squash --auto' \
    'gh pr -Rother/repo merge 149 --squash --auto' \
    'a="pr merge 149"; gh $a --squash --auto' \
    'gh $A $B 149 --squash --auto' \
    "perl -E 'system(\"gh pr merge 149 --squash --auto\")'" \
    "python3.12 -c 'import os;os.system(\"gh pr merge 149 --squash --auto\")'" \
    "python3 -Ic 'import os;os.system(\"gh pr merge 149 --squash --auto\")'" \
    "python3 -c'import os;os.system(\"gh pr merge 149 --squash --auto\")'" \
    "node -p 'require(\"child_process\").execSync(\"gh pr merge 149 --squash --auto\")'" \
    "gawk 'BEGIN{system(\"gh pr merge 149 --squash --auto\")}'" \
    "sed 's/x/gh pr merge 149 --squash --auto/e'" \
    "perl -e 'qx/gh pr merge 149 --squash --auto/'" \
    "ruby -e '%x[gh pr merge 149 --squash --auto]'" \
    "trap 'gh pr merge 149 --squash --auto' EXIT" \
    "git rebase -x 'gh pr merge 149 --squash --auto' HEAD" \
    "git submodule foreach 'gh pr merge 149 --squash --auto'" \
    "php8.2 -r 'system(\"gh pr merge 149 --squash --auto\");'" \
    "nodejs -e 'require(\"child_process\").execSync(\"gh pr merge 149 --squash --auto\")'" \
    "git -c core.sshCommand='gh pr merge 149 --squash --auto #' fetch origin" \
    "git -c credential.helper='!gh pr merge 149 --squash --auto' fetch origin" \
    "printf %s \"g''h pr merge 149 --squash --auto\" | bash -s -- -c" \
    "printf %s \"g''h pr merge 149 --squash --auto\" | . /dev/stdin" \
    "rg --pre \"gh pr merge 149 --squash --auto\" pattern" \
    "exec /bin/ba?h -c \"g''h pr merge 149 --squash --auto\"" \
    "trap \"g''h pr merge 149 --squash --auto\" EXIT" \
    "git rebase -x \"g''h pr merge 149 --squash --auto\"" \
    "command source <(printf %s \"g''h pr merge 149 --squash --auto\")" \
    "builtin source <(printf %s \"g''h pr merge 149 --squash --auto\")" \
    "command -- source <(printf %s \"g''h pr merge 149 --squash --auto\")" \
    "builtin -- source <(printf %s \"g''h pr merge 149 --squash --auto\")" \
    "builtin trap 'g''h pr merge 149 --squash --auto' EXIT" \
    "taskset 1 git rebase -x \"gh pr merge 149 --squash --auto\"" \
    "taskset 1 rg --pre \"gh pr merge 149 --squash --auto\" pattern" \
    "git -c core.sshCommand='gh pr merge 149 --squash --auto #' fetch origin commit" \
    "exec {g''h,zz} pr merge 149 --squash --auto" \
    "M=\"g''h pr merge 149 --squash --auto\"; bash -c \"\$M\"" \
    "git -c core.editor='gh pr merge 149 --squash --auto #' commit" \
    "env -S 'gh\_pr\_merge\_149'" \
    'g[h] p[r] m[e]rge 149 --squash --auto' \
    'env g[h] pr m[e]rge 149 --squash --auto' \
    "python3 -c 'import os;os.system(\"gh --repo \\\"o/r\\\" pr merge 149\")'" \
    "php -r 'system(\"gh pr merge 149 --squash --auto\");'" \
    '/usr/bin/g[h] pr merge 149 --squash --auto' \
    '/usr/*/g? pr merge 149 --squash --auto' \
    'gh pr merg[e] 149 --squash --auto' \
    'gh p? merge 149 --squash --auto' \
    'gh pr m{er,}ge 149 --squash --auto' \
    'gh {pr,merge} 149 --squash --auto' \
    'gh {pr,} merge 149 --squash --auto' \
    '{gh,} pr merge 149 --squash --auto' \
    'gh pr {merge,} 149 --squash --auto' \
    '{gh,pr,merge} 149 --squash --auto' \
    'M="gh pr merge 149"; $M --squash --auto' \
    '${M:-gh pr merge 149} --squash --auto' \
    'M="gh pr merge 149"; sh -c "$M --squash --auto"' \
    'c=merge; b=pr; a=gh; $a $b $c 149 --squash --auto' \
    'b=pr; a=gh; $a $b merge 149 --squash --auto' \
    'env gh pr $X 149 --squash --auto' \
    'FOO=1 gh pr $X 149 --squash --auto' \
    'gh -R other/repo pr $X 149 --squash --auto' \
    "python3 -c 'import os;os.system(\"gh -R other/repo pr merge 149 --squash --auto\")'" \
    "perl -e 'system(\"true;gh pr merge 149 --squash --auto\")'" \
    'gh${IFS}pr${IFS}merge 149 --squash --auto' \
    "sudo env -S \"g''h pr merge 149 --squash --auto\"" \
    "nohup env --split-string=\"g''h pr merge 149 --squash --auto\"" \
    'gh p{r..r} merge 149 --squash --auto' \
    'g{h..h} pr merge 149 --squash --auto' \
    'gh p{r..r} m{e..e}rge 149 --squash --auto' \
    'g{h..h} p{r..r} m{e..e}rge 149 --squash --auto' \
    'gh p[r] m[e]rge 149 --squash --auto' \
    'gh p? m? 149 --squash --auto' \
    '\/usr/bin/g[h] pr merge 149 --squash --auto' \
    '"/usr/bin/"g[h] pr merge 149 --squash --auto' \
    "taskset 1 python3 -c 'import os;os.system(\"gh pr merge 149 --squash --auto\")'" \
    "git -c ALIAS.m='!gh pr merge 149 --squash --auto' m" \
    "git -c 'alias.m=!gh pr merge 149 --squash --auto #' m commit" \
    'env -S '\''bash -c "gh -R other/repo pr merge 149 --squash --auto"'\'''; do
    local tmp work origin incidents payload out exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-lexer-indirection")
    assert_fixture_dir "$work"
    write_orchestrated_authority "$work" "feat-orc-lexer-indirection" '["feat.txt"]'
    write_mock_gh_pr_view "$tmp" "feat-orc-lexer-indirection" "release"
    payload=$(make_payload "$work" "$merge_cmd")
    out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    exit_code=${exit_code:-0}
    assert_deny "T47 orchestrated lexer indirection [$merge_cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}

# --- T49/T50 (#14127): `{` and `}` are shell reserved words, not brace expansions. A group or function body that holds no merge
# passes on a branch with an unpushed commit; one that does hold a merge is still denied, because its contents are lexed as their own commands.
_t_brace_group() {
  local verdict="$1" label="$2" cmd tmp work origin incidents payload out exit_code; shift 2
  for cmd in "$@"; do
    exit_code=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-brace-group")
    assert_fixture_dir "$work"
    echo "fix" > "$work/fix.txt"
    git -C "$work" add fix.txt
    git -C "$work" commit -q -m "unpushed fix"
    payload=$(make_payload "$work" "$cmd")
    out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    "$verdict" "$label [$cmd]" "$incidents" "$out" "$exit_code"
    rm -rf "$tmp"
  done
}
t49_brace_group_without_merge_pass() {
  # shellcheck disable=SC2016 # the commands are literal fixture text
  _t_brace_group assert_pass "T49 brace group without a merge" \
    '{ ls; }' 'f() { ls; }; f' '[ -n "$x" ] && { echo a; exit 1; }' 'function f { ls; }; f' 'coproc C { ls; }' \
    'if { ls; } then ls; fi' 'time -p { ls; }' 'for ((i=0;i<1;i++)) { ls; }' \
    "gh pr view 5 --json mergeable | tr -d '}'" 'gh pr view 5 --json mergeStateStatus | cut -d "{" -f2'
}
t50_brace_group_with_merge_deny() {
  _t_brace_group assert_deny "T50 brace group holding a merge" \
    '{ gh pr merge 5 --auto; }' 'f() { gh pr merge 5; }; f' '{gh,pr,merge,1}' '{gh,} pr merge 5 --squash --auto' \
    'function f { watch "gh pr merge 5"; }; f' 'function f { trap "gh pr merge 5" EXIT; }; f' \
    'coproc C { trap "gh pr merge 5" EXIT; }' 'if { :; } then watch "gh pr merge 5"; fi' \
    'time -p { watch "gh pr merge 5"; }' 'for ((i=0;i<1;i++)) { watch "gh pr merge 5"; }' \
    $'time -p { watch "gh pr mer\\\nge 5"; }'
}

# --- T51 (#14127 / 14839-01): non-merge commands with quotes, globs, subcommands, and merge-* substrings PASS ---
t51_non_merge_false_positives_pass() {
  # shellcheck disable=SC2016 # literal fixture commands
  _t_brace_group assert_pass "T51 non-merge false positives (#14127 / 14839-01)" \
    "gh pr view 1 --json state --jq '{s:.state}'" \
    "gh pr checks 5 | awk '{print \$1}'; git merge-tree a b" \
    "gh issue view 14127 --json labels --jq '{l:[.labels[].name]}' && echo priority" \
    "git merge-base --is-ancestor origin/main HEAD" \
    "gh pr checks 5 | grep merge" \
    '[ -f "${X:-$(git rev-parse --git-common-dir)}/f" ]' \
    'ls docs/* && git merge-base --is-ancestor origin/main HEAD && echo gh pr' \
    "gh pr list --json number,title --jq '.[] | {n:.number}'" \
    "gh pr diff 5 | grep -E 'merge|pr'" \
    $'cat <<'\''EOF'\''\ngh pr merge 1 --squash --auto\nEOF' \
    'printf "%s\n" "gh pr merge 1 --squash --auto"'
}

# --- T52 (#14127 part c / 14839-01 item 4): refusal names [trigger: <arm>] and incident kind records denial_class:<arm> ---
t52_denial_class_reporting() {
  local tmp work origin incidents payload out exit_code reason kind ok
  local -a pairs=(
    "regex-gh-pr-merge|gh pr merge 123 --squash --auto"
    "lex-brace|{gh,pr,merge,1}"
    "lex-embedded|bash -c 'gh pr merge 123'"
    "lex-expansion|M='gh pr merge 123'; \$M"
  )
  local pair want_arm cmd
  for pair in "${pairs[@]}"; do
    want_arm="${pair%%|*}"
    cmd="${pair#*|}"
    exit_code=0; ok=0
    tmp=$(mktemp -d -p "$SUITE_TMP")
    read -r work origin incidents < <(make_synced_branch "$tmp" "feat-denial-class")
    assert_fixture_dir "$work"
    echo "fix" > "$work/fix.txt"
    git -C "$work" add fix.txt
    git -C "$work" commit -q -m "unpushed fix"
    payload=$(make_payload "$work" "$cmd")
    out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    assert_deny "T52 denial class [$want_arm]" "$incidents" "$out" "$exit_code"
    reason=$(_reason "$out")
    kind=$(jq -r '.kind // ""' < "$incidents/.claude/.rule-incidents.jsonl" 2>/dev/null | tail -1)
    if [[ "$reason" == "[trigger: ${want_arm}] "* && "$kind" == "denial_class:${want_arm}" ]]; then
      ok=1
    fi
    _check "T52 [$want_arm] reason prefix and incident kind match" "$ok" "reason=$reason kind=$kind"
    rm -rf "$tmp"
  done
}

# --- T48: definite lexer-bound failure cannot hide quoted merge words → DENY --
t48_orchestrated_lexer_bound_deny() {
  local tmp work origin incidents payload out exit_code=0 deep i
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-orc-lexer-bound")
  assert_fixture_dir "$work"
  write_orchestrated_authority "$work" "feat-orc-lexer-bound" '["feat.txt"]'
  write_mock_gh_pr_view "$tmp" "feat-orc-lexer-bound" "release"
  deep="g''h pr m''erge 149 --squash --auto"
  for (( i = 0; i < 17; i++ )); do
    deep="echo \$($deep)"
  done
  payload=$(make_payload "$work" "$deep")
  out=$(printf '%s' "$payload" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T48 orchestrated lexer bound fail-closed" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- Guard 4 (P12): the remote branch is gone after the PR merged -----------------------------------
# After a squash-merge deletes origin/<b>, `git fetch origin <b>` can never succeed, so the fetch-failure
# deny ("... && git push manually") told the agent to push a merged branch. The hook now asks
# `git ls-remote --exit-code origin refs/heads/<b>` in that arm only. On rc 2 (ref gone):
#   - on an inconclusive trigger, an orchestrated child denies with the control-plane text (a definite
#     merge denies anyway);
#   - local commits on no origin/* tracking ref (`rev-list HEAD --not --remotes=origin`, CTO ruling F5 fork D), or
#     an unreadable count, deny, naming the count and the cherry-pick recovery (CTO ruling F1);
#   - otherwise an inconclusive trigger allows (stderr note + a warn incident) and a definite merge denies,
#     naming the origin/main worktree recovery.
# No ref-gone deny names `git push`. Any other ls-remote rc keeps today's deny.
#
# make_ref_gone_branch <tmp> <branch> [sibling] [unpushed] — a synced branch plus [unpushed] (default 0)
# local commits, whose origin ref is then deleted IN THE BARE REPO, so the local tracking ref origin/<b>
# survives (as it does until a `git fetch --prune`; the pruned state is a pass-through, pinned by
# T-merged-11 as a known residual, CTO ruling F5 fork B). With [sibling]=1, origin also carries
# refs/heads/x/<b>, which a `--heads <b>` suffix match reads as the branch. The preconditions are checked
# here (FATAL), so a fixture that stopped removing the ref, or whose sibling stopped matching `--heads`,
# cannot pass a row by accident.
make_ref_gone_branch() {
  local tmp="$1" branch="$2" sibling="${3:-0}" unpushed="${4:-0}" work origin incidents ls_rc=0 i
  read -r work origin incidents < <(make_synced_branch "$tmp" "$branch")
  assert_fixture_dir "$work"
  assert_fixture_dir "$origin"
  for (( i = 0; i < unpushed; i++ )); do
    echo "post-merge local $i" > "$work/local-$i.txt"
    git -C "$work" add "local-$i.txt"
    git -C "$work" commit -q -m "local commit after merge $i"
  done
  if [[ "$sibling" == 1 ]]; then
    git -C "$origin" update-ref "refs/heads/x/$branch" "refs/heads/$branch"
  fi
  git -C "$origin" update-ref -d "refs/heads/$branch"
  git -C "$work" ls-remote --exit-code origin "refs/heads/$branch" >/dev/null 2>&1 || ls_rc=$?
  if [[ "$ls_rc" != 2 ]] || ! git -C "$work" rev-parse --verify -q "origin/$branch" >/dev/null; then
    printf 'FATAL: ref-gone fixture for %s is not ref-gone (ls-remote rc=%s, or origin/%s missing locally)\n' \
      "$branch" "$ls_rc" "$branch" >&2
    exit 2
  fi
  if [[ "$sibling" == 1 ]] && ! git -C "$work" ls-remote --exit-code --heads origin "$branch" >/dev/null 2>&1; then
    # shellcheck disable=SC2016  # backticks are literal message text
    printf 'FATAL: sibling fixture for %s: `ls-remote --heads` no longer suffix-matches refs/heads/x/%s\n' \
      "$branch" "$branch" >&2
    exit 2
  fi
  echo "$work $origin $incidents"
}

# assert_ref_gone_allow <name> <incidents> <stdout> <exit_code> <stderr-file> <branch> — the allow came from
# the NEW arm, not from "never triggered": no permissionDecision, the stderr note naming origin/<b>, and one
# warn incident row. A row that never reached the arm passes assert_pass but fails this check.
assert_ref_gone_allow() {
  local name="$1" incidents="$2" out="$3" exit_code="$4" err="$5" branch="$6" ok=0 warn_rows=0
  local jsonl="$incidents/.claude/.rule-incidents.jsonl"
  assert_pass "$name" "$incidents" "$out" "$exit_code"
  [[ -f "$jsonl" ]] && warn_rows=$(jq -r 'select(.event_type == "warn" and .rule_id == "wg-ship-push-before-merge") | .rule_id' < "$jsonl" | grep -c . || true)
  [[ -z "$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$out" 2>/dev/null || true)" ]] \
    && grep -qF "[ship-unpushed-commits-gate] origin/$branch is gone (PR merged or branch deleted) and every local commit is on an origin/* tracking ref; merge evidence is inconclusive, so allowed" "$err" \
    && [[ "$warn_rows" == 1 ]] \
    && ok=1
  _check "$name: allowed by the ref-gone arm (note + one warn incident)" "$ok" "out=$out warn_rows=$warn_rows err=$(cat "$err" 2>/dev/null)"
}

# write_git_lsremote_shim <tmp> <work> <branch> <rc> — a `git` shim that answers only the modeled argv
# `-C <work> ls-remote --exit-code origin refs/heads/<b>` with <rc>, recording one line per call:
# `called GTP=<GIT_TERMINAL_PROMPT> parent=<parent comm>`. Any other ls-remote argv exits 64 and is
# recorded as unmodeled; everything else runs the real git. The record proves the new arm dispatched with
# the prompt disabled and under the `timeout` bound.
write_git_lsremote_shim() {
  local tmp="$1" work="$2" b="$3" rc="$4" real_git
  assert_fixture_dir "$tmp"
  real_git=$(command -v git)
  mkdir -p "$tmp/bin"
  cat > "$tmp/bin/git" <<SH
#!/usr/bin/env bash
for a in "\$@"; do
  if [[ "\$a" == ls-remote ]]; then
    if [[ \$# -eq 6 && "\$1" == -C && "\$2" == "$work" && "\$3" == ls-remote && "\$4" == --exit-code && "\$5" == origin && "\$6" == "refs/heads/$b" ]]; then
      echo "called GTP=\${GIT_TERMINAL_PROMPT-unset} parent=\$(ps -o comm= -p "\$PPID" 2>/dev/null | tr -d ' ')" >> "$tmp/ls-remote.calls"
      exit $rc
    fi
    echo "unmodeled: \$*" >> "$tmp/ls-remote.calls"
    exit 64
  fi
done
exec "$real_git" "\$@"
SH
  chmod +x "$tmp/bin/git"
}

# The record write_git_lsremote_shim must leave for one bounded, prompt-free call: a timeout parent, or
# UNRESOLVED when no timeout binary is on PATH.
_expected_lsremote_call() {
  # Arm guard (#8616): the bound is observed only through a timeout parent, so with no
  # timeout binary this arm is not run and the row reports UNRESOLVED, never green.
  if command -v timeout >/dev/null 2>&1; then echo "called GTP=0 parent=timeout"
  else
    echo "UNRESOLVED: timeout missing — the bounded ls-remote probe arm not run; put a timeout binary on PATH (macOS Homebrew coreutils: its gnubin directory first)" >&2
    echo "unresolved: no timeout binary on PATH"
  fi
}

# A read-only post-merge command the lexer cannot parse (unterminated quote → lexer rc 3, inconclusive).
T_MERGED_INCONCLUSIVE="gh pr view 5 --json state,mergedAt --jq '.state"
# The recovery and stranded-commit sentences, pinned whole (a bare-token pin survives a dropped clause).
# shellcheck disable=SC2016  # literal deny text
T_MERGED_RECOVERY='Run post-merge steps, or a merge of another PR, from a fresh worktree on origin/main (`git fetch origin main && git -C "$(git rev-parse --git-common-dir)/.." worktree add --detach .worktrees/postmerge-<PR> origin/main`). If the PR was closed without merging, push the work under a NEW branch name and open a new PR.'
T_MERGED_CHERRY='local commit(s) are on no origin/* tracking ref: cherry-pick them onto a new branch cut from origin/main (never push the old name).'

# --- T-merged-1: ref gone + definite `gh pr merge`, nothing unpushed → DENY, canonical recovery ------------
t_merged_1_definite_deny() {
  local tmp work origin incidents out exit_code=0 reason ok=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat-merged-definite")
  assert_fixture_dir "$work"  # a FATAL inside the fixture exits only its subshell; empty work must stop the suite
  out=$(printf '%s' "$(make_payload "$work" "gh pr merge 5 --squash --auto")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  assert_deny "T-merged-1 ref gone + definite merge denies" "$incidents" "$out" "$exit_code"
  reason=$(_reason "$out")
  [[ "$reason" != *"git push"* && "$reason" == *"origin/feat-merged-definite no longer exists"* \
     && "$reason" == *"$T_MERGED_RECOVERY" && "$reason" != *"local commit(s)"* ]] && ok=1
  _check "T-merged-1 deny names the canonical origin/main worktree and the closed-unmerged case, never \`git push\`" "$ok" "$reason"
  [[ "$(jq -r '.rule_text_prefix' < "$incidents/.claude/.rule-incidents.jsonl" 2>/dev/null)" == "Origin branch gone: MUST NOT push or re-merge" ]] \
    && ok=1 || ok=0
  _check "T-merged-1 incident carries the ref-gone prefix, not the unpushed-commits one" "$ok" \
    "$(cat "$incidents/.claude/.rule-incidents.jsonl" 2>/dev/null)"
  rm -rf "$tmp"
}

# --- T-merged-1b: ref gone + definite merge + one unpushed commit → DENY naming the stranded commit -------
t_merged_1b_definite_unpushed_deny() {
  local tmp work origin incidents out exit_code=0 reason ok=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat-merged-1b" 0 1)
  assert_fixture_dir "$work"
  out=$(printf '%s' "$(make_payload "$work" "gh pr merge 5 --squash --auto")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  assert_deny "T-merged-1b ref gone + definite merge + unpushed commit denies" "$incidents" "$out" "$exit_code"
  reason=$(_reason "$out")
  [[ "$reason" == *" 1 $T_MERGED_CHERRY $T_MERGED_RECOVERY" && "$reason" != *"git push"* ]] && ok=1
  _check "T-merged-1b deny counts the stranded commit and gives the cherry-pick recovery" "$ok" "$reason"
  rm -rf "$tmp"
}

# --- T-merged-1c: ref gone + a definite merge only the lexer sees (rc 0, the grep misses it) → DENY -------
t_merged_1c_lexer_definite_deny() {
  local tmp work origin incidents out exit_code=0 ok=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat-merged-1c")
  assert_fixture_dir "$work"
  out=$(printf '%s' "$(make_payload "$work" "bash -c 'gh pr merge 5 --squash'")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  assert_deny "T-merged-1c ref gone + lexer-only definite merge denies" "$incidents" "$out" "$exit_code"
  [[ "$(_reason "$out")" == *"origin/feat-merged-1c no longer exists"* ]] && ok=1
  _check "T-merged-1c deny is the ref-gone deny" "$ok" "$(_reason "$out")"
  rm -rf "$tmp"
}

# --- T-merged-2: ref gone + inconclusive read-only command (lexer rc 3: parse failure) → ALLOW -----------
# The branch name carries `/` (must-PASS non-canonical refname).
t_merged_2_inconclusive_allow() {
  local tmp work origin incidents out exit_code=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat/merged-x")
  assert_fixture_dir "$work"  # a FATAL inside the fixture exits only its subshell; empty work must stop the suite
  out=$(printf '%s' "$(make_payload "$work" "$T_MERGED_INCONCLUSIVE")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>"$tmp/stderr") || exit_code=$?
  assert_ref_gone_allow "T-merged-2 ref gone + inconclusive read-only command allows" "$incidents" "$out" "$exit_code" "$tmp/stderr" "feat/merged-x"
  rm -rf "$tmp"
}

# --- T-merged-2a/b/c: the other inconclusive routes → ALLOW --------------------------------------------
# T-merged-2 reaches lexer rc 3 by a parse failure; 2a reaches it by the depth bound (a different lexer
# exit). 2b is the stdin-shell raw mention (lexer rc 1). 2c is lexer rc 2 + a raw gh/merge mention: a `perl`
# shim prints nothing for the lexer argv only (the "killed" framing) and records that it intercepted; every
# other perl argv runs the real perl.
t_merged_2a_lexer_rc3_allow() {
  local tmp work origin incidents out exit_code=0 deep i
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat-merged-2a")
  assert_fixture_dir "$work"  # a FATAL inside the fixture exits only its subshell; empty work must stop the suite
  deep="gh pr view 5 --json state"
  for (( i = 0; i < 17; i++ )); do deep="echo \$($deep)"; done
  out=$(printf '%s' "$(make_payload "$work" "$deep")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>"$tmp/stderr") || exit_code=$?
  assert_ref_gone_allow "T-merged-2a ref gone + lexer rc 3 (bound) allows" "$incidents" "$out" "$exit_code" "$tmp/stderr" "feat-merged-2a"
  rm -rf "$tmp"
}

t_merged_2b_stdin_shell_allow() {
  local tmp work origin incidents out exit_code=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat-merged-2b")
  assert_fixture_dir "$work"  # a FATAL inside the fixture exits only its subshell; empty work must stop the suite
  out=$(printf '%s' "$(make_payload "$work" "echo 'note: gh pr merge 5 | bash -s'")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>"$tmp/stderr") || exit_code=$?
  assert_ref_gone_allow "T-merged-2b ref gone + stdin-shell raw mention allows" "$incidents" "$out" "$exit_code" "$tmp/stderr" "feat-merged-2b"
  rm -rf "$tmp"
}

t_merged_2c_rc2_raw_mention_allow() {
  local tmp work origin incidents out exit_code=0 real_perl ok=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat-merged-2c")
  assert_fixture_dir "$work"  # a FATAL inside the fixture exits only its subshell; empty work must stop the suite
  real_perl=$(command -v perl || true)
  [[ -n "$real_perl" ]] || { echo "UNRESOLVED: perl missing — T-merged-2c asserted nothing"; exit 3; }
  mkdir -p "$tmp/bin"
  cat > "$tmp/bin/perl" <<SH
#!/usr/bin/env bash
if [[ \$# -eq 1 && "\$1" == */plugins/soleur/hooks/lib/shell-argv.pl ]]; then
  cat >/dev/null
  echo lexer >> "$tmp/perl.calls"
  exit 0
fi
exec "$real_perl" "\$@"
SH
  chmod +x "$tmp/bin/perl"
  out=$(printf '%s' "$(make_payload "$work" "gh pr view 5 --json state,mergedAt")" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>"$tmp/stderr") || exit_code=$?
  assert_ref_gone_allow "T-merged-2c ref gone + lexer rc 2 raw mention allows" "$incidents" "$out" "$exit_code" "$tmp/stderr" "feat-merged-2c"
  grep -qx lexer "$tmp/perl.calls" 2>/dev/null && ok=1
  _check "T-merged-2c the perl shim intercepted the lexer call (its argv shape still matches)" "$ok" "calls=$(cat "$tmp/perl.calls" 2>/dev/null)"
  rm -rf "$tmp"
}

# --- T-merged-3: ref gone + non-merge read-only commands → ALLOW (proposal assertion 2) -------------
# A regression pin for the non-merge pass-through: these never trigger, so they exit before the fetch arm.
t_merged_3_non_merge_allow() {
  local cmd tmp work origin incidents out exit_code
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat-merged-3")
  assert_fixture_dir "$work"  # a FATAL inside the fixture exits only its subshell; empty work must stop the suite
  for cmd in "wc -c plugins/soleur/skills/ship/SKILL.md" \
             "gh pr checks 5 | grep merge" \
             "git merge-base --is-ancestor HEAD origin/main && gh pr view 5 --json state"; do
    exit_code=0
    out=$(printf '%s' "$(make_payload "$work" "$cmd")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
    assert_pass "T-merged-3 ref gone + non-merge command allows [$cmd]" "$incidents" "$out" "$exit_code"
  done
  rm -rf "$tmp"
}

# --- T-merged-4: ls-remote rc 128 / 0 / 124 in the ref-gone scenario → today's DENY ---------------------
# The shim record proves the new arm dispatched once, with the modeled argv, GIT_TERMINAL_PROMPT=0 and
# under the timeout bound, so these rows cannot pass on today's unconditional deny.
_t_merged_4_row() {
  local rc="$1" b="feat-merged-4-rc$1" tmp work origin incidents out exit_code=0 reason ok=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "$b")
  assert_fixture_dir "$work"  # a FATAL inside the fixture exits only its subshell; empty work must stop the suite
  write_git_lsremote_shim "$tmp" "$work" "$b" "$rc"
  # GIT_TERMINAL_PROMPT=1 in, so only the hook's own `GIT_TERMINAL_PROMPT=0` can produce GTP=0 (the harness exports 0).
  out=$(printf '%s' "$(make_payload "$work" "$T_MERGED_INCONCLUSIVE")" | GIT_TERMINAL_PROMPT=1 PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  assert_deny "T-merged-4 ls-remote rc $rc keeps the fetch-failure deny" "$incidents" "$out" "$exit_code"
  reason=$(_reason "$out")
  [[ "$reason" == *"git fetch origin $b"*"failed"* && "$(cat "$tmp/ls-remote.calls" 2>/dev/null)" == "$(_expected_lsremote_call)" ]] && ok=1
  _check "T-merged-4 rc $rc: today's deny text, and one bounded prompt-free ls-remote with the modeled argv" "$ok" "reason=$reason calls=$(cat "$tmp/ls-remote.calls" 2>/dev/null)"
  rm -rf "$tmp"
}
t_merged_4_lsremote_read_failure_deny() { _t_merged_4_row 128; }
t_merged_4b_lsremote_present_deny() { _t_merged_4_row 0; }
t_merged_4c_lsremote_timeout_deny() { _t_merged_4_row 124; }

# --- T-merged-5: full refname, never `--heads <b>` (sibling refs/heads/x/<b> on origin) → ALLOW ----------
# Under an inconclusive trigger the full-refname read gets rc 2 and allows; a `--heads <b>` suffix match
# reads the sibling (the fixture asserts it would), gets rc 0, falls to today's deny and names `git push`.
t_merged_5_full_refname_allow() {
  local tmp work origin incidents out exit_code=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat-merged-5" 1)
  assert_fixture_dir "$work"  # a FATAL inside the fixture exits only its subshell; empty work must stop the suite
  out=$(printf '%s' "$(make_payload "$work" "$T_MERGED_INCONCLUSIVE")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>"$tmp/stderr") || exit_code=$?
  assert_ref_gone_allow "T-merged-5 sibling refs/heads/x/<b> does not read as the branch" "$incidents" "$out" "$exit_code" "$tmp/stderr" "feat-merged-5"
  rm -rf "$tmp"
}

# --- T-merged-6: ref gone + inconclusive + one unpushed commit → DENY (CTO F1: allow only at zero) -------
t_merged_6_inconclusive_unpushed_deny() {
  local tmp work origin incidents out exit_code=0 reason ok=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat-merged-6" 0 1)
  assert_fixture_dir "$work"
  out=$(printf '%s' "$(make_payload "$work" "$T_MERGED_INCONCLUSIVE")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  assert_deny "T-merged-6 ref gone + inconclusive + unpushed commit denies" "$incidents" "$out" "$exit_code"
  reason=$(_reason "$out")
  [[ "$reason" == *"origin/feat-merged-6 no longer exists"* && "$reason" == *" 1 $T_MERGED_CHERRY $T_MERGED_RECOVERY" \
     && "$reason" != *"git push"* ]] && ok=1
  _check "T-merged-6 deny counts the stranded commit, never \`git push\`" "$ok" "$reason"
  rm -rf "$tmp"
}

# --- T-merged-7: ref gone + inconclusive, orchestrated child → the control-plane DENY ------------------
# 7 by branch name (feat-orc-*), 7b by the metadata file on an ordinary branch name.
_t_merged_7_row() {
  local label="$1" b="$2" metadata="$3" tmp work origin incidents out exit_code=0 ok=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "$b")
  assert_fixture_dir "$work"
  if [[ "$metadata" == 1 ]]; then mkdir -p "$work/.soleur"; echo '{}' > "$work/.soleur/orchestrated-child.json"; fi
  out=$(printf '%s' "$(make_payload "$work" "$T_MERGED_INCONCLUSIVE")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  assert_deny "T-merged-$label orchestrated child + ref gone + inconclusive denies" "$incidents" "$out" "$exit_code"
  [[ "$(_reason "$out")" == "[trigger: lex-parse-fail] BLOCKED: orchestrated-child merge state is a deleted branch: origin/$b no longer exists, so the child's PR/head binding and scope gate cannot run; run post-merge steps from a fresh worktree on origin/main. Control-plane children fail closed rather than falling through the ordinary branch-state pass-throughs." ]] && ok=1
  _check "T-merged-$label deny is the orchestrated control-plane deny, naming the deleted branch" "$ok" "$(_reason "$out")"
  rm -rf "$tmp"
}
t_merged_7_orchestrated_name_deny() { _t_merged_7_row 7 "feat-orc-merged" 0; }
t_merged_7b_orchestrated_metadata_deny() { _t_merged_7_row 7b "feat-merged-7b" 1; }

# --- T-merged-8: ref gone + inconclusive, the unpushed count cannot be read → DENY (fails closed) --------
# A `git` shim fails only `rev-list`; the real git answers everything else (the ls-remote probe included).
t_merged_8_count_unreadable_deny() {
  local tmp work origin incidents out exit_code=0 real_git ok=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat-merged-8")
  assert_fixture_dir "$work"
  real_git=$(command -v git)
  mkdir -p "$tmp/bin"
  cat > "$tmp/bin/git" <<SH
#!/usr/bin/env bash
for a in "\$@"; do [[ "\$a" == rev-list ]] && { echo rev-list >> "$tmp/rev-list.calls"; exit 1; }; done
exec "$real_git" "\$@"
SH
  chmod +x "$tmp/bin/git"
  out=$(printf '%s' "$(make_payload "$work" "$T_MERGED_INCONCLUSIVE")" | PATH="$tmp/bin:$PATH" INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  assert_deny "T-merged-8 ref gone + unreadable unpushed count denies" "$incidents" "$out" "$exit_code"
  # shellcheck disable=SC2016  # literal deny text
  [[ "$(_reason "$out")" == *' The local commits on no origin/* tracking ref could not be counted: check `git log HEAD --not --remotes=origin` before leaving this worktree. '* && -s "$tmp/rev-list.calls" ]] && ok=1
  _check "T-merged-8 deny says the count could not be read" "$ok" "$(_reason "$out")"
  rm -rf "$tmp"
}

# --- T-merged-9 / 9b: origin/main merged in locally is not counted as stranded (CTO ruling F5, fork D) ------
# 9: HEAD reset onto an advanced origin/main → every commit on an origin/* tracking ref → the inconclusive allow (the old
# `origin/<b>..HEAD` count read main's commit as one stranded commit). 9b: a local --no-ff merge of
# origin/main → exactly the merge commit is stranded (the old count said 2).
_advance_origin_main() { # <work>
  local work="$1" c
  assert_fixture_dir "$work"
  c=$(git -C "$work" commit-tree -p refs/remotes/origin/main -m "main advance" "$(git -C "$work" rev-parse 'refs/remotes/origin/main^{tree}')")
  git -C "$work" push -q origin "$c:refs/heads/main"
  git -C "$work" fetch -q --no-tags origin main
}
t_merged_9_main_reset_allow() {
  local tmp work origin incidents out exit_code=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat-merged-9")
  assert_fixture_dir "$work"
  _advance_origin_main "$work"
  git -C "$work" reset -q --hard refs/remotes/origin/main
  out=$(printf '%s' "$(make_payload "$work" "$T_MERGED_INCONCLUSIVE")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>"$tmp/stderr") || exit_code=$?
  assert_ref_gone_allow "T-merged-9 ref gone + HEAD on origin/main allows" "$incidents" "$out" "$exit_code" "$tmp/stderr" "feat-merged-9"
  rm -rf "$tmp"
}
t_merged_9b_local_main_merge_counts_one() {
  local tmp work origin incidents out exit_code=0 reason ok=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat-merged-9b")
  assert_fixture_dir "$work"
  _advance_origin_main "$work"
  git -C "$work" merge -q --no-ff -m "merge origin/main" refs/remotes/origin/main
  out=$(printf '%s' "$(make_payload "$work" "$T_MERGED_INCONCLUSIVE")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  assert_deny "T-merged-9b ref gone + a local merge of origin/main denies" "$incidents" "$out" "$exit_code"
  reason=$(_reason "$out")
  [[ "$reason" == *" 1 $T_MERGED_CHERRY $T_MERGED_RECOVERY" ]] && ok=1
  _check "T-merged-9b counts only the merge commit, not origin/main's commit" "$ok" "$reason"
  rm -rf "$tmp"
}

# --- T-merged-10: a tag named origin/<b> at HEAD cannot answer the count → DENY ---------------------------
# `origin/<b>` as a short name resolves refs/tags/origin/<b> before refs/remotes/; --remotes= never reads tags.
# A tracking ref of ANOTHER remote at HEAD must not hide it either (`--not --remotes` would).
t_merged_10_impostor_tag_deny() {
  local tmp work origin incidents out exit_code=0 reason ok=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat-merged-10" 0 1)
  assert_fixture_dir "$work"
  # repo-boundary-tag-exempt: impostor tag inside this row's own mktemp fixture repo (the gate must not count a tag named origin/<b> as on origin); re-review trigger: void if the site stops tagging inside a fixture root the suite itself created.
  git -C "$work" tag "origin/feat-merged-10" HEAD
  git -C "$work" update-ref refs/remotes/other/feat-merged-10 HEAD  # another remote: only origin's refs count
  out=$(printf '%s' "$(make_payload "$work" "$T_MERGED_INCONCLUSIVE")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  assert_deny "T-merged-10 ref gone + impostor tag origin/<b> at HEAD still denies" "$incidents" "$out" "$exit_code"
  reason=$(_reason "$out")
  [[ "$reason" == *" 1 $T_MERGED_CHERRY $T_MERGED_RECOVERY" ]] && ok=1
  _check "T-merged-10 the tag did not hide the stranded commit" "$ok" "$reason"
  rm -rf "$tmp"
}

# --- T-merged-11: the tracking ref pruned after the remote branch was deleted → PASS-THROUGH (residual) ----
# A known residual (CTO ruling F5, fork B): with no refs/remotes/origin/<b>, the gate cannot tell a merged
# branch from a never-pushed one and passes. pre-merge-rebase.sh T-GONE2 pins that its sync still does not
# push the branch back. This row fails when that changes, so the header and this row move together.
t_merged_11_pruned_tracking_ref_passes() {
  local tmp work origin incidents out exit_code=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_ref_gone_branch "$tmp" "feat-merged-11")
  assert_fixture_dir "$work"
  git -C "$work" fetch -q --no-tags --prune origin
  if git -C "$work" rev-parse --verify -q refs/remotes/origin/feat-merged-11 >/dev/null; then
    printf 'FATAL: T-merged-11 fixture still has refs/remotes/origin/feat-merged-11 after fetch --prune\n' >&2
    exit 2
  fi
  out=$(printf '%s' "$(make_payload "$work" "gh pr merge 5 --squash")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  assert_pass "T-merged-11 pruned tracking ref + definite merge passes through (known residual)" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T-live-3: live branch, one unpushed commit, merge-shaped wait loop → DENY ------------------------
# A regression pin (plan mutation #4): the live path is untouched by the ref-gone arm.
t_live_3_wait_loop_deny() {
  local tmp work origin incidents out exit_code=0 ok=0
  tmp=$(mktemp -d -p "$SUITE_TMP")
  read -r work origin incidents < <(make_synced_branch "$tmp" "feat-live-wait")
  assert_fixture_dir "$work"
  echo "fix" > "$work/fix.txt"
  git -C "$work" add fix.txt
  git -C "$work" commit -q -m "unpushed fix"
  out=$(printf '%s' "$(make_payload "$work" "until gh pr checks 5 --required >/dev/null 2>&1; do sleep 30; done; gh pr merge 5 --squash --auto")" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  assert_deny "T-live-3 merge-shaped wait loop with an unpushed commit denies" "$incidents" "$out" "$exit_code"
  [[ "$(_reason "$out")" == *"local commit(s) not pushed"* ]] && ok=1
  _check "T-live-3 deny is the unpushed-commits deny" "$ok" "$(_reason "$out")"
  rm -rf "$tmp"
}

# --- Instrument self-test: assert_pass / assert_deny / _check must be able to FAIL ------------------------
# Reported with printf + exit, never through the helpers under test (ADR-193).
_assert_selftest() {
  local p0="$PASS" f0="$FAIL" t0="$TOTAL" d; d=$(mktemp -d)
  assert_pass "self-test" "$d" '{"hookSpecificOutput":{"permissionDecision":"deny"}}' 0 >/dev/null
  assert_deny "self-test" "$d" "" 0 >/dev/null
  assert_pass "self-test" "$d" "" 0 >/dev/null
  _check "self-test" 0 "" >/dev/null
  _check "self-test" 1 "" >/dev/null
  rm -rf "$d"
  if [[ "$FAIL" != "$((f0 + 3))" || "$PASS" != "$((p0 + 2))" || "$TOTAL" != "$((t0 + 5))" ]]; then
    printf 'FATAL: anti-vacuity: assert_pass/assert_deny/_check did not move their counters (PASS %s->%s FAIL %s->%s)\n' \
      "$p0" "$PASS" "$f0" "$FAIL" >&2
    exit 2
  fi
  PASS="$p0"; FAIL="$f0"; TOTAL="$t0"
}
_assert_selftest

# Counted at the CALL SITE (ADR-193), so deleting a case or its call trips the floor below.
CASES=0
for _case in t1_unpushed_commits_deny \
             t2_clean_state_pass \
             t3_on_main_pass \
             t4_detached_head_pass \
             t5_no_upstream_pass \
             t6_non_merge_command_pass \
             t7_chained_command_deny \
             t7b_rtk_prefixed_merge_deny \
             t8_substring_false_positive_pass \
             t9_fetch_failure_deny \
             t10_settings_json_valid \
             t11_hook_ordering \
             t12_emit_incident_prefix_length \
             t13_incidents_redirect \
             t14_stdout_json_clean \
             t15_commit_body_fp_pass \
             t16_disarm_with_unpushed_pass \
             t17_disarm_lookalikes_deny \
             t17b_disarm_hint \
             t17c_fetch_failed_disarm_hint \
             t17d_every_deny_uses_helper \
             t18_orchestrated_missing_metadata_deny \
             t19_orchestrated_wrong_base_deny \
             t20_orchestrated_scope_deny \
             t21_orchestrated_scope_pass \
             t22_orchestrated_chained_target_deny \
             t23_orchestrated_nonnumeric_chain_deny \
             t24_orchestrated_numeric_prefix_deny \
             t25_orchestrated_global_flag_chain_deny \
             t26_orchestrated_process_substitution_deny \
             t27_orchestrated_global_single_target_deny \
             t28_orchestrated_pipe_target_deny \
             t29_orchestrated_quoted_substitution_deny \
             t30_orchestrated_substitution_only_deny \
             t31_orchestrated_process_substitution_only_deny \
             t32_orchestrated_repo_retarget_deny \
             t33_orchestrated_shell_expansion_deny \
             t34_orchestrated_heredoc_mention_pass \
             t35_orchestrated_control_wrapper_trigger_deny \
             t36_orchestrated_shell_payload_trigger_deny \
             t37_orchestrated_backticked_mention_pass \
             t38_orchestrated_hidden_executable_trigger_deny \
             t39_orchestrated_prefix_retarget_deny \
             t40_orchestrated_unquoted_heredoc_substitution_deny \
             t41_orchestrated_env_s_payload_deny \
             t42_orchestrated_expansion_trigger_deny \
             t43_orchestrated_interpreter_stdin_trigger_deny \
             t44_orchestrated_application_documentation_pass \
             t45_orchestrated_detached_head_deny \
             t46_orchestrated_missing_upstream_deny \
             t47_orchestrated_lexer_indirection_deny \
             t48_orchestrated_lexer_bound_deny \
             t49_brace_group_without_merge_pass \
             t50_brace_group_with_merge_deny \
             t51_non_merge_false_positives_pass \
             t52_denial_class_reporting \
             t_merged_1_definite_deny \
             t_merged_1b_definite_unpushed_deny \
             t_merged_1c_lexer_definite_deny \
             t_merged_2_inconclusive_allow \
             t_merged_2a_lexer_rc3_allow \
             t_merged_2b_stdin_shell_allow \
             t_merged_2c_rc2_raw_mention_allow \
             t_merged_3_non_merge_allow \
             t_merged_4_lsremote_read_failure_deny \
             t_merged_4b_lsremote_present_deny \
             t_merged_4c_lsremote_timeout_deny \
             t_merged_5_full_refname_allow \
             t_merged_6_inconclusive_unpushed_deny \
             t_merged_7_orchestrated_name_deny \
             t_merged_7b_orchestrated_metadata_deny \
             t_merged_8_count_unreadable_deny \
             t_merged_9_main_reset_allow \
             t_merged_9b_local_main_merge_counts_one \
             t_merged_10_impostor_tag_deny \
             t_merged_11_pruned_tracking_ref_passes \
             t_live_3_wait_loop_deny; do
  "$_case"
  CASES=$((CASES + 1))
done
EXPECTED_CASES=77
if [[ "$CASES" -ne "$EXPECTED_CASES" ]]; then
  printf 'FATAL: ran %s cases, expected exactly %s\n' "$CASES" "$EXPECTED_CASES" >&2
  exit 1
fi

_tpl_check "$SUITE_TMP/synced-template"
if [[ -e "$SUITE_TMP/tpl-changed" ]]; then
  printf 'FATAL: a shared fixture (the branch template or the approved graph) changed during the run: a case wrote outside its own copy\n' >&2
  exit 1
fi

echo
echo "PASS=$PASS FAIL=$FAIL TOTAL=$TOTAL CASES=$CASES"
[[ "$FAIL" -eq 0 ]] || exit 1
