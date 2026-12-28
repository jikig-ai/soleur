#!/usr/bin/env bash
# Unit + mutation + real-betterstack-query.sh suite for scripts/followthroughs/inngest-stunnel-pqc-13778.sh (#13778 Guard 4).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PROBE="$SCRIPT_DIR/inngest-stunnel-pqc-13778.sh"
REAL_BQ="$REPO_ROOT/scripts/betterstack-query.sh"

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

WORK="$(mktemp -d)"
assert_fixture_dir "$WORK"
trap 'assert_fixture_dir "$WORK"; rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
CASES=0
pass() { printf '  pass: %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '  FAIL: %s\n' "$1"; FAIL=$((FAIL + 1)); }

# Instrument self-test (ADR-193)
_p0="$PASS" _f0="$FAIL"
pass "self-test pass" >/dev/null
fail "self-test fail" >/dev/null
if [[ "$PASS" -ne $((_p0 + 1)) || "$FAIL" -ne $((_f0 + 1)) ]]; then
  printf '[FATAL] instrument self-test failed: PASS=%s FAIL=%s\n' "$PASS" "$FAIL" >&2
  exit 2
fi
PASS="$_p0"
FAIL="$_f0"

SHA_A="80e2411111111111111111111111111111111111111111111111111111111111"
SHA_B="99f9999999999999999999999999999999999999999999999999999999999999"

make_phone_row() { # <outer_dt> <marker> <stage> <shipper> <host> <detail>
  jq -nc --arg odt "$1" --arg m "$2" --arg s "$3" --arg sh "$4" --arg h "$5" --arg d "$6" \
    '{dt:$odt, raw:({message:($m+" stage="+$s+" "+$d), marker:$m, stage:$s, shipper:$sh, host:$h, detail:$d, dt:$odt} | tojson)}'
}

make_web_row() { # <outer_dt> <syslog_id> <host_name> <msg>
  jq -nc --arg odt "$1" --arg sid "$2" --arg h "$3" --arg msg "$4" \
    '{dt:$odt, raw:({SYSLOG_IDENTIFIER:$sid, host_name:$h, message:$msg} | tojson)}'
}

# Reusable stub betterstack-query.sh routed via PQC_13778_BQ_BIN
STUB_BQ="$WORK/stub-bq.sh"
cat > "$STUB_BQ" <<'EOF'
#!/usr/bin/env bash
sql="${1:-}"
if [[ -n "${STUB_BQ_RC:-}" && "${STUB_BQ_RC}" != "0" ]]; then
  exit "$STUB_BQ_RC"
fi
if [[ "$sql" == *"SOLEUR_INNGEST_BOOT_STAGE"* ]]; then
  [[ -f "${STUB_Q1:-}" ]] && cat "$STUB_Q1"
else
  [[ -f "${STUB_Q2:-}" ]] && cat "$STUB_Q2"
fi
exit 0
EOF
chmod 755 "$STUB_BQ"

run_probe() { # <probe_script> <q1_file> <q2_file> [extra_env...]
  local p="$1" q1="$2" q2="$3"; shift 3
  env BETTERSTACK_QUERY_HOST="https://ch.invalid" \
      BETTERSTACK_QUERY_USERNAME="u" \
      BETTERSTACK_QUERY_PASSWORD="p" \
      PQC_13778_BQ_BIN="$STUB_BQ" \
      STUB_Q1="$q1" STUB_Q2="$q2" "$@" \
      bash "$p"
}

echo "=== inngest-stunnel-pqc-13778.test.sh (#13778 Guard 4) ==="

# Baseline healthy fixtures (non-canonical fetch_rc=93 pre-existing #11081 must PASS)
GOOD_DETAIL="unit=active nrestarts=0 fetch_rc=93 bind=10.0.1.40:8443 listener=1 served_sha256=$SHA_A cert_sha256=$SHA_A notafter_days=3580 legacy_8288_packets=0 tls_8443_packets=42 nft8443_sha256=$SHA_A nft_rules=7 boot_id=a1b2c3d4 tls_proto=TLSv1.3 tls_kex=X25519MLKEM768"
Q1_OK="$WORK/q1_ok.jsonl"
Q2_OK="$WORK/q2_ok.jsonl"
make_phone_row "2026-12-29T10:00:00Z" "SOLEUR_INNGEST_BOOT_STAGE" "tls-health" "cloud-init-phone-home" "soleur-inngest" "$GOOD_DETAIL" > "$Q1_OK"
{
  make_web_row "2026-12-29T10:05:00Z" "ci-deploy" "soleur-web-platform" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  make_web_row "2026-12-29T10:06:00Z" "ci-deploy" "soleur-web-2" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
} > "$Q2_OK"

# C1: xtrace refusal with live credential -> exit 78
CASES=$((CASES + 1))
rc=0; env BETTERSTACK_QUERY_PASSWORD="secret" bash -x "$PROBE" >/dev/null 2>&1 || rc=$?
if [[ "$rc" -eq 78 ]]; then pass "C1: bash -x with credential exits 78 (#7797)"; else fail "C1: expected 78, got $rc"; fi

# C2: missing credentials -> exit 3 CANNOT ESTABLISH
CASES=$((CASES + 1))
rc=0; out="$(env -i PATH="$PATH" bash "$PROBE" 2>&1)" || rc=$?
if [[ "$rc" -eq 3 && "$out" == *"CANNOT ESTABLISH"* ]]; then pass "C2: missing credentials exits 3"; else fail "C2: rc=$rc out='$out'"; fi

# C3: happy path (with non-canonical fetch_rc=93) -> exit 0 PASS
CASES=$((CASES + 1))
rc=0; out="$(run_probe "$PROBE" "$Q1_OK" "$Q2_OK" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 && "$out" == PASS:* ]]; then pass "C3: dual-endpoint TLSv1.3 X25519MLKEM768 (incl. fetch_rc=93) exits 0 PASS"; else fail "C3: rc=$rc out='$out'"; fi

# C4: pre-replace boot_id only -> exit 2 NOT YET
CASES=$((CASES + 1))
Q1_PRE="$WORK/q1_pre.jsonl"
make_phone_row "2026-12-29T10:00:00Z" "SOLEUR_INNGEST_BOOT_STAGE" "tls-health" "cloud-init-phone-home" "soleur-inngest" "${GOOD_DETAIL/a1b2c3d4/e253aab4}" > "$Q1_PRE"
rc=0; out="$(run_probe "$PROBE" "$Q1_PRE" "$Q2_OK" 2>&1)" || rc=$?
if [[ "$rc" -eq 2 && "$out" == NOT\ YET:* ]]; then pass "C4: pre-replace boot_id e253aab4 exits 2 NOT YET"; else fail "C4: rc=$rc out='$out'"; fi

# C5: causal AP-027 anchor — web probe rows BEFORE t_new_boot_epoch are ignored -> exit 2 NOT YET
CASES=$((CASES + 1))
Q2_EARLY="$WORK/q2_early.jsonl"
{
  make_web_row "2026-12-29T09:59:59Z" "ci-deploy" "soleur-web-platform" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  make_web_row "2026-12-29T09:59:59Z" "ci-deploy" "soleur-web-2" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
} > "$Q2_EARLY"
rc=0; out="$(run_probe "$PROBE" "$Q1_OK" "$Q2_EARLY" 2>&1)" || rc=$?
if [[ "$rc" -eq 2 && "$out" == NOT\ YET:* ]]; then pass "C5: pre-t_new_boot web rows ignored (causal AP-027) -> exit 2 NOT YET"; else fail "C5: rc=$rc out='$out'"; fi

# C6: second-member failure — soleur-web-platform ok, soleur-web-2 classical X25519 -> exit 1 FAIL
CASES=$((CASES + 1))
Q2_DEG="$WORK/q2_deg.jsonl"
{
  make_web_row "2026-12-29T10:05:00Z" "ci-deploy" "soleur-web-platform" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  make_web_row "2026-12-29T10:06:00Z" "ci-deploy" "soleur-web-2" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519 result=ok"
} > "$Q2_DEG"
rc=0; out="$(run_probe "$PROBE" "$Q1_OK" "$Q2_DEG" 2>&1)" || rc=$?
if [[ "$rc" -eq 1 && "$out" == FAIL:* && "$out" == *"soleur-web-2"* ]]; then pass "C6: second-member classical downgrade on soleur-web-2 exits 1 FAIL"; else fail "C6: rc=$rc out='$out'"; fi

# C7: skipped=exec_failed on soleur-web-2 -> exit 1 FAIL; skipped=http_mode -> exit 2 NOT YET
CASES=$((CASES + 1))
Q2_EF="$WORK/q2_ef.jsonl"; Q2_HM="$WORK/q2_hm.jsonl"
{
  make_web_row "2026-12-29T10:05:00Z" "ci-deploy" "soleur-web-platform" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  make_web_row "2026-12-29T10:06:00Z" "ci-deploy" "soleur-web-2" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 skipped=exec_failed"
} > "$Q2_EF"
{
  make_web_row "2026-12-29T10:05:00Z" "ci-deploy" "soleur-web-platform" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  make_web_row "2026-12-29T10:06:00Z" "ci-deploy" "soleur-web-2" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 skipped=http_mode"
} > "$Q2_HM"
rc_ef=0; out_ef="$(run_probe "$PROBE" "$Q1_OK" "$Q2_EF" 2>&1)" || rc_ef=$?
rc_hm=0; out_hm="$(run_probe "$PROBE" "$Q1_OK" "$Q2_HM" 2>&1)" || rc_hm=$?
if [[ "$rc_ef" -eq 1 && "$rc_hm" -eq 2 ]]; then pass "C7: skipped=exec_failed exits 1 FAIL and skipped=http_mode exits 2 NOT YET"; else fail "C7: rc_ef=$rc_ef ($out_ef) rc_hm=$rc_hm ($out_hm)"; fi

# C8: soleur-inngest unhealthy fields (served!=cert, classical tls_kex, TLSv1.2, unit!=active, listener=0, packets=0) -> exit 1 FAIL
CASES=$((CASES + 1))
c8_ok=1
for mut_det in \
  "${GOOD_DETAIL/cert_sha256=$SHA_A/cert_sha256=$SHA_B}" \
  "${GOOD_DETAIL/tls_kex=X25519MLKEM768/tls_kex=X25519}" \
  "${GOOD_DETAIL/tls_proto=TLSv1.3/tls_proto=TLSv1.2}" \
  "${GOOD_DETAIL/unit=active/unit=failed}" \
  "${GOOD_DETAIL/listener=1/listener=0}" \
  "${GOOD_DETAIL/tls_8443_packets=42/tls_8443_packets=0}"; do
  Q1_MISMATCH="$WORK/q1_mis.jsonl"
  make_phone_row "2026-12-29T10:00:00Z" "SOLEUR_INNGEST_BOOT_STAGE" "tls-health" "cloud-init-phone-home" "soleur-inngest" "$mut_det" > "$Q1_MISMATCH"
  rc=0; out="$(run_probe "$PROBE" "$Q1_MISMATCH" "$Q2_OK" 2>&1)" || rc=$?
  if [[ "$rc" -ne 1 || "$out" != FAIL:* ]]; then c8_ok=0; fail "C8 ($mut_det): rc=$rc out='$out'"; break; fi
done
if [[ "$c8_ok" -eq 1 ]]; then pass "C8: unhealthy tls-health fields (sha mismatch, classical kex, TLSv1.2, unit, listener, packets=0) all exit 1 FAIL"; fi

# C9: spoofed SSH_ORIGINAL_COMMAND quoting pqc_inngest_kex_probe mid-line rejected -> exit 2 NOT YET
CASES=$((CASES + 1))
Q2_SPOOF="$WORK/q2_spoof.jsonl"
{
  make_web_row "2026-12-29T10:05:00Z" "ci-deploy" "soleur-web-platform" "SSH_ORIGINAL_COMMAND: echo pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  make_web_row "2026-12-29T10:06:00Z" "ci-deploy" "soleur-web-2" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
} > "$Q2_SPOOF"
rc=0; out="$(run_probe "$PROBE" "$Q1_OK" "$Q2_SPOOF" 2>&1)" || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"soleur-web-platform"* ]]; then pass "C9: unanchored SSH_ORIGINAL_COMMAND spoof rejected -> exit 2 NOT YET"; else fail "C9: rc=$rc out='$out'"; fi

