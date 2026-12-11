#!/usr/bin/env bash
# Push infra-config files to the production host via the /hooks/infra-config
# webhook endpoint through the Cloudflare Tunnel. Invoked by the local-exec
# provisioner in terraform_data.deploy_pipeline_fix (#3756).
#
# Environment variables (set by the provisioner's environment {} block):
#   WEBHOOK_SECRET   — HMAC-SHA256 shared secret
#   CF_ACCESS_ID     — Cloudflare Access service-token client ID
#   CF_ACCESS_SECRET — Cloudflare Access service-token client secret
#   APP_DOMAIN_BASE  — Base domain (e.g., soleur.ai)
#   INFRA_DIR        — Path to the infra directory (path.module)
#   HOOKS_JSON_B64   — Pre-rendered hooks.json (base64-encoded by Terraform
#                      from local.hooks_json — the template has secrets
#                      interpolated at plan time, so the on-disk .tmpl file
#                      is NOT the right source)
#   SOLEUR_DOPPLER_TOKEN_B64 — Pre-rendered /etc/default/soleur-doppler-token
#                      (base64 of local.webhook_doppler_token_env). Same reason as
#                      HOOKS_JSON_B64: the on-disk soleur-doppler-token.tmpl is the
#                      UNRENDERED template, so it cannot be read from INFRA_DIR. #7095.
set -euo pipefail

# REFUSE TO RUN UNDER XTRACE (#7797). This script binds the webhook HMAC secret and the CF
# Access client credentials; with `-x` the shell prints every expansion, so each one lands in
# the provisioner log in plaintext. First statement after `set`, because anything above it is
# already traced.
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

# REDEPLOY NONCE (#6178, 2026-07-10). deploy_pipeline_fix.triggers_replace hashes
# THIS file's content (server.tf), so bumping the nonce forces terraform to recreate
# the terraform_data and re-run this push — re-delivering EVERY webhook-managed file.
# THIS file is NOT hashed by infra_config_handler_bootstrap, so bumping the nonce
# re-runs ONLY the push (deploy_pipeline_fix) and does NOT restart the webhook —
# which is the whole point of nonce-2 below.
#
# nonce-1 (probes absent, 13-file host): recreated BOTH deploy_pipeline_fix AND
# handler_bootstrap in one apply. handler_bootstrap `systemctl restart webhook`
# (server.tf) completed ~10ms BEFORE deploy_pipeline_fix's push fired, so the push
# RACED the webhook restart: it got HTTP 202 from the restarting webhook but the
# async handler exec was disrupted — no files written, infra-config-status stayed
# stale (13/13). The new 15-entry handler + fresh hooks.json DID land via
# handler_bootstrap's SSH path, so the host is now primed for a clean push.
# nonce-2 changes ONLY this file → recreates ONLY deploy_pipeline_fix → the push
# runs against the now-stable webhook + current handler/hooks.json → delivers all
# 15 files (incl. the two cutover probes) in a single non-racing push.
#
# nonce-3 (#6594 recovery, 2026-07-17). #6594: the "Verify infra-config apply" gate
# was count-only, so a stale host (frozen on ci-deploy.sh sha256=2208300a, #6577's
# instrument never delivered) passed 15/15 and terraform latched the non-delivery as
# success — a LATCHED false-green (a plain re-run is a no-op: no trigger hash change).
# PR-B's content assert (infra-config-gate.sh) would go truthfully RED against that
# stale host. This nonce bump is the recovery: it changes ONLY this file → recreates
# ONLY deploy_pipeline_fix → re-fires the push (no bridge, no restart, no nonce-1 race)
# → re-delivers the current 15 files → the new content assert then verifies each
# byte-for-byte. The merge IS the authorization; no -replace, no workflow_dispatch, no
# SSH. Gated on PR-A (the tunnel origin-relative pin), which was applied and verified
# on prod 2026-07-17 before this landed.
#   redeploy-nonce: 6594-content-assert-recovery-3
for var in WEBHOOK_SECRET CF_ACCESS_ID CF_ACCESS_SECRET APP_DOMAIN_BASE INFRA_DIR HOOKS_JSON_B64 SOLEUR_DOPPLER_TOKEN_B64; do
  if [[ -z "${!var:-}" ]]; then
    echo "ERROR: required env var $var is missing or empty" >&2
    exit 1
  fi
done

# The credentials reach curl on its stdin config channel and the HMAC key reaches a python3 child in
# its environment, never an argument list (/proc/<pid>/cmdline is readable by every local user;
# tracker #9597, ADR-280). The library is found from THIS file's own location: the provisioner's
# working directory is not the repo root.
# shellcheck source=/dev/null
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../scripts/lib/bearer-curl.sh" \
  || { echo "ERROR: scripts/lib/bearer-curl.sh could not be loaded from this checkout" >&2; exit 1; }

PAYLOAD_FILE=$(mktemp /tmp/infra-config-payload.XXXXXX)
trap 'rm -f "$PAYLOAD_FILE"' EXIT

