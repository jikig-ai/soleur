#!/usr/bin/env bash
# Fixture-based tests for pre-merge-rebase.sh. Asserts each of the four deny
# branches calls emit_incident with the expected rule_id + event_type=deny.
#
# KNOWN LIMITATION (pinned by T-Q13): the merge-queue skip applies only to `gh pr merge` spellings the PR-number
# parser resolves (one bare number among the flags in any order, same-repo -R/--repo/GH_REPO, chained cd). A
# `#4242` operand (a shell comment: gh gets no selector) and a PR URL operand are not resolved (state L), so a
# queued PR merged in that spelling is still synced and pushed; the parser also feeds the review gate's deny
# text, so widening it is a gate change, not a queue change.
#
# Isolation: each test builds its own work-tree (git repo) plus a separate
# "incidents root" directory under mktemp. INCIDENTS_REPO_ROOT redirects
# emit_incident's writes into the incidents root so the operator's real
# .claude/.rule-incidents.jsonl is not polluted.

set -euo pipefail

# Redirect incident telemetry into a per-suite sandbox BEFORE any case runs.
# Inline per-call `INCIDENTS_REPO_ROOT=… bash "$HOOK"` is what leaked here:
# it was set on some invocations and missed on others, which greps identically
# to full isolation. See the helper header.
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
HOOK="$SCRIPT_DIR/pre-merge-rebase.sh"

PASS=0
FAIL=0
TOTAL=0

command -v jq >/dev/null 2>&1 || { echo "UNRESOLVED: jq missing — this suite asserted nothing; install jq"; exit 3; }
command -v git >/dev/null 2>&1 || { echo "UNRESOLVED: git missing — this suite asserted nothing; install git"; exit 3; }
# The session-hold gate's run/mention split is its perl tokenizer (lib/sh-tok.pl); the perl-less rows build their own PATH.
command -v perl >/dev/null 2>&1 || { echo "UNRESOLVED: perl missing — this suite asserted nothing; install perl"; exit 3; }

# The hook's `gh` calls resolve the repository from the fixture's remotes (a local
# bare path → "no GitHub remote" → fast, offline failure). GH_REPO/GH_HOST would
# make gh skip the remotes and reach the real API from every case (#8778).
unset GH_REPO GH_HOST

init_git_repo() {
  local dir="$1"
  assert_fixture_dir "$dir"
  git -C "$dir" init -q
  git -C "$dir" symbolic-ref HEAD refs/heads/main
  git -C "$dir" config user.email test@test.local
  git -C "$dir" config user.name "Test User"
  git -C "$dir" config commit.gpgsign false
}

# Attach a local bare origin and publish the current branch as main.
#
# Since #6724 both local review-evidence signals are scoped to
# `origin/main..HEAD`, so a repo with no origin has no resolvable range: every
# signal comes back empty and the gate denies with
# rf-never-skip-qa-review-before-merging, regardless of what the test was
# actually trying to exercise. Any test that needs to get PAST the gate needs a
# real origin. Bare + local keeps it offline-safe.
#
# Call AFTER the initial commit (there must be something to push).
attach_origin() {
  local work="$1" origin="$2"
  assert_fixture_dir "$work"
  git init -q --bare -b main "$origin"
  git -C "$work" remote add origin "$origin"
  git -C "$work" push -q origin HEAD:main
  git -C "$work" fetch --no-tags -q origin
}

# Seed review evidence AS A COMMIT ON THE CURRENT BRANCH.
#
# Under branch scoping, evidence only counts if it lives on a commit unique to
# the branch — an uncommitted or already-on-main todos/ file is precisely what
# the #6724 fix stops honouring. Callers that want the vacuity case (evidence
# present in the tree but NOT introduced by this branch) must seed it on main
# BEFORE forking, via seed_review_evidence_on_main.
seed_review_evidence() {
  local work="$1"
  assert_fixture_dir "$work"
  mkdir -p "$work/todos"
  echo "code-review" > "$work/todos/sample.md"
  git -C "$work" add todos/sample.md
  git -C "$work" commit -q -m "review: findings for this branch"
}

# Seed a long-lived review todo on MAIN, pre-fork. This is the exact state that
# made the old repo-global grep unfailable: the file is present in the working
# tree of every branch forever, so a branch that never ran review still looked
# reviewed.
seed_review_evidence_on_main() {
  local work="$1"
  assert_fixture_dir "$work"
  mkdir -p "$work/todos"
  echo "code-review" > "$work/todos/legacy-finding.md"
  git -C "$work" add todos/legacy-finding.md
  git -C "$work" commit -q -m "chore: long-lived review todo on main"
}

make_payload() {
  local cwd="$1" cmd="$2"
  jq -nc --arg c "$cwd" --arg x "$cmd" \
    '{tool_input: {command: $x}, cwd: $c}'
}

# assert_deny <name> <incidents_root> <stdout> <exit_code> <expected_rule_id>
assert_deny() {
  local name="$1" incidents="$2" out="$3" exit_code="$4" expected="$5"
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
        && "$seen_rule" == "$expected" && "$seen_event" == "deny" ]]; then
    echo "PASS: $name"
    PASS=$((PASS + 1))
  else
    echo "FAIL: $name"
    echo "  exit=$exit_code decision=$decision count=$count rule=$seen_rule event=$seen_event"
    echo "  expected: rule=$expected event=deny count=1 decision=deny"
    FAIL=$((FAIL + 1))
  fi
  TOTAL=$((TOTAL + 1))
}

# assert_no_intercept <name> <incidents_root> <stdout> <exit_code>
# Inverse of assert_deny: the early-exit (no-merge-detected) path must exit 0,
# emit NO stdout, and write NO incidents jsonl (the hook returns before any
# emit_incident). Used by the #4600 false-positive cases and the malformed-JSON
# fail-open case.
assert_no_intercept() {
  local name="$1" incidents="$2" out="$3" exit_code="$4"
  local jsonl="$incidents/.claude/.rule-incidents.jsonl"
  local ok=1
  if [[ "$exit_code" -ne 0 ]]; then ok=0; fi
  if [[ -n "$out" ]]; then ok=0; fi
  if [[ -f "$jsonl" ]]; then ok=0; fi
  if [[ "$ok" -eq 1 ]]; then
    echo "PASS: $name"
    PASS=$((PASS + 1))
  else
    echo "FAIL: $name"
    echo "  exit=$exit_code stdout=${out:-<empty>} jsonl_exists=$([[ -f "$jsonl" ]] && echo yes || echo no)"
    echo "  expected: exit=0 stdout=<empty> jsonl_exists=no"
    FAIL=$((FAIL + 1))
  fi
  TOTAL=$((TOTAL + 1))
}

run_hook() {
  local incidents="$1" payload="$2"
  # Capture stdout; stderr goes to /dev/null to keep test output clean.
  INCIDENTS_REPO_ROOT="$incidents" printf '%s' "$payload" | "$HOOK" 2>/dev/null
}

# --- T1: review-evidence gate (no review evidence present) ---------------
t1_review_evidence_gate() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  git -C "$work" commit -q --allow-empty -m "init"
  git -C "$work" checkout -q -b feat-no-review
  git -C "$work" commit -q --allow-empty -m "feature work"
  # No todos/, no review commit, no remote with open PR.

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 123 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T1 review-evidence gate" "$incidents" "$out" "$exit_code" \
    "rf-never-skip-qa-review-before-merging"
  rm -rf "$tmp"
}

# --- T2: uncommitted changes ---------------------------------------------
t2_uncommitted_changes() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  echo "initial" > "$work/file.txt"
  git -C "$work" add file.txt
  git -C "$work" commit -q -m "init"
  # Needs a real origin: the review-evidence signals are scoped to
  # `origin/main..HEAD` since #6724, and without one this test denies at the
  # review gate instead of reaching the uncommitted-changes check it exercises.
  attach_origin "$work" "$tmp/origin.git"
  git -C "$work" checkout -q -b feat-dirty
  seed_review_evidence "$work"
  # Dirty the tree (tracked file modified but not committed).
  echo "dirty" > "$work/file.txt"

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 124 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T2 uncommitted changes" "$incidents" "$out" "$exit_code" \
    "hr-when-a-command-exits-non-zero-or-prints"
  rm -rf "$tmp"
}

# --- T3: merge conflict --------------------------------------------------
t3_merge_conflict() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" origin="$tmp/origin.git" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  git init -q --bare -b main "$origin"

  init_git_repo "$work"
  echo "base" > "$work/file.txt"
  git -C "$work" add file.txt
  git -C "$work" commit -q -m "init"
  git -C "$work" remote add origin "$origin"
  git -C "$work" push -q origin main

  # Feature branch with conflicting change.
  git -C "$work" checkout -q -b feat-conflict
  echo "feature side" > "$work/file.txt"
  git -C "$work" commit -aq -m "feature change"
  seed_review_evidence "$work"

  # Update origin/main with a diverging change via a second clone.
  local other="$tmp/other"
  git clone -q "$origin" "$other"
  git -C "$other" config user.email test@test.local
  git -C "$other" config user.name "Test User"
  echo "main side" > "$other/file.txt"
  git -C "$other" commit -aq -m "main change"
  git -C "$other" push -q origin main

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 125 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T3 merge conflict" "$incidents" "$out" "$exit_code" \
    "hr-when-a-command-exits-non-zero-or-prints"
  rm -rf "$tmp"
}

# --- T3b: the resolver's refusal reaches the agent in the deny reason --------
# The hook's stderr is not shown to the agent; the deny reason is. When the regen resolver
# declines, its [regen-on-conflict] line must be in permissionDecisionReason, or the agent is
# told only to "resolve manually" — which for a generated artifact is the wrong remedy.
t3b_regen_diagnosis_in_deny() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  local work="$tmp/work" origin="$tmp/origin.git" incidents="$tmp/incidents"
  assert_fixture_dir "$work"
  mkdir -p "$work/plugins/soleur/scripts" "$incidents"
  git init -q --bare -b main "$origin"
  init_git_repo "$work"
  cp "$SCRIPT_DIR/../../plugins/soleur/scripts/resolve-regenerable-conflicts.sh" "$work/plugins/soleur/scripts/"
  echo "base" > "$work/file.txt"
  git -C "$work" add -A
  git -C "$work" commit -q -m "init"
  git -C "$work" remote add origin "$origin"
  git -C "$work" push -q origin main
  git -C "$work" checkout -q -b feat-conflict-regen
  echo "feature side" > "$work/file.txt"
  git -C "$work" commit -aq -m "feature change"
  seed_review_evidence "$work"
  local other="$tmp/other"
  git clone -q "$origin" "$other"
  git -C "$other" config user.email test@test.local
  git -C "$other" config user.name "Test User"
  echo "main side" > "$other/file.txt"
  git -C "$other" commit -aq -m "main change"
  git -C "$other" push -q origin main

  local payload out exit_code=0 reason
  payload=$(make_payload "$work" "gh pr merge 126 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" XDG_CACHE_HOME="$tmp/xdg" "$HOOK" 2>/dev/null) || exit_code=$?
  reason=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""' 2>/dev/null || echo "")
  TOTAL=$((TOTAL + 1))
  if [[ "$reason" == *"[regen-on-conflict] not applicable: conflicted path is not regenerable: file.txt"* ]]; then
    echo "PASS: T3b the resolver's refusal is in the deny reason"; PASS=$((PASS + 1))
  else
    echo "FAIL: T3b the deny reason lacks the resolver's diagnosis: $reason"; FAIL=$((FAIL + 1))
  fi
}

# --- T4: push failure ----------------------------------------------------
t4_push_failure() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" origin="$tmp/origin.git" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  git init -q --bare -b main "$origin"

  init_git_repo "$work"
  # Eight lines: the branch edits the head line and the incoming delta appends
  # at the tail — an OVERLAP that still merges cleanly. Since #9401 a disjoint
  # incoming delta skips the sync entirely, which would make this test's push
  # never run and the asserted deny unreachable.
  printf 'l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\n' > "$work/file.txt"
  git -C "$work" add file.txt
  git -C "$work" commit -q -m "init"
  git -C "$work" remote add origin "$origin"
  git -C "$work" push -q origin main

  # Feature branch with a non-conflicting change.
  git -C "$work" checkout -q -b feat-pushfail
  echo "feat" > "$work/feature.txt"
  sed -i '1s/.*/branch-l1/' "$work/file.txt"
  git -C "$work" add feature.txt file.txt
  git -C "$work" commit -q -m "feature change"
  seed_review_evidence "$work"

  # Diverge origin/main so the hook actually attempts a merge + push.
  local other="$tmp/other"
  git clone -q "$origin" "$other"
  git -C "$other" config user.email test@test.local
  git -C "$other" config user.name "Test User"
  echo "main-only" > "$other/mainfile.txt"
  echo "l9" >> "$other/file.txt"
  git -C "$other" add mainfile.txt file.txt
  git -C "$other" commit -q -m "main change"
  git -C "$other" push -q origin main

  # Install pre-receive hook on origin that rejects every push.
  cat > "$origin/hooks/pre-receive" <<'EOF'
#!/bin/sh
echo "rejected by test pre-receive hook" >&2
exit 1
EOF
  chmod +x "$origin/hooks/pre-receive"

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 126 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T4 push failure" "$incidents" "$out" "$exit_code" \
    "hr-when-a-command-exits-non-zero-or-prints"
  rm -rf "$tmp"
}

# --- #4600 false-positive cases: gh pr merge text inside a commit message ---
# These commits document the rule "do not hand-roll gh pr merge"; the hook must
# NOT mistake them for a merge. Each asserts the early-exit (no-intercept) path.

# T-FP1: multi-line `git commit -m` body whose body line STARTS with gh pr merge
# (triggers the `^` anchor of the merge-detection regex against the body text).
t_fp1_commit_body_newline() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  git -C "$work" commit -q --allow-empty -m "init"
  git -C "$work" checkout -q -b feat-fp1

  local payload out exit_code=0
  payload=$(make_payload "$work" 'git commit -m "do not hand-roll
gh pr merge directly"')
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_no_intercept "T-FP1 commit body newline-prefixed gh pr merge" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# T-FP2: body contains a chain-operator + gh pr merge inside the quoted message.
t_fp2_commit_body_chain_op() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  git -C "$work" commit -q --allow-empty -m "init"
  git -C "$work" checkout -q -b feat-fp2

  local payload out exit_code=0
  payload=$(make_payload "$work" 'git commit -m "docs: avoid && gh pr merge --auto in runbooks"')
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_no_intercept "T-FP2 commit body chain-op gh pr merge --auto" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# T-FP3: body contains a numbered `gh pr merge 4598` mid-line. NOTE: this case
# already passes against the PRE-FIX hook because the anchor regex requires a
# chain-op/anchor token (^, &&, ||, ;, " -- ") immediately before the verb, and
# a mid-line " ... gh pr merge 4598 ..." has only a space before it. It is kept
# as an ANCHORED-REGEX regression guard: if someone ever loosens the anchor
# group to match the verb anywhere, this case starts failing — and it documents
# why issue option (b) "require a PR-number arg" is insufficient as a sole fix
# (a numbered merge in a body would still match an anchor-free regex).
t_fp3_commit_body_numbered() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  git -C "$work" commit -q --allow-empty -m "init"
  git -C "$work" checkout -q -b feat-fp3

  local payload out exit_code=0
  payload=$(make_payload "$work" 'git commit -m "docs: never hand-roll gh pr merge 4598 directly"')
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_no_intercept "T-FP3 commit body numbered gh pr merge 4598" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# T-FP4: bare `git commit -F - <<EOF … EOF` heredoc body (NOT wrapped in quotes)
# whose body line starts with the verb. This is the shape the branch is named
# for; the quote-strip alone does not cover it (no surrounding quotes), so the
# heredoc-body strip in the SCAN derivation is what makes this no-intercept.
# True RED against the pre-fix hook (which intercepts via the ^-anchor).
t_fp4_commit_body_heredoc() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  git -C "$work" commit -q --allow-empty -m "init"
  git -C "$work" checkout -q -b feat-fp4

  local payload out exit_code=0
  payload=$(make_payload "$work" 'git commit -F - <<EOF
do not hand-roll
gh pr merge directly
EOF')
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_no_intercept "T-FP4 bare heredoc commit body" "$incidents" "$out" "$exit_code"
  rm -rf "$tmp"
}

# --- Anti-regression: real merges must STILL fire the review-evidence gate ---

# T5: bare `gh pr merge 123 --squash`, no review evidence ⇒ deny (same as T1 but
# kept as an explicit anti-regression anchor for the quote-strip change).
t5_bare_merge_fires() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  git -C "$work" commit -q --allow-empty -m "init"
  git -C "$work" checkout -q -b feat-t5
  git -C "$work" commit -q --allow-empty -m "feature work"

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 123 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T5 bare merge fires" "$incidents" "$out" "$exit_code" \
    "rf-never-skip-qa-review-before-merging"
  # The deny reason is the only text an agent sees. It must name the split-command
  # remedy, because a chained `emit-review-trailer.sh && gh pr merge` is evaluated
  # (and denied) before the trailer commit exists (#8611).
  local reason
  reason=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""' 2>/dev/null || echo "")
  TOTAL=$((TOTAL + 1))
  if [[ "$reason" == *"as its own command, then git push, then re-issue gh pr merge"* ]]; then
    echo "PASS: T5b deny reason names the split trailer/push/merge remedy"; PASS=$((PASS + 1))
  else
    echo "FAIL: T5b deny reason lacks the split-command remedy: $reason"; FAIL=$((FAIL + 1))
  fi
  rm -rf "$tmp"
}

# T6: `git commit -m "wip" && gh pr merge 123 --squash` — a REAL chained merge
# after a commit. The quote-strip must blank only "wip" and leave the chained
# `&& gh pr merge` intact so the gate still fires. Guards the boundary the
# rejected leading-`git commit` skip heuristic would have broken.
t6_chained_after_commit_fires() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  git -C "$work" commit -q --allow-empty -m "init"
  git -C "$work" checkout -q -b feat-t6
  git -C "$work" commit -q --allow-empty -m "feature work"

  local payload out exit_code=0
  payload=$(make_payload "$work" 'git commit -m "wip" && gh pr merge 123 --squash')
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T6 chained-after-commit merge fires" "$incidents" "$out" "$exit_code" \
    "rf-never-skip-qa-review-before-merging"
  rm -rf "$tmp"
}

# T7: `with_lock`-wrapped form (`... -- gh pr merge 99 --squash`). The `\s--\s`
# alternative must still fire after the quote-strip.
t7_wrapped_merge_fires() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  git -C "$work" commit -q --allow-empty -m "init"
  git -C "$work" checkout -q -b feat-t7
  git -C "$work" commit -q --allow-empty -m "feature work"

  local payload out exit_code=0
  payload=$(make_payload "$work" "bash session-state.sh with_lock merge-main 600 -- gh pr merge 99 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T7 with_lock-wrapped merge fires" "$incidents" "$out" "$exit_code" \
    "rf-never-skip-qa-review-before-merging"
  rm -rf "$tmp"
}

# T7b: `rtk`-prefixed merge fires (#10248) — the wrapper-boundary fragment
# interpolates between the chain boundary and `gh pr merge`; an rtk spelling on
# an unreviewed branch must deny identically to the bare spelling.
t7b_rtk_prefixed_merge_fires() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  git -C "$work" commit -q --allow-empty -m "init"
  git -C "$work" checkout -q -b feat-t7b
  git -C "$work" commit -q --allow-empty -m "feature work"

  local payload out exit_code=0
  payload=$(make_payload "$work" "rtk gh pr merge 99 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T7b rtk-prefixed merge fires (#10248)" "$incidents" "$out" "$exit_code" \
    "rf-never-skip-qa-review-before-merging"
  rm -rf "$tmp"
}

# T8: a REAL `gh pr merge` chained AFTER a heredoc terminator must still fire.
# Guards against the heredoc-body strip over-blanking past the closing
# delimiter (which would silently bypass the review-evidence gate).
t8_merge_after_heredoc_fires() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  git -C "$work" commit -q --allow-empty -m "init"
  git -C "$work" checkout -q -b feat-t8
  git -C "$work" commit -q --allow-empty -m "feature work"

  local payload out exit_code=0
  payload=$(make_payload "$work" 'git commit -F - <<EOF
release notes body
EOF
git push && gh pr merge 8 --squash')
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T8 merge after heredoc terminator fires" "$incidents" "$out" "$exit_code" \
    "rf-never-skip-qa-review-before-merging"
  rm -rf "$tmp"
}

# --- T-MJ1: malformed-JSON stdin fails open, but NO LONGER SILENTLY ---------
# Expectation REFRESHED for #7164 (ADR-157), not relaxed.
#
# Originally this asserted exit 0, no deny, AND no incident row. The first two
# clauses are the fail-open contract and still hold: a PreToolUse hook that
# blocks every command on a jq hiccup bricks the session, because the repair is
# itself a Bash call.
#
# The third clause was the bug. "No incident row" is exactly defect 2 of #7164:
# the hook disarmed every guard it owns and left no trace, so nothing downstream
# could ever know the gate had not run. The row is now REQUIRED. Asserting its
# absence would re-pin the silent disarm this PR exists to remove.
#
# This hook is not the designated `ask` responder (guardrails.sh is), so it still
# emits no JSON of its own — the operator-visible prompt comes from that hook on
# the same tool call.
t_mj1_malformed_json_failopen() {
  local tmp; tmp=$(mktemp -d)
  local incidents="$tmp/incidents"
  mkdir -p "$incidents"

  local out exit_code=0
  out=$(printf 'not json' | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}

  local jsonl="$incidents/.claude/.rule-incidents.jsonl"
  local ok=1 detail=""
  [[ "$exit_code" -ne 0 ]] && { ok=0; detail+=" exit=$exit_code(want 0)"; }
  [[ -n "$out" ]] && { ok=0; detail+=" stdout=$out(want empty)"; }
  if [[ ! -f "$jsonl" ]]; then
    ok=0; detail+=" no incident row (want one — a silent disarm is defect 2)"
  else
    local rid
    rid=$(jq -r 'select(.kind=="hook_self_fault") | .rule_id' < "$jsonl" 2>/dev/null | head -1)
    [[ "$rid" == hook-input-* ]] || { ok=0; detail+=" rule_id=${rid:-<none>}(want hook-input-*)"; }
  fi

  if [[ "$ok" -eq 1 ]]; then
    echo "PASS: T-MJ1 malformed JSON fails open AND records the disarm"
    PASS=$((PASS + 1))
  else
    echo "FAIL: T-MJ1 malformed JSON fails open AND records the disarm"
    echo " $detail"
    FAIL=$((FAIL + 1))
  fi
  TOTAL=$((TOTAL + 1))
  rm -rf "$tmp"
}

# --- T-V1: THE VACUITY REGRESSION (#6724) --------------------------------
#
# This is the case the old gate could not fail, and the reason the fix exists.
#
# `todos/` is a tracked directory on main. Before #6724, Check 1 was a
# repo-global `grep -rl "code-review" "$WORK_DIR/todos/"`, so ONE long-lived
# review todo anywhere in that directory satisfied the gate for EVERY branch,
# forever — including a branch on which review had never run. The gate was
# structurally incapable of denying anything while that file existed.
#
# Fixture: the review todo is seeded on MAIN, PRE-FORK (never on the feature
# branch). The branch itself does real work and runs no review. The tree
# therefore still contains a "code-review"-tagged file at merge time — the old
# grep's exact input — while the branch has introduced no evidence at all.
#
# MUST DENY. If this passes-through, Check 1 has regressed to repo-global.
t_v1_vacuity_todos_on_main_only() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  echo "base" > "$work/file.txt"
  git -C "$work" add file.txt
  git -C "$work" commit -q -m "init"
  # The long-lived review todo lands on main BEFORE the fork.
  seed_review_evidence_on_main "$work"
  attach_origin "$work" "$tmp/origin.git"

  # Feature branch: real work, no review of any kind.
  git -C "$work" checkout -q -b feat-unreviewed
  echo "feature" > "$work/feature.txt"
  git -C "$work" add feature.txt
  git -C "$work" commit -q -m "feat: unreviewed work"

  # Precondition (non-vacuity of the FIXTURE): the file the old grep would have
  # matched must actually be present in the tree. Without this, the test could
  # pass because there was nothing to find rather than because scoping works.
  if ! grep -rl "code-review" "$work/todos/" >/dev/null 2>&1; then
    echo "FAIL: T-V1 fixture invalid — no code-review todo in the tree, so the"
    echo "      old repo-global grep would have found nothing either."
    FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); rm -rf "$tmp"; return
  fi

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 999 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "T-V1 vacuity: todos/ on main only must NOT count as branch evidence" \
    "$incidents" "$out" "$exit_code" "rf-never-skip-qa-review-before-merging"
  rm -rf "$tmp"
}

# --- T-V2: the zero-finding escape hatch (#6724 P0) ----------------------
#
# The mirror of T-V1. A review that finds nothing produces no todos and no
# `review:` commit — review/SKILL.md explicitly says to skip the artifact commit
# when there are no local changes. Before the trailer existed, the gate denied
# exactly those branches, with no way to proceed: the cleanest branches were the
# ones that could not merge.
#
# emit-review-trailer.sh commits `--allow-empty` with a `Reviewed-By-Soleur:`
# trailer. MUST ALLOW.
t_v2_zero_finding_trailer_allows() {
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  echo "base" > "$work/file.txt"
  git -C "$work" add file.txt
  git -C "$work" commit -q -m "init"
  attach_origin "$work" "$tmp/origin.git"

  git -C "$work" checkout -q -b feat-clean
  echo "feature" > "$work/feature.txt"
  git -C "$work" add feature.txt
  git -C "$work" commit -q -m "feat: work with nothing wrong with it"

  # An empty commit whose final paragraph is trailers only.
  #
  # The subject is deliberately NOT "review: ..." here. emit-review-trailer.sh
  # does use that subject in production (so the legacy Signal 2 pattern keeps
  # recognising it), but if this fixture used it too, the LEGACY message grep
  # would satisfy the gate and this test would pass with trailer support
  # entirely removed — proving nothing about the trailer.
  #
  # Verified by mutation: with the "review: " subject, deleting the trailer
  # lookup from the hook left this test GREEN. The neutral subject is what
  # makes the trailer the only signal that can allow this branch through.
  git -C "$work" commit -q --allow-empty -m "chore: post-review checkpoint

Machine-readable evidence that soleur:review ran on this branch.

Reviewed-By-Soleur: soleur:review"

  # Precondition: no todos/ anywhere, so Check 1 cannot be what allows this.
  if [[ -d "$work/todos" ]]; then
    echo "FAIL: T-V2 fixture invalid — todos/ exists, so the trailer is not the"
    echo "      signal under test."
    FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); rm -rf "$tmp"; return
  fi

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 998 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  local decision
  decision=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // ""' 2>/dev/null || echo "")
  if [[ "$decision" == "deny" ]]; then
    echo "FAIL: T-V2 zero-finding review with trailer was DENIED (the P0: clean branches deadlock)"
    FAIL=$((FAIL + 1))
  else
    echo "PASS: T-V2 zero-finding review with trailer is allowed past the gate"
    PASS=$((PASS + 1))
  fi
  TOTAL=$((TOTAL + 1))
  rm -rf "$tmp"
}

# --- T-V3: the REAL emit-review-trailer.sh satisfies the gate ------------
#
# T-V2 uses a hand-written fixture commit, which can drift from what the script
# actually emits — the classic "fixture drawn from what reads well rather than
# from the production artifact" failure. This runs the real script and asserts
# the gate accepts its output, so the two ends stay coupled.
#
# SCOPE, stated precisely because the distinction is easy to misread: this test
# does NOT isolate the trailer. The script's subject is "review: ...", which
# also matches the legacy Signal 2 message pattern, so this passes even with
# trailer support removed from the hook (verified by mutation). That redundancy
# is intentional in production — the script satisfies old and new gates alike —
# but it means the claim here is only "the real script's output is accepted,
# and it carries a parseable trailer" (both asserted below). T-V2 is what
# proves the trailer works on its own.
t_v3_real_script_satisfies_gate() {
  local script="$SCRIPT_DIR/../../plugins/soleur/skills/review/scripts/emit-review-trailer.sh"
  if [[ ! -f "$script" ]]; then
    echo "FAIL: T-V3 emit-review-trailer.sh not found at $script"
    FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); return
  fi
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  echo "base" > "$work/file.txt"
  git -C "$work" add file.txt
  git -C "$work" commit -q -m "init"
  attach_origin "$work" "$tmp/origin.git"
  git -C "$work" checkout -q -b feat-real-script
  echo "feature" > "$work/feature.txt"
  git -C "$work" add feature.txt
  git -C "$work" commit -q -m "feat: work"

  # Run the real script, in the repo, as review would.
  ( cd "$work" && bash "$script" --findings 0 >/dev/null 2>&1 )

  # Precondition: the script must actually have emitted a parseable trailer.
  local trailer
  trailer=$(git -C "$work" log -1 --format='%(trailers:key=Reviewed-By-Soleur,valueonly)' | tr -d '[:space:]')
  if [[ -z "$trailer" ]]; then
    echo "FAIL: T-V3 emit-review-trailer.sh produced no parseable trailer"
    FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); rm -rf "$tmp"; return
  fi

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 997 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  local decision
  decision=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // ""' 2>/dev/null || echo "")
  if [[ "$decision" == "deny" ]]; then
    echo "FAIL: T-V3 real emit-review-trailer.sh output was DENIED by the gate"
    FAIL=$((FAIL + 1))
  else
    echo "PASS: T-V3 real emit-review-trailer.sh output satisfies the gate"
    PASS=$((PASS + 1))
  fi
  TOTAL=$((TOTAL + 1))
  rm -rf "$tmp"
}

# --- T-V1b / T-V1c: the SAME vacuity, for the other two signals -----------
#
# T-V1 seeds todos/ on main and covers Signal 1 only. Mutation-verified gap:
# stripping `origin/main..HEAD` from Signal 2 (legacy subject) and from the
# trailer lookup left the whole suite GREEN, because no fixture puts either of
# those on main pre-fork. One historical `review:` commit or one trailer commit
# anywhere in main's history would then satisfy the gate for EVERY future
# branch forever — the exact regression this PR exists to close, unguarded on
# two of three signals.
#
# This matters more after this PR, not less: emit-review-trailer.sh guarantees
# main's history becomes dense with both shapes.
_vacuity_signal_case() { # <slug> <assert-name> <commit-subject> <extra-commit-body>
  local slug="$1" case_name="$2" subject="$3" body="${4:-}"
  local tmp; tmp=$(mktemp -d)
  local work="$tmp/work" incidents="$tmp/incidents"
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  echo "base" > "$work/file.txt"
  git -C "$work" add file.txt
  git -C "$work" commit -q -m "init"
  # The evidence lands on MAIN, pre-fork — never on the feature branch.
  if [[ -n "$body" ]]; then
    git -C "$work" commit -q --allow-empty -m "$subject

$body"
  else
    git -C "$work" commit -q --allow-empty -m "$subject"
  fi
  attach_origin "$work" "$tmp/origin.git"

  git -C "$work" checkout -q -b "feat-unreviewed-${slug}"
  echo "feature" > "$work/feature.txt"
  git -C "$work" add feature.txt
  git -C "$work" commit -q -m "feat: unreviewed work"

  # Precondition: the evidence must really be in main's history, or this test
  # passes because there was nothing to find rather than because scoping works.
  # Herestring, not a pipe: `git log | grep -q` under `set -o pipefail` makes
  # git take SIGPIPE when grep closes on the first match, pipefail propagates
  # the 141, and `!` inverts it into a bogus "fixture invalid". Nondeterministic
  # — it depends on whether git flushed before grep exited. Same class this PR
  # documents in the runbook.
  if ! grep -qF "${subject:0:20}" <<<"$(git -C "$work" log origin/main --oneline)"; then
    echo "FAIL: $case_name fixture invalid — evidence not present on main"
    FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); rm -rf "$tmp"; return
  fi

  local payload out exit_code=0
  payload=$(make_payload "$work" "gh pr merge 996 --squash")
  out=$(printf '%s' "$payload" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || exit_code=$?
  exit_code=${exit_code:-0}
  assert_deny "$case_name" "$incidents" "$out" "$exit_code" \
    "rf-never-skip-qa-review-before-merging"
  rm -rf "$tmp"
}

t_v1b_vacuity_review_subject_on_main() {
  _vacuity_signal_case "subject" \
    "T-V1b vacuity: a review: subject on MAIN is not this branch's evidence" \
    "review: findings from some older branch (P2)"
}

t_v1c_vacuity_trailer_on_main() {
  _vacuity_signal_case "trailer" \
    "T-V1c vacuity: a Reviewed-By-Soleur trailer on MAIN is not this branch's evidence" \
    "chore: older branch checkpoint" \
    "Reviewed-By-Soleur: soleur:review"
}

# =============================================================================
# PR-head evidence range (#8778).
#
# The PreToolUse envelope's `.cwd` is the SESSION anchor, not where an in-command
# `cd` lands. A subagent anchored at the repo root (detached HEAD) that runs
# `cd <worktree> && gh pr merge N` used to have the gate scan the ROOT's HEAD, so a
# reviewed PR was denied — and a session in reviewed worktree A merging unreviewed
# PR B was allowed. The hook now resolves PR N's head via `gh pr view`; these cases
# drive it through a `gh` binstub that replays real gh's contract.
#
# Layout mirrors production: a bare origin, a root checkout left in DETACHED HEAD at
# main, and `git worktree add` worktrees sharing the root's object store.
# =============================================================================

