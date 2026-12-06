#!/usr/bin/env bash
# keyward custody audit (ADR-341 D1). Read-only.
#
# Whoever can edit the keyward Worker can read every KEK, so before every
# deploy this lists every holder in the Cloudflare account that can edit
# Workers scripts, mint tokens, edit Pages (a Pages Function can bind
# KeywardDO), or edit zone Workers routes / DNS:
#   - account-owned API tokens and their policies;
#   - account members, their roles and their policies. A member's user API
#     tokens are bounded by that member's permissions, so auditing members
#     covers user tokens without needing each member's credentials.
#
# Allowed holders: the token ids in KEYWARD_ALLOW_TOKEN_IDS (the attended
# deploy token, and the short-lived minter during a rotation), and the member
# ids or emails listed one per line in KEYWARD_CUSTODIANS_FILE.
#
# Env: CF_AUDIT_TOKEN (needs Account API Tokens:Read and Account Settings:Read),
#      CF_ACCOUNT_ID, KEYWARD_ALLOW_TOKEN_IDS, KEYWARD_CUSTODIANS_FILE.
#      KEYWARD_AUDIT_FIXTURE_DIR replaces the API with <dir>/tokens.json and
#      <dir>/members.json (tests only).
#
# Exit: 0 no flags; 1 at least one flag; 2 could not measure (never read as 0).
set -euo pipefail

die() { printf 'custody-audit: %s\n' "$*" >&2; exit 2; }

: "${CF_ACCOUNT_ID:?CF_ACCOUNT_ID is required}"
[[ "$CF_ACCOUNT_ID" =~ ^[0-9a-f]{32}$ ]] || die "CF_ACCOUNT_ID is not a 32-hex account id"
allow_tokens=" ${KEYWARD_ALLOW_TOKEN_IDS:-} "
custodians=""
if [[ -n "${KEYWARD_CUSTODIANS_FILE:-}" && -f "$KEYWARD_CUSTODIANS_FILE" ]]; then
  custodians="$(grep -vE '^\s*(#|$)' "$KEYWARD_CUSTODIANS_FILE" | tr -d ' \t' | tr '[:upper:]' '[:lower:]' || true)"
fi

# Fetch every page of an account collection into one JSON array.
fetch_all() {
  local what="$1"
  if [[ -n "${KEYWARD_AUDIT_FIXTURE_DIR:-}" ]]; then
    jq -e '.result' "$KEYWARD_AUDIT_FIXTURE_DIR/$what.json" || die "fixture $what.json has no .result"
    return
  fi
  : "${CF_AUDIT_TOKEN:?CF_AUDIT_TOKEN is required}"
  local page=1 pages=1 acc='[]' body
  while (( page <= pages )); do
    body="$(curl -sS --fail-with-body --max-time 30 \
      -H @<(printf 'Authorization: Bearer %s\n' "$CF_AUDIT_TOKEN") \
      "https://api.cloudflare.com/client/v4/accounts/${CF_ACCOUNT_ID}/${what}?per_page=50&page=${page}")" \
      || die "GET ${what} page ${page} failed: $(printf '%s' "${body:-}" | jq -c '.errors? // .' 2>/dev/null | head -c 300)"
    jq -e '.success == true and (.result | type == "array")' >/dev/null <<<"$body" || die "GET ${what}: unexpected response"
    acc="$(jq -c --argjson acc "$acc" '$acc + .result' <<<"$body")"
    pages="$(jq -r '.result_info.total_pages // 1' <<<"$body")"
    page=$((page + 1))
  done
  printf '%s\n' "$acc"
}

# Permission-group names that confer custody. Cloudflare names them
# "<Thing> Write" (dashboard: Edit).
DANGER='^(Workers Scripts|Account API Tokens|API Tokens|User API Tokens|Pages|Workers Routes|DNS|Zone|Workers Custom Domains|Account Settings|Workers Builds Configuration|Workers Tail) (Write|Edit)$'
# Account roles that confer custody (legacy roles carry no permission groups).
DANGER_ROLE='^(Super Administrator - All Privileges|Administrator|Workers Admin|Workers Platform Admin|Cloudflare Workers Admin|Cloudflare Pages|Pages Admin|DNS|Zone Admin|Domain Administrator|Domain DNS)$'

tokens="$(fetch_all tokens)"
members="$(fetch_all members)"
n_tokens="$(jq 'length' <<<"$tokens")"
n_members="$(jq 'length' <<<"$members")"
(( n_members > 0 )) || die "members list is empty: an account always has at least one member (wrong account or token?)"

flags=0
flag() { flags=$((flags + 1)); printf 'FLAG %s\n' "$*"; }

while IFS=$'\t' read -r id name status groups; do
  if [[ "$status" != "active" ]]; then continue; fi
  if [[ "$allow_tokens" == *" $id "* ]]; then
    printf 'ok   token %s (%s): allowed holder\n' "$id" "$name"
    continue
  fi
  if [[ -n "$groups" ]]; then flag "token $id ($name): $groups"; fi
done < <(jq -r --arg re "$DANGER" '.[] | [.id, (.name // ""), (.status // "active"),
  ([.policies[]? | select((.effect // "allow") == "allow") | .permission_groups[]?.name | select(test($re))] | unique | join(", "))] | @tsv' <<<"$tokens")

while IFS=$'\t' read -r id email status why; do
  if [[ -n "$status" && "$status" != "accepted" && "$status" != "active" ]]; then continue; fi
  if grep -qixF -- "$id" <<<"$custodians" || grep -qixF -- "$email" <<<"$custodians"; then
    printf 'ok   member %s: named custodian\n' "$id"
    continue
  fi
  if [[ -n "$why" ]]; then flag "member $id ($email): $why"; fi
done < <(jq -r --arg re "$DANGER" --arg rre "$DANGER_ROLE" '.[] | [.id, (.user.email // .email // ""), (.status // ""),
  (([.roles[]?.name | select(test($rre))] + [.policies[]? | select((.access // .effect // "allow") == "allow") | .permission_groups[]?.name | select(test($re))]) | unique | join(", "))] | @tsv' <<<"$members")

printf 'scanned tokens=%s members=%s flags=%s\n' "$n_tokens" "$n_members" "$flags"
(( flags == 0 )) || exit 1
