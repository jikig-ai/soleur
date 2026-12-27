#!/usr/bin/env bash
# Tests for inngest-registry-probe.sh — the 2.0 pre-flight empty-registry probe
# for the Inngest dedicated-host cutover (#6178, ADR-100). Verifies it returns a
# single pure-JSON OBJECT {registry_empty, function_count, function_ids} on stdout
# (webhook combined-stream purity — the workflow jq-parses the body as an object),
# reports registry_empty correctly for empty vs non-empty registries, and FAILS
# LOUD (non-zero + stderr, never a false-clean empty registry) on a non-array
# `.data.functions` — a fetch failure / GraphQL error / unexpected shape.
#
# Test seam: INNGEST_PROBE_FUNCTIONS_FIXTURE (a /v0/gql functions-query response
# file) short-circuits the curl. No network, no inngest, no root.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="$SCRIPT_DIR/inngest-registry-probe.sh"

PASS=0
FAIL=0

assert_eq() {
  local desc="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then echo "  PASS: $desc"; PASS=$((PASS + 1));
  else echo "  FAIL: $desc"; echo "    expected: $expected"; echo "    actual:   $actual"; FAIL=$((FAIL + 1)); fi
}

# Build a /v0/gql `functions` query response. $1 = JSON array of ids.
make_functions() {
  jq -nc --argjson ids "$1" '{data:{functions:[ $ids[] | {id:.} ]}}'
}

# #6940 — build a /v0/gql `functions` response from FULL function objects
# ({id, slug, triggers:[{type,value}]}), the post-extension response shape.
# $1 = JSON array of function objects.
make_functions_full() {
  jq -nc --argjson fns "$1" '{data:{functions:$fns}}'
}

# --- Test 1: empty registry → registry_empty:true, function_count:0 ---
test_empty_registry() {
  echo "TEST: registry-probe — empty registry reports registry_empty:true count:0"
  local fixture; fixture=$(mktemp)
  make_functions '[]' > "$fixture"

  local out; out=$(INNGEST_PROBE_FUNCTIONS_FIXTURE="$fixture" bash "$TARGET")
  assert_eq "stdout is a single JSON object" "object" "$(echo "$out" | jq -r 'type')"
  assert_eq "registry_empty is true" "true" "$(echo "$out" | jq -r '.registry_empty')"
  assert_eq "function_count is 0" "0" "$(echo "$out" | jq -r '.function_count')"
  assert_eq "function_ids is empty array" "0" "$(echo "$out" | jq -r '.function_ids | length')"
  rm -f "$fixture"
}

# --- Test 2: non-empty registry → registry_empty:false, function_count:N ---
test_nonempty_registry() {
  echo "TEST: registry-probe — non-empty registry reports registry_empty:false count:N"
  local fixture; fixture=$(mktemp)
  make_functions '["fn-b","fn-a"]' > "$fixture"

  local out; out=$(INNGEST_PROBE_FUNCTIONS_FIXTURE="$fixture" bash "$TARGET")
  assert_eq "registry_empty is false" "false" "$(echo "$out" | jq -r '.registry_empty')"
  assert_eq "function_count is 2" "2" "$(echo "$out" | jq -r '.function_count')"
  # ids sorted deterministically
  assert_eq "function_ids sorted" "fn-a,fn-b" "$(echo "$out" | jq -r '.function_ids | join(",")')"
  rm -f "$fixture"
}

# --- Test 3: malformed / non-array .data.functions → fail LOUD (non-zero) ---
test_malformed_fails_loud() {
  echo "TEST: registry-probe — non-array .data.functions fails LOUD (non-zero, no false-clean)"
  local fixture; fixture=$(mktemp)
  # A GraphQL error envelope: .data.functions is absent/null, not an array.
  echo '{"errors":[{"message":"server down"}],"data":null}' > "$fixture"

  local rc=0 out
  out=$(INNGEST_PROBE_FUNCTIONS_FIXTURE="$fixture" bash "$TARGET" 2>/dev/null) || rc=$?
  if [[ "$rc" -ne 0 ]]; then echo "  PASS: exits non-zero on malformed response"; PASS=$((PASS + 1));
  else echo "  FAIL: expected non-zero exit on malformed response (got rc=0, out=$out)"; FAIL=$((FAIL + 1)); fi
  # It must NOT emit a false-clean registry_empty:true.
  if echo "$out" | jq -e '.registry_empty == true' >/dev/null 2>&1; then
    echo "  FAIL: emitted a false-clean registry_empty:true on a malformed response"; FAIL=$((FAIL + 1));
  else echo "  PASS: no false-clean empty-registry emitted"; PASS=$((PASS + 1)); fi
  rm -f "$fixture"
}

# --- Test 4: a bare array (pre-#5517 wrong assumption) also fails LOUD ---
test_bare_array_fails_loud() {
  echo "TEST: registry-probe — bare-array response (not {data:{functions}}) fails LOUD"
  local fixture; fixture=$(mktemp)
  echo '[{"id":"fn-a"}]' > "$fixture"
  local rc=0
  INNGEST_PROBE_FUNCTIONS_FIXTURE="$fixture" bash "$TARGET" >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -ne 0 ]]; then echo "  PASS: exits non-zero on bare-array shape"; PASS=$((PASS + 1));
  else echo "  FAIL: expected non-zero exit on bare-array shape"; FAIL=$((FAIL + 1)); fi
  rm -f "$fixture"
}

# --- Test 5: script carries curl --max-time (no unbounded network call) ---
test_curl_max_time() {
  echo "TEST: registry-probe — curl carries --max-time"
  if grep -qE 'curl[^|]*--max-time' "$TARGET"; then
    echo "  PASS: curl --max-time present"; PASS=$((PASS + 1));
  else echo "  FAIL: no curl --max-time in $TARGET"; FAIL=$((FAIL + 1)); fi
}

# --- Test 6: targets the dedicated host GQL by default ---
test_default_gql_url() {
  echo "TEST: registry-probe — defaults to the dedicated host 10.0.1.40:8288/v0/gql"
  if grep -q '10.0.1.40:8288/v0/gql' "$TARGET"; then
    echo "  PASS: default INNGEST_REMOTE_GQL_URL targets 10.0.1.40:8288"; PASS=$((PASS + 1));
  else echo "  FAIL: default GQL URL does not target the dedicated host"; FAIL=$((FAIL + 1)); fi
}

# ===========================================================================
# #6258 (ADR-106) — single-shot: START/DONE markers + --connect-timeout (NO deadline/ceiling)
# ===========================================================================

RC=0; STDOUT_CAP=""; MARKERS_CAP=""
run_probe_logcap() {
  local fixture="$1"
  local bindir logout; bindir=$(mktemp -d); logout=$(mktemp)
  cat > "$bindir/logger" <<STUB
#!/usr/bin/env bash
shift 2 2>/dev/null || true
echo "\$*" >> "$logout"
STUB
  chmod +x "$bindir/logger"
  RC=0
  STDOUT_CAP=$(PATH="$bindir:$PATH" INNGEST_PROBE_FUNCTIONS_FIXTURE="$fixture" bash "$TARGET" 2>/dev/null) || RC=$?
  MARKERS_CAP=$(cat "$logout")
  rm -rf "$bindir" "$logout"
}

