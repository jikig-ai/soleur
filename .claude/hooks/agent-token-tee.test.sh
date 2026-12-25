#!/usr/bin/env bash
# Tests for agent-token-tee.sh — PostToolUse hook teeing subagent token
# envelopes to .claude/.session-tokens.jsonl (issue #3494).
#
# Modeled after .claude/hooks/skill-invocation-logger.test.sh.
# The hook reads the empirical PostToolUse(Agent) input shape documented in
# knowledge-base/project/learnings/2026-05-10-claude-code-posttooluse-task-hook-input-shape.md.
#
# Run via:  bash .claude/hooks/agent-token-tee.test.sh

set -euo pipefail

# Redirect incident telemetry into a per-suite sandbox BEFORE any case runs.
# Inline per-call `INCIDENTS_REPO_ROOT=… bash "$HOOK"` is what leaked here:
# it was set on some invocations and missed on others, which greps identically
# to full isolation. See the helper header.
. "$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib/test-incident-sandbox.sh"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$SCRIPT_DIR/agent-token-tee.sh"

PASS=0
FAIL=0
fail() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
pass() { echo "  pass: $1"; PASS=$((PASS+1)); }

ROOTS=()
trap 'for r in "${ROOTS[@]:-}"; do [[ -n "$r" ]] && rm -rf "$r"; done' EXIT

make_root() {
  local dir
  dir="$(mktemp -d)"
  # Canonicalize via cd -P + pwd -P so test path matches the hook's
  # production resolution. Without this, a symlinked tmpdir (macOS
  # /tmp -> /private/tmp) would expose the disjoint-flock-inode race
  # the hook exists to prevent.
  dir="$(cd -P "$dir" && pwd -P)"
  mkdir -p "$dir/.claude"
  echo "$dir"
}

logfile_for() {
  echo "$1/.claude/.session-tokens.jsonl"
}

# Canonical empirical input fixture (Claude Code 2.1.138, 2026-05-10).
# Uses `printf` (not `cat <<EOF`) so the writer completes in a single atomic
# syscall — avoids SIGPIPE on kill-switch tests that close stdin early.
fixture_canonical() {
  local sid="${1:-sess-canonical}"
  local subagent="${2:-Explore}"
  local total_tokens="${3:-25741}"
  local total_tools="${4:-1}"
  local total_dur="${5:-3536}"
  printf '{"session_id":"%s","transcript_path":"/tmp/x.jsonl","cwd":"/tmp","permission_mode":"auto","hook_event_name":"PostToolUse","tool_name":"Agent","tool_input":{"description":"d","prompt":"p","subagent_type":"%s"},"tool_response":{"status":"completed","prompt":"p","agentId":"a1","agentType":"%s","content":[{"type":"text","text":"ok"}],"totalDurationMs":%d,"totalTokens":%d,"totalToolUseCount":%d,"usage":{"input_tokens":5,"output_tokens":58},"toolStats":{}},"tool_use_id":"toolu_1","duration_ms":%d}\n' \
    "$sid" "$subagent" "$subagent" "$total_dur" "$total_tokens" "$total_tools" "$total_dur"
}

# ------------------------------------------------------------------------
# Test 1: canonical Agent invocation → JSONL line written with all required fields.
# ------------------------------------------------------------------------
echo "Test 1: canonical Agent input → JSONL line with all fields"
ROOT=$(make_root); ROOTS+=("$ROOT")
fixture_canonical "sess-1" "Explore" 25741 1 3536 \
  | AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
LOG=$(logfile_for "$ROOT")
if [[ ! -f "$LOG" ]]; then
  fail "log file not created"
elif ! jq -e '.schema == 1' "$LOG" >/dev/null 2>&1; then
  fail "missing or wrong schema field: $(cat "$LOG")"
elif ! jq -e '.session_id == "sess-1"' "$LOG" >/dev/null 2>&1; then
  fail "missing session_id: $(cat "$LOG")"
elif ! jq -e '.subagent_type == "Explore"' "$LOG" >/dev/null 2>&1; then
  fail "missing subagent_type: $(cat "$LOG")"
elif ! jq -e '.total_tokens == 25741' "$LOG" >/dev/null 2>&1; then
  fail "wrong total_tokens: $(cat "$LOG")"
