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
# Fail-open conditions (exit 0; silent unless noted):
#   - hook input lacks .cwd or path is not an absolute existing directory
#   - not in a git work-tree (bare repo context)
#   - branch is main / master / detached HEAD
#   - branch name fails refname validation (defense against argument injection)
#   - no upstream tracking ref (origin/<branch> does not exist): the branch was
#     never pushed, OR its remote branch was deleted and `git fetch --prune`
#     (which cleanup-merged runs) removed the tracking ref. The second is a known
#     residual (CTO ruling F5, fork B): after a squash merge no ref marks the
#     branch's commits as delivered, so a count would call every merged commit
#     stranded. pre-merge-rebase.sh still stops its sync from pushing the
#     deleted branch back (it reads the configured upstream, which only `push -u`
#     writes; a branch pushed without -u and then pruned is its residual).
#   - git fetch origin <branch> fails AND `git ls-remote --exit-code origin
#     refs/heads/<branch>` exits 2 (the remote branch is gone: PR merged or
#     branch deleted) AND the merge trigger is inconclusive (lexer rc 3, the
#     stdin-shell arm, or lexer rc 2 + raw mention) AND every local commit is on
#     an origin/* tracking ref (`rev-list HEAD --not --remotes=origin` is 0)
#     AND this is not an orchestrated child —
#     allowed with a stderr note and a `warn` incident row
#
# Fail-closed conditions (deny + emit_incident):
#   - git fetch origin <branch> fails and the remote branch is gone (ls-remote
#     rc 2): on an inconclusive trigger an orchestrated child gets the
#     control-plane deny (a definite merge denies below anyway); otherwise any
#     local commit on no origin/* tracking ref (`rev-list HEAD --not --remotes=origin`),
#     or a count that cannot be read, denies naming the stranded commits;
#     otherwise a definite merge denies.
#     Nothing is left to merge and a push would recreate the branch, so these
#     denies name the origin/main worktree recovery, never `git push`.
#   - git fetch origin <branch> fails and ls-remote exits anything but 2 (rc 0,
#     a timeout 124, a read failure 128) — cannot verify state against a stale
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

# _deny_json <reason-jq-expr> <tail-jq-expr|''> [jq --arg ...] — the ONE place this hook builds a deny
# (F4). Every refusal carries lib/incidents.sh merge_disarm_hint's sentence when $CMD has `--disable-auto`,
# so a refused piped, chained or `$PR` disarm learns the bare form from whichever deny refused it, not only
# the unpushed-commits one (r13707 P1). Reason, hint, then the tail (the unpushed commit list). Both
# expressions read the caller's --arg names; a hint failure costs the hint, never the deny.
# T17d asserts no permissionDecisionReason exists outside this body.
_deny_json() {
  # FR-8: a one-argument call still denies: shift only what is there (a bare `shift 2` would fail and
  # leave the reason expression in "$@" as a jq argument).
  local expr="$1" tail="${2:-}"
  shift "$(( $# < 2 ? $# : 2 ))"
  [[ -n "$tail" ]] || tail='""'
  jq -n "$@" \
    --arg trigger_arm "${MERGE_TRIGGER_ARM:-unknown}" \
    --arg disarm_hint "$(merge_disarm_hint "$CMD" 2>/dev/null || true)" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: ("[trigger: " + $trigger_arm + "] " + ('"$expr"') + $disarm_hint + ('"$tail"'))
    }
  }'
}

# Return 0 when the raw command contains an executable simple command whose
# argv carries consecutive `gh pr merge` words, 1 when the shell lexer proves
# no such record, and 2 when lexing is unavailable/inconclusive. The lexer
# dequotes command names, follows substitutions and unquoted heredoc bodies,
# and re-lexes shell -c/eval payloads; the regex trigger below cannot model
# those execution positions. Text-producing arguments in common non-executing
# utilities are ignored to preserve the documentation false-positive contract.
glob_name_matches() {
  local pattern="$1" candidate
  shift
  [[ "$pattern" == *"*"* || "$pattern" == *"?"* || "$pattern" == *"["* ]] || return 1
  for candidate in "$@"; do
    # shellcheck disable=SC2053 # intentional glob-pattern capability match
    [[ "$candidate" == $pattern ]] && return 0
  done
  return 1
}

_has_merge_words() {
  local s="$1"
  [[ "$s" =~ (^|[^A-Za-z0-9_-]|:-)gh([^A-Za-z0-9_-]|$) ]] \
    && [[ "$s" =~ (^|[^A-Za-z0-9_-]|:-)pr([^A-Za-z0-9_-]|$) ]] \
    && [[ "$s" =~ (^|[^A-Za-z0-9_-]|:-)merge([^A-Za-z0-9_-]|$) ]]
}

