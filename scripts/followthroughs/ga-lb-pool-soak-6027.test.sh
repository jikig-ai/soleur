#!/usr/bin/env bash
# ga-lb-pool-soak-6027.sh cannot grade the wrong Cloudflare account or a window that opens before the
# pool existed (#12983, plan Guard 4).
#
# PROPERTY. The soak makes no network call unless CF_ACCOUNT_ID is the Soleur account and its window starts
# at or after 2026-11-29T00:00:00Z, and it grades no window that opens before the pool's created_on.
#
# HARNESS. The probe runs from a COPIED tree (probe + the two libs it sources + this test's own variables.tf),
# so a flag revert in the real variables.tf cannot blanket-refuse every row. `curl` is a PATH shim that records
# every call; `date` is a PATH shim that answers exactly `date -u +%s` with $FAKE_NOW (and records it) and execs
# the real date otherwise, so no verdict here depends on today. Every row changes ONE field of the compliant
# row and asserts the exit code, the message and the number of curl calls. Values are synthesized.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"

passes=0
fails=0
cases=0
pass() { printf '  PASS: %s\n' "$1"; passes=$((passes + 1)); }
fail() { printf '  FAIL: %s\n' "$1" >&2; fails=$((fails + 1)); }

# instrument self-test: both helpers must move their own counter before any verdict is read
pass "instrument self-test (pass)"; fail "instrument self-test (fail) - EXPECTED, subtracted below"
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: self-test left passes=%d fails=%d\n' "$passes" "$fails" >&2
  exit 1
fi
passes=0
fails=0

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}
assert_fixture_dir "$WORK"

TREE="$WORK/tree"
BIN="$WORK/bin"
mkdir -p "$TREE/scripts/followthroughs" "$TREE/tests/scripts/lib" "$TREE/apps/web-platform/infra" "$BIN" "$WORK/resp"
cp "$HERE/ga-lb-pool-soak-6027.sh" "$TREE/scripts/followthroughs/" || { printf '[FATAL] cannot copy the probe\n' >&2; exit 2; }
for lib in cf-lb-overlay-gate.sh plan-gate-preamble.sh; do
  cp "$ROOT/tests/scripts/lib/$lib" "$TREE/tests/scripts/lib/" || { printf '[FATAL] cannot copy %s\n' "$lib" >&2; exit 2; }
done
VARS="$TREE/apps/web-platform/infra/variables.tf"
flag() { printf 'variable "cf_load_balancing_enabled" {\n  type    = bool\n  default = %s\n}\n' "$1" > "$VARS"; }

cat > "$BIN/curl" <<'SHIM'
#!/usr/bin/env bash
cat > /dev/null 2>&1 < /dev/null
url=""
for a in "$@"; do case "$a" in https://*) url="$a" ;; esac; done
printf '%s\n' "$url" >> "$CURL_LOG"
case "$url" in
  */load_balancers/pools) f=pools ;;
  */health) case "$url" in https://api.cloudflare.com/*) f=health ;; *) printf '200'; exit 0 ;; esac ;;
  https://uptime.betterstack.com/*) f=incidents ;;
  *) exit 64 ;;
esac
[ -r "$RESP/$f.json" ] || exit 22
cat "$RESP/$f.json"
SHIM
REAL_DATE="$(command -v date)"
cat > "$BIN/date" <<'SHIM'
#!/usr/bin/env bash
if [ "$#" -eq 2 ] && [ "$1" = "-u" ] && [ "$2" = "+%s" ]; then
  printf 'now\n' >> "$DATE_LOG"
  printf '%s\n' "$FAKE_NOW"
  exit 0
fi
exec "$REAL_DATE" "$@"
SHIM
chmod +x "$BIN/curl" "$BIN/date"

ACCT=66d4f93f7397f196544e9fe84c3557c2
OLD_ACCT=4d5ba6f096b2686fbdd404167dd4e125
FLOOR=1795910400                    # 2026-11-29T00:00:00Z
FLOOR_NOW=$((FLOOR + 604801))       # one second past the compliant window's end
END_OK=2026-12-06T00:00:00Z         # window END; its start is the floor exactly
POOL=web-1

