#!/usr/bin/env bash
# keyward custody audit (ADR-341 D1). Read-only.
#
# Whoever can edit the keyward Worker can read every KEK, so before every
# deploy this lists every holder in the Cloudflare account that holds a
# permission group or role classified custody:
#   - account-owned API tokens and their policies;
#   - account members, their roles and their policies (pending invitations
#     included: only rejected/removed members are skipped);
#   - account user groups and their policies (GET /accounts/{id}/iam/user_groups):
#     every group whose policies confer custody is flagged, whoever its members.
#   A member's user API tokens are bounded by that member's permissions, so
#   auditing members covers user tokens only to the extent that a custodian's
#   own user tokens are trusted: they are NOT listed here (residual, README).
#
# Names are classified, never matched against a pattern (#13783; ADR-341
# amendment 2026-12-17). keyward-custody-names.json, beside this script, holds
# two namespaces: permission_groups (token, member and user-group policies) and
# roles (member roles), each split into custody and safe. A name is looked up
# by exact string only. Every name the audit reads, on any holder (disabled,
# allowed and custodian holders and deny policies included) or in Cloudflare's
# two permission-group listings (tokens/permission_groups,
# iam/permission_groups), must be in the file: an unknown name stops the run
# with exit 2 before any holder verdict, so a rename or a new group can never
# read as harmless. A name listing the audit cannot read also exits 2, after a
# partial report of the unknown names it could see. Resource and resource-group
# names are labels, not permissions, and are never classified.
#
# Allowed holders: the token ids in KEYWARD_ALLOW_TOKEN_IDS (the attended
# deploy token, and the short-lived minter during a rotation), and the member
# ids or emails listed one per line in KEYWARD_CUSTODIANS_FILE. Every allowed
# token id must appear in the listing (checked before classification) and carry
# a permission group classified custody (checked after it), which proves the
# names were parsed and classified; otherwise the audit cannot measure.
#
# A permission group or role without a name means the audit cannot measure
# (exit 2), never "nothing to classify". So does a missing list: a token or user
# group without a `policies` array, a policy without a `permission_groups`
# array, or a member without a `roles` array (an empty one is fine; `policies`,
# when present, must be an array).
#
# Cloudflare's iam/permission_groups listing and member policies carry role-style
# names ("Load Balancer", "Administrator Read Only"), so every roles name is also
# classified in permission_groups with the same class (ns_agree_check, a CI check
# in the test, requires each roles name in permission_groups in its own class).
# The listings carry only some of those copies, so a roles name is never
# reported stale in permission_groups.
#
# Env: CF_AUDIT_TOKEN (needs Account API Tokens Read, Account Settings Read and
#      read access to account members and user groups; keyward-admin passes the
#      deploy token, which can edit the Worker, so the request is confined
#      below), CF_ACCOUNT_ID,
#      KEYWARD_ALLOW_TOKEN_IDS, KEYWARD_CUSTODIANS_FILE.
#      KEYWARD_AUDIT_FIXTURE_DIR replaces the API with <dir>/tokens.json,
#      <dir>/members.json, <dir>/user_groups.json, <dir>/token_permission_groups.json
#      and <dir>/iam_permission_groups.json, and <dir>/names.json (when present)
#      replaces the classification file (tests only; refused beside CF_AUDIT_TOKEN).
#
# Exit: 0 no flags; 1 at least one flag; 2 could not measure, an unclassified
#       name included (never read as 0); 78 refused: shell tracing was on with
#       CF_AUDIT_TOKEN set (#7797).
set -euo pipefail
case "$-" in
  *x*)
    if [ -n "${CF_AUDIT_TOKEN:+x}" ]; then
      # || : keeps a failed write (stderr closed or full) from errexiting as 1 before the EXIT trap exists.
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2 || :
      exit 78
    fi
    ;;
esac
# Exit 1 means "flagged holders" and only the flag verdict may give it: flagged is set right
# before that exit, and any other status 1 (a shell-level abort such as an unbound variable,
# or errexit on a failed command) leaves as 2, could not measure. Code that BASH_ENV runs
# before line 1 is outside this guarantee, as is an inherited SHELLOPTS/PS4 (a PS4 expands at
# every traced command); keyward-admin runs the audit with none of them (admin-cli.test.js pins
# its env).
flagged=""
# shellcheck disable=SC2329  # invoked by the EXIT trap
on_exit() { local s=$?; if [[ "$s" -eq 1 && -z "$flagged" ]]; then exit 2; fi; }
trap on_exit EXIT

