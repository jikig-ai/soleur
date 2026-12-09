#!/usr/bin/env bash
# Follow-through verification for #13769 (ADR-343 Wave 1.2): web-platform Node 24 LTS
# (OpenSSL 3.5+ / Trixie OpenSSH 10.0p2) + origin/proxy/exec ML-KEM live telemetry.
#
# NOTIFY-ONLY CLOSURE CONTRACT (ADR-343 C1):
# This probe NEVER exits 0 or 1. Once every expected web host's newest post-deploy
# `ci-deploy` rows prove live Node 24 + OpenSSL 3.5+ + ssh_mlkem=yes + origin_kex_cap=X25519MLKEM768
# + :8443/:8445 TLSv1.3 X25519MLKEM768, it exits 5 (`ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP`)
# so an engineer/agent opens the follow-up PR flipping scripts/encryption-posture-ledger.json
# rows (:8443/:8445) from classical-exception -> hybrid-mlkem and retiring this script.
#
# Exit codes (per scripts/sweep-followthroughs.sh):
#   2  = NOT YET           No post-SOLEUR_FT_EARLIEST v24.* deploy rows across all expected hosts yet
#                          (includes pre-release node=v22.* rows from apply-deploy-pipeline-fix.yml race).
#   3  = CANNOT ESTABLISH  SOLEUR_FT_EARLIEST unset/malformed (AP-027), missing Better Stack creds,
#                          Better Stack query error, malformed rows, or < 2 expected web hosts.
#   5  = ACTION REQUIRED   Either:
#                          - VERIFIED_READY_FOR_LEDGER_FLIP (all expected hosts green on newest rows)
#                          - PQC_REGRESSION (a node=v24.* host reported degraded/error values)
#   78 = refused to run under xtrace with a live credential set (#7797).
#
# Required env:
#   BETTERSTACK_QUERY_HOST, BETTERSTACK_QUERY_USERNAME, BETTERSTACK_QUERY_PASSWORD
#   SOLEUR_FT_EARLIEST (ISO-8601 UTC YYYY-MM-DDTHH:MM:SSZ)
# Optional test seams:
#   PQC_FT_13769_BQ          override path to betterstack-query.sh
#   PQC_FT_13769_VARS_TF     override path to apps/web-platform/infra/variables.tf
#   SOLEUR_FT_LIMIT          row cap (default 5000)
#
# RETIREMENT: when the post-deploy ledger-flip PR promotes :8443/:8445 to hybrid-mlkem, delete
# this file, its .test.sh, its registrations in scripts/test-all.sh / suite-shard-legs.tsv /
# suite-durations.tsv / scripts/lib/test-affected-paths.sh, and close the tracker issue.
set -uo pipefail

# (#7797) Refuse shell tracing while a live credential is bound.
case "$-" in
  *x*)
    if [ -n "${BETTERSTACK_QUERY_PASSWORD:+x}" ]; then
      printf '[FATAL] refusing to run under xtrace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

export LC_ALL=C
unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME HOSTALIASES LOCALDOMAIN RES_OPTIONS

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
QUERY="${PQC_FT_13769_BQ:-$ROOT/scripts/betterstack-query.sh}"
VARS_TF="${PQC_FT_13769_VARS_TF:-$ROOT/apps/web-platform/infra/variables.tf}"

# shellcheck source=../lib/betterstack-sources.sh
source "$ROOT/scripts/lib/betterstack-sources.sh" || {
  echo "CANNOT ESTABLISH: failed to source betterstack-sources.sh" >&2
  exit 3
}

for _tool in jq date python3; do
  if ! command -v "$_tool" >/dev/null 2>&1; then
    echo "CANNOT ESTABLISH: required tool missing: $_tool" >&2
    exit 3
  fi
done

# AP-027 fail-closed evidence gate: SOLEUR_FT_EARLIEST must be an exact UTC ISO instant.
EARLIEST_SHAPE='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
EARLIEST="${SOLEUR_FT_EARLIEST:-}"
if [[ -z "$EARLIEST" ]]; then
  echo "CANNOT ESTABLISH: SOLEUR_FT_EARLIEST is unset or empty — refusing unanchored scan (AP-027)." >&2
  exit 3
