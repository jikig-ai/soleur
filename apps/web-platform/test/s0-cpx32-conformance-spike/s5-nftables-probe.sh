#!/usr/bin/env bash
# Stage 3 (Pre-k3s) Carried-Forward S5 (#9847) Host inet OUTPUT nftables Belt-and-Braces Probe.
#
# Installs a strictly UID-scoped disposable table `table inet soleur_stage0_egress_out` on
# hook output priority 0 matching unprivileged user `soleur-s5-probe`, with per-rule counters
# blocking IMDS (169.254.169.254/32), RFC1918, CGNAT, and IPv6 ULA/link-local/v4-mapped ranges.
# Creates a temporary `dummy0` IPv6 ULA route so IPv6 packets reach the netfilter OUTPUT hook
# even when external ipv6_enabled=false, proves BOTH errno rejection AND nftables counter
# packets >= 1 for IPv4 & IPv6, verifies allowlisted host OUTPUT stays healthy, and cleans up
# table + dummy0 unconditionally on EXIT.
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
DUMMY_IF="soleurs5d0"

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "S5_NFTABLES_DRY_RUN table=inet:${TABLE_NAME} probe_user=${PROBE_USER}"
  exit 0
fi

cleanup_all() {
  nft delete table inet "${TABLE_NAME}" 2>/dev/null || true
  ip link del "${DUMMY_IF}" 2>/dev/null || true
}
trap cleanup_all EXIT

if ! id -u "${PROBE_USER}" >/dev/null 2>&1; then
  useradd --system --no-create-home --shell /usr/sbin/nologin "${PROBE_USER}"
fi
PROBE_UID="$(id -u "${PROBE_USER}")"

cleanup_all

# Disposable dummy interface gives the kernel a routable IPv6 ULA destination so IPv6 probes
# actually traverse netfilter `inet output` (and increment the nftables counter) even with ipv6_enabled=false.
ip link add "${DUMMY_IF}" type dummy 2>/dev/null || true
ip link set "${DUMMY_IF}" up 2>/dev/null || true
ip -6 addr add fd00:501e::2/64 dev "${DUMMY_IF}" nodad 2>/dev/null || true

nft -f - <<EOF
table inet ${TABLE_NAME} {
  chain output {
    type filter hook output priority 0; policy accept;
    meta skuid ${PROBE_UID} ip daddr { 169.254.169.254/32, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10 } counter reject with icmp type admin-prohibited comment "s5_v4_block"
    meta skuid ${PROBE_UID} ip6 daddr { fc00::/7, fe80::/10, ::ffff:0:0/96 } counter reject with icmpv6 type admin-prohibited comment "s5_v6_block"
  }
}
EOF

probe_blocked() {
  local family="$1" host="$2" port="$3"
  env S5_FAM="${family}" S5_HOST="${host}" S5_PORT="${port}" \
    su -s /bin/sh "${PROBE_USER}" -c 'python3 - <<'\''PY'\''
import errno, os, socket, sys
fam = socket.AF_INET6 if os.environ["S5_FAM"] == "v6" else socket.AF_INET
s = socket.socket(fam, socket.SOCK_STREAM)
s.settimeout(2.0)
try:
    s.connect((os.environ["S5_HOST"], int(os.environ["S5_PORT"])))
    sys.exit(2)
except OSError as exc:
    # ECONNREFUSED is intentionally excluded: nftables admin-prohibited surfaces as EPERM/EACCES/EHOSTUNREACH/ENETUNREACH
    if exc.errno in (errno.EPERM, errno.EACCES, errno.ENETUNREACH, errno.EHOSTUNREACH):
        sys.exit(0)
    sys.exit(3)
finally:
    s.close()
PY'
}

BLOCKED_IMDS=false
BLOCKED_RFC1918=false
BLOCKED_IPV6=false
HOST_ALLOWLISTED_OK=false

if probe_blocked v4 169.254.169.254 80; then BLOCKED_IMDS=true; fi
if probe_blocked v4 10.0.1.20 443; then BLOCKED_RFC1918=true; fi
if probe_blocked v6 fd00:501e::1 443; then BLOCKED_IPV6=true; fi

# Verify nftables counters actually fired (packets >= 1 for both IPv4 and IPv6 rules)
NFT_JSON="$(nft -j list table inet "${TABLE_NAME}")"
COUNTERS_OK="$(python3 - "${NFT_JSON}" <<'PY'
import json, sys
doc = json.loads(sys.argv[1])
counts = {}
for item in doc.get("nftables", []):
    rule = item.get("rule")
    if not isinstance(rule, dict):
        continue
    comment = rule.get("comment")
    for expr in rule.get("expr", []):
        if isinstance(expr, dict) and "counter" in expr:
            counts[comment] = int(expr["counter"].get("packets", 0))
ok = counts.get("s5_v4_block", 0) >= 2 and counts.get("s5_v6_block", 0) >= 1
print("true" if ok else "false")
PY
)"
if [[ "${COUNTERS_OK}" != "true" ]]; then
  BLOCKED_IMDS=false
  BLOCKED_RFC1918=false
  BLOCKED_IPV6=false
fi

# Confirm host allowlisted OUTPUT (loopback socket for root) is unaffected
if python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); s.listen(1); p=s.getsockname()[1]; c=socket.create_connection(("127.0.0.1",p),timeout=2); c.close(); s.close()'; then
  HOST_ALLOWLISTED_OK=true
fi

cleanup_all
TABLE_FLUSHED=false
if ! nft list table inet "${TABLE_NAME}" >/dev/null 2>&1; then
  TABLE_FLUSHED=true
fi

RESULT_JSON="$(python3 - "$TABLE_FLUSHED" "$BLOCKED_IMDS" "$BLOCKED_RFC1918" "$BLOCKED_IPV6" "$HOST_ALLOWLISTED_OK" "$COUNTERS_OK" <<'PY'
import json, sys
b = lambda s: s == "true"
ok = all(b(x) for x in sys.argv[1:7])
obj = {
    "status": "ok" if ok else "failed",
    "tableCreatedAndFlushed": b(sys.argv[1]),
    "blockedImds": b(sys.argv[2]),
    "blockedRfc1918": b(sys.argv[3]),
    "blockedIpv6LinkLocal": b(sys.argv[4]),
    "hostAllowlistedOutputOk": b(sys.argv[5]),
    "nftCountersVerified": b(sys.argv[6]),
}
print(json.dumps(obj))
PY
)"

assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}
if [[ -n "${OUT_JSON}" ]]; then
  assert_fixture_dir "${OUT_JSON}"
  printf '%s\n' "${RESULT_JSON}" > "${OUT_JSON}"
else
  printf '%s\n' "${RESULT_JSON}"
fi

if [[ "${TABLE_FLUSHED}" != "true" || "${BLOCKED_IMDS}" != "true" || "${BLOCKED_RFC1918}" != "true" || "${BLOCKED_IPV6}" != "true" || "${HOST_ALLOWLISTED_OK}" != "true" || "${COUNTERS_OK}" != "true" ]]; then
  exit 1
fi