# --- #6258 T1: happy path emits START (before the query) + DONE, stdout stays pure JSON ---
test_rp_markers_journald_only() {
  echo "TEST: registry-probe — START+DONE journald-only, stdout stays pure JSON"
  local fixture; fixture=$(mktemp)
  make_functions '["fn-a"]' > "$fixture"
  run_probe_logcap "$fixture"
  if [[ "$RC" -eq 0 ]]; then echo "  PASS: happy path exits 0"; PASS=$((PASS+1)); else echo "  FAIL: rc=$RC"; FAIL=$((FAIL+1)); fi
  if echo "$STDOUT_CAP" | jq -e 'has("registry_empty")' >/dev/null 2>&1 && ! echo "$STDOUT_CAP" | grep -c SOLEUR >/dev/null; then
    echo "  PASS: stdout is a pure object, no marker leaked"; PASS=$((PASS+1));
  else echo "  FAIL: stdout polluted (out=$STDOUT_CAP)"; FAIL=$((FAIL+1)); fi
  echo "$MARKERS_CAP" | grep -c 'SOLEUR_INNGEST_PREFLIGHT_START op=verify-registry' >/dev/null \
    && { echo "  PASS: START in journald (before the single query)"; PASS=$((PASS+1)); } || { echo "  FAIL: no START (markers=$MARKERS_CAP)"; FAIL=$((FAIL+1)); }
  echo "$MARKERS_CAP" | grep -c 'SOLEUR_INNGEST_PREFLIGHT_DONE op=verify-registry' >/dev/null \
    && { echo "  PASS: DONE in journald"; PASS=$((PASS+1)); } || { echo "  FAIL: no DONE (markers=$MARKERS_CAP)"; FAIL=$((FAIL+1)); }
  rm -f "$fixture"
}

# --- #6258 T2: START emitted even when the single query fails (absence-of-START = host-down) ---
test_rp_start_on_failure() {
  echo "TEST: registry-probe — START emitted even on a malformed/failed query"
  local fixture; fixture=$(mktemp)
  # DSN in the error message (#6258 review P1) — the fn_errs diagnostic must scrub it.
  echo '{"errors":[{"message":"FATAL password for postgres://u:p@10.0.1.40:5432/db"}],"data":null}' > "$fixture"
  run_probe_logcap "$fixture"
  if [[ "$RC" -eq 1 ]]; then echo "  PASS: exits 1 on failure"; PASS=$((PASS+1)); else echo "  FAIL: rc=$RC"; FAIL=$((FAIL+1)); fi
  echo "$MARKERS_CAP" | grep -c 'SOLEUR_INNGEST_PREFLIGHT_START op=verify-registry' >/dev/null \
    && { echo "  PASS: START marker still emitted on a failed probe"; PASS=$((PASS+1)); } || { echo "  FAIL: no START on failure (markers=$MARKERS_CAP)"; FAIL=$((FAIL+1)); }
  # The FATAL line legitimately prints the credential-less internal $GQL_URL
  # (http://10.0.1.40:8288/…), so assert on the credential-bearing DSN shape, not bare '://'.
  assert_eq "no user:pass@host:port DSN in ANY journald line (incl. fn_errs diagnostic)" "0" "$(echo "$MARKERS_CAP" | grep -cE '@[^ ]+:[0-9]+' || true)"
  assert_eq "no user:pass@host:port DSN on stdout (run log)" "0" "$(echo "$STDOUT_CAP" | grep -cE '@[^ ]+:[0-9]+' || true)"
  assert_eq "DSN host:port scrubbed from fn_errs (10.0.1.40:5432 gone)" "0" "$(echo "$MARKERS_CAP $STDOUT_CAP" | grep -c '10.0.1.40:5432' || true)"
  rm -f "$fixture"
}

# --- #6258 T3: --connect-timeout on the single curl; NO deadline/ceiling (single-shot) ---
test_rp_connect_timeout_no_loop() {
  echo "TEST: registry-probe — --connect-timeout present; single-shot (no pagination loop)"
  if grep -qE 'curl[^|]*--connect-timeout' "$TARGET"; then echo "  PASS: --connect-timeout present"; PASS=$((PASS+1));
  else echo "  FAIL: no --connect-timeout"; FAIL=$((FAIL+1)); fi
  # Single-shot: no `while :` cursor loop, no PREFLIGHT_DEADLINE_S (Finding 12 / Phase 0.3).
  if ! grep -qE 'while[[:space:]]*:' "$TARGET"; then echo "  PASS: no pagination loop (single-shot)"; PASS=$((PASS+1));
  else echo "  FAIL: unexpected pagination loop in a single-shot probe"; FAIL=$((FAIL+1)); fi
  if ! grep -q 'PREFLIGHT_DEADLINE_S' "$TARGET"; then echo "  PASS: no deadline seam (single-shot needs none)"; PASS=$((PASS+1));
  else echo "  FAIL: unexpected deadline seam in a single-shot probe"; FAIL=$((FAIL+1)); fi
}

# --- #6258 T4: marker tag present in vector.toml allowlist (drift guard) ---
test_rp_marker_tag_in_vector() {
  echo "TEST: registry-probe — inngest-registry-probe tag in vector.toml allowlist"
  local vector="$SCRIPT_DIR/vector.toml"
  if grep -qE '^[[:space:]]*"inngest-registry-probe",' "$vector"; then echo "  PASS: tag in vector.toml"; PASS=$((PASS+1));
  else echo "  FAIL: tag NOT in vector.toml"; FAIL=$((FAIL+1)); fi
}

# ===========================================================================
# #6295 — _pf_scrub must redact the libpq KEYWORD-CONNSTRING DSN form
#
# The two original rules cover the URI form (scheme://…) and the credential
# form (user:pass@host). The libpq keyword form carries NEITHER a scheme nor
# an `@`, so a DSN in a GraphQL errors[].message leaked the prd Supabase
# project ref straight into stdout (the Actions run log) and stderr.
#
# All fixtures are SYNTHESIZED (cq-test-fixtures-synthesized-only) — the ref
# below is a fixed non-existent 20-char string, never a real project ref.
# ===========================================================================

# A synthetic project ref: same shape as a real Supabase ref (20 lowercase
# letters) but not allocated to any project.
SYNTH_REF="qzwxecrvtbynumikolpa"

# Drive a DSN-bearing GraphQL error envelope through the REAL _pf_scrub call
# site (run_probe's non-array branch at inngest-registry-probe.sh:107), and
# capture stdout and stderr SEPARATELY so each can be asserted independently.
# $1 = the errors[].message string to embed.
run_probe_errmsg() {
  local msg="$1" fixture out err rc
  fixture=$(mktemp); out=$(mktemp); err=$(mktemp)
  jq -nc --arg m "$msg" '{errors:[{message:$m}],data:null}' > "$fixture"
  set +e
  INNGEST_PROBE_FUNCTIONS_FIXTURE="$fixture" bash "$TARGET" > "$out" 2> "$err"
  rc=$?
  set -e
  # rc is expected non-zero (fail-loud branch); the payload is what we assert.
  RP_OUT=$(cat "$out"); RP_ERR=$(cat "$err"); RP_RC=$rc
  rm -f "$fixture" "$out" "$err"
}

