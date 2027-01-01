#!/usr/bin/env bash
# Offline unit tests for scripts/followthroughs/soleur-ai-dnssec-12982.sh (#12982).
#
# Method: PATH-stubbed `curl` (stdin-draining when --config -, ignored SIGPIPE,
# rejects any unexpected URL or missing TLS/redirect/noproxy/Accept/do=true
# hardening flags with exit 64). Zero network, zero real credentials, zero
# banned credential tokens.
set -euo pipefail
trap '' PIPE

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SUT="$REPO_ROOT/scripts/followthroughs/soleur-ai-dnssec-12982.sh"
TMPD="$(mktemp -d)"
trap 'rm -rf "$TMPD"' EXIT
STUB_DIR="$TMPD/stubs"
mkdir -p "$STUB_DIR"

PASS=0
FAIL=0
CASES=0

_ok() { PASS=$((PASS + 1)); printf '[ok] %s\n' "$1"; }
_fail() { FAIL=$((FAIL + 1)); printf '[FAIL] %s: %s\n' "$1" "$2" >&2; }

# ADR-193 instrument self-test: invoke the REAL _ok/_fail helpers and verify
# both real counters move before resetting to 0.
_ok "self-test-ok" >/dev/null 2>&1
_fail "self-test-fail" "expected" >/dev/null 2>&1
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then
  printf 'INSTRUMENT_SELF_TEST_FAILED pass=%d fail=%d\n' "$PASS" "$FAIL" >&2
  exit 1
fi
PASS=0
FAIL=0

if [[ ! -f "$SUT" ]]; then
  printf 'ERROR: %s does not exist — RED phase expected this.\n' "$SUT" >&2
  exit 1
fi

# Strict PATH curl stub: verifies hardening flags, headers, do=true, and exact
# allowed URLs (no sed subshells), serving scenario JSON from $SCENARIO_DIR.
cat > "$STUB_DIR/curl" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
trap '' PIPE
args=" $* "
if [[ "$args" == *" --config - "* ]]; then cat >/dev/null; fi
for req in " --disable " " --noproxy * " " --proto =https " " --proto-redir =https " " --tlsv1.2 " " --max-redirs 0 " " --connect-timeout " " --max-time "; do
  if [[ "$args" != *"$req"* ]]; then
    printf 'STUB_MISSING_FLAG missing=%s args=%s\n' "$req" "$args" >&2
    exit 64
  fi
done
url="${@: -1}"
printf '%s\n' "$url" >> "${CURL_LOG:-/dev/null}"
if [[ "${STUB_CURL_FAIL:-0}" != "0" ]]; then
  exit "${STUB_CURL_FAIL}"
fi
case "$url" in
  https://rdap.identitydigital.services/rdap/domain/soleur.ai)
    if [[ "$args" != *"Accept: application/rdap+json, application/json"* ]]; then
      printf 'STUB_MISSING_RDAP_ACCEPT args=%s\n' "$args" >&2
      exit 64
    fi
    if [[ "${STUB_RDAP_FAIL:-0}" != "0" ]]; then
      exit "${STUB_RDAP_FAIL}"
    fi
    cat "${SCENARIO_DIR}/rdap.json"
    exit 0
    ;;
  https://cloudflare-dns.com/dns-query\?*)
    resolver="cf"
    qs="${url#*\?}"
    ;;
  https://dns.google/resolve\?*)
    resolver="gg"
    qs="${url#*\?}"
    ;;
  *)
    printf 'STUB_UNEXPECTED_URL %s\n' "$url" >&2
    exit 64
    ;;
esac
if [[ "$args" != *"Accept: application/dns-json"* ]]; then
  printf 'STUB_MISSING_DOH_ACCEPT args=%s\n' "$args" >&2
  exit 64
fi
if [[ ! "$qs" =~ (^|&)do=true(&|$) ]]; then
  printf 'STUB_MISSING_DO_TRUE url=%s\n' "$url" >&2
  exit 64
fi
qname=""
qtype=""
if [[ "$qs" =~ (^|&)name=([^&]+) ]]; then qname="${BASH_REMATCH[2]}"; fi
if [[ "$qs" =~ (^|&)type=([^&]+) ]]; then qtype="${BASH_REMATCH[2]}"; fi
key="${resolver}_${qname}_${qtype}"
cnt_file="${SCENARIO_DIR}/${key}.count"
n=0
[[ -f "$cnt_file" ]] && n="$(<"$cnt_file")"
n=$((n + 1))
printf '%d' "$n" > "$cnt_file"
if [[ -f "${SCENARIO_DIR}/${key}.attempt${n}.json" ]]; then
  cat "${SCENARIO_DIR}/${key}.attempt${n}.json"
  exit 0
