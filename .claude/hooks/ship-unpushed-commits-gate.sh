#!/usr/bin/env bash
# PreToolUse(Bash) hook: blocks `gh pr merge` when local commits are not pushed
# to origin/<branch>.
#
# wg-ship-push-before-merge — counts `git rev-list origin/<branch>..HEAD` and
# denies the tool call when non-zero. Closes the fail-open class that produced
# the #3624 → #3627 → #3630 incident chain, where 2 of 5 local commits never
# reached origin and the squash-merge consumed only the pushed planning files.
#
# Contract-inherited PreToolUse(Bash) input shape (sibling-hook parity, 2026-05-12):
#   .tool_input.command  (string) — the bash command string
#   .cwd                 (string) — absolute path to the working directory
#   .tool_name           ("Bash") — confirms matcher dispatched correctly
# Shape verified by parity with the existing PreToolUse(Bash) hooks
# (pre-merge-rebase.sh, guardrails.sh, worktree-write-guard.sh, etc.) — any
# drift would have visibly broken those production-fired hooks first.
#
# Fail-open conditions (exit 0 silently):
#   - hook input lacks .cwd or path is not an absolute existing directory
#   - not in a git work-tree (bare repo context)
#   - branch is main / master / detached HEAD
#   - branch name fails refname validation (defense against argument injection)
#   - no upstream tracking ref (origin/<branch> does not exist; branch never pushed)
#
# Fail-closed conditions (deny + emit_incident):
#   - git fetch origin <branch> fails — cannot verify state against a stale
#     tracking ref, and silent-miss is the exact class this gate exists to
#     prevent. The deny prompts the operator to fetch + push manually.
#   - git rev-list origin/<branch>..HEAD --count > 0
#
# Hook ordering: this hook is wired AFTER pre-merge-rebase.sh in
# .claude/settings.json so that any auto-sync push performed by the rebase
# hook has already updated the upstream tracking ref by the time this gate
# runs. T11 in the test file enforces the ordering.

set -eo pipefail
# -u (nounset) omitted: hook failure paths must return JSON, not crash silently.

# shellcheck source=lib/incidents.sh
# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/lib/incidents.sh"

# shellcheck source=lib/hook-input.sh
# FAIL-HARD (no `|| true`): a fail-soft source leaves hook_parse_input
# undefined, the hook dies at the call under `set -e`, prints nothing, exits
# non-zero, and the tool proceeds — defect 2 of #7164, reintroduced one line
# above where every test points.
# shellcheck disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/lib/hook-input.sh"

# The source above is fail-hard, but 12 of the 20 hooks run `set -uo pipefail`
# WITHOUT -e. There a missing helper makes hook_parse_input return 127, `!`
# inverts that to true, the response functions are 127 too, and the hook reaches
# `exit 0` — a clean pass-through with no row and no prompt, which is defect 2
# reintroduced by a broken deploy. Assert it explicitly instead of relying on -e.
if ! declare -f hook_parse_input >/dev/null 2>&1; then
  echo "[ship-unpushed-commits-gate] hook-input helper missing — guards did NOT run for this call" >&2
  exit 0
fi

# Shared context-sanitize lib (#10395). When it is unreadable the same-name
# fallback carries this site's pre-change strip set (C0 minus \t\n, DEL, plus
# the LS/PS sed) — never weaker than today.
_ctx_lib="$(dirname "${BASH_SOURCE[0]}")/lib/context-sanitize.sh"
# shellcheck source=/dev/null
[[ -r "$_ctx_lib" ]] && . "$_ctx_lib" || true
declare -F soleur_ctx_sanitize_lines >/dev/null 2>&1 \
  || soleur_ctx_sanitize_lines() { LC_ALL=C tr -d '\000-\010\013-\037\177' | LC_ALL=C sed -e $'s/\xe2\x80\xa8//g' -e $'s/\xe2\x80\xa9//g'; }

INPUT=$(cat)
# Single jq fork, and NO shell evaluation of hook input. Halves hot-path
# overhead vs. two forks. The previous comment claimed `@sh` quoting blocked
# command injection through this surface; that held only for a STRING value —
# an ARRAY .tool_input.command became a command eval ran (#7164).
# Parse hook stdin WITHOUT shell evaluation (ADR-156: stdin is
# model-controlled and untrusted). A non-string field is surfaced, never
# coerced — coercion closes the RCE and leaves the guards evaded (#7164).
# ADR-157: a hook that cannot fully parse its input asks. The exit lives
# HERE, at the call site, not inside the library.
if ! hook_parse_input "$INPUT"; then
  hook_input_report "ship-unpushed-commits-gate"
  hook_input_should_ask && { hook_input_emit_ask "ship-unpushed-commits-gate"; exit 0; }
  exit 0
