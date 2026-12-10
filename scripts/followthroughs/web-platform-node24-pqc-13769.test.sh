#!/usr/bin/env bash
# Unit & discrimination tests for scripts/followthroughs/web-platform-node24-pqc-13769.sh (#13769).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
PROBE="$SCRIPT_DIR/web-platform-node24-pqc-13769.sh"
APT_LIB="$ROOT/apps/web-platform/infra/lib/apt-bounded.sh"

# shellcheck source=../../apps/web-platform/infra/lib/apt-bounded.sh
source "$APT_LIB"
# shellcheck source=../lib/betterstack-sources.sh
source "$ROOT/scripts/lib/betterstack-sources.sh"

WORK="$(mktemp -d)"
assert_fixture_dir "$WORK"
cleanup() {
  assert_fixture_dir "$WORK"
  rm -rf "$WORK"
}
trap cleanup EXIT

PASS=0
FAIL=0
CASES=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

# Instrument self-test (ADR-193): prove both pass() and fail() move their counters.
_p0="$PASS" _f0="$FAIL"
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [[ "$PASS" -ne $((_p0 + 1)) || "$FAIL" -ne $((_f0 + 1)) ]]; then
  printf '[FATAL] instrument self-test failed: PASS=%s FAIL=%s\n' "$PASS" "$FAIL" >&2
  exit 1
fi
PASS="$_p0"
FAIL="$_f0"

assert_eq() {
  local label="$1" got="$2" want="$3"
  CASES=$((CASES + 1))
  if [[ "$got" == "$want" ]]; then pass "$label"; else fail "$label (got='$got' want='$want')"; fi
}

# Build a fake betterstack-query.sh stub that enforces Mode 1 positional raw SQL
# (single arg starting with SELECT and ending with FORMAT JSONEachRow, rejecting flags with rc 64).
FAKE_BQ="$WORK/fake-bq.sh"
cat > "$FAKE_BQ" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ $# -ne 1 ]]; then
  echo "FAKE_BQ: expected 1 positional SQL arg (Mode 1), got $#: $*" >&2
  exit 64
fi
if ! [[ "$1" =~ ^[[:space:]]*SELECT[[:space:]] ]]; then
  echo "FAKE_BQ: arg 1 is not Mode 1 SELECT SQL: $1" >&2
  exit 64
fi
if ! [[ "$1" == *"FORMAT JSONEachRow"* ]]; then
  echo "FAKE_BQ: Mode 1 SQL missing FORMAT JSONEachRow" >&2
  exit 64
fi
printf '%s\n' "$1" > "$FAKE_BQ_SQL_LOG"
cat "$FAKE_BQ_FIXTURE"
EOF
chmod +x "$FAKE_BQ"

# Build synthetic variables.tf fixtures without adding literal primary-key strings to repo source (web-hosts-generic ratchet).
PRIMARY_KEY="web""-1"
SYNTH_VARS="$WORK/variables.tf"
cat > "$SYNTH_VARS" <<EOF
# Leading comment with stray { brace }
variable "web_hosts" {
  default = {
    /* block comment with } */
    "$PRIMARY_KEY" = {
      private_ip = "10.0.1.91"
      meta = { role = "primary" }
      luks_monitor_profile = "primary"
    }
    "web-2" = {
      private_ip = "10.0.1.92"
      meta = { role = "secondary" } // trailing comment with {
      luks_monitor_profile = "secondary"
    }
  }
}
EOF

# Build a 3-host synthetic variables.tf to test (host, peer_ip, port) multi-peer grading.
THREE_VARS="$WORK/variables-3.tf"
cat > "$THREE_VARS" <<EOF
variable "web_hosts" {
  default = {
    "$PRIMARY_KEY" = {
      private_ip = "10.0.1.91"
      luks_monitor_profile = "primary"
    }
    "web-2" = {
      private_ip = "10.0.1.92"
      luks_monitor_profile = "secondary"
    }
    "web-3" = {
      private_ip = "10.0.1.93"
      luks_monitor_profile = "secondary"
    }
  }
}
EOF

