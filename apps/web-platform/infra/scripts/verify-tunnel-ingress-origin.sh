#!/usr/bin/env bash
# Post-apply verification that the CF Tunnel ingress origins are live and
# origin-relative. Invoked by apply-web-platform-infra.yml after `terraform apply`.
#
# See that workflow's step comment for WHY this exists. In short: `terraform apply` of
# a Cloudflare tunnel config always succeeds — CF never checks the origin is
# reachable — so before this script a wrong pin applied GREEN and silently took out
# the management plane (#6594 / ADR-114 I2).
#
# Extracted to a script rather than inline YAML so the adjudication is readable and
# testable, per the same rationale as the infra-config gate extraction.
#
# NO ssh (hr-no-ssh-fallback-in-runbooks): every check is an HTTPS read.

set -euo pipefail

# REFUSE TO RUN UNDER XTRACE (#7797). This script binds a live Cloudflare API token, a
# webhook HMAC secret and a CF Access client secret; with `-x` the shell prints every
# expansion, so each one lands in the job log in plaintext BEFORE any `::add-mask::`
# below can take effect. Masking cannot retract what xtrace already printed. First
# statement after `set`, because anything above it is already traced.
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

# Credentials ride curl's STDIN config channel (`--config -`), never its argument list, which
# every local user can read via /proc/<pid>/cmdline (#9597). Two guards, because the two value
# classes differ: a bearer TOKEN has a closed charset; a header VALUE (CF Access id/secret, the
# HMAC) only needs to be unable to break out of the config string or start a new directive.
# A value failing its guard means the check could not run: that is a gate failure (exit 1),
# exactly like a missing credential, never a skip.
_bearer_ok() { local LC_ALL=C; case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
_cfg_ok() { local LC_ALL=C; case "${1:-}" in ''|*'"'*|*'\'*|*[[:cntrl:]]*) return 1 ;; esac; }
# Script-owned scratch for the deploy-status body (was the fixed /tmp/deploy-status-verify.json:
# a fixed name is shared by every concurrent run of this script).
DEPLOY_STATUS_TMP="$(mktemp)"
DEPLOY_STATUS_HDR="$(mktemp)"
trap 'rm -f "$DEPLOY_STATUS_TMP" "$DEPLOY_STATUS_HDR"' EXIT

# Resolve the infra dir from THIS script's own location — absolute and
# CWD-independent. Do NOT honor a relative $INFRA_DIR override (#6595): the workflow
# exports INFRA_DIR=apps/web-platform/infra AND runs this step with
# working-directory=$INFRA_DIR, so the CWD is already the infra dir and a
# `cd apps/web-platform/infra` from there dies "No such file or directory" — which
# gates (if: success()) and thus SKIPS the SSH-provisioned apply leg that delivers
# fail2ban's ignoreip grant and every other remote-exec resource.
INFRA_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$INFRA_DIR"


# --- Expected origins: canonical sources, never a hardcoded private IP literal ------
# Piped `terraform console` prints only the LAST result (1.10.5 and 1.17.2, #13149), so both values ride ONE expression:
# web-1's private IP (deploy.; ssh. reads the jump holder's below) and the zot endpoint (registry., zot-registry.tf local.registry_endpoint). The answer
# is a JSON string holding a JSON array, so `fromjson` decodes it. `|| VAR=""`, not `|| true` inside the substitution: jq
# prints the first document before failing on trailing junk, and an unguarded failure would exit before the annotation.
# jq alone also accepts an extra element, a second document or an element ending in a newline, so the answer must equal
# the encoding rebuilt from the two values. CONSOLE_OUT is never printed; the annotation carries its rc and size instead.
# The tf-var terraform wrapper lives in scripts/lib/doppler-read.sh (#9294 PR-B, D-2): the bulk-inject shape inside a file
# that names the trio would sit as a permanent tier-a census row; the lib names no trio member.
CONSOLE_RC=0
CONSOLE_OUT=$(bash "$INFRA_DIR/../../../scripts/lib/doppler-read.sh" tf \
  console <<<'jsonencode([var.web_hosts["web-1"].private_ip, local.registry_endpoint])' 2>/dev/null) || CONSOLE_RC=$?
CONSOLE_BYTES=$(LC_ALL=C; printf '%s' "${#CONSOLE_OUT}")
[[ "$CONSOLE_RC" -eq 0 ]] || CONSOLE_OUT=""
WEB1_IP="$(jq -r 'fromjson[0]' <<<"$CONSOLE_OUT" 2>/dev/null)" || WEB1_IP=""
REGISTRY_ENDPOINT="$(jq -r 'fromjson[1]' <<<"$CONSOLE_OUT" 2>/dev/null)" || REGISTRY_ENDPOINT=""
CANONICAL="$(jq -cn --arg a "$WEB1_IP" --arg b "$REGISTRY_ENDPOINT" '[$a, $b] | tojson' 2>/dev/null)" || CANONICAL=""
if [[ ! "$WEB1_IP" =~ ^10\.0\.1\.[0-9]{1,3}$ || ! "$REGISTRY_ENDPOINT" =~ ^10\.0\.1\.[0-9]{1,3}:[0-9]{1,5}$ || "$CONSOLE_OUT" != "$CANONICAL" ]]; then
  # jq -r decodes \n, so control characters are replaced here: a raw newline could start a workflow command.
  echo "::error::could not resolve var.web_hosts[\"web-1\"].private_ip (got '${WEB1_IP//[[:cntrl:]]/?}') and local.registry_endpoint (got '${REGISTRY_ENDPOINT//[[:cntrl:]]/?}') via terraform console; one expression reads both, so either one can be the fault. Both empty means the read or its decode failed, not a value; both well formed means the answer was not exactly that two-value encoding (console rc=${CONSOLE_RC}, from doppler or terraform; ${CONSOLE_BYTES} bytes; terraform prints warnings on stdout, and one alone stops this read). Refusing to verify against an unknown origin — a blind check is worse than none."
  exit 1
fi

# --- The ssh. origin: the jump holder's address (#12867 J-a, J-8) ---------------------------------------------------
# tunnel.tf renders ssh. at local.jump_holder_private_ip (local.jump_holder indexed into the role map: a web host's
# private_ip, or the bastion's). Its own read, kept apart from the two-value read above so that read, its annotation
# and its checks are unchanged. Decoded as the FIRST JSON document only, then required to equal that one encoding, so
# a second document or trailing text reds; the holder's name comes from the committed local.jump_holder line
# (scripts/lib/jump-holder.sh). A local has no TF_VAR_ channel, so the console and the reader see the same value.
JUMP_RC=0
JUMP_OUT=$(bash "$INFRA_DIR/../../../scripts/lib/doppler-read.sh" tf \
  console <<<'local.jump_holder_private_ip' 2>/dev/null) || JUMP_RC=$?
JUMP_BYTES=$(LC_ALL=C; printf '%s' "${#JUMP_OUT}")
[[ "$JUMP_RC" -eq 0 ]] || JUMP_OUT=""
JUMP_IP="$(jq -rn 'input' <<<"$JUMP_OUT" 2>/dev/null)" || JUMP_IP=""
JUMP_CANONICAL="$(jq -cn --arg a "$JUMP_IP" '$a' 2>/dev/null)" || JUMP_CANONICAL=""
if [[ ! "$JUMP_IP" =~ ^10\.0\.1\.[0-9]{1,3}$ || "$JUMP_OUT" != "$JUMP_CANONICAL" ]]; then
  echo "::error::could not resolve local.jump_holder_private_ip (got '${JUMP_IP//[[:cntrl:]]/?}') via terraform console (console rc=${JUMP_RC}, from doppler or terraform; ${JUMP_BYTES} bytes). Refusing to verify the ssh. row against an unknown origin."
  exit 1
fi
# shellcheck source=scripts/lib/jump-holder.sh
source "$INFRA_DIR/../../../scripts/lib/jump-holder.sh"
JUMP_HOLDER="$(jump_holder_committed "$INFRA_DIR/../../.." 2>/dev/null)" || JUMP_HOLDER="<unreadable committed default>"

CF_API_TOKEN=$(doppler secrets get CF_API_TOKEN -p soleur -c prd_terraform --plain --raw 2>/dev/null || true)
[[ -n "$CF_API_TOKEN" ]] && echo "::add-mask::$CF_API_TOKEN"
if [[ -z "$CF_API_TOKEN" ]]; then
  # Fail CLOSED. A missing credential means the check did not run; treating that as a
  # pass is how a gate certifies silence.
  echo "::error::doppler read failed for CF_API_TOKEN — the ingress verification could NOT run. This is a gate failure, not a skip."
  exit 1
fi

# The tunnel the deploy./ssh./registry. CNAMEs point at, and ITS account (#12937). Both come from the
# TF outputs (tunnel.tf `cf_tunnel_id` / `cf_tunnel_account_id`, read off the `.web` resource dns.tf's
# CNAMEs reference), NOT from Doppler `CF_ACCOUNT_ID`: state says which tunnel the records route to, so
# a Doppler id flipped ahead of ADR-329's tunnel phase cannot point this check at another account.
TUNNEL_ID=$(terraform output -raw cf_tunnel_id 2>/dev/null || true)
TUNNEL_ACCOUNT_ID=$(terraform output -raw cf_tunnel_account_id 2>/dev/null || true)
if [[ ! "$TUNNEL_ID" =~ ^[0-9a-fA-F-]{36}$ ]]; then
  echo "::error::could not resolve the tunnel id from terraform output cf_tunnel_id (got '${TUNNEL_ID}'). This is a gate failure, not a skip."
  exit 1
fi
if [[ ! "$TUNNEL_ACCOUNT_ID" =~ ^[0-9a-f]{32}$ ]]; then
  echo "::error::could not resolve the tunnel account from terraform output cf_tunnel_account_id (got '${TUNNEL_ACCOUNT_ID}'). This is a gate failure, not a skip."
  exit 1
fi

# --- (a) Config plane: authoritative, vantage-free read-back ------------------------
# `--disable` FIRST (position is load-bearing: it aborts ~/.curlrc parsing, and a later
# position is too late), then `--noproxy '*'`. Without them a runner-level ~/.curlrc or an
# ALL_PROXY/HTTPS_PROXY variable redirects this request — bearer token intact — to a host
# of the attacker's choosing, with the destination URL below still reading correctly.
# The read itself is scripts/lib/tunnel-config-read.sh (T5, shared with DR-1's live ssh. read): the same transport,
# with its own xtrace refusal and bearer check. A failed transfer still exits with curl's own code.
if ! _bearer_ok "$CF_API_TOKEN"; then
  echo "::error::CF_API_TOKEN failed the token-shape check — the ingress verification could NOT run. This is a gate failure, not a skip."
  exit 1
fi
# shellcheck source=scripts/lib/tunnel-config-read.sh
source "$INFRA_DIR/../../../scripts/lib/tunnel-config-read.sh"
CFG_JSON="$(mktemp)"
trap 'rm -f "$DEPLOY_STATUS_TMP" "$DEPLOY_STATUS_HDR" "$CFG_JSON"' EXIT
CFG_RC=0
tunnel_config_read "$CFG_JSON" || CFG_RC=$?
CFG="$(cat "$CFG_JSON")"
if [[ "$CFG_RC" -ne 0 && "$CFG_RC" -ne 120 ]]; then
  exit "$CFG_RC"
fi

if [[ "$CFG_RC" -eq 120 ]]; then
  echo "::error::CF API configurations read failed — cannot verify the live ingress."
  jq -r '.errors // empty' <<<"$CFG" >&2 || true
  exit 1
fi

rc=0

# Universal assert, mirroring tunnel-origin-relative-ingress.test.sh's AC1: NO ingress
# rule may be connector-relative. An enumerated deploy./ssh. check passes while a NEW
# rule ships localhost:.
BAD=$(jq -r '[.result.config.ingress[]?
              | select((.service // "") | test("localhost|127\\.0\\.0\\.1"))
              | "  \(.hostname // "<catch-all>") -> \(.service)"] | .[]?' <<<"$CFG")
if [[ -n "$BAD" ]]; then
  echo "::error::LIVE tunnel config carries connector-relative ingress service(s) — the coin flip is back (ADR-114 I2, #6425/#6594):"
  printf '%s\n' "$BAD" >&2
  rc=1
fi

# Every rule whose hostname starts with the route is checked (joined), not the first match: a second
# rule after a compliant first makes `got` differ from `want` and reds (tunnel_config_route_services, T5).
n_checked=0
# deploy. is web-1's stunnel4 TLS 1.3 terminator on :9443, which forwards to webhook :9000 over loopback (#13782, ADR-346).
for pair in "deploy|https://${WEB1_IP}:9443" "ssh|ssh://${JUMP_IP}:22" "registry|tcp://${REGISTRY_ENDPOINT}"; do
  sub="${pair%%|*}"
  want="${pair#*|}"
  got=$(tunnel_config_route_services "$CFG_JSON" "$sub")
  n_checked=$((n_checked + 1))
  if [[ -z "$got" ]]; then
    echo "::error::live tunnel config has NO ingress rule for ${sub}. — the route is missing entirely."
    rc=1
  elif [[ "$got" != "$want" && "$sub" == ssh ]]; then
    echo "::error::live ssh. ingress service is '${got}', expected '${want}' (the jump holder ${JUMP_HOLDER}'s address, local.jump_holder_private_ip). The apply reported success but the edge is serving a different origin."
    rc=1
  elif [[ "$got" != "$want" ]]; then
    echo "::error::live ${sub}. ingress service is '${got}', expected '${want}'. The apply reported success but the edge is serving a different origin."
    rc=1
  else
    echo "ok: live ${sub}. ingress service == ${want}"
  fi
done
[[ "$n_checked" -eq 3 ]] || { echo "::error::internal: checked ${n_checked} routes, expected 3"; rc=1; }

# --- (a2) The deploy. hop's TLS posture (#13782 PR 2, Guard 1, CTO D1/D2) -----------------------------------------
# Every deploy. rule's originRequest, read through the one parser (tunnel_config_route_origin_request joins one value per
# rule, "<absent>" for a key the CF API omits). The connector must verify web-1's IP-SAN-only certificate against the
# pinned trust anchor: caPool exact, noTLSVerify absent or false, and NO TLS-name override (originServerName /
# httpHostHeader absent or empty: a name of deploy.<base> fails verification against that cert). Timeouts are
# availability, pinned in tunnel.tf by tunnel-origin-request-types.test.sh, not here. n_tls_checked is the floor: a
# block that runs zero checks reds instead of passing vacuously.
DEPLOY_CA_POOL="/etc/soleur/webhook-tls-ca.pem"
TLS_SPECS=("caPool|exact|${DEPLOY_CA_POOL}" "noTLSVerify|absent-or-false|" "originServerName|absent-or-empty|" "httpHostHeader|absent-or-empty|")
n_tls_checked=0
for spec in "${TLS_SPECS[@]}"; do
  key="${spec%%|*}"; rest="${spec#*|}"; mode="${rest%%|*}"; want="${rest#*|}"
  vals=""
  if ! vals=$(tunnel_config_route_origin_request "$CFG_JSON" deploy "$key"); then
    echo "::error::could not read live deploy. originRequest ${key} (the helper failed: an originRequest that is not an object?). Refusing to treat an unreadable TLS posture as a pass."
    rc=1
    continue
  fi
  n_tls_checked=$((n_tls_checked + 1))
  # One element per rule. The trailing newline makes "a," two elements and "" one, so an empty value is still judged.
  mapfile -t vals_arr < <(printf '%s\n' "$vals" | tr ',' '\n')
  bad=0
  for v in "${vals_arr[@]}"; do
    case "$mode" in
      exact) [[ "$v" == "$want" ]] || bad=1 ;;
      absent-or-false) [[ "$v" == "<absent>" || "$v" == "false" ]] || bad=1 ;;
      absent-or-empty) [[ "$v" == "<absent>" || -z "$v" ]] || bad=1 ;;
    esac
  done
  if [[ "$bad" -eq 0 ]]; then
    case "$mode" in
      exact) echo "ok: live deploy. originRequest ${key} == ${want} on every deploy. rule" ;;
      absent-or-false) echo "ok: live deploy. originRequest ${key} is absent or false on every deploy. rule" ;;
      absent-or-empty) echo "ok: live deploy. originRequest ${key} is absent or empty on every deploy. rule" ;;
    esac
  else
    case "$mode" in
      exact) echo "::error::live deploy. originRequest ${key} is '${vals//[[:cntrl:]]/?}', expected '${want}' on every deploy. rule: the connector would not verify web-1's stunnel certificate against the pinned trust anchor." ;;
      absent-or-false) echo "::error::live deploy. originRequest ${key} is '${vals//[[:cntrl:]]/?}', expected absent or false on every deploy. rule: verification off makes the 10.0.1.0/24 hop interceptable while the ledger says cert_verification on." ;;
      absent-or-empty) echo "::error::live deploy. originRequest ${key} is '${vals//[[:cntrl:]]/?}', expected absent or empty on every deploy. rule: web-1's certificate is IP-SAN-only, so a TLS-name override fails verification (502)." ;;
    esac
    rc=1
  fi
