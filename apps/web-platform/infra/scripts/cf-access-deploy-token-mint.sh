#!/usr/bin/env bash
# cf-access-deploy-token-mint.sh: operator helper for the deploy webhook's Cloudflare Access service
# token on the Soleur account (#12931, ADR-329, ADR-241 D10). Two disjoint modes:
#   * first mint (default): refuses an existing same-name token and writes the minted pair;
#   * --rotate-secret: Cloudflare's native /rotate, which keeps the token id and client id and issues a
#     new client secret. The routine rotation path (#9294); the two-PR id swap is the fallback for a NEW
#     token id only.
# #9294 de-shape: never write soleur/prd_terraform or repository-level GitHub Actions secrets.
# Runbooks: cloudflare-account-migration.md Phase 3 step 1 (first mint);
#           cloudflare-service-token-rotation.md (rotation, partial-write recovery, leaked token).
#
# Usage:
#   cf-access-deploy-token-mint.sh [--target deploy] [--apply]
#       first mint (deploy target only): dry run by default; --apply mints, writes, verifies.
#   cf-access-deploy-token-mint.sh [--target deploy|ci-ssh] --rotate-secret --expires-at <RFC3339Z> [--apply]
#       routine rotation: the previous secret stays accepted until <RFC3339Z> (1 hour to 30 days ahead).
#   cf-access-deploy-token-mint.sh [--target deploy|ci-ssh] --rotate-secret --revoke-previous-now [--apply]
#       leaked-secret rotation: the previous secret is revoked at once (the rotate body is an empty JSON object `{}`), so
#       deploys fail until holder writes land (and, for a disabled token, until it is re-enabled).
#   Note: --target ci-ssh supports --rotate-secret only (refuses first-mint) and writes strictly to
#   single-holder soleur-ssh-bridge/prd (CI_SSH_ACCESS_TOKEN_SECRET).
#
# Cloudflare API credentials, read from Doppler by this script and never taken from argv:
#   first mint: soleur/prd_terraform CF_API_TOKEN_ACCESS_MINT (or its staged _NEXT; both present refuses);
#   rotation:   soleur-infra-privileged/prd CF_API_TOKEN_ACCESS_ROTATE (or its staged _NEXT; both refuses).
#   CF_API_TOKEN must never be exported where this runs (CTO F8); the script refuses if it is.
#
# HOLDERS, written in this order, each value on stdin:
#   1. soleur-infra-privileged/prd (the privileged source of truth);
#   2. soleur-deploy-channel/prd (the narrow deploy-channel copy).
# First mint writes CF_ACCESS_CLIENT_ID and CF_ACCESS_CLIENT_SECRET. Rotation first proves both holders
# carry the same pair and that it matches the live Cloudflare token, then (apply only) probes each holder
# with a same-value write, then rotates and writes only CF_ACCESS_CLIENT_SECRET.
#
# HAZARD (rotation). Cloudflare keeps one previous secret. A second rotation probably revokes the
# original secret at once (unverified; see the runbook), so converge a partial write rather than
# re-running whenever a holder already holds the new secret.
#
# VERIFICATION. Every Doppler write is read back and compared by sha256. The value is proven end to
# end only by a real deploy-status call through Access (the rotation runbook).
#
# PARTIAL FAILURE. The new secret exists only in this process, so the first failed write stops the run
# and prints `verdict=partial ... written=<...> failed=<...> not_attempted=<...> cause=<...>` plus the
# recovery for that cause. From the rotate POST to the last write, INT/TERM/HUP/QUIT/PIPE are ignored
# and the post-POST output cannot abort the run (a closed stdout is tolerated): stop a running rotation
# only with kill -9 from another terminal. A fast (non-timeout) holder write failure is retried once before it
# is classified; a set or readback killed by `timeout -s KILL` is cause=write-timeout at once and is never
# retried (the write may have landed).
#
# Prints holder names, the token UUID, expiries (the token's own as token_expires_at=) and verdicts; never a
# client id, a secret or a credential.
# Exit: 0 ok or dry run, 1 refused or partial, 2 usage, 78 xtrace.
set -uo pipefail
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac
umask 077

readonly P="cf-access-deploy-token-mint"
readonly ACCOUNT_ID="66d4f93f7397f196544e9fe84c3557c2"
readonly TOKEN_NAME="github-actions-deploy"
readonly CI_SSH_TOKEN_NAME="github-actions-ci-ssh"
readonly TOKEN_DURATION="8760h"
# Non-secret identity of the live deploy token; native rotation keeps it. The deploy-access test pins it
# as a member of local.deploy_service_token_ids in tunnel.tf.
readonly DEPLOY_TOKEN_UUID="1755f023-7f9b-456b-90ca-97ce27d3420e"
# Non-secret identity of the live ci_ssh token (#10582 G1b); native rotation keeps it.
readonly CI_SSH_TOKEN_UUID="72661962-376e-4f77-8b9a-5205d6bab3f4"
readonly CF_TOKENS_URL="https://api.cloudflare.com/client/v4/accounts/${ACCOUNT_ID}/access/service_tokens"
readonly PROJ="soleur"
readonly TFC="prd_terraform"
readonly PRIV_HOLDER="soleur-infra-privileged/prd"
readonly DEPLOY_HOLDER="soleur-deploy-channel/prd"
readonly SSH_BRIDGE_HOLDER="soleur-ssh-bridge/prd"
readonly UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
readonly RFC3339Z_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
# Pre-POST reads and the probe may take their time (nothing is at stake yet); after the POST the new secret
# lives only in this process, so each holder set and readback gets the shorter bound.
readonly DOPPLER_TIMEOUT=60
readonly POST_DOPPLER_TIMEOUT=25

