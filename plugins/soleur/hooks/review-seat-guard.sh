#!/usr/bin/env bash
# review-seat-guard.sh — PreToolUse `^Bash$` hook for report-only review seats (ADR-338, #13331).
[[ "${SOLEUR_DISABLE_REVIEW_SEAT_GUARD-}" == "1" ]] && exit 0
#
# PROPERTY. No Bash call made by a `soleur:engineering:review:*` seat runs with a usable GitHub or
# Doppler login, reaches the network through a named client, executes a shell on a non-literal,
# non-`.sh` or stdin operand, or consists only of `cd`. On 2026-12-02 a security-sentinel seat ran
# `L=$(ls … | head -1); bash "$L"`; `$L` was a baseline DATA file listing script paths, and bash ran
# each one under the operator's live logins. Three of them wrote to production.
#
# SCOPE is the envelope's `agent_type` alone (measured on a real seat, CLI 2.1.334: a plugin agent
# arrives as `soleur:engineering:review:<name>`; the main session sends no `agent_type`). Anything
# else exits 0 with no output, before jq or perl is needed.
#
# DECISIONS inside scope are `deny` with a rule id, or no output. Never `ask`/`defer`: a deferred
# call silently ends a subagent, while a deny returns the reason and the seat continues (measured
# in the same capture). Rules:
#   RS-PREFIX   the command does not begin with $PREFIX followed by a space, tab or newline.
#   RS-NET      a named network or credential client (gh, doppler, curl, …) or a remote git verb.
#   RS-SHELL    a command name or shell/interpreter operand from a variable, substitution or file
#               read; an unquoted glob as command name or shell operand; a shell on stdin, `-c`,
#               a login/interactive shell or a non-`.sh` operand; eval, sudo, su, doas; xargs or
#               find -exec with no command, a `{}` placeholder or a shell as the command.
#   RS-REASSIGN an assignment, export, unset, `env NAME=` or `env -u NAME` naming a prefix variable.
#   RS-CD       every command after the prefix is cd/pushd/popd (a seat's shell does not keep cd).
#   RS-PARSE    the lexer could not read the command, or jq/perl is unusable inside a seat
#               (a scoped exception to ADR-157, like ADR-256: only seats are denied).
# Wrappers (is_wrapper) are not parsed: every later word is judged as if it were a command name,
# which can over-deny (`timeout 10 grep gh f`), never under-deny. Words after `--` are never
# re-read as a command. The wrapper list is a superset of destructive-command-guard.sh's
# decide_walk arm; review-seat-guard-hook.test.sh fails when they drift.
#
# NON-GOAL: an adversarial seat. This is a seatbelt against accidental credentialed or networked
# execution, not a sandbox. Residuals (~/.netrc, unlisted credential variables, network through
# no named client such as `npx`) are recorded in ADR-338.
#
# KILL SWITCH: SOLEUR_DISABLE_REVIEW_SEAT_GUARD=1 (exactly 1), checked first.
# DEPENDENCIES: jq and perl (lib/shell-argv.pl); bash 3.2 compatible (no ${x,,}, no assoc arrays).

SCOPE_RE='^soleur:engineering:review:'
PREFIX='unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN DOPPLER_TOKEN SSH_AUTH_SOCK GIT_ASKPASS GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT BASH_ENV ENV; export GH_CONFIG_DIR=/dev/null/soleur-seat DOPPLER_CONFIG_DIR=/dev/null/soleur-seat GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND=false GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1;'
WS=$' \t\n'
TAIL=' This is a report-only review seat (ADR-338): report what you could not check instead of working around this guard.'

emit() { # <ask|deny> <reason>
  local out
  if out="$(jq -nc --arg d "$1" --arg r "$2" \
      '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}' 2>/dev/null)"; then
    printf '%s\n' "$out"
  else
    # jq unusable: the reason is our own text plus the prefix; strip what JSON would need escaped
    out="${2//\\/}"; out="${out//\"/\'}"
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"%s","permissionDecisionReason":"%s"}}\n' "$1" "$out"
  fi
  exit 0
}
deny() { emit deny "review-seat-guard ${1}: ${2}${TAIL}"; }