# --- #6295 T1: libpq keyword form — ref must leak to NEITHER stdout nor stderr ---
test_pf_scrub_libpq_keyword_form() {
  echo "TEST: _pf_scrub — libpq keyword-connstring DSN is redacted (#6295)"
  run_probe_errmsg "connection to server failed: host=db.${SYNTH_REF}.supabase.co port=5432 dbname=postgres user=postgres password=hunter2sentinel"

  if ! grep -qF "$SYNTH_REF" <<<"$RP_OUT"; then echo "  PASS: synthetic ref absent from stdout"; PASS=$((PASS+1));
  else echo "  FAIL: synthetic ref LEAKED to stdout"; FAIL=$((FAIL+1)); fi
  if ! grep -qF "$SYNTH_REF" <<<"$RP_ERR"; then echo "  PASS: synthetic ref absent from stderr"; PASS=$((PASS+1));
  else echo "  FAIL: synthetic ref LEAKED to stderr"; FAIL=$((FAIL+1)); fi
  # The password must not survive either.
  if ! grep -qF "hunter2sentinel" <<<"$RP_OUT$RP_ERR"; then echo "  PASS: password absent from both streams"; PASS=$((PASS+1));
  else echo "  FAIL: password LEAKED"; FAIL=$((FAIL+1)); fi
  # Fail-loud contract still holds — the redaction must not swallow the exit code.
  if [[ "$RP_RC" -ne 0 ]]; then echo "  PASS: still fails loud (rc=$RP_RC)"; PASS=$((PASS+1));
  else echo "  FAIL: expected non-zero exit on the error branch"; FAIL=$((FAIL+1)); fi
  # POSITIVE CONTROL (F4): absence-only assertions pass just as happily when the
  # redaction DESTROYS the diagnostic as when it scrubs it. A rule widened to
  # nuke the whole line would satisfy every assertion above. Pin the surrounding
  # prose so scrub-vs-annihilate are distinguishable.
  if grep -qF "connection to server failed" <<<"$RP_OUT"; then echo "  PASS: diagnostic prose survived the redaction"; PASS=$((PASS+1));
  else echo "  FAIL: redaction ANNIHILATED the diagnostic (over-redaction, not scrubbing)"; FAIL=$((FAIL+1)); fi
}

# --- #6295 T2: over-redaction control through the REAL call site ---
# v1 of this plan used a SOLEUR_* marker as the control, but markers reach
# _pf_sanitize and never _pf_scrub — that control tested an impossible path
# and would have passed against any implementation. This drives benign
# diagnostic prose through the same errors[].message seam as T1.
test_pf_scrub_no_over_redaction() {
  echo "TEST: _pf_scrub — benign diagnostic text survives intact (over-redaction control)"
  run_probe_errmsg "function sync incomplete: 3 of 7 handlers registered, retry scheduled"

  for token in "function sync incomplete" "3 of 7 handlers registered" "retry scheduled"; do
    if grep -qF "$token" <<<"$RP_OUT"; then echo "  PASS: preserved \"$token\""; PASS=$((PASS+1));
    else echo "  FAIL: over-redacted \"$token\""; FAIL=$((FAIL+1)); fi
  done
}

# --- #6295 T3: a LONE libpq keyword must NOT trigger redaction (A-AC3) ---
# The rule requires >=2 co-occurring keywords. A single `host=` in prose is
# ordinary diagnostic text and must survive; redacting it would be the
# over-redaction failure the co-occurrence requirement exists to prevent.
test_pf_scrub_lone_keyword_not_redacted() {
  echo "TEST: _pf_scrub — a lone libpq keyword does not trigger redaction"
  run_probe_errmsg "resolver could not determine host=unset for the upstream pool"

  if grep -qF "host=unset" <<<"$RP_OUT"; then echo "  PASS: lone host= survived"; PASS=$((PASS+1));
  else echo "  FAIL: lone host= was redacted (over-redaction)"; FAIL=$((FAIL+1)); fi
}

# --- #6295 T4: the two ORIGINAL rules still redact (no regression) ---
test_pf_scrub_original_rules_intact() {
  echo "TEST: _pf_scrub — URI and credential forms still redacted (no regression)"
  run_probe_errmsg "dial failed for postgresql://postgres:pw@db.${SYNTH_REF}.supabase.co:5432/postgres"
  if ! grep -qF "$SYNTH_REF" <<<"$RP_OUT$RP_ERR"; then echo "  PASS: URI form still redacted"; PASS=$((PASS+1));
  else echo "  FAIL: URI form REGRESSED"; FAIL=$((FAIL+1)); fi

  run_probe_errmsg "auth rejected for postgres:secretpw@db.${SYNTH_REF}.supabase.co"
  if ! grep -qF "$SYNTH_REF" <<<"$RP_OUT$RP_ERR"; then echo "  PASS: credential form still redacted"; PASS=$((PASS+1));
  else echo "  FAIL: credential form REGRESSED"; FAIL=$((FAIL+1)); fi
}

# --- #6295 T6: ENCODING-SHAPE regression battery (the leaks the first cut missed) ---
#
# The original rule required >=2 libpq keywords separated by [[:space:]]+, and
# every fixture used the ONE shape it was written against: space-separated,
# unquoted values. Three encodings defeated it, all verified leaking BEFORE the
# fix (ref AND password reaching stdout + stderr):
#
#   A2  jq -c re-encodes a real newline as the two-character escape \n, which
#       [[:space:]] cannot match; the greedy value class then swallowed the
#       whole remainder as ONE token so the co-occurrence group never fired.
#   A3  same for \t.
#   B1  a double quote TERMINATES [^[:space:]"]*, so a legal double-quoted
#       libpq value killed the chain at the first keyword.
#   E   the sibling raw path (doublefire/inventory) used tr -d on newlines,
#       WELDING host=X and password=Y into one token — same failure, opposite
#       cause. Fixed by translating control chars to SPACE instead of deleting.
#
# Each case asserts BOTH the project ref and the password are absent.
test_pf_scrub_encoding_shapes() {
  echo "TEST: _pf_scrub — encoding-shape battery (json-escaped / quoted / welded)"
  local -a cases=(
    "A2-json-newline|connection failed:\\nhost=db.${SYNTH_REF}.supabase.co\\npassword=hunter2sentinel"
    "A3-json-tab|failed: host=db.${SYNTH_REF}.supabase.co\\tpassword=hunter2sentinel"
    "B1-json-quoted|failed: host=\\\"db.${SYNTH_REF}.supabase.co\\\" password=\\\"hunter2sentinel\\\""
    "B3-single-quoted|failed: host='db.${SYNTH_REF}.supabase.co' password='hunter2sentinel'"
    "D-lone-host|host=db.${SYNTH_REF}.supabase.co"
    "F-uppercase-kw|failed: HOST=db.${SYNTH_REF}.supabase.co PASSWORD=hunter2sentinel"
    # RAW control bytes (F3): the cases above are all JSON-ESCAPED forms handled
    # by the \\[nrt] alternation — none of them ever reach the `tr` stage. This
    # one carries a real 0x0A, which is what `tr` exists to neutralise. Deleting
    # the tr stage must redden the suite.
    "G-raw-newline|$(printf 'failed:\nhost=db.%s.supabase.co\npassword=hunter2sentinel' "$SYNTH_REF")"
    "H-raw-esc|$(printf 'failed:\x1bhost=db.%s.supabase.co\x1bpassword=hunter2sentinel' "$SYNTH_REF")"
    "I-u2028|$(printf 'failed:\u2028host=db.%s.supabase.co\u2028password=hunter2sentinel' "$SYNTH_REF")"
  )
  local n=0 entry label msg
  for entry in "${cases[@]}"; do
    label="${entry%%|*}"; msg="${entry#*|}"
    run_probe_errmsg "$msg"
    n=$((n+1))
    if ! grep -qF "$SYNTH_REF" <<<"$RP_OUT$RP_ERR"; then echo "  PASS: $label — ref redacted"; PASS=$((PASS+1));
    else echo "  FAIL: $label — ref LEAKED"; FAIL=$((FAIL+1)); fi
    if ! grep -qF "hunter2sentinel" <<<"$RP_OUT$RP_ERR"; then echo "  PASS: $label — password redacted"; PASS=$((PASS+1));
    else echo "  FAIL: $label — password LEAKED"; FAIL=$((FAIL+1)); fi
  done
  # Minimum-cardinality guard: an empty case array must not pass vacuously.
  if [[ "$n" -eq "${#cases[@]}" && "$n" -ge 9 ]]; then echo "  PASS: all $n encoding shapes exercised"; PASS=$((PASS+1));
  else echo "  FAIL: only $n shape(s) exercised"; FAIL=$((FAIL+1)); fi
}