fi
if ! [[ "$EARLIEST" =~ $EARLIEST_SHAPE ]]; then
  echo "CANNOT ESTABLISH: SOLEUR_FT_EARLIEST '$EARLIEST' does not match YYYY-MM-DDTHH:MM:SSZ (AP-027)." >&2
  exit 3
fi
EARLIEST_EPOCH="$(date -u -d "$EARLIEST" +%s 2>/dev/null)" || EARLIEST_EPOCH=""
if [[ -z "$EARLIEST_EPOCH" ]]; then
  echo "CANNOT ESTABLISH: SOLEUR_FT_EARLIEST '$EARLIEST' failed date parse." >&2
  exit 3
fi

# Explicit empty-check, never `${VAR:?}` (lint-followthrough-varq-ban.sh).
for v in BETTERSTACK_QUERY_HOST BETTERSTACK_QUERY_USERNAME BETTERSTACK_QUERY_PASSWORD; do
  if [[ -z "${!v:-}" ]]; then
    echo "CANNOT ESTABLISH: $v is unset — Better Stack query credentials unavailable." >&2
    exit 3
  fi
done

if [[ ! -x "$QUERY" ]]; then
  echo "CANNOT ESTABLISH: betterstack-query.sh not executable at $QUERY" >&2
  exit 3
fi

LIMIT="${SOLEUR_FT_LIMIT:-5000}"
if ! [[ "$LIMIT" =~ ^[1-9][0-9]*$ ]]; then
  echo "CANNOT ESTABLISH: invalid SOLEUR_FT_LIMIT '$LIMIT'" >&2
  exit 3
fi

NOW_EPOCH="$(date -u +%s)"
if (( EARLIEST_EPOCH > NOW_EPOCH )); then
  echo "NOT YET: SOLEUR_FT_EARLIEST ($EARLIEST) is in the future."
  exit 2
fi

if [[ ! -r "$VARS_TF" ]]; then
  echo "CANNOT ESTABLISH: variables.tf not readable at $VARS_TF" >&2
  exit 3
fi

# Derive expected web hosts dynamically from var.web_hosts default map in variables.tf.
# Primary entry (luks_monitor_profile = "primary") maps to canonical `soleur-web-platform`
# (accepting legacy `soleur-inngest-prd` host_name alias); non-primary `<k>` maps to `soleur-<k>`.
EXPECTED_HOSTS_JSON="$(python3 - "$VARS_TF" <<'PY'
import json, re, sys
text = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r'variable\s+"web_hosts"\s*\{', text)
if not m:
    sys.exit(2)
sub = text[m.start():]
dm = re.search(r'\bdefault\s*=\s*\{', sub)
if not dm:
    sys.exit(2)
i = dm.end()
depth = 1
while i < len(sub) and depth > 0:
    if sub[i] == "{":
        depth += 1
    elif sub[i] == "}":
        depth -= 1
    i += 1
block = sub[dm.end():i - 1]
hosts = []
for em in re.finditer(r'"([a-z][a-z0-9-]{0,30})"\s*=\s*\{([^}]*)\}', block):
    key, body = em.group(1), em.group(2)
    is_primary = bool(re.search(r'luks_monitor_profile\s*=\s*"primary"', body))
    hosts.append("soleur-web-platform" if is_primary else f"soleur-{key}")
print(json.dumps(hosts))
PY
)" || {
  echo "CANNOT ESTABLISH: failed to derive var.web_hosts from $VARS_TF" >&2
  exit 3
}

HOST_COUNT="$(jq -r 'length' <<<"$EXPECTED_HOSTS_JSON" 2>/dev/null || echo 0)"
if [[ ! "$HOST_COUNT" =~ ^[0-9]+$ || "$HOST_COUNT" -lt 2 ]]; then
  echo "CANNOT ESTABLISH: peer-to-peer :8443/:8445 ML-KEM requires >= 2 web hosts (found $HOST_COUNT in variables.tf)." >&2
  exit 3
