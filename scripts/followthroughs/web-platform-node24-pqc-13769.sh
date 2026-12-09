#!/usr/bin/env bash
# Follow-through verification for #13769 (ADR-343 Wave 1.2): web-platform Node 24 LTS
# (OpenSSL 3.5+ / Trixie OpenSSH 10.0p2) + origin/proxy/exec ML-KEM live telemetry.
#
# NOTIFY-ONLY CLOSURE CONTRACT (ADR-343 C1):
# This probe NEVER exits 0 or 1. Once every expected web host's newest post-deploy
# `ci-deploy` rows prove live Node 24 + OpenSSL 3.5+ + ssh_mlkem=yes + origin_kex_cap=X25519MLKEM768
# + :8443/:8445 TLSv1.3 X25519MLKEM768 across every expected peer, it exits 5
# (`ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP`) with a compact per-host evidence
# summary so an engineer/agent opens the follow-up PR flipping
# scripts/encryption-posture-ledger.json rows (:8443/:8445) from classical-exception ->
# hybrid-mlkem and retiring this script.
#
# Exit codes (per scripts/sweep-followthroughs.sh):
#   2  = NOT YET           No post-SOLEUR_FT_EARLIEST v24.* deploy rows across all expected hosts yet
#                          (includes pre-release node=v22.* rows from apply-deploy-pipeline-fix.yml race,
#                          or transient rolling-upgrade TLSv1.3/X25519 skew before target peer reaches v24.*).
#   3  = CANNOT ESTABLISH  SOLEUR_FT_EARLIEST unset/malformed (AP-027), missing Better Stack creds,
#                          Better Stack query error, malformed/unclocked rows, or < 2 expected web hosts.
#   5  = ACTION REQUIRED   Either:
#                          - VERIFIED_READY_FOR_LEDGER_FLIP (all expected hosts + peer ports green)
#                          - PQC_REGRESSION (a node=v24.* host reported degraded/error values, or v24->v22 rollback)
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
# suite-durations.tsv / scripts/lib/test-affected-paths.sh, REMOVE the `follow-through` label
# from #13840 (`gh issue edit 13840 --remove-label follow-through`), and close #13840.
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

for _tool in date python3; do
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
EARLIEST_US=$(( EARLIEST_EPOCH * 1000000 ))
SINCE_SQL="${EARLIEST%Z}"
SINCE_SQL="${SINCE_SQL/T/ }"

LIMIT="${SOLEUR_FT_LIMIT:-5000}"
if ! [[ "$LIMIT" =~ ^[1-9][0-9]*$ ]]; then
  echo "CANNOT ESTABLISH: SOLEUR_FT_LIMIT '$LIMIT' must be a positive integer." >&2
  exit 3
fi

if [[ ! -f "$VARS_TF" ]]; then
  echo "CANNOT ESTABLISH: variables.tf not found at $VARS_TF." >&2
  exit 3
fi

# Dynamically parse expected web host_name + private_ip pairs from var.web_hosts
# in apps/web-platform/infra/variables.tf (zero hardcoded hostnames or private IPs).
# Strips HCL comments (#, //, /* ... */) outside quoted strings and uses balanced
# brace matching so nested maps cannot silently drop a host entry.
# Host-name derivation mirrors server.tf (primary key -> "soleur-web-platform", others -> "soleur-${each.key}").
EXPECTED_HOSTS_JSON="$(python3 - "$VARS_TF" <<'PY'
import json, re, sys

src = open(sys.argv[1], "r", encoding="utf-8").read()

# Strip HCL comments outside double-quoted strings.
def strip_hcl_comments(text: str) -> str:
    out = []
    i, n = 0, len(text)
    in_str = False
    while i < n:
        ch = text[i]
        if in_str:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if ch == '"':
                in_str = False
            i += 1
            continue
        if ch == '"':
            in_str = True
            out.append(ch)
            i += 1
            continue
        if ch == "#":
            while i < n and text[i] != "\n":
                i += 1
            continue
        if ch == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                i += 1
            continue
        if ch == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                if text[i] == "\n":
                    out.append("\n")
                i += 1
            i = min(i + 2, n)
            continue
        out.append(ch)
        i += 1
    return "".join(out)

def find_balanced_brace(text: str, open_idx: int) -> int:
    depth = 0
    in_str = False
    i, n = open_idx, len(text)
    while i < n:
        ch = text[i]
        if in_str:
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == '"':
                in_str = False
        else:
            if ch == '"':
                in_str = True
            elif ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    return i
        i += 1
    return -1

