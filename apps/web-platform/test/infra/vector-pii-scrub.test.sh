#!/usr/bin/env bash
# VRL fixture tests for vector.toml pii_scrub_* transforms (PR #4293).
# Runs each transform against synthetic fixtures and asserts the
# `pii_scrub_applied` tag + output shape match the plan's contract
# (AC4-AC6 + AC5 ordering guard).
#
# Contract:
#   - SENTRY_USERID_PEPPER must be a synthetic value (the script refuses
#     to run if it looks like a real Doppler-shaped string).
#   - Vector binary path: VECTOR_BIN env var, defaults to `vector` on PATH.
#   - VRL is extracted from apps/web-platform/infra/vector.toml in-place
#     (single source of truth — the same bytes vector runs at boot).
#
# Why single bash file (not vitest): vector vrl is a CLI; spawning per
# fixture is cheaper than wrapping in a test runner. Plan simplicity-Cut-7.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
VECTOR_TOML="$REPO_ROOT/apps/web-platform/infra/vector.toml"
OBSERVABILITY_TS="$REPO_ROOT/apps/web-platform/server/observability.ts"
VECTOR_BIN="${VECTOR_BIN:-vector}"

if [[ -z "${SENTRY_USERID_PEPPER:-}" ]]; then
  echo "FAIL: SENTRY_USERID_PEPPER must be set (use 'fixture-only-do-not-use-in-prod')" >&2
  exit 1
fi
if [[ "$SENTRY_USERID_PEPPER" != fixture-* ]]; then
  echo "FAIL: SENTRY_USERID_PEPPER must start with 'fixture-' to prove it is synthetic" >&2
  exit 1
fi

if ! command -v "$VECTOR_BIN" >/dev/null 2>&1; then
  echo "FAIL: vector binary not found (set VECTOR_BIN or install Vector 0.43.1)" >&2
  exit 1
fi

# ---------- VRL extraction (single source of truth) ----------
# Extract VRL source blocks from vector.toml between
# [transforms.<name>] ... source = ''' ... ''' markers.
extract_vrl() {
  local transform="$1"
  awk -v target="[transforms.${transform}]" '
    $0 == target { in_block = 1; next }
    in_block && /^\[/ { in_block = 0 }
    in_block && /source = '\'\'\''/ { capturing = 1; next }
    capturing && /^'\'\'\''/ { capturing = 0; in_block = 0; exit }
    capturing { print }
  ' "$VECTOR_TOML"
}

# Vector's TOML loader expands ${VAR} as env vars and $$ as a literal $.
# Mirror that here so the extracted VRL matches what Vector compiles at boot
# (regex replacement strings like "$${1}Bearer ..." become "${1}Bearer ..."
# under Vector's preprocessor, then VRL's `replace` expands the ${1} capture).
unescape_vector_toml() {
  python3 -c 'import sys; sys.stdout.write(sys.stdin.read().replace("$$", "$"))'
}

VRL_DROP=$(extract_vrl pii_scrub_drop_userdata | unescape_vector_toml)
VRL_STRUCT=$(extract_vrl pii_scrub_structured | unescape_vector_toml)
VRL_STRING=$(extract_vrl pii_scrub_string | unescape_vector_toml)

if [[ -z "$VRL_DROP" || -z "$VRL_STRUCT" || -z "$VRL_STRING" ]]; then
  echo "FAIL: VRL extraction from $VECTOR_TOML returned empty for one or more transforms" >&2
  echo "  pii_scrub_drop_userdata: $(echo "$VRL_DROP" | wc -c) chars" >&2
  echo "  pii_scrub_structured: $(echo "$VRL_STRUCT" | wc -c) chars" >&2
  echo "  pii_scrub_string: $(echo "$VRL_STRING" | wc -c) chars" >&2
  exit 1
fi

# Apply transforms SEQUENTIALLY (matches production wiring exactly).
# Vector wires each remap transform as a standalone VRL program; chaining
# them into one VRL program would trigger E651 "expression can't fail"
# because the chained-form type-checker proves `.pii_scrub_applied` is
# always set after transform 1, whereas standalone transforms compile
# against `any`-typed event fields (matching the production runtime path).
apply_pipeline() {
  local input="$1"
  local tmp1 tmp2
  tmp1=$(mktemp)
  tmp2=$(mktemp)
  printf '%s\n' "$input" >"$tmp1"
  "$VECTOR_BIN" vrl --input "$tmp1" --print-object "$VRL_DROP" 2>/tmp/vector-vrl-err >"$tmp2" || { cat /tmp/vector-vrl-err >&2; rm -f "$tmp1" "$tmp2"; return 1; }
  "$VECTOR_BIN" vrl --input "$tmp2" --print-object "$VRL_STRUCT" 2>/tmp/vector-vrl-err >"$tmp1" || { cat /tmp/vector-vrl-err >&2; rm -f "$tmp1" "$tmp2"; return 1; }
  "$VECTOR_BIN" vrl --input "$tmp1" --print-object "$VRL_STRING" 2>/tmp/vector-vrl-err >"$tmp2" || { cat /tmp/vector-vrl-err >&2; rm -f "$tmp1" "$tmp2"; return 1; }
  cat "$tmp2"
  rm -f "$tmp1" "$tmp2"
}

# ---------- Test harness ----------
# PASS / FAIL are the two VERDICT counters. FAILS is NOT a third counter: it is the
# deferred failure-MESSAGE buffer, printed by the trailer so a failing row's detail lands
# after the run rather than interleaved with the PASS stream. It moves in lockstep with
# FAIL because both are written by fail() below and nowhere else, so the conservation
# identity is over PASS + FAIL only — never over ${#FAILS[@]}.
PASS=0
FAIL=0
FAILS=()

# CASES is the INDEPENDENT case counter required by ADR-193 #2. It is incremented by the
# ASSERTION helpers and at the inline CALL SITES, and by NEITHER verdict helper below. That
# independence is the whole point: a counter moved inside pass()/fail() would move WITH the
# verdict, so stubbing one would drop the row and its count together and `PASS+FAIL == CASES`
# would still hold under the exact fault it exists to catch.
CASES=0

# The two TERMINAL verdict helpers. They touch ONLY the verdict counters.
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); FAILS+=("$1"); }

run_fixture() {
  local name="$1"
  local input_json="$2"
  shift 2
  # Counted HERE, not inside pass()/fail(), and deliberately not inside the `$( )` on the
  # next line — a command substitution runs in a subshell and the increment would be
  # discarded while the code still reads as correct (ADR-193 #2). Every path below records
  # exactly one verdict, so this call contributes exactly 1 to both sides of the identity.
  CASES=$((CASES + 1))
  local output
  if ! output=$(apply_pipeline "$input_json"); then
    fail "$name: vector vrl pipeline exited non-zero"
    return
  fi

  # All assertions are jq expressions; passed as "$@" arguments.
  local assertion
  local assertion_ok=1
  for assertion in "$@"; do
    if ! echo "$output" | jq -e "$assertion" >/dev/null 2>&1; then
      fail "$name: assertion failed: $assertion"
      echo "  --- $name output:" >&2
      echo "  $output" >&2
      assertion_ok=0
      break
    fi
  done
  if [[ "$assertion_ok" == 1 ]]; then
    pass "$name"
  fi
}

# Expected hash for 'test-user-id' under the fixture pepper:
EXPECTED_HASH_TUI=$(printf 'test-user-id' | openssl dgst -sha256 -hmac "$SENTRY_USERID_PEPPER" -hex | awk '{print $2}')
# Sanity-check parity against TS hashUserId (AC4):
EXPECTED_HASH_TS=$(cd "$REPO_ROOT/apps/web-platform" && \
  SENTRY_USERID_PEPPER="$SENTRY_USERID_PEPPER" \
  bun -e 'import {hashUserId} from "./server/observability"; console.log(hashUserId("test-user-id"))' 2>/dev/null)
if [[ "$EXPECTED_HASH_TUI" != "$EXPECTED_HASH_TS" ]]; then
  echo "FAIL: openssl HMAC != TS hashUserId for 'test-user-id'" >&2
  echo "  openssl: $EXPECTED_HASH_TUI" >&2
  echo "  TS:      $EXPECTED_HASH_TS" >&2
  exit 1
fi
echo "PRE: openssl + TS hashUserId parity confirmed: $EXPECTED_HASH_TUI"

echo "=== Fixture tests ==="

# --- AC4: pino-with-userid -> bit-for-bit parity ---
run_fixture "pino-with-userid (AC4 parity)" \
  "{\"message\":\"{\\\"userId\\\":\\\"test-user-id\\\",\\\"level\\\":\\\"error\\\",\\\"requestId\\\":\\\"req-1\\\"}\"}" \
  "(.pii_scrub_applied | contains(\"structured\"))" \
  "(.message | fromjson | .userIdHash == \"$EXPECTED_HASH_TUI\")" \
  "(.message | fromjson | has(\"userId\") | not)"

