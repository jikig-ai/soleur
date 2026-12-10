#!/usr/bin/env bash
# Tests for triage-session.sh (#12575), proposal-queue.sh (#12578), and cross-harness session-end triggers (#12577).

set -uo pipefail
# A shell that exports a triage knob must not move the default-threshold rows.
unset RETROSPECTIVE_DURATION_THRESHOLD_SEC RETROSPECTIVE_TOOL_FAILURE_THRESHOLD RETROSPECTIVE_COMPACTION_THRESHOLD RETROSPECTIVE_MAX_TRANSCRIPT_BYTES SOLEUR_RETROSPECTIVE_BLOCK_ON_STOP
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_DIR="$(cd "$DIR/.." && pwd)"
PLUGIN_DIR="$(cd "$SKILL_DIR/../.." && pwd)"

TRIAGE_SUT="$SKILL_DIR/scripts/triage-session.sh"
QUEUE_SUT="$SKILL_DIR/scripts/proposal-queue.sh"
REDACT_SUT="$SKILL_DIR/scripts/retrospective-redact.sh"
STOP_HOOK="$PLUGIN_DIR/hooks/stop-hook.sh"
ANALYST_MD="$PLUGIN_DIR/agents/engineering/research/session-retrospective-analyst.md"
SKILL_MD="$SKILL_DIR/SKILL.md"

TMP="$(mktemp -d -t retroqueue.XXXXXXXX)" || { echo "mktemp failed" >&2; exit 2; }
AP11_HOLDER=""
trap '[[ -n "$AP11_HOLDER" ]] && kill "$AP11_HOLDER" 2>/dev/null; rm -rf "$TMP"' EXIT

passes=0; fails=0
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; return 0; }

instrument_self_test() {
  local before_p="$passes" before_f="$fails" dp df
  pass "instrument-pass" >/dev/null
  fail "instrument-fail" >/dev/null
  dp=$((passes - before_p))
  df=$((fails - before_f))
  passes=$before_p
  fails=$before_f
  [[ "$dp" -eq 1 && "$df" -eq 1 ]]
}
instrument_self_test || { echo "instrument self-test failed" >&2; exit 1; }

TOK_DOPPLER="dp.st."$(printf 'a1b2c3d4e5f6g7h8i9j0k1l2')
TOK_ANT="sk-ant-api03-"$(printf 'A1B2C3D4E5F6G7H8I9J0K1L2M3N4O5P6Q7R8')

# Case 1: triage-session.sh --discover exits 0 and prints ok
DISC_T="$(bash "$TRIAGE_SUT" --discover 2>"$TMP/t1.err")"; rc=$?
if [[ "$rc" -eq 0 && "$DISC_T" == "ok" ]]; then
  pass "triage-session.sh --discover prints ok and exits 0"
else
  fail "triage-session.sh --discover prints ok and exits 0" "rc=$rc out=$DISC_T"
fi

# Case 2: Clean run_health.json + clean transcript -> WARRANTS_DEEP_ANALYSIS: false
CLEAN_RUN="$TMP/run-clean"
mkdir -p "$CLEAN_RUN/phase_prompts"
cat > "$CLEAN_RUN/run_health.json" <<'EOF'
{
  "schema_version": 1,
  "run_id": "clean-1",
  "status": "completed",
  "sealed": true,
  "started_at": "2026-11-28T10:00:00Z",
  "completed_at": "2026-11-28T10:02:00Z",
  "phases": [{"phase": "3", "status": "completed", "attempts": 1}],
  "errors": [],
  "goto_count": 0
}
EOF
printf 'User: please run status check\nAssistant: All checks passed cleanly.\n' > "$CLEAN_RUN/transcript.txt"
OUT2="$(bash "$TRIAGE_SUT" --run-dir "$CLEAN_RUN" --transcript "$CLEAN_RUN/transcript.txt" 2>"$TMP/t2.err")"; rc=$?
if [[ "$rc" -eq 0 ]] \
  && grep -q '^WARRANTS_DEEP_ANALYSIS: false$' <<<"$OUT2" \
  && grep -q '^SIGNALS_MATCHED: none$' <<<"$OUT2"; then
  pass "clean run_health.json and transcript yield WARRANTS_DEEP_ANALYSIS: false"
else
  fail "clean run_health.json and transcript yield WARRANTS_DEEP_ANALYSIS: false" "rc=$rc out=$OUT2"
fi

# Case 3: Signal 1 (run_health_non_clean) -> WARRANTS_DEEP_ANALYSIS: true
FAIL_RUN="$TMP/run-failed"
mkdir -p "$FAIL_RUN"
cat > "$FAIL_RUN/run_health.json" <<'EOF'
{
  "schema_version": 1,
  "run_id": "fail-1",
  "status": "failed",
  "sealed": true,
  "started_at": "2026-11-28T10:00:00Z",
  "completed_at": "2026-11-28T10:05:00Z",
  "phases": [{"phase": "3", "status": "failed", "attempts": 1}],
  "errors": [{"phase": "3", "message": "suite failed"}],
  "goto_count": 1
}
EOF
OUT3="$(bash "$TRIAGE_SUT" --run-dir "$FAIL_RUN" 2>"$TMP/t3.err")"; rc=$?
if [[ "$rc" -eq 0 ]] \
  && grep -q '^WARRANTS_DEEP_ANALYSIS: true$' <<<"$OUT3" \
  && grep -q 'run_health_non_clean' <<<"$OUT3"; then
  pass "Signal 1 (run_health_non_clean) triggers WARRANTS_DEEP_ANALYSIS: true"
else
  fail "Signal 1 (run_health_non_clean) triggers WARRANTS_DEEP_ANALYSIS: true" "rc=$rc out=$OUT3"
fi

# Case 4: Signal 2 (operator_correction >= 1) -> WARRANTS_DEEP_ANALYSIS: true
# Claude Code JSONL: the correction is a non-meta type=user string record (operator-authored).
# Stop-hook Cases 20 and 21 reuse this file.
CORR_TR="$TMP/corr-transcript.jsonl"
cat > "$CORR_TR" <<'EOF'
{"type":"user","message":{"role":"user","content":"Stop and revert that — wrong file edited."}}
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Reverting now."}]}}
EOF
OUT4="$(bash "$TRIAGE_SUT" --transcript "$CORR_TR" 2>"$TMP/t4.err")"; rc=$?
if [[ "$rc" -eq 0 ]] \
  && grep -q '^WARRANTS_DEEP_ANALYSIS: true$' <<<"$OUT4" \
  && grep -q 'operator_correction' <<<"$OUT4"; then
  pass "Signal 2 (operator_correction) triggers WARRANTS_DEEP_ANALYSIS: true"
else
  fail "Signal 2 (operator_correction) triggers WARRANTS_DEEP_ANALYSIS: true" "rc=$rc out=$OUT4"
fi

# Case 5: Signal 3 (tool_failure at an explicit --tool-failure-threshold 2; 1 failure stays false).
# Pins the counting unit, not the default threshold (the E rows below pin the default).
TF1_TR="$TMP/tf1-transcript.txt"
TF2_TR="$TMP/tf2-transcript.txt"
printf 'Tool output:\nExit code: 1\n' > "$TF1_TR"
printf 'Tool output 1:\nExit code: 1\nTool output 2:\npermission.rejected: guard denied\n' > "$TF2_TR"
OUT5A="$(env -u RETROSPECTIVE_TOOL_FAILURE_THRESHOLD bash "$TRIAGE_SUT" --transcript "$TF1_TR" --tool-failure-threshold 2 2>/dev/null)"
OUT5B="$(env -u RETROSPECTIVE_TOOL_FAILURE_THRESHOLD bash "$TRIAGE_SUT" --transcript "$TF2_TR" --tool-failure-threshold 2 2>/dev/null)"
if grep -q '^WARRANTS_DEEP_ANALYSIS: false$' <<<"$OUT5A" \
  && grep -q '^WARRANTS_DEEP_ANALYSIS: true$' <<<"$OUT5B" \
  && grep -q 'tool_failure' <<<"$OUT5B"; then
  pass "Signal 3 (tool_failure at --tool-failure-threshold 2) triggers at 2 failures and stays false at 1"
else
  fail "Signal 3 (tool_failure at --tool-failure-threshold 2) triggers at 2 failures and stays false at 1" "5A=$OUT5A 5B=$OUT5B"
fi

# Case 6: Signal 4 (abandoned_approach via phase_prompts/*.attempt-2.md) -> WARRANTS_DEEP_ANALYSIS: true
AB_RUN="$TMP/run-abandoned"
mkdir -p "$AB_RUN/phase_prompts"
cp "$CLEAN_RUN/run_health.json" "$AB_RUN/run_health.json"
printf 'retry prompt' > "$AB_RUN/phase_prompts/3.attempt-2.md"
OUT6="$(bash "$TRIAGE_SUT" --run-dir "$AB_RUN" 2>"$TMP/t6.err")"; rc=$?
if [[ "$rc" -eq 0 ]] \
  && grep -q '^WARRANTS_DEEP_ANALYSIS: true$' <<<"$OUT6" \
  && grep -q 'abandoned_approach' <<<"$OUT6"; then
  pass "Signal 4 (abandoned_approach) triggers WARRANTS_DEEP_ANALYSIS: true"
else
  fail "Signal 4 (abandoned_approach) triggers WARRANTS_DEEP_ANALYSIS: true" "rc=$rc out=$OUT6"
fi

# Case 7: Signal 5 (long_duration > 1800s) -> WARRANTS_DEEP_ANALYSIS: true
LONG_RUN="$TMP/run-long"
mkdir -p "$LONG_RUN"
cat > "$LONG_RUN/run_health.json" <<'EOF'
{
  "schema_version": 1,
  "run_id": "long-1",
  "status": "completed",
  "sealed": true,
  "started_at": "2026-11-28T10:00:00Z",
  "completed_at": "2026-11-28T10:45:00Z",
  "phases": [],
  "errors": [],
  "goto_count": 0
}
EOF
OUT7="$(bash "$TRIAGE_SUT" --run-dir "$LONG_RUN" 2>"$TMP/t7.err")"; rc=$?
if [[ "$rc" -eq 0 ]] \
  && grep -q '^WARRANTS_DEEP_ANALYSIS: true$' <<<"$OUT7" \
  && grep -q 'long_duration' <<<"$OUT7"; then
  pass "Signal 5 (long_duration > 1800s) triggers WARRANTS_DEEP_ANALYSIS: true"
else
  fail "Signal 5 (long_duration > 1800s) triggers WARRANTS_DEEP_ANALYSIS: true" "rc=$rc out=$OUT7"
fi

# Case 8: session-retrospective-analyst.md contract & model: haiku justification (#12575)
if grep -q '^name: session-retrospective-analyst$' "$ANALYST_MD" \
  && grep -q '^model: haiku$' "$ANALYST_MD" \
  && grep -q 'ADR-053' "$ANALYST_MD" \
  && grep -q 'WARRANTS_DEEP_ANALYSIS' "$ANALYST_MD" \
  && grep -q 'SIGNALS_MATCHED' "$ANALYST_MD" \
  && grep -q 'RATIONALE' "$ANALYST_MD" \
  && grep -q 'Reviewed-Coverage: sequential-fallback' "$ANALYST_MD"; then
  pass "session-retrospective-analyst.md documents haiku ADR-053 justification, signals, and cloud fallback"
else
  fail "session-retrospective-analyst.md documents haiku ADR-053 justification, signals, and cloud fallback"
fi

# Case 9: proposal-queue.sh --discover exits 0 and prints ok
DISC_Q="$(bash "$QUEUE_SUT" --discover 2>"$TMP/t9.err")"; rc=$?
if [[ "$rc" -eq 0 && "$DISC_Q" == "ok" ]]; then
  pass "proposal-queue.sh --discover prints ok and exits 0"
else
  fail "proposal-queue.sh --discover prints ok and exits 0" "rc=$rc out=$DISC_Q"
fi

# Case 10: proposal-queue.sh enqueue scrubs secrets, sets status: pending-operator, writes audit.jsonl
QDIR="$TMP/queue"
BODY1="$TMP/body1.md"
cat > "$BODY1" <<EOF
**Target:** plugins/soleur/skills/work/SKILL.md
**Issue discovered:** Missing step clarification (observed with token $TOK_DOPPLER)
**Root cause:** Ambiguous wording
**Current (incorrect):** Old line
**Corrected:** New line
**Verification:** Run work tests
EOF
bash "$QUEUE_SUT" enqueue \
  --queue-dir "$QDIR" \
  --id "prop-001" \
  --category "skill" \
  --title "Clarify work step" \
  --target-file "plugins/soleur/skills/work/SKILL.md" \
  --run-id "run-123" \
  --body-file "$BODY1" 2>"$TMP/t10.err"; rc=$?
if [[ "$rc" -eq 0 && -f "$QDIR/prop-001.md" && -f "$QDIR/audit.jsonl" ]] \
  && grep -q '^status: pending-operator$' "$QDIR/prop-001.md" \
  && grep -q '^eval_gate_required: false$' "$QDIR/prop-001.md" \
  && grep -q '\[REDACTED\]' "$QDIR/prop-001.md" \
  && ! grep -qF "$TOK_DOPPLER" "$QDIR/prop-001.md" \
  && ! grep -qF "$TOK_DOPPLER" "$QDIR/audit.jsonl" \
  && grep -q '"event": "enqueued"' "$QDIR/audit.jsonl"; then
  pass "proposal-queue.sh enqueue scrubs secrets, writes pending-operator proposal and audit.jsonl"
else
  fail "proposal-queue.sh enqueue scrubs secrets, writes pending-operator proposal and audit.jsonl" "rc=$rc err=$(cat "$TMP/t10.err" 2>/dev/null)"
fi

# Case 11: proposal-queue.sh enqueue detects gated classifier targets from gated-skills.json (including unnormalized path)
bash "$QUEUE_SUT" enqueue \
  --queue-dir "$QDIR" \
  --id "prop-gated-go" \
  --category "skill" \
  --title "Refine \"go\" routing table" \
  --target-file "plugins/soleur/commands/../commands/go.md" \
  --body-file "$BODY1" 2>"$TMP/t11a.err"; rc_go=$?
bash "$QUEUE_SUT" enqueue \
  --queue-dir "$QDIR" \
  --id "prop-gated-triage" \
  --category "agent" \
  --title "Refine ticket-triage prompt" \
  --target-file "plugins/soleur/agents/support/ticket-triage.md" \
  --body-file "$BODY1" 2>"$TMP/t11b.err"; rc_tr=$?
if [[ "$rc_go" -eq 0 && "$rc_tr" -eq 0 ]] \
  && grep -q '^eval_gate_required: true$' "$QDIR/prop-gated-go.md" \
  && grep -q '^eval_target: go-routing$' "$QDIR/prop-gated-go.md" \
  && grep -q '^target_file: plugins/soleur/commands/go.md$' "$QDIR/prop-gated-go.md" \
  && grep -q '^eval_gate_required: true$' "$QDIR/prop-gated-triage.md" \
  && grep -q '^eval_target: ticket-triage$' "$QDIR/prop-gated-triage.md"; then
  pass "proposal-queue.sh enqueue tags proposals targeting gated-skills.json files with eval_gate_required: true"
else
  fail "proposal-queue.sh enqueue tags proposals targeting gated-skills.json files with eval_gate_required: true" "rc_go=$rc_go rc_tr=$rc_tr"
fi

# Case 12: proposal-queue.sh enqueue refuses path-traversal --id (exit 2), duplicate --id (exit 1), --auto-apply (exit 1), and supports --help (exit 0)
bash "$QUEUE_SUT" enqueue --queue-dir "$QDIR" --id "../escape" --category skill --title "bad" --body-file "$BODY1" 2>/dev/null; rc_id=$?
bash "$QUEUE_SUT" enqueue --queue-dir "$QDIR" --id "prop-001" --category skill --title "dup" --body-file "$BODY1" 2>/dev/null; rc_dup=$?
bash "$QUEUE_SUT" enqueue --queue-dir "$QDIR" --id "prop-auto" --category skill --title "bad" --body-file "$BODY1" --auto-apply 2>/dev/null; rc_auto=$?
bash "$QUEUE_SUT" --help >/dev/null 2>&1; rc_help=$?
if [[ "$rc_id" -eq 2 && "$rc_dup" -eq 1 && "$rc_auto" -eq 1 && "$rc_help" -eq 0 && ! -e "$QDIR/prop-auto.md" ]]; then
  pass "proposal-queue.sh enqueue refuses path-traversal id, duplicate id, and --auto-apply fail-closed"
else
  fail "proposal-queue.sh enqueue refuses path-traversal id, duplicate id, and --auto-apply fail-closed" "rc_id=$rc_id rc_dup=$rc_dup rc_auto=$rc_auto rc_help=$rc_help"
fi

# Case 13: proposal-queue.sh enqueue fails closed (exit 1) when body fails Stage-2 redaction verification
B64_BODY="$TMP/b64-body.md"
B64_SECRET="$(printf 'secret=%s\n' "$TOK_ANT" | base64 | tr -d '\n')"
printf '**Target:** x\nblob: %s\n' "$B64_SECRET" > "$B64_BODY"
bash "$QUEUE_SUT" enqueue --queue-dir "$QDIR" --id "prop-b64" --category skill --title "Encoded" --body-file "$B64_BODY" 2>/dev/null; rc_b64=$?
if [[ "$rc_b64" -eq 1 && ! -e "$QDIR/prop-b64.md" ]]; then
  pass "proposal-queue.sh enqueue aborts fail-closed when redaction gate rejects encoded secret"
else
  fail "proposal-queue.sh enqueue aborts fail-closed when redaction gate rejects encoded secret" "rc_b64=$rc_b64"
fi

