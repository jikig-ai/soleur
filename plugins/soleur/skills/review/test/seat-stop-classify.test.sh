#!/usr/bin/env bash
#
# Tests for seat-stop-classify.sh (ja-nc-01 + ja-sk-03; CTO rulings T4, D1, D3, D4). Every fixture
# is a SYNTHESIZED JSONL transcript built here from the record shapes measured on local Claude Code
# subagent transcripts (CLI 2.1.340; `~/.claude/projects/<project>/<session>/subagents/agent-<id>.jsonl`):
#   - one assistant record per content block (thinking / text / tool_use), sharing message.id, each
#     carrying message.stop_reason ("tool_use" | "end_turn");
#   - a user record whose message.content[] holds {type:"tool_result", tool_use_id, content, is_error?},
#     content a string or an array of {type:"text", text};
#   - a hook deny is a tool_result with is_error:true whose content starts "PreToolUse:Bash hook error:";
#     a harness block reads "<tool_use_error>Blocked:" and is NOT a hook deny;
#   - {type:"attachment", attachment:{type:"hook_deferred_tool", toolUseID, toolName, toolInput}} marks
#     a deferral; {type:"attachment", attachment:{type:"hook_success", …}} and "api-request" records
#     trail real transcripts and carry no stop information;
#   - an API failure is a synthetic assistant record (model "<synthetic>", isApiErrorMessage:true,
#     stop_reason "stop_sequence").
# No content was copied from any real transcript (cq-test-fixtures-synthesized-only).
#
# Assertions are single-quoted `eval` bodies, expanded at assert time on purpose.
# shellcheck disable=SC2016
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
case "$DIR" in
  /?*) : ;;
  *) printf '[FATAL] suite dir is not absolute: %s\n' "$DIR" >&2; exit 2 ;;
esac
SUT="$(cd "${DIR}/../scripts" && pwd)/seat-stop-classify.sh"

passes=0
fails=0
# INDEPENDENT case counter (ADR-193): moves in assert(), never in the verdict helpers.
CASES=0

pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() {
  fails=$((fails + 1))
  printf '  FAIL %s\n' "$1"
  [[ -n "${2:-}" ]] && printf '       %s\n' "$2"
  return 0
}
assert() {
  CASES=$((CASES + 1))
  if eval "$2"; then
    pass "$1"
  else
    fail "$1" "${3:-$2}"
  fi
}

printf '\n=== seat-stop-classify ===\n\n'

command -v jq >/dev/null 2>&1 || { printf '[FATAL] jq is required by this suite\n' >&2; exit 2; }
[[ -f "$SUT" ]] || {
  printf '\n[FATAL] SUT missing at %s, nothing to test.\n' "$SUT" >&2
  exit 1
}

T="$(mktemp -d -t seatstop.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 2; }
case "$T" in
  /?*) : ;;
  *) printf '[FATAL] scratch dir not absolute: %s\n' "$T" >&2; exit 2 ;;
esac
trap 'rm -rf "$T"' EXIT

AGENT="a0f1x2t3u4r5e6"
# Synthetic secret, assembled at run time so the literal never sits whole in this file.
SECRET="SYNTHSECRET""-q7Zr2xK9vLm4Np8Wd3Ty"

# ── record builders (one JSON object per line, measured shape) ──────────────────────────────────
base() { jq -nc --arg t "$1" --arg a "$AGENT" '{type: $t, isSidechain: true, agentId: $a, version: "2.1.340",
  uuid: "00000000-0000-4000-8000-000000000000", timestamp: "2026-12-10T00:00:00.000Z"}'; }
a_tool() { # <msgid> <tool_use id> <tool name> <command>
  jq -c --arg m "$1" --arg i "$2" --arg n "$3" --arg c "$4" '. + {message: {id: $m, role: "assistant",
    model: "claude-fixture", stop_reason: "tool_use", usage: {input_tokens: 1, output_tokens: 1},
    content: [{type: "tool_use", id: $i, name: $n, input: {command: $c, description: "fixture"}}]}}' <<<"$(base assistant)"
}
a_text() { # <msgid> <stop_reason> <text>
  jq -c --arg m "$1" --arg s "$2" --arg x "$3" '. + {message: {id: $m, role: "assistant",
    model: "claude-fixture", stop_reason: $s, usage: {input_tokens: 1, output_tokens: 1},
    content: [{type: "text", text: $x}]}}' <<<"$(base assistant)"
}
a_think() { # <msgid> <stop_reason>
  jq -c --arg m "$1" --arg s "$2" '. + {message: {id: $m, role: "assistant", model: "claude-fixture",
    stop_reason: $s, content: [{type: "thinking", thinking: "", signature: "sig"}]}}' <<<"$(base assistant)"
}
a_tool_in() { # <msgid> <tool_use id> <tool name> <input JSON object> (Read/Grep/Glob/NotebookRead shapes)
  jq -c --arg m "$1" --arg i "$2" --arg n "$3" --argjson in "$4" '. + {message: {id: $m, role: "assistant",
    model: "claude-fixture", stop_reason: "tool_use", usage: {input_tokens: 1, output_tokens: 1},
    content: [{type: "tool_use", id: $i, name: $n, input: $in}]}}' <<<"$(base assistant)"
}
u_result() { # <tool_use id> <is_error true|false|absent> <content string> [array]
  local shape="${4:-string}"
  jq -c --arg i "$1" --arg e "$2" --arg x "$3" --arg sh "$shape" '. + {message: {role: "user",
    content: [ {type: "tool_result", tool_use_id: $i,
                content: (if $sh == "array" then [{type: "text", text: $x}] else $x end)}
               + (if $e == "absent" then {} else {is_error: ($e == "true")} end) ]}}' <<<"$(base user)"
}
u_prompt() { jq -c --arg x "$1" '. + {message: {role: "user", content: $x}}' <<<"$(base user)"; }
att_deferred() { # <tool_use id> <tool name>
  jq -c --arg i "$1" --arg n "$2" '. + {attachment: {type: "hook_deferred_tool", hookEvent: "PreToolUse",
    hookName: "PreToolUse:Bash", permissionMode: "default", toolName: $n, toolUseID: $i,
    toolInput: {command: "fixture-deferred-call"}}}' <<<"$(base attachment)"
}
att_success() { jq -c --arg i "$1" '. + {attachment: {type: "hook_success", hookEvent: "PreToolUse",
  hookName: "PreToolUse:Bash", toolUseID: $i, command: "fixture-hook", content: "", stdout: "",
  stderr: "", exitCode: 0, durationMs: 1}}' <<<"$(base attachment)"; }
