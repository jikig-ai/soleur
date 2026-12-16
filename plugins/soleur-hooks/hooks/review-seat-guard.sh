#!/usr/bin/env bash
# review-seat-guard.sh — PreToolUse `^Bash$` hook for report-only review seats (ADR-339, #13331).
[[ "${SOLEUR_DISABLE_REVIEW_SEAT_GUARD-}" == "1" ]] && exit 0
#
# PROPERTY. A Bash call made by a report-only review seat runs under a prefix that moves HOME, the
# XDG directories, the D-Bus session bus and every gh/Doppler/git credential source to a dead path,
# so no login on the host is readable by a command that keeps that environment. The guard then
# denies the call shapes that drop or rewrite that environment, reach the network through a named
# client, run a shell or a file named by data, write the live repository, or consist only of `cd`.
# On 2026-12-02 a security-sentinel seat ran `L=$(ls … | head -1); bash "$L"`; `$L` was a baseline
# DATA file listing script paths, and bash ran each one under the operator's live logins. Three of
# them wrote to production.
#
# SCOPE is the envelope's `agent_type` (measured on a real seat, CLI 2.1.334: a plugin agent arrives
# as `soleur:engineering:review:<name>`; the main session sends no `agent_type`): every review agent,
# plus git-history-analyzer, which every review panel spawns. Anything else exits 0 with no output.
# An envelope with no `agent_type` text and no `\u` escape exits before jq or perl runs.
#
# DECISIONS inside scope are `deny` with a rule id, or no output. Never `ask`/`defer`: a deferred
# call silently ends a subagent, while a deny returns the reason and the seat continues (measured
# in the same capture). Rules:
#   RS-PREFIX   the command does not begin with $PREFIX followed by a space, tab or newline.
#   RS-NET      a named network or credential client (gh, doppler, curl, …) or a remote git verb.
#   RS-SHELL    a command name or shell/interpreter operand from a variable, substitution or file
#               read (a literal `${CLAUDE_PLUGIN_ROOT}/<path>.sh` excepted); an unquoted glob as the
#               command name or shell operand; a shell on stdin (no operand, or -s), `-c`, a
#               login/interactive shell or a non-`.sh` operand; eval, sudo, su, doas; xargs or find
#               -exec running a `{}` placeholder, a shell, or a wrapper with no command (the command
#               they run is judged like any other); env -S.
#   RS-REASSIGN an assignment, export, unset, `env NAME=`, `env -u NAME` naming a prefix variable or
#               CLAUDE_PLUGIN_ROOT, or `env -i` / `env -` / `exec -c` (which drop every prefix variable),
#               including GNU's abbreviated long options.
#   RS-WRITE    a git verb that writes the repository, its configuration or the working tree. There is
#               no spelling exemption: a seat writes git in its sandbox through
#               `bash scripts/soleur-sandbox.sh git <sandbox path> -- <subcommand> …`, which checks the
#               path is an allocated sandbox (the VALUE, not how the command spells it).
#   RS-CD       every command after the prefix is cd/pushd/popd (a seat's shell does not keep cd).
#   RS-PARSE    the lexer could not read the command, it is over the size or time bound, or jq or
#               perl is unusable inside a seat (a scoped exception to ADR-157, like ADR-256).
# Wrappers (is_wrapper): the options that take a value are skipped (wopt_val) to find the command word,
# which must not come from a variable or a glob; every later word is still judged as a command name,
# which can over-deny (`timeout 10 grep gh f`), and a `{}` anywhere behind a wrapper that xargs/find runs
# is denied. `.` and `source` are judged only in command position. The bounds (envelope 256 KB, command
# 64 KB, 2,000 commands, 20,000 words, 6 s) are checked between commands and in the loops that grow with
# the input: ordinary and accidental input decides in about 6 seconds, well under the 30 s hook timeout;
# crafted input on a heavily loaded host can still reach it (ADR-339). The wrapper list is a superset of
# destructive-command-guard.sh's decide_walk arm; review-seat-guard-hook.test.sh fails when they drift.
#
# NON-GOAL: an adversarial seat. This is a seatbelt against the incident shapes, not a sandbox: a name
# list cannot cover every client or launcher. Residuals are listed in ADR-339.
#
# KILL SWITCH: SOLEUR_DISABLE_REVIEW_SEAT_GUARD=1 (exactly 1), checked first.
# DEPENDENCIES: jq and perl (lib/shell-argv.pl); bash 3.2 compatible (no ${x,,}, no assoc arrays).
set -f
export LC_ALL=C
SECONDS=0