# --- #6295 T7: over-redaction controls for the WIDENED rules ---
# The hardened rules redact more aggressively (a lone supabase host, any
# password=). These pin the boundary so the widening cannot creep into
# ordinary diagnostics.
test_pf_scrub_widened_over_redaction() {
  echo "TEST: _pf_scrub — widened rules do not over-redact ordinary diagnostics"
  local -a controls=(
    "upstream_host=web1 port=8080 healthcheck returned 200"
    "myhost=alpha xuser=beta"
    "resolver could not determine host=unset for the upstream pool"
  )
  local c
  for c in "${controls[@]}"; do
    run_probe_errmsg "$c"
    if grep -qF "$c" <<<"$RP_OUT"; then echo "  PASS: preserved \"${c:0:40}...\""; PASS=$((PASS+1));
    else echo "  FAIL: over-redacted \"$c\" -> $RP_OUT"; FAIL=$((FAIL+1)); fi
  done
}

# --- #6295 T8: RAW control bytes, driven straight into _pf_scrub ---
#
# The encoding battery above cannot reach the `tr` stage: run_probe_errmsg
# builds its fixture with `jq --arg`, which RE-ENCODES a real 0x0A back into
# the two-character escape \n. So every "raw" case arrives escaped, and
# deleting the tr stage entirely left the suite green.
#
# This harness pipes raw bytes directly into the extracted _pf_scrub, which is
# the only way to exercise the stage that unwelds control-separated tokens.
# Deleting `tr` must redden this block.
scrub_raw() {
  printf '%b' "$1" | (
    eval "$(sed -n '/^_pf_scrub() {$/,/^}$/p' "$TARGET")"
    _pf_scrub
  )
}

test_pf_scrub_raw_control_bytes() {
  echo "TEST: _pf_scrub — RAW control bytes reach the tr stage (#6617)"
  # Harness liveness: the extraction must yield a callable function.
  local probe; probe=$(scrub_raw 'plain text' 2>/dev/null || true)
  if [[ "$probe" == "plain text" ]]; then echo "  PASS: raw harness is live"; PASS=$((PASS+1));
  else echo "  FAIL: raw harness is vacuous (got '$probe')"; FAIL=$((FAIL+1)); fi

  local -a raw=(
    "RAW-newline|failed:\nhost=db.${SYNTH_REF}.supabase.co\npassword=hunter2sentinel"
    "RAW-tab|failed:\thost=db.${SYNTH_REF}.supabase.co\tpassword=hunter2sentinel"
    "RAW-esc|failed:\x1bhost=db.${SYNTH_REF}.supabase.co\x1bpassword=hunter2sentinel"
    "RAW-vtab|failed:\vhost=db.${SYNTH_REF}.supabase.co\vpassword=hunter2sentinel"
  )
  local n=0 e label msg out
  for e in "${raw[@]}"; do
    label="${e%%|*}"; msg="${e#*|}"; n=$((n+1))
    out=$(scrub_raw "$msg")
    if ! grep -qF "$SYNTH_REF" <<<"$out"; then echo "  PASS: $label — ref redacted"; PASS=$((PASS+1));
    else echo "  FAIL: $label — ref LEAKED ($out)"; FAIL=$((FAIL+1)); fi
    if ! grep -qF "hunter2sentinel" <<<"$out"; then echo "  PASS: $label — password redacted"; PASS=$((PASS+1));
    else echo "  FAIL: $label — password LEAKED ($out)"; FAIL=$((FAIL+1)); fi
    # No raw control byte may survive into a journald/stdout line.
    if ! grep -qP '[\x00-\x1f\x7f]' <<<"$out" 2>/dev/null; then echo "  PASS: $label — no control byte survives"; PASS=$((PASS+1));
    else echo "  FAIL: $label — control byte SURVIVED (log-injection risk)"; FAIL=$((FAIL+1)); fi
  done
  if [[ "$n" -eq "${#raw[@]}" && "$n" -ge 4 ]]; then echo "  PASS: all $n raw shapes exercised"; PASS=$((PASS+1));
  else echo "  FAIL: only $n raw shape(s)"; FAIL=$((FAIL+1)); fi
}

# --- #6295 T5: PERMANENT identity guard across all three _pf_scrub copies ---
# The function is triplicated across the three cutover-path probes. The cost
# of triplication is DRIFT; this test converts that from silent divergence
# into a mechanical check. Extraction is deferred until a fourth consumer
# appears (see the tracking issue in the PR body).
test_pf_scrub_bodies_byte_identical() {
  echo "TEST: _pf_scrub — all three copies byte-identical (anti-drift guard)"
  local files=(inngest-registry-probe.sh inngest-doublefire-probe.sh inngest-inventory.sh)
  local ref_body="" f body n=0
  for f in "${files[@]}"; do
    local path="$SCRIPT_DIR/$f"
    if [[ ! -f "$path" ]]; then echo "  FAIL: missing $f"; FAIL=$((FAIL+1)); continue; fi
    body=$(sed -n '/^_pf_scrub() {$/,/^}$/p' "$path")
    if [[ -z "$body" ]]; then echo "  FAIL: no _pf_scrub body extracted from $f"; FAIL=$((FAIL+1)); continue; fi
    n=$((n+1))
    if [[ -z "$ref_body" ]]; then ref_body="$body"; continue; fi
    if [[ "$body" == "$ref_body" ]]; then echo "  PASS: $f identical to reference"; PASS=$((PASS+1));
    else echo "  FAIL: $f DRIFTED from reference"; FAIL=$((FAIL+1)); fi
  done
  # Minimum-cardinality guard: an empty/unreadable file set must not pass vacuously.
  if [[ "$n" -eq "${#files[@]}" ]]; then echo "  PASS: all ${#files[@]} copies extracted"; PASS=$((PASS+1));
  else echo "  FAIL: extracted only $n of ${#files[@]} copies"; FAIL=$((FAIL+1)); fi
}

# ===========================================================================
# #6940 item 1 (ADR-146 §Deferred item 1) — the probe emits per-function trigger
# data ({id, slug, triggers:[{type,value}]}) in a `functions` array alongside the
# legacy three fields, so op=verify's zero-run discovery can tell CRON functions
# from event-driven ones. Backward compatible: `function_ids`, `function_count`
# and `registry_empty` are unchanged; `functions` is additive.
# ===========================================================================

# --- #6940 T1: the GQL query carries triggers { type value } ---
test_rp_query_carries_triggers() {
  echo "TEST: registry-probe — FUNCTIONS_GQL_QUERY requests triggers { type value }"
  if grep -qF 'functions { id slug triggers { type value } }' "$TARGET"; then
    echo "  PASS: query requests id slug triggers{type,value}"; PASS=$((PASS+1));
  else echo "  FAIL: query does not request trigger subfields"; FAIL=$((FAIL+1)); fi
}

