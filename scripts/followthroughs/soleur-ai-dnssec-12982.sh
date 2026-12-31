#!/usr/bin/env bash
# soleur-ai-dnssec-12982.sh — zero-secret public DoH + .ai RDAP follow-through
# verification probe for #12982 (soleur.ai DNSSEC re-enablement).
#
# Credential posture: ZERO SECRETS (runs under env -i in scheduled-followthrough-sweeper.yml
# with public HTTPS reads only; secrets= omitted from directive).
#
# Verifies across BOTH Cloudflare DoH (cloudflare-dns.com/dns-query) and Google DoH
# (dns.google/resolve) plus .ai registry RDAP (rdap.identitydigital.services):
#   - All 12 CPO C3 queries return Status=0, CD!=true, and non-empty typed Answer:
#     * 10 in-zone signed surfaces (require AD=true on PASS):
#       soleur.ai A/MX/TXT, www.soleur.ai A, app.soleur.ai A, api.soleur.ai CNAME,
#       send.soleur.ai MX/TXT, inbound.soleur.ai MX, _dmarc.soleur.ai TXT
#     * 2 external-target / delegated surfaces (Status=0 + typed Answer; AD not required
#       because targets supabase.co and onbuttondown.com are unsigned):
#       api.soleur.ai A, mail.soleur.ai NS
#     * soleur.ai DS (type=43 strictly filtered, excluding type=46 RRSIG; AD=true on PASS)
#   - Normalized DS RRset equality across Cloudflare DoH, Google DoH, and .ai RDAP
#     (delegationSigned=true, non-empty dsData).
#
# Modes:
#   (default)       Sweeper follow-through mode (requires SOLEUR_FT_EARLIEST ISO-8601 UTC):
#                     0 = PASS (DS propagated, RDAP+DoH agree, AD=true across in-zone C3)
#                     1 = FAIL (SERVFAIL, NODATA, CD=true, DS mismatch, or DS+AD=false after retry)
#                     2 = NOT YET (healthy C3, DS still propagating, age < 72h / 259200s)
#                     3 = CANNOT ESTABLISH (missing tools, bad/unset SOLEUR_FT_EARLIEST, transport/JSON err)
#                     5 = ACTION REQUIRED (pending/unsigned stall >= 72h / 259200s — escalate per #13091)
#   --clean-slate   CPO C2 pre-flight: exit 0 only if RDAP delegationSigned=false, zero DS on both
#                   DoH resolvers, and all 12 C3 queries return Status=0 + typed Answer.
#   --stage1        CPO C3 post-apply Stage-1 verify: exit 0 if all 12 C3 queries return Status=0
#                   + typed Answer with zero DS mismatch and zero DS+AD=false (unsigned or pending ok).
#   --status        Fast (~1-2s) Check-10 discoverability probe on cloudflare-dns.com: prints one token
#                   (DNSSEC_NOERROR_UNSIGNED | DNSSEC_NOERROR_PENDING | DNSSEC_NOERROR_ACTIVE -> exit 0;
#                    DNSSEC_FAIL_SERVFAIL | DNSSEC_FAIL_MISMATCH -> exit 1; DNSSEC_UNVERIFIED -> exit 3).
#
# RETIREMENT: in Phase 2 post-activation PR (after #12982 closes PASS) delete
#   scripts/followthroughs/soleur-ai-dnssec-12982.{sh,test.sh} and remove registrations from
#   scripts/test-all.sh, scripts/lib/test-affected-paths.sh, scripts/suite-durations.tsv,
#   and scripts/suite-shard-legs.tsv (do not lower MIN_PROBES in followthrough-exec-bit.test.sh).

set -uo pipefail

CF_DOH_BASE="https://cloudflare-dns.com/dns-query"
GG_DOH_BASE="https://dns.google/resolve"
RDAP_URL="https://rdap.identitydigital.services/rdap/domain/soleur.ai"
STALL_THRESHOLD_S=259200

