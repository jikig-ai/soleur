#!/usr/bin/env bash
# Guard 3 behavioral + mutation suite for ci-deploy.sh post-swap PQC probes (#13769, ADR-343).
# Auto-discovered by apps/web-platform/infra/run-registered-suites.sh.
#
# Covers:
#   - wrr_peer_judge grammar preservation on relay_peer_probe (and RED when mutated with kex=)
#   - RELAY_PROBE_JS TLS 1.3 enforcement (rejects TLS 1.2-only server; mutation removing minVersion goes RED)
#   - PQC_PEER_KEX_JS live TLS 1.3 X25519MLKEM768 probe on :8443 + :8445 + collapsed PEM expansion
#   - pqc_peer_kex_probe single docker exec per peer, both :8443 and :8445, closed skipped= grammar,
#     mutation dropping 8445 -> RED, ADR-323 metacharacter & 64-hex token rejection
#   - pqc_runtime_probe ADR-280 curl flags (--disable --noproxy '*'), retry on curl failure & pending,
#     ADR-323 strict closed-format validation (64-hex token -> unknown), non-blocking `|| true` call sites
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
DEPLOY_SCRIPT="$SCRIPT_DIR/ci-deploy.sh"
WRR_LIB="$REPO_ROOT/scripts/lib/web2-relay-rows.sh"
APT_LIB="$SCRIPT_DIR/lib/apt-bounded.sh"

# shellcheck source=lib/apt-bounded.sh
source "$APT_LIB"

WORK="$(mktemp -d "${TMPDIR:-/var/tmp}/ci-deploy-pqc-probes.XXXXXXXX")"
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

# Instrument self-test (ADR-193): prove both pass and fail counters actually move.
_p0="$PASS" _f0="$FAIL"
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [[ "$PASS" -ne $((_p0 + 1)) || "$FAIL" -ne $((_f0 + 1)) ]]; then
  printf '[FATAL] instrument self-test failed: PASS=%s FAIL=%s\n' "$PASS" "$FAIL" >&2
  exit 1
fi
PASS="$_p0"
FAIL="$_f0"

extract_fn() { # <script> <fn_name>
  awk -v fn="$2" '$0 ~ "^" fn "\\(\\) \\{$" { f=1 } f { print } f && /^}$/ { exit }' "$1"
}

extract_js() { # <script> <var_name>
  awk -v v="$2" '$0 == "readonly " v "=\x27" { f=1; next } f && /^\x27$/ { exit } f { print }' "$1"
}

# Build a clean stub harness directory inside $WORK for driving extracted probe functions.
make_stub_env() { # <subname>
  local d="$WORK/$1"
  mkdir -p "$d/bin"
  printf '%s' "$d"
}

echo "=== ci-deploy-pqc-probes.test.sh (#13769 Guard 3) ==="

# ---------------------------------------------------------------------------
# Case 1: wrr_peer_judge grammar preservation on relay_peer_probe (+ mutation RED)
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
if [[ -r "$WRR_LIB" ]]; then
  # shellcheck disable=SC1090
  source "$WRR_LIB"
  printf '{"age_s":60,"host_name":"soleur-web-2","line":"relay_peer_probe peer=10.0.1.91 result=ok"}\n' > "$WORK/wrr_ok.jsonl"
  printf '{"age_s":60,"host_name":"soleur-web-2","line":"relay_peer_probe peer=10.0.1.91 result=ok kex=X25519MLKEM768"}\n' > "$WORK/wrr_mut.jsonl"
  # Validate real relay_peer_probe logger line has NO kex= suffix
  rpp_body="$(extract_fn "$DEPLOY_SCRIPT" relay_peer_probe)"
  rpp_result_line="$(printf '%s\n' "$rpp_body" | grep -E 'logger -t "\$LOG_TAG" "relay_peer_probe peer=\$peer result=\$res"' || true)"
  v_ok="$(wrr_peer_judge "$WORK/wrr_ok.jsonl" "soleur-web-2" "10.0.1.91" 2>/dev/null || true)"
  v_mut="$(wrr_peer_judge "$WORK/wrr_mut.jsonl" "soleur-web-2" "10.0.1.91" 2>/dev/null || true)"
  if [[ -n "$rpp_result_line" && "$v_ok" == "GREEN "* && "$v_mut" == *"RED reason=peer_row_malformed"* ]]; then
    pass "C1: relay_peer_probe preserves wrr_peer_judge grammar; mutated kex= suffix is rejected ($v_ok vs $v_mut)"
  else
    fail "C1: relay_peer_probe grammar check failed (line='$rpp_result_line' ok='$v_ok' mut='$v_mut')"
  fi