# install_gh_stub <stubdir> [ok|fail]
# Per-PR answers live in <stubdir>/pr-<N>.json (written by _prf_pr), never
# interpolated into the stub source. Every call is appended to gh.log.
install_gh_stub() {
  local d="$1" mode="${2:-ok}"
  assert_fixture_dir "$d"
  mkdir -p "$d"
  printf '%s\n' "$mode" > "$d/mode"
  cat > "$d/gh" <<'STUB'
#!/usr/bin/env bash
d="$(cd "$(dirname "$0")" && pwd)"
printf '%s\n' "$*" >> "$d/gh.log"
mode="$(cat "$d/mode" 2>/dev/null || echo ok)"
case "${1:-} ${2:-}" in
  "pr view")
    n="${3:-}"; json=""; jqx=""
    shift 3 || true
    while [[ $# -gt 0 ]]; do
      case "$1" in --json) json="${2:-}"; shift 2 || shift ;; --jq) jqx="${2:-}"; shift 2 || shift ;; *) shift ;; esac
    done
    if [[ ",$json," == *",mergeStateStatus,"* ]]; then
      # `sync-pr-behind.sh <N> --queue-wait`'s snapshot (state, mergeStateStatus, autoMergeRequest, baseRefName): served from mss-<N>
      # ("<STATE> <MERGESTATE> <armed|disarmed> [<base>]", default `OPEN BEHIND armed main`; or fail | hang | garbage | empty), with the
      # --jq the SUT passed applied to the raw JSON. qw-env records the bound the caller ran this read under. A field the --json
      # list did not name is absent from the body, so a SUT that does not ask for baseRefName gets no base (request-shape-compatible).
      printf 'ATTEMPTS=%s TIMEOUT=%s\n' "${PR_QUEUE_ATTEMPTS:-}" "${PR_QUEUE_TIMEOUT:-}" >> "$d/qw-env"
      if [[ "$mode" == "fail" ]]; then echo "HTTP 502" >&2; exit 1; fi
      mss="$(cat "$d/mss-$n" 2>/dev/null || echo 'OPEN BEHIND armed')"
      case "$mss" in
        fail)    echo "HTTP 502" >&2; exit 1 ;;
        hang)    exec sleep 8 ;;
        garbage) echo '<html>502 Bad Gateway</html>'; exit 0 ;;
        empty)   exit 0 ;;
      esac
      read -r st mm arm base <<<"$mss"
      if [[ "$arm" == armed ]]; then am='{"enabledAt":"2026-10-04T00:00:00Z"}'; else am=null; fi
      body="$(jq -nc --arg st "$st" --arg mm "$mm" --argjson am "$am" --arg base "${base:-main}" \
        '{state:$st,mergeStateStatus:$mm,autoMergeRequest:$am,baseRefName:$base}')"
      for f in state mergeStateStatus autoMergeRequest baseRefName; do
        [[ ",$json," == *",$f,"* ]] || body="$(jq -c "del(.$f)" <<<"$body")"
      done
      if [[ -n "$jqx" ]]; then printf '%s' "$body" | jq -r "$jqx"; else printf '%s\n' "$body"; fi
      exit $?
    fi
    for f in headRefName headRefOid isCrossRepository state; do
      case ",$json," in *",$f,"*) ;; *) echo "STUB-MISS pr view without --json $f" >&2; exit 64 ;; esac
    done
    if [[ "$mode" == "fail" ]]; then echo "HTTP 502" >&2; exit 1; fi
    # slow: a GitHub API that answers, but only after 2 s (the session-hold gate's budget rows).
    if [[ "$mode" == "slow" ]]; then sleep 2; fi
    # hang: a GitHub API that never answers (T-SH49). A child, not exec: the bound must stop the child too.
    if [[ "$mode" == "hang" ]]; then sleep 30; fi
    if [[ "$n" =~ ^[0-9]+$ && -f "$d/pr-$n.json" ]]; then cat "$d/pr-$n.json"; exit 0; fi
    # A branch selector, as gh resolves it: the (first) PR whose head is that branch.
    if [[ -n "$n" && ! "$n" =~ ^[0-9]+$ ]]; then
      for f in "$d"/pr-*.json; do
        [[ -f "$f" && "$(jq -r '.headRefName' "$f" 2>/dev/null)" == "$n" ]] && { cat "$f"; exit 0; }
      done
    fi
    echo "GraphQL: Could not resolve to a PullRequest with the number of $n. (repository.pullRequest)" >&2
    exit 1 ;;
  "issue list")
    # Signal 3: answer only for the exact "PR #<N>" phrase the hook must send,
    # from issue-<N> when present (the hook asks gh for `.[0].number // empty`).
    q=""; prev=""
    for a in "$@"; do [[ "$prev" == "--search" ]] && q="$a"; prev="$a"; done
    if [[ "$q" =~ ^\"PR\ \#([0-9]+)\"$ && -f "$d/issue-${BASH_REMATCH[1]}" ]]; then
      cat "$d/issue-${BASH_REMATCH[1]}"
    fi
    exit 0 ;;
  "api repos/"*"/rules/branches/"*)
    # The merge_queue rule read of `--queue-wait`: the count comes from rules-merge-queue (default 0; or fail | hang | garbage |
    # empty). The stub serves a RAW rules array (that many merge_queue entries beside an unrelated rule) and runs the --jq the SUT passed.
    # Branch-aware like the live API: the requested branch is parsed out of the path (between rules/branches/ and `?`, %2F decoded) and
    # the mode applies only to the branch in rules-branch (default main); any other branch answers [] (a branch without rules, as
    # measured). An unparseable path is a STUB-MISS (exit 64), never a silent answer.
    printf 'ATTEMPTS=%s TIMEOUT=%s\n' "${PR_QUEUE_ATTEMPTS:-}" "${PR_QUEUE_TIMEOUT:-}" >> "$d/qw-env"
    rpath="${2:-}"; rbr="${rpath#*/rules/branches/}"; rbr="${rbr%%\?*}"; rbr="${rbr//\%2F//}"
    [[ -n "$rbr" && "$rbr" != "$rpath" ]] || { echo "STUB-MISS rules path $rpath" >&2; exit 64; }
    jqx=""; prev=""
    for a in "$@"; do [[ "$prev" == --jq ]] && jqx="$a"; prev="$a"; done
    rq="$(cat "$d/rules-merge-queue" 2>/dev/null || echo 0)"
    if [[ "$rbr" != "$(cat "$d/rules-branch" 2>/dev/null || echo main)" ]]; then rq=0; fi
    case "$rq" in
      fail)    echo "HTTP 502" >&2; exit 1 ;;
      hang)    exec sleep 8 ;;
      garbage) echo '<html>502 Bad Gateway</html>'; exit 0 ;;
      empty)   exit 0 ;;
    esac
    [[ "$rq" =~ ^[0-9]+$ ]] || { echo "STUB-MISS rules mode $rq" >&2; exit 64; }
    body='[{"type":"required_status_checks"}'
    for ((i = 0; i < rq; i++)); do body+=',{"type":"merge_queue"}'; done
    body+=',{"type":"deletion"}]'
    printf '%s' "$body" | jq -r "$jqx"; exit $? ;;
  "api graphql")
    # Merge-queue read (#9454): the stub behaves like gh. It serves the RAW GraphQL body for the PR
    # whose mode is in queue-<N> (the `-F number=N` argument; an unconfigured PR is a STUB-MISS,
    # i.e. a failed read), keeps only the PR fields the QUERY names, and runs the `--jq` program
    # the SUT passed over that body, so the real query and verdict program execute.
    # Modes: queued | not_queued | entryonly | dequeued | removed (a current removal event, auto-merge armed) |
    # merged | prnull | datanull | shapeless | notjson | fail | hang, or a comma SEQUENCE of them (read N answers item N, the last repeats).
    n=""; q=""; jqx=""; prev=""
    for a in "$@"; do
      case "$prev" in
        -F) [[ "$a" == number=* ]] && n="${a#number=}" ;;
        -f) [[ "$a" == query=* ]] && q="${a#query=}" ;;
        --jq) jqx="$a" ;;
      esac
      prev="$a"
    done
    printf '%s\n' "$q" > "$d/gql-query"; printf '%s\n' "$n" >> "$d/gql-number"
    if [[ "$n" =~ ^[0-9]+$ && -f "$d/queue-$n" ]]; then
      qm="$(cat "$d/queue-$n")"
      if [[ "$qm" == *,* ]]; then   # a SEQUENCE (`not_queued,queued`): the answer for the Nth read, the last one repeating
        IFS=, read -ra qseq <<<"$qm"; qi=$(( $(wc -l < "$d/gql-number" | tr -d ' ') - 1 ))
        [[ "$qi" -lt "${#qseq[@]}" ]] || qi=$(( ${#qseq[@]} - 1 ))
        qm="${qseq[$qi]}"
      fi
      case "$qm" in
        fail) echo "HTTP 502" >&2; exit 1 ;;
        hang) exec sleep 8 ;;
      esac
      body=""; pr=""
      case "$qm" in
        queued)     pr='{"isInMergeQueue":true,"mergeQueueEntry":{"state":"QUEUED"},"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T00:00:00Z"},"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
        not_queued) pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T00:00:00Z"},"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
        entryonly)  pr='{"mergeQueueEntry":{"state":"AWAITING_CHECKS"},"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T00:00:00Z"},"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
        dequeued)   pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"OPEN","autoMergeRequest":null,"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
        removed)    pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"OPEN","autoMergeRequest":{"enabledAt":"2026-10-04T00:00:00Z"},"timelineItems":{"nodes":[{"reason":"checks_timed_out","createdAt":"2026-10-04T01:00:00Z"}]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
        merged)     pr='{"isInMergeQueue":false,"mergeQueueEntry":null,"state":"MERGED","autoMergeRequest":null,"timelineItems":{"nodes":[]},"commits":{"nodes":[{"commit":{"committedDate":"2026-10-04T00:00:00Z"}}]}}' ;;
        shapeless)  pr='{}' ;;
        prnull)     body='{"data":{"repository":{"pullRequest":null}}}' ;;
        datanull)   body='{"data":null,"errors":[{"message":"boom"}]}' ;;
        notjson)    body='<html>502 Bad Gateway</html>' ;;
        *) echo "STUB-MISS queue mode $qm" >&2; exit 64 ;;
      esac
      if [[ -z "$body" ]]; then
        # Keep only the TOP-LEVEL fields of the pullRequest selection (nested braces stripped), so a
        # query that lost `state`, `autoMergeRequest`, `timelineItems` or `commits` gets an answer without it.
        tops=" $(printf '%s' "$q" | tr '\n' ' ' | sed -E 's/.*pullRequest\(number: \$number\) *\{//') "
        while :; do t2="$(sed -E 's/\{[^{}]*\}//g' <<<"$tops")"; [[ "$t2" == "$tops" ]] && break; tops="$t2"; done
        for f in isInMergeQueue mergeQueueEntry state autoMergeRequest timelineItems commits; do
          [[ "$tops" =~ (^|[^A-Za-z_])${f}([^A-Za-z_]|$) ]] || pr="$(jq -c "del(.$f)" <<<"$pr")"
        done
        body="{\"data\":{\"repository\":{\"pullRequest\":$pr}}}"
      fi
      if ! out="$(printf '%s' "$body" | jq -r "$jqx" 2>/dev/null)"; then echo "gh: jq: invalid JSON body" >&2; exit 1; fi
      printf '%s\n' "$out"; exit 0
    fi
    echo "STUB-MISS $*" >&2; exit 64 ;;
  "pr list")
    h=""; prev=""
    for a in "$@"; do [[ "$prev" == "--head" ]] && h="$a"; prev="$a"; done
    [[ -n "$h" && -f "$d/head-$h" ]] && cat "$d/head-$h"
    exit 0 ;;
  *) echo "STUB-MISS $*" >&2; exit 64 ;;
esac
STUB
  chmod +x "$d/gh"
}

# _prf_setup <tmp> — origin + detached root + stub + incidents dir under <tmp>.
_prf_setup() {
  local tmp="$1"
  assert_fixture_dir "$tmp"
  mkdir -p "$tmp/root" "$tmp/incidents"
  init_git_repo "$tmp/root"
  # Eight lines, not one: an overlapping-but-clean merge needs hunks far enough
  # apart that `git merge` still succeeds — the branch edits the head line while
  # the incoming delta appends at the tail (#9401 disjoint-delta fixtures).
  printf 'l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\n' > "$tmp/root/file.txt"
  git -C "$tmp/root" add file.txt
  git -C "$tmp/root" commit -q -m "init"
  attach_origin "$tmp/root" "$tmp/origin.git"
  git -C "$tmp/root" checkout -q --detach
  install_gh_stub "$tmp/stub"
}

# _prf_wt <tmp> <branch> — a worktree of the root on a new branch off main.
_prf_wt() {
  local tmp="$1" br="$2"
  assert_fixture_dir "$tmp"
  git -C "$tmp/root" worktree add -q -b "$br" "$tmp/wt-$br" main
}

# _prf_commit <dir> <subject> [trailer] — an empty commit, optionally trailered.
_prf_commit() {
  local dir="$1" subject="$2" trailer="${3:-}"
  assert_fixture_dir "$dir"
  if [[ -n "$trailer" ]]; then
    git -C "$dir" commit -q --allow-empty -m "$subject" -m "$trailer"
  else
    git -C "$dir" commit -q --allow-empty -m "$subject"
  fi
}

# _prf_pr <tmp> <n> <headRefName> <headRefOid> [xrepo=false] [state=OPEN]
# — the stub's answer for PR n.
_prf_pr() {
  local tmp="$1" n="$2" ref="$3" oid="$4" xrepo="${5:-false}" state="${6:-OPEN}"
  assert_fixture_dir "$tmp"
  jq -nc --arg r "$ref" --arg o "$oid" --argjson x "$xrepo" --arg st "$state" \
    '{headRefName: $r, headRefOid: $o, isCrossRepository: $x, state: $st}' > "$tmp/stub/pr-$n.json"
}

# _prf_queue <tmp> <n> <mode> — the stub's merge-queue answer for PR n (modes: see the stub's
# "api graphql" arm). The stub serves the RAW GraphQL body and applies the SUT's own --jq.
_prf_queue() {
  local tmp="$1" n="$2" v="$3"
  assert_fixture_dir "$tmp"
  printf '%s\n' "$v" > "$tmp/stub/queue-$n"
}

# _prf_advance_main <tmp> — move origin/main past every branch's merge-base, so a
# "no sync happened" assertion is not satisfied by the "already up-to-date" exit.
_prf_advance_main() {
  local tmp="$1" path="${2:-main-only.txt}"
  assert_fixture_dir "$tmp"
  git -C "$tmp/root" worktree add -q --detach "$tmp/adv" main
  # The default path is a NEW file, disjoint from any branch diff; pass
  # `file.txt` to make the incoming delta OVERLAP a branch that edited
  # file.txt's head line (the append lands past the 3-line diff context — an
  # overlap that still merges cleanly, so the sync path stays exercised, #9401).
  if [[ "$path" == "main-only.txt" ]]; then
    echo "main moved" > "$tmp/adv/main-only.txt"
  else
    echo "l9" >> "$tmp/adv/$path"
  fi
  git -C "$tmp/adv" add "$path"
  git -C "$tmp/adv" commit -q -m "main: advance"
  git -C "$tmp/adv" push -q origin HEAD:main
  git -C "$tmp/root" worktree remove --force "$tmp/adv"
}

# _prf_github_origin <tmp> <url> — repoint origin at a URL-shaped remote while
# keeping transfers local: `url.<path>.insteadOf` rewrites the URL to the bare
# repo at fetch/push time. `git remote get-url` RESOLVES insteadOf (it returns
# the rewritten path) — the hook's prover reads the RAW configured URL via
# `git config --get remote.origin.url`, which still returns the URL, exactly
# the shape a real GitHub clone presents to the same-repo comparison (#9401's
# -R/--repo arm). Worktrees share the root's config, so one call covers every
# _prf_wt checkout.
_prf_github_origin() {
  local tmp="$1" url="$2"
  assert_fixture_dir "$tmp"
  git -C "$tmp/root" remote set-url origin "$url"
  git -C "$tmp/root" config "url.$tmp/origin.git.insteadOf" "$url"
}

# _prf_run <tmp> <session-cwd> <command> — sets PRF_OUT / PRF_RC / PRF_REASON.
_prf_run() {
  local tmp="$1" cwd="$2" cmd="$3"
  local payload
  payload=$(make_payload "$cwd" "$cmd")
  PRF_RC=0
  PRF_OUT=$(printf '%s' "$payload" | PATH="$tmp/stub:$PATH" INCIDENTS_REPO_ROOT="$tmp/incidents" "$HOOK" 2>/dev/null) || PRF_RC=$?
  PRF_REASON=$(jq -r '.hookSpecificOutput.permissionDecisionReason // ""' <<<"${PRF_OUT:-}" 2>/dev/null || true)
}

_prf_decision() { jq -r '.hookSpecificOutput.permissionDecision // ""' <<<"${PRF_OUT:-}" 2>/dev/null || true; }
_prf_context()  { jq -r '.hookSpecificOutput.additionalContext // ""' <<<"${PRF_OUT:-}" 2>/dev/null || true; }

# _verdict <name> <1|0> <detail-on-fail>
_verdict() {
  TOTAL=$((TOTAL + 1))
  if [[ "$2" == "1" ]]; then echo "PASS: $1"; PASS=$((PASS + 1))
  else echo "FAIL: $1 — $3"; FAIL=$((FAIL + 1)); fi
}

# _assert_allowed <name> — exit 0 and no deny decision.
_assert_allowed() {
  local ok=1
  [[ "$PRF_RC" -eq 0 ]] || ok=0
  [[ "$(_prf_decision)" != "deny" ]] || ok=0
  _verdict "$1" "$ok" "rc=$PRF_RC decision=$(_prf_decision) reason=${PRF_REASON:0:300}"
}

_gh_logged() { grep -qxF -- "$2" "$1/stub/gh.log" 2>/dev/null; }
_gh_logged_any() { grep -qF -- "$2" "$1/stub/gh.log" 2>/dev/null; }

PR_VIEW_ARGV_4242="pr view 4242 --json headRefName,headRefOid,isCrossRepository,state"

# --- T-PR1 / 1b / 1c: root session, PR head carries the evidence -------------
# One helper, three evidence shapes, so each of the four evidence reads is driven
# by a case only the PR-head range can satisfy.
_t_pr1_case() { # <label> <kind: trailer|subject|todo>
  local label="$1" kind="$2"
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  local wt="$tmp/wt-feat-x"
  case "$kind" in
    trailer) _prf_commit "$wt" "chore: checkpoint" "Reviewed-By-Soleur: soleur:review" ;;
    subject) _prf_commit "$wt" "review(8778): findings (P2)" ;;
    todo)
      mkdir -p "$wt/todos"; echo "code-review" > "$wt/todos/x.md"
      git -C "$wt" add todos/x.md; git -C "$wt" commit -q -m "chore: notes" ;;
  esac
  git -C "$wt" push -q origin feat-x
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$wt" rev-parse HEAD)"
  # Precondition: the root's own legacy range is EMPTY, so a legacy pass is impossible.
  if [[ -n "$(git -C "$tmp/root" log --oneline origin/main..HEAD)" || -e "$tmp/root/todos" ]]; then
    _verdict "$label" 0 "precondition: root legacy range must be empty and carry no todos/"; return
  fi
  _prf_run "$tmp" "$tmp/root" "cd $wt && gh pr merge 4242 --squash"
  _assert_allowed "$label"
  local ok=1; _gh_logged "$tmp" "$PR_VIEW_ARGV_4242" || ok=0
  _verdict "$label: gh.log has the exact pr view argv" "$ok" "$(cat "$tmp/stub/gh.log" 2>/dev/null)"
  ok=1; [[ "$(_prf_context)" == *"is not PR #4242's checkout"* ]] || ok=0
  _verdict "$label: the root session is told the sync was skipped" "$ok" "context=$(_prf_context)"
}
t_pr1_root_session_trailer() { _t_pr1_case "T-PR1 root session, PR head trailer → allowed" trailer; }
t_pr1b_root_session_subject() { _t_pr1_case "T-PR1b root session, PR head review subject → allowed" subject; }
t_pr1c_root_session_todo() { _t_pr1_case "T-PR1c root session, PR head code-review todo → allowed" todo; }

# --- T-PR-C: control — same layout, no evidence, and the resolver RAN ----------
t_pr_c_control_denies() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  _prf_commit "$tmp/wt-feat-x" "chore: unreviewed work"
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$tmp/wt-feat-x" rev-parse HEAD)"
  _prf_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && gh pr merge 4242 --squash"
  assert_deny "T-PR-C control: unreviewed PR head denied" "$tmp/incidents" "$PRF_OUT" "$PRF_RC" \
    "rf-never-skip-qa-review-before-merging"
  local ok=1
  [[ "$PRF_REASON" == *"PR #4242 head per GitHub"* ]] || ok=0
  _gh_logged "$tmp" "$PR_VIEW_ARGV_4242" || ok=0
  _verdict "T-PR-C control: the deny came from the PR-head range" "$ok" "reason=${PRF_REASON:0:300}"
}

# --- T-PR2: the head is only reachable via refs/pull/<N>/head ------------------
t_pr2_fetch_pull_ref() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  _prf_commit "$tmp/wt-feat-x" "chore: checkpoint" "Reviewed-By-Soleur: soleur:review"
  local oid; oid=$(git -C "$tmp/wt-feat-x" rev-parse HEAD)
  # Published ONLY as a pull ref, as a fork PR would be — never as refs/heads/feat-x.
  git -C "$tmp/wt-feat-x" push -q origin "HEAD:refs/pull/4242/head"
  _prf_pr "$tmp" 4242 feat-x "$oid"
  # --no-local: a local-path clone hardlinks the whole object store and would already hold $oid.
  git clone -q --no-local --single-branch --branch main "$tmp/origin.git" "$tmp/clone"
  git -C "$tmp/clone" checkout -q --detach
  if git -C "$tmp/clone" cat-file -e "${oid}^{commit}" 2>/dev/null; then
    _verdict "T-PR2 pull-ref fetch" 0 "precondition: the clone must not hold the PR head yet"; return
  fi
  _prf_run "$tmp" "$tmp/clone" "gh pr merge 4242 --squash"
  _assert_allowed "T-PR2 head fetched from refs/pull/4242/head → allowed"
}

# --- T-PR3: reviewed cwd branch must not vouch for an unreviewed PR ------------
t_pr3_reviewed_cwd_unreviewed_pr() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-a; _prf_wt "$tmp" feat-b
  _prf_commit "$tmp/wt-feat-a" "chore: a" "Reviewed-By-Soleur: soleur:review"
  _prf_commit "$tmp/wt-feat-b" "chore: b unreviewed"
  _prf_pr "$tmp" 4243 feat-b "$(git -C "$tmp/wt-feat-b" rev-parse HEAD)"
  _prf_run "$tmp" "$tmp/wt-feat-a" "cd $tmp/wt-feat-b && gh pr merge 4243 --squash"
  assert_deny "T-PR3 reviewed cwd feat-a, unreviewed PR feat-b → denied" "$tmp/incidents" \
    "$PRF_OUT" "$PRF_RC" "rf-never-skip-qa-review-before-merging"
}

# --- T-PR4: never sync or dirty-check a checkout that is not the PR's ---------
t_pr4_no_sync_on_other_branch() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-a; _prf_wt "$tmp" feat-b
  _prf_commit "$tmp/wt-feat-a" "chore: a"
  git -C "$tmp/wt-feat-a" push -q origin feat-a
  _prf_commit "$tmp/wt-feat-b" "chore: b" "Reviewed-By-Soleur: soleur:review"
  _prf_pr "$tmp" 4244 feat-b "$(git -C "$tmp/wt-feat-b" rev-parse HEAD)"
  _prf_advance_main "$tmp"
  echo "dirty" > "$tmp/wt-feat-a/file.txt"
  local a_head a_remote; a_head=$(git -C "$tmp/wt-feat-a" rev-parse HEAD)
  a_remote=$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-a)
  _prf_run "$tmp" "$tmp/wt-feat-a" "cd $tmp/wt-feat-b && gh pr merge 4244 --squash"
  _assert_allowed "T-PR4 dirty unrelated cwd branch is not denied"
  local ok=1
  [[ "$(git -C "$tmp/wt-feat-a" rev-parse HEAD)" == "$a_head" ]] || ok=0
  [[ "$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-a)" == "$a_remote" ]] || ok=0
  [[ "$(_prf_context)" == *"skipped the uncommitted-changes check and the origin/main auto-sync"* ]] || ok=0
  _verdict "T-PR4 feat-a untouched and the skip is reported" "$ok" "context=$(_prf_context)"
}

# --- T-PR5 / 5b: the PR's own checkout keeps today's range and sync ------------
# Since #9401 the sync only runs when the incoming delta OVERLAPS the branch's
# file set, so these fixtures edit file.txt on the branch (head line) and
# advance main on file.txt too (an append — an overlap that still merges
# cleanly). The disjoint-incoming arm is T-DJ1's.
_t_pr5_case() { # <label> <unpushed: 0|1>
  local label="$1" unpushed="$2"
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  local wt="$tmp/wt-feat-x"
  sed -i '1s/.*/branch-l1/' "$wt/file.txt"
  git -C "$wt" commit -aq -m "feat: file change"
  if [[ "$unpushed" == "1" ]]; then
    _prf_commit "$wt" "chore: work"
    git -C "$wt" push -q origin feat-x
    _prf_pr "$tmp" 4242 feat-x "$(git -C "$wt" rev-parse HEAD)"
    # The trailer commit is LOCAL ONLY: HEAD is one commit ahead of the PR head.
    _prf_commit "$wt" "chore: review done" "Reviewed-By-Soleur: soleur:review"
  else
    _prf_commit "$wt" "chore: work" "Reviewed-By-Soleur: soleur:review"
    git -C "$wt" push -q origin feat-x
    _prf_pr "$tmp" 4242 feat-x "$(git -C "$wt" rev-parse HEAD)"
  fi
  local head; head=$(git -C "$wt" rev-parse HEAD)
  _prf_advance_main "$tmp" file.txt
  # State O is never asked whether the branch is gone (#13974): a probe answering rc 2 here would skip
  # the sync, so this shim makes the state-L-only restriction observable.
  _prf_lsremote_shim "$tmp" "$wt" feat-x 2
  _prf_run "$tmp" "$wt" "gh pr merge 4242 --squash"
  _assert_allowed "$label"
  local ok=1
  [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* ]] || ok=0
  git -C "$tmp/origin.git" merge-base --is-ancestor "$head" refs/heads/feat-x 2>/dev/null || ok=0
  [[ ! -e "$tmp/ls-remote.calls" ]] || ok=0
  _verdict "$label: synced and pushed, origin never probed" "$ok" "context=$(_prf_context) calls=$(cat "$tmp/ls-remote.calls" 2>/dev/null || echo none)"
}
t_pr5_own_checkout_syncs() { _t_pr5_case "T-PR5 own checkout at PR head → allowed" 0; }
t_pr5b_own_checkout_unpushed_trailer() { _t_pr5_case "T-PR5b own checkout, unpushed trailer commit → allowed" 1; }

# --- T-GONE1-5: state L on a squash-merged branch never pushes it back (#13974 review A2) ---------------
# A target-less merge (state L) from a branch whose PR squash-merged and whose remote branch was deleted:
# main advanced past the merge-base (the squash itself), so the sync would `git merge origin/main` and
# `git push origin HEAD`, recreating the deleted branch on origin. The hook asks
# `ls-remote --exit-code origin refs/heads/<b>` before the sync: rc 2 (gone) skips it and says why, rc 0
# keeps it, and any other rc is inconclusive and skips it with its own note (CTO ruling G1).
# Modes:
#   stale   — plain push, remote branch deleted, the stale refs/remotes/origin/<b> survives.
#   pruned  — `push -u`, remote branch deleted, then `fetch --prune` (what cleanup-merged runs) removes
#             the tracking ref; only the configured upstream says the branch was pushed (CTO ruling F5, fork A).
#   dirty   — stale, plus a tracked edit: the rc-2 exit sits ABOVE the uncommitted-changes check, so a
#             gone branch is reported as gone, not as dirty.
#   rc:<n>  — the remote branch still exists and a git shim answers the probe with rc <n>: rc 0 keeps the
#             sync; 128 (a read failure) and 124 (a timeout) skip it with the inconclusive note. The shim
#             also records that the probe ran bounded and prompt-free (the row exports GIT_TERMINAL_PROMPT=1).
#   rcdirty — rc 128 plus a tracked edit: the inconclusive skip sits BELOW the uncommitted-changes check,
#             so a live branch with a dirty tree is still denied (#13974 panel 2, A1).
_prf_lsremote_shim() { # <tmp> <work> <branch> <rc>
  local tmp="$1" work="$2" b="$3" rc="$4" real_git
  assert_fixture_dir "$tmp"
  real_git=$(command -v git)
  cat > "$tmp/stub/git" <<SH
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
  chmod +x "$tmp/stub/git"
}
_prf_expected_lsremote_call() {
  # Arm guard (#8616): the bound is observed only through a timeout parent, so with no
  # timeout binary this arm is not run and the row reports UNRESOLVED, never green.
  if command -v timeout >/dev/null 2>&1; then echo "called GTP=0 parent=timeout"
  else
    echo "UNRESOLVED: timeout missing — the bounded ls-remote probe arm not run; put a timeout binary on PATH (macOS Homebrew coreutils: its gnubin directory first)" >&2
    echo "unresolved: no timeout binary on PATH"
  fi
}
_t_gone_case() { # <label> <stale|pruned|dirty|rc:N|rcdirty>
  local label="$1" mode="$2"
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  local wt="$tmp/wt-feat-x"
  sed -i '1s/.*/branch-l1/' "$wt/file.txt"
  git -C "$wt" commit -aq -m "feat: file change" -m "Reviewed-By-Soleur: soleur:review"
  if [[ "$mode" == pruned ]]; then git -C "$wt" push -q -u origin feat-x
  else git -C "$wt" push -q origin feat-x; fi
  # The squash-merge lands the branch's change on main.
  git -C "$tmp/root" worktree add -q --detach "$tmp/sq" main
  sed -i '1s/.*/branch-l1/' "$tmp/sq/file.txt"
  git -C "$tmp/sq" commit -aq -m "feat: file change (#4250)"
  git -C "$tmp/sq" push -q origin HEAD:main
  git -C "$tmp/root" worktree remove --force "$tmp/sq"
  local head; head=$(git -C "$wt" rev-parse HEAD)
  local ok=1
  case "$mode" in
    stale|pruned|dirty)
      git -C "$tmp/origin.git" update-ref -d refs/heads/feat-x
      # dirty: a tracked edit pins the probe ABOVE the uncommitted-changes check (G12 row 1).
      if [[ "$mode" == dirty ]]; then
        printf 'dirty\n' >> "$wt/file.txt"
        git -C "$wt" diff --quiet HEAD && { printf 'FATAL: %s fixture tree is not dirty\n' "$label" >&2; exit 1; }
      fi
      if [[ "$mode" == pruned ]]; then
        git -C "$wt" fetch -q --no-tags --prune origin
        # Precondition: the fixture is the pruned state, with only the upstream config left.
        if git -C "$wt" rev-parse --verify -q refs/remotes/origin/feat-x >/dev/null \
          || [[ "$(git -C "$wt" for-each-ref --format='%(upstream)' refs/heads/feat-x)" != refs/remotes/origin/feat-x ]]; then
          printf 'FATAL: %s fixture is not the pruned state\n' "$label" >&2; exit 1
        fi
      fi
      _prf_run "$tmp" "$wt" "gh pr merge --squash"
      _assert_allowed "$label → allowed"
      git -C "$tmp/origin.git" rev-parse --verify -q refs/heads/feat-x >/dev/null && ok=0
      [[ "$(git -C "$wt" rev-parse HEAD)" == "$head" ]] || ok=0
      [[ "$(_prf_context)" == "Pre-merge hook: origin/feat-x no longer exists (the PR merged or its branch was deleted); skipped the origin/main sync so no push recreates it. Run post-merge steps from a fresh worktree on origin/main. If the PR was closed without merging, push the work under a NEW branch name and open a new PR." ]] || ok=0
      [[ "$PRF_REASON" != *"Uncommitted changes"* ]] || ok=0
      _verdict "$label: no sync merge, no push recreating origin/feat-x, and the skip is reported" "$ok" \
        "context=$(_prf_context) origin_feat_x=$(git -C "$tmp/origin.git" rev-parse --verify -q refs/heads/feat-x || echo absent) head_moved=$([[ "$(git -C "$wt" rev-parse HEAD)" == "$head" ]] && echo no || echo yes)"
      ;;
    rc:0)
      _prf_lsremote_shim "$tmp" "$wt" feat-x 0
      local GIT_TERMINAL_PROMPT=1; export GIT_TERMINAL_PROMPT
      _prf_run "$tmp" "$wt" "gh pr merge --squash"
      _assert_allowed "$label → allowed"
      [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* ]] || ok=0
      [[ "$(git -C "$wt" rev-parse HEAD)" != "$head" ]] || ok=0
      [[ "$(cat "$tmp/ls-remote.calls" 2>/dev/null)" == "$(_prf_expected_lsremote_call)" ]] || ok=0
      _verdict "$label: rc 0 (present) keeps the sync; the probe ran once, bounded and prompt-free" "$ok" \
        "context=$(_prf_context) calls=$(cat "$tmp/ls-remote.calls" 2>/dev/null || echo none)"
      ;;
    rcdirty)
      # A1: the inconclusive skip must not bypass the uncommitted-changes deny on a live branch.
      _prf_lsremote_shim "$tmp" "$wt" feat-x 128
      printf 'dirty\n' >> "$wt/file.txt"
      git -C "$wt" diff --quiet HEAD && { printf 'FATAL: %s fixture tree is not dirty\n' "$label" >&2; exit 1; }
      _prf_run "$tmp" "$wt" "gh pr merge --squash"
      [[ "$(_prf_decision)" == deny ]] || ok=0
      [[ "$PRF_REASON" == "BLOCKED: Uncommitted changes detected. Commit before merging."* ]] || ok=0
      [[ "$(_prf_context)" != *"could not confirm"* ]] || ok=0
      [[ "$(git -C "$wt" rev-parse HEAD)" == "$head" ]] || ok=0
      _verdict "$label: an inconclusive probe on a live branch with a dirty tree is denied as dirty" "$ok" \
        "decision=$(_prf_decision) reason=${PRF_REASON:0:300} context=$(_prf_context)"
      ;;
    rc:*)
      # CTO ruling G1: an inconclusive probe (timeout, read failure) skips the sync too.
      _prf_lsremote_shim "$tmp" "$wt" feat-x "${mode#rc:}"
      local GIT_TERMINAL_PROMPT=1; export GIT_TERMINAL_PROMPT
      _prf_run "$tmp" "$wt" "gh pr merge --squash"
      _assert_allowed "$label → allowed"
      [[ "$(_prf_context)" == "Pre-merge hook: origin could not confirm origin/feat-x exists (the probe timed out or failed); skipped the origin/main sync so no push can recreate a deleted branch. The merge itself is not blocked; if the PR already merged, run post-merge steps from a fresh worktree on origin/main." ]] || ok=0
      [[ "$(git -C "$wt" rev-parse HEAD)" == "$head" ]] || ok=0
      [[ "$(cat "$tmp/ls-remote.calls" 2>/dev/null)" == "$(_prf_expected_lsremote_call)" ]] || ok=0
      _verdict "$label: an inconclusive probe skips the sync and says so; the probe ran once, bounded and prompt-free" "$ok" \
        "context=$(_prf_context) head_moved=$([[ "$(git -C "$wt" rev-parse HEAD)" == "$head" ]] && echo no || echo yes) calls=$(cat "$tmp/ls-remote.calls" 2>/dev/null || echo none)"
      ;;
  esac
}
t_gone1_state_l_no_push_after_remote_delete() { _t_gone_case "T-GONE1 state L, remote branch deleted, stale tracking ref" stale; }
t_gone2_pruned_tracking_ref_no_push() { _t_gone_case "T-GONE2 state L, remote branch deleted and the tracking ref pruned" pruned; }
t_gone3_probe_read_failure_skips_sync() { _t_gone_case "T-GONE3 state L, probe rc 128" rc:128; }
t_gone3b_probe_timeout_skips_sync() { _t_gone_case "T-GONE3b state L, probe rc 124" rc:124; }
t_gone3c_probe_present_keeps_sync() { _t_gone_case "T-GONE3c state L, probe rc 0" rc:0; }
t_gone3d_probe_failure_dirty_tree_denied() { _t_gone_case "T-GONE3d state L, probe rc 128, dirty tree" rcdirty; }
t_gone4_dirty_tree_reports_gone() { _t_gone_case "T-GONE4 state L, remote branch deleted, dirty tree" dirty; }
# T-GONE5 (G12 row 2): a never-pushed branch whose upstream is origin/main (worktree add
# --track origin/main) is not probed; only the exact refs/remotes/origin/<b> upstream counts.
t_gone5_upstream_main_never_pushed_not_probed() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  git -C "$tmp/root" fetch -q --no-tags origin
  git -C "$tmp/root" worktree add -q --track -b feat-y "$tmp/wt-feat-y" origin/main
  local wt="$tmp/wt-feat-y"
  if [[ "$(git -C "$wt" for-each-ref --format='%(upstream)' refs/heads/feat-y)" != refs/remotes/origin/main ]]; then
    printf 'FATAL: T-GONE5 fixture upstream is not origin/main\n' >&2; exit 1
  fi
  sed -i '1s/.*/branch-y/' "$wt/file.txt"
  git -C "$wt" commit -aq -m "feat: y" -m "Reviewed-By-Soleur: soleur:review"
  _prf_advance_main "$tmp" file.txt   # overlapping, so the sync merges rather than taking the disjoint-delta exit
  local head; head=$(git -C "$wt" rev-parse HEAD)
  _prf_lsremote_shim "$tmp" "$wt" feat-y 2
  _prf_run "$tmp" "$wt" "gh pr merge --squash"
  _assert_allowed "T-GONE5 never-pushed branch with upstream origin/main → allowed"
  local ok=1
  [[ "$(_prf_context)" == *"merged origin/main into feat-y and pushed"* ]] || ok=0
  [[ "$(git -C "$wt" rev-parse HEAD)" != "$head" ]] || ok=0
  [[ ! -e "$tmp/ls-remote.calls" ]] || ok=0
  _verdict "T-GONE5 the sync ran and origin was never asked" "$ok" \
    "context=$(_prf_context) calls=$(cat "$tmp/ls-remote.calls" 2>/dev/null || echo none)"
}

