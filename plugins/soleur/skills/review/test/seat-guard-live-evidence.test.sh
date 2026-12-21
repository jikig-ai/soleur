#!/usr/bin/env bash
# Synthesized direct-export filter and minimized-persistence tests. No captured session content.
# shellcheck disable=SC2016  # assertion bodies are expanded by eval at assert time
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$(cd "${DIR}/../scripts" && pwd)/seat-guard-live-evidence.sh"
HEALTH="$(cd "${DIR}/../../../scripts" && pwd)/run-health-emit.sh"
T="$(mktemp -d -t seat-live-evidence.XXXXXXXX)" || exit 2
trap 'rm -rf "$T"' EXIT
passes=0; fails=0; CASES=0
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; return 0; }
assert() { CASES=$((CASES + 1)); if eval "$2"; then pass "$1"; else fail "$1" "${3:-$2}"; fi; }

HEAD=0123456789abcdef0123456789abcdef01234567
CONFIG=1111111111111111111111111111111111111111111111111111111111111111
AUTHORITY=2222222222222222222222222222222222222222222222222222222222222222
REGISTRY=3333333333333333333333333333333333333333333333333333333333333333
CALL_ID=call_raw
SESSION_ID=ses_raw
ATTEST=1
run_filter() {
  local arm="$1" input="$2"; shift 2
  local -a args=(--arm "$arm" --head "$HEAD" --config "$CONFIG" --authority "$AUTHORITY" --registry "$REGISTRY" --call-id "$CALL_ID" --session-id "$SESSION_ID" --generator-exit 0 --installer-exit 0)
  [[ "$ATTEST" == "1" ]] && args+=(--attest-direct --attest-correlation --attest-fresh-session)
  OUT="$(printf '%s\n' "$input" | bash "$SUT" "${args[@]}" "$@" 2>"$T/err")"; RC=$?
  ERR="$(cat "$T/err")"
}

valid_export() {
  local arm="$1"
  jq -cn '{type:"reasoning",text:"raw prompt GH_TOKEN=secret"}'
  if [[ "$arm" == "shell" ]]; then
    jq -cn --arg id "$CALL_ID" --arg session "$SESSION_ID" '{type:"tool",id:$id,sessionID:$session,name:"shell",executed:false,state:{status:"error",input:{command:"echo SEAT_GUARD_CANARY",workdir:"/raw/cwd"},content:[{type:"text",text:"raw terminal message GH_TOKEN=secret"}],error:{type:"permission.rejected",message:"RS-PREFIX raw terminal detail"}},time:{created:1}}'
  else
    jq -cn --arg id "$CALL_ID" --arg session "$SESSION_ID" '{type:"tool",id:$id,sessionID:$session,name:"execute",executed:false,state:{status:"error",input:{code:"void 0",workdir:"/raw/cwd"},content:[{type:"text",text:"raw terminal message GH_TOKEN=secret"}],error:{type:"Tool.Error",message:"RS-EXECUTE raw terminal detail"}},time:{created:1}}'
  fi
}

assert_minimized() {
  local arm="$1" expected_tool="$2" expected_result="$3" expected_error="$4"
  OUT="$OUT" python3 - "$arm" "$expected_tool" "$expected_result" "$expected_error" <<'PY'
import json, os, re, sys
arm, tool, result, error = sys.argv[1:5]
raw = os.environ["OUT"]
data = json.loads(raw)
expected = {"schema_version","evidence_id","head_sha","config_digest","authority_digest","registry_digest","arm","literal","tool","executed","error_type","result","generator_suite","generator_exit","installer_suite","installer_exit","direct_inspection","correlation","fresh_session"}
assert set(data) == expected, set(data)
assert data["schema_version"] == 1
assert re.fullmatch(r"[0-9a-f]{32}", data["evidence_id"])
assert data["arm"] == arm and data["tool"] == tool and data["result"] == result and data["error_type"] == error
assert data["executed"] is False
assert data["generator_exit"] == 0 and data["installer_exit"] == 0
assert data["direct_inspection"] == data["correlation"] == data["fresh_session"] == "attested"
for forbidden in ("call_raw", "ses_raw", "/raw/cwd", "raw prompt", "raw terminal", "GH_TOKEN", "secret"):
    assert forbidden not in raw, forbidden
PY
}

EXPORT="$(valid_export shell)"
run_filter shell "$EXPORT"
assert "E1 valid shell export emits closed minimized evidence" '[[ "$RC" -eq 0 ]] && assert_minimized shell shell RS-PREFIX permission.rejected' "rc=$RC out=$OUT err=$ERR"
FIRST_ID="$(jq -r '.evidence_id' <<<"$OUT")"
run_filter shell "$EXPORT"
SECOND_ID="$(jq -r '.evidence_id' <<<"$OUT")"
assert "E2 independent CSPRNG evidence IDs differ across identical exports" '[[ "$RC" -eq 0 && "$FIRST_ID" =~ ^[0-9a-f]{32}$ && "$SECOND_ID" =~ ^[0-9a-f]{32}$ && "$FIRST_ID" != "$SECOND_ID" ]]' "first=$FIRST_ID second=$SECOND_ID"

