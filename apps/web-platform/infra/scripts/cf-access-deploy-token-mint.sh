#!/usr/bin/env bash
# cf-access-deploy-token-mint.sh: FIRST-MINT helper for the deploy webhook's Cloudflare Access service
# token on the Soleur account. It is not an overlap-rotation tool: it refuses an existing same-name
# token and writes the pair to the surviving Tier-B holders immediately (#12931, ADR-329, ADR-241 D10).
# #9294 de-shape: never write soleur/prd_terraform or repository-level GitHub Actions secrets.
# Runbook: knowledge-base/engineering/operations/runbooks/cloudflare-account-migration.md, Phase 3 step 1.
#
# Usage:
#   cf-access-deploy-token-mint.sh           dry run: prove every read and list the holders; mints nothing
#   cf-access-deploy-token-mint.sh --apply   mint, write, verify
#
# Credentials, read from Doppler by this script and never taken from argv:
#   soleur/prd_terraform CF_API_TOKEN_ACCESS_MINT (or its staged _NEXT; both present refuses). This is
#     the only Cloudflare token it reads: CF_API_TOKEN must never be exported where this runs (CTO F8).
#
# HOLDERS, written in this order, each name on stdin:
#   1. soleur-infra-privileged/prd (the privileged source of truth);
#   2. soleur-deploy-channel/prd (the narrow deploy-channel copy).
#
# VERIFICATION. Every Doppler write is read back and compared by sha256. The value is proven end to
# end only by a real deploy-status call through Access (runbook Phase 3 step 5).
#
# PARTIAL FAILURE. The client secret exists only in this process, so the first failed write stops the
# run and prints `verdict=partial token_id=<uuid> written=<...> failed=<...> not_attempted=<...>`.
# Recovery: delete that token in Cloudflare and re-run (this script refuses while a token of the name
# exists), which rewrites every holder.
#
# Prints holder names, the token UUID and verdicts; never a client id, a secret or a credential.
# Exit: 0 ok or dry run, 1 refused or partial, 2 usage, 78 xtrace.
set -uo pipefail
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac
umask 077

readonly P="cf-access-deploy-token-mint"
readonly ACCOUNT_ID="66d4f93f7397f196544e9fe84c3557c2"
readonly TOKEN_NAME="github-actions-deploy"
readonly TOKEN_DURATION="8760h"
readonly CF_TOKENS_URL="https://api.cloudflare.com/client/v4/accounts/${ACCOUNT_ID}/access/service_tokens"
readonly PROJ="soleur"
readonly TFC="prd_terraform"
readonly PRIV_HOLDER="soleur-infra-privileged/prd"
readonly DEPLOY_HOLDER="soleur-deploy-channel/prd"
readonly NAMES=(CF_ACCESS_CLIENT_ID CF_ACCESS_CLIENT_SECRET)
readonly UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'

MINT_TOKEN="" MINTED_ID="" MINTED_SECRET=""
HTTP_RC=0 HTTP_CODE="" HTTP_BODY=""
HOLDERS=()
TOKEN_UUID=""

refuse() { # <reason> <message> [<extra fields>]
  printf '%s verdict=refuse reason=%s%s\n' "$P" "$1" "${3:+ $3}"
  printf '::error title=%s::%s\n' "$P" "$2"
  exit 1
}
csv() { local IFS=,; printf '%s' "$*"; }

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || refuse setup "cannot resolve the script directory"
# shellcheck source=/dev/null
source "$SELF/../../../../scripts/lib/bearer-curl.sh" || refuse setup "cannot load scripts/lib/bearer-curl.sh"
DOPPLER_READ="$SELF/../../../../scripts/lib/doppler-read.sh"
[[ -f "$DOPPLER_READ" ]] || refuse setup "cannot find scripts/lib/doppler-read.sh"

cleanup() {
  MINT_TOKEN="" MINTED_ID="" MINTED_SECRET="" HTTP_BODY=""
}

# http <token-variable-name> <method> <url> [<json body>]: sets HTTP_RC, HTTP_CODE, HTTP_BODY.
http() {
  local out rc=0
  local -a data=()
  if [[ -n "${4:-}" ]]; then data=(-H 'Content-Type: application/json' -d "$4"); fi
  out="$(bc_curl cf-access-deploy-token-mint "Authorization:Bearer :$1" -- -sS --max-time 30 -X "$2" \
    -H 'Accept: application/json' ${data[@]+"${data[@]}"} -w '\n%{http_code}' "$3")" || rc=$?
  HTTP_RC="$rc"
  HTTP_CODE="${out##*$'\n'}"
  HTTP_BODY="${out%$'\n'*}"
}
http_ok() { [[ "$HTTP_RC" -eq 0 && "$HTTP_CODE" =~ ^20[01]$ ]]; }

