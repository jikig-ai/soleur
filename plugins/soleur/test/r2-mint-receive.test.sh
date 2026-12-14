#!/usr/bin/env bash
# pyramid-justified: the receiver's guards (one POST, nonce path, Host, Content-Type, Origin, the
# 127.0.0.1 bind) live in its real HTTP server boundary, so the suite backgrounds the real listener on
# a loopback port and talks to it with curl. Every background listener is killed and waited on by the
# EXIT trap (_r2mr_cleanup) and by finish_receiver.
# Guard 4 suite for scripts/r2-mint-receive.py (#13199 P4; plan §Guard Contract, Guard 4; CTO P4-17).
#
# PROPERTY. The receiver writes exactly two Doppler values, each on stdin under its own
# `doppler secrets set` call, only from one well-formed POST to its nonce path on 127.0.0.1. It never
# writes a value anywhere else (argv, stdout, stderr, files, tracebacks). Its last stdout line is one
# of `ok`, `shape-fail`, `doppler-fail`, `readback-fail`, `timeout` or `error`; the other lines it may
# print are the value-free `listen <url>` line and one `readback <NAME> len=<n>` line per value.
#
# ASSEMBLY. The single request handler, the single Doppler invocation helper, and the process's stdout
# and stderr. Doppler is a generated fake reached two ways at once: through the receiver's
# R2_MINT_RECEIVE_TOOLDIR seam (honoured only when both posted values carry the synthesized fixture
# prefix) and first on PATH, so a broken seam still never reaches a real doppler. The receiver hands
# doppler a constructed environment, so the fake finds its state from HOME alone ($R/home ->
# $R/doppler, mode in $R/doppler/mode). The fake records, per call, its argv (any element holding a
# 16+ hex run is stored as HEX<len>:<sha256>, never in clear), the stdin length, the stdin SHA-256
# and the NAMES of its exported environment. It keeps each value only as an od byte dump (never in
# clear, so the DISK row still holds) and `secrets get` answers with the decoded value, or in the
# stale mode with a different value of the same length. Like the real CLI, `secrets set` prints the
# value it received on stdout (the real one prints a table), so the receiver must discard that stream.
#
# MUTATION MATRIX (plan rows; each row is a labelled assertion group below):
#   M1  a second POST accepted after the first            -> M1.* (second POST, call count stays 2)
#   M2  a wrong nonce path accepted                       -> M2.* (404s, zero calls, still listening)
#   M3  a secret of 63 hex accepted                       -> M3.* (shape-fail, zero doppler calls)
#   M4  both names in one `doppler secrets set` call      -> M4.* (one name per set argv)
#   M5  a value in argv instead of stdin                  -> M5.* (argv HEX canary, stdin lengths)
#   M6  an exception message echoes the body              -> M6.* (canary grep over stdout and stderr)
#   M7  bind 0.0.0.0                                      -> M7.* (listen host, /proc/net LISTEN addr)
#   M8  run without -I                                    -> M8.* (exit 78, no listener, zero calls)
#   M9  `ok` without calling doppler                      -> M9.* (two set and two get calls)
#   M10 secret write ok, id write fails, `ok` printed     -> M10.* (doppler-fail, no readback, stderr
#       names the one key written; the secret is written before the id)
#   MH1 keys reordered, extra whitespace must PASS        -> MH1.*
#   MH2 a fake doppler that records nothing must RED      -> MH2.* (the dispatch oracle fails)
#   MH3 an assertion-count floor                          -> the R2MR_FLOOR block at the tail (printf + exit 1)
# Extra rows: SHAPE.* (other malformed bodies), SEAM.* (seam refusal), ARGS.*, ORIGIN.* (CORS for
# the dashboard-origin fetch), RB.* (readback-fail, including a stale same-length value), PATH.* (no
# seam), DISK.* (no value on disk), ENV.* (a redirecting variable refuses the start; doppler sees only
# the constructed environment), HOST.* / CT.* (Host and Content-Type refusals), TIMEOUT.* (the
# deadline is exit 6, not the usage code).
#
# Loopback only: the suite re-executes itself under `unshare -rn` with lo up when that works, else
# under dead proxies. The only sockets are the receiver's 127.0.0.1 listener and curl's client.
#
# Fixtures are synthesized at run time (random hex behind a fixed fixture prefix); no value is ever
# a literal in this file, on argv or on disk. No git is spawned.
#
# Mutation seam: R2MR_SUITE_RECEIVER points the suite at a sandbox copy of the receiver.
set -euo pipefail

# --- network block (Assembly) --------------------------------------------------------------------
if [[ -z "${R2MR_SUITE_NETBLOCK:-}" ]]; then
  if [[ -x /usr/bin/unshare && -x /usr/bin/ip ]] && /usr/bin/unshare -rn /usr/bin/ip link set lo up 2>/dev/null; then
    # shellcheck disable=SC2016  # $0 and $@ belong to the inner bash
    exec /usr/bin/unshare -rn /usr/bin/env R2MR_SUITE_NETBLOCK=unshare /usr/bin/bash -c \
      '/usr/bin/ip link set lo up && exec /usr/bin/bash "$0" "$@"' "$0" "$@"
  fi
  export R2MR_SUITE_NETBLOCK=proxy
  export http_proxy=http://127.0.0.1:9 HTTP_PROXY=http://127.0.0.1:9
  export https_proxy=http://127.0.0.1:9 HTTPS_PROXY=http://127.0.0.1:9
  export all_proxy=http://127.0.0.1:9 ALL_PROXY=http://127.0.0.1:9
fi

SUITE_ROOT=""
RPID=""
# Installed before test-helpers.sh is sourced, so its sandbox cleanup composes over this trap.
_r2mr_cleanup() {
  if [[ -n "$RPID" ]]; then
    kill "$RPID" 2>/dev/null || true
    wait "$RPID" 2>/dev/null || true
    RPID=""
  fi
  [[ -z "${R2MR_SUITE_KEEP:-}" && -n "$SUITE_ROOT" && -d "$SUITE_ROOT" ]] || return 0
  assert_fixture_dir "$SUITE_ROOT"
  rm -rf "$SUITE_ROOT"
}
trap _r2mr_cleanup EXIT

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd -P "$SCRIPT_DIR/../../.." && pwd -P)"
# shellcheck source=/dev/null  # test-helpers.sh, resolved from this file's directory at run time
source "$SCRIPT_DIR/test-helpers.sh"

