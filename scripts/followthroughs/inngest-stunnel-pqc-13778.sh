#!/usr/bin/env bash
# inngest-stunnel-pqc-13778.sh -- dual-endpoint live wire KEX follow-through probe (#13778, Wave 3.2 of Epic #13780).
#
# Proves BOTH ends of the private-network Inngest TLS link (10.0.1.40:8443) after the operator-authorized
# Ubuntu 26.04 inngest-host-replace + op=resume + post-resume web deploy:
#   1) soleur-inngest direct phone-home `tls-health` row with `tls_proto=` on a post-replace boot_id
#      (!= e253aab4, matching ^[0-9a-f]{8}$): latest row of latest post-replace boot_id (B_new) must carry
#      unit=active, listener=1, served_sha256 == cert_sha256 (both ^[0-9a-f]{64}$),
#      tls_proto=TLSv1.3, tls_kex=X25519MLKEM768, tls_8443_packets > 0.
#      Causal anchor: t_new_boot_epoch = min(outer ClickHouse .dt epoch) across B_new rows.
#   2) web-host ci-deploy journald `pqc_inngest_kex_probe` rows (SYSLOG_IDENTIFIER == "ci-deploy")
#      at or after t_new_boot_epoch (outer ClickHouse .dt >= t_new_boot_epoch, never SQL-interpolated)
#      on BOTH `soleur-web-platform` and `soleur-web-2`, matched by anchored whole-line regex:
#      latest post-boot row per host must read `tls=TLSv1.3 kex=X25519MLKEM768 result=ok`.
#
# Exit semantics (scripts/sweep-followthroughs.sh contract):
#   0  = PASS (both soleur-inngest and both web hosts verified TLSv1.3 + X25519MLKEM768 post-replace)
#   1  = FAIL (post-replace row shows non-TLSv1.3, non-X25519MLKEM768, result=error, skipped=exec_failed, or unhealthy terminator)
#   2  = NOT YET (no post-replace tls-health row yet, missing post-boot web probe on either host, skipped=http_mode, or empty query)
#   3  = CANNOT ESTABLISH (missing tools/secrets, Better Stack query error, LIMIT saturation, or malformed parser/timestamp output)
#   78 = refused to run under xtrace while a credential is set (#7797)
# RETIREMENT: in PR 2 (Closes #13778) delete scripts/followthroughs/inngest-stunnel-pqc-13778.{sh,test.sh}
#   and remove registrations from scripts/test-all.sh, scripts/lib/test-affected-paths.sh,
#   scripts/suite-durations.tsv, and scripts/suite-shard-legs.tsv (BASELINE_DECLARED_PROBES keeps its line: the plan stays).
set -uo pipefail