# --- #6940 T2: full fixture — .functions carries id/slug/triggers losslessly ---
test_rp_functions_field_cron() {
  echo "TEST: registry-probe — CRON trigger type/value preserved in .functions"
  local fixture; fixture=$(mktemp)  # lint-trap-ownership: ok rm'd at test end; an abort leaks one TMPDIR fixture, same bounded shape as this suite's other sites
  make_functions_full '[
    {"id":"fn-cron","slug":"cron/daily-triage","triggers":[{"type":"CRON","value":"0 8 * * *"}]},
    {"id":"fn-ev","slug":"events/signup","triggers":[{"type":"EVENT","value":"user/signup"}]}
  ]' > "$fixture"

  local out; out=$(INNGEST_PROBE_FUNCTIONS_FIXTURE="$fixture" bash "$TARGET")
  assert_eq "stdout still a single JSON object" "object" "$(echo "$out" | jq -r 'type')"
  assert_eq ".functions is an array of 2" "2" "$(echo "$out" | jq '.functions | length')"
  assert_eq ".functions[0].id" "fn-cron" "$(echo "$out" | jq -r '.functions[0].id')"
  assert_eq ".functions[0].slug" "cron/daily-triage" "$(echo "$out" | jq -r '.functions[0].slug')"
  assert_eq ".functions[0].triggers[0].type is CRON" "CRON" "$(echo "$out" | jq -r '.functions[0].triggers[0].type')"
  assert_eq ".functions[0].triggers[0].value is the cron expr" "0 8 * * *" "$(echo "$out" | jq -r '.functions[0].triggers[0].value')"
  assert_eq ".functions[1] EVENT trigger preserved (not coerced)" "EVENT" "$(echo "$out" | jq -r '.functions[1].triggers[0].type')"
  # Backward compat — the legacy fields are untouched by the additive field.
  assert_eq "function_ids unchanged" "fn-cron,fn-ev" "$(echo "$out" | jq -r '.function_ids | join(",")')"
  assert_eq "function_count unchanged" "2" "$(echo "$out" | jq -r '.function_count')"
  assert_eq "registry_empty unchanged" "false" "$(echo "$out" | jq -r '.registry_empty')"
  rm -f "$fixture"
}

# --- #6940 T3: BOTH functions' trigger sets survive (per-element projection) ---
test_rp_functions_projection_per_element() {
  echo "TEST: registry-probe — .functions projects EVERY element, not just the first"
  local fixture; fixture=$(mktemp)  # lint-trap-ownership: ok rm'd at test end; an abort leaks one TMPDIR fixture, same bounded shape as this suite's other sites
  make_functions_full '[
    {"id":"fn-a","slug":"a","triggers":[{"type":"CRON","value":"0 0 * * 0"}]},
    {"id":"fn-b","slug":"b","triggers":[{"type":"CRON","value":"0 11 1 1,4,7,10 *"},{"type":"EVENT","value":"audit/manual"}]}
  ]' > "$fixture"

  local out; out=$(INNGEST_PROBE_FUNCTIONS_FIXTURE="$fixture" bash "$TARGET")
  assert_eq "second element's first trigger preserved" "0 11 1 1,4,7,10 *" "$(echo "$out" | jq -r '.functions[1].triggers[0].value')"
  assert_eq "second element carries BOTH triggers" "2" "$(echo "$out" | jq '.functions[1].triggers | length')"
  rm -f "$fixture"
}

# --- #6940 T4: pre-extension (id-only) registry response degrades to triggers:[] ---
# A host still serving the pre-push response shape (or an older inngest that omits
# the field per-object) must not crash the probe — the consumer degrades to
# skip-discovery, not a failed op=verify.
test_rp_id_only_degrades_to_empty_triggers() {
  echo "TEST: registry-probe — id-only response shape yields functions[].triggers:[]"
  local fixture; fixture=$(mktemp)  # lint-trap-ownership: ok rm'd at test end; an abort leaks one TMPDIR fixture, same bounded shape as this suite's other sites
  make_functions '["fn-a","fn-b"]' > "$fixture"

  local out; out=$(INNGEST_PROBE_FUNCTIONS_FIXTURE="$fixture" bash "$TARGET")
  assert_eq "function_count still 2" "2" "$(echo "$out" | jq -r '.function_count')"
  assert_eq ".functions[0].id survives" "fn-a" "$(echo "$out" | jq -r '.functions[0].id')"
  assert_eq ".functions[0].triggers is an empty array" "0" "$(echo "$out" | jq '.functions[0].triggers | length')"
  assert_eq ".functions[0].triggers is present (not absent)" "true" "$(echo "$out" | jq '.functions[0] | has("triggers")')"
  rm -f "$fixture"
}


# =====================================================================================================
# #10136 — scheme-aware link resolution (/mnt/data/inngest-link/inngest-link.env) and the --tls-handshake mode
# =====================================================================================================
LINK_TMP=$(mktemp -d)  # lint-trap-ownership: ok removed by the EXIT trap just below
trap 'rm -rf "$LINK_TMP"' EXIT
mkdir -p "$LINK_TMP/bin"
# curl stub: records argv, answers a one-function registry for the /v0/gql POST, and models --cacert verification for
# /health (rc 60 without it, 200 with a non-empty file). FX_CURL_STDERR is written to stderr to prove it never leaks.
cat > "$LINK_TMP/bin/curl" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "${LINK_TMP:?}/curl.argv"
[ -n "${FX_CURL_STDERR:-}" ] && printf '%s\n' "$FX_CURL_STDERR" >&2
case "$*" in
  *"/v0/gql"*) printf '%s' '{"data":{"functions":[{"id":"fn-a","slug":"a","triggers":[]}]}}'; exit 0 ;;
esac
if [ "${FX_HS_MODE:-}" = unverified_accepted ]; then printf '200'; exit 0; fi
case "$*" in
  *"--cacert"*) if [ "${FX_HS_MODE:-}" = verified_fail ]; then exit 60; fi; printf '200'; exit 0 ;;
  *) [ "${FX_HS_MODE:-}" = unverified_refused ] && exit 7; exit 60 ;;
esac
STUB
cat > "$LINK_TMP/bin/logger" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "${LINK_TMP:?}/logger.log"
exit 0
STUB
chmod +x "$LINK_TMP/bin/curl" "$LINK_TMP/bin/logger"

link_run() { # <env-file or -> [extra env assignments...]: runs the probe against the curl stub, no fixture
  local envf="$1"; shift
  : > "$LINK_TMP/curl.argv"; : > "$LINK_TMP/logger.log"
  env -u INNGEST_REMOTE_GQL_URL -u INNGEST_PROBE_FUNCTIONS_FIXTURE LINK_TMP="$LINK_TMP" PATH="$LINK_TMP/bin:$PATH" \
    INNGEST_LINK_ENV_FILE="$envf" "$@" bash "$TARGET" 2>"$LINK_TMP/stderr"
}
write_link_env() { printf '%s\n' "$2" > "$LINK_TMP/$1"; }

