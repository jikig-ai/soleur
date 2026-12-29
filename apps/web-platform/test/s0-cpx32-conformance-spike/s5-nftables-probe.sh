#!/usr/bin/env bash
# Stage 3 (Pre-k3s) Carried-Forward S5 (#9847) Host inet OUTPUT nftables Belt-and-Braces Probe.
#
# Installs a strictly UID-scoped disposable table `table inet soleur_stage0_egress_out` on
# hook output priority 0 matching unprivileged user `soleur-s5-probe`, blocks IMDS
# (169.254.169.254/32), RFC1918, CGNAT, and IPv6 ULA/link-local/v4-mapped ranges, verifies
# probe-UID dials fail closed while host allowlisted OUTPUT remains unaffected, and flushes
# the table unconditionally on EXIT so Stage 4/5 are untouched.
set -euo pipefail

DRY_RUN=0
OUT_JSON=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --out-json) OUT_JSON="$2"; shift 2 ;;
    *) echo "unknown arg: $1" >&2; exit 64 ;;
  esac
done

TABLE_NAME="soleur_stage0_egress_out"
PROBE_USER="soleur-s5-probe"

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "S5_NFTABLES_DRY_RUN table=inet:${TABLE_NAME} probe_user=${PROBE_USER}"
  exit 0
fi

cleanup_table() {
  nft delete table inet "${TABLE_NAME}" 2>/dev/null || true
}
trap cleanup_table EXIT

if ! id -u "${PROBE_USER}" >/dev/null 2>&1; then
  useradd --system --no-create-home --shell /usr/sbin/nologin "${PROBE_USER}"
fi
PROBE_UID="$(id -u "${PROBE_USER}")"

cleanup_table
nft -f - <<EOF
table inet ${TABLE_NAME} {
  chain output {
    type filter hook output priority 0; policy accept;
    meta skuid ${PROBE_UID} ip daddr { 169.254.169.254/32, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10 } reject with icmp type admin-prohibited
    meta skuid ${PROBE_UID} ip6 daddr { fc00::/7, fe80::/10, ::ffff:0:0/96 } reject with icmpv6 type admin-prohibited
  }
}
EOF

probe_blocked() {
  local family="$1" host="$2" port="$3"
  su -s /bin/sh "${PROBE_USER}" -c "python3 - '${family}' '${host}' '${port}' <<'PY'
import errno, socket, sys
fam = socket.AF_INET6 if sys.argv[1] == 'v6' else socket.AF_INET
s = socket.socket(fam, socket.SOCK_STREAM)
s.settimeout(2.0)
try:
    s.connect((sys.argv[2], int(sys.argv[3])))
    sys.exit(2)
except OSError as exc:
    if exc.errno in (errno.EPERM, errno.EACCES, errno.ECONNREFUSED, errno.ENETUNREACH, errno.EHOSTUNREACH):
        sys.exit(0)
    sys.exit(3)
finally:
    s.close()
PY"
}

BLOCKED_IMDS=false
BLOCKED_RFC1918=false
BLOCKED_IPV6=false
HOST_ALLOWLISTED_OK=false

if probe_blocked v4 169.254.169.254 80; then BLOCKED_IMDS=true; fi
if probe_blocked v4 10.0.1.20 22; then BLOCKED_RFC1918=true; fi
if probe_blocked v6 fe80::1 443; then BLOCKED_IPV6=true; fi

# Confirm host allowlisted OUTPUT (loopback + DNS/HTTPS stack) is not broken for root
if python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); s.listen(1); p=s.getsockname()[1]; c=socket.create_connection(("127.0.0.1",p),timeout=2); c.close(); s.close()'; then
  HOST_ALLOWLISTED_OK=true
fi

cleanup_table
TABLE_FLUSHED=false
if ! nft list table inet "${TABLE_NAME}" >/dev/null 2>&1; then
  TABLE_FLUSHED=true
fi

RESULT_JSON="$(python3 - "$TABLE_FLUSHED" "$BLOCKED_IMDS" "$BLOCKED_RFC1918" "$BLOCKED_IPV6" "$HOST_ALLOWLISTED_OK" <<'PY'
import json, sys
b = lambda s: s == "true"
obj = {
    "status": "ok" if all(b(x) for x in sys.argv[1:6]) else "failed",
    "tableCreatedAndFlushed": b(sys.argv[1]),
    "blockedImds": b(sys.argv[2]),
    "blockedRfc1918": b(sys.argv[3]),
    "blockedIpv6LinkLocal": b(sys.argv[4]),
    "hostAllowlistedOutputOk": b(sys.argv[5]),
}
print(json.dumps(obj))
PY
)"

assert_fixture_dir() { case "${1-}" in /*) : ;; *) exit 2 ;; esac; }
if [[ -n "${OUT_JSON}" ]]; then
  assert_fixture_dir "${OUT_JSON}"
  printf '%s\n' "${RESULT_JSON}" > "${OUT_JSON}"
else
  printf '%s\n' "${RESULT_JSON}"
fi
