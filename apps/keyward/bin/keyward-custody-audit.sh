#!/usr/bin/env bash
# keyward custody audit (ADR-341 D1). Read-only.
#
# Whoever can edit the keyward Worker can read every KEK, so before every
# deploy this lists every holder in the Cloudflare account that can edit
# Workers scripts, mint tokens, edit Pages (a Pages Function can bind
# KeywardDO), or edit zone Workers routes / DNS:
#   - account-owned API tokens and their policies;
#   - account members, their roles and their policies (pending invitations
#     included: only rejected/removed members are skipped);
#   - account user groups and their policies (GET /accounts/{id}/iam/user_groups):
#     every group whose policies confer custody is flagged, whoever its members.
#   A member's user API tokens are bounded by that member's permissions, so
#   auditing members covers user tokens only to the extent that a custodian's
#   own user tokens are trusted: they are NOT listed here (residual, README).
#
# Allowed holders: the token ids in KEYWARD_ALLOW_TOKEN_IDS (the attended
# deploy token, and the short-lived minter during a rotation), and the member
# ids or emails listed one per line in KEYWARD_CUSTODIANS_FILE. Every allowed
# token id must appear in the listing with a custody permission, which proves
# the permission-group names were parsed; otherwise the audit cannot measure.
#
# Names are matched case-insensitively. A permission group or role without a
# name means the audit cannot measure (exit 2), never "nothing dangerous".
# So does a missing list: a token or user group without a `policies` array, a
# policy without a `permission_groups` array, or a member with neither `roles`
# nor `policies` (either one, when present, must be an array).
#
# Env: CF_AUDIT_TOKEN (needs Account API Tokens:Read, Account Settings:Read and
#      read access to account members and user groups; keyward-admin passes the
#      deploy token, which can edit the Worker, so the request is confined
#      below), CF_ACCOUNT_ID,
#      KEYWARD_ALLOW_TOKEN_IDS, KEYWARD_CUSTODIANS_FILE.
#      KEYWARD_AUDIT_FIXTURE_DIR replaces the API with <dir>/tokens.json,
#      <dir>/members.json and <dir>/user_groups.json (tests only).
#
# Exit: 0 no flags; 1 at least one flag; 2 could not measure (never read as 0);
#       78 refused: shell tracing was on with CF_AUDIT_TOKEN set (#7797).
set -euo pipefail
case "$-" in
  *x*)
    if [ -n "${CF_AUDIT_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

die() { printf 'custody-audit: %s\n' "$*" >&2; exit 2; }

: "${CF_ACCOUNT_ID:?CF_ACCOUNT_ID is required}"
[[ "$CF_ACCOUNT_ID" =~ ^[0-9a-f]{32}$ ]] || die "CF_ACCOUNT_ID is not a 32-hex account id"
custodians=""
if [[ -n "${KEYWARD_CUSTODIANS_FILE:-}" && -f "$KEYWARD_CUSTODIANS_FILE" ]]; then
  custodians="$(cat -- "$KEYWARD_CUSTODIANS_FILE")" || die "cannot read $KEYWARD_CUSTODIANS_FILE"
fi

# Fetch every page of an account collection into one JSON array.
#   fetch_all <api path under /accounts/{id}/> <fixture name>
fetch_all() {
  local what="$1" fixture="$2" out
  if [[ -n "${KEYWARD_AUDIT_FIXTURE_DIR:-}" ]]; then
    out="$(jq -ec '.result | arrays' "$KEYWARD_AUDIT_FIXTURE_DIR/$fixture.json")" || die "fixture $fixture.json has no .result array"
    printf '%s\n' "$out"
    return
  fi
  : "${CF_AUDIT_TOKEN:?CF_AUDIT_TOKEN is required}"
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
    tc="$(jq -r '.result_info.total_count // "none" | tostring' <<<"$body")"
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

# Custody names come in two shapes, and every name (token group, member role,
# policy group) is tested against both lists. This one holds the
# "<Thing> Write" groups (dashboard: Edit). A name on neither list reads as
# harmless: see #13783 for failing closed on unknown names instead.
DANGER='^(Workers Scripts|Account API Tokens|API Tokens|User API Tokens|Pages|Workers Routes|DNS|Zone|Workers Custom Domains|Account Settings|Workers Builds Configuration|Workers Tail|Workers CI) (Write|Edit)$'
# Exact names: roles, and the permission groups that do not end in Write. The
# newer Workers groups end in Admin or Editor: Workers Editor, Individual
# Workers Admin/Editor, Workers Namespace Admin/Editor (live permission_groups
# listing, 2026-12-08). Developer Platform Admin/Editor are roles the account's
# members held on 2026-12-08; their deploy rights are assumed, not measured.
DANGER_ROLE='^(Super Administrator - All Privileges|Administrator|Workers Admin|Workers Editor|Individual Workers Admin|Individual Workers Editor|Workers Namespace Admin|Workers Namespace Editor|Workers Platform Admin|Cloudflare Workers Admin|Developer Platform Admin|Developer Platform Editor|Cloudflare Pages|Pages Admin|DNS|Zone Admin|Domain Administrator|Domain DNS)$'

tokens="$(fetch_all tokens tokens)"
members="$(fetch_all members members)"
groups="$(fetch_all iam/user_groups user_groups)"
n_members="$(jq -e 'length' <<<"$members")" || die "members: not a list"
(( n_members > 0 )) || die "members list is empty: an account always has at least one member (wrong account or token?)"

# Every decision is made in jq and only finished lines come out, so no field
# (empty, or carrying a tab) can shift a column. jq errors exit 2.
# shellcheck disable=SC2016  # jq program, not shell expansions
report="$(printf '%s\n%s\n%s\n' "$tokens" "$members" "$groups" | jq -ecs \
  --arg re "$DANGER" --arg rre "$DANGER_ROLE" --arg allow "${KEYWARD_ALLOW_TOKEN_IDS:-}" --arg cust "$custodians" '
  def low: tostring | ascii_downcase;
  ($re | ascii_downcase) as $dre | ($rre | ascii_downcase) as $drre
  | def dangerous: low | (test($dre) or test($drre));
    def named($where): if (.name | type) == "string" and (.name | length) > 0 then .name
      else error("could not measure: a permission group or role without a name (\($where))") end;
    # A list the audit reads must be there: absent or renamed is "cannot measure".
    def list($k; $where): if (.[$k] | type) == "array" then .[$k]
      else error("could not measure: \($where) has no \($k) array") end;
    # Names of every permission group a policy list confers, deny excluded.
    # Every name is checked, deny policies included, before any filtering.
    def grants($where): [ list("policies"; $where)[]
      | [ list("permission_groups"; "a policy of \($where)")[] | named($where) ] as $n
      | select(((.access // .effect // "allow") | low) != "deny")
      | $n[] | select(dangerous) ] | unique;
  .[0] as $tokens | .[1] as $members | .[2] as $groups
  | ($allow | split(" ") | map(select(length > 0))) as $allowed
  | ($cust | split("\n") | map(gsub("\\s"; "") | ascii_downcase) | map(select(length > 0 and (startswith("#") | not)))) as $C
  | [ $tokens[] | {id: ((.id // "") | tostring), name: ((.name // "") | tostring), st: ((.status // "") | low)} as $t
      | $t + {g: grants("token \($t.id)")} ] as $T
  | (reduce $allowed[] as $a (0;
      if any($T[]; .id == $a and (.g | length) > 0) then .
      else error("could not measure: allowed token \($a) is not in the token list or carries no custody permission group (names not parsed?)") end)) as $_
  | [ $T[] | select(.st != "disabled" and .st != "expired")
      | .id as $tid | if $tid != "" and any($allowed[]; . == $tid) then "ok   token \(.id) (\(.name)): allowed holder"
        elif (.g | length) > 0 then "FLAG token \(.id) (\(.name)): \(.g | join(", "))"
        else empty end ] as $tl
  | [ $members[] | ((.id // "") | tostring) as $id | ((.user.email // .email // "") | tostring) as $em
      | select(((.status // "") | low) as $s | $s != "rejected" and $s != "removed")
      | if has("roles") or has("policies") then .
        else error("could not measure: member \($id) has neither roles nor policies") end
      | ([ (if has("roles") then list("roles"; "member \($id)")[] else empty end) | named("member \($id) role") | select(dangerous) ]
         + (if has("policies") then grants("member \($id)") else [] end) | unique) as $why
      | if ($id != "" and any($C[]; . == ($id | ascii_downcase))) or ($em != "" and any($C[]; . == ($em | ascii_downcase)))
        then "ok   member \($id): named custodian"
        elif ($why | length) > 0 then "FLAG member \($id) (\($em)): \($why | join(", "))"
        else empty end ] as $ml
  | [ $groups[] | ((.id // "") | tostring) as $gid | grants("user group \($gid)") as $g
      | select(($g | length) > 0) | "FLAG group \($gid) (\((.name // "") | tostring)): \($g | join(", "))" ] as $gl
  | ($tl + $ml + $gl) as $lines
  | {lines: $lines, flags: ([$lines[] | select(startswith("FLAG "))] | length),
     n_tokens: ($tokens | length), n_members: ($members | length), n_groups: ($groups | length)}
')" || die "could not evaluate the holders (see the jq error above)"

out="$(jq -er '.lines[], "scanned tokens=\(.n_tokens) members=\(.n_members) user_groups=\(.n_groups) flags=\(.flags)"' <<<"$report")" || die "could not render the report"
flags="$(jq -e '.flags' <<<"$report")" || die "could not read the flag count"
printf '%s\n' "$out"
(( flags == 0 )) || exit 1