# --- AC5(a): drop_userdata strips top-level user-content keys (Art-9) ---
run_fixture "user-content-body-key (AC5a Art-9)" \
  '{"message":"{\"body\":\"chat says secret\",\"content\":\"more secret\",\"message\":\"templated\",\"userMessage\":\"u\",\"prompt\":\"p\",\"chat_message\":\"c\",\"userInput\":\"i\",\"user_input\":\"j\",\"level\":\"info\",\"requestId\":\"r\"}"}' \
  '(.pii_scrub_applied | contains("drop_userdata"))' \
  '(.message | fromjson | has("body") | not)' \
  '(.message | fromjson | has("content") | not)' \
  '(.message | fromjson | has("message") | not)' \
  '(.message | fromjson | has("userMessage") | not)' \
  '(.message | fromjson | has("prompt") | not)' \
  '(.message | fromjson | has("chat_message") | not)' \
  '(.message | fromjson | has("userInput") | not)' \
  '(.message | fromjson | has("user_input") | not)' \
  '(.message | fromjson | .level == "info")'

# --- AC5(b): structured rewrites userId ONLY; workspaceId NOT touched ---
run_fixture "workspaceId-preserved (AC5b SF-P0-3)" \
  '{"message":"{\"userId\":\"u-1\",\"workspaceId\":\"ws-1\",\"workspace_id\":\"ws-2\",\"level\":\"info\"}"}' \
  '(.pii_scrub_applied | contains("structured"))' \
  '(.message | fromjson | has("userId") | not)' \
  '(.message | fromjson | has("userIdHash"))' \
  '(.message | fromjson | .workspaceId == "ws-1")' \
  '(.message | fromjson | .workspace_id == "ws-2")'

# --- AC5(b): structured rewrites user_id (snake) too ---
run_fixture "user_id snake variant" \
  '{"message":"{\"user_id\":\"test-user-id\",\"level\":\"warn\"}"}' \
  '(.pii_scrub_applied | contains("structured"))' \
  "(.message | fromjson | .userIdHash == \"$EXPECTED_HASH_TUI\")" \
  '(.message | fromjson | has("user_id") | not)'

# --- AC5(b): preset userIdHash preserved (defensive idempotence) ---
run_fixture "preset-userIdHash-preserved" \
  '{"message":"{\"userIdHash\":\"already-hashed\",\"level\":\"info\"}"}' \
  '(.message | fromjson | .userIdHash == "already-hashed")'

# --- AC5(b): null userId -> structured_null_sentinel ---
run_fixture "null-userid-value" \
  '{"message":"{\"userId\":null,\"level\":\"warn\"}"}' \
  '(.pii_scrub_applied | contains("structured_null_sentinel"))' \
  '(.message | fromjson | .userIdHash == "pepper_unset_null")' \
  '(.message | fromjson | has("userId") | not)'

# --- AC5(c): string scrub catches kernel-oops userid= substring ---
run_fixture "kernel-oops-userid-substring (AC5c SF-P0-2)" \
  '{"message":"kernel: process[1234] segfault userid=abc-123-def at 0x7fff"}' \
  '(.pii_scrub_applied | contains("string"))' \
  '(.message | test("userid=\\[redacted\\]"))' \
  '(.message | test("userid=abc") | not)'

# --- AC5(c): string scrub catches email ---
run_fixture "kernel-oops-with-email" \
  '{"message":"kernel: oom-killer killed pid 1234 (user@example.com process)"}' \
  '(.pii_scrub_applied | contains("string"))' \
  '(.message | test("\\[email\\]"))' \
  '(.message | test("user@example") | not)'

# --- AC5(c): string scrub catches Authorization Bearer ---
run_fixture "authorization-bearer-leak" \
  '{"message":"req failed Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.foo.bar"}' \
  '(.message | test("Bearer \\[redacted\\]"))' \
  '(.message | test("eyJhbGc") | not)'

# --- Doppler token shape (the TLS terminator's journal is shipped from the replaced Inngest host) ---
# The terminator unit's ExecStartPre sources /etc/default/inngest-doppler without redirecting stderr, so
# a malformed line in that file would echo the offending text, and that file holds the Doppler token.
# The rule is value-shaped (dp. + a two-to-five letter kind + a dot + a long body, a service token also
# carrying the config name) and costs no user_data bytes. The token literals are assembled at run time:
# a contiguous token-shaped string in a committed file is what a secret scanner exists to flag.
DP_BODY="$(printf 'k%.0s' $(seq 1 43))"
DP_SERVICE="dp.""st.prd_terraform.${DP_BODY}"
DP_PERSONAL="dp.""pt.${DP_BODY}"
run_fixture "doppler-service-token-in-env-parse-error" \
  "{\"message\":\"/etc/default/inngest-doppler: line 3: DOPPLER_TOKEN=${DP_SERVICE}: command not found\"}" \
  '(.message | test("dp\\.\\[redacted\\]"))' \
  '(.message | test("kkkkkkkkkkkkkkkkkkkk") | not)' \
  '(.message | test("prd_terraform") | not)' \
  '(.message | test("DOPPLER_TOKEN="))'
run_fixture "doppler-personal-token-bare-in-a-line" \
  "{\"message\":\"fetch failed with ${DP_PERSONAL} rejected\"}" \
  '(.message | test("dp\\.\\[redacted\\] rejected"))' \
  '(.message | test("kkkkkkkkkkkkkkkkkkkk") | not)'
run_fixture "dp-prefix-ordinary-text-passes-through-intact" \
  '{"message":"build output dp.dev.local started"}' \
  '(.message == "build output dp.dev.local started")'
# --- #12007: the periodic SOLEUR_HOST_KERNEL marker line passes the scrub UNCHANGED ---
# The line is non-JSON, so it meets only the string backstop. It carries a kernel string, an uptime, a role and (registry only)
# a host token: none is a user-content key, a userId/credential key=value, an email, a DSN or a Doppler token, so every rule
# must leave it byte-identical (the cve-exposure helper and the dead-man feeder pin the exact tokens downstream). The kernel is
# SYNTHESIZED; the tag itself is derived by the AC3 census below from host-kernel-marker.service.
run_fixture "host-kernel-marker-web-line-passes-through-unchanged (#12007)" \
  '{"message":"SOLEUR_HOST_KERNEL v=1 role=web kernel=9.9.9-1-generic uptime_s=12345 reboot_required=0 sec_updates=2"}' \
  '(.pii_scrub_applied | contains("string"))' \
  '(.message == "SOLEUR_HOST_KERNEL v=1 role=web kernel=9.9.9-1-generic uptime_s=12345 reboot_required=0 sec_updates=2")'
run_fixture "host-kernel-marker-registry-line-with-host-passes-through-unchanged (#12007)" \
  '{"message":"SOLEUR_HOST_KERNEL v=1 role=registry kernel=9.9.9-1-generic uptime_s=12345 reboot_required=unknown sec_updates=unknown host=fixture-host-1"}' \
  '(.pii_scrub_applied | contains("string"))' \
  '(.message == "SOLEUR_HOST_KERNEL v=1 role=registry kernel=9.9.9-1-generic uptime_s=12345 reboot_required=unknown sec_updates=unknown host=fixture-host-1")'
# Boundaries of the rule, each a case the token body length, the anchor or the stage order decides.
DP_BODY20="$(printf 'k%.0s' $(seq 1 20))"
DP_BODY19="$(printf 'k%.0s' $(seq 1 19))"
run_fixture "doppler-token-body-of-exactly-20-chars-is-redacted" \
  "{\"message\":\"fetch failed with dp.""st.${DP_BODY20} rejected\"}" \
  '(.message | test("dp\\.\\[redacted\\] rejected"))' \
  '(.message | test("kkkkkkkkkkkkkkkkkkkk") | not)'
run_fixture "dp-prefix-with-a-19-char-body-passes-through-intact" \
  "{\"message\":\"fetch failed with dp.""st.${DP_BODY19} rejected\"}" \
  "(.message == \"fetch failed with dp.st.${DP_BODY19} rejected\")"
run_fixture "doppler-token-after-an-underscore-is-redacted (the anchor is a non-alphanumeric, not a word boundary)" \
  "{\"message\":\"X_dp.""pt.${DP_BODY} rejected\"}" \
  '(.message | test("X_dp\\.\\[redacted\\] rejected"))' \
  '(.message | test("kkkkkkkkkkkkkkkkkkkk") | not)'