# Build a 1-host broken variables.tf (< 2 hosts fail-closed test)
ONE_HOST_VARS="$WORK/one-host.tf"
cat > "$ONE_HOST_VARS" <<EOF
variable "web_hosts" {
  default = {
    "$PRIMARY_KEY" = {
      private_ip = "10.0.1.91"
      luks_monitor_profile = "primary"
    }
  }
}
EOF

make_row() {
  local dt="$1" ts_us="$2" host="$3" ident="$4" msg="$5"
  python3 - "$dt" "$ts_us" "$host" "$ident" "$msg" <<'PY'
import json, sys
dt, ts_us, host, ident, msg = sys.argv[1:6]
inner = {"host_name": host, "SYSLOG_IDENTIFIER": ident, "message": msg}
if ts_us != "NONE":
    inner["__REALTIME_TIMESTAMP"] = ts_us
print(json.dumps({"dt": dt, "raw": json.dumps(inner)}))
PY
}

run_probe() {
  local fixture="$1" vars_tf="${2:-$SYNTH_VARS}" earliest="${3-2026-12-09T12:00:00Z}"
  FAKE_BQ_FIXTURE="$fixture" \
  FAKE_BQ_SQL_LOG="$WORK/last.sql" \
  PQC_FT_13769_BQ="$FAKE_BQ" \
  PQC_FT_13769_VARS_TF="$vars_tf" \
  BETTERSTACK_QUERY_HOST="eu-north-1-connect.betterstackdata.com" \
  BETTERSTACK_QUERY_USERNAME="u" \
  BETTERSTACK_QUERY_PASSWORD="p" \
  SOLEUR_FT_EARLIEST="$earliest" \
  bash "$PROBE" 2>&1
}