elif ! jq -e '.tool_uses == 1' "$LOG" >/dev/null 2>&1; then
  fail "wrong tool_uses: $(cat "$LOG")"
elif ! jq -e '.duration_ms == 3536' "$LOG" >/dev/null 2>&1; then
  fail "wrong duration_ms: $(cat "$LOG")"
elif ! jq -e '.hook_event == "PostToolUse"' "$LOG" >/dev/null 2>&1; then
  fail "wrong hook_event"
elif ! jq -e '.ts | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")' "$LOG" >/dev/null 2>&1; then
  fail "ts not ISO-8601 UTC"
else
  pass "all 7 fields populated correctly"
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
# Test 2: kill-switch (SOLEUR_DISABLE_AGENT_TOKEN_TEE=1) writes nothing.
# ------------------------------------------------------------------------
echo "Test 2: kill-switch honored"
ROOT=$(make_root); ROOTS+=("$ROOT")
# Not a pipe: the kill switch exits unread, and under pipefail the writer's SIGPIPE would stop the suite (#14391).
SOLEUR_DISABLE_AGENT_TOKEN_TEE=1 AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK" < <(fixture_canonical 2>/dev/null)
LOG=$(logfile_for "$ROOT")
if [[ -f "$LOG" ]]; then
  fail "log file created despite kill-switch"
else
  pass "no log file when SOLEUR_DISABLE_AGENT_TOKEN_TEE=1"
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
# Test 3: missing totalTokens (degraded Claude Code release) → graceful skip,
# no line written, exit 0. Per plan R1 mitigation.
# ------------------------------------------------------------------------
echo "Test 3: missing totalTokens → graceful skip"
ROOT=$(make_root); ROOTS+=("$ROOT")
set +e
echo '{"session_id":"sess-3","hook_event_name":"PostToolUse","tool_name":"Agent","tool_input":{"subagent_type":"Explore"},"tool_response":{"status":"completed","agentType":"Explore"}}' \
  | AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
RC=$?
set -e
LOG=$(logfile_for "$ROOT")
if [[ "$RC" -ne 0 ]]; then
  fail "exit code $RC (expected 0, hook must fail soft)"
elif [[ -f "$LOG" ]]; then
  fail "log file written despite missing totalTokens (would create fake zero-cost envelopes)"
else
  pass "exit 0, no log file when totalTokens absent"
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
# Test 4: invalid JSON input fails soft, no log, exit 0.
# ------------------------------------------------------------------------
echo "Test 4: invalid JSON input"
ROOT=$(make_root); ROOTS+=("$ROOT")
set +e
echo "not-valid-json-at-all" | AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
RC=$?
set -e
LOG=$(logfile_for "$ROOT")
if [[ "$RC" -ne 0 ]]; then
  fail "exit code $RC (expected 0)"
elif [[ -f "$LOG" ]]; then
  fail "log file written despite invalid input"
else
  pass "exit 0, no log file"
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
# Test 5: missing tool_name (or non-Agent tool slipping through matcher).
# ------------------------------------------------------------------------
echo "Test 5: non-Agent tool input"
ROOT=$(make_root); ROOTS+=("$ROOT")
set +e
echo '{"session_id":"x","tool_name":"Bash","tool_input":{"command":"ls"}}' \
  | AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
RC=$?
set -e
LOG=$(logfile_for "$ROOT")
if [[ "$RC" -ne 0 ]]; then
  fail "exit code $RC (expected 0)"
elif [[ -f "$LOG" ]]; then
  fail "log file written for non-Agent tool"
else
  pass "no log when tool_name != Agent"
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
# Test 6: 50 concurrent fires under flock → 50 valid lines.
# ------------------------------------------------------------------------
echo "Test 6: 50 concurrent fires under flock"
ROOT=$(make_root); ROOTS+=("$ROOT")
for i in $(seq 1 50); do
  (
    fixture_canonical "sess-conc-$i" "Explore" "$((1000 + i))" 1 100 \
      | AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
  ) &
done
wait
LOG=$(logfile_for "$ROOT")
if [[ ! -f "$LOG" ]]; then
  fail "no log file after concurrent fires"