else
  fail "C1: missing $WRR_LIB"
fi

# ---------------------------------------------------------------------------
# Case 2: RELAY_PROBE_JS enforces minVersion TLSv1.3 (and mutation removing it goes RED)
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
extract_js "$DEPLOY_SCRIPT" RELAY_PROBE_JS > "$WORK/relay_probe.js"
if [[ -s "$WORK/relay_probe.js" ]] && grep -q 'minVersion:"TLSv1.3"' "$WORK/relay_probe.js"; then
  # Verify live rejection of a TLS 1.2-only server with extracted RELAY_PROBE_JS
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
    -subj "/CN=pqc-g3" -addext "subjectAltName=IP:127.0.0.1" \
    -keyout "$WORK/k.pem" -out "$WORK/c.pem" -days 2 >/dev/null 2>&1
  cat > "$WORK/tls12_srv.js" <<'EOF'
const https = require("node:https"), fs = require("node:fs");
const dir = process.argv[2];
const s = https.createServer({
  key: fs.readFileSync(dir + "/k.pem"),
  cert: fs.readFileSync(dir + "/c.pem"),
  minVersion: "TLSv1.2",
  maxVersion: "TLSv1.2",
}, (_q, r) => { r.writeHead(200); r.end("ok"); });
s.on("upgrade", (_q, sk) => {
  sk.write("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: x\r\n\r\n");
});
s.listen(0, "127.0.0.1", () => { process.stdout.write(String(s.address().port) + "\n"); });
EOF
  node "$WORK/tls12_srv.js" "$WORK" > "$WORK/tls12.port" 2>/dev/null &
  SRV12_PID=$!
  SRV12_PORT=""
  for _ in $(seq 1 30); do
    [[ -s "$WORK/tls12.port" ]] && { SRV12_PORT="$(cat "$WORK/tls12.port")"; break; }
    sleep 0.1
  done
  CERT_PEM="$(cat "$WORK/c.pem")"
  G3_REAL="$(RELAY_PROBE_PEER=127.0.0.1 RELAY_PROBE_PORT="$SRV12_PORT" PROXY_TLS_CERT="$CERT_PEM" RELAY_PROBE_TIMEOUT_MS=1500 timeout 10 node "$WORK/relay_probe.js" 2>/dev/null || true)"
  # Mutant: strip minVersion:"TLSv1.3" -> should connect to TLS 1.2 server and print "ok" (proving the assertion discriminates)
  sed 's/,minVersion:"TLSv1.3"//' "$WORK/relay_probe.js" > "$WORK/relay_probe_mut.js"
  G3_MUT="$(RELAY_PROBE_PEER=127.0.0.1 RELAY_PROBE_PORT="$SRV12_PORT" PROXY_TLS_CERT="$CERT_PEM" RELAY_PROBE_TIMEOUT_MS=1500 timeout 10 node "$WORK/relay_probe_mut.js" 2>/dev/null || true)"
  kill "$SRV12_PID" 2>/dev/null || true
  wait "$SRV12_PID" 2>/dev/null || true
  if [[ "$G3_REAL" == "tls" && "$G3_MUT" == "ok" ]]; then
    pass "C2: RELAY_PROBE_JS rejects TLS 1.2-only server (got tls) while mutant without minVersion connects (got ok)"
  else
    fail "C2: RELAY_PROBE_JS TLS 1.3 discrimination failed (real='$G3_REAL' mut='$G3_MUT' port='$SRV12_PORT')"
  fi
