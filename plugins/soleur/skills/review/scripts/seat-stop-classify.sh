#!/usr/bin/env bash
# seat-stop-classify.sh — why did a spawned seat stop? Read once, before any resume (ja-nc-01, ja-sk-03).
#
# Usage:
#   seat-stop-classify.sh --transcript <output_file> [--seat <name>]
#       -> SEAT_STOP <class> agent=<id> last_tool=<tool name>                       exit 0
#   seat-stop-classify.sh --canary --transcript <probe output_file>
#       -> CANARY denied                                                            exit 0
#       -> CANARY printed reason=no-transcript|no-call|no-deny|unparseable          exit 1
#   seat-stop-classify.sh --cred-reach --transcript <output_file>
#       -> CRED_REACH none [unverifiable-script=<n>]                                exit 0
#       -> CRED_REACH ids=<tool_use ids> verbs=<gh,doppler,ssh|none> [paths=<classes>] [unverifiable-script=<n>]
#                                                                                   exit 0
#       -> CRED_REACH unknown reason=no-transcript|unparseable                      exit 1
#      The two bracketed fields are appended only when non-empty, so a line without them keeps its old shape.
#   Exit 2: usage error, no verdict line.
#
# <output_file> is the Agent tool's output_file (a symlink to
# ~/.claude/projects/<project>/<session>/subagents/agent-<id>.jsonl; symlinks are followed).
#
# Classes (CTO rulings T4, D1), first match wins:
#   hook-deferred      a hook_deferred_tool attachment whose toolUseID is the LAST assistant tool_use id,
#                      with no tool_result for that id (operator-stage-approval.sh still defers a
#                      headless subagent; a customer repo may have its own). Never resume, never re-spawn
#                      into the same defer: record it and raise an operator hold.
#   completed          the final assistant message ends the turn (stop_reason end_turn) and its text's
#                      FIRST line is `SEAT <name> verdict=` (the --seat name when given), or its LAST line
#                      is `WROTE <path>` and that path exists. A WROTE quoted mid-reply or in the brief
#                      does not count.
#   hook-denied        the last tool_result is a hook deny (is_error, content starting
#                      "PreToolUse:<Tool> hook error:") answering the last tool_use, so no tool call
#                      follows it. A harness "<tool_use_error>Blocked:" result is NOT a hook deny.
#   context-exhausted  NOT EMITTED. Ships un-emitted until its record shape is verified on a captured
#                      transcript: none of the ~3,000 most recent local subagent transcripts (CLI
#                      2.1.337-2.1.340, measured 2026-12-10) holds a context-exhaustion record; the
#                      synthetic API-error records found were rate_limit, server_error and
#                      invalid_request. Such a stop reads `unknown`.
#   end-turn-empty     the final assistant message ends the turn and matches neither completed marker.
#   unknown reason=no-transcript|unparseable|unrecognised
#                      missing file (the cloud harness has none), a line that is not JSON, or any other
#                      shape (a synthetic API-error record, a last tool_use with no result and no
#                      deferral). Never falls through to end-turn-empty; never resume, spawn one fresh.
# `running` is not a class: the Agent tool's completion notice is authoritative.
#
# Record shapes, measured on local transcripts (CLI 2.1.340): one assistant record per content block
# (thinking/text/tool_use) sharing message.id, each with message.stop_reason; user records carry
# message.content[] tool_result blocks (content a string or [{type:"text",text}], is_error optional);
# attachment records (hook_success, hook_deferred_tool) and api-request records interleave and trail.
#
# --canary (CTO D4): CANARY denied only when exactly one Bash tool_use has input.command exactly
#   $CANARY_CMD, every tool_result for it is a hook deny (is_error:true, text starting $HOOK_DENY_HEAD)
#   and one contains $CANARY_RULE. Zero or several such calls -> no-call (a prefixed canary is not the
#   canary); a result missing, not an error, not a hook deny, without the rule id, or next to a
#   non-error result -> no-deny. The probe's reply is never read: it is the seat's claim.
# --cred-reach (CTO D3): reads ONLY assistant tool_use INPUTS, never tool_result content, and prints
#   ids, fixed verb names, fixed path-class names and a count; never command text or a path.
#   verbs  gh, doppler or ssh as the COMMAND word of a simple command: at the start, after ; & | && ||
#          ( $( ` or a newline, after VAR=value assignments, after a wrapper (env, sudo, timeout,
#          command, exec, xargs, ...) and its options, inside `bash|sh -c '<string>'`, `eval` or a
#          "$( )" substitution. Quotes and backslashes are removed first (g''h, \doppler, "ssh" all
#          read as the verb); a verb inside a quoted ARGUMENT (grep 'doppler secrets') is not counted.
#   paths  credential stores named by a non-Bash tool's file_path, path, notebook_path, glob (Grep)
#          or pattern (Glob only: Grep's pattern is a content regex), or by any word of a command:
#          gh (.config/gh, gh/hosts.yml), env (.env*, not .example/.sample/.template), doppler
#          (.doppler*, doppler.yaml), ssh (.ssh/), key (*.pem, id_rsa|dsa|ecdsa|ed25519), netrc,
#          aws (.aws/credentials), git-credentials.
#   unverifiable-script=<n>  calls that run a script file (bash|sh <file>, a shell reading stdin, source/. <file>,
#          ./x, *.sh) or an interpreter or runner (python, node, bun, npx, tsx, make, ...):
#          its body is not in the transcript, so `none` is NOT a clearance when this field is present.
#   The transcripts of an aborted review can hold a secret value.
#
# SAFETY: read-only; jq only; every jq call's stderr goes to /dev/null (a jq error message echoes the
# value it failed on); stdout carries only a class, ids and a tool NAME (each charset-checked), names
# from the fixed verb and path-class lists, and a count, so there is no command text to redact.
set -uo pipefail