RECEIVER="${R2MR_SUITE_RECEIVER:-$REPO_ROOT/scripts/r2-mint-receive.py}"
PY=/usr/bin/python3

echo "=== r2-mint-receive.py (Guard 4) ==="

# --- PRE: missing tools fail, never skip -----------------------------------------------------------
for tool in "$PY" /usr/bin/curl /usr/bin/timeout /usr/bin/sha256sum /usr/bin/od /usr/bin/env; do
  if [[ -x "$tool" ]]; then
    echo "  PASS: PRE.tools: $tool present"; PASS=$((PASS + 1))
  else
    echo "  FAIL: PRE.tools: $tool is missing"; FAIL=$((FAIL + 1))
  fi
done
case "$R2MR_SUITE_NETBLOCK" in
  unshare | proxy) echo "  PASS: PRE.net: outside network blocked by $R2MR_SUITE_NETBLOCK"; PASS=$((PASS + 1)) ;;
  *) echo "  FAIL: PRE.net: no network block"; FAIL=$((FAIL + 1)) ;;
esac
if [[ -f "$RECEIVER" ]]; then
  echo "  PASS: PRE.receiver: the receiver exists"; PASS=$((PASS + 1))
else
  echo "  FAIL: PRE.receiver: $RECEIVER does not exist (every row below will RED)"; FAIL=$((FAIL + 1))
fi

SUITE_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/r2mr.XXXXXX")"
FIX="$SUITE_ROOT/fixtures"
TOOLDIR="$FIX/tools"
assert_fixture_dir "$TOOLDIR"
mkdir -p "$TOOLDIR"

rand_hex() { od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n'; }
sha_of() { local d; d="$(printf '%s' "$1" | sha256sum)"; printf '%s' "${d%% *}"; }

# --- synthesized fixtures --------------------------------------------------------------------------
# FIXP is the receiver's fixture prefix: 12 hex characters, so a fixture is still a well-shaped R2
# value and a real one carries the prefix with probability 2^-48 per value.
FIXP="f1c7""f1c7""f1c7"
ID_NAME="TF_STATE_AWS_ACCESS_KEY_ID"
SEC_NAME="TF_STATE_AWS_SECRET_ACCESS_KEY"
PROJ="fixture-project"
CFG="fixture_config"
DASH_ORIGIN="https://dash.cloudflare.com"
ID_VAL="${FIXP}$(rand_hex 10)"
SEC_VAL="${FIXP}$(rand_hex 26)"
# Shaped like a real R2 pair (hex, no fixture prefix), for the seam refusal row.
REAL_ID="$(rand_hex 16)"
REAL_SEC="$(rand_hex 32)"
CANARY="BODYCANARY$(rand_hex 8)"
NEEDLES=("$ID_VAL" "$SEC_VAL" "${ID_VAL:12}" "${SEC_VAL:12}" "$REAL_ID" "$REAL_SEC" "$CANARY")
H_ID="$(sha_of "$ID_VAL")"
H_SEC="$(sha_of "$SEC_VAL")"

# The fake doppler. Quoted heredoc: nothing in its body expands here.
assert_fixture_dir "$TOOLDIR"
cat >"$TOOLDIR/doppler" <<'FAKE_DOPPLER'
#!/usr/bin/bash
# Fake doppler for r2-mint-receive.test.sh. Records argv shape, stdin length, stdin SHA-256 and the
# names of its exported environment per call; keeps a value only as an od byte dump, never in clear.
# The receiver gives doppler a constructed environment, so state is found from HOME ($R/home):
# $R/doppler holds the log, and $R/doppler/mode one of: ok, fail-set-1, fail-set-2, short-readback,
# stale, norecord.
set -u
case "${HOME:-}" in /?*/home) d="${HOME%/home}/doppler" ;; *) exit 90 ;; esac
[[ -d "$d" ]] || exit 90
mode=ok
[[ -f "$d/mode" ]] && mode="$(cat "$d/mode")"
envkeys="$(compgen -e | /usr/bin/grep -vxE 'PWD|OLDPWD|SHLVL|_' | /usr/bin/sort | /usr/bin/paste -sd, -)"
argrec=""
for a in "$@"; do
  if [[ "$a" =~ [0-9a-fA-F]{16} ]]; then
    h="$(printf '%s' "$a" | /usr/bin/sha256sum)"
    a="HEX${#a}:${h%% *}"
  fi
  argrec+="${argrec:+|}$a"
done
verb=other
[[ "${1:-}" == secrets && "${2:-}" == set ]] && verb=set
[[ "${1:-}" == secrets && "${2:-}" == get ]] && verb=get
name="${3:-}"
[[ "$name" =~ ^[A-Z][A-Z0-9_]*$ ]] || name=BADNAME
slen=- ssha=- v=""
if [[ "$verb" == set ]]; then
  v="$(cat; printf x)"; v="${v%x}"
  slen="${#v}"
  ssha="$(printf '%s' "$v" | /usr/bin/sha256sum)"; ssha="${ssha%% *}"
fi
if [[ "$mode" != norecord ]]; then
  printf 'call verb=%s args=%s stdin_len=%s stdin_sha=%s env=%s\n' "$verb" "$argrec" "$slen" "$ssha" "$envkeys" >>"$d/calls.log"