else
  LINES=$(wc -l < "$LOG")
  VALID=$(jq -c '.session_id' "$LOG" 2>/dev/null | wc -l)
  UNIQ=$(jq -r '.session_id' "$LOG" 2>/dev/null | sort -u | wc -l)
  if [[ "$LINES" -ne 50 ]]; then
    fail "expected 50 lines, got $LINES (interleaving / torn writes?)"
  elif [[ "$VALID" -ne 50 ]]; then
    fail "expected 50 parseable lines, got $VALID"
  elif [[ "$UNIQ" -ne 50 ]]; then
    fail "expected 50 unique session_ids, got $UNIQ (drops + duplicates?)"
  else
    pass "50 lines, all parse, all session_ids distinct"
  fi
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
# Test 7: empty stdin → exit 0, no log.
# ------------------------------------------------------------------------
echo "Test 7: empty stdin"
ROOT=$(make_root); ROOTS+=("$ROOT")
set +e
: | AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
RC=$?
set -e
LOG=$(logfile_for "$ROOT")
if [[ "$RC" -ne 0 ]]; then
  fail "exit code $RC (expected 0)"
elif [[ -f "$LOG" ]]; then
  fail "log file written for empty stdin"
else
  pass "exit 0, no log file"
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
# Test 8: tool_response.totalTokens == 0 with status=completed is treated as
# missing (R1 mitigation: never count zero-cost envelopes — they indicate
# upstream shape drift, not a real zero-cost subagent).
# ------------------------------------------------------------------------
echo "Test 8: totalTokens=0 treated as missing (R1)"
ROOT=$(make_root); ROOTS+=("$ROOT")
fixture_canonical "sess-8" "Explore" 0 1 100 \
  | AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
LOG=$(logfile_for "$ROOT")
if [[ -f "$LOG" ]]; then
  fail "log file written with totalTokens=0 (would mask shape drift)"
else
  pass "no log when totalTokens=0"
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
# Test 9: defensive fallbacks for tool_uses / duration_ms (both absent).
# Hook still writes line because totalTokens IS present.
# ------------------------------------------------------------------------
echo "Test 9: defensive fallback for tool_uses / duration_ms"
ROOT=$(make_root); ROOTS+=("$ROOT")
echo '{"session_id":"sess-9","hook_event_name":"PostToolUse","tool_name":"Agent","tool_input":{"subagent_type":"Explore"},"tool_response":{"status":"completed","agentType":"Explore","totalTokens":12345}}' \
  | AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
LOG=$(logfile_for "$ROOT")
if [[ ! -f "$LOG" ]]; then
  fail "no log file (totalTokens present, should write)"
elif ! jq -e '.total_tokens == 12345 and .tool_uses == 0 and .duration_ms == 0' "$LOG" >/dev/null 2>&1; then
  fail "expected total_tokens=12345, tool_uses=0, duration_ms=0; got $(cat "$LOG")"
else
  pass "defensive fallback to 0 for missing tool_uses / duration_ms"
fi
rm -rf "$ROOT"


# ------------------------------------------------------------------------
# Test 10: SUBAGENT_TYPE length cap (>64 chars truncates).
# Length cap is the simplest assertion to verify in the test environment.
# Control-char and U+2028/U+2029 stripping is exercised by code review +
# the hooks shell sanitizer (tr -d + sed) — embedding those bytes in test
# JSON is fragile because (a) the Edit tool rewrites U+2028/U+2029 in
# source files per cq-regex-unicode-separators-escape-only, and (b) bare
# control bytes in JSON are spec-invalid so jq rejects the input.
# ------------------------------------------------------------------------
echo "Test 10: SUBAGENT_TYPE length cap"
ROOT=$(make_root); ROOTS+=("$ROOT")
LONG_NAME="overflow-name-$(printf 'x%.0s' {1..120})"   # 134 chars, ≫64
fixture_canonical "sess-10" "$LONG_NAME" 50000 1 1000 \
  | AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
LOG=$(logfile_for "$ROOT")
if [[ ! -f "$LOG" ]]; then
  fail "no log file"