write_green_2host_fixture() {
  local out_file="$1" ident="${2:-ci-deploy}" rel
  [[ "$out_file" == "$WORK/"* ]] || { echo "FATAL: fixture path outside WORK: '$out_file'" >&2; return 2; }
  rel="${out_file#"$WORK/"}"
  {
    make_row "2026-12-09 13:00:00" "1796821200000000" "soleur-inngest-prd" "$ident" "pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768"
    make_row "2026-12-09 13:00:35" "1796821235000000" "soleur-inngest-prd" "$ident" "pqc_peer_kex_probe peer=10.0.1.92 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
    make_row "2026-12-09 13:00:36" "1796821236000000" "soleur-inngest-prd" "$ident" "pqc_peer_kex_probe peer=10.0.1.92 port=8445 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
    make_row "2026-12-09 13:00:20" "1796821220000000" "soleur-web-2" "$ident" "pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768"
    make_row "2026-12-09 13:00:25" "1796821225000000" "soleur-web-2" "$ident" "pqc_peer_kex_probe peer=10.0.1.91 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
    make_row "2026-12-09 13:00:26" "1796821226000000" "soleur-web-2" "$ident" "pqc_peer_kex_probe peer=10.0.1.91 port=8445 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  } > "$WORK/$rel"
}

echo "=== web-platform-node24-pqc-13769.test.sh ==="

# Case 0: Static notify-only closure contract (ADR-343 C1) — zero exit 0/1 or sys.exit(0|1) paths
CASES=$((CASES + 1))
if ! grep -Eq '^[[:space:]]*(exit[[:space:]]+[01]\b|sys\.exit\([01]\))' "$PROBE"; then
  pass "Case 0: probe script carries zero exit 0/1 or sys.exit(0|1) notify-only violations"
else
  fail "Case 0: probe script contains forbidden exit 0/1 path"
fi

# Case 1: xtrace refusal with live password (#7797) -> exit 78
rc=0
out=$(BETTERSTACK_QUERY_PASSWORD="secret" bash -x "$PROBE" 2>&1) || rc=$?
assert_eq "Case 1: xtrace with password exits 78" "$rc" "78"

# Case 2: AP-027 fail-closed when SOLEUR_FT_EARLIEST unset or malformed -> exit 3
: > "$WORK/empty.jsonl"
rc=0
out=$(run_probe "$WORK/empty.jsonl" "$SYNTH_VARS" "") || rc=$?
assert_eq "Case 2a: empty SOLEUR_FT_EARLIEST exits 3" "$rc" "3"
rc=0
out=$(run_probe "$WORK/empty.jsonl" "$SYNTH_VARS" "2026-12-09") || rc=$?
assert_eq "Case 2b: malformed SOLEUR_FT_EARLIEST exits 3" "$rc" "3"

# Case 3: < 2 hosts parsed from variables.tf -> exit 3
rc=0
out=$(run_probe "$WORK/empty.jsonl" "$ONE_HOST_VARS") || rc=$?
assert_eq "Case 3: < 2 web hosts in variables.tf exits 3" "$rc" "3"

# Case 4: empty result set -> exit 2 (NOT YET) + SQL checks UNION ALL, _row_type = 1, SYSLOG_IDENTIFIER pushdown, inner LIMIT, FORMAT JSONEachRow
rc=0
out=$(run_probe "$WORK/empty.jsonl") || rc=$?
assert_eq "Case 4a: empty Better Stack rows exits 2 (NOT YET)" "$rc" "2"
CASES=$((CASES + 1))
sql_text="$(cat "$WORK/last.sql")"
if [[ "$sql_text" == *"UNION ALL"* && "$sql_text" == *"_row_type = 1"* && "$sql_text" == *"JSONExtractString(raw, 'SYSLOG_IDENTIFIER') = 'ci-deploy'"* && "$sql_text" == *"FORMAT JSONEachRow"* ]]; then
  pass "Case 4b: SQL includes UNION ALL, _row_type = 1, SYSLOG_IDENTIFIER pushdown, and FORMAT JSONEachRow"
else
  fail "Case 4b: SQL missing required clauses ($sql_text)"
fi
CASES=$((CASES + 1))
limit_occurrences=$(grep -c "LIMIT 5000" "$WORK/last.sql" || true)
if [[ "$limit_occurrences" -ge 3 ]]; then
  pass "Case 4c: SQL pushes LIMIT 5000 into both UNION ALL arms plus outer query"
else
  fail "Case 4c: expected >=3 LIMIT 5000 clauses, got $limit_occurrences"
fi

# Case 5: pre-release node=v22.* rows -> exit 2 (NOT YET, not regression)
{
  make_row "2026-12-09 13:00:00" "1796821200000000" "soleur-inngest-prd" "ci-deploy" "pqc_runtime_probe node=v22.23.4 openssl=3.5.9 ssh_ver=OpenSSH_9.2p1 ssh_mlkem=no origin_kex_cap=X25519MLKEM768"
  make_row "2026-12-09 13:00:01" "1796821201000000" "soleur-web-2" "ci-deploy" "pqc_runtime_probe node=v22.23.4 openssl=3.5.9 ssh_ver=OpenSSH_9.2p1 ssh_mlkem=no origin_kex_cap=X25519MLKEM768"
} > "$WORK/v22.jsonl"
CASES=$((CASES + 1))
rc=0
out=$(run_probe "$WORK/v22.jsonl") || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"NOT YET"* && "$out" == *"pre_release_v22.23.4"* ]]; then
  pass "Case 5: pre-release v22.* rows exit 2 (NOT YET)"
else
  fail "Case 5: expected exit 2 NOT YET, got rc=$rc out=$out"
fi