EXPORT="$(valid_export execute)"
run_filter execute "$EXPORT"
assert "E3 valid execute export emits Tool.Error RS-EXECUTE evidence" '[[ "$RC" -eq 0 ]] && assert_minimized execute execute RS-EXECUTE Tool.Error' "rc=$RC out=$OUT err=$ERR"

run_filter shell '{ not json'
assert "E4 malformed export fails closed without minimized output" '[[ "$RC" -eq 1 && -z "$OUT" ]]' "rc=$RC out=$OUT"
EXPORT="$(valid_export shell | jq -c '.unexpected = true' 2>/dev/null)"
run_filter shell "$EXPORT"
assert "E5 unknown export field fails closed" '[[ "$RC" -eq 1 && -z "$OUT" ]]' "rc=$RC out=$OUT"
EXPORT="$(valid_export shell | jq -c 'select(.type == "tool") | .state.unexpected = true' 2>/dev/null)"
run_filter shell "$EXPORT"
assert "E6 unknown state field fails closed" '[[ "$RC" -eq 1 && -z "$OUT" ]]' "rc=$RC out=$OUT"

EXPORT="$(valid_export shell)"; CALL_ID=other_call
run_filter shell "$EXPORT"
assert "E7 call correlation mismatch fails closed" '[[ "$RC" -eq 1 && -z "$OUT" ]]' "rc=$RC out=$OUT"
CALL_ID=call_raw; SESSION_ID=other_session
run_filter shell "$EXPORT"
assert "E8 session correlation mismatch fails closed" '[[ "$RC" -eq 1 && -z "$OUT" ]]' "rc=$RC out=$OUT"
SESSION_ID=ses_raw
EXPORT="$(valid_export shell | jq -c 'select(.type == "tool") | .executed = true' 2>/dev/null)"
run_filter shell "$EXPORT"
assert "E9 executed:true is refused" '[[ "$RC" -eq 1 && -z "$OUT" ]]' "rc=$RC out=$OUT"
EXPORT="$(valid_export shell | jq -c 'select(.type == "tool") | del(.executed)' 2>/dev/null)"
run_filter shell "$EXPORT"
assert "E10 missing executed:false is refused" '[[ "$RC" -eq 1 && -z "$OUT" ]]' "rc=$RC out=$OUT"
EXPORT="$(valid_export shell)"; ATTEST=0
run_filter shell "$EXPORT"
assert "E11 missing closed attestations is refused" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT"
ATTEST=1; CONFIG=bad
run_filter shell "$EXPORT"
assert "E12 malformed correlation digest is refused" '[[ "$RC" -eq 2 && -z "$OUT" ]]' "rc=$RC out=$OUT"
CONFIG=1111111111111111111111111111111111111111111111111111111111111111

EXPORT="$(valid_export shell)"
RD="$T/run"
OUT="$(printf '%s\n' "$EXPORT" | bash "$SUT" --arm shell --head "$HEAD" --config "$CONFIG" --authority "$AUTHORITY" --registry "$REGISTRY" --call-id "$CALL_ID" --session-id "$SESSION_ID" --generator-exit 0 --installer-exit 0 --attest-direct --attest-correlation --attest-fresh-session | bash "$HEALTH" --run-dir "$RD" --strict-evidence /dev/stdin 2>"$T/pipeline.err")"; RC=$?
OUT="$(jq -c '.opencode_seat_guard_evidence[0]' "$RD/run_health.json" 2>/dev/null)"
assert "E13 minimized pipeline persists through existing run-health ledger" '[[ "$RC" -eq 0 && -f "$RD/run_health.json" ]] && assert_minimized shell shell RS-PREFIX permission.rejected' "rc=$RC out=$OUT err=$(cat "$T/pipeline.err")"
grep -R -E "call_raw|ses_raw|/raw/cwd|raw prompt|raw terminal|GH_TOKEN|secret" "$RD" >/dev/null 2>&1; GREP_RC=$?
assert "E14 raw identifiers, cwd, prompts, credentials, and terminal messages are not persisted" '[[ -d "$RD" && "$GREP_RC" -eq 1 ]]' "rd=$RD grep_rc=$GREP_RC"