fi
CMD="$HOOK_CMD"
WORK_DIR="$HOOK_CWD"
: "${CMD:=}"
: "${WORK_DIR:=}"

# Return 0 when the raw command contains an executable simple command whose
# argv carries consecutive `gh pr merge` words, 1 when the shell lexer proves
# no such record, and 2 when lexing is unavailable/inconclusive. The lexer
# dequotes command names, follows substitutions and unquoted heredoc bodies,
# and re-lexes shell -c/eval payloads; the regex trigger below cannot model
# those execution positions. Text-producing arguments in common non-executing
# utilities are ignored to preserve the documentation false-positive contract.
command_merge_lexed() {
  local cmd="$1"
  local lexer embedded_merge_re
  lexer="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." 2>/dev/null && pwd)/plugins/soleur/hooks/lib/shell-argv.pl"
  command -v perl >/dev/null 2>&1 && [[ -r "$lexer" ]] || return 2
  embedded_merge_re="(^|[[:space:]])[\"']?gh[\"']?[[:space:]]+[\"']?pr[\"']?[[:space:]]+[\"']?merge([[:space:]\"']|$)"

  local -a items=()
  local x n i argc pair_end w ai first base a b c
  while IFS= read -r -d '' x; do items+=("$x"); done \
    < <(_rc=0; printf '%s' "$cmd" 2>/dev/null | perl "$lexer" 2>/dev/null || _rc=$?; printf 'RC\0%s\0' "$_rc")
  n=${#items[@]}
  (( n >= 2 )) || return 2
  [[ "${items[$((n - 2))]}" == "RC" && "${items[$((n - 1))]}" == "0" ]] || return 2

  i=0
  local saw_ok=0
  while (( i < n - 2 )); do
    if [[ "${items[$i]}" == "C" ]] && (( i + 2 < n - 2 )) \
       && [[ "${items[$((i + 2))]}" =~ ^[1-9][0-9]*$ ]]; then
      argc=${items[$((i + 2))]}
      pair_end=$((i + 3 + argc * 2))
      (( pair_end <= n - 2 )) || return 2
      first="${items[$((i + 4))]}"
      base="${first##*/}"
      case "$base" in
        echo|printf|grep|rg|cat|sed|awk|perl|jq|git|test|true|false)
          i=$pair_end; continue ;;
      esac
      for (( w = 0; w < argc; w++ )); do
        ai=$((i + 4 + w * 2))
        a="${items[$ai]}"
        # Wrapper payloads such as env -S carry the shell string as one argv
        # word, so the inner gh/pr/merge tokens are not separate records.
        if [[ "$a" =~ $embedded_merge_re ]]; then
          return 0
        fi
        if (( w + 2 < argc )); then
          b="${items[$((ai + 2))]}"; c="${items[$((ai + 4))]}"
          a="${a##*/}"
          if [[ "$a" == "gh" && "$b" == "pr" && "$c" == "merge" ]]; then
            return 0
          fi
        fi
      done
      i=$pair_end
    elif [[ "${items[$i]}" == "OK" && $i -eq $((n - 3)) ]]; then
      saw_ok=1
      break
    else
      return 2
    fi
  done
  (( saw_ok == 1 )) || return 2
  return 1
}

# Word-boundary anchored regex prevents false positives on substrings like
# `echo "gh pr merge example"`. The trigger enumeration covers shell execution
# positions (chains, pipes, substitutions, groups, control words, and common
# launchers) plus global gh flags. scans $SCAN (commit bodies/heredocs stripped
# — see lib/incidents.sh) so a commit message documenting `gh pr merge` is not
# mistaken for one (#5192).
SCAN=$(strip_command_bodies "$CMD")
# Trigger grammar follows the reviewed sibling enumeration in
# ship-kb-archive-gate.sh: pipes, substitutions, brace groups, control words,
# and common argument-taking launchers are execution positions too. The strict
# orchestrated-child arm below still decides whether the shape is bindable.
_MERGE_BOUNDARY='(^|&&|\|\||\||;|\(|`|\{|&|[[:space:]]--[[:space:]])'
_MERGE_PREFIX='(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]&#|;()]+|if|while|until|then|do|elif|else|!|time|command|builtin|exec|nohup|'"${SOLEUR_RTK_RE:-RTK_UNPROVISIONED_10248}"')[[:space:]]+)*((sudo|env|timeout|nice|stdbuf|ionice|setsid|xargs|watch|flock|doas|pkexec)([[:space:]]+[^[:space:];&|()]+)*[[:space:]]+)?'
_GH_GFLAGS='([[:space:]]+(--?[A-Za-z0-9-]+(=[^[:space:]]+)?|-R[^[:space:]]+)([[:space:]]+[^-[:space:]][^[:space:]]*)?)*'
GH_MERGE_SHAPE="gh${_GH_GFLAGS}[[:space:]]+pr[[:space:]]+merge([[:space:]]|$)"
MERGE_TRIGGERED=0
if grep -qE "${_MERGE_BOUNDARY}[[:space:]]*${_MERGE_PREFIX}${GH_MERGE_SHAPE}" <<<"$SCAN"; then
  MERGE_TRIGGERED=1