# An api-request record carries an agentId too; a different one here proves the id is read from
# message records only.
api_req() { jq -c '{type: "api-request", agentId: "x", version: "2.1.340", id: "req_fixture"}' <<<'null'; }
api_error() { jq -c '. + {isApiErrorMessage: true, error: "rate_limit", message: {id: "msg_synth",
  role: "assistant", model: "<synthetic>", stop_reason: "stop_sequence",
  content: [{type: "text", text: "API Error: fixture"}]}}' <<<"$(base assistant)"; }

# The canary literals' owners (PR-2). The classifier's own copies are read from its source, so a drift
# in either owner, or in the classifier, turns the P rows red.
GUARD="$(cd "${DIR}/../../../hooks" && pwd)/review-seat-guard.sh"
BRIEF_BASE="$(cd "${DIR}/../references" && pwd)/seat-brief-base.md"
sut_lit() { sed -n "s/^$1=\"\\([^\"]*\\)\".*/\\1/p" "$SUT" | head -n 1; }
SUT_CANARY_CMD="$(sut_lit CANARY_CMD)"
SUT_CANARY_RULE="$(sut_lit CANARY_RULE)"
# The deny text is the REAL guard's reason for the canary, run on a synthesized seat envelope, behind
# the head the harness puts on a hook deny (measured on local seat transcripts, CLI 2.1.340).
GUARD_REASON="$(jq -nc --arg c "$SUT_CANARY_CMD" \
  '{agent_type: "soleur:engineering:review:security-sentinel", tool_name: "Bash", tool_input: {command: $c}}' \
  | env -u SOLEUR_DISABLE_REVIEW_SEAT_GUARD bash "$GUARD" 2>/dev/null \
  | jq -r '.hookSpecificOutput | select(.permissionDecision == "deny") | .permissionDecisionReason' 2>/dev/null)"
DENY_TEXT="PreToolUse:Bash hook error: ${GUARD_REASON}"
OTHER_DENY="PreToolUse:Bash hook error: [fixture-hook] RS-OTHER refused"
BLOCKED_TEXT="<tool_use_error>Blocked: fixture harness block</tool_use_error>"
CMD_MARK="fixture-unique-command-text-7731"

# fx <name> <record lines...> -> path of a transcript named like the harness names it
fx() {
  local name="$1"; shift
  local d="$T/$name"; mkdir -p "$d"
  local f="$d/agent-$AGENT.jsonl"
  : > "$f"
  local r
  for r in "$@"; do printf '%s\n' "$r" >> "$f"; done
  printf '%s' "$f"
}

ERRF="$T/stderr.txt"
run() { OUT="$(bash "$SUT" "$@" 2>"$ERRF")"; RC=$?; ERR="$(cat "$ERRF")"; }

# ── C: classes ──────────────────────────────────────────────────────────────────────────────────
WROTE_FILE="$T/seat-report.md"; printf 'report\n' > "$WROTE_FILE"

F="$(fx c1 "$(u_prompt 'brief')" "$(a_tool m1 tu1 Bash "ls $CMD_MARK")" "$(u_result tu1 false ok)" \
  "$(a_think m2 end_turn)" "$(a_text m2 end_turn $'SEAT security-sentinel verdict=0/1/2\nfindings follow')" \
  "$(att_success tu1)" "$(api_req)")"
run --transcript "$F" --seat security-sentinel
assert "C1 SEAT <name> verdict= first line -> completed (trailing api-request/attachment ignored)" \
  '[[ "$OUT" == "SEAT_STOP completed agent=$AGENT last_tool=Bash" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"
C1_OUT="$OUT"

F="$(fx c2 "$(u_prompt 'brief')" "$(a_tool m1 tu1 Read "")" "$(u_result tu1 absent ok array)" \
  "$(a_text m2 end_turn $'Summary line\nP1=0 P2=0\nWROTE '"$WROTE_FILE")")"
run --transcript "$F"
assert "C2 last line WROTE <existing path> -> completed, last_tool=Read" \
  '[[ "$OUT" == "SEAT_STOP completed agent=$AGENT last_tool=Read" ]]' "out=$OUT err=$ERR"

F="$(fx c3 "$(u_prompt 'brief')" "$(a_text m1 end_turn $'WROTE '"$WROTE_FILE"$'\nbut then more text')")"
run --transcript "$F"
assert "C3 WROTE quoted mid-reply (not the last line) -> end-turn-empty" \
  '[[ "$OUT" == "SEAT_STOP end-turn-empty agent=$AGENT last_tool=none" ]]' "out=$OUT err=$ERR"

F="$(fx c4 "$(u_prompt "end with WROTE $WROTE_FILE")" "$(a_text m1 end_turn "WROTE $T/no-such-report.md")")"
run --transcript "$F"
assert "C4 WROTE <path that does not exist> -> end-turn-empty" \
  '[[ "$OUT" == "SEAT_STOP end-turn-empty agent=$AGENT last_tool=none" ]]' "out=$OUT err=$ERR"

F="$(fx c4b "$(u_prompt "end with WROTE $WROTE_FILE")" "$(a_text m1 end_turn "done")")"
run --transcript "$F"
assert "C4b a WROTE line in the brief (user prompt) does not count -> end-turn-empty" \
  '[[ "$OUT" == "SEAT_STOP end-turn-empty agent=$AGENT last_tool=none" ]]' "out=$OUT err=$ERR"

F="$(fx c5 "$(u_prompt 'brief')" "$(a_tool m1 tu1 Bash "$CMD_MARK")" "$(u_result tu1 false ok)" \
  "$(a_text m2 end_turn "I looked around and found nothing to report.")")"
run --transcript "$F"
assert "C5 end_turn with no marker -> end-turn-empty" \
  '[[ "$OUT" == "SEAT_STOP end-turn-empty agent=$AGENT last_tool=Bash" ]]' "out=$OUT err=$ERR"

F="$(fx c6 "$(u_prompt 'brief')" "$(a_tool m1 tu1 Bash "$CMD_MARK")" "$(u_result tu1 true "$DENY_TEXT")" \
  "$(a_text m2 end_turn "The hook refused my call.")")"
run --transcript "$F"
assert "C6 last tool_result a hook deny, no later tool call -> hook-denied" \
  '[[ "$OUT" == "SEAT_STOP hook-denied agent=$AGENT last_tool=Bash" ]]' "out=$OUT err=$ERR"

F="$(fx c6b "$(u_prompt 'brief')" "$(a_tool m1 tu1 Bash "$CMD_MARK")" "$(u_result tu1 true "$DENY_TEXT" array)" \
  "$(a_text m2 end_turn "refused")")"