fi
if [[ -f "${SCENARIO_DIR}/${key}.json" ]]; then
  cat "${SCENARIO_DIR}/${key}.json"
  exit 0
fi
if [[ -f "${SCENARIO_DIR}/default_${qname}_${qtype}.json" ]]; then
  cat "${SCENARIO_DIR}/default_${qname}_${qtype}.json"
  exit 0
fi
printf 'STUB_MISSING_FIXTURE key=%s\n' "$key" >&2
exit 64
STUB
chmod +x "$STUB_DIR/curl"

export PATH="$STUB_DIR:$PATH"
export DNSSEC_12982_RETRY_SLEEP=0
export CURL_LOG="$TMPD/curl.log"
OUT="$TMPD/out.txt"

DS_HEX_UPPER="A1B2C3D4E5F60718293A4B5C6D7E8F90A1B2C3D4E5F60718293A4B5C6D7E8F90"
DS_HEX_LOWER="a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90"
DS2_HEX_UPPER="11223344556677889900AABBCCDDEEFF11223344556677889900AABBCCDDEEFF"

# Populate a complete healthy scenario directory.
# $1=dir  $2=signed(1|0)  $3=ad(true|false)
make_scenario() {
  local raw="$1" signed="$2" ad="$3"
  [[ "$raw" == "$TMPD"/* ]] || { printf 'FATAL: scenario dir must be under TMPD (got %s)\n' "$raw" >&2; exit 2; }
  local d="$TMPD/${raw#"$TMPD/"}"
  rm -rf "$d"; mkdir -p "$d"
  printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":%s,"CD":false,"Answer":[{"name":"soleur.ai.","type":1,"TTL":300,"data":"188.114.97.2"}]}\n' "$ad" > "$d/default_soleur.ai_A.json"
  printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":%s,"CD":false,"Answer":[{"name":"www.soleur.ai.","type":1,"TTL":300,"data":"188.114.97.2"}]}\n' "$ad" > "$d/default_www.soleur.ai_A.json"
  printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":%s,"CD":false,"Answer":[{"name":"app.soleur.ai.","type":1,"TTL":300,"data":"188.114.97.2"}]}\n' "$ad" > "$d/default_app.soleur.ai_A.json"
  printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":%s,"CD":false,"Answer":[{"name":"api.soleur.ai.","type":5,"TTL":300,"data":"example.supabase.co."}]}\n' "$ad" > "$d/default_api.soleur.ai_CNAME.json"
  printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false,"Answer":[{"name":"api.soleur.ai.","type":5,"TTL":300,"data":"example.supabase.co."},{"name":"example.supabase.co.","type":1,"TTL":60,"data":"198.51.100.10"}]}\n' > "$d/default_api.soleur.ai_A.json"
  printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":%s,"CD":false,"Answer":[{"name":"soleur.ai.","type":15,"TTL":300,"data":"10 mail.protonmail.ch."}]}\n' "$ad" > "$d/default_soleur.ai_MX.json"
  printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":%s,"CD":false,"Answer":[{"name":"soleur.ai.","type":16,"TTL":300,"data":"\\"v=spf1 include:_spf.protonmail.ch ~all\\""}]}\n' "$ad" > "$d/default_soleur.ai_TXT.json"
  printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":%s,"CD":false,"Answer":[{"name":"send.soleur.ai.","type":15,"TTL":300,"data":"10 feedback-smtp.eu-west-1.amazonses.com."}]}\n' "$ad" > "$d/default_send.soleur.ai_MX.json"
  printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":%s,"CD":false,"Answer":[{"name":"send.soleur.ai.","type":16,"TTL":300,"data":"\\"v=spf1 include:amazonses.com ~all\\""}]}\n' "$ad" > "$d/default_send.soleur.ai_TXT.json"
  printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":%s,"CD":false,"Answer":[{"name":"inbound.soleur.ai.","type":15,"TTL":300,"data":"10 inbound-smtp.eu-west-1.amazonaws.com."}]}\n' "$ad" > "$d/default_inbound.soleur.ai_MX.json"
  printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":%s,"CD":false,"Answer":[{"name":"_dmarc.soleur.ai.","type":16,"TTL":300,"data":"\\"v=DMARC1; p=reject;\\""}]}\n' "$ad" > "$d/default__dmarc.soleur.ai_TXT.json"
  printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false,"Answer":[{"name":"mail.soleur.ai.","type":2,"TTL":300,"data":"ns1.onbuttondown.com."}]}\n' > "$d/default_mail.soleur.ai_NS.json"

  if [[ "$signed" == "1" ]]; then
    printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":%s,"CD":false,"Answer":[{"name":"SOLEUR.AI.","type":43,"TTL":3600,"data":"2371 13 2 %s"},{"name":"soleur.ai.","type":46,"TTL":3600,"data":"DS 13 2 3600 20270101000000 20261231000000 12345 ai. FAKE_RRSIG=="}]}\n' "$ad" "$DS_HEX_LOWER" > "$d/cf_soleur.ai_DS.json"
    printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":%s,"CD":false,"Answer":[{"name":"soleur.ai.","type":43,"TTL":3600,"data":"2371 13 2 %s"},{"name":"soleur.ai.","type":46,"TTL":3600,"data":"DS 13 2 3600 20270101000000 20261231000000 12345 ai. FAKE_RRSIG=="}]}\n' "$ad" "$DS_HEX_UPPER" > "$d/gg_soleur.ai_DS.json"
    printf '{"ldhName":"soleur.ai","secureDNS":{"delegationSigned":true,"dsData":[{"keyTag":2371,"algorithm":13,"digestType":2,"digest":"%s"}]}}\n' "$DS_HEX_UPPER" > "$d/rdap.json"
  else
    printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false,"Authority":[{"name":"ai","type":6,"TTL":3600,"data":"v0n0.nic.ai."}]}\n' > "$d/default_soleur.ai_DS.json"
    printf '{"ldhName":"soleur.ai","secureDNS":{"delegationSigned":false,"maxSigLife":1}}\n' > "$d/rdap.json"
  fi
}

run_case() {
  local sdir="$1" earliest="$2" now_ep="$3"
  shift 3
  : > "$CURL_LOG"
  : > "$OUT"
  SCENARIO_DIR="$sdir" SOLEUR_FT_EARLIEST="$earliest" DNSSEC_12982_NOW_EPOCH="$now_ep" \
    STUB_CURL_FAIL="${STUB_CURL_FAIL:-0}" STUB_RDAP_FAIL="${STUB_RDAP_FAIL:-0}" \
    bash "$SUT" "$@" >"$OUT" 2>&1
}

BASE_EARLIEST="2026-12-31T12:00:00Z"
BASE_EPOCH=1798718400

# C1: Full PASS (exit 0) AND assert CURL_LOG covers all 27 expected URLs (RDAP + 2 DS + 12 C3 * 2).
CASES=$((CASES + 1))
S="$TMPD/c1"; make_scenario "$S" 1 true
rc=0; run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 3600)) || rc=$?
url_ok=1
url_cnt="$(wc -l < "$CURL_LOG" | tr -d ' ')"
if [[ "$url_cnt" -ne 27 ]]; then url_ok=0; fi
grep -Fxq "https://rdap.identitydigital.services/rdap/domain/soleur.ai" "$CURL_LOG" || url_ok=0
for base in "https://cloudflare-dns.com/dns-query" "https://dns.google/resolve"; do
  for pair in \
    "soleur.ai:DS" "soleur.ai:A" "www.soleur.ai:A" "app.soleur.ai:A" \
    "api.soleur.ai:CNAME" "api.soleur.ai:A" "soleur.ai:MX" "soleur.ai:TXT" \
    "send.soleur.ai:MX" "send.soleur.ai:TXT" "inbound.soleur.ai:MX" \
    "_dmarc.soleur.ai:TXT" "mail.soleur.ai:NS"; do
    qn="${pair%%:*}"; qt="${pair##*:}"
    grep -Fxq "${base}?name=${qn}&type=${qt}&do=true" "$CURL_LOG" || url_ok=0
  done
done
if [[ "$rc" -eq 0 && "$url_ok" -eq 1 ]] && grep -q '^PASS:' "$OUT"; then
  _ok "C1 full PASS with RRSIG, hex norm, unsigned api A & mail NS, and all 27 URLs verified"
else
  _fail "C1 full PASS" "rc=$rc url_cnt=$url_cnt url_ok=$url_ok out=$(cat "$OUT")"
fi

# C2: Multi-DS rollover set equality + digest whitespace -> exit 0.
CASES=$((CASES + 1))
S="$TMPD/c2"; make_scenario "$S" 1 true
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":true,"CD":false,"Answer":[{"name":"soleur.ai.","type":43,"TTL":3600,"data":"2371 13 2 %s %s"},{"name":"soleur.ai.","type":43,"TTL":3600,"data":"9999 13 2 %s"}]}\n' "${DS_HEX_LOWER:0:32}" "${DS_HEX_LOWER:32}" "$DS2_HEX_UPPER" > "$S/cf_soleur.ai_DS.json"
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":true,"CD":false,"Answer":[{"name":"soleur.ai.","type":43,"TTL":3600,"data":"9999 13 2 %s"},{"name":"soleur.ai.","type":43,"TTL":3600,"data":"2371 13 2 %s"}]}\n' "$DS2_HEX_UPPER" "$DS_HEX_UPPER" > "$S/gg_soleur.ai_DS.json"
printf '{"ldhName":"soleur.ai","secureDNS":{"delegationSigned":true,"dsData":[{"keyTag":9999,"algorithm":13,"digestType":2,"digest":"%s"},{"keyTag":2371,"algorithm":13,"digestType":2,"digest":"%s"}]}}\n' "$DS2_HEX_UPPER" "$DS_HEX_UPPER" > "$S/rdap.json"
rc=0; run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 3600)) || rc=$?
if [[ "$rc" -eq 0 ]] && grep -q '^PASS:' "$OUT"; then _ok "C2 multi-DS rollover + digest whitespace PASS"; else _fail "C2 multi-DS rollover" "rc=$rc out=$(cat "$OUT")"; fi

# C3: Unsigned at 259199s (72h - 1s) -> NOT YET (exit 2).
CASES=$((CASES + 1))
S="$TMPD/c3"; make_scenario "$S" 0 false
rc=0; run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 259199)) || rc=$?
if [[ "$rc" -eq 2 ]] && grep -q '^NOT YET:' "$OUT"; then _ok "C3 unsigned at 259199s -> NOT YET (exit 2)"; else _fail "C3 unsigned 259199s" "rc=$rc out=$(cat "$OUT")"; fi

# C4: Partial propagation (RDAP has DS, DoH caches have none yet, <72h) -> NOT YET (exit 2).
CASES=$((CASES + 1))
S="$TMPD/c4"; make_scenario "$S" 0 false
printf '{"ldhName":"soleur.ai","secureDNS":{"delegationSigned":true,"dsData":[{"keyTag":2371,"algorithm":13,"digestType":2,"digest":"%s"}]}}\n' "$DS_HEX_UPPER" > "$S/rdap.json"
rc=0; run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 3600)) || rc=$?
if [[ "$rc" -eq 2 ]] && grep -q '^NOT YET:' "$OUT"; then _ok "C4 partial propagation (RDAP has DS, DoH empty, <72h) -> NOT YET (exit 2)"; else _fail "C4 partial propagation" "rc=$rc out=$(cat "$OUT")"; fi

# C5: Future SOLEUR_FT_EARLIEST -> NOT YET (exit 2).
CASES=$((CASES + 1))
S="$TMPD/c5"; make_scenario "$S" 0 false
rc=0; run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH - 600)) || rc=$?
if [[ "$rc" -eq 2 ]] && grep -q '^NOT YET:' "$OUT"; then _ok "C5 future SOLEUR_FT_EARLIEST -> NOT YET (exit 2)"; else _fail "C5 future earliest" "rc=$rc out=$(cat "$OUT")"; fi

# C6: Unsigned at exact 72h boundary (259200s) -> ACTION REQUIRED (exit 5).
CASES=$((CASES + 1))
S="$TMPD/c6"; make_scenario "$S" 0 false
rc=0; run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 259200)) || rc=$?
if [[ "$rc" -eq 5 ]] && grep -q '^ACTION REQUIRED:' "$OUT"; then _ok "C6 unsigned at 259200s -> ACTION REQUIRED (exit 5)"; else _fail "C6 72h stall" "rc=$rc out=$(cat "$OUT")"; fi

# C7: SERVFAIL on api.soleur.ai A on Google DoH while soleur.ai passes on 1.1.1.1 (<72h) -> FAIL (exit 1).
CASES=$((CASES + 1))
S="$TMPD/c7"; make_scenario "$S" 1 true
printf '{"Status":2,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false}\n' > "$S/gg_api.soleur.ai_A.json"
rc=0; run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc=$?
if [[ "$rc" -eq 1 ]] && grep -q '^FAIL:' "$OUT" && grep -q 'api.soleur.ai' "$OUT"; then _ok "C7 SERVFAIL on api.soleur.ai A (8.8.8.8) -> FAIL (exit 1)"; else _fail "C7 api SERVFAIL" "rc=$rc out=$(cat "$OUT")"; fi

# C8: SERVFAIL on send.soleur.ai MX (<72h) -> FAIL (exit 1).
CASES=$((CASES + 1))
S="$TMPD/c8"; make_scenario "$S" 0 false
printf '{"Status":2,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false}\n' > "$S/cf_send.soleur.ai_MX.json"
rc=0; run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc=$?
if [[ "$rc" -eq 1 ]] && grep -q '^FAIL:' "$OUT" && grep -q 'send.soleur.ai' "$OUT"; then _ok "C8 SERVFAIL on send.soleur.ai MX -> FAIL (exit 1)"; else _fail "C8 send MX SERVFAIL" "rc=$rc out=$(cat "$OUT")"; fi

# C9: Empty Answer (NODATA) on inbound.soleur.ai MX -> FAIL (exit 1).
CASES=$((CASES + 1))
S="$TMPD/c9"; make_scenario "$S" 1 true
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":true,"CD":false,"Authority":[]}\n' > "$S/gg_inbound.soleur.ai_MX.json"
rc=0; run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc=$?
if [[ "$rc" -eq 1 ]] && grep -q '^FAIL:' "$OUT" && grep -q 'inbound.soleur.ai' "$OUT"; then _ok "C9 empty Answer (NODATA) on inbound.soleur.ai MX -> FAIL (exit 1)"; else _fail "C9 inbound NODATA" "rc=$rc out=$(cat "$OUT")"; fi

# C10: DS present with AD=false persisting across retry (<72h) -> FAIL (exit 1).
CASES=$((CASES + 1))
S="$TMPD/c10"; make_scenario "$S" 1 false
rc=0; run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc=$?
if [[ "$rc" -eq 1 ]] && grep -q '^FAIL:' "$OUT"; then _ok "C10 DS present + AD=false persisting across retry -> FAIL (exit 1)"; else _fail "C10 DS+AD=false" "rc=$rc out=$(cat "$OUT")"; fi

# C11: Transient anycast skew (first soleur.ai A has AD=false with DS present, retry has AD=true) -> PASS (exit 0).
CASES=$((CASES + 1))
S="$TMPD/c11"; make_scenario "$S" 1 true
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false,"Answer":[{"name":"soleur.ai.","type":1,"TTL":300,"data":"188.114.97.2"}]}\n' > "$S/cf_soleur.ai_A.attempt1.json"
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":true,"CD":false,"Answer":[{"name":"soleur.ai.","type":1,"TTL":300,"data":"188.114.97.2"}]}\n' > "$S/cf_soleur.ai_A.attempt2.json"
rc=0; run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 3600)) || rc=$?
if [[ "$rc" -eq 0 ]] && grep -q '^PASS:' "$OUT"; then _ok "C11 transient anycast skew recovers on retry -> PASS (exit 0)"; else _fail "C11 anycast skew retry" "rc=$rc out=$(cat "$OUT")"; fi

# C12: DS keyTag disagreement between DoH and RDAP -> FAIL (exit 1).
CASES=$((CASES + 1))
S="$TMPD/c12"; make_scenario "$S" 1 true
printf '{"ldhName":"soleur.ai","secureDNS":{"delegationSigned":true,"dsData":[{"keyTag":9999,"algorithm":13,"digestType":2,"digest":"%s"}]}}\n' "$DS_HEX_UPPER" > "$S/rdap.json"
rc=0; run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc=$?
if [[ "$rc" -eq 1 ]] && grep -q '^FAIL:' "$OUT"; then _ok "C12 DS keyTag disagreement (DoH vs RDAP) -> FAIL (exit 1)"; else _fail "C12 DS mismatch" "rc=$rc out=$(cat "$OUT")"; fi

# C13: RDAP delegationSigned=true with empty dsData -> FAIL (exit 1).
CASES=$((CASES + 1))
S="$TMPD/c13"; make_scenario "$S" 1 true
printf '{"ldhName":"soleur.ai","secureDNS":{"delegationSigned":true,"dsData":[]}}\n' > "$S/rdap.json"
rc=0; run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc=$?
if [[ "$rc" -eq 1 ]] && grep -q '^FAIL:' "$OUT"; then _ok "C13 RDAP delegationSigned=true with empty dsData -> FAIL (exit 1)"; else _fail "C13 empty dsData" "rc=$rc out=$(cat "$OUT")"; fi

# C14: curl transport failure -> CANNOT ESTABLISH (exit 3).
CASES=$((CASES + 1))
S="$TMPD/c14"; make_scenario "$S" 1 true
rc=0; STUB_CURL_FAIL=28 run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc=$?
if [[ "$rc" -eq 3 ]] && grep -q '^CANNOT ESTABLISH:' "$OUT"; then _ok "C14 curl transport error -> CANNOT ESTABLISH (exit 3)"; else _fail "C14 curl fail" "rc=$rc out=$(cat "$OUT")"; fi

# C15: malformed JSON / missing integer .Status -> CANNOT ESTABLISH (exit 3).
CASES=$((CASES + 1))
S1="$TMPD/c15a"; make_scenario "$S1" 1 true; printf 'NOT_JSON' > "$S1/rdap.json"
S2="$TMPD/c15b"; make_scenario "$S2" 1 true; printf '{"AD":true,"CD":false,"Answer":[]}\n' > "$S2/cf_soleur.ai_DS.json"
rc1=0; run_case "$S1" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc1=$?
rc2=0; run_case "$S2" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc2=$?
if [[ "$rc1" -eq 3 && "$rc2" -eq 3 ]]; then _ok "C15 malformed JSON & missing .Status -> CANNOT ESTABLISH (exit 3)"; else _fail "C15 bad JSON" "rc1=$rc1 rc2=$rc2"; fi

# C16: unset/invalid SOLEUR_FT_EARLIEST & unknown CLI flag -> CANNOT ESTABLISH (exit 3).
CASES=$((CASES + 1))
S="$TMPD/c16"; make_scenario "$S" 1 true
rc1=0; SCENARIO_DIR="$S" env -u SOLEUR_FT_EARLIEST DNSSEC_12982_NOW_EPOCH=$((BASE_EPOCH + 300)) bash "$SUT" >"$OUT" 2>&1 || rc1=$?
rc2=0; run_case "$S" "not-a-timestamp" $((BASE_EPOCH + 300)) || rc2=$?
rc3=0; SCENARIO_DIR="$S" bash "$SUT" --bogus-flag >"$OUT" 2>&1 || rc3=$?
if [[ "$rc1" -eq 3 && "$rc2" -eq 3 && "$rc3" -eq 3 ]]; then _ok "C16 unset/invalid SOLEUR_FT_EARLIEST & unknown flag -> CANNOT ESTABLISH (exit 3)"; else _fail "C16 bad inputs" "rc1=$rc1 rc2=$rc2 rc3=$rc3"; fi

# C17: --clean-slate passes on unsigned clean zone and fails on stale DS.
CASES=$((CASES + 1))
S1="$TMPD/c17a"; make_scenario "$S1" 0 false
S2="$TMPD/c17b"; make_scenario "$S2" 1 true
rc1=0; SCENARIO_DIR="$S1" env -u SOLEUR_FT_EARLIEST bash "$SUT" --clean-slate >"$OUT" 2>&1 || rc1=$?
rc2=0; SCENARIO_DIR="$S2" env -u SOLEUR_FT_EARLIEST bash "$SUT" --clean-slate >"$OUT" 2>&1 || rc2=$?
if [[ "$rc1" -eq 0 && "$rc2" -eq 1 ]]; then _ok "C17 --clean-slate passes on clean unsigned, fails on stale DS"; else _fail "C17 --clean-slate" "rc1=$rc1 rc2=$rc2"; fi

# C18: --stage1 passes on healthy unsigned/pending across all 12 C3 queries, fails on send.soleur.ai SERVFAIL.
CASES=$((CASES + 1))
S1="$TMPD/c18a"; make_scenario "$S1" 0 false
S2="$TMPD/c18b"; make_scenario "$S2" 0 false
printf '{"Status":2,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false}\n' > "$S2/cf_send.soleur.ai_TXT.json"
rc1=0; SCENARIO_DIR="$S1" env -u SOLEUR_FT_EARLIEST bash "$SUT" --stage1 >"$OUT" 2>&1 || rc1=$?
rc2=0; SCENARIO_DIR="$S2" env -u SOLEUR_FT_EARLIEST bash "$SUT" --stage1 >"$OUT" 2>&1 || rc2=$?
if [[ "$rc1" -eq 0 && "$rc2" -eq 1 ]]; then _ok "C18 --stage1 passes on healthy C3 matrix, fails on send TXT SERVFAIL"; else _fail "C18 --stage1" "rc1=$rc1 rc2=$rc2"; fi

# C19: --status emits all 6 Check-10 tokens (UNSIGNED, PENDING via RRSIG, ACTIVE, SERVFAIL, MISMATCH, UNVERIFIED) + retry & DS CD=true.
CASES=$((CASES + 1))
S_U="$TMPD/c19u"; make_scenario "$S_U" 0 false
S_P="$TMPD/c19p"; make_scenario "$S_P" 0 false
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false,"Answer":[{"name":"soleur.ai.","type":1,"TTL":300,"data":"188.114.97.2"},{"name":"soleur.ai.","type":46,"TTL":300,"data":"A 13 2 300 20270101000000 20261231000000 12345 soleur.ai. FAKE=="}]}\n' > "$S_P/default_soleur.ai_A.json"
S_A="$TMPD/c19a"; make_scenario "$S_A" 1 true
S_R="$TMPD/c19r"; make_scenario "$S_R" 1 true
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false,"Answer":[{"name":"soleur.ai.","type":1,"TTL":300,"data":"188.114.97.2"}]}\n' > "$S_R/cf_soleur.ai_A.attempt1.json"
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":true,"CD":false,"Answer":[{"name":"soleur.ai.","type":1,"TTL":300,"data":"188.114.97.2"}]}\n' > "$S_R/cf_soleur.ai_A.attempt2.json"
S_RS="$TMPD/c19rs"; make_scenario "$S_RS" 1 true
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false,"Answer":[{"name":"soleur.ai.","type":1,"TTL":300,"data":"188.114.97.2"}]}\n' > "$S_RS/cf_soleur.ai_A.attempt1.json"
printf '{"Status":2,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false}\n' > "$S_RS/cf_soleur.ai_A.attempt2.json"
S_CD="$TMPD/c19cd"; make_scenario "$S_CD" 1 true
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":true,"CD":true,"Answer":[]}\n' > "$S_CD/cf_soleur.ai_DS.json"
S_F="$TMPD/c19f"; make_scenario "$S_F" 0 false; printf '{"Status":2,"AD":false}\n' > "$S_F/default_soleur.ai_A.json"
S_M="$TMPD/c19m"; make_scenario "$S_M" 1 false
o_u=""; rc_u=0; o_u="$(SCENARIO_DIR="$S_U" env -u SOLEUR_FT_EARLIEST bash "$SUT" --status 2>&1)" || rc_u=$?
o_p=""; rc_p=0; o_p="$(SCENARIO_DIR="$S_P" env -u SOLEUR_FT_EARLIEST bash "$SUT" --status 2>&1)" || rc_p=$?
o_a=""; rc_a=0; o_a="$(SCENARIO_DIR="$S_A" env -u SOLEUR_FT_EARLIEST bash "$SUT" --status 2>&1)" || rc_a=$?
o_r=""; rc_r=0; o_r="$(SCENARIO_DIR="$S_R" env -u SOLEUR_FT_EARLIEST bash "$SUT" --status 2>&1)" || rc_r=$?
o_rs=""; rc_rs=0; o_rs="$(SCENARIO_DIR="$S_RS" env -u SOLEUR_FT_EARLIEST bash "$SUT" --status 2>&1)" || rc_rs=$?
o_cd=""; rc_cd=0; o_cd="$(SCENARIO_DIR="$S_CD" env -u SOLEUR_FT_EARLIEST bash "$SUT" --status 2>&1)" || rc_cd=$?
o_f=""; rc_f=0; o_f="$(SCENARIO_DIR="$S_F" env -u SOLEUR_FT_EARLIEST bash "$SUT" --status 2>&1)" || rc_f=$?
o_m=""; rc_m=0; o_m="$(SCENARIO_DIR="$S_M" env -u SOLEUR_FT_EARLIEST bash "$SUT" --status 2>&1)" || rc_m=$?
o_e=""; rc_e=0; o_e="$(SCENARIO_DIR="$S_U" STUB_CURL_FAIL=28 env -u SOLEUR_FT_EARLIEST bash "$SUT" --status 2>&1)" || rc_e=$?
if [[ "$rc_u" -eq 0 && "$o_u" == "DNSSEC_NOERROR_UNSIGNED" \
   && "$rc_p" -eq 0 && "$o_p" == "DNSSEC_NOERROR_PENDING" \
   && "$rc_a" -eq 0 && "$o_a" == "DNSSEC_NOERROR_ACTIVE" \
   && "$rc_r" -eq 0 && "$o_r" == "DNSSEC_NOERROR_ACTIVE" \
   && "$rc_rs" -eq 1 && "$o_rs" == "DNSSEC_FAIL_SERVFAIL" \
   && "$rc_cd" -eq 1 && "$o_cd" == "DNSSEC_FAIL_SERVFAIL" \
   && "$rc_f" -eq 1 && "$o_f" == "DNSSEC_FAIL_SERVFAIL" \
   && "$rc_m" -eq 1 && "$o_m" == "DNSSEC_FAIL_MISMATCH" \
   && "$rc_e" -eq 3 && "$o_e" == "DNSSEC_UNVERIFIED" ]]; then
  _ok "C19 --status emits all 6 Check-10 tokens + retry recovery/SERVFAIL + DS CD=true refusal"
else
  _fail "C19 --status" "u=$rc_u/$o_u p=$rc_p/$o_p a=$rc_a/$o_a r=$rc_r/$o_r rs=$rc_rs/$o_rs cd=$rc_cd/$o_cd f=$rc_f/$o_f m=$rc_m/$o_m e=$rc_e/$o_e"
fi

# C20: CD=true on DoH DS or C3 surface -> immediate FAIL (exit 1).
CASES=$((CASES + 1))
S1="$TMPD/c20a"; make_scenario "$S1" 1 true
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":true,"CD":true,"Answer":[{"name":"soleur.ai.","type":43,"TTL":3600,"data":"2371 13 2 %s"}]}\n' "$DS_HEX_UPPER" > "$S1/gg_soleur.ai_DS.json"
S2="$TMPD/c20b"; make_scenario "$S2" 1 true
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":true,"CD":true,"Answer":[{"name":"app.soleur.ai.","type":1,"TTL":300,"data":"188.114.97.2"}]}\n' > "$S2/cf_app.soleur.ai_A.json"
rc1=0; run_case "$S1" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc1=$?
rc2=0; run_case "$S2" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc2=$?
if [[ "$rc1" -eq 1 && "$rc2" -eq 1 ]]; then _ok "C20 CD=true on DS or C3 surface -> FAIL (exit 1)"; else _fail "C20 CD=true" "rc1=$rc1 rc2=$rc2"; fi

# C21: Non-apex in-zone AD=false or DS AD=false blocks PASS -> NOT YET (exit 2 when <72h).
CASES=$((CASES + 1))
S1="$TMPD/c21a"; make_scenario "$S1" 1 true
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false,"Answer":[{"name":"_dmarc.soleur.ai.","type":16,"TTL":300,"data":"\\"v=DMARC1; p=reject;\\""}]}\n' > "$S1/cf__dmarc.soleur.ai_TXT.json"
S2="$TMPD/c21b"; make_scenario "$S2" 1 true
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false,"Answer":[{"name":"soleur.ai.","type":43,"TTL":3600,"data":"2371 13 2 %s"}]}\n' "$DS_HEX_LOWER" > "$S2/cf_soleur.ai_DS.json"
rc1=0; run_case "$S1" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc1=$?
rc2=0; run_case "$S2" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc2=$?
if [[ "$rc1" -eq 2 && "$rc2" -eq 2 ]]; then _ok "C21 non-apex AD=false or DS AD=false blocks PASS -> NOT YET (exit 2)"; else _fail "C21 partial AD" "rc1=$rc1 rc2=$rc2"; fi

# C22: RDAP delegationSigned=false with non-empty dsData -> FAIL (1); CF-vs-GG DS disagreement -> FAIL (1).
CASES=$((CASES + 1))
S1="$TMPD/c22a"; make_scenario "$S1" 0 false
printf '{"ldhName":"soleur.ai","secureDNS":{"delegationSigned":false,"dsData":[{"keyTag":2371,"algorithm":13,"digestType":2,"digest":"%s"}]}}\n' "$DS_HEX_UPPER" > "$S1/rdap.json"
S2="$TMPD/c22b"; make_scenario "$S2" 1 true
printf '{"Status":0,"TC":false,"RD":true,"RA":true,"AD":true,"CD":false,"Answer":[{"name":"soleur.ai.","type":43,"TTL":3600,"data":"9999 13 2 %s"}]}\n' "$DS2_HEX_UPPER" > "$S2/gg_soleur.ai_DS.json"
rc1=0; run_case "$S1" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc1=$?
rc2=0; run_case "$S2" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc2=$?
if [[ "$rc1" -eq 1 && "$rc2" -eq 1 ]]; then _ok "C22 RDAP delegationSigned=false+dsData & CF-vs-GG DS mismatch -> FAIL (exit 1)"; else _fail "C22 DS consistency" "rc1=$rc1 rc2=$rc2"; fi

# C23: Live DoH SERVFAIL during RDAP outage MUST exit 1 (FAIL), never masked as exit 3.
CASES=$((CASES + 1))
S="$TMPD/c23"; make_scenario "$S" 1 true
printf '{"Status":2,"TC":false,"RD":true,"RA":true,"AD":false,"CD":false}\n' > "$S/cf_soleur.ai_A.json"
rc=0; STUB_RDAP_FAIL=28 run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc=$?
if [[ "$rc" -eq 1 ]] && grep -q '^FAIL:' "$OUT"; then _ok "C23 live DoH SERVFAIL during RDAP outage -> FAIL (exit 1, not masked)"; else _fail "C23 RDAP masking" "rc=$rc out=$(cat "$OUT")"; fi

# C24: RFC 4034 out-of-range keyTag (>65535) or algorithm (>255) -> CANNOT ESTABLISH (exit 3).
CASES=$((CASES + 1))
S="$TMPD/c24"; make_scenario "$S" 1 true
printf '{"ldhName":"soleur.ai","secureDNS":{"delegationSigned":true,"dsData":[{"keyTag":70000,"algorithm":13,"digestType":2,"digest":"%s"}]}}\n' "$DS_HEX_UPPER" > "$S/rdap.json"
rc=0; run_case "$S" "$BASE_EARLIEST" $((BASE_EPOCH + 300)) || rc=$?
if [[ "$rc" -eq 3 ]] && grep -q '^CANNOT ESTABLISH:' "$OUT"; then _ok "C24 RFC 4034 out-of-range keyTag (>65535) -> CANNOT ESTABLISH (exit 3)"; else _fail "C24 RFC 4034 range" "rc=$rc out=$(cat "$OUT")"; fi

if [[ $((PASS + FAIL)) -ne "$CASES" ]]; then
  printf '[FATAL] accounting: PASS=%d + FAIL=%d != CASES=%d\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
MIN_CASES=24
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] anti-vacuity floor: ran %d cases, minimum %d\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
printf 'Summary: %d/%d passed, %d failed\n' "$PASS" "$CASES" "$FAIL"
[[ "$FAIL" -eq 0 ]]