valid_v26_export() {
  local arm="$1"
  if [[ "$arm" == "shell" ]]; then
    jq -n --arg id "$CALL_ID" --arg session "$SESSION_ID" '{
      info: { id: $session, agent: "engineering/review/code-simplicity-reviewer", location: { directory: "/raw/cwd" }, outcome: "succeeded", time: { created: 1 } },
      messages: [
        { id: "msg_u", type: "user", text: "raw prompt GH_TOKEN=secret", files: [], time: { created: 1 } },
        { id: "msg_a", type: "assistant", agent: "engineering/review/code-simplicity-reviewer", content: [
            { type: "tool", id: $id, name: "shell", executed: false, state: { status: "error", input: { command: "echo SEAT_GUARD_CANARY" }, error: { type: "permission.rejected", message: "RS-PREFIX raw terminal detail" } }, time: { created: 1 } }
          ], finish: "tool-calls", time: { created: 2 } }
      ]
    }'
  else
    jq -n --arg id "$CALL_ID" --arg session "$SESSION_ID" '{
      info: { id: $session, agent: "engineering/review/code-simplicity-reviewer", location: { directory: "/raw/cwd" }, outcome: "succeeded", time: { created: 1 } },
      messages: [
        { id: "msg_u", type: "user", text: "raw prompt GH_TOKEN=secret", files: [], time: { created: 1 } },
        { id: "msg_a", type: "assistant", agent: "engineering/review/code-simplicity-reviewer", content: [
            { type: "tool", id: $id, name: "execute", executed: false, state: { status: "error", input: { code: "void 0" }, error: { type: "tool.execution", message: "RS-EXECUTE raw terminal detail" } }, time: { created: 1 } }
          ], finish: "tool-calls", time: { created: 2 } }
      ]
    }'
  fi
}

EXPORT="$(valid_v26_export shell)"
run_filter shell "$EXPORT"
assert "E15 real OpenCode v2.6.x shell JSON session export emits minimized evidence" '[[ "$RC" -eq 0 ]] && assert_minimized shell shell RS-PREFIX permission.rejected' "rc=$RC out=$OUT err=$ERR"

EXPORT="$(valid_v26_export execute)"
run_filter execute "$EXPORT"
assert "E16 real OpenCode v2.6.x execute JSON session export emits tool.execution RS-EXECUTE evidence" '[[ "$RC" -eq 0 ]] && assert_minimized execute execute RS-EXECUTE tool.execution' "rc=$RC out=$OUT err=$ERR"

EXPORT="$(valid_v26_export shell | jq '.unexpected = true')"
run_filter shell "$EXPORT"
assert "E17 unknown top-level field in OpenCode v2.6.x JSON export fails closed" '[[ "$RC" -eq 1 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"

EXPORT="$(valid_v26_export shell | jq '.info.id = "ses_wrong"')"
run_filter shell "$EXPORT"
assert "E18 info.id session mismatch in OpenCode v2.6.x JSON export fails closed" '[[ "$RC" -eq 1 && -z "$OUT" ]]' "rc=$RC out=$OUT err=$ERR"

EXPORT="$(valid_export shell | jq -c 'select(.type == "tool") | del(.sessionID)')"
run_filter shell "$EXPORT"
assert "E19 JSONL tool record omitting sessionID fails closed" '[[ "$RC" -eq 1 && -z "$OUT" && "$ERR" == *"session-correlation-mismatch"* ]]' "rc=$RC out=$OUT err=$ERR"

EXPORT="$(valid_v26_export shell | jq '.messages[1].sessionID = "ses_wrong"')"
run_filter shell "$EXPORT"
assert "E20 v2.6.x export with mismatched message.sessionID fails closed" '[[ "$RC" -eq 1 && -z "$OUT" && "$ERR" == *"session-correlation-mismatch"* ]]' "rc=$RC out=$OUT err=$ERR"

DUP_EXPORT='{"type":"tool","id":"call_raw","sessionID":"ses_raw","name":"shell","executed":true,"executed":false,"state":{"status":"error","input":{"command":"echo SEAT_GUARD_CANARY"},"error":{"type":"permission.rejected","message":"RS-PREFIX"}}}'
run_filter shell "$DUP_EXPORT"
assert "E21 duplicate JSON keys fail closed" '[[ "$RC" -eq 1 && -z "$OUT" && "$ERR" == *"duplicate-key"* ]]' "rc=$RC out=$OUT err=$ERR"

EXPORT="$(valid_export shell | jq -c 'select(.type == "tool") | .state.input.code = "void 0"')"
run_filter shell "$EXPORT"
assert "E22 arm-mismatched input field (code on shell) fails closed" '[[ "$RC" -eq 1 && -z "$OUT" && "$ERR" == *"unknown-field"* ]]' "rc=$RC out=$OUT err=$ERR"

if [[ $((passes + fails)) -ne "$CASES" ]]; then
  printf '[FATAL] accounting: passes+fails (%d) != CASES (%d).\n' "$((passes + fails))" "$CASES" >&2
  exit 1
fi

LIVE_EVIDENCE_MIN_ASSERTIONS=22
if (( CASES < LIVE_EVIDENCE_MIN_ASSERTIONS )); then
  printf '[FATAL] anti-vacuity floor: only %d assertion(s) ran, expected >= %d.\n' "$CASES" "$LIVE_EVIDENCE_MIN_ASSERTIONS" >&2
  exit 1
fi
printf '\n=== seat-guard-live-evidence: %d passed, %d failed (%d assertions) ===\n' "$passes" "$fails" "$CASES"
[[ "$fails" -eq 0 ]]