test_rp_link_https_env_file() {
  echo "TEST: registry-probe — a valid https link env sends the query to https://10.0.1.40:8443 with --cacert and --noproxy"
  write_link_env https.env $'INNGEST_LINK_URL=https://10.0.1.40:8443\nINNGEST_LINK_SCHEME=https\nINNGEST_LINK_CACERT=/mnt/data/inngest-link/inngest-ca.pem'
  link_run "$LINK_TMP/https.env" >/dev/null || true
  local argv; argv="$(cat "$LINK_TMP/curl.argv")"
  case "$argv" in *"https://10.0.1.40:8443/v0/gql"*) echo "  PASS: query goes to the https endpoint"; PASS=$((PASS + 1)) ;; *) echo "  FAIL: query did not go to https (argv: $argv)"; FAIL=$((FAIL + 1)) ;; esac
  case "$argv" in *"--cacert /mnt/data/inngest-link/inngest-ca.pem"*) echo "  PASS: --cacert pins the host CA file"; PASS=$((PASS + 1)) ;; *) echo "  FAIL: no --cacert on the https query (argv: $argv)"; FAIL=$((FAIL + 1)) ;; esac
  case "$argv" in *"--noproxy"*) echo "  PASS: --noproxy on the https query"; PASS=$((PASS + 1)) ;; *) echo "  FAIL: no --noproxy on the https query"; FAIL=$((FAIL + 1)) ;; esac
  case " $argv " in *" -k "*|*"--insecure"*|*"--capath"*) echo "  FAIL: the probe disables or widens verification (argv: $argv)"; FAIL=$((FAIL + 1)) ;; *) echo "  PASS: no -k/--insecure/--capath"; PASS=$((PASS + 1)) ;; esac
  # curl honours --disable (skip ~/.curlrc) only as its FIRST argument: the https data-path curl must lead with it
  case "$(head -n1 "$LINK_TMP/curl.argv")" in "--disable "*) echo "  PASS: --disable is curl's FIRST argument on the https query"; PASS=$((PASS + 1)) ;; *) echo "  FAIL: --disable is not the first curl argument (argv: $argv)"; FAIL=$((FAIL + 1)) ;; esac
}
test_rp_link_env_beats_inherited_url() {
  echo "TEST: registry-probe — the link env OVERRIDES an inherited INNGEST_REMOTE_GQL_URL (server.tf writes an explicit http one)"
  write_link_env https.env $'INNGEST_LINK_URL=https://10.0.1.40:8443\nINNGEST_LINK_SCHEME=https\nINNGEST_LINK_CACERT=/mnt/data/inngest-link/inngest-ca.pem'
  link_run "$LINK_TMP/https.env" INNGEST_REMOTE_GQL_URL=http://10.0.1.40:8288/v0/gql >/dev/null || true
  local argv; argv="$(cat "$LINK_TMP/curl.argv")"
  case "$argv" in *"https://10.0.1.40:8443/v0/gql"*) echo "  PASS: https wins over the inherited http URL"; PASS=$((PASS + 1)) ;; *) echo "  FAIL: the inherited http URL won (argv: $argv)"; FAIL=$((FAIL + 1)) ;; esac
}
test_rp_link_http_env_file() {
  echo "TEST: registry-probe — a valid http link env keeps http and passes no TLS flags"
  write_link_env http.env $'INNGEST_LINK_URL=http://10.0.1.40:8288\nINNGEST_LINK_SCHEME=http\nINNGEST_LINK_CACERT='
  link_run "$LINK_TMP/http.env" >/dev/null || true
  local argv; argv="$(cat "$LINK_TMP/curl.argv")"
  case "$argv" in *"http://10.0.1.40:8288/v0/gql"*) echo "  PASS: http endpoint"; PASS=$((PASS + 1)) ;; *) echo "  FAIL: wrong endpoint (argv: $argv)"; FAIL=$((FAIL + 1)) ;; esac
  case "$argv" in *"--cacert"*) echo "  FAIL: --cacert on a plain http query"; FAIL=$((FAIL + 1)) ;; *) echo "  PASS: no --cacert on http"; PASS=$((PASS + 1)) ;; esac
  # the http arm is byte-unchanged: no --disable is added to it
  case "$argv" in *"--disable"*) echo "  FAIL: --disable leaked into the http arm"; FAIL=$((FAIL + 1)) ;; *) echo "  PASS: the http arm carries no --disable"; PASS=$((PASS + 1)) ;; esac
}
test_rp_link_absent_defaults_http() {
  echo "TEST: registry-probe — no link env: default http; an inherited INNGEST_REMOTE_GQL_URL still applies"
  link_run "$LINK_TMP/does-not-exist.env" >/dev/null || true
  case "$(cat "$LINK_TMP/curl.argv")" in *"http://10.0.1.40:8288/v0/gql"*) echo "  PASS: default http"; PASS=$((PASS + 1)) ;; *) echo "  FAIL: default is not http"; FAIL=$((FAIL + 1)) ;; esac
  link_run "$LINK_TMP/does-not-exist.env" INNGEST_REMOTE_GQL_URL=http://10.9.9.9:8288/v0/gql >/dev/null || true
  case "$(cat "$LINK_TMP/curl.argv")" in *"http://10.9.9.9:8288/v0/gql"*) echo "  PASS: inherited URL honoured when there is no link env"; PASS=$((PASS + 1)) ;; *) echo "  FAIL: inherited URL ignored"; FAIL=$((FAIL + 1)) ;; esac
}
test_rp_link_invalid_env_is_parsed_not_sourced() {
  echo "TEST: registry-probe — a malformed/hostile link env is never sourced and never selects another endpoint"
  local n=0 body
  for body in \
    $'INNGEST_LINK_URL=http://10.0.1.40:8443\nINNGEST_LINK_SCHEME=http\nINNGEST_LINK_CACERT=' \
    $'INNGEST_LINK_URL=https://evil.invalid:8443\nINNGEST_LINK_SCHEME=https\nINNGEST_LINK_CACERT=/mnt/data/inngest-link/inngest-ca.pem' \
    $'INNGEST_LINK_URL=https://10.0.1.40:8443\nINNGEST_LINK_SCHEME=http\nINNGEST_LINK_CACERT=/mnt/data/inngest-link/inngest-ca.pem' \
    $'INNGEST_LINK_URL=https://10.0.1.40:8443\nINNGEST_LINK_SCHEME=https\nINNGEST_LINK_CACERT=/tmp/other.pem' \
    $'INNGEST_LINK_URL=https://10.0.1.40:8443\nINNGEST_LINK_SCHEME=https\nINNGEST_LINK_CACERT=/etc/soleur/inngest-ca.pem' \
    $'INNGEST_LINK_URL=https://10.0.1.40:8443\nINNGEST_LINK_SCHEME=https\nINNGEST_LINK_CACERT=/mnt/data/inngest-link/inngest-ca.pem\nEXTRA=1' \
    $'INNGEST_LINK_URL=$(touch '"$LINK_TMP"$'/PWNED)\nINNGEST_LINK_SCHEME=http\nINNGEST_LINK_CACERT=' \
    $'INNGEST_LINK_URL=http://10.0.1.40:8288;touch '"$LINK_TMP"$'/PWNED\nINNGEST_LINK_SCHEME=http\nINNGEST_LINK_CACERT=' \
    $'INNGEST_LINK_URL=https://10.0.1.40:8443 \nINNGEST_LINK_SCHEME=https\nINNGEST_LINK_CACERT=/mnt/data/inngest-link/inngest-ca.pem' ; do
    n=$((n + 1))
    write_link_env "bad$n.env" "$body"
    link_run "$LINK_TMP/bad$n.env" >/dev/null || true
    local argv; argv="$(cat "$LINK_TMP/curl.argv")"
    if [[ "$argv" == *"http://10.0.1.40:8288/v0/gql"* && "$argv" != *"--cacert"* && ! -e "$LINK_TMP/PWNED" ]] && grep -q 'SOLEUR_INNGEST_LINK_ENV_INVALID' "$LINK_TMP/logger.log"; then
      echo "  PASS: bad link env #$n -> default endpoint, loud marker, nothing executed"; PASS=$((PASS + 1))
    else
      echo "  FAIL: bad link env #$n (argv: $argv; pwned=$([[ -e "$LINK_TMP/PWNED" ]] && echo yes || echo no))"; FAIL=$((FAIL + 1))
    fi
  done
  # a symlinked link env is refused, not followed
  ln -sf "$LINK_TMP/https.env" "$LINK_TMP/sym.env"
  write_link_env https.env $'INNGEST_LINK_URL=https://10.0.1.40:8443\nINNGEST_LINK_SCHEME=https\nINNGEST_LINK_CACERT=/mnt/data/inngest-link/inngest-ca.pem'
  link_run "$LINK_TMP/sym.env" >/dev/null || true
  if [[ "$(cat "$LINK_TMP/curl.argv")" == *"http://10.0.1.40:8288/v0/gql"* ]] && grep -q 'SOLEUR_INNGEST_LINK_ENV_INVALID' "$LINK_TMP/logger.log"; then
    echo "  PASS: a symlinked link env is not followed"; PASS=$((PASS + 1))
  else echo "  FAIL: a symlinked link env was followed"; FAIL=$((FAIL + 1)); fi
}
hs_run() { # <FX_HS_MODE or ''> [extra env]
  local mode="$1"; shift
  : > "$LINK_TMP/curl.argv"; HS_RC=0
  HS_OUT="$(env LINK_TMP="$LINK_TMP" PATH="$LINK_TMP/bin:$PATH" FX_HS_MODE="$mode" FX_CURL_STDERR="curl: (60) SSL certificate problem SECRET-STDERR-MARKER" \
    INNGEST_CA_FILE="$LINK_TMP/ca.pem" "$@" bash "$TARGET" --tls-handshake 2>&1)" || HS_RC=$?
}
test_rp_tls_handshake_mode() {
  echo "TEST: registry-probe — --tls-handshake: verified 200 with the CA, certificate-verification failure (60) without it"
  printf 'synthetic-ca\n' > "$LINK_TMP/ca.pem"
  hs_run ''
  assert_eq "pass: exit 0" "0" "$HS_RC"
  case "$HS_OUT" in *"verified=200"*"unverified=fail"*) echo "  PASS: output carries verified=200 unverified=fail"; PASS=$((PASS + 1)) ;; *) echo "  FAIL: output: $HS_OUT"; FAIL=$((FAIL + 1)) ;; esac
  case "$HS_OUT" in *SECRET-STDERR-MARKER*|*"SSL certificate problem"*) echo "  FAIL: curl stderr leaked into the output"; FAIL=$((FAIL + 1)) ;; *) echo "  PASS: curl stderr never reaches the output"; PASS=$((PASS + 1)) ;; esac
  local argv; argv="$(cat "$LINK_TMP/curl.argv")"
  case "$argv" in *"--cacert $LINK_TMP/ca.pem"*) echo "  PASS: (a) uses --cacert on the CA file"; PASS=$((PASS + 1)) ;; *) echo "  FAIL: (a) did not use --cacert (argv: $argv)"; FAIL=$((FAIL + 1)) ;; esac
  assert_eq "exactly two curl calls (verified, unverified)" "2" "$(wc -l < "$LINK_TMP/curl.argv" | tr -d ' ')"
  assert_eq "exactly one of the two carries --cacert" "1" "$(grep -c -- '--cacert' "$LINK_TMP/curl.argv")"
  # --disable (skip ~/.curlrc) only works as curl's FIRST argument: BOTH legs must lead with it, or a curlrc `insecure`/`cacert` voids the proof
  assert_eq "both handshake curls lead with --disable" "2" "$(grep -c '^--disable ' "$LINK_TMP/curl.argv")"
  case " $argv " in *" -k "*|*"--insecure"*|*"--capath"*) echo "  FAIL: handshake mode weakens verification"; FAIL=$((FAIL + 1)) ;; *) echo "  PASS: no -k/--insecure/--capath"; PASS=$((PASS + 1)) ;; esac
  case "$argv" in *"https://10.0.1.40:8443/health"*) echo "  PASS: probes https://10.0.1.40:8443/health"; PASS=$((PASS + 1)) ;; *) echo "  FAIL: wrong URL"; FAIL=$((FAIL + 1)) ;; esac
  # the verified leg fails -> non-zero
  hs_run verified_fail
  if [[ "$HS_RC" -ne 0 && "$HS_OUT" == *"verified=fail"* ]]; then echo "  PASS: a failed verified leg exits non-zero"; PASS=$((PASS + 1)); else echo "  FAIL: verified leg failure not reported ($HS_RC: $HS_OUT)"; FAIL=$((FAIL + 1)); fi
  # the unverified leg is ACCEPTED (no CA needed) -> the proof is void -> non-zero
  hs_run unverified_accepted
  if [[ "$HS_RC" -ne 0 && "$HS_OUT" == *"unverified=ACCEPTED"* ]]; then echo "  PASS: an unverified request that succeeds is a failure"; PASS=$((PASS + 1)); else echo "  FAIL: accepted unverified request not flagged ($HS_RC: $HS_OUT)"; FAIL=$((FAIL + 1)); fi
  # the unverified leg fails for a reason other than verification (connection refused, rc 7): no proof
  hs_run unverified_refused
  if [[ "$HS_RC" -ne 0 && "$HS_OUT" == *"unverified=other"* ]]; then echo "  PASS: a non-verification failure (rc 7) is not accepted as proof"; PASS=$((PASS + 1)); else echo "  FAIL: rc 7 accepted as verification proof ($HS_RC: $HS_OUT)"; FAIL=$((FAIL + 1)); fi
  # output is rc + fixed tokens only
  hs_run ''
  if grep -qxE 'inngest-tls-handshake verified=(200|fail) verified_rc=[0-9]{1,3} unverified=(fail|ACCEPTED|other) unverified_rc=[0-9]{1,3} result=(pass|fail)' < <(printf '%s' "$HS_OUT"); then
    echo "  PASS: output is one line of fixed tokens"; PASS=$((PASS + 1))
  else echo "  FAIL: output is not the fixed-token line: $HS_OUT"; FAIL=$((FAIL + 1)); fi
}
test_rp_no_verification_bypass_in_source() {
  echo "TEST: registry-probe — the source never spells curl -k/--insecure/--capath"
  if grep -qE '(^|[[:space:]])(-k|--insecure|--capath)([[:space:]]|$)' < <(grep -vE '^[[:space:]]*#' "$TARGET"); then
    echo "  FAIL: a verification bypass is spelled in the source"; FAIL=$((FAIL + 1))
  else echo "  PASS: no -k/--insecure/--capath"; PASS=$((PASS + 1)); fi
}