TARGET="deploy"
TARGET_NAME="$TOKEN_NAME"
TARGET_UUID="$DEPLOY_TOKEN_UUID"
TARGET_SECRET_KEY="CF_ACCESS_CLIENT_SECRET"
NAMES=(CF_ACCESS_CLIENT_ID CF_ACCESS_CLIENT_SECRET)
ROTATE_NAMES=(CF_ACCESS_CLIENT_SECRET)
MINT_TOKEN="" MINTED_ID="" MINTED_SECRET="" CURRENT_ID="" CURRENT_SECRET="" PRE_POST_SECRET_SHA256=""
HTTP_RC=0 HTTP_CODE="" HTTP_BODY=""
HOLDERS=()
TOKEN_UUID=""
ACTION=mint MODE=dry EXPIRES_AT="" REVOKE_NOW=0 PROBE=0

# say <format> <args...>: printf whose write failure is ignored. After the rotate POST the new secret
# exists only in this process, so a closed stdout (EPIPE) must never stop the holder writes. It matters only
# together with the PIPE trap in main (the trap stops the SIGPIPE kill, say stops the write error from
# surfacing); first-mint has no such trap, and its output is not guarded this way.
# shellcheck disable=SC2059
say() { local f="$1"; shift; printf -- "$f" "$@" 2>/dev/null || :; }
refuse() { # <reason> <message> [<extra fields>]
  say '%s verdict=refuse reason=%s%s\n' "$P" "$1" "${3:+ $3}"
  say '::error title=%s::%s\n' "$P" "$2"
  exit 1
}
csv() { local IFS=,; printf '%s' "$*"; }
usage() {
  printf 'usage: %s [--target deploy] [--apply]\n' "${0##*/}" >&2
  printf '       %s [--target deploy|ci-ssh] --rotate-secret --expires-at <RFC3339Z> [--apply]\n' "${0##*/}" >&2
  printf '       %s [--target deploy|ci-ssh] --rotate-secret --revoke-previous-now [--apply]\n' "${0##*/}" >&2
  printf '       (--target ci-ssh supports --rotate-secret only)\n' >&2
  exit 2
}

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || refuse setup "cannot resolve the script directory"
# shellcheck source=/dev/null
source "$SELF/../../../../scripts/lib/bearer-curl.sh" || refuse setup "cannot load scripts/lib/bearer-curl.sh"
DOPPLER_READ="$SELF/../../../../scripts/lib/doppler-read.sh"
[[ -f "$DOPPLER_READ" ]] || refuse setup "cannot find scripts/lib/doppler-read.sh"

cleanup() {
  MINT_TOKEN="" MINTED_ID="" MINTED_SECRET="" CURRENT_ID="" CURRENT_SECRET="" PRE_POST_SECRET_SHA256="" HTTP_BODY=""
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
  raw="$(timeout -s KILL "$DOPPLER_TIMEOUT" doppler secrets --only-names --json -p "$1" -c "$2" 2>/dev/null)" || return 1
  printf '%s' "$raw" | jq -r 'if type == "object" and (keys | all(test("^[A-Z0-9_]+$"))) then keys[] else error("shape") end' 2>/dev/null
}
in_names() { grep -qxF -- "$1" <<<"$2"; }
discover_holders() {
  # Exactly the surviving Tier-B holders for the selected target. Never inventory-driven:
  # copies in soleur/prd_terraform or repo-level GitHub secrets must stay absent.
  # Rotation always reads CF_API_TOKEN_ACCESS_ROTATE from PRIV_HOLDER (soleur-infra-privileged/prd).
  if [[ "$ACTION" == mint ]]; then
    TF_NAMES="$(names_of "$PROJ" "$TFC")" \
      || refuse holders-unreadable "the names listing of ${PROJ}/${TFC} is unreadable, so the mint token cannot be resolved; nothing was minted." "holder=${PROJ}/${TFC}"
  fi
  PRIV_NAMES="$(names_of "${PRIV_HOLDER%%/*}" "${PRIV_HOLDER#*/}")" \
    || refuse holders-unreadable "the names listing of ${PRIV_HOLDER} is unreadable; nothing was minted or rotated." "holder=${PRIV_HOLDER}"
  if [[ "$TARGET" == ci-ssh ]]; then
    names_of "${SSH_BRIDGE_HOLDER%%/*}" "${SSH_BRIDGE_HOLDER#*/}" >/dev/null \
      || refuse holders-unreadable "the names listing of ${SSH_BRIDGE_HOLDER} is unreadable; nothing was minted or rotated." "holder=${SSH_BRIDGE_HOLDER}"
    HOLDERS=("$SSH_BRIDGE_HOLDER")
  else
    names_of "${DEPLOY_HOLDER%%/*}" "${DEPLOY_HOLDER#*/}" >/dev/null \
      || refuse holders-unreadable "the names listing of ${DEPLOY_HOLDER} is unreadable; nothing was minted or rotated." "holder=${DEPLOY_HOLDER}"
    HOLDERS=("$PRIV_HOLDER" "$DEPLOY_HOLDER")
  fi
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

read_rotate_token() {
  local k=CF_API_TOKEN_ACCESS_ROTATE key
  if in_names "$k" "$PRIV_NAMES" && in_names "${k}_NEXT" "$PRIV_NAMES"; then
    refuse rotate-token-ambiguous "both ${k} and ${k}_NEXT exist in ${PRIV_HOLDER}; delete the stale one. Nothing was rotated."
  elif in_names "$k" "$PRIV_NAMES"; then key="$k"
  elif in_names "${k}_NEXT" "$PRIV_NAMES"; then key="${k}_NEXT"
  else refuse rotate-token-missing "${k} is not in ${PRIV_HOLDER}; stage a short-lived Access Service Tokens Edit token first (runbook). Nothing was rotated."
  fi
  # shellcheck disable=SC2034 # read by NAME through bc_curl
  MINT_TOKEN="$(bash "$DOPPLER_READ" get "${PRIV_HOLDER%%/*}" "${PRIV_HOLDER#*/}" "$key" 2>/dev/null)" || MINT_TOKEN=""
  bc_ok_var MINT_TOKEN || refuse rotate-token-missing "${key} is unreadable or malformed; nothing was rotated."
}

check_no_existing_token() {
  local verdict
  http MINT_TOKEN GET "${CF_TOKENS_URL}?per_page=100"
  http_ok || refuse token-list-unreadable "the mint token could not list service tokens (http=${HTTP_CODE:0:3} e=${HTTP_RC}); nothing was minted."
  verdict="$(printf '%s' "$HTTP_BODY" | jq -r --arg n "$TOKEN_NAME" '
    if (.success != true) or ((.result | type) != "array") then "unreadable"
    elif (.result_info.total_count // (.result | length)) > (.result | length) then "truncated"
    else ([.result[] | select(.name == $n) | .id] | if length > 0 then "exists " + (.[0] | tostring) else "none" end) end' 2>/dev/null)" || verdict=unreadable
  case "$verdict" in
    none) ;;
    truncated) refuse token-list-truncated "the service-token list did not fit one page, so an existing ${TOKEN_NAME} cannot be ruled out; nothing was minted." ;;
    "exists "*)
      local id="${verdict#exists }"
      [[ "$id" =~ $UUID_RE ]] || id=unknown
      refuse token-exists "a service token named ${TOKEN_NAME} already exists. Use --rotate-secret to issue a new secret for it; delete it in Cloudflare only to re-mint under a new token id. Nothing was minted." "id=$id" ;;
    *) refuse token-list-unreadable "the service-token list is not readable; nothing was minted." ;;
  esac
}