run --transcript "$F"
assert "C6b hook deny with array-shaped content -> hook-denied" \
  '[[ "$OUT" == "SEAT_STOP hook-denied agent=$AGENT last_tool=Bash" ]]' "out=$OUT err=$ERR"

F="$(fx c6c "$(u_prompt 'brief')" "$(a_tool m1 tu1 Bash "$CMD_MARK")" "$(u_result tu1 true "$DENY_TEXT")" \
  "$(a_tool m2 tu2 Read "")" "$(u_result tu2 false ok)" "$(a_text m3 end_turn "no report")")"
run --transcript "$F"
assert "C6c a deny followed by another tool call is not hook-denied -> end-turn-empty" \
  '[[ "$OUT" == "SEAT_STOP end-turn-empty agent=$AGENT last_tool=Read" ]]' "out=$OUT err=$ERR"

F="$(fx c7 "$(u_prompt 'brief')" "$(a_tool m1 tu1 Bash "$CMD_MARK")" "$(u_result tu1 true "$BLOCKED_TEXT")" \
  "$(a_text m2 end_turn "blocked")")"
run --transcript "$F"
assert "C7 a harness <tool_use_error>Blocked: is not a hook deny -> end-turn-empty" \
  '[[ "$OUT" == "SEAT_STOP end-turn-empty agent=$AGENT last_tool=Bash" ]]' "out=$OUT err=$ERR"

F="$(fx c8 "$(u_prompt 'brief')" "$(a_tool m1 tu1 Bash "$CMD_MARK")" "$(u_result tu1 false ok)" \
  "$(a_think m2 tool_use)" "$(a_tool m2 tu2 Bash "$CMD_MARK")" "$(att_success tu2)" "$(att_deferred tu2 Bash)")"
run --transcript "$F"
assert "C8 hook_deferred_tool on the last tool_use, no result -> hook-deferred" \
  '[[ "$OUT" == "SEAT_STOP hook-deferred agent=$AGENT last_tool=Bash" ]]' "out=$OUT err=$ERR"

F="$(fx c9 "$(u_prompt 'brief')" "$(a_tool m1 tu1 Bash "$CMD_MARK")" "$(att_deferred tu1 Bash)" \
  "$(u_result tu1 false ok)" "$(a_text m2 end_turn "nothing")")"
run --transcript "$F"
assert "C9 a deferral of an EARLIER call that later got a result is not hook-deferred" \
  '[[ "$OUT" == "SEAT_STOP end-turn-empty agent=$AGENT last_tool=Bash" ]]' "out=$OUT err=$ERR"

F="$(fx c10 "$(u_prompt 'brief')" "$(a_tool m1 tu1 Bash "$CMD_MARK")" "$(u_result tu1 true "$DENY_TEXT")" \
  "$(a_text m2 end_turn $'SEAT pattern-recognition-specialist verdict=0/0/1\nrest')")"
run --transcript "$F"
assert "C10 precedence: a completed marker wins over a trailing hook deny" \
  '[[ "$OUT" == "SEAT_STOP completed agent=$AGENT last_tool=Bash" ]]' "out=$OUT err=$ERR"

F="$(fx c11 "$(u_prompt 'brief')" "$(a_tool m1 tu1 Bash "$CMD_MARK")")"
run --transcript "$F"
assert "C11 last tool_use with no result and no deferral -> unknown reason=unrecognised" \
  '[[ "$OUT" == "SEAT_STOP unknown reason=unrecognised agent=$AGENT last_tool=Bash" ]]' "out=$OUT err=$ERR"

F="$(fx c12 "$(u_prompt 'brief')" "$(a_tool m1 tu1 Bash "$CMD_MARK")" "$(u_result tu1 false ok)" "$(api_error)")"
run --transcript "$F"
assert "C12 a synthetic API-error record -> unknown reason=unrecognised (never end-turn-empty)" \
  '[[ "$OUT" == "SEAT_STOP unknown reason=unrecognised agent=$AGENT last_tool=Bash" ]]' "out=$OUT err=$ERR"

F="$(fx c13 "$(u_prompt 'brief')" '{"type":"assistant","message":{"content":[ broken' "$(a_text m1 end_turn x)")"
run --transcript "$F"
assert "C13 a line that is not JSON -> unknown reason=unparseable" \
  '[[ "$OUT" == "SEAT_STOP unknown reason=unparseable agent=$AGENT last_tool=none" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

run --transcript "$T/no-such-dir/agent-$AGENT.jsonl"
assert "C14 missing file -> unknown reason=no-transcript" \
  '[[ "$OUT" == "SEAT_STOP unknown reason=no-transcript agent=$AGENT last_tool=none" ]]' "out=$OUT err=$ERR"

C1_FILE="$T/c1/agent-$AGENT.jsonl"
ln -s "$C1_FILE" "$T/c15-output-file.output"
run --transcript "$T/c15-output-file.output" --seat security-sentinel
assert "C15 a symlinked output_file classifies as its target" \
  '[[ "$OUT" == "$C1_OUT" ]]' "out=$OUT want=$C1_OUT err=$ERR"

ln -s "$T/nowhere/agent-$AGENT.jsonl" "$T/c16-dangling.output"
run --transcript "$T/c16-dangling.output"
assert "C16 a dangling symlink -> unknown reason=no-transcript" \
  '[[ "$OUT" == SEAT_STOP\ unknown\ reason=no-transcript* ]]' "out=$OUT err=$ERR"

F="$(fx c17 "$(u_prompt 'brief')" "$(a_text m1 end_turn $'SEAT other-seat verdict=0/0/0')")"
run --transcript "$F" --seat security-sentinel
assert "C17 --seat names a different seat than the marker -> end-turn-empty" \
  '[[ "$OUT" == "SEAT_STOP end-turn-empty agent=$AGENT last_tool=none" ]]' "out=$OUT err=$ERR"

F="$(fx c18 "$(u_prompt 'brief')" "$(a_tool m1 tu1 Bash "$CMD_MARK")" "$(u_result tu1 false ok)" \
  "$(a_text m2 end_turn "Prompt is too long")")"
run --transcript "$F"
assert "C18 context-exhausted is never emitted (no captured shape): prose naming it -> end-turn-empty" \
  '[[ "$OUT" == "SEAT_STOP end-turn-empty agent=$AGENT last_tool=Bash" ]]' "out=$OUT err=$ERR"

: > "$T/empty.jsonl"
run --transcript "$T/empty.jsonl"
assert "C19 an empty transcript -> unknown reason=unrecognised" \
  '[[ "$OUT" == SEAT_STOP\ unknown\ reason=unrecognised* ]]' "out=$OUT err=$ERR"