MODE="sweep"
if [[ $# -gt 1 ]]; then
  echo "CANNOT ESTABLISH: unexpected arguments (usage: soleur-ai-dnssec-12982.sh [--clean-slate|--stage1|--status])"
  exit 3
elif [[ $# -eq 1 ]]; then
  case "$1" in
    --clean-slate) MODE="clean-slate" ;;
    --stage1)      MODE="stage1" ;;
    --status)      MODE="status" ;;
    *)
      echo "CANNOT ESTABLISH: unknown flag '$1'"
      exit 3
      ;;
  esac
fi

for need in curl jq python3; do
  if ! command -v "$need" >/dev/null 2>&1; then
    if [[ "$MODE" == "status" ]]; then
      echo "DNSSEC_UNVERIFIED"
    else
      echo "CANNOT ESTABLISH: required tool '$need' is not installed"
    fi
    exit 3
  fi
done

RETRY_SLEEP="${DNSSEC_12982_RETRY_SLEEP:-2}"
if [[ ! "$RETRY_SLEEP" =~ ^[0-9]+$ ]]; then
  if [[ "$MODE" == "status" ]]; then echo "DNSSEC_UNVERIFIED"; else echo "CANNOT ESTABLISH: invalid DNSSEC_12982_RETRY_SLEEP"; fi
  exit 3
fi

CURL_TIMEOUT=15
[[ "$MODE" == "status" ]] && CURL_TIMEOUT=5

_fetch_json() {
  local url="$1" header="$2" body="" rc=0
  body="$(curl --disable --noproxy '*' --proto '=https' --proto-redir '=https' --tlsv1.2 --max-redirs 0 -fsS --max-time "$CURL_TIMEOUT" -H "$header" "$url" </dev/null 2>/dev/null)" || rc=$?
  if [[ "$rc" -ne 0 || -z "$body" ]]; then
    return 1
  fi
  if ! printf '%s' "$body" | jq -e 'type == "object"' >/dev/null 2>&1; then
    return 1
  fi
  printf '%s' "$body"
  return 0
}

_doh_query() {
  local resolver="$1" qname="$2" qtype="$3" base=""
  if [[ "$resolver" == "cf" ]]; then
    base="$CF_DOH_BASE"
  else
    base="$GG_DOH_BASE"
  fi
  _fetch_json "${base}?name=${qname}&type=${qtype}&do=true" "Accept: application/dns-json"
}

# Normalize DS records from DoH JSON (.Answer[] | select(.type == 43)) -> sorted unique lines:
# "<keyTag> <algorithm> <digestType> <UPPER_CONCAT_HEX>"
# Prints "BAD" on invalid DS field shape.
_parse_doh_ds() {
  local json="$1"
  python3 -I - "$json" <<'PY'
import json, re, sys
try:
    doc = json.loads(sys.argv[1])
except Exception:
    print("BAD"); sys.exit(0)
if not isinstance(doc, dict):
    print("BAD"); sys.exit(0)
ans = doc.get("Answer") or []
if not isinstance(ans, list):
    print("BAD"); sys.exit(0)
tuples = set()
hex_re = re.compile(r"^[0-9A-F]+$")
for rr in ans:
    if not isinstance(rr, dict):
        continue
    if rr.get("type") != 43:
        continue
    name = str(rr.get("name", "")).rstrip(".").lower()
    if name != "soleur.ai":
        continue
    parts = str(rr.get("data", "")).split()
    if len(parts) < 4:
        print("BAD"); sys.exit(0)
    try:
        kt, alg, dt = int(parts[0]), int(parts[1]), int(parts[2])
    except ValueError:
        print("BAD"); sys.exit(0)
    if kt < 0 or alg < 0 or dt < 0:
        print("BAD"); sys.exit(0)
    dig = "".join(parts[3:]).upper()
    if not dig or len(dig) % 2 != 0 or not hex_re.match(dig):
        print("BAD"); sys.exit(0)
    tuples.add(f"{kt} {alg} {dt} {dig}")
for line in sorted(tuples):
    print(line)
PY
}