clean = strip_hcl_comments(src)
m_var = re.search(r'variable\s+"web_hosts"\s*\{', clean)
if not m_var:
    sys.exit(2)
var_end = find_balanced_brace(clean, m_var.end() - 1)
if var_end < 0:
    sys.exit(2)
var_body = clean[m_var.end():var_end]

m_def = re.search(r'\bdefault\s*=\s*\{', var_body)
if not m_def:
    sys.exit(2)
def_end = find_balanced_brace(var_body, m_def.end() - 1)
if def_end < 0:
    sys.exit(2)
default_body = var_body[m_def.end():def_end]

# Walk top-level `"key" = { ... }` entries inside default_body.
hosts = []
pos = 0
entry_re = re.compile(r'"([A-Za-z0-9-]+)"\s*=\s*\{')
ip_re = re.compile(r'\bprivate_ip\s*=\s*"(10\.0\.1\.[0-9]{1,3})"')
primary_key_prefix = "web-" + "1"
while pos < len(default_body):
    m = entry_re.search(default_body, pos)
    if not m:
        break
    key = m.group(1)
    blk_end = find_balanced_brace(default_body, m.end() - 1)
    if blk_end < 0:
        sys.exit(2)
    blk = default_body[m.end():blk_end]
    m_ip = ip_re.search(blk)
    if not m_ip:
        sys.exit(2)
    host_name = "soleur-web-platform" if key == primary_key_prefix else f"soleur-{key}"
    hosts.append({"key": key, "host": host_name, "ip": m_ip.group(1)})
    pos = blk_end + 1

if len(hosts) < 2:
    sys.exit(3)
print(json.dumps(hosts))
PY
)" || {
  echo "CANNOT ESTABLISH: failed to parse >=2 valid web_hosts (host + private_ip) from $VARS_TF." >&2
  exit 3
}

if [[ -z "${BETTERSTACK_QUERY_HOST:-}" || -z "${BETTERSTACK_QUERY_USERNAME:-}" || -z "${BETTERSTACK_QUERY_PASSWORD:-}" ]]; then
  echo "CANNOT ESTABLISH: Better Stack query credentials (BETTERSTACK_QUERY_HOST/USERNAME/PASSWORD) are not set." >&2
  exit 3
fi

# Query both live (BS_CONTROL_TABLE) and S3 archive (BS_CONTROL_TABLE_S3, _row_type = 1)
# via scripts/betterstack-query.sh Mode 1 (single positional SQL arg, `$BS_TABLE` / `$BS_TABLE_S3`
# substitution, explicit `FORMAT JSONEachRow`).
# Push cheap substring filter BEFORE JSONExtractString(SYSLOG_IDENTIFIER) + ORDER BY/LIMIT into
# BOTH parenthesized UNION ALL arms to prevent LIMIT 5000 eviction by chatty non-ci-deploy logs.
SQL="SELECT dt, raw FROM (
  (SELECT dt, raw FROM remote(\$BS_TABLE)
   WHERE dt >= toDateTime('${SINCE_SQL}', 'UTC')
     AND (position(raw, 'pqc_runtime_probe ') > 0 OR position(raw, 'pqc_peer_kex_probe ') > 0)
     AND JSONExtractString(raw, 'SYSLOG_IDENTIFIER') = 'ci-deploy'
   ORDER BY dt DESC
   LIMIT ${LIMIT})
  UNION ALL
  (SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3)
   WHERE _row_type = 1
     AND dt >= toDateTime('${SINCE_SQL}', 'UTC')
     AND (position(raw, 'pqc_runtime_probe ') > 0 OR position(raw, 'pqc_peer_kex_probe ') > 0)
     AND JSONExtractString(raw, 'SYSLOG_IDENTIFIER') = 'ci-deploy'
   ORDER BY dt DESC
   LIMIT ${LIMIT})
)
ORDER BY dt DESC
LIMIT ${LIMIT}
FORMAT JSONEachRow"

RAWOUT="$(
  BS_TABLE="$BS_CONTROL_TABLE" BS_TABLE_S3="$BS_CONTROL_TABLE_S3" \
    bash "$QUERY" "$SQL" 2>/dev/null
)" || {
  echo "CANNOT ESTABLISH: Better Stack query failed (betterstack-query.sh exited non-zero)." >&2
  exit 3
}