case "$-" in
  *x*)
    if [ -n "${BETTERSTACK_QUERY_PASSWORD:+x}${GH_TOKEN:+x}${GITHUB_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac
if [[ "${SHELLOPTS:-}" == *xtrace* ]] && [ -n "${BETTERSTACK_QUERY_PASSWORD:+x}${GH_TOKEN:+x}${GITHUB_TOKEN:+x}" ]; then
  printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
  exit 78
fi

Q1_LIMIT=12000
Q2_LIMIT=2000
PRE_REPLACE_BOOT_ID="${PQC_13778_PRE_BOOT_ID:-e253aab4}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BQ="${PQC_13778_BQ_BIN:-$HERE/../betterstack-query.sh}"

for need in jq python3 wc rm mktemp; do
  command -v "$need" >/dev/null 2>&1 || { echo "CANNOT ESTABLISH: $need is not installed"; exit 3; }
done
for v in BETTERSTACK_QUERY_HOST BETTERSTACK_QUERY_USERNAME BETTERSTACK_QUERY_PASSWORD; do
  [ -n "${!v:-}" ] || { echo "CANNOT ESTABLISH: $v is not set"; exit 3; }
done
[ -x "$BQ" ] || { echo "CANNOT ESTABLISH: betterstack-query.sh is not executable at $BQ"; exit 3; }

WORK="$(mktemp -d)" || { echo "CANNOT ESTABLISH: mktemp failed"; exit 3; }
trap 'rm -rf "$WORK"' EXIT

# Static SQL queries (hot remote($BS_TABLE) UNION ALL archive s3Cluster(primary, $BS_TABLE_S3) with _row_type = 1).
# Q1 uses SELECT DISTINCT + LIMIT 12000 so 30 days of 5-min tls-health rows (~8640 rows) never saturate LIMIT 2000.
# Zero interpolation of Query 1 values into Query 2 SQL (causal t_new_boot filter runs locally on outer .dt).
SQL_TLS_HEALTH="SELECT DISTINCT dt, raw FROM (
  SELECT dt, raw FROM remote(\$BS_TABLE)
  WHERE dt >= now() - INTERVAL 30 DAY
    AND position(raw, 'SOLEUR_INNGEST_BOOT_STAGE') > 0
    AND position(raw, 'tls-health') > 0
    AND position(raw, 'tls_proto=') > 0
  UNION ALL
  SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3)
  WHERE _row_type = 1
    AND dt >= now() - INTERVAL 30 DAY
    AND position(raw, 'SOLEUR_INNGEST_BOOT_STAGE') > 0
    AND position(raw, 'tls-health') > 0
    AND position(raw, 'tls_proto=') > 0
) ORDER BY dt DESC LIMIT ${Q1_LIMIT} FORMAT JSONEachRow"

SQL_WEB_PROBE="SELECT DISTINCT dt, raw FROM (
  SELECT dt, raw FROM remote(\$BS_TABLE)
  WHERE dt >= now() - INTERVAL 30 DAY
    AND position(raw, 'pqc_inngest_kex_probe') > 0
    AND position(raw, 'ci-deploy') > 0
  UNION ALL
  SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3)
  WHERE _row_type = 1
    AND dt >= now() - INTERVAL 30 DAY
    AND position(raw, 'pqc_inngest_kex_probe') > 0
    AND position(raw, 'ci-deploy') > 0
) ORDER BY dt DESC LIMIT ${Q2_LIMIT} FORMAT JSONEachRow"

run_bq() {
  local label="$1" sql="$2" out_name="$3" limit="$4" rc=0 lines
  "$BQ" "$sql" > "$WORK/$out_name" 2>/dev/null || rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "CANNOT ESTABLISH: Better Stack query for $label failed (rc=$rc)"
    exit 3
  fi
  lines="$(wc -l < "$WORK/$out_name" | tr -d ' ')"
  if [ "$lines" -ge "$limit" ]; then
    echo "CANNOT ESTABLISH: $label query saturated LIMIT $limit (rows=$lines)"
    exit 3
  fi
}

run_bq "soleur-inngest tls-health" "$SQL_TLS_HEALTH" "q1.jsonl" "$Q1_LIMIT"

