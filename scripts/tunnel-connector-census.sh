#!/usr/bin/env bash
# tunnel-connector-census.sh — pure classifier for the Cloudflare Tunnel connector census
# (#6425). SOURCED by .github/workflows/scheduled-inngest-health.yml and by
# scripts/tunnel-connector-census.test.sh. No network, no side effects: given the
# /cfd_tunnel/<id>/connections response body it echoes exactly one verdict token.
#
# WHY THIS EXISTS (the detector gap #6425 closed):
# Cloudflare binds ingress to a TUNNEL and then selects a connector per edge colo. With two
# connectors registered, `localhost:` ingress means "whichever replica answered" — not "this
# host" (ADR-114 I1/I2). On 2026-07-15 that produced 16h of false `inngest_down` P1s: a US
# runner read functions=61 healthy while EU probes read inactive 10/10 identical. Both were
# telling the truth about DIFFERENT hosts.
#
# A response-poll cannot detect this. Connector selection is colo-STICKY, so 10/10 identical
# reads from one vantage prove nothing at all. The connector census is the only
# VANTAGE-INDEPENDENT instrument: it asks Cloudflare's control plane how many connectors are
# registered, and the answer does not depend on who is asking or from where. This is the check
# that would have caught the bug on day one — and every day after.
#
# THE COUNTING TRAP (verified live 2026-07-15 — pin the jq):
# Three different countable things exist in this API, and two of them make a CORRECT fix look
# broken. On the real 2-connector tunnel they returned:
#   - the tunnel object's `connections` int ......... 8   (total QUIC conns, not connectors)
#   - each entry's `conns` array length ............. 4   (per-connector QUIC conns)
#   - entries with >=1 live conn ................... 2   <-- THE INVARIANT
# So the census counts ENTRIES-WITH-LIVE-CONNS. Anything else silently measures QUIC fan-out.
#
# WHY AN API FAILURE IS NOT "ZERO CONNECTORS" (the #6374 lesson, applied):
# A naive `connectors != 1 -> alert` fires on every API failure: an expired token, a 5xx, or a
# network blip yields no `.result` array, jq reports length 0, and `0 != 1` files a FALSE
# action-required P1 — every 15 minutes, against a perfectly healthy tunnel. That is precisely
# the relocated-false-positive class the sibling inngest-liveness-classify.sh was written to
# fix (its `probe_unavailable` mode). So an unreadable census is `census_unavailable` (soft,
# no page), never a connector verdict. Only a body we RECOGNISE as a well-formed census
# declares a connector state.
#
# Verdicts (classify_connector_census <code> <body> [expected=1]; #12867 C-a, F7: expected is the committed
# holders count, apps/web-platform/infra/tunnel-connector-holders.lock, read by connector_holders_expected):
#   ok                  live == expected (expected 1: the ADR-114 I1 invariant holds)
#   multi_connector     live > expected — a connector no committed holder accounts for (the #6425 regression)
#   under_expected      0 < live < expected — a committed holder's connector is not live (PAGES). Expected only
#                       between the merge that adds a holder and that holder's activation replace.
#   expected_invalid    the expected argument is given but is not a positive integer — the guard refuses to read ok
#   zero_connectors     a well-formed census reporting 0 — the tunnel serves nothing; every
#                       tunnel-routed surface (deploy./ssh./registry.) is dark. Distinct from
#                       census_unavailable: here Cloudflare answered and said "none".
#   census_unavailable  unreadable/failed census — soft, NEVER a page (see above)
#
# Version-floor verdicts (classify_conn_versions — eMudhra advisory, 2026-10-20):
#   versions_ok           every live conn's client_version is >= the floor
#   below_floor           >=1 live conn below the floor — PAGE-WORTHY (a conn on a
#                         compromised-trust-store build can be MITM'd mid-management-plane)
#   version_unreadable    a live conn whose client_version is absent/malformed, or a body the
#                         floor cannot be evaluated against — soft breadcrumb, NEVER a page
#                         (mirrors census_unavailable's posture)
#   version_floor_invalid the floor constant itself does not parse — the detector refuses to
#                         silently pass on a broken guard
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
fi

