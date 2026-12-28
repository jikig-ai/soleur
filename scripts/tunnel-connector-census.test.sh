#!/usr/bin/env bash
# Tests for scripts/tunnel-connector-census.sh (#6425).
#
# The census is the only VANTAGE-INDEPENDENT detector for the #6425 class (a second connector
# making tunnel ingress non-deterministic), so its classifier has to be right about two things
# that are easy to get wrong:
#   1. WHICH number it counts — three countable things exist and two of them make a correct fix
#      read as broken.
#   2. That an unreadable census is NOT a zero — otherwise a token expiry pages the operator
#      every 15 minutes against a healthy tunnel (the #6374 false-positive class).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./tunnel-connector-census.sh
source "$SCRIPT_DIR/tunnel-connector-census.sh"
# shellcheck source=../apps/web-platform/infra/lib/apt-bounded.sh
source "$SCRIPT_DIR/../apps/web-platform/infra/lib/apt-bounded.sh"

PASS=0
FAIL=0
CASES=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

# Instrument self-test (ADR-193): prove both pass() and fail() move their counters.
_p0="$PASS" _f0="$FAIL"
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [[ "$PASS" -ne $((_p0 + 1)) || "$FAIL" -ne $((_f0 + 1)) ]]; then
  printf '[FATAL] instrument self-test failed: PASS=%s FAIL=%s\n' "$PASS" "$FAIL" >&2
  exit 1
fi
PASS="$_p0"
FAIL="$_f0"

assert_eq() {
  local desc="$1" expected="$2" actual="$3"
  CASES=$((CASES + 1))
  if [[ "$expected" == "$actual" ]]; then pass "$desc";
  else fail "$desc (expected='$expected' actual='$actual')"; fi
}

# ANTI-VACUITY (ADR-193, #13894 review). The instrument self-test drives assert_eq once each way and refuses to go on
# unless both counters moved; the floor is checked on EVERY exit (an early `exit 0` would skip a tail check), and both
# report by printf + exit 1, never through assert_eq.
_st_p=$PASS; _st_f=$FAIL
assert_eq "self-test: equal values pass" same same >/dev/null
assert_eq "self-test: unequal values fail" same other >/dev/null
if [[ $((PASS - _st_p)) -ne 1 || $((FAIL - _st_f)) -ne 1 ]]; then
  printf 'tunnel-connector-census.test: FAIL (instrument self-test: assert_eq moved passes by %d and fails by %d, want 1 and 1)\n' "$((PASS - _st_p))" "$((FAIL - _st_f))" >&2
  exit 1
fi
PASS=$_st_p; FAIL=$_st_f
# The floor's bindings sit directly above its `if`, and the exit status is a global, so
# guard-vacuity-floor.test.sh can cut the block out and build its neutered-counter mutant.
_census_floor() {
  MIN_CASES=149  # measured 2026-12-27: 110 + 30 strict management-failover (Ref #14081) + 9: one lock row, 8 caller rows (Ref #13918)
  if [[ "${_census_rc:-0}" -eq 0 && $((PASS + FAIL)) -lt "$MIN_CASES" ]]; then
    printf 'tunnel-connector-census.test: FAIL (only %d assertions ran; floor %d)\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
    exit 1
  fi
}
trap '_census_rc=$?; _census_floor' EXIT

# A connector entry with N live conns. Colos are the real ones observed on the live tunnel.
conn_entry() {  # $1=id $2=colo-prefix $3=n-conns
  jq -nc --arg id "$1" --arg colo "$2" --argjson n "$3" \
    '{id:$id, conns:[range($n) | {colo_name:($colo + (.|tostring)), is_pending_reconnect:false}]}'
}
census() {  # $1=JSON array of entries
  jq -nc --argjson r "$1" '{success:true, errors:[], messages:[], result:$r}'
}

echo "=== tunnel-connector-census.sh classifier tests (#6425) ==="

# --- The invariant: exactly one connector ---
ONE=$(census "[$(conn_entry a281fb1b0000000000000000000000ab hel 4)]")
assert_eq "1 connector with live conns → ok 1" "ok 1" "$(classify_connector_census 200 "$ONE")"

# --- The regression this exists to catch: the REAL 2-connector shape, measured live
# 2026-07-15 on tunnel 6410c1ec (a281fb1b = ams*/hel* = web-1; 8c57fcd5 = fra* = web-2).
TWO=$(census "[$(conn_entry a281fb1b0000000000000000000000ab hel 4), $(conn_entry 8c57fcd50000000000000000000000cd fra 4)]")
assert_eq "2 connectors (the live #6425 shape) → multi_connector 2" "multi_connector 2" "$(classify_connector_census 200 "$TWO")"

# THE COUNTING TRAP. On this exact body the two WRONG counts are 8 (total conns) and 4 (per-entry
# conns); the right one is 2. A classifier counting either wrong thing would still say
# "multi_connector" here — but would say it for a CORRECT single-connector tunnel too (4 != 1).
# So pin the count itself, and prove the 1-connector case is not mis-read as multi.
assert_eq "counts CONNECTORS not QUIC conns (1 connector x 4 conns is NOT multi)" \
  "ok 1" "$(classify_connector_census 200 "$(census "[$(conn_entry a281fb1b0000000000000000000000ab hel 4)]")")"

# --- A connector with zero live conns is not a live connector (stale/reconnecting entry) ---
STALE=$(census "[$(conn_entry a281fb1b0000000000000000000000ab hel 4), $(conn_entry deadbeef0000000000000000000000ef fra 0)]")
assert_eq "an entry with 0 live conns is not counted → ok 1" "ok 1" "$(classify_connector_census 200 "$STALE")"

# --- Zero is a real, distinct verdict: Cloudflare answered and said "nothing is serving" ---
assert_eq "well-formed census with no live connectors → zero_connectors 0" \
  "zero_connectors 0" "$(classify_connector_census 200 "$(census '[]')")"

# --- census_unavailable: an unreadable census must NEVER present as a connector verdict.
# Each of these would otherwise jq to length 0 and file a FALSE action-required P1 every 15
# minutes against a healthy tunnel. The -1 count makes "unknown" impossible to mistake for 0.
assert_eq "HTTP 403 (expired/insufficient token) → census_unavailable -1" \
  "census_unavailable -1" "$(classify_connector_census 403 '{"success":false,"errors":[{"code":10000,"message":"Authentication error"}]}')"
assert_eq "HTTP 500 → census_unavailable -1" \
  "census_unavailable -1" "$(classify_connector_census 500 'upstream error')"
assert_eq "HTTP 000 (network blip, empty body) → census_unavailable -1" \
  "census_unavailable -1" "$(classify_connector_census 000 '')"
assert_eq "200 but success:false (CF reports failures in-band) → census_unavailable -1" \
  "census_unavailable -1" "$(classify_connector_census 200 '{"success":false,"errors":[{"code":10000,"message":"Authentication error"}],"result":null}')"
assert_eq "200 with result:null → census_unavailable -1 (NOT zero_connectors)" \
  "census_unavailable -1" "$(classify_connector_census 200 '{"success":true,"result":null}')"
assert_eq "200 with a non-array result → census_unavailable -1" \
  "census_unavailable -1" "$(classify_connector_census 200 '{"success":true,"result":{"id":"x"}}')"
assert_eq "200 with a non-JSON body → census_unavailable -1" \
  "census_unavailable -1" "$(classify_connector_census 200 '<html>502 Bad Gateway</html>')"

# --- describe_connectors: the alert body's evidence. origin_ip is null on both entries (live),
# so colo geography is the only host attribution available from this endpoint.
DESC=$(describe_connectors "$TWO")
CASES=$((CASES + 1))
if [[ "$DESC" == *"id=a281fb1b"* && "$DESC" == *"id=8c57fcd5"* && "$DESC" == *"colos=hel0,hel1,hel2,hel3"* ]]; then
  pass "describe_connectors emits per-connector id + colos for the alert body"
else
  fail "describe_connectors output unusable (actual=$DESC)"
fi
assert_eq "describe_connectors never fails the census on a garbage body" "" "$(describe_connectors 'not json')"

# describe_connectors output crosses a GITHUB_OUTPUT heredoc and a markdown issue body. A colo
# name carrying a newline + the heredoc delimiter would break out of the heredoc delimiter
# `CENSUS_EOF` block and forge arbitrary step outputs (e.g. flipping `verdict`), turning an alert
# into a silent no-op. Sanitisation is what makes the heredoc safe.
EVIL=$(census "[$(jq -nc '{id:"aaaabbbbccccdddd", conns:[{colo_name:"x\nCENSUS_EOF\nverdict=ok"}]}')]")
EVIL_OUT=$(describe_connectors "$EVIL")
CASES=$((CASES + 1))
if [[ "$EVIL_OUT" == *"CENSUS_EOF"$'\n'* ]]; then
  fail "a colo name can break out of the GITHUB_OUTPUT heredoc"
else
  pass "injected newline cannot break out of the GITHUB_OUTPUT heredoc"
fi
# shellcheck disable=SC2016
assert_eq "backticks/\$() are stripped from the markdown issue body" \
  "" "$(describe_connectors "$(census "[$(jq -nc '{id:"a", conns:[{colo_name:"`id`$(id)"}]}')]")" | tr -cd '`$()')"