mint_service_token() {
  local body
  body="$(jq -nc --arg n "$TOKEN_NAME" --arg d "$TOKEN_DURATION" '{name:$n,duration:$d}')"
  http MINT_TOKEN POST "$CF_TOKENS_URL" "$body"
  http_ok || refuse mint-failed "the service-token create failed (http=${HTTP_CODE:0:3} e=${HTTP_RC}). Check the dashboard for a ${TOKEN_NAME} token before re-running; nothing was written."
  TOKEN_UUID="$(printf '%s' "$HTTP_BODY" | jq -r 'if .success == true then (.result.id // "") else "" end | tostring' 2>/dev/null)" || TOKEN_UUID=""
  [[ "$TOKEN_UUID" =~ $UUID_RE ]] || {
    TOKEN_UUID=""
    refuse mint-response-invalid "the create answered without a usable token id. A token may exist: read the dashboard for ${TOKEN_NAME}. Nothing was written."
  }
  MINTED_ID="$(printf '%s' "$HTTP_BODY" | jq -r '.result.client_id // empty' 2>/dev/null)" || MINTED_ID=""
  MINTED_SECRET="$(printf '%s' "$HTTP_BODY" | jq -r '.result.client_secret // empty' 2>/dev/null)" || MINTED_SECRET=""
  local minted_name
  minted_name="$(printf '%s' "$HTTP_BODY" | jq -r '.result.name // empty' 2>/dev/null)" || minted_name=""
  HTTP_BODY=""
  if ! bc_ok_var MINTED_ID || ! bc_ok_var MINTED_SECRET || [[ "$minted_name" != "$TOKEN_NAME" ]]; then
    refuse mint-response-invalid "the create answered without a usable client id or secret. Delete token ${TOKEN_UUID} in Cloudflare and re-run. Nothing was written." "token_id=$TOKEN_UUID"
  fi
}

# ---- rotation ----------------------------------------------------------------------------------
gnu_date_ok() { [[ "$(date -u -d @0 +%s 2>/dev/null)" == 0 ]]; }

validate_expiry() {
  [[ "$EXPIRES_AT" =~ $RFC3339Z_RE ]] || refuse expiry-invalid "--expires-at must be a UTC RFC3339 timestamp like 2027-01-15T09:00:00Z; nothing was rotated."
  local now exp back delta
  now="$(date -u +%s)"
  exp="$(date -u -d "$EXPIRES_AT" +%s 2>/dev/null)" || refuse expiry-invalid "--expires-at is not a real UTC timestamp; nothing was rotated."
  back="$(date -u -d "@$exp" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" || back=""
  [[ "$back" == "$EXPIRES_AT" ]] || refuse expiry-invalid "--expires-at does not name itself (it reads back as '${back}'); nothing was rotated."
  delta=$((exp - now))
  # The script's policy mirrors the dashboard's overlap window: one hour to thirty days. A typo must not
  # consume the one-shot rotate response.
  ((delta >= 3600)) || refuse expiry-too-soon "--expires-at must be at least one hour ahead so the old secret stays usable during rollout; for a leaked secret use --revoke-previous-now. Nothing was rotated."
  ((delta <= 2592000)) || refuse expiry-too-late "--expires-at must be at most thirty days ahead; nothing was rotated."
}

