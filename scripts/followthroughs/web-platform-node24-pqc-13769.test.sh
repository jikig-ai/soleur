#!/usr/bin/env bash
# Fixture unit suite for scripts/followthroughs/web-platform-node24-pqc-13769.sh (#13769).
# Registered in scripts/test-all.sh as scripts/followthroughs/web-platform-node24-pqc-13769.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SUT="$SCRIPT_DIR/web-platform-node24-pqc-13769.sh"
APT_LIB="$REPO_ROOT/apps/web-platform/infra/lib/apt-bounded.sh"

# shellcheck source=../../apps/web-platform/infra/lib/apt-bounded.sh
source "$APT_LIB"

WORK="$(mktemp -d "${TMPDIR:-/var/tmp}/ft-node24-pqc-13769.XXXXXXXX")"
assert_fixture_dir "$WORK"
cleanup() {
  assert_fixture_dir "$WORK"
  rm -rf "$WORK"
}
trap cleanup EXIT

PASS=0
FAIL=0
CASES=0

pass() { printf '  pass: %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '  FAIL: %s\n' "$1"; FAIL=$((FAIL + 1)); }

# Instrument self-test (ADR-193)
_p0="$PASS" _f0="$FAIL"
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [[ "$PASS" -ne $((_p0 + 1)) || "$FAIL" -ne $((_f0 + 1)) ]]; then
  printf '[FATAL] instrument self-test failed\n' >&2
  exit 1
fi
PASS="$_p0"
FAIL="$_f0"

# Synthesized two-host variables.tf (no literal production IP or primary host key).
cat > "$WORK/vars2.tf" <<'EOF'
variable "web_hosts" {
  default = {
    "node-a" = { location = "hel1", private_ip = "10.0.1.91", luks_monitor_profile = "primary", jump = true }
    "web-2"  = { location = "hel1", private_ip = "10.0.1.92", tunnel_connector = true }
  }
}
EOF

cat > "$WORK/vars1.tf" <<'EOF'
variable "web_hosts" {
  default = {
    "node-a" = { location = "hel1", private_ip = "10.0.1.91", luks_monitor_profile = "primary", jump = true }
  }
}
EOF

# Stub betterstack-query.sh that serves $STUB_BQ_FILE or exits $STUB_BQ_RC.
cat > "$WORK/bq.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" > "${STUB_BQ_SQL_LOG:-/dev/null}"
if [[ -n "${STUB_BQ_RC:-}" && "${STUB_BQ_RC}" != "0" ]]; then
  exit "$STUB_BQ_RC"
fi
cat "${STUB_BQ_FILE:-/dev/null}"
EOF
chmod 755 "$WORK/bq.sh"

mk_row() { # <dt> <ts_us> <sid> <host> <message>
  python3 -c 'import json, sys; print(json.dumps({"dt": sys.argv[1], "raw": json.dumps({"__REALTIME_TIMESTAMP": sys.argv[2], "SYSLOG_IDENTIFIER": sys.argv[3], "host_name": sys.argv[4], "message": sys.argv[5]})}))' "$@"
}

run_sut() { # <vars_tf> <bq_file> [extra env...]
  local vtf="$1" bqf="$2"; shift 2
  env \
    BETTERSTACK_QUERY_HOST="https://example.invalid" \
    BETTERSTACK_QUERY_USERNAME="stub-user" \
    BETTERSTACK_QUERY_PASSWORD="stub-pass-not-real" \
    SOLEUR_FT_EARLIEST="2026-12-09T00:00:00Z" \
    PQC_FT_13769_BQ="$WORK/bq.sh" \
    PQC_FT_13769_VARS_TF="$vtf" \
    STUB_BQ_FILE="$bqf" \
    "$@" \
    bash "$SUT" 2>&1
}

TS1="1796800000000000"  # 2026-12-09T07:06:40Z
TS2="1796803600000000"  # 2026-12-09T08:06:40Z

echo "=== web-platform-node24-pqc-13769.test.sh ==="

# Case 1: xtrace with live credential -> exit 78
CASES=$((CASES + 1))
rc=0
out="$(BETTERSTACK_QUERY_PASSWORD="stub" bash -x "$SUT" 2>&1)" || rc=$?
if [[ "$rc" -eq 78 ]]; then
  pass "C1: xtrace with credential bound exits 78"
else
  fail "C1: expected rc=78, got rc=$rc out='$out'"
fi

# Case 2: AP-027 unset / malformed SOLEUR_FT_EARLIEST -> exit 3
CASES=$((CASES + 1))
rc_unset=0; run_sut "$WORK/vars2.tf" /dev/null SOLEUR_FT_EARLIEST="" >/dev/null || rc_unset=$?
rc_bad=0; run_sut "$WORK/vars2.tf" /dev/null SOLEUR_FT_EARLIEST="2026-12-09" >/dev/null || rc_bad=$?
if [[ "$rc_unset" -eq 3 && "$rc_bad" -eq 3 ]]; then
  pass "C2: unset and malformed SOLEUR_FT_EARLIEST fail closed with exit 3 (AP-027)"
else
  fail "C2: expected exit 3/3, got unset=$rc_unset bad=$rc_bad"
fi

# Case 3: missing credentials & query failure -> exit 3
CASES=$((CASES + 1))
rc_nocred=0; run_sut "$WORK/vars2.tf" /dev/null BETTERSTACK_QUERY_PASSWORD="" >/dev/null || rc_nocred=$?
rc_qfail=0; run_sut "$WORK/vars2.tf" /dev/null STUB_BQ_RC=1 >/dev/null || rc_qfail=$?
if [[ "$rc_nocred" -eq 3 && "$rc_qfail" -eq 3 ]]; then
  pass "C3: missing credentials and query error exit 3"
else
  fail "C3: expected exit 3/3, got nocred=$rc_nocred qfail=$rc_qfail"
fi

# Case 4: single-host roster (< 2 hosts) -> exit 3
CASES=$((CASES + 1))
rc=0; out="$(run_sut "$WORK/vars1.tf" /dev/null)" || rc=$?
if [[ "$rc" -eq 3 && "$out" == *">= 2 web hosts"* ]]; then
  pass "C4: single-host roster exits 3 (peer-to-peer ML-KEM requires >= 2 hosts)"
else
  fail "C4: expected rc=3, got rc=$rc out='$out'"
fi

# Case 5: zero rows -> exit 2 (NOT YET)
CASES=$((CASES + 1))
: > "$WORK/empty.jsonl"
rc=0; out="$(run_sut "$WORK/vars2.tf" "$WORK/empty.jsonl")" || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"NOT YET"* ]]; then
  pass "C5: zero rows exits 2 (NOT YET)"