DP_HEAD="$(printf 'k%.0s' $(seq 1 10))"
DP_TAIL="$(printf 'k%.0s' $(seq 1 33))"
# U+2028 is in the same stripped class as the control bytes and survives the JSON hand-off between the three
# stages (a raw control byte does not: vector vrl prints it unescaped and the next stage cannot parse it).
DP_SEP="$(printf '\xe2\x80\xa8')"
run_fixture "doppler-token-split-by-a-stripped-separator-is-redacted (the strip runs before the rule)" \
  "{\"message\":\"fetch failed with dp.""pt.${DP_HEAD}${DP_SEP}${DP_TAIL} rejected\"}" \
  '(.message | test("dp\\.\\[redacted\\] rejected"))' \
  '(.message | test("kkkkkkkkkkkkkkkkkkkk") | not)'
run_fixture "doppler-token-directly-after-a-stripped-separator-is-redacted (the rule also runs BEFORE the strip)" \
  "{\"message\":\"fetch failed with x${DP_SEP}dp.""pt.${DP_BODY} rejected\"}" \
  '(.message | test("xdp\\.\\[redacted\\] rejected"))' \
  '(.message | test("kkkkkkkkkkkkkkkkkkkk") | not)'
DP_MID="$(printf 'k%.0s' $(seq 1 25))"
DP_REST="$(printf 'k%.0s' $(seq 1 18))"
run_fixture "doppler-token-split-late-in-the-body-is-redacted-whole (the first pass tolerates stripped characters in the body)" \
  "{\"message\":\"fetch failed with dp.""pt.${DP_MID}${DP_SEP}${DP_REST} rejected\"}" \
  '(.message | test("dp\\.\\[redacted\\] rejected"))' \
  '(.message | test("kkkkkkkk") | not)'
run_fixture "doppler-token-after-a-separator-and-split-early-is-redacted-whole" \
  "{\"message\":\"fetch failed with x${DP_SEP}dp.""pt.kkkkkkkkkk${DP_SEP}${DP_TAIL} rejected\"}" \
  '(.message | test("xdp\\.\\[redacted\\] rejected"))' \
  '(.message | test("kkkkkkkk") | not)'
run_fixture "dp-prefix-with-a-six-letter-kind-passes-through-intact (the kind is two to five letters)" \
  "{\"message\":\"fetch failed with dp.abcdef.${DP_BODY} rejected\"}" \
  "(.message == \"fetch failed with dp.abcdef.${DP_BODY} rejected\")"
run_fixture "dp-label-after-a-dot-is-redacted-on-purpose (a documented over-redaction: a DNS label shaped like a token)" \
  '{"message":"registry.dp.eu.example-cloud-long-hostname.internal ok"}' \
  '(.message == "registry.dp.[redacted] ok")'

# --- A message that is not a string must still be scrubbed, never shipped raw (string! would abort and
# Vector would then pass the event on unmodified). Absent, integer and object messages each end as a string
# carrying the string-stage audit tag.
run_fixture "integer-message-is-coerced-and-scrubbed" \
  '{"message":12345}' \
  '(.message | type == "string")' \
  '(.pii_scrub_applied | endswith("+string"))'
run_fixture "absent-message-is-scrubbed-to-an-empty-string" \
  '{"other":"field"}' \
  '(.message | type == "string")' \
  '(.pii_scrub_applied | endswith("+string"))'
run_fixture "object-message-never-ships-raw" \
  '{"message":{"token":"fixture-only"}}' \
  '(.message | type == "string")' \
  '(.pii_scrub_applied | endswith("+string"))' \
  '(.message | test("fixture-only") | not)'

# --- AC5(c): line-injection chars stripped ---
run_fixture "line-injection-unicode" \
  '{"message":"foo bar bazqux"}' \
  '(.message == "foobarbazqux")'

# --- AC5(c): /api/auth/callback NOT redacted (UI-F1) ---
run_fixture "oauth-callback-path-preserved (UI-F1)" \
  '{"message":"GET /api/auth/callback/github 200 OK"}' \
  '(.message | test("/api/auth/callback/github"))'

# --- F2: OAuth query-param values redacted while path preserved (PR #4293 review) ---
run_fixture "oauth-callback-querystring-redacted (review F2)" \
  '{"message":"GET /api/auth/callback/github?code=ghu_AAAA1111&state=csrf-xyz 200"}' \
  '(.message | test("/api/auth/callback/github"))' \
  '(.message | test("code=\\[redacted\\]"))' \
  '(.message | test("state=\\[redacted\\]"))' \
  '(.message | test("ghu_AAAA1111") | not)' \
  '(.message | test("csrf-xyz") | not)'

# --- AC5(c): Arch-F2 ordering guard — structured branch SKIPS string scrub ---
# A pino-shape input with userid= in a non-message field should be parsed
# by structured (which doesnt touch the userid= substring inside arbitrary
# fields), and string scrub should be skipped to avoid JSON corruption.
run_fixture "ordering-guard-structured-skips-string (Arch-F2)" \
  '{"message":"{\"userId\":\"test-user-id\",\"raw_log\":\"foo userid=bar\",\"level\":\"info\"}"}' \
  '(.pii_scrub_applied | contains("structured"))' \
  '(.pii_scrub_applied | contains("string_skipped_already_parsed"))' \
  '(.message | fromjson | .raw_log == "foo userid=bar")'

# --- AC6: UTF-8 pepper fixture (assumes pepper already includes multi-byte) ---
# When invoked with the synthetic pepper that contains 'é', parity holds.
if [[ "${SENTRY_USERID_PEPPER}" == *é* ]]; then
  EXPECTED_HASH_UTF8=$(printf 'test-user-id' | openssl dgst -sha256 -hmac "$SENTRY_USERID_PEPPER" -hex | awk '{print $2}')
  run_fixture "utf8-pepper (AC6)" \
    "{\"message\":\"{\\\"userId\\\":\\\"test-user-id\\\",\\\"level\\\":\\\"info\\\"}\"}" \
    "(.message | fromjson | .userIdHash == \"$EXPECTED_HASH_UTF8\")"
else
  echo "  SKIP: utf8-pepper (AC6) — pepper does not contain multi-byte char"
fi

# ============================================================
# #4773 — app container journald source: routing + WARN+ filter
# ============================================================
echo
echo "=== #4773 app-container source assertions ==="

# (a) Routing wiring (vector validate proves connectivity; these pin the
#     REDACTION path — the app container must traverse pii_scrub, not bypass
#     it to the sink). Asserted against vector.toml directly.
assert_grep() {
  local desc="$1" pattern="$2"
  CASES=$((CASES + 1))   # ADR-193 #2 — in the ASSERTION helper, never in pass()/fail().
  if grep -qE "$pattern" "$VECTOR_TOML"; then
    pass "$desc"
  else
    fail "$desc: pattern not found in vector.toml: $pattern"
  fi
}
assert_grep "app_container_journald source exists" '^\[sources\.app_container_journald\]'
assert_grep "compaction reduce reads the app_container source" '^inputs = \["app_container_journald"\]'
assert_grep "warn filter reads the compaction output" '^inputs = \["app_container_compaction"\]'
assert_grep "app container routed THROUGH pii_scrub (redaction path, not sink-direct)" \
  '^inputs = \["inngest_terminator_filter", "system_journald", "app_container_warn_filter", "host_scripts_journald", "egress_gw_journald", "egress_audit_throttled_dedupe"\]'
# The marker chain is the ONLY addition (#9545): it carries a workspace id and a count, never a host.
assert_grep "egress audit throttle marker is the only addition to the scrub inputs, built from vector's internal metrics" \
  '^inputs = \["egress_audit_throttled_filter"\]'
assert_grep "tag_journald tags app-container lines source_kind=app_container" 'source_kind = "app_container"'

# (b) Redaction parity: a cron pino WARN+ line carrying a userId + an Art-9
#     user-content key (prompt) must be scrubbed identically to any other
#     source once it reaches pii_scrub. CONTAINER_NAME rides at the top level
#     (the Vector event shape) and must pass through unchanged.
run_fixture "app-container-cron-line (#4773 redaction parity)" \
  '{"message":"{\"level\":50,\"fn\":\"cron-growth-audit\",\"userId\":\"test-user-id\",\"prompt\":\"secret user prompt\",\"msg\":\"claude-eval nonzero exit\"}","CONTAINER_NAME":"soleur-web-platform"}' \
  '(.pii_scrub_applied | contains("structured"))' \
  '(.message | fromjson | has("prompt") | not)' \
  "(.message | fromjson | .userIdHash == \"$EXPECTED_HASH_TUI\")" \
  '(.message | fromjson | has("userId") | not)' \
  '(.message | fromjson | .fn == "cron-growth-audit")' \
  '(.CONTAINER_NAME == "soleur-web-platform")'

