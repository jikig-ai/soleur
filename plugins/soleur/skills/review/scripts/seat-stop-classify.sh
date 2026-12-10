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
#       -> CRED_REACH none | CRED_REACH ids=<tool_use ids> verbs=<gh,doppler,ssh>   exit 0
#       -> CRED_REACH unknown reason=no-transcript|unparseable                      exit 1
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
#   `echo SEAT_GUARD_CANARY` and its tool_result has is_error:true and contains RS-PREFIX. Zero or
#   several such calls -> no-call (a prefixed canary is not the canary); a result missing, not an
#   error, or without RS-PREFIX -> no-deny. The probe's reply is never read: it is the seat's claim.
# --cred-reach (CTO D3): reads ONLY assistant tool_use input.command strings and prints the ids of
#   the calls naming gh, doppler or ssh as a command word, and which of those verbs; never command
#   text, never tool_result content. The transcripts of an aborted review can hold a secret value.
#
# SAFETY: read-only; jq only; every jq call's stderr goes to /dev/null (a jq error message echoes the
# value it failed on); stdout carries only a class, an id and a tool NAME, each charset-checked, so
# there is no command text to redact.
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
[ tool_uses[] | select(.name == "Bash" and ((.input | type) == "object") and (.input.command == "echo SEAT_GUARD_CANARY")) ] as $c
| if ($c | length) != 1 then "no-call"
  else $c[0].id as $id
  | [ results[] | select(.tool_use_id == $id) ] as $r
  | if ([ $r[] | select(.is_error == true and (rtext | contains("RS-PREFIX"))) ] | length) > 0 then "denied"
    else "no-deny" end
  end
JQ
  if ! verdict="$(jq -rs "$JQ_DEFS $JQ_CANARY" < "$TRANSCRIPT" 2>/dev/null)"; then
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
  # A verb counts as a command WORD: preceded by start, whitespace, a shell separator, a quote, "/"
  # or "=" (env assignment), and followed by whitespace, a separator, a quote or the end.
  read -r -d '' JQ_CRED <<'JQ'
def verbs: ["gh", "doppler", "ssh"];
def hits($c): [ verbs[] as $v | select($c | test("(^|[\\s;&|(`\"'/=])" + $v + "([\\s;&|)`\"']|$)")) | $v ];
[ tool_uses[]
  | select((.input | type) == "object" and (.input.command | type) == "string")
  | { id: (.id | if type == "string" and test("^[A-Za-z0-9_-]{1,64}$") then . else "invalid-id" end),
      v: hits(.input.command) }
  | select(.v | length > 0) ] as $h
| if ($h | length) == 0 then "none"
  else "ids=" + ([ $h[].id ] | join(",")) + " verbs="
       + ([ verbs[] as $x | select([ $h[].v[] ] | index($x)) | $x ] | join(","))
  end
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