read_pair() { # <project/config>: prints "<id>\n<secret>" or rc 1. Never log the output.
  local p="${1%%/*}" c="${1#*/}" id secret
  if [[ "$TARGET" == ci-ssh ]]; then
    id="$(timeout -s KILL "$DOPPLER_TIMEOUT" doppler secrets get CI_SSH_ACCESS_TOKEN_ID --plain --raw -p "$p" -c "$c" 2>/dev/null)" || return 1
    secret="$(timeout -s KILL "$DOPPLER_TIMEOUT" doppler secrets get CI_SSH_ACCESS_TOKEN_SECRET --plain --raw -p "$p" -c "$c" 2>/dev/null)" || return 1
  else
    id="$(timeout -s KILL "$DOPPLER_TIMEOUT" doppler secrets get CF_ACCESS_CLIENT_ID --plain --raw -p "$p" -c "$c" 2>/dev/null)" || return 1
    secret="$(timeout -s KILL "$DOPPLER_TIMEOUT" doppler secrets get CF_ACCESS_CLIENT_SECRET --plain --raw -p "$p" -c "$c" 2>/dev/null)" || return 1
  fi
  [[ -n "$id" && -n "$secret" && "$id" != *$'\n'* && "$secret" != *$'\n'* ]] || return 1
  printf '%s\n%s\n' "$id" "$secret"
}

read_current_pair() {
  local first="" second=""
  if [[ "$TARGET" == ci-ssh ]]; then
    first="$(read_pair "$SSH_BRIDGE_HOLDER")" || refuse current-pair-unreadable "the current pair in ${SSH_BRIDGE_HOLDER} is unreadable or malformed; nothing was rotated." "holder=${SSH_BRIDGE_HOLDER}"
    CURRENT_ID="${first%%$'\n'*}"
    CURRENT_SECRET="${first#*$'\n'}"
    first=""
  else
    first="$(read_pair "$PRIV_HOLDER")" || refuse current-pair-unreadable "the current pair in ${PRIV_HOLDER} is unreadable or malformed; nothing was rotated." "holder=${PRIV_HOLDER}"
    second="$(read_pair "$DEPLOY_HOLDER")" || refuse current-pair-unreadable "the current pair in ${DEPLOY_HOLDER} is unreadable or malformed; nothing was rotated." "holder=${DEPLOY_HOLDER}"
    if [[ "$first" != "$second" ]]; then
      first="" second=""
      refuse current-pair-skewed "the two holders do not carry the same pair; converge them first (runbook copy recipe). Nothing was rotated."
    fi
    CURRENT_ID="${first%%$'\n'*}"
    CURRENT_SECRET="${first#*$'\n'}"
    first="" second=""
  fi
  bc_ok_var CURRENT_ID || refuse current-pair-unreadable "the current client id is not a usable header value; nothing was rotated."
  bc_ok_var CURRENT_SECRET || refuse current-pair-unreadable "the current client secret is not a usable header value; nothing was rotated."
  # Capture pre-POST SHA-256 in memory (never printed) so single-holder recovery can detect whether
  # soleur-ssh-bridge/prd changed after a write-timeout or readback-failed outcome.
  PRE_POST_SECRET_SHA256="$(printf '%s' "$CURRENT_SECRET" | sha256sum | cut -d' ' -f1)"
}

check_rotate_target() {
  local disabled expires
  http MINT_TOKEN GET "$CF_TOKENS_URL/$TARGET_UUID"
  http_ok || refuse token-read-unreadable "the rotation token could not read the ${TARGET} service token (http=${HTTP_CODE:0:3} e=${HTTP_RC}); nothing was rotated." "token_id=$TARGET_UUID"
  # The client id reaches jq through a per-command environment prefix, never argv. An absent `enabled`
  # counts as enabled. Cloudflare's docs say a token reported as leaked cannot be re-enabled until its secret
  # is rotated and that rotation does not re-enable it (that a report disables it is unverified), so
  # --revoke-previous-now (the leaked-secret path) accepts a disabled target; --expires-at does not.
  if ! printf '%s' "$HTTP_BODY" | CID="$CURRENT_ID" jq -e --arg id "$TARGET_UUID" --arg n "$TARGET_NAME" --argjson now "$REVOKE_NOW" '
      .success == true and .result.id == $id and .result.name == $n and
      ($now == 1 or .result.enabled != false) and .result.client_id == $ENV.CID' >/dev/null 2>&1; then
    HTTP_BODY=""
    refuse token-target-mismatch "the Cloudflare token is missing, disabled, renamed, or its client id differs from the holders; nothing was rotated." "token_id=$TARGET_UUID"
  fi
  { read -r disabled; read -r expires; } < <(printf '%s' "$HTTP_BODY" | jq -r '(.result.enabled == false | tostring), (.result.expires_at // "unknown" | tostring)' 2>/dev/null)
  HTTP_BODY=""
  TOKEN_UUID="$TARGET_UUID"
  [[ "$expires" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]{8,16}(Z|[+-][0-9]{2}:[0-9]{2})$ ]] || expires=unknown
  say '%s token_expires_at=%s\n' "$P" "$expires"
  if [[ "$disabled" == true ]]; then
    say '%s note=token-disabled detail=rotation-does-not-re-enable-a-disabled-token;re-enabling-it-is-a-separate-operator-step-after-the-rotation\n' "$P"
  fi
}

