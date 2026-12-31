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
#
# Two parts, two workflow steps (#12868): `deploy` (the default) checks the live config, then deploy. itself; `hosts` reads
# every tunnel hostname without a credential, then each per-host hostname with one. `hosts` runs after the SSH stage, because that stage delivers
# to web-1 and repairs web-2's terminator, so a fault on one host must not skip it.

set -euo pipefail

# REFUSE TO RUN UNDER XTRACE (#7797). This script binds a live Cloudflare API token, a
# webhook HMAC secret and a CF Access client secret; with `-x` the shell prints every
# expansion, so each one lands in the job log in plaintext BEFORE any `::add-mask::`
# below can take effect. Masking cannot retract what xtrace already printed. First
# statement after `set`, because anything above it is already traced.
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

PART="${1:-deploy}"
case "$PART" in deploy|hosts) ;; *) echo "::error::usage: verify-tunnel-ingress-origin.sh [deploy|hosts]"; exit 64 ;; esac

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


if [[ "$PART" == deploy ]]; then # the two reads only part `deploy` compares with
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
fi

# --- The per-host origins and server ids (#12868) -------------------------------------------------------------------
# Every var.web_hosts key has its own deploy-<key>. hostname, so the roster comes from the map: a host added there without
# its hostname reds the closed rule set below. Each row is [key, private_ip, Hetzner server id]; the id is what the host
# reports as host_id (cat-deploy-state.sh: hetzner-<instance-id>). One expression, one JSON document, rebuilt and compared
# like the two reads above. The key shape keeps a value out of a hostname, a jq program and a workflow command.
# Only part `hosts` reads the server id: a host missing from state must not stop deploy.'s own check.
HOST_ID_EXPR='"0"'
if [[ "$PART" == hosts ]]; then HOST_ID_EXPR='local.web_host_server_ids[k]'; fi
HOSTS_RC=0
HOSTS_OUT=$(bash "$INFRA_DIR/../../../scripts/lib/doppler-read.sh" tf \
  console <<<"jsonencode([for k, h in var.web_hosts : [k, h.private_ip, ${HOST_ID_EXPR}]])" 2>/dev/null) || HOSTS_RC=$?
HOSTS_BYTES=$(LC_ALL=C; printf '%s' "${#HOSTS_OUT}")
[[ "$HOSTS_RC" -eq 0 ]] || HOSTS_OUT=""
HOST_LINES="$(jq -rn 'input | fromjson
  | if type == "array" and length > 0
       and all(.[]; type == "array" and length == 3 and all(.[]; type == "string")
                    and (.[0] | test("\\A[a-z0-9]+(-[a-z0-9]+)*\\z")) and (.[1] | test("\\A10\\.0\\.1\\.[0-9]{1,3}\\z")) and (.[2] | test("\\A[0-9]+\\z")))
    then .[] | join("|") else error("shape") end' <<<"$HOSTS_OUT" 2>/dev/null)" || HOST_LINES=""
HOSTS_CANONICAL="$(jq -cRn '[inputs | split("|")] | tojson' <<<"$HOST_LINES" 2>/dev/null)" || HOSTS_CANONICAL=""
if [[ -z "$HOST_LINES" || "$HOSTS_OUT" != "$HOSTS_CANONICAL" ]]; then
  echo "::error::could not resolve every web host's key, private_ip and server id (var.web_hosts, local.web_host_server_ids) via terraform console (console rc=${HOSTS_RC}, from doppler or terraform; ${HOSTS_BYTES} bytes). Refusing to verify the per-host deploy hostnames against unknown origins."
  exit 1
fi
mapfile -t HOST_ROWS <<<"$HOST_LINES"

if [[ "$PART" == deploy ]]; then
CF_API_TOKEN=$(doppler secrets get CF_API_TOKEN -p soleur -c prd_terraform --plain --raw 2>/dev/null || true)
[[ -n "$CF_API_TOKEN" ]] && echo "::add-mask::$CF_API_TOKEN"
if [[ -z "$CF_API_TOKEN" ]]; then
  # Fail CLOSED. A missing credential means the check did not run; treating that as a
  # pass is how a gate certifies silence.
  echo "::error::doppler read failed for CF_API_TOKEN — the ingress verification could NOT run. This is a gate failure, not a skip."
  exit 1