fi
case "$verb" in
  set)
    n=0; [[ -f "$d/setcount" ]] && n="$(cat "$d/setcount")"
    n=$((n + 1)); printf '%s\n' "$n" >"$d/setcount"
    if [[ "$mode" == "fail-set-$n" ]]; then
      # A doppler error that echoes the value it was given: the receiver must not relay stderr.
      printf 'Doppler Error: could not set %s\n' "$v" >&2
      exit 1
    fi
    # An od byte dump ("66 31 63 37 ..."): the stored form never holds a value's hex run in clear.
    printf '%s' "$v" | /usr/bin/od -An -v -tx1 >"$d/val.$name"
    # The real CLI prints the secret table, value included: the receiver must discard stdout.
    printf '| %s | %s |\n' "$name" "$v"
    exit 0 ;;
  get)
    [[ -f "$d/val.$name" ]] || { printf 'Doppler Error: no secret\n' >&2; exit 1; }
    hex="$(tr -d ' \n' <"$d/val.$name")"
    out="$(printf '%b' "$(printf '%s' "$hex" | /usr/bin/sed 's/../\\x&/g')")"
    case "$mode" in
      short-readback) out="${out:0:${#out}-1}" ;;
      # A different value of the same length: what a set that did not take effect leaves behind.
      stale) out="$(head -c "${#out}" /dev/zero | tr '\0' a)" ;;
    esac
    printf '%s\n' "$out"
    exit 0 ;;
esac
exit 64
FAKE_DOPPLER
chmod +x "$TOOLDIR/doppler"

# --- run harness -----------------------------------------------------------------------------------
RUN_N=0
R=""
FAKE_MODE=ok
RX_ENV=()
RRC=""
OUT=""
ERR=""
VERDICT=""
URL=""
NONCE=""
PORT=""
LISTEN_HOST=""
HTTP_CODE=""
HTTP_BODY=""
HTTP_HDRS=""
REQ_N=0

# new_run [mode] [seam|noseam]: a fresh run directory and fake-doppler state.
new_run() {
  RUN_N=$((RUN_N + 1))
  R="$FIX/run.$RUN_N"
  FAKE_MODE="${1:-ok}"
  assert_fixture_dir "$R"
  mkdir -p "$R/doppler" "$R/home" "$R/cwd"
  printf '%s\n' "$FAKE_MODE" >"$R/doppler/mode"
  RX_ENV=(PATH="$TOOLDIR:/usr/bin:/bin" HOME="$R/home" LANG=C.UTF-8)
  if [[ "${2:-seam}" == seam ]]; then RX_ENV+=(R2_MINT_RECEIVE_TOOLDIR="$TOOLDIR"); fi
  URL="" NONCE="" PORT="" LISTEN_HOST="" RRC="" OUT="" ERR="" VERDICT=""
}

# rx_fg <python flags...> -- <receiver args...>: run in the foreground; sets RRC, OUT, ERR, VERDICT.
rx_fg() {
  local flags=()
  while [[ "$1" != -- ]]; do flags+=("$1"); shift; done
  shift
  assert_fixture_dir "$R"
  RRC=0
  (cd "$R/cwd" && exec /usr/bin/env -i "${RX_ENV[@]}" /usr/bin/timeout 15 "$PY" "${flags[@]}" "$RECEIVER" "$@") \
    >"$R/out" 2>"$R/err" </dev/null || RRC=$?
  OUT="$(cat "$R/out")"; ERR="$(cat "$R/err")"
  VERDICT="$(tail -n 1 "$R/out")"
}

# start_receiver: the production launch shape (python3 -I, four arguments), in the background.
start_receiver() {
  assert_fixture_dir "$R"
  (cd "$R/cwd" && exec /usr/bin/env -i "${RX_ENV[@]}" /usr/bin/timeout 15 "$PY" -I "$RECEIVER" \
    "$ID_NAME" "$SEC_NAME" "$PROJ" "$CFG") >"$R/out" 2>"$R/err" </dev/null &
  RPID=$!
  local i line
  for ((i = 0; i < 200; i++)); do
    if [[ -s "$R/out" ]]; then
      line="$(head -n 1 "$R/out")"
      if [[ "$line" =~ ^listen\ http://([^:/]+):([0-9]{1,5})/([^[:space:]]+)$ ]]; then
        LISTEN_HOST="${BASH_REMATCH[1]}" PORT="${BASH_REMATCH[2]}" NONCE="${BASH_REMATCH[3]}"
        URL="http://127.0.0.1:$PORT/$NONCE"
        return 0
      fi
    fi
    kill -0 "$RPID" 2>/dev/null || break
    sleep 0.05
  done
  # Not listening: point requests at a closed port so every row fails loudly, not the suite.
  URL="http://127.0.0.1:9/none"
  return 0
}

finish_receiver() {
  RRC=0
  if [[ -n "$RPID" ]]; then wait "$RPID" || RRC=$?; fi
  RPID=""
  OUT="$(cat "$R/out")"; ERR="$(cat "$R/err")"
  VERDICT="$(tail -n 1 "$R/out")"
}

# req <method> <url> <body|-> [curl args...]: sets HTTP_CODE, HTTP_BODY, HTTP_HDRS. The body travels on
# curl's stdin, never argv or disk. REQ_CT (default application/json) is the body's Content-Type; an
# empty REQ_CT sends none.
REQ_CT=application/json
req() {
  local method="$1" url="$2" body="$3"
  shift 3
  assert_fixture_dir "$R"
  REQ_N=$((REQ_N + 1))
  local resp="$R/resp.$REQ_N" hdr="$R/hdr.$REQ_N" rc=0
  local base=(/usr/bin/curl -sS --noproxy '*' --max-time 4 -o "$resp" -D "$hdr" -w '%{http_code}' -X "$method")
  if [[ "$body" == - ]]; then
    HTTP_CODE="$("${base[@]}" "$@" "$url" 2>/dev/null </dev/null)" || rc=$?
  else
    HTTP_CODE="$(printf '%s' "$body" | "${base[@]}" -H "Content-Type:${REQ_CT:+ $REQ_CT}" "$@" --data-binary @- "$url" 2>/dev/null)" || rc=$?
  fi
  : "$rc"
  HTTP_BODY="" HTTP_HDRS=""
  if [[ -f "$resp" ]]; then HTTP_BODY="$(cat "$resp")"; fi
  if [[ -f "$hdr" ]]; then HTTP_HDRS="$(tr -d '\r' <"$hdr")"; fi
}

body_for() { printf '{"access_key_id":"%s","secret_access_key":"%s"}' "$1" "$2"; }

# Recorded-call readers. A missing log is zero calls.
n_calls() {
  local log="$R/doppler/calls.log"
  [[ -f "$log" ]] || { printf '0'; return 0; }
  awk -v v="verb=$1" '$2 == v { n++ } END { printf "%d", n }' "$log"
}
call_line() {
  local log="$R/doppler/calls.log"
  [[ -f "$log" ]] || return 0
  awk -v v="verb=$1" -v k="$2" '$2 == v { i++; if (i == k) { print; exit } }' "$log"
}
field() { local f; for f in $1; do [[ "$f" == "$2="* ]] && { printf '%s' "${f#"$2"=}"; return 0; }; done; return 0; }
n_hex_args() {
  local log="$R/doppler/calls.log"
  [[ -f "$log" ]] || { printf '0'; return 0; }
  awk '/args=[^ ]*HEX[0-9]/ { n++ } END { printf "%d", n }' "$log"
}
# env_sets: the distinct env= fields over every recorded call, one per line (empty for zero calls).
env_sets() {
  local log="$R/doppler/calls.log"
  [[ -f "$log" ]] || return 0
  awk '{ for (i = 1; i <= NF; i++) if ($i ~ /^env=/) print substr($i, 5) }' "$log" | sort -u
}

# tv <test args>: 0 when the test holds, 1 when not.
tv() { if test "$@"; then printf '0'; else printf '1'; fi; }
# has <haystack> <needle>: 0 when <needle> occurs in <haystack>, else 1.
has() { if [[ "$1" == *"$2"* ]]; then printf '0'; else printf '1'; fi; }
# re_tv <string> <regex>: 0 when <string> matches the ERE, else 1.
re_tv() { if [[ "$1" =~ $2 ]]; then printf '0'; else printf '1'; fi; }

# no_needles <label> <text>: none of the synthesized values or the canary appears in <text>.
needle_hits() {
  local text="$1" n hit=0
  shift
  for n in "$@"; do if [[ "$text" == *"$n"* ]]; then hit=1; fi; done
  printf '%s' "$hit"
}
no_needles() { assert_eq 0 "$(needle_hits "$2" "${NEEDLES[@]}")" "$1"; }

VOCAB_RE='^(listen http://127\.0\.0\.1:[0-9]{1,5}/[0-9a-f]{32}|readback [A-Z][A-Z0-9_]* len=[0-9]+|ok|shape-fail|doppler-fail|readback-fail|timeout|error)$'
VERDICT_RE='^(ok|shape-fail|doppler-fail|readback-fail|timeout|error)$'
# vocab_ok: every stdout line is in the vocabulary and exactly one line (the last) is a verdict.
vocab_ok() {
  local line bad=0 verdicts=0
  while IFS= read -r line; do
    [[ "$line" =~ $VOCAB_RE ]] || bad=1
    [[ "$line" =~ $VERDICT_RE ]] && verdicts=$((verdicts + 1))
  done <<<"$OUT"
  [[ "$bad" == 0 && "$verdicts" == 1 && "$VERDICT" =~ $VERDICT_RE ]] && { printf '0'; return 0; }
  printf '1'
}

# dispatch_ok: the oracle M9 and MH2 share: two set calls (secret then id, one name each, the value's
# length and digest on stdin, the exact argv) and two get calls (id then secret).
dispatch_ok() {
  local s1 s2 g1 g2
  s1="$(call_line set 1)"; s2="$(call_line set 2)"; g1="$(call_line get 1)"; g2="$(call_line get 2)"
  [[ "$(n_calls set)" == 2 && "$(n_calls get)" == 2 ]] || { printf '1'; return 0; }
  [[ "$(field "$s1" args)" == "secrets|set|$SEC_NAME|--project|$PROJ|--config|$CFG|--silent" ]] || { printf '1'; return 0; }
  [[ "$(field "$s2" args)" == "secrets|set|$ID_NAME|--project|$PROJ|--config|$CFG|--silent" ]] || { printf '1'; return 0; }
  [[ "$(field "$s1" stdin_len)" == 64 && "$(field "$s1" stdin_sha)" == "$H_SEC" ]] || { printf '1'; return 0; }
  [[ "$(field "$s2" stdin_len)" == 32 && "$(field "$s2" stdin_sha)" == "$H_ID" ]] || { printf '1'; return 0; }
  [[ "$(field "$g1" args)" == "secrets|get|$ID_NAME|--plain|--project|$PROJ|--config|$CFG" ]] || { printf '1'; return 0; }
  [[ "$(field "$g2" args)" == "secrets|get|$SEC_NAME|--plain|--project|$PROJ|--config|$CFG" ]] || { printf '1'; return 0; }
  printf '0'
}

# listen_addrs <port>: local addresses in LISTEN state on <port>, from /proc/net/tcp and tcp6.
listen_addrs() {
  local hp
  hp="$(printf '%04X' "$1")"
  awk -v p=":$hp" '$4 == "0A" && substr($2, length($2) - 4) == p { print $2 }' /proc/net/tcp /proc/net/tcp6 2>/dev/null || true
}

# ==================================================================================================
echo "--- instrument self-test ---"
got="$( (PASS=0; FAIL=0; assert_eq a b x >/dev/null; printf '%s/%s' "$PASS" "$FAIL") )"
assert_eq "0/1" "$got" "instrument: assert_eq counts a mismatch as a failure"
got="$( (PASS=0; FAIL=0; assert_eq a a x >/dev/null; printf '%s/%s' "$PASS" "$FAIL") )"
assert_eq "1/0" "$got" "instrument: assert_eq counts a match as a pass"
assert_eq "01" "$(tv 1 -eq 1)$(tv 1 -eq 2)" "instrument: tv prints 0 for a true test and 1 for a false one"
# MH3 drives the REAL floor block (the column-0 `r2mr_ran=` line through its `fi` at the tail of
# this file), not a copy, so the self-test cannot pass while the floor that runs is broken.
floor_src="$(sed -n '/^r2mr_ran=/,/^fi$/p' "${BASH_SOURCE[0]}")"
rc=0; (PASS=0; FAIL=0; eval "$floor_src") >/dev/null 2>&1 || rc=$?
assert_eq 1 "$rc" "MH3: the tail floor block exits 1 when fewer assertions ran than the floor"
rc=0; (PASS=999; FAIL=0; eval "$floor_src") >/dev/null 2>&1 || rc=$?
assert_eq 0 "$rc" "MH3: the tail floor block passes a run that meets the floor"
rc=0
# shellcheck disable=SC2030  # a subshell on purpose: the probe must not touch the real counters
(PASS=0; FAIL=0; export SKIPPED=0; print_results 5) >/dev/null 2>&1 || rc=$?
assert_eq 1 "$rc" "MH3: print_results <N> fails a run with zero assertions"
assert_eq 1 "$(needle_hits "a zz b" yy zz)" "instrument: needle_hits finds a planted needle"
assert_eq 0 "$(needle_hits "a zz b" yy)" "instrument: needle_hits is quiet without one"

# ==================================================================================================
echo "--- OK: one well-formed POST (M4, M5, M7, M9) ---"
new_run ok
start_receiver
assert_eq 127.0.0.1 "$LISTEN_HOST" "M7: the listen line names 127.0.0.1"
addrs="$(listen_addrs "${PORT:-0}")"
assert_eq 0 "$(re_tv "$addrs" '^(0100007F|7F000001):[0-9A-F]{4}$')" "M7: the only LISTEN socket on the port is 127.0.0.1 (got '${addrs//$'\n'/,}')"
assert_eq 1 "$(printf '%s\n' "$addrs" | grep -c . || true)" "M7: exactly one LISTEN socket on the port"
assert_eq 0 "$(re_tv "$NONCE" '^[0-9a-f]{32}$')" "NONCE: the nonce is 32 hex characters"
NONCE_1="$NONCE"
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")"
assert_eq 200 "$HTTP_CODE" "OK: the POST is answered 200"
assert_eq ok "$HTTP_BODY" "OK: the response body is ok"
# M1: a second POST to the same URL after the first is never accepted.
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")"
assert_eq 0 "$(tv "$HTTP_CODE" != 200)" "M1: a second POST after the first is not answered 200 (got $HTTP_CODE)"
finish_receiver
assert_eq 0 "$RRC" "OK: exit 0"
assert_eq ok "$VERDICT" "OK: the last line is ok"
assert_eq 0 "$(vocab_ok)" "OK: every stdout line is in the vocabulary, one verdict"
assert_eq 2 "$(n_calls set)" "M1/M9: exactly two doppler secrets set calls"
assert_eq 0 "$(dispatch_ok)" "M9/S3: two set calls (secret then id, exact argv, stdin length and digest) and two get calls"
s1="$(call_line set 1)"; s2="$(call_line set 2)"
for k in 1 2; do
  line="$(call_line set "$k")"
  names=0
  IFS='|' read -r -a toks <<<"$(field "$line" args)"
  for t in "${toks[@]}"; do [[ "$t" == *"$ID_NAME"* || "$t" == *"$SEC_NAME"* ]] && names=$((names + 1)); done
  assert_eq 1 "$names" "M4: set call $k names exactly one secret"
done
assert_eq 0 "$(n_hex_args)" "M5: no doppler argv element carries a hex run (the argv canary)"
assert_eq 64 "$(field "$s1" stdin_len)" "M5: the secret reached doppler on stdin (64 bytes)"
assert_eq 32 "$(field "$s2" stdin_len)" "M5: the id reached doppler on stdin (32 bytes)"
assert_eq HOME,PATH "$(env_sets)" "ENV: every doppler call saw only the constructed HOME and PATH"
assert_eq 0 "$(has "$OUT" "readback $ID_NAME len=32")" "OK: readback line for the id prints len=32"
assert_eq 0 "$(has "$OUT" "readback $SEC_NAME len=64")" "OK: readback line for the secret prints len=64"
assert_eq "" "$ERR" "OK: stderr is empty"
no_needles "OK: no value in stdout or stderr (the fake echoed both on its stdout)" "$OUT$ERR"

# ==================================================================================================
echo "--- MH2: a fake doppler that records nothing must RED the dispatch oracle ---"
new_run norecord
start_receiver
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")"
finish_receiver
assert_eq ok "$VERDICT" "MH2: precondition, the receiver still printed ok"
assert_eq 1 "$(dispatch_ok)" "MH2: the dispatch oracle fails when the fake records nothing"
assert_eq 0 "$(n_calls set)" "MH2: the non-recording fake left zero recorded calls"

# ==================================================================================================
echo "--- M2: wrong nonce paths are refused and do not consume the receiver ---"
new_run ok
start_receiver
assert_eq 0 "$(tv "$NONCE" != "$NONCE_1")" "NONCE: a second run draws a different nonce"
last="${NONCE: -1}"; if [[ "$last" == 0 ]]; then flip=1; else flip=0; fi
base_url="http://127.0.0.1:$PORT"
req POST "$base_url/${NONCE%?}$flip" "$(body_for "$ID_VAL" "$SEC_VAL")"
assert_eq 404 "$HTTP_CODE" "M2: a POST to a nonce differing in one character is 404"
req POST "$base_url/" "$(body_for "$ID_VAL" "$SEC_VAL")"
assert_eq 404 "$HTTP_CODE" "M2: a POST to / is 404"
req POST "$URL/x" "$(body_for "$ID_VAL" "$SEC_VAL")"
assert_eq 404 "$HTTP_CODE" "M2: a POST to the nonce path plus a suffix is 404"
req POST "$URL?x=1" "$(body_for "$ID_VAL" "$SEC_VAL")"
assert_eq 404 "$HTTP_CODE" "M2: a POST to the nonce path plus a query is 404"
req GET "$URL" -
assert_eq 0 "$(tv "$HTTP_CODE" != 200)" "M2: a GET on the nonce path is not 200 (got $HTTP_CODE)"
assert_eq 00 "$(n_calls set)$(n_calls get)" "M2: zero doppler set and get calls after the refused requests"
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")"
assert_eq ok "$HTTP_BODY" "M2: the receiver still accepts the one POST on the right nonce"
finish_receiver
assert_eq ok "$VERDICT" "M2: the run ends ok"
assert_eq 2 "$(n_calls set)" "M2: exactly two set calls, all from the right-nonce POST"

# ==================================================================================================
echo "--- MH1: keys reordered, extra whitespace ---"
new_run ok
start_receiver
req POST "$URL" "$(printf ' {\n  "secret_access_key" :  "%s" ,\n\t"access_key_id": "%s"\n}\n ' "$SEC_VAL" "$ID_VAL")"
finish_receiver
assert_eq 0 "$RRC" "MH1: exit 0"
assert_eq ok "$VERDICT" "MH1: the last line is ok"
assert_eq 0 "$(dispatch_ok)" "MH1: the id still lands under the id name and the secret under the secret name"

# ==================================================================================================
echo "--- M3 / SHAPE / M6: malformed bodies are shape-fail with zero doppler calls ---"
# shape_row <label> <body>
shape_row() {
  new_run ok
  start_receiver
  req POST "$URL" "$2"
  finish_receiver
  assert_eq 3 "$RRC" "$1: exit 3"
  assert_eq shape-fail "$VERDICT" "$1: the last line is shape-fail"
  assert_eq 00 "$(n_calls set)$(n_calls get)" "$1: zero doppler calls"
  assert_eq 0 "$(vocab_ok)" "$1: stdout stays in the vocabulary"
  no_needles "$1: no value or canary in stdout or stderr" "$OUT$ERR"
}
shape_row "M3: a 63-hex secret" "$(body_for "$ID_VAL" "${SEC_VAL:0:63}")"
shape_row "SHAPE: a 65-hex secret" "$(body_for "$ID_VAL" "${SEC_VAL}a")"
shape_row "SHAPE: a 31-hex id" "$(body_for "${ID_VAL:0:31}" "$SEC_VAL")"
shape_row "SHAPE: an uppercase-hex secret" "$(body_for "$ID_VAL" "${SEC_VAL^^}")"
shape_row "SHAPE: a secret with a trailing newline" "$(body_for "$ID_VAL" "$SEC_VAL\\n")"
shape_row "SHAPE: a missing secret key" "$(printf '{"access_key_id":"%s"}' "$ID_VAL")"
shape_row "SHAPE: a numeric id" "$(printf '{"access_key_id":12345,"secret_access_key":"%s"}' "$SEC_VAL")"
shape_row "SHAPE: a duplicated key" "$(printf '{"access_key_id":"%s","access_key_id":"%s","secret_access_key":"%s"}' "$REAL_ID" "$ID_VAL" "$SEC_VAL")"
shape_row "SHAPE: a JSON array" "$(printf '["%s","%s"]' "$ID_VAL" "$SEC_VAL")"
shape_row "SHAPE: an empty body" ""
shape_row "SHAPE: a body over 4096 bytes" "$(body_for "$ID_VAL" "$SEC_VAL")$(head -c 5000 /dev/zero | tr '\0' ' ')"
shape_row "M6: invalid JSON carrying the canary" "$(printf '{"access_key_id":"%s","secret_access_key":"%s' "$CANARY" "$SEC_VAL")"
shape_row "M6: the canary as an extra key" "$(printf '{"access_key_id":"%s","secret_access_key":"%s","%s":"%s"}' "$ID_VAL" "$SEC_VAL" "$CANARY" "$CANARY")"
shape_row "M6: the canary as the id value" "$(body_for "$CANARY" "$SEC_VAL")"
shape_row "M6: non-UTF-8 bytes beside the canary" "$(printf '{"access_key_id":"\xff\xfe%s","secret_access_key":"%s"}' "$CANARY" "$SEC_VAL")"

# ==================================================================================================
echo "--- M10: the secret write succeeds, the id write fails ---"
new_run fail-set-2
start_receiver
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")"
finish_receiver
assert_eq 4 "$RRC" "M10: exit 4"
assert_eq doppler-fail "$VERDICT" "M10: the last line is doppler-fail, never ok"
assert_eq 1 "$(has $'\n'"$OUT"$'\n' $'\nok\n')" "M10: no ok line on stdout"
assert_eq 0 "$(tv "$HTTP_BODY" != ok)" "M10: the response body is not ok"
assert_eq 2 "$(n_calls set)" "M10: both set calls were attempted"
assert_eq 0 "$(n_calls get)" "M10: no readback after a failed write"
assert_eq 0 "$(vocab_ok)" "M10: stdout stays in the vocabulary"
no_needles "M10: the value doppler echoed on its stderr is not relayed" "$OUT$ERR"
assert_eq 0 "$(has "$(field "$(call_line set 1)" args)" "|$SEC_NAME|")" "S3: the write that landed was the secret"
assert_eq "r2-mint-receive: doppler-fail: wrote $SEC_NAME only; $ID_NAME failed; $PROJ/$CFG holds a mismatched pair until a re-run with a fresh mint" \
  "$ERR" "S3: stderr is one line naming exactly the key written and the key not written"

echo "--- M10b: the secret write fails ---"
new_run fail-set-1
start_receiver
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")"
finish_receiver
assert_eq 4 "$RRC" "M10b: exit 4"
assert_eq doppler-fail "$VERDICT" "M10b: the last line is doppler-fail"
assert_eq 1 "$(n_calls set)" "M10b: the id write is not attempted after the secret write failed"
assert_eq 0 "$(n_calls get)" "M10b: no readback"
no_needles "M10b: no value in stdout or stderr" "$OUT$ERR"
assert_eq "r2-mint-receive: doppler-fail: wrote nothing; $SEC_NAME failed, $ID_NAME not tried; $PROJ/$CFG is unchanged" \
  "$ERR" "S3: stderr says nothing was written"

# ==================================================================================================
echo "--- RB: a readback of the wrong length ---"
new_run short-readback
start_receiver
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")"
finish_receiver
assert_eq 5 "$RRC" "RB: exit 5"
assert_eq readback-fail "$VERDICT" "RB: the last line is readback-fail"
assert_eq 0 "$(has "$OUT" "readback $ID_NAME len=31")" "RB: the readback line prints the length read (31)"
assert_eq 0 "$(vocab_ok)" "RB: stdout stays in the vocabulary"
no_needles "RB: no value in stdout or stderr" "$OUT$ERR"

echo "--- RB-stale: a readback of the right length but a different value (S2, TD5) ---"
new_run stale
start_receiver
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")"
finish_receiver
assert_eq 5 "$RRC" "RB-stale: exit 5"
assert_eq readback-fail "$VERDICT" "RB-stale: a stale same-length value is readback-fail, never ok"
assert_eq 0 "$(has "$OUT" "readback $ID_NAME len=32")" "RB-stale: precondition, the id read back at the right length (32)"
assert_eq 0 "$(has "$OUT" "readback $SEC_NAME len=64")" "RB-stale: precondition, the secret read back at the right length (64)"
assert_eq 2 "$(n_calls get)" "RB-stale: both names were read back"
assert_eq 0 "$(vocab_ok)" "RB-stale: stdout stays in the vocabulary"
no_needles "RB-stale: no value in stdout or stderr" "$OUT$ERR"

# ==================================================================================================
echo "--- SEAM: the test seam refuses values without the fixture prefix ---"
new_run ok
start_receiver
req POST "$URL" "$(body_for "$REAL_ID" "$REAL_SEC")"
finish_receiver
assert_eq 78 "$RRC" "SEAM: exit 78"
assert_eq error "$VERDICT" "SEAM: the last line is error"
assert_eq 00 "$(n_calls set)$(n_calls get)" "SEAM: zero doppler calls"
no_needles "SEAM: no value in stdout or stderr" "$OUT$ERR"

new_run ok
RX_ENV+=(R2_MINT_RECEIVE_TOOLDIR=relative/tools)
rx_fg -I -- "$ID_NAME" "$SEC_NAME" "$PROJ" "$CFG"
assert_eq 78 "$RRC" "SEAM: a relative tooldir exits 78"
assert_eq 1 "$(has "$OUT" listen)" "SEAM: no listener for a relative tooldir"

echo "--- PATH: without the seam, doppler is resolved from PATH ---"
new_run ok noseam
start_receiver
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")"
finish_receiver
assert_eq ok "$VERDICT" "PATH: the run ends ok"
assert_eq 0 "$(dispatch_ok)" "PATH: the PATH doppler received both writes and both reads"

# ==================================================================================================
echo "--- M8: without -I the receiver refuses ---"
new_run ok
rx_fg -- "$ID_NAME" "$SEC_NAME" "$PROJ" "$CFG"
assert_eq 78 "$RRC" "M8: plain python3 exits 78"
assert_eq "" "$OUT" "M8: nothing on stdout, so no listener was announced"
assert_eq 00 "$(n_calls set)$(n_calls get)" "M8: zero doppler calls"
new_run ok
rx_fg -E -s -- "$ID_NAME" "$SEC_NAME" "$PROJ" "$CFG"
assert_eq 78 "$RRC" "M8: python3 -E -s (not isolated) exits 78"

# ==================================================================================================
echo "--- ARGS: malformed invocations exit 2 before listening ---"
# args_row <label> <args...>
args_row() {
  local label="$1"
  shift
  new_run ok
  rx_fg -I -- "$@"
  assert_eq 2 "$RRC" "$label: exit 2"
  assert_eq error "$OUT" "$label: stdout is exactly error"
}
args_row "ARGS: three arguments" "$ID_NAME" "$SEC_NAME" "$PROJ"
args_row "ARGS: five arguments" "$ID_NAME" "$SEC_NAME" "$PROJ" "$CFG" extra
args_row "ARGS: a lowercase secret name" "$ID_NAME" "lower_name" "$PROJ" "$CFG"
args_row "ARGS: the same name twice" "$ID_NAME" "$ID_NAME" "$PROJ" "$CFG"
args_row "ARGS: a project with a slash" "$ID_NAME" "$SEC_NAME" "../x" "$CFG"
args_row "ARGS: a config starting with a dash" "$ID_NAME" "$SEC_NAME" "$PROJ" "--config"

# ==================================================================================================
echo "--- ORIGIN: the dashboard-origin fetch, and a foreign origin ---"
new_run ok
start_receiver
req OPTIONS "$URL" - -H "Origin: $DASH_ORIGIN" -H 'Access-Control-Request-Method: POST' \
  -H 'Access-Control-Request-Headers: content-type' -H 'Access-Control-Request-Private-Network: true'
assert_eq 204 "$HTTP_CODE" "ORIGIN: the dashboard preflight is 204"
assert_eq 0 "$(has "$HTTP_HDRS" "Access-Control-Allow-Origin: $DASH_ORIGIN")" "ORIGIN: the preflight allows the dashboard origin"
assert_eq 0 "$(has "$HTTP_HDRS" "Access-Control-Allow-Private-Network: true")" "ORIGIN: the preflight allows the private-network request"
req OPTIONS "$URL" - -H 'Origin: https://elsewhere.example' -H 'Access-Control-Request-Method: POST'
assert_eq 1 "$(has "$HTTP_HDRS" Access-Control-Allow-Origin)" "ORIGIN: a foreign preflight gets no allow-origin"
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")" -H 'Origin: https://elsewhere.example'
assert_eq 403 "$HTTP_CODE" "ORIGIN: a POST from a foreign origin is 403"
assert_eq 00 "$(n_calls set)$(n_calls get)" "ORIGIN: zero doppler calls after the foreign POST"
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")" -H "Origin: $DASH_ORIGIN"
assert_eq ok "$HTTP_BODY" "ORIGIN: the dashboard-origin POST is accepted"
assert_eq 0 "$(has "$HTTP_HDRS" "Access-Control-Allow-Origin: $DASH_ORIGIN")" "ORIGIN: the response is readable by the dashboard page"
finish_receiver
assert_eq ok "$VERDICT" "ORIGIN: the run ends ok"
assert_eq 0 "$(dispatch_ok)" "ORIGIN: the dashboard-origin POST dispatched both writes"

# ==================================================================================================
echo "--- ENV: a redirecting variable refuses the start (S1) ---"
# env_refuse_row <VAR> <value>
env_refuse_row() {
  new_run ok
  RX_ENV+=("$1=$2")
  rx_fg -I -- "$ID_NAME" "$SEC_NAME" "$PROJ" "$CFG"
  assert_eq 2 "$RRC" "ENV: $1 set: exit 2"
  assert_eq error "$OUT" "ENV: $1 set: stdout is exactly error (no listener announced)"
  assert_eq 0 "$(has "$ERR" "refusing to start: $1 is set")" "ENV: $1 set: stderr names the variable"
  assert_eq 00 "$(n_calls set)$(n_calls get)" "ENV: $1 set: zero doppler calls"
}
env_refuse_row DOPPLER_API_HOST https://api.elsewhere.example
env_refuse_row DOPPLER_DASHBOARD_HOST https://dash.elsewhere.example
env_refuse_row DOPPLER_NO_VERIFY_TLS true
env_refuse_row DOPPLER_CONFIGURATION /nonexistent/doppler.yaml
env_refuse_row HTTPS_PROXY http://127.0.0.1:9
env_refuse_row https_proxy http://127.0.0.1:9
env_refuse_row ALL_PROXY http://127.0.0.1:9
env_refuse_row all_proxy ""

echo "--- ENV: doppler sees only the constructed environment (S1) ---"
new_run ok
RX_ENV+=(DOPPLER_TOKEN="dp.fixture.$(rand_hex 4)" DOPPLER_PROJECT=other-project DOPPLER_CONFIG=other_config
  DOPPLER_SCOPE=/elsewhere DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent R2MR_LEAK_PROBE=1)
start_receiver
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")"
finish_receiver
assert_eq ok "$VERDICT" "ENV: the run ends ok"
assert_eq 0 "$(dispatch_ok)" "ENV: the project and config still travel as flags"
assert_eq DBUS_SESSION_BUS_ADDRESS,DOPPLER_TOKEN,HOME,PATH "$(env_sets)" \
  "ENV: doppler got the token and keyring variables and nothing else (no DOPPLER_PROJECT/CONFIG/SCOPE, no probe)"

# ==================================================================================================
echo "--- HOST / CT: a wrong Host or Content-Type is refused without consuming the receiver (S4) ---"
new_run ok
start_receiver
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")" -H "Host: localhost:$PORT"
assert_eq 403 "$HTTP_CODE" "HOST: Host localhost:<port> is 403"
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")" -H "Host: rebind.example:$PORT"
assert_eq 403 "$HTTP_CODE" "HOST: a rebound DNS name as Host is 403"
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")" -H "Host: 127.0.0.1"
assert_eq 403 "$HTTP_CODE" "HOST: Host without the port is 403"
req OPTIONS "$URL" - -H "Host: rebind.example:$PORT" -H "Origin: $DASH_ORIGIN" -H 'Access-Control-Request-Method: POST'
assert_eq 403 "$HTTP_CODE" "HOST: a preflight with a rebound Host is 403"
assert_eq 1 "$(has "$HTTP_HDRS" Access-Control-Allow-Origin)" "HOST: the rebound preflight gets no allow-origin"
REQ_CT=text/plain
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")"
assert_eq 415 "$HTTP_CODE" "CT: Content-Type text/plain is 415"
REQ_CT=""
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")"
assert_eq 415 "$HTTP_CODE" "CT: no Content-Type is 415"
REQ_CT="application/json; charset=utf-8"
assert_eq 00 "$(n_calls set)$(n_calls get)" "HOST/CT: zero doppler calls after the refused requests"
req POST "$URL" "$(body_for "$ID_VAL" "$SEC_VAL")"
REQ_CT=application/json
assert_eq ok "$HTTP_BODY" "CT: application/json with a charset parameter is accepted after the refusals"
finish_receiver
assert_eq ok "$VERDICT" "HOST/CT: the run ends ok"
assert_eq 2 "$(n_calls set)" "HOST/CT: exactly two set calls, all from the accepted POST"

# ==================================================================================================
echo "--- TIMEOUT: the deadline is its own verdict and exit code (AN-8) ---"
new_run ok
RX_ENV+=(R2_MINT_RECEIVE_DEADLINE_SECONDS=1)
rx_fg -I -- "$ID_NAME" "$SEC_NAME" "$PROJ" "$CFG"
assert_eq 6 "$RRC" "TIMEOUT: exit 6, not the usage code 2"
assert_eq timeout "$VERDICT" "TIMEOUT: the last line is timeout"
assert_eq 0 "$(has "$OUT" "listen http://127.0.0.1:")" "TIMEOUT: precondition, the receiver was listening"
assert_eq 0 "$(vocab_ok)" "TIMEOUT: stdout stays in the vocabulary"
assert_eq 00 "$(n_calls set)$(n_calls get)" "TIMEOUT: zero doppler calls"
# deadline_refuse_row <value>: an override that is malformed or would lengthen the deadline.
deadline_refuse_row() {
  new_run ok
  RX_ENV+=(R2_MINT_RECEIVE_DEADLINE_SECONDS="$1")
  rx_fg -I -- "$ID_NAME" "$SEC_NAME" "$PROJ" "$CFG"
  assert_eq 2 "$RRC" "TIMEOUT: deadline override '$1': exit 2"
  assert_eq error "$OUT" "TIMEOUT: deadline override '$1': stdout is exactly error"
  assert_eq 0 "$(has "$ERR" R2_MINT_RECEIVE_DEADLINE_SECONDS)" "TIMEOUT: deadline override '$1': stderr names the variable"
}
deadline_refuse_row 0
deadline_refuse_row 901
deadline_refuse_row 1x

# ==================================================================================================
echo "--- DISK: no synthesized value or canary anywhere under the suite root ---"
hits=0
for n in "${NEEDLES[@]}"; do
  if grep -rqF -- "$n" "$SUITE_ROOT"; then hits=$((hits + 1)); fi
done
assert_eq 0 "$hits" "DISK: zero files under the suite root hold a value or the canary"
assert_eq 0 "$(tv "$RUN_N" -ge 30)" "DISK: at least 30 receiver runs executed (got $RUN_N)"

# The assertion-count floor (MH3): a literal bound directly above a column-0 `if`, reported by printf
# and exit 1, never through a verdict helper, so a neutered assert_eq cannot disarm it and the
# vacuity meta-guard (scripts/guard-vacuity-floor.test.sh) can build its mutant.
# shellcheck disable=SC2031  # the real counters; only the instrument probes ran in a subshell
r2mr_ran=$((PASS + FAIL))
R2MR_FLOOR=253
if ((r2mr_ran < R2MR_FLOOR)); then
  printf 'FLOOR TRIPPED: only %s assertions ran, expected at least %s; this is NOT a pass\n' "$r2mr_ran" "$R2MR_FLOOR" >&2
  exit 1
fi
print_results 253
