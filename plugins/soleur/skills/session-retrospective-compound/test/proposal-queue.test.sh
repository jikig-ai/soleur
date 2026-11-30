#!/usr/bin/env bash
# Tests for triage-session.sh (#12575), proposal-queue.sh (#12578), and cross-harness session-end triggers (#12577).

set -uo pipefail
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
trap 'rm -rf "$TMP"' EXIT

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
  && printf '%s\n' "$OUT2" | grep -q '^WARRANTS_DEEP_ANALYSIS: false$' \
  && printf '%s\n' "$OUT2" | grep -q '^SIGNALS_MATCHED: none$'; then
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
  && printf '%s\n' "$OUT3" | grep -q '^WARRANTS_DEEP_ANALYSIS: true$' \
  && printf '%s\n' "$OUT3" | grep -q 'run_health_non_clean'; then
  pass "Signal 1 (run_health_non_clean) triggers WARRANTS_DEEP_ANALYSIS: true"
else
  fail "Signal 1 (run_health_non_clean) triggers WARRANTS_DEEP_ANALYSIS: true" "rc=$rc out=$OUT3"
fi

# Case 4: Signal 2 (operator_correction >= 1) -> WARRANTS_DEEP_ANALYSIS: true
CORR_TR="$TMP/corr-transcript.txt"
printf 'User: Stop and revert that — wrong file edited.\nAssistant: Reverting now.\n' > "$CORR_TR"
OUT4="$(bash "$TRIAGE_SUT" --transcript "$CORR_TR" 2>"$TMP/t4.err")"; rc=$?
if [[ "$rc" -eq 0 ]] \
  && printf '%s\n' "$OUT4" | grep -q '^WARRANTS_DEEP_ANALYSIS: true$' \
  && printf '%s\n' "$OUT4" | grep -q 'operator_correction'; then
  pass "Signal 2 (operator_correction) triggers WARRANTS_DEEP_ANALYSIS: true"
else
  fail "Signal 2 (operator_correction) triggers WARRANTS_DEEP_ANALYSIS: true" "rc=$rc out=$OUT4"
fi

# Case 5: Signal 3 (tool_failure >= 2 threshold; 1 failure stays false)
TF1_TR="$TMP/tf1-transcript.txt"
TF2_TR="$TMP/tf2-transcript.txt"
printf 'Tool output:\nExit code: 1\n' > "$TF1_TR"
printf 'Tool output 1:\nExit code: 1\nTool output 2:\npermission.rejected: guard denied\n' > "$TF2_TR"
OUT5A="$(bash "$TRIAGE_SUT" --transcript "$TF1_TR" 2>/dev/null)"
OUT5B="$(bash "$TRIAGE_SUT" --transcript "$TF2_TR" 2>/dev/null)"
if printf '%s\n' "$OUT5A" | grep -q '^WARRANTS_DEEP_ANALYSIS: false$' \
  && printf '%s\n' "$OUT5B" | grep -q '^WARRANTS_DEEP_ANALYSIS: true$' \
  && printf '%s\n' "$OUT5B" | grep -q 'tool_failure'; then
  pass "Signal 3 (tool_failure >= 2) triggers at 2 failures and stays false at 1"
else
  fail "Signal 3 (tool_failure >= 2) triggers at 2 failures and stays false at 1" "5A=$OUT5A 5B=$OUT5B"
fi

# Case 6: Signal 4 (abandoned_approach via phase_prompts/*.attempt-2.md) -> WARRANTS_DEEP_ANALYSIS: true
AB_RUN="$TMP/run-abandoned"
mkdir -p "$AB_RUN/phase_prompts"
cp "$CLEAN_RUN/run_health.json" "$AB_RUN/run_health.json"
printf 'retry prompt' > "$AB_RUN/phase_prompts/3.attempt-2.md"
OUT6="$(bash "$TRIAGE_SUT" --run-dir "$AB_RUN" 2>"$TMP/t6.err")"; rc=$?
if [[ "$rc" -eq 0 ]] \
  && printf '%s\n' "$OUT6" | grep -q '^WARRANTS_DEEP_ANALYSIS: true$' \
  && printf '%s\n' "$OUT6" | grep -q 'abandoned_approach'; then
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
  && printf '%s\n' "$OUT7" | grep -q '^WARRANTS_DEEP_ANALYSIS: true$' \
  && printf '%s\n' "$OUT7" | grep -q 'long_duration'; then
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
  && printf '%s\n' "$SHOW_OUT" | grep -q 'heal-skill' \
  && printf '%s\n' "$SHOW_OUT" | grep -q 'eval_gate_required: true' \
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
  && printf '%s\n' "$STOP_OUT20" | grep -q '"decision": "block"' \
  && printf '%s\n' "$STOP_OUT20" | grep -q 'soleur:session-retrospective-compound'; then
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

echo "passes=$passes fails=$fails"
[[ "$passes" -eq 25 ]]
[[ "$fails" -eq 0 ]]