# C10: Q1 LIMIT 12000 (with >2000 below-limit control) & Q2 LIMIT 2000 saturation -> 3, BQ error -> 3, malformed outer_dt -> 3, empty -> 2, ClickHouse " UTC" dt -> 0
CASES=$((CASES + 1))
Q1_SAT="$WORK/q1_sat.jsonl"; Q1_UNDER="$WORK/q1_under.jsonl"; Q2_SAT="$WORK/q2_sat.jsonl"
Q_EMPTY="$WORK/q_empty.jsonl"; : > "$Q_EMPTY"
Q1_BADDT="$WORK/q1_baddt.jsonl"; Q1_UTC="$WORK/q1_utc.jsonl"; Q2_UTC="$WORK/q2_utc.jsonl"
yes "$(cat "$Q1_OK")" | head -n 12000 > "$Q1_SAT"
yes "$(cat "$Q1_OK")" | head -n 2500 > "$Q1_UNDER"
yes "$(head -n 1 "$Q2_OK")" | head -n 2000 > "$Q2_SAT"
make_phone_row "not-a-timestamp" "SOLEUR_INNGEST_BOOT_STAGE" "tls-health" "cloud-init-phone-home" "soleur-inngest" "$GOOD_DETAIL" > "$Q1_BADDT"
make_phone_row "2026-12-29 10:00:00 UTC" "SOLEUR_INNGEST_BOOT_STAGE" "tls-health" "cloud-init-phone-home" "soleur-inngest" "$GOOD_DETAIL" > "$Q1_UTC"
{
  make_web_row "2026-12-29 10:05:00 UTC" "ci-deploy" "soleur-web-platform" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  make_web_row "2026-12-29 10:06:00 UTC" "ci-deploy" "soleur-web-2" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
} > "$Q2_UTC"
rc_sat1=0; run_probe "$PROBE" "$Q1_SAT" "$Q2_OK" >/dev/null 2>&1 || rc_sat1=$?
rc_under=0; run_probe "$PROBE" "$Q1_UNDER" "$Q2_OK" >/dev/null 2>&1 || rc_under=$?
rc_sat2=0; run_probe "$PROBE" "$Q1_OK" "$Q2_SAT" >/dev/null 2>&1 || rc_sat2=$?
rc_emp=0; run_probe "$PROBE" "$Q_EMPTY" "$Q_EMPTY" >/dev/null 2>&1 || rc_emp=$?
rc_err=0; run_probe "$PROBE" "$Q1_OK" "$Q2_OK" STUB_BQ_RC=1 >/dev/null 2>&1 || rc_err=$?
rc_bdt=0; run_probe "$PROBE" "$Q1_BADDT" "$Q2_OK" >/dev/null 2>&1 || rc_bdt=$?
rc_utc=0; run_probe "$PROBE" "$Q1_UTC" "$Q2_UTC" >/dev/null 2>&1 || rc_utc=$?
if [[ "$rc_sat1" -eq 3 && "$rc_under" -eq 0 && "$rc_sat2" -eq 3 && "$rc_emp" -eq 2 && "$rc_err" -eq 3 && "$rc_bdt" -eq 3 && "$rc_utc" -eq 0 ]]; then
  pass "C10: Q1(12000)/Q2(2000) saturation, BQ error, malformed dt -> 3; 2500-row Q1 under-limit & ClickHouse UTC dt -> 0; empty -> 2"
