#!/usr/bin/env bash
# Tests for plugins/soleur/skills/session-retrospective-compound/scripts/retrospective-redact.sh (#12576)

set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_DIR="$(cd "$DIR/.." && pwd)"
SUT="$SKILL_DIR/scripts/retrospective-redact.sh"
REDACT_ENGINE="$SKILL_DIR/../incident/scripts/redact-engine.py"

TMP="$(mktemp -d -t retroredact.XXXXXXXX)" || { echo "mktemp failed" >&2; exit 2; }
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

# Synthesize secret-shaped tokens at runtime via concatenation (cq-test-fixtures-synthesized-only)
TOK_DOPPLER="dp.st."$(printf 'a1b2c3d4e5f6g7h8i9j0k1l2')
TOK_DOPPLER2="dp.pt."$(printf 'z9y8x7w6v5u4t3s2r1q0p9o8')
TOK_ANT="sk-ant-api03-"$(printf 'A1B2C3D4E5F6G7H8I9J0K1L2M3N4O5P6Q7R8')
TOK_OAI="sk-proj-"$(printf 'M1N2O3P4Q5R6S7T8U9V0W1X2Y3Z4')
TOK_SOLEUR="sk-soleur-"$(printf 'S1o2l3e4u5r6B7y8o9k0K1e2y3')
TOK_GHP="ghp_"$(printf '1234567890abcdefghijklmnopqrstuvwx')
TOK_GHPAT="github_pat_"$(printf '11ABCDEF0123456789_abcdefghijklmnopqrstuvwx')
TOK_STRIPE="sk_""live_"$(printf '0123456789abcdefghijklmn')
TOK_WHSEC="whsec_"$(printf '0123456789abcdefghijklmn')
TOK_ACCT="acct_"$(printf '0123456789abcdef')
TOK_CUS="cus_"$(printf '0123456789abcd')
TOK_SBP="sbp_"$(printf '0123456789abcdefghijklmnopqrst')
TOK_SBSEC="sb_secret_"$(printf '0123456789abcdefghijklmnopqrst')
TOK_JWT="eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0."$(printf 'SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c')
TOK_SLACK="xoxb-"$(printf '123456789012-1234567890123-AbCdEfGhIjKlMnOpQrStUvWx')
TOK_AWS="AKIA$(printf 'IOSFODNN7EXAMPLE')"
TOK_PG="postgres://dbadmin:$(printf 'SuperSecretPw99')@db.internal:5432/app"
TOK_BEARER="Authorization: Bearer $(printf 'BearerSecretTokenValue1234567890')"
TOK_ENV="ANTHROPIC_API_KEY="$(printf 'env_secret_value_987654321')
TOK_LINEAR="https://uploads.linear.app/TEST-FIXTURE-NOT-REAL/screenshot-token.png?signature=abcd"
TOK_EMAIL="jane.roe@example.invalid"
TOK_IPV4="198.51.100.42"
TOK_UUID="550e8400-e29b-41d4-a716-446655440000"
TOK_CF="AbCdEfGhIjKlMnOpQrStUvWxYz0123456789_-Ab"
TOK_PEM_HDR="-----BEGIN ""RSA PRIVATE KEY-----"
TOK_PEM_FTR="-----END ""RSA PRIVATE KEY-----"

# Case 1: Clean proposal (including non-canonical word "secret" in path and 40-char hex git SHA) passes
CLEAN_IN="$TMP/clean-in.md"
CLEAN_OUT="$TMP/clean-out.md"
cat > "$CLEAN_IN" <<'EOF'
# Proposal: Clarify docs/secret-handling.md reference
- status: pending-operator
- commit: 0123456789abcdef0123456789abcdef01234567
Update the pointer in docs/secret-handling.md to reference the redaction gate.
EOF
bash "$SUT" "$CLEAN_IN" "$CLEAN_OUT" 2>"$TMP/c1.err"; rc=$?
if [[ "$rc" -eq 0 && -f "$CLEAN_OUT" ]] \
  && grep -q 'docs/secret-handling.md' "$CLEAN_OUT" \
  && grep -q '0123456789abcdef0123456789abcdef01234567' "$CLEAN_OUT"; then
  pass "clean proposal with path word secret and 40-char hex SHA passes"