# Build JSON payload with base64-encoded file contents.
# hooks.json is passed pre-encoded via HOOKS_JSON_B64 because it is rendered
# from a Terraform template (hooks.json.tmpl) with secrets interpolated —
# the on-disk file is the template, not the rendered output.
#
# #5450/#5492 — the four inngest cutover scripts (inngest-enumerate-reminders.sh,
# inngest-rearm-reminders.sh, inngest-wiped-volume-verify.sh,
# cat-inngest-verify-state.sh) are delivered by this push (payload below +
# infra-config-apply FILE_MAP + infra-config-install DEST_SPEC). They ARE
# registered in deploy_pipeline_fix's per-file triggers_replace hash (server.tf)
# + the ship DEPLOY_PIPELINE_FIX_TRIGGERS array/regex + the gate test, so a
# body-only edit to any one re-fires the apply and reaches /usr/local/bin
# (#5492: an earlier "transient, don't register" decision blocked the enumerate
# fix from deploying — no hashed file had changed).
#
# #6780 — the four dedicated-host carriers below (inngest-redis-bootstrap,
# inngest-cutover-flip, inngest-server-flip-guard, cat-inngest-cutover-state)
# keep this payload aligned with FILE_MAP: a FILE_MAP row
# with no payload field fails every apply on missing_env. Their REAL delivery
# channel is the signed bundle pull on the dedicated host (ADR-135); on web
# hosts they land as inert /usr/local/bin files. Registered in
# deploy_pipeline_fix's triggers_replace + the ship DEPLOY_PIPELINE_FIX_TRIGGERS
# array like their siblings.
#
# #12742 — inngest-archive-stale-apps.sh (the guarded op=archive-stale-apps
# hook) is delivered the same way: payload + FILE_MAP + DEST_SPEC, and
# registered in triggers_replace + DEPLOY_PIPELINE_FIX_TRIGGERS.
cat > "$PAYLOAD_FILE" <<PAYLOAD
{
  "ci_deploy_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/ci-deploy.sh")",
  "ci_deploy_wrapper_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/ci-deploy-wrapper.sh")",
  "webhook_service_b64": "$(base64 -w0 < "${INFRA_DIR}/webhook.service")",
  "cat_deploy_state_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/cat-deploy-state.sh")",
  "canary_bundle_claim_check_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/canary-bundle-claim-check.sh")",
  "hooks_json_b64": "${HOOKS_JSON_B64}",
  "cat_infra_config_state_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/cat-infra-config-state.sh")",
  "inngest_enumerate_reminders_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/inngest-enumerate-reminders.sh")",
  "inngest_rearm_reminders_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/inngest-rearm-reminders.sh")",
  "inngest_wiped_volume_verify_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/inngest-wiped-volume-verify.sh")",
  "cat_inngest_verify_state_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/cat-inngest-verify-state.sh")",
  "inngest_inventory_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/inngest-inventory.sh")",
  "git_lock_chardevice_sweep_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/git-lock-chardevice-sweep.sh")",
  "inngest_registry_probe_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/inngest-registry-probe.sh")",
  "inngest_doublefire_probe_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/inngest-doublefire-probe.sh")",
  "inngest_archive_stale_apps_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/inngest-archive-stale-apps.sh")",
  "inngest_redis_bootstrap_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/inngest-redis-bootstrap.sh")",
  "inngest_cutover_flip_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/inngest-cutover-flip.sh")",
  "inngest_server_flip_guard_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/inngest-server-flip-guard.sh")",
  "cat_inngest_cutover_state_sh_b64": "$(base64 -w0 < "${INFRA_DIR}/cat-inngest-cutover-state.sh")",
  "soleur_doppler_token_b64": "${SOLEUR_DOPPLER_TOKEN_B64}",
  "vector_doppler_token_conf_b64": "$(base64 -w0 < "${INFRA_DIR}/10-vector-doppler-token.conf")",
  "inngest_heartbeat_doppler_token_conf_b64": "$(base64 -w0 < "${INFRA_DIR}/10-inngest-heartbeat-doppler-token.conf")",
  "inngest_server_doppler_token_conf_b64": "$(base64 -w0 < "${INFRA_DIR}/10-inngest-server-doppler-token.conf")",
  "inngest_redis_doppler_token_conf_b64": "$(base64 -w0 < "${INFRA_DIR}/10-inngest-redis-doppler-token.conf")"
}
PAYLOAD

# Compute HMAC-SHA256 over the raw payload file (same pattern as web-platform-release.yml). The
# key is read from WEBHOOK_SECRET by the library (python3 child, environment only). `|| HMAC=""`
# sends a failure (empty key, python3 missing) to bc_curl's shape check below, which refuses with
# the marker and makes no request, instead of aborting mute at the assignment under `set -e`.
# shellcheck disable=SC2034  # read by NAME inside bc_curl
HMAC=$(bc_hmac_sha256_hex WEBHOOK_SECRET < "$PAYLOAD_FILE") || HMAC=""

# --data-binary preserves the exact payload bytes (including newlines from
# the heredoc). curl's -d strips newlines, creating an HMAC mismatch between
# what was signed and what the server receives.
HTTP_CODE=$(bc_curl push-infra-config \
  'X-Signature-256:sha256=:HMAC' \
  'CF-Access-Client-Id::CF_ACCESS_ID' \
  'CF-Access-Client-Secret::CF_ACCESS_SECRET' -- \
  -s -o /tmp/infra-config-response.txt -w '%{http_code}' \
  --max-time 30 \
  -X POST \
  -H "Content-Type: application/json" \
  --data-binary @"$PAYLOAD_FILE" \
  "https://deploy.${APP_DOMAIN_BASE}/hooks/infra-config")

if [[ "$HTTP_CODE" != "202" ]]; then
  echo "ERROR: webhook returned HTTP ${HTTP_CODE} (expected 202)" >&2
  cat /tmp/infra-config-response.txt >&2 2>/dev/null || true
  exit 1
fi

echo "infra-config push succeeded (HTTP 202)"