else
  STORED_LEN=$(jq -r ".subagent_type | length" "$LOG" 2>/dev/null)
  if [[ -z "$STORED_LEN" ]] || (( STORED_LEN > 64 )); then
    fail "subagent_type not capped at 64 chars (got \"$STORED_LEN\")"
  else
    pass "length capped to $STORED_LEN chars (<=64)"
  fi
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
# Test 11: per-write rotation engages on size threshold (#3508).
# ------------------------------------------------------------------------
echo "Test 11: rotation engages on size threshold"
ROOT=$(make_root); ROOTS+=("$ROOT")
LOG=$(logfile_for "$ROOT")
# Pre-fill the log with valid JSONL just over 1 KB so the next write triggers
# rotation under a 1 KB threshold.
for i in $(seq 1 30); do
  printf '{"schema":1,"ts":"2026-01-01T00:00:00Z","session_id":"sess-pre-%d","subagent_type":"Explore","total_tokens":1000,"tool_uses":1,"duration_ms":500,"hook_event":"PostToolUse"}\n' "$i" >> "$LOG"
done
PRE_SIZE=$(wc -c < "$LOG")
fixture_canonical "sess-rotate-trigger" \
  | LOG_ROTATION_SIZE_BYTES=1024 AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
POST_SIZE=$(wc -c < "$LOG")
ARCHIVE_COUNT=$(compgen -G "$ROOT/.claude/.session-tokens-*.jsonl.gz" | wc -l)
if [[ "$ARCHIVE_COUNT" -ne 1 ]]; then
  fail "expected 1 archive, got $ARCHIVE_COUNT (pre-size=$PRE_SIZE)"
elif [[ "$POST_SIZE" -ge "$PRE_SIZE" ]]; then
  fail "active not truncated by rotation (pre=$PRE_SIZE, post=$POST_SIZE)"
elif ! jq -e '.session_id == "sess-rotate-trigger"' "$LOG" >/dev/null 2>&1; then
  fail "post-rotation envelope did not land in active file"
else
  pass "rotation triggered, archive created, post-rotate envelope landed"
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
# Test 12: jq_fail drop emits sentinel + same exit (issue #3509)
# ------------------------------------------------------------------------
# Induce jq_fail by overriding `jq` on PATH with a wrapper that fails the
# line-build pass (`jq -nc ...`) but delegates everything else to real jq.
# A natural induction via fixture data is not safe here: any non-numeric
# `totalTokens` triggers a `[[ -eq 0 ]]` arithmetic error under `set -u`
# (bash 5.2 unbound-variable behavior in arithmetic context) and exits
# the hook early, before the line-build call.
echo "Test 12: jq_fail drop sentinel"
ROOT=$(make_root); ROOTS+=("$ROOT")
LOG=$(logfile_for "$ROOT")
FAKE_BIN=$(mktemp -d); ROOTS+=("$FAKE_BIN")
REAL_JQ=$(command -v jq)
cat > "$FAKE_BIN/jq" <<EOF
#!/usr/bin/env bash
# Fake jq: fails when invoked with -n / -nc / -cn (line-build pass);
# otherwise delegates to the real jq.
for a in "\$@"; do
  case "\$a" in
    -n|-nc|-cn|--null-input) exit 1 ;;
  esac
done
exec "$REAL_JQ" "\$@"
EOF
chmod +x "$FAKE_BIN/jq"
fixture_canonical "sess-jq" "Explore" 5000 1 100 \
  | PATH="$FAKE_BIN:$PATH" AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
if [[ ! -f "$LOG" ]]; then
  fail "no log file (expected sentinel-only line)"
elif ! jq -e 'select(.error == "jq_fail" and .hook_event == "PostToolUse" and .schema == 1)' "$LOG" >/dev/null 2>&1; then
  fail "expected jq_fail sentinel line; got: $(cat "$LOG")"
elif jq -e 'select(.session_id == "sess-jq")' "$LOG" >/dev/null 2>&1; then
  fail "data line written despite jq_fail (should be sentinel-only): $(cat "$LOG")"
else
  pass "jq_fail sentinel emitted, no data line"
fi
rm -rf "$ROOT" "$FAKE_BIN"

