#!/usr/bin/env bash
# Offline tests for scripts/followthroughs/readonly-shell-token-12668.sh: Sentry is stubbed, nothing leaves the machine.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$SCRIPT_DIR/readonly-shell-token-12668.sh"

SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT

PASS=0
FAIL=0

# The stub answers only the exact request: Sentry answers a mistyped query with an empty list, which reads as "no events".
cat > "$SCRATCH/curl" <<'STUB'
#!/usr/bin/env bash
printf 'x\n' >> "$CALLS"
read -r header
[[ "$1 $2 $3 $4 $5 $6" == "--disable --noproxy * --proto =https -g" ]] || exit 91
[[ " $* " == *" --max-time 10 "* ]] || exit 92
[[ -z "${SSLKEYLOGFILE:-}" ]] || exit 95
[[ "$*" != *sntrys_* ]] || exit 97
[[ "$header" == 'header = "Authorization: Bearer sntrys_test"' ]] || exit 98
url="${*: -1}"
[[ "$url" == "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/?dataset=errors&"* ]] || exit 99
query="${url#*&query=}"
query="${query%%&*}"
[[ "$(printf '%b' "${query//%/\\x}")" == "$WANT_QUERY" ]] || exit 96
[[ "${url#*"&query=$query"}" == "&statsPeriod=24h&per_page=100&field=tags%5Bfeature%5D&field=tags%5Bop%5D&field=tags%5Bstatus%5D&field=tags%5Breason%5D&field=tags%5Bcause%5D&field=tags%5Bcode%5D&field=count()" ]] || exit 94
[[ -z "${MOCK_CURL_RC:-}" ]] || exit "$MOCK_CURL_RC"
printf '%s\nHTTP_STATUS:%s\n' "$MOCK_BODY" "${MOCK_STATUS:-200}"
STUB
chmod +x "$SCRATCH/curl"
export CALLS="$SCRATCH/calls"
export WANT_QUERY='project:web-platform environment:production (op:installation-token-scope-mismatch OR op:mint-gh-token OR op:bash-github-refused OR (feature:cc-push-registration reason:registered))'

# One row as Sentry sends it: an absent tag is null, or an empty string.
row() { # count, feature, op, status, reason, cause, code
  jq -cn '$ARGS.positional as [$n, $feature, $op, $status, $reason, $cause, $code]
    | {feature: $feature, op: $op, status: $status, reason: $reason, cause: $cause, code: $code}
    | with_entries(.key |= "tags[\(.)]" | .value |= if . == "" then null else . end) + {"count()": ($n | tonumber)}' --args "$@"
}
# Sentry lists the columns in meta.fields, also when no event matches.
META='{"fields":{"count()":"integer","tags[feature]":"string","tags[op]":"string","tags[status]":"string","tags[reason]":"string","tags[cause]":"string","tags[code]":"string"}}'
body() { printf '%s\n' "$@" | jq -cs --argjson meta "$META" '{data: ., meta: $meta}'; }
EMPTY="$(body "")"
CONVERSATIONS="$(row 7 cc-push-registration "" "" registered "" "")"
MISMATCH="$(row 1 github-app installation-token-scope-mismatch "" "" level_not_read "")"
MINT="$(row 3 cc-dispatcher mint-gh-token 422 http_error "" "")"
MINT_OTHER="$(row 2 cc-dispatcher mint-gh-token "" repo_unparsed "" "")"
REFUSED="$(row 9 cc-dispatcher bash-github-refused "" "" "" git_push_refused)"

pass() { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n' "$1"; }

# run <mode or ""> [VAR=value...]: sets out, rc and calls.
run() {
  local mode="$1"
  shift
  : > "$CALLS"
  rc=0
  out="$(env PATH="$SCRATCH:$PATH" SENTRY_ACTIONS_RO_TOKEN=sntrys_test SSLKEYLOGFILE=/dev/null "$@" bash "$PROBE" ${mode:+"$mode"} 2>&1)" || rc=$?
  calls="$(wc -l < "$CALLS" | tr -d ' ')"
}
# check <name> <exit code> <requests> <text> <mode or ""> [VAR=value...]
check() {
  local name="$1" want="$2" want_calls="$3" text="$4"
  shift 4
  run "$@"
  if [[ "$rc" == "$want" && "$calls" == "$want_calls" && "$out" == *"$text"* && "$out" != *sntrys_* ]]; then
    pass
  else
    fail "$name (want exit $want, $want_calls request(s) and \"$text\"; got exit $rc, $calls request(s))"
    printf '%s\n' "$out"
  fi
}

# ---- The default mode ----
check "conversations and nothing wrong" 0 1 "PASS: 7 conversation(s)" "" MOCK_BODY="$(body "$CONVERSATIONS")"
check "a scope mismatch" 1 1 "FAIL: 1 scope mismatch(es)" "" MOCK_BODY="$(body "$CONVERSATIONS" "$MISMATCH")"
check "the mismatch is listed with its cause" 1 1 "1  op=installation-token-scope-mismatch cause=level_not_read" "" MOCK_BODY="$(body "$MISMATCH")"
check "a mismatch outranks mint failures" 1 1 "FAIL: 1 scope mismatch(es)" "" MOCK_BODY="$(body "$MINT" "$CONVERSATIONS" "$MISMATCH")"
check "a mismatch outranks the missing conversation" 1 1 "FAIL: 1 scope mismatch(es)" "" MOCK_BODY="$(body "$MISMATCH")"
check "mint failures need an explanation" 5 1 "ACTION REQUIRED: 5 mint failure(s)" "" MOCK_BODY="$(body "$CONVERSATIONS" "$MINT" "$MINT_OTHER")"
check "a mint failure is listed with status and reason" 5 1 "3  op=mint-gh-token status=422 reason=http_error" "" MOCK_BODY="$(body "$MINT" "$MINT_OTHER")"
check "one without a status is listed too" 5 1 "2  op=mint-gh-token reason=repo_unparsed" "" MOCK_BODY="$(body "$MINT" "$MINT_OTHER")"
check "mint failures outrank the missing conversation" 5 1 "ACTION REQUIRED: 3 mint failure(s)" "" MOCK_BODY="$(body "$MINT")"
check "no conversation yet" 2 1 "NOT YET:" "" MOCK_BODY="$EMPTY"
check "refused commands alone are no conversation" 2 1 "NOT YET:" "" MOCK_BODY="$(body "$REFUSED")"
check "refused commands are normal use" 0 1 "9  op=bash-github-refused code=git_push_refused" "" MOCK_BODY="$(body "$CONVERSATIONS" "$REFUSED")"
check "an absent tag can be an empty string" 0 1 "7  feature=cc-push-registration reason=registered" "" \
  MOCK_BODY="$(body "$(jq -c 'map_values(. // "")' <<<"$CONVERSATIONS")")"
check "a tag value is cut down before it is printed" 5 1 "1  op=mint-gh-token reason=?b?x??" "" MOCK_BODY="$(body "$(row 1 cc-dispatcher mint-gh-token "" $'<b>x;\n' "" "")")"

# ---- A failed read is never a verdict ----
FULL="$(jq -cn --argjson r "$CONVERSATIONS" --argjson meta "$META" '{data: [range(100) | $r], meta: $meta}')"
STRAY="$(body "$CONVERSATIONS" "$(row 1 other other "" "" "" "")")"
NO_COUNT="$(body "$(jq -c 'del(."count()")' <<<"$CONVERSATIONS")")"
TEXT_COUNT="$(body "$(jq -c '."count()" = "7"' <<<"$CONVERSATIONS")")"
for mode in "" --self-test; do
  verdict="CANNOT ESTABLISH:"
  [[ -z "$mode" ]] || verdict="READONLY_TOKEN_STATUS_FAILED"
  check "[$mode] Sentry refuses" 3 1 "$verdict reason=http_403" "$mode" MOCK_STATUS=403 MOCK_BODY='{"detail":"no"}'
  check "[$mode] Sentry's reason is shown, cut down" 3 1 "Sentry: Validation failed for ?b?" "$mode" MOCK_STATUS=400 MOCK_BODY='{"detail":"Validation failed for <b>"}'
  check "[$mode] the request fails" 3 1 "$verdict reason=request_failed_28" "$mode" MOCK_CURL_RC=28 MOCK_BODY=
  check "[$mode] no data array" 3 1 "$verdict reason=unexpected_answer" "$mode" MOCK_BODY='{"detail":"x"}'
  check "[$mode] no JSON" 3 1 "$verdict reason=unexpected_answer" "$mode" MOCK_BODY='<html>'
  check "[$mode] an empty answer" 3 1 "$verdict reason=unexpected_answer" "$mode" MOCK_BODY=
  check "[$mode] a row that nobody asked for" 3 1 "$verdict reason=unexpected_answer" "$mode" MOCK_BODY="$STRAY"
  check "[$mode] a row without a count" 3 1 "$verdict reason=unexpected_answer" "$mode" MOCK_BODY="$NO_COUNT"
  check "[$mode] a count that is no number" 3 1 "$verdict reason=unexpected_answer" "$mode" MOCK_BODY="$TEXT_COUNT"
  check "[$mode] a column with another name" 3 1 "$verdict reason=unexpected_answer" "$mode" MOCK_BODY="${EMPTY/tags\[status\]/status}"
  check "[$mode] a full page may hide rows" 3 1 "$verdict reason=too_many_rows" "$mode" MOCK_BODY="$FULL"
  check "[$mode] no token" 3 0 "$verdict reason=token_missing_or_malformed" "$mode" SENTRY_ACTIONS_RO_TOKEN= MOCK_BODY="$FULL"
  check "[$mode] a token that would inject into curl's config" 3 0 "$verdict reason=token_missing_or_malformed" "$mode" SENTRY_ACTIONS_RO_TOKEN='sntry_"x' MOCK_BODY="$FULL"
done

# ---- --self-test: the read works, whatever the counts are ----
for answer in "$EMPTY" "$(body "$CONVERSATIONS" "$MISMATCH" "$MINT")"; do
  run --self-test MOCK_BODY="$answer"
  if [[ "$rc" == 0 && "$out" == READONLY_TOKEN_STATUS_OK && "$calls" == 1 ]]; then pass; else fail "--self-test (exit $rc): $out"; fi
done

check "an unknown argument" 64 0 "usage:" --selftest MOCK_BODY="$EMPTY"

# ---- Tracing is refused before anything is read ----
: > "$CALLS"
rc=0
out="$(env PATH="$SCRATCH:$PATH" SENTRY_ACTIONS_RO_TOKEN=sntrys_test bash -x "$PROBE" --self-test 2>&1)" || rc=$?
if [[ "$rc" == 78 && "$out" != *sntrys_* && ! -s "$CALLS" ]]; then pass; else fail "xtrace is not refused (exit $rc)"; fi

# ---- The names in the query are the names in the source ----
# The liveness event exists today; the three op names are held to the source and the rules by
# apps/web-platform/test/sentry-installation-token-alert-op-contract.test.ts.
SERVER="$SCRIPT_DIR/../../apps/web-platform/server"
if [[ "$(grep -cE '^ +feature: "cc-push-registration",$' "$SERVER/cc-github-push.ts")" == 1 ]] &&
  grep -qE '^ +const registered = reason === "registered";$' "$SERVER/cc-github-push.ts"; then
  pass
else
  fail "cc-github-push.ts no longer sends feature cc-push-registration with reason registered"
fi

printf '%s passed, %s failed\n' "$PASS" "$FAIL"
TOTAL=$((PASS + FAIL))
if [[ "$TOTAL" -lt 45 ]]; then
  printf '[FATAL] anti-vacuity floor: only %d check(s) ran, expected >= 45.\n' "$TOTAL" >&2
  exit 1
fi
if [[ "$FAIL" -gt 0 ]]; then
  exit 1
fi