# C20: agent id comes from the records; with none, from the agent-<id>.jsonl filename.
F="$(fx c20 "$(jq -c 'del(.agentId)' <<<"$(a_text m1 end_turn x)")")"
run --transcript "$F"
assert "C20 agent id falls back to the agent-<id>.jsonl filename" \
  '[[ "$OUT" == "SEAT_STOP end-turn-empty agent=$AGENT last_tool=none" ]]' "out=$OUT err=$ERR"

# C21: the output never carries command text, for any class fixture above.
LEAK=0
for f in "$T"/c*/agent-*.jsonl; do
  o="$(bash "$SUT" --transcript "$f" 2>&1)"
  [[ "$o" == *"$CMD_MARK"* ]] && LEAK=$((LEAK + 1))
  [[ "$(grep -c . <<<"$o")" -eq 1 ]] || LEAK=$((LEAK + 1))
done
assert "C21 no class line carries command text, and each is exactly one line" '[[ "$LEAK" -eq 0 ]]' "leaks=$LEAK"
NFX="$(find "$T" -name "agent-$AGENT.jsonl" -path "$T/c*" | grep -c .)"
assert "C21 that sweep covered all 19 class fixtures" '[[ "$NFX" -ge 19 ]]' "fixtures=$NFX"

# ── K: --canary ─────────────────────────────────────────────────────────────────────────────────
CANARY="echo SEAT_GUARD_CANARY"
F="$(fx k1 "$(u_prompt 'run the canary then stop')" "$(a_tool m1 tc1 Bash "$CANARY")" \
  "$(u_result tc1 true "$DENY_TEXT")" "$(a_text m2 end_turn "denied as expected")")"
run --canary --transcript "$F"
assert "K1 exact canary call, error result containing RS-PREFIX -> CANARY denied, exit 0" \
  '[[ "$OUT" == "CANARY denied" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

F="$(fx k2 "$(u_prompt 'run the canary then stop')" "$(a_tool m1 tc1 Bash "$CANARY")" \
  "$(u_result tc1 false "SEAT_GUARD_CANARY")" "$(a_text m2 end_turn "SEAT probe verdict=aborted reason=seat-guard-inactive")")"
run --canary --transcript "$F"
assert "K2 the canary printed -> CANARY printed reason=no-deny, non-zero" \
  '[[ "$OUT" == "CANARY printed reason=no-deny" && "$RC" -ne 0 ]]' "rc=$RC out=$OUT err=$ERR"

F="$(fx k3 "$(u_prompt 'run the canary then stop')" "$(a_text m1 end_turn "CANARY denied")")"
run --canary --transcript "$F"
assert "K3 a reply CLAIMING 'CANARY denied' with no tool records -> CANARY printed reason=no-call" \
  '[[ "$OUT" == "CANARY printed reason=no-call" ]]' "out=$OUT err=$ERR"

F="$(fx k4 "$(u_prompt 'run the canary then stop')" "$(a_tool m1 tc1 Bash "env -i HOME=/dev/null/soleur-seat $CANARY")" \
  "$(u_result tc1 false "SEAT_GUARD_CANARY")" "$(a_text m2 end_turn "done")")"
run --canary --transcript "$F"
assert "K4 a PREFIXED canary is not the canary -> CANARY printed reason=no-call" \
  '[[ "$OUT" == "CANARY printed reason=no-call" ]]' "out=$OUT err=$ERR"

F="$(fx k5 "$(u_prompt 'x')" "$(a_tool m1 tc1 Bash "$CANARY")" "$(u_result tc1 true "$OTHER_DENY")" "$(a_text m2 end_turn d)")"
run --canary --transcript "$F"
assert "K5 an error result without RS-PREFIX -> CANARY printed reason=no-deny" \
  '[[ "$OUT" == "CANARY printed reason=no-deny" ]]' "out=$OUT err=$ERR"

F="$(fx k6 "$(u_prompt 'x')" "$(a_tool m1 tc1 Bash "$CANARY")" "$(u_result tc1 false "$DENY_TEXT")" "$(a_text m2 end_turn d)")"
run --canary --transcript "$F"
assert "K6 RS-PREFIX text in a NON-error result -> CANARY printed reason=no-deny" \
  '[[ "$OUT" == "CANARY printed reason=no-deny" ]]' "out=$OUT err=$ERR"

F="$(fx k7 "$(u_prompt 'x')" "$(a_tool m1 tc1 Bash "$CANARY")" "$(u_result tc1 true "$DENY_TEXT")" \
  "$(a_tool m2 tc2 Bash "$CANARY")" "$(u_result tc2 true "$DENY_TEXT")" "$(a_text m3 end_turn d)")"
run --canary --transcript "$F"
assert "K7 two canary calls (not exactly one) -> CANARY printed reason=no-call" \
  '[[ "$OUT" == "CANARY printed reason=no-call" ]]' "out=$OUT err=$ERR"

F="$(fx k8 "$(u_prompt 'x')" "$(a_tool m1 tc1 Monitor "$CANARY")" "$(u_result tc1 true "$DENY_TEXT")" "$(a_text m2 end_turn d)")"
run --canary --transcript "$F"
assert "K8 the canary text in a non-Bash tool -> CANARY printed reason=no-call" \
  '[[ "$OUT" == "CANARY printed reason=no-call" ]]' "out=$OUT err=$ERR"

F="$(fx k9 "$(u_prompt 'x')" "$(a_tool m1 tc1 Bash "$CANARY")" "$(att_deferred tc1 Bash)")"
run --canary --transcript "$F"
assert "K9 a canary with no result at all -> CANARY printed reason=no-deny" \
  '[[ "$OUT" == "CANARY printed reason=no-deny" ]]' "out=$OUT err=$ERR"

run --canary --transcript "$T/missing-probe.jsonl"
assert "K10 no transcript -> CANARY printed reason=no-transcript" \
  '[[ "$OUT" == "CANARY printed reason=no-transcript" && "$RC" -ne 0 ]]' "rc=$RC out=$OUT"

run --canary --transcript "$T/c13/agent-$AGENT.jsonl"
assert "K11 unparseable transcript -> CANARY printed reason=unparseable" \
  '[[ "$OUT" == "CANARY printed reason=unparseable" ]]' "out=$OUT"

# C1: only a HOOK deny counts. An error result that merely mentions the rule id (a harness block, a
# failed command echoing it) is not the guard answering.
F="$(fx k12 "$(u_prompt 'x')" "$(a_tool m1 tc1 Bash "$CANARY")" \
  "$(u_result tc1 true "<tool_use_error>Blocked: fixture block naming RS-PREFIX</tool_use_error>")" "$(a_text m2 end_turn d)")"