done
[[ "$n_tls_checked" -eq 4 ]] || { echo "::error::internal: ran ${n_tls_checked} deploy. TLS checks, expected 4"; rc=1; }
[[ "$rc" -eq 0 ]] || exit 1

# --- (b) Data plane: the pinned origin actually serves -------------------------------
# A clean config read-back does NOT prove the origin answers — this is the check that
# catches a correct-looking pin at a dead address.
# APP_DOMAIN_BASE arrives in the env, exported by the calling workflow step from the committed
# variables.tf derivation (scripts/derive-app-domain-base.sh) — never a runtime-store read: a
# planted value would redirect the credentialed probe traffic below (security-sentinel P1, #13006).
APP_DOMAIN_BASE="${APP_DOMAIN_BASE:?APP_DOMAIN_BASE unset - export it from scripts/derive-app-domain-base.sh (committed variables.tf is the only sanctioned source)}"
# The trio comes from the caller's env (the Tier-B loader step, #9294), never from prd_terraform.
WEBHOOK_SECRET="${WEBHOOK_DEPLOY_SECRET?Tier-B loader exported no WEBHOOK_DEPLOY_SECRET - see the Load infra credentials step source= line}"
CF_ACCESS_ID="${CF_ACCESS_CLIENT_ID?Tier-B loader exported no CF_ACCESS_CLIENT_ID - see the Load infra credentials step source= line}"
CF_ACCESS_SECRET="${CF_ACCESS_CLIENT_SECRET?Tier-B loader exported no CF_ACCESS_CLIENT_SECRET - see the Load infra credentials step source= line}"
[[ -n "$WEBHOOK_SECRET" ]] && echo "::add-mask::$WEBHOOK_SECRET"
[[ -n "$CF_ACCESS_SECRET" ]] && echo "::add-mask::$CF_ACCESS_SECRET"

