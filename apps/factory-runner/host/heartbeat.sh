#!/bin/bash
# heartbeat.sh: the factory-runner liveness beat (ADR-352 plan F17, F18). Run every 60 s by
# factory-runner-heartbeat.timer as the unprivileged factory-runner-heartbeat user.
#
# The Better Stack heartbeat is pinged ONLY when BOTH hold:
#   1. the runner's local /health answers HTTP 200 (store mounted, secrets loaded, listening);
#   2. cloudflared's /ready on its fixed loopback metrics port answers 200 (a registered
#      tunnel connection; nothing else sees a down tunnel before #14327).
# Every run emits exactly one info-level `runner_heartbeat` line (Vector ships info). A
# withheld beat names tunnel=ready|not_ready and the /health field values (no identifiers),
# so one shipped line separates the mount, secret and fresh-store hypotheses.
#
# The heartbeat URL is a credential (its path is the beat token). It is read from the 0600
# file secrets-fetch.sh wrote and reaches curl only through a config on a pipe, never argv.
#
# Test seams (host.test.sh only; no unit sets them): FACTORY_RUNNER_HEARTBEAT_TEST_ROOT
# prefixes the secrets file and the timesync flag path.
set -euo pipefail
umask 077

R="${FACTORY_RUNNER_HEARTBEAT_TEST_ROOT:-}"
case "$R" in ""|/*) ;; *) exit 2 ;; esac
case "$R" in */../*|*/..) exit 2 ;; esac

HEALTH_URL="http://127.0.0.1:8787/health"
READY_URL="http://127.0.0.1:20241/ready"
SECRETS_FILE="$R/run/factory-runner/heartbeat.secrets"
SYNC_FLAG="$R/run/systemd/timesync/synchronized"

clock_synced=false
[ -e "$SYNC_FLAG" ] && clock_synced=true

# /health: status code and a sanitised field summary (values restricted to [A-Za-z0-9_./-]).
health_resp="$(curl --disable --noproxy '*' -sS --max-time 5 -w '\n%{http_code}' "$HEALTH_URL" 2>/dev/null)" || health_resp=$'\n000'
health_code="${health_resp##*$'\n'}"
health_body="${health_resp%$'\n'*}"
health_resp=""
fields="$(printf '%s' "$health_body" | python3 -I -c '
import json, re, sys
try:
    doc = json.load(sys.stdin)
except Exception:
    doc = {}
out = []
for k in ("store", "secrets", "fresh_store", "admission", "workspace_tmpfs_used_pct"):
    v = doc.get(k) if isinstance(doc, dict) else None
    v = "absent" if v is None else str(v).lower()
    v = re.sub(r"[^A-Za-z0-9_./-]", "", v)[:32] or "absent"
    out.append(k + "=" + v)
# store_reason (the check_failed diagnostic) only when /health carries it; server.ts caps it at 64.
r = doc.get("store_reason") if isinstance(doc, dict) else None
if r is not None:
    r = re.sub(r"[^A-Za-z0-9_./-]", "", str(r).lower())[:64]
    if r:
        out.append("store_reason=" + r)
print(" ".join(out))
' 2>/dev/null || echo 'fields=unparsed')"
health_body=""

ready_code="$(curl --disable --noproxy '*' -sS --max-time 5 -o /dev/null -w '%{http_code}' "$READY_URL" 2>/dev/null)" || ready_code="000"
tunnel=not_ready
[ "$ready_code" = "200" ] && tunnel=ready
health=fail
[ "$health_code" = "200" ] && health=ok

base="event=runner_heartbeat level=info health=${health} health_http=${health_code//[^0-9]/} tunnel=${tunnel} clock_synced=${clock_synced} ${fields}"

if [ "$health" != ok ] || [ "$tunnel" != ready ]; then
  printf '%s beat=withheld\n' "$base"
  exit 0
fi

url=""
if [ -r "$SECRETS_FILE" ]; then
  while IFS= read -r line; do
    case "$line" in BETTERSTACK_HEARTBEAT_URL=*) url="${line#BETTERSTACK_HEARTBEAT_URL=}" ;; esac
  done < "$SECRETS_FILE"
fi
if [[ ! "$url" =~ ^https://uptime\.betterstack\.com/api/v1/heartbeat/[A-Za-z0-9]{8,128}$ ]]; then
  url=""
  printf '%s beat=withheld reason=heartbeat_url_unavailable\n' "$base"
  exit 0
fi

rc=0
curl --disable --noproxy '*' -fsS --max-time 10 --proto '=https' --tlsv1.3 -o /dev/null \
  -K <(printf 'url = "%s"\n' "$url") 2>/dev/null || rc=$?
url=""
if [ "$rc" -ne 0 ]; then
  printf '<3>%s beat=failed curl_rc=%s\n' "$base" "$rc"
  exit 1
fi
printf '%s beat=sent\n' "$base"