# Isolate direct phone-home tls-health rows on decoded envelope fields (each CHECK-ISO-* line is mutation-tested).
jq -c '
  . as $outer |
  (.raw | if type == "string" then (fromjson? // empty) else . end) |
  select(type == "object") |
  select(.marker == "SOLEUR_INNGEST_BOOT_STAGE") | # CHECK-ISO-MARKER
  select(.stage == "tls-health") | # CHECK-ISO-STAGE
  select(.shipper == "cloud-init-phone-home") | # CHECK-ISO-SHIPPER
  select(.host == "soleur-inngest") | # CHECK-ISO-HOST
  select((.message | type == "string") and (.message | startswith("SOLEUR_INNGEST_BOOT_STAGE stage=tls-health "))) | # CHECK-ISO-MSG
  {outer_dt: $outer.dt, detail: (.detail // "")}
' "$WORK/q1.jsonl" > "$WORK/q1_iso.jsonl" 2>/dev/null || { echo "CANNOT ESTABLISH: jq isolation failed on q1"; exit 3; }

run_bq "ci-deploy pqc_inngest_kex_probe" "$SQL_WEB_PROBE" "q2.jsonl" "$Q2_LIMIT"

# Isolate journald ci-deploy rows by SYSLOG_IDENTIFIER.
jq -c '
  . as $outer |
  (.raw | if type == "string" then (fromjson? // empty) else . end) |
  select(type == "object") |
  select(.SYSLOG_IDENTIFIER == "ci-deploy") | # CHECK-ISO-SYSLOG
  {outer_dt: $outer.dt, host: (.host_name // .host // ""), message: (.message // "")}
' "$WORK/q2.jsonl" > "$WORK/q2_iso.jsonl" 2>/dev/null || { echo "CANNOT ESTABLISH: jq isolation failed on q2"; exit 3; }

python3 - "$WORK/q1_iso.jsonl" "$WORK/q2_iso.jsonl" "$PRE_REPLACE_BOOT_ID" <<'PY'
import datetime
import json
import re
import sys

q1_path, q2_path, pre_boot = sys.argv[1], sys.argv[2], sys.argv[3]

def parse_dt(s):
    if not isinstance(s, str) or not s.strip():
        return None
    val = s.strip()
    if val.endswith(" UTC"):
        val = val[:-4] + "+00:00"
    elif val.endswith("Z"):
        val = val[:-1] + "+00:00"
    if " " in val and "T" not in val:
        val = val.replace(" ", "T", 1)
    if "+" not in val[10:] and "-" not in val[10:]:
        val += "+00:00"
    try:
        return datetime.datetime.fromisoformat(val).timestamp()
    except ValueError:
        return None

def parse_kv(detail):
    out = {}
    for tok in str(detail).split():
        if "=" in tok:
            k, v = tok.split("=", 1)
            out[k] = v
    return out

def main():
    hex8 = re.compile(r"^[0-9a-f]{8}$")
    hex64 = re.compile(r"^[0-9a-f]{64}$")

    tls_rows = []
    with open(q1_path, encoding="utf-8") as f:
        for idx, line in enumerate(f):
            line = line.strip()
            if not line:
                continue
            row = json.loads(line)
            ep = parse_dt(row.get("outer_dt"))
            if ep is None:
                print("CANNOT ESTABLISH: unreadable outer_dt in soleur-inngest tls-health row")
                sys.exit(3)
            kv = parse_kv(row.get("detail", ""))
            bid = kv.get("boot_id", "")
            if "tls_proto" not in kv or not hex8.match(bid) or bid == pre_boot:
                continue
            # Query 1 is ORDER BY dt DESC: lower idx is newer on equal timestamps.
            tls_rows.append((ep, -idx, row.get("outer_dt"), bid, kv))

    if not tls_rows:
        print(f"NOT YET: awaiting post-replace soleur-inngest tls-health row (boot_id != {pre_boot} with tls_proto=)")
        sys.exit(2)

    # Select latest post-replace boot_id (B_new) by (outer ClickHouse .dt, -idx)
    tls_rows.sort(key=lambda r: (r[0], r[1]))
    latest_boot = tls_rows[-1][3]
    boot_rows = [r for r in tls_rows if r[3] == latest_boot]
    t_new_boot_epoch = boot_rows[0][0]
    t_new_boot_str = boot_rows[0][2]
    latest_ep, _, latest_dt, _, latest_kv = boot_rows[-1]

    # Grade latest soleur-inngest tls-health row on B_new
    unit = latest_kv.get("unit", "")
    listener = latest_kv.get("listener", "")
    served = latest_kv.get("served_sha256", "")
    cert = latest_kv.get("cert_sha256", "")
    tproto = latest_kv.get("tls_proto", "")
    tkex = latest_kv.get("tls_kex", "")
    pkts_raw = latest_kv.get("tls_8443_packets", "")
    pkts = int(pkts_raw) if (pkts_raw.isascii() and pkts_raw.isdigit()) else -1

    inngest_errs = []
    if unit != "active":
        inngest_errs.append(f"unit={unit}")
    if listener != "1":
        inngest_errs.append(f"listener={listener}")
    if not (hex64.match(served) and hex64.match(cert) and served == cert):
        inngest_errs.append("served_sha256!=cert_sha256")
    if tproto != "TLSv1.3":
        inngest_errs.append(f"tls_proto={tproto}")
    if tkex != "X25519MLKEM768":
        inngest_errs.append(f"tls_kex={tkex}")
    if pkts <= 0:
        inngest_errs.append(f"tls_8443_packets={pkts_raw}")

    if inngest_errs:
        print(f"FAIL: soleur-inngest tls-health on boot_id={latest_boot} ({latest_dt}) failed: {', '.join(inngest_errs)}")
        sys.exit(1)

    # Grade Query 2: anchored pqc_inngest_kex_probe on both web hosts at/after t_new_boot_epoch
    re_res = re.compile(
        r"^pqc_inngest_kex_probe target=10\.0\.1\.40 port=8443 "
        r"tls=(TLSv1\.[23]|none) kex=([A-Za-z0-9._-]{1,32}) result=(ok|error)$"
    )
    re_skip = re.compile(
        r"^pqc_inngest_kex_probe target=10\.0\.1\.40 port=8443 skipped=(http_mode|exec_failed)$"
    )

    required_hosts = ("soleur-web-platform", "soleur-web-2")
    latest_by_host = {}
    with open(q2_path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            row = json.loads(line)
            host = row.get("host", "")
            if host not in required_hosts:
                continue
            ep = parse_dt(row.get("outer_dt"))
            if ep is None:
                print("CANNOT ESTABLISH: unreadable outer_dt in ci-deploy pqc_inngest_kex_probe row")
                sys.exit(3)
            if ep < t_new_boot_epoch:
                continue
            msg = str(row.get("message", "")).strip()
            m_res = re_res.match(msg)
            m_skip = re_skip.match(msg) if not m_res else None
            if not m_res and not m_skip:
                continue
            prev = latest_by_host.get(host)
            # Query 2 is ORDER BY dt DESC: keep first (newest) row on equal timestamps.
            if prev is None or ep > prev[0]:
                if m_res:
                    latest_by_host[host] = (ep, row.get("outer_dt"), "res", m_res.group(1), m_res.group(2), m_res.group(3))
                else:
                    latest_by_host[host] = (ep, row.get("outer_dt"), "skip", m_skip.group(1), "", "")

    fail_reasons = []
    not_yet_reasons = []
    for host in required_hosts:
        rec = latest_by_host.get(host)
        if rec is None:
            not_yet_reasons.append(f"{host}: missing post-boot pqc_inngest_kex_probe (>= {t_new_boot_str})")
            continue
        _, dt_s, kind, a, b, c = rec
        if kind == "skip":
            if a == "exec_failed":
                fail_reasons.append(f"{host} ({dt_s}): skipped=exec_failed")
            else:
                not_yet_reasons.append(f"{host} ({dt_s}): skipped={a}")
        else:
            if a != "TLSv1.3" or b != "X25519MLKEM768" or c != "ok":
                fail_reasons.append(f"{host} ({dt_s}): tls={a} kex={b} result={c}")

    if fail_reasons:
        print(f"FAIL: post-replace web-container pqc_inngest_kex_probe failed (boot_id={latest_boot}): {'; '.join(fail_reasons)}")
        sys.exit(1)

    if not_yet_reasons:
        print(f"NOT YET: soleur-inngest boot_id={latest_boot} is TLSv1.3/X25519MLKEM768, awaiting web probes: {'; '.join(not_yet_reasons)}")
        sys.exit(2)

    print(
        f"PASS: dual-endpoint TLSv1.3 X25519MLKEM768 verified on soleur-inngest "
        f"(boot_id={latest_boot}, t_new_boot={t_new_boot_str}) and web hosts ({', '.join(required_hosts)})"
    )
    sys.exit(0)

try:
    main()
except SystemExit:
    raise
except Exception as exc:
    print(f"CANNOT ESTABLISH: unexpected parser error ({type(exc).__name__})")
    sys.exit(3)
PY