HMAC=$(printf '' | HMAC_KEY="$WEBHOOK_SECRET" python3 -I -c 'import hashlib,hmac,os,sys;k=os.environb.get(b"HMAC_KEY");k or sys.exit(1);sys.stdout.write(hmac.new(k,sys.stdin.buffer.read(),hashlib.sha256).hexdigest())') || HMAC=""
if ! { _cfg_ok "$HMAC" && _cfg_ok "$CF_ACCESS_ID" && _cfg_ok "$CF_ACCESS_SECRET"; }; then
  echo "::error::a deploy-status credential (webhook HMAC, CF Access id or secret) failed the header-value check — the data-plane verification could NOT run. This is a gate failure, not a skip."
  exit 1
fi
HTTP_CODE="000"
# One deploy-status read: sets HTTP_CODE, the body in DEPLOY_STATUS_TMP and the headers in DEPLOY_STATUS_HDR.
deploy_status_probe() {
  # --disable/--noproxy as above (#7797): this call carries the webhook HMAC and both
  # CF Access client credentials.
  HTTP_CODE=$(curl --disable --noproxy '*' -s -o "$DEPLOY_STATUS_TMP" -D "$DEPLOY_STATUS_HDR" -w '%{http_code}' --max-time 15 --config - \
    "https://deploy.${APP_DOMAIN_BASE}/hooks/deploy-status" 2>/dev/null \
    < <(printf 'header = "X-Signature-256: sha256=%s"\nheader = "CF-Access-Client-Id: %s"\nheader = "CF-Access-Client-Secret: %s"\n' \
          "$HMAC" "$CF_ACCESS_ID" "$CF_ACCESS_SECRET") || echo "000")
}
for attempt in 1 2 3 4 5; do
  deploy_status_probe
  [[ "$HTTP_CODE" == "200" ]] && break
  # Retrying a REACHABILITY probe is sound — the CF edge propagates a new config
  # asynchronously. This is NOT the #6594 retry defect: that loop retried a CONTENT
  # assert across independent connector selections, so it passed if ANY host matched
  # (any-of-3). Here every attempt targets the same pinned origin, so retrying can
  # only absorb propagation latency — it cannot launder a wrong origin into a pass.
  echo "attempt ${attempt}: HTTP ${HTTP_CODE} (edge may still be propagating; retrying in 6s)"
  sleep 6