else
  MERGE_LEX_RC=0
  command_merge_lexed "$CMD" || MERGE_LEX_RC=$?
  if [[ "$MERGE_LEX_RC" -eq 0 ]]; then
    MERGE_TRIGGERED=1
  elif [[ "$MERGE_LEX_RC" -eq 2 && "$CMD" == *gh* && "$CMD" == *merge* ]]; then
    # A lexer bound/crash is inconclusive; a raw mention then fails closed.
    MERGE_TRIGGERED=1
  fi
fi
if [[ "$MERGE_TRIGGERED" -eq 0 ]]; then
  exit 0
fi
# Disarm pass-through (#13441): `gh pr merge <N> --disable-auto` merges nothing, and review-evidence-comment.md
# requires it BEFORE pushing a CI fix, i.e. exactly while commits are unpushed. Judged on the RAW $CMD, and only
# when the WHOLE command is disarms (lib/incidents.sh merge_disarm_only); anything else keeps the gate live.
if merge_disarm_only "$CMD"; then
  exit 0
fi

# Validate WORK_DIR: absolute path AND existing directory. Defense against
# argument injection — `git -C "-x"` would treat the arg as a flag (CWE-88).
if [[ "$WORK_DIR" != /* ]] || [[ ! -d "$WORK_DIR" ]]; then
  exit 0
fi
# --is-inside-work-tree returns non-zero outside a repo AND in a bare-repo
# context, subsuming a separate `rev-parse --git-dir` check.
if [[ "$(git -C "$WORK_DIR" rev-parse --is-inside-work-tree 2>/dev/null)" != "true" ]]; then
  exit 0
fi

# `symbolic-ref --short -q HEAD` returns the branch name and exits non-zero
# on detached HEAD (vs. `rev-parse --abbrev-ref HEAD` which returns literal
# "HEAD" and exits zero). The non-zero exit makes the empty-string fallthrough
# unambiguous across git versions.
CURRENT_BRANCH=$(git -C "$WORK_DIR" symbolic-ref --short -q HEAD 2>/dev/null || echo "")
if [[ -z "$CURRENT_BRANCH" ]] || [[ "$CURRENT_BRANCH" == "main" ]] || [[ "$CURRENT_BRANCH" == "master" ]]; then
  exit 0
fi
# Refname validation: defense against argument injection into git fetch /
# rev-list. Git's check-ref-format disallows leading `-`, but a manually
# crafted ref could bypass that. Allow only standard refname characters.
if [[ ! "$CURRENT_BRANCH" =~ ^[A-Za-z0-9._/-]+$ ]] || [[ "$CURRENT_BRANCH" == -* ]]; then
  exit 0
fi

# No upstream tracking ref → branch was never pushed → out of this gate's
# scope (gh pr merge against a never-pushed branch fails earlier with a
# clearer error than anything we could emit).
if ! git -C "$WORK_DIR" rev-parse --verify "origin/$CURRENT_BRANCH" >/dev/null 2>&1; then
  exit 0
fi

# Refresh remote-tracking ref. Redirect BOTH stdout and stderr (learning
# 2026-03-03: git fetch prints progress to stderr; mixing with hook JSON
# corrupts the harness-side `jq` parse).
#
# Fail-CLOSED: a fetch failure means the local view of origin/<branch>
# cannot be trusted, and the bug this gate exists to prevent IS the silent-
# miss class. Failing-open here re-introduces the regression window. The
# deny prompts the operator to retry the fetch (which usually surfaces the
# underlying network issue) and re-issue.
if ! git -C "$WORK_DIR" fetch --no-tags origin "$CURRENT_BRANCH" >/dev/null 2>&1; then
  emit_incident "wg-ship-push-before-merge" deny \
    "Before \`gh pr merge\`, all local commits MUST be" "$CMD"
  jq -n --arg branch "$CURRENT_BRANCH" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: ("BLOCKED: `git fetch origin " + $branch + "` failed; cannot verify unpushed commits against a stale tracking ref. Run `git fetch origin " + $branch + " && git push` manually, then re-issue.")
    }
  }'
  exit 0
fi

# Count unpushed commits. --count returns a single integer; empty range
# returns 0, no error.
UNPUSHED_COUNT=$(git -C "$WORK_DIR" rev-list "origin/${CURRENT_BRANCH}..HEAD" --count 2>/dev/null || echo 0)
UNPUSHED_COUNT=${UNPUSHED_COUNT:-0}

if [[ "$UNPUSHED_COUNT" -le 0 ]]; then
# Orchestrated-child scope gate: when this worktree is a feature-orchestrator
# child, recompute the merge diff at the exact merge boundary. The verifier
# reads only .soleur/orchestrated-child.json plus git; missing metadata was
# already impossible for a well-formed child, and verifier failure is a hard
# merge stop rather than a warning.
ORCHESTRATED_METADATA="$WORK_DIR/.soleur/orchestrated-child.json"
SCOPE_VERIFIER="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." 2>/dev/null && pwd)/plugins/soleur/skills/feature-orchestrator/scripts/verify-orchestrated-scope.mjs"
if [[ "$CURRENT_BRANCH" == feat-orc-* ]] && [[ ! -f "$ORCHESTRATED_METADATA" ]]; then
  emit_incident "wg-ship-push-before-merge" deny     "Orchestrated child metadata MUST be present" "$CMD"
  jq -n '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: "BLOCKED: deterministic feature-orchestrator branch lacks .soleur/orchestrated-child.json. Missing control-plane metadata is fail-closed; do not merge or reinterpret the branch as un-orchestrated."
    }
  }'
  exit 0
fi
if [[ -f "$ORCHESTRATED_METADATA" ]]; then
  SCOPE_OUT="$WORK_DIR/.soleur/orchestrated-scope-verification.json"
  # Static counting cannot prove which merge a chained or substituted shell
  # command will execute (global gh flags can move `pr merge` out of the
  # literal shape). Orchestrated children therefore get one unchained command.
  # Inspect RAW input for control/execution syntax: double quotes strip from
  # SCAN, but command substitution still executes inside them.
  COMMAND_SHAPE_UNSAFE=0
  # The one bindable orchestrated merge is canonical from the first command
  # word. Environment assignments and launchers (`env -C`, `GIT_DIR`, `sudo -D`,
  # timeout/nohup/time) can retarget repository resolution even when they do not
  # name -R/--repo, so none of them may precede `gh`.
  if [[ ! "$CMD" =~ ^[[:space:]]*gh[[:space:]]+pr[[:space:]]+merge[[:space:]]+[0-9]+([[:space:]]|$) ]]; then
    COMMAND_SHAPE_UNSAFE=1
  fi
  # shellcheck disable=SC2016  # the command-substitution marker is literal data
  if [[ "$CMD" == *$'\n'* || "$CMD" == *";"* || "$CMD" == *"&"* || "$CMD" == *"|"* || "$CMD" == *'`'* || "$CMD" == *'$('* || "$CMD" == *"<("* || "$CMD" == *">("* || "$CMD" == *"'"* || "$CMD" == *'"'* || "$CMD" == *"\\"* || "$CMD" == *'$'* || "$CMD" == *"*"* || "$CMD" == *"?"* || "$CMD" == *"["* || "$CMD" == *"]"* || "$CMD" == *"{"* || "$CMD" == *"}"* ]]; then
    COMMAND_SHAPE_UNSAFE=1
  fi
  # Repo selectors make the local `gh pr view` binding meaningless: the gate
  # would inspect this repository while gh merged another one.
  if grep -qE '(^|[[:space:]])-[A-Za-z]*R' <<<"$CMD" \
    || grep -qE '(^|[[:space:]])(--repo(=[^[:space:]]+)?|GH_REPO=[^[:space:]]*|GH_HOST=[^[:space:]]*)([[:space:]]|$)' <<<"$CMD"; then
    COMMAND_SHAPE_UNSAFE=1
  fi
  MERGE_INVOCATION_COUNT=0
  if [[ "$COMMAND_SHAPE_UNSAFE" -eq 0 ]]; then
    MERGE_INVOCATION_COUNT=$(printf '%s
' "$CMD" | grep -oE 'gh[[:space:]]+pr[[:space:]]+merge([[:space:]]|$)' 2>/dev/null | awk 'END {print NR}' || true)
  fi
  PR_NUMBER=""
  if [[ "$MERGE_INVOCATION_COUNT" -eq 1 ]]; then
    PR_NUMBER=$(printf '%s
' "$CMD" | sed -nE 's/.*gh[[:space:]]+pr[[:space:]]+merge[[:space:]]+([0-9]+)([[:space:]]|$).*/\1/p' | head -1)
  fi
  PR_VIEW=""
  PR_HEAD=""
  PR_BRANCH=""
  if [[ "$PR_NUMBER" =~ ^[0-9]+$ ]]; then
    PR_VIEW=$(cd "$WORK_DIR" 2>/dev/null && gh pr view "$PR_NUMBER" --json headRefName,headRefOid,baseRefName 2>/dev/null || true)
    if [[ -n "$PR_VIEW" ]]; then
      PR_HEAD=$(printf '%s' "$PR_VIEW" | jq -r '.headRefOid // ""' 2>/dev/null || echo "")
      PR_BRANCH=$(printf '%s' "$PR_VIEW" | jq -r '.headRefName // ""' 2>/dev/null || echo "")
      PR_BASE=$(printf '%s' "$PR_VIEW" | jq -r '.baseRefName // ""' 2>/dev/null || echo "")
    fi
  fi
  LOCAL_HEAD=$(git -C "$WORK_DIR" rev-parse HEAD 2>/dev/null || echo "")
  if [[ "$COMMAND_SHAPE_UNSAFE" -eq 1 || "$MERGE_INVOCATION_COUNT" -ne 1 || -z "$PR_VIEW" || "$PR_HEAD" != "$LOCAL_HEAD" || "$PR_BRANCH" != "$CURRENT_BRANCH" || "$PR_BASE" != "main" ]]; then
    emit_incident "wg-ship-push-before-merge" deny       "Orchestrated child PR/head binding MUST verify" "$CMD"
    jq -n '{
      hookSpecificOutput: {
        hookEventName: "PreToolUse",
        permissionDecision: "deny",
        permissionDecisionReason: "BLOCKED: orchestrated-child merge target could not be bound exactly once to this branch, pushed head, and main base through gh pr view. Run one merge command at a time; do not merge or chain another target."
      }
    }'
    exit 0
  fi
  if ! (cd "$WORK_DIR" 2>/dev/null && node "$SCOPE_VERIFIER" --metadata-file "$ORCHESTRATED_METADATA" --from-git --out "$SCOPE_OUT" >/dev/null 2>&1); then
    emit_incident "wg-ship-push-before-merge" deny       "Orchestrated child scope verification MUST pass" "$CMD"
    jq -n '{
      hookSpecificOutput: {
        hookEventName: "PreToolUse",
        permissionDecision: "deny",
        permissionDecisionReason: "BLOCKED: orchestrated-child scope verification failed or could not be computed at the merge boundary. Do not merge; write a failed-permanent orchestrator receipt naming scope-containment-violation and reconcile the child diff."
      }
    }'
    exit 0
  fi