SCOPE_RE='^(soleur:engineering:review:|soleur:engineering:research:git-history-analyzer$)'
PREFIX='unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN DOPPLER_TOKEN SSH_AUTH_SOCK GIT_ASKPASS GIT_CONFIG_PARAMETERS BASH_ENV ENV; export HOME=/dev/null/soleur-seat XDG_CONFIG_HOME=/dev/null/soleur-seat XDG_CACHE_HOME=/dev/null/soleur-seat XDG_RUNTIME_DIR=/dev/null/soleur-seat DBUS_SESSION_BUS_ADDRESS=unix:path=/dev/null/soleur-seat GH_CONFIG_DIR=/dev/null/soleur-seat DOPPLER_CONFIG_DIR=/dev/null/soleur-seat GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND=false GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=;'
WS=$' \t\n'
MAX_ENVELOPE=262144; MAX_CMD_BYTES=65536; MAX_RECORDS=2000; MAX_WORDS=20000; MAX_NAME=4096; DEADLINE_S=6
# Test seam: the CLI process environment (never the seat's command) may LOWER the deadline to 0-5 s
# (0 trips the clock at the first step, which is how the suite proves the clock arm is live).
case "${SOLEUR_REVIEW_SEAT_GUARD_DEADLINE_S-}" in [0-5]) DEADLINE_S="$SOLEUR_REVIEW_SEAT_GUARD_DEADLINE_S" ;; esac
# Test seam, same source: a step budget (1-9999 ticks), so a bound row decides the same way on a fast or a
# loaded host. Production has no step budget; the deadline above is the bound.
MAX_TICKS=0; TICKS=0
case "${SOLEUR_REVIEW_SEAT_GUARD_MAX_TICKS-}" in [1-9]|[1-9][0-9]|[1-9][0-9][0-9]|[1-9][0-9][0-9][0-9]) MAX_TICKS="$SOLEUR_REVIEW_SEAT_GUARD_MAX_TICKS" ;; esac
ISSUES_URL='https://github.com/jikig-ai/soleur/issues'
TAIL=" If the retry named above does not apply, report what you could not check instead of working around this guard (ADR-339). A wrong deny can be reported at ${ISSUES_URL}."

emit() { # <ask|deny> <reason>
  local out
  if out="$(jq -nc --arg d "$1" --arg r "$2" \
      '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: $d, permissionDecisionReason: $r}}' 2>/dev/null)"; then
    printf '%s\n' "$out"
  else
    # jq unusable: a reason can quote a word of the command, so strip what JSON would need escaped
    out="${2//\\/}"; out="${out//\"/\'}"; out="${out//[$'\001'-$'\037']/ }"
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"%s","permissionDecisionReason":"%s"}}\n' "$1" "$out"
  fi
  exit 0
}
deny() { emit deny "review-seat-guard ${1}: ${2}${TAIL}"; }
BOUND_HOW="Split it into separate calls."
tick() {
  TICKS=$((TICKS + 1))
  (( SECONDS < DEADLINE_S && ( MAX_TICKS == 0 || TICKS <= MAX_TICKS ) )) \
    || deny RS-PARSE:bound "the guard ran out of time reading this command. ${BOUND_HOW}"
}
OPT_OUT="install it, or have the operator set SOLEUR_DISABLE_REVIEW_SEAT_GUARD=1 and restart the session"

INPUT="$(cat 2>/dev/null)" || INPUT=""

# Out of scope without spawning anything: no `agent_type` text and no \u escape (which could
# spell the key) means the main session.
case "$INPUT" in
  *agent_type*|*'\u'*) : ;;
  *) exit 0 ;;