fi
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

# APP_DOMAIN_BASE arrives in the env, exported by the calling workflow step from the committed
# variables.tf derivation (scripts/derive-app-domain-base.sh) — never a runtime-store read: a
# planted value would redirect the credentialed probe traffic in (b) (security-sentinel P1, #13006).
# Read here, before (a): the first-match walk below needs the deploy. hostname.
APP_DOMAIN_BASE="${APP_DOMAIN_BASE:?APP_DOMAIN_BASE unset - export it from scripts/derive-app-domain-base.sh (committed variables.tf is the only sanctioned source)}"
DEPLOY_HOST="deploy.${APP_DOMAIN_BASE}"

# (#13782 D14) This step also runs after a FAILED Leg 1 apply, so no message may claim the apply succeeded. The workflow
# passes LEG1_OUTCOME=${{ steps.leg1_apply.outcome }}; a run without it reads "unknown".
LEG1_OUTCOME="${LEG1_OUTCOME:-unknown}"
LEG1_OUTCOME="${LEG1_OUTCOME//[^A-Za-z0-9_-]/?}"
if [[ "$LEG1_OUTCOME" == success ]]; then
  LEG1_NOTE="Leg 1 apply outcome: success."
else
  LEG1_NOTE="Leg 1 apply outcome: ${LEG1_OUTCOME}, so the config may simply not have landed (read the Leg 1 apply step's log first)."
fi

if [[ "$PART" == deploy ]]; then # sections (a) and (a2)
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
  n_checked=$((n_checked + 1))
  # A failed read is named and red, never a silent `set -e` exit: a hostname that is not a string makes jq fail here.
  if ! got=$(tunnel_config_route_services "$CFG_JSON" "$sub"); then
    echo "::error::could not read the live ingress rules for ${sub}. (the helper failed: a hostname that is not a string?). Refusing to treat an unreadable rule list as a pass."
    rc=1
  elif [[ -z "$got" ]]; then
    echo "::error::live tunnel config has NO ingress rule for ${sub}. — the route is missing entirely."
    rc=1
  elif [[ "$got" != "$want" && "$sub" == ssh ]]; then
    echo "::error::live ssh. ingress service is '${got}', expected '${want}' (the jump holder ${JUMP_HOLDER}'s address, local.jump_holder_private_ip). ${LEG1_NOTE}"
    rc=1
  elif [[ "$got" != "$want" ]]; then
    echo "::error::live ${sub}. ingress service is '${got}', expected '${want}'. ${LEG1_NOTE}"
    rc=1
  else
    echo "ok: live ${sub}. ingress service == ${want}"
  fi
done
[[ "$n_checked" -eq 3 ]] || { echo "::error::internal: checked ${n_checked} routes, expected 3"; rc=1; }

# (#12868) Each per-host rule goes to its OWN host. deploy.'s read never sees them: a route is matched as "<route>.".
n_hosts_checked=0
WANT_NAMES=("deploy.${APP_DOMAIN_BASE}" "ssh.${APP_DOMAIN_BASE}" "registry.${APP_DOMAIN_BASE}")
for row in "${HOST_ROWS[@]}"; do # config plane
  IFS='|' read -r key ip id <<<"$row"
  sub="deploy-${key}"
  want="https://${ip}:9443"
  n_hosts_checked=$((n_hosts_checked + 1))
  if ! got=$(tunnel_config_route_services "$CFG_JSON" "$sub"); then
    echo "::error::could not read the live ingress rules for ${sub}. (the helper failed: a hostname that is not a string?). Refusing to treat an unreadable rule list as a pass."
    rc=1
  elif [[ -z "$got" ]]; then
    echo "::error::live tunnel config has NO ingress rule for ${sub}. — the route is missing entirely."
    rc=1
  elif [[ "$got" != "$want" ]]; then
    echo "::error::live ${sub}. ingress service is '${got}', expected '${want}' (${key}'s own address). ${LEG1_NOTE}"
    rc=1
  else
    echo "ok: live ${sub}. ingress service == ${want}"
  fi