# ------------------------------------------------------------------------
# Test 13: flock_timeout drops envelope, preserves stderr echo, attempts sentinel
# ------------------------------------------------------------------------
# Hold a sibling exclusive lock on the sink for 7s while invoking the hook
# with the default `flock -w 5` timeout. The hook times out, drops the
# envelope, and attempts to emit a flock_timeout sentinel via the helper's
# non-blocking `flock -n` path.
#
# Strict-lower-bound caveat (per `_emit_drop_sentinel` no-recursion contract):
# under SUSTAINED contention the sentinel itself silently drops because the
# same lock still blocks. The hook's operator-facing invariant is the stderr
# echo. This test asserts:
#   1. Stderr echo present (operator-visible signal preserved).
#   2. No data line in the log (envelope was actually dropped).
# Sentinel landing is best-effort and validated by the helper's standalone
# test in tests/hooks/test_incidents.sh.
echo "Test 13: flock_timeout drops envelope + preserves stderr echo"
ROOT=$(make_root); ROOTS+=("$ROOT")
LOG=$(logfile_for "$ROOT")
: > "$LOG"   # so flock has a file to lock against
(
  flock -x 9
  sleep 7
) 9>>"$LOG" &
HOLDER=$!
sleep 0.3
STDERR=$(
  fixture_canonical "sess-flockto" "Explore" 5000 1 100 \
    | AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK" 2>&1 >/dev/null
) || true
kill "$HOLDER" 2>/dev/null || true
wait "$HOLDER" 2>/dev/null || true
if ! grep -q "flock timeout" <<< "$STDERR"; then
  fail "expected stderr 'flock timeout' echo, got: $STDERR"
elif [[ -s "$LOG" ]] && jq -e 'select(.session_id == "sess-flockto")' "$LOG" >/dev/null 2>&1; then
  fail "data line written despite flock timeout: $(cat "$LOG")"
else
  pass "flock_timeout: data line dropped, stderr echo preserved"
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
# Test 14: rotation_fail drop emits sentinel + active file preserved (issue #3509)
# ------------------------------------------------------------------------
# chmod 0500 .claude/ to force the rotator's archive write to fail. The hook
# detects rotate_if_needed's non-zero return, emits the sentinel into the
# (still-writable, since chmod is on the dir not the file) active log, and
# proceeds with the data write.
echo "Test 14: rotation_fail drop sentinel"
ROOT=$(make_root); ROOTS+=("$ROOT")
LOG=$(logfile_for "$ROOT")
# Pre-fill the log past the 1 KB threshold so rotation triggers.
for i in $(seq 1 30); do
  printf '{"schema":1,"ts":"2026-01-01T00:00:00Z","session_id":"sess-pre-%d","subagent_type":"Explore","total_tokens":1000,"tool_uses":1,"duration_ms":500,"hook_event":"PostToolUse"}\n' "$i" >> "$LOG"
done
PRE_LINES=$(wc -l < "$LOG")
if [[ $(id -u) -eq 0 ]]; then
  pass "skipped under root (chmod 0500 ineffective)"
else
  rm -f "/tmp/log-rotation-warned-$$" 2>/dev/null || true
  chmod 0500 "$ROOT/.claude"
  fixture_canonical "sess-rotfail" "Explore" 5000 1 100 \
    | LOG_ROTATION_SIZE_BYTES=1024 AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK" 2>/dev/null
  chmod 0700 "$ROOT/.claude"
  POST_LINES=$(wc -l < "$LOG")
  if ! jq -e 'select(.error == "rotation_fail" and .hook_event == "PostToolUse")' "$LOG" >/dev/null 2>&1; then
    fail "no rotation_fail sentinel; log=$(cat "$LOG")"
  elif (( POST_LINES <= PRE_LINES )); then
    fail "active not preserved (pre=$PRE_LINES post=$POST_LINES)"
  elif compgen -G "$ROOT/.claude/.session-tokens-*.jsonl.gz" >/dev/null; then
    fail "archive created despite chmod (test scaffolding broken)"
  else
    pass "rotation_fail sentinel emitted, active preserved, no archive"
  fi
  rm -f "/tmp/log-rotation-warned-$$" 2>/dev/null || true
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
# Test 15: tool_input.model present → recorded as `model` (#3791 FR5).
# Fixture mirrors the AC0 empirical probe (2026-06-10): a direct Agent-tool
# spawn invoked with `model: "haiku"` carries it in tool_input alongside
# description/prompt/subagent_type. Workflow-runtime agent() spawns do NOT
# fire this hook at all (AC0 finding a) — their executed-model evidence
# lives in the workflow transcript (see ADR-053).
# ------------------------------------------------------------------------
echo "Test 15: tool_input.model present → model field recorded"
ROOT=$(make_root); ROOTS+=("$ROOT")
printf '{"session_id":"sess-15","hook_event_name":"PostToolUse","tool_name":"Agent","tool_input":{"description":"d","prompt":"p","subagent_type":"Explore","model":"haiku"},"tool_response":{"status":"completed","agentType":"Explore","totalTokens":10075,"totalToolUseCount":1,"totalDurationMs":4176},"duration_ms":4176}\n' \
  | AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