GRADE_PY='
import datetime, json, re, sys

expected_list = json.loads(sys.argv[1])
earliest_us = int(sys.argv[2])
raw_text = sys.stdin.read()

# Map host -> ip and ip -> host for expected peer resolution.
expected_hosts = [item["host"] for item in expected_list]
host_to_ip = {item["host"]: item["ip"] for item in expected_list}
ip_to_host = {item["ip"]: item["host"] for item in expected_list}

# Host alias map: historical inngest/primary journal host_name alias -> canonical web host.
HOST_ALIASES = {
    "soleur-inngest-prd": "soleur-web-platform",
}

def canonical_host(h: str) -> str:
    return HOST_ALIASES.get(h, h)

# Strict closed ASCII token grammar matching ci-deploy.sh ADR-323 emission.
# Never match unrestricted \S+ so untrusted log text can never be echoed to public GitHub comments.
RUNTIME_RE = re.compile(
    r"^pqc_runtime_probe "
    r"node=(v[0-9]+\.[0-9]+\.[0-9]+|unknown) "
    r"openssl=([0-9]+\.[0-9]+\.[0-9]+(?:[a-z]|\+[a-z0-9]+)?|unknown) "
    r"ssh_ver=(OpenSSH_[0-9]+\.[0-9]+p[0-9]+|unknown) "
    r"ssh_mlkem=(yes|no|unknown) "
    r"origin_kex_cap=([A-Za-z0-9_-]{1,32})\Z",
    re.ASCII,
)
PEER_OK_RE = re.compile(
    r"^pqc_peer_kex_probe "
    r"peer=(10\.0\.1\.[0-9]{1,3}) "
    r"port=(8443|8445) "
    r"tls=(TLSv1\.3|TLSv1\.2|none) "
    r"kex=([A-Za-z0-9_-]{1,32}) "
    r"result=(ok|error)\Z",
    re.ASCII,
)
PEER_SKIP_RE = re.compile(
    r"^pqc_peer_kex_probe"
    r"(?: peer=(10\.0\.1\.[0-9]{1,3}) port=(8443|8445))? "
    r"skipped=(no_bind|no_roster|no_peers|exec_failed)\Z",
    re.ASCII,
)

def parse_version_tuple(v: str, strip_v: bool = False):
    s = v[1:] if strip_v and v.startswith("v") else v
    m = re.match(r"^([0-9]+)\.([0-9]+)\.([0-9]+)(?:[a-z]|\+[a-z0-9]+)?\Z", s, re.ASCII)
    if not m:
        return None
    return (int(m.group(1)), int(m.group(2)), int(m.group(3)))

def parse_ts_us(outer, inner):
    rt = inner.get("__REALTIME_TIMESTAMP")
    if isinstance(rt, (int, str)) and re.fullmatch(r"[0-9]{10,20}", str(rt), re.ASCII):
        return int(rt)
    dt_str = outer.get("dt") or inner.get("dt") or ""
    if isinstance(dt_str, str) and len(dt_str) >= 19:
        norm = dt_str.replace("T", " ")[:19]
        try:
            dt = datetime.datetime.strptime(norm, "%Y-%m-%d %H:%M:%S").replace(
                tzinfo=datetime.timezone.utc
            )
            return int(dt.timestamp() * 1_000_000)
        except ValueError:
            return None
    return None

def format_utc(ts_us: int) -> str:
    dt = datetime.datetime.fromtimestamp(ts_us / 1_000_000, tz=datetime.timezone.utc)
    return dt.strftime("%Y-%m-%dT%H:%M:%SZ")

latest_runtime = {}   # host -> rec
ever_saw_v24 = {}     # host -> bool
first_v24_ts = {}     # host -> int (earliest v24.* runtime ts_us)
latest_peer = {}      # (host, peer_ip, port) -> rec

total_lines = 0
decoded = 0
malformed_probe_rows = 0
unclocked_probe_rows = 0