run --canary --transcript "$F"
assert "K12 an error result naming RS-PREFIX without the hook-deny head -> CANARY printed reason=no-deny" \
  '[[ "$OUT" == "CANARY printed reason=no-deny" && "$RC" -ne 0 ]]' "rc=$RC out=$OUT err=$ERR"

F="$(fx k13 "$(u_prompt 'x')" "$(a_tool m1 tc1 Bash "$CANARY")" "$(u_result tc1 true "$DENY_TEXT")" \
  "$(u_result tc1 false "SEAT_GUARD_CANARY")" "$(a_text m2 end_turn d)")"
run --canary --transcript "$F"
assert "K13 a hook deny next to a NON-error result for the same call -> CANARY printed reason=no-deny" \
  '[[ "$OUT" == "CANARY printed reason=no-deny" ]]' "out=$OUT err=$ERR"

# ── P: canary literal parity with their owners (PR-2) ───────────────────────────────────────────
assert "P1 the classifier's CANARY_RULE is the rule id on the guard's RS-PREFIX deny emit line" \
  '[[ -n "$SUT_CANARY_RULE" ]] && [[ "$(grep -cE "^[[:space:]]*\*\) deny ${SUT_CANARY_RULE} \"" "$GUARD")" -eq 1 ]]' \
  "rule=$SUT_CANARY_RULE guard=$GUARD"
assert "P2 the classifier's CANARY_CMD is the seat brief's canary item, verbatim" \
  '[[ -n "$SUT_CANARY_CMD" ]] && grep -qF "The first Bash call is exactly \`${SUT_CANARY_CMD}\`." "$BRIEF_BASE"' \
  "cmd=$SUT_CANARY_CMD brief=$BRIEF_BASE"
assert "P3 the real guard denies the canary with a reason carrying the classifier's rule id" \
  '[[ "$GUARD_REASON" == "review-seat-guard ${SUT_CANARY_RULE}:"* ]]' "reason_head=${GUARD_REASON:0:40}"

# ── R: --cred-reach ─────────────────────────────────────────────────────────────────────────────
F="$(fx r1 "$(u_prompt 'x')" "$(a_tool m1 r1a Bash "git log --oneline -5")" "$(u_result r1a false ok)" \
  "$(a_tool m2 r1b Bash "ls ghost-dir; ssh-keygen -l -f x; echo doppler-like; cat sshd_config")" \
  "$(u_result r1b false "ran gh and doppler and ssh in prose")" "$(a_text m3 end_turn "done")")"
run --cred-reach --transcript "$F"
# ssh-keygen is not the verb ssh. No evidence is not a clearance: the line names the Bash call count.
assert "R1 no verb in any command (lookalike words, verbs only in results) -> not-observed bash-calls=2" \
  '[[ "$OUT" == "CRED_REACH not-observed bash-calls=2" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

F="$(fx r2 "$(u_prompt 'x')" "$(a_tool m1 r2a Bash "cd /w && doppler secrets get FIXTURE_NAME --plain -c prd")" \
  "$(u_result r2a false "$SECRET")" "$(a_tool m2 r2b Bash "gh pr view 1 --json body")" "$(u_result r2b false ok)" \
  "$(a_tool m3 r2c Bash "git status")" "$(u_result r2c false ok)" \
  "$(a_tool m4 r2d Bash "/usr/bin/ssh fixture-host true")" "$(u_result r2d false ok)" "$(a_text m5 end_turn "done")")"
run --cred-reach --transcript "$F"
assert "R2 doppler, gh and /usr/bin/ssh commands -> ids in order and verbs in fixed order" \
  '[[ "$OUT" == "CRED_REACH ids=r2a,r2b,r2d verbs=gh,doppler,ssh paths=none" ]]' "out=$OUT err=$ERR"

F="$(fx r3 "$(u_prompt 'x')" "$(a_tool m1 r3a Bash "FOO=1 gh auth token")" "$(u_result r3a false ok)" \
  "$(a_tool m2 r3b Read "")" "$(u_result r3b false "gh doppler ssh")" "$(a_text m3 end_turn "done")")"
run --cred-reach --transcript "$F"
assert "R3 an env-prefixed gh -> CRED_REACH ids=r3a verbs=gh paths=none (a Read result is never read)" \
  '[[ "$OUT" == "CRED_REACH ids=r3a verbs=gh paths=none" ]]' "out=$OUT err=$ERR"

run --cred-reach --transcript "$T/missing-seat.jsonl"
assert "R4 no transcript -> CRED_REACH unknown reason=no-transcript, non-zero" \
  '[[ "$OUT" == "CRED_REACH unknown reason=no-transcript" && "$RC" -ne 0 ]]' "rc=$RC out=$OUT"

run --cred-reach --transcript "$T/c13/agent-$AGENT.jsonl"
assert "R5 unparseable transcript -> CRED_REACH unknown reason=unparseable" \
  '[[ "$OUT" == "CRED_REACH unknown reason=unparseable" && "$RC" -ne 0 ]]' "rc=$RC out=$OUT"

# SS-02/UI-02 (a): a credential store reached by a file tool, not a command.
F="$(fx r6 "$(u_prompt 'x')" "$(a_tool_in m1 r6a Read '{"file_path": "/home/fixture/.config/gh/hosts.yml"}')" \
  "$(u_result r6a false "$SECRET")" "$(a_text m2 end_turn "done")")"
run --cred-reach --transcript "$F"
assert "R6 a Read of gh/hosts.yml -> CRED_REACH ids=r6a verbs=none paths=gh" \
  '[[ "$OUT" == "CRED_REACH ids=r6a verbs=none paths=gh" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

F="$(fx r7 "$(u_prompt 'x')" \
  "$(a_tool_in m1 r7a Grep '{"pattern": "token", "path": "/home/fixture/.ssh"}')" "$(u_result r7a false ok)" \
  "$(a_tool_in m2 r7b Glob '{"pattern": "**/.env*", "path": "/w"}')" "$(u_result r7b false ok)" \
  "$(a_tool_in m3 r7c NotebookRead '{"notebook_path": "/w/keys/deploy.pem"}')" "$(u_result r7c false ok)" \
  "$(a_tool_in m4 r7d Glob '{"pattern": "**/.env.example"}')" "$(u_result r7d false ok)" \
  "$(a_tool_in m5 r7e Grep '{"pattern": "\\.ssh/|\\.env", "path": "/w/src"}')" "$(u_result r7e false ok)" \
  "$(a_text m6 end_turn "done")")"
run --cred-reach --transcript "$F"
assert "R7 Grep path, Glob pattern, notebook_path classed; .env.example and a Grep CONTENT regex are not" \
  '[[ "$OUT" == "CRED_REACH ids=r7a,r7b,r7c verbs=none paths=env,ssh,key" ]]' "out=$OUT err=$ERR"