echo ""
echo "=== classify_conn_versions — advisory floor (eMudhra, floor ${CLOUDFLARED_VERSION_FLOOR}) ==="

# A connector entry whose conns each carry a client_version. $1=id $2=colo-prefix
# $3..=per-conn versions (one conn per version arg).
conn_entry_v() {
  local id="$1" colo="$2"; shift 2
  jq -nc --arg id "$id" --arg colo "$colo" \
    --argjson vs "$(printf '%s\n' "$@" | jq -R . | jq -sc .)" \
    '{id:$id, conns:[range($vs|length) | {colo_name:($colo + (.|tostring)), client_version:$vs[.], is_pending_reconnect:false}]}'
}

# MUTATION 1 — a single below-floor live conn pages. 2026.3.0 is the REAL version the prod
# connector ran when the advisory landed.
BELOW=$(census "[$(conn_entry_v a281fb1b0000000000000000000000ab hel 2026.3.0 2026.3.0 2026.3.0 2026.3.0)]")
assert_eq "1 connector, conns at 2026.3.0 → below_floor" \
  "below_floor 4 0" "$(classify_conn_versions "$BELOW")"

# The compliant steady state: every live conn at the pinned provision version.
CURRENT=$(census "[$(conn_entry_v a281fb1b0000000000000000000000ab hel 2026.10.4 2026.10.4 2026.10.4 2026.10.4)]")
assert_eq "1 connector, conns at 2026.10.4 → versions_ok" \
  "versions_ok 0 0" "$(classify_conn_versions "$CURRENT")"

# Boundary: a conn AT the floor is compliant (floor is inclusive: >=).
ATFLOOR=$(census "[$(conn_entry_v a281fb1b0000000000000000000000ab hel "$CLOUDFLARED_VERSION_FLOOR" 2026.10.4 2026.10.4 2026.10.4)]")
assert_eq "a conn AT the floor → versions_ok (floor is inclusive)" \
  "versions_ok 0 0" "$(classify_conn_versions "$ATFLOOR")"

# MUTATION 2 — the check is PER-CONN, not per-connector: one stale conn on an otherwise
# "current" connector still pages (a second member registered after a compliant first).
SPLIT=$(census "[$(conn_entry_v a281fb1b0000000000000000000000ab hel 2026.10.4 2026.9.0 2026.10.4 2026.10.4)]")
assert_eq "split conns 2026.10.4 + 2026.9.0 → below_floor (per-conn, not per-connector)" \
  "below_floor 1 0" "$(classify_conn_versions "$SPLIT")"

# MUTATION 5 — the lexical trap. "2026.9.0" sorts ABOVE "2026.10.2" lexically, so a string or
# non--V compare silently inverts the floor. Field-wise numeric compare must catch it.
LEXTRAP=$(census "[$(conn_entry_v a281fb1b0000000000000000000000ab hel 2026.9.0)]")
assert_eq "lexical-trap pair: 2026.9.0 < floor 2026.10.2 NUMERICALLY → below_floor" \
  "below_floor 1 0" "$(classify_conn_versions "$LEXTRAP")"
assert_eq "  (control) 2026.10.2 vs 2026.9.0 as plain strings DOES order wrong — the trap is real" \
  "2026.9.0" "$(printf '%s\n%s\n' "2026.9.0" "2026.10.2" | sort | tail -1)"

# MUTATION 3 — an absent or malformed client_version on a live conn is a SOFT breadcrumb,
# never a page (mirrors census_unavailable; must-PASS shape, not a below_floor).
ABSENTV=$(census "[$(conn_entry a281fb1b0000000000000000000000ab hel 4)]")
assert_eq "conn with NO client_version field → version_unreadable (soft, no page)" \
  "version_unreadable 0 4" "$(classify_conn_versions "$ABSENTV")"
MALFORMED=$(census "[$(jq -nc '{id:"a281fb1b0000000000000000000000ab", conns:[{colo_name:"hel0", client_version:"v2026.10", is_pending_reconnect:false},{colo_name:"hel1", client_version:null, is_pending_reconnect:false}]}')]")
assert_eq "conn with malformed/null client_version → version_unreadable (soft, no page)" \
  "version_unreadable 0 2" "$(classify_conn_versions "$MALFORMED")"
# below_floor still outranks unreadable when both are present on the same connector.
MIXED=$(census "[$(jq -nc '{id:"a281fb1b0000000000000000000000ab", conns:[{colo_name:"hel0", client_version:"2026.9.0"},{colo_name:"hel1"}]}')]")
assert_eq "below-floor + unreadable on one connector → below_floor wins (the page must not hide)" \
  "below_floor 1 1" "$(classify_conn_versions "$MIXED")"

# A non-census body is version_unreadable, NOT versions_ok — an unreadable read must never
# present as "compliant" (the same lie census_unavailable exists to prevent).
assert_eq "garbage body → version_unreadable (never a false 'compliant')" \
  "version_unreadable -1 -1" "$(classify_conn_versions 'not json')"
assert_eq "result:null → version_unreadable" \
  "version_unreadable -1 -1" "$(classify_conn_versions '{"success":true,"result":null}')"

# MUTATION 4 — a dropped/empty floor constant must refuse to silently pass.
assert_eq "floor constant emptied → version_floor_invalid (detector refuses to pass)" \
  "version_floor_invalid -1 -1" "$(CLOUDFLARED_VERSION_FLOOR='' classify_conn_versions "$CURRENT")"
assert_eq "floor constant malformed → version_floor_invalid" \
  "version_floor_invalid -1 -1" "$(CLOUDFLARED_VERSION_FLOOR='latest' classify_conn_versions "$CURRENT")"
assert_eq "floor constant itself still parses as N.N.N (anti-vacuity: the guard is armed)" \
  "armed" "$( [[ "$CLOUDFLARED_VERSION_FLOOR" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && echo armed || echo DISARMED )"

# describe_conn_versions — the alert body's per-conn evidence.
VDESC=$(describe_conn_versions "$SPLIT")
CASES=$((CASES + 1))
if [[ "$VDESC" == *"client_version=2026.9.0"* && "$VDESC" == *"client_version=2026.10.4"* && "$VDESC" == *"colo=hel1"* ]]; then
  pass "describe_conn_versions emits per-conn colo + client_version for the alert body"
else
  fail "describe_conn_versions output unusable (actual=$VDESC)"
fi
assert_eq "describe_conn_versions never fails on a garbage body" "" "$(describe_conn_versions 'not json')"
# An injected newline/backtick is stripped PER FIELD before it can break the GITHUB_OUTPUT
# heredoc or the markdown body — the surviving output is exactly one sanitized record.
assert_eq "describe_conn_versions sanitises an injected field" \
  "conn=connid12 colo=xCENSUS_EOFverdictok client_version=1id" \
  "$(describe_conn_versions "$(census "[$(jq -nc '{id:"a", conns:[{id:"connid1234567", colo_name:"x\nCENSUS_EOF\nverdict=ok", client_version:"1\n`id`"}]}')]")")"

echo ""
echo "=== F7 (#12867 C-a): the census counts against the committed holders (Guard 2) ==="

# A connector entry whose conns carry client_id (the connector key the bastion's sent id matches). $1=id $2=colo
# $3=n-conns $4=client_id.
conn_entry_c() {
  jq -nc --arg id "$1" --arg colo "$2" --argjson n "$3" --arg cid "$4" \
    '{id:$id, conns:[range($n) | {colo_name:($colo + (.|tostring)), client_id:$cid, is_pending_reconnect:false}]}'
}
CID_W=11111111-2222-4333-8444-555555555555
CID_B=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee
CID_X=99999999-8888-4777-8666-555555555555
L1=$(census "[$(conn_entry_c 8c57fcd50000000000000000000000cd hel 4 "$CID_W")]")
L2=$(census "[$(conn_entry_c 8c57fcd50000000000000000000000cd hel 4 "$CID_W"), $(conn_entry_c 7a7a7a7a0000000000000000000000ef hel 2 "$CID_B")]")
L3=$(census "[$(conn_entry_c 8c57fcd50000000000000000000000cd hel 4 "$CID_W"), $(conn_entry_c 7a7a7a7a0000000000000000000000ef hel 2 "$CID_B"), $(conn_entry_c 5b5b5b5b0000000000000000000000ab fra 1 "$CID_X")]")
# Mutation 5's fixture: a first connector WITH conns, then a second with ZERO conns (a stale, reconnecting entry).
L1Z=$(census "[$(conn_entry_c 8c57fcd50000000000000000000000cd hel 4 "$CID_W"), $(conn_entry_c 7a7a7a7a0000000000000000000000ef hel 0 "$CID_B")]")

# The existing two-argument rows are unchanged (above); with no third argument the output is byte-identical.
assert_eq "expected=2, 1 live -> under_expected 1 (G2 mutation 2: ignoring expected reads ok 1)" \
  "under_expected 1" "$(classify_connector_census 200 "$L1" 2)"