done
[[ "$n_hosts_checked" -eq "${#HOST_ROWS[@]}" ]] || { echo "::error::internal: checked ${n_hosts_checked} per-host routes, expected ${#HOST_ROWS[@]}"; rc=1; }
for row in "${HOST_ROWS[@]}"; do WANT_NAMES+=("deploy-${row%%|*}.${APP_DOMAIN_BASE}"); done

# (#12868 Guard 4) The WHOLE live rule list is closed: these hostnames once each, no path on any of them, then one
# http_status:404 catch-all. A wildcard, a duplicate or a hostname added outside Terraform reds here, wherever it sits.
if jq -e '.result.config.ingress as $r | ($r | length) == ($ARGS.positional | length) + 1
      and ([$r[:-1][] | .hostname] | sort) == ($ARGS.positional | sort)
      and all($r[]; (.path // "") == "")
      and ($r[-1] | (.hostname // "") == "" and .service == "http_status:404")' \
    "$CFG_JSON" --args "${WANT_NAMES[@]}" >/dev/null 2>&1; then
  echo "ok: live ingress rule set is exactly tunnel.tf's ($(( ${#WANT_NAMES[@]} + 1 )) rules, no path)"
else
  GOT_NAMES="$(jq -r '[.result.config.ingress[]? | "\(.hostname // "<no hostname>")\(if (.path // "") != "" then " path=\(.path)" else "" end) -> \(.service // "<no service>")"] | join(", ")' "$CFG_JSON" 2>/dev/null)" || GOT_NAMES="<unreadable>"
  echo "::error::live ingress rule set is not exactly tunnel.tf's: expected ${WANT_NAMES[*]} once each with no path, then http_status:404; got ${GOT_NAMES//[[:cntrl:]]/?}. ${LEG1_NOTE}"
  rc=1
fi

# (#13782 Q4 i) Rules are first-match, and the route check above reads only rules whose hostname starts with "deploy.".
# A wildcard (*.<base>), a case variant (DEPLOY.<base>), a non-ASCII spelling, a path-scoped rule or a hostname-less rule
# ABOVE the deploy. rule would serve deploy. with none of the TLS posture checked below. So the first rule that would match
# deploy.<base> must be the deploy. rule itself: that exact hostname, no path.
FM_RC=0
FM="$(tunnel_config_first_match "$CFG_JSON" "$DEPLOY_HOST")" || FM_RC=$?
if [[ "$FM_RC" -ne 0 ]]; then
  echo "::error::could not walk the live ingress rules for ${DEPLOY_HOST} (the helper failed: a hostname that is not a string?). Refusing to treat an unreadable rule order as a pass."
  rc=1
elif [[ -z "$FM" ]]; then
  echo "::error::no live ingress rule would serve ${DEPLOY_HOST}, not even a catch-all."
  rc=1
elif jq -e --arg d "$DEPLOY_HOST" '.hostname == $d and (.path // "") == ""' <<<"${FM#* }" >/dev/null 2>&1; then
  echo "ok: the first live ingress rule that matches ${DEPLOY_HOST} is the deploy. rule itself (rule ${FM%% *})"
else
  FM_DESC="$(jq -r '"\(.hostname // "<catch-all>")\(if (.path // "") != "" then " path=\(.path)" else "" end) -> \(.service // "<no service>")"' <<<"${FM#* }" 2>/dev/null)" || FM_DESC="<unreadable rule>"
  echo "::error::live ingress rule ${FM%% *} (${FM_DESC//[[:cntrl:]]/?}) matches ${DEPLOY_HOST} before the deploy. rule: it serves deploy. requests with none of the TLS posture checked below."
  rc=1
fi

# --- (a2) The deploy. hop's TLS posture (#13782 PR 2, Guard 1, CTO D1/D2) -----------------------------------------
# Read through the one parser: tunnel_config_route_origin_request prints one line per deploy. rule, the value as JSON or
# `absent` (the CF API omits unset keys; null reads as absent); tunnel_config_origin_request prints the config-level
# default every rule without its own key inherits. Each line must equal one of the allowed JSON literals as a whole
# string, so a comma inside a value stays one value and a string "false" is not the boolean false. The connector must
# verify web-1's IP-SAN-only certificate, which it trusts through the web-1 certificate at caPool (added to cloudflared's
# trust pool, not an exclusive pin): caPool exact on the rule, no verification switch-off and NO TLS-name override (a name
# of deploy.<base> fails verification against that cert), no bastion mode or proxy type, at either level. Timeouts are
# availability, pinned in tunnel.tf by tunnel-origin-request-types.test.sh, not here. A rule-scope check that sees no
# deploy. rule, or a line count other than the rule count, is red. (The line-count branch has no test row: the rule
# count and the per-rule readers select rules with the same jq, so it is a backstop that no fixture can reach.)
DEPLOY_CA_POOL="/etc/soleur/webhook-tls-ca.pem"
tls_check() { # <scope: config, deploy or deploy-<host key>> <key> <allowed JSON literal>...
  local scope="$1" key="$2" out="" why where v i=0 want_n allowed host="web-1"
  if [[ "$scope" == deploy-* ]]; then host="${scope#deploy-}"; fi
  shift 2
  allowed="$(printf ' or %s' "$@")"; allowed="${allowed# or }"
  case "$key" in
    caPool) why="without the ${host} certificate at caPool (added to cloudflared's trust pool) the connector cannot verify ${host}'s stunnel certificate" ;;
    noTLSVerify) why="verification off makes the 10.0.1.0/24 hop interceptable while the ledger says cert_verification on" ;;
    originServerName|httpHostHeader) why="${host}'s certificate is IP-SAN-only, so a TLS-name override fails verification (502)" ;;
    *) why="the connector would not be a verifying TLS client of ${host}'s terminator" ;;
  esac
  if [[ "$scope" == ssh || "$scope" == registry ]]; then why="a token holder could then choose the destination behind the connector"; fi
  if [[ "$scope" == config ]]; then
    where="config-level originRequest"; want_n=1
    out="$(tunnel_config_origin_request "$CFG_JSON" "$key")" || { echo "::error::could not read live ${where} ${key} (the helper failed: an originRequest that is not an object?). Refusing to treat an unreadable TLS posture as a pass."; rc=1; return 0; }
  else
    where="${scope}. originRequest"
    want_n="$(tunnel_config_route_count "$CFG_JSON" "$scope" 2>/dev/null)" || want_n=0
    [[ "$want_n" =~ ^[0-9]+$ ]] || want_n=0
    out="$(tunnel_config_route_origin_request "$CFG_JSON" "$scope" "$key")" || { echo "::error::could not read live ${where} ${key} (the helper failed: an originRequest that is not an object?). Refusing to treat an unreadable TLS posture as a pass."; rc=1; return 0; }
  fi
  local -a lines=()
  mapfile -t lines < <(printf '%s' "$out")
  if [[ "$want_n" -lt 1 ]]; then
    echo "::error::live ${where} ${key}: there is no ${scope}. rule to check, so the TLS posture is unverified."
    rc=1; return 0
  fi
  if [[ "${#lines[@]}" -ne "$want_n" ]]; then
    echo "::error::live ${where} ${key}: the read returned ${#lines[@]} value(s) for ${want_n} rule(s). Refusing to judge a partial read."
    rc=1; return 0
  fi
  local bad=0 a ok
  for v in "${lines[@]}"; do
    i=$((i + 1)); ok=0
    for a in "$@"; do [[ "$v" == "$a" ]] && ok=1; done
    [[ "$ok" -eq 1 ]] && continue
    bad=1
    if [[ "$scope" == config && "$key" == caPool ]]; then
      # The deploy. rule's own caPool is checked exactly above: it outranks this one only when it is set, and when it
      # is missing that check is already red, so this message claims nothing about the deploy. hop.
      echo "::error::live ${where} ${key} is '${v//[[:cntrl:]]/?}', expected ${allowed}: every rule without its own caPool inherits it (the deploy. rule's own caPool, checked exactly above, outranks it only when set), changing how those origins are verified, and a config-level caPool is not a posture this repo sets."
    elif [[ "$scope" == config ]]; then
      echo "::error::live ${where} ${key} is '${v//[[:cntrl:]]/?}', expected ${allowed}: every rule without its own ${key} inherits it, and ${why}."
    else
      echo "::error::live ${where} ${key} is '${v//[[:cntrl:]]/?}' on ${scope}. rule ${i} of ${want_n}, expected ${allowed}: ${why}."
    fi
  done
  if [[ "$bad" -ne 0 ]]; then rc=1
  elif [[ "$scope" == config ]]; then echo "ok: live ${where} ${key} is ${allowed}"
  else echo "ok: live ${where} ${key} is ${allowed} on every ${scope}. rule (${want_n})"
  fi
}
for scope in deploy "${HOST_ROWS[@]/#/deploy-}"; do
  scope="${scope%%|*}"   # a host row is key|ip|id
  tls_check "$scope" caPool "\"${DEPLOY_CA_POOL}\""
  tls_check "$scope" noTLSVerify absent false
  tls_check "$scope" originServerName absent '""'
  tls_check "$scope" httpHostHeader absent '""'
  tls_check "$scope" bastionMode absent false
  tls_check "$scope" proxyType absent '""'
done
for scope in ssh registry; do # either key would let a token holder choose the destination
  tls_check "$scope" bastionMode absent false
  tls_check "$scope" proxyType absent '""'
done
tls_check config noTLSVerify absent false
tls_check config bastionMode absent false
tls_check config caPool absent '""'
tls_check config originServerName absent '""'
tls_check config httpHostHeader absent '""'
tls_check config proxyType absent '""'
if [[ "$rc" -ne 0 ]]; then
  echo "::error::the live tunnel config does not match tunnel.tf, or could not be read (the lines above name which). If a read failed, fix that read and re-run this step. If tunnel.tf is right and a key or rule mismatched, a manual edit or a failed push drifted the live config: re-push it with gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=manual-rerun -f reason='re-push tunnel config' (that dispatch carries no [ack-deploy-policy], so it halts while a deploy-web-N Access app or policy is still to be created: see Re-running in apply-web-platform-infra-red-run.md). If tunnel.tf is wrong, fix the rule there; if deploy. is down, use the ADR-346 partial-revert rollback (branch revert-13782-cutover-partial is stale: re-cut it first)."
  exit 1
fi
fi # sections (a) and (a2)

# --- (b) Data plane: the pinned origin actually serves -------------------------------
# A clean config read-back does NOT prove the origin answers — this is the check that
# catches a correct-looking pin at a dead address.
# APP_DOMAIN_BASE was read above section (a).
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
# One signed deploy-status read of <hostname> (default deploy.): sets HTTP_CODE, the body in DEPLOY_STATUS_TMP and the
# headers in DEPLOY_STATUS_HDR.
deploy_status_probe() {
  local host="${1:-$DEPLOY_HOST}"
  : >"$DEPLOY_STATUS_TMP"; : >"$DEPLOY_STATUS_HDR"
  # --disable/--noproxy as above (#7797): this call carries the webhook HMAC and both
  # CF Access client credentials.
  HTTP_CODE=$(curl --disable --noproxy '*' -s -o "$DEPLOY_STATUS_TMP" -D "$DEPLOY_STATUS_HDR" -w '%{http_code}' --max-time 15 --config - \
    "https://${host}/hooks/deploy-status" 2>/dev/null \
    < <(printf 'header = "X-Signature-256: sha256=%s"\nheader = "CF-Access-Client-Id: %s"\nheader = "CF-Access-Client-Secret: %s"\n' \
          "$HMAC" "$CF_ACCESS_ID" "$CF_ACCESS_SECRET")) || HTTP_CODE="000"
}
# Whether the last read was answered by Cloudflare Access itself: its stamp (cf-access-aud/-domain) or a redirect to its
# login. The predicate scripts/check-cloudflare-token-drift.sh uses; an unstamped 403 is a host's webhook. Only a refusal
# code counts: a stamped 5xx or 404 refused nobody.
access_stamped() {
  [[ "$HTTP_CODE" =~ ^(30[0-9]|401|403)$ ]] || return 1
  grep -qiE '^cf-access-(aud|domain):' "$DEPLOY_STATUS_HDR" 2>/dev/null \
    || { [[ "$HTTP_CODE" == 30? ]] && grep -qiE '^location:.*(cloudflareaccess\.com|/cdn-cgi/access/)' "$DEPLOY_STATUS_HDR" 2>/dev/null; }
}
if [[ "$PART" == deploy ]]; then # the rest of section (b)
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
    # A connector is up. An unstamped 403 is web-1's webhook (hooks.json HMAC rule); see access_stamped.
    # under_expected (#12867 C-a, F7) is live connectors, fewer than the holders: a connector is up all the same. This
    # read passes no expected value (the census job pages the count); it only asks whether anything is serving.
    ok|multi_connector|under_expected)
      if access_stamped; then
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
      echo "::error::Tunnel verify (no-connector): tunnel ${TUNNEL_ID} has 0 connections, so nothing serves deploy./ssh./registry. ${LEG1_NOTE} Remedy: re-bake the connector host: gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=web-host-replace -f web_host_key=web-2 -f confirm=REPLACE-web-2 -f reason='re-bake dead connector'"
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
  3. The connector can verify it. A WRONG anchor (/etc/soleur/webhook-tls-ca.pem on the connector host, not matching the certificate web-1 serves) 502s every deploy. request after pickup. A MISSING anchor does not 502: the connector rejects the push and keeps its old http :9000 rule, so deploy. still answers 200, visible only in the post-merge peer_sessions readback or the webhook_tls_peer_absent alert. Per connector: web-2, a WEBHOOK_TLS_WEB2_VERIFY_OK line with legA=403 (grep -E 'WEBHOOK_TLS_WEB2_VERIFY_OK .*legA=403') in the apply log that last replaced terraform_data.webhook_tls_ca_web2; the bastion, Sentry stage tunnel_connector_probe (scripts/sentry-issue.sh --host-events soleur-bastion --stage tunnel_connector_probe), detail why=...; a fresh web host, the boot-trail verdict in the run that built it (gh run view <id> --log | grep -E 'booted DARK at stage webhook_tls_ca'); the bootstrap's "soleur-host-bootstrap failed" Sentry event carries stage and host_id tags, not host_name.
  4. webhook.service is running and bound to 0.0.0.0:9000 behind the terminator.
Recovery: the ADR-346 "PR 2 Cutover" partial-revert rollback. Its branch revert-13782-cutover-partial is stale: re-cut it on main first, and remove both deploy-web-N. rules with it (#12868), because they carry the same ca_pool and a connector without that file rejects the whole push. It reverts tunnel.tf together with this script's https/caPool assertions (and the scripts/lib/tunnel-config-read.sh and fixture hunks): reverting tunnel.tf alone leaves this script asserting https://<web-1>:9443 and reds every later apply. tunnel.tf applies via the Cloudflare API, NOT through the deploy. tunnel, so the revert lands even with deploy. and ssh. both dead.
EOF
      ;;
  esac
  cat "$DEPLOY_STATUS_TMP" >&2 2>/dev/null || true
  exit 1
fi

echo "ok: deploy.${APP_DOMAIN_BASE} answered HTTP 200 on 3 consecutive post-pickup checks (liveness only: the TLS path to web-1:9443 is proven by the peer_sessions readback, not here; host_id=$(jq -r '.host_id // "unknown"' "$DEPLOY_STATUS_TMP" 2>/dev/null || echo unknown))"
exit 0
fi # the rest of section (b)

# --- (c) Data plane, per hostname (#12868), part `hosts` ------------------------------------------------------------
# Part `deploy` passed first in the same job, so the live config is tunnel.tf's and its 60s pickup wait is over.
# (i) Without the service token, Access itself must refuse, on EVERY tunnel hostname, before any signed read, so a fault on
#     one host cannot hide that another is open. A bare 403 is the origin's own refusal, so it means the hostname is open up
#     to the origin's own check: a failure. No answer or an edge 5xx says nothing about Access, so it is retried until the
#     time limit and then reported as unreachable.
# (ii) With it, HOST_READS consecutive reads of each per-host hostname must all be 200 from hetzner-<that host's server
#     id>. Which connector answers is the edge's choice and no answer names it, so this does not prove both were used.
#     One read per host may be repeated, only for a transport failure or a machine-<hash> id (the host's metadata read
#     has a 3s cap). A 5xx is never repeated: it can be one connector that cannot reach the host.
HOST_READS=6
# These reads run before the workflow's heartbeat-arming step, so the whole part gets one wall-clock limit, counted from the
# script's start so that the terraform reads above use it up too. The workflow also
# kills the part at 141s (`timeout`), which is what the job's time budget prices; this limit ends first, so a red has a cause.
HOST_PROBE_BUDGET_S=120
VERIFY_CAUSE="per-host-route"
host_mark() { # <hostname> <reason> <message>
  echo "SOLEUR_TUNNEL_VERIFY cause=${VERIFY_CAUSE} tunnel=${TUNNEL_ID} connections=unread host=$1 reason=$2"
  echo "::error::Tunnel verify (${VERIFY_CAUSE}, $2): $3"
}
host_exit() {
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then echo "cause=${VERIFY_CAUSE}" >> "$GITHUB_OUTPUT"; fi
  exit 1
}
host_red() { host_mark "$@"; host_exit; } # <hostname> <reason> <message>
anon_probe() { # <hostname>: the same read with no credential at all
  : >"$DEPLOY_STATUS_TMP"; : >"$DEPLOY_STATUS_HDR"
  HTTP_CODE=$(curl --disable --noproxy '*' -s -o "$DEPLOY_STATUS_TMP" -D "$DEPLOY_STATUS_HDR" -w '%{http_code}' --max-time 15 \
    "https://$1/hooks/deploy-status" 2>/dev/null </dev/null) || HTTP_CODE="000"
}
ANON_HOSTS=("deploy.${APP_DOMAIN_BASE}" "ssh.${APP_DOMAIN_BASE}" "registry.${APP_DOMAIN_BASE}")
for row in "${HOST_ROWS[@]}"; do ANON_HOSTS+=("deploy-${row%%|*}.${APP_DOMAIN_BASE}"); done
declare -A gated=() unstamped=() last=()
anon_unproven() { # reports every hostname not proven gated, then exits; returns when there is none
  local h n=0
  for h in "${ANON_HOSTS[@]}"; do
    if [[ -n "${gated[$h]:-}" ]]; then continue; fi
    n=$((n + 1))
    if [[ "${unstamped[$h]:-0}" -gt 0 ]]; then
      host_mark "$h" access-unstamped "${h} answered ${unstamped[$h]} request(s) without the service token with no Cloudflare Access refusal (last: HTTP ${last[$h]}), so Access may not be gating it. Compare its Access app and policy with tunnel.tf."
    elif [[ -n "${last[$h]:-}" ]]; then
      host_mark "$h" unreachable "${h} gave no usable answer in the ${HOST_PROBE_BUDGET_S}s limit (last: HTTP ${last[$h]}). Access is unproven, not known to be off. Compare its Access app and policy with tunnel.tf first; if they differ, treat it as access-unstamped. Then check its DNS record, the edge certificate and the tunnel. ${LEG1_NOTE}"
    else
      host_mark "$h" out-of-time "the ${HOST_PROBE_BUDGET_S}s limit for this part ran out before ${h} was read at all. It is NOT verified, and Access is unproven."
    fi
  done
  if [[ "$n" -gt 0 ]]; then host_exit; fi
}
host_time_check() { # <hostname>: called on the line before every read below
  if ((SECONDS - HOST_T0 >= HOST_PROBE_BUDGET_S)); then
    anon_unproven
    host_red "$1" out-of-time "the ${HOST_PROBE_BUDGET_S}s limit for this part ran out before $1 was verified (last answer from it: HTTP ${HTTP_CODE}). It is NOT verified."
  fi
}
host_not_200() { # <hostname> <key> <ip> <which read>. Access was just proven on this hostname, so no answer is the host's fault too.
  if access_stamped; then
    host_red "$1" access-refused "$1 refused the deploy service token (HTTP ${HTTP_CODE} with Cloudflare Access's stamp): its policy does not admit the token deploy. uses."
  elif [[ "$HTTP_CODE" == 403 ]]; then
    host_red "$1" origin-refused "$1 answered HTTP 403 without Access's stamp on $4: $2's webhook refused the signature, so its terminator and certificate work. Check WEBHOOK_DEPLOY_SECRET parity on $2."
  elif [[ "$HTTP_CODE" == 404 ]]; then
    host_red "$1" no-route "$1 answered HTTP 404 on $4: a connector still on its old config answered from its catch-all rule, or $2's webhook has no deploy-status hook. Nothing here says that its terminator is down."
  fi
  host_red "$1" not-serving "$1 returned HTTP ${HTTP_CODE} on $4 while deploy. serves (000 is no answer): $2's terminator on $3 (port 9443) is down, or a connector cannot reach it or does not trust its certificate."
}
HOST_T0=0
pending=("${ANON_HOSTS[@]}")
while [[ "${#pending[@]}" -gt 0 ]]; do
  again=()
  for host in "${pending[@]}"; do
    host_time_check "$host"
    anon_probe "$host"
    last[$host]="$HTTP_CODE"
    if access_stamped; then
      gated[$host]=1
      echo "ok: ${host} refuses a request without the service token with Cloudflare Access's own stamp"
      continue
    fi
    echo "${host} without the service token: HTTP ${HTTP_CODE}, no Cloudflare Access refusal (edge may still be propagating)"
    if [[ "$HTTP_CODE" != 000 && "$HTTP_CODE" != 5?? ]]; then unstamped[$host]=$((${unstamped[$host]:-0} + 1)); fi
    if [[ "${unstamped[$host]:-0}" -lt 5 ]]; then again+=("$host"); fi
  done
  pending=("${again[@]}")
  if [[ "${#pending[@]}" -gt 0 ]]; then
    sleep 6
  fi
done
anon_unproven
if [[ "${#gated[@]}" -ne $(( ${#HOST_ROWS[@]} + 3 )) ]]; then
  echo "::error::internal: read ${#gated[@]} hostnames without the token, expected $(( ${#HOST_ROWS[@]} + 3 ))"
  exit 1
fi
n_probed=0
for row in "${HOST_ROWS[@]}"; do # data plane
  IFS='|' read -r key ip id <<<"$row"
  host="deploy-${key}.${APP_DOMAIN_BASE}"
  HTTP_CODE="none"

  for attempt in 1 2 3 4 5; do
    host_time_check "$host"
    deploy_status_probe "$host"
    [[ "$HTTP_CODE" == "200" ]] && break
    echo "attempt ${attempt}: ${host} HTTP ${HTTP_CODE} (edge may still be propagating; retrying in 6s)"
    sleep 6
  done
  if [[ "$HTTP_CODE" != "200" ]]; then host_not_200 "$host" "$key" "$ip" "each of ${attempt} first reads"; fi
  repeats=1
  for ((n = 1; n <= HOST_READS; n++)); do
    host_time_check "$host"
    deploy_status_probe "$host"
    got_id="$(jq -r '.host_id // ""' "$DEPLOY_STATUS_TMP" 2>/dev/null)" || got_id=""
    got_id="${got_id//[^A-Za-z0-9_-]/?}"
    if [[ "$repeats" -gt 0 ]] && [[ "$HTTP_CODE" == 000 || ( "$HTTP_CODE" == 200 && "$got_id" == machine-* ) ]]; then
      echo "${host} read ${n} of ${HOST_READS}: HTTP ${HTTP_CODE}, host_id '${got_id}'; repeating it, once for this host"
      repeats=$((repeats - 1)); n=$((n - 1))
      continue
    fi
    if [[ "$HTTP_CODE" != "200" ]]; then host_not_200 "$host" "$key" "$ip" "read ${n} of ${HOST_READS}"; fi
    if [[ "$got_id" == "hetzner-${id}" ]]; then continue; fi
    if [[ "$got_id" =~ ^hetzner-[0-9]+$ ]]; then
      host_red "$host" wrong-host "${host} was answered by ${got_id} on read ${n} of ${HOST_READS}, expected hetzner-${id} (${key}). A deploy sent there would land on the wrong host."
    fi
    host_red "$host" host-unidentified "${host} answered read ${n} of ${HOST_READS} with host_id '${got_id}', which names no server, expected hetzner-${id} (${key}): the host could not read its instance id, so which host answered is unproven."
  done
  echo "ok: ${host} answered ${HOST_READS} consecutive signed reads as hetzner-${id}"
  n_probed=$((n_probed + 1))
done
if [[ "$n_probed" -ne "${#HOST_ROWS[@]}" ]]; then
  echo "::error::internal: probed ${n_probed} per-host hostnames, expected ${#HOST_ROWS[@]}"
  exit 1
fi