# --- T-PR6: a non-hex headRefOid never becomes a revision ---------------------
t_pr6_non_hex_oid() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-a
  _prf_commit "$tmp/wt-feat-a" "chore: a" "Reviewed-By-Soleur: soleur:review"
  _prf_pr "$tmp" 4242 feat-x "feat-a"
  _prf_run "$tmp" "$tmp/root" "gh pr merge 4242 --squash"
  assert_deny "T-PR6 non-hex headRefOid → legacy range → denied" "$tmp/incidents" \
    "$PRF_OUT" "$PRF_RC" "rf-never-skip-qa-review-before-merging"
  local ok=1; [[ "$PRF_REASON" == *"not resolved"* ]] || ok=0
  _verdict "T-PR6 reason says the head was not resolved" "$ok" "reason=${PRF_REASON:0:300}"
}

# --- T-PR7: gh failing keeps today's behaviour (legacy range), not fail-closed --
t_pr7_gh_fails_legacy() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  install_gh_stub "$tmp/stub" fail
  _prf_wt "$tmp" feat-a; _prf_wt "$tmp" feat-b
  _prf_commit "$tmp/wt-feat-a" "chore: a" "Reviewed-By-Soleur: soleur:review"
  _prf_commit "$tmp/wt-feat-b" "chore: b unreviewed"
  # Were the stub to answer, PR 4242 is the unreviewed feat-b and this would deny;
  # only the gh failure keeps the legacy (reviewed cwd) verdict.
  _prf_pr "$tmp" 4242 feat-b "$(git -C "$tmp/wt-feat-b" rev-parse HEAD)"
  _prf_run "$tmp" "$tmp/wt-feat-a" "gh pr merge 4242 --squash"
  _assert_allowed "T-PR7 gh fails, reviewed cwd branch → allowed (legacy)"
  local ok=1; _gh_logged "$tmp" "$PR_VIEW_ARGV_4242" || ok=0
  _verdict "T-PR7 the resolver did try gh" "$ok" "$(cat "$tmp/stub/gh.log" 2>/dev/null)"
}

# --- T-PR8: on the PR's branch name but NOT descending from its head -----------
t_pr8_same_name_diverged() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  local wt="$tmp/wt-feat-x"
  _prf_commit "$wt" "chore: reviewed" "Reviewed-By-Soleur: soleur:review"
  git -C "$wt" push -q origin feat-x
  local oid; oid=$(git -C "$wt" rev-parse HEAD)
  _prf_pr "$tmp" 4242 feat-x "$oid"
  git -C "$wt" reset -q --hard main
  _prf_commit "$wt" "chore: local only, unreviewed"
  _prf_advance_main "$tmp"
  _prf_run "$tmp" "$wt" "gh pr merge 4242 --squash"
  _assert_allowed "T-PR8 same name, diverged checkout → verdict from the PR head"
  local ok=1
  [[ "$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)" == "$oid" ]] || ok=0
  [[ "$(_prf_context)" == *"skipped the uncommitted-changes check"* ]] || ok=0
  _verdict "T-PR8 origin/feat-x unchanged and the skip is reported" "$ok" "context=$(_prf_context)"
}

# --- T-PR9: two distinct PR numbers → legacy, nothing resolved -----------------
t_pr9_two_prs_legacy() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-a; _prf_wt "$tmp" feat-b
  _prf_commit "$tmp/wt-feat-a" "chore: a" "Reviewed-By-Soleur: soleur:review"
  _prf_commit "$tmp/wt-feat-b" "chore: b"
  _prf_pr "$tmp" 4242 feat-a "$(git -C "$tmp/wt-feat-a" rev-parse HEAD)"
  _prf_pr "$tmp" 4243 feat-b "$(git -C "$tmp/wt-feat-b" rev-parse HEAD)"
  _prf_run "$tmp" "$tmp/root" "gh pr merge 4242 --squash && gh pr merge 4243 --squash"
  assert_deny "T-PR9 two distinct PR numbers from root → denied" "$tmp/incidents" \
    "$PRF_OUT" "$PRF_RC" "rf-never-skip-qa-review-before-merging"
  local ok=1; _gh_logged_any "$tmp" "pr view" && ok=0
  _verdict "T-PR9 no PR head was resolved" "$ok" "$(cat "$tmp/stub/gh.log" 2>/dev/null)"
}

# --- T-PR10: a PR number inside a quoted body never chooses the PR -------------
t_pr10_quoted_number_ignored() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-a; _prf_wt "$tmp" feat-b
  _prf_commit "$tmp/wt-feat-a" "chore: a" "Reviewed-By-Soleur: soleur:review"
  _prf_commit "$tmp/wt-feat-b" "chore: b"
  _prf_pr "$tmp" 4242 feat-a "$(git -C "$tmp/wt-feat-a" rev-parse HEAD)"
  _prf_pr "$tmp" 4243 feat-b "$(git -C "$tmp/wt-feat-b" rev-parse HEAD)"
  _prf_run "$tmp" "$tmp/root" 'git commit --allow-empty -m "see gh pr merge 4242" && gh pr merge 4243 --squash'
  assert_deny "T-PR10 quoted 4242, real 4243 unreviewed → denied" "$tmp/incidents" \
    "$PRF_OUT" "$PRF_RC" "rf-never-skip-qa-review-before-merging"
  local ok=1
  _gh_logged_any "$tmp" "pr view 4243" || ok=0
  _gh_logged_any "$tmp" "pr view 4242" && ok=0
  _verdict "T-PR10 resolved 4243 only" "$ok" "$(cat "$tmp/stub/gh.log" 2>/dev/null)"
}

# --- T-PR11: unfetchable PR head → Signal 3 only, never the cwd's evidence -----
t_pr11_unfetchable_head() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-a
  _prf_commit "$tmp/wt-feat-a" "chore: a" "Reviewed-By-Soleur: soleur:review"
  local ghost="0123456789abcdef0123456789abcdef01234567"
  if git -C "$tmp/root" cat-file -e "${ghost}^{commit}" 2>/dev/null; then
    _verdict "T-PR11 unfetchable head" 0 "precondition: the synthetic oid must not exist"; return
  fi
  _prf_pr "$tmp" 4245 feat-b "$ghost"
  _prf_run "$tmp" "$tmp/wt-feat-a" "gh pr merge 4245 --squash"
  assert_deny "T-PR11 unfetchable PR head from reviewed cwd → denied" "$tmp/incidents" \
    "$PRF_OUT" "$PRF_RC" "rf-never-skip-qa-review-before-merging"
  local ok=1; [[ "$PRF_REASON" == *"not fetchable"* ]] || ok=0
  _verdict "T-PR11 reason names the unfetchable head" "$ok" "reason=${PRF_REASON:0:300}"
}

# --- T-PR12: anything pointing gh at another repository → legacy, not resolved --
t_pr12_repo_override_legacy() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-a; _prf_wt "$tmp" feat-b
  _prf_commit "$tmp/wt-feat-a" "chore: a" "Reviewed-By-Soleur: soleur:review"
  _prf_commit "$tmp/wt-feat-b" "chore: b"
  # If the resolver wrongly ran, it would read THIS repo's PR 4242 (unreviewed feat-b).
  _prf_pr "$tmp" 4242 feat-b "$(git -C "$tmp/wt-feat-b" rev-parse HEAD)"
  local cmd
  for cmd in "gh pr merge 4242 -R other/repo --squash" "gh pr merge 4242 --repo other/repo" \
             "gh pr merge 4242 --repo=other/repo" "gh pr merge 4242 -Rother/repo" \
             "gh pr merge 4242 -sdR other/repo" "export GH_REPO=other/repo; gh pr merge 4242 --squash"; do
    : > "$tmp/stub/gh.log"
    _prf_run "$tmp" "$tmp/wt-feat-a" "$cmd"
    _assert_allowed "T-PR12 [$cmd] from reviewed cwd → legacy allow"
    local ok=1; _gh_logged_any "$tmp" "pr view" && ok=0
    [[ "$PRF_OUT" != *"deny"* ]] || ok=0
    _verdict "T-PR12 [$cmd] no PR head was resolved" "$ok" "$(cat "$tmp/stub/gh.log" 2>/dev/null)"
  done
  # Control: a -R elsewhere in the command is not the merge's own flag.
  : > "$tmp/stub/gh.log"
  _prf_run "$tmp" "$tmp/wt-feat-a" "grep -R x . ; gh pr merge 4242 --squash"
  local ok=1; _gh_logged "$tmp" "$PR_VIEW_ARGV_4242" || ok=0
  [[ "$(_prf_decision)" == "deny" ]] || ok=0
  _verdict "T-PR12 control: -R outside the merge still resolves PR 4242 (and denies it)" "$ok" "rc=$PRF_RC reason=${PRF_REASON:0:200}"
}

# --- T-PR13: #7409's repeated number (locked/unlocked arms) resolves ONCE --------
t_pr13_repeated_number() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  _prf_commit "$tmp/wt-feat-x" "chore: checkpoint" "Reviewed-By-Soleur: soleur:review"
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$tmp/wt-feat-x" rev-parse HEAD)"
  _prf_run "$tmp" "$tmp/root" "gh pr merge 4242 --squash --auto || gh pr merge 4242 --squash"
  _assert_allowed "T-PR13 repeated PR number from root → allowed"
  local n; n=$(grep -cxF -- "$PR_VIEW_ARGV_4242" "$tmp/stub/gh.log" 2>/dev/null || true)
  _verdict "T-PR13 exactly one pr view call" "$([[ "$n" == "1" ]] && echo 1 || echo 0)" "count=$n"
}

# --- T-PR14: a branch STACKED on the PR is not the PR's own checkout -------------
t_pr14_stacked_branch() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  _prf_commit "$tmp/wt-feat-x" "chore: unreviewed PR work"
  git -C "$tmp/wt-feat-x" push -q origin feat-x
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$tmp/wt-feat-x" rev-parse HEAD)"
  git -C "$tmp/root" worktree add -q -b feat-y "$tmp/wt-feat-y" feat-x
  _prf_commit "$tmp/wt-feat-y" "chore: y" "Reviewed-By-Soleur: soleur:review"
  _prf_advance_main "$tmp"
  _prf_run "$tmp" "$tmp/wt-feat-y" "gh pr merge 4242 --squash"
  assert_deny "T-PR14 stacked feat-y's trailer does not vouch for PR 4242" "$tmp/incidents" \
    "$PRF_OUT" "$PRF_RC" "rf-never-skip-qa-review-before-merging"
  local ok=1
  git -C "$tmp/origin.git" rev-parse -q --verify refs/heads/feat-y >/dev/null && ok=0
  _verdict "T-PR14 feat-y was not pushed" "$ok" "origin/feat-y exists"
}

# --- T-PR15: state N still allows on Signal 3 (a code-review issue) -------------
t_pr15_signal3_allows_in_state_n() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_pr "$tmp" 4245 feat-b "0123456789abcdef0123456789abcdef01234567"
  printf '901\n' > "$tmp/stub/issue-4245"
  _prf_run "$tmp" "$tmp/root" "gh pr merge 4245 --squash"
  _assert_allowed "T-PR15 unfetchable head + code-review issue → allowed"
  local ok=1; _gh_logged_any "$tmp" '--search "PR #4245"' || ok=0
  _verdict "T-PR15 Signal 3 searched the resolved PR number" "$ok" "$(cat "$tmp/stub/gh.log" 2>/dev/null)"
}

# --- T-PR16: several distinct numbers → Signal 3 is not guessed -----------------
t_pr16_multi_number_skips_signal3() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  printf '901\n' > "$tmp/stub/issue-4242"
  _prf_run "$tmp" "$tmp/root" "gh pr merge 4242 --squash && gh pr merge 4243 --squash"
  assert_deny "T-PR16 two PR numbers, issue for the first → denied" "$tmp/incidents" \
    "$PRF_OUT" "$PRF_RC" "rf-never-skip-qa-review-before-merging"
  local ok=1; _gh_logged_any "$tmp" "issue list" && ok=0
  _verdict "T-PR16 no Signal 3 lookup" "$ok" "$(cat "$tmp/stub/gh.log" 2>/dev/null)"
}

# --- T-PR17: another PR's evidence can never be borrowed ------------------------
# PR 4242 is reviewed; every command merges something else. From the root (empty
# legacy range) each must deny without resolving PR 4242's head (row 1's real target is 4243, after the flag;
# the `# gh pr merge 4242` is a shell comment, so only 4243 may be looked up, and the stub has no 4243).
t_pr17_donor_pr_refused() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-a
  _prf_commit "$tmp/wt-feat-a" "chore: a" "Reviewed-By-Soleur: soleur:review"
  _prf_pr "$tmp" 4242 feat-a "$(git -C "$tmp/wt-feat-a" rev-parse HEAD)"
  _prf_pr "$tmp" 424 feat-a "$(git -C "$tmp/wt-feat-a" rev-parse HEAD)"
  local cmd i=0
  for cmd in 'gh pr merge --squash 4243 # gh pr merge 4242' \
             'echo gh pr merge 4242; gh pr merge feat-b --squash' \
             'gh pr merge 4242 --squash || gh pr merge --squash 4243' \
             'gh pr merge 4242; gh pr merge "4243" --squash' \
             'gh pr merge 4242-hotfix --squash' \
             'gh pr merge 424"2" --squash'; do
    i=$((i + 1))
    rm -rf "$tmp/incidents"; mkdir -p "$tmp/incidents"; : > "$tmp/stub/gh.log"
    _prf_run "$tmp" "$tmp/root" "$cmd"
    assert_deny "T-PR17.$i [$cmd] → denied" "$tmp/incidents" "$PRF_OUT" "$PRF_RC" \
      "rf-never-skip-qa-review-before-merging"
    local ok=1
    if [[ "$i" == 1 ]]; then _gh_logged_any "$tmp" "pr view 4242" && ok=0; else _gh_logged_any "$tmp" "pr view" && ok=0; fi
    _verdict "T-PR17.$i no PR head was resolved" "$ok" "$(cat "$tmp/stub/gh.log" 2>/dev/null)"
  done
}

# --- T-PR18: a fork PR's own trailer is self-asserted, not evidence -------------
t_pr18_fork_pr() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  _prf_commit "$tmp/wt-feat-x" "chore: fork work" "Reviewed-By-Soleur: soleur:review"
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$tmp/wt-feat-x" rev-parse HEAD)" true
  # Even from a same-named local branch that descends from the head.
  _prf_run "$tmp" "$tmp/wt-feat-x" "gh pr merge 4242 --squash"
  assert_deny "T-PR18 fork PR with a self-written trailer → denied" "$tmp/incidents" \
    "$PRF_OUT" "$PRF_RC" "rf-never-skip-qa-review-before-merging"
  local ok=1; [[ "$PRF_REASON" == *"from a fork"* ]] || ok=0
  _verdict "T-PR18 reason names the fork" "$ok" "reason=${PRF_REASON:0:200}"
}

# --- T-PR19-19d: a PR that is not OPEN (MERGED, CLOSED) lends no evidence and gets no same-branch push advice
_t_pr19_case() { # <label> <state> [fetchfail]
  local label="$1" st="$2" fetch="${3:-}"
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  _prf_commit "$tmp/wt-feat-x" "chore: merged work" "Reviewed-By-Soleur: soleur:review"
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$tmp/wt-feat-x" rev-parse HEAD)" false "$st"
  # fetchfail: origin/main cannot be fetched, so the fetch-failure note would fire (G7).
  [[ "$fetch" == fetchfail ]] && git -C "$tmp/root" remote set-url origin "$tmp/absent-origin.git"
  _prf_run "$tmp" "$tmp/root" "gh pr merge 4242 --squash"
  assert_deny "$label $st PR's evidence is not borrowed" "$tmp/incidents" \
    "$PRF_OUT" "$PRF_RC" "rf-never-skip-qa-review-before-merging"
  local ok=1 tail
  if [[ "$st" == CLOSED ]]; then
    tail=" PR #4242 is CLOSED without merging: do not push its branch and do not re-issue gh pr merge for it. Push the work under a NEW branch name and open a new PR. "
  else
    tail=" PR #4242 is $st, so there is nothing left to merge: do not push its branch (if origin deleted it, a push recreates it) and do not re-issue gh pr merge for it. Run post-merge steps, or the merge of another PR, from a fresh worktree on origin/main. "
  fi
  [[ "$PRF_REASON" == *"is $st, not OPEN"* ]] || ok=0
  [[ "$PRF_REASON" == *"$tail"* ]] || ok=0
  [[ "$PRF_REASON" != *"then git push"* && "$PRF_REASON" != *"Run the trailer script and the push"* && "$PRF_REASON" != *"emit-review-trailer"* ]] || ok=0
  [[ "$PRF_REASON" != *"re-issue."* && "$PRF_REASON" != *"could not be fetched"* ]] || ok=0
  if [[ "$fetch" == fetchfail ]]; then
    [[ "$PRF_REASON" == *"none (local signals skipped)"* ]] || ok=0   # the fetch really failed
  fi
  _verdict "$label reason names the state and gives no review, same-branch push or re-issue advice" "$ok" "reason=${PRF_REASON:0:600}"
}
t_pr19_not_open() { _t_pr19_case "T-PR19" MERGED; }
t_pr19b_closed() { _t_pr19_case "T-PR19b" CLOSED; }
t_pr19c_merged_fetch_failed() { _t_pr19_case "T-PR19c" MERGED fetchfail; }
# T-PR19d: a PR read with no state field keeps the default advice (the "-" sentinel is not a state).
t_pr19d_stateless_keeps_default() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  _prf_commit "$tmp/wt-feat-x" "chore: work" "Reviewed-By-Soleur: soleur:review"
  jq -nc --arg o "$(git -C "$tmp/wt-feat-x" rev-parse HEAD)" \
    '{headRefName: "feat-x", headRefOid: $o, isCrossRepository: false}' > "$tmp/stub/pr-4242.json"
  _prf_run "$tmp" "$tmp/root" "gh pr merge 4242 --squash"
  assert_deny "T-PR19d state-less PR read → denied" "$tmp/incidents" \
    "$PRF_OUT" "$PRF_RC" "rf-never-skip-qa-review-before-merging"
  local ok=1
  [[ "$PRF_REASON" == *" Run the trailer script as its own command, then git push, then re-issue gh pr merge"* ]] || ok=0
  [[ "$PRF_REASON" != *"nothing left to merge"* && "$PRF_REASON" != *"CLOSED without merging"* ]] || ok=0
  _verdict "T-PR19d no state field keeps the default tail" "$ok" "reason=${PRF_REASON:0:600}"
}

# --- T-PR20: cd into a checkout of ANOTHER repository → legacy -------------------
t_pr20_cd_other_repo() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-a; _prf_wt "$tmp" feat-b
  _prf_commit "$tmp/wt-feat-a" "chore: a" "Reviewed-By-Soleur: soleur:review"
  _prf_commit "$tmp/wt-feat-b" "chore: b"
  _prf_pr "$tmp" 4242 feat-b "$(git -C "$tmp/wt-feat-b" rev-parse HEAD)"
  mkdir -p "$tmp/other"
  init_git_repo "$tmp/other"
  git -C "$tmp/other" remote add origin "$tmp/other-origin.git"
  _prf_run "$tmp" "$tmp/wt-feat-a" "cd $tmp/other && gh pr merge 4242 --squash"
  _assert_allowed "T-PR20 cd into another repo's checkout → legacy allow"
  local ok=1; _gh_logged_any "$tmp" "pr view" && ok=0
  _verdict "T-PR20 no PR head was resolved" "$ok" "$(cat "$tmp/stub/gh.log" 2>/dev/null)"
}

# --- T-PR21: own branch name but BEHIND the pushed head → P, no sync ------------
t_pr21_own_branch_behind() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  local wt="$tmp/wt-feat-x"
  _prf_commit "$wt" "chore: work"
  git -C "$wt" push -q origin feat-x
  # The reviewed head exists on origin (pushed from elsewhere); local is behind it.
  git -C "$tmp/root" worktree add -q --detach "$tmp/elsewhere" feat-x
  _prf_commit "$tmp/elsewhere" "chore: reviewed" "Reviewed-By-Soleur: soleur:review"
  git -C "$tmp/elsewhere" push -q origin HEAD:feat-x
  local oid; oid=$(git -C "$tmp/elsewhere" rev-parse HEAD)
  _prf_pr "$tmp" 4242 feat-x "$oid"
  _prf_advance_main "$tmp"
  _prf_run "$tmp" "$wt" "gh pr merge 4242 --squash"
  _assert_allowed "T-PR21 behind own branch → verdict from the pushed head"
  local ok=1
  [[ "$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)" == "$oid" ]] || ok=0
  [[ "$(_prf_context)" == *"is PR #4242's branch but is not at or ahead of its pushed head"* ]] || ok=0
  _verdict "T-PR21 no push and the context names the stale branch" "$ok" "context=$(_prf_context)"
}

# --- T-DJ1: a disjoint incoming delta skips the sync (#9401) ------------------
# The acceptance anchor: an admin merge of a verified head is not rewritten by
# the hook when the incoming delta is disjoint — no merge commit, no push.
t_dj1_disjoint_skip() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  local wt="$tmp/wt-feat-x"
  echo "pr side" > "$wt/feat-file.txt"
  git -C "$wt" add feat-file.txt
  git -C "$wt" commit -q -m "feat: work"
  _prf_commit "$wt" "chore: reviewed" "Reviewed-By-Soleur: soleur:review"
  git -C "$wt" push -q origin feat-x
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$wt" rev-parse HEAD)"
  _prf_advance_main "$tmp"   # main-only.txt — disjoint from feat-file.txt
  local head remote
  head=$(git -C "$wt" rev-parse HEAD)
  remote=$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)
  _prf_run "$tmp" "$wt" "gh pr merge 4242 --squash"
  _assert_allowed "T-DJ1 disjoint incoming delta → allowed without a sync"
  local ok=1
  [[ "$(_prf_context)" == *"delta disjoint"* ]] || ok=0
  [[ "$(git -C "$wt" rev-parse HEAD)" == "$head" ]] || ok=0
  [[ "$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)" == "$remote" ]] || ok=0
  [[ "$(git -C "$wt" cat-file -p HEAD | grep -c '^parent ')" == "1" ]] || ok=0
  _verdict "T-DJ1 no merge commit, no push, 'delta disjoint' in context" "$ok" \
    "context=$(_prf_context)"
}

# --- T-DJ2: an overlapping incoming delta still syncs --------------------------
t_dj2_overlap_syncs() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  local wt="$tmp/wt-feat-x"
  sed -i '1s/.*/branch-l1/' "$wt/file.txt"
  git -C "$wt" commit -aq -m "feat: file change"
  _prf_commit "$wt" "chore: reviewed" "Reviewed-By-Soleur: soleur:review"
  git -C "$wt" push -q origin feat-x
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$wt" rev-parse HEAD)"
  _prf_advance_main "$tmp" file.txt   # append — overlaps, merges cleanly
  local head; head=$(git -C "$wt" rev-parse HEAD)
  _prf_run "$tmp" "$wt" "gh pr merge 4242 --squash"
  _assert_allowed "T-DJ2 overlapping incoming delta → allowed"
  local ok=1
  [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* ]] || ok=0
  [[ "$(_prf_context)" != *"delta disjoint"* ]] || ok=0
  git -C "$tmp/origin.git" merge-base --is-ancestor "$head" refs/heads/feat-x 2>/dev/null || ok=0
  _verdict "T-DJ2 synced and pushed" "$ok" "context=$(_prf_context)"
}

# --- T-Q1..T-Q9: the merge-queue skip (#9454) ---------------------------------
# A push to a queued PR dequeues it, so the sync's merge+push is skipped when the PR is already in
# the queue. Every other answer (not queued, a failed read, an unparseable read) keeps today's sync:
# the hook never blocks on the read and never treats an unreadable answer as "queued". The stub
# serves the RAW GraphQL body and runs the hook's own --jq (see install_gh_stub), so the real query and
# verdict program execute; the PR is #4242, never 1, so a hardcoded number cannot pass.
# _prf_q_fixture <tmp>: an OVERLAPPING clean incoming delta (DJ2's shape), so the sync WOULD run.
_prf_q_fixture() {
  local tmp="$1"
  assert_fixture_dir "$tmp"
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  local wt="$tmp/wt-feat-x"
  sed -i '1s/.*/branch-l1/' "$wt/file.txt"
  git -C "$wt" commit -aq -m "feat: file change"
  _prf_commit "$wt" "chore: reviewed" "Reviewed-By-Soleur: soleur:review"
  git -C "$wt" push -q origin feat-x
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$wt" rev-parse HEAD)"
  _prf_advance_main "$tmp" file.txt
}

# _prf_run_e <tmp> <cwd> <cmd> — _prf_run that also keeps the hook's stderr in $tmp/hook.err. The
# session-state router is disabled so warn/info lines land on stderr (not in a per-PPID log file).
# HOOK_UNDER_TEST overrides the hook path (the helper-missing row runs a copy without the helper).
_prf_run_e() {
  local tmp="$1" cwd="$2" cmd="$3" payload
  payload=$(make_payload "$cwd" "$cmd")
  PRF_RC=0
  PRF_OUT=$(printf '%s' "$payload" | SOLEUR_DISABLE_SESSION_STATE=1 PATH="$tmp/stub:$PATH" INCIDENTS_REPO_ROOT="$tmp/incidents" "${HOOK_UNDER_TEST:-$HOOK}" 2>"$tmp/hook.err") || PRF_RC=$?
  PRF_REASON=$(jq -r '.hookSpecificOutput.permissionDecisionReason // ""' <<<"${PRF_OUT:-}" 2>/dev/null || true)
}
# _q_warns <tmp> → number of "merge-queue read failed" lines on the hook's stderr.
_q_warns() { grep -c 'merge-queue read failed' "$1/hook.err" 2>/dev/null || true; }

t_q1_queued_skips_sync() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 queued
  local wt="$tmp/wt-feat-x" head remote
  head=$(git -C "$wt" rev-parse HEAD)
  remote=$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  _assert_allowed "T-Q1 queued PR → gh pr merge allowed"
  local ok=1
  [[ "$(_prf_context)" == *"merge queue"* ]] || ok=0
  [[ "$(_prf_context)" != *"merged origin/main into feat-x and pushed"* ]] || ok=0
  [[ "$(git -C "$wt" rev-parse HEAD)" == "$head" ]] || ok=0
  [[ "$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)" == "$remote" ]] || ok=0
  [[ "$(git -C "$wt" cat-file -p HEAD | grep -c '^parent ')" == "1" ]] || ok=0
  _gh_logged_any "$tmp" "api graphql" || ok=0
  [[ "$(_q_warns "$tmp")" == "0" ]] || ok=0
  # A queued PR needs no --queue-wait: the hook asks neither for the pr view snapshot nor the rules endpoint (match mergeStateStatus, not
  # autoMergeRequest: the logged GraphQL query text names autoMergeRequest too).
  ! _gh_logged_any "$tmp" "mergeStateStatus" || ok=0
  ! _gh_logged_any "$tmp" "rules/branches" || ok=0
  # The QUERY (not the recorded argv, which also carries the jq text) names both queue fields,
  # and the read carried the PR number under test.
  grep -q 'isInMergeQueue' "$tmp/stub/gql-query" && grep -q 'mergeQueueEntry' "$tmp/stub/gql-query" || ok=0
  [[ "$(sort -u "$tmp/stub/gql-number")" == "4242" ]] || ok=0
  _verdict "T-Q1 queued: no merge commit, no push, context names the queue, no warn, the query+number were right" "$ok" \
    "context=$(_prf_context) warns=$(_q_warns "$tmp") query=$(tr '\n' ' ' < "$tmp/stub/gql-query" | cut -c1-120) numbers=$(sort -u "$tmp/stub/gql-number" | tr '\n' ',')"
}