LOG=$(logfile_for "$ROOT")
if [[ ! -f "$LOG" ]]; then
  fail "no log file"
elif ! jq -e '.model == "haiku"' "$LOG" >/dev/null 2>&1; then
  fail "expected model=haiku; got $(cat "$LOG")"
else
  pass "model field recorded from tool_input.model"
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
# Test 16: tool_input.model absent → model defaults to "inherit".
# Canonical fixture has no model key (pre-#3791 shape) — additive field
# must not change any existing behavior, schema stays 1.
# ------------------------------------------------------------------------
echo "Test 16: tool_input.model absent → model=inherit"
ROOT=$(make_root); ROOTS+=("$ROOT")
fixture_canonical "sess-16" "Explore" 25741 1 3536 \
  | AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
LOG=$(logfile_for "$ROOT")
if [[ ! -f "$LOG" ]]; then
  fail "no log file"
elif ! jq -e '.model == "inherit"' "$LOG" >/dev/null 2>&1; then
  fail "expected model=inherit; got $(cat "$LOG")"
elif ! jq -e '.schema == 1' "$LOG" >/dev/null 2>&1; then
  fail "schema changed (must stay 1 — additive field only)"
else
  pass "model defaults to inherit, schema unchanged"
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
# Test 17: MODEL sanitize path — >64-char model truncates; empty model
# falls back to "inherit" (mirrors Test 10's SUBAGENT_TYPE cap).
# ------------------------------------------------------------------------
echo "Test 17: MODEL length cap + empty fallback"
ROOT=$(make_root); ROOTS+=("$ROOT")
LONG_MODEL="overflow-model-$(printf 'm%.0s' {1..120})"
printf '{"session_id":"sess-17a","hook_event_name":"PostToolUse","tool_name":"Agent","tool_input":{"subagent_type":"Explore","model":"%s"},"tool_response":{"status":"completed","agentType":"Explore","totalTokens":111},"duration_ms":1}\n' "$LONG_MODEL" \
  | AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
printf '{"session_id":"sess-17b","hook_event_name":"PostToolUse","tool_name":"Agent","tool_input":{"subagent_type":"Explore","model":""},"tool_response":{"status":"completed","agentType":"Explore","totalTokens":222},"duration_ms":1}\n' \
  | AGENT_TOKEN_TEE_REPO_ROOT="$ROOT" bash "$HOOK"
LOG=$(logfile_for "$ROOT")
LEN_A=$(jq -r 'select(.session_id == "sess-17a") | .model | length' "$LOG" 2>/dev/null)
MODEL_B=$(jq -r 'select(.session_id == "sess-17b") | .model' "$LOG" 2>/dev/null)
if [[ -z "$LEN_A" ]] || (( LEN_A > 64 )); then
  fail "model not capped at 64 chars (got \"$LEN_A\")"
elif [[ "$MODEL_B" != "inherit" ]]; then
  fail "empty model did not fall back to inherit (got \"$MODEL_B\")"
else
  pass "model capped to $LEN_A chars; empty model -> inherit"
fi
rm -rf "$ROOT"

# ------------------------------------------------------------------------
echo ""
echo "=== $PASS passed, $FAIL failed ==="
[[ "$FAIL" -eq 0 ]]
