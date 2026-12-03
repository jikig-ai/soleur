#!/usr/bin/env bash
# ga-lb-pool-soak-6027.sh cannot grade the wrong Cloudflare account, a window that opens before the pool
# existed (#12983, plan Guard 4), or a read it could not establish; a red leg is exit 1.
#
# PROPERTY. The soak makes no network call unless CF_ACCOUNT_ID is the Soleur account and its window starts
# at or after 2026-11-29T00:00:00Z, and it grades no window that opens before the pool's created_on. Each
# bearer goes only to its own host, on stdin.
#
# HARNESS. The probe runs from a COPIED tree (probe + the two libs it sources + this test's own variables.tf),
# so a flag revert in the real variables.tf cannot blanket-refuse every row. `curl` is a PATH shim that records
# the URL, argv and stdin of every call; `date` is a PATH shim that answers exactly `date -u +%s` with $FAKE_NOW
# (and records it); `jq` is a PATH shim that fails the incident-recording call only when $JQ_BREAK is set. Both
# exec the real tool otherwise, so no verdict here depends on today. Each row starts from the compliant fixtures
# and changes only what its label names (a few name two faults), and asserts the exit code, the message and the
# number of curl calls. Values are synthesized.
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
url=""
for a in "$@"; do case "$a" in https://*) url="$a" ;; esac; done
printf '%s\n' "$url" >> "$CURL_LOG"
n="$(wc -l < "$CURL_LOG")"
printf '%s\n' "$@" > "$CALLS/$n.argv"
cat > "$CALLS/$n.stdin"
case "$url" in
  https://app.soleur.ai/health)
    printf '%s' "${EDGE_CODE:-200}"; [ "${EDGE_CODE:-200}" != 000 ] || exit 7; exit 0 ;;
  https://api.cloudflare.com/*/load_balancers/pools) f=pools ;;
  https://api.cloudflare.com/*/references) f=references ;;
  https://api.cloudflare.com/*/health) f=health ;;
  https://uptime.betterstack.com/*[?\&]page=2*) f=incidents2 ;;
  https://uptime.betterstack.com/*) f=incidents ;;
  *) exit 64 ;;
esac
[ -r "$RESP/$f.json" ] || exit 22
cat "$RESP/$f.json"
SHIM
REAL_JQ="$(command -v jq)"
cat > "$BIN/jq" <<'SHIM'
#!/usr/bin/env bash
if [ -n "${JQ_BREAK:-}" ] && [ "${1-}" = "-c" ] && [ "${2-}" = ".data[]" ]; then cat > /dev/null; exit 5; fi
exec "$REAL_JQ" "$@"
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
chmod +x "$BIN/curl" "$BIN/date" "$BIN/jq"

ACCT=66d4f93f7397f196544e9fe84c3557c2
OLD_ACCT=4d5ba6f096b2686fbdd404167dd4e125
FLOOR=1795910400                    # 2026-11-29T00:00:00Z
FLOOR_NOW=$((FLOOR + 604801))       # one second past the compliant window's end
END_OK=2026-12-06T00:00:00Z         # window END; its start is the floor exactly
POOL=web-1
CF_TOK=tok-cf-synthetic
BS_TOK=tok-bs-synthetic
CF_BASE="https://api.cloudflare.com/client/v4/accounts/${ACCT}/load_balancers/pools"
R="$WORK/resp"