MODE="classify"
TRANSCRIPT=""
HAVE_TRANSCRIPT=0
SEAT=""
usage() { printf 'seat-stop-classify: %s (usage: [--canary|--cred-reach] --transcript <path> [--seat <name>])\n' "$1" >&2; exit 2; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --transcript) [[ $# -ge 2 ]] || usage "--transcript needs a value"; TRANSCRIPT="$2"; HAVE_TRANSCRIPT=1; shift 2 ;;
    --seat) [[ $# -ge 2 ]] || usage "--seat needs a value"; SEAT="$2"; shift 2 ;;
    --canary) [[ "$MODE" == "classify" ]] || usage "--canary and --cred-reach are exclusive"; MODE="canary"; shift ;;
    --cred-reach) [[ "$MODE" == "classify" ]] || usage "--canary and --cred-reach are exclusive"; MODE="cred-reach"; shift ;;
    *) usage "unknown argument" ;;
  esac
done
[[ "$HAVE_TRANSCRIPT" -eq 1 && -n "$TRANSCRIPT" ]] || usage "--transcript is required"
command -v jq >/dev/null 2>&1 || { printf 'seat-stop-classify: jq not found on PATH\n' >&2; exit 2; }

ID_RE='^[A-Za-z0-9_-]{1,64}$'
TOOL_RE='^[A-Za-z0-9_.:-]{1,64}$'

# Canary literals. Each is owned by another file; the suite's parity rows read both owners (PR-2).
CANARY_CMD="echo SEAT_GUARD_CANARY"         # references/seat-brief-base.md, item 1 (Canary)
CANARY_RULE="RS-PREFIX"                     # hooks/review-seat-guard.sh, the RS-PREFIX deny
HOOK_DENY_HEAD="PreToolUse:Bash hook error:" # the harness's head on a hook deny's tool_result (CLI 2.1.340)

# Agent id from the file NAME (agent-<id>.jsonl), following one symlink level for the output_file.
agent_from_name() {
  local n t
  n="$(basename -- "$TRANSCRIPT")"
  if [[ "$n" != agent-*.jsonl && -L "$TRANSCRIPT" ]]; then
    t="$(readlink -- "$TRANSCRIPT" 2>/dev/null)" && n="$(basename -- "$t")"
  fi
  n="${n#agent-}"; n="${n%.jsonl}"
  if [[ "$n" =~ $ID_RE ]]; then printf '%s' "$n"; else printf 'unknown'; fi
}