assert_eq "expected=2, 2 live -> ok 2" "ok 2" "$(classify_connector_census 200 "$L2" 2)"
assert_eq "expected=2, 3 live -> multi_connector 3 (G2 mutation 1: ok when live >= expected reads ok 3)" \
  "multi_connector 3" "$(classify_connector_census 200 "$L3" 2)"
assert_eq "expected=2, a second connector with ZERO conns is not counted -> under_expected 1 (G2 mutation 5)" \
  "under_expected 1" "$(classify_connector_census 200 "$L1Z" 2)"
assert_eq "expected=2, 0 live -> zero_connectors 0 (zero is never under_expected)" \
  "zero_connectors 0" "$(classify_connector_census 200 "$(census '[]')" 2)"
assert_eq "expected=2, an unreadable census -> census_unavailable -1 (never under_expected)" \
  "census_unavailable -1" "$(classify_connector_census 503 'upstream' 2)"
assert_eq "expected=1 explicitly == today's two-argument verdict (1 live)" \
  "$(classify_connector_census 200 "$L1")" "$(classify_connector_census 200 "$L1" 1)"
assert_eq "expected=1 explicitly == today's two-argument verdict (2 live)" \
  "$(classify_connector_census 200 "$L2")" "$(classify_connector_census 200 "$L2" 1)"
assert_eq "no third argument: 2 live is still multi_connector 2 (byte-identical to today)" \
  "multi_connector 2" "$(classify_connector_census 200 "$L2")"
for bad in 0 -1 x "" 2x 01; do
  assert_eq "a malformed expected ('$bad') -> expected_invalid -1 (a broken guard never reads ok)" \
    "expected_invalid -1" "$(classify_connector_census 200 "$L1" "$bad")"
done

# G2 mutation 4, the dispatch: every fixture yields exactly one two-field verdict line. A classifier that prints
# nothing (or prints for some fixtures only) gives fewer verdicts than fixtures.
F7_FIX=("200|$L1|2" "200|$L2|2" "200|$L3|2" "200|$L1Z|2" "200|$(census '[]')|2" "500|x|2" "200|$ONE|" "200|$TWO|")
nverd=0
for f in "${F7_FIX[@]}"; do
  IFS='|' read -r c b e <<<"$f"
  if [[ -n "$e" ]]; then v=$(classify_connector_census "$c" "$b" "$e"); else v=$(classify_connector_census "$c" "$b"); fi
  [[ "$v" =~ ^[a-z_]+\ -?[0-9]+$ ]] && nverd=$((nverd + 1))
done
assert_eq "dispatch: ${#F7_FIX[@]} verdicts from ${#F7_FIX[@]} fixtures (0 verdicts means the classifier went silent)" \
  "${#F7_FIX[@]}" "$nverd"
assert_eq "dispatch floor: the fixture set is not empty" "yes" "$( (( ${#F7_FIX[@]} >= 8 )) && echo yes || echo no)"

# census_live_client_ids: the F8 guard's identity read (unique client_ids of live entries, sorted, one per line).
assert_eq "census_live_client_ids: one live connector -> its client_id" "$CID_W" "$(census_live_client_ids "$L1")"
assert_eq "census_live_client_ids: three live -> three ids, sorted" \
  "$(printf '%s\n' "$CID_W" "$CID_B" "$CID_X" | LC_ALL=C sort)" "$(census_live_client_ids "$L3")"
assert_eq "census_live_client_ids: a zero-conn entry's client_id is not live" "$CID_W" "$(census_live_client_ids "$L1Z")"
DUP=$(census "[$(conn_entry_c 8c57fcd50000000000000000000000cd hel 4 "$CID_W"), $(conn_entry_c 8c57fcd50000000000000000000000cd fra 2 "$CID_W")]")
assert_eq "census_live_client_ids: one client_id across two entries prints once" "$CID_W" "$(census_live_client_ids "$DUP")"
assert_eq "census_live_client_ids: an empty census prints nothing (rc 0)" "|0" "$(o=$(census_live_client_ids "$(census '[]')"); echo "$o|$?")"
for badb in 'not json' '{"success":false,"result":[]}' '{"success":true,"result":null}' ''; do
  assert_eq "census_live_client_ids: an unreadable body ('${badb:0:24}') prints nothing and returns non-zero" "|nz" \
    "$(o=$(census_live_client_ids "$badb") && echo "$o|0" || echo "$o|nz")"
done
EVILID=$(census "[$(conn_entry_c 8c57fcd50000000000000000000000cd hel 1 $'x\n::warning::y')]")
assert_eq "census_live_client_ids: a client_id that is not a UUID makes the read unreadable (never printed)" "|nz" \
  "$(o=$(census_live_client_ids "$EVILID") && echo "$o|0" || echo "$o|nz")"

# The lock reader (the workflow's expected value): exactly one `tunnel_connector_holders <n>` data line.
LOCK_DIR=$(mktemp -d -t census-lock.XXXXXXXX) || exit 2
trap '_census_rc=$?; rm -rf "$LOCK_DIR"; _census_floor "$_census_rc"' EXIT
REAL_LOCK="$SCRIPT_DIR/../apps/web-platform/infra/tunnel-connector-holders.lock"
assert_eq "the committed lock reads 2 (C-b: holders [\"web-2\", \"bastion\"])" "2" "$(connector_holders_expected "$REAL_LOCK" 2>/dev/null)"
lockcase() { printf '%b' "$2" > "$LOCK_DIR/l"; assert_eq "lock reader: $1" "$3" "$(o=$(connector_holders_expected "$LOCK_DIR/l" 2>/dev/null) && echo "ok:$o" || echo "refused")"; }
lockcase "a comment header and n=2" '# x\n\ntunnel_connector_holders 2\n' "ok:2"
lockcase "the data line missing" '# x\n' "refused"
lockcase "n=0" 'tunnel_connector_holders 0\n' "refused"
lockcase "a non-numeric n" 'tunnel_connector_holders two\n' "refused"
lockcase "two data lines" 'tunnel_connector_holders 1\ntunnel_connector_holders 2\n' "refused"
lockcase "a stray data line" 'tunnel_connector_holders 1\nweb-2\n' "refused"
lockcase "a leading zero (#13918: the tftest reads the same grammar)" 'tunnel_connector_holders 02\n' "refused"
lockcase "trailing text on the data line" 'tunnel_connector_holders 1 # web-2\n' "refused"
assert_eq "lock reader: an absent file is refused" "refused" \
  "$(o=$(connector_holders_expected "$LOCK_DIR/absent" 2>/dev/null) && echo "ok:$o" || echo "refused")"

echo ""
echo "=== F7 workflow: the census step counts against the lock, and the paging step's texts (executed) ==="
# The run: bodies of scheduled-inngest-health.yml's connector_census job, extracted with PyYAML and executed under
# the runner's shell with stubs (precedent: plugins/soleur/test/registry-host-replace-dispatch-verdict.test.sh).
WF="$SCRIPT_DIR/../.github/workflows/scheduled-inngest-health.yml"
WFX="$LOCK_DIR/wf"; mkdir -p "$WFX/bin" "$WFX/ws/scripts/lib" "$WFX/ws/apps/web-platform/infra" || exit 2
if ! python3 -I - "$WF" "$WFX" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
steps = d["jobs"]["connector_census"]["steps"]
byid = {s.get("id"): s for s in steps}
open(f"{sys.argv[2]}/census.sh", "w").write(byid["census"]["run"])
page = [s for s in steps if s.get("name") == "File action-required on a broken connector invariant"]
vers = [s for s in steps if s.get("name", "").startswith("File action-required on a below-floor connector version")]
res = [s for s in steps if s.get("name") == "Auto-resolve the drift issue once the invariant is restored"]
assert len(page) == len(vers) == len(res) == 1
open(f"{sys.argv[2]}/page.sh", "w").write(page[0]["run"])
open(f"{sys.argv[2]}/page.if", "w").write(page[0]["if"])
open(f"{sys.argv[2]}/vers.sh", "w").write(vers[0]["run"])
open(f"{sys.argv[2]}/res.sh", "w").write(res[0]["run"])
open(f"{sys.argv[2]}/page.env", "w").write("\n".join(sorted(page[0]["env"])))
PY
then
  echo "  FAIL: could not extract the connector_census bodies"; FAIL=$((FAIL + 1))
fi
cp "$SCRIPT_DIR/tunnel-connector-census.sh" "$WFX/ws/scripts/"
printf 'variable "tunnel_connector_holders" {\n  type    = set(string)\n  default = ["web-2", "bastion"]\n}\n' > "$WFX/ws/apps/web-platform/infra/variables.tf"
# bc_curl stand-in: the tunnel-id lookup and the connections read (body, then the -w http code line).
cat > "$WFX/ws/scripts/lib/bearer-curl.sh" <<'STUB'
bc_curl() {
  local u="${*: -1}"
  case "$u" in
    *"cfd_tunnel?name="*) echo '{"success":true,"result":[{"id":"7e570000-0000-4000-8000-000000000001"}]}' ;;
    */connections) cat "$STUB_CONN"; printf '\n200' ;;
    *) echo "stub bc_curl: unrouted $u" >&2; return 64 ;;
  esac
}
STUB
printf '#!/usr/bin/env bash\necho synthetic-cf-token-0001\n' > "$WFX/bin/doppler"
cat > "$WFX/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
case "$1 $2" in
  "label create") exit 0 ;;
  "issue list") echo '[]' ;;
  "issue create") while [[ $# -gt 0 ]]; do case "$1" in --title) printf '%s\n' "$2" > "$GH_TITLE" ;; --body-file) cp "$2" "$GH_BODY" ;; esac; shift; done ;;
  "issue comment"|"issue close") exit 0 ;;
  *) echo "stub gh: unrouted $*" >&2; exit 64 ;;
