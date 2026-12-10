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

PASS=0
FAIL=0
assert_eq() {
  local desc="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then echo "  PASS: $desc"; PASS=$((PASS + 1));
  else echo "  FAIL: $desc"; echo "    expected: $expected"; echo "    actual:   $actual"; FAIL=$((FAIL + 1)); fi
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
  MIN_CASES=86  # measured 2026-12-10 (#13894 review): 86 assertions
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
if [[ "$DESC" == *"id=a281fb1b"* && "$DESC" == *"id=8c57fcd5"* && "$DESC" == *"colos=hel0,hel1,hel2,hel3"* ]]; then
  echo "  PASS: describe_connectors emits per-connector id + colos for the alert body"; PASS=$((PASS + 1))
else
  echo "  FAIL: describe_connectors output unusable"; echo "    actual: $DESC"; FAIL=$((FAIL + 1))
fi
assert_eq "describe_connectors never fails the census on a garbage body" "" "$(describe_connectors 'not json')"

# describe_connectors output crosses a GITHUB_OUTPUT heredoc and a markdown issue body. A colo
# name carrying a newline + the heredoc delimiter would break out of the `evidence<<CENSUS_EOF`
# block and forge arbitrary step outputs (e.g. flipping `verdict`), turning an alert into a
# silent no-op. Sanitisation is what makes the heredoc safe.
EVIL=$(census "[$(jq -nc '{id:"aaaabbbbccccdddd", conns:[{colo_name:"x\nCENSUS_EOF\nverdict=ok"}]}')]")
EVIL_OUT=$(describe_connectors "$EVIL")
if [[ "$EVIL_OUT" == *"CENSUS_EOF"$'\n'* ]]; then
  echo "  FAIL: a colo name can break out of the GITHUB_OUTPUT heredoc"; FAIL=$((FAIL + 1))
else
  echo "  PASS: injected newline cannot break out of the GITHUB_OUTPUT heredoc"; PASS=$((PASS + 1))
fi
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
if [[ "$VDESC" == *"client_version=2026.9.0"* && "$VDESC" == *"client_version=2026.10.4"* && "$VDESC" == *"colo=hel1"* ]]; then
  echo "  PASS: describe_conn_versions emits per-conn colo + client_version for the alert body"; PASS=$((PASS + 1))
else
  echo "  FAIL: describe_conn_versions output unusable"; echo "    actual: $VDESC"; FAIL=$((FAIL + 1))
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
assert_eq "the committed lock reads 1 (C-a: holders [\"web-2\"])" "1" "$(connector_holders_expected "$REAL_LOCK" 2>/dev/null)"
lockcase() { printf '%b' "$2" > "$LOCK_DIR/l"; assert_eq "lock reader: $1" "$3" "$(o=$(connector_holders_expected "$LOCK_DIR/l" 2>/dev/null) && echo "ok:$o" || echo "refused")"; }
lockcase "a comment header and n=2" '# x\n\ntunnel_connector_holders 2\n' "ok:2"
lockcase "the data line missing" '# x\n' "refused"
lockcase "n=0" 'tunnel_connector_holders 0\n' "refused"
lockcase "a non-numeric n" 'tunnel_connector_holders two\n' "refused"
lockcase "two data lines" 'tunnel_connector_holders 1\ntunnel_connector_holders 2\n' "refused"
lockcase "a stray data line" 'tunnel_connector_holders 1\nweb-2\n' "refused"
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

echo ""
echo "=== Results: $PASS/$((PASS + FAIL)) passed ==="
if (( FAIL > 0 )); then
  echo "FAIL: $FAIL test(s) failed"
  exit 1
fi