# Every failure exits 2, never 1: keyward-admin reads 1 as "flagged holders". errexit
# is off inside $(...) and on the left of ||, so every step there ends in || die or
# an explicit return; the EXIT trap above maps any 1 that is not the flag verdict to 2.
die() { printf 'custody-audit: %s\n' "$*" >&2 || :; exit 2; }

# Fixture mode is decided once: the same flag selects the fixture listings and names.json.
FIXTURE="${KEYWARD_AUDIT_FIXTURE_DIR:-}"
if [[ -n "$FIXTURE" && -n "${CF_AUDIT_TOKEN:-}" ]]; then
  die "KEYWARD_AUDIT_FIXTURE_DIR and CF_AUDIT_TOKEN are both set: a fixture run never holds a live credential; unset one"
fi
[[ -n "${CF_ACCOUNT_ID:-}" ]] || die "CF_ACCOUNT_ID is required"
[[ "$CF_ACCOUNT_ID" =~ ^[0-9a-f]{32}$ ]] || die "CF_ACCOUNT_ID is not a 32-hex account id"

# The classification file is checked before the first request. The audit checks only what
# it needs to build the lookups; the canonical form is a CI check, so formatting can never
# block a deploy.
HERE="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)" || die "cannot resolve the directory of this script"
names_file="$HERE/keyward-custody-names.json"
if [[ -n "$FIXTURE" && -f "$FIXTURE/names.json" ]]; then names_file="$FIXTURE/names.json"; fi
[[ -f "$names_file" ]] || die "classification file $names_file is missing"
# jq reads a stream of values as several documents: exactly one is required.
jq -en '[inputs] | length == 1' "$names_file" >/dev/null || die "classification file $names_file: not exactly one JSON value"
# shellcheck disable=SC2016  # jq program, not shell expansions
names="$(jq -ec '
  def arr($ns; $c): .[$ns][$c] as $a
    | if ($a | type) != "array" then error("\($ns).\($c) is not an array")
      elif any($a[]; (type != "string") or (length == 0)) then error("\($ns).\($c) holds an element that is not a non-empty string")
      else $a end;
  def lookup($ns):
    if (.[$ns] | type) != "object" then error("\($ns) is not an object")
    else (arr($ns; "custody") | map({key: ., value: true}) | from_entries) as $c
      | (arr($ns; "safe") | map({key: ., value: true}) | from_entries) as $s
      | [$c | keys[] | select(. as $k | $s | has($k))] as $both
      | if ($both | length) > 0 then error("\($ns): \($both | tojson) in both custody and safe")
        else {custody: $c, safe: $s} end
    end;
  if type != "object" then error("the file is not a JSON object")
  else {pg: lookup("permission_groups"), roles: lookup("roles")} end' "$names_file")" \
  || die "classification file $names_file: invalid (see the jq error above)"
if [[ -z "$FIXTURE" ]]; then
  [[ -n "${CF_AUDIT_TOKEN:-}" ]] || die "CF_AUDIT_TOKEN is required"
fi

custodians=""
if [[ -n "${KEYWARD_CUSTODIANS_FILE:-}" && -f "$KEYWARD_CUSTODIANS_FILE" ]]; then
  custodians="$(cat -- "$KEYWARD_CUSTODIANS_FILE")" || die "cannot read $KEYWARD_CUSTODIANS_FILE"
fi