esac
# An oversized envelope is not handed to jq. It is scoped from the raw text with SCOPE_RE (as when jq is
# missing): a review seat's is denied, and so is one with a \u escape that could spell a letter of
# agent_type or of a scope name (an unescaped backslash, then \u0020-\u007f). Text such as \u2014 or
# an ESC byte (\u001b) cannot, so any other envelope is not decided.
KEY_ESC_RE='(^|[^\\])(\\\\)*\\u00[2-7][0-9A-Fa-f]'
if (( ${#INPUT} > MAX_ENVELOPE )); then
  if { [[ "$INPUT" =~ \"agent_type\"[[:space:]]*:[[:space:]]*\"([^\"]*)\" ]] && [[ "${BASH_REMATCH[1]}" =~ $SCOPE_RE ]]; } \
     || [[ "$INPUT" =~ $KEY_ESC_RE ]]; then
    deny RS-PARSE:bound "the hook input is over ${MAX_ENVELOPE} bytes. ${BOUND_HOW}"
  fi
  exit 0
fi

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
  # jq missing or unusable: scope from the raw text with the same SCOPE_RE; a seat is denied.
  if [[ "$INPUT" =~ \"agent_type\"[[:space:]]*:[[:space:]]*\"([^\"]*)\" ]] && [[ "${BASH_REMATCH[1]}" =~ $SCOPE_RE ]]; then
    deny RS-PARSE:jq "jq is missing or unusable, so the guard cannot read this call: ${OPT_OUT}."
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
(( ${#CMD} <= MAX_CMD_BYTES )) || deny RS-PARSE:bound "the command is over ${MAX_CMD_BYTES} bytes. ${BOUND_HOW}"

# ---- RS-PREFIX -------------------------------------------------------------------------------
case "$CMD" in
  "$PREFIX"[$WS]*) : ;;
  *) deny RS-PREFIX "every Bash call from a review seat must begin with this exact prefix (between the backticks), then a space, tab or newline, then your command: \`${PREFIX}\`. Under the prefix git may refuse the repository as dubious ownership: retry the read with git -c safe.directory=\"\$PWD\" <command>. A tool error naming /dev/null/soleur-seat comes from the prefix, not the change: report \"could not run\", never a finding." ;;
esac
REST="${CMD#"$PREFIX"}"

# The prefix's own variables, derived from the constant so the two cannot drift.
PVARS=" "
for w in $PREFIX; do
  w="${w%;}"
  case "$w" in unset|export) continue ;; esac
  PVARS="${PVARS}${w%%=*} "
done
PVARS="${PVARS}CLAUDE_PLUGIN_ROOT "   # plugin_script trusts it, so a seat may not set it
is_prefix_var() { [[ "$PVARS" == *" $1 "* ]]; }

# ---- lex the remainder -----------------------------------------------------------------------
command -v perl >/dev/null 2>&1 || deny RS-PARSE:perl "perl is missing, so the guard cannot read this call: ${OPT_OUT}."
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
         (( ${#RN[@]} < MAX_RECORDS && NW + x <= MAX_WORDS )) \
           || deny RS-PARSE:bound "the command has more than ${MAX_RECORDS} commands or ${MAX_WORDS} words. ${BOUND_HOW}"
         tick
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
is_duration() { [[ "$1" =~ ^[0-9]+([.][0-9]+)?[smhd]?$ ]]; }
UC=ABCDEFGHIJKLMNOPQRSTUVWXYZ; LCS=abcdefghijklmnopqrstuvwxyz
nm() { # <word> -> NM: the command name, lower case (a case-insensitive filesystem runs GH as gh)
  (( ${#1} <= MAX_NAME )) || { NM=""; return 0; }   # no exec path is longer; ${1##*/} is quadratic
  NM="${1##*/}"
  case "$NM" in *[A-Z]*) : ;; *) return 0 ;; esac
  (( ${#NM} <= 16 )) || return 0   # longer than every listed name: no fork, no loop
  local i c p o=""
  for ((i = 0; i < ${#NM}; i++)); do
    c="${NM:i:1}"
    case "$c" in [A-Z]) p="${UC%%"$c"*}"; c="${LCS:${#p}:1}" ;; esac
    o="$o$c"
  done
  NM="$o"
}
is_wrapper() {
  case "$1" in
    sudo|doas|env|command|nohup|time|timeout|nice|rtk|xargs|stdbuf|exec|builtin|setsid|ionice|flock|busybox) return 0 ;;  # @list:wrap-
  esac
  return 1
}
is_shell() { case "$1" in bash|sh|zsh|dash|ksh|ash|mksh|yash|fish|rbash|csh|tcsh) return 0 ;; esac; return 1; }  # @list:shell-
is_placeholder() { [[ "$1" == "{}"* || "$1" == */"{}"* ]] || [[ -n "$2" && ( "$1" == "$2"* || "$1" == */"$2"* ) ]]; }
plugin_script() { # <word> <flags>: a double-quoted literal "${CLAUDE_PLUGIN_ROOT}/<path>.sh" (the seat may not set it)
  [[ "$2" == *q* && "$1" =~ ^(\$\{CLAUDE_PLUGIN_ROOT\}|\$CLAUDE_PLUGIN_ROOT)/[A-Za-z0-9._/-]+\.sh$ && "$1" != *..* ]]
}

NOEXEC="Never execute a path read from a file or a variable: name the script literally, one call per script. For a script under a directory held in a variable, use ONE call: cd \"\${DIR:?}\" && bash relative/path.sh."

rule_argv0() { # <index>: the word in command position
  local w="${A[$1]-}" f="${AF[$1]-}"
  case "$w" in '['|'[['|test) [[ "$f" == - ]] && return 0 ;; esac
  [[ "$f" == *x* ]] && ! plugin_script "$w" "$f" && deny RS-SHELL:argv0-variable "the command name comes from a variable, a substitution or a file read. ${NOEXEC}"
  has_glob "$w" "$f" && deny RS-SHELL:argv0-glob "the command name is an unquoted glob. ${NOEXEC}"
}
operand_ok() { # <index> <what>: a shell's script operand
  local w="${A[$1]-}" f="${AF[$1]-}"
  [[ "$f" == *x* ]] && ! plugin_script "$w" "$f" && deny RS-SHELL:variable-operand "${2} runs a script named by a variable, a substitution or a file read. ${NOEXEC}"
  # Any glob character, quoted or not: the lexer's q flag covers the whole word, so "x"*.sh is a glob.
  [[ "$w" == *[\*\?\[]* ]] && deny RS-SHELL:glob-operand "${2} runs a glob, which executes whichever file sorts first. ${NOEXEC}"
  [[ "$w" == *.sh ]] || deny RS-SHELL:not-sh-operand "${2} would run ${w}, which does not end in .sh. Only a literal .sh path may follow a shell or source."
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
          *s*) deny RS-SHELL:shell-stdin "a shell with -s reads its commands from stdin or a pipe. ${NOEXEC}" ;;
          *l*|*i*) deny RS-SHELL:shell-login "a login or interactive shell reads files you did not name. Run: bash path/to/script.sh" ;;
          *o|*O) k=$((k + 2)); continue ;;   # -euo pipefail: the cluster's last letter takes the next word
        esac
        k=$((k + 1)); continue ;;
    esac
    break
  done
  (( k < ${#A[@]} )) || deny RS-SHELL:shell-stdin "a shell with no script operand reads its commands from stdin or a pipe. ${NOEXEC}"
  operand_ok "$k" "the shell"
  isolated_scan "$k"
}
isolated_scan() { # <index of a script word>: the sandbox's run-isolated verb and the pid-namespace launcher run
  # the words after their -- as a command, however the script is reached (a shell, source, direct exec).
  local k=$1 d
  case "${A[$k]##*/}" in
    soleur-sandbox.sh) [[ "${A[$((k + 1))]-}" == run-isolated ]] || return 0 ;;
    run-in-pid-namespace.sh)   # its -- is optional: the command starts at the next word, after one --
      d=$((k + 1)); [[ "${A[$d]-}" == -- ]] || d=$k
      (( d + 1 >= ${#A[@]} )) || exec_scan $((d + 1)) "${#A[@]}" "" run-isolated
      return 0 ;;
    *) return 0 ;;
  esac
  for ((d = k + 1; d < ${#A[@]}; d++)); do [[ "${A[$d]}" == -- ]] && break; done
  (( d + 1 < ${#A[@]} )) && exec_scan $((d + 1)) "${#A[@]}" "" run-isolated
  return 0
}
rule_source() { # <index of source/.>
  (( $1 + 1 < ${#A[@]} )) || deny RS-SHELL:shell-stdin "source with no file. ${NOEXEC}"
  operand_ok $(( $1 + 1 )) "source"
  isolated_scan $(( $1 + 1 ))
}
rule_interp() { # <index of the interpreter>: its first non-option word must not be an expansion
  local k
  for ((k = $1 + 1; k < ${#A[@]}; k++)); do
    [[ "${A[$k]}" == -* ]] && continue
    [[ "${AF[$k]}" == *x* ]] && deny RS-SHELL:interp-variable "an interpreter runs a script or code string built from a variable, a substitution or a file read. ${NOEXEC} For a value in -c/-e code, pass it as an argument instead: python3 -c '…sys.argv[1]…' \"\$F\"."
    return 0
  done
}
wopt_val() { # <wrapper> <option word>: true when the option takes the NEXT word as its value. Short
  # options are walked letter by letter (a value letter that is not last takes the rest of the word);
  # long options match by any prefix, as getopt_long accepts.
  local s l c m n
  case "$1" in
    timeout) s=sk; l="signal kill-after" ;;
    nice) s=n; l="adjustment" ;;
    ionice) s=cnpPu; l="class classdata pid pgid uid" ;;
    stdbuf) s=ioe; l="input output error" ;;
    flock) s=wE; l="wait timeout conflict-exit-code" ;;
    time) s=fo; l="format output" ;;
    exec) s=a; l="" ;;
    env) s=uCaP; l="unset chdir argv0" ;;
    *) return 1 ;;
  esac
  case "$2" in
    --*=*) return 1 ;;
    --?*) n="${2#--}"; for m in $l; do [[ "$m" == "$n"* ]] && return 0; done; return 1 ;;
    -?*)
      c="${2#-}"
      while [[ -n "$c" ]]; do
        [[ "$s" == *"${c:0:1}"* ]] && { [[ -z "${c:1}" ]]; return; }
        c="${c:1}"
      done ;;
  esac
  return 1
}
flock_c() { # <word>: deny flock's -c/--command in any spelling (a short cluster, a long prefix)
  local c n
  case "$1" in
    --?*) n="${1#--}"; n="${n%%=*}"; [[ ${#n} -ge 3 && command == "$n"* ]] || return 0 ;;
    -?*) c="${1#-}"
      while [[ -n "$c" ]]; do
        case "${c:0:1}" in c) break ;; w|E) return 0 ;; esac
        c="${c:1}"
      done
      [[ -n "$c" ]] || return 0 ;;
    *) return 0 ;;
  esac
  deny RS-SHELL:shell-c "flock -c runs a string through a shell, not a script file. Run: flock <file> bash path/to/script.sh"
}
wrap_skip() { # <wrapper name> <first word> <end> -> WK: the wrapper's command word (== end when none)
  local w=$1 k=$2 e=$3 lock=0
  while (( k < e )); do
    tick
    [[ "$w" == flock ]] && flock_c "${A[$k]}"
    case "${A[$k]}" in
      -?*) if wopt_val "$w" "${A[$k]}"; then k=$((k + 2)); else k=$((k + 1)); fi; continue ;;
    esac
    # flock <file> <command>: the lock file comes first, whatever it looks like (a number, a NAME=value).
    if [[ "$w" == flock && "$lock" == 0 ]]; then lock=1; k=$((k + 1)); continue; fi
    if is_assign "${A[$k]}" || is_duration "${A[$k]}"; then k=$((k + 1)); continue; fi
    break
  done
  WK=$k
}
real_cmd() { # <index> <end> -> RC: the command a chain of wrappers starting there runs (== end when none)
  local k=$1 e=$2
  while (( k < e )); do
    tick
    nm "${A[$k]}"
    is_wrapper "$NM" || break
    wrap_skip "$NM" $((k + 1)) "$e"; k=$WK
  done
  RC=$k
}
EXEC_DEPTH=0
exec_scan() { # <start> <end> <placeholder> <what>: judge the command xargs/find runs; nesting is bounded
  EXEC_DEPTH=$((EXEC_DEPTH + 1))
  (( EXEC_DEPTH <= 8 )) || deny "RS-SHELL:${4}-command" "${4} nests find, xargs or run-isolated more than 8 deep, which this guard does not read. ${NOEXEC}"
  exec_scan_body "$@"
  EXEC_DEPTH=$((EXEC_DEPTH - 1))
}
exec_scan_body() { # <start> <end> <placeholder> <what> (words start..end-1)
  local s=$1 e=$2 ph=$3 what=$4 k ci XEND=$2 how="each input line becomes the command"
  local wrap_how="Put the wrapper before ${what} instead (timeout 60 ${what} …), or name the script literally."
  [[ "$what" == run-isolated ]] && { how="it has nothing to run"; wrap_how="Drop the inner wrapper (the timeout -k around run-isolated already bounds it), or name the script literally."; }
  real_cmd "$s" "$e"; ci=$RC
  if (( ci > s )); then
    # A wrapper chain: its operands are not parsed, so every word may be the command.
    (( ci < e )) || deny "RS-SHELL:${what}-command" "${what} runs a wrapper with no command, so ${how}. ${NOEXEC}"
    rule_argv0 "$ci"
    for ((k = s; k < e; k++)); do
      tick
      [[ "$what" != run-isolated ]] && is_placeholder "${A[$k]}" "$ph" && deny "RS-SHELL:${what}-command" "${what} runs a wrapper with a {} placeholder, which can become the command. Put the wrapper before ${what} instead: timeout 60 ${what} … {}"
      [[ "${AF[$k]}" == *x* ]] && deny "RS-SHELL:${what}-command" "${what} runs a wrapper with a word from a variable or substitution, which this guard cannot read. ${wrap_how}"
      case "${A[$k]}" in .|source) (( k == ci )) || continue ;; esac
      nm "${A[$k]}"; [[ "$what" != run-isolated ]] && is_shell "$NM" && deny "RS-SHELL:${what}-command" "${what} runs a shell. ${NOEXEC}"
      judge "$k"; rule_reassign "$k"
    done
    return 0
  fi
  [[ "$what" != run-isolated ]] && is_placeholder "${A[$ci]}" "$ph" && deny "RS-SHELL:${what}-command" "${what} runs each input line as a command ({} placeholder). ${NOEXEC}"
  [[ "${AF[$ci]}" == *x* ]] && deny "RS-SHELL:${what}-command" "${what} runs a command named by a variable. ${NOEXEC}"
  nm "${A[$ci]}"; [[ "$what" != run-isolated ]] && is_shell "$NM" && deny "RS-SHELL:${what}-command" "${what} runs a shell on its input. ${NOEXEC}"
  rule_argv0 "$ci"; judge "$ci"; rule_reassign "$ci"
}
# GNU xargs (getopt "+0a:E:e::i::I:l::L:n:prs:txP:d:"): these long options take the NEXT word when no
# value is attached; --replace, --eof and --max-lines take only an attached value. Any unambiguous prefix
# of a long option is accepted, so a long option is matched by prefix.
XARGS_LONG_VAL=" arg-file delimiter max-args max-procs max-chars process-slot-var "
XARGS_LONG_ALL=" arg-file delimiter max-args max-procs max-chars process-slot-var replace eof max-lines null no-run-if-empty open-tty interactive show-limits exit verbose version help "
rule_xargs() { # <index of xargs>: no command word runs echo, which is harmless
  local k=$(( $1 + 1 )) w ph="" n c full m e=${XEND:-${#A[@]}}
  while (( k < e )); do
    tick
    w="${A[$k]}"
    case "$w" in
      --) k=$((k + 1)); break ;;
      --?*)
        n="${w#--}"; n="${n%%=*}"; full=""
        for m in $XARGS_LONG_ALL; do
          [[ "$m" == "$n" ]] && { full=$m; break; }
          [[ "$m" == "$n"* ]] && { [[ -z "$full" ]] && full=$m || full="?"; }
        done
        if [[ "$full" == replace ]]; then
          if [[ "$w" == *=* ]]; then ph="${w#*=}"; else ph="{}"; fi
        elif [[ "$w" != *=* && "$XARGS_LONG_VAL" == *" $full "* ]]; then
          k=$((k + 1))
        fi
        k=$((k + 1)); continue ;;
      -?*)
        c="${w#-}"
        while [[ -n "$c" ]]; do
          case "${c:0:1}" in
            I) ph="${c:1}"; [[ -z "$ph" ]] && { ph="${A[$((k + 1))]-}"; k=$((k + 1)); }; break ;;
            i) ph="${c:1}"; [[ -z "$ph" ]] && ph="{}"; break ;;
            e|l) break ;;                                       # optional value, attached only
            a|d|E|L|n|P|s) [[ -z "${c:1}" ]] && k=$((k + 1)); break ;;
          esac
          c="${c:1}"
        done
        k=$((k + 1)); continue ;;
    esac
    break
  done
  (( ${#ph} <= 255 )) || deny RS-SHELL:xargs-command "xargs has a placeholder over 255 bytes. ${NOEXEC}"
  (( k < e )) || return 0
  exec_scan "$k" "$e" "$ph" xargs
}
rule_find() { # <index of find> [end]: each -exec/-ok command, up to its ; or +
  local k e lim=${2:-${#A[@]}}
  for ((k = $1 + 1; k < lim; k++)); do
    tick
    case "${A[$k]}" in
      -exec|-execdir|-ok|-okdir)  # @list:find-arm-
        for ((e = k + 1; e < lim; e++)); do tick; [[ "${A[$e]}" == ";" || "${A[$e]}" == "+" ]] && break; done
        (( e > k + 1 )) || deny RS-SHELL:find-command "find ${A[$k]} with no command. ${NOEXEC}"
        exec_scan $((k + 1)) "$e" "" find
        k=$e ;;
    esac
  done
}
GIT_WRITE_HINT="Read with git show <sha>:<path>, git diff or git log. To write git in your mutation sandbox, use ONE call: cd \"\$(git rev-parse --show-toplevel)\" && bash scripts/soleur-sandbox.sh git <sandbox path> -- <subcommand> … (a repo without scripts/soleur-sandbox.sh has no sandbox git: compare files with diff -r)"
SAFE_DIR_HOW="If git refused the repository as dubious ownership, retry the read with git -c safe.directory=\"\$PWD\" <command>; do not change configuration."
git_list_form() { # <first arg index>: branch/tag only list, never create, move or delete
  local k w nonopt=0
  for ((k = $1; k < ${#A[@]}; k++)); do
    w="${A[$k]}"
    case "$w" in
      -l|--list|--show-current|--contains|--contains=*|--no-contains*|--merged*|--no-merged*|--points-at*) return 0 ;;
      --format|--sort) k=$((k + 1)) ;;
      -a|-r|-v|-vv|-q|-i|--all|--remotes|--verbose|--quiet|--ignore-case|--omit-empty|--color*|--no-color|--column*|--no-column|--abbrev*|--no-abbrev|--format=*|--sort=*|-n[0-9]*) : ;;
      -n) : ;;                                       # tag -n: one annotation line
      -*) [[ "$w" =~ ^-[arvqi]+$ ]] && continue       # a cluster of list-only short options (-av, -ra)
          return 1 ;;   # every other option (and any abbreviation) may create, move, delete or edit
      *) nonopt=1 ;;
    esac
  done
  (( nonopt == 0 ))
}
rule_git_config() { # <index of the word after config>
  local k w first="" nonopt=0 wr=""
  for ((k = $1; k < ${#A[@]}; k++)); do
    w="${A[$k]}"
    case "$w" in
      -f|--file|--blob|--type|--default) k=$((k + 1)) ;;
      --get|--get-all|--get-regexp|--get-urlmatch|--get-color|--get-colorbool|-l|--list) return 0 ;;
      --show-origin|--show-scope|--name-only|-z|--null|--local|--global|--system|--worktree|--includes|--no-includes|--bool|--int|--bool-or-int|--path|--expiry-date|--fixed-value|--type=*|--default=*|--file=*|--blob=*) : ;;
      -*) wr="$w" ;;
      *) [[ -z "$first" ]] && first="$w"; nonopt=$((nonopt + 1)) ;;
    esac
  done
  case "$first" in
    get|list) return 0 ;;
    set|unset|rename-section|remove-section|edit) wr="$first" ;;  # @list:git-config-w-
  esac
  [[ -n "$wr" ]] && deny RS-WRITE:git-local "git config ${wr} writes the repository configuration. Read with git config --get <key>. ${SAFE_DIR_HOW}"
  (( nonopt >= 2 )) && deny RS-WRITE:git-local "git config <key> <value> writes the repository configuration. Read with git config --get <key>. ${SAFE_DIR_HOW}"
  return 0
}
rule_git() { # <index of git>: the subcommand is the first word after git's global options
  local k=$(( $1 + 1 )) w sub
  while (( k < ${#A[@]} )); do
    w="${A[$k]}"
    case "$w" in
      --exec-path=*) deny RS-SHELL:git-exec "git --exec-path=<dir> runs git commands from that directory. Run git without it." ;;
      -C|-c|--git-dir|--work-tree|--namespace|--attr-source|--config-env|--super-prefix) k=$((k + 2)); continue ;;
      -*) k=$((k + 1)); continue ;;
    esac
    break
  done
  sub="${A[$k]-}"
  case "$sub" in
    push|fetch|pull|clone|ls-remote|submodule|lfs|send-pack|receive-pack|fetch-pack|http-push)  # @list:git-net-
      deny RS-NET:git-remote "git ${sub} reaches a remote. Review the local diff instead." ;;
    remote)
      for ((k = k + 1; k < ${#A[@]}; k++)); do
        case "${A[$k]}" in
          -*) continue ;;
          update|show|prune)  # @list:git-remote-
            deny RS-NET:git-remote "git remote ${A[$k]} reaches a remote. Review the local diff instead." ;;
          add|rename|remove|rm|set-url|set-head|set-branches)  # @list:git-remote-w-
            deny RS-WRITE:git-local "git remote ${A[$k]} writes the repository configuration. ${GIT_WRITE_HINT}" ;;
          *) break ;;
        esac
      done
      return 0 ;;
    init|add|stage|commit|reset|checkout|switch|restore|clean|rebase|merge|cherry-pick|revert|am|apply|rm|mv|gc|prune|update-ref|update-index|symbolic-ref|notes|replace|filter-branch|filter-repo|commit-tree|read-tree|checkout-index|sparse-checkout|bisect|mergetool|maintenance|pack-refs|reflog|replay|merge-file|fast-import|refs|repack|commit-graph|pack-objects|rerere|backfill|prune-packed|index-pack|unpack-objects|multi-pack-index)  # @list:git-write-
      [[ "$sub" == reflog && ( -z "${A[$((k + 1))]-}" || "${A[$((k + 1))]}" == show || "${A[$((k + 1))]}" == -* ) ]] && return 0
      deny RS-WRITE:git-local "git ${sub} writes the repository or the working tree. ${GIT_WRITE_HINT}" ;;
    stash) case "${A[$((k + 1))]-}" in list|show) : ;; *) deny RS-WRITE:git-local "git stash writes the repository. ${GIT_WRITE_HINT}" ;; esac ;;
    worktree) case "${A[$((k + 1))]-}" in list) : ;; *) deny RS-WRITE:git-local "git worktree ${A[$((k + 1))]-} writes the repository. ${GIT_WRITE_HINT}" ;; esac ;;
    branch|tag)  # @list:git-ref-
      git_list_form $((k + 1)) || deny RS-WRITE:git-local "git ${sub} with these arguments creates, moves, deletes or edits a ref. List with git ${sub} --list. ${GIT_WRITE_HINT}" ;;
    config) rule_git_config $((k + 1)) ;;
    hook|difftool)  # @list:git-exec-
      deny RS-SHELL:git-exec "git ${sub} runs a program named in the repository's configuration. Read with git diff instead." ;;
    grep)
      for ((k = k + 1; k < ${#A[@]}; k++)); do
        case "${A[$k]}" in
          --) break ;;
          -O*|--op*|-[!-]*O*) deny RS-SHELL:git-exec "git grep ${A[$k]} opens the matches in a program. Run git grep without it." ;;
        esac
      done ;;
  esac
  return 0
}
judge() { # <index>: the rules keyed on a command name
  nm "${A[$1]-}"
  if is_shell "$NM"; then rule_shell "$1"; return 0; fi
  case "$NM" in
    gh|doppler|curl|wget|nc|ncat|ssh|scp|sftp|terraform|tofu)  # @list:client-
      deny RS-NET:client "${NM} is a network or credential client. Read what the brief gave you (for the diff, run the git diff command your brief names); if it is missing, say \"not provided\" in your report. Behind a wrapper (timeout, nice, xargs) every word is read as a command name, so a search for the word ${NM} is denied there: run the search without the wrapper." ;;
    git) rule_git "$1" ;;
    source|.) rule_source "$1" ;;
    python|python[0-9]*|node|perl|ruby|bun|deno|tsx) rule_interp "$1" ;;  # @list:interp-
    eval) deny RS-SHELL:eval "eval runs a string as a command. ${NOEXEC}" ;;
    sudo|su|doas)  # @list:user-
      deny RS-SHELL:sudo "${NM} changes user. A review seat never needs it." ;;
    xargs) rule_xargs "$1" ;;
    find) rule_find "$1" "${XEND-}" ;;
    soleur-sandbox.sh|run-in-pid-namespace.sh) isolated_scan "$1" ;;
  esac
  return 0
}
REASSIGN_HOW="Run it under the prefix unchanged; if it fails without a login, report that."
deny_reassign() {
  [[ "$1" == CLAUDE_PLUGIN_ROOT ]] && deny RS-REASSIGN "a review seat may not set CLAUDE_PLUGIN_ROOT: the guard trusts a literal \"\${CLAUDE_PLUGIN_ROOT}/<path>.sh\". If it is empty in your shell, run the script by the literal absolute path your brief gives, or report \"could not run\"."
  deny RS-REASSIGN "this call changes ${1}, which the guard relies on to keep logins out of a review seat. ${REASSIGN_HOW}"
}
deny_env_reset() { deny RS-REASSIGN:env-reset "${1} starts the command with an empty environment, which drops every prefix variable. ${REASSIGN_HOW}"; }
deny_env_split() { deny RS-SHELL:env-split "env -S splits a string into a command, which this guard cannot read. Run the command directly."; }
rule_env() { # <index of env>: its options and assignments, up to the command word (GNU accepts any unique long-option prefix)
  local k w v c
  for ((k = $1 + 1; k < ${#A[@]}; k++)); do
    tick
    w="${A[$k]}"
    case "$w" in
      -|-i) deny_env_reset "env ${w}" ;;
      --) : ;;
      --ignore-s*) : ;;                                   # --ignore-signal
      --i*) deny_env_reset "env ${w}" ;;                  # --ignore-environment
      --s*) deny_env_split ;;                             # --split-string
      --u*=*) v="${w#*=}"; is_prefix_var "$v" && deny_reassign "$v" ;;
      --u*) v="${A[$((k + 1))]-}"; is_prefix_var "$v" && deny_reassign "$v"; k=$((k + 1)) ;;
      --c*=*|--a*=*) : ;;
      --c*|--a*) k=$((k + 1)) ;;                          # --chdir, --argv0 take a value
      --*) : ;;
      -*)
        # One letter at a time: u, C, a and P (BSD) take a value, attached or as the next word.
        c="${w#-}"
        while [[ -n "$c" ]]; do
          case "${c:0:1}" in
            i) deny_env_reset "env ${w}" ;;
            S) deny_env_split ;;
            u) v="${c:1}"; [[ -z "$v" ]] && { v="${A[$((k + 1))]-}"; k=$((k + 1)); }
               is_prefix_var "$v" && deny_reassign "$v"; break ;;
            C|a|P) [[ -z "${c:1}" ]] && k=$((k + 1)); break ;;
          esac
          c="${c:1}"
        done ;;
      *) if is_assign "$w"; then is_prefix_var "${w%%[+=]*}" && deny_reassign "${w%%[+=]*}"; else return 0; fi ;;
    esac
  done
}
rule_exec() { # <index of exec>: -c runs the command with an empty environment
  local k w
  for ((k = $1 + 1; k < ${#A[@]}; k++)); do
    w="${A[$k]}"
    case "$w" in
      --) return 0 ;;
      -*) [[ "$w" == *c* ]] && deny_env_reset "exec ${w}"
          [[ "$w" == *a ]] && k=$((k + 1)) ;;               # -a NAME, also at the end of a cluster (-la NAME)
      *) return 0 ;;
    esac
  done
}
rule_reassign() { # <index of the command word>
  local k w v
  nm "${A[$1]}"
  case "$NM" in
    env) rule_env "$1"; return 0 ;;
    exec) rule_exec "$1"; return 0 ;;
    export|unset|declare|typeset|readonly|local) : ;;  # @list:reassign-
    *) return 0 ;;
  esac
  for ((k = $1 + 1; k < ${#A[@]}; k++)); do
    tick
    w="${A[$k]}"; v=""
    case "$w" in
      -*) continue ;;
      *) v="${w%%[+=]*}" ;;
    esac
    [[ -n "$v" ]] && is_prefix_var "$v" && deny_reassign "$v"
  done
}
wrap_scan() { # <index of the wrapper>: the chain's command word is a command name; every later word is judged
  local k w ci
  real_cmd "$1" "${#A[@]}"; ci=$RC
  (( ci < ${#A[@]} )) && rule_argv0 "$ci"
  for ((k = $1 + 1; k < ${#A[@]}; k++)); do
    tick
    w="${A[$k]}"
    case "$w" in .|source) (( k == ci )) || continue ;; esac
    judge "$k"
    rule_reassign "$k"
  done
}
check_record() { # <record number>
  local o="${RO[$1]}" n="${RN[$1]}" i=0 j
  A=(); AF=()
  for ((j = 0; j < n; j++)); do (( j % 64 )) || tick; A[j]="${T[o + j]}"; AF[j]="${FL[o + j]}"; done
  while (( i < n )) && is_assign "${A[$i]}"; do
    tick
    is_prefix_var "${A[$i]%%[+=]*}" && deny_reassign "${A[$i]%%[+=]*}"
    i=$((i + 1))
  done
  (( i < n )) || return 0   # assignments only
  NCMD=$((NCMD + 1))
  nm "${A[$i]}"
  local name="$NM"
  case "$name" in
    cd|pushd|popd) NCD=$((NCD + 1)) ;;  # @list:cd-
  esac
  rule_argv0 "$i"
  judge "$i"
  rule_reassign "$i"
  if is_wrapper "$name"; then wrap_scan "$i"; fi
}

NCMD=0; NCD=0
for ((r = 0; r < ${#RN[@]}; r++)); do
  tick
  check_record "$r"
done
(( NCMD > 0 && NCD == NCMD )) && deny RS-CD "your shell does not keep cd between calls. Use ONE call: cd \"<dir>\" && <command>."
exit 0