else
  fail "clean proposal with path word secret and 40-char hex SHA passes" "rc=$rc"
fi

# Case 2: Stdout mode (no output file arg) emits scrubbed text to stdout
STDOUT_TXT="$(bash "$SUT" "$CLEAN_IN" 2>"$TMP/c2.err")"; rc=$?
if [[ "$rc" -eq 0 ]] && grep -q 'docs/secret-handling.md' <<<"$STDOUT_TXT"; then
  pass "stdout mode prints verified text when output path omitted"
else
  fail "stdout mode prints verified text when output path omitted" "rc=$rc"
fi

# Case 3: Multi-secret & PII scrub across all 20+ pattern classes + Stage-2 redact-engine verification
DIRTY_IN="$TMP/dirty-in.md"
DIRTY_OUT="$TMP/dirty-out.md"
cat > "$DIRTY_IN" <<EOF
# Retrospective Proposal (pending-operator)
Two tokens on one line: $TOK_DOPPLER and $TOK_DOPPLER2
Anthropic: $TOK_ANT
OpenAI: $TOK_OAI
Soleur BYOK: $TOK_SOLEUR
GitHub: $TOK_GHP and $TOK_GHPAT
Stripe: $TOK_STRIPE $TOK_WHSEC $TOK_ACCT $TOK_CUS
Supabase: $TOK_SBP and $TOK_SBSEC
JWT: token_$TOK_JWT
Slack: $TOK_SLACK
AWS: $TOK_AWS
Database URL: $TOK_PG
Header: $TOK_BEARER
Env: $TOK_ENV
Generic: api_key: "GenericApiKeySecretValue12345"
Linear: $TOK_LINEAR
Contact: $TOK_EMAIL from $TOK_IPV4 (session $TOK_UUID)
Cloudflare: $TOK_CF
$TOK_PEM_HDR
MIIEowIBAAKCAQEA0123456789abcdef
$TOK_PEM_FTR
EOF
bash "$SUT" --input "$DIRTY_IN" --output "$DIRTY_OUT" --mode file 2>"$TMP/c3.err"; rc=$?
python3 "$REDACT_ENGINE" "$DIRTY_OUT" >"$TMP/c3.engine.out" 2>"$TMP/c3.engine.err"; eng_rc=$?
if [[ "$rc" -eq 0 && "$eng_rc" -eq 0 && -f "$DIRTY_OUT" ]] \
  && grep -q '\[REDACTED\]' "$DIRTY_OUT" \
  && grep -q '\[linear-image: REDACTED\]' "$DIRTY_OUT" \
  && ! grep -qF "$TOK_DOPPLER" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_DOPPLER2" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_ANT" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_OAI" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_SOLEUR" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_GHP" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_GHPAT" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_STRIPE" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_WHSEC" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_ACCT" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_CUS" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_SBP" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_SBSEC" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_JWT" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_SLACK" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_AWS" "$DIRTY_OUT" \
  && ! grep -qF "SuperSecretPw99" "$DIRTY_OUT" \
  && ! grep -qF "BearerSecretTokenValue1234567890" "$DIRTY_OUT" \
  && ! grep -qF "env_secret_value_987654321" "$DIRTY_OUT" \
  && ! grep -qF "GenericApiKeySecretValue12345" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_EMAIL" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_IPV4" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_UUID" "$DIRTY_OUT" \
  && ! grep -qF "$TOK_CF" "$DIRTY_OUT"; then
  pass "scrubs all 20+ secret/PII/URL/Bearer classes and passes Stage-2 redact-engine.py"
else
  fail "scrubs all 20+ secret/PII/URL/Bearer classes and passes Stage-2 redact-engine.py" "rc=$rc eng_rc=$eng_rc err=$(cat "$TMP/c3.err" "$TMP/c3.engine.out" 2>/dev/null)"
fi

# Case 4: Missing input file exits non-zero (2) and writes no output file
MISSING_OUT="$TMP/missing-out.md"
bash "$SUT" "$TMP/no-such-input.md" "$MISSING_OUT" 2>"$TMP/c4.err"; rc=$?
if [[ "$rc" -eq 2 && ! -e "$MISSING_OUT" ]]; then
  pass "missing input file fails closed (exit 2) with no output"
else
  fail "missing input file fails closed (exit 2) with no output" "rc=$rc"