# Fetch every page of an account collection into one JSON array.
#   fetch_all <api path under /accounts/{id}/> <fixture name>
fetch_all() {
  local what="$1" fixture="$2" out
  if [[ -n "$FIXTURE" ]]; then
    out="$(jq -ec '.result | arrays' "$FIXTURE/$fixture.json")" || die "fixture $fixture.json has no .result array"
    printf '%s\n' "$out"
    return
  fi
  # --disable does not cover these: a CA override could accept a forged
  # api.cloudflare.com certificate and a key log would record the session keys.
  unset CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR SSLKEYLOGFILE
  local page=1 pages=1 got tc count acc='[]' body per_page=50
  while (( page <= pages )); do
    body="$(curl --disable --noproxy '*' --proto '=https' -sS --fail-with-body --max-time 30 \
      -H @<(printf 'Authorization: Bearer %s\n' "$CF_AUDIT_TOKEN") \
      "https://api.cloudflare.com/client/v4/accounts/${CF_ACCOUNT_ID}/${what}?per_page=${per_page}&page=${page}")" \
      || die "GET ${what} page ${page} failed: $(printf '%s' "${body:-}" | jq -c '.errors? // .' 2>/dev/null | head -c 300)"
    jq -e '.success == true and (.result | type == "array")' >/dev/null <<<"$body" || die "GET ${what}: unexpected response"
    acc="$(printf '%s\n%s\n' "$acc" "$body" | jq -ecs '.[0] + .[1].result')" || die "GET ${what}: could not merge page ${page}"
    # No total_pages is one page only when that page is not full; a full page
    # without it may hide more holders. Cloudflare answers an empty collection
    # with total_pages 0 and total_count 0 (measured 2026-12-08): that is one
    # empty page, but only on page 1, with an empty result and a total_count of
    # exactly 0; a 0 beside any holder, or beside a non-zero or absent count,
    # stays unreadable.
    got="$(jq -er --argjson pp "$per_page" --argjson pg "$page" '(.result | length) as $n
      | .result_info.total_count as $tc
      | (.result_info.total_pages // (if $n < $pp then 1 else "missing" end))
      | (if . == 0 and $n == 0 and $pg == 1 and $tc == 0 then 1 else . end)
      | select(type == "number" and . >= 1 and . <= 1000 and . == floor)' <<<"$body")" \
      || die "GET ${what}: unreadable result_info.total_pages on page ${page} (seen: $(jq -c '{total_pages: .result_info.total_pages, total_count: .result_info.total_count, results: (.result | length)}' <<<"$body" 2>/dev/null || echo '?'))"
    # Both counts are page 1's: a later page that disagrees means the listing
    # moved under the walk, and a holder may have crossed a page boundary unseen.
    # An insert or delete that keeps the page count still moves total_count.
    tc="$(jq -r '.result_info.total_count // "none" | tostring' <<<"$body")" || die "GET ${what}: unreadable total_count on page ${page}"
    if (( page == 1 )); then pages="$got"; count="$tc"
    elif (( got != pages )); then die "GET ${what}: total_pages changed from ${pages} to ${got} on page ${page}: the listing moved during the walk; re-run the audit"
    elif [[ "$tc" != "$count" ]]; then die "GET ${what}: total_count changed from ${count} to ${tc} on page ${page}: the listing moved during the walk; re-run the audit"
    fi
    page=$((page + 1))
  done
  # When the API states a count, the walk must have read exactly that many
  # distinct holders: fewer means a page came back short, a repeated id means a
  # holder shifted across a boundary (and another may have shifted out of view).
  if [[ "$count" != none ]]; then
    jq -e --argjson c "$count" 'length == $c and ([.[].id] | unique | length) == length' >/dev/null <<<"$acc" \
      || die "GET ${what}: read $(jq -c '{rows: length, distinct_ids: ([.[].id] | unique | length)}' <<<"$acc") against total_count ${count}: the listing moved or a page came back short; re-run the audit"
  fi
  printf '%s\n' "$acc"
}

# One GET of a listing Cloudflare answers in a single array (tokens/permission_groups
# holds more than 50 entries and takes no page parameters), with the same confined curl.
#   fetch_one <api path under /accounts/{id}/> <fixture name>
# shellcheck disable=SC2329  # invoked through read_listing's fetcher argument
fetch_one() {
  local what="$1" fixture="$2" body="" out
  if [[ -n "$FIXTURE" ]]; then
    out="$(jq -ec '.result | arrays' "$FIXTURE/$fixture.json")" || die "fixture $fixture.json has no .result array"
    printf '%s\n' "$out"
    return
  fi
  # As in fetch_all: a CA override or a key log would expose the session.
  unset CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR SSLKEYLOGFILE
  body="$(curl --disable --noproxy '*' --proto '=https' -sS --fail-with-body --max-time 30 \
    -H @<(printf 'Authorization: Bearer %s\n' "$CF_AUDIT_TOKEN") \
    "https://api.cloudflare.com/client/v4/accounts/${CF_ACCOUNT_ID}/${what}")" \
    || die "GET ${what} failed: $(printf '%s' "${body:-}" | jq -c '.errors? // .' 2>/dev/null | head -c 300)"
  # jq's own error (a body that is not JSON) stays on stderr, as in fetch_all.
  jq -e '.success == true and (.result | type == "array")' >/dev/null <<<"$body" || die "GET ${what}: unexpected response"
  # A result_info, when present, must describe this one answer as the whole listing.
  jq -e '(.result | length) as $n | (.result_info // {}) as $ri
    | ($ri | type) == "object"
      and (($ri | has("total_pages") | not) or $ri.total_pages == 1)
      and (($ri | has("page") | not) or $ri.page == 1)
      and (($ri | has("total_count") | not) or $ri.total_count == $n)
      and (($ri | has("count") | not) or $ri.count == $n)' >/dev/null <<<"$body" \
    || die "GET ${what}: result_info says this answer is not the whole listing (seen: $(jq -c '{result_info, results: (.result | length)}' <<<"$body" 2>/dev/null | head -c 300))"
  out="$(jq -ec '.result' <<<"$body")" || die "GET ${what}: could not read the result"
  printf '%s\n' "$out"
}

# read_listing <endpoint> <fixture name> <fetcher>: a permission-group name listing. It must
# hold at least one item and every item must be an object with a non-empty string name. On
# any failure it prints why and returns 1: the run goes on to a partial report.
read_listing() {
  local out
  out="$("$3" "$1" "$2")" || return 1
  # shellcheck disable=SC2016  # jq program, not shell expansions
  jq --arg ep "$1" 'if length == 0 then error("listing \($ep) is empty") else .[] end
    | if type != "object" then error("listing \($ep) item \(tojson) is not an object")
      elif (.name | type) != "string" or (.name | length) == 0 then error("listing \($ep) item \(.id | tojson) has no name")
      else empty end' >/dev/null <<<"$out" \
    || { printf 'custody-audit: listing %s unreadable (see the jq error above)\n' "$1" >&2; return 1; }
  printf '%s\n' "$out"
}

# Holder listings exit 2 at once on any failure.
tokens="$(fetch_all tokens tokens)"
members="$(fetch_all members members)"
groups="$(fetch_all iam/user_groups user_groups)"
n_members="$(jq -e 'length' <<<"$members")" || die "members: not a list"
(( n_members > 0 )) || die "members list is empty: an account always has at least one member (wrong account or token?)"

# Name listings: a failure is recorded and reported with every unknown name the run could see.
failed=()
tpg="$(read_listing tokens/permission_groups token_permission_groups fetch_one)" || { failed+=(tokens/permission_groups); tpg='[]'; }
ipg="$(read_listing iam/permission_groups iam_permission_groups fetch_all)" || { failed+=(iam/permission_groups); ipg='[]'; }
# shellcheck disable=SC2016  # jq program, not shell expansions
# The ${a[@]+...} form keeps an empty array from reading as unbound under set -u (bash < 4.4).
failed_json="$(jq -nc '$ARGS.positional' --args ${failed[@]+"${failed[@]}"})" || die "could not record the listing failures"

# Every decision is made in jq and only finished lines come out, so no field
# (empty, or carrying a tab) can shift a column. jq errors exit 2. The pass is
# ordered: structure (names present, lists are lists, every allowed token id
# listed), then classification, and only with no unknown name and no failed
# listing the custody-dependent checks and the flags. It emits one verdict:
# unknown, flag or clean.
# shellcheck disable=SC2016  # jq program, not shell expansions
report="$(printf '%s\n%s\n%s\n%s\n%s\n%s\n' "$tokens" "$members" "$groups" "$tpg" "$ipg" "$names" | jq -ecs \
  --arg allow "${KEYWARD_ALLOW_TOKEN_IDS:-}" --arg cust "$custodians" --argjson failed "$failed_json" '
  def low: tostring | ascii_downcase;
  def named($where): if (.name | type) == "string" and (.name | length) > 0 then .name
    else error("could not measure: a permission group or role without a name (\($where))") end;
  # A list the audit reads must be there: absent or renamed is "cannot measure".
  def list($k; $where): if (.[$k] | type) == "array" then .[$k]
    else error("could not measure: \($where) has no \($k) array") end;
  # Every permission-group name a policy list carries, deny policies included. A policy is
  # deny only when every field present among effect and access says deny: none, or a
  # conflicting pair, reads as allow (which can only flag more).
  def pgs($where): [ list("policies"; $where)[]
    | ([.effect, .access | select(. != null) | low]) as $f
    | (($f | length) > 0 and all($f[]; . == "deny")) as $deny
    | list("permission_groups"; "a policy of \($where)")[] | {name: named($where), deny: $deny} ];
  .[0] as $tokens | .[1] as $members | .[2] as $groups | .[3] as $tpg | .[4] as $ipg | .[5] as $N
  | ($allow | split(" ") | map(select(length > 0))) as $allowed
  | ($cust | split("\n") | map(gsub("\\s"; "") | ascii_downcase) | map(select(length > 0 and (startswith("#") | not)))) as $C
  | [ $tokens[] | ((.id // "") | tostring) as $id
      | {kind: "token", id: $id, name: ((.name // "") | tostring), st: ((.status // "") | low),
         allowed: ($id != "" and any($allowed[]; . == $id)), pg: pgs("token \($id)"), roles: []} ] as $T
  | [ $members[] | ((.id // "") | tostring) as $id | ((.user.email // .email // "") | tostring) as $em
      | select(((.status // "") | low) as $s | $s != "rejected" and $s != "removed")
      | {kind: "member", id: $id, em: $em,
         allowed: (($id != "" and any($C[]; . == ($id | ascii_downcase))) or ($em != "" and any($C[]; . == ($em | ascii_downcase)))),
         # A member without a roles array cannot be measured, even beside policies.
         roles: [ list("roles"; "member \($id)")[] | named("member \($id) role") ],
         pg: (if has("policies") then pgs("member \($id)") else [] end)} ] as $M
  | [ $groups[] | ((.id // "") | tostring) as $id
      | {kind: "group", id: $id, name: ((.name // "") | tostring), allowed: false, pg: pgs("user group \($id)"), roles: []} ] as $G
  | (reduce $allowed[] as $a (0; if any($T[]; .id == $a) then .
      else error("could not measure: allowed token \($a) is not in the token list") end)) as $_
  # Classification: the exact name, looked up with has() in its own namespace only.
  | $N.pg.custody as $pgC | $N.pg.safe as $pgS | $N.roles.custody as $rlC | $N.roles.safe as $rlS
  | def src: "\(.kind):\(.id | tojson)\(if .allowed then " (allowed)" else "" end)";
    def known: .name as $n | if .ns == "roles" then ($rlC | has($n)) or ($rlS | has($n)) else ($pgC | has($n)) or ($pgS | has($n)) end;
    def grants: [ .pg[] | select(.deny | not) | .name | select(. as $n | $pgC | has($n)) ] | unique;
  [ ($tpg[] | {ns: "permission_groups", name: named("listing tokens/permission_groups"), src: "listing:tokens/permission_groups"}),
    ($ipg[] | {ns: "permission_groups", name: named("listing iam/permission_groups"), src: "listing:iam/permission_groups"}),
    (($T + $M + $G)[] | src as $s
      | (.pg[] | {ns: "permission_groups", name: .name, src: $s}), (.roles[] | {ns: "roles", name: ., src: $s})) ] as $seen
  | [ $seen[] | select(known | not) ] | group_by([.ns, .name])
  | map({ns: .[0].ns, name: .[0].name, srcs: (map(.src) | unique)}) as $U
  | if ($U | length) > 0 or ($failed | length) > 0 then
      {verdict: "unknown", failed: $failed,
       unknown: [ $U[] | "custody-audit: unclassified \(.ns) name \(.name | tojson) (seen in: \(.srcs | join(", ")))\(if any(.name | explode[]; . < 32 or . > 126) then " (non-ASCII)" else "" end)" ]}
    else
      (reduce $allowed[] as $a (0; if any($T[]; .id == $a and (grants | length) > 0) then .
        else error("could not measure: allowed token \($a) carries no permission group classified custody (misclassified in keyward-custody-names.json, or names not parsed)") end)) as $_
      | [ $T[] | select(.st != "disabled" and .st != "expired")
          | grants as $g
          # Ids, emails and names are rendered with tojson: a newline in one cannot forge a line.
          | if .allowed then "ok   token \(.id | tojson) (\(.name | tojson)): allowed holder"
            elif ($g | length) > 0 then "FLAG token \(.id | tojson) (\(.name | tojson)): \($g | join(", "))"
            else empty end ] as $tl
      | [ $M[] | ((grants + [ .roles[] | select(. as $n | $rlC | has($n)) ]) | unique) as $why
          | if .allowed then "ok   member \(.id | tojson): named custodian"
            elif ($why | length) > 0 then "FLAG member \(.id | tojson) (\(.em | tojson)): \($why | join(", "))"
            else empty end ] as $ml
      | [ $G[] | grants as $g | select(($g | length) > 0) | "FLAG group \(.id | tojson) (\(.name | tojson)): \($g | join(", "))" ] as $gl
      | ($tl + $ml + $gl) as $lines
      | ([$lines[] | select(startswith("FLAG "))] | length) as $flags
      # Stale: classified permission-group names that no listing and no holder carries. A roles
      # name is classified in permission_groups too, for role-style policy names; the listings
      # carry only some of those copies, so a roles name is never stale there.
      | (([$pgC, $pgS | keys[]] | unique) - ([$seen[] | select(.ns == "permission_groups") | .name] | unique)
          - ([$rlC, $rlS | keys[]] | unique)) as $stale
      | {verdict: (if $flags > 0 then "flag" else "clean" end), lines: $lines, flags: $flags, stale: $stale,
         n_tokens: ($tokens | length), n_members: ($members | length), n_groups: ($groups | length)}
    end
')" || die "could not evaluate the holders (see the jq error above)"

v="$(jq -er '.verdict' <<<"$report")" || die "could not read the verdict"
case "$v" in
  clean | flag)
    out="$(jq -er '.lines[], (if (.stale | length) > 0 then "stale permission_groups: \(.stale | tojson)" else empty end),
      "scanned tokens=\(.n_tokens) members=\(.n_members) user_groups=\(.n_groups) flags=\(.flags) stale=\(.stale | length)"' <<<"$report")" \
      || die "could not render the report"
    # A failed write (closed or full stdout) is could-not-measure, never errexit's 1 ("flagged").
    printf '%s\n' "$out" || die "could not write the report"
    ;;
  *)
    msg="$(jq -er '(.failed[] | "custody-audit: partial report (listing \(.) unreadable: see the custody-audit line above)"),
      (if (.failed | length) > 0 then "custody-audit: a refusal there (error 9109, or HTTP 403) means the deploy token lacks the read group that listing needs (Account API Tokens Read for tokens/permission_groups, Account Settings Read for iam/permission_groups); re-minting the same shape gives the same refusal: the fix is a keyward-mint.js deploy-group change in its own PR (README, Custody names, Recovery cycle). A response-shape failure (result_info or a page count) is a code fix in bin/keyward-custody-audit.sh, not a classification PR; any other failure: re-run the audit once" else empty end),
      .unknown[],
      (if (.unknown | length) > 0 then "custody-audit: add each name to custody (no research needed), or to safe only with a cited Cloudflare source (ADR-341 amendment 2026-12-17); a roles name is added to both roles and permission_groups with the same class (CI checks it). A name held by a source not marked (allowed) will flag that holder once classified custody (exit 1): narrow or remove that holder first; name a member in custodians only if they are a real KEK custodian (README, Custody)" else empty end),
      "custody-audit: no holder verdict rendered"' <<<"$report")" \
      || die "could not render the unclassified-name report"
    printf '%s\n' "$msg" >&2 || die "could not write the report"
    ;;
esac
case "$v" in
  clean) exit 0 ;;
  flag) flagged=1; exit 1 ;;
  *) exit 2 ;;
esac