else
  fail "C2: RELAY_PROBE_JS missing or lacks minVersion:\"TLSv1.3\""
fi

# ---------------------------------------------------------------------------
# Case 3: PQC_PEER_KEX_JS live probe against TLS 1.3 servers + collapsed PEM
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
extract_js "$DEPLOY_SCRIPT" PQC_PEER_KEX_JS > "$WORK/pqc_peer_kex.js"
if [[ -s "$WORK/pqc_peer_kex.js" ]] && grep -q 'probe(8443),probe(8445)' "$WORK/pqc_peer_kex.js"; then
  # Test with ephemeral ports by rewriting 8443/8445 to local TLS 1.3 test servers, using collapsed \n PEM
  cat > "$WORK/tls13_pair.js" <<'EOF'
const tls = require("node:tls"), fs = require("node:fs");
const dir = process.argv[2];
const opts = { key: fs.readFileSync(dir + "/k.pem"), cert: fs.readFileSync(dir + "/c.pem"), minVersion: "TLSv1.3" };
const s1 = tls.createServer(opts, (sk) => sk.on("end", () => sk.end()));
const s2 = tls.createServer(opts, (sk) => sk.on("end", () => sk.end()));
s1.listen(0, "127.0.0.1", () => {
  s2.listen(0, "127.0.0.1", () => {
    process.stdout.write(s1.address().port + " " + s2.address().port + "\n");
  });
});
EOF
  node "$WORK/tls13_pair.js" "$WORK" > "$WORK/tls13.ports" 2>/dev/null &
  SRV13_PID=$!
  P1="" P2=""
  for _ in $(seq 1 30); do
    if [[ -s "$WORK/tls13.ports" ]]; then
      read -r P1 P2 < "$WORK/tls13.ports"
      break
    fi
    sleep 0.1
  done
  sed -e "s/probe(8443)/probe($P1)/" -e "s/probe(8445)/probe($P2)/" "$WORK/pqc_peer_kex.js" > "$WORK/pqc_peer_kex_ports.js"
  CERT_COLLAPSED="${CERT_PEM//$'\n'/\\n}"
  LIVE_KEX_OUT="$(PQC_PEER_KEX_PEER=127.0.0.1 PROXY_TLS_CERT="$CERT_COLLAPSED" PQC_PEER_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_peer_kex_ports.js" 2>/dev/null || true)"
  kill "$SRV13_PID" 2>/dev/null || true
  wait "$SRV13_PID" 2>/dev/null || true
  if grep -qx "$P1 TLSv1.3 X25519MLKEM768 ok" <<<"$LIVE_KEX_OUT" && grep -qx "$P2 TLSv1.3 X25519MLKEM768 ok" <<<"$LIVE_KEX_OUT"; then
    pass "C3: PQC_PEER_KEX_JS expands collapsed PEM and negotiates TLSv1.3 X25519MLKEM768 on both ports"
  else
    fail "C3: PQC_PEER_KEX_JS live probe output unexpected: '$LIVE_KEX_OUT'"
  fi
else
  fail "C3: PQC_PEER_KEX_JS missing or does not probe both 8443 and 8445"
fi

# Helper to run extracted resolve_relay_peers + pqc_peer_kex_probe + pqc_runtime_probe with stubs
run_probe_harness() { # <workdir> <fn_to_call> [extra env vars...]
  local d="$1" fn="$2"; shift 2
  {
    printf 'set -uo pipefail\n'
    printf 'LOG_TAG=ci-deploy\n'
    extract_fn "$DEPLOY_SCRIPT" resolve_relay_peers
    extract_fn "$DEPLOY_SCRIPT" pqc_peer_kex_probe
    extract_fn "$DEPLOY_SCRIPT" pqc_runtime_probe
    printf 'readonly PQC_PEER_KEX_JS="stub"\n'
    printf '%s\n' "$fn"
  } > "$d/run.sh"
  env PATH="$d/bin:/usr/bin:/bin" "$@" bash "$d/run.sh"
}