fi

# Case 5: Empty input file (0 bytes) fails closed (exit 2) and writes no output
EMPTY_IN="$TMP/empty-in.md"
EMPTY_OUT="$TMP/empty-out.md"
: > "$EMPTY_IN"
bash "$SUT" "$EMPTY_IN" "$EMPTY_OUT" 2>"$TMP/c5.err"; rc=$?
if [[ "$rc" -eq 2 && ! -e "$EMPTY_OUT" ]]; then
  pass "empty input file fails closed (exit 2) with no output"
else
  fail "empty input file fails closed (exit 2) with no output" "rc=$rc"
fi

# Case 6: Symlink input file is refused fail-closed (exit 2)
SYM_IN="$TMP/sym-in.md"
SYM_OUT="$TMP/sym-out.md"
ln -s "$CLEAN_IN" "$SYM_IN"
bash "$SUT" "$SYM_IN" "$SYM_OUT" 2>"$TMP/c6.err"; rc=$?
if [[ "$rc" -eq 2 && ! -e "$SYM_OUT" ]]; then
  pass "symlink input file is refused fail-closed (exit 2)"
else
  fail "symlink input file is refused fail-closed (exit 2)" "rc=$rc"
fi

# Case 7: Symlink output file is refused fail-closed (exit 2) and target untouched
SYM_TARGET="$TMP/sym-target.md"
SYM_DEST="$TMP/sym-dest.md"
printf 'keep-original\n' > "$SYM_TARGET"
ln -s "$SYM_TARGET" "$SYM_DEST"
bash "$SUT" "$CLEAN_IN" "$SYM_DEST" 2>"$TMP/c7.err"; rc=$?
if [[ "$rc" -eq 2 && "$(cat "$SYM_TARGET")" == "keep-original" ]]; then
  pass "symlink output path is refused fail-closed and target preserved"
else
  fail "symlink output path is refused fail-closed and target preserved" "rc=$rc"
fi

# Case 8: Binary input containing NUL byte (\x00) is refused fail-closed (exit 2)
BIN_IN="$TMP/bin-in.md"
BIN_OUT="$TMP/bin-out.md"
python3 -c 'import sys; sys.stdout.buffer.write(b"# Proposal\n\x00binary-payload\n")' > "$BIN_IN"
bash "$SUT" "$BIN_IN" "$BIN_OUT" 2>"$TMP/c8.err"; rc=$?
if [[ "$rc" -eq 2 && ! -e "$BIN_OUT" ]]; then
  pass "binary NUL-byte input fails closed (exit 2) with no output"
else
  fail "binary NUL-byte input fails closed (exit 2) with no output" "rc=$rc"
fi

# Case 9: Oversize input (> REDACT_MAX_INPUT_BYTES) fails closed (exit 1)
OVER_IN="$TMP/over-in.md"
OVER_OUT="$TMP/over-out.md"
python3 -c 'print("# Proposal\n" + ("a" * 600))' > "$OVER_IN"
REDACT_MAX_INPUT_BYTES=256 bash "$SUT" "$OVER_IN" "$OVER_OUT" >"$TMP/c9.out" 2>"$TMP/c9.err"; rc=$?
if [[ "$rc" -eq 1 && ! -e "$OVER_OUT" ]]; then
  pass "oversize input exceeding REDACT_MAX_INPUT_BYTES fails closed (exit 1)"
else
  fail "oversize input exceeding REDACT_MAX_INPUT_BYTES fails closed (exit 1)" "rc=$rc"
fi

# Case 10: Stage-2 ADR-095 redact-engine.py catches base64-encoded secret and fails closed (exit 1)
B64_IN="$TMP/b64-in.md"
B64_OUT="$TMP/b64-out.md"
B64_PAYLOAD="$(printf 'token=%s\n' "$TOK_ANT" | base64 | tr -d '\n')"
printf '# Encoded payload proposal\nblob: %s\n' "$B64_PAYLOAD" > "$B64_IN"
bash "$SUT" "$B64_IN" "$B64_OUT" >"$TMP/c10.out" 2>"$TMP/c10.err"; rc=$?
if [[ "$rc" -eq 1 && ! -e "$B64_OUT" ]] && ! grep -qF "$TOK_ANT" "$TMP/c10.err" "$TMP/c10.out"; then
  pass "base64-encoded secret is caught by Stage-2 redact-engine.py and fails closed (exit 1)"