else
  fail "C5: expected rc=2, got rc=$rc out='$out'"
fi

# Case 6: pre-release node=v22.* row -> exit 2 (NOT YET, no false PQC_REGRESSION)
CASES=$((CASES + 1))
{
  mk_row "2026-12-09 07:06:40" "$TS1" "ci-deploy" "soleur-inngest-prd" "pqc_runtime_probe node=v22.23.4 openssl=3.5.9 ssh_ver=OpenSSH_9.2p1 ssh_mlkem=no origin_kex_cap=unknown"
  mk_row "2026-12-09 07:06:40" "$TS1" "ci-deploy" "soleur-web-2" "pqc_runtime_probe node=v22.23.4 openssl=3.5.9 ssh_ver=OpenSSH_9.2p1 ssh_mlkem=no origin_kex_cap=unknown"
} > "$WORK/pre22.jsonl"
rc=0; out="$(run_sut "$WORK/vars2.tf" "$WORK/pre22.jsonl")" || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"NOT YET"* && "$out" != *"PQC_REGRESSION"* ]]; then
  pass "C6: pre-release node=v22.* rows exit 2 (NOT YET, no false regression)"
else
  fail "C6: expected rc=2 NOT YET, got rc=$rc out='$out'"
fi

# Case 7: all hosts green (including soleur-inngest-prd alias) -> exit 5 VERIFIED_READY_FOR_LEDGER_FLIP
#         AND verify SQL uses UNION ALL + _row_type = 1 + LIMIT 5000
CASES=$((CASES + 1))
{
  mk_row "2026-12-09 07:06:40" "$TS1" "ci-deploy" "soleur-inngest-prd" "pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768"
  mk_row "2026-12-09 07:06:40" "$TS1" "ci-deploy" "soleur-inngest-prd" "pqc_peer_kex_probe peer=10.0.1.92 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  mk_row "2026-12-09 07:06:40" "$TS1" "ci-deploy" "soleur-inngest-prd" "pqc_peer_kex_probe peer=10.0.1.92 port=8445 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  mk_row "2026-12-09 07:06:40" "$TS1" "ci-deploy" "soleur-web-2" "pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768"
  mk_row "2026-12-09 07:06:40" "$TS1" "ci-deploy" "soleur-web-2" "pqc_peer_kex_probe peer=10.0.1.91 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  mk_row "2026-12-09 07:06:40" "$TS1" "ci-deploy" "soleur-web-2" "pqc_peer_kex_probe peer=10.0.1.91 port=8445 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
} > "$WORK/green.jsonl"
rc=0; out="$(run_sut "$WORK/vars2.tf" "$WORK/green.jsonl" STUB_BQ_SQL_LOG="$WORK/sql.txt")" || rc=$?
if [[ "$rc" -eq 5 && "$out" == *"VERIFIED_READY_FOR_LEDGER_FLIP"* ]] \
  && grep -qF 'UNION ALL' "$WORK/sql.txt" \
  && grep -qF '_row_type = 1' "$WORK/sql.txt" \
  && grep -qF 'LIMIT 5000' "$WORK/sql.txt"; then
  pass "C7: all hosts green (with soleur-inngest-prd alias) exits 5 VERIFIED_READY_FOR_LEDGER_FLIP and SQL uses hot+archive UNION ALL + _row_type=1 + LIMIT 5000"