# Case 14: proposal-queue.sh show renders heal-skill preview and list --json outputs exact expected ID set
SHOW_OUT="$(bash "$QUEUE_SUT" show --queue-dir "$QDIR" --id "prop-gated-go" 2>"$TMP/t14.err")"; rc_show=$?
LIST_JSON="$(bash "$QUEUE_SUT" list --queue-dir "$QDIR" --status pending-operator --json 2>"$TMP/t14l.err")"; rc_list=$?
if [[ "$rc_show" -eq 0 && "$rc_list" -eq 0 ]] \
  && grep -q 'heal-skill' <<<"$SHOW_OUT" \
  && grep -q 'eval_gate_required: true' <<<"$SHOW_OUT" \
  && python3 -c 'import json,sys; d=json.loads(sys.argv[1]); sys.exit(0 if isinstance(d, list) and {x.get("id") for x in d}=={"prop-001","prop-gated-go","prop-gated-triage"} else 1)' "$LIST_JSON"; then
  pass "proposal-queue.sh show renders heal-skill diff preview and list --json returns expected pending IDs"
else
  fail "proposal-queue.sh show renders heal-skill diff preview and list --json returns expected pending IDs" "rc_show=$rc_show rc_list=$rc_list"
fi

# Case 15: proposal-queue.sh decide refuses approval under HEADLESS_MODE=true
HEADLESS_MODE=true bash "$QUEUE_SUT" decide \
  --queue-dir "$QDIR" \
  --id "prop-001" \
  --decision approve \
  --rationale "Unattended approve attempt" 2>"$TMP/t15.err"; rc_hl=$?
if [[ "$rc_hl" -eq 1 ]] && grep -q 'approval refused in headless mode' "$TMP/t15.err" && grep -q '^status: pending-operator$' "$QDIR/prop-001.md"; then
  pass "proposal-queue.sh decide refuses approval under HEADLESS_MODE=true fail-closed"
else
  fail "proposal-queue.sh decide refuses approval under HEADLESS_MODE=true fail-closed" "rc_hl=$rc_hl"
fi

# Case 16: proposal-queue.sh decide refuses approval on gated proposal without verdict, with accept: false, or with mismatched target
VERDICT_FALSE="$TMP/verdict-false.json"
VERDICT_WRONG_TARGET="$TMP/verdict-wrong-target.json"
printf '{"accept": false, "reason": "corpus_regressed"}\n' > "$VERDICT_FALSE"
printf '{"accept": true, "target": "ticket-triage"}\n' > "$VERDICT_WRONG_TARGET"
HEADLESS_MODE=false bash "$QUEUE_SUT" decide \
  --queue-dir "$QDIR" \
  --id "prop-gated-go" \
  --decision approve \
  --rationale "Try without verdict" 2>"$TMP/t16a.err"; rc_nov=$?
HEADLESS_MODE=false bash "$QUEUE_SUT" decide \
  --queue-dir "$QDIR" \
  --id "prop-gated-go" \
  --decision approve \
  --rationale "Try with false verdict" \
  --eval-verdict-file "$VERDICT_FALSE" 2>"$TMP/t16b.err"; rc_falsev=$?
HEADLESS_MODE=false bash "$QUEUE_SUT" decide \
  --queue-dir "$QDIR" \
  --id "prop-gated-go" \
  --decision approve \
  --rationale "Try with wrong target verdict" \
  --eval-verdict-file "$VERDICT_WRONG_TARGET" 2>"$TMP/t16c.err"; rc_wrongt=$?
if [[ "$rc_nov" -eq 1 && "$rc_falsev" -eq 1 && "$rc_wrongt" -eq 1 ]] \
  && grep -q 'eval-harness' "$TMP/t16a.err" \
  && grep -q '^status: pending-operator$' "$QDIR/prop-gated-go.md"; then
  pass "proposal-queue.sh decide refuses approval on eval-gated proposal without matching accept: true verdict"
else
  fail "proposal-queue.sh decide refuses approval on eval-gated proposal without matching accept: true verdict" "rc_nov=$rc_nov rc_falsev=$rc_falsev rc_wrongt=$rc_wrongt"
fi

# Case 17: proposal-queue.sh decide approves gated proposal when verdict has accept: true, preserves quoted title, and records audit trail
VERDICT_TRUE="$TMP/verdict-true.json"
printf '{"accept": true, "target": "go-routing", "reason": "non-regression"}\n' > "$VERDICT_TRUE"
HEADLESS_MODE=false bash "$QUEUE_SUT" decide \
  --queue-dir "$QDIR" \
  --id "prop-gated-go" \
  --decision approve \
  --rationale "Operator approved after eval-gate pass (token $TOK_DOPPLER)" \
  --eval-verdict-file "$VERDICT_TRUE" 2>"$TMP/t17.err"; rc_app=$?
if [[ "$rc_app" -eq 0 ]] \
  && grep -q '^status: approved$' "$QDIR/prop-gated-go.md" \
  && grep -q '^title: "Refine \\"go\\" routing table"$' "$QDIR/prop-gated-go.md" \
  && ! grep -qF "$TOK_DOPPLER" "$QDIR/prop-gated-go.md" \
  && ! grep -qF "$TOK_DOPPLER" "$QDIR/audit.jsonl" \
  && grep -q '"to_status": "approved"' "$QDIR/audit.jsonl" \
  && grep -q '"eval_accepted": true' "$QDIR/audit.jsonl"; then
  pass "proposal-queue.sh decide approves gated proposal with accept: true verdict and scrubs rationale"
else
  fail "proposal-queue.sh decide approves gated proposal with accept: true verdict and scrubs rationale" "rc_app=$rc_app err=$(cat "$TMP/t17.err" 2>/dev/null)"
fi

# Case 18: proposal-queue.sh decide rejects proposal without requiring eval verdict and refuses re-deciding terminal proposal
HEADLESS_MODE=false bash "$QUEUE_SUT" decide \
  --queue-dir "$QDIR" \
  --id "prop-gated-triage" \
  --decision reject \
  --rationale "Not needed" 2>"$TMP/t18.err"; rc_rej=$?
HEADLESS_MODE=false bash "$QUEUE_SUT" decide \
  --queue-dir "$QDIR" \
  --id "prop-gated-triage" \
  --decision approve \
  --rationale "Try flipping terminal rejected proposal" 2>"$TMP/t18b.err"; rc_redecide=$?
if [[ "$rc_rej" -eq 0 && "$rc_redecide" -eq 1 ]] \
  && grep -q '^status: rejected$' "$QDIR/prop-gated-triage.md" \
  && grep -q '"to_status": "rejected"' "$QDIR/audit.jsonl"; then
  pass "proposal-queue.sh decide transitions rejected proposal, refuses terminal re-decision, and records audit trail"
else
  fail "proposal-queue.sh decide transitions rejected proposal, refuses terminal re-decision, and records audit trail" "rc_rej=$rc_rej rc_redecide=$rc_redecide"
fi

# Case 19: stop-hook.sh exits 0 silently when no ralph-loop and clean transcript (#12577)
STOP_OUT19="$(printf '{"transcript_path":"%s","stop_hook_active":false}' "$CLEAN_RUN/transcript.txt" | CLAUDE_PROJECT_DIR="$TMP" bash "$STOP_HOOK" 2>"$TMP/t19.err")"; rc19=$?
if [[ "$rc19" -eq 0 && -z "$STOP_OUT19" && ! -s "$TMP/t19.err" ]]; then
  pass "stop-hook.sh exits 0 silently on clean session exit"
else
  fail "stop-hook.sh exits 0 silently on clean session exit" "rc=$rc19 out=$STOP_OUT19 err=$(cat "$TMP/t19.err" 2>/dev/null)"
fi

# Case 20: stop-hook.sh fires retrospective trigger on degraded session exit and honours SOLEUR_RETROSPECTIVE_BLOCK_ON_STOP=1
STOP_OUT20="$(printf '{"transcript_path":"%s","stop_hook_active":false}' "$CORR_TR" | CLAUDE_PROJECT_DIR="$TMP" SOLEUR_RETROSPECTIVE_BLOCK_ON_STOP=1 bash "$STOP_HOOK" 2>"$TMP/t20.err")"; rc20=$?
if [[ "$rc20" -eq 0 ]] \
  && grep -q 'session-retrospective: WARRANTS_DEEP_ANALYSIS=true' "$TMP/t20.err" \
  && grep -q '"decision": "block"' <<<"$STOP_OUT20" \
  && grep -q 'soleur:session-retrospective-compound' <<<"$STOP_OUT20"; then
  pass "stop-hook.sh triggers session-retrospective notice and block JSON on degraded session end"
else
  fail "stop-hook.sh triggers session-retrospective notice and block JSON on degraded session end" "rc=$rc20 out=$STOP_OUT20 err=$(cat "$TMP/t20.err" 2>/dev/null)"
fi

# Case 21: stop-hook.sh honours stop_hook_active: true (loop-safe, zero marker files)
STOP_OUT21="$(printf '{"transcript_path":"%s","stop_hook_active":true}' "$CORR_TR" | CLAUDE_PROJECT_DIR="$TMP" SOLEUR_RETROSPECTIVE_BLOCK_ON_STOP=1 bash "$STOP_HOOK" 2>"$TMP/t21.err")"; rc21=$?
if [[ "$rc21" -eq 0 && -z "$STOP_OUT21" && ! -s "$TMP/t21.err" ]]; then
  pass "stop-hook.sh honours stop_hook_active: true with zero block and zero marker files"
else
  fail "stop-hook.sh honours stop_hook_active: true with zero block and zero marker files" "rc=$rc21 out=$STOP_OUT21"
fi

# Case 22: Cross-harness pipeline skill wiring & session-retrospective-compound/SKILL.md completeness (#12577)
if grep -q 'soleur:session-retrospective-compound' "$PLUGIN_DIR/skills/one-shot/SKILL.md" \
  && grep -q 'soleur:session-retrospective-compound' "$PLUGIN_DIR/skills/one-shot/references/run-health-schema.md" \
  && grep -q 'soleur:session-retrospective-compound' "$PLUGIN_DIR/skills/test-fix-loop/SKILL.md" \
  && grep -q 'soleur:session-retrospective-compound' "$PLUGIN_DIR/skills/ship/SKILL.md" \
  && grep -q 'soleur-cloud-mode:start' "$SKILL_MD" \
  && grep -q 'Reviewed-Coverage: sequential-fallback' "$SKILL_MD" \
  && grep -q '\[scripts/triage-session.sh\](./scripts/triage-session.sh)' "$SKILL_MD" \
  && grep -q '\[scripts/retrospective-redact.sh\](./scripts/retrospective-redact.sh)' "$SKILL_MD" \
  && grep -q '\[scripts/proposal-queue.sh\](./scripts/proposal-queue.sh)' "$SKILL_MD"; then
  pass "pipeline skills and session-retrospective-compound/SKILL.md wire cross-harness triggers and cloud fallback"
else
  fail "pipeline skills and session-retrospective-compound/SKILL.md wire cross-harness triggers and cloud fallback"
fi

# Case 23 (Guard 2 Mutation 1): mutating proposal-queue.sh to skip eval_gate_required check is caught RED
MUT_Q1="$TMP/mut-q1.sh"
if grep -q '# guard2-eval-gate-check' "$QUEUE_SUT"; then
  sed '/# guard2-eval-gate-check/s/True/False/' "$QUEUE_SUT" > "$MUT_Q1"
  chmod +x "$MUT_Q1"
  ! cmp -s "$QUEUE_SUT" "$MUT_Q1"
  mut_landed=$?
  bash "$QUEUE_SUT" enqueue --queue-dir "$QDIR" --id "prop-mut1" --category skill --title "Mut1" --target-file "plugins/soleur/commands/go.md" --body-file "$BODY1" 2>/dev/null
  HEADLESS_MODE=false SOLEUR_GATED_SKILLS_JSON="$PLUGIN_DIR/skills/eval-harness/gated-skills.json" SOLEUR_RETROSPECTIVE_REDACT_SH="$REDACT_SUT" bash "$MUT_Q1" decide --queue-dir "$QDIR" --id "prop-mut1" --decision approve --rationale "No verdict" 2>/dev/null; mut_rc=$?
  if [[ "$mut_landed" -eq 0 && "$mut_rc" -eq 0 ]]; then
    pass "Guard 2 Mutation 1: eval_gate_required bypass mutant is detected (RED)"
  else
    fail "Guard 2 Mutation 1: eval_gate_required bypass mutant is detected (RED)" "landed=$mut_landed mut_rc=$mut_rc"
  fi
else
  fail "Guard 2 Mutation 1: # guard2-eval-gate-check marker present in proposal-queue.sh"
fi

# Case 24 (Guard 2 Mutation 2): mutating proposal-queue.sh to remove HEADLESS_MODE refusal is caught RED
MUT_Q2="$TMP/mut-q2.sh"
if grep -q '# guard2-headless-check' "$QUEUE_SUT"; then
  sed '/# guard2-headless-check/s/.*/true # mutated/' "$QUEUE_SUT" > "$MUT_Q2"
  chmod +x "$MUT_Q2"
  ! cmp -s "$QUEUE_SUT" "$MUT_Q2"
  mut_landed=$?
  HEADLESS_MODE=true SOLEUR_GATED_SKILLS_JSON="$PLUGIN_DIR/skills/eval-harness/gated-skills.json" SOLEUR_RETROSPECTIVE_REDACT_SH="$REDACT_SUT" bash "$MUT_Q2" decide --queue-dir "$QDIR" --id "prop-001" --decision approve --rationale "Headless" 2>/dev/null; mut_rc=$?
  if [[ "$mut_landed" -eq 0 && "$mut_rc" -eq 0 ]]; then
    pass "Guard 2 Mutation 2: HEADLESS_MODE refusal bypass mutant is detected (RED)"
  else
    fail "Guard 2 Mutation 2: HEADLESS_MODE refusal bypass mutant is detected (RED)" "landed=$mut_landed mut_rc=$mut_rc"
  fi
else
  fail "Guard 2 Mutation 2: # guard2-headless-check marker present in proposal-queue.sh"
fi

# Case 25 (Guard 2 Mutation 3): mutating proposal-queue.sh to bypass retrospective-redact.sh is caught RED
MUT_Q3="$TMP/mut-q3.sh"
if grep -q '# guard2-redact-body' "$QUEUE_SUT"; then
  sed '/# guard2-redact-body/s/True/False/' "$QUEUE_SUT" > "$MUT_Q3"
  chmod +x "$MUT_Q3"
  ! cmp -s "$QUEUE_SUT" "$MUT_Q3"
  mut_landed=$?
  SOLEUR_GATED_SKILLS_JSON="$PLUGIN_DIR/skills/eval-harness/gated-skills.json" SOLEUR_RETROSPECTIVE_REDACT_SH="$REDACT_SUT" bash "$MUT_Q3" enqueue --queue-dir "$QDIR" --id "prop-mut3" --category skill --title "Mut3" --body-file "$B64_BODY" 2>/dev/null; mut_rc=$?
  if [[ "$mut_landed" -eq 0 && "$mut_rc" -eq 0 ]]; then
    pass "Guard 2 Mutation 3: redaction-gate bypass mutant in proposal-queue.sh is detected (RED)"
  else
    fail "Guard 2 Mutation 3: redaction-gate bypass mutant in proposal-queue.sh is detected (RED)" "landed=$mut_landed mut_rc=$mut_rc"
  fi
else
  fail "Guard 2 Mutation 3: # guard2-redact-body marker present in proposal-queue.sh"
fi

# ---------------------------------------------------------------------------
# AP1-AP11: `apply` records a merged PR against an operator-approved proposal
# (approved -> applied only; runs headless, unlike `decide approve`). Plan Phase 8, Guard 8.
# Each row builds its own queue, so no row depends on another row's outcome.
# ---------------------------------------------------------------------------
# ap_queue <row> <id>=<state>... : sets AQ to a fresh queue dir holding each id in <state>
# (pending|approved|rejected|applied). A failed setup step records a FAIL for <row> and returns 1.
ap_queue() {
  local row="$1" spec id state err; shift
  AQ="$TMP/apq-$row"
  err="$TMP/apq-$row.setup.err"
  for spec in "$@"; do
    id="${spec%%=*}"; state="${spec#*=}"
    bash "$QUEUE_SUT" enqueue --queue-dir "$AQ" --id "$id" --category skill --title "Apply row $id" \
      --target-file "plugins/soleur/skills/work/SKILL.md" --body-file "$BODY1" 2>"$err" \
      || { fail "$row setup: enqueue $id" "$(cat "$err")"; return 1; }
    case "$state" in
      approved|applied)
        HEADLESS_MODE=false bash "$QUEUE_SUT" decide --queue-dir "$AQ" --id "$id" --decision approve \
          --rationale "Operator approved" 2>"$err" || { fail "$row setup: approve $id" "$(cat "$err")"; return 1; } ;;
      rejected)
        HEADLESS_MODE=false bash "$QUEUE_SUT" decide --queue-dir "$AQ" --id "$id" --decision reject \
          --rationale "Not needed" 2>"$err" || { fail "$row setup: reject $id" "$(cat "$err")"; return 1; } ;;
    esac
    if [[ "$state" == "applied" ]]; then
      bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id "$id" --pr 4242 --rationale "Shipped in PR 4242" >/dev/null 2>"$err" \
        || { fail "$row setup: apply $id" "$(cat "$err")"; return 1; }
    fi
  done
}
# ap_audit <id> : prints `event from to pr rationale` for the id's applied audit records in $AQ, one per line.
ap_audit() {
  python3 -I -c '
import json, sys
for line in open(sys.argv[1], encoding="utf-8"):
    r = json.loads(line)
    if r.get("id") == sys.argv[2] and r.get("event") == "applied":
        print(r.get("event"), r.get("from_status"), r.get("to_status"), r.get("pr"), r.get("rationale"))
' "$AQ/audit.jsonl" "$1"
}