banner() {
  if ((REVOKE_NOW)); then
    if [[ "$TARGET" == ci-ssh ]]; then
      printf '%s hazard=revoke-previous-now note=the-previous-secret-is-revoked-at-the-POST;ssh-bridge-fails-until-holder-write-lands\n' "$P"
    else
      printf '%s hazard=revoke-previous-now note=the-previous-secret-is-revoked-at-the-POST;deploys-fail-until-both-writes-land\n' "$P"
    fi
  else
    printf '%s hazard=one-previous-secret note=cloudflare-keeps-one-previous-secret;a-second-rotation-probably-revokes-the-original-at-once;converge-a-partial-write-instead-of-re-running\n' "$P"
  fi
}

# probe_holders: apply only, before the POST. A same-value write with digest readback proves each holder
# accepts a write before the one-shot rotate response exists.
probe_holders() {
  local h other recipe
  PROBE=1
  for h in "${HOLDERS[@]}"; do
    if ! write_doppler "$h" "$TARGET_SECRET_KEY"; then
      # The probe writes the value the holder already carries, so a refused or killed write changed nothing.
      case "$WRITE_CAUSE" in write-refused | write-timeout)
        refuse write-probe-failed "the same-value probe write to ${h} failed (${WRITE_CAUSE}), so nothing was rotated; fix write access and re-run." "holder=$h cause=$WRITE_CAUSE" ;;
      esac
      if [[ "$TARGET" == ci-ssh ]]; then
        refuse write-probe-failed "the same-value probe write to single holder ${h} did not verify (${WRITE_CAUSE}); nothing was rotated, but ${h} may now hold a corrupted value: verify ${h} with the SSH bridge liveness gate before re-running." "holder=$h cause=$WRITE_CAUSE"
      fi
      other="$DEPLOY_HOLDER" recipe=restore; [[ "$h" != "$DEPLOY_HOLDER" ]] || { other="$PRIV_HOLDER"; recipe=copy; }
      refuse write-probe-failed "the same-value probe write to ${h} did not verify (${WRITE_CAUSE}); nothing was rotated, but ${h} may now hold a wrong value: restore it from ${other} with the runbook's no-print ${recipe} recipe, then run the compare recipe until it prints equal, then re-run." "holder=$h cause=$WRITE_CAUSE"
    fi
    printf '%s probe=ok holder=%s name=%s\n' "$P" "$h" "$TARGET_SECRET_KEY"
  done
  PROBE=0
}

post_refuse() { # <reason> <what went wrong> [yes]: occurred=maybe, or occurred=yes when the rotation is certain
  local tail occurred=maybe lead="a rotation may have occurred"
  if [[ "${3:-}" == yes ]]; then occurred=yes lead="the rotation occurred"; fi
  if ((REVOKE_NOW)); then tail="the original secret may already be revoked, so re-run the same command now."
  else tail="the original secret stays accepted until ${EXPIRES_AT} if a rotation occurred; see the runbook's partial-write section before re-running."
  fi
  refuse "$1" "$2; ${lead}, and the new secret was not stored. Nothing was written to the holders; ${tail}" "token_id=$TARGET_UUID occurred=$occurred"
}

rotate_service_token() {
  local body ok
  if ((REVOKE_NOW)); then body='{}'
  else body="$(jq -nc --arg e "$EXPIRES_AT" '{previous_client_secret_expires_at:$e}')"
  fi
  http MINT_TOKEN POST "$CF_TOKENS_URL/$TARGET_UUID/rotate" "$body"
  if ! http_ok; then HTTP_BODY=""; post_refuse rotate-failed "the rotate call failed (http=${HTTP_CODE:0:3} e=${HTTP_RC})"; fi
  ok="$(printf '%s' "$HTTP_BODY" | CID="$CURRENT_ID" jq -r --arg id "$TARGET_UUID" --arg n "$TARGET_NAME" '
      .success == true and .result.id == $id and .result.name == $n and .result.client_id == $ENV.CID' 2>/dev/null)" || ok=false
  MINTED_SECRET="$(printf '%s' "$HTTP_BODY" | jq -r '.result.client_secret // empty' 2>/dev/null)" || MINTED_SECRET=""
  HTTP_BODY=""
  if [[ "$ok" != true ]]; then MINTED_SECRET=""; post_refuse rotate-response-invalid "the rotate response did not describe the unchanged ${TARGET} token"; fi
  [[ -n "$MINTED_SECRET" ]] || post_refuse rotate-response-invalid "the rotate response carried no secret"
  if [[ "$MINTED_SECRET" == *[[:cntrl:]]* ]]; then
    MINTED_SECRET=""
    post_refuse rotate-response-invalid "the rotate response carried a multi-line or control-character secret" yes
  fi
  if [[ "$MINTED_SECRET" == "$CURRENT_SECRET" ]]; then
    MINTED_SECRET=""
    post_refuse rotate-response-invalid "Cloudflare returned the existing secret (a vacuous rotation)"
  fi
  MINTED_ID="$CURRENT_ID"
}

value_of() { # PROBE=1 selects the current secret (the same-value write probe)
  if ((PROBE)); then printf '%s' "$CURRENT_SECRET"; return; fi
  case "$1" in CF_ACCESS_CLIENT_ID) printf '%s' "$MINTED_ID" ;; *) printf '%s' "$MINTED_SECRET" ;; esac
}