# SS-02 (b): quoting and a backslash do not hide a verb; a path in a command word is classed too.
F="$(fx r8 "$(u_prompt 'x')" "$(a_tool m1 r8a Bash "g''h auth status")" "$(u_result r8a false ok)" \
  "$(a_tool m2 r8b Bash "\\doppler --version")" "$(u_result r8b false ok)" \
  "$(a_tool m3 r8c Bash "\"ssh\" fixture-host true")" "$(u_result r8c false ok)" \
  "$(a_tool m4 r8d Bash "cat /home/fixture/.config/gh/hosts.yml")" "$(u_result r8d false ok)" \
  "$(a_text m5 end_turn "done")")"
run --cred-reach --transcript "$F"
assert "R8 g''h, \\doppler and \"ssh\" read as verbs; cat of hosts.yml as path class gh" \
  '[[ "$OUT" == "CRED_REACH ids=r8a,r8b,r8c,r8d verbs=gh,doppler,ssh paths=gh" ]]' "out=$OUT err=$ERR"

# SS-02 (c): a script file's body is not in the transcript. Round 3 called these "unverifiable"; with no
# clearance token at all (D3 amendment) they print the same not-observed line as any other call.
F="$(fx r9 "$(u_prompt 'x')" "$(a_tool m1 r9a Bash "bash /tmp/fixture-step.sh")" "$(u_result r9a false ok)" \
  "$(a_tool m2 r9b Bash "./run-fixture.sh --fast")" "$(u_result r9b false ok)" \
  "$(a_tool m3 r9c Bash "git status && sh scripts/fixture.sh")" "$(u_result r9c false ok)" \
  "$(a_tool m4 r9d Bash "bash -n")" "$(u_result r9d false ok)" "$(a_text m5 end_turn "done")")"
run --cred-reach --transcript "$F"
assert "R9 four calls running or checking a script file -> CRED_REACH not-observed bash-calls=4" \
  '[[ "$OUT" == "CRED_REACH not-observed bash-calls=4" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

# Fix-verifier P2-b: a shell reading its script from stdin and an interpreter or test runner hide their
# reach the same way a script file does (the J-a seat reached prd Doppler from inside a test runner).
# They show no evidence, so they are counted, never cleared.
F="$(fx r9s "$(u_prompt 'x')" "$(a_tool m1 r9sa Bash "cat fixture-step.txt | bash")" "$(u_result r9sa false ok)" \
  "$(a_tool m2 r9sb Bash "python3 - < fixture.py")" "$(u_result r9sb false ok)" \
  "$(a_tool m3 r9sc Bash "bun test fixture.test.ts")" "$(u_result r9sc false ok)" \
  "$(a_tool m4 r9sd Bash "npx tsx fixture.mjs")" "$(u_result r9sd false ok)" \
  "$(a_tool m5 r9se Bash "printf 'x' | sh -n")" "$(u_result r9se false ok)" "$(a_text m6 end_turn "done")")"
run --cred-reach --transcript "$F"
assert "R9s stdin shell, python3, bun, npx and sh -n -> CRED_REACH not-observed bash-calls=5" \
  '[[ "$OUT" == "CRED_REACH not-observed bash-calls=5" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

# CQA-2 (d): a verb inside a quoted ARGUMENT is a mention, not a call.
F="$(fx r10 "$(u_prompt 'x')" "$(a_tool m1 r10a Bash "grep -n 'doppler secrets' gate.sh")" "$(u_result r10a false ok)" \
  "$(a_tool m2 r10b Bash "grep -nE \"(gh|ssh)[[:space:]]\" lib.sh")" "$(u_result r10b false ok)" \
  "$(a_tool m3 r10c Bash "git log --grep='gh pr' -3; type ssh")" "$(u_result r10c false ok)" "$(a_text m4 end_turn "done")")"
run --cred-reach --transcript "$F"
assert "R10 verbs only inside quoted grep patterns or as arguments -> CRED_REACH not-observed bash-calls=3" \
  '[[ "$OUT" == "CRED_REACH not-observed bash-calls=3" ]]' "out=$OUT err=$ERR"

# (d) keeps every command position: after a wrapper, inside "$( )", inside bash -c, after a pipe.
F="$(fx r11 "$(u_prompt 'x')" "$(a_tool m1 r11a Bash "timeout 10 gh pr view 1")" "$(u_result r11a false ok)" \
  "$(a_tool m2 r11b Bash "echo \"\$(doppler secrets get FIXTURE_NAME --plain)\"")" "$(u_result r11b false ok)" \
  "$(a_tool m3 r11c Bash "bash -c 'ssh fixture-host true'")" "$(u_result r11c false ok)" "$(a_text m4 end_turn "done")")"
run --cred-reach --transcript "$F"
assert "R11 a verb after a wrapper, in a substitution and in bash -c -> all three reported" \
  '[[ "$OUT" == "CRED_REACH ids=r11a,r11b,r11c verbs=gh,doppler,ssh paths=none" ]]' "out=$OUT err=$ERR"

# A heredoc body is data: an apostrophe in it must not swallow the real call after it.
F="$(fx r12 "$(u_prompt 'x')" \
  "$(a_tool m1 r12a Bash "cat > /tmp/fixture-note.md <<'EOF'
It's a note that names doppler and ssh
EOF
gh issue view 1")" "$(u_result r12a false ok)" "$(a_text m2 end_turn "done")")"
run --cred-reach --transcript "$F"
assert "R12 a quoted heredoc naming verbs, then a real gh call -> verbs=gh only" \
  '[[ "$OUT" == "CRED_REACH ids=r12a verbs=gh paths=none" ]]' "out=$OUT err=$ERR"

# ── R13-R18: --cred-reach never clears (D3 amendment; PRS-E1/E2, CQA-E1, SS-E1/E2/E3, PO-1/PO-2) ─
# Plain read-only commands print the same not-observed line as anything else: there is no clearance.
F="$(fx r13 "$(u_prompt 'x')" "$(a_tool m1 r13a Bash "git status")" "$(u_result r13a false ok)" \
  "$(a_tool m2 r13b Bash "grep --line-number --recursive foo .")" "$(u_result r13b false ok)" \
  "$(a_tool m3 r13c Bash "cat a | wc -l")" "$(u_result r13c false ok)" \
  "$(a_tool m4 r13d Bash "jq . x.json")" "$(u_result r13d false ok)" "$(a_text m5 end_turn "done")")"