else
  fail "base64-encoded secret is caught by Stage-2 redact-engine.py and fails closed (exit 1)" "rc=$rc"
fi

# Case 11: --check-only fails closed (exit 1) on unredacted secret without modifying or writing output
CHK_OUT="$TMP/chk-out.md"
bash "$SUT" --check-only --input "$DIRTY_IN" --output "$CHK_OUT" >"$TMP/c11.out" 2>"$TMP/c11.err"; rc=$?
if [[ "$rc" -eq 1 && ! -e "$CHK_OUT" ]]; then
  pass "--check-only fails closed (exit 1) on unredacted input"
else
  fail "--check-only fails closed (exit 1) on unredacted input" "rc=$rc"
fi

# Case 12: --mode issue scrubs @username outside code spans while preserving `@keep_in_code`
ISS_IN="$TMP/issue-in.md"
ISS_OUT="$TMP/issue-out.md"
cat > "$ISS_IN" <<'EOF'
# New Component Proposal
Ping @octocat and @security-team about `@keep_in_code` and `user@inline` in the spec.
EOF
bash "$SUT" --mode issue --input "$ISS_IN" --output "$ISS_OUT" 2>"$TMP/c12.err"; rc=$?
# shellcheck disable=SC2016 # literal markdown backtick code span
if [[ "$rc" -eq 0 && -f "$ISS_OUT" ]] \
  && grep -q '@\[redacted-user\]' "$ISS_OUT" \
  && ! grep -q '@octocat' "$ISS_OUT" \
  && grep -q '`@keep_in_code`' "$ISS_OUT"; then
  pass "--mode issue scrubs @username mentions outside backtick code spans"
else
  fail "--mode issue scrubs @username mentions outside backtick code spans" "rc=$rc body=$(cat "$ISS_OUT" 2>/dev/null)"
fi

# Case 13: --mode learning requires YAML frontmatter (fails closed when absent, passes when present)
LRN_BAD="$TMP/learning-bad.md"
LRN_GOOD="$TMP/learning-good.md"
LRN_OUT="$TMP/learning-out.md"
printf '# Learning without frontmatter\nBody text.\n' > "$LRN_BAD"
cat > "$LRN_GOOD" <<'EOF'
---
title: Retrospective Learning Capture
date: 2026-11-28
category: workflow-patterns
tags: [retrospective]
---

# Learning
Body text.
EOF
bash "$SUT" --mode learning --input "$LRN_BAD" --output "$LRN_OUT" 2>"$TMP/c13a.err"; rc_bad=$?
bash "$SUT" --mode learning --input "$LRN_GOOD" --output "$LRN_OUT" 2>"$TMP/c13b.err"; rc_good=$?
if [[ "$rc_bad" -eq 1 && "$rc_good" -eq 0 && -f "$LRN_OUT" ]]; then
  pass "--mode learning enforces YAML frontmatter invariant fail-closed"
else
  fail "--mode learning enforces YAML frontmatter invariant fail-closed" "rc_bad=$rc_bad rc_good=$rc_good"
fi

# Case 14: --mode glossary requires bold term heading or pointer format
GLS_BAD="$TMP/glossary-bad.md"
GLS_GOOD="$TMP/glossary-good.md"
GLS_OUT="$TMP/glossary-out.md"
printf 'plain text with no term definition\n' > "$GLS_BAD"
# shellcheck disable=SC2016 # literal markdown backtick code span
printf -- '- **Sealed Ledger**: Defined in `plugins/soleur/skills/one-shot/references/run-health-schema.md`.\n' > "$GLS_GOOD"
bash "$SUT" --mode glossary --input "$GLS_BAD" --output "$GLS_OUT" 2>"$TMP/c14a.err"; rc_bad=$?
bash "$SUT" --mode glossary --input "$GLS_GOOD" --output "$GLS_OUT" 2>"$TMP/c14b.err"; rc_good=$?
if [[ "$rc_bad" -eq 1 && "$rc_good" -eq 0 && -f "$GLS_OUT" ]]; then
  pass "--mode glossary enforces term definition structure fail-closed"