for raw_line in raw_text.splitlines():
    line = raw_line.strip()
    if not line:
        continue
    total_lines += 1
    try:
        outer = json.loads(line)
    except Exception:
        continue
    if not isinstance(outer, dict):
        continue
    decoded += 1
    inner_raw = outer.get("raw")
    if isinstance(inner_raw, str):
        try:
            inner = json.loads(inner_raw)
        except Exception:
            continue
    elif isinstance(inner_raw, dict):
        inner = inner_raw
    else:
        inner = outer

    if not isinstance(inner, dict):
        continue
    if inner.get("SYSLOG_IDENTIFIER") != "ci-deploy":
        continue
    msg = inner.get("message")
    if not isinstance(msg, str):
        continue
    if not (msg.startswith("pqc_runtime_probe ") or msg.startswith("pqc_peer_kex_probe ")):
        continue

    host_raw = inner.get("host_name") or inner.get("_HOSTNAME") or outer.get("host_name") or ""
    if not isinstance(host_raw, str) or not host_raw:
        continue
    host = canonical_host(host_raw)
    if host not in host_to_ip:
        continue

    ts_us = parse_ts_us(outer, inner)
    if ts_us is None:
        unclocked_probe_rows += 1
        continue
    if ts_us < earliest_us:
        continue

    m_rt = RUNTIME_RE.match(msg)
    if m_rt:
        rec = {
            "ts_us": ts_us,
            "node": m_rt.group(1),
            "openssl": m_rt.group(2),
            "ssh_ver": m_rt.group(3),
            "ssh_mlkem": m_rt.group(4),
            "origin_kex_cap": m_rt.group(5),
        }
        nv = parse_version_tuple(rec["node"], strip_v=True)
        if nv is not None and nv[0] >= 24:
            ever_saw_v24[host] = True
            if host not in first_v24_ts or ts_us < first_v24_ts[host]:
                first_v24_ts[host] = ts_us
        prev = latest_runtime.get(host)
        if prev is None or ts_us > prev["ts_us"]:
            latest_runtime[host] = rec
        continue

    m_pk = PEER_OK_RE.match(msg)
    if m_pk:
        peer_ip = m_pk.group(1)
        port = m_pk.group(2)
        rec = {
            "ts_us": ts_us,
            "peer": peer_ip,
            "port": port,
            "tls": m_pk.group(3),
            "kex": m_pk.group(4),
            "result": m_pk.group(5),
            "skipped": None,
        }
        key = (host, peer_ip, port)
        prev = latest_peer.get(key)
        if prev is None or ts_us > prev["ts_us"]:
            latest_peer[key] = rec
        continue

    m_ps = PEER_SKIP_RE.match(msg)
    if m_ps:
        peer_ip = m_ps.group(1)
        port = m_ps.group(2)
        skipped_reason = m_ps.group(3)
        target_peers = [peer_ip] if peer_ip else [ip for h, ip in host_to_ip.items() if h != host]
        target_ports = [port] if port else ["8443", "8445"]
        for tp in target_peers:
            for pt in target_ports:
                rec = {
                    "ts_us": ts_us,
                    "peer": tp,
                    "port": pt,
                    "tls": "none",
                    "kex": "none",
                    "result": "error",
                    "skipped": skipped_reason,
                }
                key = (host, tp, pt)
                prev = latest_peer.get(key)
                if prev is None or ts_us > prev["ts_us"]:
                    latest_peer[key] = rec
        continue

    malformed_probe_rows += 1

if total_lines > 0 and decoded == 0:
    print("CANNOT ESTABLISH: Better Stack returned non-JSON output.")
    sys.exit(3)
if unclocked_probe_rows > 0:
    print(f"CANNOT ESTABLISH: {unclocked_probe_rows} ci-deploy probe row(s) had unparseable timestamps.")
    sys.exit(3)
if malformed_probe_rows > 0:
    print(f"CANNOT ESTABLISH: {malformed_probe_rows} ci-deploy probe row(s) failed closed-grammar validation.")
    sys.exit(3)

# Deploy-window coupling bound (5 minutes accommodates peer fan-out between pqc_runtime_probe and post-fanout pqc_peer_kex_probe).
DEPLOY_WINDOW_US = 300_000_000

host_regressions = []
peer_regressions = []
missing_or_pre_release = []
evidence_parts = []