done

# (#13782 D13) Liveness AFTER the connector has picked up the new config. The first 200 above can still be served by the
# connector's previous config (the old http :9000 rule), because cloudflared applies a remote config push
# asynchronously. So: wait 60s, then require 3 consecutive 200s about 10s apart. A new config that cannot verify web-1's
# certificate then 502s here instead of hiding behind an early 200. This proves liveness after pickup, NOT the TLS path:
# a connector that REJECTED the push keeps the old rule and still answers 200. Only the post-merge peer_sessions
# readback (SOLEUR_WEBHOOK_TLS_HEALTH, D12) proves the connector reaches web-1 over :9443.
if [[ "$HTTP_CODE" == "200" ]]; then
  sleep 60
  for check in 1 2 3; do
    deploy_status_probe
    if [[ "$HTTP_CODE" != "200" ]]; then
      echo "post-pickup check ${check}/3: deploy-status HTTP ${HTTP_CODE} (after the 60s pickup wait; not retried)"
      break
    fi
    echo "ok: post-pickup check ${check}/3: deploy-status HTTP 200"
    [[ "$check" -eq 3 ]] || sleep 10
  done
fi

if [[ "$HTTP_CODE" != "200" ]]; then
  # SOLEUR_TUNNEL_VERIFY (Ruled by CTO agent, 2026-11-19): name the MEASURED cause before failing.
  # The data plane cannot tell "no connector" from "dead origin" (both are an edge 5xx), the control plane
  # can: read the tunnel's connector census (the same classifier the scheduled census uses). No pass path
  # is added at zero connectors — a dead connector on a future apply must stay red.
  # shellcheck source=scripts/tunnel-connector-census.sh
  source "${INFRA_DIR}/../../../scripts/tunnel-connector-census.sh"
  CONN_RESP=$(curl --disable --noproxy '*' -sS --max-time 20 -w '\n%{http_code}' --config - \
    "https://api.cloudflare.com/client/v4/accounts/${TUNNEL_ACCOUNT_ID}/cfd_tunnel/${TUNNEL_ID}/connections" \
    < <(printf 'header = "Authorization: Bearer %s"\n' "$CF_API_TOKEN") 2>/dev/null || printf '\n000')
  read -r CENSUS CONNS <<<"$(classify_connector_census "$(tail -1 <<<"$CONN_RESP")" "$(sed '$d' <<<"$CONN_RESP")")"
  case "$CENSUS" in
    zero_connectors) VERIFY_CAUSE="no-connector" ;;
    # A connector is up. Access's own refusal carries its stamp (cf-access-aud/-domain) or redirects to its login: the
    # predicate scripts/check-cloudflare-token-drift.sh uses. An unstamped 403 is web-1's webhook (hooks.json HMAC rule).
    # under_expected (#12867 C-a, F7) is live connectors, fewer than the holders: a connector is up all the same. This
    # read passes no expected value (the census job pages the count); it only asks whether anything is serving.
    ok|multi_connector|under_expected)
      if grep -qiE '^cf-access-(aud|domain):' "$DEPLOY_STATUS_HDR" 2>/dev/null \
         || { [[ "$HTTP_CODE" == 30? ]] && grep -qiE '^location:.*(cloudflareaccess\.com|/cdn-cgi/access/)' "$DEPLOY_STATUS_HDR" 2>/dev/null; }; then
        VERIFY_CAUSE="access-refused"
      elif [[ "$HTTP_CODE" == "403" ]]; then VERIFY_CAUSE="origin-refused"
      else VERIFY_CAUSE="origin-not-serving"; fi ;;
    # census_unavailable, or any verdict this script does not know: nothing was measured.
    *) VERIFY_CAUSE="connections-unreadable"; CONNS="unknown" ;;
  esac
  echo "SOLEUR_TUNNEL_VERIFY cause=${VERIFY_CAUSE} tunnel=${TUNNEL_ID} connections=${CONNS}"
  [[ -n "${GITHUB_OUTPUT:-}" ]] && echo "cause=${VERIFY_CAUSE}" >> "$GITHUB_OUTPUT"
  # Each cause gets its own annotation; only origin-not-serving blames the origin and prescribes the pin revert.
  # The annotations do not repeat the SOLEUR_TUNNEL_VERIFY prefix, so the runbook grep finds exactly one line.
  # The operator-facing diagnostic command is assembled with quote concatenation so this trio-naming file
  # does not itself carry the census's bulk prd_terraform read shape; the printed command remains exact.
  DOPPLER_RUN_PRD_TF='dop''pler run -p soleur -c prd_terraform --'
  case "$VERIFY_CAUSE" in
    no-connector)
      echo "::error::Tunnel verify (no-connector): tunnel ${TUNNEL_ID} has 0 connections, so nothing serves deploy./ssh./registry. The Terraform apply itself landed. Remedy: re-bake the connector host: gh workflow run apply-web-platform-infra.yml -f apply_target=web-host-replace -f web_host_key=web-2 -f confirm=REPLACE-web-2"
      if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
        cat >> "$GITHUB_STEP_SUMMARY" <<SUMMARY