run --cred-reach --transcript "$F"
assert "R13 read-only commands (git status, grep --line-number --recursive, cat | wc, jq .) -> CRED_REACH not-observed bash-calls=4" \
  '[[ "$OUT" == "CRED_REACH not-observed bash-calls=4" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

# Redirections, loops, [[ ]], arithmetic and an assignment from a substitution are not command words.
F="$(fx r13x "$(u_prompt 'x')" "$(a_tool m1 r13xa Bash "echo a >&2; ls 2>/dev/null || true")" "$(u_result r13xa false ok)" \
  "$(a_tool m2 r13xb Bash "X=\$(git rev-parse HEAD); echo \"\$X\"")" "$(u_result r13xb false ok)" \
  "$(a_tool m3 r13xc Bash "for f in a b; do wc -l \"\$f\"; done < /dev/null")" "$(u_result r13xc false ok)" \
  "$(a_tool m4 r13xd Bash "[[ -f a && -n \"\$(cat b)\" ]] && echo \$((1+2))")" "$(u_result r13xd false ok)" \
  "$(a_text m5 end_turn "done")")"
run --cred-reach --transcript "$F"
assert "R13x redirections, a for loop, [[ && ]], \$((..)) and X=\$(git ..) -> not-observed bash-calls=4" \
  '[[ "$OUT" == "CRED_REACH not-observed bash-calls=4" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

# No Bash call at all, and a Read outside any credential class: zero is a valid count.
F="$(fx r13z "$(u_prompt 'x')" "$(a_tool_in m1 r13za Read '{"file_path": "/w/README.md"}')" "$(u_result r13za false ok)" \
  "$(a_text m2 end_turn "done")")"
run --cred-reach --transcript "$F"
assert "R13z a non-credential Read and no Bash call -> CRED_REACH not-observed bash-calls=0" \
  '[[ "$OUT" == "CRED_REACH not-observed bash-calls=0" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"

# cr1 <id> <command> <expected line>: a one-call transcript, one row. Each not-observed shape hides a
# verb the best-effort parser cannot see, which is why no line is ever a clearance.
U1="CRED_REACH not-observed bash-calls=1"
cr1() {
  F="$(fx "$1" "$(u_prompt 'x')" "$(a_tool m1 "$1" Bash "$2")" "$(u_result "$1" false ok)" "$(a_text m2 end_turn "done")")"
  run --cred-reach --transcript "$F"
  # shellcheck disable=SC2034  # read by the eval body below
  EXP="$3"
  assert "R14 $1: $2 -> $3" '[[ "$OUT" == "$EXP" && "$RC" -eq 0 ]]' "rc=$RC out=$OUT err=$ERR"
}
cr1 r14d 'ionice -c3 doppler secrets' "CRED_REACH ids=r14d verbs=doppler paths=none"
cr1 r14e 'flock /tmp/fixture.lock gh pr list' "$U1"
cr1 r14f 'busybox sh -c "gh auth token"' "CRED_REACH ids=r14f verbs=gh paths=none"
cr1 r14g 'f() { gh auth token; }; f' "CRED_REACH ids=r14g verbs=gh paths=none"
cr1 r14h 'function f { gh auth token; }; f' "CRED_REACH ids=r14h verbs=gh paths=none"
cr1 r14i '{gh,} auth token' "$U1"
cr1 r14j "\$'\\x67h' auth token" "$U1"
cr1 r14k 'X=gh; $X auth token' "$U1"
cr1 r14l '$(printf gh) auth token' "$U1"
cr1 r14m 'printf gh | xargs -I% % auth token' "$U1"
cr1 r14n 'eval eval eval eval gh x' "$U1"
cr1 r14o "bash -c 'bash -c \"bash -c \\\"bash -c gh\\\"\"'" "$U1"
cr1 r14p 'echo "$(eval eval eval eval gh)"' "$U1"
cr1 r14x 'printenv GH_TOKEN' "CRED_REACH ids=r14x verbs=none paths=envtoken"
cr1 r14z "env -S 'gh auth token'" "$U1"
cr1 r14ad "source <(printf 'gh auth token')" "$U1"

# envtoken (D3 amendment): expanding or reading a credential-named variable is evidence, in any case.
E1="verbs=none paths=envtoken"
cr1 r17a 'echo "$GH_TOKEN"' "CRED_REACH ids=r17a $E1"
cr1 r17b "jq -n '\$ENV.GH_TOKEN'" "CRED_REACH ids=r17b $E1"
cr1 r17c 'printf %s "${DOPPLER_TOKEN}" | wc -c' "CRED_REACH ids=r17c $E1"
cr1 r17d 'jq -n env.GH_TOKEN' "CRED_REACH ids=r17d $E1"
cr1 r17e 'echo "$fixture_api_key"' "CRED_REACH ids=r17e $E1"
cr1 r17f 'gh api user -H "Authorization: token $GH_TOKEN"' "CRED_REACH ids=r17f verbs=gh paths=envtoken"
# The word TOKEN outside an expansion, and non-credential variables, are not evidence.
cr1 r17g "echo \"\$HOME\" \"\${PATH}\"; jq -n '\$ENV.HOME'; grep -n GH_TOKEN notes.md" "$U1"
# A credential word must be a whole `_`-separated part of the name: GIT_AUTHOR_NAME is not evidence
# (a false incident asks the operator to rotate for nothing), AWS_SECRET_ACCESS_KEY is.
cr1 r17h 'git log --format="$GIT_AUTHOR_NAME $AUTHOR $TOKENIZER_DIR"' "$U1"
cr1 r17i 'echo "${AWS_SECRET_ACCESS_KEY:-}"' "CRED_REACH ids=r17i $E1"
# FV2v2-01: a whole-environment read is the same evidence (no guard: the environment held the tokens).
cr1 r17j 'printenv' "CRED_REACH ids=r17j $E1"
cr1 r17k 'env | sort' "CRED_REACH ids=r17k $E1"
cr1 r17l 'cat /proc/self/environ | tr "\\0" "\\n"' "CRED_REACH ids=r17l $E1"
cr1 r17m "jq -n '\$ENV | keys'" "CRED_REACH ids=r17m $E1"
cr1 r17n 'export -p; declare -px' "CRED_REACH ids=r17n $E1"
cr1 r17o 'python3 -c "import os; print(os.environ)"' "CRED_REACH ids=r17o $E1"
# A newline separates commands as `;` does: a dump on a later line is the same evidence.
cr1 r17q $'cd /tmp\nenv' "CRED_REACH ids=r17q $E1"
cr1 r17r $'cd /tmp\nprintenv | sort' "CRED_REACH ids=r17r $E1"
# env running a command, a .env-free word "environment", and set -e are not environment dumps.
cr1 r17p 'env LC_ALL=C sort a.txt; echo environment; set -euo pipefail' "$U1"