write_logger_stub() { # <dir>
  cat > "$1/bin/logger" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
EOF
  chmod 755 "$1/bin/logger"
}

# ---------------------------------------------------------------------------
# Case 4: pqc_peer_kex_probe — 2 peers, single docker exec per peer, both 8443 & 8445
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D4="$(make_stub_env c4)"
write_logger_stub "$D4"
cat > "$D4/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_EXEC_LOG"
printf '8443 TLSv1.3 X25519MLKEM768 ok\n8445 TLSv1.3 X25519MLKEM768 ok\n'
EOF
chmod 755 "$D4/bin/docker"
printf 'SOLEUR_HOST_ROSTER={"a":"10.0.1.91","b":"10.0.1.92","c":"10.0.1.93"}\n' > "$D4/prd.env"
run_probe_harness "$D4" pqc_peer_kex_probe \
  PROXY_BIND=10.0.1.91 ENV_FILE="$D4/prd.env" STUB_LOG="$D4/journal.log" STUB_EXEC_LOG="$D4/exec.log"
exec_count="$(wc -l < "$D4/exec.log" | tr -d ' ')"
if [[ "$exec_count" -eq 2 ]] \
  && grep -qF 'pqc_peer_kex_probe peer=10.0.1.92 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok' "$D4/journal.log" \
  && grep -qF 'pqc_peer_kex_probe peer=10.0.1.92 port=8445 tls=TLSv1.3 kex=X25519MLKEM768 result=ok' "$D4/journal.log" \
  && grep -qF 'pqc_peer_kex_probe peer=10.0.1.93 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok' "$D4/journal.log" \
  && grep -qF 'pqc_peer_kex_probe peer=10.0.1.93 port=8445 tls=TLSv1.3 kex=X25519MLKEM768 result=ok' "$D4/journal.log"; then
  pass "C4: pqc_peer_kex_probe runs 1 docker exec per peer (2 execs for 2 peers) and journals both :8443 and :8445"
else
  fail "C4: expected 2 execs and 4 port rows (execs=$exec_count log=$(tr '\n' ';' < "$D4/journal.log"))"
fi

# ---------------------------------------------------------------------------
# Case 5: Second-member mutation — dropping 8445 from container output surfaces skipped=exec_failed
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D5="$(make_stub_env c5)"
write_logger_stub "$D5"
cat > "$D5/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf '8443 TLSv1.3 X25519MLKEM768 ok\n'
EOF
chmod 755 "$D5/bin/docker"
printf 'SOLEUR_HOST_ROSTER={"a":"10.0.1.91","b":"10.0.1.92"}\n' > "$D5/prd.env"
run_probe_harness "$D5" pqc_peer_kex_probe \
  PROXY_BIND=10.0.1.91 ENV_FILE="$D5/prd.env" STUB_LOG="$D5/journal.log"
if grep -qF 'pqc_peer_kex_probe peer=10.0.1.92 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok' "$D5/journal.log" \
  && grep -qF 'pqc_peer_kex_probe peer=10.0.1.92 port=8445 skipped=exec_failed' "$D5/journal.log"; then
  pass "C5: missing :8445 output emits explicit port=8445 skipped=exec_failed (second-member guard)"
else
  fail "C5: missing :8445 not caught: $(tr '\n' ';' < "$D5/journal.log")"
fi

# ---------------------------------------------------------------------------
# Case 6: Closed skipped= grammar when 0 peers (no_peers / no_bind / no_roster)
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D6="$(make_stub_env c6)"
write_logger_stub "$D6"
printf 'SOLEUR_HOST_ROSTER={"a":"10.0.1.91"}\n' > "$D6/single.env"
run_probe_harness "$D6" pqc_peer_kex_probe PROXY_BIND="" ENV_FILE="$D6/single.env" STUB_LOG="$D6/j1.log"
run_probe_harness "$D6" pqc_peer_kex_probe PROXY_BIND=10.0.1.91 ENV_FILE="$D6/missing.env" STUB_LOG="$D6/j2.log"
run_probe_harness "$D6" pqc_peer_kex_probe PROXY_BIND=10.0.1.91 ENV_FILE="$D6/single.env" STUB_LOG="$D6/j3.log"
if grep -qF 'pqc_peer_kex_probe skipped=no_bind' "$D6/j1.log" \
  && grep -qF 'pqc_peer_kex_probe skipped=no_roster' "$D6/j2.log" \
  && grep -qF 'pqc_peer_kex_probe skipped=no_peers' "$D6/j3.log"; then
  pass "C6: pqc_peer_kex_probe emits closed skipped=no_bind|no_roster|no_peers grammar"