fi

  # Sibling-convention silent exit on pass — additionalContext on every
  # gh pr merge is noise, not signal.
  exit 0
fi

# Cap commit list at 10 entries and 80 chars/line. Sanitize:
#   - C0 control bytes except \t and \n (CWE-117 log injection)
#   - DEL (0x7f)
#   - Unicode line / paragraph separators U+2028 / U+2029 (CWE-117; see
#     knowledge-base learning on unicode-line-separator log injection)
#   - Long subjects truncated to defend against CWE-532 secret leakage in
#     `WIP: testing with SUPABASE_KEY=...` commit titles rendered to the
#     operator transcript.
# 50-char rule-text prefix gate enforced by lib/incidents.sh; matched by T12.
COMMIT_LIST=$(git -C "$WORK_DIR" log "origin/${CURRENT_BRANCH}..HEAD" --oneline 2>/dev/null \
  | head -10 \
  | soleur_ctx_sanitize_lines \
  | awk '{ if (length($0) > 80) print substr($0,1,79)"…"; else print $0 }')

emit_incident "wg-ship-push-before-merge" deny \
  "Before \`gh pr merge\`, all local commits MUST be" "$CMD"

jq -n \
  --arg n "$UNPUSHED_COUNT" \
  --arg branch "$CURRENT_BRANCH" \
  --arg commits "$COMMIT_LIST" \
  '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: ("BLOCKED: " + $n + " local commit(s) not pushed to origin/" + $branch + ". Run the ship Phase 6 secret scan first (bash \"${CLAUDE_PLUGIN_ROOT}/skills/ship/scripts/prepush-secret-scan.sh\", Bash timeout 400000; exit 0 or 43 continue, anything else STOP), then `git push`, before queuing auto-merge.\n\nUnpushed commits:\n" + $commits)
    }
  }'
exit 0