else
  fail "--mode glossary enforces term definition structure fail-closed" "rc_bad=$rc_bad rc_good=$rc_good"
fi

# Case 15: Trailing value-taking flag without argument exits 2 within 2s
timeout 2 bash "$SUT" --input >"$TMP/c15.out" 2>"$TMP/c15.err"; rc=$?
if [[ "$rc" -eq 2 ]] && grep -q 'retrospective-redact: --input requires a value' "$TMP/c15.err"; then
  pass "trailing value flag without value exits 2"
else
  fail "trailing value flag without value exits 2" "rc=$rc"
fi

# Case 16: --discover self-test prints ok and exits 0
DISC_OUT="$(bash "$SUT" --discover 2>"$TMP/c16.err")"; rc=$?
if [[ "$rc" -eq 0 && "$DISC_OUT" == "ok" ]]; then
  pass "--discover prints ok and exits 0"
else
  fail "--discover prints ok and exits 0" "rc=$rc out=$DISC_OUT"
fi

# Case 17: POSIX portability — zero sed -i calls in retrospective-redact.sh
if [[ "$(grep -c 'sed -i' "$SUT" || true)" -eq 0 ]]; then
  pass "retrospective-redact.sh contains zero sed -i calls"
else
  fail "retrospective-redact.sh contains zero sed -i calls"
fi

# Case 18 (Guard 1 Mutation 1): mutating Stage-2 redact-engine.py invocation to true lets base64 secret slip (killed)
MUT1="$TMP/mut1-redact.sh"
if grep -q '# stage2-redact-engine' "$SUT"; then
  sed '/# stage2-redact-engine/s/.*/true # mutated/' "$SUT" > "$MUT1"
  chmod +x "$MUT1"
  ! cmp -s "$SUT" "$MUT1"
  mut_landed=$?
  SOLEUR_REDACT_ENGINE_PATH="$REDACT_ENGINE" bash "$MUT1" "$B64_IN" "$TMP/mut1-out.md" 2>/dev/null; mut_rc=$?
  if [[ "$mut_landed" -eq 0 && "$mut_rc" -eq 0 ]]; then
    pass "Guard 1 Mutation 1: Stage-2 redact-engine.py bypass mutant is detected (RED)"
  else
    fail "Guard 1 Mutation 1: Stage-2 redact-engine.py bypass mutant is detected (RED)" "landed=$mut_landed mut_rc=$mut_rc"
  fi
else
  fail "Guard 1 Mutation 1: # stage2-redact-engine marker present in SUT"
fi

# Case 19 (Guard 1 Mutation 2): mutating Stage-1 scrub loop to no-op is caught by Stage-2 redact-engine.py (exit 1)
MUT2="$TMP/mut2-redact.sh"
if grep -q '# stage1-scrub-apply' "$SUT"; then
  sed '/# stage1-scrub-apply/s/True/False/' "$SUT" > "$MUT2"
  chmod +x "$MUT2"
  ! cmp -s "$SUT" "$MUT2"
  mut_landed=$?
  SOLEUR_REDACT_ENGINE_PATH="$REDACT_ENGINE" bash "$MUT2" "$DIRTY_IN" "$TMP/mut2-out.md" 2>/dev/null; mut_rc=$?
  if [[ "$mut_landed" -eq 0 && "$mut_rc" -eq 1 && ! -e "$TMP/mut2-out.md" ]]; then
    pass "Guard 1 Mutation 2: Stage-1 scrub bypass is caught fail-closed by Stage-2 redact-engine.py"
  else
    fail "Guard 1 Mutation 2: Stage-1 scrub bypass is caught fail-closed by Stage-2 redact-engine.py" "landed=$mut_landed mut_rc=$mut_rc"
  fi
else
  fail "Guard 1 Mutation 2: # stage1-scrub-apply marker present in SUT"
fi