t_q2_not_queued_still_syncs() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 not_queued
  local wt="$tmp/wt-feat-x" head; head=$(git -C "$wt" rev-parse HEAD)
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  _assert_allowed "T-Q2 not queued → allowed"
  local ok=1
  [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* ]] || ok=0
  git -C "$tmp/origin.git" merge-base --is-ancestor "$head" refs/heads/feat-x 2>/dev/null || ok=0
  _gh_logged_any "$tmp" "api graphql" || ok=0
  # A clean "not queued" answer is NOT a failed read: no warn line (a query that lost
  # isInMergeQueue would answer "unreadable" here and warn).
  [[ "$(_q_warns "$tmp")" == "0" ]] || ok=0
  _verdict "T-Q2 not queued: synced and pushed (today's behavior), no warn" "$ok" "context=$(_prf_context) warns=$(_q_warns "$tmp")"
}

# _t_q_failopen <label> <queue-mode> <cause> — the read fails/answers nothing usable: the sync
# still runs and pushes (never blocks, never reads as queued), and exactly ONE stderr warn line
# names the cause class.
_t_q_failopen() {
  local label="$1" qm="$2" cause="$3"
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 "$qm"
  local wt="$tmp/wt-feat-x" head; head=$(git -C "$wt" rev-parse HEAD)
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  _assert_allowed "$label → allowed (never blocks)"
  local ok=1
  [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* ]] || ok=0
  git -C "$tmp/origin.git" merge-base --is-ancestor "$head" refs/heads/feat-x 2>/dev/null || ok=0
  _gh_logged_any "$tmp" "api graphql" || ok=0
  [[ "$(_q_warns "$tmp")" == "1" ]] || ok=0
  grep -q "merge-queue read failed (cause=$cause) for PR #4242" "$tmp/hook.err" || ok=0
  _verdict "$label: not treated as queued, the sync ran and pushed, ONE warn line cause=$cause" "$ok" \
    "context=$(_prf_context) stderr=$(tr '\n' '|' < "$tmp/hook.err" | cut -c1-300)"
}
t_q3_queue_read_failure_syncs() { _t_q_failopen "T-Q3 failed queue read" fail gh_error; }
t_q4_queue_unparseable_syncs() {
  _t_q_failopen "T-Q4a PR object without the queue fields" shapeless unparseable
  _t_q_failopen "T-Q4b pullRequest null" prnull unparseable
  _t_q_failopen "T-Q4c data null" datanull unparseable
  _t_q_failopen "T-Q4d body not JSON" notjson gh_error
}

# T-Q5: a hung read is killed by the helper's timeout, then falls open with cause=timeout. The
# stub sleeps 8s; PR_QUEUE_TIMEOUT=1 bounds it (without the wrapper the hook would wait 8s).
t_q5_hung_read_times_out() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 hang
  local wt="$tmp/wt-feat-x" t0=$SECONDS
  PR_QUEUE_TIMEOUT=1 _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  local dt=$((SECONDS - t0))
  _assert_allowed "T-Q5 hung queue read → allowed"
  local ok=1
  [[ "$dt" -le 6 ]] || ok=0
  [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* ]] || ok=0
  grep -q "merge-queue read failed (cause=timeout) for PR #4242" "$tmp/hook.err" || ok=0
  _verdict "T-Q5 hung read: killed by the timeout (${dt}s, stub sleeps 8s), sync ran, warn cause=timeout" "$ok" \
    "dt=$dt context=$(_prf_context) stderr=$(tr '\n' '|' < "$tmp/hook.err" | cut -c1-300)"
}

# T-Q6: the shared read (sync-pr-behind.sh) is not on disk next to the hook (a stale install): the
# sync still runs and the warn names cause=helper_missing. Runs a COPY of the hook tree without it.
t_q6_helper_missing() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 queued
  local repo; repo="$(cd "$SCRIPT_DIR/../.." && pwd)"
  mkdir -p "$tmp/hookcopy/.claude" "$tmp/hookcopy/plugins/soleur"
  cp -R "$repo/.claude/hooks" "$tmp/hookcopy/.claude/hooks"
  cp -R "$repo/plugins/soleur/scripts" "$tmp/hookcopy/plugins/soleur/scripts"
  rm -f "$tmp/hookcopy/plugins/soleur/scripts/sync-pr-behind.sh"
  local wt="$tmp/wt-feat-x"
  HOOK_UNDER_TEST="$tmp/hookcopy/.claude/hooks/pre-merge-rebase.sh" _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  _assert_allowed "T-Q6 helper missing → allowed"
  local ok=1
  [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* ]] || ok=0
  grep -q "merge-queue read failed (cause=helper_missing) for PR #4242" "$tmp/hook.err" || ok=0
  [[ ! -s "$tmp/stub/gql-number" ]] || ok=0
  _verdict "T-Q6 helper missing: sync ran, ONE warn cause=helper_missing, no queue read attempted" "$ok" \
    "context=$(_prf_context) stderr=$(tr '\n' '|' < "$tmp/hook.err" | cut -c1-300)"
}

# T-Q7: an entry with no isInMergeQueue in the answer is still queued, and a PR that left the queue
# (dequeued / merged) is NOT queued — it syncs, with no warn.
t_q7_other_shapes() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  local wt="$tmp/wt-feat-x" head; head=$(git -C "$wt" rev-parse HEAD)
  _prf_queue "$tmp" 4242 entryonly
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  local ok=1
  [[ "$(_prf_context)" == *"merge queue"* && "$(git -C "$wt" rev-parse HEAD)" == "$head" ]] || ok=0
  _verdict "T-Q7a mergeQueueEntry alone reads as queued: skipped" "$ok" "context=$(_prf_context)"
  _prf_queue "$tmp" 4242 dequeued
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  ok=1
  [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* && "$(_q_warns "$tmp")" == "0" ]] || ok=0
  _verdict "T-Q7b out of the queue (disarmed): not queued, synced, no warn" "$ok" "context=$(_prf_context)"
}

# T-Q8: the queued skip applies to EVERY `gh pr merge` argument form the parser resolves to one PR
# number (PR_HEAD_NUMBER): flags before or after the number in any order, -R/--repo/GH_REPO same-repo
# pointers in any position and spelling, and a chained `cd <dir> &&`. A form the parser cannot resolve
# (`#N`, which is a shell comment, a URL operand) is state L and never reaches the queue read; it is not listed.
t_q8_every_parsed_form() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_github_origin "$tmp" "https://github.com/acme/widgets"
  _prf_queue "$tmp" 4242 queued
  local wt="$tmp/wt-feat-x" head cmd ok
  head=$(git -C "$wt" rev-parse HEAD)
  _tq8_forms "$wt" "$head"
  for cmd in "${TQ8_FORMS[@]}"; do
    _prf_run_e "$tmp" "$wt" "$cmd"
    ok=1
    [[ "$PRF_RC" -eq 0 && "$(_prf_decision)" != "deny" ]] || ok=0
    [[ "$(_prf_context)" == *"merge queue"* ]] || ok=0
    [[ "$(git -C "$wt" rev-parse HEAD)" == "$head" ]] || ok=0
    [[ "$(_q_warns "$tmp")" == "0" ]] || ok=0
    _verdict "T-Q8 [$cmd] queued → sync skipped" "$ok" "rc=$PRF_RC ctx=$(_prf_context) reason=${PRF_REASON:0:200}"
  done
  # Control: the SAME -R form, not queued, syncs — the rows above are not satisfied by an earlier skip.
  _prf_queue "$tmp" 4242 not_queued
  _prf_run_e "$tmp" "$wt" "gh pr merge -R acme/widgets 4242 --squash"
  ok=1
  [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* ]] || ok=0
  _verdict "T-Q8 control [-R form, not queued] syncs" "$ok" "ctx=$(_prf_context) reason=${PRF_REASON:0:200}"
}

# T-Q9: stderr noise from the helper never reaches the verdict. The hook parses the helper's STDOUT only
# (`2>/dev/null`): an invalid LC_ALL makes every `bash` print `setlocale: LC_ALL: cannot change locale` on
# STDERR before the helper's real answer, and with stderr merged into the capture the first token was
# `bash:` -> not queued, no warn, sync + push of an already queued PR (a dequeue).
t_q9_stderr_noise_never_a_verdict() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 queued
  local wt="$tmp/wt-feat-x" head remote
  head=$(git -C "$wt" rev-parse HEAD)
  remote=$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)
  LC_ALL=zz_ZZ.UTF-8 LANG=zz_ZZ.UTF-8 _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  _assert_allowed "T-Q9 queued PR + locale noise on stderr → allowed"
  local ok=1
  [[ "$(_prf_context)" == *"merge queue"* ]] || ok=0
  [[ "$(git -C "$wt" rev-parse HEAD)" == "$head" ]] || ok=0
  [[ "$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)" == "$remote" ]] || ok=0
  [[ "$(_q_warns "$tmp")" == "0" ]] || ok=0
  _verdict "T-Q9 queued + setlocale noise: still skipped (no merge, no push), no failed-read warn" "$ok" \
    "context=$(_prf_context) stderr=$(tr '\n' '|' < "$tmp/hook.err" | cut -c1-200)"
  # The same noise on a PR that is NOT queued must not read as queued either (the control for the row above).
  _prf_queue "$tmp" 4242 not_queued
  LC_ALL=zz_ZZ.UTF-8 LANG=zz_ZZ.UTF-8 _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  ok=1
  [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* && "$(_q_warns "$tmp")" == "0" ]] || ok=0
  _verdict "T-Q9 control: not queued + locale noise still syncs, no warn" "$ok" "context=$(_prf_context)"
}

# T-Q10: the failed-read warning reaches the AGENT. A PreToolUse hook that exits 0 shows the model only its
# structured output (additionalContext), never stderr, so the warn line is also carried there — on every
# exit-0 path that follows the queue read (the sync-and-push, and the disjoint-delta skip).
t_q10_failed_read_reaches_the_agent() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 fail
  local wt="$tmp/wt-feat-x" ok=1
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* ]] || ok=0
  [[ "$(_prf_context)" == *"queue state unreadable (cause=gh_error) for PR #4242"* ]] || ok=0
  [[ "$(_prf_context)" == *"sync-pr-behind.sh 4242 --queue-state"* ]] || ok=0
  grep -q "merge-queue read failed (cause=gh_error) for PR #4242" "$tmp/hook.err" || ok=0   # stderr keeps it too
  _verdict "T-Q10a failed read + sync: additionalContext carries the cause and the re-check command (stderr too)" "$ok" \
    "context=$(_prf_context) stderr=$(tr '\n' '|' < "$tmp/hook.err" | cut -c1-200)"
  # The read answered: nothing to warn about, so the context stays free of the note.
  _prf_queue "$tmp" 4242 not_queued
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  [[ "$(_prf_context)" != *"unreadable"* ]] && ok=1 || ok=0
  _verdict "T-Q10b a good read adds no unreadable note to the context" "$ok" "context=$(_prf_context)"
  # The disjoint-delta exit is a second exit-0 path after the read: it carries the note too.
  local tmp2; tmp2=$(mktemp -d)
  trap 'rm -rf "$tmp" "$tmp2"; trap - RETURN' RETURN
  _prf_setup "$tmp2"; _prf_wt "$tmp2" feat-x
  local wt2="$tmp2/wt-feat-x"
  echo "pr side" > "$wt2/feat-file.txt"; git -C "$wt2" add feat-file.txt; git -C "$wt2" commit -q -m "feat: work"
  _prf_commit "$wt2" "chore: reviewed" "Reviewed-By-Soleur: soleur:review"
  git -C "$wt2" push -q origin feat-x
  _prf_pr "$tmp2" 4242 feat-x "$(git -C "$wt2" rev-parse HEAD)"
  _prf_advance_main "$tmp2"
  _prf_queue "$tmp2" 4242 fail
  _prf_run_e "$tmp2" "$wt2" "gh pr merge 4242 --squash"
  ok=1
  [[ "$(_prf_context)" == *"delta disjoint"* && "$(_prf_context)" == *"queue state unreadable (cause=gh_error) for PR #4242"* ]] || ok=0
  _verdict "T-Q10c failed read + disjoint-delta skip: the same note rides in that additionalContext" "$ok" "context=$(_prf_context)"
}

# T-Q11: a PR that LEFT the queue (a current removal event) is not queued: the hook syncs as before (the
# dequeue recipe's step 2 is exactly this merge + push) and the removal verdict is not a failed read.
t_q11_removed_pr_is_not_queued() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 removed
  local wt="$tmp/wt-feat-x" head ok=1; head=$(git -C "$wt" rev-parse HEAD)
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* && "$(_q_warns "$tmp")" == "0" ]] || ok=0
  git -C "$tmp/origin.git" merge-base --is-ancestor "$head" refs/heads/feat-x 2>/dev/null || ok=0
  grep -q 'timelineItems' "$tmp/stub/gql-query" || ok=0
  _verdict "T-Q11 removal event (dequeued PR): not skipped as queued, synced, no failed-read warn" "$ok" "context=$(_prf_context)"
  # The read the hook triggers asks for every top-level field the verdict needs (the stub keeps only fields the
  # query names, so a query that dropped one reads `-` there). The hook acts on the first token only, so this
  # is the row that reddens when `state`, `autoMergeRequest` or the removal timeline leaves the query.
  local tops; tops=" $(tr '\n' ' ' < "$tmp/stub/gql-query" | sed -E 's/.*pullRequest\(number: \$number\) *\{//') "
  while :; do local t2; t2="$(sed -E 's/\{[^{}]*\}//g' <<<"$tops")"; [[ "$t2" == "$tops" ]] && break; tops="$t2"; done
  ok=1
  for f in isInMergeQueue mergeQueueEntry state autoMergeRequest timelineItems commits; do
    [[ "$tops" =~ (^|[^A-Za-z_])${f}([^A-Za-z_]|$) ]] || { ok=0; echo "  query lacks top-level $f" >&2; }
  done
  grep -q 'REMOVED_FROM_MERGE_QUEUE_EVENT' "$tmp/stub/gql-query" || ok=0
  _verdict "T-Q11b the queue read selects state, autoMergeRequest, the removal timeline and the head commit date" "$ok" "query=$(tr '\n' ' ' < "$tmp/stub/gql-query" | cut -c1-300)"
}

# T-Q12: the hook resolves the helper to an ABSOLUTE path at start. Invoked by a RELATIVE path from the repo
# root with the payload cwd in another checkout, a path built from BASH_SOURCE and used after `cd "$WORK_DIR"`
# resolved against the wrong directory: `-r` passed, then `bash <relative>` failed (rc 127) and the queue skip was lost.
t_q12_relative_hook_invocation() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 queued
  local wt="$tmp/wt-feat-x" repo head payload ok=1
  repo="$(cd "$SCRIPT_DIR/../.." && pwd)"
  head=$(git -C "$wt" rev-parse HEAD)
  payload=$(make_payload "$wt" "gh pr merge 4242 --squash")
  PRF_RC=0
  PRF_OUT=$(cd "$repo" && printf '%s' "$payload" | SOLEUR_DISABLE_SESSION_STATE=1 PATH="$tmp/stub:$PATH" INCIDENTS_REPO_ROOT="$tmp/incidents" .claude/hooks/pre-merge-rebase.sh 2>"$tmp/hook.err") || PRF_RC=$?
  [[ "$PRF_RC" -eq 0 && "$(_prf_context)" == *"merge queue"* ]] || ok=0
  [[ "$(git -C "$wt" rev-parse HEAD)" == "$head" && "$(_q_warns "$tmp")" == "0" ]] || ok=0
  _verdict "T-Q12 relative hook path + other-checkout cwd: the queue read still runs and skips the sync" "$ok" \
    "rc=$PRF_RC context=$(_prf_context) stderr=$(tr '\n' '|' < "$tmp/hook.err" | cut -c1-200)"
}

# T-Q13 (KNOWN LIMITATION, pinned): `gh pr merge #4242 --squash` (`#4242` starts a shell comment, so gh is
# handed no selector and merges the cwd branch's PR) and a URL operand are not resolved by the parser (state L:
# MERGE_TARGET_WHY is also the review gate's deny text, so widening it is not a queue-only change), so they never
# reach the queue read and a queued PR in that spelling is still synced and pushed. Every repo skill spells the
# bare number. This row pins today's behavior so a parser change that starts resolving these forms is a
# visible, deliberate edit (then move them into T-Q8's list). The flag-before-number form moved there (Q1).
t_q13_known_limitation_unparsed_spellings() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_github_origin "$tmp" "https://github.com/acme/widgets"
  _prf_queue "$tmp" 4242 queued
  local wt="$tmp/wt-feat-x" cmd ok
  for cmd in "gh pr merge #4242 --squash" "gh pr merge https://github.com/acme/widgets/pull/4242 --squash"; do
    : > "$tmp/stub/gql-number"
    _prf_run_e "$tmp" "$wt" "$cmd"
    ok=1
    [[ ! -s "$tmp/stub/gql-number" ]] || ok=0   # no queue read: the form is state L
    _verdict "T-Q13 KNOWN LIMITATION [$cmd]: never reaches the queue read (state L)" "$ok" "reads=$(wc -l < "$tmp/stub/gql-number") rc=$PRF_RC"
  done
}

# _q_hook_copy <tmp> [--no-plugins] — a COPY of the hook tree under $tmp/hookcopy (the helper beside it unless
# --no-plugins), for the rows that must change the helper or its location without touching the live tree.
_q_hook_copy() {
  local tmp="$1" repo
  assert_fixture_dir "$tmp"
  repo="$(cd "$SCRIPT_DIR/../.." && pwd)"
  mkdir -p "$tmp/hookcopy/.claude"
  cp -R "$repo/.claude/hooks" "$tmp/hookcopy/.claude/hooks"
  if [[ "${2:-}" != "--no-plugins" ]]; then
    mkdir -p "$tmp/hookcopy/plugins/soleur"
    cp -R "$repo/plugins/soleur/scripts" "$tmp/hookcopy/plugins/soleur/scripts"
  fi
}

# T-Q14: STDOUT noise ahead of the verdict (a profile banner, a BASH_ENV echo) must not defeat the skip. The hook takes
# the verdict from the FIRST line that matches `^(queued|not_queued|dequeued) `, not from the first line of output: read
# as "unparseable" the noisy answer fell through to the sync and pushed to an already-queued PR (and mislabelled the
# cause gh_error). The helper COPY prints a noise line first; a failed read (rc 4) with noise is still a failed read.
t_q14_stdout_noise_before_verdict() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 queued
  _q_hook_copy "$tmp"
  local helper="$tmp/hookcopy/plugins/soleur/scripts/sync-pr-behind.sh" wt="$tmp/wt-feat-x" head remote
  awk '{print} /^set -euo pipefail$/ && !d {print "echo \"stdout noise before the verdict\""; d=1}' "$helper" > "$helper.new" && mv "$helper.new" "$helper"
  chmod +x "$helper"
  grep -q '^echo "stdout noise before the verdict"$' "$helper" || { _verdict "T-Q14 setup: the noise line was not inserted into the helper copy" 0 "helper=$helper"; return; }
  head=$(git -C "$wt" rev-parse HEAD)
  remote=$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)
  HOOK_UNDER_TEST="$tmp/hookcopy/.claude/hooks/pre-merge-rebase.sh" _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  _assert_allowed "T-Q14 queued PR + stdout noise before the verdict → allowed"
  local ok=1
  [[ "$(_prf_context)" == *"merge queue"* ]] || ok=0
  [[ "$(git -C "$wt" rev-parse HEAD)" == "$head" ]] || ok=0
  [[ "$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)" == "$remote" ]] || ok=0
  [[ "$(_q_warns "$tmp")" == "0" ]] || ok=0
  _verdict "T-Q14 queued + stdout noise first: still skipped (no merge, no push), no failed-read warn" "$ok" \
    "context=$(_prf_context) stderr=$(tr '\n' '|' < "$tmp/hook.err" | cut -c1-200)"
  # control, on a fresh fixture (the queued run above left nothing to sync, so this one still has main to merge)
  local tmp2; tmp2=$(mktemp -d)
  trap 'rm -rf "$tmp" "$tmp2"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp2"
  _prf_queue "$tmp2" 4242 not_queued
  _q_hook_copy "$tmp2"
  local helper2="$tmp2/hookcopy/plugins/soleur/scripts/sync-pr-behind.sh" wt2="$tmp2/wt-feat-x"
  awk '{print} /^set -euo pipefail$/ && !d {print "echo \"stdout noise before the verdict\""; d=1}' "$helper2" > "$helper2.new" && mv "$helper2.new" "$helper2"
  chmod +x "$helper2"
  HOOK_UNDER_TEST="$tmp2/hookcopy/.claude/hooks/pre-merge-rebase.sh" _prf_run_e "$tmp2" "$wt2" "gh pr merge 4242 --squash"
  ok=1
  [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* && "$(_q_warns "$tmp2")" == "0" ]] || ok=0
  _verdict "T-Q14 control: not queued + stdout noise first still syncs, no warn" "$ok" "context=$(_prf_context)"
}

# T-Q15: the helper's DIRECTORY is absent (a plugin-less checkout copy). The absolute-path resolution at the top of the
# hook runs under `set -e`: a failing `cd` inside the assignment's command substitution used to kill the hook with rc 1
# before ANY gate ran (exit 1 is non-blocking, so the review-evidence gate was skipped). It must degrade to the
# helper_missing path instead: a command that is not `gh pr merge` is untouched (rc 0, no output), and `gh pr merge`
# still gets the gates and a sync with the helper_missing warn.
t_q15_plugins_dir_absent() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 queued
  _q_hook_copy "$tmp" --no-plugins
  local wt="$tmp/wt-feat-x" ok=1
  [[ ! -e "$tmp/hookcopy/plugins" ]] || ok=0
  HOOK_UNDER_TEST="$tmp/hookcopy/.claude/hooks/pre-merge-rebase.sh" _prf_run_e "$tmp" "$wt" "echo hi"
  [[ "$PRF_RC" -eq 0 && -z "${PRF_OUT:-}" ]] || ok=0
  _verdict "T-Q15a no plugins/ dir + a plain command: rc 0, no output, unchanged behaviour (not killed by set -e)" "$ok" \
    "rc=$PRF_RC out=${PRF_OUT:-} stderr=$(tr '\n' '|' < "$tmp/hook.err" | cut -c1-200)"
  HOOK_UNDER_TEST="$tmp/hookcopy/.claude/hooks/pre-merge-rebase.sh" _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  ok=1
  [[ "$PRF_RC" -eq 0 && "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* ]] || ok=0
  grep -q "merge-queue read failed (cause=helper_missing) for PR #4242" "$tmp/hook.err" || ok=0
  _verdict "T-Q15b no plugins/ dir + gh pr merge: gates ran, sync ran, ONE warn cause=helper_missing" "$ok" \
    "rc=$PRF_RC context=$(_prf_context) stderr=$(tr '\n' '|' < "$tmp/hook.err" | cut -c1-200)"
}

# T-Q16: the unreadable-queue note rides the DENY exits that follow the read too (merge conflict, push failure): the
# permissionDecisionReason is the only text the model sees there, and a failed read before a deny is exactly the
# moment it needs to know the push may already have dequeued the PR.
t_q16_note_on_deny_exits() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 fail
  local wt="$tmp/wt-feat-x" ok=1
  # push failure: the remote refuses every push (a clean merge happens first, so the push is what fails)
  mkdir -p "$tmp/origin.git/hooks"
  printf '#!/bin/sh\necho refused-by-fixture >&2\nexit 1\n' > "$tmp/origin.git/hooks/pre-receive"
  chmod +x "$tmp/origin.git/hooks/pre-receive"
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  [[ "$(_prf_decision)" == "deny" && "$PRF_REASON" == *"Merge succeeded but push failed"* ]] || ok=0
  [[ "$PRF_REASON" == *"queue state unreadable (cause=gh_error) for PR #4242"* && "$PRF_REASON" == *"sync-pr-behind.sh 4242 --queue-state"* ]] || ok=0
  _verdict "T-Q16a failed read + push failure: the deny reason carries the unreadable-queue note" "$ok" "decision=$(_prf_decision) reason=${PRF_REASON:0:300}"
  # merge conflict: a PR that deleted the file main appended to (T-DJ4's shape)
  local tmp2; tmp2=$(mktemp -d)
  trap 'rm -rf "$tmp" "$tmp2"; trap - RETURN' RETURN
  _prf_setup "$tmp2"; _prf_wt "$tmp2" feat-x
  local wt2="$tmp2/wt-feat-x"
  git -C "$wt2" rm -q file.txt
  git -C "$wt2" commit -q -m "chore: drop file.txt"
  _prf_commit "$wt2" "chore: reviewed" "Reviewed-By-Soleur: soleur:review"
  git -C "$wt2" push -q origin feat-x
  _prf_pr "$tmp2" 4242 feat-x "$(git -C "$wt2" rev-parse HEAD)"
  _prf_advance_main "$tmp2" file.txt
  _prf_queue "$tmp2" 4242 fail
  _prf_run_e "$tmp2" "$wt2" "gh pr merge 4242 --squash"
  ok=1
  [[ "$(_prf_decision)" == "deny" && "$PRF_REASON" == *"Merge of origin/main failed"* ]] || ok=0
  [[ "$PRF_REASON" == *"queue state unreadable (cause=gh_error) for PR #4242"* ]] || ok=0
  _verdict "T-Q16b failed read + merge conflict: the deny reason carries the unreadable-queue note" "$ok" "decision=$(_prf_decision) reason=${PRF_REASON:0:300}"
  # control: a GOOD read adds no note to either deny text
  _prf_queue "$tmp2" 4242 not_queued
  _prf_run_e "$tmp2" "$wt2" "gh pr merge 4242 --squash"
  [[ "$(_prf_decision)" == "deny" && "$PRF_REASON" != *"unreadable"* ]] && ok=1 || ok=0
  _verdict "T-Q16c a good read adds no unreadable note to the conflict deny" "$ok" "reason=${PRF_REASON:0:300}"
}

# =============================================================================
# T-Q17..T-Q22 (#9869): an ARMED, BEHIND (or UNKNOWN) PR of a merge-queue repo that is not in the queue yet.
# Between `gh pr merge --auto` and the enqueue a push restarts every required check for nothing (the queue makes the PR
# current itself). After the queued skip the hook asks `sync-pr-behind.sh <N> --queue-wait` (the script's one copy of the
# predicate: OPEN, BEHIND/UNKNOWN, armed, a merge_queue rule on main) only when its own --queue-state read said
# `not_queued OPEN armed`, under PR_QUEUE_ATTEMPTS=1 and a bounded PR_QUEUE_TIMEOUT, inside a 20 s outer wrapper (two reads of
# at most 5 s each plus the kill grace). `queue_wait` skips the sync; `proceed` syncs silently; ANY unreadable answer falls
# through to today's sync with a named note (cause=queue_wait_unreadable), never a block. The stub answers the --queue-wait
# reads from mss-<N> ("<STATE> <MERGESTATE> <armed|disarmed> [<base>]", default `OPEN BEHIND armed main`, or fail|hang|garbage|empty) and
# rules-merge-queue (a merge_queue rule count for the branch in rules-branch, default main; 0, or fail|hang|garbage|empty), so every
# existing armed not_queued row keeps "syncs, no warn". The stub's qw-env records PR_QUEUE_ATTEMPTS / PR_QUEUE_TIMEOUT of those reads.
# =============================================================================
_prf_mss() { assert_fixture_dir "$1"; printf '%s\n' "$3" > "$1/stub/mss-$2"; }
_prf_rules() { assert_fixture_dir "$1"; printf '%s\n' "$2" > "$1/stub/rules-merge-queue"; }
# _prf_rules_branch <tmp> <branch> → the branch whose rules endpoint carries the rules-merge-queue count (default main; any other branch reads [])
_prf_rules_branch() { assert_fixture_dir "$1"; printf '%s\n' "$2" > "$1/stub/rules-branch"; }
# _qw_env_ok <tmp> <attempts> <timeout> → every recorded --queue-wait read ran under exactly that bound.
_qw_env_ok() { [[ -s "$1/stub/qw-env" ]] && [[ "$(sort -u "$1/stub/qw-env")" == "ATTEMPTS=$2 TIMEOUT=$3" ]]; }
# the resolvable spellings of T-Q8, shared with T-Q17 (a skip that handled only the bare-number form must be caught)
_tq8_forms() {  # <wt> <head> → TQ8_FORMS
  local wt="$1" head="$2"
  TQ8_FORMS=("gh pr merge 4242" \
             "gh pr merge 4242 --squash --auto" \
             "gh pr merge 4242 --auto --squash --delete-branch" \
             "gh pr merge 4242 --admin --squash --match-head-commit $head" \
             "gh pr merge 4242 --squash --admin" \
             "gh pr merge --squash 4242" \
             "gh pr merge -R acme/widgets 4242 --squash" \
             "gh pr merge 4242 -R acme/widgets --squash" \
             "gh pr merge --repo acme/widgets 4242 --squash" \
             "gh pr merge 4242 --repo=acme/widgets --squash" \
             "gh pr merge -Racme/widgets 4242 --squash" \
             "gh pr merge -sdR acme/widgets 4242" \
             "gh pr merge -R https://github.com/acme/widgets 4242 --squash" \
             "export GH_REPO=acme/widgets; gh pr merge 4242 --squash" \
             "cd $wt && gh pr merge 4242 --squash --auto" \
             "git status && gh pr merge 4242 --squash")
}
# _q_synced <tmp> → 0 iff the hook merged origin/main into the branch and pushed it (the PR head is an ancestor of the remote branch)
_q_synced() {
  local tmp="$1"
  assert_fixture_dir "$tmp"
  if [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* ]] \
     && git -C "$tmp/origin.git" merge-base --is-ancestor "$Q_HEAD" refs/heads/feat-x 2>/dev/null \
     && [[ "$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)" != "$Q_REMOTE" ]]; then return 0; fi
  return 1
}
# _q_skipped <tmp> → 0 iff nothing moved (HEAD, the remote branch, no merge commit) and the context is the armed-BEHIND skip
_q_skipped() {
  local tmp="$1" wt="$1/wt-feat-x" ctx; ctx="$(_prf_context)"
  assert_fixture_dir "$tmp"
  if [[ "$PRF_RC" -eq 0 && "$(_prf_decision)" != "deny" ]] \
     && [[ "$ctx" == *"is BEHIND with auto-merge armed"* && "$ctx" == *"merge queue"* ]] \
     && [[ "$ctx" != *"merged origin/main into"* ]] \
     && [[ "$(git -C "$wt" rev-parse HEAD)" == "$Q_HEAD" ]] \
     && [[ "$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)" == "$Q_REMOTE" ]] \
     && [[ "$(git -C "$wt" cat-file -p HEAD | grep -c '^parent ')" == "1" ]]; then return 0; fi
  return 1
}
_q_snap() { assert_fixture_dir "$1"; Q_HEAD=$(git -C "$1/wt-feat-x" rev-parse HEAD); Q_REMOTE=$(git -C "$1/origin.git" rev-parse refs/heads/feat-x); }

t_q17_armed_behind_skips_every_form() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_github_origin "$tmp" "https://github.com/acme/widgets"
  _prf_queue "$tmp" 4242 not_queued
  _prf_mss "$tmp" 4242 "OPEN BEHIND armed"
  _prf_rules "$tmp" 1
  local wt="$tmp/wt-feat-x" cmd ok ctx
  _q_snap "$tmp"
  _tq8_forms "$wt" "$Q_HEAD"
  for cmd in "${TQ8_FORMS[@]}"; do
    _prf_run_e "$tmp" "$wt" "$cmd"
    ok=1; ctx="$(_prf_context)"
    _q_skipped "$tmp" || ok=0
    # the context carries the sanctioned exits: the red-check fix, the never-enqueued recipe, the expiry fallback, and the static --admin sentence
    [[ "$ctx" == *"Push the fix itself, not a resync"* && "$ctx" == *"merge-queue-dequeue.md"* && "$ctx" == *"Armed and green but never enqueued"* ]] || ok=0
    [[ "$ctx" == *"expiry fallback"* && "$ctx" == *"--admin"* && "$ctx" == *"admin-merge-ready.sh"* ]] || ok=0
    _gh_logged_any "$tmp" "mergeStateStatus" || ok=0
    [[ "$(_q_warns "$tmp")" == "0" ]] || ok=0
    _verdict "T-Q17 [$cmd] armed BEHIND + merge_queue rule → sync skipped (no merge commit, no push), context names the queue and the sanctioned exits" "$ok" "rc=$PRF_RC ctx=$ctx reason=${PRF_REASON:0:200}"
  done
  # Control: the SAME form, rule absent, syncs — the rows above are not satisfied by an earlier skip.
  _prf_rules "$tmp" 0
  _prf_run_e "$tmp" "$wt" "gh pr merge -R acme/widgets 4242 --squash"
  ok=1; _q_synced "$tmp" || ok=0
  _verdict "T-Q17 control [-R form, armed BEHIND, NO merge_queue rule] syncs" "$ok" "ctx=$(_prf_context)"
}

