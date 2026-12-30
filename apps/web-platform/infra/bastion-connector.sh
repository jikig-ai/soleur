#!/usr/bin/env bash
# bastion-connector.sh (#12867): install <ver> <sha256> | probe | id. Never reads the token. Contract: bastion-connector.test.sh.
# probe (#13782 D4/D10, #12868 PR 1): the trust anchor C must be one non-CA certificate valid > 1 day (why=no_ca / bad_ca).
# DEPLOY_ORIGIN must be a :9443 origin of the nft row (why=no_deploy_origin). Each origin is dialled as the cloudflared uid: one
# down on DEPLOY_ORIGIN's address refuses (why=unreachable <all down>), any other is only named in missing=. Each reachable
# :9443 must verify over TLS 1.3 against C (why=tls_unverified <ip>:9443). Any why= leaves soleur-cloudflared.service stopped.
set -uo pipefail
unset TUNNEL_TOKEN
export LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin
N=/etc/soleur/bastion-nftables.conf E=/etc/soleur/bastion-connector.env I=/var/lib/cloud/data/instance-id C=/etc/soleur/webhook-tls-ca.pem
[[ "${BCN_TEST:-}" != 1 ]] || PATH="$BCN_BIN:$PATH" N=$BCN_NFT E=$BCN_ENV I=$BCN_IID C=$BCN_CA
send() { # <env key> <stage> <level> <detail>: the id to SENTRY_ID_DSN (identity project, ruling A), never the web DSN
  [[ "$(sed -n "s/^$1=//p" "$E" 2>/dev/null)" =~ ^https://([A-Za-z0-9]+)@([A-Za-z0-9.-]+)/([0-9]+)$ ]] || return 78
  # The code, not curl's rc: a 429 whose Retry-After passes the retry limit ends rc 0 even with -f.
  [[ "$(curl --proto =https --tlsv1.2 --connect-timeout 5 -m 8 --retry 1 --retry-max-time 10 -s -o /dev/null -w '%{http_code}' -X POST "https://${BASH_REMATCH[2]}/api/${BASH_REMATCH[3]}/store/" \
    -H 'Content-Type: application/json' -H "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=${BASH_REMATCH[1]}" \
    -d "$(printf '{"message":"soleur-cloud-init boot stage","level":"%s","tags":{"stage":"%s","host_id":"%s","detail":"%s","host_name":"%s"}}' "$3" "$2" "$(tr -cd 'A-Za-z0-9._-' < "$I" 2>/dev/null | head -c 64)" "$4" "$(hostname | tr -cd 'a-z0-9.-')")" 2>/dev/null)" == 200 ]]
}
case "${1:-} $#" in
  "install 3")
    [[ "$2" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$3" =~ ^[0-9a-f]{64}$ ]] || exit 64
    f=$(mktemp) || exit 1
    trap 'rm -f "$f"' EXIT
    curl --proto =https --proto-redir =https -fsSL --connect-timeout 15 --retry 2 -m 180 -o "$f" "https://github.com/cloudflare/cloudflared/releases/download/$2/cloudflared-linux-amd64.deb" || { echo why=fetch; exit 1; }
    echo "$3  $f" | sha256sum -c - >/dev/null 2>&1 || { echo why=sha256; exit 1; }
    dpkg -i "$f" >/dev/null 2>&1 || { echo why=dpkg; exit 1; }
    echo ok ;;
  "probe 1")
    command -v cloudflared >/dev/null || { echo why=not_installed; exit 1; }
    o=$(grep -oE 'skuid cloudflared ip daddr \. tcp dport \{ [0-9. ,]+ \}' "$N" | head -1 | sed 's/.*{ //; s/ }//; s/ \. /:/g; s/,//g')
    [[ -n "$o" ]] || { echo why=no_origins; exit 1; }
    d=$(sed -n 's/^DEPLOY_ORIGIN=//p' "$E" 2>/dev/null)
    [[ "$d" == *:9443 && " $o " == *" $d "* ]] || { echo why=no_deploy_origin; exit 1; }
    [[ -r "$C" ]] || { echo why=no_ca; exit 1; }
    [[ "$(grep -c 'BEGIN CERTIFICATE' "$C")" -eq 1 ]] || { echo why=bad_ca; exit 1; }
    x=$(openssl x509 -in "$C" -noout -text 2>/dev/null) || { echo why=bad_ca; exit 1; }
    [[ "$x" != *CA:TRUE* && "$x" != *"Certificate Sign"* ]] || { echo why=bad_ca; exit 1; }
    openssl x509 -in "$C" -noout -checkend 86400 >/dev/null 2>&1 || { echo why=bad_ca; exit 1; }
    b='' r='' v=''
    for t in $o; do
      setpriv --reuid=cloudflared --regid=cloudflared --clear-groups timeout 5 bash -c ': < "/dev/tcp/${0%:*}/${0#*:}"' "$t" >/dev/null 2>&1 || { b+=" $t"; continue; }
      if [[ "$t" == *:9443 ]]; then v+=" $t"; else r+=" $t"; fi
    done
    [[ "$b" != *" ${d%:*}:"* ]] || { echo "why=unreachable$b"; exit 1; }
    for t in $v; do
      setpriv --reuid=cloudflared --regid=cloudflared --clear-groups timeout 10 openssl s_client -tls1_3 -connect "$t" -CAfile "$C" -partial_chain -verify_return_error -verify_ip "${t%:*}" </dev/null >/dev/null 2>&1 \
        || { echo "why=tls_unverified $t"; exit 1; }
    done
    v=${v# } r=${r# } b=${b# } b=${b:-none}
    echo "verified=${v// /,} reachable=${r// /,} missing=${b// /,}" ;;
  "id 1")
    for _ in 1 2 3 4 5 6 7 8 9 10; do j=$(curl -fsS -m 1 http://127.0.0.1:20241/diag/tunnel 2>/dev/null) && break; sleep 1; done
    c=$(printf '%s' "${j:-}" | grep -oE '"connectorID": ?"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}"' | head -1 | grep -oE '[0-9a-f-]{36}')
    [[ -n "$c" ]] || { send SENTRY_DSN tunnel_connector_id warning why=no_id; echo why=no_id; exit 1; }
    send SENTRY_ID_DSN tunnel_connector info "connector_id=$c" || { send SENTRY_DSN tunnel_connector_id warning why=id_send_failed; echo why=id_send_failed; exit 1; }
    echo "connector_id=$c" ;;
  *) echo 'usage: bastion-connector.sh install <ver> <sha256> | probe | id' >&2; exit 64 ;;
esac