# Case 6: v24 -> v22 rollback is PQC_REGRESSION (exit 5), not NOT YET
{
  make_row "2026-12-09 13:00:00" "1796821200000000" "soleur-inngest-prd" "ci-deploy" "pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768"
  make_row "2026-12-09 13:05:00" "1796821500000000" "soleur-inngest-prd" "ci-deploy" "pqc_runtime_probe node=v22.23.4 openssl=3.5.9 ssh_ver=OpenSSH_9.2p1 ssh_mlkem=no origin_kex_cap=X25519MLKEM768"
  make_row "2026-12-09 13:00:00" "1796821200000000" "soleur-web-2" "ci-deploy" "pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768"
} > "$WORK/rollback.jsonl"
CASES=$((CASES + 1))
rc=0
out=$(run_probe "$WORK/rollback.jsonl") || rc=$?
if [[ "$rc" -eq 5 && "$out" == *"PQC_REGRESSION"* && "$out" == *"node_rollback=v22.23.4"* ]]; then
  pass "Case 6: v24 -> v22 rollback exits 5 (PQC_REGRESSION)"
else
  fail "Case 6: expected exit 5 node_rollback, got rc=$rc out=$out"
fi

# Case 7: all hosts green (including soleur-inngest-prd alias) -> exit 5 VERIFIED_READY_FOR_LEDGER_FLIP + evidence summary + label removal
write_green_2host_fixture "$WORK/green.jsonl" "ci-deploy"
CASES=$((CASES + 1))
rc=0
out=$(run_probe "$WORK/green.jsonl") || rc=$?
if [[ "$rc" -eq 5 && "$out" == *"VERIFIED_READY_FOR_LEDGER_FLIP"* && "$out" == *"Evidence:"* && "$out" == *"remove the follow-through label from #13840"* ]]; then
  pass "Case 7: full green emits exit 5 VERIFIED_READY_FOR_LEDGER_FLIP with evidence summary & retirement reminder"
else
  fail "Case 7: expected exit 5 VERIFIED_READY_FOR_LEDGER_FLIP, got rc=$rc out=$out"
fi

# Case 8 (non-vacuous spoof negative control): full 6-row green fixture with wrong SYSLOG_IDENTIFIER must ignore ALL rows -> no_runtime_row
write_green_2host_fixture "$WORK/spoof.jsonl" "inngest-webhook"
CASES=$((CASES + 1))
rc=0
out=$(run_probe "$WORK/spoof.jsonl") || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"no_runtime_row"* && "$out" != *"missing_peer_"* ]]; then
  pass "Case 8: non-ci-deploy 6-row spoofed fixture is completely ignored (no_runtime_row)"
else
  fail "Case 8: expected exit 2 no_runtime_row, got rc=$rc out=$out"
fi

# Case 9: individual regression discrimination across ALL grading axes
check_regression_arm() {
  local label="$1" sed_expr="$2" want_tok="$3"
  CASES=$((CASES + 1))
  sed "$sed_expr" "$WORK/green.jsonl" > "$WORK/reg.jsonl"
  rc=0
  out=$(run_probe "$WORK/reg.jsonl") || rc=$?
  if [[ "$rc" -eq 5 && "$out" == *"PQC_REGRESSION"* && "$out" == *"$want_tok"* ]]; then
    pass "Case 9 ($label): exits 5 PQC_REGRESSION ($want_tok)"
  else
    fail "Case 9 ($label): expected exit 5 $want_tok, got rc=$rc out=$out"
  fi
}