t_q18_unarmed_and_outside_the_predicate_sync() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  local wt="$tmp/wt-feat-x" ok
  _q_snap "$tmp"
  # T-Q18: UNARMED per the hook's own --queue-state read (stub mode `dequeued` = auto-merge disarmed): the first-arm pre-sync is what
  # the hook exists for, so it syncs, and --queue-wait is never even asked (no pr view snapshot, no rules read).
  _prf_queue "$tmp" 4242 dequeued; _prf_mss "$tmp" 4242 "OPEN BEHIND armed"; _prf_rules "$tmp" 1
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  ok=1
  _q_synced "$tmp" || ok=0
  ! _gh_logged_any "$tmp" "mergeStateStatus" || ok=0
  ! _gh_logged_any "$tmp" "rules/branches" || ok=0
  [[ "$(_q_warns "$tmp")" == "0" ]] || ok=0
  _verdict "T-Q18 unarmed (--queue-state disarmed) + rule present: syncs, and no --queue-wait read (no pr view snapshot, no rules read)" "$ok" "ctx=$(_prf_context) log=$(tr '\n' ';' < "$tmp/stub/gh.log" | cut -c1-300)"
}
t_q18b_unknown_and_clean() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  local wt="$tmp/wt-feat-x" ok
  _q_snap "$tmp"
  _prf_queue "$tmp" 4242 not_queued; _prf_rules "$tmp" 1
  # GitHub UNKNOWN (recompute lag; the hook's own local merge-base lag fired) counts like BEHIND.
  _prf_mss "$tmp" 4242 "OPEN UNKNOWN armed"
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  ok=1; _q_skipped "$tmp" || ok=0
  _verdict "T-Q18b OPEN UNKNOWN armed + rule: skipped like BEHIND" "$ok" "ctx=$(_prf_context)"
  # CLEAN / BLOCKED / UNSTABLE are outside the predicate: GitHub is not reporting BEHIND, so today's sync is unchanged.
  _prf_mss "$tmp" 4242 "OPEN CLEAN armed"
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  ok=1; _q_synced "$tmp" || ok=0
  [[ "$(_prf_context)" != *"unreadable"* && "$(_q_warns "$tmp")" == "0" ]] || ok=0
  _verdict "T-Q18b OPEN CLEAN armed + rule: outside the predicate, syncs silently" "$ok" "ctx=$(_prf_context)"
}

t_q19_no_merge_queue_rule_syncs() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  local wt="$tmp/wt-feat-x" ok
  _q_snap "$tmp"
  _prf_queue "$tmp" 4242 not_queued; _prf_mss "$tmp" 4242 "OPEN BEHIND armed"; _prf_rules "$tmp" 0
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  ok=1
  _q_synced "$tmp" || ok=0
  [[ "$(_prf_context)" != *"unreadable"* && "$(_q_warns "$tmp")" == "0" ]] || ok=0
  # the wiring is real: the hook DID ask (a pr view snapshot and the rules endpoint), the answer was just `proceed`
  _gh_logged_any "$tmp" "mergeStateStatus" || ok=0
  _gh_logged_any "$tmp" "rules/branches/main" || ok=0
  _verdict "T-Q19 armed BEHIND, main has NO merge_queue rule: --queue-wait asked, answered proceed, syncs with no note and no warn" "$ok" "ctx=$(_prf_context) log=$(tr '\n' ';' < "$tmp/stub/gh.log" | cut -c1-300)"
}

t_q22_proceed_syncs_silently() {
  local tmp ok mode wt
  # the snapshot says disarmed (the auto-merge was withdrawn between the two reads): proceed. DIRTY: never the guard's business.
  for mode in "OPEN BEHIND disarmed" "OPEN DIRTY armed"; do
    tmp=$(mktemp -d)
    _prf_q_fixture "$tmp"
    wt="$tmp/wt-feat-x"
    _q_snap "$tmp"
    _prf_queue "$tmp" 4242 not_queued; _prf_rules "$tmp" 1; _prf_mss "$tmp" 4242 "$mode"
    _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
    ok=1
    _q_synced "$tmp" || ok=0
    [[ "$(_prf_context)" != *"unreadable"* && "$(_prf_context)" != *"is BEHIND with auto-merge armed"* && "$(_q_warns "$tmp")" == "0" ]] || ok=0
    ! grep -qi 'queue_wait' "$tmp/hook.err" || ok=0
    _gh_logged_any "$tmp" "mergeStateStatus" || ok=0
    _verdict "T-Q22 --queue-wait answers proceed ($mode): syncs silently (no note, no warn)" "$ok" "ctx=$(_prf_context) stderr=$(tr '\n' '|' < "$tmp/hook.err" | cut -c1-200)"
    rm -rf "$tmp"
  done
}

# _q20_hook <tmp> <variant> — a COPY of the hook tree whose helper answers `--queue-wait` per <variant> (sets Q20_HOOK); `real` = no change.
_q20_hook() {
  local tmp="$1" variant="$2" code="" helper
  assert_fixture_dir "$tmp"
  _q_hook_copy "$tmp"
  helper="$tmp/hookcopy/plugins/soleur/scripts/sync-pr-behind.sh"
  case "$variant" in
    rc3)      code='echo queue_wait; exit 3' ;;
    old2)     code='echo "[pr-behind-sync] kind=usage rc=2 — unexpected argument '\''--queue-wait'\''"; exit 2' ;;
    noline)   code='echo "profile banner, no verdict"; exit 0' ;;
    forged)   code='printf "queue_wait\nproceed\n"; exit 0' ;;
    suffix)   code='echo queue_wait_x; exit 0' ;;
    empty)    code='exit 0' ;;
    sleep60)  code='exec sleep 60' ;;
    crlf)     code='printf "queue_wait\r\n"; exit 0' ;;
    real)     code="" ;;
    *) echo "FATAL: _q20_hook: unknown variant $variant" >&2; exit 97 ;;
  esac
  if [[ -n "$code" ]]; then
    inj="if [[ \" \$* \" == *\" --queue-wait \"* ]]; then $code; fi" \
      awk '{print} /^set -euo pipefail$/ && !d {print ENVIRON["inj"]; d=1}' "$helper" > "$helper.new" && mv "$helper.new" "$helper"
    chmod +x "$helper"
    grep -q -- '--queue-wait' "$helper" || { echo "FATAL: _q20_hook: the injection did not land" >&2; exit 97; }
  fi
  Q20_HOOK="$tmp/hookcopy/.claude/hooks/pre-merge-rebase.sh"
}
# _q20_noted <tmp> <text> → 0 iff <text> carries the named cause and the stderr warn names it too
_q20_noted() { if [[ "$2" == *"cause=queue_wait_unreadable"* ]] && grep -q 'cause=queue_wait_unreadable' "$1/hook.err"; then return 0; fi; return 1; }

# T-Q20: any --queue-wait answer the hook cannot trust (non-zero rc incl. an OLD script that exits 2, no verdict line, a forged
# queue_wait followed by proceed, a suffix, empty output, a hung read) syncs as today AND is NAMED, never silent and never a block.
# The hook accepts a verdict ONLY when rc is 0 and exactly one line of the CR-stripped stdout is exactly queue_wait or proceed.
t_q20_unreadable_queue_wait_syncs_with_note() {
  local variant tmp ok
  for variant in rc3 old2 noline forged suffix empty; do
    tmp=$(mktemp -d)
    _prf_q_fixture "$tmp"
    _prf_queue "$tmp" 4242 not_queued; _prf_mss "$tmp" 4242 "OPEN BEHIND armed"; _prf_rules "$tmp" 1
    _q_snap "$tmp"; _q20_hook "$tmp" "$variant"
    HOOK_UNDER_TEST="$Q20_HOOK" _prf_run_e "$tmp" "$tmp/wt-feat-x" "gh pr merge 4242 --squash"
    ok=1
    [[ "$PRF_RC" -eq 0 && "$(_prf_decision)" != "deny" ]] || ok=0
    _q_synced "$tmp" || ok=0
    _q20_noted "$tmp" "$(_prf_context)" || ok=0
    _verdict "T-Q20 [$variant] untrusted --queue-wait answer: synced as today, the note names cause=queue_wait_unreadable (context and stderr)" "$ok" "rc=$PRF_RC ctx=$(_prf_context) stderr=$(tr '\n' '|' < "$tmp/hook.err" | cut -c1-200)"
    rm -rf "$tmp"
  done
  # a trailing CR from a CRLF profile is stripped: that single line IS the verdict, and it skips
  tmp=$(mktemp -d)
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 not_queued; _prf_mss "$tmp" 4242 "OPEN BEHIND armed"; _prf_rules "$tmp" 1
  _q_snap "$tmp"; _q20_hook "$tmp" crlf
  HOOK_UNDER_TEST="$Q20_HOOK" _prf_run_e "$tmp" "$tmp/wt-feat-x" "gh pr merge 4242 --squash"
  ok=1; _q_skipped "$tmp" || ok=0
  _verdict "T-Q20 a verdict with a trailing CR is the verdict (CR-stripped): skipped, no note" "$ok" "ctx=$(_prf_context)"
  rm -rf "$tmp"
  # a hung read: the real script's own bound (PR_QUEUE_TIMEOUT) kills it, kind=gh rc 4, the hook syncs with the note
  tmp=$(mktemp -d)
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 not_queued; _prf_mss "$tmp" 4242 hang; _prf_rules "$tmp" 1
  _q_snap "$tmp"
  local t0=$SECONDS
  PR_QUEUE_TIMEOUT=1 _prf_run_e "$tmp" "$tmp/wt-feat-x" "gh pr merge 4242 --squash"
  local dt=$((SECONDS - t0))
  ok=1
  [[ "$dt" -le 8 ]] || ok=0
  _q_synced "$tmp" || ok=0
  _q20_noted "$tmp" "$(_prf_context)" || ok=0
  _verdict "T-Q20 [hung pr view] killed by the bound (${dt}s, stub sleeps 8s), synced, noted" "$ok" "dt=$dt ctx=$(_prf_context) stderr=$(tr '\n' '|' < "$tmp/hook.err" | cut -c1-200)"
  rm -rf "$tmp"
  # one variant (rc 3) across the OTHER exit paths that follow the read: disjoint-delta skip, push-failure deny, merge-conflict deny
  tmp=$(mktemp -d)
  _prf_setup "$tmp"; _prf_wt "$tmp" feat-x
  local wt="$tmp/wt-feat-x"
  echo "pr side" > "$wt/feat-file.txt"; git -C "$wt" add feat-file.txt; git -C "$wt" commit -q -m "feat: work"
  _prf_commit "$wt" "chore: reviewed" "Reviewed-By-Soleur: soleur:review"
  git -C "$wt" push -q origin feat-x
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$wt" rev-parse HEAD)"
  _prf_advance_main "$tmp"
  _prf_queue "$tmp" 4242 not_queued; _prf_mss "$tmp" 4242 "OPEN BEHIND armed"; _prf_rules "$tmp" 1
  _q20_hook "$tmp" rc3
  HOOK_UNDER_TEST="$Q20_HOOK" _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  ok=1
  [[ "$(_prf_context)" == *"delta disjoint"* ]] || ok=0
  _q20_noted "$tmp" "$(_prf_context)" || ok=0
  _verdict "T-Q20 [rc3] + disjoint-delta skip: the same note rides that additionalContext" "$ok" "ctx=$(_prf_context)"
  rm -rf "$tmp"
  tmp=$(mktemp -d)
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 not_queued; _prf_mss "$tmp" 4242 "OPEN BEHIND armed"; _prf_rules "$tmp" 1
  mkdir -p "$tmp/origin.git/hooks"
  printf '#!/bin/sh\necho refused-by-fixture >&2\nexit 1\n' > "$tmp/origin.git/hooks/pre-receive"; chmod +x "$tmp/origin.git/hooks/pre-receive"
  _q20_hook "$tmp" rc3
  HOOK_UNDER_TEST="$Q20_HOOK" _prf_run_e "$tmp" "$tmp/wt-feat-x" "gh pr merge 4242 --squash"
  ok=1
  [[ "$(_prf_decision)" == "deny" && "$PRF_REASON" == *"Merge succeeded but push failed"* ]] || ok=0
  [[ "$PRF_REASON" == *"cause=queue_wait_unreadable"* ]] || ok=0
  _verdict "T-Q20 [rc3] + push failure: the deny reason carries the named note" "$ok" "decision=$(_prf_decision) reason=${PRF_REASON:0:300}"
  rm -rf "$tmp"
  tmp=$(mktemp -d)
  _prf_setup "$tmp"; _prf_wt "$tmp" feat-x
  wt="$tmp/wt-feat-x"
  git -C "$wt" rm -q file.txt; git -C "$wt" commit -q -m "chore: drop file.txt"
  _prf_commit "$wt" "chore: reviewed" "Reviewed-By-Soleur: soleur:review"
  git -C "$wt" push -q origin feat-x
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$wt" rev-parse HEAD)"
  _prf_advance_main "$tmp" file.txt
  _prf_queue "$tmp" 4242 not_queued; _prf_mss "$tmp" 4242 "OPEN BEHIND armed"; _prf_rules "$tmp" 1
  _q20_hook "$tmp" rc3
  HOOK_UNDER_TEST="$Q20_HOOK" _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  ok=1
  [[ "$(_prf_decision)" == "deny" && "$PRF_REASON" == *"Merge of origin/main failed"* && "$PRF_REASON" == *"cause=queue_wait_unreadable"* ]] || ok=0
  _verdict "T-Q20 [rc3] + merge conflict: the deny reason carries the named note" "$ok" "decision=$(_prf_decision) reason=${PRF_REASON:0:300}"
  rm -rf "$tmp"
}

# T-Q21: the queue answer changes between reads (the PR entered the queue after the hook's own read). The hook reads the queue
# ONCE (its --queue-state); --queue-wait makes no GraphQL read of its own and treats autoMergeRequest set as `queue_wait` (the
# stricter, safe direction), so a PR that is by now queued is never pushed to.
t_q21_queue_answer_changes_between_reads() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 "not_queued,queued"; _prf_mss "$tmp" 4242 "OPEN BEHIND armed"; _prf_rules "$tmp" 1
  _q_snap "$tmp"
  _prf_run_e "$tmp" "$tmp/wt-feat-x" "gh pr merge 4242 --squash"
  local ok=1
  _q_skipped "$tmp" || ok=0
  [[ "$(wc -l < "$tmp/stub/gql-number" | tr -d ' ')" == "1" ]] || ok=0
  _verdict "T-Q21 queue answer not_queued then queued: exactly one GraphQL read, --queue-wait (armed) skips the sync, nothing pushed" "$ok" "ctx=$(_prf_context) reads=$(wc -l < "$tmp/stub/gql-number")"
}

# T-Q23 / T-Q24 (#10832): the hook is the one real consumer of `--queue-wait` and the only caller that merges origin/main after a
# `proceed`. An armed BEHIND PR whose base the script cannot use (T-Q23) or whose base is not main and has no merge queue (T-Q24)
# must come back as `queue_wait` (NOT `kind=gh` rc 4: the hook treats any non-zero rc as "sync anyway" and would then merge
# origin/main into a foreign base). The hook skips its sync: no merge commit, no push. The stub is branch-aware, so the old
# script's literal `main` rules read answers `proceed` here (main has no queue rule in these fixtures) and the hook syncs.
t_q23_unsupported_base_skips_sync() {
  local tmp ok base wt
  for base in 'a?b' 'a..b' 'x.lock' 'rel+1'; do
    tmp=$(mktemp -d)
    _prf_q_fixture "$tmp"
    wt="$tmp/wt-feat-x"
    _q_snap "$tmp"
    _prf_queue "$tmp" 4242 not_queued; _prf_rules "$tmp" 0; _prf_mss "$tmp" 4242 "OPEN BEHIND armed $base"
    _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
    ok=1
    _q_skipped "$tmp" || ok=0
    [[ "$(_prf_context)" != *"unreadable"* && "$(_q_warns "$tmp")" == "0" ]] || ok=0
    _gh_logged_any "$tmp" "mergeStateStatus" || ok=0
    _verdict "T-Q23 armed BEHIND, unsupported base '$base': --queue-wait answers queue_wait, the hook skips its sync (no merge, no push, no unreadable note)" "$ok" "rc=$PRF_RC ctx=$(_prf_context) reason=${PRF_REASON:0:200}"
    rm -rf "$tmp"
  done
}
t_q24_foreign_base_without_queue_skips_sync() {
  local tmp ok wt
  # base develop, no merge_queue rule anywhere: the script refuses to hand the PR to a sync that merges origin/main (queue_wait).
  tmp=$(mktemp -d)
  _prf_q_fixture "$tmp"
  wt="$tmp/wt-feat-x"
  _q_snap "$tmp"
  _prf_queue "$tmp" 4242 not_queued; _prf_rules "$tmp" 0; _prf_mss "$tmp" 4242 "OPEN BEHIND armed develop"
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  ok=1
  _q_skipped "$tmp" || ok=0
  [[ "$(_prf_context)" != *"unreadable"* && "$(_q_warns "$tmp")" == "0" ]] || ok=0
  _gh_logged_any "$tmp" "rules/branches/develop" || ok=0
  # The hook cannot tell `wait` from `foreign`/`badbase` (all print queue_wait), so the ONE skip text must LEAD with the refusal reading and name
  # the safe action for a base with no queue, and must scope the disarm / sync / re-arm recipe to a main-based PR: for a develop-based PR that
  # recipe walks into the hook's own origin/main merge (the re-arm finds the PR disarmed, so the queue-wait check is not asked). Order matters.
  local _ctx _i_ref _i_hand _i_main _i_dis
  _ctx="$(_prf_context)"
  [[ "$_ctx" == *"This skip is ALSO a refusal when the PR's base branch has no merge queue"* && "$_ctx" == *"sync by hand against its own base"* \
     && "$_ctx" == *"do NOT disarm and re-arm"* && "$_ctx" == *"gh pr view 4242 --json baseRefName"* && "$_ctx" == *"only for a main-based PR, if you truly need a hand sync, disarm first"* ]] || ok=0
  _i_ref="${_ctx%%This skip is ALSO a refusal*}"; _i_hand="${_ctx%%sync by hand against its own base*}"
  _i_main="${_ctx%%If the PR is based on main*}"; _i_dis="${_ctx%%disarm first*}"
  [[ "${#_i_ref}" -lt "${#_i_hand}" && "${#_i_hand}" -lt "${#_i_main}" && "${#_i_main}" -lt "${#_i_dis}" ]] || ok=0
  _verdict "T-Q24 armed BEHIND, base develop with no merge_queue rule: the hook skips its sync (no merge, no push), the rules read named develop, and the text leads with the refusal reading and scopes disarm-first to a main-based PR" "$ok" "rc=$PRF_RC ctx=$(_prf_context) log=$(tr '\n' ';' < "$tmp/stub/gh.log" | cut -c1-300)"
  rm -rf "$tmp"
  # base develop WITH the merge_queue rule on develop (and none on main): judged against its own base, skipped.
  tmp=$(mktemp -d)
  _prf_q_fixture "$tmp"
  wt="$tmp/wt-feat-x"
  _q_snap "$tmp"
  _prf_queue "$tmp" 4242 not_queued; _prf_rules "$tmp" 1; _prf_rules_branch "$tmp" develop; _prf_mss "$tmp" 4242 "OPEN BEHIND armed develop"
  _prf_run_e "$tmp" "$wt" "gh pr merge 4242 --squash"
  ok=1
  _q_skipped "$tmp" || ok=0
  _gh_logged_any "$tmp" "rules/branches/develop" || ok=0
  ! _gh_logged_any "$tmp" "rules/branches/main" || ok=0
  _verdict "T-Q24 armed BEHIND, base develop WITH the queue rule on develop only: skipped, judged against develop's rules (never main's)" "$ok" "rc=$PRF_RC ctx=$(_prf_context) log=$(tr '\n' ';' < "$tmp/stub/gh.log" | cut -c1-300)"
  rm -rf "$tmp"
}

# T-Q22b: the instrument rows. The stub records PR_QUEUE_ATTEMPTS / PR_QUEUE_TIMEOUT of every --queue-wait read: ONE attempt and the
# 5 s default bound (the test's PR_QUEUE_TIMEOUT, when set, is passed through). The outer wrapper is exercised with a helper COPY
# whose --queue-wait never returns: the hook must stop waiting at ~20 s (longer than the two bounded reads, shorter than forever)
# and fall through with the note. Assert a range, never equality.
t_q22b_instrument_bounds() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 not_queued; _prf_mss "$tmp" 4242 "OPEN BEHIND armed"; _prf_rules "$tmp" 1
  _q_snap "$tmp"
  _prf_run_e "$tmp" "$tmp/wt-feat-x" "gh pr merge 4242 --squash"
  local ok=1
  _q_skipped "$tmp" || ok=0
  _qw_env_ok "$tmp" 1 5 || ok=0
  _verdict "T-Q22b the --queue-wait reads run under PR_QUEUE_ATTEMPTS=1 and the 5 s default PR_QUEUE_TIMEOUT" "$ok" "qw-env=$(sort -u "$tmp/stub/qw-env" 2>/dev/null | tr '\n' ';')"
  rm -f "$tmp/stub/qw-env"
  PR_QUEUE_TIMEOUT=3 _prf_run_e "$tmp" "$tmp/wt-feat-x" "gh pr merge 4242 --squash"
  ok=1; _qw_env_ok "$tmp" 1 5 || ok=0
  _verdict "T-Q22b a PR_QUEUE_TIMEOUT in the caller's environment is ignored: the --queue-wait reads stay at 5 s inside the 20 s wrapper" "$ok" "qw-env=$(sort -u "$tmp/stub/qw-env" 2>/dev/null | tr '\n' ';')"
  # why this needs a real wait: the outer wrapper is a 20 s timeout around a call that would otherwise hang the hook for 60 s
  local tmp2; tmp2=$(mktemp -d)
  trap 'rm -rf "$tmp" "$tmp2"; trap - RETURN' RETURN
  _prf_q_fixture "$tmp2"
  _prf_queue "$tmp2" 4242 not_queued; _prf_mss "$tmp2" 4242 "OPEN BEHIND armed"; _prf_rules "$tmp2" 1
  _q_snap "$tmp2"; _q20_hook "$tmp2" sleep60
  local t0=$SECONDS dt
  HOOK_UNDER_TEST="$Q20_HOOK" _prf_run_e "$tmp2" "$tmp2/wt-feat-x" "gh pr merge 4242 --squash"
  dt=$((SECONDS - t0))
  ok=1
  [[ "$dt" -ge 12 && "$dt" -le 35 ]] || ok=0
  _q_synced "$tmp2" || ok=0
  _q20_noted "$tmp2" "$(_prf_context)" || ok=0
  _verdict "T-Q22b a --queue-wait that never returns is cut off by the outer wrapper (${dt}s, between the two bounded reads and forever), synced with the note" "$ok" "dt=$dt ctx=$(_prf_context)"
}

# --- T-DJ3: a diff failure falls back to today's sync ---------------------------
# The disjointness proof must fail OPEN — a `git diff --name-only` error cannot
# silently suppress the sync. The git stub below fails ONLY `diff --name-only`
# with two revision operands (the disjoint computation's shape), leaving
# `diff --quiet` (dirty check) and `log --name-only` (evidence) untouched.
t_dj3_diff_failopen() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  local wt="$tmp/wt-feat-x"
  echo "pr side" > "$wt/feat-file.txt"
  git -C "$wt" add feat-file.txt
  git -C "$wt" commit -q -m "feat: work"
  _prf_commit "$wt" "chore: reviewed" "Reviewed-By-Soleur: soleur:review"
  git -C "$wt" push -q origin feat-x
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$wt" rev-parse HEAD)"
  _prf_advance_main "$tmp"   # disjoint — would skip if the proof ran
  local _real_git; _real_git=$(command -v git)
  cat > "$tmp/stub/git" <<GIT
#!/usr/bin/env bash
_seen=0
for _a in "\$@"; do [[ "\$_a" == "diff" ]] && _seen=1; done
if [[ "\$_seen" == "1" && " \$* " == *" --name-only "* && " \$* " != *" --diff-filter "* ]]; then
  exit 129
fi
exec "$_real_git" "\$@"
GIT
  chmod +x "$tmp/stub/git"
  local head; head=$(git -C "$wt" rev-parse HEAD)
  _prf_run "$tmp" "$wt" "gh pr merge 4242 --squash"
  _assert_allowed "T-DJ3 diff failure → allowed"
  local ok=1
  [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* ]] || ok=0
  git -C "$tmp/origin.git" merge-base --is-ancestor "$head" refs/heads/feat-x 2>/dev/null || ok=0
  _verdict "T-DJ3 the sync still ran and pushed" "$ok" "context=$(_prf_context)"
}

# --- T-DJ4: a PR-deleted file still counts — incoming modify → overlap ---------
# A file the branch DELETED is in files(mb..HEAD) — an incoming modification to
# it is an overlap, not disjoint, so the sync runs and the resulting
# modify/delete conflict is the merge arm's problem (its deny proves no skip).
t_dj4_deleted_file_overlap() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_wt "$tmp" feat-x
  local wt="$tmp/wt-feat-x"
  git -C "$wt" rm -q file.txt
  git -C "$wt" commit -q -m "chore: drop file.txt"
  _prf_commit "$wt" "chore: reviewed" "Reviewed-By-Soleur: soleur:review"
  git -C "$wt" push -q origin feat-x
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$wt" rev-parse HEAD)"
  _prf_advance_main "$tmp" file.txt   # main appends to the file the PR deleted
  _prf_run "$tmp" "$wt" "gh pr merge 4242 --squash"
  local ok=1
  [[ "$(_prf_decision)" == "deny" ]] || ok=0
  [[ "$(_prf_context)" != *"delta disjoint"* ]] || ok=0
  [[ "$PRF_REASON" == *"Merge of origin/main failed"* ]] || ok=0
  _verdict "T-DJ4 delete-vs-modify overlap → sync ran → conflict deny" "$ok" \
    "decision=$(_prf_decision) ctx=$(_prf_context) reason=${PRF_REASON:0:200}"
}

# --- T-DJ5: a hidden gitlink on both sides is an overlap (REAL git) -------------
# Under a .gitmodules `ignore = all`, a plain `git diff --name-only` omits a
# gitlink change, so a branch and a main that both moved the same submodule
# pointer (plus unrelated plain files) would read DISJOINT and skip the sync.
# The disjoint reads carry --ignore-submodules=none; this case runs REAL git
# (the T-DJ stubs match text only). Mutation: drop the flag from either
# disjoint read and the "delta disjoint" skip returns -> this case RED.
t_dj5_gitlink_overlap() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  # main carries a gitlink `sub` (placeholder pointer) hidden by ignore=all.
  git -C "$tmp/root" worktree add -q --detach "$tmp/seed" main
  printf '[submodule "sub"]\n\tpath = sub\n\turl = ./nowhere\n\tignore = all\n' > "$tmp/seed/.gitmodules"
  git -C "$tmp/seed" add .gitmodules
  git -C "$tmp/seed" update-index --add --cacheinfo 160000,1111111111111111111111111111111111111111,sub
  git -C "$tmp/seed" commit -q -m "seed gitlink"
  git -C "$tmp/seed" push -q origin HEAD:main
  git -C "$tmp/root" branch -f main "$(git -C "$tmp/seed" rev-parse HEAD)"
  git -C "$tmp/root" worktree remove --force "$tmp/seed"
  _prf_wt "$tmp" feat-x
  local wt="$tmp/wt-feat-x"
  echo "pr side" > "$wt/feat-file.txt"
  git -C "$wt" add feat-file.txt
  git -C "$wt" update-index --cacheinfo 160000,2222222222222222222222222222222222222222,sub
  git -C "$wt" commit -q -m "feat: work and bump sub"
  _prf_commit "$wt" "chore: reviewed" "Reviewed-By-Soleur: soleur:review"
  git -C "$wt" push -q origin feat-x
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$wt" rev-parse HEAD)"
  # main moves the SAME pointer to the SAME value (a clean merge) plus its own file.
  git -C "$tmp/root" worktree add -q --detach "$tmp/adv" main
  echo "main moved" > "$tmp/adv/main-only.txt"
  git -C "$tmp/adv" add main-only.txt
  git -C "$tmp/adv" update-index --cacheinfo 160000,2222222222222222222222222222222222222222,sub
  git -C "$tmp/adv" commit -q -m "main: advance and bump sub"
  git -C "$tmp/adv" push -q origin HEAD:main
  git -C "$tmp/root" worktree remove --force "$tmp/adv"
  _prf_run "$tmp" "$wt" "gh pr merge 4242 --squash"
  local ok=1
  [[ "$(_prf_context)" != *"delta disjoint"* ]] || ok=0
  [[ "$PRF_REASON" != *"delta disjoint"* ]] || ok=0
  _verdict "T-DJ5 a hidden gitlink changed on both sides is an overlap, never 'delta disjoint'" "$ok" \
    "decision=$(_prf_decision) ctx=$(_prf_context) reason=${PRF_REASON:0:200}"
}

# --- T-R1: a same-repo -R/--repo/GH_* pointer resolves the PR head (#9401) -----
# Session anchored on feat-a's checkout, NOT the PR's: only a resolved head can
# reach the P-state skip; unresolved reads feat-a's empty range and denies.
t_r1_same_repo_resolves() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_github_origin "$tmp" "https://github.com/acme/widgets"
  _prf_wt "$tmp" feat-x; _prf_wt "$tmp" feat-a
  _prf_commit "$tmp/wt-feat-x" "chore: reviewed" "Reviewed-By-Soleur: soleur:review"
  git -C "$tmp/wt-feat-x" push -q origin feat-x
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$tmp/wt-feat-x" rev-parse HEAD)"
  local cmd
  for cmd in "gh pr merge -R acme/widgets 4242 --squash" \
             "gh pr merge 4242 -R acme/widgets --squash" \
             "gh pr merge --repo acme/widgets 4242 --squash" \
             "gh pr merge --repo=acme/widgets 4242 --squash" \
             "gh pr merge -Racme/widgets 4242 --squash" \
             "gh pr merge -sdR acme/widgets 4242 --squash" \
             "gh pr merge -R github.com/acme/widgets 4242 --squash" \
             "gh pr merge -R https://github.com/acme/widgets 4242 --squash" \
             "export GH_REPO=acme/widgets; gh pr merge 4242 --squash" \
             "export GH_HOST=github.com; gh pr merge -R acme/widgets 4242 --squash" \
             "gh pr merge -R ACME/Widgets 4242 --squash"; do
    : > "$tmp/stub/gh.log"
    _prf_run "$tmp" "$tmp/wt-feat-a" "$cmd"
    _assert_allowed "T-R1 [$cmd] same-repo pointer → allowed"
    local ok=1; _gh_logged "$tmp" "$PR_VIEW_ARGV_4242" || ok=0
    [[ "$(_prf_context)" == *"is not PR #4242's checkout"* ]] || ok=0
    _verdict "T-R1 [$cmd] resolver ran, P-state skip reported" "$ok" \
      "log=$(cat "$tmp/stub/gh.log") ctx=$(_prf_context)"
  done
  # scp-style origin proves the same way — the most common real-world remote
  # shape. The PR-head fetch still runs, so add a second insteadOf mapping.
  git -C "$tmp/root" remote set-url origin "git@github.com:acme/widgets"
  git -C "$tmp/root" config --add "url.$tmp/origin.git.insteadOf" "git@github.com:acme/widgets"
  : > "$tmp/stub/gh.log"
  _prf_run "$tmp" "$tmp/wt-feat-a" "gh pr merge -R acme/widgets 4242 --squash"
  _assert_allowed "T-R1 [scp-style origin] same-repo pointer → allowed"
  local ok=1; _gh_logged "$tmp" "$PR_VIEW_ARGV_4242" || ok=0
  [[ "$(_prf_context)" == *"is not PR #4242's checkout"* ]] || ok=0
  _verdict "T-R1 [scp-style origin] resolver ran, P-state skip reported" "$ok" \
    "log=$(cat "$tmp/stub/gh.log") ctx=$(_prf_context)"
}

# --- T-R2: foreign pointers under a URL origin still refuse resolution ---------
# T-PR12 proves refusal with an unparseable (local-path) origin; these prove it
# with a parseable one — the operands are foreign, so the hook must NOT resolve.
t_r2_foreign_still_legacy() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_github_origin "$tmp" "https://github.com/acme/widgets"
  _prf_wt "$tmp" feat-a
  _prf_commit "$tmp/wt-feat-a" "chore: a" "Reviewed-By-Soleur: soleur:review"
  _prf_pr "$tmp" 4242 feat-a "$(git -C "$tmp/wt-feat-a" rev-parse HEAD)"
  local cmd
  for cmd in "gh pr merge 4242 -R other/repo --squash" \
             "gh pr merge 4242 --repo other/repo --squash" \
             "gh pr merge 4242 -R https://evil.example.com/acme/widgets --squash" \
             'gh pr merge 4242 -R "acme/widgets" --squash' \
             "export GH_REPO=other/repo; gh pr merge -R acme/widgets 4242 --squash" \
             "export GH_REPO=other/repo; gh pr merge 4242 --squash" \
             "export GH_HOST=evil.example.com; gh pr merge 4242 --squash"; do
    : > "$tmp/stub/gh.log"
    _prf_run "$tmp" "$tmp/wt-feat-a" "$cmd"
    _assert_allowed "T-R2 [$cmd] foreign pointer → legacy allow"
    local ok=1
    _gh_logged_any "$tmp" "pr view" && ok=0
    [[ "$PRF_OUT" != *"deny"* ]] || ok=0
    _verdict "T-R2 [$cmd] no PR head was resolved" "$ok" "$(cat "$tmp/stub/gh.log" 2>/dev/null)"
  done
  # Ambient exported GH_HOST steers a hostless -R for the real gh — the prover
  # must judge it as an operand, so a foreign ambient host refuses resolution.
  : > "$tmp/stub/gh.log"
  GH_HOST=evil.example.com _prf_run "$tmp" "$tmp/wt-feat-a" \
    "gh pr merge -R acme/widgets 4242 --squash"
  _assert_allowed "T-R2 [ambient GH_HOST=evil.example.com] → legacy allow"
  local ok=1
  _gh_logged_any "$tmp" "pr view" && ok=0
  _verdict "T-R2 [ambient GH_HOST] no PR head was resolved" "$ok" \
    "$(cat "$tmp/stub/gh.log" 2>/dev/null)"
}