**Tunnel verify: no connector.** Tunnel \`${TUNNEL_ID}\` has 0 connections, so deploy./ssh./registry. have nothing behind them. This is EXPECTED on the first apply after the tunnel moved account, before the connector host is re-born with its token (\`web-host-replace web-2\`). Any other apply that reports it means the connector is down, which is a real outage.
SUMMARY
      fi
      ;;
    connections-unreadable)
      echo "::error::Tunnel verify (connections-unreadable): deploy.${APP_DOMAIN_BASE}/hooks/deploy-status returned HTTP ${HTTP_CODE} and the tunnel's connection count could not be read, so neither the connector nor the origin was measured. Re-read the census: gh workflow run scheduled-inngest-health.yml"
      ;;
    access-refused)
      echo "::error::Tunnel verify (access-refused): deploy-status answered HTTP ${HTTP_CODE} with Cloudflare Access's stamp (a cf-access-* header or a redirect to its login) and ${CONNS} live connector(s); the origin was not reached. Probe each Access pair: ${DOPPLER_RUN_PRD_TF} bash scripts/check-cloudflare-token-drift.sh (run from the repository root)"
      ;;
    origin-refused)
      echo "::error::Tunnel verify (origin-refused): deploy-status answered HTTP 403 with no Cloudflare Access stamp and ${CONNS} live connector(s), so Access admitted the request and web-1's webhook refused its X-Signature-256 (hooks.json answers 403 on an HMAC mismatch). Check WEBHOOK_DEPLOY_SECRET parity: ${DOPPLER_RUN_PRD_TF} bash scripts/check-deploy-script-parity.sh --status-only (run from the repository root)"
      ;;
    *)
      cat >&2 <<EOF
::error::deploy.${APP_DOMAIN_BASE}/hooks/deploy-status returned HTTP ${HTTP_CODE} after the ingress pin — the pinned origin ${WEB1_IP}:9443 (stunnel4 TLS terminator -> webhook :9000 over loopback) is NOT serving. The management plane is down.
CF's edge-generated 502 does not name the origin it failed to reach, so check, in order:
  1. web-1's private NIC is up and holds ${WEB1_IP} (a fresh boot can serve ingress before the NIC converges — ADR-114:210-213; #6557 documents attaches that land while the guest never configures the address).
  2. The terminator is healthy: the latest SOLEUR_WEBHOOK_TLS_HEALTH row in Better Stack (tls13_ok=1, listener=1), and no SOLEUR_WEBHOOK_TLS_REFUSED row.
  3. The connector can verify it: /etc/soleur/webhook-tls-ca.pem exists on the connector host and matches the certificate web-1 serves (a missing or wrong anchor 502s every deploy. request after pickup).
  4. webhook.service is running and bound to 0.0.0.0:9000 behind the terminator.
Recovery: revert the ingress pin and merge. tunnel.tf applies via the Cloudflare API, NOT through the deploy. tunnel, so the revert lands even with deploy. and ssh. both dead.
EOF
      ;;
  esac
  cat "$DEPLOY_STATUS_TMP" >&2 2>/dev/null || true
  exit 1
fi

echo "ok: deploy.${APP_DOMAIN_BASE} is serving from the pinned origin (host_id=$(jq -r '.host_id // "unknown"' "$DEPLOY_STATUS_TMP" 2>/dev/null || echo unknown))"