esac
STUB
chmod +x "$WFX/bin/doppler" "$WFX/bin/gh"
printf '%s' "$L2" > "$WFX/conn2.json"
# wf_census <run-file> <lock-content> -> GITHUB_OUTPUT in $WFX/out, rc in WRC
wf_census() {
  printf '%b' "$2" > "$WFX/ws/apps/web-platform/infra/tunnel-connector-holders.lock"
  : > "$WFX/out"
  ( cd "$WFX/ws" && env PATH="$WFX/bin:$PATH" GITHUB_WORKSPACE="$WFX/ws" GITHUB_OUTPUT="$WFX/out" DOPPLER_TOKEN=x STUB_CONN="$WFX/conn2.json" \
      bash --noprofile --norc -eo pipefail "$1" > "$WFX/log" 2>&1 ) && WRC=0 || WRC=$?
}
wout() { sed -n "s/^$1=//p" "$WFX/out" | head -1; }
wf_census "$WFX/census.sh" '# h\ntunnel_connector_holders 2\n'
assert_eq "lock-to-workflow: lock n=2, 2 live -> the step outputs verdict=ok expected=2 (G2 mutation 3 goes RED here)" \
  "0 ok 2 2" "$WRC $(wout verdict) $(wout count) $(wout expected)"
assert_eq "the step outputs the holders read from variables.tf (for the issue body)" "web-2,bastion" "$(wout holders)"
wf_census "$WFX/census.sh" 'tunnel_connector_holders 1\n'
assert_eq "lock n=1, 2 live -> multi_connector (today's verdict, unchanged)" "multi_connector 2" "$(wout verdict) $(wout count)"
wf_census "$WFX/census.sh" 'tunnel_connector_holders 3\n'
assert_eq "lock n=3, 2 live -> under_expected" "under_expected 2" "$(wout verdict) $(wout count)"
wf_census "$WFX/census.sh" '# no data line\n'
assert_eq "a lock with no data line: expected_invalid, the step fails loudly, nothing is counted" \
  "nz expected_invalid yes" "$([[ $WRC -ne 0 ]] && echo nz || echo z) $(wout verdict) $(grep -q '^::error::connector census:' "$WFX/log" && echo yes || echo no)"
# G2 mutation 3, in-suite: the classifier call with a hard-coded 1 instead of the lock's count.
python3 -I - "$WFX/census.sh" "$WFX/census-m3.sh" <<'PY'
import sys
s = open(sys.argv[1]).read(); a = '"$CODE" "$BODY" "$EXPECTED")"'
assert s.count(a) == 1, "mutation 3 did not land"
open(sys.argv[2], "w").write(s.replace(a, '"$CODE" "$BODY" 1)"'))
PY
wf_census "$WFX/census-m3.sh" 'tunnel_connector_holders 2\n'
assert_eq "G2 mutation 3 (the workflow passes a hard-coded 1) fails the lock-to-workflow row (reads multi_connector, not ok)" \
  "multi_connector" "$(wout verdict)"

assert_eq "the paging step's if: pages under_expected and expected_invalid too" "yes" \
  "$(grep -qF "verdict == 'under_expected'" "$WFX/page.if" && grep -qF "verdict == 'expected_invalid'" "$WFX/page.if" && grep -qF "verdict == 'multi_connector'" "$WFX/page.if" && grep -qF "verdict == 'zero_connectors'" "$WFX/page.if" && ! grep -qF "census_unavailable" "$WFX/page.if" && echo yes || echo no)"
# wf_page <verdict> -> $WFX/title, $WFX/body
wf_page() {
  : > "$WFX/gh.log"; rm -f "$WFX/title" "$WFX/body"
  ( cd "$WFX/ws" && env PATH="$WFX/bin:$PATH" GH_LOG="$WFX/gh.log" GH_TITLE="$WFX/title" GH_BODY="$WFX/body" GH_TOKEN=x GH_REPO=o/r \
      VERDICT="$1" COUNT=1 EXPECTED=2 HOLDERS=web-2,bastion EVIDENCE="id=8c57fcd5 conns=4 colos=hel0 client_id=$CID_W" \
      VEVIDENCE="conn=abcd colo=hel0 client_version=2026.9.0" DETAIL="http=200" RUN_URL=https://r \
      bash --noprofile --norc -eo pipefail "$2" > "$WFX/plog" 2>&1 ) && PRC=0 || PRC=$?
}
for v in multi_connector zero_connectors under_expected expected_invalid; do
  wf_page "$v" "$WFX/page.sh"
  assert_eq "$v: the issue is filed, titled 'census != expected'" "0 yes" \
    "$PRC $(grep -qF '[ci/tunnel-connector-drift] Tunnel connector census != expected' "$WFX/title" 2>/dev/null && echo yes || echo no)"
done
for v in multi_connector zero_connectors under_expected; do
  wf_page "$v" "$WFX/page.sh"
  # R11: the first remediation step never rotates the token; the body lists the holders and names the sent id.
  first="$(grep -m1 -E '^1\. ' "$WFX/body" 2>/dev/null || true)"
  assert_eq "$v: the body lists the holders, compares with the bastion's sent connector_id, and step 1 is no rotation (R11)" "yes" \
    "$( [[ -n "$first" && "$first" != *otat* ]] && grep -qF '`web-2,bastion`' "$WFX/body" && grep -qF 'connector_id=<id>' "$WFX/body" \
        && grep -qF 'stage `tunnel_connector`' "$WFX/body" && ! grep -qF 'each.key == "web-2"' "$WFX/body" && echo yes || echo no)"
done
wf_page under_expected "$WFX/page.sh"
assert_eq "the four titles are distinct (the dedupe keys on the title)" "4" "$(for v in multi_connector zero_connectors under_expected expected_invalid; do wf_page "$v" "$WFX/page.sh"; cat "$WFX/title"; done | sort -u | wc -l | tr -d ' ')"
wf_page below_floor "$WFX/vers.sh"
first="$(grep -m1 -E '^1\. ' "$WFX/body" 2>/dev/null || true)"
assert_eq "below-floor text: lists the holders, names the bastion route, no stale predicate, step 1 is no rotation" "yes" \
  "$( [[ "$PRC" -eq 0 && -n "$first" && "$first" != *otat* ]] && grep -qF '`web-2,bastion`' "$WFX/body" && grep -qF 'bastion-host-replace' "$WFX/body" \
      && ! grep -qF 'each.key == "web-2"' "$WFX/body" && echo yes || echo no)"
( cd "$WFX/ws" && env PATH="$WFX/bin:$PATH" GH_LOG="$WFX/gh.log" GH_TOKEN=x GH_REPO=o/r EXPECTED=2 RUN_URL=https://r \
    bash --noprofile --norc -eo pipefail "$WFX/res.sh" >/dev/null 2>&1 ) && RRC=0 || RRC=$?
assert_eq "the auto-resolve step runs (rc 0) and closes with the expected count" "0 yes" "$RRC $(grep -qF 'live == expected == 2' "$WFX/gh.log" && echo yes || echo no)"

echo "=== classify_conn_pqc — FeaturePostQuantum classifier (#13770 Guard 3) ==="

conn_entry_f() {  # $1=id $2=colo $3=n-conns $4=features-json (raw JSON or OMIT)
  local id="$1" colo="$2" n="$3" feat="$4"
  if [[ "$feat" == "OMIT" ]]; then
    jq -nc --arg id "$id" --arg colo "$colo" --argjson n "$n" \
      '{id:$id, conns:[range($n) | {colo_name:($colo + (.|tostring)), is_pending_reconnect:false}]}'
  else
    jq -nc --arg id "$id" --arg colo "$colo" --argjson n "$n" --argjson f "$feat" \
      '{id:$id, features:$f, conns:[range($n) | {colo_name:($colo + (.|tostring)), is_pending_reconnect:false}]}'
  fi
}

# 1. Single active connector advertising postquantum among multi-element features -> pq_strict
PQ_OK=$(census "[$(conn_entry_f a281fb1b0000000000000000000000ab hel 4 '["allow_remote_config","postquantum","ha_connections"]')]")
assert_eq "PQC-1: active connector with postquantum feature -> pq_strict 1 0 0" \
  "pq_strict 1 0 0" "$(classify_conn_pqc 200 "$PQ_OK")"

# 2. Active connector with features array lacking postquantum -> pq_not_advertised
PQ_MISS=$(census "[$(conn_entry_f a281fb1b0000000000000000000000ab hel 4 '["allow_remote_config","ha_connections"]')]")
assert_eq "PQC-2: active connector without postquantum feature -> pq_not_advertised 0 1 0" \
  "pq_not_advertised 0 1 0" "$(classify_conn_pqc 200 "$PQ_MISS")"