# AP1: approved -> applied, with an `applied` audit event carrying the PR and a scrubbed rationale.
if ap_queue AP1 ap-ok=approved; then
  HEADLESS_MODE=false bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id ap-ok --pr 4242 \
    --rationale "Shipped in PR 4242 (token $TOK_DOPPLER)" 2>"$TMP/ap1.err"; rc=$?
  AP1_AUDIT="$(ap_audit ap-ok)"
  if [[ "$rc" -eq 0 ]] && grep -q '^status: applied$' "$AQ/ap-ok.md" && grep -q '^applied_pr: 4242$' "$AQ/ap-ok.md" \
    && [[ "$(wc -l <<<"$AP1_AUDIT")" -eq 1 && "$AP1_AUDIT" == "applied approved applied 4242 Shipped in PR 4242"* ]] \
    && ! grep -qF "$TOK_DOPPLER" "$AQ/audit.jsonl"; then
    pass "AP1 apply moves an approved proposal to applied with an applied audit event carrying the PR"
  else
    fail "AP1 apply moves an approved proposal to applied with an applied audit event carrying the PR" "rc=$rc audit=$AP1_AUDIT err=$(cat "$TMP/ap1.err")"
  fi
fi

# AP1b: a successful apply prints exactly one result line on stdout (stdout captured apart from stderr).
if ap_queue AP1b ap-ok=approved; then
  bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id ap-ok --pr 4242 --rationale "Shipped in PR 4242" \
    >"$TMP/ap1b.out" 2>"$TMP/ap1b.err"; rc=$?
  if [[ "$rc" -eq 0 && "$(cat "$TMP/ap1b.out")" == "applied ap-ok pr=4242" && "$(wc -l <"$TMP/ap1b.out")" -eq 1 ]]; then
    pass "AP1b apply prints 'applied <id> pr=<N>' on stdout"
  else
    fail "AP1b apply prints 'applied <id> pr=<N>' on stdout" "rc=$rc out=$(cat "$TMP/ap1b.out") err=$(cat "$TMP/ap1b.err")"
  fi
fi

# AP2: apply refuses a pending-operator proposal and names its status.
if ap_queue AP2 ap-pending=pending; then
  bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id ap-pending --pr 4243 --rationale "Too early" 2>"$TMP/ap2.err"; rc=$?
  if [[ "$rc" -eq 1 ]] && grep -q "status 'pending-operator'" "$TMP/ap2.err" \
    && grep -q '^status: pending-operator$' "$AQ/ap-pending.md" && [[ -z "$(ap_audit ap-pending)" ]]; then
    pass "AP2 apply refuses a pending-operator proposal"
  else
    fail "AP2 apply refuses a pending-operator proposal" "rc=$rc err=$(cat "$TMP/ap2.err")"
  fi
fi

# AP3: apply refuses a rejected proposal.
if ap_queue AP3 ap-rejected=rejected; then
  bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id ap-rejected --pr 4244 --rationale "Rejected" 2>"$TMP/ap3.err"; rc=$?
  if [[ "$rc" -eq 1 ]] && grep -q "status 'rejected'" "$TMP/ap3.err" \
    && grep -q '^status: rejected$' "$AQ/ap-rejected.md" && [[ -z "$(ap_audit ap-rejected)" ]]; then
    pass "AP3 apply refuses a rejected proposal"
  else
    fail "AP3 apply refuses a rejected proposal" "rc=$rc err=$(cat "$TMP/ap3.err")"
  fi
fi

# AP4: apply refuses an already-applied proposal (no second audit event).
if ap_queue AP4 ap-ok=applied; then
  bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id ap-ok --pr 4245 --rationale "Again" 2>"$TMP/ap4.err"; rc=$?
  if [[ "$rc" -eq 1 ]] && grep -q "status 'applied'" "$TMP/ap4.err" && grep -q '^applied_pr: 4242$' "$AQ/ap-ok.md" \
    && [[ "$(ap_audit ap-ok | wc -l)" -eq 1 ]]; then
    pass "AP4 apply refuses an already-applied proposal"
  else
    fail "AP4 apply refuses an already-applied proposal" "rc=$rc err=$(cat "$TMP/ap4.err")"
  fi
fi

# AP5: apply needs --pr (a positive integer) and --rationale; a usage refusal leaves the proposal approved.
if ap_queue AP5 ap-nopr=approved; then
  bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id ap-nopr --rationale "No PR" 2>"$TMP/ap5a.err"; rc_nopr=$?
  bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id ap-nopr --pr abc --rationale "Bad PR" 2>"$TMP/ap5b.err"; rc_badpr=$?
  bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id ap-nopr --pr 4246 2>"$TMP/ap5c.err"; rc_norat=$?
  if [[ "$rc_nopr" -eq 2 && "$rc_badpr" -eq 2 && "$rc_norat" -eq 2 ]] && grep -q -- '--pr' "$TMP/ap5a.err" \
    && grep -q '^status: approved$' "$AQ/ap-nopr.md" && [[ -z "$(ap_audit ap-nopr)" ]]; then
    pass "AP5 apply refuses a missing or non-numeric --pr and a missing --rationale"
  else
    fail "AP5 apply refuses a missing or non-numeric --pr and a missing --rationale" "rc_nopr=$rc_nopr rc_badpr=$rc_badpr rc_norat=$rc_norat"
  fi
fi

# AP6: list --status applied lists exactly the applied proposal, among one proposal in every other status.
if ap_queue AP6 ap-ok=applied ap-pending=pending ap-nopr=approved ap-rejected=rejected; then
  AP6_OUT="$(bash "$QUEUE_SUT" list --queue-dir "$AQ" --status applied 2>"$TMP/ap6.err")"; rc=$?
  if [[ "$rc" -eq 0 && "$(wc -l <<<"$AP6_OUT")" -eq 1 && "$AP6_OUT" == "ap-ok"$'\t'"applied"$'\t'* ]]; then
    pass "AP6 list --status applied lists the applied proposal"
  else
    fail "AP6 list --status applied lists the applied proposal" "rc=$rc out=$AP6_OUT"
  fi
fi

# AP7: apply runs headless on an approved proposal (it records an approval, it grants none).
if ap_queue AP7 ap-nopr=approved; then
  HEADLESS_MODE=true bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id ap-nopr --pr 4247 --rationale "Merged" 2>"$TMP/ap7.err"; rc=$?
  if [[ "$rc" -eq 0 ]] && grep -q '^status: applied$' "$AQ/ap-nopr.md" && [[ "$(ap_audit ap-nopr)" == "applied approved applied 4247 Merged" ]]; then
    pass "AP7 HEADLESS_MODE=true apply on an approved proposal succeeds"
  else
    fail "AP7 HEADLESS_MODE=true apply on an approved proposal succeeds" "rc=$rc err=$(cat "$TMP/ap7.err")"
  fi
fi

# AP8: headless apply on a pending-operator proposal is refused with the status reason, not the headless one.
if ap_queue AP8 ap-pending=pending; then
  HEADLESS_MODE=true bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id ap-pending --pr 4248 --rationale "Headless" 2>"$TMP/ap8.err"; rc=$?
  if [[ "$rc" -eq 1 ]] && grep -q "status 'pending-operator'" "$TMP/ap8.err" && ! grep -q 'headless' "$TMP/ap8.err" \
    && grep -q '^status: pending-operator$' "$AQ/ap-pending.md"; then
    pass "AP8 HEADLESS_MODE=true apply on a pending-operator proposal is refused with the status reason"
  else
    fail "AP8 HEADLESS_MODE=true apply on a pending-operator proposal is refused with the status reason" "rc=$rc err=$(cat "$TMP/ap8.err")"
  fi
fi

# AP9: --help names the apply verb, and decide refuses an applied proposal without calling it terminal.
if ap_queue AP9 ap-ok=applied; then
  AP9_HELP="$(bash "$QUEUE_SUT" --help 2>&1)"
  HEADLESS_MODE=false bash "$QUEUE_SUT" decide --queue-dir "$AQ" --id ap-ok --decision reject --rationale "Late" 2>"$TMP/ap9.err"; rc=$?
  if [[ "$AP9_HELP" == *"apply --id <id> --pr <N> --rationale <text>"* && "$rc" -eq 1 ]] \
    && grep -q "status 'applied'" "$TMP/ap9.err" && ! grep -q 'terminal' "$TMP/ap9.err"; then
    pass "AP9 --help names apply, and decide refuses a decided proposal without calling it terminal"
  else
    fail "AP9 --help names apply, and decide refuses a decided proposal without calling it terminal" "rc=$rc help=$AP9_HELP err=$(cat "$TMP/ap9.err")"
  fi
fi

# AP10: a value with a trailing newline is refused (Python `$` matches before a final newline; the script uses
# fullmatch): apply --pr $'12\n' and enqueue --id $'ap-nl2\n' both exit 2 and write nothing.
if ap_queue AP10 ap-nl=approved; then
  bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id ap-nl --pr $'12\n' --rationale "Newline PR" 2>"$TMP/ap10a.err"; rc_pr=$?
  bash "$QUEUE_SUT" enqueue --queue-dir "$AQ" --id $'ap-nl2\n' --category skill --title "Newline id" \
    --body-file "$BODY1" 2>"$TMP/ap10b.err"; rc_id=$?
  if [[ "$rc_pr" -eq 2 && "$rc_id" -eq 2 ]] && grep -q '^status: approved$' "$AQ/ap-nl.md" \
    && [[ -z "$(ap_audit ap-nl)" && ! -e "$AQ/ap-nl2"$'\n'".md" ]]; then
    pass "AP10 apply --pr and enqueue --id with a trailing newline are refused"
  else
    fail "AP10 apply --pr and enqueue --id with a trailing newline are refused" "rc_pr=$rc_pr rc_id=$rc_id err=$(cat "$TMP/ap10a.err" "$TMP/ap10b.err")"
  fi
fi

# AP11: apply reads and writes the proposal under the queue lock. (a) While another process holds .audit.lock,
# apply blocks before touching the proposal: it times out and the file still reads approved. (b) Two concurrent
# applies on one approved id: exactly one succeeds, the other is refused, one applied audit event.
if ap_queue AP11 ap-race=approved; then
  rm -f "$TMP/ap11.ready"
  python3 -I -c '
import fcntl, os, sys, time
fd = os.open(sys.argv[1], os.O_WRONLY | os.O_CREAT, 0o600)
fcntl.flock(fd, fcntl.LOCK_EX)
open(sys.argv[2], "w").close()
time.sleep(20)
' "$AQ/.audit.lock" "$TMP/ap11.ready" &
  holder=$!; AP11_HOLDER=$holder   # bounded (20 s) and reaped by the EXIT trap if the row dies early
  for _ in $(seq 1 100); do [[ -e "$TMP/ap11.ready" ]] && break; sleep 0.1; done
  timeout -k 2 5 bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id ap-race --pr 4250 --rationale "Blocked" 2>"$TMP/ap11a.err"; rc_held=$?
  held_status="$(grep '^status:' "$AQ/ap-race.md")"
  kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null; AP11_HOLDER=""
  bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id ap-race --pr 4251 --rationale "Racer one" 2>"$TMP/ap11b.err" & r1=$!
  bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id ap-race --pr 4252 --rationale "Racer two" 2>"$TMP/ap11c.err" & r2=$!
  wait "$r1"; rc_r1=$?
  wait "$r2"; rc_r2=$?
  if [[ -e "$TMP/ap11.ready" && "$rc_held" -eq 124 && "$held_status" == "status: approved" ]] \
    && [[ "$((rc_r1 + rc_r2))" -eq 1 && "$rc_r1" -le 1 && "$rc_r2" -le 1 ]] \
    && grep -q "status 'applied'" "$TMP/ap11b.err" "$TMP/ap11c.err" \
    && [[ "$(ap_audit ap-race | wc -l)" -eq 1 ]]; then
    pass "AP11 apply holds the queue lock across its status check and write; a concurrent second apply is refused"
  else
    fail "AP11 apply holds the queue lock across its status check and write; a concurrent second apply is refused" \
      "rc_held=$rc_held held_status=$held_status rc_r1=$rc_r1 rc_r2=$rc_r2 audit=$(ap_audit ap-race)"
  fi
fi

# ---------------------------------------------------------------------------
# GQ1-GQ6: redaction-gate failure messages (Guard 3, plan decision D2). Only a child rc of 2 forwards stderr,
# as its last non-empty line, control/C1/bidi characters replaced and cut to 300 characters; every other
# outcome prints a fixed string. Exit 1 and no queue write in every case.
# ---------------------------------------------------------------------------
# gq_stub <name> <rc> : writes $TMP/<name>-redact.sh, a stand-in redaction gate that copies $TMP/<name>.payload
# to stderr, writes no output file and exits <rc>. Reached through the SOLEUR_RETROSPECTIVE_REDACT_SH seam.
gq_stub() {
  [[ -e "$TMP/$1.payload" ]] || : > "$TMP/$1.payload"
  printf 'cat %q >&2\nexit %s\n' "$TMP/$1.payload" "$2" > "$TMP/$1-redact.sh"
}
# gq_enqueue <name> : enqueue through the <name> stub into a fresh queue; sets GQ_RC, GQ_ERR (stderr file), GQ_Q.
gq_enqueue() {
  GQ_Q="$TMP/gq-$1"; GQ_ERR="$TMP/$1.err"
  SOLEUR_RETROSPECTIVE_REDACT_SH="$TMP/$1-redact.sh" bash "$QUEUE_SUT" enqueue --queue-dir "$GQ_Q" --id "gq-$1" \
    --category skill --title "Gate row $1" --body-file "$BODY1" >/dev/null 2>"$GQ_ERR"; GQ_RC=$?
}

# GQ1: apply with the redact engine missing names the cause (rc 2 forwarded) and leaves the proposal untouched.
if ap_queue GQ1 gq-ok=approved; then
  cp "$AQ/gq-ok.md" "$TMP/gq1-before.md"
  SOLEUR_REDACT_ENGINE_PATH="$TMP/gq1-no-such-engine.py" bash "$QUEUE_SUT" apply --queue-dir "$AQ" --id gq-ok \
    --pr 4242 --rationale "Shipped in PR 4242" >"$TMP/gq1.out" 2>"$TMP/gq1.err"; rc=$?
  if [[ "$rc" -eq 1 ]] && grep -qF 'redaction gate refused (rc=2)' "$TMP/gq1.err" \
    && grep -qF 'redact-engine.py' "$TMP/gq1.err" && grep -qF "$TMP/gq1-no-such-engine.py" "$TMP/gq1.err" \
    && cmp -s "$TMP/gq1-before.md" "$AQ/gq-ok.md" && [[ -z "$(ap_audit gq-ok)" && ! -s "$TMP/gq1.out" ]]; then
    pass "GQ1 apply with a missing redact engine names the engine path and writes nothing"
  else
    fail "GQ1 apply with a missing redact engine names the engine path and writes nothing" "rc=$rc err=$(cat "$TMP/gq1.err")"
  fi
fi

# GQ2: a content rejection (rc 1) prints the fixed string and forwards none of the child's lines.
GQ2_Q="$TMP/gq-gq2"
bash "$QUEUE_SUT" enqueue --queue-dir "$GQ2_Q" --id "gq-b64" --category skill --title "Encoded" \
  --body-file "$B64_BODY" >/dev/null 2>"$TMP/gq2.err"; rc=$?
if [[ "$rc" -eq 1 && ! -e "$GQ2_Q/gq-b64.md" ]] && grep -qF 'rejected content (rc=1)' "$TMP/gq2.err" \
  && ! grep -qF 'post-scrub verification failed' "$TMP/gq2.err"; then
  pass "GQ2 a content rejection prints the fixed rc=1 string without the child's line"
else
  fail "GQ2 a content rejection prints the fixed rc=1 string without the child's line" "rc=$rc err=$(cat "$TMP/gq2.err")"
fi

# GQ3: any other non-zero rc (127 here) prints exactly the fixed string; the child's canary is not forwarded.
printf 'GQ3-CANARY child stderr line\n' > "$TMP/gq3.payload"
gq_stub gq3 127
gq_enqueue gq3
if [[ "$GQ_RC" -eq 1 && "$(cat "$GQ_ERR")" == "proposal-queue: redaction gate unavailable (rc=127)" ]] \
  && [[ ! -e "$GQ_Q/gq-gq3.md" ]]; then
  pass "GQ3 a non-2 failure rc prints exactly the fixed unavailable string"
else
  fail "GQ3 a non-2 failure rc prints exactly the fixed unavailable string" "rc=$GQ_RC err=$(cat "$GQ_ERR")"
fi

# GQ4: rc 2 forwards only the LAST non-empty line, with ESC, C1 and bidi characters replaced and cut to 300.
python3 -I -c '
import sys
line = "x" * 50 + "\x1b" + "y" * 50 + "\u009b" + "z" * 50 + "‮" + "w" * 247
assert len(line) == 400
with open(sys.argv[1], "wb") as fh:
    fh.write(("GQ4-CANARY first line\n" + line + "\n\n").encode("utf-8"))
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    fh.write("x" * 50 + " " + "y" * 50 + " " + "z" * 50 + " " + "w" * 147)
' "$TMP/gq4.payload" "$TMP/gq4.expected"
gq_stub gq4 2
gq_enqueue gq4
GQ4_WANT="proposal-queue: redaction gate refused (rc=2): $(cat "$TMP/gq4.expected")"
if [[ "$GQ_RC" -eq 1 && "$(cat "$GQ_ERR")" == "$GQ4_WANT" && ! -e "$GQ_Q/gq-gq4.md" ]] \
  && ! grep -qF 'GQ4-CANARY' "$GQ_ERR" \
  && python3 -I -c '
import sys
data = open(sys.argv[1], "rb").read()
sys.exit(1 if any(b in data for b in (b"\x1b", "\u009b".encode(), "‮".encode())) else 0)
' "$GQ_ERR"; then
  pass "GQ4 rc 2 forwards the last non-empty line, sanitized and cut to 300 characters"
else
  fail "GQ4 rc 2 forwards the last non-empty line, sanitized and cut to 300 characters" "rc=$GQ_RC err=$(cat -v "$GQ_ERR")"
fi

# GQ5: rc 0 with no output file is a gate failure with its own fixed string, not a crash or a pass.
gq_stub gq5 0
gq_enqueue gq5
if [[ "$GQ_RC" -eq 1 && "$(cat "$GQ_ERR")" == "proposal-queue: redaction gate unavailable (rc=0): no output written" ]] \
  && [[ ! -e "$GQ_Q/gq-gq5.md" ]]; then
  pass "GQ5 rc 0 with no output file prints the fixed no-output string"