else
  fail "C10: sat1=$rc_sat1 under=$rc_under sat2=$rc_sat2 emp=$rc_emp err=$rc_err bdt=$rc_bdt utc=$rc_utc"
fi

# C11: CHECK-ISO-* self-mutation battery — every single CHECK-ISO-* line in $PROBE (exact cardinality check) must be load-bearing
CASES=$((CASES + 1))
mut_ok=1
probe_iso_count="$(grep -cE '# CHECK-ISO-[A-Z]+' "$PROBE" || true)"
tested_iso_count=0
for spec in \
  "CHECK-ISO-MARKER|phone|FOREIGN_MARKER|tls-health|cloud-init-phone-home|soleur-inngest|ok" \
  "CHECK-ISO-STAGE|phone|SOLEUR_INNGEST_BOOT_STAGE|foreign-stage|cloud-init-phone-home|soleur-inngest|ok" \
  "CHECK-ISO-SHIPPER|phone|SOLEUR_INNGEST_BOOT_STAGE|tls-health|foreign-shipper|soleur-inngest|ok" \
  "CHECK-ISO-HOST|phone|SOLEUR_INNGEST_BOOT_STAGE|tls-health|cloud-init-phone-home|foreign-host|ok" \
  "CHECK-ISO-MSG|phone|SOLEUR_INNGEST_BOOT_STAGE|tls-health|cloud-init-phone-home|soleur-inngest|badmsg" \
  "CHECK-ISO-SYSLOG|web|foreign-unit|soleur-web-platform|x|x|ok"; do
  tested_iso_count=$((tested_iso_count + 1))
  IFS='|' read -r tag kind a b c d mkind <<< "$spec"
  q1_f="$Q1_OK"; q2_f="$Q2_OK"
  if [[ "$kind" == "phone" ]]; then
    q1_f="$WORK/q1_${tag}.jsonl"
    msg_prefix="SOLEUR_INNGEST_BOOT_STAGE stage=tls-health "
    [[ "$mkind" == "badmsg" ]] && msg_prefix="FOREIGN_PREFIX "
    jq -nc --arg odt "2026-12-29T10:00:00Z" --arg m "$a" --arg s "$b" --arg sh "$c" --arg h "$d" --arg det "$GOOD_DETAIL" --arg mp "$msg_prefix" \
      '{dt:$odt, raw:({message:($mp+$det), marker:$m, stage:$s, shipper:$sh, host:$h, detail:$det, dt:$odt} | tojson)}' > "$q1_f"
  else
    q2_f="$WORK/q2_${tag}.jsonl"
    {
      make_web_row "2026-12-29T10:05:00Z" "$a" "$b" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
      make_web_row "2026-12-29T10:06:00Z" "ci-deploy" "soleur-web-2" "pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
    } > "$q2_f"
  fi
  rc_prist=0; run_probe "$PROBE" "$q1_f" "$q2_f" >/dev/null 2>&1 || rc_prist=$?
  mut_p="$WORK/probe_${tag}.sh"
  grep -vF "# $tag" "$PROBE" > "$mut_p"
  rc_mut=0; run_probe "$mut_p" "$q1_f" "$q2_f" >/dev/null 2>&1 || rc_mut=$?
  if [[ "$rc_prist" -ne 2 || "$rc_mut" -ne 0 ]]; then
    fail "C11 ($tag): expected pristine=2 mut=0, got pristine=$rc_prist mut=$rc_mut"
    mut_ok=0
    break
  fi