INPUT="$(cat 2>/dev/null)" || INPUT=""

# Out of scope without spawning anything: no `agent_type` text and no \u escape (which could
# spell the key) means the main session.
case "$INPUT" in
  *agent_type*|*'\u'*) : ;;
  *) exit 0 ;;
esac

# Newlines become blanks so the four fields stay four lines; no regex function (a jq built
# without oniguruma must still read the envelope).
JQ_FIELDS='if type != "object" then "invalid" else
  ((.agent_type // "" | if type == "string" then . else "" end | split("\n") | join(" ")),
   (.tool_name // "" | if type == "string" then . else "" end | split("\n") | join(" ")),
   (try (.tool_input.command | type) catch "invalid"),
   (try (.tool_input.command | if type == "string" then (index("\u0000") != null) else false end) catch true))
end'
JQ_RC=0
FIELDS="$(printf '%s' "$INPUT" | jq -r "$JQ_FIELDS" 2>/dev/null)" || JQ_RC=$?
if (( JQ_RC != 0 )); then
  JQ_PROBE="$(printf '{"a":1}' | jq -r '.a' 2>/dev/null)" || JQ_PROBE=""
  # A working jq that rejected the envelope: ADR-157 (an unreadable hook input asks).
  [[ "$JQ_PROBE" == 1 ]] && emit ask "review-seat-guard: the hook input is not valid JSON, so the guard could not check this call."
  # jq missing or unusable: scope from the raw text; a seat is denied, anything else passes.
  if [[ "$INPUT" =~ \"agent_type\"[[:space:]]*:[[:space:]]*\"soleur:engineering:review: ]]; then
    deny RS-PARSE:jq "jq is missing or unusable, so the guard cannot read this call."
  fi
  exit 0
fi
[[ "$FIELDS" == invalid ]] && emit ask "review-seat-guard: the hook input is not a JSON object, so the guard could not check this call."
AGENT_TYPE="${FIELDS%%$'\n'*}"; R="${FIELDS#*$'\n'}"
TOOL="${R%%$'\n'*}"; R="${R#*$'\n'}"
CMD_TYPE="${R%%$'\n'*}"; HAS_NUL="${R#*$'\n'}"

[[ "$AGENT_TYPE" =~ $SCOPE_RE ]] || exit 0
# Only a Bash call is decided (Devin's `exec` is not); a missing tool_name is read as Bash.
if [[ -n "$TOOL" ]]; then [[ "$TOOL" == Bash ]] || exit 0; fi
[[ "$CMD_TYPE" == string ]] || deny RS-PARSE:envelope "tool_input.command is not a string."
[[ "$HAS_NUL" == false ]] || deny RS-PARSE:nul "the command contains a NUL byte."
CMD="$(printf '%s' "$INPUT" | jq -j '.tool_input.command' 2>/dev/null)" \
  || deny RS-PARSE:jq "jq could not read the command."

# ---- RS-PREFIX -------------------------------------------------------------------------------
case "$CMD" in
  "$PREFIX"[$WS]*) : ;;
  *) deny RS-PREFIX "every Bash call from a review seat must begin with this exact prefix, then a space or newline, then your command: ${PREFIX}" ;;
esac
REST="${CMD#"$PREFIX"}"

# The prefix's own variables, derived from the constant so the two cannot drift.
PVARS=" "
for w in $PREFIX; do
  w="${w%;}"
  case "$w" in unset|export) continue ;; esac
  PVARS="${PVARS}${w%%=*} "
done
is_prefix_var() { [[ "$PVARS" == *" $1 "* ]]; }

# ---- lex the remainder -----------------------------------------------------------------------
HOOK_SRC="${BASH_SOURCE[0]}"
HOOK_DIR="${HOOK_SRC%/*}"; [[ "$HOOK_DIR" == "$HOOK_SRC" ]] && HOOK_DIR=.
LEXER="$HOOK_DIR/lib/shell-argv.pl"
# Frames (lib/shell-argv.pl OUTPUT CONTRACT): C \0 ctx \0 argc \0 (flags \0 arg \0){argc} … OK \0.
T=(); FL=(); RO=(); RN=()
SAW_OK=0; BAD=0; ST=0; LEFT=0; KIND=0; NW=0
while IFS= read -r -d '' x; do
  case "$ST" in
    0) case "$x" in C) ST=1 ;; OK) SAW_OK=1 ;; E) ST=9 ;; *) BAD=1 ;; esac ;;
    1) ST=2 ;;
    2) if [[ "$x" =~ ^[1-9][0-9]{0,6}$ ]]; then
         RO[${#RO[@]}]="$NW"; RN[${#RN[@]}]="$x"; LEFT=$((x * 2)); KIND=0; ST=3
       else BAD=1; ST=0; fi ;;
    3) if (( KIND == 0 )); then FL[${#FL[@]}]="$x"; KIND=1
       else T[${#T[@]}]="$x"; KIND=0; NW=$((NW + 1)); fi
       LEFT=$((LEFT - 1)); (( LEFT <= 0 )) && ST=0 ;;
    9) ST=0 ;;
  esac
done < <(printf '%s' "$REST" | perl "$LEXER" 2>/dev/null)
(( SAW_OK == 1 && BAD == 0 )) || deny RS-PARSE:lexer "the command could not be parsed (unbalanced quote, unterminated substitution, or too large). Simplify it into separate calls."

# ---- rules -----------------------------------------------------------------------------------
is_assign() { [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_]*\+?= ]]; }
has_glob() { [[ "$2" != *q* && "$1" == *[\*\?\[]* ]]; }   # <word> <flags>: an unquoted glob
nm() { # <word> -> NM: the command name, lower case (a case-insensitive filesystem runs GH as gh)
  NM="${1##*/}"
  case "$NM" in *[A-Z]*) NM="$(printf '%s' "$NM" | tr '[:upper:]' '[:lower:]')" ;; esac
}
is_wrapper() {
  case "$1" in
    sudo|doas|env|command|nohup|time|timeout|nice|rtk|xargs|find|stdbuf|exec|builtin|setsid|ionice|flock) return 0 ;;
  esac
  return 1
}
is_shell() { case "$1" in bash|sh|zsh|dash|ksh) return 0 ;; esac; return 1; }
is_placeholder() { [[ "$1" == "{}" ]] || [[ -n "$2" && "$1" == "$2" ]]; }