# 3. Anti-vacuity: 0 active connectors (empty result OR only 0-conn entries) -> pq_unreadable 0 0 0 (NEVER pq_strict!)
assert_eq "PQC-3a: empty result [] -> pq_unreadable 0 0 0 (anti-vacuity)" \
  "pq_unreadable 0 0 0" "$(classify_conn_pqc 200 "$(census '[]')")"
PQ_ZERO_CONNS=$(census "[$(conn_entry_f a281fb1b0000000000000000000000ab hel 0 '["postquantum"]')]")
assert_eq "PQC-3b: connector with 0 live conns -> pq_unreadable 0 0 0 (anti-vacuity)" \
  "pq_unreadable 0 0 0" "$(classify_conn_pqc 200 "$PQ_ZERO_CONNS")"

# 4. Stale 0-conn non-PQ entry alongside active PQ entry -> pq_strict 1 0 0
PQ_WITH_STALE=$(census "[$(conn_entry_f a281fb1b0000000000000000000000ab hel 4 '["postquantum"]'), $(conn_entry_f deadbeef0000000000000000000000ef fra 0 '["ha_connections"]')]")
assert_eq "PQC-4: stale 0-conn non-PQ entry ignored beside active PQ connector -> pq_strict 1 0 0" \
  "pq_strict 1 0 0" "$(classify_conn_pqc 200 "$PQ_WITH_STALE")"

# 5. Multi-connector mixed (2nd connector has substring decoy "postquantum_v2") -> pq_not_advertised 1 1 0
PQ_DECOY=$(census "[$(conn_entry_f a281fb1b0000000000000000000000ab hel 4 '["allow_remote_config","postquantum"]'), $(conn_entry_f 8c57fcd50000000000000000000000cd fra 4 '["postquantum_v2"]')]")
assert_eq "PQC-5: 2nd active connector with substring decoy postquantum_v2 -> pq_not_advertised 1 1 0" \
  "pq_not_advertised 1 1 0" "$(classify_conn_pqc 200 "$PQ_DECOY")"

# 6. Active connector with absent or null .features -> pq_unreadable 0 0 1
PQ_ABSENT=$(census "[$(conn_entry_f a281fb1b0000000000000000000000ab hel 4 OMIT)]")
assert_eq "PQC-6a: active connector with absent .features -> pq_unreadable 0 0 1" \
  "pq_unreadable 0 0 1" "$(classify_conn_pqc 200 "$PQ_ABSENT")"
PQ_NULL=$(census "[$(conn_entry_f a281fb1b0000000000000000000000ab hel 4 'null')]")
assert_eq "PQC-6b: active connector with null .features -> pq_unreadable 0 0 1" \
  "pq_unreadable 0 0 1" "$(classify_conn_pqc 200 "$PQ_NULL")"

# 7. Mixed precedence: pq_not_advertised outranks pq_unreadable, and pq_unreadable outranks pq_strict
PQ_MIX_MISS_UNREAD=$(census "[$(conn_entry_f a281fb1b0000000000000000000000ab hel 4 '["ha_connections"]'), $(conn_entry_f 8c57fcd50000000000000000000000cd fra 4 OMIT)]")
assert_eq "PQC-7a: mixed non-PQ + unreadable connectors -> pq_not_advertised 0 1 1" \
  "pq_not_advertised 0 1 1" "$(classify_conn_pqc 200 "$PQ_MIX_MISS_UNREAD")"
PQ_MIX_OK_UNREAD=$(census "[$(conn_entry_f a281fb1b0000000000000000000000ab hel 4 '["postquantum"]'), $(conn_entry_f 8c57fcd50000000000000000000000cd fra 4 OMIT)]")
assert_eq "PQC-7b: mixed PQ + unreadable connectors -> pq_unreadable 1 0 1 (never pq_strict)" \
  "pq_unreadable 1 0 1" "$(classify_conn_pqc 200 "$PQ_MIX_OK_UNREAD")"

# 7c. Malformed / boundary .features and .conns shapes
PQ_STR_FEAT=$(census "[$(jq -nc '{id:"a281fb1b0000000000000000000000ab", features:"postquantum", conns:[{colo_name:"hel0"}]}')]")
assert_eq "PQC-7c: non-array string .features -> pq_unreadable 0 0 1" \
  "pq_unreadable 0 0 1" "$(classify_conn_pqc 200 "$PQ_STR_FEAT")"
PQ_EMPTY_FEAT=$(census "[$(conn_entry_f a281fb1b0000000000000000000000ab hel 4 '[]')]")
assert_eq "PQC-7d: empty .features [] -> pq_not_advertised 0 1 0" \
  "pq_not_advertised 0 1 0" "$(classify_conn_pqc 200 "$PQ_EMPTY_FEAT")"
PQ_CASE_FEAT=$(census "[$(conn_entry_f a281fb1b0000000000000000000000ab hel 4 '["PostQuantum"]')]")
assert_eq "PQC-7e: case-mismatched PostQuantum -> pq_not_advertised 0 1 0" \
  "pq_not_advertised 0 1 0" "$(classify_conn_pqc 200 "$PQ_CASE_FEAT")"
PQ_NULL_CONNS=$(census "[$(jq -nc '{id:"a281fb1b0000000000000000000000ab", features:["postquantum"], conns:null}')]")
assert_eq "PQC-7f: conns:null entry -> pq_unreadable 0 0 0 (0 active)" \
  "pq_unreadable 0 0 0" "$(classify_conn_pqc 200 "$PQ_NULL_CONNS")"

# 8. HTTP non-200 / success:false / malformed JSON -> pq_unreadable -1 -1 -1
assert_eq "PQC-8a: HTTP 500 -> pq_unreadable -1 -1 -1" \
  "pq_unreadable -1 -1 -1" "$(classify_conn_pqc 500 "$PQ_OK")"
assert_eq "PQC-8b: HTTP 200 + success:false -> pq_unreadable -1 -1 -1" \
  "pq_unreadable -1 -1 -1" "$(classify_conn_pqc 200 '{"success":false,"result":[{"id":"a","features":["postquantum"],"conns":[{"colo_name":"hel0"}]}]}')"
assert_eq "PQC-8c: non-JSON body -> pq_unreadable -1 -1 -1" \
  "pq_unreadable -1 -1 -1" "$(classify_conn_pqc 200 '<html>502</html>')"
assert_eq "PQC-8d: result:null -> pq_unreadable -1 -1 -1" \
  "pq_unreadable -1 -1 -1" "$(classify_conn_pqc 200 '{"success":true,"result":null}')"