# Parse RDAP JSON -> line 1: "true"|"false" (delegationSigned), lines 2+: sorted normalized DS tuples.
# Prints "BAD" on invalid shape.
_parse_rdap_ds() {
  local json="$1"
  python3 -I - "$json" <<'PY'
import json, re, sys
try:
    doc = json.loads(sys.argv[1])
except Exception:
    print("BAD"); sys.exit(0)
if not isinstance(doc, dict):
    print("BAD"); sys.exit(0)
sec = doc.get("secureDNS")
if not isinstance(sec, dict) or not isinstance(sec.get("delegationSigned"), bool):
    print("BAD"); sys.exit(0)
signed = sec["delegationSigned"]
ds_list = sec.get("dsData")
if ds_list is None:
    ds_list = []
if not isinstance(ds_list, list):
    print("BAD"); sys.exit(0)
tuples = set()
hex_re = re.compile(r"^[0-9A-F]+$")
for item in ds_list:
    if not isinstance(item, dict):
        print("BAD"); sys.exit(0)
    kt = item.get("keyTag")
    alg = item.get("algorithm")
    dt = item.get("digestType")
    dig_raw = item.get("digest")
    if not all(isinstance(x, int) and not isinstance(x, bool) and x >= 0 for x in (kt, alg, dt)):
        print("BAD"); sys.exit(0)
    if not isinstance(dig_raw, str):
        print("BAD"); sys.exit(0)
    dig = "".join(dig_raw.split()).upper()
    if not dig or len(dig) % 2 != 0 or not hex_re.match(dig):
        print("BAD"); sys.exit(0)
    tuples.add(f"{kt} {alg} {dt} {dig}")
print("true" if signed else "false")
for line in sorted(tuples):
    print(line)
PY
}

# Fast Check-10 discoverability mode (--status)
if [[ "$MODE" == "status" ]]; then
  cf_a=""
  cf_ds=""
  if ! cf_a="$(_doh_query cf soleur.ai A)" || ! cf_ds="$(_doh_query cf soleur.ai DS)"; then
    echo "DNSSEC_UNVERIFIED"
    exit 3
  fi
  a_meta=""
  if ! a_meta="$(printf '%s' "$cf_a" | jq -er '[(.Status | tostring), ((.AD // false) | tostring), ((.CD // false) | tostring), ([(.Answer // [])[] | select(.type == 1)] | length | tostring)] | @tsv' 2>/dev/null)"; then
    echo "DNSSEC_UNVERIFIED"
    exit 3
  fi
  IFS=$'\t' read -r a_status a_ad a_cd a_cnt <<< "$a_meta"
  if [[ "$a_status" != "0" || "$a_cd" == "true" || "$a_cnt" -lt 1 ]]; then
    echo "DNSSEC_FAIL_SERVFAIL"
    exit 1
  fi
  ds_status=""
  if ! ds_status="$(printf '%s' "$cf_ds" | jq -er '(.Status | tostring)' 2>/dev/null)"; then
    echo "DNSSEC_UNVERIFIED"
    exit 3
  fi
  if [[ "$ds_status" != "0" ]]; then
    echo "DNSSEC_FAIL_SERVFAIL"
    exit 1
  fi
  ds_lines="$(_parse_doh_ds "$cf_ds")"
  if [[ "$ds_lines" == "BAD" ]]; then
    echo "DNSSEC_UNVERIFIED"
    exit 3
  fi
  if [[ -n "$ds_lines" ]]; then
    if [[ "$a_ad" != "true" ]]; then
      if [[ "$RETRY_SLEEP" -gt 0 ]]; then sleep "$RETRY_SLEEP"; fi
      if ! cf_a="$(_doh_query cf soleur.ai A)"; then
        echo "DNSSEC_UNVERIFIED"
        exit 3
      fi
      a_ad="$(printf '%s' "$cf_a" | jq -r '(.AD // false) | tostring' 2>/dev/null || echo "false")"
      if [[ "$a_ad" != "true" ]]; then
        echo "DNSSEC_FAIL_MISMATCH"
        exit 1
      fi
    fi
    echo "DNSSEC_NOERROR_ACTIVE"
    exit 0
  fi
  if [[ "$a_ad" == "true" ]]; then
    echo "DNSSEC_NOERROR_PENDING"
    exit 0
  fi
  echo "DNSSEC_NOERROR_UNSIGNED"
  exit 0
fi