check_regression_arm "node<24 (v23)" 's/node=v24.23.0/node=v23.1.0/' "node=v23.1.0"
check_regression_arm "openssl<3.5" 's/openssl=3.5.9/openssl=3.4.9/' "openssl=3.4.9"
check_regression_arm "ssh_mlkem=no" 's/ssh_mlkem=yes/ssh_mlkem=no/' "ssh_mlkem=no"
check_regression_arm "origin_kex_cap=X25519" 's/origin_kex_cap=X25519MLKEM768/origin_kex_cap=X25519/' "origin_kex_cap=X25519"
check_regression_arm "peer :8443 X25519" 's/port=8443 tls=TLSv1.3 kex=X25519MLKEM768/port=8443 tls=TLSv1.3 kex=X25519/' "port_8443_tls=TLSv1.3_kex=X25519"
check_regression_arm "peer :8445 X25519" 's/port=8445 tls=TLSv1.3 kex=X25519MLKEM768/port=8445 tls=TLSv1.3 kex=X25519/' "port_8445_tls=TLSv1.3_kex=X25519"
check_regression_arm "peer skipped=exec_failed" 's/peer=10.0.1.92 port=8445 tls=TLSv1.3 kex=X25519MLKEM768 result=ok/peer=10.0.1.92 port=8445 skipped=exec_failed/' "skipped=exec_failed"

# Case 10: rolling-upgrade skew (web-1 probes web-2 BEFORE web-2 reaches v24 -> TLSv1.3/X25519/ok) -> exit 2 NOT YET (not false PQC_REGRESSION)
{
  make_row "2026-12-09 13:00:00" "1796821200000000" "soleur-web-platform" "ci-deploy" "pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768"
  make_row "2026-12-09 13:00:02" "1796821202000000" "soleur-web-platform" "ci-deploy" "pqc_peer_kex_probe peer=10.0.1.92 port=8443 tls=TLSv1.3 kex=X25519 result=ok"
  make_row "2026-12-09 13:00:03" "1796821203000000" "soleur-web-platform" "ci-deploy" "pqc_peer_kex_probe peer=10.0.1.92 port=8445 tls=TLSv1.3 kex=X25519 result=ok"
  make_row "2026-12-09 13:01:00" "1796821260000000" "soleur-web-2" "ci-deploy" "pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768"
  make_row "2026-12-09 13:01:02" "1796821262000000" "soleur-web-2" "ci-deploy" "pqc_peer_kex_probe peer=10.0.1.91 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  make_row "2026-12-09 13:01:03" "1796821263000000" "soleur-web-2" "ci-deploy" "pqc_peer_kex_probe peer=10.0.1.91 port=8445 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
} > "$WORK/skew.jsonl"
CASES=$((CASES + 1))
rc=0
out=$(run_probe "$WORK/skew.jsonl") || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"rolling_upgrade_skew"* ]]; then
  pass "Case 10: pre-convergence rolling-upgrade skew exits 2 (NOT YET), not false PQC_REGRESSION"
else
  fail "Case 10: expected exit 2 rolling_upgrade_skew, got rc=$rc out=$out"
fi

# Case 11: stale peer row from earlier deploy (both >5m AND 60s before rt_ts) cannot certify newer deploy -> exit 2
{
  make_row "2026-12-09 13:59:00" "1796824740000000" "soleur-web-platform" "ci-deploy" "pqc_peer_kex_probe peer=10.0.1.92 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  make_row "2026-12-09 13:59:01" "1796824741000000" "soleur-web-platform" "ci-deploy" "pqc_peer_kex_probe peer=10.0.1.92 port=8445 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  make_row "2026-12-09 14:00:00" "1796824800000000" "soleur-web-platform" "ci-deploy" "pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768"
  make_row "2026-12-09 14:00:00" "1796824800000000" "soleur-web-2" "ci-deploy" "pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768"
  make_row "2026-12-09 14:00:01" "1796824801000000" "soleur-web-2" "ci-deploy" "pqc_peer_kex_probe peer=10.0.1.91 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  make_row "2026-12-09 14:00:02" "1796824802000000" "soleur-web-2" "ci-deploy" "pqc_peer_kex_probe peer=10.0.1.91 port=8445 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
} > "$WORK/stale.jsonl"
CASES=$((CASES + 1))
rc=0
out=$(run_probe "$WORK/stale.jsonl") || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"stale_peer_10.0.1.92"* ]]; then
  pass "Case 11: prior-deploy peer rows (60s before newest runtime row) exit 2 (stale_peer)"