NOEXEC="Never execute a path read from a file or a variable: name the script literally, one call per script."

rule_argv0() { # <index>: the word in command position
  local w="${A[$1]-}" f="${AF[$1]-}"
  [[ "$f" == *x* ]] && deny RS-SHELL:argv0-variable "the command name comes from a variable, a substitution or a file read. ${NOEXEC}"
  has_glob "$w" "$f" && deny RS-SHELL:argv0-glob "the command name is an unquoted glob. ${NOEXEC}"
}
operand_ok() { # <index> <what>: a shell's script operand
  local w="${A[$1]-}" f="${AF[$1]-}"
  [[ "$f" == *x* ]] && deny RS-SHELL:variable-operand "${2} runs a script named by a variable, a substitution or a file read. ${NOEXEC}"
  has_glob "$w" "$f" && deny RS-SHELL:glob-operand "${2} runs an unquoted glob, which executes whichever file sorts first. ${NOEXEC}"
  [[ "$w" == *.sh ]] || deny RS-SHELL:not-sh-operand "${2} runs a file that does not end in .sh (${w}). ${NOEXEC}"
}
rule_shell() { # <index of the shell word>
  local k=$(( $1 + 1 )) w
  while (( k < ${#A[@]} )); do
    w="${A[$k]}"
    case "$w" in
      --) k=$((k + 1)); break ;;
      --login|--rcfile|--init-file) deny RS-SHELL:shell-login "a login or rc-file shell reads files you did not name. Run: bash path/to/script.sh" ;;
      --*) k=$((k + 1)); continue ;;
      -o|-O|+o|+O) k=$((k + 2)); continue ;;
      -*|+*)
        case "${w#[-+]}" in
          *c*) deny RS-SHELL:shell-c "a shell with -c runs a string, not a script file. Run the commands directly, or bash path/to/script.sh" ;;
          *l*|*i*) deny RS-SHELL:shell-login "a login or interactive shell reads files you did not name. Run: bash path/to/script.sh" ;;
        esac
        k=$((k + 1)); continue ;;
    esac
    break
  done
  (( k < ${#A[@]} )) || deny RS-SHELL:shell-stdin "a shell with no script operand reads its commands from stdin or a pipe. ${NOEXEC}"
  operand_ok "$k" "the shell"
}
rule_source() { # <index of source/.>
  (( $1 + 1 < ${#A[@]} )) || deny RS-SHELL:shell-stdin "source with no file. ${NOEXEC}"
  operand_ok $(( $1 + 1 )) "source"
}
rule_interp() { # <index of the interpreter>: its first non-option word must not be an expansion
  local k
  for ((k = $1 + 1; k < ${#A[@]}; k++)); do
    [[ "${A[$k]}" == -* ]] && continue
    [[ "${AF[$k]}" == *x* ]] && deny RS-SHELL:interp-variable "an interpreter runs a script named by a variable, a substitution or a file read. ${NOEXEC}"
    return 0
  done
}
command_word_ok() { # <word> <flags> <placeholder> <what>
  is_placeholder "$1" "$3" && deny "RS-SHELL:${4}-command" "${4} runs each input line as a command ({} placeholder). ${NOEXEC}"
  [[ "$2" == *x* ]] && deny "RS-SHELL:${4}-command" "${4} runs a command named by a variable. ${NOEXEC}"
  nm "$1"; is_shell "$NM" && deny "RS-SHELL:${4}-command" "${4} runs a shell on its input. ${NOEXEC}"
}
rule_xargs() { # <index of xargs>
  local k=$(( $1 + 1 )) w ph=""
  while (( k < ${#A[@]} )); do
    w="${A[$k]}"
    case "$w" in
      -I|--replace) ph="${A[$((k + 1))]-}"; k=$((k + 2)); continue ;;
      -I*) ph="${w#-I}"; k=$((k + 1)); continue ;;
      -i|--replace=*) ph="{}"; [[ "$w" == --replace=* ]] && ph="${w#--replace=}"; k=$((k + 1)); continue ;;
      -n|-L|-P|-s|-d|-E|-a|--max-args|--max-lines|--max-procs|--max-chars|--delimiter|--arg-file|--eof) k=$((k + 2)); continue ;;
      --) k=$((k + 1)); break ;;
      -*) k=$((k + 1)); continue ;;
    esac
    break
  done
  (( k < ${#A[@]} )) || deny RS-SHELL:xargs-command "xargs with no command. ${NOEXEC}"
  command_word_ok "${A[$k]}" "${AF[$k]}" "$ph" xargs
}
rule_find() { # <index of find>
  local k
  for ((k = $1 + 1; k < ${#A[@]}; k++)); do
    case "${A[$k]}" in
      -exec|-execdir|-ok|-okdir)
        (( k + 1 < ${#A[@]} )) || deny RS-SHELL:find-command "find ${A[$k]} with no command. ${NOEXEC}"
        command_word_ok "${A[$((k + 1))]}" "${AF[$((k + 1))]}" "" find ;;
    esac
  done
}
rule_git() { # <index of git>: the subcommand is the first word after git's global options
  local k=$(( $1 + 1 )) w
  while (( k < ${#A[@]} )); do
    w="${A[$k]}"
    case "$w" in
      -C|-c|--git-dir|--work-tree|--namespace) k=$((k + 2)); continue ;;
      -*) k=$((k + 1)); continue ;;
    esac
    break
  done
  case "${A[$k]-}" in
    push|fetch|pull|clone|ls-remote|submodule|lfs) deny RS-NET:git-remote "git ${A[$k]} reaches a remote. Review the local diff instead." ;;
    remote)
      for ((k = k + 1; k < ${#A[@]}; k++)); do
        case "${A[$k]}" in
          -*) continue ;;
          update|show|prune) deny RS-NET:git-remote "git remote ${A[$k]} reaches a remote. Review the local diff instead." ;;
          *) break ;;
        esac
      done ;;
  esac
}
judge() { # <index>: the rules keyed on a command name
  nm "${A[$1]-}"
  case "$NM" in
    gh|doppler|curl|wget|nc|ncat|ssh|scp|sftp|terraform|tofu)
      deny RS-NET:client "${NM} is a network or credential client. Read what the brief gave you; if it is missing, say \"not provided\" in your report." ;;
    git) rule_git "$1" ;;
    bash|sh|zsh|dash|ksh) rule_shell "$1" ;;
    source|.) rule_source "$1" ;;
    python|python[0-9]*|node|perl|ruby|bun|deno|tsx) rule_interp "$1" ;;
    eval) deny RS-SHELL:eval "eval runs a string as a command. ${NOEXEC}" ;;
    sudo|su|doas) deny RS-SHELL:sudo "${NM} changes user. A review seat never needs it." ;;
    xargs) rule_xargs "$1" ;;
    find) rule_find "$1" ;;
  esac
}
rule_reassign() { # <index of the command word>
  local k w v
  nm "${A[$1]}"
  case "$NM" in
    export|unset|declare|typeset|readonly|local|env) : ;;
    *) return 0 ;;
  esac
  for ((k = $1 + 1; k < ${#A[@]}; k++)); do
    w="${A[$k]}"; v=""
    case "$w" in
      -u) v="${A[$((k + 1))]-}" ;;
      --unset=*) v="${w#--unset=}" ;;
      -u*) [[ "$NM" == env ]] && v="${w#-u}" ;;
      -*) continue ;;
      *) v="${w%%[+=]*}" ;;
    esac
    [[ -n "$v" ]] && is_prefix_var "$v" \
      && deny RS-REASSIGN "this call changes ${v}, which the prefix set to keep logins out of a review seat. Run it under the prefix unchanged; if it fails without a login, report that."
  done
}
wrap_scan() { # <index of the wrapper>: judge every later word; the first operand-shaped word is the command name
  local k w cand=0
  for ((k = $1 + 1; k < ${#A[@]}; k++)); do
    w="${A[$k]}"
    if (( cand == 0 )) && [[ "$w" != -* ]] && ! is_assign "$w" && ! [[ "$w" =~ ^[0-9.]+[smhd]?$ ]]; then
      cand=1; rule_argv0 "$k"
    fi
    judge "$k"
  done
}
check_record() { # <record number>
  local o="${RO[$1]}" n="${RN[$1]}" i=0
  A=("${T[@]:$o:$n}"); AF=("${FL[@]:$o:$n}")
  while (( i < n )) && is_assign "${A[$i]}"; do
    is_prefix_var "${A[$i]%%[+=]*}" \
      && deny RS-REASSIGN "this call changes ${A[$i]%%[+=]*}, which the prefix set to keep logins out of a review seat. Run it under the prefix unchanged; if it fails without a login, report that."
    i=$((i + 1))
  done
  (( i < n )) || return 0   # assignments only
  NCMD=$((NCMD + 1))
  nm "${A[$i]}"
  case "$NM" in cd|pushd|popd) NCD=$((NCD + 1)) ;; esac
  rule_argv0 "$i"
  judge "$i"
  rule_reassign "$i"
  nm "${A[$i]}"
  if is_wrapper "$NM"; then wrap_scan "$i"; fi
}

NCMD=0; NCD=0
for ((r = 0; r < ${#RN[@]}; r++)); do
  check_record "$r"
done
(( NCMD > 0 && NCD == NCMD )) && deny RS-CD "your shell does not keep cd between calls. Use ONE call: cd \"\$SBX\" && <command>, or git -C \"\$SBX\" <command>."
exit 0