# Default sweep mode requires valid SOLEUR_FT_EARLIEST and computes elapsed seconds.
ELAPSED_S=0
if [[ "$MODE" == "sweep" ]]; then
  if [[ -z "${SOLEUR_FT_EARLIEST:-}" ]]; then
    echo "CANNOT ESTABLISH: SOLEUR_FT_EARLIEST is not set"
    exit 3
  fi
  EARLIEST_EPOCH=""
  EARLIEST_EPOCH="$(python3 -I - "$SOLEUR_FT_EARLIEST" <<'PY' 2>/dev/null
import datetime, sys
s = sys.argv[1].strip()
if not s.endswith("Z"):
    sys.exit(1)
try:
    dt = datetime.datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
except ValueError:
    sys.exit(1)
print(int(dt.timestamp()))
PY
  )"
  if [[ ! "$EARLIEST_EPOCH" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: invalid SOLEUR_FT_EARLIEST='$SOLEUR_FT_EARLIEST'"
    exit 3
  fi
  NOW_EPOCH="${DNSSEC_12982_NOW_EPOCH:-$(date -u +%s)}"
  if [[ ! "$NOW_EPOCH" =~ ^[0-9]+$ ]]; then
    echo "CANNOT ESTABLISH: invalid DNSSEC_12982_NOW_EPOCH='$NOW_EPOCH'"
    exit 3
  fi
  ELAPSED_S=$((NOW_EPOCH - EARLIEST_EPOCH))
fi

# 1. Fetch RDAP and DS from both resolvers.
rdap_json=""
cf_ds_json=""
gg_ds_json=""
if ! rdap_json="$(_fetch_json "$RDAP_URL" "Accept: application/rdap+json, application/json")"; then
  echo "CANNOT ESTABLISH: .ai RDAP fetch failed or returned malformed JSON"
  exit 3
fi
if ! cf_ds_json="$(_doh_query cf soleur.ai DS)" || ! gg_ds_json="$(_doh_query gg soleur.ai DS)"; then
  echo "CANNOT ESTABLISH: DS DoH query failed on Cloudflare or Google"
  exit 3
fi

rdap_parsed="$(_parse_rdap_ds "$rdap_json")"
if [[ "$rdap_parsed" == "BAD" || -z "$rdap_parsed" ]]; then
  echo "CANNOT ESTABLISH: RDAP secureDNS payload malformed"
  exit 3
fi
rdap_signed="$(printf '%s\n' "$rdap_parsed" | head -n 1)"
rdap_ds="$(printf '%s\n' "$rdap_parsed" | tail -n +2)"

cf_ds_meta=""
gg_ds_meta=""
if ! cf_ds_meta="$(printf '%s' "$cf_ds_json" | jq -er '[(.Status | tostring), ((.AD // false) | tostring), ((.CD // false) | tostring)] | @tsv' 2>/dev/null)" \
   || ! gg_ds_meta="$(printf '%s' "$gg_ds_json" | jq -er '[(.Status | tostring), ((.AD // false) | tostring), ((.CD // false) | tostring)] | @tsv' 2>/dev/null)"; then
  echo "CANNOT ESTABLISH: DS DoH metadata malformed"
  exit 3
fi
IFS=$'\t' read -r cf_ds_status cf_ds_ad cf_ds_cd <<< "$cf_ds_meta"
IFS=$'\t' read -r gg_ds_status gg_ds_ad gg_ds_cd <<< "$gg_ds_meta"

if [[ "$cf_ds_status" != "0" || "$cf_ds_cd" == "true" ]]; then
  echo "FAIL: Cloudflare DoH DS query returned Status=${cf_ds_status} CD=${cf_ds_cd}"
  exit 1
fi
if [[ "$gg_ds_status" != "0" || "$gg_ds_cd" == "true" ]]; then
  echo "FAIL: Google DoH DS query returned Status=${gg_ds_status} CD=${gg_ds_cd}"
  exit 1
fi

cf_ds="$(_parse_doh_ds "$cf_ds_json")"
gg_ds="$(_parse_doh_ds "$gg_ds_json")"
if [[ "$cf_ds" == "BAD" || "$gg_ds" == "BAD" ]]; then
  echo "CANNOT ESTABLISH: DS RRset parsing failed"
  exit 3
fi

# 2. Query all 12 CPO C3 surfaces across BOTH resolvers.
# Format: "<qname>:<qtype>:<rrtype_num>:<require_ad>"
C3_SURFACES=(
  "soleur.ai:A:1:1"
  "www.soleur.ai:A:1:1"
  "app.soleur.ai:A:1:1"
  "api.soleur.ai:CNAME:5:1"
  "api.soleur.ai:A:1:0"
  "soleur.ai:MX:15:1"
  "soleur.ai:TXT:16:1"
  "send.soleur.ai:MX:15:1"
  "send.soleur.ai:TXT:16:1"
  "inbound.soleur.ai:MX:15:1"
  "_dmarc.soleur.ai:TXT:16:1"
  "mail.soleur.ai:NS:2:0"
)

all_inzone_ad_true=1
cf_apex_ad="false"
gg_apex_ad="false"

for entry in "${C3_SURFACES[@]}"; do
  IFS=':' read -r qname qtype rrnum req_ad <<< "$entry"
  for resolver in cf gg; do
    resp=""
    if ! resp="$(_doh_query "$resolver" "$qname" "$qtype")"; then
      echo "CANNOT ESTABLISH: DoH query failed (${resolver} ${qname} ${qtype})"
      exit 3
    fi
    meta=""
    if ! meta="$(printf '%s' "$resp" | jq -er --argjson t "$rrnum" '[(.Status | tostring), ((.AD // false) | tostring), ((.CD // false) | tostring), ([(.Answer // [])[] | select(.type == $t)] | length | tostring)] | @tsv' 2>/dev/null)"; then
      echo "CANNOT ESTABLISH: malformed DoH JSON (${resolver} ${qname} ${qtype})"
      exit 3
    fi
    IFS=$'\t' read -r st ad cd cnt <<< "$meta"
    if [[ "$st" != "0" || "$cd" == "true" || "$cnt" -lt 1 ]]; then
      echo "FAIL: ${resolver} ${qname} ${qtype} unhealthy (Status=${st} CD=${cd} typed_answers=${cnt})"
      exit 1
    fi
    # Anycast-skew 1x retry if resolver already sees DS on soleur.ai while apex A reports AD=false.
    if [[ "$qname" == "soleur.ai" && "$qtype" == "A" && "$ad" != "true" ]]; then
      has_ds=0
      [[ "$resolver" == "cf" && -n "$cf_ds" ]] && has_ds=1
      [[ "$resolver" == "gg" && -n "$gg_ds" ]] && has_ds=1
      if [[ "$has_ds" -eq 1 ]]; then
        if [[ "$RETRY_SLEEP" -gt 0 ]]; then sleep "$RETRY_SLEEP"; fi
        if ! resp="$(_doh_query "$resolver" "$qname" "$qtype")"; then
          echo "CANNOT ESTABLISH: DoH retry failed (${resolver} soleur.ai A)"
          exit 3
        fi
        if ! meta="$(printf '%s' "$resp" | jq -er --argjson t "$rrnum" '[(.Status | tostring), ((.AD // false) | tostring), ((.CD // false) | tostring), ([(.Answer // [])[] | select(.type == $t)] | length | tostring)] | @tsv' 2>/dev/null)"; then
          echo "CANNOT ESTABLISH: malformed DoH retry JSON (${resolver} soleur.ai A)"
          exit 3
        fi
        IFS=$'\t' read -r st ad cd cnt <<< "$meta"
        if [[ "$st" != "0" || "$cd" == "true" || "$cnt" -lt 1 ]]; then
          echo "FAIL: ${resolver} soleur.ai A unhealthy on retry (Status=${st} CD=${cd} typed_answers=${cnt})"
          exit 1
        fi
      fi
    fi
    if [[ "$qname" == "soleur.ai" && "$qtype" == "A" ]]; then
      [[ "$resolver" == "cf" ]] && cf_apex_ad="$ad"
      [[ "$resolver" == "gg" ]] && gg_apex_ad="$ad"
    fi
    if [[ "$req_ad" == "1" && "$ad" != "true" ]]; then
      all_inzone_ad_true=0
    fi
  done
done

# 3. Structural DS consistency checks (immediate FAIL in all modes).
if [[ "$rdap_signed" == "true" && -z "$rdap_ds" ]]; then
  echo "FAIL: .ai RDAP reports delegationSigned=true with empty dsData"
  exit 1
fi
if [[ "$rdap_signed" == "false" && -n "$rdap_ds" ]]; then
  echo "FAIL: .ai RDAP reports delegationSigned=false with non-empty dsData"
  exit 1
fi
# Any non-empty DS sets present must agree pairwise.
if [[ -n "$cf_ds" && -n "$gg_ds" && "$cf_ds" != "$gg_ds" ]]; then
  echo "FAIL: DS RRset disagreement between Cloudflare DoH and Google DoH"
  exit 1
fi
if [[ -n "$cf_ds" && -n "$rdap_ds" && "$cf_ds" != "$rdap_ds" ]]; then
  echo "FAIL: DS RRset disagreement between Cloudflare DoH and .ai RDAP"
  exit 1
fi
if [[ -n "$gg_ds" && -n "$rdap_ds" && "$gg_ds" != "$rdap_ds" ]]; then
  echo "FAIL: DS RRset disagreement between Google DoH and .ai RDAP"
  exit 1
fi
# A resolver seeing DS must authenticate soleur.ai A (AD=true already retried once above).
if [[ -n "$cf_ds" && "$cf_apex_ad" != "true" ]]; then
  echo "FAIL: Cloudflare DoH sees DS on soleur.ai but returned AD=false after retry"
  exit 1
fi
if [[ -n "$gg_ds" && "$gg_apex_ad" != "true" ]]; then
  echo "FAIL: Google DoH sees DS on soleur.ai but returned AD=false after retry"
  exit 1
fi

# 4. Mode-specific verdicts.
if [[ "$MODE" == "clean-slate" ]]; then
  if [[ "$rdap_signed" != "false" || -n "$rdap_ds" || -n "$cf_ds" || -n "$gg_ds" ]]; then
    echo "FAIL: clean-slate pre-flight refused — stale DS or delegationSigned=${rdap_signed} present on soleur.ai"
    exit 1
  fi
  echo "PASS: clean-slate verified (delegationSigned=false, zero DS on CF/Google DoH, all 12 C3 queries NOERROR)"
  exit 0
fi

if [[ "$MODE" == "stage1" ]]; then
  echo "PASS: Stage-1 verified (all 12 C3 queries NOERROR across CF+Google DoH, zero DS mismatch, rdap_signed=${rdap_signed})"
  exit 0
fi

# Default sweep verdict:
if [[ "$rdap_signed" == "true" \
   && -n "$rdap_ds" \
   && "$cf_ds" == "$rdap_ds" \
   && "$gg_ds" == "$rdap_ds" \
   && "$cf_ds_ad" == "true" \
   && "$gg_ds_ad" == "true" \
   && "$all_inzone_ad_true" -eq 1 ]]; then
  ds_count="$(printf '%s\n' "$rdap_ds" | wc -l | tr -d ' ')"
  echo "PASS: soleur.ai DNSSEC active and verified (DS count=${ds_count} agreed across CF DoH, Google DoH, .ai RDAP; AD=true across DS + all 10 in-zone C3 surfaces; api A & mail NS NOERROR)"
  exit 0
fi

if [[ "$ELAPSED_S" -ge "$STALL_THRESHOLD_S" ]]; then
  echo "ACTION REQUIRED: soleur.ai DNSSEC DS propagation stalled >= 72h (elapsed=${ELAPSED_S}s, rdap_signed=${rdap_signed}, cf_ds_present=$([[ -n "$cf_ds" ]] && echo yes || echo no), gg_ds_present=$([[ -n "$gg_ds" ]] && echo yes || echo no), all_inzone_ad=${all_inzone_ad_true})"
  exit 5
fi

echo "NOT YET: soleur.ai DNSSEC propagation pending (elapsed=${ELAPSED_S}s < ${STALL_THRESHOLD_S}s, rdap_signed=${rdap_signed}, cf_ds_present=$([[ -n "$cf_ds" ]] && echo yes || echo no), gg_ds_present=$([[ -n "$gg_ds" ]] && echo yes || echo no), all_inzone_ad=${all_inzone_ad_true})"
exit 2