# --- T-R3: a same-repo -R denies an unreviewed PR from a reviewed cwd -----------
# Before #9401 this read feat-a's trailer (legacy range) and allowed; with the
# pointer resolving, the verdict must come from the PR's OWN unreviewed head.
t_r3_same_repo_unreviewed_denies() {
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_github_origin "$tmp" "https://github.com/acme/widgets"
  _prf_wt "$tmp" feat-a; _prf_wt "$tmp" feat-b
  _prf_commit "$tmp/wt-feat-a" "chore: a" "Reviewed-By-Soleur: soleur:review"
  _prf_commit "$tmp/wt-feat-b" "chore: b unreviewed"
  git -C "$tmp/wt-feat-b" push -q origin feat-b
  _prf_pr "$tmp" 4242 feat-b "$(git -C "$tmp/wt-feat-b" rev-parse HEAD)"
  _prf_run "$tmp" "$tmp/wt-feat-a" "gh pr merge -R acme/widgets 4242 --squash"
  assert_deny "T-R3 reviewed cwd feat-a, unreviewed -R PR feat-b → denied" \
    "$tmp/incidents" "$PRF_OUT" "$PRF_RC" "rf-never-skip-qa-review-before-merging"
  local ok=1
  [[ "$PRF_REASON" == *"PR #4242 head per GitHub"* ]] || ok=0
  _gh_logged "$tmp" "$PR_VIEW_ARGV_4242" || ok=0
  _verdict "T-R3 the deny came from the resolved PR head" "$ok" "reason=${PRF_REASON:0:300}"
}

# --- T-H1 / T-H2: `gh pr merge --help` / `-h` is not a merge (#9454 review seat) ---------------------
# A help invocation merges nothing, but the hook used to fire on it and merge origin/main into the branch
# AND push (a review seat triggered that by only checking flags). When EVERY invocation in the scan text is
# a help form (an argument token exactly `--help` or `-h`, outside quotes) the hook passes straight through:
# rc 0, no output, no sync, no push, no gh call, no incident. One real merge anywhere keeps the hook running.
# _h_run <label> <cmd> <skip|sync>: a fresh fixture whose overlapping incoming delta WOULD be synced and
# pushed (the T-Q fixture), the PR not queued; <skip> expects the clean pass-through, <sync> the sync.
_h_run() {
  local label="$1" cmd="$2" expect="$3"
  local tmp; tmp=$(mktemp -d)
  _prf_q_fixture "$tmp"
  _prf_queue "$tmp" 4242 not_queued
  local wt="$tmp/wt-feat-x" head remote ok=1
  head=$(git -C "$wt" rev-parse HEAD)
  remote=$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)
  _prf_run_e "$tmp" "$wt" "$cmd"
  if [[ "$expect" == "skip" ]]; then
    [[ "$PRF_RC" -eq 0 ]] || ok=0
    [[ -z "${PRF_OUT:-}" ]] || ok=0
    [[ "$(git -C "$wt" rev-parse HEAD)" == "$head" ]] || ok=0
    [[ "$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)" == "$remote" ]] || ok=0
    [[ ! -s "$tmp/stub/gh.log" ]] || ok=0
    [[ ! -f "$tmp/incidents/.claude/.rule-incidents.jsonl" ]] || ok=0
  else
    [[ "$PRF_RC" -eq 0 && "$(_prf_decision)" != "deny" ]] || ok=0
    [[ "$(_prf_context)" == *"merged origin/main into feat-x and pushed"* ]] || ok=0
    git -C "$tmp/origin.git" merge-base --is-ancestor "$head" refs/heads/feat-x 2>/dev/null || ok=0
    [[ "$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x)" != "$remote" ]] || ok=0
  fi
  _verdict "$label [$cmd] → $expect" "$ok" \
    "rc=$PRF_RC out=${PRF_OUT:0:200} head=$(git -C "$wt" rev-parse --short HEAD) ghlog=$(tr '\n' ';' < "$tmp/stub/gh.log" 2>/dev/null | cut -c1-120)"
  rm -rf "$tmp"
}

t_h1_help_forms_pass_through() {
  local cmd
  for cmd in "gh pr merge --help" \
             "gh pr merge -h" \
             "gh pr merge 4242 --help" \
             "gh pr merge 4242 -h" \
             "gh pr merge --squash --help" \
             "gh pr merge --help; git status" \
             "git status && gh pr merge --help" \
             "bash plugins/soleur/scripts/lib/session-state.sh with_lock merge-main 600 -- gh pr merge --help" \
             "gh pr merge --help && gh pr merge -h"; do
    _h_run "T-H1" "$cmd" skip
  done
  # No review evidence on the branch: a real merge is DENIED (T1's shape), a help form must not be.
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  local work="$tmp/work" incidents="$tmp/incidents" out rc=0
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  git -C "$work" commit -q --allow-empty -m "init"
  git -C "$work" checkout -q -b feat-no-review
  git -C "$work" commit -q --allow-empty -m "feature work"
  out=$(make_payload "$work" "gh pr merge 123 --help" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || rc=$?
  assert_no_intercept "T-H1 help form on an unreviewed branch: no review-evidence deny, no incident" "$incidents" "$out" "$rc"
}

t_h2_mixed_and_quoted_still_run() {
  local cmd
  # A real merge alongside a help form (either order, any chain operator) still runs the hook.
  for cmd in "gh pr merge --help && gh pr merge 4242 --squash" \
             "gh pr merge 4242 --squash && gh pr merge -h" \
             "gh pr merge -h; gh pr merge 4242 --squash"; do
    _h_run "T-H2 mixed" "$cmd" sync
  done
  # Quoted `--help` / `-h` (or one after a shell `#`) is text, not a help flag: the quote-strip blanks it, so the merge stands.
  for cmd in 'gh pr merge 4242 --squash --body "--help"' \
             "gh pr merge 4242 --squash --subject '-h'" \
             'gh pr merge 4242 --squash --body "see gh pr merge --help for flags"' \
             "gh pr merge 4242 --squash # --help"; do
    _h_run "T-H2 quoted" "$cmd" sync
  done
  # `--help`/`-h` as the VALUE of a value-taking flag is a subject, not a help flag: gh merges (pflag).
  for cmd in "gh pr merge 4242 --squash --subject --help" \
             "gh pr merge 4242 --squash -t -h" \
             "gh pr merge 4242 --squash --body -h" \
             "gh pr merge 4242 -st --help" \
             "gh pr merge 4242 --squash -dt -h" \
             "gh pr merge 4242 --squash > --help"; do
    _h_run "T-H2 flag-value" "$cmd" sync
  done
  # Control: a plain merge syncs, so every skip row above is not satisfied by an earlier exit.
  _h_run "T-H2 control" "gh pr merge 4242 --squash" sync
}

# --- T-D1 / T-D2: `gh pr merge --disable-auto` is not a merge (#13441 retrospective, proposal w1) --------
# Disarming auto-merge is the safety step review-evidence-comment.md requires BEFORE pushing a CI fix, so it
# must pass even with a dirty tree or an unreviewed branch. The RAW command passes only when EVERY segment is a
# disarm whose sole flag is `--disable-auto` (plus `-R/--repo <owner/repo>`), with no quote, `$`, backtick,
# backslash or control byte anywhere. Any other segment (a merge flag, a second real merge, even `git status`)
# keeps the hook running.
t_d1_disarm_passes_through() {
  local cmd
  for cmd in "gh pr merge 4242 --disable-auto" \
             "gh pr merge --disable-auto" \
             "gh pr merge --disable-auto 4242 -R jikig-ai/soleur" \
             "gh pr merge https://github.com/jikig-ai/soleur/pull/4242 --disable-auto" \
             "gh pr merge 4242 --disable-auto 2>&1" \
             "GH_REPO=jikig-ai/soleur gh pr merge 4242 --disable-auto" \
             "gh pr merge 4242 --disable-auto; gh pr merge 4243 --disable-auto" \
             "gh pr merge 4242 --disable-auto
gh pr merge 4243 --disable-auto"; do
    _h_run "T-D1" "$cmd" skip
  done
  # Unreviewed branch with an uncommitted file: a disarm must reach neither the review-evidence deny nor the
  # uncommitted-changes deny.
  local tmp; tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  local work="$tmp/work" incidents="$tmp/incidents" out rc=0
  mkdir -p "$work" "$incidents"
  init_git_repo "$work"
  git -C "$work" commit -q --allow-empty -m "init"
  git -C "$work" checkout -q -b feat-no-review
  printf 'v1\n' > "$work/ci-fix.txt"
  git -C "$work" add ci-fix.txt
  git -C "$work" commit -q -m "feature work"
  # Tracked AND modified: the uncommitted-changes check reads `git diff HEAD`, which ignores untracked files.
  printf 'wip\n' > "$work/ci-fix.txt"
  out=$(make_payload "$work" "gh pr merge 123 --disable-auto" | INCIDENTS_REPO_ROOT="$incidents" "$HOOK" 2>/dev/null) || rc=$?
  assert_no_intercept "T-D1 disarm on an unreviewed, dirty branch: no deny, no incident" "$incidents" "$out" "$rc"
  # REVIEWED branch, tracked file dirty (T2's fixture): the review-evidence deny cannot mask the
  # uncommitted-changes deny here, so this row alone pins that the pass-through precedes it.
  local work2="$tmp/work2" inc2="$tmp/inc2" out2 rc2=0
  mkdir -p "$work2" "$inc2"
  init_git_repo "$work2"
  echo "initial" > "$work2/file.txt"
  git -C "$work2" add file.txt
  git -C "$work2" commit -q -m "init"
  attach_origin "$work2" "$tmp/origin2.git"
  git -C "$work2" checkout -q -b feat-dirty
  seed_review_evidence "$work2"
  echo "dirty" > "$work2/file.txt"
  out2=$(make_payload "$work2" "gh pr merge 124 --disable-auto" | INCIDENTS_REPO_ROOT="$inc2" "$HOOK" 2>/dev/null) || rc2=$?
  assert_no_intercept "T-D1 disarm on a reviewed branch with a dirty tracked file: no uncommitted-changes deny" "$inc2" "$out2" "$rc2"
}

t_d2_disarm_lookalikes_still_run() {
  local cmd
  for cmd in "gh pr merge 4242 --subject --disable-auto" \
             "gh pr merge 4242 --disable-auto --squash" \
             "gh pr merge 4242 -s --disable-auto" \
             "gh pr merge 4242 --disable-auto --admin" \
             "gh pr merge 4242 --disable-auto && gh pr merge 4242 --squash" \
             "gh pr merge 4242 --squash # --disable-auto" \
             "gh pr merge 4242 '--squash' '--subject' --disable-auto" \
             'gh pr merge 4242 --disable-auto "$(gh pr merge 4243 --squash)"' \
             'gh pr merge 4242 --squash --body "--disable-auto"' \
             "gh pr merge 4242 --disable-auto \\
  --squash" \
             "gh pr merge 4242 --disable-auto & gh pr merge 4242 --squash" \
             "gh pr merge 4242 --disable-auto | gh pr merge 4242 --squash" \
             "gh pr merge 4242 --disable-auto; (gh pr merge 4242 --squash)" \
             "gh pr merge 4242 --disable-auto; { gh pr merge 4242 --squash; }" \
             "gh pr merge 4242 --disable-auto; if true; then gh pr merge 4242 --squash; fi" \
             "gh pr merge 4242 --disable-auto; echo 4242 | xargs gh pr merge --squash" \
             "gh pr merge 4242 --disable-auto; bash -c 'gh pr merge 4242 --squash'" \
             "gh pr merge 4242 --disable-auto; eval gh pr merge 4242 --squash" \
             "gh pr merge 4242 --disable-auto; ! gh pr merge 4242 --squash" \
             "gh pr merge 4242 --disable-auto; gh api -X PUT repos/jikig-ai/soleur/pulls/4242/merge" \
             "xargs gh pr merge 4242 --disable-auto < args.txt" \
             "gh pr merge 4242 --disable-auto; git status" \
             "bash plugins/soleur/scripts/lib/session-state.sh with_lock merge-main 600 -- gh pr merge 4242 --disable-auto"; do
    _h_run "T-D2" "$cmd" sync
  done
  # The helper itself, for shapes the hook's own detector never reaches (a merge
  # inside an assignment's `$(...)` is not at a boundary, so the hook skips before
  # asking the helper). Positive control first: a helper that always said "no"
  # would pass every escape row.
  local lib="$SCRIPT_DIR/lib/incidents.sh" rc
  for cmd in "gh pr merge 4242 --disable-auto" \
             'X=$(gh pr merge 4242 --squash) gh pr merge 4242 --disable-auto' \
             "gh pr merge 4242 --disable-auto & gh pr merge 4242 --squash" \
             "gh pr merge 4242 --disable-auto; gh api -X PUT repos/jikig-ai/soleur/pulls/4242/merge" \
             "gh pr merge 4242 '--squash' '--subject' --disable-auto" \
             "gh pr merge 4242 --disable-auto'=false' \"--squash\"" \
             'gh pr merge 4242 "--auto" "-t" --disable-auto' \
             'gh pr merge 4242 --disable-auto -R a&gh${IFS}pr${IFS}merge${IFS}4242${IFS}--squash' \
             'gh pr merge 4242 --disable-auto -R $(gh${IFS}pr${IFS}merge${IFS}4242${IFS}--squash)' \
             'gh pr merge 4242 --disable-auto -R {o,gh${IFS}pr${IFS}merge${IFS}4242${IFS}--squash}' \
             'gh pr merge 4242 --disable-auto --repo x|bash' \
             $'gh pr merge 4242 --disable-auto\f# ; gh pr merge 4242 --squash' \
             $'gh pr merge 4242 --disable-auto\r# ; gh pr merge 4242 --squash' \
             $'gh pr merge 4242 --disable-auto # note \\\ngh pr merge 4242 --squash' \
             $'gh pr merge 4242 --disable-auto -R x\\\\\n./merge.sh' \
             "gh pr merge 4242 --disable-auto \"<<\"\"gh\"
command gh pr merge 4242 --squash
gh pr merge 4242 --disable-auto" \
             "PATH=./bin:/usr/bin gh pr merge 4242 --disable-auto" \
             "gh pr merge 4242 --disable-auto >.git/hooks/pre-push" \
             'gh pr merge 4242 --disable-auto "$(gh pr merge 4243 --squash)"' \
             'gh pr merge 4242 --disable-auto "`gh pr merge 4243 --squash`"' \
             'gh pr merge 4242 --disable-auto "--squash"' \
             $'gh pr merge 4242 --disable-auto\ngh pr merge 4242 --squash' \
             "gh pr merge 4242 --disable-auto & sh m.sh" \
             "gh pr merge 4242 --disable-auto -R o/r & sh m.sh" \
             "xargs gh pr merge 4242 --disable-auto" \
             "LANG=C gh pr merge 4242 --disable-auto" \
             "GH_REPO=o/r&sh gh pr merge 4242 --disable-auto" \
             "gh pr merge 4242 --disable-auto 2>&1 >/dev/null"; do
    rc=0
    bash -c 'source "$1" 2>/dev/null; merge_disarm_only "$2"' _ "$lib" "$cmd" || rc=$?
    if [[ "$cmd" == "gh pr merge 4242 --disable-auto" || "$cmd" == "gh pr merge 4242 --disable-auto 2>&1 >/dev/null" ]]; then
      _verdict "T-D2 helper accepts the bare disarm [$cmd]" "$([[ $rc -eq 0 ]] && echo 1 || echo 0)" "rc=$rc"
    else
      _verdict "T-D2 helper refuses a piggybacked merge [$cmd]" "$([[ $rc -eq 1 ]] && echo 1 || echo 0)" "rc=$rc"
    fi
  done
  # Linear time: a ~1 MB command must be judged well inside a hook timeout (a hook that times out does not
  # block the tool). A quadratic `${raw//[[:space:]]/}` precheck took 10 s on 80 KB of spaces.
  rc=0
  timeout 10 bash -c 'source "$1" 2>/dev/null; merge_disarm_only "gh pr merge 4242 --squash #$(printf "%1000000s" "")"' \
    _ "$lib" || rc=$?
  _verdict "T-D2 helper judges a 1 MB command inside 10 s (refused)" "$([[ $rc -eq 1 ]] && echo 1 || echo 0)" "rc=$rc (124 = timed out)"
}

# --- T-D3: a refused command carrying `--disable-auto` names the bare disarm (r13707 proposal P1) ---------
# An agent whose disarm was refused (piped into grep, chained, `$PR`) read "Commit before merging" as "a
# disarm needs a clean tree", committed, and pushed with auto-merge still armed. The deny now ends with the
# sentence from lib/incidents.sh merge_disarm_hint (one source, so this suite pins the WHOLE sentence). The
# T-D1 work2 shape: reviewed branch + dirty tracked file, so the review-evidence deny cannot mask this one.
# Rows: (a) a piped disarm -> deny + sentence; (b) `--squash --auto` -> deny, no sentence (a hint keyed on
# `-auto` would fire here); (c') `$PR` disarm -> deny + sentence (merge_disarm_only refuses any `$`).
# The bare disarm staying allowed is T-D1's work2 row.
T_D3_HINT=' A disarm passes this gate only as a command of its own: `gh pr merge <N> --disable-auto` with a literal PR number (no `$`), optionally `-R owner/repo`, `>/dev/null`, `2>&1`. No pipe, no quotes, no other command on the line. Run that alone first; do not commit or push to get past this.'
t_d3_disarm_hint() {
  local cmd want tmp work inc out rc reason
  # shellcheck disable=SC2016  # rows are literal command text, never expanded here
  for cmd in "gh pr merge 7 --disable-auto 2>&1 | grep -v x" \
             "gh pr merge 7 --squash --auto" \
             'gh pr merge $PR --disable-auto'; do
    want=1; [[ "$cmd" == *"--squash --auto" ]] && want=0
    tmp=$(mktemp -d); work="$tmp/work"; inc="$tmp/inc"; rc=0
    mkdir -p "$work" "$inc"
    init_git_repo "$work"
    echo "initial" > "$work/file.txt"
    git -C "$work" add file.txt
    git -C "$work" commit -q -m "init"
    attach_origin "$work" "$tmp/origin.git"
    git -C "$work" checkout -q -b feat-dirty
    seed_review_evidence "$work"
    echo "dirty" > "$work/file.txt"
    out=$(make_payload "$work" "$cmd" | INCIDENTS_REPO_ROOT="$inc" "$HOOK" 2>/dev/null) || rc=$?
    assert_deny "T-D3 refused on a dirty tree [$cmd]" "$inc" "$out" "$rc" "hr-when-a-command-exits-non-zero-or-prints"
    reason=$(jq -r '.hookSpecificOutput.permissionDecisionReason // ""' <<<"$out" 2>/dev/null || true)
    if [[ "$want" == 1 ]]; then
      _verdict "T-D3 reason is the uncommitted deny + the full disarm sentence [$cmd]" \
        "$([[ "$reason" == "BLOCKED: Uncommitted changes detected. Commit before merging.${T_D3_HINT}" ]] && echo 1 || echo 0)" \
        "reason=$reason"
    else
      _verdict "T-D3 reason carries no disarm sentence [$cmd]" \
        "$([[ "$reason" == *"Uncommitted changes detected"* && "$reason" != *"as a command of its own"* ]] && echo 1 || echo 0)" \
        "reason=$reason"
    fi
    rm -rf "$tmp"
  done
}

# --- T-D4: the review-evidence deny carries the disarm sentence too (F4) ------------------------------
# T-D3 seeds review evidence so the review deny cannot mask the uncommitted one; that left the review deny
# itself (the deny an unreviewed branch hits FIRST) telling a refused piped disarm "then git push" with no
# hint. Unreviewed + dirty tracked file + piped disarm -> review-evidence deny whose reason ends with the
# whole sentence. Control: the same fixture with `--squash` (no `--disable-auto`) carries no sentence.
t_d4_review_deny_disarm_hint() {
  local cmd tmp work inc out rc reason
  for cmd in "gh pr merge 7 --disable-auto 2>&1 | grep -v x" \
             "gh pr merge 7 --squash 2>&1 | grep -v x"; do
    tmp=$(mktemp -d); work="$tmp/work"; inc="$tmp/inc"; rc=0
    mkdir -p "$work" "$inc"
    init_git_repo "$work"
    echo "initial" > "$work/file.txt"
    git -C "$work" add file.txt
    git -C "$work" commit -q -m "init"
    attach_origin "$work" "$tmp/origin.git"
    git -C "$work" checkout -q -b feat-no-review
    git -C "$work" commit -q --allow-empty -m "feature work"
    echo "dirty" > "$work/file.txt"
    out=$(make_payload "$work" "$cmd" | INCIDENTS_REPO_ROOT="$inc" "$HOOK" 2>/dev/null) || rc=$?
    assert_deny "T-D4 unreviewed dirty branch refused at the review gate [$cmd]" "$inc" "$out" "$rc" \
      "rf-never-skip-qa-review-before-merging"
    reason=$(jq -r '.hookSpecificOutput.permissionDecisionReason // ""' <<<"$out" 2>/dev/null || true)
    if [[ "$cmd" == *"--disable-auto"* ]]; then
      _verdict "T-D4 review deny ends with the full disarm sentence [$cmd]" \
        "$([[ "$reason" == "BLOCKED: No review evidence for commits in "* && "$reason" == *"${T_D3_HINT}" ]] && echo 1 || echo 0)" \
        "reason=$reason"
    else
      _verdict "T-D4 review deny carries no disarm sentence without --disable-auto [$cmd]" \
        "$([[ "$reason" == "BLOCKED: No review evidence for commits in "* && "$reason" != *"as a command of its own"* ]] && echo 1 || echo 0)" \
        "reason=$reason"
    fi
    rm -rf "$tmp"
  done
}

# --- T-D5: every deny in the hook is built by _deny_json, the one site that appends the hint (F4) ---------
# The hint is a property of the deny ASSEMBLY, not of each call site: a deny built anywhere else can drop it.
# On the comment-stripped hook source: exactly one `permissionDecisionReason` and one `permissionDecision:`
# key, both inside the `_deny_json() {` body, which also calls merge_disarm_hint; every deny site is a
# `_deny_json '…'` call (5 today: review evidence, uncommitted, merge failed, push failed, session hold).
t_d5_every_deny_uses_helper() {
  local src body_start body_end n_reason reason_ln n_dec dec_ln n_calls n_hint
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
  _verdict "T-D5 one _deny_json helper exists" "$([[ -n "$body_start" && -n "$body_end" ]] && echo 1 || echo 0)" \
    "start=$body_start end=$body_end"
  _verdict "T-D5 exactly one permissionDecisionReason, inside _deny_json" \
    "$([[ "$n_reason" == 1 && -n "$body_start" && "$reason_ln" -gt "$body_start" && "$reason_ln" -lt "$body_end" ]] && echo 1 || echo 0)" \
    "count=$n_reason line=$reason_ln body=$body_start-$body_end"
  _verdict "T-D5 exactly one permissionDecision key, inside _deny_json" \
    "$([[ "$n_dec" == 1 && -n "$body_start" && "$dec_ln" -gt "$body_start" && "$dec_ln" -lt "$body_end" ]] && echo 1 || echo 0)" \
    "count=$n_dec line=$dec_ln"
  _verdict "T-D5 _deny_json appends merge_disarm_hint \"\$CMD\"" "$([[ "$n_hint" == 1 ]] && echo 1 || echo 0)" "count=$n_hint"
  _verdict "T-D5 five deny sites call _deny_json" "$([[ "$n_calls" == 5 ]] && echo 1 || echo 0)" "calls=$n_calls"
}

# =============================================================================
# T-SH: session-hold gate (#13602 plan items 10/11, Guard 2). A record written by the real
# `session-state.sh record_hold` under the fixture's git common dir; transcripts are synthesized
# JSONL in the measured record shapes (typed prompt: type=user, origin.kind=human, isSidechain=false).
# The deny rows assert the `session hold: ` prefix plus the row's CAUSE, so a deny from any other gate, or
# from a different hold cause, fails them (#13709 review: one shared text let a mutation of one cause pass).
# =============================================================================
SS_CLI="$SCRIPT_DIR/../../plugins/soleur/scripts/lib/session-state.sh"
SH_PFX="session hold: "
SH_GO_CMD="gh pr merge 4242 --squash"

# _sh_rec <type-json-fields> <content-json> — one transcript line.
_sh_rec() { jq -nc --argjson f "$1" --argjson c "$2" '{type: "user"} + $f + {message: {role: "user", content: $c}}'; }
_sh_human() { _sh_rec '{"origin":{"kind":"human"},"isSidechain":false}' "$(jq -nc --arg t "$1" '$t')"; }
# _sh_queued <text> [origin-kind=human] — a message typed MID-TURN (attachment queued_command, commandMode prompt).
_sh_queued() { jq -nc --arg t "$1" --arg k "${2:-human}" \
  '{type: "attachment", isSidechain: false, attachment: {type: "queued_command", commandMode: "prompt", origin: {kind: $k}, prompt: $t}}'; }

# _sh_fixture <tmp> [branch=feat-x] [hold-branch=<branch>] — root + reviewed worktree pushed as PR 4242, and a
# hold recorded for <hold-branch> ("-" = no record) through the real CLI, from inside the worktree.
_sh_fixture() {
  local tmp="$1" br="${2:-feat-x}" hb="${3:-${2:-feat-x}}"
  _prf_setup "$tmp"
  _prf_wt "$tmp" "$br"
  local wt="$tmp/wt-$br"
  _prf_commit "$wt" "chore: checkpoint" "Reviewed-By-Soleur: soleur:review"
  git -C "$wt" push -q origin "$br"
  _prf_pr "$tmp" 4242 "$br" "$(git -C "$wt" rev-parse HEAD)"
  if [[ "$hb" != "-" ]]; then
    (cd "$wt" && env -u SOLEUR_SESSION_STATE_ROOT bash "$SS_CLI" record_hold "$hb" "Operator-authorizes: $SH_GO_CMD") >/dev/null
  fi
  : > "$tmp/transcript.jsonl"
}

# _sh_run <tmp> <session-cwd> <command> [transcript-path; "-" = omit the field] — sets PRF_OUT/PRF_RC/PRF_REASON.
_sh_run() {
  local tmp="$1" cwd="$2" cmd="$3" tp="${4:-$1/transcript.jsonl}" payload
  if [[ "$tp" == "-" ]]; then
    payload=$(make_payload "$cwd" "$cmd")
  else
    payload=$(jq -nc --arg c "$cwd" --arg x "$cmd" --arg t "$tp" --arg n "${SH_TOOL:-Bash}" \
      '{tool_name: $n, tool_input: {command: $x}, cwd: $c, transcript_path: $t}')
  fi
  PRF_RC=0
  PRF_OUT=$(printf '%s' "$payload" | env -u SOLEUR_SESSION_STATE_ROOT -u CLAUDECODE PATH="$tmp/stub:$PATH" \
    INCIDENTS_REPO_ROOT="$tmp/incidents" "$HOOK" 2>"$tmp/hook.err") || PRF_RC=$?
  PRF_REASON=$(jq -r '.hookSpecificOutput.permissionDecisionReason // ""' <<<"${PRF_OUT:-}" 2>/dev/null || true)
}

# _sh_held <label> <tmp> [cause] — refused by the session hold: deny, the prefix, the cause (default: no go), one incident row.
# The default cause is the RESOLVED arm, so a row that passes only through the unresolved arm fails (T5). Cause
# EITHER accepts the resolved or the unresolved arm (a row whose head resolution is not what it tests).
_sh_held() {
  local ok=1 cause="${3:-this command merges or readies a held PR}"
  if [[ "$cause" == EITHER ]]; then
    [[ "$PRF_REASON" == *"this command merges or readies a held PR"* || "$PRF_REASON" == *"cannot be resolved"* ]] || ok=0
    cause=""
  fi
  [[ "$PRF_RC" -eq 0 && "$(_prf_decision)" == "deny" && "$PRF_REASON" == "$SH_PFX"* && "$PRF_REASON" == *"$cause"* ]] || ok=0
  [[ "$(wc -l < "$2/incidents/.claude/.rule-incidents.jsonl" 2>/dev/null | tr -d ' ')" == "1" ]] || ok=0
  _verdict "$1" "$ok" "rc=$PRF_RC decision=$(_prf_decision) reason=${PRF_REASON:0:200}"
}
# _sh_passes <label> — not refused by the hold, and the rest of the hook allowed it.
_sh_passes() {
  local ok=1
  [[ "$PRF_REASON" != "$SH_PFX"* ]] || ok=0
  [[ "$PRF_RC" -eq 0 && "$(_prf_decision)" != "deny" ]] || ok=0
  _verdict "$1" "$ok" "rc=$PRF_RC decision=$(_prf_decision) reason=${PRF_REASON:0:200}"
}

t_sh1_hold_no_go() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_human "looks good, carry on" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && $SH_GO_CMD"
  _sh_held "T-SH1 hold + no go -> refused" "$tmp"
  # The refusal itself (what the agent sees in a live session) names the record, the branch, the exact
  # command to show the owner, and the go grammar (#13709 agent-native P1).
  local ok=1
  grep -qF "soleur-session-state/holds/feat-x.hold" <<<"$PRF_REASON" || ok=0
  grep -qF "Held branch(es): feat-x" <<<"$PRF_REASON" || ok=0
  grep -qF "cd $tmp/wt-feat-x && $SH_GO_CMD" <<<"$PRF_REASON" || ok=0
  grep -qF 'starts with `go`' <<<"$PRF_REASON" || ok=0
  grep -qF 'not a go holding only this exact command' <<<"$PRF_REASON" || ok=0
  _verdict "T-SH1 the refusal names the record, the branch, the exact command and the go grammar" "$ok" "reason=${PRF_REASON:0:400}"
  # The read_hold / clear_hold hints carry the CLI's absolute path: they work from any directory.
  local ss; ss="$(cd "$SCRIPT_DIR/../../plugins/soleur/scripts/lib" && pwd -P)/session-state.sh"; ok=1
  grep -qF "(inspect: bash $ss read_hold <branch>)" <<<"$PRF_REASON" || ok=0
  grep -qF "is lifted by: bash $ss clear_hold <branch>." <<<"$PRF_REASON" || ok=0
  _verdict "T-SH1 the read_hold and clear_hold hints use the absolute CLI path" "$ok" "ss=$ss reason=${PRF_REASON:0:600}"
  # N9/W4: the command is shown whole in a fenced block, pinned to the PR head, and the turn ends on the Paused line.
  local oid; oid=$(git -C "$tmp/wt-feat-x" rev-parse HEAD); ok=1
  grep -qF "cd $tmp/wt-feat-x && $SH_GO_CMD --match-head-commit $oid" <<<"$PRF_REASON" || ok=0
  grep -qxF '```' <<<"$PRF_REASON" || ok=0
  grep -qF "Paused: session hold, waiting for your go on \`cd $tmp/wt-feat-x && $SH_GO_CMD --match-head-commit $oid\`." <<<"$PRF_REASON" || ok=0
  _verdict "T-SH1 the refusal fences the command with --match-head-commit <headRefOid> and gives the Paused line (N9, W4)" "$ok" "reason=${PRF_REASON:0:600}"
}
t_sh2_go_other_pr() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  # shellcheck disable=SC2016  # literal backticks: the owner's go quotes the command
  _sh_human 'go `gh pr merge 4243 --squash`' > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && $SH_GO_CMD"
  _sh_held "T-SH2 hold + go naming a different PR -> refused" "$tmp"
}
t_sh3_go_other_flags() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  # shellcheck disable=SC2016  # literal backticks: the owner's go quotes the command
  _sh_human 'go `gh pr merge 4242 --merge`' > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && $SH_GO_CMD"
  _sh_held "T-SH3 hold + go naming different flags -> refused" "$tmp"
}
t_sh4_exact_go_allows() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  { _sh_human "not yet"; _sh_human "go \`cd $tmp/wt-feat-x && $SH_GO_CMD\`"; } > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && $SH_GO_CMD"
  _sh_passes "T-SH4 hold + a go naming the whole command exactly -> falls through to the other gates (allowed)"
  # The same go does not cover the bare invocation inside it: the compare is the whole command (R1).
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD"
  _sh_held "T-SH4 the go names 'cd … && cmd', the command is the bare cmd -> refused" "$tmp"
}
t_sh5_go_only_in_non_human_records() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  # The go names the exact command run, so only the record's shape can refuse it (each clause is tested).
  local go; go=$(jq -nc --arg t "go \`cd $tmp/wt-feat-x && $SH_GO_CMD\`" '$t')
  local shape name
  while IFS='|' read -r name shape; do
    { _sh_human "hold on"; _sh_rec "$shape" "$go"; } > "$tmp/transcript.jsonl"
    rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
    _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && $SH_GO_CMD"
    _sh_held "T-SH5 hold + the go only in a $name record -> refused" "$tmp"
  done <<'SHAPES'
