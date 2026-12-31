#!/usr/bin/env bash
# soleur-ai-dnssec-drift.sh — fail-closed Cloudflare API DNSSEC posture drift
# probe for soleur.ai (#12982, CTO ruling T4).
#
# WHY THIS EXISTS. `cloudflare_zone_dnssec.status` is computed-only in
# cloudflare/cloudflare v4.52.7: Read silently no-ops on `pending-disabled` and
# throws an opaque provider error on `disabled`, so `terraform plan` alone
# cannot cleanly detect out-of-band DNSSEC disables on soleur.ai.
#
# Usage:
#   CLOUDFLARE_API_TOKEN=<token> CF_ZONE_ID=<32-hex> bash scripts/soleur-ai-dnssec-drift.sh
#
# Exit codes:
#   0  = DNSSEC status is "active" or "pending" (Phase 1; tightened to "active" in Phase 2)
#   1  = disabled, pending-disabled, unknown/missing status, API/curl/JSON error, or invalid inputs
#   78 = refused to run under xtrace (#7797)

set -euo pipefail

# Unconditional xtrace refusal (#7797): never allow -x when handling a live credential.
case "$-" in
  *x*)
    printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2
    exit 78
    ;;
esac
if [[ "${SHELLOPTS:-}" == *xtrace* ]]; then
  printf '[FATAL] refusing to run under xtrace (SHELLOPTS): this script handles a live credential (see #7797)\n' >&2
  exit 78
fi

GREEN='\033[32m'
RED='\033[31m'
NC='\033[0m'
# shellcheck disable=SC2329  # required by _cf-admin-token.sh sourcing contract
red()   { printf '%b%s%b\n' "$RED"   "$*" "$NC" >&2; }
green() { printf '%b%s%b\n' "$GREEN" "$*" "$NC"; }

# Confined bearer curl helper: enforces --disable, --noproxy '*', stdin-only
# Authorization header, token alphabet validation, and hardcoded api.cloudflare.com pin.
# shellcheck source=../apps/cla-evidence/scripts/_cf-admin-token.sh disable=SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../apps/cla-evidence/scripts" && pwd)/_cf-admin-token.sh"

CF_API_BASE="https://api.cloudflare.com/client/v4"

# Validate required inputs before making any API call.
if ! _cf_bearer_ok "${CLOUDFLARE_API_TOKEN:-}"; then
  printf '::error::soleur_ai_dnssec_drift: CLOUDFLARE_API_TOKEN is absent or has invalid shape\n' >&2
  exit 1
fi

if [[ ! "${CF_ZONE_ID:-}" =~ ^[0-9a-f]{32}$ ]]; then
  printf '::error::soleur_ai_dnssec_drift: CF_ZONE_ID is absent or not a 32-char lowercase hex zone id\n' >&2
  exit 1
fi

for cmd in curl jq; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    printf '::error::soleur_ai_dnssec_drift: required tool %s is not installed\n' "$cmd" >&2
    exit 1
  fi
done

curl_rc=0
if ! resp=$(_cf_admin_curl "$CLOUDFLARE_API_TOKEN" \
  "$CF_API_BASE/zones/$CF_ZONE_ID/dnssec" \
  --proto '=https' --tlsv1.2 --max-time 30 -fsS); then
  curl_rc=$?
  printf '::error::soleur_ai_dnssec_drift: GET /zones/%s/dnssec failed (curl rc=%d)\n' "$CF_ZONE_ID" "$curl_rc" >&2
  exit 1
fi

# Parse only structured fields; never echo raw HTTP response body bytes.
if ! parsed=$(printf '%s' "$resp" | jq -er '[((.success | tostring) // "false"), (.result.status // ""), ((.errors[0].code | tostring) // "none")] | @tsv' 2>/dev/null); then
  printf '::error::soleur_ai_dnssec_drift: malformed JSON response from Cloudflare DNSSEC endpoint\n' >&2
  exit 1
fi

IFS=$'\t' read -r api_success dnssec_status err_code <<< "$parsed"

if [[ "$api_success" != "true" ]]; then
  printf '::error::soleur_ai_dnssec_drift: Cloudflare API returned success=%s error_code=%s\n' "$api_success" "$err_code" >&2
  exit 1
fi

case "$dnssec_status" in
  active|pending)
    green "soleur.ai dnssec posture ok: status=${dnssec_status}"
    exit 0
    ;;
  *)
    printf '::error::soleur_ai_dnssec_drift: unexpected soleur.ai DNSSEC status=%s (expected active or pending) — out-of-band disable is invisible to terraform plan\n' "${dnssec_status:-empty}" >&2
    exit 1
    ;;
esac