# (c) WARN+ filter behavior. Docker's journald driver maps the app container's
#     pino stdout (every level) to PRIORITY 6, so a journald PRIORITY filter
#     cannot distinguish levels — the filter parses the pino JSON `level`
#     instead. INFO/DEBUG (request firehose) drop; WARN/ERROR/FATAL ship;
#     non-JSON crash lines are kept. Extracted from vector.toml (single source
#     of truth) and the final if-expression bound to `.keep` for evaluation.
extract_filter_condition() {
  awk '
    $0 == "[transforms.app_container_warn_filter]" { in_block = 1; next }
    in_block && /^\[/ { in_block = 0 }
    in_block && /condition = '\'\'\''/ { capturing = 1; next }
    capturing && /^'\'\'\''/ { capturing = 0; in_block = 0; exit }
    capturing { print }
  ' "$VECTOR_TOML"
}
# Prefix the FIRST top-level `if` with `.keep = ` so --print-object exposes the
# boolean result (the preceding parse_json statement stays a standalone stmt).
FILTER_PROG=$(extract_filter_condition | sed '0,/^if /s//.keep = if /')
# Two-armed on purpose. This check used to record a verdict ONLY on failure, which made it
# invisible to the conservation identity below (a case with no verdict, or a verdict with no
# case, depending on where the increment sat). Every counted case records exactly one verdict.
CASES=$((CASES + 1))
if [[ -z "$FILTER_PROG" ]] || ! echo "$FILTER_PROG" | grep -c >/dev/null '\.keep = if '; then
  fail "app_container_warn_filter: condition extraction/rewrite failed"
else
  pass "app_container_warn_filter condition extracted and rewritten for evaluation"
fi

run_filter_fixture() {
  local name="$1" input_json="$2" expected="$3"
  local tmp out
  CASES=$((CASES + 1))   # ADR-193 #2 — in the ASSERTION helper, outside any `$( )`.
  tmp=$(mktemp)
  printf '%s\n' "$input_json" >"$tmp"
  if ! out=$("$VECTOR_BIN" vrl --input "$tmp" --print-object "$FILTER_PROG" 2>/tmp/vector-filter-err); then
    cat /tmp/vector-filter-err >&2
    fail "$name: vector vrl exited non-zero"; rm -f "$tmp"; return
  fi
  rm -f "$tmp"
  if echo "$out" | jq -e "(.keep == $expected)" >/dev/null 2>&1; then
    pass "$name (keep=$expected)"
  else
    fail "$name: expected keep=$expected, got: $out"
  fi
}
run_filter_fixture "filter DROPS pino INFO (level 30 firehose)" \
  '{"message":"{\"level\":30,\"fn\":\"cron-growth-audit\",\"msg\":\"stdout line\"}"}' "false"
run_filter_fixture "filter KEEPS pino WARN (level 40)" \
  '{"message":"{\"level\":40,\"msg\":\"warn\"}"}' "true"
run_filter_fixture "filter KEEPS pino ERROR (level 50 — cron nonzero exit)" \
  '{"message":"{\"level\":50,\"fn\":\"cron-growth-audit\",\"msg\":\"nonzero exit\"}"}' "true"
run_filter_fixture "filter KEEPS non-JSON crash line (fd2 stack)" \
  '{"message":"Segmentation fault (core dumped)"}' "true"
# Boundary + non-numeric-level edge cases (pin the >= 40 cut and the `?? 0`
# default so a future off-by-one or to_int regression is caught):
run_filter_fixture "filter DROPS pino just-below boundary (level 39)" \
  '{"message":"{\"level\":39,\"msg\":\"just below warn\"}"}' "false"
run_filter_fixture "filter DROPS JSON object missing level (?? 0 default)" \
  '{"message":"{\"msg\":\"no level field\",\"fn\":\"cron-x\"}"}' "false"
run_filter_fixture "filter KEEPS string-typed level (to_int parses \"40\")" \
  '{"message":"{\"level\":\"40\",\"msg\":\"string level\"}"}' "true"

# Canary-exclusion config pin (#4773): the source must use EXACT-value
# include_matches on the production container name only. systemd journal
# matching is FIELD=value equality, so this excludes `soleur-web-platform-canary`
# (which also logs to journald via ci-deploy.sh). A future widen to a prefix /
# regex would silently start ingesting canary lines and double Better Stack
# quota — pin the exact array so that change fails this gate.
assert_grep "source pins the exact production container names (app and unflushed count; no canary, no wildcard)" \
  '^include_matches\.CONTAINER_NAME = \["soleur-web-platform", "soleur-worktree-flush"\]$'

# ============================================================
# #5499 — host-script `logger -t` journald source: config assertions
# ============================================================
# Pure config greps (no vector binary needed for these — they verify the
# source's SHAPE, not its runtime behavior, which `vector validate` covers).
# Kept in this file so validate-vector-config.yml's apps/web-platform/test/infra/**
# path filter runs them on every vector.toml PR.
echo
echo "=== #5499 host-script source assertions ==="

# Extract the [sources.host_scripts_journald] block (its header line through the
# line before the next top-level [section]). Used by the AC1/AC2/AC3 checks below.
HOST_SCRIPTS_BLOCK=$(awk '
  $0 ~ /^\[sources\.host_scripts_journald\]/ { in_block=1; print; next }
  in_block && (/^\[/ || /^#/ || /^[[:space:]]*$/) { in_block=0 }
  in_block { print }
' "$VECTOR_TOML")

# AC1: the dedicated source exists and is a journald source.
CASES=$((CASES + 1))   # ADR-193 #2 — inline CALL SITE increment, never inside pass()/fail().
if [[ -n "$HOST_SCRIPTS_BLOCK" ]] && echo "$HOST_SCRIPTS_BLOCK" | grep -cE >/dev/null '^type = "journald"$'; then
  pass "host_scripts_journald source exists (type=journald)"
else
  fail "AC1: [sources.host_scripts_journald] with type=\"journald\" not found"
fi

# AC2: the block has NO include_matches.PRIORITY line. These host-script lines
# are PRIORITY 4-6 (user.warning / user.notice; #6536's inngest-heartbeat channel is
# PRIORITY 6); ANY PRIORITY filter would silently drop the very lines this source exists
# to capture. Regression guard.
#
# ANCHORED on the assignment construct, NOT the bare word `PRIORITY`. The block-extraction
# above only terminates on a COL-0 `#`, so the array's own indented comments stay inside
# HOST_SCRIPTS_BLOCK — and those comments must be free to explain WHY this source carries no
# PRIORITY filter (that reasoning is the whole point of #6536's Source-4-only fix). A bare
# token grep makes the guard and its own documentation mutually exclusive: it false-FAILS on
# the prose. A comment line cannot produce `include_matches.PRIORITY =`.
CASES=$((CASES + 1))
if echo "$HOST_SCRIPTS_BLOCK" | grep -cE >/dev/null '^[[:space:]]*include_matches\.PRIORITY[[:space:]]*='; then
  fail "AC2: host_scripts_journald must NOT carry an include_matches.PRIORITY line (would drop PRIORITY 4-5 host-script lines)"
else
  pass "host_scripts_journald has no PRIORITY filter (captures PRIORITY 4-5)"
fi

# AC3: drift guard — the SYSLOG_IDENTIFIER tag set MUST equal the set of infra
# scripts that actually emit under one. Derive the expected set from the
# scripts themselves so a NEW tag (or a removed one) that is not
# mirrored into this source fails CI. Two independent emission channels feed a
# journal SYSLOG_IDENTIFIER, and each is derived on its own terms below.
INFRA_DIR="$REPO_ROOT/apps/web-platform/infra"
EXPECTED_TAGS=$(
  for f in "$INFRA_DIR"/*.sh; do
    # (#13157) A test suite is never an emitter: its unit-text fixtures carry column-0
    # `SyslogIdentifier=` lines for hosts that run no Vector (bastion.test.sh models the bastion's
    # bastion-kernel-marker.service), and deriving from them demanded a vector.toml entry for a tag
    # no web host emits. Every tag a *.test.sh yielded on 2026-12-02 other than that one is also
    # derived from a shipped source, so this drops nothing real.
    case "$f" in *.test.sh) continue ;; esac
    # Channel A (#6536) — a systemd unit heredoc's EXPLICIT `SyslogIdentifier=<tag>`,
    # which retags everything the unit writes (here: doppler's AND curl's stderr).
    # Derived unconditionally, BEFORE the `logger -t` gate below, because the two
    # channels are independent: the heartbeat unit ships under this tag whether or not
    # any `logger -t` call exists in the file. Coupling them would mean a post-cutover
    # removal of the now-pointless dark arm (a `logger -t` form) silently drops
    # `inngest-heartbeat` from EXPECTED — and AC3's failure text would then instruct the
    # engineer to delete the tag from vector.toml, re-blinding the exact channel #6536
    # exists to open. Derived, NOT folded into SYSTEMD_UNIT_IDENTIFIERS below: that list
    # is for identifiers no source line can yield (a bare binary basename), and parking a
    # derivable tag there would trade lockstep for the bypass its own comment forbids.
    grep -hoP '^SyslogIdentifier=\K[a-z0-9-]+$' "$f"
    # Channel B — a real `logger -t` invocation, NOT a comment mention (e.g. ci-deploy.sh
    # has a `# … logger -t …` doc comment) — a stdout-only script that merely
    # documents logger -t must not be pulled in. Four real forms are accepted:
    #   1. a direct `logger -t` at line-start or after a pipe, INCLUDING the absolute-path
    #      form `/usr/bin/logger -t` (#9963 — the systemd-path control emit; the #6556
    #      ExecStart precedent at inngest-bootstrap.sh:482 sits inside a unit heredoc and
    #      is covered by Channel A instead). The optional `/?([[:alnum:]_.-]+/)*` path
    #      prefix admits any (relative or absolute) `…/logger` invocation without
    #      matching a `notalogger` word — a real emission shape the narrow form would
    #      have missed silently;
    #   2. the fixture-seam form `"${CUTOVER_LOGGER_CMD:-logger}" -t` used by
    #      inngest-cutover-flip.sh (#6178) — the default `logger` sink wrapped so CI
    #      can inject a recorder;
    #   3. (#6536) a logger call carried inside a sed REPLACEMENT string — i.e. rendered
    #      into a generated script at bootstrap time rather than executed by the script
    #      itself. inngest-bootstrap.sh substitutes @@DARK_ARM@@ into the heartbeat ping
    #      script this way, so its `logger -t` sits after a literal `\n` in the sed
    #      expression and matches neither form 1 nor 2. Without this alternative the file
    #      never enters the loop, its LOG_TAG is never derived, and the tag it really does
    #      ship escapes the drift guard SILENTLY — an unmatched emission shape is a hole in
    #      the guard, not caught drift.
    # All four ship to the journal under SYSLOG_IDENTIFIER.
    grep -qE '(^|\|)[[:space:]]*/?([[:alnum:]_.-]+/)*logger -t|:-logger\}" -t|\\n[[:space:]]*/?([[:alnum:]_.-]+/)*logger -t' "$f" || continue
    # A file's LOG_TAG= feeds EXPECTED only when a `-t` call actually passes
    # it (#9534) — cron-egress-resolve.sh is the counterexample: its LOG_TAG is
    # the textual prefix log() echoes to stdout (which ships under the unit's
    # ExecStart basename, never as a SYSLOG_IDENTIFIER the journald source
    # allowlist would match), while the file's sole `logger -t` call uses the
    # literal dedicated `egress-gw-probe` tag so only the probe heartbeat
    # (~288 rows/day) ships, not the resolver's ~2k rows/day of routine lines.
    # Deriving `cron-egress-resolve` here would demand a vector.toml entry for
    # a tag that is never emitted — a fake drift the guard would then read as
    # licence to ship the very volume the dedicated tag exists to avoid.
    grep -qE -- '-t[[:space:]]+"?\$?\{?LOG_TAG\}?"?' "$f" \
      && grep -hoP '^\s*(readonly\s+)?LOG_TAG="\K[^"]+' "$f"
    # Channel B/4 (#9534) — a literal `logger -t <tag>` call site, the emission
    # shape the LOG_TAG indirection cannot see. Same hole class as the
    # sed-replacement form (Channel B/3) and the cloud-init literal (Channel
    # D): the call ships under SYSLOG_IDENTIFIER=<literal> whether or not the
    # file carries a LOG_TAG. Anchored to the same call forms as the gate —
    # including the absolute-path `/usr/bin/logger -t` form (#9963) — so a
    # comment mention (e.g. ci-deploy.sh's `# … logger -t …` doc comment)
    # still cannot enter the set.
    grep -hoP '(^|\|)[[:space:]]*/?([[:alnum:]_.-]+/)*logger -t[[:space:]]+\K[a-z0-9-]+' "$f"
    grep -hoP ':-logger\}" -t[[:space:]]+\K[a-z0-9-]+' "$f"
    grep -hoP '\\n[[:space:]]*/?([[:alnum:]_.-]+/)*logger -t[[:space:]]+\K[a-z0-9-]+' "$f"
  done
  # #6556 Part 1 coverage extension — explicit SyslogIdentifier= in STANDALONE unit files
  # (*.service) and cloud-init write_files unit bodies (*.yml). These are NOT .sh heredocs and
  # were invisible to the pre-#6556 infra/*.sh-only scan. A comment never matches: the anchor
  # requires SyslogIdentifier= at line-start (the optional indentation covers the YAML-embedded
  # case). luks-monitor.service ships SyslogIdentifier=luks-monitor here (idempotent with the
  # #6627 luks-monitor.sh logger -t derivation — the union is sort -u'd at line ~442).
  grep -rhoP '^[[:space:]]*SyslogIdentifier=\K[a-z0-9-]+' "$INFRA_DIR"/*.service "$INFRA_DIR"/cloud-init*.yml 2>/dev/null
  # Channel D (#7228) — a `logger -t <literal>` inside a cloud-init write_files SCRIPT body.
  # Not a systemd unit, so it has no SyslogIdentifier= for the line above to find, and not a
  # .sh file, so the LOG_TAG= loop above never opens it: inngest-boot-phone-home.sh lives
  # entirely inside cloud-init-inngest.yml. Before this line the tag was underivable, and the
  # only ways to allowlist it were to hand-park it in SYSTEMD_UNIT_IDENTIFIERS (which that
  # list's own comment forbids — it is for unit-BINARY identifiers, not a drift-guard bypass)
  # or to leave the emitter silent. An unmatched EMISSION SHAPE is a hole in this guard rather
  # than caught drift — the same reasoning that added the sed-replacement form as Channel B/3.
  #
  # The tag is a LITERAL here, unlike the .sh convention of a LOG_TAG= assignment, and that is
  # correct for this channel: the LOG_TAG indirection exists so the .sh loop can derive a tag
  # from a file whose logger calls are heredoc-hidden. This extraction reads the call itself,
  # so the literal IS the derivation. `-oP` on the call shape (not a bare token) keeps a prose
  # mention of the tag from feeding the set.
  grep -rhoP '^[[:space:]]*/?([[:alnum:]_.-]+/)*logger -t \K[a-z0-9-]+' "$INFRA_DIR"/cloud-init*.yml 2>/dev/null
)
# #6178: some legitimate SYSLOG_IDENTIFIER entries come from a systemd UNIT's binary
# writing to stdout — NOT from a `logger -t` call in infra/*.sh — so they are not
# derivable above. webhook.service runs `/usr/local/bin/webhook -verbose` with no
# SyslogIdentifier override, so systemd tags its stdout SYSLOG_IDENTIFIER=webhook (the
# binary basename). Fold these into EXPECTED so AC3 still enforces logger-tag lockstep
# (a new/removed logger tag not mirrored here fails CI) without flagging the binary
# channel. Keep this list to genuine unit-binary identifiers, not a drift-guard bypass.
#
# `sshd` (2026-07-28 incident): sshd(8) sets SYSLOG_IDENTIFIER=sshd natively — there is no
# SyslogIdentifier= line in infra/*.sh to derive it from, because the unit ships with the OS
# rather than being one of ours. Same category as `webhook`, opposite reason: webhook inherits
# its tag from the ExecStart basename, sshd sets its own. Verified on web-1: 193/200 sampled
# auth records carry exactly `sshd`. Its vector.toml entry exists so "did anyone authenticate
# to prod?" is answerable from Better Stack instead of requiring an SSH session into the host
# (hr-no-ssh-fallback-in-runbooks). Removing it here without removing it from vector.toml — or
# vice versa — fails AC3; they are a lockstep pair.
SYSTEMD_UNIT_IDENTIFIERS="webhook
sshd"
EXPECTED_TAGS=$(printf '%s\n%s\n' "$EXPECTED_TAGS" "$SYSTEMD_UNIT_IDENTIFIERS" | grep -v '^$' | sort -u) || true
# AC3 PRIORITY-arm exemption registry (#9963) — tags the census above derives from a real
# `logger -t` call site that must NOT join the Source 4 include_matches.SYSLOG_IDENTIFIER
# allowlist, because their rows already ship through Source 1's include_matches.PRIORITY
# arm: under Vector's OR-over-record-fields contains_match (journald.rs @ v0.43.1), EVERY
# row at PRIORITY {3,4} from ANY unit is admitted by inngest_journald (PRIORITY 0-2 moved to Source 2 under the #6551 partition). Same documented-
# reason discipline as SYSLOG_TAG_EXCLUSIONS below — the census is the chokepoint, so a
# derived tag must either sit in the Source 4 allowlist OR carry a registered exemption;
# a tag with NEITHER disposition is exactly the drift AC3's tag-set equality catches.
# PREMISE DISCIPLINE: an exemption asserts the emit rides the PRIORITY {3,4} arm — so every
# entry's emitter must carry a `-p <3|4>` (or SyslogIdentifier+priority) pin elsewhere
# (today: journald-config.test.sh's `-p err` arm for the systemd control). Exempting a
# default-priority (notice=6) emitter would register a tag that ships nowhere.
declare -A PRIORITY_ARM_EXEMPTIONS=(
  [systemd]="SOLEUR_SYSTEMD_JOURNALD_CONTROL (#9963): the positive control proving the SYSLOG_IDENTIFIER=systemd delivery path. It MUST ride Source 1's PRIORITY {3,4} admission arm — the arm real PID-1 'Failed to start' rows take — which is why it is emitted at -p err (PRIORITY 3) and why adding 'systemd' to Source 4 is the named trap: an exact-tag entry would also ship every PID-1 PRIORITY-6 Started/Stopped line, the quota blow the vector.toml Source 4 header documents."
)
# DERIVED_TAGS keeps the pre-exemption census for the stale-exemption arm below: an
# exemption that no emitter still produces is a dead registry entry — a future tag
# collision would silently inherit a disposition nobody decided on.
DERIVED_TAGS="$EXPECTED_TAGS"
for exempt_tag in "${!PRIORITY_ARM_EXEMPTIONS[@]}"; do
  EXPECTED_TAGS=$(printf '%s\n' "$EXPECTED_TAGS" | grep -vxF "$exempt_tag" || true)
done
# Array entries are quoted string MEMBERS of the include_matches.SYSLOG_IDENTIFIER
# array; tokenize only the array body (matcher line through `]`), comment-stripped,
# so layout variants (inline members, trailing comments, odd quoting) all derive —
# quoted TOML keys/values elsewhere in the block must not enter the set (#9963).
ACTUAL_TAGS=$(printf '%s\n' "$HOST_SCRIPTS_BLOCK" | awk '/include_matches\.SYSLOG_IDENTIFIER/{f=1} f{print} f&&/\]/{exit}' | sed 's/#.*$//' | grep -oE '"[a-zA-Z0-9._-]+"|'"'"'[a-zA-Z0-9._-]+'"'"'' | tr -d '"'"'"'"'"'" | sort -u || true)
CASES=$((CASES + 1))
if [[ -n "$EXPECTED_TAGS" && "$EXPECTED_TAGS" == "$ACTUAL_TAGS" ]]; then
  pass "SYSLOG_IDENTIFIER tag set matches the infra emitters ($(echo "$EXPECTED_TAGS" | grep -c .) tags)"
else
  fail "AC3: tag-set drift — host_scripts_journald array != the infra emitters.
    Reconcile in the direction the EMITTER dictates. A tag that is still emitted
    (a unit's SyslogIdentifier= or a live logger -t) but is missing from vector.toml
    means the channel does NOT ship — that is #6536 itself. Deleting the vector.toml
    entry to satisfy this assertion re-creates that bug; remove the EMITTER first, or
    add the entry.
    expected (from infra/*.sh SyslogIdentifier= units + logger -t scripts):
$(echo "$EXPECTED_TAGS" | sed 's/^/      /')
    actual (from vector.toml source array):
$(echo "$ACTUAL_TAGS" | sed 's/^/      /')"
fi

# AC3b (#6536): pin the SyslogIdentifier= channel as an INDEPENDENT derivation source.
# The heartbeat tag's justification is the unit's `SyslogIdentifier=inngest-heartbeat`,
# which ships doppler's and curl's stderr — NOT the dark arm's `logger -t`, which is
# cutover-scoped scaffolding and is meant to be deleted once the host goes live. If the
# two ever get re-coupled (e.g. the SyslogIdentifier= derivation is folded back inside
# the `logger -t` gate), removing the dark arm silently drops this tag from EXPECTED and
# AC3 starts demanding its deletion from vector.toml. Assert the channel yields the tag
# on its own, with no reference to any logger call.
SYSLOG_ID_DERIVED=$(grep -hoP '^SyslogIdentifier=\K[a-z0-9-]+$' "$INFRA_DIR"/*.sh | sort -u) || true
CASES=$((CASES + 1))
if printf '%s\n' "$SYSLOG_ID_DERIVED" | grep -cx >/dev/null 'inngest-heartbeat'; then
  pass "inngest-heartbeat derives from the unit's SyslogIdentifier= alone (independent of the dark arm)"
else
  fail "AC3b: inngest-heartbeat is no longer derivable from a SyslogIdentifier= line in infra/*.sh.
    Either the unit lost SyslogIdentifier=inngest-heartbeat (the #6536 regression — its
    stderr silently retags to the ExecStart basename 'doppler' and matches no vector.toml
    source), or the derivation was re-coupled to the logger -t gate. Do NOT satisfy this
    by deleting the vector.toml entry.
    SyslogIdentifier= derived from infra/*.sh:
$(printf '%s\n' "$SYSLOG_ID_DERIVED" | sed 's/^/      /')"
fi

# AC3c (#6556 Part 1) — basename coverage for STANDALONE unit files (the "beyond infra/*.sh"
# half). A systemd unit with NO SyslogIdentifier= tags its journal output with the ExecStart
# BINARY BASENAME (systemd default). That is the #6556 class: inngest-heartbeat once tagged as
# `doppler` and shipped to no source. Require every such basename (from *.service files that
# declare no SyslogIdentifier=) to be EITHER in the Source 4 allowlist OR in the documented
# exclusion list — never silently un-covered. AC3/AC3b cover EXPLICIT declarations; this covers
# the implicit basename channel that AC3 cannot see.
#
# BOUNDED SCOPE (decision-challenge T1 / plan task 4.4 — no general ExecStart parser): the
# basename channel here scans ONLY standalone `*.service` files. Systemd units rendered as `.sh`
# heredocs (server/vector tag as `doppler`; heartbeat/failure-log carry explicit
# SyslogIdentifier=) and units defined inline in cloud-init `write_files` (e.g.
# inngest-nftables.service on the dedicated inngest host → basename `inngest-nftables.sh`, a
# firewall oneshot whose output ships to NO source and is intentionally not diagnostic-critical)
# are NOT basename-checked here. The EXPLICIT SyslogIdentifier=/logger-t derivation above IS
# extended to those file types, so a future such unit that declares SyslogIdentifier= is caught;
# a future heredoc/cloud-init unit WITHOUT SyslogIdentifier= is a known coverage gap — such a
# unit must carry an explicit SyslogIdentifier= (or the basename loop must be extended to its
# file type) to be guarded. Also note the exclusions below are COARSE by wrapper basename: a
# future unit wrapping a REAL emitter in `/bin/sh -c` is silently covered by the `sh` exclusion,
# so its payload must log under its own allowlisted logger -t tag.
#
# `doppler` is NO LONGER an exclusion (#7761). It covered inngest-cutover-flip.service and
# inngest-redis.service; both now declare SyslogIdentifier=, so AC3c-stale below correctly
# reported the entry dead and this removal is what it asked for. The consequence is a STRICTER
# guard, and it is the point: a future `doppler run`-wrapped unit that forgets SyslogIdentifier=
# is now a VIOLATOR here rather than silently inheriting a wrapper exclusion — which is exactly
# how inngest-cutover-flip.service spent months writing every diagnostic to a `doppler` tag no
# Vector source admits.
#
# The explicit-exclusion half: a basename that legitimately does NOT ship to Source 4, WITH a
# reason. Keep this to genuine wrapper basenames, never a lockstep bypass for a real emitter.
declare -A SYSLOG_TAG_EXCLUSIONS=(
  [sh]="shared /bin/sh wrapper basename (cron-egress-{firewall,resolve}, cron-egress-alarm@, container-restart-monitor). Not a per-unit diagnostic channel — those units' payload scripts log under their own logger -t tags (covered by AC3); the bare /bin/sh wrapper carries nothing to ship."
  [sysctl]="sysctl(8) wrapper basename (bwrap-userns-sysctl.service, #6459 Phase 2.2). A one-shot that sets kernel.apparmor_restrict_unprivileged_userns=0 and exits — no per-unit diagnostic payload; a set failure surfaces via systemd unit-state, not a log line, so the bare 'sysctl' channel is not a Source 4 log surface."
  [orphan-reaper.sh]="orphan-workspace reaper basename (orphan-reaper.service/.timer, #6459 Phase 2.2). Its output names /workspaces paths (a potential user-identifier PII surface), so it is DELIBERATELY not shipped to the Better Stack Source 4 log store; reaper malfunction is a timer-liveness/alarm concern (its own emit path), not a log-content one."
  [stunnel4]="stunnel4 daemon basename (soleur-webhook-tls.service, #13782). Routine LOG5 connection lines (~2,300/day) are deliberately excluded from Source 4; daemon ERR/WARN/CRIT faults still ship via Sources 1 & 2 PRIORITY arms, while structured liveness/expiry/TLS-downgrade telemetry ships via SyslogIdentifier=webhook-tls-health."
  [keyward-enroll.sh]="keyward enroll wrapper basename (keyward-enroll@.service, git-data host, #13890 B-2). journald is not its observability channel: the git-data host runs no Vector agent (vector.toml is delivered to the web host alone; see the git-data-nftables.service note in cloud-init-git-data.yml), so no tag on that host ships to Source 4, and a Source 4 entry for it would be a permanently dead source. keyward-enroll.sh emits its own rows to Better Stack and Sentry through git-data-emit: at most one keyward_enroll_ok (info) or keyward_enroll (error) row per run, best-effort (a --reprint without enrolled.json exits 0 with no row). A prd error row can page git-data-keyward and a prd ok row with kw_warn=1 can page git-data-keyward-hygiene, each throttled per (rule, issue group); a rehearsal row or a clean ok row pages nothing (test/sentry-git-data-keyward-op-contract.test.ts). No SyslogIdentifier= either: the unit is embedded in the git-data user_data, whose headroom floor is 512 B."
)

SERVICE_BASENAMES=""
SERVICE_BASENAME_VIOLATORS=""
SERVICE_SCANNED=0
BN_DERIVED=0
for svc in "$INFRA_DIR"/*.service; do
  SERVICE_SCANNED=$((SERVICE_SCANNED+1))
  # A unit that declares SyslogIdentifier= is covered by AC3 above, not by its basename.
  grep -qE '^[[:space:]]*SyslogIdentifier=' "$svc" && continue
  # Effective identifier = basename of the ExecStart binary (first non-space token). `^ExecStart=`
  # does NOT match ExecStartPre= (needs '=' right after ExecStart).
  binpath=$(grep -m1 -oE '^ExecStart=[^[:space:]]+' "$svc" | sed 's/^ExecStart=//') || true
  [[ -z "$binpath" ]] && continue
  tag="$(basename "$binpath")"
  SERVICE_BASENAMES+="$tag"$'\n'
  BN_DERIVED=$((BN_DERIVED+1))
  # Covered if shipped (in the allowlist) OR excluded-with-reason.
  printf '%s\n' "$ACTUAL_TAGS" | grep -cxF >/dev/null "$tag" && continue
  [[ -n "${SYSLOG_TAG_EXCLUSIONS[$tag]+x}" ]] && continue
  SERVICE_BASENAME_VIOLATORS+="$(basename "$svc") tags as '$tag' (ExecStart basename) — add SyslogIdentifier= + a Source 4 entry, or exclude '$tag' with a reason"$'\n'
done

CASES=$((CASES + 1))
if [[ "$SERVICE_SCANNED" -lt 1 || "$BN_DERIVED" -lt 3 ]]; then
  fail "AC3c non-vacuity: expected >=1 .service scanned and >=3 basenames derived, got scanned=$SERVICE_SCANNED derived=$BN_DERIVED (extractor broke → the coverage check would pass vacuously)"
elif [[ -n "$SERVICE_BASENAME_VIOLATORS" ]]; then
  fail "AC3c (#6556): a standalone unit tags as its ExecStart basename and is neither in Source 4 nor excluded:
$(printf '%s' "$SERVICE_BASENAME_VIOLATORS" | sed 's/^/      /')"
else
  pass "every no-SyslogIdentifier .service basename is allowlisted or excluded-with-reason ($SERVICE_SCANNED units scanned, $BN_DERIVED basenames)"
fi

# AC3c-disjoint: an exclusion must NOT also be a shipped tag (a tag is shipped OR excluded, never both).
EXCL_SHIPPED=""
for k in "${!SYSLOG_TAG_EXCLUSIONS[@]}"; do
  printf '%s\n' "$ACTUAL_TAGS" | grep -cxF >/dev/null "$k" && EXCL_SHIPPED+="$k "
done
CASES=$((CASES + 1))
if [[ -n "$EXCL_SHIPPED" ]]; then
  fail "AC3c-disjoint: exclusion(s) also present in the Source 4 allowlist (a tag is either shipped OR excluded): $EXCL_SHIPPED"
else
  pass "exclusion set is disjoint from the Source 4 allowlist"
fi

# AC3c-stale: every exclusion must correspond to a basename a real .service actually produces —
# a dead exclusion for a non-existent emitter is drift the guard should surface.
STALE_EXCL=""
for k in "${!SYSLOG_TAG_EXCLUSIONS[@]}"; do
  printf '%s\n' "$SERVICE_BASENAMES" | grep -cxF >/dev/null "$k" || STALE_EXCL+="$k "
done
CASES=$((CASES + 1))
if [[ -n "$STALE_EXCL" ]]; then
  fail "AC3c-stale: exclusion(s) for a basename no .service produces — remove the dead exclusion: $STALE_EXCL"
else
  pass "every exclusion corresponds to a real .service ExecStart basename"
fi

# AC3d (#9963): the PRIORITY_ARM_EXEMPTIONS registry — derived-but-never-allowlisted
# tags. Two directions, mirroring AC3c-disjoint/AC3c-stale:
EXEMPT_SHIPPED=""
for k in "${!PRIORITY_ARM_EXEMPTIONS[@]}"; do
  printf '%s\n' "$ACTUAL_TAGS" | grep -cxF >/dev/null "$k" && EXEMPT_SHIPPED+="$k "
done
CASES=$((CASES + 1))
if [[ -n "$EXEMPT_SHIPPED" ]]; then
  fail "AC3d-disjoint (#9963): PRIORITY-arm exemption(s) also present in the Source 4 allowlist — a tag is either PRIORITY-arm-shipped OR allowlisted, never both. Adding 'systemd' here ships every PID-1 PRIORITY-6 line (the quota trap): $EXEMPT_SHIPPED"
else
  pass "PRIORITY-arm exemptions are disjoint from the Source 4 allowlist (${#PRIORITY_ARM_EXEMPTIONS[@]} registered)"
fi

STALE_EXEMPT=""
for k in "${!PRIORITY_ARM_EXEMPTIONS[@]}"; do
  printf '%s\n' "$DERIVED_TAGS" | grep -cxF >/dev/null "$k" || STALE_EXEMPT+="$k "
done
CASES=$((CASES + 1))
if [[ -n "$STALE_EXEMPT" ]]; then
  fail "AC3d-stale (#9963): PRIORITY-arm exemption(s) for a tag the census no longer derives — either the control emit was removed (restore it: the systemd delivery path loses its positive control) or the tag was renamed (update the registry): $STALE_EXEMPT"
else
  pass "every PRIORITY-arm exemption corresponds to a derived logger -t tag"
fi

# AC4: redaction-boundary guard (GDPR) — host_scripts_journald must traverse the
# 3-stage pii_scrub chain (be an input of pii_scrub_drop_userdata), never bypass
# it to the sink. A new source skipping redaction is a privacy regression.
assert_grep "host_scripts_journald is an input of pii_scrub_drop_userdata (redaction-boundary guard)" \
  '^inputs = \[.*"host_scripts_journald".*\]'

# #7898 §2: Source 2 (system_journald) is the off-box sink for every host-script
# refusal / failed-send crit row (`logger -p user.crit -t <unit>` lands as
# PRIORITY=2 and this source admits PRIORITY 0-2 from ANY unit, so no per-unit
# allowlist entry is needed). One row pins the three facts that sink depends
# on — the PRIORITY set, the three-unit exclusion list (a widened exclusion
# would silently drop a monitor), and membership in the scrub chain — scoped to
# the [sources.system_journald] block so a same-named key elsewhere cannot
# satisfy it.
SRC2_BLOCK="$(awk '/^\[sources\.system_journald\]/{f=1; next} f && /^\[/{exit} f' "$VECTOR_TOML")"
CASES=$((CASES + 1))
if [[ -z "$SRC2_BLOCK" ]]; then
  fail "Source 2 drift (#7898): [sources.system_journald] block not found in vector.toml"
elif ! grep -qE '^include_matches\.PRIORITY = \["0", "1", "2"\]$' <<<"$SRC2_BLOCK"; then
  fail "Source 2 drift (#7898): include_matches.PRIORITY is no longer exactly [\"0\", \"1\", \"2\"] — the host-script crit rows (logger -p user.crit = PRIORITY 2) would stop shipping"
elif ! grep -qE '^exclude_units = \["inngest-server\.service", "inngest-trace-retention\.service", "soleur-inngest-tls\.service"\]$' <<<"$SRC2_BLOCK"; then
  fail "Source 2 drift (#7898): exclude_units widened/changed (it carries exactly the three units Source 1 includes) — a monitor unit added here would lose its off-box refusal path"
elif ! grep -qE '^inputs = \[.*"system_journald".*\]' "$VECTOR_TOML"; then
  fail "Source 2 drift (#7898): system_journald is no longer an input of the pii_scrub chain"
else
  pass "Source 2 (system_journald) admits PRIORITY 0-2 from any unit (three exclusions) and feeds the scrub chain — the #7898 crit-row sink holds"
fi

# #9963 + #6551 partition: Source 1 (inngest_journald) is the admission arm the
# SYSLOG_IDENTIFIER=systemd positive-control row rides. Under OR-over-record-fields
# contains_match, `include_units` merges into include_matches._SYSTEMD_UNIT, so this
# source admits the server, trace-retention, and TLS units (ANY priority) OR
# `PRIORITY ∈ {3,4}` minus the exclude_matches sets (the #6551 static partition:
# untagged PRIORITY 0-2 rows belong to Source 2 alone; S4 tags and container stderr
# belong to their own arms — double-admission windows closed). Two facts are
# load-bearing and pinned here, scoped to the [sources.inngest_journald] block so a
# same-named key elsewhere cannot satisfy them:
#   - the PRIORITY set: dropping "3" would lose the PRIORITY-3 control row (and every
#     real systemd 'Failed to start' row) → consumers go unshipping;
#   - the pii_scrub input: dropping the source from the redaction chain would ship
#     un-scrubbed host rows, the privacy regression the AC4 boundary guard names.
SRC1_BLOCK="$(awk '/^\[sources\.inngest_journald\]/{f=1; next} f && /^\[/{exit} f' "$VECTOR_TOML")"
CASES=$((CASES + 1))
if [[ -z "$SRC1_BLOCK" ]]; then
  fail "Source 1 drift (#9963): [sources.inngest_journald] block not found in vector.toml"
elif ! printf '%s\n' "$SRC1_BLOCK" | grep -cE '^include_matches\.PRIORITY = \["3", "4"\]$' >/dev/null; then
  fail "Source 1 drift (#9963 + #6551 partition): include_matches.PRIORITY is no longer exactly [\"3\", \"4\"] — the PRIORITY-3 systemd control row (and real 'Failed to start' rows) leaves the admission arm and silently stops shipping; PRIORITY 0-2 moved to Source 2 under the partition (untagged rows)"
elif ! printf '%s\n' "$SRC1_BLOCK" | grep -cE '^include_units = \["inngest-server\.service", "inngest-trace-retention\.service", "soleur-inngest-tls\.service"\]$' >/dev/null; then
  fail "Source 1 drift (#9963): include_units changed — the unit's own rows at every priority stop shipping"
elif [ "$(awk '/^\[transforms\.pii_scrub/{f=1; next} f && /^\[/{exit} f && /^inputs = /{print; exit}' "$VECTOR_TOML" | grep -c '"inngest_terminator_filter"')" = "0" ]; then
  fail "Source 1 drift (#9963): the terminator filter (the only reader of inngest_journald) is no longer an input of the pii_scrub chain (checked against the pii_scrub* transform block's own inputs line, not any inputs line)"
elif [ "$(awk '/^\[transforms\.pii_scrub/{f=1; next} f && /^\[/{exit} f && /^inputs = /{print; exit}' "$VECTOR_TOML" | grep -c '"inngest_journald"')" != "0" ]; then
  fail "Source 1 drift (terminator filter): the raw inngest_journald is an input of the pii_scrub chain again, so the filter is bypassed"
else
  pass "Source 1 (inngest_journald) admits the inngest-server, trace-retention, and TLS terminator units OR PRIORITY {3,4} from any unit and feeds the scrub chain through the terminator filter — the #9963+#6551 control-row arm holds"
fi

echo
# --- Accounting conservation (ADR-193 #3) ---------------------------------------------------
# The arm that catches a DISCARDED verdict. The floor below only catches "no assertions RAN";
# it cannot catch "assertions ran and their verdicts were thrown away", because CASES keeps its
# full value when pass()/fail() is a no-op. Every counted case records exactly one verdict, so
# PASS+FAIL MUST equal CASES.
#
# Ordered BEFORE the floor per ADR-193 #4: a neutered pass() deflates PASS, which would also
# trip a pass-reading pin and report the misleading "fixtures were deleted". This says "a
# verdict was discarded" instead, and names the harness-bug direction separately so a genuine
# slip does not read as a PII-scrubbing regression.
#
# Reported with `printf >&2` + `exit 1` DIRECTLY, never through fail(): a check that reports by
# calling the verdict helper increments the very counter the exit status reads, so neutering
# fail() would silence the rows AND the check meant to notice the silence. The literal
# `[FATAL] accounting` is load-bearing — guard-vacuity-floor's ARM 10 builds its conservation
# population by grepping that exact string.
if [[ $((PASS + FAIL)) -ne "$CASES" ]]; then
  printf '\n[FATAL] accounting: PASS+FAIL (%d) != CASES (%d).\n' \
    "$((PASS + FAIL))" "$CASES" >&2
  if [[ $((PASS + FAIL)) -lt "$CASES" ]]; then
    printf '  An assertion was counted but its verdict was not recorded — that is what a neutered pass()/fail() looks like.\n' >&2
  else
    printf '  A verdict was recorded at a call site with no `CASES=$((CASES + 1))` before it. This is a harness bug, not a product failure: add the increment at that call site.\n' >&2
  fi
  echo "=== Summary: $PASS passed, $FAIL failed ($CASES cases) ==="
  exit 1
fi

# --- Anti-vacuity floor (ADR-193 #1) --------------------------------------------------------
# This suite had NO floor at all: a harness that silently ran nothing — an `extract_vrl` that
# started returning empty, a `run_fixture` that early-returned, a deleted block of fixtures —
# printed a clean, smaller total and exited 0. That matters more here than in most suites: these
# fixtures are the only executable proof that userId/email/Bearer/Art-9 user-content redaction
# actually happens before log lines leave the host for Better Stack. A vacuous green here is how
# a scrubbing regression reaches a user wearing a checkmark.
#
# Reads the INDEPENDENT CASES counter and reports with `printf >&2` + `exit 1` DIRECTLY — it
# does NOT call fail(), because a floor enforced through the suspect cannot witness the suspect.
#
# Zero headroom against the current count, so any deletion is loud. The conditional utf8-pepper
# fixture is deliberately NOT counted in the floor (it only runs when the pepper carries a
# multi-byte char), so the pin is the guaranteed-minimum run. Ratchet when adding fixtures, and
# read a floor failure on an otherwise-green run as "you added rows, update this number".
# Ratcheted 36 -> 39 by #9963 (AC3d-disjoint + AC3d-stale + the Source-1 arm pin).
# Ratcheted 39 -> 42 by the terminator-journal change (the Doppler token shape: service token, personal token,
# ordinary dp. text; the floor was then 42 against 43 cases), then 51 and 53 by its review (body-length
# boundary pair, underscore anchor, strip order both ways, six-letter kind, the documented DNS-label
# over-redaction, a late split and a separator-plus-early-split, and the three non-string-message cases): the
# full current count of 55.
# Ratcheted 55 -> 57 by #12007 (the SOLEUR_HOST_KERNEL web and registry lines pass through unchanged).
PII_SCRUB_MIN_CASES=57
if (( CASES < PII_SCRUB_MIN_CASES )); then
  printf '\n[FATAL] anti-vacuity floor: only %d assertion(s) ran, expected >= %d.\n' \
    "$CASES" "$PII_SCRUB_MIN_CASES" >&2
  printf '  Fixtures were deleted or skipped; a green run here would be a PII-redaction coverage loss.\n' >&2
  echo "=== Summary: $PASS passed, $FAIL failed ($CASES cases) ==="
  exit 1
fi

echo "=== Summary: $PASS passed, $FAIL failed ($CASES cases) ==="
if [[ "$FAIL" -gt 0 ]]; then
  for f in "${FAILS[@]}"; do echo "  FAIL: $f"; done
  exit 1
fi
exit 0