for host in expected_hosts:
    rt = latest_runtime.get(host)
    if rt is None:
        missing_or_pre_release.append(host + ":no_runtime_row")
        continue
    if rt["node"].startswith("v22."):
        if ever_saw_v24.get(host):
            host_regressions.append(host + ":node_rollback=" + rt["node"])
        else:
            missing_or_pre_release.append(host + ":pre_release_" + rt["node"])
        continue

    node_ver = parse_version_tuple(rt["node"], strip_v=True)
    ossl_ver = parse_version_tuple(rt["openssl"], strip_v=False)
    if node_ver is None or node_ver[0] < 24:
        host_regressions.append(host + ":node=" + rt["node"])
    if ossl_ver is None or ossl_ver < (3, 5, 0):
        host_regressions.append(host + ":openssl=" + rt["openssl"])
    if rt["ssh_mlkem"] != "yes":
        host_regressions.append(host + ":ssh_mlkem=" + rt["ssh_mlkem"])
    if rt["origin_kex_cap"] != "X25519MLKEM768":
        host_regressions.append(host + ":origin_kex_cap=" + rt["origin_kex_cap"])

    expected_peers = [(ph, pip) for ph, pip in host_to_ip.items() if ph != host]
    port_summaries = []
    for peer_host, peer_ip in expected_peers:
        for port in ("8443", "8445"):
            pr = latest_peer.get((host, peer_ip, port))
            if pr is None:
                missing_or_pre_release.append(host + ":missing_peer_" + peer_ip + "_port_" + port)
                continue
            if pr["ts_us"] < rt["ts_us"] - 5_000_000 or pr["ts_us"] - rt["ts_us"] > DEPLOY_WINDOW_US:
                missing_or_pre_release.append(host + ":stale_peer_" + peer_ip + "_port_" + port)
                continue
            if pr["skipped"] is not None:
                peer_regressions.append(host + ":peer_" + peer_ip + "_port_" + port + "_skipped=" + pr["skipped"])
                continue
            if pr["tls"] != "TLSv1.3" or pr["kex"] != "X25519MLKEM768" or pr["result"] != "ok":
                # During an initial rolling deploy, a peer still on pre-v24 negotiates TLSv1.3/X25519/ok
                # until that peer finishes upgrading; treat pre-convergence skew as NOT YET instead of regression.
                if (
                    pr["tls"] == "TLSv1.3"
                    and pr["kex"] == "X25519"
                    and pr["result"] == "ok"
                    and (peer_host not in first_v24_ts or pr["ts_us"] < first_v24_ts[peer_host])
                ):
                    missing_or_pre_release.append(host + ":rolling_upgrade_skew_" + peer_ip + "_port_" + port)
                else:
                    peer_regressions.append(
                        host
                        + ":peer_"
                        + peer_ip
                        + "_port_"
                        + port
                        + "_tls="
                        + pr["tls"]
                        + "_kex="
                        + pr["kex"]
                        + "_res="
                        + pr["result"]
                    )
                continue
            port_summaries.append(peer_ip + ":" + port + "=" + pr["tls"] + "/" + pr["kex"])

    evidence_parts.append(
        host
        + "@"
        + format_utc(rt["ts_us"])
        + "(node="
        + rt["node"]
        + ",openssl="
        + rt["openssl"]
        + ",ssh="
        + rt["ssh_ver"]
        + ",mlkem="
        + rt["ssh_mlkem"]
        + ",origin="
        + rt["origin_kex_cap"]
        + ",peers=["
        + ",".join(port_summaries)
        + "])"
    )

all_regressions = host_regressions + peer_regressions
if all_regressions:
    print("ACTION REQUIRED: PQC_REGRESSION — " + ", ".join(all_regressions))
    sys.exit(5)

if missing_or_pre_release:
    print("NOT YET: awaiting complete post-deploy Node 24 PQC rows across all web hosts (" + ", ".join(missing_or_pre_release) + ")")
    sys.exit(2)

print(
    "ACTION REQUIRED: VERIFIED_READY_FOR_LEDGER_FLIP — all expected web hosts ("
    + ", ".join(expected_hosts)
    + ") verified live Node 24 + OpenSSL 3.5+ + ssh_mlkem=yes + origin_kex_cap=X25519MLKEM768 + :8443/:8445 X25519MLKEM768. "
    + "Evidence: "
    + "; ".join(evidence_parts)
    + ". Open the ledger-flip PR promoting :8443/:8445 to hybrid-mlkem, remove the follow-through label from #13840, close #13840, and retire this probe."
)
sys.exit(5)
'

python3 -c "$GRADE_PY" "$EXPECTED_HOSTS_JSON" "$EARLIEST_US" <<<"$RAWOUT"
GRADE_RC=$?
case "$GRADE_RC" in
  2|3|5) exit "$GRADE_RC" ;;
  *)
    echo "CANNOT ESTABLISH: grading subprocess exited unexpectedly with rc=$GRADE_RC." >&2
    exit 3
    ;;
esac