# The Cloudflare account the `soleur-web-platform` tunnel lives on since ADR-329's tunnel phase ran
# (#12937; the #12931 migration moved it, PR #12958): the zone-owning Soleur account. It is a literal and not
# Doppler's CF_ACCOUNT_ID because that value was set on its own schedule during the migration (#12931). The
# scheduled census step reads it after sourcing this file, and
# apps/web-platform/infra/tunnel-origin-relative-ingress.test.sh (AC5) asserts it equals the Soleur account
# literal `readonly CF_VERIFY_ACCOUNT=` in scripts/check-cloudflare-token-drift.sh. Not a secret.
# shellcheck disable=SC2034  # read by the sourcing workflow step, not here
CF_TUNNEL_ACCOUNT_ID="66d4f93f7397f196544e9fe84c3557c2"

# Advisory floor: cloudflared < 2026.10.2 trusts the compromised eMudhra (emSign)
# intermediates. Comparisons MUST be field-wise numeric — lexical order lies
# ("2026.9.0" > "2026.10.2" as strings). A malformed constant must fail LOUD
# (version_floor_invalid), never read as a clean bill.
CLOUDFLARED_VERSION_FLOOR="2026.10.2"

# classify_connector_census <http_code> <body> [expected] -> echoes "<verdict> <count>"
# count is the connector count for well-formed censuses, or -1 when it is unknown (so a
# consumer can never mistake "unknown" for a real zero). With no third argument expected is 1 and the
# output is byte-identical to the two-argument classifier (verify-tunnel-ingress-origin.sh passes none).
classify_connector_census() {
  local code="$1" body="$2" expected=1
  if (( $# >= 3 )); then
    expected="$3"
    if ! [[ "$expected" =~ ^[1-9][0-9]{0,3}$ ]]; then
      echo "expected_invalid -1"
      return 0
    fi
  fi
  # Any non-200 is unreadable by definition — do not attempt to parse an error envelope.
  if [[ "$code" != "200" ]]; then
    echo "census_unavailable -1"
    return 0
  fi
  # Cloudflare reports its own failures in-band with HTTP 200 + success:false.
  local success
  success=$(printf '%s' "$body" | jq -r '.success // false' 2>/dev/null || echo false)
  if [[ "$success" != "true" ]]; then
    echo "census_unavailable -1"
    return 0
  fi
  # `.result` must be an ARRAY. A null/absent/object result is malformed, NOT zero connectors.
  local is_array
  is_array=$(printf '%s' "$body" | jq -r '(.result | type) == "array"' 2>/dev/null || echo false)
  if [[ "$is_array" != "true" ]]; then
    echo "census_unavailable -1"
    return 0
  fi
  # THE pinned invariant. Count entries holding >=1 live conn — never `.conns|length` (QUIC
  # conns per connector) and never the tunnel object's `connections` int.
  local n
  n=$(printf '%s' "$body" | jq -r '[.result[] | select((.conns | length) > 0)] | length' 2>/dev/null || echo "")
  if ! [[ "$n" =~ ^[0-9]+$ ]]; then
    echo "census_unavailable -1"
    return 0
  fi
  if (( n == 0 )); then
    echo "zero_connectors $n"
  elif (( n == expected )); then
    echo "ok $n"
  elif (( n < expected )); then
    echo "under_expected $n"
  else
    echo "multi_connector $n"
  fi
}

# census_live_client_ids <body> -> the unique conns[].client_id of every entry with >= 1 live conn, sorted
# (LC_ALL=C), one per line (#12867 C-a, F8). client_id is the connector key the bastion's sent id
# (Sentry stage tunnel_connector, connector_id=<id>) matches. An unreadable body (not success:true with a
# .result array), or a live conn whose client_id is not a lowercase UUID, prints NOTHING and returns 1: an
# identity the guard cannot read is never a partial list. An empty census prints nothing and returns 0.
census_live_client_ids() {
  local out
  # -n + input: an EMPTY body is an error (No more inputs), never an empty census.
  out=$(printf '%s' "$1" | jq -rn 'input |
    if (.success != true) or ((.result | type) != "array") then error("not a census body") else
      [ .result[] | select((.conns | length) > 0) | .conns[] | .client_id ]
      | if all(.[]; type == "string" and test("\\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\z"))
        then unique | .[] else error("client_id unreadable") end
    end' 2>/dev/null) || return 1
  [[ -z "$out" ]] || printf '%s\n' "$out" | LC_ALL=C sort -u
}

# connector_holders_expected <lock-file> -> n, from the lock's one data line `tunnel_connector_holders <n>`
# (comments and blank lines aside, it is the ONLY line). Anything else prints a reason on stderr and returns 1:
# the census step then pages expected_invalid rather than counting against a guess.
connector_holders_expected() {
  local f="${1:-}" data
  if [[ -z "$f" || ! -r "$f" ]]; then echo "connector_holders_expected: lock '${f}' is absent or unreadable" >&2; return 1; fi
  data=$(grep -vE '^[[:space:]]*(#|$)' "$f") || data=""
  if ! [[ "$data" =~ ^tunnel_connector_holders\ ([1-9][0-9]{0,3})$ ]]; then
    echo "connector_holders_expected: '${f}' holds no single 'tunnel_connector_holders <n>' line (n >= 1)" >&2
    return 1
  fi
  echo "${BASH_REMATCH[1]}"
}

# classify_conn_versions <body> -> echoes "<verdict> <below_n> <unreadable_n>"
# A SECOND classifier over the SAME /connections body: the count check proves a connector is
# live; this proves the live conns are not running a below-advisory-floor cloudflared. The
# check is PER-CONN, not per-connector — a connector can hold conns at different
# client_versions (a second member registered after a compliant first).
#
# Precedence: a body the floor cannot be evaluated against is version_unreadable (soft, never
# a page — a token blip must not read as a vulnerable connector); a real below-floor conn is
# below_floor (page). below_floor outranks version_unreadable when both occur.
classify_conn_versions() {
  local body="$1"
  # Floor must parse as N.N.N — a dropped/corrupted constant must refuse to pass, not quietly
  # classify everything as compliant.
  if ! [[ "$CLOUDFLARED_VERSION_FLOOR" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "version_floor_invalid -1 -1"
    return 0
  fi
  # jq array comparison IS the field-wise numeric compare: [2026,9,0] < [2026,10,2] is true
  # element-wise, where the lexical "2026.9.0" > "2026.10.2" would lie. client_version must be
  # a 3-field numeric string — anything else (absent, null, non-string, wrong arity) is
  # unreadable rather than assumed compliant.
  local counts
  counts=$(printf '%s' "$body" | jq -r --arg floor "$CLOUDFLARED_VERSION_FLOOR" '
    def F: ($floor | split(".") | map(tonumber));
    if (.result | type) != "array" then error("not a census body") else
      [ .result[].conns[]?
        | ( .client_version
            | if (type == "string" and test("^[0-9]+\\.[0-9]+\\.[0-9]+$"))
              then (if (split(".") | map(tonumber)) < F then "below" else "ok" end)
              else "unreadable" end )
      ]
      | {below: ([.[] | select(. == "below")] | length),
         unreadable: ([.[] | select(. == "unreadable")] | length)}
      | "\(.below) \(.unreadable)"
    end
  ' 2>/dev/null || echo "-1 -1")
  local below unread
  read -r below unread <<<"$counts"
  if [[ "$below" == "-1" ]]; then
    # A body that is not a well-formed census cannot be evaluated — soft, never a page.
    echo "version_unreadable -1 -1"
  elif (( below > 0 )); then
    echo "below_floor $below $unread"
  elif (( unread > 0 )); then
    echo "version_unreadable 0 $unread"
  else
    echo "versions_ok 0 0"
  fi
}

# classify_conn_pqc <http_code> <body> -> echoes "<verdict> <pq_connectors> <non_pq_connectors> <unreadable_connectors>"
# Non-paging classifier (#13770, ADR-343 Wave 1.3): inspects active connectors' `.features`
# arrays for exact string `"postquantum"` (FeaturePostQuantum, cloudflared TUNNEL_POST_QUANTUM=true).
# Anti-vacuity: 0 active connectors returns `pq_unreadable 0 0 0` (never `pq_strict`).
# Precedence: non-200 / success!=true / malformed -> `pq_unreadable -1 -1 -1`;
#             0 active connectors -> `pq_unreadable 0 0 0`;
#             non_pq > 0 -> `pq_not_advertised`;
#             else unread > 0 -> `pq_unreadable`;
#             else (pq > 0) -> `pq_strict`.
classify_conn_pqc() {
  local code="$1" body="$2"
  if [[ "$code" != "200" ]]; then
    echo "pq_unreadable -1 -1 -1"
    return 0
  fi
  local counts
  counts=$(printf '%s' "$body" | jq -r '
    if (.success // false) != true or (.result | type) != "array" then
      error("not a valid census body")
    else
      [ .result[] | select((.conns | type) == "array" and (.conns | length) > 0) ] as $active
      | if ($active | length) == 0 then
          "0 0 0"
        else
          [ $active[]
            | if (.features | type) == "array" then
                if ([.features[] | select(type == "string" and . == "postquantum")] | length) > 0
                then "pq"
                else "miss"
                end
              else
                "unread"
              end
          ]
          | "\(([.[] | select(. == "pq")] | length)) \(([.[] | select(. == "miss")] | length)) \(([.[] | select(. == "unread")] | length))"
        end
    end
  ' 2>/dev/null || echo "-1 -1 -1")
  local pq miss unread
  read -r pq miss unread <<<"$counts"
  if [[ "$pq" == "-1" || ! "$pq" =~ ^[0-9]+$ || ! "$miss" =~ ^[0-9]+$ || ! "$unread" =~ ^[0-9]+$ ]]; then
    echo "pq_unreadable -1 -1 -1"
  elif (( pq + miss + unread == 0 )); then
    echo "pq_unreadable 0 0 0"
  elif (( miss > 0 )); then
    echo "pq_not_advertised $pq $miss $unread"
  elif (( unread > 0 )); then
    echo "pq_unreadable $pq $miss $unread"
  else
    echo "pq_strict $pq 0 0"
  fi
}

# describe_conn_versions <body> -> "conn=<8-char> colo=<c> client_version=<v>" per live conn,
# for the below_floor alert body. Sanitised to the same [A-Za-z0-9._-] alphabet as
# describe_connectors (it crosses the same GITHUB_OUTPUT heredoc + markdown boundaries).
describe_conn_versions() {
  printf '%s' "$1" | jq -r '
    def clean: tostring | gsub("[^A-Za-z0-9._-]"; "");
    (.result // [])[]
    | .conns[]?
    | "conn=\((.id // "?")[0:8] | clean) colo=\(.colo_name // "?" | clean) client_version=\(.client_version // "ABSENT" | clean)"
  ' 2>/dev/null || true
}

# describe_connectors <body> -> "id=<8-char> conns=<n> colos=a,b,c client_id=<uuid>" per connector, for the alert
# body. client_id is the full connector key (#12867 C-a): the reader compares it with the bastion's sent id
# (Sentry stage tunnel_connector, detail connector_id=<id>); the connector that is not the bastion's is web-2's.
# Colo geography is how a connector is attributed to a host: origin_ip is null on BOTH entries
# (verified live), so identity is NOT assertable from this endpoint — and cannot be: web-1
# AND web-2 both sit in hel1 today, so an `ams*`/`hel*` colo names the DC, not the host (the
# granted connector is web-2 — server.tf web_tunnel_connector). Best-effort: never fails the
# census.
#
# The output is SANITISED to [A-Za-z0-9=,._ -] because it crosses two injection boundaries: a
# GITHUB_OUTPUT heredoc (a line equal to the delimiter would break out and let the rest of the
# field forge arbitrary step outputs) and a markdown issue body. The values are Cloudflare's,
# not a user's, so this is defense-in-depth rather than a known vector — but the cost of the
# tr is zero and the failure mode is silent forgery of an operator-facing alert.
describe_connectors() {
  # Sanitise PER FIELD inside jq, not with a trailing `tr`: the output is intentionally one
  # line per connector, so a trailing filter has to keep "\n" and therefore cannot strip an
  # INJECTED newline — a colo_name of "x\nCENSUS_EOF\nverdict=ok" would still break out. Doing
  # it per field means the only newlines in the output are jq's own record separators.
  printf '%s' "$1" | jq -r '
    def clean: tostring | gsub("[^A-Za-z0-9._-]"; "");
    (.result // [])[]
    | select((.conns | length) > 0)
    | "id=\(.id[0:8] | clean) conns=\(.conns | length) colos=\([.conns[].colo_name | clean] | join(",")) client_id=\([.conns[].client_id // "ABSENT" | clean] | unique | join(","))"
  ' 2>/dev/null || true
}

# classify_connector_census_strict <http_code> <body> <expected> [required_holder_ids_csv]
# Fail-closed gate helper for web-1 management failover (Ref #14081). Reuses the pinned
# classifiers above without creating a parallel collector or altering existing scheduled-census
# behavior. Every unreadable, degraded, under-expected, sole-connector (< 2), below-floor,
# non-PQ, unreadable-client-id, or stale/missing-holder condition prints
#   HOLD reason=<token> live=<n> expected=<exp> detail=<sanitized>
# and returns 1 (never healthy). Only when all checks pass does it print
#   PASS live=<n> expected=<exp> version=versions_ok pq=pq_strict client_ids=<sorted_csv>
# and return 0.
classify_connector_census_strict() {
  local code="${1:-}" body="${2:-}" expected="${3:-}" required_csv="${4:-}"
  local safe_exp
  safe_exp=$(printf '%s' "$expected" | tr -cd 'A-Za-z0-9._-')
  [[ -n "$safe_exp" ]] || safe_exp="unset"

  local count_out verdict live
  count_out=$(classify_connector_census "$code" "$body" "$expected")
  read -r verdict live <<<"$count_out"
  if [[ "$verdict" != "ok" ]]; then
    echo "HOLD reason=${verdict} live=${live} expected=${safe_exp} detail=connector_count"
    return 1
  fi
  if (( live < 2 )); then
    echo "HOLD reason=sole_live_connector live=${live} expected=${expected} detail=min_two_required"
    return 1
  fi

  local ver_out vverdict below unread
  ver_out=$(classify_conn_versions "$body")
  read -r vverdict below unread <<<"$ver_out"
  if [[ "$vverdict" != "versions_ok" ]]; then
    echo "HOLD reason=${vverdict} live=${live} expected=${expected} detail=below_${below}_unread_${unread}"
    return 1
  fi

  local pq_out pqverdict pq miss pqunread
  pq_out=$(classify_conn_pqc "$code" "$body")
  read -r pqverdict pq miss pqunread <<<"$pq_out"
  if [[ "$pqverdict" != "pq_strict" || ! "$pq" =~ ^[0-9]+$ ]] || (( pq != live )); then
    local pq_reason="$pqverdict"
    [[ "$pq_reason" == "pq_strict" ]] && pq_reason="pq_unreadable"
    echo "HOLD reason=${pq_reason} live=${live} expected=${expected} detail=pq_${pq}_miss_${miss}_unread_${pqunread}"
    return 1
  fi

  # Per-connector shape & single-UUID identity check: every active connector must have `.conns`
  # as an array, all its conns must share one valid lowercase UUID client_id, and each active
  # connector must have a distinct client_id (prevents non-array .conns bypass or cross-connector
  # mixed/duplicate client_ids from matching a global unique count).
  local per_conn_ok
  per_conn_ok=$(printf '%s' "$body" | jq -r --argjson want "$live" '
    [ .result[] | select((.conns | length) > 0) ] as $active
    | if ($active | length) != $want then "0"
      elif all($active[];
             (.conns | type) == "array"
             and ([.conns[] | .client_id] | all(.[]; type == "string" and test("\\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\z")))
             and (([.conns[] | .client_id] | unique | length) == 1))
           and ([$active[] | .conns[0].client_id] | unique | length) == $want
      then "1" else "0" end' 2>/dev/null || echo "0")
  if [[ "$per_conn_ok" != "1" ]]; then
    echo "HOLD reason=client_id_unreadable live=${live} expected=${expected} detail=per_connector_identity_failed"
    return 1
  fi

  local cids cid_rc=0
  cids=$(census_live_client_ids "$body") || cid_rc=$?
  if [[ "$cid_rc" -ne 0 || -z "$cids" ]]; then
    echo "HOLD reason=client_id_unreadable live=${live} expected=${expected} detail=extract_failed"
    return 1
  fi
  local cid_count live_csv
  cid_count=$(printf '%s\n' "$cids" | wc -l | tr -d '[:space:]')
  if [[ ! "$cid_count" =~ ^[0-9]+$ ]] || (( cid_count != live )); then
    echo "HOLD reason=client_id_unreadable live=${live} expected=${expected} detail=unique_count_${cid_count}"
    return 1
  fi
  live_csv=$(printf '%s\n' "$cids" | paste -sd, -)

  if [[ -n "$required_csv" ]]; then
    if [[ "$required_csv" == *$'\n'* || "$required_csv" == *, || "$required_csv" == ,* ]]; then
      echo "HOLD reason=holder_ids_invalid live=${live} expected=${expected} detail=malformed_csv"
      return 1
    fi
    local -a raw_req=()
    IFS=, read -r -a raw_req <<<"$required_csv"
    if [[ ${#raw_req[@]} -eq 0 ]]; then
      echo "HOLD reason=holder_ids_invalid live=${live} expected=${expected} detail=empty_entry"
      return 1
    fi
    local item
    for item in "${raw_req[@]}"; do
      if ! [[ "$item" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then
        echo "HOLD reason=holder_ids_invalid live=${live} expected=${expected} detail=malformed_uuid"
        return 1
      fi
    done
    local req_sorted req_uniq_cnt req_csv
    req_sorted=$(printf '%s\n' "${raw_req[@]}" | LC_ALL=C sort -u)
    req_uniq_cnt=$(printf '%s\n' "$req_sorted" | wc -l | tr -d '[:space:]')
    if (( req_uniq_cnt != ${#raw_req[@]} )); then
      echo "HOLD reason=holder_ids_invalid live=${live} expected=${expected} detail=duplicate_required_uuid"
      return 1
    fi
    req_csv=$(printf '%s\n' "$req_sorted" | paste -sd, -)
    if [[ "$req_csv" != "$live_csv" ]]; then
      echo "HOLD reason=stale_or_missing_holder_id live=${live} expected=${expected} detail=holder_set_mismatch"
      return 1
    fi
  fi

  echo "PASS live=${live} expected=${expected} version=versions_ok pq=pq_strict client_ids=${live_csv}"
  return 0
}

# connector_census_strict_from_lock <http_code> <body> <lock_file> [required_holder_ids_csv]
# Reads expected holder count from apps/web-platform/infra/tunnel-connector-holders.lock via
# connector_holders_expected and fails closed to HOLD on any lock read error.
connector_census_strict_from_lock() {
  local code="${1:-}" body="${2:-}" lock_file="${3:-}" required_csv="${4:-}"
  local expected exp_rc=0
  expected=$(connector_holders_expected "$lock_file" 2>/dev/null) || exp_rc=$?
  if [[ "$exp_rc" -ne 0 || -z "$expected" ]]; then
    echo "HOLD reason=expected_invalid live=-1 expected=-1 detail=lock_unreadable"
    return 1
  fi
  classify_connector_census_strict "$code" "$body" "$expected" "$required_csv"
}