isMeta|{"origin":{"kind":"human"},"isMeta":true,"isSidechain":false}
compaction-summary|{"origin":{"kind":"human"},"isCompactSummary":true,"isSidechain":false}
task-notification|{"origin":{"kind":"task-notification","producer":"session-task"},"isSidechain":false}
subagent-brief|{"origin":null,"isSidechain":true}
peer-handback|{"origin":{"kind":"peer","handback":true},"isMeta":true,"isSidechain":false}
SHAPES
}
t_sh6_transcript_unreadable() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && $SH_GO_CMD" -
  _sh_held "T-SH6 hold + no transcript_path -> refused" "$tmp" "no readable transcript_path"
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && $SH_GO_CMD" "$tmp/missing.jsonl"
  _sh_held "T-SH6 hold + a missing transcript file -> refused" "$tmp" "no readable transcript_path"
}
t_sh7_sidechain_human_go() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  { _sh_human "hold on"
    _sh_rec '{"origin":{"kind":"human"},"isSidechain":true}' "$(jq -nc --arg t "go \`$SH_GO_CMD\`" '$t')"; } > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && $SH_GO_CMD"
  _sh_held "T-SH7 hold + the exact go in an isSidechain human-shaped record -> refused" "$tmp"
}
t_sh8_older_go_then_newer_message() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  { _sh_human "go \`$SH_GO_CMD\`"; _sh_human "wait, one more thing first"; } > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && $SH_GO_CMD"
  _sh_held "T-SH8 hold + an older go then a newer message without it -> refused" "$tmp"
}
t_sh9_slash_record_on_dash_branch() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp" a-b "a/b"
  local ok=1; [[ -f "$tmp/root/.git/soleur-session-state/holds/a-b.hold" ]] || ok=0
  _verdict "T-SH9 precondition: the a/b record shares the a-b file name" "$ok" "$(ls "$tmp/root/.git/soleur-session-state/holds" 2>&1)"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-a-b && $SH_GO_CMD"
  _sh_passes "T-SH9 a hold recorded for a/b does not apply to branch a-b"
}
t_sh10_chained_second_invocation() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _prf_wt "$tmp" feat-o
  _prf_pr "$tmp" 4241 feat-o "$(git -C "$tmp/wt-feat-o" rev-parse HEAD)"
  # shellcheck disable=SC2016  # literal backticks: the owner's go quotes the command
  _sh_human 'go `gh pr merge 4241 --squash`' > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "gh pr merge 4241 --squash && $SH_GO_CMD"
  _sh_held "T-SH10 chained merge, the go names only the first (unheld) one -> refused" "$tmp"
}
t_sh11_near_miss_number() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _prf_pr "$tmp" 1370 feat-x "$(git -C "$tmp/wt-feat-x" rev-parse HEAD)"
  # shellcheck disable=SC2016  # literal backticks: the owner's go quotes the command
  _sh_human 'go `gh pr merge 13`' > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && gh pr merge 1370 --squash"
  _sh_held "T-SH11 go names gh pr merge 13, command merges 1370 -> refused" "$tmp"
}
t_sh12_prefix_of_the_go() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _prf_pr "$tmp" 137 feat-x "$(git -C "$tmp/wt-feat-x" rev-parse HEAD)"
  # shellcheck disable=SC2016  # literal backticks: the owner's go quotes the command
  _sh_human 'go `gh pr merge 1370 --squash --auto --match-head-commit abc123`' > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && gh pr merge 137"
  _sh_held "T-SH12 command is a prefix of the go (gh pr merge 137) -> refused" "$tmp"
}
t_sh13_subset_of_flags() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _prf_pr "$tmp" 1370 feat-x "$(git -C "$tmp/wt-feat-x" rev-parse HEAD)"
  # shellcheck disable=SC2016  # literal backticks: the owner's go quotes the command
  _sh_human 'go `gh pr merge 1370 --squash --auto --match-head-commit abc123`' > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && gh pr merge 1370 --squash"
  _sh_held "T-SH13 command drops flags the go named -> refused" "$tmp"
}
t_sh14_redirection_normalized() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_human "go \`$SH_GO_CMD\`" > "$tmp/transcript.jsonl"
  # #13709 code-quality P1: the old normalizer dropped the token after `2>&1`, so this ran --admin on a --squash go.
  _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD 2>&1 --admin"
  _sh_held "T-SH14 go for --squash, command adds 2>&1 --admin -> refused (exact compare)" "$tmp"
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD 2>&1"
  _sh_held "T-SH14 go for the bare command, command adds 2>&1 -> refused (exact compare)" "$tmp"
}
t_sh15_session_on_main() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  git -C "$tmp/root" checkout -q main
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD"
  _sh_held "T-SH15 session on main merging a held PR head -> refused" "$tmp"
}
t_sh16_head_unresolvable() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  printf 'fail\n' > "$tmp/stub/mode"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD"
  _sh_held "T-SH16 a hold exists and gh pr view fails for the head -> refused" "$tmp" "cannot be resolved"
}
t_sh17_rest_merge_spelling() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "gh pr merge 4242 --disable-auto; gh api -X PUT repos/o/r/pulls/4242/merge"
  _sh_held "T-SH17 disarm chained with gh api -X PUT .../pulls/4242/merge -> refused" "$tmp"
  # The disarm hint rides the hold refusal, BEFORE the closing Paused sentence, which stays last.
  local ok=1 hint='A disarm passes this gate only as a command of its own'
  [[ "$PRF_REASON" == *"$hint"*"Then end your turn with exactly: Paused: session hold"* ]] || ok=0
  [[ "$PRF_REASON" == *'Paused: session hold, waiting for your go on the fenced command above.' \
    || "$PRF_REASON" == *'Paused: session hold, waiting for your go on `'*'`.' ]] || ok=0
  _verdict "T-SH17 a held --disable-auto command gets the disarm hint before the closing Paused sentence" "$ok" \
    "reason=${PRF_REASON: -300}"
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  _sh_run "$tmp" "$tmp/root" "gh api -X PUT repos/o/r/pulls/4242/merge -f merge_method=squash"
  _sh_held "T-SH17 a bare gh api -X PUT .../pulls/4242/merge -> refused" "$tmp"
  ok=1; [[ "$PRF_REASON" != *"$hint"* ]] || ok=0
  _verdict "T-SH17 a held command without --disable-auto gets no disarm hint" "$ok" "reason=${PRF_REASON: -200}"
}
t_sh18_text_block_content() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_rec '{"origin":{"kind":"human"},"isSidechain":false}' \
    "$(jq -nc --arg t "go \`cd $tmp/wt-feat-x && $SH_GO_CMD\`" '[{type: "text", text: $t}]')" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && $SH_GO_CMD"
  _sh_passes "T-SH18 hold + exact go as a list of text blocks -> allowed"
}
t_sh19_no_hold_unchanged() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp" feat-x -
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && $SH_GO_CMD" -
  _sh_passes "T-SH19 no record, no transcript -> allowed as before"
  _sh_run "$tmp" "$tmp/root" "gh api -X PUT repos/o/r/pulls/4242/merge" -
  local ok=1; [[ "$PRF_RC" -eq 0 && -z "$PRF_OUT" ]] || ok=0
  _verdict "T-SH19 no record: a bare REST merge is not intercepted" "$ok" "rc=$PRF_RC out=${PRF_OUT:0:200}"
}
t_sh20_disarm_and_help_pass() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  local c ok
  for c in "gh pr merge 4242 --disable-auto" "gh pr merge --help"; do
    _sh_run "$tmp" "$tmp/root" "$c" -
    ok=1; [[ "$PRF_RC" -eq 0 && -z "$PRF_OUT" ]] || ok=0
    _verdict "T-SH20 hold present: '$c' passes through" "$ok" "rc=$PRF_RC out=${PRF_OUT:0:200}"
  done
}
t_sh21_targetless_merge_uses_cwd_branch() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/wt-feat-x" "gh pr merge --squash"
  _sh_held "T-SH21 target-less gh pr merge in the held branch's checkout -> refused" "$tmp"
}
t_sh23_slash_branch_held() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp" feat/sl
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat/sl && $SH_GO_CMD"
  _sh_held "T-SH23 a hold on a slash branch (feat/sl, file feat-sl.hold) -> refused" "$tmp"
}
t_sh22_noncanonical_go_text() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_human $'\n  Go:   `'"$SH_GO_CMD"$'`  ' > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "  $SH_GO_CMD "
  _sh_passes "T-SH22 Go: with leading space and blanks around the span, the command trimmed at both ends -> allowed"
  _sh_human $'go `gh pr merge   4242  --squash`' > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD"
  _sh_held "T-SH22 inner whitespace differs from the go -> refused (no normalization)" "$tmp"
}
t_sh24_bypass_spellings_fail_closed() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  # Every spelling the #13709 panel measured passing the old anchored detector. Literal on purpose: `$N`,
  # backslashes and quotes are part of what is being tested.
  local -a spells=(
    'timeout 60 gh pr merge 4242 --squash'
    '(gh pr merge 4242 --squash)'
    '{ gh pr merge 4242 --squash; }'
    'if true; then gh pr merge 4242 --squash; fi'
    'for i in 1; do gh pr merge 4242 --admin; done'
    'x=$(gh pr merge 4242 --squash)'
    'if err=$(gh pr merge 4242 --squash --admin --match-head-commit "$SHA" 2>&1); then :; fi'
    'echo y | gh pr merge 4242 --squash'
    'true & gh pr merge 4242 --squash'
    'bash -c "gh pr merge 4242 --squash"'
    'eval "gh pr merge 4242 --squash"'
    '\gh pr merge 4242 --squash'
    '/usr/bin/gh pr merge 4242 --squash'
    '"gh" pr merge 4242 --squash'
    'gh pr m\erge 4242 --squash'
    'gh -R o/r pr merge 4242 --squash'
    'gh --repo=o/r pr merge 4242 --squash'
    'gh api -X "PUT" repos/o/r/pulls/4242/merge'
    'timeout 30 gh api -X PUT repos/o/r/pulls/4242/merge'
    'curl -X PUT https://api.github.com/repos/o/r/pulls/4242/merge'
    'gh pr merge 4242 --help && gh api -X PUT repos/o/r/pulls/4242/merge'
    'gh pr ready 4242'
  )
  local c
  for c in "${spells[@]}"; do
    rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
    _sh_run "$tmp" "$tmp/root" "$c"
    _sh_held "T-SH24 held PR, no go: '$c' -> refused" "$tmp"
  done
  # Forms whose head cannot be resolved: refused while any hold exists, with the unresolved cause.
  local -a unres=(
    'gh api -X PUT repos/o/r/pulls/$N/merge'
    'gh api graphql -f query=mutation{mergePullRequest(input:{pullRequestId:"X"}){clientMutationId}}'
    'gh api graphql -f query=mutation{enablePullRequestAutoMerge(input:{pullRequestId:"X"}){clientMutationId}}'
    'gh pr merge "$PR" --squash'
  )
  for c in "${unres[@]}"; do
    rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
    _sh_run "$tmp" "$tmp/root" "$c"
    _sh_held "T-SH24 unresolvable head while a hold exists: '$c' -> refused" "$tmp" "cannot be resolved"
  done
  # A target-less merge after a branch switch is resolved at RUN time, not hook time: unresolvable.
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  _sh_run "$tmp" "$tmp/root" "git switch feat-x && gh pr merge --squash"
  _sh_held "T-SH24 'git switch feat-x && gh pr merge --squash' from another checkout -> refused" "$tmp" "cannot be resolved"
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  _sh_run "$tmp" "$tmp/root" "cd $tmp/wt-feat-x && gh pr merge --squash"
  _sh_held "T-SH24 'cd <held-wt> && gh pr merge --squash' from another checkout -> refused (the cd target's branch)" "$tmp"
}
t_sh25_mid_turn_messages() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  # (a) a go, then a stop typed mid-turn: the stop is the latest owner message (F3 amended, R2(i)).
  { _sh_human "go \`$SH_GO_CMD\`"; _sh_queued "stop, do not merge yet"; } > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD"
  _sh_held "T-SH25 a go, then a mid-turn 'stop' -> refused" "$tmp"
  # (b) the go itself typed mid-turn -> allowed.
  { _sh_human "hold on"; _sh_queued "go \`$SH_GO_CMD\`"; } > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD"
  local ok=1; [[ "$PRF_REASON" != "$SH_PFX"* ]] || ok=0
  _verdict "T-SH25 a go typed mid-turn (queued_command, human) -> not refused by the hold" "$ok" "reason=${PRF_REASON:0:200}"
  # (c) a queued prompt from a peer (a subagent hand-back) is not the owner.
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  { _sh_human "hold on"; _sh_queued "go \`$SH_GO_CMD\`" peer; } > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD"
  _sh_held "T-SH25 the go only in a peer queued prompt -> refused" "$tmp"
}
t_sh26_go_grammar() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  local m
  for m in "Go-ahead NOT given. Do not run \`$SH_GO_CMD\`" "ok, go \`$SH_GO_CMD\`" "do not run \`$SH_GO_CMD\` yet" \
           "go fix lint; do NOT run \`$SH_GO_CMD\`" "go \`$SH_GO_CMD\` and \`gh pr merge 4241 --squash\`" \
           "Go: run \`$SH_GO_CMD\` now, thanks" "gofer \`$SH_GO_CMD\`"; do
    rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
    _sh_human "$m" > "$tmp/transcript.jsonl"
    _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD"
    _sh_held "T-SH26 '$m' is not a go -> refused" "$tmp"
  done
}
t_sh27_go_skips_the_sync() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _prf_advance_main "$tmp"
  local before; before=$(git -C "$tmp/origin.git" rev-parse refs/heads/feat-x 2>/dev/null || git -C "$tmp/wt-feat-x" rev-parse origin/feat-x)
  _sh_human "go \`$SH_GO_CMD\`" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/wt-feat-x" "$SH_GO_CMD"
  local after; after=$(git -C "$tmp/wt-feat-x" ls-remote origin refs/heads/feat-x | cut -f1)
  local ok=1
  [[ "$(_prf_decision)" != "deny" && "$(_prf_context)" == *"carries the owner's go; skipped the origin/main sync"* ]] || ok=0
  [[ "$(_prf_context)" == *"sync the branch, push, then show the owner the new command with the new --match-head-commit"* ]] || ok=0
  [[ -n "$after" && "$after" == "$before" ]] || ok=0
  _verdict "T-SH27 a go'd held merge skips the sync: no push, the approved head stays (R4)" "$ok" \
    "before=$before after=$after ctx=$(_prf_context | head -c 200) reason=${PRF_REASON:0:200}"
}
t_sh28_monitor_tool() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  SH_TOOL=Monitor _sh_run "$tmp" "$tmp/root" "until false; do gh pr merge 4242 --squash && break; sleep 5; done"
  _sh_held "T-SH28 a held merge inside a Monitor command -> refused" "$tmp"
  _sh_human "go \`$SH_GO_CMD\`" > "$tmp/transcript.jsonl"
  # main moved, so a Monitor run that fell through to the Bash path would print the sync/skip context.
  _prf_advance_main "$tmp"
  SH_TOOL=Monitor _sh_run "$tmp" "$tmp/wt-feat-x" "$SH_GO_CMD"
  local ok=1; [[ "$PRF_RC" -eq 0 && -z "$PRF_OUT" ]] || ok=0
  _verdict "T-SH28 Monitor: a go'd merge passes the gate and runs nothing else (no sync, no review gate)" "$ok" "out=${PRF_OUT:0:200}"
}
t_sh29_other_branch_hold_does_not_block() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp" feat-x feat-z
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD"
  _sh_passes "T-SH29 a hold on feat-z does not gate a resolvable merge of feat-x's PR"
}

# --- T-SH30..T-SH46: CTO ruling R6 of the #13709 review (fix-round 1) ------------------------------------
# _sh_other <tmp> — an unheld worktree (feat-o, PR 4241) to run from: a hold on feat-x must not reach it through
# the session's own branch, so a refusal there proves the command's own head was resolved (or could not be).
_sh_other() {
  _prf_wt "$1" feat-o
  _prf_pr "$1" 4241 feat-o "$(git -C "$1/wt-feat-o" rev-parse HEAD)"
}
# _sh_each <label> <tmp> <cwd> <cause> <cmd>... — every command refused by the hold with <cause> ("" = default).
_sh_each() {
  local label="$1" tmp="$2" cwd="$3" cause="$4" c; shift 4
  for c in "$@"; do
    rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
    _sh_run "$tmp" "$cwd" "$c"
    if [[ -n "$cause" ]]; then _sh_held "$label: '$c' -> refused" "$tmp" "$cause"
    else _sh_held "$label: '$c' -> refused" "$tmp"; fi
  done
}
t_sh30_go_grammar_accepts() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  local m
  for m in "go, \`$SH_GO_CMD\`" "Go. \`$SH_GO_CMD\`" "GO! \`$SH_GO_CMD\`." "go $SH_GO_CMD" $'go:\n```bash\n'"$SH_GO_CMD"$'\n```' \
           "go:\`$SH_GO_CMD\`" "go,\`$SH_GO_CMD\`"; do
    _sh_human "$m" > "$tmp/transcript.jsonl"
    _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD"
    _sh_passes "T-SH30 '$m' is a go for the command (W3, N8) -> allowed"
  done
}
# _sh_poll_fence <SKILL.md> — the bash fence that holds the phase-7-poll-block start anchor (empty when none).
_sh_poll_fence() {
  awk -v f='```' '$0 == f "bash" { buf = ""; inb = 1; next }
    inb && $0 == f { if (hit) { printf "%s", buf; exit } inb = 0; next }
    inb { buf = buf $0 "\n"; if (index($0, "phase-7-poll-block:start")) hit = 1 }' "$1"
}
t_sh31_mentions_pass() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  # The Phase 7 merge-poll shape (ship/SKILL.md, merge-pr/SKILL.md): a printed recommendation, not a merge (W1).
  # shellcheck disable=SC2016  # literal: the poll body is the command under test
  local poll='for i in 1 2; do s=$(gh pr view 4242 --json state -q .state); echo "$(date +%H:%M:%S) [${i}/2] BEHIND budget exhausted. Recommendation: admin-merge-ready.sh <PR> <sha> must exit 0, then gh pr merge <PR> --squash --admin --match-head-commit <sha>; else merge during a quieter window."; sleep 1; done'
  local cwd
  for cwd in "$tmp/wt-feat-x" "$tmp/wt-feat-o"; do
    SH_TOOL=Monitor _sh_run "$tmp" "$cwd" "$poll"
    local ok=1; [[ "$PRF_RC" -eq 0 && -z "$PRF_OUT" ]] || ok=0
    _verdict "T-SH31 the Phase 7 poll body (Monitor) from ${cwd##*/} while feat-x is held -> allowed (W1)" "$ok" "out=${PRF_OUT:0:200}"
  done
  # The REAL poll fences, extracted from both skills by their start anchor; an extraction that finds nothing, or
  # a body that no longer prints the merge recommendation, fails the row instead of passing it vacuously.
  local skill body
  for skill in ship merge-pr; do
    body=$(_sh_poll_fence "$SCRIPT_DIR/../../plugins/soleur/skills/$skill/SKILL.md")
    ok=1; grep -qF 'gh pr merge <PR> --squash --admin --match-head-commit <sha>' <<<"$body" || ok=0
    _verdict "T-SH31 the $skill Phase 7 poll fence is extracted and echoes gh pr merge" "$ok" "lines=$(grep -c . <<<"$body")"
    for cwd in "$tmp/wt-feat-x" "$tmp/wt-feat-o"; do
      SH_TOOL=Monitor _sh_run "$tmp" "$cwd" "$body"
      ok=1; [[ -n "$body" && "$PRF_RC" -eq 0 && -z "$PRF_OUT" ]] || ok=0
      _verdict "T-SH31 the $skill Phase 7 poll fence (Monitor) from ${cwd##*/} while feat-x is held -> allowed" "$ok" "out=${PRF_OUT:0:200}"
    done
  done
  local c
  for c in 'grep -rn "gh pr merge" plugins/soleur/skills' 'git commit --allow-empty -q -m "docs: when PR ready runs"' \
           "echo 'gh pr merge 4242 --squash' > /dev/null"; do
    rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
    _sh_run "$tmp" "$tmp/wt-feat-x" "$c"
    _sh_passes "T-SH31 a quoted mention in the held session: '$c' -> allowed (W2)"
  done
  # Unquoted, the same words are a run: refused in the held session (PR 5 is not feat-x's, so the cause names the
  # session's held branch).
  _sh_each "T-SH31 an unquoted mention is a run" "$tmp" "$tmp/wt-feat-x" "this session's branch feat-x is held" 'echo gh pr merge 5'
}
t_sh32_string_executors() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  # The heredoc operator sits in a variable: a literal one on a line opens a heredoc span for the floor
  # census in scripts/guard-vacuity-floor.test.sh, which then hides this suite's own floor.
  local hd='<<'
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  # shellcheck disable=SC2016  # literal commands under test
  _sh_each "T-SH32 a string executor runs the quoted text (N2)" "$tmp" "$tmp/wt-feat-o" "" \
    'bash -c "gh pr merge 4242"' 'eval "gh pr merge 4242"' "bash $hd'EOF'"$'\ngh pr merge 4242\nEOF' \
    'echo "$(gh pr merge 4242)"' 'python3 -c "import os; os.system(\"gh pr merge 4242\")"' \
    "cat ${hd}EOF"$'\n$(gh pr merge 4242)\nEOF'
  # A quoted heredoc handed to a non-executor is a mention.
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  _sh_run "$tmp" "$tmp/wt-feat-x" "cat $hd'EOF' > /dev/null"$'\ngh pr merge 4242 --squash\nEOF'
  _sh_passes "T-SH32 a quoted heredoc fed to cat in the held session -> allowed (mention)"
}
t_sh33_normalised_spellings() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_each "T-SH33 normalised once (N1, N3), from a non-held checkout" "$tmp" "$tmp/wt-feat-o" "" \
    'gh pr mer""ge 4242' "gh pr mer''ge 4242" $'gh pr \\\nmerge 4242' $'gh pr merge \\\n4242 --squash' \
    $'gh pr merge --squash --subject \\\n    "Bump 4241" 4242'
}
t_sh34_flag_values() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_each "T-SH34 a flag's quoted value is not the selector or a help flag (T1, N5)" "$tmp" "$tmp/wt-feat-o" "" \
    'gh pr merge 4242 --squash --subject "pr merge 4241"' 'gh pr merge 4242 --squash --body "see -h"' \
    'gh pr merge 4242 --squash --subject "--help"' 'gh pr merge 4242 --squash --subject --help' \
    'gh pr merge "4242" --squash' 'gh pr merge 4242 --squash "-h"'
}
t_sh35_cd_literal_resolves() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/wt-feat-o" 'cd ../wt-feat-x && gh pr merge --squash --subject "Bump 4241"'
  _sh_held "T-SH35 'cd ../held-wt && gh pr merge --squash --subject \"Bump 4241\"' -> refused" "$tmp"
  local ok=1; grep -qF "Held branch(es): feat-x" <<<"$PRF_REASON" || ok=0
  _verdict "T-SH35 the refusal names the cd target's held branch (Q1, ruling b)" "$ok" "reason=${PRF_REASON:0:300}"
  # A literal cd into an unheld checkout resolves there: not refused by the hold (from the detached root).
  _sh_run "$tmp" "$tmp/root" 'cd ../wt-feat-o && gh pr merge --squash'
  local ok=1; [[ "$PRF_RC" -eq 0 && "$PRF_REASON" != "$SH_PFX"* ]] || ok=0
  _verdict "T-SH35 'cd ../unheld-wt && gh pr merge --squash' -> not refused by the hold" "$ok" "reason=${PRF_REASON:0:200}"
}
t_sh36_xargs_unresolvable() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  # shellcheck disable=SC2016  # literal commands under test
  _sh_each "T-SH36 a PR number from stdin, a variable or a substitution (N4)" "$tmp" "$tmp/wt-feat-o" "cannot be resolved" \
    'echo 4242 | xargs gh pr merge --squash' 'gh pr merge $(cat n) --squash' 'gh pr merge "${PR}" --squash'
}
t_sh37_graphql_enqueue() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_each "T-SH37 a GraphQL enqueue (N7)" "$tmp" "$tmp/wt-feat-o" "cannot be resolved" \
    "gh api graphql -f query='mutation{enqueuePullRequest(input:{pullRequestId:\"PR_x\"}){clientMutationId}}'"
}
t_sh38_non_git_cwd() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  mkdir -p "$tmp/plain"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_each "T-SH38 from a cwd outside any repository (N6)" "$tmp" "$tmp/plain" "" \
    "cd $tmp/wt-feat-x && gh pr merge 4242 --squash" "cd $tmp/wt-feat-x && gh pr merge --squash"
}
t_sh39_unreadable_record() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  local f="$tmp/root/.git/soleur-session-state/holds/feat-x.hold"
  grep -v '^Operator-authorizes:' "$f" > "$f.t" && mv "$f.t" "$f"
  # Even an exact go cannot lift an unreadable record (W5).
  _sh_human "go \`$SH_GO_CMD\`" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD"
  _sh_held "T-SH39 read_hold rc 2 + an exact go -> refused (T2)" "$tmp" "cannot be read; a go cannot lift this; the owner repairs or removes"
  local ok=1; grep -qF "holds/feat-x.hold" <<<"$PRF_REASON" || ok=0
  _verdict "T-SH39 the rc 2 refusal names the record to repair (W5)" "$ok" "reason=${PRF_REASON:0:300}"
  # It ends on the owner's repair, never on a go: no go lifts it, and after a repair or removal none is needed.
  ok=1
  [[ "$PRF_REASON" == *"Paused: session hold, waiting for the owner to repair or remove "*"/holds/feat-x.hold." ]] || ok=0
  [[ "$PRF_REASON" != *"still needs their go"* && "$PRF_REASON" != *"waiting for your go"* ]] || ok=0
  _verdict "T-SH39 the rc 2 refusal ends on 'Paused: ... waiting for the owner to repair or remove <record>.'" "$ok" "reason=${PRF_REASON: -300}"
}
t_sh40_monitor_matcher_registered() {
  local settings="$SCRIPT_DIR/../settings.json" ok=1
  jq -e '[.hooks.PreToolUse[] | select(.matcher=="Monitor") | .hooks[].command | select(test("pre-merge-rebase"))] | length >= 1' \
    "$settings" >/dev/null 2>&1 || ok=0
  _verdict "T-SH40 .claude/settings.json registers pre-merge-rebase.sh for the Monitor tool (T3)" "$ok" "settings=$settings"
}
# _sh_ms — wall-clock milliseconds from EPOCHREALTIME (whole seconds where it is missing).
_sh_ms() { if [[ -n "${EPOCHREALTIME:-}" ]]; then local u="${EPOCHREALTIME//[!0-9]/}"; echo $((10#$u / 1000)); else echo $(( $(date +%s) * 1000 )); fi; }
t_sh41_backslash_command_is_linear() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  local big t0 ms ok=1
  big="printf '%s' $(head -c 102400 /dev/zero | tr '\0' '\\')"
  # EPOCHREALTIME (bash 5), not `date +%s%N` (BSD date prints a literal N). The hook alone takes ~0.2 s; a
  # quadratic regression measured 10 s, so a few seconds of bound still catches it without flaking under load.
  t0=$(_sh_ms); _sh_run "$tmp" "$tmp/wt-feat-x" "$big"; ms=$(( $(_sh_ms) - t0 ))
  [[ "$PRF_RC" -eq 0 && "$(_prf_decision)" != "deny" && "$ms" -lt 3000 ]] || ok=0
  _verdict "T-SH41 a 100 KB backslash command returns in under 3 s (P1')" "$ok" "ms=$ms rc=$PRF_RC"
}
t_sh42_budget_runs_out() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  local n
  for n in 4243 4244 4245 4246 4247; do _prf_pr "$tmp" "$n" feat-o "$(git -C "$tmp/wt-feat-o" rev-parse HEAD)"; done
  printf 'slow\n' > "$tmp/stub/mode"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  local t0 t1
  t0=$(date +%s)
  SOLEUR_HOLD_GATE_DEADLINE_S=3 _sh_run "$tmp" "$tmp/wt-feat-o" \
    "gh pr merge 4243 && gh pr merge 4244 && gh pr merge 4245 && gh pr merge 4246 && gh pr merge 4247"
  t1=$(date +%s)
  _sh_held "T-SH42 five selectors on a slow API -> refused at the budget (P3')" "$tmp" "budget ran out before every PR head resolved"
  local ok=1; [[ $((t1 - t0)) -le 8 ]] || ok=0
  _verdict "T-SH42 the refusal comes at the budget, not after every lookup" "$ok" "took $((t1 - t0)) s"
}
t_sh43_rest_merge_unheld() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "gh api -X PUT repos/o/r/pulls/4241/merge -f merge_method=squash"
  _sh_passes "T-SH43 a REST merge of an unheld PR while feat-x is held -> allowed"
}
t_sh44_help_with_selector() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  # The tokenizer's rule: `--help`/`-h` as a standalone unquoted operand-position word makes the invocation a
  # help invocation, which runs nothing (gh prints help), so the gate lets it through even naming a held PR.
  local c ok
  for c in "gh pr merge 4242 --squash --help" "gh pr merge --help"; do
    _sh_run "$tmp" "$tmp/wt-feat-x" "$c"
    ok=1; [[ "$PRF_RC" -eq 0 && -z "$PRF_OUT" ]] || ok=0
    _verdict "T-SH44 '$c' in the held session is a help invocation -> passes the gate and the help exit" "$ok" "out=${PRF_OUT:0:200}"
  done
}
t_sh45_long_command() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD --body $(printf 'x%.0s' $(seq 1 4100))"
  _sh_held "T-SH45 a held merge longer than 4000 characters -> refused" "$tmp"
  local ok=1; grep -qF "too long to authorize; run the merge as its own command" <<<"$PRF_REASON" || ok=0
  grep -qF 'move a long body into `--body-file <path>`' <<<"$PRF_REASON" || ok=0
  grep -qxF '```' <<<"$PRF_REASON" && ok=0
  _verdict "T-SH45 the refusal says the command is too long to authorize instead of fencing it (W4)" "$ok" "reason=${PRF_REASON:0:300}"
}
t_sh46_lookups_stop_and_dedupe() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  : > "$tmp/stub/gh.log"
  _sh_run "$tmp" "$tmp/root" "gh pr merge 4241 --squash || gh pr merge 4241 --admin; gh pr merge 4242 --squash && gh pr merge 4243"
  _sh_held "T-SH46 a held PR among several selectors -> refused" "$tmp"
  local ok=1 v41 v43
  v41=$(grep -c '^pr view 4241 ' "$tmp/stub/gh.log" || true); v43=$(grep -c '^pr view 4243 ' "$tmp/stub/gh.log" || true)
  [[ "$v41" == 1 && "$v43" == 0 ]] || ok=0
  _verdict "T-SH46 a repeated selector is looked up once, and none after the verdict (P3')" "$ok" "4241=$v41 4243=$v43 log=$(tr '\n' ';' < "$tmp/stub/gh.log")"
}