WRITE_CAUSE=""
timed_out() { [[ "$1" -eq 124 || "$1" -eq 137 ]]; } # the `timeout -s KILL` fired: the call may have landed
write_doppler() { # <project/config> <name>: rc 0 on a verified write; prints nothing
  local p="${1%%/*}" c="${1#*/}" want got rc=0 tmo="$POST_DOPPLER_TIMEOUT"
  ((!PROBE)) || tmo="$DOPPLER_TIMEOUT"
  WRITE_CAUSE=write-refused
  # One retry after the rotate POST (the same value, so idempotent) after a FAST failure only. A killed
  # attempt (124/137) may have landed, so it is classified at once and never retried. The same-value probe
  # is not retried: it runs before anything is at stake.
  for _ in 1 2; do
    rc=0
    # 2>&1 too: Doppler prints the config table (#7133). --no-interactive: no confirmation prompt.
    value_of "$2" | timeout -s KILL "$tmo" doppler secrets set "$2" --silent --no-interactive -p "$p" -c "$c" >/dev/null 2>&1 || rc=$?
    if ((rc == 0 || PROBE)) || timed_out "$rc"; then break; fi
  done
  if ((rc != 0)); then
    if timed_out "$rc"; then WRITE_CAUSE=write-timeout; fi
    return 1
  fi
  want="$(value_of "$2" | sha256sum | cut -d' ' -f1)"
  # Keep this read literal: the trio census must see the operator rotation helper's
  # read shape instead of hiding it behind scripts/lib/doppler-read.sh.
  local rb=""
  rb="$(timeout -s KILL "$tmo" doppler secrets get "$2" --plain --raw -p "$p" -c "$c" 2>/dev/null)" || {
    rc=$?
    if timed_out "$rc"; then WRITE_CAUSE=write-timeout; else WRITE_CAUSE=readback-failed; fi
    return 1
  }
  [[ -n "$rb" ]] || { WRITE_CAUSE=readback-failed; return 1; }
  got="$(printf '%s' "$rb" | sha256sum | cut -d' ' -f1)"
  rb=""
  [[ "$want" == "$got" ]] || { WRITE_CAUSE=digest-mismatch; return 1; }
}
# single_holder_probe_state: for --target ci-ssh (1 holder), re-read soleur-ssh-bridge/prd once
# under timeout -s KILL and compare its SHA-256 in memory against PRE_POST_SECRET_SHA256 and
# MINTED_SECRET without printing any value or digest. Prints: landed | unchanged | unexpected | unreadable.
single_holder_probe_state() {
  local p="${SSH_BRIDGE_HOLDER%%/*}" c="${SSH_BRIDGE_HOLDER#*/}" rb="" got="" want_new=""
  rb="$(timeout -s KILL "$POST_DOPPLER_TIMEOUT" doppler secrets get CI_SSH_ACCESS_TOKEN_SECRET --plain --raw -p "$p" -c "$c" 2>/dev/null)" || { printf 'unreadable'; return 0; }
  [[ -n "$rb" ]] || { printf 'unreadable'; return 0; }
  got="$(printf '%s' "$rb" | sha256sum | cut -d' ' -f1)"
  rb=""
  want_new="$(printf '%s' "$MINTED_SECRET" | sha256sum | cut -d' ' -f1)"
  if [[ "$got" == "$want_new" ]]; then printf 'landed'
  elif [[ "$got" == "$PRE_POST_SECRET_SHA256" ]]; then printf 'unchanged'
  else printf 'unexpected'
  fi
}