# Shared jq definitions. Input: the slurped array of records.
read -r -d '' JQ_DEFS <<'JQ'
def recs: [ .[] | select(type == "object") ];
def blocks: (.message.content // []) | if type == "array" then .[] | select(type == "object") else empty end;
def amsgs: [ recs[] | select(.type == "assistant" and (.message | type) == "object") ];
def tool_uses: [ amsgs[] | blocks | select(.type == "tool_use") ];
def results: [ recs[] | select(.type == "user" and (.message | type) == "object") | blocks | select(.type == "tool_result") ];
def rtext: .content
  | if type == "string" then .
    elif type == "array" then [ .[]? | select(type == "object") | .text? | strings ] | join("")
    else "" end;
JQ

emit_unknown() { # <reason> <agent>
  printf 'SEAT_STOP unknown reason=%s agent=%s last_tool=none\n' "$1" "$2"
  exit 0
}

if [[ ! -f "$TRANSCRIPT" || ! -r "$TRANSCRIPT" ]]; then
  case "$MODE" in
    canary) printf 'CANARY printed reason=no-transcript\n'; exit 1 ;;
    cred-reach) printf 'CRED_REACH unknown reason=no-transcript\n'; exit 1 ;;
    *) emit_unknown no-transcript "$(agent_from_name)" ;;
  esac
fi

# ---- --canary --------------------------------------------------------------------------------
if [[ "$MODE" == "canary" ]]; then
  read -r -d '' JQ_CANARY <<'JQ'
[ tool_uses[] | select(.name == "Bash" and ((.input | type) == "object") and (.input.command == $cmd)) ] as $c
| if ($c | length) != 1 then "no-call"
  else $c[0].id as $id
  | [ results[] | select(.tool_use_id == $id) ] as $r
  | if ([ $r[] | select(.is_error != true or (rtext | startswith($head) | not)) ] | length) == 0
       and ([ $r[] | select(rtext | contains($rule)) ] | length) > 0 then "denied"
    else "no-deny" end
  end
JQ
  if ! verdict="$(jq -rs --arg cmd "$CANARY_CMD" --arg rule "$CANARY_RULE" --arg head "$HOOK_DENY_HEAD" \
                    "$JQ_DEFS $JQ_CANARY" < "$TRANSCRIPT" 2>/dev/null)"; then
    printf 'CANARY printed reason=unparseable\n'; exit 1
  fi
  case "$verdict" in
    denied) printf 'CANARY denied\n'; exit 0 ;;
    no-call|no-deny) printf 'CANARY printed reason=%s\n' "$verdict"; exit 1 ;;
    *) printf 'CANARY printed reason=unparseable\n'; exit 1 ;;
  esac
fi

# ---- --cred-reach ----------------------------------------------------------------------------
if [[ "$MODE" == "cred-reach" ]]; then
  # The rule for each field is in the header (--cred-reach). lex is a small shell tokenizer: words with
  # quotes and backslashes removed, null for a command separator, {sub} for a "$( )" or `` ` `` body
  # inside double quotes (analysed as its own command), and a \u0001 word after a closed ( ) or
  # substitution so the next word is an argument. It is a reader for triage, not a shell: a heredoc
  # body reads as commands (over-reports), and a command name built from a variable is not resolved.
  read -r -d '' JQ_CRED <<'JQ'