fi

SINCE_SQL="$(date -u -d "@$EARLIEST_EPOCH" '+%Y-%m-%d %H:%M:%S')"
SQL="SELECT dt, raw FROM (
  SELECT dt, raw FROM remote(\$BS_TABLE) WHERE dt >= toDateTime('${SINCE_SQL}', 'UTC')
  UNION ALL
  SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1 AND dt >= toDateTime('${SINCE_SQL}', 'UTC')
)
WHERE position(raw, 'pqc_runtime_probe ') > 0 OR position(raw, 'pqc_peer_kex_probe ') > 0
ORDER BY dt DESC
LIMIT ${LIMIT}
FORMAT JSONEachRow"

RAWOUT=""
Q_RC=0
RAWOUT="$(BS_TABLE="$BS_CONTROL_TABLE" BS_TABLE_S3="$BS_CONTROL_TABLE_S3" "$QUERY" "$SQL" 2>/dev/null)" || Q_RC=$?
if [[ "$Q_RC" -ne 0 ]]; then
  echo "CANNOT ESTABLISH: betterstack-query.sh exited $Q_RC (output suppressed to protect credentials)." >&2
  exit 3
fi

# Grade newest deploy rows per expected host in Python (strict SYSLOG_IDENTIFIER == "ci-deploy",
# host_name alias soleur-inngest-prd -> soleur-web-platform, pre-release v22.* -> NOT YET).
GRADE_PY='
import datetime, json, re, sys

expected_hosts = json.loads(sys.argv[1])
earliest_us = int(sys.argv[2]) * 1_000_000
raw_lines = [ln for ln in sys.stdin.read().splitlines() if ln.strip()]

if not raw_lines:
    print("NOT YET: zero pqc_runtime_probe / pqc_peer_kex_probe rows observed since earliest.")
    sys.exit(2)

RUNTIME_RE = re.compile(
    r"^pqc_runtime_probe node=(\S+) openssl=(\S+) ssh_ver=(\S+) ssh_mlkem=(\S+) origin_kex_cap=(\S+)$"
)
PEER_OK_RE = re.compile(
    r"^pqc_peer_kex_probe peer=(\S+) port=(8443|8445) tls=(\S+) kex=(\S+) result=(\S+)$"
)
PEER_SKIP_RE = re.compile(
    r"^pqc_peer_kex_probe (?:peer=(\S+) port=(8443|8445) )?skipped=(\S+)$"
)

def parse_ts_us(outer, inner):
    rt = inner.get("__REALTIME_TIMESTAMP")
    if rt is not None and str(rt).isdigit():
        return int(rt)
    dt_str = str(outer.get("dt", ""))[:19]
    try:
        dt = datetime.datetime.strptime(dt_str, "%Y-%m-%d %H:%M:%S").replace(tzinfo=datetime.timezone.utc)
        return int(dt.timestamp()) * 1_000_000
    except ValueError:
        return 0

def norm_host(h):
    if h == "soleur-inngest-prd":
        return "soleur-web-platform"
    return h

decoded = 0
latest_runtime = {}
latest_peer = {}