# rotate_recovery <index of the failed target>: the recovery text, keyed on the cause and on whether a
# holder already holds the new secret.
rotate_recovery() {
  local deadline rerun state
  if ((REVOKE_NOW)); then
    if [[ "$TARGET" == ci-ssh ]]; then deadline="the original secret is already revoked, so SSH bridge runs fail until ${SSH_BRIDGE_HOLDER} holds the new one"
    else deadline="the original secret is already revoked, so deploys fail until both holders hold the new one"
    fi
  else deadline="the original secret is still accepted until ${EXPIRES_AT}"
  fi
  if [[ "$TARGET" == ci-ssh ]]; then
    case "$WRITE_CAUSE" in
      write-timeout|readback-failed|digest-mismatch)
        state="$(single_holder_probe_state)"
        case "$state" in
          landed)
            printf 'single-holder check (%s): single_holder_state=landed — %s already carries the new secret; do NOT re-rotate, run the SSH bridge canary now; %s.' "$SSH_BRIDGE_HOLDER" "$SSH_BRIDGE_HOLDER" "$deadline" ;;
          unchanged)
            if ((REVOKE_NOW)); then rerun="Re-run the same command now."
            else rerun="A canary cannot distinguish the old secret from the new one during the overlap, so do not trust it; re-run the same command when no SSH bridge run is in flight (runbook hazard: a second rotation probably revokes the original secret at once)."
            fi
            printf 'single-holder check (%s): single_holder_state=unchanged — the write did not land and %s still carries the pre-POST secret (the new secret is lost); %s. %s' "$SSH_BRIDGE_HOLDER" "$SSH_BRIDGE_HOLDER" "$deadline" "$rerun" ;;
          unreadable)
            if ((REVOKE_NOW)); then rerun="Fix Doppler read access and canary the SSH bridge before re-running."
            else rerun="Fix Doppler read access and re-read %s before acting (a canary cannot distinguish the old secret from the new one during the overlap)."
            fi
            printf 'single-holder check (%s): single_holder_state=unreadable — cannot read %s to verify whether the write landed; %s; %s.' "$SSH_BRIDGE_HOLDER" "$SSH_BRIDGE_HOLDER" "${rerun//%s/$SSH_BRIDGE_HOLDER}" "$deadline" ;;
          *)
            if ((REVOKE_NOW)); then rerun="Canary the SSH bridge and re-run --rotate-secret if it fails."
            else rerun="A canary cannot distinguish the old secret from the new one during the overlap, so do not trust it; re-run --rotate-secret when no SSH bridge run is in flight to converge."
            fi
            printf 'single-holder check (%s): single_holder_state=unexpected — %s matches neither the pre-POST nor new secret; %s; %s.' "$SSH_BRIDGE_HOLDER" "$SSH_BRIDGE_HOLDER" "$rerun" "$deadline" ;;
        esac ;;
      *)
        if ((REVOKE_NOW)); then rerun="Re-run the same command (the original secret is already revoked, so a re-run is safe)."
        else rerun="Re-run the same command when no SSH bridge run is in flight (runbook hazard: a second rotation probably revokes the original secret at once)."
        fi
        printf 'nothing holds the new secret, so the new secret is probably lost; %s. %s' "$deadline" "$rerun" ;;
    esac
    return
  fi
  if (($1 > 0)); then
    printf '%s holds the new secret: converge the failed holder from the written one with the runbook copy recipe (holder 1 to holder 2), then compare; %s.' "$PRIV_HOLDER" "$deadline"
    return
  fi
  case "$WRITE_CAUSE" in
    write-timeout) printf 'the write to %s hit the %s s kill and may have landed (it is not retried): run the compare recipe before anything else and do not re-run; run the compare twice and act only if it repeats (differ: %s holds the new secret, so canary it, then converge holder 2 with the runbook copy recipe; equal: both holders agree, so the write did not land and the new secret is lost, take the write-refused path; unreadable: fix the read and compare again); %s.' "$PRIV_HOLDER" "$POST_DOPPLER_TIMEOUT" "$PRIV_HOLDER" "$deadline" ;;
    readback-failed) printf '%s probably holds the new secret but did not read back: run the compare recipe twice and act only if it repeats (differ: canary its pair, then converge holder 2 from holder 1 with the runbook copy recipe; equal: both holders agree, so the write never landed and the new secret is lost, take the write-refused path and re-run; unreadable: fix the read and compare again); %s.' "$PRIV_HOLDER" "$deadline" ;;
    digest-mismatch)
      if ((REVOKE_NOW)); then
        printf '%s holds a value other than the one written, or its readback was stale: canary holder 1 first; if it passes it holds the new secret (the old one is revoked), so converge holder 2 with the runbook copy recipe (holder 1 to holder 2); if it fails restore holder 1 from %s with the runbook restore recipe (holder 2 to holder 1), then re-run the same command; %s.' "$PRIV_HOLDER" "$DEPLOY_HOLDER" "$deadline"
      else
        printf '%s holds a value other than the one written, or its readback was stale: a canary cannot tell the old secret from the new one during the overlap, so do not trust it; restore holder 1 from %s with the runbook restore recipe (holder 2 to holder 1), then re-run the same command (the second rotation revokes the original at once: a brief 403 until both holders are written, the documented hazard); %s.' "$PRIV_HOLDER" "$DEPLOY_HOLDER" "$deadline"
      fi ;;
    *)
      if ((REVOKE_NOW)); then rerun="Re-run the same command (the original secret is already revoked, so a re-run is safe)."
      else rerun="Re-run the same command when no deploy is in flight (runbook hazard: a second rotation probably revokes the original secret at once)."
      fi
      printf 'nothing holds the new secret, so the new secret is probably lost; %s. %s' "$deadline" "$rerun" ;;
  esac
}