else
  fail "C6: skipped grammar mismatch: j1=$(cat "$D6/j1.log") j2=$(cat "$D6/j2.log") j3=$(cat "$D6/j3.log")"
fi

# ---------------------------------------------------------------------------
# Case 7: ADR-323 hygiene — shell metacharacters, newlines, and 64-hex secret tokens never leak
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D7="$(make_stub_env c7)"
write_logger_stub "$D7"
HEX64="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
cat > "$D7/bin/docker" <<EOF
#!/usr/bin/env bash
if [[ "\$*" == *"PQC_PEER_KEX_PEER="* ]]; then
  printf '8443 TLSv1.3 %s ok\n8445 TLSv1.3 X25519;rm-rf/ ok\n' "$HEX64"
else
  printf 'v24.23.0;evil %s\nOpenSSH_10.0p2;evil\nyes;evil\n' "$HEX64"
fi
EOF
chmod 755 "$D7/bin/docker"
cat > "$D7/bin/curl" <<EOF
#!/usr/bin/env bash
printf '{"openssl":"3.5.9","origin_tls_kex_cap":"%s"}\n' "$HEX64"
EOF
chmod 755 "$D7/bin/curl"
printf 'SOLEUR_HOST_ROSTER={"a":"10.0.1.91","b":"10.0.1.92"}\n' > "$D7/prd.env"
run_probe_harness "$D7" pqc_peer_kex_probe PROXY_BIND=10.0.1.91 ENV_FILE="$D7/prd.env" STUB_LOG="$D7/j_peer.log"
run_probe_harness "$D7" pqc_runtime_probe PQC_METRICS_POLL_MAX=1 PQC_METRICS_POLL_INTERVAL_S=0 STUB_LOG="$D7/j_rt.log"
if ! grep -qF "$HEX64" "$D7/j_peer.log" \
  && ! grep -qF "$HEX64" "$D7/j_rt.log" \
  && ! grep -qF ';rm' "$D7/j_peer.log" \
  && ! grep -qF ';evil' "$D7/j_rt.log" \
  && grep -qF 'pqc_peer_kex_probe peer=10.0.1.92 port=8443 tls=TLSv1.3 kex=unknown result=ok' "$D7/j_peer.log" \
  && grep -qF 'pqc_peer_kex_probe peer=10.0.1.92 port=8445 tls=TLSv1.3 kex=unknown result=ok' "$D7/j_peer.log" \
  && grep -qF 'pqc_runtime_probe node=unknown openssl=unknown ssh_ver=OpenSSH_10.0p2 ssh_mlkem=unknown origin_kex_cap=unknown' "$D7/j_rt.log"; then
  pass "C7: ADR-323 strict closed-format validators collapse metacharacters and 64-hex tokens to unknown"
else
  fail "C7: ADR-323 sanitization failed (peer=$(tr '\n' ';' < "$D7/j_peer.log") rt=$(tr '\n' ';' < "$D7/j_rt.log"))"
fi