else
  fail "C7: expected rc=5 VERIFIED_READY_FOR_LEDGER_FLIP, got rc=$rc out='$out'"
fi

# Case 8: newest v24.* row regresses after an earlier green row -> exit 5 PQC_REGRESSION
CASES=$((CASES + 1))
{
  cat "$WORK/green.jsonl"
  mk_row "2026-12-09 08:06:40" "$TS2" "ci-deploy" "soleur-web-2" "pqc_peer_kex_probe peer=10.0.1.91 port=8445 tls=TLSv1.3 kex=X25519 result=ok"
} > "$WORK/regress.jsonl"
rc=0; out="$(run_sut "$WORK/vars2.tf" "$WORK/regress.jsonl")" || rc=$?
if [[ "$rc" -eq 5 && "$out" == *"PQC_REGRESSION"* && "$out" == *"soleur-web-2:port_8445"* ]]; then
  pass "C8: newest v24.* regression after earlier green row exits 5 PQC_REGRESSION"
else
  fail "C8: expected rc=5 PQC_REGRESSION, got rc=$rc out='$out'"
fi

# Case 9: non-ci-deploy SYSLOG_IDENTIFIER spoofed rows are ignored -> exit 2 (NOT YET)
CASES=$((CASES + 1))
{
  mk_row "2026-12-09 07:06:40" "$TS1" "inngest-webhook" "soleur-web-platform" "pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768"
  mk_row "2026-12-09 07:06:40" "$TS1" "inngest-webhook" "soleur-web-2" "pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768"
} > "$WORK/spoof.jsonl"
rc=0; out="$(run_sut "$WORK/vars2.tf" "$WORK/spoof.jsonl")" || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"NOT YET"* ]]; then
  pass "C9: non-ci-deploy SYSLOG_IDENTIFIER rows are ignored (field isolation)"
else
  fail "C9: expected rc=2 NOT YET on spoofed SYSLOG_IDENTIFIER, got rc=$rc out='$out'"
fi

# Case 10: notify-only contract — script never uses `exit 0` or `exit 1`
CASES=$((CASES + 1))
if ! grep -E '^[[:space:]]*exit[[:space:]]+[01]([[:space:]]|$)' "$SUT" >/dev/null \
  && ! grep -E 'sys\.exit\([01]\)' "$SUT" >/dev/null; then
  pass "C10: notify-only contract verified (zero exit 0 / exit 1 paths in script)"
else
  fail "C10: notify-only script contains forbidden exit 0 or exit 1"
fi

echo
echo "web-platform-node24-pqc-13769.test.sh: $PASS passed, $FAIL failed ($CASES cases)"

MIN_CASES=10
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