done
if [[ "$mut_ok" -eq 1 && "$tested_iso_count" -eq "$probe_iso_count" ]]; then
  pass "C11: all $tested_iso_count CHECK-ISO-* isolation lines verified load-bearing by self-mutation"
elif [[ "$mut_ok" -eq 1 ]]; then
  fail "C11: CHECK-ISO-* cardinality drift (tested=$tested_iso_count probe=$probe_iso_count)"
fi

# C12: real scripts/betterstack-query.sh exercised via shimmed curl — asserts EACH query carries remote($BS_TABLE) UNION ALL s3Cluster(primary, $BS_TABLE_S3) with _row_type = 1
CASES=$((CASES + 1))
SHIM_BIN="$WORK/real-bq-bin"
mkdir -p "$SHIM_BIN"
cat > "$SHIM_BIN/curl" <<'EOF'
#!/usr/bin/env bash
body=""
prev=""
for arg in "$@"; do
  if [[ "$prev" == "--data-binary" || "$prev" == "-d" ]]; then body="$arg"; fi
  prev="$arg"
done
if [[ "$body" == "@-" ]]; then body="$(cat)"; fi
if [[ "$body" == *"SOLEUR_INNGEST_BOOT_STAGE"* ]]; then
  printf '%s\n' "$body" > "$SHIM_SQL_Q1"
  cat "$SHIM_Q1"