# The webhook wire between three literals: hooks.json.tmpl (the hook), scripts/inngest-link-flip.sh (FLIP_HANDSHAKE_URL, the caller)
# and this script (`--tls-handshake`). Each end used to be pinned only by its own literal. The template is rendered with a stub
# secret (the only interpolation it carries) and parsed, so a renamed id, another argument, a POST-able method or a dropped
# HMAC rule is caught here. FLIP_SRC / HOOKS_SRC are overridable so a mutation can edit a COPY.
test_rp_handshake_hook_wire() {
  echo "TEST: registry-probe — the inngest-tls-handshake hook (id, argument, method, HMAC) matches the flip caller and this script"
  local hooks="${HOOKS_SRC:-$SCRIPT_DIR/hooks.json.tmpl}" flip="${FLIP_SRC:-$SCRIPT_DIR/../../../scripts/inngest-link-flip.sh}" out rc=0
  out="$(python3 -I - "$hooks" "$flip" "$TARGET" <<'PY' 2>&1
import json, re, sys
hooks, flip, probe = sys.argv[1:4]
tmpl = open(hooks).read()
out = []
in_cond = False
for line in tmpl.splitlines(keepends=True):
    stripped = line.strip()
    if stripped == '%{ if webhook_deploy_secret_next != "" }':
        if in_cond:
            print("nested webhook_deploy_secret_next conditional"); sys.exit(1)
        in_cond = True
        suppress = True
        continue
    if stripped == "%{ else }":
        if not in_cond:
            print("else outside webhook_deploy_secret_next conditional"); sys.exit(1)
        suppress = False
        continue
    if stripped == "%{ endif }":
        if not in_cond:
            print("endif outside webhook_deploy_secret_next conditional"); sys.exit(1)
        in_cond = False
        suppress = False
        continue
    if not in_cond or not suppress:
        out.append(line)
if in_cond:
    print("unterminated webhook_deploy_secret_next conditional"); sys.exit(1)
rest = re.sub(r'\$\{jsonencode\(webhook_deploy_secret\)\}', '"stub-secret"', "".join(out))
if '${' in rest or '%{' in rest:
    print("template carries an interpolation other than webhook_deploy_secret"); sys.exit(1)
doc = json.loads(rest)
hs = [h for h in doc if h.get("id") == "inngest-tls-handshake"]
if len(hs) != 1:
    print("expected exactly one inngest-tls-handshake hook, found %d" % len(hs)); sys.exit(1)
h = hs[0]
m = re.search(r'^FLIP_HANDSHAKE_URL="([^"]+)"', open(flip).read(), re.M)
if not m:
    print("FLIP_HANDSHAKE_URL not found in the flip script"); sys.exit(1)
seg = m.group(1).rsplit("/", 1)[1]
if seg != h["id"]:
    print("flip calls /hooks/%s but the hook id is %s" % (seg, h["id"])); sys.exit(1)
if "/hooks/" not in m.group(1):
    print("FLIP_HANDSHAKE_URL does not use the /hooks/ path: %s" % m.group(1)); sys.exit(1)
if h.get("execute-command") != "/usr/local/bin/inngest-registry-probe.sh":
    print("execute-command is %r" % h.get("execute-command")); sys.exit(1)
if h.get("pass-arguments-to-command") != [{"source": "string", "name": "--tls-handshake"}]:
    print("pass-arguments-to-command is %r (must be the fixed, non-request-controlled --tls-handshake)" % h.get("pass-arguments-to-command")); sys.exit(1)
if "--tls-handshake)" not in open(probe).read():
    print("the probe does not accept --tls-handshake"); sys.exit(1)
if h.get("http-methods") != ["GET"]:
    print("http-methods is %r" % h.get("http-methods")); sys.exit(1)
if h.get("include-command-output-in-response") is not True or h.get("include-command-output-in-response-on-error") is not True:
    print("the hook must return the output body on success AND error (flip_verify prints it)"); sys.exit(1)
arms = h.get("trigger-rule", {}).get("or", [])
mt = arms[0].get("match", {}) if len(arms) >= 1 and isinstance(arms[0], dict) else {}
if mt.get("type") != "payload-hmac-sha256" or mt.get("parameter") != {"source": "header", "name": "X-Signature-256"} or mt.get("secret") != "stub-secret":
    print("trigger-rule is not the HMAC rule over X-Signature-256: %r" % mt); sys.exit(1)
if h.get("trigger-rule-mismatch-http-response-code") != 403:
    print("mismatch code is not 403"); sys.exit(1)
print("ok")
PY
)" || rc=$?
  if [[ "$rc" -eq 0 && "$out" == "ok" ]]; then echo "  PASS: hook id == flip URL segment; fixed --tls-handshake argument; GET only; HMAC on X-Signature-256"; PASS=$((PASS + 1))
  else echo "  FAIL: handshake hook wire: $out"; FAIL=$((FAIL + 1)); fi
}