# 9. scheduled-inngest-health.yml connector_census wiring: exact negated anchored UUID check,
#    classify_conn_pqc "$CODE" "$BODY" + closed-enum case guard, exact 3 SOLEUR_ORIGIN_HOST_CHURN
#    log lines matching Guard 4's grammar + 3 GITHUB_OUTPUT arms, and NO step in connector_census
#    referencing pqc_verdict in its if: expression (with cmp-verified mutation controls).
WF="$SCRIPT_DIR/../.github/workflows/scheduled-inngest-health.yml"
check_wf_pqc_wiring() {
  python3 - "$1" <<'PY'
import re, sys, yaml

data = yaml.safe_load(open(sys.argv[1], "r", encoding="utf-8"))
steps = data["jobs"]["connector_census"]["steps"]
census_steps = [s for s in steps if s.get("id") == "census"]
if len(census_steps) != 1:
    print(f"expected 1 census step, got {len(census_steps)}")
    sys.exit(1)
run = census_steps[0]["run"]
code_lines = [ln.strip() for ln in run.splitlines() if ln.strip() and not ln.strip().startswith("#")]

# (a) Exact negated, anchored UUID regex validation on TUNNEL_ID
uuid_re = re.compile(r'!\s*\[\[\s*"\$TUNNEL_ID"\s*=~\s*\^\[0-9a-fA-F-\]\{36\}\$\s*\]\]')
if not any(uuid_re.search(ln) for ln in code_lines):
    print("missing negated anchored UUID validation regex on TUNNEL_ID")
    sys.exit(1)

# (b) classify_conn_pqc invoked with BOTH "$CODE" and "$BODY" + closed-enum case fallback
call_re = re.compile(r'classify_conn_pqc\s+"\$CODE"\s+"\$BODY"')
if not any(call_re.search(ln) for ln in code_lines):
    print('missing classify_conn_pqc "$CODE" "$BODY" invocation')
    sys.exit(1)
if not any('case "$PQC_VERDICT" in' in ln for ln in code_lines):
    print('missing closed-enum case "$PQC_VERDICT" guard')
    sys.exit(1)
if not any('pq_strict|pq_not_advertised|pq_unreadable)' in ln for ln in code_lines):
    print('missing closed-enum pq_strict|pq_not_advertised|pq_unreadable arm')
    sys.exit(1)

# (c) All 3 SOLEUR_ORIGIN_HOST_CHURN verdict= lines match exact Guard 4 emitter grammar
verdict_lines = [ln for ln in code_lines if "SOLEUR_ORIGIN_HOST_CHURN verdict=" in ln]
if len(verdict_lines) != 4:
    print(f"expected 4 SOLEUR_ORIGIN_HOST_CHURN verdict= lines, got {len(verdict_lines)}")
    sys.exit(1)
expected_main = (
    'echo "SOLEUR_ORIGIN_HOST_CHURN verdict=$VERDICT count=$COUNT '
    'version_verdict=$VVERDICT below_floor_conns=$VBELOW '
    'unreadable_conns=$VUNREAD pqc_verdict=$PQC_VERDICT '
    'pq_connectors=$PQC_OK non_pq_connectors=$PQC_MISS '
    'unreadable_pq_connectors=$PQC_UNREAD tunnel=${TUNNEL_ID:0:8}"'
)
expected_early_1 = (
    'echo "SOLEUR_ORIGIN_HOST_CHURN verdict=census_unavailable count=-1 '
    'version_verdict=version_unreadable pqc_verdict=pq_unreadable reason=doppler_read_failed"'
)
expected_early_2 = (
    'echo "SOLEUR_ORIGIN_HOST_CHURN verdict=census_unavailable count=-1 '
    'version_verdict=version_unreadable pqc_verdict=pq_unreadable reason=tunnel_id_unresolved"'
)
expected_lock = (
    'echo "SOLEUR_ORIGIN_HOST_CHURN verdict=expected_invalid count=-1 expected=-1 '
    'reason=holders_lock_unreadable"'
)
for exp, label in [(expected_main, "main"), (expected_early_1, "early_doppler"), (expected_early_2, "early_tunnel"), (expected_lock, "early_lock")]:
    if exp not in verdict_lines:
        print(f"missing exact {label} SOLEUR_ORIGIN_HOST_CHURN log line")
        sys.exit(1)

# (d) All 3 GITHUB_OUTPUT arms emit pqc_verdict=
out_pqc = [ln for ln in code_lines if "pqc_verdict=" in ln and "GITHUB_OUTPUT" in ln]
if len(out_pqc) != 3:
    print(f"expected 3 GITHUB_OUTPUT pqc_verdict= writes, got {len(out_pqc)}")
    sys.exit(1)
if not any('echo "pqc_verdict=$PQC_VERDICT" >> "$GITHUB_OUTPUT"' == ln for ln in out_pqc):
    print("missing dynamic pqc_verdict=$PQC_VERDICT GITHUB_OUTPUT write")
    sys.exit(1)

# (e) Both P1 paging steps exist AND ZERO steps in connector_census gate on pqc_verdict in if:
paging_names = [
    "File action-required on a broken connector invariant",
    "File action-required on a below-floor connector version (eMudhra)",
]
for pname in paging_names:
    matches = [s for s in steps if s.get("name") == pname]
    if len(matches) != 1:
        print(f"expected 1 paging step {pname!r}, got {len(matches)}")
        sys.exit(1)
for s in steps:
    cond = str(s.get("if", ""))
    if "pqc_verdict" in cond:
        print(f"step {s.get('name')!r} must NOT gate on pqc_verdict in if: {cond}")
        sys.exit(1)

print("OK")
PY
}

CASES=$((CASES + 1))
wf_rc=0
wf_out="$(check_wf_pqc_wiring "$WF" 2>&1)" || wf_rc=$?
if [[ "$wf_rc" -eq 0 && "$wf_out" == "OK" ]]; then
  pass "PQC-9a: scheduled-inngest-health.yml validates TUNNEL_ID UUID, emits exact 3-arm SOLEUR_ORIGIN_HOST_CHURN grammar, excludes pqc_verdict from all step if: blocks"
else
  fail "PQC-9a: scheduled-inngest-health.yml PQC wiring failed (rc=$wf_rc out=$wf_out)"
fi

# Negative mutation controls (cmp-verified landing + expected error reason)
MUT_D="$(mktemp -d)"
assert_fixture_dir "$MUT_D"
cleanup_mut() {
  assert_fixture_dir "$MUT_D"
  rm -rf -- "$MUT_D"
}
trap '_census_rc=$?; cleanup_mut; rm -rf "$LOCK_DIR"; _census_floor' EXIT

run_wf_mutant() {
  local label="$1" mut_file="$2" expected_err="$3"
  CASES=$((CASES + 1))
  if cmp -s "$WF" "$mut_file"; then
    fail "$label: mutant did not change workflow file"
    return
  fi
  local mrc=0 mout=""
  mout="$(check_wf_pqc_wiring "$mut_file" 2>&1)" || mrc=$?
  if [[ "$mrc" -eq 1 && "$mout" == *"$expected_err"* ]]; then
    pass "$label"
  else
    fail "$label: expected rc=1 + '$expected_err', got rc=$mrc out=$mout"
  fi
}

sed "s/steps.census.outputs.verdict == 'zero_connectors'/steps.census.outputs.verdict == 'zero_connectors' || steps.census.outputs.pqc_verdict == 'pq_unreadable'/" "$WF" > "$MUT_D/m_page1.yml"
run_wf_mutant "PQC-9b: mutant adding pqc_verdict to P1 paging step 1 rejected" "$MUT_D/m_page1.yml" "must NOT gate on pqc_verdict"

sed "s/steps.census.outputs.version_verdict == 'below_floor'/steps.census.outputs.version_verdict == 'below_floor' || steps.census.outputs.pqc_verdict == 'pq_not_advertised'/" "$WF" > "$MUT_D/m_page2.yml"
run_wf_mutant "PQC-9c: mutant adding pqc_verdict to P1 paging step 2 rejected" "$MUT_D/m_page2.yml" "must NOT gate on pqc_verdict"

sed 's/! \[\[ "\$TUNNEL_ID" =~ \^\[0-9a-fA-F-\]{36}\$ \]\]/[[ "$TUNNEL_ID" =~ ^[0-9a-fA-F-]{36}$ ]]/' "$WF" > "$MUT_D/m_uuid.yml"
run_wf_mutant "PQC-9d: mutant inverting TUNNEL_ID UUID negation rejected" "$MUT_D/m_uuid.yml" "missing negated anchored UUID"

sed 's/classify_conn_pqc "\$CODE" "\$BODY"/classify_conn_pqc "$BODY"/' "$WF" > "$MUT_D/m_code.yml"
run_wf_mutant "PQC-9e: mutant dropping CODE arg to classify_conn_pqc rejected" "$MUT_D/m_code.yml" 'missing classify_conn_pqc "$CODE" "$BODY"'

sed 's/pq_connectors=\$PQC_OK //' "$WF" > "$MUT_D/m_gram.yml"
run_wf_mutant "PQC-9f: mutant breaking SOLEUR_ORIGIN_HOST_CHURN grammar rejected" "$MUT_D/m_gram.yml" "missing exact main SOLEUR_ORIGIN_HOST_CHURN"

echo ""
echo "=== Strict fail-closed management-failover census tests (Ref #14081) ==="

# Synthesized connector entry builder with client_version, features, and client_id.
strict_conn_entry() {
  local id="$1" ver="$2" cid="$3" features_json="$4"
  jq -nc --arg id "$id" --arg ver "$ver" --arg cid "$cid" --argjson feat "$features_json" \
    '{id:$id, features:$feat, conns:[{id:($id + "01"), colo_name:"hel01", client_version:$ver, client_id:$cid, is_pending_reconnect:false}]}'
}

STRICT_UUID_A="11111111-2222-4333-8444-555555555555"
STRICT_UUID_B="22222222-3333-4444-8555-666666666666"
STRICT_UUID_C="33333333-4444-4555-8666-777777777777"
STRICT_UUID_STALE="99999999-9999-4999-8999-999999999999"

STRICT_TWO_OK=$(census "[$(strict_conn_entry c1111111 "2026.10.4" "$STRICT_UUID_A" '["postquantum"]'), $(strict_conn_entry c2222222 "2026.10.4" "$STRICT_UUID_B" '["postquantum"]')]")
STRICT_THREE_OK=$(census "[$(strict_conn_entry c1111111 "2026.10.4" "$STRICT_UUID_A" '["postquantum"]'), $(strict_conn_entry c2222222 "2026.10.4" "$STRICT_UUID_B" '["postquantum"]'), $(strict_conn_entry c3333333 "2026.10.4" "$STRICT_UUID_C" '["postquantum"]')]")
STRICT_ONE_OK=$(census "[$(strict_conn_entry c1111111 "2026.10.4" "$STRICT_UUID_A" '["postquantum"]')]")
STRICT_ZERO=$(census "[]")
STRICT_BELOW_SECOND=$(census "[$(strict_conn_entry c1111111 "2026.10.4" "$STRICT_UUID_A" '["postquantum"]'), $(strict_conn_entry c2222222 "2026.9.0" "$STRICT_UUID_B" '["postquantum"]')]")
STRICT_VER_UNREAD=$(census "[$(strict_conn_entry c1111111 "2026.10.4" "$STRICT_UUID_A" '["postquantum"]'), $(strict_conn_entry c2222222 "badver" "$STRICT_UUID_B" '["postquantum"]')]")
STRICT_NON_PQ=$(census "[$(strict_conn_entry c1111111 "2026.10.4" "$STRICT_UUID_A" '["postquantum"]'), $(strict_conn_entry c2222222 "2026.10.4" "$STRICT_UUID_B" '["ha_connections"]')]")
STRICT_PQ_UNREAD=$(census "[$(strict_conn_entry c1111111 "2026.10.4" "$STRICT_UUID_A" '["postquantum"]'), $(strict_conn_entry c2222222 "2026.10.4" "$STRICT_UUID_B" 'null')]")
STRICT_BAD_CID=$(census "[$(strict_conn_entry c1111111 "2026.10.4" "$STRICT_UUID_A" '["postquantum"]'), $(strict_conn_entry c2222222 "2026.10.4" "not-a-uuid" '["postquantum"]')]")
STRICT_STALE_CID=$(census "[$(strict_conn_entry c1111111 "2026.10.4" "$STRICT_UUID_A" '["postquantum"]'), $(strict_conn_entry c2222222 "2026.10.4" "$STRICT_UUID_STALE" '["postquantum"]')]")
STRICT_DUP_CID=$(census "[$(strict_conn_entry c1111111 "2026.10.4" "$STRICT_UUID_A" '["postquantum"]'), $(strict_conn_entry c2222222 "2026.10.4" "$STRICT_UUID_A" '["postquantum"]')]")