for ln in raw_lines:
    try:
        outer = json.loads(ln)
        if not isinstance(outer, dict):
            continue
        inner = outer.get("raw")
        if isinstance(inner, str):
            inner = json.loads(inner)
        if not isinstance(inner, dict):
            continue
    except Exception:
        continue
    decoded += 1
    if inner.get("SYSLOG_IDENTIFIER") != "ci-deploy":
        continue
    ts_us = parse_ts_us(outer, inner)
    if ts_us < earliest_us:
        continue
    host = norm_host(str(inner.get("host_name") or inner.get("_HOSTNAME") or ""))
    if host not in expected_hosts:
        continue
    msg = str(inner.get("message") or inner.get("MESSAGE") or "").strip()

    m = RUNTIME_RE.match(msg)
    if m:
        rec = {
            "node": m.group(1),
            "openssl": m.group(2),
            "ssh_ver": m.group(3),
            "ssh_mlkem": m.group(4),
            "origin_kex_cap": m.group(5),
        }
        prev = latest_runtime.get(host)
        if prev is None or ts_us > prev[0]:
            latest_runtime[host] = (ts_us, rec)
        continue

    m = PEER_OK_RE.match(msg)
    if m:
        port = m.group(2)
        rec = {"kind": "probe", "peer": m.group(1), "port": port, "tls": m.group(3), "kex": m.group(4), "result": m.group(5)}
        prev = latest_peer.get((host, port))
        if prev is None or ts_us > prev[0]:
            latest_peer[(host, port)] = (ts_us, rec)
        continue

    m = PEER_SKIP_RE.match(msg)
    if m:
        ports = [m.group(2)] if m.group(2) else ["8443", "8445"]
        for port in ports:
            rec = {"kind": "skipped", "port": port, "reason": m.group(3)}
            prev = latest_peer.get((host, port))
            if prev is None or ts_us > prev[0]:
                latest_peer[(host, port)] = (ts_us, rec)

if decoded == 0:
    print("CANNOT ESTABLISH: rows returned but none decoded as journald envelopes.")
    sys.exit(3)

missing_or_pre_release = []
regressions = []

for host in expected_hosts:
    rt_entry = latest_runtime.get(host)
    if rt_entry is None:
        missing_or_pre_release.append(f"{host}:no_runtime_row")
        continue
    rt = rt_entry[1]
    if rt["node"].startswith("v22."):
        missing_or_pre_release.append(host + ":pre_release_" + rt["node"])
        continue
    nm = re.match(r"^v(\d+)\.", rt["node"])
    if not nm or int(nm.group(1)) < 24:
        regressions.append(host + ":node=" + rt["node"])
    om = re.match(r"^(\d+)\.(\d+)\.", rt["openssl"])
    if not om or not (int(om.group(1)) > 3 or (int(om.group(1)) == 3 and int(om.group(2)) >= 5)):
        regressions.append(host + ":openssl=" + rt["openssl"])
    if rt["ssh_mlkem"] != "yes":
        regressions.append(host + ":ssh_mlkem=" + rt["ssh_mlkem"])
    if rt["origin_kex_cap"] != "X25519MLKEM768":
        regressions.append(host + ":origin_kex_cap=" + rt["origin_kex_cap"])

    for port in ("8443", "8445"):
        pe = latest_peer.get((host, port))
        if pe is None:
            missing_or_pre_release.append(host + ":missing_port_" + port)
            continue
        p = pe[1]
        if p["kind"] != "probe" or p["tls"] != "TLSv1.3" or p["kex"] != "X25519MLKEM768" or p["result"] != "ok":
            detail = ("skipped:" + p["reason"]) if p["kind"] == "skipped" else (p["tls"] + "/" + p["kex"] + "/" + p["result"])
            regressions.append(host + ":port_" + port + "=" + detail)

if regressions:
    print("ACTION REQUIRED: PQC_REGRESSION — " + ", ".join(regressions))
    sys.exit(5)

if missing_or_pre_release:
    print("NOT YET: awaiting Node 24 deploy telemetry across all expected hosts — " + ", ".join(missing_or_pre_release))
    sys.exit(2)

host_list = ", ".join(expected_hosts)
print(
    f"ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP — all {len(expected_hosts)} expected web hosts "
    f"({host_list}) verified live Node 24 / OpenSSL 3.5+ / ssh_mlkem=yes / "
    f"origin_kex_cap=X25519MLKEM768 and :8443+:8445 TLSv1.3 X25519MLKEM768. "
    f"Open the ledger-flip PR to promote :8443/:8445 to hybrid-mlkem and retire this follow-through."
)
sys.exit(5)
'
GRADE_OUT=""
GRADE_RC=0
GRADE_OUT="$(python3 -c "$GRADE_PY" "$EXPECTED_HOSTS_JSON" "$EARLIEST_EPOCH" <<<"$RAWOUT")" || GRADE_RC=$?

printf '%s\n' "$GRADE_OUT"
exit "$GRADE_RC"