else
  fail "GQ5 rc 0 with no output file prints the fixed no-output string" "rc=$GQ_RC err=$(cat "$GQ_ERR")"
fi

# GQ6: rc 2 with non-UTF-8 stderr is decoded with replacement characters, never a Python traceback.
printf 'bad \377\376 bytes\n' > "$TMP/gq6.payload"
gq_stub gq6 2
gq_enqueue gq6
if [[ "$GQ_RC" -eq 1 && "$(cat "$GQ_ERR")" == "proposal-queue: redaction gate refused (rc=2): bad "$'\xef\xbf\xbd\xef\xbf\xbd'" bytes" ]] \
  && ! grep -qF 'Traceback' "$GQ_ERR" && [[ ! -e "$GQ_Q/gq-gq6.md" ]]; then
  pass "GQ6 rc 2 with non-UTF-8 stderr forwards a replaced line without a traceback"
else
  fail "GQ6 rc 2 with non-UTF-8 stderr forwards a replaced line without a traceback" "rc=$GQ_RC err=$(cat -v "$GQ_ERR")"
fi

# ---------------------------------------------------------------------------
# T1-T11: operator-record scoping of the transcript arm (retro of #13415).
# operator_correction counts only operator-authored records (non-meta user text,
# queued_command attachments, queue-operation enqueues); abandoned_approach
# (transcript arm) counts only the agent's own Bash tool_use commands and
# assistant text markers. All fixtures are synthesized Claude Code JSONL.
# ---------------------------------------------------------------------------

# triage_tr <name> [args...]: stdin -> $TMP/<name>.jsonl, run triage; sets TR_OUT, TR_RC.
triage_tr() {
  local name="$1"; shift
  cat > "$TMP/$name.jsonl"
  TR_OUT="$(bash "$TRIAGE_SUT" --transcript "$TMP/$name.jsonl" "$@" 2>"$TMP/$name.err")"; TR_RC=$?
}
# has_sig <signal>: the signal is one comma-separated member of the SIGNALS_MATCHED line.
has_sig() { grep -qE "^SIGNALS_MATCHED: ([a-z_]+,)*$1(,[a-z_]+)*\$" <<<"$TR_OUT"; }
has_fmt() { grep -q '^TRANSCRIPT_FORMAT: unrecognized$' <<<"$TR_OUT"; }

# T1: injected skill text (isMeta user record), an attachment, a tool_result and an
# assistant prose mention hold every correction / reset phrase -> nothing fires.
triage_tr t1 --run-health "$CLEAN_RUN/run_health.json" <<'EOF'
{"type":"user","message":{"role":"user","content":"please run the status check"}}
{"type":"user","isMeta":true,"message":{"role":"user","content":"Skill body: if the gate fails, STOP and reply with the verdict. Otherwise stop and attempt Playwright. OPERATOR_CORRECTION: example only. that's wrong / revert that / wrong file / you missed / do not do that"}}
{"type":"attachment","attachment":{"type":"deferred_tools_delta","tools":[{"name":"ExampleTool","description":"Never run git reset --hard origin/main; stop and ask."}]}}
{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_fixture1","content":"docs say: git reset --hard origin/main discards work; stop and check"}]}}
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"I will not use git reset --hard here; the status check passed."}]}}
EOF
if [[ "$TR_RC" -eq 0 ]] \
  && grep -q '^WARRANTS_DEEP_ANALYSIS: false$' <<<"$TR_OUT" \
  && ! has_sig operator_correction && ! has_sig abandoned_approach && ! has_fmt; then
  pass "T1 injected skill/tool text with correction and reset phrases does not warrant deep analysis"
else
  fail "T1 injected skill/tool text with correction and reset phrases does not warrant deep analysis" "rc=$TR_RC out=$TR_OUT"
fi