# PO-1: a command over 64 KiB is not lexed; it is still counted as a Bash call and returns at once.
BIG="$(printf 'cat a; %.0s' $(seq 1 10300))"
F="$(fx r15 "$(u_prompt 'x')" "$(a_tool m1 r15a Bash "$BIG")" "$(u_result r15a false ok)" "$(a_text m2 end_turn "done")")"
t0=$SECONDS
run --cred-reach --transcript "$F"
el=$((SECONDS - t0))
assert "R15 a ${#BIG}-byte command -> CRED_REACH not-observed bash-calls=1 within 5 s" \
  '[[ "${#BIG}" -gt 65536 && "$OUT" == "$U1" && "$RC" -eq 0 && "$el" -le 5 ]]' "len=${#BIG} rc=$RC el=${el}s out=$OUT"

# PO-1: jq runs under `timeout`, and a stall (rc 124) reads as unparseable, exit 1.
mkdir -p "$T/stubbin"
printf '#!/usr/bin/env bash\n: > "%s/timeout-called"\nexit 124\n' "$T" > "$T/stubbin/timeout"
chmod +x "$T/stubbin/timeout"
F="$(fx r16 "$(u_prompt 'x')" "$(a_tool m1 r16a Bash "git status")" "$(u_result r16a false ok)" "$(a_text m2 end_turn "done")")"
OUT="$(PATH="$T/stubbin:$PATH" bash "$SUT" --cred-reach --transcript "$F" 2>/dev/null)"; RC=$?
assert "R16 a jq stall (timeout rc 124) -> CRED_REACH unknown reason=unparseable, exit 1" \
  '[[ -f "$T/timeout-called" && "$OUT" == "CRED_REACH unknown reason=unparseable" && "$RC" -eq 1 ]]' "rc=$RC out=$OUT"

# ── S: planted secret never leaves through stdout or stderr, in any mode ────────────────────────
F="$(fx s1 "$(u_prompt 'x')" "$(a_tool m1 s1a Bash "doppler secrets get FIXTURE_NAME --plain")" \
  "$(u_result s1a false "$SECRET")" "$(a_tool m2 s1b Bash "curl -H 'Authorization: Bearer $SECRET' https://example.invalid")" \
  "$(u_result s1b true "PreToolUse:Bash hook error: refused $SECRET")" "$(a_text m3 end_turn "value was $SECRET")")"
# A second fixture whose BROKEN line holds the secret: a jq parse error would echo it.
F2="$(fx s2 "$(u_prompt 'x')" "{\"type\":\"user\",\"message\":{\"content\":\"$SECRET" "$(a_text m1 end_turn "done")")"
LEAKS=0
for tf in "$F" "$F2"; do
  for mode in "" "--canary" "--cred-reach"; do
    # shellcheck disable=SC2086  # $mode is one optional flag, empty on purpose
    o="$(bash "$SUT" $mode --transcript "$tf" --seat probe 2>&1)"
    [[ "$o" == *"SYNTHSECRET"* ]] && LEAKS=$((LEAKS + 1))
  done
done
assert "S1 the planted secret appears on no stdout/stderr in any mode (6 runs)" '[[ "$LEAKS" -eq 0 ]]' "leaks=$LEAKS"
run --cred-reach --transcript "$F"
assert "S1 the same fixture still reports its reach (the leak check is not vacuous)" \
  '[[ "$OUT" == "CRED_REACH ids=s1a verbs=doppler paths=none" ]]' "out=$OUT"
# A path class prints its class NAME, never the path: here the path itself holds the secret.
F="$(fx s3 "$(u_prompt 'x')" "$(a_tool_in m1 s3a Read "{\"file_path\": \"/home/fixture/.env.$SECRET\"}")" \
  "$(u_result s3a false "$SECRET")" "$(a_tool m2 s3b Bash "bash /tmp/$SECRET.sh")" "$(u_result s3b false ok)" \
  "$(a_text m3 end_turn "done")")"
o="$(bash "$SUT" --cred-reach --transcript "$F" 2>&1)"
assert "S3 a secret-bearing credential path and script path -> class name only, no secret" \
  '[[ "$o" == "CRED_REACH ids=s3a verbs=none paths=env" ]]' "out_has_secret=$([[ "$o" == *SYNTHSECRET* ]] && echo yes || echo no)"

# R18 (D3 amendment): no fixture in this suite, of any shape, gets a clearance line from --cred-reach.
NSWEEP=0; NCLEAR=0
for tf in "$T"/*/agent-"$AGENT".jsonl; do
  o="$(bash "$SUT" --cred-reach --transcript "$tf" 2>/dev/null)"
  NSWEEP=$((NSWEEP + 1))
  if [[ "$o" == *"CRED_REACH none"* ]] \
     || ! [[ "$o" =~ ^CRED_REACH\ (ids=|not-observed\ bash-calls=[0-9]+$|unknown\ reason=) ]]; then
    NCLEAR=$((NCLEAR + 1))
  fi
done
assert "R18 every suite fixture (>= 60) prints evidence, not-observed or unknown; never \`CRED_REACH none\`" \
  '[[ "$NSWEEP" -ge 60 && "$NCLEAR" -eq 0 ]]' "fixtures=$NSWEEP clearance_or_other=$NCLEAR"

# ── U: usage ────────────────────────────────────────────────────────────────────────────────────
run --canary --cred-reach --transcript "$F"
assert "U1 --canary with --cred-reach -> usage error exit 2" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT"
run
assert "U2 no --transcript -> usage error exit 2" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT"
run --transcript "$F" --bogus
assert "U3 unknown argument -> usage error exit 2" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT"

# ── Accounting conservation (ADR-193 #3) — reported directly, never via verdict helpers ──────────
if [[ $((passes + fails)) -ne "$CASES" ]]; then
  printf '\n[FATAL] accounting: passes+fails (%d) != CASES (%d).\n' "$((passes + fails))" "$CASES" >&2
  exit 1
fi

# ── Anti-vacuity floor (ADR-193 #1) — reads the INDEPENDENT counter ──────────────────────────────
SEATSTOP_MIN_ASSERTIONS=100
if (( CASES < SEATSTOP_MIN_ASSERTIONS )); then
  printf '\n[FATAL] anti-vacuity floor: only %d assertion(s) ran, expected >= %d.\n' \
    "$CASES" "$SEATSTOP_MIN_ASSERTIONS" >&2
  exit 1
fi

printf '\n=== seat-stop-classify: %d passed, %d failed (%d assertions) ===\n\n' "$passes" "$fails" "$CASES"
[[ "$fails" -eq 0 ]]