# names_of <project> <config>: secret names, one per line. rc 1 on an unreadable or reshaped listing.
names_of() {
  local raw
  raw="$(doppler secrets --only-names --json -p "$1" -c "$2" 2>/dev/null)" || return 1
  jq -r 'if type == "object" and (keys | all(test("^[A-Z0-9_]+$"))) then keys[] else error("shape") end' <<<"$raw" 2>/dev/null
}
in_names() { grep -qxF -- "$1" <<<"$2"; }
discover_holders() {
  # Exactly the two surviving Tier-B holders. This is deliberately NOT inventory-driven:
  # discovering and rewriting every legacy copy was the pre-deletion shape. A copy in
  # soleur/prd_terraform or a repository-level GitHub secret must stay absent after #9294.
  TF_NAMES="$(names_of "$PROJ" "$TFC")" \
    || refuse holders-unreadable "the names listing of ${PROJ}/${TFC} is unreadable, so the mint token cannot be resolved; nothing was minted." "holder=${PROJ}/${TFC}"
  names_of "${PRIV_HOLDER%%/*}" "${PRIV_HOLDER#*/}" >/dev/null \
    || refuse holders-unreadable "the names listing of ${PRIV_HOLDER} is unreadable; nothing was minted." "holder=${PRIV_HOLDER}"
  names_of "${DEPLOY_HOLDER%%/*}" "${DEPLOY_HOLDER#*/}" >/dev/null \
    || refuse holders-unreadable "the names listing of ${DEPLOY_HOLDER} is unreadable; nothing was minted." "holder=${DEPLOY_HOLDER}"
  HOLDERS=("$PRIV_HOLDER" "$DEPLOY_HOLDER")
}

read_mint_token() {
  local k=CF_API_TOKEN_ACCESS_MINT key
  if in_names "$k" "$TF_NAMES" && in_names "${k}_NEXT" "$TF_NAMES"; then
    refuse mint-token-ambiguous "both ${k} and ${k}_NEXT exist in ${PROJ}/${TFC}; delete the stale one. Nothing was minted."
  elif in_names "$k" "$TF_NAMES"; then key="$k"
  elif in_names "${k}_NEXT" "$TF_NAMES"; then key="${k}_NEXT"
  else refuse mint-token-missing "${k} is not in ${PROJ}/${TFC}; mint it first (runbook Phase 3 step 1). Nothing was minted."
  fi
  # shellcheck disable=SC2034 # read by NAME through bc_curl
  MINT_TOKEN="$(bash "$DOPPLER_READ" get "$PROJ" "$TFC" "$key" 2>/dev/null)" || MINT_TOKEN=""
  bc_ok_var MINT_TOKEN || refuse mint-token-missing "${key} is unreadable or malformed; nothing was minted."
}

check_no_existing_token() {
  local verdict
  http MINT_TOKEN GET "${CF_TOKENS_URL}?per_page=100"
  http_ok || refuse token-list-unreadable "the mint token could not list service tokens (http=${HTTP_CODE:0:3} e=${HTTP_RC}); nothing was minted."
  verdict="$(jq -r --arg n "$TOKEN_NAME" '
    if (.success != true) or ((.result | type) != "array") then "unreadable"
    elif (.result_info.total_count // (.result | length)) > (.result | length) then "truncated"
    else ([.result[] | select(.name == $n) | .id] | if length > 0 then "exists " + (.[0] | tostring) else "none" end) end' <<<"$HTTP_BODY" 2>/dev/null)" || verdict=unreadable
  case "$verdict" in
    none) ;;
    truncated) refuse token-list-truncated "the service-token list did not fit one page, so an existing ${TOKEN_NAME} cannot be ruled out; nothing was minted." ;;
    "exists "*)
      local id="${verdict#exists }"
      [[ "$id" =~ $UUID_RE ]] || id=unknown
      refuse token-exists "a service token named ${TOKEN_NAME} already exists. Its secret cannot be read again: delete it in Cloudflare to re-mint. Nothing was minted." "id=$id" ;;
    *) refuse token-list-unreadable "the service-token list is not readable; nothing was minted." ;;
  esac
}