else
  printf '%s\n' "$body" > "$SHIM_SQL_Q2"
  cat "$SHIM_Q2"
fi
exit 0
EOF
chmod 755 "$SHIM_BIN/curl"
SQL_Q1="$WORK/real-bq-q1.sql"; SQL_Q2="$WORK/real-bq-q2.sql"; : > "$SQL_Q1"; : > "$SQL_Q2"
rc=0
out="$(env PATH="$SHIM_BIN:$PATH" \
  BETTERSTACK_QUERY_HOST="eu-fsn-3-connect.betterstackdata.com" \
  BETTERSTACK_QUERY_USERNAME="u" \
  BETTERSTACK_QUERY_PASSWORD="p" \
  PQC_13778_BQ_BIN="$REAL_BQ" \
  SHIM_SQL_Q1="$SQL_Q1" SHIM_SQL_Q2="$SQL_Q2" SHIM_Q1="$Q1_OK" SHIM_Q2="$Q2_OK" \
  bash "$PROBE" 2>&1)" || rc=$?
if [[ "$rc" -eq 0 && "$out" == PASS:* ]] \
  && grep -qF 'remote(t520508_soleur_inngest_vector_prd_3_logs)' "$SQL_Q1" \
  && grep -qF 's3Cluster(primary, t520508_soleur_inngest_vector_prd_3_s3)' "$SQL_Q1" \
  && grep -qF '_row_type = 1' "$SQL_Q1" \
  && grep -qF 'remote(t520508_soleur_inngest_vector_prd_3_logs)' "$SQL_Q2" \
  && grep -qF 's3Cluster(primary, t520508_soleur_inngest_vector_prd_3_s3)' "$SQL_Q2" \
  && grep -qF '_row_type = 1' "$SQL_Q2"; then
  pass "C12: real betterstack-query.sh transmits hot remote(\$BS_TABLE) UNION ALL s3Cluster(primary, \$BS_TABLE_S3) (_row_type = 1) on BOTH queries and returns PASS"
else
  fail "C12: real betterstack-query.sh integration failed (rc=$rc out='$out')"
fi

echo ""
echo "inngest-stunnel-pqc-13778.test.sh: $PASS passed, $FAIL failed ($CASES cases)"

MIN_CASES=12
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] accounting mismatch: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