echo "=== inngest-registry-probe.sh test suite ==="
test_rp_query_carries_triggers
test_rp_functions_field_cron
test_rp_functions_projection_per_element
test_rp_id_only_degrades_to_empty_triggers
test_empty_registry
test_nonempty_registry
test_malformed_fails_loud
test_bare_array_fails_loud
test_curl_max_time
test_default_gql_url
test_rp_markers_journald_only
test_rp_start_on_failure
test_rp_connect_timeout_no_loop
test_rp_marker_tag_in_vector
test_pf_scrub_libpq_keyword_form
test_pf_scrub_no_over_redaction
test_pf_scrub_lone_keyword_not_redacted
test_pf_scrub_original_rules_intact
test_pf_scrub_encoding_shapes
test_pf_scrub_raw_control_bytes
test_pf_scrub_widened_over_redaction
test_pf_scrub_bodies_byte_identical
test_rp_link_https_env_file
test_rp_link_env_beats_inherited_url
test_rp_link_http_env_file
test_rp_link_absent_defaults_http
test_rp_link_invalid_env_is_parsed_not_sourced
test_rp_tls_handshake_mode
test_rp_no_verification_bypass_in_source
test_rp_handshake_hook_wire
echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="

# ANTI-VACUITY FLOOR (exact count). Reported by printf + exit, never through assert_eq/the counters it backstops (ADR-193): deleting
# a block of rows (or neutering assert_eq so it stops counting) must be visible. First an instrument self-test: a subshell drives the
# suite's own assert_eq once with a comparison that MUST fail and requires the FAIL counter, not PASS, to have moved.
ST_GOT="$( PASS=0; FAIL=0; assert_eq selftest-must-fail 1 2 >/dev/null; printf '%s/%s' "$PASS" "$FAIL" )"
if [[ "$ST_GOT" != "0/1" ]]; then
  printf 'INSTRUMENT FAIL - %s: assert_eq self-test got pass/fail %s, want 0/1\n' "$(basename "${BASH_SOURCE[0]}")" "$ST_GOT" >&2
  exit 2
fi
SELFTEST_PASSES=0
REAL_PASSES=$((PASS - SELFTEST_PASSES))
MIN_PASSES=128
if [[ "$FAIL" -eq 0 && "$REAL_PASSES" -lt "$MIN_PASSES" ]]; then
  printf 'FATAL: anti-vacuity floor - %s assertions passed, expected exactly %s (a block of rows was deleted or skipped)\n' "$REAL_PASSES" "$MIN_PASSES" >&2
  exit 1
fi
if [[ "$FAIL" -eq 0 && "$REAL_PASSES" -gt "$MIN_PASSES" ]]; then
  printf 'FATAL: floor drift - %s assertions passed but MIN_PASSES is %s - set MIN_PASSES=%s\n' "$REAL_PASSES" "$MIN_PASSES" "$REAL_PASSES" >&2
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then exit 1; fi