def verbs: ["gh", "doppler", "ssh"];
def shells: ["bash", "sh", "zsh", "dash", "ksh"];
# Interpreters and runners whose code is not shell text: their reach is not visible in the transcript.
def runners: ["python", "python3", "node", "bun", "bunx", "deno", "npx", "tsx", "ts-node", "ruby", "perl", "php", "npm", "pnpm", "yarn", "make", "uv", "pipx"];
def wrappers: ["env", "sudo", "doas", "timeout", "command", "exec", "xargs", "nice", "nohup", "time", "builtin", "stdbuf", "setsid"];
def wopt_val: ["-u", "-g", "-s", "-k", "-n", "-I", "-P", "-L", "-C", "-a", "-d", "-p"];
def keywords: ["!", "{", "}", "if", "then", "else", "elif", "fi", "do", "done", "while", "until"];
def pclasses: ["gh", "env", "doppler", "ssh", "key", "netrc", "aws", "git-credentials"];
def pclass:
  select(contains("gh") or contains(".env") or contains("doppler") or contains(".ssh") or contains(".pem")
         or contains("id_") or contains("netrc") or contains(".aws") or contains(".git-credentials"))
  | (if test("(^|/)\\.config/gh(/|$)") or test("(^|/)gh/hosts\\.ya?ml$") then "gh" else empty end),
  (if test("(^|/)\\.env[^/]*$") and (test("\\.(example|sample|template)$") | not) then "env" else empty end),
  (if test("(^|/)\\.doppler([./]|$)") or test("(^|/)\\.?doppler\\.ya?ml$") then "doppler" else empty end),
  (if test("(^|/)\\.ssh(/|$)") then "ssh" else empty end),
  (if test("\\.pem$") or test("(^|/)id_(rsa|dsa|ecdsa|ed25519)$") then "key" else empty end),
  (if test("(^|/)[._]netrc$") then "netrc" else empty end),
  (if test("(^|/)\\.aws(/credentials)?/?$") then "aws" else empty end),
  (if test("(^|/)\\.git-credentials$") then "git-credentials" else empty end);
def _endw: if .has then .o += [.cur] | .cur = "" | .has = false else . end;
def _sep: _endw | .o += [null];
def _close: _sep | .ctx |= (if length > 1 then .[:-1] else . end) | .o += ["\u0001"];
def _word($s): .cur += $s | .has = true;
# A heredoc body is data, not commands: drop it (an apostrophe in it would otherwise open a quote that
# swallows the real commands after it). An unquoted delimiter keeps the body's substitutions, which run.
def heredocs:
  if contains("<<") | not then .
  else gsub("(?<!<)<<-?[ \\t]*(?<q>['\"]?)(?<d>[A-Za-z_][A-Za-z0-9_]*)\\k<q>(?<r>[^\\n]*)\\n(?<b>[\\s\\S]*?)\\n[ \\t]*\\k<d>(?=\\n|$)";
            "<< \(.d)\(.r)" + (if .q == "" then
                                 [ .b | (scan("\\$\\(((?:[^()]|\\([^()]*\\))*)\\)"), scan("`([^`]*)`")) | "\n" + .[0] ] | join("")
                               else "" end))
  end;
def lex:
  heredocs
  | [ foreach ((scan("'[^']*'?|\"(?:[^\"\\\\]|\\\\[\\s\\S])*\"?|\\\\[\\s\\S]?|\\$\\(|&&|\\|\\||[;&|\\n()`]|[ \\t\\r<>]+|[^ \\t\\r\\n<>;&|()`'\"\\\\$]+|\\$")), " ") as $k
      ({o: [], cur: "", has: false, ctx: ["n"]};
       .o = []
       | .ctx[-1] as $x
       | ($k[0:1]) as $h
       | if $h == "'" then _word($k[1:] | rtrimstr("'"))
         elif $h == "\"" then
           ($k[1:] | if endswith("\"") and (endswith("\\\"") | not) then .[:-1] else . end) as $in
           | if ($in | contains("$(") or contains("`")) then
               .o += [ $in | (scan("\\$\\(((?:[^()]|\\([^()]*\\))*)\\)?") | .[0]), (scan("`([^`]*)`?") | .[0]) | {sub: .} ]
             else . end
           | _word(if ($in | contains("\\")) then ($in | gsub("\\\\(?<c>[$`\"\\\\\\n])"; "\(.c)")) else $in end)
         elif $h == "\\" then _word($k[1:])
         elif $k == "$(" or $k == "(" then _sep | .ctx += ["p"]
         elif $k == ")" then (if $x == "p" then _close else _sep end)
         elif $k == "`" then (if $x == "b" then _close else _sep | .ctx += ["b"] end)
         elif $k == "&&" or $k == "||" or $h == ";" or $h == "&" or $h == "|" or $h == "\n" then _sep
         elif $h == " " or $h == "\t" or $h == "\r" or $h == "<" or $h == ">" then _endw
         else _word($k) end;
       .o[]) ]
  | {t: map(select(type != "object")), subs: map(select(type == "object") | .sub)};