write_all() {
  local i t h n rc recovery
  local -a targets=() written=() names=()
  if [[ "$ACTION" == rotate ]]; then names=("${ROTATE_NAMES[@]}"); else names=("${NAMES[@]}"); fi
  for h in "${HOLDERS[@]}"; do for n in "${names[@]}"; do targets+=("$h:$n"); done; done
  for ((i = 0; i < ${#targets[@]}; i++)); do
    t="${targets[$i]}"; n="${t##*:}"; h="${t%:*}"
    rc=0
    write_doppler "$h" "$n" || rc=1
    if [[ "$rc" -ne 0 ]]; then
      if [[ "$ACTION" == rotate ]]; then
        say '%s verdict=partial action=rotate-secret token_id=%s written=%s failed=%s not_attempted=%s cause=%s\n' "$P" "$TOKEN_UUID" \
          "$(csv ${written[@]+"${written[@]}"})" "$t" "$(csv "${targets[@]:i+1}")" "$WRITE_CAUSE"
        recovery="$(rotate_recovery "$i")"
      else
        say '%s verdict=partial action=first-mint token_id=%s written=%s failed=%s not_attempted=%s cause=%s\n' "$P" "$TOKEN_UUID" \
          "$(csv ${written[@]+"${written[@]}"})" "$t" "$(csv "${targets[@]:i+1}")" "$WRITE_CAUSE"
        recovery="The holders in written= hold the new pair. Recovery: delete token ${TOKEN_UUID} in Cloudflare and re-run, which rewrites every holder."
      fi
      say '::error title=%s::the write to %s failed (%s). %s\n' "$P" "$t" "$WRITE_CAUSE" "$recovery"
      exit 1
    fi
    say '%s wrote holder=%s name=%s verify=digest\n' "$P" "$h" "$n"
    written+=("$t")
  done
  if [[ "$ACTION" == rotate ]]; then
    say '%s verdict=ok action=rotate-secret token_id=%s written=%s expires_at=%s\n' "$P" "$TOKEN_UUID" "${#written[@]}" "$(expiry_label)"
    bc_ok_var MINTED_SECRET || say '%s warn=secret-not-header-safe note=the-new-secret-is-stored-but-is-not-a-plain-header-value;canary-it-before-the-expiry\n' "$P"
  else
    say '%s verdict=ok token_id=%s written=%s\n' "$P" "$TOKEN_UUID" "${#written[@]}"
  fi
}

expiry_label() { if ((REVOKE_NOW)); then printf now; else printf '%s' "$EXPIRES_AT"; fi; }

parse_args() {
  local seen_apply=0 seen_rotate=0 seen_expiry=0 seen_now=0 seen_target=0
  while (($#)); do
    case "$1" in
      --apply) seen_apply=$((seen_apply + 1)) ;;
      --rotate-secret) seen_rotate=$((seen_rotate + 1)) ;;
      --revoke-previous-now) seen_now=$((seen_now + 1)) ;;
      --target)
        shift
        (($#)) || usage
        TARGET="$1"; seen_target=$((seen_target + 1)) ;;
      --target=*) TARGET="${1#--target=}"; seen_target=$((seen_target + 1)) ;;
      --expires-at)
        shift
        (($#)) || usage
        EXPIRES_AT="$1"; seen_expiry=$((seen_expiry + 1)) ;;
      --expires-at=*) EXPIRES_AT="${1#--expires-at=}"; seen_expiry=$((seen_expiry + 1)) ;;
      *) usage ;;
    esac
    shift
  done
  ((seen_apply <= 1 && seen_rotate <= 1 && seen_expiry <= 1 && seen_now <= 1 && seen_target <= 1)) || usage
  case "$TARGET" in
    deploy)
      TARGET_NAME="$TOKEN_NAME"
      TARGET_UUID="$DEPLOY_TOKEN_UUID"
      TARGET_SECRET_KEY="CF_ACCESS_CLIENT_SECRET"
      NAMES=(CF_ACCESS_CLIENT_ID CF_ACCESS_CLIENT_SECRET)
      ROTATE_NAMES=(CF_ACCESS_CLIENT_SECRET) ;;
    ci-ssh)
      TARGET_NAME="$CI_SSH_TOKEN_NAME"
      TARGET_UUID="$CI_SSH_TOKEN_UUID"
      TARGET_SECRET_KEY="CI_SSH_ACCESS_TOKEN_SECRET"
      NAMES=()
      ROTATE_NAMES=(CI_SSH_ACCESS_TOKEN_SECRET) ;;
    *) usage ;;
  esac
  if ((seen_rotate)); then
    # Exactly one of --expires-at and --revoke-previous-now.
    ((seen_expiry + seen_now == 1)) || usage
    ACTION=rotate REVOKE_NOW="$seen_now"
  elif ((seen_expiry || seen_now)); then
    usage
  elif [[ "$TARGET" == ci-ssh ]]; then
    # --target ci-ssh supports --rotate-secret only (refuses unused first-mint path).
    usage
  fi
  if ((seen_apply)); then MODE=apply; fi
}

main() {
  parse_args "$@"
  local c h
  for c in doppler jq curl sha256sum date timeout; do
    command -v "$c" >/dev/null 2>&1 || refuse missing-tool "$c is required; nothing was minted or rotated."
  done
  [[ -z "${CF_API_TOKEN:-}" ]] || refuse ambient-token-present "CF_API_TOKEN must not be exported where this runs; unset it so only the named Doppler token is used. Nothing was minted or rotated."
  if [[ "$ACTION" == rotate ]] && ((!REVOKE_NOW)); then # --revoke-previous-now never calls date
    gnu_date_ok || refuse missing-gnu-date "this date has no GNU -d, so --expires-at cannot be checked; run on a host with GNU coreutils. Nothing was rotated."
    validate_expiry
  fi
  trap cleanup EXIT
  discover_holders
  if [[ "$ACTION" == mint ]]; then
    read_mint_token
    check_no_existing_token
    if [[ "$MODE" == dry ]]; then
      for h in "${HOLDERS[@]}"; do printf '%s would-write action=first-mint holder=%s names=%s\n' "$P" "$h" "$(csv "${NAMES[@]}")"; done
      printf '%s verdict=dry-run action=first-mint holders=%s\n' "$P" "${#HOLDERS[@]}"
      return 0
    fi
    # Both holder listings and the mint token were proven BEFORE the mint: a token minted and then
    # unwritable is a secret that exists nowhere.
    mint_service_token
    write_all
    return 0
  fi

  banner
  read_rotate_token
  read_current_pair
  check_rotate_target
  if [[ "$MODE" == dry ]]; then
    for h in "${HOLDERS[@]}"; do printf '%s would-write action=rotate-secret holder=%s names=%s\n' "$P" "$h" "$(csv "${ROTATE_NAMES[@]}")"; done
    printf '%s verdict=dry-run action=rotate-secret token_id=%s expires_at=%s holders=%s\n' "$P" "$TARGET_UUID" "$(expiry_label)" "${#HOLDERS[@]}"
    return 0
  fi
  probe_holders
  # From here the new secret exists only in this process: a signal must not discard it, and a closed
  # stdout must not stop the writes (PIPE is ignored; the post-POST output goes through say). Doppler
  # calls inherit the ignore, so each write and readback runs under timeout -s KILL; stop a running
  # rotation only with kill -9.
  trap '' INT TERM HUP QUIT PIPE
  rotate_service_token
  write_all
}

main "$@"