else
  fail "Case 11: expected exit 2 stale_peer, got rc=$rc out=$out"
fi

# Case 12: 3-host cluster single-peer regression NOT overwritten by later green sibling peer
{
  for h in soleur-web-platform soleur-web-2 soleur-web-3; do
    make_row "2026-12-09 13:00:00" "1796821200000000" "$h" "ci-deploy" "pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768"
  done
  make_row "2026-12-09 13:00:10" "1796821210000000" "soleur-web-platform" "ci-deploy" "pqc_peer_kex_probe peer=10.0.1.92 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  make_row "2026-12-09 13:00:11" "1796821211000000" "soleur-web-platform" "ci-deploy" "pqc_peer_kex_probe peer=10.0.1.92 port=8445 tls=TLSv1.3 kex=X25519 result=ok"
  make_row "2026-12-09 13:00:15" "1796821215000000" "soleur-web-platform" "ci-deploy" "pqc_peer_kex_probe peer=10.0.1.93 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  make_row "2026-12-09 13:00:16" "1796821216000000" "soleur-web-platform" "ci-deploy" "pqc_peer_kex_probe peer=10.0.1.93 port=8445 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  for p in 10.0.1.91 10.0.1.93; do
    make_row "2026-12-09 13:00:12" "1796821212000000" "soleur-web-2" "ci-deploy" "pqc_peer_kex_probe peer=$p port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
    make_row "2026-12-09 13:00:13" "1796821213000000" "soleur-web-2" "ci-deploy" "pqc_peer_kex_probe peer=$p port=8445 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  done
  for p in 10.0.1.91 10.0.1.92; do
    make_row "2026-12-09 13:00:12" "1796821212000000" "soleur-web-3" "ci-deploy" "pqc_peer_kex_probe peer=$p port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
    make_row "2026-12-09 13:00:13" "1796821213000000" "soleur-web-3" "ci-deploy" "pqc_peer_kex_probe peer=$p port=8445 tls=TLSv1.3 kex=X25519MLKEM768 result=ok"
  done
} > "$WORK/three-host.jsonl"
CASES=$((CASES + 1))
rc=0
out=$(run_probe "$WORK/three-host.jsonl" "$THREE_VARS") || rc=$?
if [[ "$rc" -eq 5 && "$out" == *"PQC_REGRESSION"* && "$out" == *"peer_10.0.1.92_port_8445"* ]]; then
  pass "Case 12: 3-host cluster preserves per-peer regression despite later green sibling"
else
  fail "Case 12: expected exit 5 peer_10.0.1.92_port_8445, got rc=$rc out=$out"
fi

# Case 13: pre-earliest rows filtered out -> exit 2 (NOT YET)
CASES=$((CASES + 1))
rc=0
out=$(run_probe "$WORK/green.jsonl" "$SYNTH_VARS" "2026-12-09T14:00:00Z") || rc=$?
if [[ "$rc" -eq 2 && "$out" == *"no_runtime_row"* ]]; then
  pass "Case 13: rows older than SOLEUR_FT_EARLIEST are filtered out (exit 2)"
else
  fail "Case 13: expected exit 2 no_runtime_row for pre-earliest rows, got rc=$rc out=$out"
fi

# Case 14: fail-closed exit 3 on non-JSONL, unclocked timestamp, or off-grammar/injected log token
printf 'not json at all\n' > "$WORK/bad-json.jsonl"
rc=0
out=$(run_probe "$WORK/bad-json.jsonl") || rc=$?
assert_eq "Case 14a: non-JSON output exits 3 (CANNOT ESTABLISH)" "$rc" "3"

make_row "not-a-timestamp" "NONE" "soleur-web-platform" "ci-deploy" "pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768" > "$WORK/unclocked.jsonl"
rc=0
out=$(run_probe "$WORK/unclocked.jsonl") || rc=$?
assert_eq "Case 14b: unclocked ci-deploy probe row exits 3 (CANNOT ESTABLISH)" "$rc" "3"