# ---------------------------------------------------------------------------
# Case 8: pqc_runtime_probe retries curl failure and "pending", uses ADR-280 --disable --noproxy '*'
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D8="$(make_stub_env c8)"
write_logger_stub "$D8"
cat > "$D8/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf 'v24.23.0 3.5.9\nOpenSSH_10.0p2 Debian-7, OpenSSL 3.5.9\nyes\n'
EOF
chmod 755 "$D8/bin/docker"
cat > "$D8/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_CURL_ARGS"
n=$(cat "$STUB_CURL_COUNT" 2>/dev/null || echo 0)
n=$((n + 1))
printf '%s' "$n" > "$STUB_CURL_COUNT"
if [[ "$n" -eq 1 ]]; then exit 7; fi
if [[ "$n" -eq 2 ]]; then printf '{"openssl":"3.5.9","origin_tls_kex_cap":"pending"}\n'; exit 0; fi
printf '{"openssl":"3.5.9","origin_tls_kex_cap":"X25519MLKEM768"}\n'
exit 0
EOF
chmod 755 "$D8/bin/curl"
run_probe_harness "$D8" pqc_runtime_probe \
  PQC_METRICS_POLL_MAX=5 PQC_METRICS_POLL_INTERVAL_S=0 \
  STUB_LOG="$D8/j.log" STUB_CURL_ARGS="$D8/curl.args" STUB_CURL_COUNT="$D8/curl.count"
curl_calls="$(cat "$D8/curl.count")"
if [[ "$curl_calls" -eq 3 ]] \
  && grep -qF -- '--disable --noproxy *' "$D8/curl.args" \
  && grep -qF 'pqc_runtime_probe node=v24.23.0 openssl=3.5.9 ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768' "$D8/j.log"; then
  pass "C8: pqc_runtime_probe retries curl error and pending (3 calls), passes --disable --noproxy '*', and settles on X25519MLKEM768"
else
  fail "C8: pqc_runtime_probe poll/ADR-280 failed (calls=$curl_calls args=$(head -1 "$D8/curl.args") log=$(cat "$D8/j.log"))"
fi

# ---------------------------------------------------------------------------
# Case 9: Static call-site invariants — ADR-280 curl flags, timeout 8, non-blocking || true,
#         and resolve_relay_peers emits zero logger lines (PE-9)
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
rt_body="$(extract_fn "$DEPLOY_SCRIPT" pqc_runtime_probe)"
pk_body="$(extract_fn "$DEPLOY_SCRIPT" pqc_peer_kex_probe)"
rrp_body="$(extract_fn "$DEPLOY_SCRIPT" resolve_relay_peers)"
pk_call="$(grep -nE '^[[:space:]]+pqc_peer_kex_probe \|\| true$' "$DEPLOY_SCRIPT" | head -n 1 | cut -d: -f1 || true)"
rt_call="$(grep -nE '^[[:space:]]+pqc_runtime_probe \|\| true$' "$DEPLOY_SCRIPT" | head -n 1 | cut -d: -f1 || true)"
rpp_call="$(grep -nE '^[[:space:]]+relay_peer_probe \|\| true$' "$DEPLOY_SCRIPT" | head -n 1 | cut -d: -f1 || true)"
done_line="$(grep -nF -- 'echo "Deploy succeeded"' "$DEPLOY_SCRIPT" | head -n 1 | cut -d: -f1 || true)"
if grep -qF -- "curl --disable --noproxy '*'" <<<"$rt_body" \
  && grep -qE 'timeout [0-9]+ docker exec ' <<<"$rt_body" \
  && grep -qE 'timeout [0-9]+ docker exec ' <<<"$pk_body" \
  && ! grep -q 'logger ' <<<"$rrp_body" \
  && [[ -n "$pk_call" && -n "$rt_call" && -n "$rpp_call" && -n "$done_line" ]] \
  && [[ "$rpp_call" -lt "$pk_call" && "$pk_call" -lt "$rt_call" && "$rt_call" -lt "$done_line" ]]; then
  pass "C9: probes are timeout-bounded, non-blocking (|| true), ordered between relay_peer_probe and Deploy succeeded, ADR-280 compliant, and resolve_relay_peers has 0 logger calls"
else
  fail "C9: static probe invariants violated (rpp=$rpp_call pk=$pk_call rt=$rt_call done=$done_line)"
fi

echo
echo "ci-deploy-pqc-probes.test.sh: $PASS passed, $FAIL failed ($CASES cases)"

MIN_CASES=9
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