assert_strict_hold() {
  local desc="$1" want_reason="$2"
  shift 2
  CASES=$((CASES + 1))
  local out="" rc=0
  out="$(classify_connector_census_strict "$@" 2>&1)" || rc=$?
  if [[ "$rc" -ne 0 && "$out" == "HOLD reason=${want_reason} "* ]]; then
    pass "$desc"
  else
    fail "$desc (want rc!=0 and 'HOLD reason=${want_reason} ...', got rc=$rc out='$out')"
  fi
}

assert_strict_pass() {
  local desc="$1" want_prefix="$2"
  shift 2
  CASES=$((CASES + 1))
  local out="" rc=0
  out="$(classify_connector_census_strict "$@" 2>&1)" || rc=$?
  if [[ "$rc" -eq 0 && "$out" == "${want_prefix}"* ]]; then
    pass "$desc"
  else
    fail "$desc (want rc=0 and '${want_prefix}...', got rc=$rc out='$out')"
  fi
}

# Positive canonical (2 connectors) + non-canonical (3 connectors)
assert_strict_pass "STRICT-1a: 2 healthy PQ-strict connectors matching expected=2 and required UUIDs -> PASS" \
  "PASS live=2 expected=2 version=versions_ok pq=pq_strict client_ids=${STRICT_UUID_A},${STRICT_UUID_B}" \
  200 "$STRICT_TWO_OK" 2 "${STRICT_UUID_B},${STRICT_UUID_A}"

assert_strict_pass "STRICT-1b: 2 healthy PQ-strict connectors without required UUID filter -> PASS" \
  "PASS live=2 expected=2 version=versions_ok pq=pq_strict client_ids=${STRICT_UUID_A},${STRICT_UUID_B}" \
  200 "$STRICT_TWO_OK" 2

assert_strict_pass "STRICT-1c (must-PASS non-canonical): 3 healthy PQ-strict connectors matching expected=3 and 3 UUIDs -> PASS" \
  "PASS live=3 expected=3 version=versions_ok pq=pq_strict client_ids=${STRICT_UUID_A},${STRICT_UUID_B},${STRICT_UUID_C}" \
  200 "$STRICT_THREE_OK" 3 "${STRICT_UUID_A},${STRICT_UUID_C},${STRICT_UUID_B}"

# Fail-closed HOLD on every unreadable/degraded/sole/mismatch condition
assert_strict_hold "STRICT-2a: HTTP 500 -> HOLD reason=census_unavailable" "census_unavailable" 500 "$STRICT_TWO_OK" 2
assert_strict_hold "STRICT-2b: HTTP 200 success:false -> HOLD reason=census_unavailable" "census_unavailable" 200 '{"success":false,"result":[]}' 2
assert_strict_hold "STRICT-2c: invalid expected=0 -> HOLD reason=expected_invalid" "expected_invalid" 200 "$STRICT_TWO_OK" 0
assert_strict_hold "STRICT-2d: zero connectors -> HOLD reason=zero_connectors" "zero_connectors" 200 "$STRICT_ZERO" 2
assert_strict_hold "STRICT-2e: under_expected (1 of 2) -> HOLD reason=under_expected" "under_expected" 200 "$STRICT_ONE_OK" 2
assert_strict_hold "STRICT-2f: multi_connector (3 vs expected=2) -> HOLD reason=multi_connector" "multi_connector" 200 "$STRICT_THREE_OK" 2
assert_strict_hold "STRICT-2g: sole live connector (1 even when expected=1) -> HOLD reason=sole_live_connector" "sole_live_connector" 200 "$STRICT_ONE_OK" 1
assert_strict_hold "STRICT-2h: second connector below version floor (2026.9.0) -> HOLD reason=below_floor" "below_floor" 200 "$STRICT_BELOW_SECOND" 2
assert_strict_hold "STRICT-2i: second connector version unreadable -> HOLD reason=version_unreadable" "version_unreadable" 200 "$STRICT_VER_UNREAD" 2
assert_strict_hold "STRICT-2j: second connector missing postquantum -> HOLD reason=pq_not_advertised" "pq_not_advertised" 200 "$STRICT_NON_PQ" 2
assert_strict_hold "STRICT-2k: second connector features unreadable (null) -> HOLD reason=pq_unreadable" "pq_unreadable" 200 "$STRICT_PQ_UNREAD" 2
assert_strict_hold "STRICT-2l: unreadable client_id -> HOLD reason=client_id_unreadable" "client_id_unreadable" 200 "$STRICT_BAD_CID" 2
assert_strict_hold "STRICT-2m: duplicate client_id across 2 connectors -> HOLD reason=client_id_unreadable" "client_id_unreadable" 200 "$STRICT_DUP_CID" 2
assert_strict_hold "STRICT-2n: stale/wrong holder UUID vs required set -> HOLD reason=stale_or_missing_holder_id" "stale_or_missing_holder_id" 200 "$STRICT_STALE_CID" 2 "${STRICT_UUID_A},${STRICT_UUID_B}"
assert_strict_hold "STRICT-2o: missing required holder (3 required, 2 live) -> HOLD reason=stale_or_missing_holder_id" "stale_or_missing_holder_id" 200 "$STRICT_TWO_OK" 2 "${STRICT_UUID_A},${STRICT_UUID_B},${STRICT_UUID_C}"
assert_strict_hold "STRICT-2p: malformed required holder UUID -> HOLD reason=holder_ids_invalid" "holder_ids_invalid" 200 "$STRICT_TWO_OK" 2 "${STRICT_UUID_A},NOT-A-UUID"
assert_strict_hold "STRICT-2r: duplicate UUID in required_holder_ids_csv -> HOLD reason=holder_ids_invalid" "holder_ids_invalid" 200 "$STRICT_TWO_OK" 2 "${STRICT_UUID_A},${STRICT_UUID_A}"
assert_strict_hold "STRICT-2s: newline in required_holder_ids_csv -> HOLD reason=holder_ids_invalid" "holder_ids_invalid" 200 "$STRICT_TWO_OK" 2 "${STRICT_UUID_A}"$'\n'"${STRICT_UUID_B}"
assert_strict_hold "STRICT-2t: trailing comma in required_holder_ids_csv -> HOLD reason=holder_ids_invalid" "holder_ids_invalid" 200 "$STRICT_TWO_OK" 2 "${STRICT_UUID_A},${STRICT_UUID_B},"

# Non-array .conns object on an active entry must fail closed (never pass PQ count parity or per-connector identity check)
STRICT_NONARRAY_CONNS=$(census "[$(strict_conn_entry c1111111 "2026.10.4" "$STRICT_UUID_A" '["postquantum"]'), {\"id\":\"c2222222\",\"features\":[\"postquantum\"],\"conns\":{\"a\":{\"client_version\":\"2026.10.4\",\"client_id\":\"${STRICT_UUID_B}\"}}}]")
assert_strict_hold "STRICT-2u: non-array .conns object on second connector -> HOLD reason=pq_unreadable" "pq_unreadable" 200 "$STRICT_NONARRAY_CONNS" 2

# Mixed client_ids inside a single connector's .conns array must fail closed even when global unique count == live
STRICT_MIXED_INTRA=$(census "[{\"id\":\"c1111111\",\"features\":[\"postquantum\"],\"conns\":[{\"id\":\"x1\",\"colo_name\":\"hel01\",\"client_version\":\"2026.10.4\",\"client_id\":\"${STRICT_UUID_A}\"},{\"id\":\"x2\",\"colo_name\":\"hel02\",\"client_version\":\"2026.10.4\",\"client_id\":\"${STRICT_UUID_B}\"}]}, $(strict_conn_entry c2222222 "2026.10.4" "$STRICT_UUID_B" '["postquantum"]')]")
assert_strict_hold "STRICT-2v: mixed client_ids inside one connector -> HOLD reason=client_id_unreadable" "client_id_unreadable" 200 "$STRICT_MIXED_INTRA" 2