put() { assert_fixture_dir "$WORK"; jq -n "$2" > "$R/$1.json"; }   # <fixture> <jq program>
edit() {                                                            # <fixture> <jq program> — on the compliant fixture
  local out
  assert_fixture_dir "$WORK"
  good
  out="$(jq "$2" "$R/$1.json")" || { printf '[FATAL] fixture edit failed: %s\n' "$2" >&2; exit 2; }
  printf '%s\n' "$out" > "$R/$1.json"
}
good() {
  assert_fixture_dir "$WORK"
  rm -f "$R"/*.json
  put pools '{success:true,result:[{name:"other",id:"ffff",created_on:"2020-01-01T00:00:00Z"},{name:"'"$POOL"'",id:"abc123",created_on:"2026-11-29T00:00:00Z"}]}'
  put references '{success:true,result:[{reference_type:"referrer",resource_type:"load_balancer",resource_id:"e1e1",resource_name:"app.soleur.ai"}]}'
  put health '{success:true,result:{pop_health:{P1:{healthy:true,origins:[{"192.0.2.1":{healthy:true}},{"192.0.2.2":{healthy:true}}]},P2:{healthy:true,origins:[{"192.0.2.1":{healthy:true}},{"192.0.2.2":{healthy:true}}]}}}}'
  put incidents '{data:[],pagination:{next:null}}'
}
created() { edit pools ".result[1].created_on = $1"; }              # <JSON value>
incident() { edit incidents ".data = [{attributes:$1}]"; }         # <attributes JSON>

# The pairing every recorded call must hold: no token in argv; each host gets exactly its own bearer on stdin.
bearers_ok() {
  local i=0 u want
  while IFS= read -r u; do
    i=$((i + 1))
    if grep -qF -e "$CF_TOK" -e "$BS_TOK" "$WORK/calls/$i.argv"; then printf 'call %d: token in argv' "$i"; return 1; fi
    case "$u" in
      https://api.cloudflare.com/*) want="header = \"Authorization: Bearer $CF_TOK\"" ;;
      https://uptime.betterstack.com/*) want="header = \"Authorization: Bearer $BS_TOK\"" ;;
      *) want="" ;;
    esac
    if [[ "$(cat "$WORK/calls/$i.stdin")" != "$want" ]]; then printf 'call %d (%s): wrong stdin' "$i" "$u"; return 1; fi
  done < "$WORK/curl.log"
}

# row <label> <want rc> <message> <want curl calls> [VAR=value ...]
row() {
  local label="$1" want="$2" msg="$3" calls="$4" rc=0 out n why
  shift 4
  cases=$((cases + 1))
  assert_fixture_dir "$WORK"
  : > "$WORK/curl.log"
  : > "$WORK/date.log"
  rm -rf "$WORK/calls"; mkdir "$WORK/calls"
  out="$(env -i PATH="$BIN:$PATH" HOME="$WORK" TMPDIR="$WORK" RESP="$WORK/resp" CURL_LOG="$WORK/curl.log" DATE_LOG="$WORK/date.log" CALLS="$WORK/calls" REAL_JQ="$REAL_JQ" \
    REAL_DATE="$REAL_DATE" FAKE_NOW="$FLOOR_NOW" CF_API_TOKEN="$CF_TOK" BETTERSTACK_API_TOKEN="$BS_TOK" CF_ACCOUNT_ID="$ACCT" \
    SOLEUR_FT_EARLIEST="$END_OK" "$@" bash "$TREE/scripts/followthroughs/ga-lb-pool-soak-6027.sh" 2>&1 < /dev/null)" || rc=$?
  n="$(wc -l < "$WORK/curl.log")"
  if [[ "$rc" -ne "$want" || "$out" != *"$msg"* ]]; then
    fail "$label (rc=$rc want $want; want [$msg]; got: $out)"
  elif [[ "$n" -ne "$calls" ]]; then
    fail "$label (curl calls $n, want $calls)"
  elif ! why="$(bearers_ok)"; then
    fail "$label ($why)"
  else
    pass "$label"
  fi
}
check() { # <label> <detail printed on failure> <command...>
  local label="$1" detail="$2"
  shift 2
  cases=$((cases + 1))
  if "$@"; then pass "$label"; else fail "$label ($detail)"; fi
}

flag true
good

# the compliant row reaches the network, on the Soleur account, and can PASS
row "compliant: a full read passes" 0 "[PASS]" 5
BS_URL="https://uptime.betterstack.com/api/v2/incidents?per_page=50&from=2026-11-29&to=2026-12-06"
want_urls="$(printf '%s\n' "$CF_BASE" "$CF_BASE/abc123/references" "$CF_BASE/abc123/health" https://app.soleur.ai/health "$BS_URL")"
got_urls="$(cat "$WORK/curl.log")"
check "compliant: exactly these URLs in this order, for the selected pool id" "$got_urls" test "$got_urls" = "$want_urls"
n_cf="$(grep -lxF "header = \"Authorization: Bearer $CF_TOK\"" "$WORK/calls/"[123].stdin 2>/dev/null | wc -l)"
n_bs="$(grep -lxF "header = \"Authorization: Bearer $BS_TOK\"" "$WORK/calls/5.stdin" 2>/dev/null | wc -l)"
check "compliant: bearers travel on stdin (3 Cloudflare, 1 Better Stack)" "$n_cf/$n_bs" test "$n_cf/$n_bs" = 3/1
n_tok="$(cat "$WORK"/calls/*.argv | grep -cF -e "$CF_TOK" -e "$BS_TOK")"
check "compliant: no token in any argv" "$n_tok line(s)" test "$n_tok" = 0
curl_discipline() { # every call: no config file, no proxy, https only, no redirects
  local i
  for i in 1 2 3 4 5; do
    grep -qxF -e --disable "$WORK/calls/$i.argv" && grep -qxF '=https' "$WORK/calls/$i.argv" \
      && grep -qxF '*' < <(grep -A1 -xF -e --noproxy "$WORK/calls/$i.argv") \
      && grep -qxE '8|10' < <(grep -A1 -xF -e --max-time "$WORK/calls/$i.argv") \
      && grep -qxF 0 < <(grep -A1 -xF -e --max-redirs "$WORK/calls/$i.argv") || return 1
  done
}
check "compliant: every call is --disable, --noproxy '*', https only, time-bounded, no redirects" "see argv" curl_discipline
check "compliant: the clock shim answered" "date.log empty" grep -qxF now "$WORK/date.log"

# parity: the pinned account is the one the token-drift check pins
lit() { grep -oE "^(readonly )?$1=\"[0-9a-f]{32}\"" "$2" | grep -oE '[0-9a-f]{32}'; }
soak_acct="$(lit SOLEUR_CF_ACCOUNT_ID "$HERE/ga-lb-pool-soak-6027.sh")"
drift_acct="$(lit CF_VERIFY_ACCOUNT "$ROOT/scripts/check-cloudflare-token-drift.sh")"
check "parity: the account literal equals check-cloudflare-token-drift.sh's" "[$soak_acct] vs [$drift_acct]" \
  test -n "$soak_acct" -a "$soak_acct" = "$drift_acct"

# the account pin, before any call
row "the pre-move account is NOT YET, no call" 2 "is not the Soleur account — the repository secrets likely still hold pre-move values" 0 CF_ACCOUNT_ID="$OLD_ACCT"
row "an upper-case spelling of the account is NOT YET, no call" 2 "is not the Soleur account" 0 CF_ACCOUNT_ID="${ACCT^^}"
row "the account with a suffix is NOT YET, no call" 2 "is not the Soleur account" 0 CF_ACCOUNT_ID="${ACCT}0"
row "an empty account is TRANSIENT (early gate), no call" 3 "CF_ACCOUNT_ID unset" 0 CF_ACCOUNT_ID=
row "the pin holds for a manual anchor too" 2 "is not the Soleur account" 0 CF_ACCOUNT_ID="$OLD_ACCT" DEPLOY_TS_EPOCH="$FLOOR"

# the anchor floor, on both channels
row "floor minus one second via earliest= is NOT YET, no call" 2 "the anchor from the tracker's earliest= predates" 0 SOLEUR_FT_EARLIEST=2026-12-05T23:59:59Z
row "floor minus one second via DEPLOY_TS_EPOCH is NOT YET, no call" 2 "the anchor from DEPLOY_TS_EPOCH predates" 0 DEPLOY_TS_EPOCH=$((FLOOR - 1))
row "the floor itself via DEPLOY_TS_EPOCH passes" 0 "[PASS]" 5 DEPLOY_TS_EPOCH="$FLOOR"
row "a leading-zero epoch at the floor is TRANSIENT, no call" 3 "not epoch digits" 0 DEPLOY_TS_EPOCH="0$FLOOR"
row "a zero epoch is NOT YET, no call" 2 "opens before Load Balancing was bought" 0 DEPLOY_TS_EPOCH=0
row "a non-digit epoch is TRANSIENT, no call" 3 "not epoch digits" 0 DEPLOY_TS_EPOCH=now
row "an epoch longer than 10 digits is TRANSIENT, no call" 3 "not epoch digits" 0 DEPLOY_TS_EPOCH=99999999999999999999
row "a window that has not elapsed is NOT YET, no call" 2 "has not fully elapsed" 0 FAKE_NOW=$((FLOOR_NOW - 2))
row "a natural-language earliest= is NOT YET, no call" 2 "not canonical ISO-8601" 0 SOLEUR_FT_EARLIEST=now

# the pool's own birth
created '"2026-11-29T00:00:01Z"'
row "a pool created one second after the anchor is NOT YET, only the pool list read" 2 "was created after" 1
created '"2026-11-28T23:59:59.123456Z"'
row "a pool created before the anchor, with fractional seconds, passes" 0 "[PASS]" 5
edit pools 'del(.result[1].created_on)'
row "an absent created_on is TRANSIENT" 3 "created_on absent" 1
created '"yesterday"'
row "a natural-language created_on is TRANSIENT" 3 "created_on absent or off-shape" 1
created '"2026-13-45T00:00:00Z"'
row "an impossible created_on date is TRANSIENT" 3 "does not parse" 1
created 20261129
row "a numeric created_on is TRANSIENT" 3 "created_on absent or off-shape" 1

# the pool list
good; printf 'not json\n' > "$R/pools.json"
row "an unparseable pool list is TRANSIENT" 3 "pool list answered without success:true" 1
edit pools '.success = false'
row "pool list success:false is TRANSIENT" 3 "pool list answered without success:true" 1
edit pools 'del(.success)'
row "a pool list without a success key is TRANSIENT" 3 "pool list answered without success:true" 1
edit pools '.result = {"x":.result[1]}'
row "an off-shape pool list is TRANSIENT" 3 "pool list unparseable" 1
edit pools '.result += [.result[1] | .id = "def456"]'
row "two pools named web-1 are TRANSIENT, naming that cause" 3 "2 pools are named web-1" 1
edit pools '.result = [.result[0]]'
row "no pool named web-1 is TRANSIENT, naming that cause" 3 "0 pools are named web-1" 1
edit pools '.result += [.result[1] | .name = "web-10" | .id = "def456"]'
row "a pool whose name only starts with the selected one is not a second pool" 0 "[PASS]" 5
edit pools '.result[1].id = "abc/../x"'
row "an off-shape pool id is TRANSIENT, not interpolated" 3 "pool id unresolvable" 1

# the load balancer reference (CTO D6): never PASS, never FAIL on a miss
edit references '.result = [{reference_type:"referrer",resource_type:"pool",resource_id:"e0",resource_name:"x"}] + .result'
row "the reference is found beside another referrer" 0 "[PASS]" 5
edit references '.result = []'
row "no referrer at all is TRANSIENT" 3 "no load balancer named app.soleur.ai" 2
edit references '.result[0].resource_name = "app.soleur.ai.example"'
row "a load balancer with another name is TRANSIENT" 3 "no load balancer named app.soleur.ai" 2
edit references '.result[0].resource_type = "pool"'
row "a referrer that is not a load balancer is TRANSIENT" 3 "no load balancer named app.soleur.ai" 2
edit references '.result[0].reference_type = "referral"'
row "a referral (the pool pointing out) is TRANSIENT" 3 "no load balancer named app.soleur.ai" 2
edit references '.result = {"x":.result[0]}'
row "an off-shape references result is TRANSIENT" 3 "references payload unparseable" 2
edit references '.success = false'
row "references success:false is TRANSIENT" 3 "pool references answered without success:true" 2
good; rm -f "$R/references.json"
row "unreadable references are TRANSIENT" 3 "pool references read failed" 2

# pool health
good; rm -f "$R/health.json"
row "an unreadable pool health is TRANSIENT" 3 "pool-health read failed" 3
edit health '.success = false'
row "pool-health success:false is TRANSIENT" 3 "pool-health answered without success:true" 3
edit health '.result.pop_health[].origins |= [.[0]]'
row "two PoPs both reporting only web-1 are TRANSIENT" 3 "1 distinct origin" 3
edit health '.result.pop_health = {}'
row "an empty pop_health is TRANSIENT" 3 "0 distinct origin" 3
edit health '.result.pop_health.P2.origins[1]["192.0.2.2"].healthy = false'
row "one unhealthy record in one PoP is FAIL" 1 "[FAIL] 1 origin record(s) unhealthy" 5

edit health 'del(.result.pop_health.P2.origins[1]["192.0.2.2"].healthy)'
row "a record with no healthy key is FAIL, not healthy" 1 "[FAIL] 1 origin record(s) unhealthy" 5

# the edge
good
row "edge 302 is FAIL" 1 "[FAIL] app.soleur.ai/health -> 302" 5 EDGE_CODE=302
row "edge 404 is FAIL" 1 "[FAIL] app.soleur.ai/health -> 404" 5 EDGE_CODE=404
row "edge 500 is FAIL" 1 "[FAIL] app.soleur.ai/health -> 500" 5 EDGE_CODE=500
row "edge 000 (transport) is TRANSIENT" 3 "curl code 000" 4 EDGE_CODE=000

# incidents
incident '{started_at:"2026-12-01T10:00:00.000Z",resolved_at:"2026-12-01T11:00:00.000Z"}'
row "an incident inside the window is FAIL" 1 "[FAIL] 1 Better Stack incident" 5
incident '{started_at:"2026-12-06T00:00:01.000Z",resolved_at:null}'
row "an incident one second after the window passes" 0 "[PASS]" 5
incident '{started_at:"2026-11-28T23:00:00.000Z",resolved_at:"2026-11-28T23:59:59.000Z"}'
row "an incident resolved before the window passes" 0 "[PASS]" 5
incident '{started_at:"2026-11-28T23:00:00.000Z",resolved_at:null}'
row "an earlier incident still open is FAIL" 1 "[FAIL] 1 Better Stack incident" 5
incident '{started_at:"2026-11-28T23:00:00.000Z",resolved_at:"2026-11-29T00:00:01.000Z"}'
row "an earlier incident resolved inside the window is FAIL" 1 "[FAIL] 1 Better Stack incident" 5
incident '{started_at:"2026-11-28T23:00:00.000Z"}'
row "an earlier incident with no resolved_at key is TRANSIENT" 3 "incident window unparseable" 5
incident '{started_at:"yesterday",resolved_at:null}'
row "an unparseable started_at is TRANSIENT" 3 "incident window unparseable" 5
edit incidents '.pagination.next = "https://uptime.betterstack.com/api/v2/incidents?per_page=50&page=2"'
put incidents2 '{data:[{attributes:{started_at:"2026-12-01T10:00:00Z",resolved_at:null}}],pagination:{next:null}}'
row "an incident on the second page is FAIL" 1 "[FAIL] 1 Better Stack incident" 6
incident '{started_at:"2026-12-01T10:00:00Z",resolved_at:null}'
out="$(jq '.pagination.next = "https://uptime.betterstack.com/api/v2/incidents?per_page=50&page=2"' "$R/incidents.json")" && printf '%s\n' "$out" > "$R/incidents.json"
put incidents2 '{data:[],pagination:{next:null}}'
row "an incident on the first page survives an empty second page" 1 "[FAIL] 1 Better Stack incident" 6
edit incidents '.pagination.next = "https://uptime.betterstack.com/api/v2/incidents?per_page=50&page=2"'
put incidents2 '{data:[],pagination:{next:"https://uptime.betterstack.com/api/v2/incidents?per_page=50&page=2"}}'
row "a page loop stops at 20 pages, TRANSIENT" 3 "exceeded 20 pages" 24
incident '{started_at:"2026-11-29T00:00:00Z",resolved_at:"2026-11-29T00:00:00Z"}'
row "an incident at the window's first second is FAIL" 1 "[FAIL] 1 Better Stack incident" 5
incident '{started_at:"2026-12-06T00:00:00+00:00",resolved_at:null}'
row "an incident at the window's last second (+00:00 form) is FAIL" 1 "[FAIL] 1 Better Stack incident" 5
incident '{started_at:"2026-11-28T23:00:00Z",resolved_at:"2026-11-29T00:00:00Z"}'
row "an earlier incident resolved at the window's first second passes" 0 "[PASS]" 5
edit incidents '.pagination.next = "https://uptime.betterstack.com.example/api/v2/incidents?page=2"'
row "an off-host pagination link is TRANSIENT, not followed" 3 "refusing off-host" 5
edit incidents '.pagination = "x"'
row "an unreadable pagination object is TRANSIENT" 3 "pagination unreadable" 5
edit incidents '{success:false}'
row "an incidents answer without data is TRANSIENT" 3 "incidents payload unparseable" 5
incident '{started_at:"2026-12-01T10:00:00Z",resolved_at:null}'
row "an incident page that cannot be recorded is TRANSIENT, not zero incidents" 3 "could not be recorded" 5 JQ_BREAK=1

# a red leg is not masked by a later read fault
edit health '.result.pop_health.P1.origins[0]["192.0.2.1"].healthy = false'
row "unhealthy origin, then edge 000, is FAIL" 1 "curl code 000" 4 EDGE_CODE=000
good; rm -f "$R/incidents.json"
row "edge 500, then unreadable incidents, is FAIL" 1 "incidents read did not answer" 5 EDGE_CODE=500
row "unreadable incidents alone are TRANSIENT" 3 "incidents read did not answer" 5
good

# the credentials
good
row "an unset Better Stack token is TRANSIENT, no call" 3 "BETTERSTACK_API_TOKEN unset/bad shape" 0 BETTERSTACK_API_TOKEN=
row "a Better Stack token with a quote is TRANSIENT, no call" 3 "BETTERSTACK_API_TOKEN unset/bad shape" 0 'BETTERSTACK_API_TOKEN=a"b'
row "an unset Cloudflare token is TRANSIENT, no call" 3 "CF_API_TOKEN" 0 CF_API_TOKEN=
row "a Cloudflare token with a quote is TRANSIENT, no call" 3 "CF_API_TOKEN" 0 'CF_API_TOKEN=a"b'
row "xtrace with a live credential is refused" 78 "refusing to run under xtrace" 0 SHELLOPTS=xtrace

# the flag gate is still first among the call-free gates
flag false
row "Load Balancing gated off is NOT YET, no call" 2 "gated off" 0
flag true
row "the compliant row still passes after every mutation above was restored" 0 "[PASS]" 5

# ── anti-vacuity: the floor and the identity are reported here, not through pass()/fail() ──
MIN_CASES=80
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