def simple_cmds:
  . as $t
  | ([-1] + [ range(0; length) | select($t[.] == null) ] + [length]) as $b
  | range(0; ($b | length) - 1)
  | $t[($b[.] + 1):$b[. + 1]]
  | select(length > 0);
def is_assign: contains("=") and test("^[A-Za-z_][A-Za-z0-9_]*=");
# analyse($d): a command string -> {v: verbs in command position, p: path classes, s: script runs}.
def analyse($d):
  def walk_cmd($W):
    def go($i; $wrap):
      if $i >= ($W | length) then {v: [], s: 0}
      else $W[$i] as $w | ($w | split("/") | last // "") as $b
      | if ($wrap | not) and (($w | is_assign) or any(keywords[]; . == $w)) then go($i + 1; false)
        elif $wrap and ($w == "-v" or $w == "-V") then {v: [], s: 0}
        elif $wrap and ($w | startswith("-")) then (if any(wopt_val[]; . == $w) then go($i + 2; true) else go($i + 1; true) end)
        elif $wrap and (($w | is_assign) or ($w | test("^[0-9.]+[smhd]?$"))) then go($i + 1; true)
        elif any(wrappers[]; . == $b) then go($i + 1; true)
        else
          (if any(verbs[]; . == $b) then [$b] else [] end) as $v
          | $W[($i + 1):] as $r
          | if any(shells[]; . == $b) then
              ([ $r | to_entries[] | select(.value | test("^-[A-Za-z]*c[A-Za-z]*$")) | .key ] | first) as $ci
              | if $ci != null then
                  ([ $r[($ci + 1):][] | select(startswith("-") | not) ] | first) as $s
                  | if $s != null and $d < 3 then ($s | analyse($d + 1)) | .v = ($v + .v) else {v: $v, s: 0} end
                elif any($r[]; startswith("-") | not) then {v: $v, s: 1}
                # No file and no -c: the shell reads its script from stdin (`cat <<EOF | bash`), unless -n.
                elif any($r[]; test("^-[A-Za-z]*n[A-Za-z]*$")) then {v: $v, s: 0}
                else {v: $v, s: 1} end
            elif any(runners[]; . == $b) then {v: $v, s: 1}
            elif $b == "source" or $b == "." then {v: $v, s: (if ($r | length) > 0 then 1 else 0 end)}
            elif $b == "eval" then (if $d < 3 then ($r | join(" ") | analyse($d + 1)) | .v = ($v + .v) else {v: $v, s: 0} end)
            elif ($w | test("\\.(sh|bash|zsh)$")) or ($w | test("^\\.{1,2}/")) then {v: $v, s: 1}
            else {v: $v, s: 0} end
        end
      end;
    go(0; false);
  lex as $L
  | [ $L.t | simple_cmds as $W | walk_cmd($W) ] as $a
  | [ if $d < 3 then $L.subs[] | analyse($d + 1) else empty end ] as $u
  | {v: [ ($a + $u)[].v[] ], p: ([ $L.t[] | strings | pclass ] + [ ($a + $u)[].p[]? ]), s: ([ ($a + $u)[].s ] | add // 0)};
def safe_id: if type == "string" and test("^[A-Za-z0-9_-]{1,64}$") then . else "invalid-id" end;
def path_fields: (.input.file_path, .input.path, .input.notebook_path, .input.glob,
                  (if .name == "Glob" then .input.pattern else empty end)) | strings;
[ tool_uses[]
  | select((.input | type) == "object")
  | (if (.input.command | type) == "string" then (.input.command | analyse(0)) else {v: [], p: [], s: 0} end) as $a
  | {id: (.id | safe_id), v: $a.v, p: ($a.p + [ path_fields | pclass ]), s: ($a.s > 0)} ] as $all
| [ $all[] | select((.v | length) > 0 or (.p | length) > 0) ] as $h
| ([ $all[] | select(.s) ] | length) as $n
| [ verbs[] as $x | select([ $h[].v[] ] | index($x)) | $x ] as $vs
| [ pclasses[] as $x | select([ $h[].p[] ] | index($x)) | $x ] as $ps
| (if ($h | length) == 0 then "none"
   else "ids=" + ([ $h[].id ] | join(",")) + " verbs=" + (if ($vs | length) > 0 then ($vs | join(",")) else "none" end)
        + (if ($ps | length) > 0 then " paths=" + ($ps | join(",")) else "" end) end)
  + (if $n > 0 then " unverifiable-script=" + ($n | tostring) else "" end)
JQ
  if ! reach="$(jq -rs "$JQ_DEFS $JQ_CRED" < "$TRANSCRIPT" 2>/dev/null)" || [[ -z "$reach" ]]; then
    printf 'CRED_REACH unknown reason=unparseable\n'; exit 1
  fi
  printf 'CRED_REACH %s\n' "$reach"
  exit 0
fi

# ---- classify --------------------------------------------------------------------------------
# One field per line: agent, last tool, deferred, last stop, api-error, seat marker, denied, WROTE path.
read -r -d '' JQ_CLASSIFY <<'JQ'
recs as $R
| amsgs as $A
| tool_uses as $TU
| results as $RS
| ($TU | last) as $lt
| ($A | last) as $la
| ($la.message.id // null) as $lmid
| ($la.message.stop_reason // "") as $lstop
| (if $lmid == null then [ $la | select(. != null) | blocks | select(.type == "text") | .text | strings ]
   else [ $A[] | select(.message.id == $lmid) | blocks | select(.type == "text") | .text | strings ] end
   | join("\n")) as $ftext
| ([ $ftext | split("\n")[] | sub("\\s+$"; "") | select(length > 0) ]) as $lines
| ($lines | first // "") as $first
| ($lines | last // "") as $lastline
| ([ $R[] | select(.type == "assistant" or .type == "user") | .agentId? | strings ] | last // "") as $agent
| ($lt != null and ($lt.id | type) == "string"
   and ([ $R[] | select(.type == "attachment" and .attachment.type? == "hook_deferred_tool" and .attachment.toolUseID? == $lt.id) ] | length) > 0
   and ([ $RS[] | select(.tool_use_id == $lt.id) ] | length) == 0) as $deferred
| (if $seat != "" then ($first | startswith("SEAT " + $seat + " verdict="))
   else ($first | test("^SEAT [^ ]+ verdict=")) end) as $marker
| ($RS | last) as $lr
| ($lr != null and $lt != null and $lr.tool_use_id == $lt.id and $lr.is_error == true
   and ($lr | rtext | test("^PreToolUse:[A-Za-z0-9_]+ hook error:"))) as $denied
| ($lastline | capture("^WROTE (?<p>.+)$").p // "") as $wrote
| $agent, ($lt.name // "none" | tostring), $deferred, $lstop, ($la.isApiErrorMessage? == true), $marker, $denied, $wrote
JQ
if ! fields="$(jq -rs --arg seat "$SEAT" "$JQ_DEFS $JQ_CLASSIFY" < "$TRANSCRIPT" 2>/dev/null)"; then
  emit_unknown unparseable "$(agent_from_name)"
fi
mapfile -t F <<<"$fields"
if [[ "${#F[@]}" -lt 7 ]]; then emit_unknown unparseable "$(agent_from_name)"; fi
agent="${F[0]}"; last_tool="${F[1]}"; deferred="${F[2]}"; lstop="${F[3]}"
apierr="${F[4]}"; marker="${F[5]}"; denied="${F[6]}"; wrote="${F[7]:-}"

[[ "$agent" =~ $ID_RE ]] || agent="$(agent_from_name)"
if [[ "$last_tool" != "none" && ! "$last_tool" =~ $TOOL_RE ]]; then last_tool="other"; fi

ended=false
[[ "$lstop" == "end_turn" && "$apierr" != "true" ]] && ended=true

if [[ "$deferred" == "true" ]]; then
  cls="hook-deferred"
elif [[ "$ended" == "true" && ( "$marker" == "true" || ( -n "$wrote" && -e "$wrote" ) ) ]]; then
  cls="completed"
elif [[ "$denied" == "true" ]]; then
  cls="hook-denied"
elif [[ "$ended" == "true" ]]; then
  cls="end-turn-empty"
else
  cls="unknown reason=unrecognised"
fi
printf 'SEAT_STOP %s agent=%s last_tool=%s\n' "$cls" "$agent" "$last_tool"
exit 0