pools_json() { # <created_on JSON value, or "-" for an absent key>
  if [[ "$1" == "-" ]]; then
    jq -n --arg n "$POOL" '{result:[{name:"other",id:"ffff",created_on:"2020-01-01T00:00:00Z"},{name:$n,id:"abc123"}]}'
  else
    jq -n --arg n "$POOL" --argjson c "$1" '{result:[{name:"other",id:"ffff",created_on:"2020-01-01T00:00:00Z"},{name:$n,id:"abc123",created_on:$c}]}'
  fi > "$WORK/resp/pools.json"
}
jq -n '{result:{pop_health:{"P1":{origins:[{"a":{healthy:true}},{"b":{healthy:true}}]}}}}' > "$WORK/resp/health.json"
jq -n '{data:[],pagination:{next:null}}' > "$WORK/resp/incidents.json"

# row <label> <want rc> <message> <want curl calls, or + for at least one> [VAR=value ...]
row() {
  local label="$1" want="$2" msg="$3" calls="$4" rc=0 out n
  shift 4
  cases=$((cases + 1))
  assert_fixture_dir "$WORK"
  : > "$WORK/curl.log"
  : > "$WORK/date.log"
  out="$(env -i PATH="$BIN:$PATH" HOME="$WORK" TMPDIR="$WORK" RESP="$WORK/resp" CURL_LOG="$WORK/curl.log" DATE_LOG="$WORK/date.log" \
    REAL_DATE="$REAL_DATE" FAKE_NOW="$FLOOR_NOW" CF_API_TOKEN=tok-cf BETTERSTACK_API_TOKEN=tok-bs CF_ACCOUNT_ID="$ACCT" \
    SOLEUR_FT_EARLIEST="$END_OK" "$@" bash "$TREE/scripts/followthroughs/ga-lb-pool-soak-6027.sh" 2>&1)" || rc=$?
  n="$(wc -l < "$WORK/curl.log")"
  if [[ "$rc" -ne "$want" || "$out" != *"$msg"* ]]; then
    fail "$label (rc=$rc want $want; want [$msg]; got: $out)"
  elif [[ "$calls" == "+" && "$n" -lt 1 ]] || [[ "$calls" != "+" && "$n" -ne "$calls" ]]; then
    fail "$label (curl calls $n, want $calls)"
  else
    pass "$label"
  fi
}
saw() { # <label> <log> <fixed string> — the LAST row's log holds it
  cases=$((cases + 1))
  if grep -qF -- "$3" "$2"; then pass "$1"; else fail "$1 (not in $(basename "$2"): $(tr '\n' ' ' < "$2"))"; fi
}

flag true
pools_json '"2026-11-29T00:00:00Z"'

# the compliant row reaches the network, on the Soleur account, and can PASS
row "compliant: a full read passes" 0 "[PASS]" 4
saw "compliant: the pool read names the Soleur account" "$WORK/curl.log" "https://api.cloudflare.com/client/v4/accounts/${ACCT}/load_balancers/pools"
saw "compliant: the clock shim answered" "$WORK/date.log" now
rm -f "$WORK/resp/health.json"
row "compliant: an unreadable pool health is TRANSIENT, after the pool read" 3 "pool-health read failed" 2
jq -n '{result:{pop_health:{"P1":{origins:[{"a":{healthy:true}},{"b":{healthy:true}}]}}}}' > "$WORK/resp/health.json"

