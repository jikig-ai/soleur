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
  git -C "$dir" init -q
  git -C "$dir" symbolic-ref HEAD refs/heads/main
  git -C "$dir" config user.email test@test.local
  git -C "$dir" config user.name "Test User"
  git -C "$dir" config commit.gpgsign false
}

# Build a work-tree cloned from a fresh bare origin, on a feature branch
# tracking origin/<branch>. Echoes "$work $origin $incidents" to stdout.
make_synced_branch() {
  local tmp="$1" branch="$2"
  local work="$tmp/work" origin="$tmp/origin.git" incidents="$tmp/incidents"
  assert_fixture_dir "$tmp"
  mkdir -p "$work" "$incidents"
  git init -q --bare "$origin"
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
  echo "$work $origin $incidents"
}


write_orchestrated_authority() {
  local work="$1" branch="$2" hints_json="$3"
  local state="$work/.git/soleur-session-state/feature-orchestrator/run-test"
  local graph_hash envelope_hash
  envelope_hash="abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789"
  mkdir -p "$state" "$work/.soleur"
  cat > "$state/candidate-graph.json" <<JSON
{"schema_version":1,"origin":{"design_path":"test/design.md","design_sha256":"175d5be0fedfc5eda4816b64eafc4607265eef1daae98755e5f4364f55a8ce2f","parent_issue":null},"nodes":[{"id":"x","title":"x","scope":"x","exclusions":[],"depends_on":[],"file_hints":$hints_json,"acceptance":["x"],"shared_resources":[]}]}
JSON
  node "$REPO_ROOT/plugins/soleur/skills/feature-orchestrator/scripts/feature-orchestrator.mjs" canonicalize --graph "$state/candidate-graph.json" --out "$state/approved-graph.json" >/dev/null
  graph_hash=$(sha256sum "$state/approved-graph.json" | awk '{print $1}')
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
  count=$(wc -l < "$jsonl" | tr -d ' ')
  seen_rule=$(jq -r '.rule_id' < "$jsonl" | head -1)
  seen_event=$(jq -r '.event_type' < "$jsonl" | head -1)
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


# --- T16: orchestrated-child out-of-scope diff → DENY --------------------
t16_orchestrated_scope_deny() {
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
  assert_deny "T16 orchestrated out-of-scope diff" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- T17: orchestrated-child in-scope diff → PASS + artifact --------------
t17_orchestrated_scope_pass() {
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
  assert_pass "T17 orchestrated in-scope diff" "$incidents" "$out" "$exit_code"
  if [[ -f "$work/.soleur/orchestrated-scope-verification.json" ]] && grep -q '"ok":true' "$work/.soleur/orchestrated-scope-verification.json"; then
    echo "PASS: T17 scope verification artifact"
    PASS=$((PASS + 1))
  else
    echo "FAIL: T17 scope verification artifact missing/not ok"
    FAIL=$((FAIL + 1))
  fi
  TOTAL=$((TOTAL + 1))
  rm -rf "$tmp"
}

t1_unpushed_commits_deny
t2_clean_state_pass
t3_on_main_pass
t4_detached_head_pass
t5_no_upstream_pass
t6_non_merge_command_pass
t7_chained_command_deny
t7b_rtk_prefixed_merge_deny
t8_substring_false_positive_pass
t9_fetch_failure_deny
t10_settings_json_valid
t11_hook_ordering
t12_emit_incident_prefix_length
t13_incidents_redirect
t14_stdout_json_clean
t15_commit_body_fp_pass
t16_orchestrated_scope_deny
t17_orchestrated_scope_pass
t18_orchestrated_missing_metadata_deny
t19_orchestrated_wrong_base_deny

echo
echo "PASS=$PASS FAIL=$FAIL TOTAL=$TOTAL"
[[ "$FAIL" -eq 0 ]] || exit 1