# Copy-mutant of classify_connector_census_strict (cmp-verified): weakening sole_live_connector floor
sed 's/if (( live < 2 )); then/if (( live < 1 )); then/' "$SCRIPT_DIR/tunnel-connector-census.sh" > "$MUT_D/mut_census.sh"
CASES=$((CASES + 1))
if cmp -s "$SCRIPT_DIR/tunnel-connector-census.sh" "$MUT_D/mut_census.sh"; then
  fail "STRICT-MUT1: mutant did not alter tunnel-connector-census.sh"
else
  mut_rc=0
  mut_out="$( ( source "$MUT_D/mut_census.sh"; classify_connector_census_strict 200 "$STRICT_ONE_OK" 1 ) 2>&1 )" || mut_rc=$?
  if [[ "$mut_rc" -eq 0 && "$mut_out" == "PASS live=1 "* ]]; then
    pass "STRICT-MUT1: cmp-verified copy-mutant weakening live<2 floor diverges from strict HOLD (rc=0 PASS live=1)"
  else
    fail "STRICT-MUT1: expected mutant to diverge with rc=0 PASS live=1, got rc=$mut_rc out='$mut_out'"
  fi
fi

# version_floor_invalid in subshell so global constant is not mutated
CASES=$((CASES + 1))
vf_rc=0
vf_out="$( (CLOUDFLARED_VERSION_FLOOR="bad"; classify_connector_census_strict 200 "$STRICT_TWO_OK" 2) 2>&1 )" || vf_rc=$?
if [[ "$vf_rc" -ne 0 && "$vf_out" == "HOLD reason=version_floor_invalid "* ]]; then
  pass "STRICT-2q: corrupted CLOUDFLARED_VERSION_FLOOR -> HOLD reason=version_floor_invalid"
else
  fail "STRICT-2q: expected rc!=0 + version_floor_invalid, got rc=$vf_rc out='$vf_out'"
fi

# connector_census_strict_from_lock positive + unreadable lock refusal
CASES=$((CASES + 1))
lk_rc=0
lk_out="$(connector_census_strict_from_lock 200 "$STRICT_TWO_OK" "$SCRIPT_DIR/../apps/web-platform/infra/tunnel-connector-holders.lock" "${STRICT_UUID_A},${STRICT_UUID_B}" 2>&1)" || lk_rc=$?
if [[ "$lk_rc" -eq 0 && "$lk_out" == "PASS live=2 expected=2 version=versions_ok pq=pq_strict client_ids=${STRICT_UUID_A},${STRICT_UUID_B}" ]]; then
  pass "STRICT-3a: connector_census_strict_from_lock passes against committed lockfile (2 holders)"
else
  fail "STRICT-3a: expected PASS against lockfile, got rc=$lk_rc out='$lk_out'"
fi

CASES=$((CASES + 1))
lk_bad_rc=0
lk_bad_out="$(connector_census_strict_from_lock 200 "$STRICT_TWO_OK" "$MUT_D/nonexistent.lock" 2>&1)" || lk_bad_rc=$?
if [[ "$lk_bad_rc" -ne 0 && "$lk_bad_out" == "HOLD reason=expected_invalid "* ]]; then
  pass "STRICT-3b: connector_census_strict_from_lock refuses missing/unreadable lockfile -> HOLD"
else
  fail "STRICT-3b: expected rc!=0 + expected_invalid, got rc=$lk_bad_rc out='$lk_bad_out'"
fi

# Backward-compatibility pin: existing classify_connector_census & classify_conn_versions remain rc 0 on soft unreadable inputs
assert_eq "STRICT-4a: legacy classify_connector_census 500 still returns census_unavailable -1 (rc 0)" "census_unavailable -1" "$(classify_connector_census 500 "$STRICT_TWO_OK" 2)"
assert_eq "STRICT-4b: legacy classify_conn_versions unreadable still returns version_unreadable 0 1 (rc 0)" "version_unreadable 0 1" "$(classify_conn_versions "$STRICT_VER_UNREAD")"

echo ""
echo "=== The census callers are the reviewed set (#13918) ==="
# Each caller decides how many holders it expects (1 by default, or the lock's count). A new caller that forgets reads the
# two-connector tunnel as a fault, so the set of files that call an entry point is pinned here.
CENSUS_CALLERS=".github/workflows/scheduled-inngest-health.yml apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh tests/scripts/lib/bastion-host-replace-gate.sh tests/scripts/lib/web1-mgmt-failover-gate.sh"
# census_callers <repo>: the tracked *.sh, *.yml and *.yaml files with a use of an entry point, sorted, on one line. Not a
# use: a whole-line comment, a `declare -F <name>` probe, a test (*.test.sh, or test-*.sh under tests/), the defining file.
# Accepted: a call through another function that calls one of the two, a name built from a variable, another file type. classify_connector_census also matches
# its _strict form. A git error is a word, never an empty list.
census_callers() {
  local out rc=0
  out="$(unset "${!GIT_@}"; git -C "$1" grep -nE 'classify_connector_census|connector_census_strict_from_lock' -- '*.sh' '*.yml' '*.yaml' \
    ':(exclude)*.test.sh' ':(exclude,glob)tests/**/test-*.sh' ':(exclude)scripts/tunnel-connector-census.sh')" || rc=$?
  if [[ "$rc" -gt 1 ]]; then echo "UNREADABLE"; return 0; fi
  awk '{ i = match($0, /:[0-9]+:/); if (!i) next; f = substr($0, 1, i - 1); t = substr($0, i + RLENGTH)
         if (t ~ /^[ \t]*#/) next
         gsub(/declare -F [a-z_]+/, "", t)
         if (t ~ /classify_connector_census|connector_census_strict_from_lock/) print f }' <<<"$out" | LC_ALL=C sort -u | paste -sd' ' -
}
assert_eq "census callers: a new or lost caller. Decide its expected holder count (the lock's, or 1), then edit CENSUS_CALLERS" \
  "$CENSUS_CALLERS" "$(census_callers "$SCRIPT_DIR/..")"
# The mutants run the same function in a scratch repository holding the four real callers and the defining file.
CALLERS_D="$LOCK_DIR/callers"
callers_repo() { # a fresh scratch repository; git grep reads tracked files, so callers_now re-adds before each read
  rm -rf "${CALLERS_D:?}"; mkdir -p "$CALLERS_D"
  local f
  for f in $CENSUS_CALLERS scripts/tunnel-connector-census.sh; do
    mkdir -p "$CALLERS_D/$(dirname "$f")"; cp "$SCRIPT_DIR/../$f" "$CALLERS_D/$f"
  done
  (unset "${!GIT_@}"; git init -q "$CALLERS_D")
}
callers_now() { (unset "${!GIT_@}"; git -C "$CALLERS_D" add -A) || { echo "ADD FAILED"; return 0; }; census_callers "$CALLERS_D"; }
callers_repo
assert_eq "census callers control: the scratch repository lists the same four" "$CENSUS_CALLERS" "$(callers_now)"
printf 'read -r v n <<<"$(classify_connector_census "$code" "$body")"\n' > "$CALLERS_D/scripts/zz-new.sh"
assert_eq "census callers mutant: a fifth file calling classify_connector_census is named" \
  ".github/workflows/scheduled-inngest-health.yml apps/web-platform/infra/scripts/verify-tunnel-ingress-origin.sh scripts/zz-new.sh tests/scripts/lib/bastion-host-replace-gate.sh tests/scripts/lib/web1-mgmt-failover-gate.sh" "$(callers_now)"
callers_repo
printf 'run: connector_census_strict_from_lock "$code" "$body" "$lock"\n' > "$CALLERS_D/zz-new.yaml"
assert_eq "census callers mutant: a fifth file calling only the strict wrapper is named" "$CENSUS_CALLERS zz-new.yaml" "$(callers_now)"
callers_repo
sed 's/^\([[:space:]]*\)\(connector_census_strict_from_lock "\)/\1# \2/' "$SCRIPT_DIR/../tests/scripts/lib/web1-mgmt-failover-gate.sh" > "$CALLERS_D/tests/scripts/lib/web1-mgmt-failover-gate.sh"
assert_eq "census callers mutant: a caller left with only its declare -F probe and a commented call is dropped" \
  "${CENSUS_CALLERS% *}" "$(callers_now)"
assert_eq "census callers mutant: ... and its declare -F probe is still in the file" "1" \
  "$(grep -c 'declare -F connector_census_strict_from_lock' "$CALLERS_D/tests/scripts/lib/web1-mgmt-failover-gate.sh")"
callers_repo
printf '  # classify_connector_census reads the count\ntrue\n' > "$CALLERS_D/scripts/zz-new.sh"
assert_eq "census callers must-PASS: a file that names the function only in a comment is not a caller" "$CENSUS_CALLERS" "$(callers_now)"
assert_eq "census callers: a directory git cannot read is UNREADABLE, never an empty list" "UNREADABLE" "$(census_callers "$LOCK_DIR/absent" 2>/dev/null)"

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL CASES=$CASES ==="

if (( FAIL > 0 )); then
  echo "FAIL: $FAIL test(s) failed"
  exit 1
fi