mint_service_token() {
  local body
  body="$(jq -nc --arg n "$TOKEN_NAME" --arg d "$TOKEN_DURATION" '{name:$n,duration:$d}')"
  http MINT_TOKEN POST "$CF_TOKENS_URL" "$body"
  http_ok || refuse mint-failed "the service-token create failed (http=${HTTP_CODE:0:3} e=${HTTP_RC}). Check the dashboard for a ${TOKEN_NAME} token before re-running; nothing was written."
  TOKEN_UUID="$(jq -r 'if .success == true then (.result.id // "") else "" end | tostring' <<<"$HTTP_BODY" 2>/dev/null)" || TOKEN_UUID=""
  [[ "$TOKEN_UUID" =~ $UUID_RE ]] || {
    TOKEN_UUID=""
    refuse mint-response-invalid "the create answered without a usable token id. A token may exist: read the dashboard for ${TOKEN_NAME}. Nothing was written."
  }
  MINTED_ID="$(jq -r '.result.client_id // empty' <<<"$HTTP_BODY" 2>/dev/null)" || MINTED_ID=""
  MINTED_SECRET="$(jq -r '.result.client_secret // empty' <<<"$HTTP_BODY" 2>/dev/null)" || MINTED_SECRET=""
  local minted_name
  minted_name="$(jq -r '.result.name // empty' <<<"$HTTP_BODY" 2>/dev/null)" || minted_name=""
  HTTP_BODY=""
  if ! bc_ok_var MINTED_ID || ! bc_ok_var MINTED_SECRET || [[ "$minted_name" != "$TOKEN_NAME" ]]; then
    refuse mint-response-invalid "the create answered without a usable client id or secret. Delete token ${TOKEN_UUID} in Cloudflare and re-run. Nothing was written." "token_id=$TOKEN_UUID"
  fi
}

value_of() { case "$1" in CF_ACCESS_CLIENT_ID) printf '%s' "$MINTED_ID" ;; *) printf '%s' "$MINTED_SECRET" ;; esac; }

WRITE_CAUSE=""
write_doppler() { # <project/config> <name>
  local p="${1%%/*}" c="${1#*/}" want got
  WRITE_CAUSE=write-refused
  # 2>&1 too: Doppler prints the config table (#7133). --no-interactive: no confirmation prompt.
  value_of "$2" | doppler secrets set "$2" --silent --no-interactive -p "$p" -c "$c" >/dev/null 2>&1 || return 1
  want="$(value_of "$2" | sha256sum | cut -d' ' -f1)"
  # Keep this read literal: the trio census must see the operator rotation helper's
  # read shape instead of hiding it behind scripts/lib/doppler-read.sh.
  local readback=""
  readback="$(doppler secrets get "$2" --plain --raw -p "$p" -c "$c" 2>/dev/null)" || { WRITE_CAUSE=readback-failed; return 1; }
  [[ -n "$readback" ]] || { WRITE_CAUSE=readback-failed; return 1; }
  got="$(printf '%s' "$readback" | sha256sum | cut -d' ' -f1)"
  readback=""
  [[ "$want" == "$got" ]] || { WRITE_CAUSE=digest-mismatch; return 1; }
  printf '%s wrote holder=%s name=%s verify=digest\n' "$P" "$1" "$2"
}
write_all() {
  local i t h n rc
  local -a targets=() written=()
  for h in "${HOLDERS[@]}"; do for n in "${NAMES[@]}"; do targets+=("$h:$n"); done; done
  for ((i = 0; i < ${#targets[@]}; i++)); do
    t="${targets[$i]}"; n="${t##*:}"; h="${t%:*}"
    rc=0
    write_doppler "$h" "$n" || rc=1
    if [[ "$rc" -ne 0 ]]; then
      printf '%s verdict=partial token_id=%s written=%s failed=%s not_attempted=%s cause=%s\n' "$P" "$TOKEN_UUID" \
        "$(csv ${written[@]+"${written[@]}"})" "$t" "$(csv "${targets[@]:i+1}")" "$WRITE_CAUSE"
      printf '::error title=%s::the write to %s failed (%s). The holders in written= hold the new pair. Recovery: delete token %s in Cloudflare and re-run, which rewrites every holder.\n' \
        "$P" "$t" "$WRITE_CAUSE" "$TOKEN_UUID"
      exit 1
    fi
    written+=("$t")
  done
  printf '%s verdict=ok token_id=%s written=%s\n' "$P" "$TOKEN_UUID" "${#written[@]}"
}

main() {
  local mode=dry h
  case "$#:${1:-}" in
    0:) ;;
    1:--apply) mode=apply ;;
    *) printf 'usage: %s [--apply]\n' "${0##*/}" >&2; exit 2 ;;
  esac
  local c
  for c in doppler jq curl sha256sum; do
    command -v "$c" >/dev/null 2>&1 || refuse missing-tool "$c is required; nothing was minted."
  done
  trap cleanup EXIT
  discover_holders
  read_mint_token
  check_no_existing_token
  if [[ "$mode" == dry ]]; then
    for h in "${HOLDERS[@]}"; do printf '%s would-write holder=%s names=%s\n' "$P" "$h" "$(csv "${NAMES[@]}")"; done
    printf '%s verdict=dry-run holders=%s\n' "$P" "${#HOLDERS[@]}"
    return 0
  fi
  # Both holder listings and the mint token were proven BEFORE the mint: a token minted and then
  # unwritable is a secret that exists nowhere.
  mint_service_token
  write_all
}

main "$@"