# Case 20 (Guard 1 Mutation 3): mutating Stage-1 substitution to count=1 fails closed on multi-secret line
MUT3="$TMP/mut3-redact.sh"
if grep -q '# stage1-sub-call' "$SUT"; then
  sed '/# stage1-sub-call/s/rx\.sub(repl, text)/rx.sub(repl, text, count=1)/' "$SUT" > "$MUT3"
  chmod +x "$MUT3"
  ! cmp -s "$SUT" "$MUT3"
  mut_landed=$?
  TWO_IN="$TMP/two-secrets.md"
  printf 'first=%s second=%s\n' "$TOK_DOPPLER" "$TOK_DOPPLER2" > "$TWO_IN"
  SOLEUR_REDACT_ENGINE_PATH="$REDACT_ENGINE" bash "$MUT3" "$TWO_IN" "$TMP/mut3-out.md" 2>/dev/null; mut_rc=$?
  if [[ "$mut_landed" -eq 0 && "$mut_rc" -eq 1 && ! -e "$TMP/mut3-out.md" ]]; then
    pass "Guard 1 Mutation 3: count=1 single-match mutant is caught fail-closed on multi-secret input"
  else
    fail "Guard 1 Mutation 3: count=1 single-match mutant is caught fail-closed on multi-secret input" "landed=$mut_landed mut_rc=$mut_rc"
  fi
else
  fail "Guard 1 Mutation 3: # stage1-sub-call marker present in SUT"
fi

# Case 21: a missing redact engine exits 2 and names the resolved path and the env var that sets it
MISSING_ENGINE="$TMP/missing-engine.py"
SOLEUR_REDACT_ENGINE_PATH="$MISSING_ENGINE" bash "$SUT" "$CLEAN_IN" "$TMP/c21-out.md" 2>"$TMP/c21.err"; rc=$?
if [[ "$rc" -eq 2 && ! -e "$TMP/c21-out.md" ]] && grep -qF "$MISSING_ENGINE" "$TMP/c21.err" \
  && grep -qF 'SOLEUR_REDACT_ENGINE_PATH' "$TMP/c21.err"; then
  pass "missing redact engine names the resolved path and SOLEUR_REDACT_ENGINE_PATH"
else
  fail "missing redact engine names the resolved path and SOLEUR_REDACT_ENGINE_PATH" "rc=$rc err=$(cat "$TMP/c21.err")"
fi

# Case 22: Post-quantum PEM private keys (ML-KEM-768 / ML-DSA-87) are scrubbed while cross-header PUBLIC KEY text passes
PQ_IN="$TMP/pq-in.md"
PQ_OUT="$TMP/pq-out.md"
PQ_KEM_HDR="-----BEGIN ""ML-KEM-768 PRIVATE KEY-----"
PQ_KEM_FTR="-----END ""ML-KEM-768 PRIVATE KEY-----"
PQ_DSA_HDR="-----BEGIN ""ML-DSA-87 PRIVATE KEY-----"
PQ_DSA_FTR="-----END ""ML-DSA-87 PRIVATE KEY-----"
PQ_CROSS="-----BEGIN ""PUBLIC KEY----- --- NOT A PRIVATE KEY-----"
cat > "$PQ_IN" <<EOF
# PQ Key Hygiene Proposal
$PQ_KEM_HDR
non-der-placeholder-line
$PQ_KEM_FTR
$PQ_DSA_HDR
non-der-placeholder-line
$PQ_DSA_FTR
Note: $PQ_CROSS
EOF
bash "$SUT" --input "$PQ_IN" --output "$PQ_OUT" --mode file 2>"$TMP/c22.err"; rc=$?
python3 "$REDACT_ENGINE" "$PQ_OUT" >"$TMP/c22.engine.out" 2>"$TMP/c22.engine.err"; eng_rc=$?
if [[ "$rc" -eq 0 && "$eng_rc" -eq 0 && -f "$PQ_OUT" ]] \
  && ! grep -qF "ML-KEM-768 PRIVATE KEY" "$PQ_OUT" \
  && ! grep -qF "ML-DSA-87 PRIVATE KEY" "$PQ_OUT" \
  && grep -qF -- "$PQ_CROSS" "$PQ_OUT"; then
  pass "scrubs ML-KEM-768 and ML-DSA-87 PEM private keys while preserving cross-header PUBLIC KEY text"
else
  fail "scrubs ML-KEM-768 and ML-DSA-87 PEM private keys while preserving cross-header PUBLIC KEY text" "rc=$rc eng_rc=$eng_rc body=$(cat "$PQ_OUT" 2>/dev/null)"
fi

echo "passes=$passes fails=$fails"
[[ "$passes" -eq 22 ]]
[[ "$fails" -eq 0 ]]