# --- T-SH47..T-SH50: fix-round 2 of the #13709 review ----------------------------------------------------
t_sh47_executor_per_segment() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  # An executor in one segment does not make another segment's quoted text a run (R6: a mention passes).
  local c
  # shellcheck disable=SC2016  # literal commands under test
  for c in 'git log --oneline -3 | xargs echo; git commit -m "docs: the pr merge step"' \
           'eval "$(ssh-agent -s)" >/dev/null; git commit -m "docs: pr ready flow"'; do
    rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
    _sh_run "$tmp" "$tmp/wt-feat-o" "$c"
    _sh_passes "T-SH47 an executor in another segment, from an unheld checkout: '$c' -> allowed"
  done
  for c in 'grep -rn "gh pr ready" plugins; ls | xargs echo' "echo 'gh pr merge 4242' | grep merge"; do
    rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
    _sh_run "$tmp" "$tmp/wt-feat-x" "$c"
    _sh_passes "T-SH47 a mention beside or piped into a non-shell, in the held session: '$c' -> allowed"
  done
  # A segment piped into a shell that reads stdin as code runs its quoted text; an executor segment still runs its own.
  _sh_each "T-SH47 a pipe into a shell, or an executor segment" "$tmp" "$tmp/wt-feat-o" "" \
    'echo x; bash -c "gh pr merge 4242"' "echo 'gh pr merge 4242' | bash" "echo 'gh pr merge 4242' | sh" \
    "echo 'gh pr merge 4242' | zsh" "echo 'gh pr merge 4242' |& bash -s"
  _sh_each "T-SH47 printf into bash (its format is relexed as code)" "$tmp" "$tmp/wt-feat-o" EITHER \
    "printf 'gh pr merge 4242\\n' | bash"
}
# _sh_path_without <dir> <name>... — <dir> holds a link to every executable on PATH (the first one wins, as a
# lookup would; a non-executable file of the same name is skipped, as a lookup skips it), minus <name>s.
_sh_path_without() {
  local dst="$1" d f; shift
  mkdir -p "$dst"
  local -a dirs batch; IFS=: read -r -a dirs <<<"$PATH"
  for d in "${dirs[@]}"; do
    [[ -d "$d" ]] || continue
    batch=()
    for f in "$d"/*; do
      [[ -f "$f" && -x "$f" && ! -e "$dst/${f##*/}" && ! -L "$dst/${f##*/}" ]] || continue
      batch+=("$f")
    done
    [[ "${#batch[@]}" -eq 0 ]] || ln -s "${batch[@]}" "$dst"/ 2>/dev/null || true
  done
  for f in "$@"; do rm -f "$dst/$f"; done
}
t_sh48_no_perl() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_path_without "$tmp/nop" perl
  local ok=1; PATH="$tmp/nop" command -v perl >/dev/null 2>&1 && ok=0
  PATH="$tmp/nop" command -v jq >/dev/null 2>&1 || ok=0
  _verdict "T-SH48 precondition: the PATH has jq but no perl" "$ok" "perl=$(PATH="$tmp/nop" command -v perl)"
  local cause="perl is not installed, so the gate cannot tell a run from a mention"
  PATH="$tmp/nop" _sh_each "T-SH48 no perl, a merge/ready match while a hold exists" "$tmp" "$tmp/wt-feat-o" "$cause" \
    'gh pr merge 4241 --squash' 'git commit -m "docs: the pr merge step"'
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  PATH="$tmp/nop" _sh_run "$tmp" "$tmp/wt-feat-o" 'git merge --ff-only origin/main'
  _sh_passes "T-SH48 no perl, a prefilter hit that is not a merge/ready shape -> allowed"
}
t_sh49_watchdog_without_timeout() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_path_without "$tmp/nto" timeout gtimeout
  local ok=1; PATH="$tmp/nto" command -v timeout >/dev/null 2>&1 && ok=0
  PATH="$tmp/nto" command -v gtimeout >/dev/null 2>&1 && ok=0
  _verdict "T-SH49 precondition: the PATH has neither timeout nor gtimeout" "$ok" "timeout=$(PATH="$tmp/nto" command -v timeout)"
  printf 'hang\n' > "$tmp/stub/mode"
  local t0 t1
  t0=$(date +%s)
  PATH="$tmp/nto" SOLEUR_HOLD_GATE_DEADLINE_S=2 _sh_run "$tmp" "$tmp/wt-feat-o" "gh pr merge 4243 --squash"
  t1=$(date +%s)
  _sh_held "T-SH49 no timeout/gtimeout, a hanging gh -> refused at the budget" "$tmp" "budget ran out before every PR head resolved"
  ok=1; [[ $((t1 - t0)) -le 7 ]] || ok=0
  _verdict "T-SH49 the bash watchdog stops the hanging lookup at the budget" "$ok" "took $((t1 - t0)) s"
}
t_sh50_selector_after_flag() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp" feat-x -
  # The review/sync path reads the selector with the gate's tokenizer (Q1): the flag's position does not matter.
  _sh_run "$tmp" "$tmp/root" "gh pr merge 4242 --squash"
  local first="$PRF_RC|$PRF_OUT" ok=1
  [[ "$PRF_RC" -eq 0 && "$(_prf_decision)" != "deny" && "$(_prf_context)" == *"is not PR #4242's checkout"* ]] || ok=0
  _verdict "T-SH50 'gh pr merge 4242 --squash' from the root resolves PR 4242 (state P)" "$ok" "out=${PRF_OUT:0:300}"
  _sh_run "$tmp" "$tmp/root" "gh pr merge --squash 4242"
  ok=1; [[ "$PRF_RC|$PRF_OUT" == "$first" ]] || ok=0
  _verdict "T-SH50 'gh pr merge --squash 4242' reaches the same review/sync verdict" "$ok" "out=${PRF_OUT:0:300}"
}

# --- T-SH51..T-SH52: fix-round 3 of the #13709 review ----------------------------------------------------
t_sh51_pipeline_is_one_unit() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  # A pipeline is one unit (groups and subshells included): every earlier stage's quoted text is code when ANY
  # later stage runs stdin as code -- a shell or interpreter with no script operand, inline code that reads stdin
  # and runs it, or xargs/parallel whose utility is a shell, an interpreter or gh.
  _sh_each "T-SH51 a pipeline whose later stage runs stdin as code" "$tmp" "$tmp/wt-feat-o" "" \
    "echo 'pr merge 4242' | xargs gh" "echo 'gh pr merge 4242' | xargs -I{} bash -c '{}'" \
    "{ echo 'gh pr merge 4242'; } | bash" "(echo 'gh pr merge 4242') | bash" \
    "echo 'gh pr merge 4242' | tee /dev/null | bash" \
    "echo 'gh pr merge 4242' | python3 -c 'import sys,os; os.system(sys.stdin.read())'" \
    "echo 'gh pr merge 4242' | bash -o pipefail" "for i in 1; do echo 'gh pr merge 4242'; done | bash" \
    "echo 'gh pr merge 4242' | parallel" "echo 'gh pr merge 4242' | xargs -n 1 sh -c" \
    "echo 'gh pr merge 4242' | bash -s x" "echo 'gh pr merge 4242' | python3 -" "echo 'gh pr merge 4242' | node" \
    "echo 'gh pr merge 4242' | bash > /dev/null" "echo 'gh pr merge 4242' | bash 2> /dev/null"
  # printf's format is relexed as shell text (`\0` reads as `0`): either refusal cause is right, a tokenizer that
  # learns printf escapes resolves 4242 and refuses with the resolved one.
  _sh_each "T-SH51 printf into xargs -0 bash -c" "$tmp" "$tmp/wt-feat-o" EITHER \
    "printf 'gh pr merge 4242\\0' | xargs -0 bash -c"
  local c
  for c in "echo 'gh pr merge 4242' | bash -c cat" "echo 'gh pr merge 4242' | bash script.sh" \
           "echo 'gh pr merge 4242' | xargs echo" "echo 'gh pr merge 4242'; echo x | bash" \
           "(echo 'gh pr merge 4242'); echo x | bash" \
           "echo 'gh pr merge 4242' | python3 -c 'import sys; print(sys.stdin.read().upper())'"; do
    rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
    _sh_run "$tmp" "$tmp/wt-feat-x" "$c"
    _sh_passes "T-SH51 a later stage that does not run stdin as code, or another pipeline, in the held session: '$c' -> allowed"
  done
}
t_sh52_no_perl_review_sync_selector() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp" feat-x -
  _sh_path_without "$tmp/nop" perl
  local ok=1; PATH="$tmp/nop" command -v perl >/dev/null 2>&1 && ok=0
  _verdict "T-SH52 precondition: the PATH has no perl" "$ok" "perl=$(PATH="$tmp/nop" command -v perl)"
  # No hold: without perl the review/sync path reads the selector as the residue's first word (no tokenizer).
  _sh_run "$tmp" "$tmp/root" "gh pr merge 4242 --squash"
  local first="$PRF_RC|$PRF_OUT"
  ok=1; [[ "$PRF_RC" -eq 0 && "$(_prf_decision)" != "deny" && "$(_prf_context)" == *"is not PR #4242's checkout"* ]] || ok=0
  _verdict "T-SH52 with perl, 'gh pr merge 4242 --squash' from the root resolves PR 4242 (state P)" "$ok" "out=${PRF_OUT:0:300}"
  PATH="$tmp/nop" _sh_run "$tmp" "$tmp/root" "gh pr merge 4242 --squash"
  ok=1; [[ "$PRF_RC|$PRF_OUT" == "$first" ]] || ok=0
  _verdict "T-SH52 without perl and no hold, the same command reaches the same verdict" "$ok" "out=${PRF_OUT:0:300}"
}

# --- T-SH53..T-SH66: panel 3 of the #13709 review (fix agent G) -------------------------------------------
t_sh53_pr_level_repo_flag() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  # gh's pr-level -R/--repo may sit between `pr` and the verb; the repo is carried into the head lookup.
  _sh_each "T-SH53 gh pr -R|--repo <o/r> merge|ready, from an unheld checkout" "$tmp" "$tmp/wt-feat-o" "" \
    'gh pr -R o/r merge 4242 --squash' 'gh pr --repo o/r merge 4242 --squash' 'gh pr --repo=o/r merge 4242 --squash' \
    'gh pr -Ro/r merge 4242 --squash' 'gh pr -R o/r ready 4242'
  local ok=1; grep -q '^pr view 4242 -R o/r ' "$tmp/stub/gh.log" || ok=0
  _verdict "T-SH53 the pr-level -R operand reaches the head lookup" "$ok" "log=$(tr '\n' ';' < "$tmp/stub/gh.log" | head -c 300)"
}
t_sh54_here_string_without_space() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  # The here-string operator sits in a variable (the floor census in guard-vacuity-floor.test.sh reads `<<`).
  local hs='<<<'
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_each "T-SH54 a here-string glued to its word is code for a shell" "$tmp" "$tmp/wt-feat-o" "" \
    "bash $hs\"gh pr merge 4242 --squash\"" "sh $hs'gh pr merge 4242 --squash'" \
    "cat $hs\"gh pr merge 4242 --squash\" | bash"
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  _sh_run "$tmp" "$tmp/wt-feat-x" "grep -c merge $hs\"gh pr merge 4242\""
  _sh_passes "T-SH54 a glued here-string fed to grep in the held session -> allowed (mention)"
}
t_sh55_graphql_in_heredoc() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  local hd='<<'
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  # shellcheck disable=SC2016  # literal commands under test
  _sh_each "T-SH55 a GraphQL mutation in a gh api heredoc body" "$tmp" "$tmp/wt-feat-o" "cannot be resolved" \
    "gh api graphql -F query=@- $hd'EOF'"$'\nmutation { mergePullRequest(input:{pullRequestId:"X"}) { clientMutationId } }\nEOF' \
    "gh api graphql -f query=\"\$(cat $hd'EOF'"$'\nmutation { enablePullRequestAutoMerge(input:{pullRequestId:"X"}) { clientMutationId } }\nEOF\n)"'
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  _sh_run "$tmp" "$tmp/wt-feat-o" "cat $hd'EOF' > notes.md"$'\nmutation { mergePullRequest } is how the queue lands\nEOF'
  _sh_passes "T-SH55 the same text in a heredoc fed to cat -> allowed (mention)"
}
t_sh56_quoted_url_rest_merge() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_each "T-SH56 a quoted REST merge URL on a held PR" "$tmp" "$tmp/wt-feat-o" "" \
    'curl -s -X PUT -H "Authorization: token x" "https://api.github.com/repos/o/r/pulls/4242/merge"' \
    'gh api -X PUT "repos/o/r/pulls/4242/merge"'
}
t_sh57_pin_from_the_held_checkout() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  local oid ok; oid=$(git -C "$tmp/wt-feat-x" rev-parse HEAD)
  # Held through the local branch: one bounded lookup still pins the single trailing merge (N9).
  : > "$tmp/stub/gh.log"
  _sh_run "$tmp" "$tmp/wt-feat-x" "$SH_GO_CMD"
  _sh_held "T-SH57 a plain merge in the held checkout -> refused" "$tmp"
  ok=1; [[ "$PRF_REASON" == *"waiting for your go on \`$SH_GO_CMD --match-head-commit $oid\`." ]] || ok=0
  [[ "$(grep -c '^pr view 4242 ' "$tmp/stub/gh.log" || true)" == 1 ]] || ok=0
  _verdict "T-SH57 the pin is shown, from exactly one gh pr view" "$ok" "log=$(tr '\n' ';' < "$tmp/stub/gh.log") reason=${PRF_REASON: -200}"
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  _sh_run "$tmp" "$tmp/wt-feat-x" "gh pr merge --squash"
  ok=1; [[ "$PRF_REASON" == *"waiting for your go on \`gh pr merge --squash --match-head-commit $oid\`." ]] || ok=0
  _verdict "T-SH57 a target-less merge is pinned through its branch's PR" "$ok" "reason=${PRF_REASON: -200}"
  # A command that already carries a pin is shown as is: never a second --match-head-commit.
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  _sh_run "$tmp" "$tmp/wt-feat-x" "$SH_GO_CMD --match-head-commit $oid"
  ok=1; [[ "$PRF_REASON" == *"waiting for your go on \`$SH_GO_CMD --match-head-commit $oid\`." ]] || ok=0
  [[ "$(grep -o -- '--match-head-commit' <<<"$PRF_REASON" | wc -l | tr -d ' ')" == 2 ]] || ok=0
  _verdict "T-SH57 a pinned merge keeps exactly one --match-head-commit (fence + Paused line)" "$ok" "reason=${PRF_REASON: -300}"
  # The pin goes before a trailing comment, never into it.
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  _sh_run "$tmp" "$tmp/wt-feat-x" "$SH_GO_CMD # land it"
  ok=1; [[ "$PRF_REASON" == *"waiting for your go on \`$SH_GO_CMD --match-head-commit $oid # land it\`." ]] || ok=0
  _verdict "T-SH57 the pin is inserted before a trailing # comment" "$ok" "reason=${PRF_REASON: -200}"
}
t_sh58_unresolved_names_the_holds() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  # shellcheck disable=SC2016  # literal command under test
  _sh_run "$tmp" "$tmp/wt-feat-o" 'PR=4241; gh pr merge "$PR" --squash'
  _sh_held "T-SH58 an unresolvable head from an unheld checkout -> refused" "$tmp" "cannot be resolved"
  local ok=1
  grep -qF "holds found: feat-x" <<<"$PRF_REASON" || ok=0
  grep -qF 'Re-run with a literal PR number (`gh pr merge <N> …`), or a target-less merge from the PR'"'"'s own checkout; an unheld PR then passes with no go' <<<"$PRF_REASON" || ok=0
  _verdict "T-SH58 the refusal lists the holds found and the self-serve re-run" "$ok" "reason=${PRF_REASON:0:500}"
}
# _sh_hook_copy <root> — the hook and its lib under <root>/.claude/hooks, with <root>/plugins linked to the real one.
_sh_hook_copy() {
  mkdir -p "$1/.claude/hooks"
  cp "$HOOK" "$1/.claude/hooks/"
  cp -R "$SCRIPT_DIR/lib" "$1/.claude/hooks/lib"
  ln -s "$(cd "$SCRIPT_DIR/../../plugins" && pwd -P)" "$1/plugins"
}
t_sh59_no_perl_review_path_and_broken_tokenizer() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp" feat-x -
  _sh_other "$tmp"
  _sh_path_without "$tmp/nop" perl
  local ok=1; PATH="$tmp/nop" command -v perl >/dev/null 2>&1 && ok=0
  _verdict "T-SH59 precondition: the PATH has no perl" "$ok" "perl=$(PATH="$tmp/nop" command -v perl)"
  # No hold, no perl: a help call from an unreviewed checkout still exits at the help pass-through (awk read).
  PATH="$tmp/nop" _sh_run "$tmp" "$tmp/wt-feat-o" "gh pr merge --help"
  ok=1; [[ "$PRF_RC" -eq 0 && -z "$PRF_OUT" ]] || ok=0
  _verdict "T-SH59 no perl: 'gh pr merge --help' exits at the help pass-through" "$ok" "rc=$PRF_RC out=${PRF_OUT:0:200}"
  # A broken tokenizer (perl present) is its own cause while a hold exists, with a stderr note.
  _sh_hook_copy "$tmp/hk"
  printf 'this is not perl {\n' > "$tmp/hk/.claude/hooks/lib/sh-tok.pl"
  (cd "$tmp/wt-feat-x" && env -u SOLEUR_SESSION_STATE_ROOT bash "$SS_CLI" record_hold feat-x "Operator-authorizes: $SH_GO_CMD") >/dev/null
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
  HOOK="$tmp/hk/.claude/hooks/pre-merge-rebase.sh" _sh_run "$tmp" "$tmp/wt-feat-o" "gh pr merge 4241 --squash"
  _sh_held "T-SH59 a tokenizer that exits non-zero while a hold exists -> refused" "$tmp" "the gate's tokenizer failed"
  ok=1; grep -qF "the gate's tokenizer failed" "$tmp/hook.err" || ok=0
  _verdict "T-SH59 the tokenizer failure is also reported on stderr" "$ok" "err=$(head -c 300 "$tmp/hook.err")"
  ok=1; perl -c "$SCRIPT_DIR/lib/sh-tok.pl" >/dev/null 2>&1 || ok=0
  _verdict "T-SH59 lib/sh-tok.pl compiles (perl -c)" "$ok" "$(perl -c "$SCRIPT_DIR/lib/sh-tok.pl" 2>&1 | head -3)"
}
t_sh59b_no_perl_same_repo_flag() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _prf_setup "$tmp"
  _prf_github_origin "$tmp" "https://github.com/acme/widgets"
  _prf_wt "$tmp" feat-x; _prf_wt "$tmp" feat-a
  _prf_commit "$tmp/wt-feat-x" "chore: reviewed" "Reviewed-By-Soleur: soleur:review"
  git -C "$tmp/wt-feat-x" push -q origin feat-x
  _prf_pr "$tmp" 4242 feat-x "$(git -C "$tmp/wt-feat-x" rev-parse HEAD)"
  _sh_path_without "$tmp/nop" perl
  : > "$tmp/transcript.jsonl"
  local cmd ok
  for cmd in "gh pr merge -R acme/widgets 4242 --squash" "gh pr merge --repo=acme/widgets 4242 --squash"; do
    PATH="$tmp/nop" _sh_run "$tmp" "$tmp/wt-feat-a" "$cmd"
    ok=1; [[ "$PRF_RC" -eq 0 && "$(_prf_decision)" != "deny" && "$(_prf_context)" == *"is not PR #4242's checkout"* ]] || ok=0
    _verdict "T-SH59b no perl: same-repo '$cmd' is proved and resolves PR 4242 (state P)" "$ok" "out=${PRF_OUT:0:300}"
  done
}
t_sh60_wrapper_option_values() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_each "T-SH60 a wrapper option's value is not the command" "$tmp" "$tmp/wt-feat-o" "" \
    'timeout -s KILL 600 bash -c "gh pr merge 4242 --squash"' 'env -u GH_DEBUG bash -c "gh pr merge 4242"' \
    'sudo -u u bash -c "gh pr merge 4242"' 'nice -n 5 bash -c "gh pr merge 4242"' \
    "echo 'gh pr merge 4242' | env -u X bash"
}
t_sh61_mentions_inside_executors() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  # xargs runs code only through a shell, an interpreter or gh; inner shell code reads its quoted text as a mention.
  local c
  for c in 'git ls-files | xargs grep -ln "gh pr merge"' 'find . -name "*.md" | xargs grep -n "gh pr ready"' \
           "bash -c 'grep -n \"gh pr merge\" f'" "watch \"grep -c 'gh pr merge' log\""; do
    rm -f "$tmp/incidents/.claude/.rule-incidents.jsonl"
    _sh_run "$tmp" "$tmp/wt-feat-x" "$c"
    _sh_passes "T-SH61 a mention inside the held session: '$c' -> allowed"
  done
  _sh_each "T-SH61 xargs running a shell still runs its quoted text" "$tmp" "$tmp/wt-feat-x" "this session's branch feat-x is held" \
    'echo x | xargs sh -c "gh pr merge 4242 --squash"'
}
t_sh62_session_branch_cause() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/wt-feat-x" "gh pr merge 4241 --squash"
  _sh_held "T-SH62 an unheld PR merged from the held session -> refused, naming the session's branch" "$tmp" \
    "this session's branch feat-x is held; any merge or ready run from it needs the go"
}
t_sh63_ready_undo_passes() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  local c ok
  for c in "gh pr ready --undo 4242" "gh pr ready 4242 --undo"; do
    _sh_run "$tmp" "$tmp/wt-feat-x" "$c"
    ok=1; [[ "$PRF_RC" -eq 0 && -z "$PRF_OUT" ]] || ok=0
    _verdict "T-SH63 '$c' (back to draft) in the held session -> passes" "$ok" "out=${PRF_OUT:0:200}"
  done
  _sh_each "T-SH63 an undo beside a ready is not the whole command" "$tmp" "$tmp/wt-feat-x" "this session's branch feat-x is held" \
    "gh pr ready --undo 4242 && gh pr ready 4242"
}
t_sh64_multiline_paused_line() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  _sh_run "$tmp" "$tmp/wt-feat-o" $'git fetch -q origin\ngh pr merge 4242 --squash'
  _sh_held "T-SH64 a two-line command merging a held PR -> refused" "$tmp"
  local ok=1
  [[ "$PRF_REASON" == *"Paused: session hold, waiting for your go on the fenced command above."* ]] || ok=0
  _verdict "T-SH64 a multi-line command's Paused line points at the fence" "$ok" "reason=${PRF_REASON: -200}"
}
t_sh65_unclosed_blocks_are_linear() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  local big t0 ms ok=1
  big="$(for _ in $(seq 8000); do printf '{ echo a | cat; '; done)echo 'gh pr merge 4242'"
  t0=$(_sh_ms); _sh_run "$tmp" "$tmp/wt-feat-x" "$big"; ms=$(( $(_sh_ms) - t0 ))
  [[ "$PRF_RC" -eq 0 && "$ms" -lt 3000 ]] || ok=0
  _verdict "T-SH65 128 KB of unclosed '{ echo a | cat; ' returns in under 3 s" "$ok" "ms=$ms rc=$PRF_RC bytes=${#big}"
}
t_sh66_gate_json_reused() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp" feat-x feat-z
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  : > "$tmp/stub/gh.log"
  _sh_run "$tmp" "$tmp/root" "$SH_GO_CMD"
  _sh_passes "T-SH66 an unheld PR while another branch is held -> allowed"
  local ok=1; [[ "$(grep -c '^pr view 4242 ' "$tmp/stub/gh.log" || true)" == 1 ]] || ok=0
  _verdict "T-SH66 the review gate reuses the gate's gh pr view answer (one call)" "$ok" "log=$(tr '\n' ';' < "$tmp/stub/gh.log")"
}
t_sh67_non_git_cwd_hook_repo() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_hook_copy "$tmp/root"
  mkdir -p "$tmp/plain"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  # No `cd` in the command: only the fallback to the repository the hook belongs to can find the hold (N6).
  HOOK="$tmp/root/.claude/hooks/pre-merge-rebase.sh" _sh_run "$tmp" "$tmp/plain" "$SH_GO_CMD"
  _sh_held "T-SH67 from a non-git cwd, no cd: the hook's own repository holds PR 4242's branch -> refused" "$tmp"
}

t_sh68_tokenizer_inside_the_budget() {
  local tmp; tmp=$(mktemp -d); trap 'rm -rf "$tmp"; trap - RETURN' RETURN
  _sh_fixture "$tmp"
  _sh_other "$tmp"
  _sh_human "looks good" > "$tmp/transcript.jsonl"
  # A perl that hangs on the tokenizer only (every other perl call is the real one): the gate's budget bounds it,
  # and running out of it is an unparseable command, refused while a hold exists.
  mkdir -p "$tmp/slowperl"
  printf '#!/usr/bin/env bash\ncase "${1:-}" in *sh-tok.pl) exec sleep 20 ;; esac\nexec %q "$@"\n' "$(command -v perl)" > "$tmp/slowperl/perl"
  chmod +x "$tmp/slowperl/perl"
  local t0 ms ok
  t0=$(_sh_ms)
  PATH="$tmp/slowperl:$PATH" SOLEUR_HOLD_GATE_DEADLINE_S=2 _sh_run "$tmp" "$tmp/wt-feat-o" "$SH_GO_CMD"
  ms=$(( $(_sh_ms) - t0 ))
  _sh_held "T-SH68 a tokenizer that outruns the gate's budget -> refused as unparseable" "$tmp" "cannot be resolved"
  ok=1; [[ "$ms" -lt 8000 ]] || ok=0
  _verdict "T-SH68 the refusal comes at the budget" "$ok" "ms=$ms"
}

# --- Instrument self-test: _verdict must move PASS on 1 and FAIL on 0 -----------
# Reported with printf + exit, never through the helpers under test (ADR-193).
_verdict_selftest() {
  local p0="$PASS" f0="$FAIL" t0="$TOTAL"
  _verdict "self-test pass" 1 "" >/dev/null
  _verdict "self-test fail" 0 "" >/dev/null
  if [[ "$PASS" != "$((p0 + 1))" || "$FAIL" != "$((f0 + 1))" || "$TOTAL" != "$((t0 + 2))" ]]; then
    printf 'FATAL: anti-vacuity: _verdict did not move its counters (PASS %s->%s FAIL %s->%s)\n' \
      "$p0" "$PASS" "$f0" "$FAIL" >&2
    exit 2
  fi
  PASS="$p0"; FAIL="$f0"; TOTAL="$t0"
}

_verdict_selftest

# --- Instrument self-test: _h_run's BOTH arms must be able to fail -------------------------------
# A wrong expectation on each arm must move FAIL; otherwise every T-H / T-D row is vacuous.
_h_run_selftest() {
  local p0="$PASS" f0="$FAIL" t0="$TOTAL"
  _h_run "self-test sync arm" "gh pr merge 4242 --disable-auto" sync >/dev/null
  _h_run "self-test skip arm" "gh pr merge 4242 --squash" skip >/dev/null
  if [[ "$FAIL" != "$((f0 + 2))" || "$TOTAL" != "$((t0 + 2))" ]]; then
    printf 'FATAL: anti-vacuity: _h_run did not fail a wrong expectation (FAIL %s->%s)\n' "$f0" "$FAIL" >&2
    exit 2
  fi
  PASS="$p0"; FAIL="$f0"; TOTAL="$t0"
}

_h_run_selftest

# Counted at the CALL SITE, never inside a helper, so deleting a case or its call
# cannot keep the count (ADR-193).
CASES=0
_CASES_RUN=()
for _case in \
  t1_review_evidence_gate \
  t_v1_vacuity_todos_on_main_only \
  t_v1b_vacuity_review_subject_on_main \
  t_v1c_vacuity_trailer_on_main \
  t_v2_zero_finding_trailer_allows \
  t_v3_real_script_satisfies_gate \
  t2_uncommitted_changes \
  t3_merge_conflict \
  t3b_regen_diagnosis_in_deny \
  t4_push_failure \
  t_fp1_commit_body_newline \
  t_fp2_commit_body_chain_op \
  t_fp3_commit_body_numbered \
  t_fp4_commit_body_heredoc \
  t5_bare_merge_fires \
  t6_chained_after_commit_fires \
  t7_wrapped_merge_fires \
  t7b_rtk_prefixed_merge_fires \
  t8_merge_after_heredoc_fires \
  t_mj1_malformed_json_failopen \
  t_pr1_root_session_trailer \
  t_pr1b_root_session_subject \
  t_pr1c_root_session_todo \
  t_pr_c_control_denies \
  t_pr2_fetch_pull_ref \
  t_pr3_reviewed_cwd_unreviewed_pr \
  t_pr4_no_sync_on_other_branch \
  t_pr5_own_checkout_syncs \
  t_pr5b_own_checkout_unpushed_trailer \
  t_gone1_state_l_no_push_after_remote_delete \
  t_gone2_pruned_tracking_ref_no_push \
  t_gone3_probe_read_failure_skips_sync \
  t_gone3b_probe_timeout_skips_sync \
  t_gone3c_probe_present_keeps_sync \
  t_gone3d_probe_failure_dirty_tree_denied \
  t_gone4_dirty_tree_reports_gone \
  t_gone5_upstream_main_never_pushed_not_probed \
  t_pr6_non_hex_oid \
  t_pr7_gh_fails_legacy \
  t_pr8_same_name_diverged \
  t_pr9_two_prs_legacy \
  t_pr10_quoted_number_ignored \
  t_pr11_unfetchable_head \
  t_pr12_repo_override_legacy \
  t_pr13_repeated_number \
  t_pr14_stacked_branch \
  t_pr15_signal3_allows_in_state_n \
  t_pr16_multi_number_skips_signal3 \
  t_pr17_donor_pr_refused \
  t_pr18_fork_pr \
  t_pr19_not_open \
  t_pr19b_closed \
  t_pr19c_merged_fetch_failed \
  t_pr19d_stateless_keeps_default \
  t_pr20_cd_other_repo \
  t_pr21_own_branch_behind \
  t_q1_queued_skips_sync \
  t_q2_not_queued_still_syncs \
  t_q3_queue_read_failure_syncs \
  t_q4_queue_unparseable_syncs \
  t_q5_hung_read_times_out \
  t_q6_helper_missing \
  t_q7_other_shapes \
  t_q8_every_parsed_form \
  t_q9_stderr_noise_never_a_verdict \
  t_q10_failed_read_reaches_the_agent \
  t_q11_removed_pr_is_not_queued \
  t_q12_relative_hook_invocation \
  t_q13_known_limitation_unparsed_spellings \
  t_q14_stdout_noise_before_verdict \
  t_q15_plugins_dir_absent \
  t_q16_note_on_deny_exits \
  t_q17_armed_behind_skips_every_form \
  t_q18_unarmed_and_outside_the_predicate_sync \
  t_q18b_unknown_and_clean \
  t_q19_no_merge_queue_rule_syncs \
  t_q20_unreadable_queue_wait_syncs_with_note \
  t_q21_queue_answer_changes_between_reads \
  t_q22_proceed_syncs_silently \
  t_q23_unsupported_base_skips_sync \
  t_q24_foreign_base_without_queue_skips_sync \
  t_q22b_instrument_bounds \
  t_dj1_disjoint_skip \
  t_dj2_overlap_syncs \
  t_dj3_diff_failopen \
  t_dj4_deleted_file_overlap \
  t_dj5_gitlink_overlap \
  t_r1_same_repo_resolves \
  t_r2_foreign_still_legacy \
  t_r3_same_repo_unreviewed_denies \
  t_h1_help_forms_pass_through \
  t_h2_mixed_and_quoted_still_run \
  t_d1_disarm_passes_through \
  t_d2_disarm_lookalikes_still_run \
  t_d3_disarm_hint \
  t_d4_review_deny_disarm_hint \
  t_d5_every_deny_uses_helper \
  t_sh1_hold_no_go \
  t_sh2_go_other_pr \
  t_sh3_go_other_flags \
  t_sh4_exact_go_allows \
  t_sh5_go_only_in_non_human_records \
  t_sh6_transcript_unreadable \
  t_sh7_sidechain_human_go \
  t_sh8_older_go_then_newer_message \
  t_sh9_slash_record_on_dash_branch \
  t_sh10_chained_second_invocation \
  t_sh11_near_miss_number \
  t_sh12_prefix_of_the_go \
  t_sh13_subset_of_flags \
  t_sh14_redirection_normalized \
  t_sh15_session_on_main \
  t_sh16_head_unresolvable \
  t_sh17_rest_merge_spelling \
  t_sh18_text_block_content \
  t_sh19_no_hold_unchanged \
  t_sh20_disarm_and_help_pass \
  t_sh21_targetless_merge_uses_cwd_branch \
  t_sh22_noncanonical_go_text \
  t_sh23_slash_branch_held \
  t_sh24_bypass_spellings_fail_closed \
  t_sh25_mid_turn_messages \
  t_sh26_go_grammar \
  t_sh27_go_skips_the_sync \
  t_sh28_monitor_tool \
  t_sh29_other_branch_hold_does_not_block \
  t_sh30_go_grammar_accepts \
  t_sh31_mentions_pass \
  t_sh32_string_executors \
  t_sh33_normalised_spellings \
  t_sh34_flag_values \
  t_sh35_cd_literal_resolves \
  t_sh36_xargs_unresolvable \
  t_sh37_graphql_enqueue \
  t_sh38_non_git_cwd \
  t_sh39_unreadable_record \
  t_sh40_monitor_matcher_registered \
  t_sh41_backslash_command_is_linear \
  t_sh42_budget_runs_out \
  t_sh43_rest_merge_unheld \
  t_sh44_help_with_selector \
  t_sh45_long_command \
  t_sh46_lookups_stop_and_dedupe \
  t_sh47_executor_per_segment \
  t_sh48_no_perl \
  t_sh49_watchdog_without_timeout \
  t_sh50_selector_after_flag \
  t_sh51_pipeline_is_one_unit \
  t_sh52_no_perl_review_sync_selector \
  t_sh53_pr_level_repo_flag \
  t_sh54_here_string_without_space \
  t_sh55_graphql_in_heredoc \
  t_sh56_quoted_url_rest_merge \
  t_sh57_pin_from_the_held_checkout \
  t_sh58_unresolved_names_the_holds \
  t_sh59_no_perl_review_path_and_broken_tokenizer \
  t_sh59b_no_perl_same_repo_flag \
  t_sh60_wrapper_option_values \
  t_sh61_mentions_inside_executors \
  t_sh62_session_branch_cause \
  t_sh63_ready_undo_passes \
  t_sh64_multiline_paused_line \
  t_sh65_unclosed_blocks_are_linear \
  t_sh66_gate_json_reused \
  t_sh67_non_git_cwd_hook_repo \
  t_sh68_tokenizer_inside_the_budget; do
  "$_case"
  CASES=$((CASES + 1))
  _CASES_RUN+=("$_case")
done

# Structural check: every defined t_q* case function is in the list above (a case that is defined but never called asserts
# nothing, and the CASES floor cannot see it), and every t_q* name in the list is defined.
_defined_q="$(declare -F | awk '{print $3}' | grep -E '^t_q[0-9]' | sort || true)"
_listed_q="$(printf '%s\n' "${_CASES_RUN[@]}" | grep -E '^t_q[0-9]' | sort || true)"
if [[ "$_defined_q" != "$_listed_q" ]]; then
  printf 'FATAL: anti-vacuity: the t_q* case list differs from the defined t_q* functions:\n%s\n' \
    "$(diff <(printf '%s\n' "$_defined_q") <(printf '%s\n' "$_listed_q") || true)" >&2
  exit 1
fi

echo
echo "PASS=$PASS FAIL=$FAIL TOTAL=$TOTAL CASES=$CASES"
# Anti-vacuity floor (ADR-193): the bound is a literal directly above its `if`,
# and the report is printf + exit, not a helper the floor exists to backstop.
EXPECTED_CASES=166
if [[ "$CASES" -lt "$EXPECTED_CASES" ]]; then
  printf 'FATAL: anti-vacuity: %d case(s) executed, floor is %d. The suite ran but did not assert what it claims to.\n' \
    "$CASES" "$EXPECTED_CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