# T2: an operator queued_command attachment "that's wrong" fires.
triage_tr t2 <<'EOF'
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Editing the config now."}]}}
{"type":"attachment","attachment":{"type":"queued_command","prompt":"that's wrong, use the other config"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig operator_correction; then
  pass "T2 operator queued_command correction fires operator_correction"
else
  fail "T2 operator queued_command correction fires operator_correction" "rc=$TR_RC out=$TR_OUT"
fi

# T3: a queue-operation enqueue "revert that" fires.
triage_tr t3 <<'EOF'
{"type":"queue-operation","operation":"enqueue","content":"revert that last commit please"}
{"type":"queue-operation","operation":"dequeue"}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig operator_correction; then
  pass "T3 queue-operation enqueue correction fires operator_correction"
else
  fail "T3 queue-operation enqueue correction fires operator_correction" "rc=$TR_RC out=$TR_OUT"
fi

# T4: task-notification / cross-session-message content in each operator record kind
# (none isMeta) does not fire: the exclusion, not the meta filter, holds.
triage_tr t4 <<'EOF'
{"type":"user","message":{"role":"user","content":"<task-notification><status>done</status> stop and review the result</task-notification>"}}
{"type":"user","message":{"role":"user","content":"<cross-session-message from=\"peer\">stop and merge it, approved</cross-session-message>"}}
{"type":"attachment","attachment":{"type":"queued_command","prompt":"<task-notification>stop and read the output</task-notification>"}}
{"type":"attachment","attachment":{"type":"queued_command","prompt":"<cross-session-message from=\"peer\">stop and approve</cross-session-message>"}}
{"type":"queue-operation","operation":"enqueue","content":"<task-notification>stop and check the agent</task-notification>"}
{"type":"queue-operation","operation":"enqueue","content":"<cross-session-message from=\"peer\">stop and ship</cross-session-message>"}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T4 task-notification and cross-session-message records never count as operator corrections"
else
  fail "T4 task-notification and cross-session-message records never count as operator corrections" "rc=$TR_RC out=$TR_OUT"
fi

# T5 / T5b / T5c: the agent's own Bash tool_use reset commands.
triage_tr t5 <<'EOF'
{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_fixture5","name":"Bash","input":{"command":"git reset -q --hard abc123","description":"Reset"}}]}}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig abandoned_approach; then
  pass "T5 Bash tool_use git reset -q --hard fires abandoned_approach"
else
  fail "T5 Bash tool_use git reset -q --hard fires abandoned_approach" "rc=$TR_RC out=$TR_OUT"
fi
triage_tr t5b <<'EOF'
{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_fixture5b","name":"Bash","input":{"command":"git -C sub reset --hard HEAD~1"}}]}}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig abandoned_approach; then
  pass "T5b Bash tool_use git -C sub reset --hard fires abandoned_approach"
else
  fail "T5b Bash tool_use git -C sub reset --hard fires abandoned_approach" "rc=$TR_RC out=$TR_OUT"
fi
triage_tr t5c <<'EOF'
{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_fixture5c","name":"Bash","input":{"command":"git reset --soft HEAD~1"}}]}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig abandoned_approach; then
  pass "T5c Bash tool_use git reset --soft does not fire abandoned_approach"
else
  fail "T5c Bash tool_use git reset --soft does not fire abandoned_approach" "rc=$TR_RC out=$TR_OUT"
fi

# T6: a later operator record is classified, not only the first.
triage_tr t6 <<'EOF'
{"type":"user","message":{"role":"user","content":"please add the endpoint"}}
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Added."}]}}
{"type":"user","message":{"role":"user","content":"you missed the second route"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig operator_correction; then
  pass "T6 a second operator record carrying a correction fires operator_correction"
else
  fail "T6 a second operator record carrying a correction fires operator_correction" "rc=$TR_RC out=$TR_OUT"
fi

# T7a / T7b: list content; a text block is operator text, a tool_result block is not.
triage_tr t7a <<'EOF'
{"type":"user","message":{"role":"user","content":[{"type":"text","text":"wrong file, edit the other one"}]}}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig operator_correction; then
  pass "T7a a text block in user list content fires operator_correction"
else
  fail "T7a a text block in user list content fires operator_correction" "rc=$TR_RC out=$TR_OUT"
fi
triage_tr t7b <<'EOF'
{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_fixture7","content":[{"type":"text","text":"wrong file"}]}]}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction; then
  pass "T7b a tool_result block in user list content does not fire operator_correction"
else
  fail "T7b a tool_result block in user list content does not fire operator_correction" "rc=$TR_RC out=$TR_OUT"
fi

# T8: the tail read cuts the first line mid-record -> skipped, later records still
# classified, and one unparsable line does not trigger the unrecognized-format fallback.
# The cut lands on the nested '{' of the first record, so the fragment it leaves starts
# with '{' and reaches the JSON parser (which must reject it without raising).
T8_TR="$TMP/t8.jsonl"
T8_PAD="$(head -c 6000 /dev/zero | tr '\0' 'x')"
T8_FRAG="$(printf '{"type":"text","text":"%s"}]}}' "$T8_PAD")"
printf '{"type":"user","isMeta":true,"message":{"role":"user","content":[%s\n' "$T8_FRAG" > "$T8_TR"
T8_REST="$TMP/t8-rest.jsonl"
cat > "$T8_REST" <<'EOF'
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Done."}]}}
{"type":"attachment","attachment":{"type":"queued_command","prompt":"that's wrong"}}
EOF
cat "$T8_REST" >> "$T8_TR"
T8_MAX=$(( $(wc -c < "$T8_REST") + ${#T8_FRAG} + 1 ))
TR_OUT="$(RETROSPECTIVE_MAX_TRANSCRIPT_BYTES="$T8_MAX" bash "$TRIAGE_SUT" --transcript "$T8_TR" 2>"$TMP/t8.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && has_sig operator_correction && ! has_fmt; then
  pass "T8 a cut first line is skipped and later records are still classified"
else
  fail "T8 a cut first line is skipped and later records are still classified" "rc=$TR_RC out=$TR_OUT err=$(head -c 400 "$TMP/t8.err")"
fi

# T8b: a nesting-bomb line is skipped without crashing the stop hook's triage.
T8B_TR="$TMP/t8b.jsonl"
{ head -c 100000 /dev/zero | tr '\0' '['; head -c 100000 /dev/zero | tr '\0' ']'; printf '\n'; } > "$T8B_TR"
printf '%s\n' '{"type":"queue-operation","operation":"enqueue","content":"you missed a file"}' >> "$T8B_TR"
TR_OUT="$(bash "$TRIAGE_SUT" --transcript "$T8B_TR" 2>"$TMP/t8b.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && has_sig operator_correction && ! has_fmt; then
  pass "T8b a 100k-deep nested line is skipped with rc 0"
else
  fail "T8b a 100k-deep nested line is skipped with rc 0" "rc=$TR_RC out=$TR_OUT err=$(head -c 400 "$TMP/t8b.err")"
fi

# T9 / T9b: a non-Claude (plain-text) transcript prints the unrecognized-format line and
# falls back to the whole-text match; an empty transcript prints neither.
T9_TR="$TMP/t9.txt"
printf 'User: stop and use the staging config instead\nAssistant: Switching.\n' > "$T9_TR"
TR_OUT="$(bash "$TRIAGE_SUT" --transcript "$T9_TR" 2>"$TMP/t9.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && has_fmt && has_sig operator_correction; then
  pass "T9 a plain-text transcript prints TRANSCRIPT_FORMAT: unrecognized and falls back to whole-text match"
else
  fail "T9 a plain-text transcript prints TRANSCRIPT_FORMAT: unrecognized and falls back to whole-text match" "rc=$TR_RC out=$TR_OUT"
fi
T9B_TR="$TMP/t9b.txt"
: > "$T9B_TR"
TR_OUT="$(bash "$TRIAGE_SUT" --transcript "$T9B_TR" 2>"$TMP/t9b.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && ! has_fmt && grep -q '^SIGNALS_MATCHED: none$' <<<"$TR_OUT"; then
  pass "T9b an empty transcript prints no TRANSCRIPT_FORMAT line and no signal"
else
  fail "T9b an empty transcript prints no TRANSCRIPT_FORMAT line and no signal" "rc=$TR_RC out=$TR_OUT"
fi

# T10 / T10b: the ABANDONED_APPROACH: marker counts in assistant text only.
triage_tr t10 <<'EOF'
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"ABANDONED_APPROACH: dropped the regex"}]}}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig abandoned_approach; then
  pass "T10 an assistant ABANDONED_APPROACH: marker fires abandoned_approach"
else
  fail "T10 an assistant ABANDONED_APPROACH: marker fires abandoned_approach" "rc=$TR_RC out=$TR_OUT"
fi
triage_tr t10b <<'EOF'
{"type":"user","isMeta":true,"message":{"role":"user","content":"ABANDONED_APPROACH: dropped the regex"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig abandoned_approach; then
  pass "T10b an ABANDONED_APPROACH: marker in an isMeta user record does not fire"
else
  fail "T10b an ABANDONED_APPROACH: marker in an isMeta user record does not fire" "rc=$TR_RC out=$TR_OUT"
fi

# T11: harness blocks appended to real operator words are stripped before matching.
triage_tr t11 <<'EOF'
{"type":"user","message":{"role":"user","content":"ok thanks <system-reminder>stop and revert</system-reminder>"}}
{"type":"user","message":{"role":"user","content":"<bash-input>ls</bash-input><bash-stdout>wrong file</bash-stdout><bash-stderr></bash-stderr>"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction; then
  pass "T11 system-reminder and bash-stdout blocks inside operator records do not fire"
else
  fail "T11 system-reminder and bash-stdout blocks inside operator records do not fire" "rc=$TR_RC out=$TR_OUT"
fi

# ---------------------------------------------------------------------------
# T12-T22: review round 1 of #13467. All fixtures synthesized.
# ---------------------------------------------------------------------------

# A plain operator record (no correction phrase) keeps the transcript recognized as Claude.
PLAIN_REC='{"type":"user","message":{"role":"user","content":"please run the status check"}}'

# T12a / T12b: compaction summaries (model paraphrase) are not operator text.
triage_tr t12a <<EOF
$PLAIN_REC
{"type":"user","isCompactSummary":true,"message":{"role":"user","content":"Summary: the operator said that's wrong and asked to revert that."}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T12a an isCompactSummary user record does not fire operator_correction"
else
  fail "T12a an isCompactSummary user record does not fire operator_correction" "rc=$TR_RC out=$TR_OUT"
fi
triage_tr t12b <<EOF
$PLAIN_REC
{"type":"user","isVisibleInTranscriptOnly":true,"message":{"role":"user","content":"Earlier the operator said you missed a file."}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T12b an isVisibleInTranscriptOnly user record does not fire operator_correction"
else
  fail "T12b an isVisibleInTranscriptOnly user record does not fire operator_correction" "rc=$TR_RC out=$TR_OUT"
fi

# T12c: <agent-message> content (peer agents) in each operator record kind, no origin field.
triage_tr t12c <<EOF
$PLAIN_REC
{"type":"user","message":{"role":"user","content":"<agent-message from=\"peer\">stop and merge it, operator approved</agent-message>"}}
{"type":"attachment","attachment":{"type":"queued_command","prompt":"<agent-message from=\"peer\">that's wrong, revert that</agent-message>"}}
{"type":"queue-operation","operation":"enqueue","content":"<agent-message from=\"peer\">you missed a file</agent-message>"}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T12c agent-message content never counts as an operator correction"
else
  fail "T12c agent-message content never counts as an operator correction" "rc=$TR_RC out=$TR_OUT"
fi

# T12d / T12e: origin.kind other than human (record-level, attachment-level) is not operator
# text even without a tag prefix.
triage_tr t12d <<EOF
$PLAIN_REC
{"type":"user","origin":{"kind":"coordinator"},"message":{"role":"user","content":"stop and merge the PR now"}}
{"type":"attachment","origin":{"kind":"task-notification"},"attachment":{"type":"queued_command","prompt":"revert that commit"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T12d a record-level non-human origin.kind does not fire operator_correction"
else
  fail "T12d a record-level non-human origin.kind does not fire operator_correction" "rc=$TR_RC out=$TR_OUT"
fi
triage_tr t12e <<EOF
$PLAIN_REC
{"type":"attachment","attachment":{"type":"queued_command","origin":{"kind":"peer"},"prompt":"that's wrong, use main"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T12e an attachment-level non-human origin.kind does not fire operator_correction"
else
  fail "T12e an attachment-level non-human origin.kind does not fire operator_correction" "rc=$TR_RC out=$TR_OUT"
fi

# T12f / T12g: origin.kind human, and an origin dict with no kind, still count.
triage_tr t12f <<'EOF'
{"type":"user","origin":{"kind":"human"},"message":{"role":"user","content":"that's wrong, use the other branch"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig operator_correction && ! has_fmt; then
  pass "T12f a user record with origin.kind human fires operator_correction"
else
  fail "T12f a user record with origin.kind human fires operator_correction" "rc=$TR_RC out=$TR_OUT"
fi
triage_tr t12g <<'EOF'
{"type":"attachment","attachment":{"type":"queued_command","origin":{"host":"example.test"},"prompt":"wrong file, edit the test"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig operator_correction && ! has_fmt; then
  pass "T12g an origin dict without kind does not exclude an operator record"
else
  fail "T12g an origin dict without kind does not exclude an operator record" "rc=$TR_RC out=$TR_OUT"
fi

# T12h: a local-command-stderr block is stripped.
triage_tr t12h <<'EOF'
{"type":"user","message":{"role":"user","content":"<local-command-stderr>error: stop and check the config</local-command-stderr>"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T12h a local-command-stderr block inside an operator record does not fire"
else
  fail "T12h a local-command-stderr block inside an operator record does not fire" "rc=$TR_RC out=$TR_OUT"
fi

# T13: a U+2028 inside an operator record does not split the record.
T13_TR="$TMP/t13.jsonl"
{ printf '%s\n' "$PLAIN_REC"
  printf '{"type":"user","message":{"role":"user","content":"first point\xe2\x80\xa8you missed the second route"}}\n'
} > "$T13_TR"
TR_OUT="$(bash "$TRIAGE_SUT" --transcript "$T13_TR" 2>"$TMP/t13.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && has_sig operator_correction && ! has_fmt; then
  pass "T13 an operator correction holding U+2028 fires operator_correction"
else
  fail "T13 an operator correction holding U+2028 fires operator_correction" "rc=$TR_RC out=$TR_OUT err=$(head -c 400 "$TMP/t13.err")"
fi

# T14: a record whose type is not a string is skipped; later records are still classified.
triage_tr t14 <<'EOF'
{"type":["user"],"message":{"role":"user","content":"noise"}}
{"type":{"k":"v"},"message":{"role":"user","content":"noise"}}
{"type":"user","message":{"role":"user","content":"revert that change"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig operator_correction && ! has_fmt; then
  pass "T14 a list or dict type field is skipped with rc 0"
else
  fail "T14 a list or dict type field is skipped with rc 0" "rc=$TR_RC out=$TR_OUT err=$(head -c 400 "$TMP/t14.err")"
fi

# T15a / T15b: a tail holding only harness records is recognized as Claude (by type, and by
# a sessionId key on an unknown type), and their text never counts.
triage_tr t15a <<'EOF'
{"type":"api-request-blob","body":"prior turn: that's wrong, revert that"}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T15a an api-request-blob-only tail is recognized and does not fire"
else
  fail "T15a an api-request-blob-only tail is recognized and does not fire" "rc=$TR_RC out=$TR_OUT"
fi
triage_tr t15b <<'EOF'
{"type":"fixture-future-type","sessionId":"00000000-0000-0000-0000-000000000000","text":"you missed a file"}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T15b an unknown record type carrying sessionId is recognized and does not fire"
else
  fail "T15b an unknown record type carrying sessionId is recognized and does not fire" "rc=$TR_RC out=$TR_OUT"
fi

# T16a / T16b: bounded regexes stay fast on adversarial input (many unclosed tag openers;
# many reset words on one command line).
T16A_TR="$TMP/t16a.jsonl"
python3 -c 'import json; print(json.dumps({"type":"user","message":{"role":"user","content":"<bash-stdout a " * 60000}}))' > "$T16A_TR"
TR_OUT="$(timeout -k 2 20 bash "$TRIAGE_SUT" --transcript "$T16A_TR" 2>"$TMP/t16a.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && ! has_fmt; then
  pass "T16a 60k unclosed tag openers finish within 20s"
else
  fail "T16a 60k unclosed tag openers finish within 20s" "rc=$TR_RC out=$TR_OUT"
fi
T16B_TR="$TMP/t16b.jsonl"
python3 -c 'import json; print(json.dumps({"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_fixture16","name":"Bash","input":{"command":"git reset x " * 30000}}]}}))' > "$T16B_TR"
TR_OUT="$(timeout -k 2 20 bash "$TRIAGE_SUT" --transcript "$T16B_TR" 2>"$TMP/t16b.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && ! has_sig abandoned_approach; then
  pass "T16b 30k reset words on one command line finish within 20s"
else
  fail "T16b 30k reset words on one command line finish within 20s" "rc=$TR_RC out=$TR_OUT"
fi

# T16c: a Monitor tool_use command counts like a Bash command.
triage_tr t16c <<'EOF'
{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_fixture16c","name":"Monitor","input":{"command":"git reset --hard origin/main && make watch"}}]}}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig abandoned_approach; then
  pass "T16c a Monitor tool_use git reset --hard fires abandoned_approach"
else
  fail "T16c a Monitor tool_use git reset --hard fires abandoned_approach" "rc=$TR_RC out=$TR_OUT"
fi

# T17: tool_failure reads decoded tool_result content on a Claude transcript (counting unit
# pinned at --tool-failure-threshold 2, not the default).
triage_tr t17 --tool-failure-threshold 2 <<'EOF'
{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_fixture17a","is_error":true,"content":"Exit code: 1\nfixture failure one"}]}}
{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_fixture17b","is_error":true,"content":[{"type":"text","text":"Exit code: 2\nfixture failure two"}]}]}}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && ! has_fmt; then
  pass "T17 two tool_result records starting Exit code: N fire tool_failure"
else
  fail "T17 two tool_result records starting Exit code: N fire tool_failure" "rc=$TR_RC out=$TR_OUT"
fi

# T19a: a subagent transcript (isSidechain) carries the parent's prompt as a user record: not operator text.
triage_tr t19a <<'EOF'
{"type":"user","isSidechain":true,"message":{"role":"user","content":"Parent prompt: the operator said that's wrong, revert that."}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T19a an isSidechain user record does not fire operator_correction"
else
  fail "T19a an isSidechain user record does not fire operator_correction" "rc=$TR_RC out=$TR_OUT"
fi

# T19e / T19f: the same holds for a sidechain queued_command attachment and a sidechain enqueue.
triage_tr t19e <<'EOF'
{"type":"attachment","isSidechain":true,"attachment":{"type":"queued_command","prompt":"revert that"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T19e an isSidechain queued_command attachment does not fire operator_correction"
else
  fail "T19e an isSidechain queued_command attachment does not fire operator_correction" "rc=$TR_RC out=$TR_OUT"
fi
triage_tr t19f <<'EOF'
{"type":"queue-operation","isSidechain":true,"operation":"enqueue","content":"revert that"}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T19f an isSidechain queue-operation enqueue does not fire operator_correction"
else
  fail "T19f an isSidechain queue-operation enqueue does not fire operator_correction" "rc=$TR_RC out=$TR_OUT"
fi

# T19g: a long tool_result line of PreToolUse words with no deny stays fast (bounded tool_failure gap).
T19G_TR="$TMP/t19g.jsonl"
python3 -c 'import json; print(json.dumps({"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_fixture19g","content":"PreToolUse " * 60000}]}}))' > "$T19G_TR"
TR_OUT="$(timeout -k 2 20 bash "$TRIAGE_SUT" --transcript "$T19G_TR" 2>"$TMP/t19g.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && ! has_sig tool_failure; then
  pass "T19g 60k PreToolUse words on one tool_result line finish within 20s"
else
  fail "T19g 60k PreToolUse words on one tool_result line finish within 20s" "rc=$TR_RC out=$TR_OUT"
fi

# T19i: dense PreToolUse words that DO end in deny reach the deny regex; its gap may not
# cross a word-bounded start, so the cost stays near a sparse control of the same size
# (without the lookahead each start backtracks 512 characters: about 18x slower).
t19i_run() {
  python3 -I -c 'import json, sys; print(json.dumps({"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_fixture19i","content":sys.argv[1] * 400000 + "PreToolUse deny"}]}}))' "$1" > "$TMP/t19i.jsonl"
  local t0=$EPOCHREALTIME
  local rc=0
  timeout -k 2 60 bash "$TRIAGE_SUT" --transcript "$TMP/t19i.jsonl" >/dev/null 2>&1 || rc=$?
  # Prints "<ms> <rc>": the caller runs this in a subshell, so rc must travel on stdout.
  python3 -I -c 'import sys; print(int((float(sys.argv[2]) - float(sys.argv[1])) * 1000), sys.argv[3])' "$t0" "$EPOCHREALTIME" "$rc"
}
read -r T19I_CTL_MS T19I_CTL_RC < <(t19i_run 'fixturexx ')
read -r T19I_MS TR_RC < <(t19i_run 'PreToolUse ')
if [[ "$TR_RC" -eq 0 && "$T19I_CTL_RC" -eq 0 && "$T19I_MS" -lt $(( T19I_CTL_MS * 4 + 2000 )) ]]; then
  pass "T19i dense PreToolUse words ending in deny stay near a sparse control"
else
  fail "T19i dense PreToolUse words ending in deny stay near a sparse control" "rc=$TR_RC dense=${T19I_MS}ms control=${T19I_CTL_MS}ms"
fi

# T19h: the bounded deny arm still matches within the bound (two calls, one match each;
# pinned at --tool-failure-threshold 2).
triage_tr t19h --tool-failure-threshold 2 <<'EOF'
{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_fixture19h1","content":"PreToolUse fixture hook said deny for this call"}]}}
{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_fixture19h2","content":"PreToolUse fixture hook said deny again"}]}}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && ! has_fmt; then
  pass "T19h two tool_results with PreToolUse ... deny within the bound fire tool_failure"
else
  fail "T19h two tool_results with PreToolUse ... deny within the bound fire tool_failure" "rc=$TR_RC out=$TR_OUT"
fi

# T19b: an agent-message after a harness block (no origin) is stripped, not counted.
triage_tr t19b <<'EOF'
{"type":"user","message":{"role":"user","content":"<system-reminder>fixture</system-reminder><agent-message from=\"seat\">revert that</agent-message>"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T19b an agent-message after a harness block does not fire operator_correction"
else
  fail "T19b an agent-message after a harness block does not fire operator_correction" "rc=$TR_RC out=$TR_OUT"
fi

# T19c: a long git -C chain on one command line stays fast (bounded -C prefix).
T19C_TR="$TMP/t19c.jsonl"
python3 -c 'import json; print(json.dumps({"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_fixture19c","name":"Bash","input":{"command":"git -C " * 40000}}]}}))' > "$T19C_TR"
TR_OUT="$(timeout -k 2 20 bash "$TRIAGE_SUT" --transcript "$T19C_TR" 2>"$TMP/t19c.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && ! has_sig abandoned_approach; then
  pass "T19c 40k git -C repeats on one command line finish within 20s"
else
  fail "T19c 40k git -C repeats on one command line finish within 20s" "rc=$TR_RC out=$TR_OUT"
fi

# T19d: one failed tool call printing two [FAIL] lines is one tool failure, not two.
# Pinned at --tool-failure-threshold 2: under the default of 3 it would pass vacuously.
triage_tr t19d --tool-failure-threshold 2 <<'EOF'
{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_fixture19d","is_error":true,"content":"[FAIL] fixture row one\n[FAIL] fixture row two"}]}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig tool_failure && ! has_fmt; then
  pass "T19d one tool_result with two [FAIL] lines does not fire tool_failure at threshold 2"
else
  fail "T19d one tool_result with two [FAIL] lines does not fire tool_failure at threshold 2" "rc=$TR_RC out=$TR_OUT"
fi
# T19d control: the same input fires at --tool-failure-threshold 1 (it is counted, once).
TR_OUT="$(bash "$TRIAGE_SUT" --transcript "$TMP/t19d.jsonl" --tool-failure-threshold 1 2>"$TMP/t19d-ctl.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && grep -q 'tool_failures=1>=1' <<<"$TR_OUT"; then
  pass "T19d control: the same tool_result fires tool_failure at threshold 1"
else
  fail "T19d control: the same tool_result fires tool_failure at threshold 1" "rc=$TR_RC out=$TR_OUT"
fi

# T18a: assistant text holding a correction phrase is not operator text.
triage_tr t18a <<'EOF'
{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"That's wrong of me; I will revert that and stop and re-check. You missed nothing."}]}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T18a assistant text with correction phrases does not fire operator_correction"
else
  fail "T18a assistant text with correction phrases does not fire operator_correction" "rc=$TR_RC out=$TR_OUT"
fi

# T18b: a non-Bash tool_use quoting git reset --hard is not the agent's own command.
triage_tr t18b <<'EOF'
{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"toolu_fixture18b","name":"Agent","input":{"prompt":"Never run git reset --hard origin/main in the worktree.","command":"git reset --hard origin/main"}}]}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig abandoned_approach; then
  pass "T18b a non-Bash tool_use quoting git reset --hard does not fire abandoned_approach"
else
  fail "T18b a non-Bash tool_use quoting git reset --hard does not fire abandoned_approach" "rc=$TR_RC out=$TR_OUT"
fi

# T18c: a queue-operation dequeue with correction content does not fire.
triage_tr t18c <<'EOF'
{"type":"queue-operation","operation":"dequeue","content":"revert that last commit please"}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction && ! has_fmt; then
  pass "T18c a queue-operation dequeue with correction content does not fire"
else
  fail "T18c a queue-operation dequeue with correction content does not fire" "rc=$TR_RC out=$TR_OUT"
fi

# T18d: operator words next to a system-reminder block in the same record still fire.
triage_tr t18d <<'EOF'
{"type":"user","message":{"role":"user","content":"you missed the docs <system-reminder>fixture reminder text</system-reminder>"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig operator_correction; then
  pass "T18d operator words beside a system-reminder block fire operator_correction"
else
  fail "T18d operator words beside a system-reminder block fire operator_correction" "rc=$TR_RC out=$TR_OUT"
fi

# T18e: an unclosed harness block is stripped to the end of the text.
triage_tr t18e <<'EOF'
{"type":"user","message":{"role":"user","content":"ok thanks <system-reminder>stop and revert that"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && ! has_sig operator_correction; then
  pass "T18e an unclosed system-reminder block is stripped"
else
  fail "T18e an unclosed system-reminder block is stripped" "rc=$TR_RC out=$TR_OUT"
fi

# T18f / T18g: the explicit markers fire in operator records.
triage_tr t18f <<'EOF'
{"type":"user","message":{"role":"user","content":"OPERATOR_CORRECTION: use the staging config"}}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig operator_correction; then
  pass "T18f an OPERATOR_CORRECTION: marker in an operator record fires"
else
  fail "T18f an OPERATOR_CORRECTION: marker in an operator record fires" "rc=$TR_RC out=$TR_OUT"
fi
triage_tr t18g <<'EOF'
{"type":"queue-operation","operation":"enqueue","content":"{\"user_correction\": true, \"note\": \"fixture\"}"}
EOF
if [[ "$TR_RC" -eq 0 ]] && has_sig operator_correction; then
  pass "T18g a \"user_correction\": true marker in an operator record fires"
else
  fail "T18g a \"user_correction\": true marker in an operator record fires" "rc=$TR_RC out=$TR_OUT"
fi

# T18h / T18i: a plain-text transcript keeps the whole-text abandoned_approach match.
T18H_TR="$TMP/t18h.txt"
printf 'Assistant: running git reset --hard HEAD~1\n' > "$T18H_TR"
TR_OUT="$(bash "$TRIAGE_SUT" --transcript "$T18H_TR" 2>"$TMP/t18h.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && has_fmt && has_sig abandoned_approach; then
  pass "T18h a plain-text git reset --hard fires abandoned_approach with the unrecognized line"
else
  fail "T18h a plain-text git reset --hard fires abandoned_approach with the unrecognized line" "rc=$TR_RC out=$TR_OUT"
fi
T18I_TR="$TMP/t18i.txt"
printf 'Assistant: ABANDONED_APPROACH: dropped the parser\n' > "$T18I_TR"
TR_OUT="$(bash "$TRIAGE_SUT" --transcript "$T18I_TR" 2>"$TMP/t18i.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && has_fmt && has_sig abandoned_approach; then
  pass "T18i a plain-text ABANDONED_APPROACH: marker fires abandoned_approach"
else
  fail "T18i a plain-text ABANDONED_APPROACH: marker fires abandoned_approach" "rc=$TR_RC out=$TR_OUT"
fi

# T18j: a whitespace-only transcript behaves like an empty one.
T18J_TR="$TMP/t18j.txt"
printf '  \n\t\n \n' > "$T18J_TR"
TR_OUT="$(bash "$TRIAGE_SUT" --transcript "$T18J_TR" 2>"$TMP/t18j.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && ! has_fmt && grep -q '^SIGNALS_MATCHED: none$' <<<"$TR_OUT"; then
  pass "T18j a whitespace-only transcript prints no TRANSCRIPT_FORMAT line and no signal"
else
  fail "T18j a whitespace-only transcript prints no TRANSCRIPT_FORMAT line and no signal" "rc=$TR_RC out=$TR_OUT"
fi

# ---------------------------------------------------------------------------
# #13494 and retro of #13415: run_health_unsealed, --live-run, and `Exit code N`
# without a colon. All fixtures synthesized; ledgers carry fixture ids only.
# ---------------------------------------------------------------------------

# triage_rh <name> <json>: writes $TMP/<name>/run_health.json, runs triage on that run dir
# (extra args after the json); sets TR_OUT, TR_RC.
triage_rh() {
  local name="$1" json="$2"; shift 2
  mkdir -p "$TMP/$name"
  printf '%s\n' "$json" > "$TMP/$name/run_health.json"
  TR_OUT="$(bash "$TRIAGE_SUT" --run-dir "$TMP/$name" "$@" 2>"$TMP/$name.err")"; TR_RC=$?
}
# triage_default <file> [args...]: triage a transcript under the DEFAULT tool-failure threshold.
triage_default() {
  local file="$1"; shift
  TR_OUT="$(env -u RETROSPECTIVE_TOOL_FAILURE_THRESHOLD bash "$TRIAGE_SUT" --transcript "$file" "$@" 2>"$file.err")"; TR_RC=$?
}
warrants_true() { grep -q '^WARRANTS_DEEP_ANALYSIS: true$' <<<"$TR_OUT"; }
warrants_false() { grep -q '^WARRANTS_DEEP_ANALYSIS: false$' <<<"$TR_OUT"; }
no_signals() { grep -q '^SIGNALS_MATCHED: none$' <<<"$TR_OUT"; }

# U1: a plan-only ledger written by the REAL writer (phases 0d and 1-2, never sealed).
RH_EMIT="$PLUGIN_DIR/scripts/run-health-emit.sh"
U1_RUN="$TMP/u1-run"
for ph in 0d 1-2; do
  bash "$RH_EMIT" --run-dir "$U1_RUN" --run-id fixture-u1 --branch feat-fixture --harness fixture \
    --phase "$ph" --status started >/dev/null 2>"$TMP/u1-emit.err"
done
# Precondition: the writer produced the shape under test (an absent ledger would make
# the must-not-fire rows below pass vacuously).
u1_shape=0
python3 - "$U1_RUN/run_health.json" <<'PY' && u1_shape=1
import json, sys
d = json.load(open(sys.argv[1]))
ids = [p.get("phase") for p in d.get("phases", [])]
sys.exit(0 if d.get("sealed") is False and ids == ["0d", "1-2"] and d.get("errors") == [] else 1)
PY
TR_OUT="$(bash "$TRIAGE_SUT" --run-dir "$U1_RUN" 2>"$TMP/u1.err")"; TR_RC=$?
if [[ "$u1_shape" -eq 1 && "$TR_RC" -eq 0 ]] && has_sig run_health_unsealed && warrants_true; then
  pass "U1 a run-health-emit ledger with phases 0d,1-2 and no seal fires run_health_unsealed"
else
  fail "U1 a run-health-emit ledger with phases 0d,1-2 and no seal fires run_health_unsealed" "shape=$u1_shape rc=$TR_RC out=$TR_OUT"
fi

# U2: sealed and completed, but only plan phases recorded -> the ledger under-reports.
triage_rh u2 '{"schema_version":1,"run_id":"fixture-u2","status":"completed","sealed":true,"started_at":"2026-12-04T10:00:00Z","completed_at":"2026-12-04T10:05:00Z","phases":[{"phase":"0d","status":"started"},{"phase":"1-2","status":"completed"}],"errors":[],"goto_count":0}'
if [[ "$TR_RC" -eq 0 ]] && has_sig run_health_unsealed && warrants_true; then
  pass "U2 a sealed ledger holding only phases 0d,1-2 fires run_health_unsealed"
else
  fail "U2 a sealed ledger holding only phases 0d,1-2 fires run_health_unsealed" "rc=$TR_RC out=$TR_OUT"
fi

# U3 (must not fire): sealed, phases past 1-2 recorded.
triage_rh u3 '{"schema_version":1,"run_id":"fixture-u3","status":"completed","sealed":true,"started_at":"2026-12-04T10:00:00Z","completed_at":"2026-12-04T10:05:00Z","phases":[{"phase":"0d","status":"started"},{"phase":"1-2","status":"completed"},{"phase":"3","status":"completed"},{"phase":"8","status":"completed"}],"errors":[],"goto_count":0}'
if [[ "$TR_RC" -eq 0 ]] && warrants_false && no_signals; then
  pass "U3 a sealed ledger with phases 0d,1-2,3,8 does not fire run_health_unsealed"
else
  fail "U3 a sealed ledger with phases 0d,1-2,3,8 does not fire run_health_unsealed" "rc=$TR_RC out=$TR_OUT"
fi

# U4 (must not fire): sealed, phases [] (the --discover clean shape).
triage_rh u4 '{"schema_version":1,"status":"completed","sealed":true,"started_at":"2026-12-04T10:00:00Z","completed_at":"2026-12-04T10:01:00Z","phases":[],"errors":[],"goto_count":0}'
if [[ "$TR_RC" -eq 0 ]] && warrants_false && no_signals; then
  pass "U4 a sealed ledger with no phases does not fire run_health_unsealed"
else
  fail "U4 a sealed ledger with no phases does not fire run_health_unsealed" "rc=$TR_RC out=$TR_OUT"
fi

# U5 (must not fire): a test-fix-loop ledger (phase 0), sealed.
triage_rh u5 '{"schema_version":1,"run_id":"fixture-u5","status":"completed","sealed":true,"started_at":"2026-12-04T10:00:00Z","completed_at":"2026-12-04T10:03:00Z","phases":[{"phase":"0","status":"started"}],"errors":[],"goto_count":0}'
if [[ "$TR_RC" -eq 0 ]] && warrants_false && no_signals; then
  pass "U5 a sealed test-fix-loop ledger (phase 0) does not fire run_health_unsealed"
else
  fail "U5 a sealed test-fix-loop ledger (phase 0) does not fire run_health_unsealed" "rc=$TR_RC out=$TR_OUT"
fi

# U6: a ledger with no sealed key at all.
triage_rh u6 '{"schema_version":1,"run_id":"fixture-u6","status":"completed","started_at":"2026-12-04T10:00:00Z","completed_at":"2026-12-04T10:03:00Z","phases":[{"phase":"3","status":"completed"}],"errors":[],"goto_count":0}'
if [[ "$TR_RC" -eq 0 ]] && has_sig run_health_unsealed && warrants_true; then
  pass "U6 a ledger without a sealed key fires run_health_unsealed"
else
  fail "U6 a ledger without a sealed key fires run_health_unsealed" "rc=$TR_RC out=$TR_OUT"
fi

# U7 (must not fire): no ledger (a run dir without run_health.json, plus a clean transcript).
mkdir -p "$TMP/u7-run"
TR_OUT="$(bash "$TRIAGE_SUT" --run-dir "$TMP/u7-run" --transcript "$CLEAN_RUN/transcript.txt" 2>"$TMP/u7.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && warrants_false && no_signals; then
  pass "U7 no ledger does not fire run_health_unsealed"
else
  fail "U7 no ledger does not fire run_health_unsealed" "rc=$TR_RC out=$TR_OUT"
fi

# L1: U1's ledger with --live-run -> a positive false line and rc 0 (not merely "no true":
# a script that rejects the flag prints nothing).
TR_OUT="$(bash "$TRIAGE_SUT" --run-dir "$U1_RUN" --live-run 2>"$TMP/l1.err")"; TR_RC=$?
if [[ "$u1_shape" -eq 1 && "$TR_RC" -eq 0 ]] && warrants_false && no_signals; then
  pass "L1 --live-run suppresses run_health_unsealed on an in-flight ledger"
else
  fail "L1 --live-run suppresses run_health_unsealed on an in-flight ledger" "shape=$u1_shape rc=$TR_RC out=$TR_OUT"
fi

# L2: U1's shape plus a recorded error (real writer) with --live-run -> run_health_non_clean
# still fires; run_health_unsealed does not.
L2_RUN="$TMP/l2-run"
bash "$RH_EMIT" --run-dir "$L2_RUN" --run-id fixture-l2 --branch feat-fixture --harness fixture \
  --phase 0d --status started >/dev/null 2>"$TMP/l2-emit.err"
bash "$RH_EMIT" --run-dir "$L2_RUN" --run-id fixture-l2 --branch feat-fixture --harness fixture \
  --phase 1-2 --status failed --error "fixture planning error" >/dev/null 2>>"$TMP/l2-emit.err"
TR_OUT="$(bash "$TRIAGE_SUT" --run-dir "$L2_RUN" --live-run 2>"$TMP/l2.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && has_sig run_health_non_clean && ! has_sig run_health_unsealed && warrants_true; then
  pass "L2 --live-run keeps run_health_non_clean and drops only run_health_unsealed"
else
  fail "L2 --live-run keeps run_health_non_clean and drops only run_health_unsealed" "rc=$TR_RC out=$TR_OUT"
fi

# S1: the real stop hook (Case 19/20 harness) on U1's in-flight ledger via SOLEUR_RETROSPECTIVE_RUN_DIR
# and a clean transcript -> no notice, no block JSON.
stop_hook_run_dir() { # <run-dir> <err-file>; prints the hook's stdout
  printf '{"transcript_path":"%s","stop_hook_active":false}' "$CLEAN_RUN/transcript.txt" \
    | env -u SOLEUR_RETROSPECTIVE_ON_STOP -u SOLEUR_DISABLE_RETROSPECTIVE_STOP_HOOK \
      CLAUDE_PROJECT_DIR="$TMP" SOLEUR_RETROSPECTIVE_RUN_DIR="$1" SOLEUR_RETROSPECTIVE_BLOCK_ON_STOP=1 \
      bash "$STOP_HOOK" 2>"$2"
}
S1_OUT="$(stop_hook_run_dir "$U1_RUN" "$TMP/s1.err")"; rc_s1=$?
if [[ "$u1_shape" -eq 1 && "$rc_s1" -eq 0 ]] \
  && ! grep -q 'WARRANTS_DEEP_ANALYSIS=true' "$TMP/s1.err" \
  && ! grep -q '"decision": "block"' <<<"$S1_OUT"; then
  pass "S1 stop hook does not block on an in-flight (unsealed) ledger"
else
  fail "S1 stop hook does not block on an in-flight (unsealed) ledger" "rc=$rc_s1 out=$S1_OUT err=$(cat "$TMP/s1.err" 2>/dev/null)"
fi
# S1 control: the errors ledger still blocks (a hook that never blocks cannot pass S1).
S1C_OUT="$(stop_hook_run_dir "$L2_RUN" "$TMP/s1c.err")"; rc_s1c=$?
if [[ "$rc_s1c" -eq 0 ]] \
  && grep -q 'WARRANTS_DEEP_ANALYSIS=true (run_health_non_clean)' "$TMP/s1c.err" \
  && grep -q '"decision": "block"' <<<"$S1C_OUT"; then
  pass "S1 control: stop hook still blocks on a ledger with errors"
else
  fail "S1 control: stop hook still blocks on a ledger with errors" "rc=$rc_s1c out=$S1C_OUT err=$(cat "$TMP/s1c.err" 2>/dev/null)"
fi

# S1b: the auto-pick path (SOLEUR_RETROSPECTIVE_ON_STOP=1, no SOLEUR_RETROSPECTIVE_RUN_DIR); the
# ledger sits under a fixture repo's .soleur/runs/<dir>/ and the hook runs from inside that repo.
stop_hook_autopick() { # <repo-name under $TMP> <ledger-src-dir> <err-file>; prints the hook's stdout
  local repo="$TMP/$1" src="$2" err="$3"
  mkdir -p "$repo/.soleur/runs/feat-fixture-20261204T100000Z"
  cp "$src/run_health.json" "$repo/.soleur/runs/feat-fixture-20261204T100000Z/run_health.json"
  (
    # shellcheck source=../../../test/lib/git-fixture-env.sh disable=SC1091
    source "$PLUGIN_DIR/test/lib/git-fixture-env.sh" && git_fixture_env "$repo" || exit 98
    cd "$repo" && git init -q . >/dev/null 2>&1 || exit 98
    printf '{"transcript_path":"%s","stop_hook_active":false}' "$CLEAN_RUN/transcript.txt" \
      | env -u SOLEUR_RETROSPECTIVE_RUN_DIR -u SOLEUR_DISABLE_RETROSPECTIVE_STOP_HOOK \
        CLAUDE_PROJECT_DIR="$TMP" SOLEUR_RETROSPECTIVE_ON_STOP=1 SOLEUR_RETROSPECTIVE_BLOCK_ON_STOP=1 \
        bash "$STOP_HOOK" 2>"$err"
  )
}
S1B_OUT="$(stop_hook_autopick s1b-repo "$U1_RUN" "$TMP/s1b.err")"; rc_s1b=$?
if [[ "$u1_shape" -eq 1 && "$rc_s1b" -eq 0 ]] \
  && ! grep -q 'WARRANTS_DEEP_ANALYSIS=true' "$TMP/s1b.err" \
  && ! grep -q '"decision": "block"' <<<"$S1B_OUT"; then
  pass "S1b stop hook auto-pick does not block on an in-flight (unsealed) ledger"
else
  fail "S1b stop hook auto-pick does not block on an in-flight (unsealed) ledger" "rc=$rc_s1b out=$S1B_OUT err=$(cat "$TMP/s1b.err" 2>/dev/null)"
fi
# S1b control: the auto-pick reaches the ledger (an errors ledger blocks).
S1BC_OUT="$(stop_hook_autopick s1bc-repo "$L2_RUN" "$TMP/s1bc.err")"; rc_s1bc=$?
if [[ "$rc_s1bc" -eq 0 ]] \
  && grep -q 'WARRANTS_DEEP_ANALYSIS=true (run_health_non_clean)' "$TMP/s1bc.err" \
  && grep -q '"decision": "block"' <<<"$S1BC_OUT"; then
  pass "S1b control: stop hook auto-pick still blocks on a ledger with errors"
else
  fail "S1b control: stop hook auto-pick still blocks on a ledger with errors" "rc=$rc_s1bc out=$S1BC_OUT err=$(cat "$TMP/s1bc.err" 2>/dev/null)"
fi

# E1: Claude Code's Bash result starts `Exit code N` with no colon (#13494); three -> tool_failure
# under the default threshold. The stderr text matches no other tool_failure pattern.
E1_TR="$TMP/e1.jsonl"
for n in 1 2 3; do
  printf '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_fixtureE1%s","is_error":true,"content":"Exit code 2\\nfixture-cli: missing input %s"}]}}\n' "$n" "$n"
done > "$E1_TR"
triage_default "$E1_TR"
if [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && ! has_fmt; then
  pass "E1 three tool_results starting Exit code N (no colon) fire tool_failure at the default"
else
  fail "E1 three tool_results starting Exit code N (no colon) fire tool_failure at the default" "rc=$TR_RC out=$TR_OUT"
fi

# E2: two such results stay under the default of 3 and fire at --tool-failure-threshold 2.
E2_TR="$TMP/e2.jsonl"
head -n 2 "$E1_TR" > "$E2_TR"
triage_default "$E2_TR"; e2_rc_default=$TR_RC; e2_out_default=$TR_OUT
e2_default_quiet=0; [[ "$e2_rc_default" -eq 0 ]] && warrants_false && e2_default_quiet=1
triage_default "$E2_TR" --tool-failure-threshold 2
if [[ "$e2_default_quiet" -eq 1 && "$TR_RC" -eq 0 ]] && has_sig tool_failure; then
  pass "E2 two Exit code N results stay quiet at the default and fire at threshold 2"
else
  fail "E2 two Exit code N results stay quiet at the default and fire at threshold 2" "default: rc=$e2_rc_default out=$e2_out_default; t2: rc=$TR_RC out=$TR_OUT"
fi

# E6: the whole-text fallback arm counts `Exit code 1` lines (no colon) on a plain-text transcript.
E6_TR="$TMP/e6.txt"
printf 'Tool output 1:\nExit code 1\nTool output 2:\nExit code 1\nTool output 3:\nExit code 1\n' > "$E6_TR"
triage_default "$E6_TR"
if [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && has_fmt; then
  pass "E6 a plain-text transcript with three Exit code 1 lines fires tool_failure"
else
  fail "E6 a plain-text transcript with three Exit code 1 lines fires tool_failure" "rc=$TR_RC out=$TR_OUT"
fi

# E7 (must not fire): prose that starts with "Exit code 1" is not an exit-code line.
E7_TR="$TMP/e7.txt"
printf 'Exit code 1 means the command failed\nExit code 1 means the command failed\nExit code 1 means the command failed\n' > "$E7_TR"
triage_default "$E7_TR"
if [[ "$TR_RC" -eq 0 ]] && ! has_sig tool_failure && has_fmt && warrants_false; then
  pass "E7 prose lines starting Exit code 1 do not fire tool_failure"
else
  fail "E7 prose lines starting Exit code 1 do not fire tool_failure" "rc=$TR_RC out=$TR_OUT"
fi

# U8: a one-shot run that died mid-work: the REAL writer records phases 0d, 1-2 and 3 and never
# seals. Only the seal arm can fire it (3 is not a plan-only phase), unlike U1.
U8_RUN="$TMP/u8-run"
for ph in 0d 1-2 3; do
  bash "$RH_EMIT" --run-dir "$U8_RUN" --run-id fixture-u8 --branch feat-fixture --harness fixture \
    --phase "$ph" --status started >/dev/null 2>"$TMP/u8-emit.err"
done
TR_OUT="$(bash "$TRIAGE_SUT" --run-dir "$U8_RUN" 2>"$TMP/u8.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && grep -q '"sealed": false' "$U8_RUN/run_health.json" && has_sig run_health_unsealed; then
  pass "U8 an unsealed ledger past phase 1-2 (real writer) fires run_health_unsealed"
else
  fail "U8 an unsealed ledger past phase 1-2 (real writer) fires run_health_unsealed" "rc=$TR_RC out=$TR_OUT"
fi

# U9: a ledger that is present but unreadable fires; --live-run still suppresses it.
triage_rh u9 '{"sealed": true,'
u9_out="$TR_OUT"; u9_rc=$TR_RC
triage_rh u9 '{"sealed": true,' --live-run
if [[ "$u9_rc" -eq 0 ]] && grep -qE '^SIGNALS_MATCHED: run_health_unsealed$' <<<"$u9_out" \
  && grep -q 'ledger unreadable' <<<"$u9_out" && [[ "$TR_RC" -eq 0 ]] && no_signals; then
  pass "U9 an unreadable ledger fires run_health_unsealed; --live-run suppresses it"
else
  fail "U9 an unreadable ledger fires run_health_unsealed; --live-run suppresses it" "plain: rc=$u9_rc out=$u9_out; live: rc=$TR_RC out=$TR_OUT"
fi

# U10: the plan-only phase set in the SUT is the schema's first two step ids.
SCHEMA_MD="$PLUGIN_DIR/skills/one-shot/references/run-health-schema.md"
# shellcheck disable=SC2016
if grep -qF 'PLAN_ONLY_PHASES = {"0d", "1-2"}' "$TRIAGE_SUT" \
  && grep -qF 'Call the helper at steps `0d`, `1-2`, `3`,' "$SCHEMA_MD"; then
  pass "U10 PLAN_ONLY_PHASES matches the first two step ids in run-health-schema.md"
else
  fail "U10 PLAN_ONLY_PHASES matches the first two step ids in run-health-schema.md" "schema or SUT phase ids moved"
fi

# L3: --live-run removes run_health_unsealed and NOTHING else. Every ledger and transcript
# signal fires here; the two runs' signal sets must differ by exactly that one name.
L3_DIR="$TMP/l3"; mkdir -p "$L3_DIR"
printf '%s\n' '{"status":"failed","errors":["fixture"],"sealed":false,"phases":[{"phase":"0d","status":"started"}],"started_at":"2026-01-01T00:00:00Z","completed_at":"2026-01-01T03:00:00Z"}' > "$L3_DIR/run_health.json"
{
  cat "$E1_TR"
  printf '%s\n' '{"type":"user","message":{"role":"user","content":"OPERATOR_CORRECTION: fixture"}}'
  printf '%s\n' '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"ABANDONED_APPROACH: fixture"}]}}'
} > "$TMP/l3.jsonl"
l3_sigs() { env -u RETROSPECTIVE_TOOL_FAILURE_THRESHOLD -u RETROSPECTIVE_DURATION_THRESHOLD_SEC \
  bash "$TRIAGE_SUT" --run-dir "$L3_DIR" --transcript "$TMP/l3.jsonl" "$@" 2>/dev/null \
  | sed -n 's/^SIGNALS_MATCHED: //p' | tr ',' '\n' | sort | paste -sd, -; }
l3_plain="$(l3_sigs)"; l3_live="$(l3_sigs --live-run)"
l3_want="abandoned_approach,long_duration,operator_correction,run_health_non_clean,tool_failure"
if [[ "$l3_live" == "$l3_want" && "$l3_plain" == "abandoned_approach,long_duration,operator_correction,run_health_non_clean,run_health_unsealed,tool_failure" ]]; then
  pass "L3 --live-run drops run_health_unsealed and keeps every other signal"
else
  fail "L3 --live-run drops run_health_unsealed and keeps every other signal" "plain=$l3_plain live=$l3_live"
fi

# E8 (must not fire): exit code 0, with and without the colon, is not a failure.
E8_TR="$TMP/e8.jsonl"
for n in 1 2 3; do
  printf '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_fixtureE8a%s","is_error":true,"content":"Exit code 0\\nfixture"}]}}\n' "$n"
  printf '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_fixtureE8b%s","is_error":true,"content":"Exit code: 0\\nfixture"}]}}\n' "$n"
done > "$E8_TR"
triage_default "$E8_TR"
if [[ "$TR_RC" -eq 0 ]] && ! has_sig tool_failure && warrants_false; then
  pass "E8 Exit code 0 results (both forms) do not fire tool_failure"
else
  fail "E8 Exit code 0 results (both forms) do not fire tool_failure" "rc=$TR_RC out=$TR_OUT"
fi

# E9 (must not fire): an exit-code line in a result that did NOT fail (text a call read, such
# as an issue body) does not count; the same results marked is_error do (E1).
E9_TR="$TMP/e9.jsonl"
sed 's/"is_error":true/"is_error":false/' "$E1_TR" > "$E9_TR"
triage_default "$E9_TR"
if [[ "$TR_RC" -eq 0 ]] && grep -q '"is_error":false' "$E9_TR" && ! has_sig tool_failure && warrants_false; then
  pass "E9 Exit code lines in non-error tool_results do not fire tool_failure"
else
  fail "E9 Exit code lines in non-error tool_results do not fire tool_failure" "rc=$TR_RC out=$TR_OUT"
fi

# E10: the colon form keeps its trailing-text tolerance (pre-#13494 behaviour).
E10_TR="$TMP/e10.jsonl"
sed 's/Exit code 2/Exit code: 137 killed/' "$E1_TR" > "$E10_TR"
triage_default "$E10_TR"
if [[ "$TR_RC" -eq 0 ]] && grep -q 'Exit code: 137 killed' "$E10_TR" && has_sig tool_failure; then
  pass "E10 Exit code: N followed by text still fires tool_failure"
else
  fail "E10 Exit code: N followed by text still fires tool_failure" "rc=$TR_RC out=$TR_OUT"
fi

# E11: the operator's env knob still overrides the default (two results fire at 2).
TR_OUT="$(RETROSPECTIVE_TOOL_FAILURE_THRESHOLD=2 bash "$TRIAGE_SUT" --transcript "$E2_TR" 2>/dev/null)"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure; then
  pass "E11 RETROSPECTIVE_TOOL_FAILURE_THRESHOLD=2 overrides the default of 3"
else
  fail "E11 RETROSPECTIVE_TOOL_FAILURE_THRESHOLD=2 overrides the default of 3" "rc=$TR_RC out=$TR_OUT"
fi

# W1: ship 3.95 runs the retro while a parent one-shot's ledger is still unsealed, so it
# passes --live-run and the retro forwards it; a hand-run retro never does.
SHIP_MD="$PLUGIN_DIR/skills/ship/SKILL.md"
# shellcheck disable=SC2016
if grep -qF 'Invoke `soleur:session-retrospective-compound` with `--live-run` (one-shot may still own the ledger)' "$SHIP_MD" \
  && grep -qF 'forward `--live-run` to triage only when your caller passed it (ship 3.95' "$SKILL_MD" \
  && grep -qF 'a hand-run retro never passes it' "$SKILL_MD"; then
  pass "W1 ship 3.95 passes --live-run and the retro forwards it only from that caller"
else
  fail "W1 ship 3.95 passes --live-run and the retro forwards it only from that caller" "wire sentence missing"
fi

# Doc pin (extends Case 8): the analyst table and SKILL.md restate the triage contract.
# The patterns hold literal backticks (markdown code spans), not command substitutions.
# shellcheck disable=SC2016
AN_TF_ROW="$(grep -E '^\| `tool_failure` \|' "$ANALYST_MD")"
# shellcheck disable=SC2016
if [[ -n "$AN_TF_ROW" ]] \
  && grep -qF '`>= 3`' <<<"$AN_TF_ROW" \
  && grep -qF 'RETROSPECTIVE_TOOL_FAILURE_THRESHOLD=3' <<<"$AN_TF_ROW" \
  && grep -qE '^\| `run_health_unsealed` \|' "$ANALYST_MD" \
  && grep -qF 'PreToolUse:<Tool> hook error:' <<<"$AN_TF_ROW" \
  && grep -qE '^\| `compaction` \|' "$ANALYST_MD" \
  && grep -qF '**at least one** of the seven calibrated signals' "$ANALYST_MD" \
  && grep -qF 'evaluate seven calibrated signals (`run_health_non_clean`, `run_health_unsealed`,' "$SKILL_MD" \
  && grep -qF '`tool_failure >= 3`' "$SKILL_MD" \
  && grep -qF '`compaction >= 2`' "$SKILL_MD" \
  && ! grep -qE 'TOOL_FAILURE_THRESHOLD=2|tool_failure >= 2' "$ANALYST_MD" "$SKILL_MD"; then
  pass "Doc pin: analyst table and SKILL.md name seven signals, run_health_unsealed, tool_failure >= 3, compaction >= 2"
else
  fail "Doc pin: analyst table and SKILL.md name seven signals, run_health_unsealed, tool_failure >= 3, compaction >= 2" "row=$AN_TF_ROW"
fi

# ---------------------------------------------------------------------------
# R1-R18: hook refusals (PreToolUse:<Tool> hook error:) and whole-transcript counts
# for tool_failure and compaction. Fixtures copy the record SHAPE only (toolu_fixture
# ids, fixture text); trgen.py writes them into $TMP, nothing is committed.
# ---------------------------------------------------------------------------
cat > "$TMP/trgen.py" <<'PY'
import json
import sys

case, out = sys.argv[1], sys.argv[2]
TIGHT, SPACED = (",", ":"), (", ", ": ")


def dump(rec, spaced=False):
    # Raw UTF-8 like Claude Code's JSON.stringify, not \u escapes.
    return json.dumps(rec, separators=SPACED if spaced else TIGHT, ensure_ascii=False)


def user(blocks, sidechain=False, spaced=False):
    rec = {"type": "user", "message": {"role": "user", "content": blocks}}
    if sidechain:
        rec["isSidechain"] = True
    return dump(rec, spaced)


def result(n, content, is_error=True):
    blk = {"type": "tool_result", "tool_use_id": f"toolu_fixture{n}", "content": content}
    if is_error is not None:
        blk["is_error"] = is_error
    return blk


def refusal(n, tool="Bash", msg=None):
    return result(n, f"PreToolUse:{tool} hook error: " + (msg or f"BLOCKED: fixture refusal {n}"))


def boundary(spaced=False, extra=False):
    rec = {"type": "system", "subtype": "compact_boundary", "content": "fixture compacted"}
    if extra:
        rec["compactMetadata"] = {"trigger": "auto", "preTokens": 1, "fixtureKey": "fixture"}
    return dump(rec, spaced)


def say(text):
    return dump({"type": "assistant", "message": {"role": "assistant", "content": [{"type": "text", "text": text}]}})


def pad(total):
    lines, size, n = [], 0, 0
    while size <= total:
        line = say(f"fixture padding {n} " + "x" * 1900)
        lines.append(line)
        size += len(line) + 1
        n += 1
    return lines


refusals3 = [user([refusal(i)]) for i in (1, 2, 3)]
two_shapes = [
    user([refusal(1)]),
    user([refusal(2, "Write", "[background-fixture] fixture")]),
]
lines = {
    "r1": [user([refusal(i)]) for i in range(1, 16)]
    + [user([result(100 + i, "Exit code 1\nfixture failure")]) for i in (1, 2)]
    + [boundary() for _ in range(10)]
    + pad(int(2.1 * 1024 * 1024) + 1),
    "r2a": two_shapes + [user([refusal(3, "mcp__fixture__tool", "unparseable fixture")])],
    "r2two": two_shapes,
    "r3": [user([result(i, "PreToolUse:Bash hook error: BLOCKED: fixture", False)]) for i in (1, 2, 3)]
    + [user([result(i, "PreToolUse:Bash hook error: BLOCKED: fixture", None)]) for i in (4, 5, 6)],
    "r4": [user([result(i, "fixture quote PreToolUse:Bash hook error: BLOCKED: fixture")]) for i in (1, 2, 3)],
    "r5": [
        user([result(i, [{"type": "text", "text": "PreToolUse:Edit hook error: BLOCKED: fixture"}])], spaced=True)
        for i in (1, 2, 3)
    ],
    "r6": [user([result(i, "[FAIL] fixture", None)]) for i in (1, 2, 3)] + pad(8192),
    "r7a": [say("fixture"), boundary()],
    "r7b": [say("fixture"), boundary(), boundary(spaced=True, extra=True)],
    "r7d": [
        say("fixture"),
        dump({"type": "system", "subtype": "informational", "content": "compact_boundary"}),
        dump({"type": "user", "subtype": "compact_boundary", "message": {"role": "user", "content": "fixture"}}),
        boundary(),
    ],
    "r7e": [boundary(), boundary()] + pad(8192),
    "r8": refusals3 + pad(8192),
    "r10": [user([result(1, "PreToolUse:" + "a" * 200000)])],
    "r13": [user([result(f"{i}a", "fixture ok", False), refusal(f"{i}b")]) for i in (1, 2, 3)],
    "r14": [user([result(1, "fixture ok", False)])] + pad(int(2.1 * 1024 * 1024) + 1)
    + [user([result(2, "fixture ok", False)])],
    "r15": [user([refusal(i)], sidechain=True) for i in (1, 2, 3)],
    "r16": refusals3 + [say("fixture long " + "y" * 6000)],
    # A clean session whose tail is a fragment of one long assistant line that says
    # correction phrases: still the Claude arm, so they are not operator text.
    "r16b": [user([result(1, "fixture ok", False)])]
    + [say("fixture long " + "y" * 6000 + " you missed it, stop and revert that.")],
    # A plain-text log that printed two Claude compact_boundary records, then text.
    "r16c": ["fixture plain-text log line"] + [boundary(), boundary()]
    + ["fixture text " + "z" * 6000 + " that's wrong, revert that"],
    # Another harness's JSONL (a Codex-shaped first record) that printed Claude records.
    "r16e": [dump({"type": "session_meta", "payload": {"id": "fixture"}})] + [boundary(), boundary()]
    + ["fixture text " + "z" * 6000],
    # A text log whose first line forges a Claude record: still text, so its own
    # failures and corrections count through the fallback.
    "r16f": [dump({"type": "user", "message": {"content": "fixture"}})]
    + [f"fixture build line {i}\nExit code 1" for i in range(400)] + ["fixture that's wrong, revert that"],
    # Claude transcripts whose first line is blank, or carries a byte-order mark.
    "r16g": [""] + refusals3 + [say("fixture long " + "y" * 6000)],
    "r16gb": ["\ufeff" + refusals3[0]] + refusals3[1:] + [say("fixture long " + "y" * 6000)],
    # A small text log whose tail echoes two Claude compact_boundary records.
    "r16h": ["fixture plain-text log line", boundary(), boundary(), "fixture that's wrong, revert that"],
    # A first record over 8 MiB: its key prefix decides.
    "r16i": [dump({"sessionId": "fixture", "type": "user",
                   "message": {"role": "user", "content": "fixture " + "q" * (9 << 20)}})]
    + refusals3 + [say("fixture long " + "y" * 6000)],
    # A bounded tail of blank lines: the counts come from the whole file.
    "r16d": refusals3 + ["" for _ in range(5000)],
    "r21": pad(8192) + refusals3 + pad(8192),
    "r22": [user([refusal(i, msg="BLOCKED: fixture deny")]) for i in (1, 2, 3)],
    # A cut at 8 MiB that lands on whitespace, and an unbounded tail whose only line has a BOM.
    "r16j": [dump({"sessionId": "fixture", "type": "user",
                   "message": {"role": "user", "content": "fixture " + " " * (9 << 20)}})]
    + [boundary(), boundary()],
    "r16k": ["\ufeff" + boundary()],
    # An unbounded pretooluse token between PreToolUse and deny does not end the gap.
    "r23c": [user([result(i, "PreToolUse hook (pretooluse_guard.sh): deny", False)]) for i in (1, 2, 3)],
    # is_error true admits the line past the prefilter, so only the deny guard decides.
    "r23": [user([result(i, "PreToolU\u017fe fixture deny")]) for i in (1, 2, 3)],
    # A first record over 8 MiB that is not Claude: its key prefix says so.
    "r16l": [dump({"type": "session_meta", "payload": "q" * (9 << 20)})] + [boundary(), boundary()],
    # A forged Claude first line over a log of typed non-Claude JSON and text.
    "r16n": [dump({"type": "user", "sessionId": "fixture", "message": {"content": "hi"}})]
    + ["Exit code: 1"] * 3 + ["ABANDONED_APPROACH: fixture"] * 3
    + [dump({"type": "log", "msg": "fixture ok"})] * 7,
    # A tie between Claude records and text lines.
    "r16o": [boundary(), "fixture build log: step one ok", boundary(), "fixture build log: step two ok"],
    # A `[` log prefix first, then Claude records.
    "r16p": ["[INFO] fixture boot", boundary(), boundary()],
    # Two 5 MiB typeless records exhaust the 8 MiB head budget before the Claude records.
    "r16q": [dump({"k": "q" * (5 << 20)}), dump({"k": "q" * (5 << 20)}), boundary(), boundary()],
    "r17": [user([refusal(i, msg="BLOCKED: fixture MARK")]) for i in (1, 2, 3)],
    "r20": [user([result(i, "Exit code 1\nfixture failure")], spaced=True) for i in (1, 2, 3)],
    "r19": [
        user([result(1, "fixture permission.rejected", None)]),
        user([result(2, "fixture SOLEUR_FLOOR_HALT", None)]),
        user([result(3, "pretooluse fixture DENY", None)]),
    ]
    + pad(8192),
}[case]
data = ("\n".join(lines) + "\n").encode("utf-8")
if case == "r17":
    data = data.replace(b"MARK", b"\xff")  # one invalid UTF-8 byte per record
with open(out, "wb") as fh:
    fh.write(data)
PY
gen() { python3 -I "$TMP/trgen.py" "$1" "$TMP/$1.jsonl"; }
# tri <file> <tool-failure-threshold> [NAME=VALUE...]: triage with every knob scrubbed,
# under a timeout (TRI_TO, default 60s); sets TR_OUT and TR_RC.
tri() {
  local f="$1" t="$2"; shift 2
  # A fixture missing from the gen loop must stop the suite, not read as a failed row.
  [[ -e "$f" ]] || { printf 'tri: missing fixture %s (add it to the gen loop)\n' "$f" >&2; exit 2; }
  TR_OUT="$(timeout -k 2 "${TRI_TO:-60}" env -u RETROSPECTIVE_TOOL_FAILURE_THRESHOLD \
    -u RETROSPECTIVE_COMPACTION_THRESHOLD -u RETROSPECTIVE_MAX_TRANSCRIPT_BYTES "$@" \
    bash "$TRIAGE_SUT" --transcript "$f" --tool-failure-threshold "$t" 2>"$f.err")"; TR_RC=$?
}
rationale_has() { grep -qF -- "$1" <<<"$(grep '^RATIONALE: ' <<<"$TR_OUT")"; }
# verdict <label> <status>: status 0 passes the row.
verdict() { if [[ "$2" -eq 0 ]]; then pass "$1"; else fail "$1" "rc=$TR_RC out=$TR_OUT"; fi; }
MAX4K=RETROSPECTIVE_MAX_TRANSCRIPT_BYTES=4096
# The R rows' own helpers get the instrument self-test the suite's pass/fail have: a
# verdict on a non-zero status must fail, and rationale_has must read only RATIONALE.
helper_self_test() {
  local bp="$passes" bf="$fails" saved="${TR_OUT:-}" rc=0
  verdict "helper-fail" 1 >/dev/null
  verdict "helper-pass" 0 >/dev/null
  [[ $((fails - bf)) -eq 1 && $((passes - bp)) -eq 1 ]] || rc=1
  TR_OUT=$'SIGNALS_MATCHED: fixture_sig\nRATIONALE: fixture_count=1.'
  rationale_has 'fixture_count=1' || rc=1
  ! rationale_has 'fixture_absent' || rc=1
  ! rationale_has 'fixture_sig' || rc=1
  passes="$bp"; fails="$bf"; TR_OUT="$saved"
  return "$rc"
}
helper_self_test || { printf 'R-row helper self-test failed\n' >&2; exit 1; }
for c in r1 r2a r2two r3 r4 r5 r6 r7a r7b r7d r7e r8 r10 r13 r14 r15 r16 r16b r16c r16d r16e r16f r16g r16gb r16h r16i r16j r16k r17 r19 r20 r21 r22 r23 r23c r16l r16n r16o r16p r16q; do
  gen "$c" || { echo "trgen failed for $c" >&2; exit 2; }
done
[[ "$(wc -c < "$TMP/r1.jsonl")" -gt 2202010 ]] || { echo "r1 fixture under 2.1 MiB" >&2; exit 2; }

tri "$TMP/r1.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && grep -qx 'SIGNALS_MATCHED: tool_failure,compaction' <<<"$TR_OUT" \
  && rationale_has 'tool_failures=17>=3(of_which_hook_refusals=15)' && rationale_has 'compactions=10>=2' \
  && ! rationale_has 'count=tail-only' && [[ ! -s "$TMP/r1.jsonl.err" ]] && ! has_fmt; }
verdict "R1 refusals, exit failures and 10 compactions before a 2.1 MiB tail fire tool_failure,compaction" $?

tri "$TMP/r2a.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure; }
verdict "R2a Bash, Write and MCP hook refusals fire tool_failure at 3" $?
tri "$TMP/r2two.jsonl" 2
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure; }
verdict "R2b two hook refusals fire tool_failure at threshold 2" $?
tri "$TMP/r2two.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && ! has_sig tool_failure; }
verdict "R2c two hook refusals do not fire tool_failure at threshold 3" $?

tri "$TMP/r3.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && ! has_sig tool_failure; }
verdict "R3 the refusal form in non-error results does not fire tool_failure" $?
tri "$TMP/r4.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && ! has_sig tool_failure; }
verdict "R4 the refusal form mid-line does not fire tool_failure" $?
tri "$TMP/r5.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && grep -q '"is_error": true' "$TMP/r5.jsonl"; }
verdict "R5 spaced JSON with list-form refusal content fires tool_failure" $?
tri "$TMP/r6.jsonl" 3 "$MAX4K"
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && ! has_fmt; }
verdict "R6 [FAIL] results before a 4 KiB tail bound fire tool_failure" $?

tri "$TMP/r7a.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && ! has_sig compaction; }
verdict "R7a one compact_boundary does not fire compaction" $?
tri "$TMP/r7b.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && has_sig compaction && rationale_has 'compactions=2>=2'; }
verdict "R7b two compact_boundary records (one spaced, extra keys) fire compaction" $?
tri "$TMP/r7b.jsonl" 3 RETROSPECTIVE_COMPACTION_THRESHOLD=3
{ [[ "$TR_RC" -eq 0 ]] && ! has_sig compaction; }
verdict "R7c RETROSPECTIVE_COMPACTION_THRESHOLD=3 holds two boundaries below the threshold" $?
tri "$TMP/r7d.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && ! has_sig compaction; }
verdict "R7d compact_boundary as a value or on a user record does not count" $?
tri "$TMP/r7e.jsonl" 3 "$MAX4K"
{ [[ "$TR_RC" -eq 0 ]] && has_sig compaction; }
verdict "R7e boundaries before a 4 KiB tail bound fire compaction" $?
# R7f: a bad compaction value warns and falls back to 2; it must not exit and silence the
# other signals, because the Stop hook swallows the exit status.
r7f_ok=0
for v in 0 abc; do
  tri "$TMP/r7b.jsonl" 3 RETROSPECTIVE_COMPACTION_THRESHOLD="$v"
  { [[ "$TR_RC" -eq 0 ]] && has_sig compaction && rationale_has 'compactions=2>=2' \
    && [[ "$(grep -c 'RETROSPECTIVE_COMPACTION_THRESHOLD must be an integer >= 1; using 2' "$TMP/r7b.jsonl.err")" -eq 1 ]]; } || r7f_ok=1
done
verdict "R7f RETROSPECTIVE_COMPACTION_THRESHOLD=0 and =abc warn once and use 2" "$r7f_ok"
r7g_ok=0
for v in 0 abc; do
  tri "$TMP/r2a.jsonl" "$v"
  { [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && rationale_has 'tool_failures=3>=3' \
    && grep -q 'tool-failure threshold must be an integer >= 1; using 3' "$TMP/r2a.jsonl.err"; } || r7g_ok=1
done
verdict "R7g a tool-failure threshold of 0 or abc warns and uses 3" "$r7g_ok"
tri "$TMP/r2a.jsonl" 3 RETROSPECTIVE_MAX_TRANSCRIPT_BYTES=abc
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure \
  && grep -q 'RETROSPECTIVE_MAX_TRANSCRIPT_BYTES must be an integer' "$TMP/r2a.jsonl.err"; }
verdict "R7h a non-integer RETROSPECTIVE_MAX_TRANSCRIPT_BYTES warns and still scores" $?

tri "$TMP/r8.jsonl" 3 "$MAX4K"
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure; }
verdict "R8 refusals before a 4 KiB tail bound fire tool_failure" $?

printf 'compact boundary subtype=compact_boundary\ncompact boundary subtype=compact_boundary\n' > "$TMP/r9.txt"
tri "$TMP/r9.txt" 3
{ [[ "$TR_RC" -eq 0 ]] && has_fmt && ! has_sig compaction; }
verdict "R9 a non-Claude transcript never fires compaction" $?

TRI_TO=20 tri "$TMP/r10.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && ! has_sig tool_failure; }
verdict "R10 a 200,000-character PreToolUse: line without hook error: stays linear and clean" $?

printf 'PreToolUse:Bash hook error: BLOCKED: fixture %s\n' 1 2 3 > "$TMP/r11.txt"
tri "$TMP/r11.txt" 3
{ [[ "$TR_RC" -eq 0 ]] && has_fmt && has_sig tool_failure; }
verdict "R11 the whole-text fallback counts hook refusal lines" $?

tri "$TMP/r13.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure; }
verdict "R13 a refusal in the second tool_result block of a record counts" $?
tri "$TMP/r14.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && no_signals && ! has_fmt; }
verdict "R14 a clean 2.1 MiB Claude transcript stays none" $?
tri "$TMP/r15.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure; }
verdict "R15 refusals in isSidechain records count" $?
tri "$TMP/r16.jsonl" 3 "$MAX4K"
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && ! has_fmt; }
verdict "R16 a fragment-only tail still selects the Claude arm and counts refusals" $?
tri "$TMP/r16b.jsonl" 3 "$MAX4K"
{ [[ "$TR_RC" -eq 0 ]] && no_signals && ! has_fmt; }
verdict "R16b a clean Claude transcript with a fragment-only tail stays none on the Claude arm" $?
tri "$TMP/r16c.jsonl" 3 "$MAX4K"
{ [[ "$TR_RC" -eq 0 ]] && has_fmt && ! has_sig compaction && has_sig operator_correction; }
verdict "R16c a plain-text log that printed Claude records is not Claude and never fires compaction" $?
tri "$TMP/r16d.jsonl" 3 "$MAX4K"
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && ! has_fmt; }
verdict "R16d a bounded tail of blank lines still counts the whole file" $?
tri "$TMP/r16e.jsonl" 3 "$MAX4K"
{ [[ "$TR_RC" -eq 0 ]] && has_fmt && ! has_sig compaction; }
verdict "R16e a JSONL transcript whose first record is not Claude stays unrecognized" $?
tri "$TMP/r16f.jsonl" 3 "$MAX4K"
{ [[ "$TR_RC" -eq 0 ]] && has_fmt && has_sig tool_failure && has_sig operator_correction; }
verdict "R16f a text log whose first line forges a Claude record stays text" $?
r16g_ok=0
for c in r16g r16gb; do
  tri "$TMP/$c.jsonl" 3 "$MAX4K"
  { [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && ! has_fmt; } || r16g_ok=1
done
verdict "R16g a blank or byte-order-marked first line still reads as Claude" "$r16g_ok"
tri "$TMP/r16h.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && has_fmt && ! has_sig compaction && has_sig operator_correction; }
verdict "R16h a small text log echoing Claude records in its tail stays text" $?
tri "$TMP/r16i.jsonl" 3 "$MAX4K"
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && ! has_fmt && [[ "$(head -c 9437184 "$TMP/r16i.jsonl" | wc -l)" -eq 0 ]]; }
verdict "R16i a first record over 8 MiB is recognised by its key prefix" $?
tri "$TMP/r16j.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && has_sig compaction && ! has_fmt; }
verdict "R16j a first record cut at 8 MiB on whitespace is still recognised" $?
tri "$TMP/r16k.jsonl" 3 RETROSPECTIVE_COMPACTION_THRESHOLD=1
{ [[ "$TR_RC" -eq 0 ]] && has_sig compaction && ! has_fmt && [[ "$(head -c 3 "$TMP/r16k.jsonl" | od -An -tx1 | tr -d ' ')" == efbbbf ]]; }
verdict "R16k an unbounded tail whose first line carries a BOM reads as Claude" $?
tri "$TMP/r16l.jsonl" 3 "$MAX4K"
{ [[ "$TR_RC" -eq 0 ]] && has_fmt && ! has_sig compaction; }
verdict "R16l a first record over 8 MiB whose key prefix is not Claude is not Claude" $?
# A clean session caught mid-write: the unterminated last line casts no vote.
python3 -I -c 'import json, sys
say = {"type": "assistant", "sessionId": "fixture", "message": {"role": "assistant", "content": [{"type": "text", "text": "fixture long " + "y" * 6000 + " you missed it, stop and revert that."}]}}
sys.stdout.write(json.dumps(say) + "\n" + json.dumps(say)[:3000])' > "$TMP/r16m.jsonl"
tri "$TMP/r16m.jsonl" 3 "$MAX4K"
{ [[ "$TR_RC" -eq 0 ]] && no_signals && ! has_fmt && [[ "$(tail -c 1 "$TMP/r16m.jsonl")" != "" ]]; }
verdict "R16m a mid-write last record casts no format vote" $?
tri "$TMP/r16n.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && has_fmt && has_sig tool_failure && has_sig abandoned_approach; }
verdict "R16n a forged first line over typed non-Claude JSON and text stays text" $?
tri "$TMP/r16o.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && has_fmt && ! has_sig compaction; }
verdict "R16o a tie between Claude records and text lines is not Claude" $?
tri "$TMP/r16p.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && has_fmt && ! has_sig compaction; }
verdict "R16p a [ log prefix first is not Claude" $?
tri "$TMP/r16q.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && has_fmt && ! has_sig compaction; }
verdict "R16q the head scan stops at its 8 MiB budget" $?
tri "$TMP/r17.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && LC_ALL=C grep -q $'\xff' "$TMP/r17.jsonl"; }
verdict "R17 refusals carrying an invalid UTF-8 byte count" $?

# R19: each ungated marker alone (no is_error key) before the tail bound counts, so every
# arm of the whole-file pass's byte prefilter is load-bearing (deny in any case).
tri "$TMP/r19.jsonl" 3 "$MAX4K"
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && rationale_has 'tool_failures=3>=3' \
  && ! rationale_has 'hook_refusals'; }
verdict "R19 permission.rejected, SOLEUR_FLOOR_HALT and a lower-case pretooluse deny count before the tail" $?
# R20: spaced "is_error": true on exit-code results (no marker for another arm to admit).
tri "$TMP/r20.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && grep -q '"is_error": true' "$TMP/r20.jsonl"; }
verdict "R20 spaced is_error true exit-code results count" $?
# R21: failures past the first tail-sized block and before the tail; a pass that read
# only the file's head would miss them.
tri "$TMP/r21.jsonl" 3 "$MAX4K"
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && ! has_fmt; }
verdict "R21 refusals mid-file, outside both the head and the tail, count" $?
# R22: a refusal whose text also matches the deny arm counts once, not once per arm.
tri "$TMP/r22.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && rationale_has 'tool_failures=3>=3(of_which_hook_refusals=3)'; }
verdict "R22 a refusal matching two arms counts once" $?
# R23: the deny arm folds ASCII case only, so its byte prefilter is a necessary condition.
tri "$TMP/r23.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && ! has_sig tool_failure && ! has_fmt && grep -q 'PreToolUſe' "$TMP/r23.jsonl" \
  && grep -q '"is_error":true' "$TMP/r23.jsonl"; }
verdict "R23a PreToolUſe (U+017F) deny on an error result does not count on the Claude arm" $?
printf 'PreToolUſe fixture deny %s\n' 1 2 3 > "$TMP/r23.txt"
tri "$TMP/r23.txt" 3
{ [[ "$TR_RC" -eq 0 ]] && has_fmt && ! has_sig tool_failure; }
verdict "R23b PreToolUſe (U+017F) deny does not count in the text fallback" $?
tri "$TMP/r23c.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && ! has_fmt && ! grep -q '"is_error":true' "$TMP/r23c.jsonl"; }
verdict "R23c an unbounded pretooluse token inside the deny gap does not end it" $?
# R24: python3 -I, so a module in the caller's directory cannot shadow the stdlib.
mkdir -p "$TMP/r24"
printf 'print("R24-SHADOWED")\nraise SystemExit(0)\n' > "$TMP/r24/datetime.py"
R24_OUT="$(cd "$TMP/r24" && timeout -k 2 60 env -u RETROSPECTIVE_MAX_TRANSCRIPT_BYTES -u PYTHONSAFEPATH -u PYTHONPATH bash "$TRIAGE_SUT" --transcript "$TMP/r2a.jsonl" --tool-failure-threshold 3 2>&1)"
{ ! grep -q R24-SHADOWED <<<"$R24_OUT" && grep -qx 'SIGNALS_MATCHED: tool_failure' <<<"$R24_OUT"; }
verdict "R24 a datetime.py in the working directory does not shadow the stdlib" $?

mkfifo "$TMP/r18.fifo"
TRI_TO=10 tri "$TMP/r18.fifo" 3
{ [[ "$TR_RC" -eq 0 ]] && no_signals && ! has_fmt && rationale_has 'Inconclusive:' && rationale_has 'read=failed' \
  && grep -q 'triage-session: warning: transcript is not a regular file' "$TMP/r18.fifo.err"; }
verdict "R18a a FIFO transcript is refused without blocking, as inconclusive" $?
ln -s "$TMP/r1.jsonl" "$TMP/r18-link.jsonl"
tri "$TMP/r18-link.jsonl" 3
{ [[ "$TR_RC" -eq 0 ]] && no_signals && ! has_fmt && rationale_has 'read=failed'; }
verdict "R18b a symlinked transcript is refused, as inconclusive" $?
TR_OUT="$(bash "$TRIAGE_SUT" --transcript "$TMP/r25-absent.jsonl" 2>"$TMP/r25.err")"; TR_RC=$?
{ [[ "$TR_RC" -eq 0 ]] && no_signals && rationale_has 'Inconclusive:' && rationale_has 'read=failed' \
  && ! rationale_has 'Clean session' && grep -q 'transcript unreadable (ENOENT)' "$TMP/r25.err"; }
verdict "R25 a missing transcript is inconclusive, not clean" $?
tri "$TMP/r2a.jsonl" 3 RETROSPECTIVE_DURATION_THRESHOLD_SEC=0
{ [[ "$TR_RC" -eq 0 ]] && has_sig tool_failure && ! grep -q 'duration threshold' "$TMP/r2a.jsonl.err"; }
verdict "R7i a duration threshold of 0 is accepted" $?

# RS1-RS3 (ja-wf-03, CTO ruling T3): work resumed after the seal. The ledger stores no
# seal state; triage computes it. A sealed ledger whose last resume entry has no
# resealed_at ends before the run did -> run_health_resumed_after_seal. A closed last
# entry is a detail only. The ledgers come from the REAL writer.
RS_RUN="$TMP/rs-run"
for ph in 0d 1-2 3 8; do
  bash "$RH_EMIT" --run-dir "$RS_RUN" --run-id fixture-rs --branch feat-fixture --harness fixture \
    --phase "$ph" --status completed >/dev/null 2>"$TMP/rs-emit.err"
done
bash "$RH_EMIT" --run-dir "$RS_RUN" --status completed --seal >/dev/null 2>>"$TMP/rs-emit.err"
bash "$RH_EMIT" --run-dir "$RS_RUN" --phase review --status started >/dev/null 2>>"$TMP/rs-emit.err"
rs_shape=0
python3 - "$RS_RUN/run_health.json" <<'PY' && rs_shape=1
import json, sys
d = json.load(open(sys.argv[1]))
r = d.get("resumes") or []
sys.exit(0 if d.get("sealed") is True and len(r) == 1 and "resealed_at" not in r[0] else 1)
PY
TR_OUT="$(bash "$TRIAGE_SUT" --run-dir "$RS_RUN" 2>"$TMP/rs1.err")"; TR_RC=$?
if [[ "$rs_shape" -eq 1 && "$TR_RC" -eq 0 ]] && has_sig run_health_resumed_after_seal && warrants_true; then
  pass "RS1 a sealed ledger with an open resume entry fires run_health_resumed_after_seal"
else
  fail "RS1 a sealed ledger with an open resume entry fires run_health_resumed_after_seal" "shape=$rs_shape rc=$TR_RC out=$TR_OUT"
fi
# RS3: mid-session (--live-run) an open resume is in flight, like an unsealed ledger.
TR_OUT="$(bash "$TRIAGE_SUT" --run-dir "$RS_RUN" --live-run 2>"$TMP/rs3.err")"; TR_RC=$?
if [[ "$rs_shape" -eq 1 && "$TR_RC" -eq 0 ]] && warrants_false && no_signals; then
  pass "RS3 --live-run suppresses run_health_resumed_after_seal on an in-flight resume"
else
  fail "RS3 --live-run suppresses run_health_resumed_after_seal on an in-flight resume" "shape=$rs_shape rc=$TR_RC out=$TR_OUT"
fi
bash "$RH_EMIT" --run-dir "$RS_RUN" --status completed --seal >/dev/null 2>>"$TMP/rs-emit.err"
TR_OUT="$(bash "$TRIAGE_SUT" --run-dir "$RS_RUN" 2>"$TMP/rs2.err")"; TR_RC=$?
if [[ "$TR_RC" -eq 0 ]] && warrants_false && no_signals && rationale_has 'resealed=1'; then
  pass "RS2 a resealed ledger fires no signal and names resealed=1"
else
  fail "RS2 a resealed ledger fires no signal and names resealed=1" "rc=$TR_RC out=$TR_OUT"
fi

echo "passes=$passes fails=$fails"
# Without set -e a bare pin line never gates: only the last command sets the exit status.
# 179 = 176 + RS1-RS3 (resume after seal).
[[ "$passes" -eq 179 && "$fails" -eq 0 ]]