command_merge_lexed() {
  local cmd="$1"
  local depth="${2:-0}"
  local lexer embedded_merge_re
  lexer="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." 2>/dev/null && pwd)/plugins/soleur/hooks/lib/shell-argv.pl"
  command -v perl >/dev/null 2>&1 && [[ -r "$lexer" ]] || return 2
  # Inline-code and wrapper payload text is not split into shell argv by the
  # host interpreter. Any ordered merge text inside such a payload is a
  # candidate: host languages accept many delimiters (/, [], comma-like qword
  # delimiters, sed/perl/ruby quoting forms) that a boundary allowlist cannot
  # enumerate safely.
  embedded_merge_re="gh.*pr[[:space:]]+merge"

  local -a items=()
  local x n i argc pair_end w ai first base a embedded_ok inline_code git_inline_exec git_scan git_sub_pos first_index first_ai first_ff brace_exp_seen shell_pos si sw
  local a0 a1 a2 f0 f1 f2 a0base fw ff gh_seen gh_just_set gh_non_merge x_before x_after_gh pr_scope pr_repo_value gh_repo_pending gh_first_operand x_operand glob_before brace_word record_text nw nested nested_rc env_long shell_seen shell_has_c shell_cluster shell_o_values embedded_norm source_exec_pos source_scan cmd_merge_evidence first_merge_evidence env_pos env_ai normalized_cmd shell_unordered_evidence merge_evidence iw xi xpos scan_text scan_has_brace_exp is_brace_exp

  if (( depth == 0 )); then
    scan_text="${SCAN:-}"
  else
    scan_text=$(strip_command_bodies "$cmd")
  fi
  scan_has_brace_exp=0
  if [[ "$scan_text" =~ \{[^\{\}\;\|\&]*(,|\.\.)[^\{\}\;\|\&]*\} ]]; then
    scan_has_brace_exp=1
  fi

  cmd_merge_evidence=0
  _has_merge_words "$cmd" && cmd_merge_evidence=1
  normalized_cmd="$cmd"
  normalized_cmd=${normalized_cmd//\\_/ }
  normalized_cmd=${normalized_cmd//$'\r'/}
  normalized_cmd=${normalized_cmd//$'\\\n'/}
  normalized_cmd=${normalized_cmd//\\/}
  normalized_cmd=${normalized_cmd//\'/}
  normalized_cmd=${normalized_cmd//\"/}
  shell_unordered_evidence=0
  _has_merge_words "$normalized_cmd" && shell_unordered_evidence=1
  merge_evidence=0
  (( cmd_merge_evidence == 1 || shell_unordered_evidence == 1 )) && merge_evidence=1

  while IFS= read -r -d '' x; do items+=("$x"); done \
    < <(_rc=0; printf '%s' "$cmd" 2>/dev/null | perl "$lexer" 2>/dev/null || _rc=$?; printf 'RC\0%s\0' "$_rc")
  n=${#items[@]}
  (( n >= 2 )) || return 2
  if [[ "${items[$((n - 2))]}" == "RC" ]]; then
    [[ "${items[$((n - 1))]}" == "0" ]] || return 3
  else
    return 2
  fi

  i=0
  local saw_ok=0
  while (( i < n - 2 )); do
    if [[ "${items[$i]}" == "C" ]] && (( i + 2 < n - 2 )) \
       && [[ "${items[$((i + 2))]}" =~ ^[1-9][0-9]*$ ]]; then
      argc=${items[$((i + 2))]}
      pair_end=$((i + 3 + argc * 2))
      (( pair_end <= n - 2 )) || return 2
      first_index=0
      first=""
      while (( first_index < argc )); do
        first_ai=$((i + 4 + first_index * 2))
        first="${items[$first_ai]}"
        [[ "$first" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || break
        first_index=$((first_index + 1))
      done
      (( first_index < argc )) || { i=$pair_end; continue; }
      base="${first##*/}"
      first_ff="${items[$((first_ai - 1))]}"
      case "$base" in
        echo|printf|grep|cat|jq|test|true|false)
          if [[ "$first_ff" != *x* ]]; then
            i=$pair_end; continue
          fi ;;
      esac
      # A command-position expansion may evaluate to the whole invocation
      # (`M="gh pr merge"; $M`, `${M:-gh pr merge}`, or IFS-joined words).
      # That is undecidable without raw-text evidence, so require the ordered
      # gh/pr/merge evidence in either the command or the expansion word and
      # let the strict arm reject the non-canonical shape.
      first_merge_evidence=0
      _has_merge_words "$first" && first_merge_evidence=1
      if [[ "$first_ff" == *x* ]] && (( merge_evidence == 1 || first_merge_evidence == 1 )); then
        MERGE_TRIGGER_ARM=lex-expansion
        return 0
      fi

      embedded_ok=0
      case "$base" in
        env|xargs|sudo|doas|timeout|nice|stdbuf|ionice|setsid|watch|flock|pkexec|command|builtin|exec|nohup|time|bash|sh|zsh|dash|ksh|awk|gawk|mawk|nawk|sed|source|trap|.)
          embedded_ok=1 ;;
        perl|perl[0-9]*|ruby|ruby[0-9]*)
          inline_code=0
          for (( w = 1; w < argc; w++ )); do
            ai=$((i + 4 + w * 2))
            [[ "${items[$ai]}" != --* && "${items[$ai]}" == -*[eE]* ]] && inline_code=1
          done
          (( inline_code == 1 )) && embedded_ok=1 ;;
        node|nodejs|node[0-9]*|nodejs[0-9]*)
          inline_code=0
          for (( w = 1; w < argc; w++ )); do
            ai=$((i + 4 + w * 2))
            case "${items[$ai]}" in -e|--eval|-e=*|--eval=*|-p|--print|-p=*|--print=*) inline_code=1 ;; esac
            [[ "${items[$ai]}" != --* && "${items[$ai]}" == -*[ep]* ]] && inline_code=1
          done
          (( inline_code == 1 )) && embedded_ok=1 ;;
        python|python[0-9]*)
          inline_code=0
          for (( w = 1; w < argc; w++ )); do
            ai=$((i + 4 + w * 2))
            case "${items[$ai]}" in -c|--command|-c=*|--command=*) inline_code=1 ;; esac
            [[ "${items[$ai]}" != --* && "${items[$ai]}" == -*c* ]] && inline_code=1
          done
          (( inline_code == 1 )) && embedded_ok=1 ;;
        php|php[0-9]*)
          inline_code=0
          for (( w = 1; w < argc; w++ )); do
            ai=$((i + 4 + w * 2))
            [[ "${items[$ai]}" == -r || "${items[$ai]}" == -r?* ]] && inline_code=1
          done
          (( inline_code == 1 )) && embedded_ok=1 ;;
      esac

      for (( w = 0; w < argc; w++ )); do
        ai=$((i + 4 + w * 2))
        iw="${items[$ai]##*/}"
        if glob_name_matches "$iw" perl ruby; then
          iw=perl
        elif glob_name_matches "$iw" python python3; then
          iw=python
        elif glob_name_matches "$iw" node bun; then
          iw=node
        elif glob_name_matches "$iw" php; then
          iw=php
        elif glob_name_matches "$iw" git; then
          iw=git
        elif glob_name_matches "$iw" rg; then
          iw=rg
        elif glob_name_matches "$iw" awk gawk mawk nawk sed; then
          # shellcheck disable=SC2209 # canonicalize glob-capable awk/sed executor names
          iw=awk
        fi
        case "$iw" in
          git)
            git_inline_exec=0
            # Only `-c` before the first subcommand is git's global command-
            # line configuration. Text after `commit` (including `-m` values)
            # is documentation data, but global config is executable input even
            # when the subcommand itself is commit.
            git_sub_pos=0
            git_scan=$((w + 1))
            while (( git_scan < argc )); do
              xi=$((i + 4 + git_scan * 2))
              case "${items[$xi]}" in
                -C|-c|--git-dir|--work-tree|--namespace)
                  git_scan=$((git_scan + 2)) ;;
                --config-env=*|--exec-path=*|--git-dir=*|--work-tree=*|--namespace=*)
                  git_scan=$((git_scan + 1)) ;;
                --paginate|-p|--no-pager|-P|--no-replace-objects|--no-lazy-fetch|--no-optional-locks|--no-advice|--bare|--html-path|--man-path|--info-path|--exec-path|--version|-v|--help|-h)
                  git_scan=$((git_scan + 1)) ;;
                --|-*)
                  git_scan=$((git_scan + 1)) ;;
                *)
                  git_sub_pos=$git_scan
                  break ;;
              esac
            done
            for (( xpos = w + 1; xpos < argc; xpos++ )); do
              xi=$((i + 4 + xpos * 2))
              if (( git_sub_pos == 0 || xpos < git_sub_pos )); then
                case "${items[$xi]}" in -c|-c?*) git_inline_exec=1 ;; esac
              fi
              case "${items[$xi]}" in -x|--exec|--exec=*|foreach) git_inline_exec=1 ;; esac
            done
            (( git_inline_exec == 1 )) && embedded_ok=1 ;;
          rg)
            for (( xpos = w + 1; xpos < argc; xpos++ )); do
              xi=$((i + 4 + xpos * 2))
              case "${items[$xi]}" in --pre|--pre=*) embedded_ok=1 ;; esac
            done ;;
          awk|gawk|mawk|nawk|sed)
            embedded_ok=1 ;;
          perl|perl[0-9]*|ruby|ruby[0-9]*)
            for (( xpos = w + 1; xpos < argc; xpos++ )); do
              xi=$((i + 4 + xpos * 2))
              [[ "${items[$xi]}" != --* && "${items[$xi]}" == -*[eE]* ]] && embedded_ok=1
            done ;;
          python|python[0-9]*)
            for (( xpos = w + 1; xpos < argc; xpos++ )); do
              xi=$((i + 4 + xpos * 2))
              [[ "${items[$xi]}" != --* && "${items[$xi]}" == -*c* ]] && embedded_ok=1
            done ;;
          node|nodejs|node[0-9]*|nodejs[0-9]*|bun|bun[0-9]*)
            for (( xpos = w + 1; xpos < argc; xpos++ )); do
              xi=$((i + 4 + xpos * 2))
              case "${items[$xi]}" in -e|--eval|-e=*|--eval=*|-p|--print|-p=*|--print=*) embedded_ok=1 ;; esac
              [[ "${items[$xi]}" != --* && "${items[$xi]}" == -*[ep]* ]] && embedded_ok=1
            done ;;
          php|php[0-9]*)
            for (( xpos = w + 1; xpos < argc; xpos++ )); do
              xi=$((i + 4 + xpos * 2))
              [[ "${items[$xi]}" == -r || "${items[$xi]}" == -r?* ]] && embedded_ok=1
            done ;;
        esac
      done

      shell_seen=0
      shell_has_c=0
      for (( shell_pos = 0; shell_pos < argc; shell_pos++ )); do
        si=$((i + 4 + shell_pos * 2))
        sw="${items[$si]##*/}"
        glob_name_matches "$sw" bash sh zsh dash ksh && sw=bash
        case "$sw" in
          bash|sh|zsh|dash|ksh)
            # Mirror the shared lexer's runner_script option parser: only a
            # `-c` in the leading shell-option cluster is an inline script
            # selector. A positional `-c` after `--` or a script operand is
            # data, while stdin remains the shell's program source.
            shell_has_c=0
            w=$((shell_pos + 1))
            while (( w < argc )); do
              ai=$((i + 4 + w * 2))
              a="${items[$ai]}"
              if [[ "$a" == -- || "$a" == - ]]; then
                break
              elif [[ "$a" == --rcfile || "$a" == --init-file ]]; then
                w=$((w + 2))
                continue
              elif [[ "$a" == --?* ]]; then
                w=$((w + 1))
                continue
              elif [[ "$a" =~ ^[-+][A-Za-z]+$ ]]; then
                shell_cluster="${a:1}"
                [[ "$a" == -* && "$shell_cluster" == *c* ]] && shell_has_c=1
                shell_o_values="${shell_cluster//[^oO]/}"
                w=$((w + 1 + ${#shell_o_values}))
                continue
              fi
              break
            done
            if (( shell_has_c == 1 )); then
              embedded_ok=1
            else
              shell_seen=1
            fi ;;
        esac
      done

      # `source` and `.` are shell builtins, so wrapper detection must know
      # shell builtin dispatch rather than treating them as external commands.
      # `command` (except its query forms) and `builtin` execute builtin words
      # in-place; unlike env/timeout-style launchers they can therefore expose
      # a /dev or /proc operand as inline shell code.
      source_exec_pos=-1
      if [[ "$base" == "source" ]] || [[ "$base" == "." ]]; then
        source_exec_pos=0
      elif [[ "$base" == "command" ]] || [[ "$base" == "builtin" ]]; then
        source_scan=1
        while (( source_scan < argc )); do
          ai=$((i + 4 + source_scan * 2))
          a="${items[$ai]}"
          if [[ "$a" == "command" ]] || [[ "$a" == "builtin" ]] || [[ "$a" == "-p" ]] || [[ "$a" == "--" ]]; then
            source_scan=$((source_scan + 1))
            continue
          fi
          break
        done
        if (( source_scan < argc )); then
          [[ "$a" == "source" || "$a" == "." ]] && source_exec_pos=$source_scan
        fi
      fi
      if (( source_exec_pos >= 0 )) && (( merge_evidence == 1 )); then
        for (( xpos = source_exec_pos + 1; xpos < argc; xpos++ )); do
          xi=$((i + 4 + xpos * 2))
          ff="${items[$((xi - 1))]}"
          a="${items[$xi]}"
          if [[ "$a" == /dev/* || "$a" == /proc/* ]] || [[ "$ff" == *x* ]]; then
            MERGE_TRIGGER_ARM=lex-embedded
            return 0
          fi
        done
      fi

      gh_seen=0; gh_non_merge=0; x_before=0; x_after_gh=0; pr_scope=0; pr_repo_value=0; gh_repo_pending=0; gh_first_operand=0; x_operand=0; glob_before=0; brace_exp_seen=0; brace_word=0; record_text=""
      for (( w = 0; w < argc; w++ )); do
        ai=$((i + 4 + w * 2))
        ff="${items[$((ai - 1))]}"
        a="${items[$ai]}"
        is_brace_exp=0
        if [[ "$a" == *"{"*","*"}"* || "$a" == *"{"*".."*"}"* ]] \
          && { [[ "$ff" != *q* ]] || (( merge_evidence == 1 && scan_has_brace_exp == 1 )); }; then
          is_brace_exp=1
          brace_exp_seen=1
        fi
        [[ "$ff" != *q* && ( "$a" == "{" || "$a" == "}" ) ]] && brace_word=1
        record_text+="$a "
        if [[ "$a" == *"*"* || "$a" == *"?"* || "$a" == *"["* ]]; then
          glob_before=1
          if (( gh_seen == 1 && pr_scope == 1 )); then
            MERGE_TRIGGER_ARM=lex-glob
            return 0
          fi
        fi
        # Wrapper/interpreter payloads carry code as one argv word, so the
        # inner tokens are not separate records. Applications that merely
        # carry documentation (gh, bd, node/python/ruby script operands) do not
        # enable this check unless their own inline-code form is present.
        if (( embedded_ok == 1 )) && [[ "$a" =~ $embedded_merge_re ]]; then
          MERGE_TRIGGER_ARM=lex-embedded
          return 0
        fi
        # Quotes and backslashes inside a shell-evaluated payload are syntax
        # for the shell that payload is handed to, not literal data. Since the
        # payload itself is visible inline, normalize those concatenation
        # characters before applying the same ordered merge evidence check.
        embedded_norm="$a"
        embedded_norm=${embedded_norm//\\/}
        embedded_norm=${embedded_norm//\'/}
        embedded_norm=${embedded_norm//\"/}
        if (( embedded_ok == 1 )) && [[ "$embedded_norm" =~ gh[[:space:]]+pr[[:space:]]+merge ]]; then
          MERGE_TRIGGER_ARM=lex-embedded
          return 0
        fi
        # Executor operands may themselves be expansion words: launchers run
        # the expanded argv, and shell/interpreter inline-code flags evaluate
        # the expanded string. With raw merge evidence present, that operand
        # is inconclusive and must enter the fail-closed arm.
        if (( embedded_ok == 1 && w > 0 )) && [[ "$ff" == *x* ]] \
          && (( merge_evidence == 1 )); then
          MERGE_TRIGGER_ARM=lex-embedded
          return 0
        fi
        # source/. read shell code from their file operand. /dev/stdin or an
        # expanded process-substitution/fd operand can therefore carry piped
        # inline code even though no shell command word is present.
        if { [[ "$base" == "source" ]] || [[ "$base" == "." ]]; } && (( w > 0 )) \
          && (( merge_evidence == 1 )) \
          && { [[ "$a" == /dev/* || "$a" == /proc/* ]] || [[ "$ff" == *x* ]]; }; then
          MERGE_TRIGGER_ARM=lex-embedded
          return 0
        fi

        # A gh invocation may carry global flags or expansion words between
        # gh and pr. Once a gh word is visible, any later literal adjacent
        # `pr merge` pair is a merge candidate; the strict raw arm decides
        # whether it is the one canonical bindable shape. An x-flagged word
        # before that pair is likewise a candidate because it may be the gh
        # word or a global flag/value. If no literal pr survives, an x word
        # between gh and a literal merge is still enough to fail closed.
        fw="${a##*/}"
        gh_just_set=0
        # shellcheck disable=SC2053 # glob capability is intentional pattern matching here
        if [[ "$fw" == "gh" ]] \
          || { (( w == first_index || embedded_ok == 1 )) && [[ "$fw" == *"*"* || "$fw" == *"?"* || "$fw" == *"["* ]] && [[ "$fw" != "*" ]] && [[ "gh" == $fw ]]; }; then
          gh_seen=1
          gh_just_set=1
        fi
        [[ "$ff" == *x* ]] && { x_before=1; (( gh_seen == 1 )) && x_after_gh=1; }
        if (( gh_seen == 1 && gh_just_set == 0 )); then
          if (( gh_repo_pending == 1 )); then
            gh_repo_pending=0
          elif [[ "$a" == "-R" || "$a" == "--repo" ]]; then
            gh_repo_pending=1
          elif [[ "$a" == -R?* || "$a" == --repo=* || "$a" == -* ]]; then
            :
          elif (( gh_first_operand == 0 )); then
            if [[ "$ff" == *x* ]]; then
              MERGE_TRIGGER_ARM=lex-expansion
              return 0
            elif (( is_brace_exp == 1 )); then
              MERGE_TRIGGER_ARM=lex-brace
              return 0
            elif [[ "$a" == *"*"* || "$a" == *"?"* || "$a" == *"["* ]]; then
              MERGE_TRIGGER_ARM=lex-glob
              return 0
            fi
            gh_first_operand=1
            [[ "$a" != "pr" ]] && gh_non_merge=1
          fi
        fi
        if [[ "$a" == "pr" ]] && (( gh_seen == 1 || x_before == 1 )); then
          pr_scope=1
          pr_repo_value=0
        fi
        if [[ "$a" == "pr" ]] && (( w + 1 < argc )); then
          nw="${items[$((ai + 2))]}"
          if (( gh_seen == 1 || x_before == 1 || glob_before == 1 )); then
            if [[ "$nw" == "merge" ]]; then
              MERGE_TRIGGER_ARM=lex-gh-pr-merge
              return 0
            elif [[ "${items[$((ai + 1))]}" == *x* ]]; then
              MERGE_TRIGGER_ARM=lex-expansion
              return 0
            fi
          fi
        fi
        if [[ "$a" == "merge" && "$gh_seen" == 1 && ( "$x_after_gh" == 1 || "$glob_before" == 1 ) ]]; then
          if (( x_after_gh == 1 )); then MERGE_TRIGGER_ARM=lex-expansion; else MERGE_TRIGGER_ARM=lex-glob; fi
          return 0
        fi
        if (( x_operand == 1 )); then
          MERGE_TRIGGER_ARM=lex-expansion
          return 0
        fi
        # `gh pr` accepts its persistent repo selector before the merge
        # subcommand (`gh pr -R o/r merge N` and attached/equals forms). Track
        # only that pre-subcommand flag window; the first other operand is a
        # different pr subcommand or target, so it closes the window.
        if (( pr_scope == 1 )); then
          if (( pr_repo_value == 1 )); then
            pr_repo_value=0
          elif [[ "$a" == "merge" ]]; then
            MERGE_TRIGGER_ARM=lex-gh-pr-merge
            return 0
          elif [[ "$a" == "-R" || "$a" == "--repo" ]]; then
            pr_repo_value=1
          elif [[ "$a" == -R?* || "$a" == --repo=* || "$a" == -* ]]; then
            :
          elif [[ "$ff" == *x* ]]; then
            MERGE_TRIGGER_ARM=lex-expansion
            return 0
          elif (( is_brace_exp == 1 )); then
            MERGE_TRIGGER_ARM=lex-brace
            return 0
          elif [[ "$a" == *"*"* || "$a" == *"?"* || "$a" == *"["* ]]; then
            MERGE_TRIGGER_ARM=lex-glob
            return 0
          elif [[ "$a" != "pr" ]]; then
            pr_scope=0
            gh_non_merge=1
          fi
        fi
      done

      if glob_name_matches "$base" gh env xargs sudo doas timeout nice stdbuf ionice setsid watch flock pkexec command builtin exec nohup time bash sh zsh dash ksh awk gawk mawk nawk sed perl ruby node nodejs bun python python3 php git rg \
        && (( merge_evidence == 1 )); then
        MERGE_TRIGGER_ARM=lex-glob
        return 0
      fi
      if (( shell_seen == 1 )) && (( merge_evidence == 1 )); then
        MERGE_TRIGGER_ARM=lex-embedded
        return 0
      fi

      # Brace expansion happens before command execution but is not modelled
      # as an x word by the shell lexer. Brace text in command position, or in
      # a gh/pr invocation, is therefore a merge candidate whenever the raw
      # shape carries the merge evidence; the strict arm rejects it. A command
      # named exactly `}` is the shell reserved word that closes a group or a
      # function body, never an expansion: the contents of `{ ...; }` and of
      # `name() { ...; }` are lexed as their own commands (#14127). A record
      # that holds an unquoted bare brace AND other words may be one the lexer
      # did not split (`function NAME {`, `time -p {`, `} then`): a command of
      # the body can sit inside it, where the by-name arms above do not see it.
      # So with merge evidence every such record stays a candidate, and so do
      # `function` and `coproc` records with any brace text. The evidence is
      # the raw text or the lexed words of the record, which join a word that
      # a line continuation or an escape splits. A quoted brace is data.
      if (( brace_word == 1 || brace_exp_seen == 1 )); then
        if { (( merge_evidence == 1 )) || [[ "$record_text" == *gh*pr*merge* ]]; } \
          && { (( brace_word == 1 && argc > 1 )) || [[ "$base" == function || "$base" == coproc ]]; }; then
          MERGE_TRIGGER_ARM=lex-brace
          return 0
        fi
      fi
      if (( brace_exp_seen == 1 )); then
        if [[ "$first" != "}" && ( "$first" == *"{"*","*"}"* || "$first" == *"{"*".."*"}"* ) ]] \
          || { (( gh_seen == 1 && gh_non_merge == 0 )) && [[ "$scan_text" == *gh*pr*\{* ]]; } \
          || { (( gh_seen == 1 && gh_non_merge == 0 && merge_evidence == 1 )); } \
          || { (( embedded_ok == 1 && merge_evidence == 1 )); }; then
          MERGE_TRIGGER_ARM=lex-brace
          return 0
        fi
      fi

      # env -S reparses one string as its command line. Re-lex that payload
      # (depth-capped) because shell-argv only re-enters shell -c/eval strings
      # when the shell itself is the visible command word.
      if true; then
        for (( env_pos = 0; env_pos < argc; env_pos++ )); do
          env_ai=$((i + 4 + env_pos * 2))
          { [[ "${items[$env_ai]##*/}" == env ]] || glob_name_matches "${items[$env_ai]##*/}" env; } || continue
          for (( w = env_pos + 1; w < argc; w++ )); do
            ai=$((i + 4 + w * 2))
            nested=""
            env_arg="${items[$ai]}"
            env_long="${env_arg%%=*}"
            if [[ "$env_arg" == "-S" ]] || [[ "$env_long" == --s* && "$env_arg" != *=* && "--split-string" == "$env_long"* ]]; then
              if (( w + 1 < argc )); then
                nested="${items[$((ai + 2))]}"
              fi
            elif [[ "$env_long" == --s* && "$env_arg" == *=* && "--split-string" == "$env_long"* ]]; then
              nested="${env_arg#*=}"
            elif [[ "$env_arg" == -* && "$env_arg" != --* && "$env_arg" == *S* ]]; then
              nested="${env_arg#*S}"
              if [[ -z "$nested" ]] && (( w + 1 < argc )); then
                nested="${items[$((ai + 2))]}"
              fi
            fi
            if [[ -n "$nested" ]]; then
              [[ "$depth" -ge 2 ]] && return 3
              nested=${nested//\\_/ }
              nested_rc=0
              command_merge_lexed "$nested" "$((depth + 1))" && return 0 || nested_rc=$?
              [[ "$nested_rc" -eq 2 || "$nested_rc" -eq 3 ]] && return "$nested_rc"
            fi
          done
        done
      fi

      # Name/operand indirection cannot be expanded statically, but the lexer
      # marks those words with x. When the literal neighbors are consistent
      # with a merge invocation, treat the command as a merge candidate and let
      # the strict raw-shape arm fail it closed.
      if (( argc >= 3 )); then
        f0="${items[$((i + 3))]}"; a0="${items[$((i + 4))]}"
        f1="${items[$((i + 5))]}"; a1="${items[$((i + 6))]}"
        f2="${items[$((i + 7))]}"; a2="${items[$((i + 8))]}"
        a0base="${a0##*/}"
        if [[ "$f0" == *x* && "$a1" == "pr" && "$a2" == "merge" ]] \
          || [[ "$a0base" == "gh" && "$f1" == *x* && "$a2" == "merge" ]] \
          || [[ "$a0base" == "gh" && "$a1" == "pr" && "$f2" == *x* ]]; then
          MERGE_TRIGGER_ARM=lex-expansion
          return 0
        fi
      fi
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

# Residual runtime-indirection non-goals (shared with the sibling lexer hooks):
# commands read from files or stdin produced elsewhere, shell functions/aliases,
# xargs-generated argv, remote execution, non-enumerated shells such as
# fish/ash/mksh/rbash/yash/posh, host-specific command launchers such as
# su/runuser/script/tmux, argv-array or concatenated interpreter payload
# construction, programs fed to non-shell interpreters through stdin,
# non-enumerated interpreters, environment-injected git configuration, `gh`
# aliases, fully split-substring variable/expansion construction without raw
# gh/pr/merge evidence, `gh api .../merge`, and arbitrary behavior
# of host programs whose operands are data rather than visible inline code. This hook is a
# deterministic seatbelt over lexer-visible execution shapes, not a complete
# shell, language, or application security boundary; the strict orchestrated arm
# is fail-closed for every merge candidate it can identify.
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
_STDIN_SHELL='([^[:space:]|;&()]*/)?(bash|sh|zsh|dash|ksh)'
_STDIN_LAUNCHER='((env|sudo|doas|command|exec|nohup|time)([[:space:]]+[^[:space:];&|()]+)*[[:space:]]+)?'
MERGE_TRIGGERED=0
MERGE_TRIGGER_ARM="unknown"
# MERGE_TRIGGER_CLASS is set to `inconclusive` only beside the three inconclusive
# MERGE_TRIGGERED=1 sites below (lexer rc 3, stdin-shell, rc-2 raw mention).
# Unset reads as `definite` (the GH_MERGE_SHAPE grep and lexer rc 0), so a
# trigger site added later without a class lands on the fail-closed side. Only
# the fetch-failure arm reads it.
MERGE_TRIGGER_CLASS=""
if grep -qE "${_MERGE_BOUNDARY}[[:space:]]*${_MERGE_PREFIX}${GH_MERGE_SHAPE}" <<<"$SCAN"; then
  MERGE_TRIGGERED=1
  MERGE_TRIGGER_ARM=regex-gh-pr-merge
else
  MERGE_LEX_RC=0
  command_merge_lexed "$CMD" || MERGE_LEX_RC=$?
  if [[ "$MERGE_LEX_RC" -eq 0 ]]; then
    MERGE_TRIGGERED=1
  elif [[ "$MERGE_LEX_RC" -eq 3 ]]; then
    # A definite lexer parse/bound failure is inconclusive even when quote
    # splitting hides the raw gh/merge substrings. Missing perl or malformed
    # framing remains rc=2 below and requires raw evidence.
    MERGE_TRIGGERED=1
    MERGE_TRIGGER_CLASS=inconclusive
    MERGE_TRIGGER_ARM=lex-parse-fail
  elif [[ "$MERGE_LEX_RC" -eq 1 ]] \
    && grep -qE 'gh[[:space:]]+pr[[:space:]]+merge' <<<"$CMD" \
    && { grep -qE "\|[[:space:]]*${_STDIN_LAUNCHER}${_STDIN_SHELL}([[:space:]]|$)" <<<"$CMD" \
      || grep -qE "(^|[;&|(][[:space:]]*)${_STDIN_LAUNCHER}${_STDIN_SHELL}([[:space:]]+[^<;&|()]+)*[[:space:]]+<<" <<<"$CMD"; }; then
    # A shell fed a merge through stdin or a heredoc has no argv payload for
    # the lexer to re-enter. The raw mention plus the stdin-shell shape is
    # enough to enter the fail-closed arm; benign documentation is not piped
    # to an interactive shell in a correct merge workflow.
    MERGE_TRIGGERED=1
    MERGE_TRIGGER_CLASS=inconclusive
    MERGE_TRIGGER_ARM=stdin-shell
  elif [[ "$MERGE_LEX_RC" -eq 2 && "$CMD" == *gh* && "$CMD" == *merge* ]]; then
    # A lexer bound/crash is inconclusive; a raw mention then fails closed.
    MERGE_TRIGGERED=1
    MERGE_TRIGGER_CLASS=inconclusive
    MERGE_TRIGGER_ARM=lex-unavailable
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
REPO_ROOT=$(git -C "$WORK_DIR" rev-parse --show-toplevel 2>/dev/null || echo "")
ORCHESTRATED_METADATA="$REPO_ROOT/.soleur/orchestrated-child.json"
# deny_orchestrated_state [state] — [state] replaces the default description of what is wrong.
deny_orchestrated_state() {
  local state="${1:-is detached, on a protected branch, or missing its upstream tracking ref}"
  emit_incident "wg-ship-push-before-merge" deny     "Orchestrated child merge state MUST be" "$CMD" "PreToolUse" "denial_class:${MERGE_TRIGGER_ARM:-unknown}"
  _deny_json '"BLOCKED: orchestrated-child merge state " + $state + ". Control-plane children fail closed rather than falling through the ordinary branch-state pass-throughs."' '' \
    --arg state "$state"
  exit 0
}
if [[ -f "$ORCHESTRATED_METADATA" ]]   && { [[ -z "$CURRENT_BRANCH" ]] || [[ "$CURRENT_BRANCH" == "main" ]] || [[ "$CURRENT_BRANCH" == "master" ]]; }; then
  deny_orchestrated_state
fi
if [[ -z "$CURRENT_BRANCH" ]] || [[ "$CURRENT_BRANCH" == "main" ]] || [[ "$CURRENT_BRANCH" == "master" ]]; then
  exit 0
fi
# Refname validation: defense against argument injection into git fetch /
# rev-list. Git's check-ref-format disallows leading `-`, but a manually
# crafted ref could bypass that. Allow only standard refname characters.
if [[ ! "$CURRENT_BRANCH" =~ ^[A-Za-z0-9._/-]+$ ]] || [[ "$CURRENT_BRANCH" == -* ]]; then
  [[ -f "$ORCHESTRATED_METADATA" ]] && deny_orchestrated_state
  exit 0
fi

# No upstream tracking ref is an ordinary pass-through for an uncontrolled
# branch, but never for an orchestrated child: its merge target and scope are
# control-plane invariants even when the child branch itself was never pushed.
# This also passes a merged branch whose tracking ref `git fetch --prune`
# removed: a known residual (CTO ruling F5, fork B; see the header).
if ! git -C "$WORK_DIR" rev-parse --verify "origin/$CURRENT_BRANCH" >/dev/null 2>&1; then
  if [[ -f "$ORCHESTRATED_METADATA" ]] || [[ "$CURRENT_BRANCH" == feat-orc-* ]]; then
    deny_orchestrated_state
  fi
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
#
# One exception class (P12): after a squash-merge deletes origin/<branch>, the
# fetch can never succeed, and "fetch && git push" would tell the agent to push
# a merged branch. Ask origin whether the ref still exists, by its FULL refname.
# `--heads <branch>` would suffix-match a sibling such as refs/heads/x/<branch>;
# a full refname is still tail-matched by ls-remote, so only a ref ending in
# /refs/heads/<branch> could also match, and that reads as rc 0: the deny.
# ls-remote --exit-code: 2 = no matching ref; 0 = present (so the fetch failed
# for another reason); 124 / 128 / anything else = could not read origin. Only
# rc 2 changes the outcome; every other rc keeps the deny below unchanged.
# Both network calls are bounded (timeout -> gtimeout -> unbounded, the
# pre-merge-rebase.sh precedent) and prompt-free: at most 30 + 20 s plus the
# 2 s kill grace each, about 54 s in all. This hook sets no timeout in
# .claude/settings.json, so the harness default applies; keep the sum under it.
# Without timeout or gtimeout they are unbounded. A timeout reads as a failure, which denies.
_net_bound=()
if command -v timeout >/dev/null 2>&1; then _net_bound=(timeout -k 2)
elif command -v gtimeout >/dev/null 2>&1; then _net_bound=(gtimeout -k 2); fi
if ! GIT_TERMINAL_PROMPT=0 ${_net_bound[@]+"${_net_bound[@]}" 30} git -C "$WORK_DIR" fetch --no-tags origin "$CURRENT_BRANCH" >/dev/null 2>&1; then
  LS_RC=0
  GIT_TERMINAL_PROMPT=0 ${_net_bound[@]+"${_net_bound[@]}" 20} git -C "$WORK_DIR" ls-remote --exit-code origin "refs/heads/$CURRENT_BRANCH" >/dev/null 2>&1 || LS_RC=$?
  if [[ "$LS_RC" -eq 2 ]]; then
    # An orchestrated child never takes the allow: its PR/head binding and scope
    # gate below cannot run once the branch is gone.
    if [[ "$MERGE_TRIGGER_CLASS" == inconclusive ]] \
      && { [[ -f "$ORCHESTRATED_METADATA" ]] || [[ "$CURRENT_BRANCH" == feat-orc-* ]]; }; then
      deny_orchestrated_state "is a deleted branch: origin/$CURRENT_BRANCH no longer exists, so the child's PR/head binding and scope gate cannot run; run post-merge steps from a fresh worktree on origin/main"
    fi
    # Local commits on no origin/* tracking ref would be stranded. Counted against
    # every LOCAL remote-tracking ref of origin (stale: the fetch just failed) (CTO ruling F5, fork D), so origin/main merged
    # in locally is not counted; --remotes= reads refs/remotes/ only, so a tag or
    # local branch named origin/<b> cannot answer. The count fails closed (CTO
    # ruling F1): an error or a non-number is never read as 0.
    GONE_AHEAD=$(git -C "$WORK_DIR" rev-list --count HEAD --not --remotes=origin 2>/dev/null) || GONE_AHEAD=""
    if [[ "$MERGE_TRIGGER_CLASS" == inconclusive && "$GONE_AHEAD" == 0 ]]; then
      emit_incident "wg-ship-push-before-merge" warn \
        "Origin branch gone: inconclusive merge allowed" "$CMD" "PreToolUse" "denial_class:${MERGE_TRIGGER_ARM:-unknown}"
      echo "[ship-unpushed-commits-gate] origin/$CURRENT_BRANCH is gone (PR merged or branch deleted) and every local commit is on an origin/* tracking ref; merge evidence is inconclusive, so allowed" >&2
      exit 0
    fi
    case "$GONE_AHEAD" in
      0) GONE_STRANDED="" ;;
      '' | *[!0-9]*) GONE_STRANDED=" The local commits on no origin/* tracking ref could not be counted: check \`git log HEAD --not --remotes=origin\` before leaving this worktree." ;;
      *) GONE_STRANDED=" $GONE_AHEAD local commit(s) are on no origin/* tracking ref: cherry-pick them onto a new branch cut from origin/main (never push the old name)." ;;
    esac
    emit_incident "wg-ship-push-before-merge" deny \
      "Origin branch gone: MUST NOT push or re-merge" "$CMD" "PreToolUse" "denial_class:${MERGE_TRIGGER_ARM:-unknown}"
    # shellcheck disable=SC2016  # the recovery command is literal jq text, never expanded here
    _deny_json '"BLOCKED: origin/" + $branch + " no longer exists (the PR merged or its branch was deleted), so there is nothing to merge from this branch and pushing would recreate it." + $stranded + " Run post-merge steps, or a merge of another PR, from a fresh worktree on origin/main (`git fetch origin main && git -C \"$(git rev-parse --git-common-dir)/..\" worktree add --detach .worktrees/postmerge-<PR> origin/main`). If the PR was closed without merging, push the work under a NEW branch name and open a new PR."' '' \
      --arg branch "$CURRENT_BRANCH" \
      --arg stranded "$GONE_STRANDED"
    exit 0
  fi
  emit_incident "wg-ship-push-before-merge" deny \
    "Before \`gh pr merge\`, all local commits MUST be" "$CMD" "PreToolUse" "denial_class:${MERGE_TRIGGER_ARM:-unknown}"
  _deny_json '"BLOCKED: `git fetch origin " + $branch + "` failed; cannot verify unpushed commits against a stale tracking ref. Run `git fetch origin " + $branch + " && git push` manually, then re-issue."' '' \
    --arg branch "$CURRENT_BRANCH"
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
SCOPE_VERIFIER="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." 2>/dev/null && pwd)/plugins/soleur/skills/feature-orchestrator/scripts/verify-orchestrated-scope.mjs"
if [[ "$CURRENT_BRANCH" == feat-orc-* ]] && [[ ! -f "$ORCHESTRATED_METADATA" ]]; then
  emit_incident "wg-ship-push-before-merge" deny     "Orchestrated child metadata MUST be present" "$CMD" "PreToolUse" "denial_class:${MERGE_TRIGGER_ARM:-unknown}"
  _deny_json '"BLOCKED: deterministic feature-orchestrator branch lacks .soleur/orchestrated-child.json. Missing control-plane metadata is fail-closed; do not merge or reinterpret the branch as un-orchestrated."' ''
  exit 0
fi
if [[ -f "$ORCHESTRATED_METADATA" ]]; then
  SCOPE_OUT="$REPO_ROOT/.soleur/orchestrated-scope-verification.json"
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
    emit_incident "wg-ship-push-before-merge" deny       "Orchestrated child PR/head binding MUST verify" "$CMD" "PreToolUse" "denial_class:${MERGE_TRIGGER_ARM:-unknown}"
    _deny_json '"BLOCKED: orchestrated-child merge target could not be bound exactly once to this branch, pushed head, and main base through gh pr view. Run one merge command at a time; do not merge or chain another target."' ''
    exit 0
  fi
  if ! (cd "$REPO_ROOT" 2>/dev/null && node "$SCOPE_VERIFIER" --metadata-file "$ORCHESTRATED_METADATA" --from-git --out "$SCOPE_OUT" >/dev/null 2>&1); then
    emit_incident "wg-ship-push-before-merge" deny       "Orchestrated child scope verification MUST pass" "$CMD" "PreToolUse" "denial_class:${MERGE_TRIGGER_ARM:-unknown}"
    _deny_json '"BLOCKED: orchestrated-child scope verification failed or could not be computed at the merge boundary. Do not merge; write a failed-permanent orchestrator receipt naming scope-containment-violation and reconcile the child diff."' ''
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
  "Before \`gh pr merge\`, all local commits MUST be" "$CMD" "PreToolUse" "denial_class:${MERGE_TRIGGER_ARM:-unknown}"

# The disarm sentence sits between the reason and the commit list (_deny_json's tail; T17b pins it).
_deny_json '"BLOCKED: " + $n + " local commit(s) not pushed to origin/" + $branch + ". Run the ship Phase 6 secret scan first (bash \"${CLAUDE_PLUGIN_ROOT}/skills/ship/scripts/prepush-secret-scan.sh\", Bash timeout 400000; exit 0 or 43 continue, anything else STOP), then `git push`, before queuing auto-merge."' \
  '"\n\nUnpushed commits:\n" + $commits' \
  --arg n "$UNPUSHED_COUNT" \
  --arg branch "$CURRENT_BRANCH" \
  --arg commits "$COMMIT_LIST"
exit 0