# the account pin, before any call
row "the pre-move account is NOT YET, no call" 2 "is not the Soleur account" 0 CF_ACCOUNT_ID="$OLD_ACCT"
row "an upper-case spelling of the account is NOT YET, no call" 2 "is not the Soleur account" 0 CF_ACCOUNT_ID="${ACCT^^}"
row "the account with a suffix is NOT YET, no call" 2 "is not the Soleur account" 0 CF_ACCOUNT_ID="${ACCT}0"
row "an empty account is TRANSIENT (early gate), no call" 3 "CF_ACCOUNT_ID unset" 0 CF_ACCOUNT_ID=
row "the pin holds for a manual anchor too" 2 "is not the Soleur account" 0 CF_ACCOUNT_ID="$OLD_ACCT" DEPLOY_TS_EPOCH="$FLOOR"

# the anchor floor, on both channels
row "floor minus one second via earliest= is NOT YET, no call" 2 "opens before Load Balancing was bought" 0 SOLEUR_FT_EARLIEST=2026-12-05T23:59:59Z
row "floor minus one second via DEPLOY_TS_EPOCH is NOT YET, no call" 2 "opens before Load Balancing was bought" 0 DEPLOY_TS_EPOCH=$((FLOOR - 1))
row "the floor itself via DEPLOY_TS_EPOCH passes" 0 "[PASS]" 4 DEPLOY_TS_EPOCH="$FLOOR"
row "a leading-zero epoch under the floor is TRANSIENT, no call" 3 "not epoch digits" 0 DEPLOY_TS_EPOCH="0$((FLOOR - 1))"
row "a leading-zero epoch at the floor is TRANSIENT, no call" 3 "not epoch digits" 0 DEPLOY_TS_EPOCH="0$FLOOR"
row "a zero epoch is NOT YET, no call" 2 "opens before Load Balancing was bought" 0 DEPLOY_TS_EPOCH=0
row "a non-digit epoch is TRANSIENT, no call" 3 "not epoch digits" 0 DEPLOY_TS_EPOCH=now
row "an epoch longer than 10 digits is TRANSIENT, no call" 3 "not epoch digits" 0 DEPLOY_TS_EPOCH=99999999999999999999
row "a window that has not elapsed is NOT YET, no call" 2 "has not fully elapsed" 0 FAKE_NOW=$((FLOOR_NOW - 2))
row "a natural-language earliest= is NOT YET, no call" 2 "not canonical ISO-8601" 0 SOLEUR_FT_EARLIEST=now

# the pool's own birth
pools_json '"2026-11-29T00:00:01Z"'
row "a pool created one second after the anchor is NOT YET, only the pool list read" 2 "was created after" 1
pools_json '"2026-11-28T23:59:59.123456Z"'
row "a pool created before the anchor, with fractional seconds, passes" 0 "[PASS]" 4
pools_json -
row "an absent created_on is TRANSIENT" 3 "created_on" 1
pools_json null
row "a null created_on is TRANSIENT" 3 "created_on" 1
pools_json '"yesterday"'
row "a natural-language created_on is TRANSIENT" 3 "created_on" 1
pools_json '"2026-13-45T00:00:00Z"'
row "an impossible created_on date is TRANSIENT" 3 "does not parse" 1
pools_json '20261129'
row "a numeric created_on is TRANSIENT" 3 "created_on" 1
printf 'not json\n' > "$WORK/resp/pools.json"
row "an unparseable pool list is TRANSIENT" 3 "pool id unresolvable" 1
pools_json '"2026-11-29T00:00:00Z"'

# the flag gate is still first among the call-free gates
flag false
row "Load Balancing gated off is NOT YET, no call" 2 "gated off" 0
flag true
row "the compliant row still passes after every mutation above was restored" 0 "[PASS]" 4

# ── anti-vacuity: the floor and the identity are reported here, not through pass()/fail() ──
MIN_CASES=29
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'ga-lb-pool-soak-6027: FAIL (only %d assertions ran; floor %d)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf 'ga-lb-pool-soak-6027: FAIL (passes %d + fails %d != cases %d)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'ga-lb-pool-soak-6027: FAIL (%d of %d)\n' "$fails" "$cases" >&2
  exit 1
fi
printf 'ga-lb-pool-soak-6027: PASS (%d assertions)\n' "$cases"