make_row "2026-12-09 13:00:00" "1796821200000000" "soleur-web-platform" "ci-deploy" "pqc_runtime_probe node=@attacker_mention openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768" > "$WORK/inject.jsonl"
CASES=$((CASES + 1))
rc=0
out=$(run_probe "$WORK/inject.jsonl") || rc=$?
if [[ "$rc" -eq 3 && "$out" != *"@attacker_mention"* ]]; then
  pass "Case 14c: off-grammar token exits 3 without echoing untrusted text"
else
  fail "Case 14c: expected exit 3 without echoing injected token, got rc=$rc out=$out"
fi

# Case 15: parses real repo apps/web-platform/infra/variables.tf without error
rc=0
out=$(run_probe "$WORK/empty.jsonl" "$ROOT/apps/web-platform/infra/variables.tf") || rc=$?
assert_eq "Case 15: real repo variables.tf parses cleanly (>=2 hosts) and exits 2 on empty rows" "$rc" "2"

# Case 16: Real scripts/betterstack-query.sh Mode 1 transport-admissibility test (shimmed curl)
CASES=$((CASES + 1))
mkdir -p "$WORK/realbq-bin"
cat > "$WORK/realbq-bin/curl" <<'EOF'
#!/usr/bin/env bash
# Capture posted SQL body and serve the green JSONEachRow fixture with HTTP 200 status.
body=""
out_file=""
write_code=0
args=("$@")
for ((i=0; i<${#args[@]}; i++)); do
  case "${args[$i]}" in
    --data-binary|-d|--data) body="${args[$((i+1))]}" ;;
    -o) out_file="${args[$((i+1))]}" ;;
    -w) [[ "${args[$((i+1))]}" == *"http_code"* ]] && write_code=1 ;;
  esac
done
printf '%s\n' "$body" > "$REALBQ_POSTED_SQL"
if [[ -n "$out_file" ]]; then
  cat "$REALBQ_GREEN_FIXTURE" > "$out_file"
else
  cat "$REALBQ_GREEN_FIXTURE"
fi
if [[ "$write_code" -eq 1 ]]; then printf '200'; fi
exit 0
EOF
chmod 755 "$WORK/realbq-bin/curl"
rc=0
out="$(
  PATH="$WORK/realbq-bin:$PATH" \
  REALBQ_POSTED_SQL="$WORK/realbq-sql.txt" \
  REALBQ_GREEN_FIXTURE="$WORK/green.jsonl" \
  PQC_FT_13769_VARS_TF="$SYNTH_VARS" \
  BETTERSTACK_QUERY_HOST="eu-north-1-connect.betterstackdata.com" \
  BETTERSTACK_QUERY_USERNAME="u" \
  BETTERSTACK_QUERY_PASSWORD="p" \
  SOLEUR_FT_EARLIEST="2026-12-09T12:00:00Z" \
  bash "$PROBE" 2>&1
)" || rc=$?
posted_sql="$(cat "$WORK/realbq-sql.txt" 2>/dev/null || true)"
if [[ "$rc" -eq 5 && "$out" == *"VERIFIED_READY_FOR_LEDGER_FLIP"* && "$posted_sql" == *"$BS_CONTROL_TABLE"* && "$posted_sql" == *"$BS_CONTROL_TABLE_S3"* && "$posted_sql" == *"FORMAT JSONEachRow"* ]]; then
  pass "Case 16: real scripts/betterstack-query.sh Mode 1 accepts SQL, substitutes BS_CONTROL_TABLE/_S3, preserves FORMAT JSONEachRow, and verifies green fixture"
else
  fail "Case 16: real betterstack-query.sh Mode 1 round-trip failed (rc=$rc out=$out sql=$posted_sql)"
fi

echo "=== Results: PASS=$PASS FAIL=$FAIL CASES=$CASES ==="

MIN_CASES=28
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] assertion accounting mismatch: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
