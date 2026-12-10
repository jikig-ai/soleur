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
if len(verdict_lines) != 3:
    print(f"expected 3 SOLEUR_ORIGIN_HOST_CHURN verdict= lines, got {len(verdict_lines)}")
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
for exp, label in [(expected_main, "main"), (expected_early_1, "early_doppler"), (expected_early_2, "early_tunnel")]:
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
MUT_D="$(mktemp -d "${TMPDIR:-/var/tmp}/census-wf-mut.XXXXXXXX")"
assert_fixture_dir "$MUT_D"
cleanup_mut() {
  assert_fixture_dir "$MUT_D"
  rm -rf -- "$MUT_D"
}
trap cleanup_mut EXIT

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
echo "=== Results: PASS=$PASS FAIL=$FAIL CASES=$CASES ==="

MIN_CASES=57
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] assertion accounting mismatch: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
if (( FAIL > 0 )); then
  echo "FAIL: $FAIL test(s) failed"
  exit 1
fi
