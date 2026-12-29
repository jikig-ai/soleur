#!/usr/bin/env bash
# Guard 3 behavioral + mutation suite for ci-deploy.sh post-swap PQC probes (#13769, ADR-343).
# Auto-discovered by apps/web-platform/infra/run-registered-suites.sh.
#
# Covers:
#   - C1: wrr_peer_judge grammar preservation on relay_peer_probe (and RED when mutated with kex=)
#   - C2: RELAY_PROBE_JS TLS 1.3 enforcement (rejects TLS 1.2-only server; mutation removing minVersion goes RED)
#   - C3: PQC_PEER_KEX_JS live TLS 1.3 X25519MLKEM768 probe on :8443 + :8445 + collapsed PEM expansion
#         AND negative controls for TLS 1.2-only server & untrusted/mismatched CA (rejectUnauthorized:true)
#   - C4: pqc_peer_kex_probe single docker exec per peer with strict argv validation, both :8443 and :8445
#   - C5: Second-member mutation dropping 8445 -> skipped=exec_failed
#   - C6: Closed skipped= grammar when 0 peers (no_bind / no_roster / no_peers)
#   - C7: ADR-323 hygiene — metacharacters and 64-hex secret tokens never leak
#   - C8: pqc_runtime_probe retry on curl failure & pending + strict ADR-280 curl argv validation
#   - C9: Static call-site invariants scoped to web-platform) arm — post-fanout pqc_peer_kex_probe,
#         bounded timeout <= 15s, non-blocking || true, PE-9 zero-logger resolve_relay_peers
#   - C10: Executes extracted pqc_runtime_probe inner `sh -c` snippet against real node + shimmed ssh
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
DEPLOY_SCRIPT="$SCRIPT_DIR/ci-deploy.sh"
WRR_LIB="$REPO_ROOT/scripts/lib/web2-relay-rows.sh"
APT_LIB="$SCRIPT_DIR/lib/apt-bounded.sh"

# shellcheck source=lib/apt-bounded.sh
source "$APT_LIB"

WORK="$(mktemp -d)"
assert_fixture_dir "$WORK"
BG_PIDS=()
cleanup() {
  local pid
  for pid in "${BG_PIDS[@]}"; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
  done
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
  rpp_body="$(extract_fn "$DEPLOY_SCRIPT" relay_peer_probe)"
  # shellcheck disable=SC2016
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

# Mint synthesized ECDSA certs for live TLS server tests (good cert + separate untrusted leaf cert, both CA:FALSE matching proxy-tls.tf).
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -subj "/CN=pqc-g3" -addext "basicConstraints=critical,CA:FALSE" -addext "subjectAltName=IP:127.0.0.1" \
  -keyout "$WORK/k.pem" -out "$WORK/c.pem" -days 2 >/dev/null 2>&1
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -subj "/CN=pqc-g3-other" -addext "basicConstraints=critical,CA:FALSE" -addext "subjectAltName=IP:127.0.0.1" \
  -keyout "$WORK/k_other.pem" -out "$WORK/c_other.pem" -days 2 >/dev/null 2>&1
CERT_PEM="$(cat "$WORK/c.pem")"
OTHER_CERT_PEM="$(cat "$WORK/c_other.pem")"

# ---------------------------------------------------------------------------
# Case 2: RELAY_PROBE_JS enforces minVersion TLSv1.3 (and mutation removing it goes RED)
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
extract_js "$DEPLOY_SCRIPT" RELAY_PROBE_JS > "$WORK/relay_probe.js"
if [[ -s "$WORK/relay_probe.js" ]] && grep -q 'minVersion:"TLSv1.3"' "$WORK/relay_probe.js"; then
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
s.listen(0, "127.0.0.1", () => {
  fs.writeFileSync(dir + "/tls12.port.tmp", String(s.address().port) + "\n");
  fs.renameSync(dir + "/tls12.port.tmp", dir + "/tls12.port");
});
EOF
  node "$WORK/tls12_srv.js" "$WORK" > /dev/null 2> "$WORK/tls12.err" &
  SRV12_PID=$!
  BG_PIDS+=("$SRV12_PID")
  SRV12_PORT=""
  for _ in $(seq 1 100); do
    [[ -s "$WORK/tls12.port" ]] && { SRV12_PORT="$(cat "$WORK/tls12.port")"; break; }
    kill -0 "$SRV12_PID" 2>/dev/null || break
    sleep 0.1
  done
  G3_REAL="$(RELAY_PROBE_PEER=127.0.0.1 RELAY_PROBE_PORT="$SRV12_PORT" PROXY_TLS_CERT="$CERT_PEM" RELAY_PROBE_TIMEOUT_MS=1500 timeout 10 node "$WORK/relay_probe.js" 2>/dev/null || true)"
  sed 's/,minVersion:"TLSv1.3"//' "$WORK/relay_probe.js" > "$WORK/relay_probe_mut.js"
  G3_MUT="$(RELAY_PROBE_PEER=127.0.0.1 RELAY_PROBE_PORT="$SRV12_PORT" PROXY_TLS_CERT="$CERT_PEM" RELAY_PROBE_TIMEOUT_MS=1500 timeout 10 node "$WORK/relay_probe_mut.js" 2>/dev/null || true)"
  if [[ "$G3_REAL" == "tls" && "$G3_MUT" == "ok" ]]; then
    pass "C2: RELAY_PROBE_JS rejects TLS 1.2-only server (got tls) while mutant without minVersion connects (got ok)"
  else
    fail "C2: RELAY_PROBE_JS TLS 1.3 discrimination failed (real='$G3_REAL' mut='$G3_MUT' port='$SRV12_PORT' err='$(cat "$WORK/tls12.err" 2>/dev/null || true)')"
  fi
else
  fail "C2: RELAY_PROBE_JS missing or lacks minVersion:\"TLSv1.3\""
fi

# ---------------------------------------------------------------------------
# Case 3: PQC_PEER_KEX_JS live TLS 1.3 probe + collapsed PEM + TLS 1.2 & untrusted-CA negatives
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
extract_js "$DEPLOY_SCRIPT" PQC_PEER_KEX_JS > "$WORK/pqc_peer_kex.js"
if [[ -s "$WORK/pqc_peer_kex.js" ]] && grep -q 'probe(8443),probe(8445)' "$WORK/pqc_peer_kex.js"; then
  cat > "$WORK/tls13_pair.js" <<'EOF'
const tls = require("node:tls"), fs = require("node:fs");
const dir = process.argv[2];
const opts = { key: fs.readFileSync(dir + "/k.pem"), cert: fs.readFileSync(dir + "/c.pem"), minVersion: "TLSv1.3" };
const s1 = tls.createServer(opts, (sk) => sk.on("end", () => sk.end()));
const s2 = tls.createServer(opts, (sk) => sk.on("end", () => sk.end()));
s1.listen(0, "127.0.0.1", () => {
  s2.listen(0, "127.0.0.1", () => {
    fs.writeFileSync(dir + "/tls13.ports.tmp", s1.address().port + " " + s2.address().port + "\n");
    fs.renameSync(dir + "/tls13.ports.tmp", dir + "/tls13.ports");
  });
});
EOF
  node "$WORK/tls13_pair.js" "$WORK" > /dev/null 2> "$WORK/tls13.err" &
  SRV13_PID=$!
  BG_PIDS+=("$SRV13_PID")
  P1="" P2=""
  for _ in $(seq 1 100); do
    if [[ -s "$WORK/tls13.ports" ]]; then
      read -r P1 P2 < "$WORK/tls13.ports"
      break
    fi
    kill -0 "$SRV13_PID" 2>/dev/null || break
    sleep 0.1
  done
  sed -e "s/probe(8443)/probe($P1)/" -e "s/probe(8445)/probe($P2)/" "$WORK/pqc_peer_kex.js" > "$WORK/pqc_peer_kex_ports.js"
  CERT_COLLAPSED="${CERT_PEM//$'\n'/\\n}"
  LIVE_KEX_OUT="$(PQC_PEER_KEX_PEER=127.0.0.1 PROXY_TLS_CERT="$CERT_COLLAPSED" PQC_PEER_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_peer_kex_ports.js" 2>/dev/null || true)"

  # Negative control A: mismatched CA (proves rejectUnauthorized:true is enforced)
  BAD_CA_OUT="$(PQC_PEER_KEX_PEER=127.0.0.1 PROXY_TLS_CERT="$OTHER_CERT_PEM" PQC_PEER_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_peer_kex_ports.js" 2>/dev/null || true)"
  # Negative control B: malformed PEM (proves synchronous tls.connect catch returns none none error)
  MALFORMED_CA_OUT="$(PQC_PEER_KEX_PEER=127.0.0.1 PROXY_TLS_CERT="not-a-valid-pem" PQC_PEER_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_peer_kex_ports.js" 2>/dev/null || true)"
  # Negative control C: TLS 1.2-only server (proves minVersion:"TLSv1.3" is enforced)
  sed -e "s/probe(8443)/probe($SRV12_PORT)/" -e "s/probe(8445)/probe($SRV12_PORT)/" "$WORK/pqc_peer_kex.js" > "$WORK/pqc_peer_kex_tls12.js"
  TLS12_NEG_OUT="$(PQC_PEER_KEX_PEER=127.0.0.1 PROXY_TLS_CERT="$CERT_PEM" PQC_PEER_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_peer_kex_tls12.js" 2>/dev/null || true)"

  kill "$SRV12_PID" "$SRV13_PID" 2>/dev/null || true
  wait "$SRV12_PID" "$SRV13_PID" 2>/dev/null || true

  if grep -qx "$P1 TLSv1.3 X25519MLKEM768 ok" <<<"$LIVE_KEX_OUT" \
    && grep -qx "$P2 TLSv1.3 X25519MLKEM768 ok" <<<"$LIVE_KEX_OUT" \
    && grep -qx "$P1 none none error" <<<"$BAD_CA_OUT" \
    && grep -qx "$P2 none none error" <<<"$BAD_CA_OUT" \
    && grep -qx "$P1 none none error" <<<"$MALFORMED_CA_OUT" \
    && grep -qx "$SRV12_PORT none none error" <<<"$TLS12_NEG_OUT"; then
    pass "C3: PQC_PEER_KEX_JS passes TLS 1.3 X25519MLKEM768 (collapsed PEM) and rejects untrusted CA, malformed PEM, and TLS 1.2"
  else
    fail "C3: PQC_PEER_KEX_JS probe/negative mismatch (ok='$LIVE_KEX_OUT' bad_ca='$BAD_CA_OUT' mal='$MALFORMED_CA_OUT' tls12='$TLS12_NEG_OUT')"
  fi
else
  fail "C3: PQC_PEER_KEX_JS missing or does not probe both 8443 and 8445"
fi

# Helper to run extracted resolve_relay_peers + pqc_peer_kex_probe + pqc_runtime_probe with stubs
run_probe_harness() { # <workdir> <fn_to_call> [extra env vars...]
  local d="$1" fn="$2" rel; shift 2
  [[ "$d" == "$WORK/"* ]] || { echo "FATAL: workdir outside WORK: '$d'" >&2; return 2; }
  rel="${d#"$WORK/"}"
  {
    printf 'set -uo pipefail\n'
    printf 'LOG_TAG=ci-deploy\n'
    extract_fn "$DEPLOY_SCRIPT" resolve_relay_peers
    extract_fn "$DEPLOY_SCRIPT" pqc_peer_kex_probe
    extract_fn "$DEPLOY_SCRIPT" pqc_inngest_kex_probe
    extract_fn "$DEPLOY_SCRIPT" pqc_runtime_probe
    printf 'readonly PQC_PEER_KEX_JS="stub"\n'
    printf 'readonly PQC_INNGEST_KEX_JS="stub"\n'
    printf '%s\n' "$fn"
  } > "$WORK/$rel/run.sh"
  env PATH="$WORK/$rel/bin:/usr/bin:/bin" "$@" bash "$WORK/$rel/run.sh"
}

write_logger_stub() { # <dir>
  local d="$1" rel
  [[ "$d" == "$WORK/"* ]] || { echo "FATAL: workdir outside WORK: '$d'" >&2; return 2; }
  rel="${d#"$WORK/"}"
  cat > "$WORK/$rel/bin/logger" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
EOF
  chmod 755 "$WORK/$rel/bin/logger"
}

# ---------------------------------------------------------------------------
# Case 4: pqc_peer_kex_probe — 2 peers, strict docker exec argv validation, both 8443 & 8445
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D4="$(make_stub_env c4)"
write_logger_stub "$D4"
cat > "$D4/bin/docker" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" != "exec" || "${2:-}" != "-e" || "${3:-}" != PQC_PEER_KEX_PEER=10.0.1.* || "${4:-}" != "soleur-web-platform" || "${5:-}" != "node" || "${6:-}" != "-e" ]]; then
  echo "BAD_DOCKER_ARGV: $*" >&2
  exit 64
fi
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
  pass "C4: pqc_peer_kex_probe runs 1 validated docker exec per peer (2 execs) and journals both :8443 and :8445"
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
# Case 8: pqc_runtime_probe retries curl failure and "pending" + strict ADR-280 curl argv check
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D8="$(make_stub_env c8)"
write_logger_stub "$D8"
cat > "$D8/bin/docker" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" != "exec" || "${2:-}" != "-e" || "${3:-}" != "PQC_RUNTIME_PROBE=1" || "${4:-}" != "soleur-web-platform" || "${5:-}" != "sh" || "${6:-}" != "-c" ]]; then
  echo "BAD_DOCKER_RT_ARGV: $*" >&2
  exit 64
fi
printf 'v24.23.0 3.5.9+quic\nOpenSSH_10.0p2 Debian-7, OpenSSL 3.5.9\nyes\n'
EOF
chmod 755 "$D8/bin/docker"
cat > "$D8/bin/curl" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" != "--disable" || "${2:-}" != "--noproxy" || "${3:-}" != "*" || "${4:-}" != "-fsS" || "${5:-}" != "--max-time" || "${6:-}" != "3" || "${7:-}" != "http://127.0.0.1:3000/internal/metrics" ]]; then
  echo "BAD_CURL_ARGV: $*" >&2
  exit 64
fi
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
  STUB_LOG="$D8/j.log" STUB_CURL_COUNT="$D8/curl.count"
curl_calls="$(cat "$D8/curl.count" 2>/dev/null || echo 0)"
if [[ "$curl_calls" -eq 3 ]] \
  && grep -qF 'pqc_runtime_probe node=v24.23.0 openssl=3.5.9+quic ssh_ver=OpenSSH_10.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768' "$D8/j.log"; then
  pass "C8: pqc_runtime_probe retries curl error and pending (3 validated ADR-280 calls), accepts +quic openssl suffix, settles X25519MLKEM768"
else
  fail "C8: pqc_runtime_probe poll/ADR-280 failed (calls=$curl_calls log=$(cat "$D8/j.log"))"
fi

# ---------------------------------------------------------------------------
# Case 9: Static call-site invariants scoped to web-platform) arm — post-fanout peer probe,
#         bounded timeout <= 15s, non-blocking || true, PE-9 zero-logger resolve_relay_peers
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
rt_body="$(extract_fn "$DEPLOY_SCRIPT" pqc_runtime_probe)"
pk_body="$(extract_fn "$DEPLOY_SCRIPT" pqc_peer_kex_probe)"
rrp_body="$(extract_fn "$DEPLOY_SCRIPT" resolve_relay_peers)"
# Extract ONLY the `web-platform)` case arm so line ordering is scoped to the exact deploy path.
webplat_arm="$(awk '/^  web-platform\)/ { f=1 } f { print NR ":" $0 } f && /^  inngest\)/ { exit }' "$DEPLOY_SCRIPT")"
rpp_call="$(grep -E '^[0-9]+:[[:space:]]+relay_peer_probe \|\| true$' <<<"$webplat_arm" | head -n 1 | cut -d: -f1 || true)"
rt_call="$(grep -E '^[0-9]+:[[:space:]]+pqc_runtime_probe \|\| true$' <<<"$webplat_arm" | head -n 1 | cut -d: -f1 || true)"
done_line="$(grep -F -- 'echo "Deploy succeeded"' <<<"$webplat_arm" | head -n 1 | cut -d: -f1 || true)"
fanout_line="$(grep -E '^[0-9]+:[[:space:]]+if fan_out_to_peers; then$' <<<"$webplat_arm" | head -n 1 | cut -d: -f1 || true)"
pk_calls="$(grep -cE '^[0-9]+:[[:space:]]+pqc_peer_kex_probe \|\| true$' <<<"$webplat_arm" || true)"
pk_first="$(grep -E '^[0-9]+:[[:space:]]+pqc_peer_kex_probe \|\| true$' <<<"$webplat_arm" | head -n 1 | cut -d: -f1 || true)"
if grep -qF -- "curl --disable --noproxy '*'" <<<"$rt_body" \
  && grep -qE 'timeout ([1-9]|1[0-5]) docker exec ' <<<"$rt_body" \
  && grep -qE 'timeout ([1-9]|1[0-5]) docker exec ' <<<"$pk_body" \
  && ! grep -q 'logger ' <<<"$rrp_body" \
  && [[ -n "$rpp_call" && -n "$rt_call" && -n "$done_line" && -n "$fanout_line" && -n "$pk_first" ]] \
  && [[ "$rpp_call" -lt "$rt_call" && "$rt_call" -lt "$done_line" && "$done_line" -lt "$fanout_line" && "$fanout_line" -lt "$pk_first" && "$pk_calls" -eq 2 ]]; then
  pass "C9: web-platform) arm runs timeout<=15s non-blocking probes (pqc_runtime_probe before Deploy succeeded, pqc_peer_kex_probe on both post-fanout branches) with PE-9 clean resolve_relay_peers"
else
  fail "C9: static probe invariants violated (rpp=$rpp_call rt=$rt_call done=$done_line fanout=$fanout_line pk_first=$pk_first pk_calls=$pk_calls)"
fi

# ---------------------------------------------------------------------------
# Case 10: Execute extracted pqc_runtime_probe inner `sh -c '...'` snippet against real node + shimmed ssh
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D10="$(make_stub_env c10)"
write_logger_stub "$D10"
# Docker stub executes the ACTUAL `sh -c <payload>` passed by pqc_runtime_probe against our PATH-shimmed ssh + real node!
NODE_DIR="$(dirname "$(command -v node)")"
cat > "$D10/bin/docker" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" != "exec" || "\${2:-}" != "-e" || "\${3:-}" != "PQC_RUNTIME_PROBE=1" || "\${4:-}" != "soleur-web-platform" || "\${5:-}" != "sh" || "\${6:-}" != "-c" ]]; then
  exit 64
fi
env PATH="$D10/sshshim:$NODE_DIR:/usr/bin:/bin" sh -c "\$7"
EOF
chmod 755 "$D10/bin/docker"
cat > "$D10/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf '{"openssl":"3.5.9","origin_tls_kex_cap":"X25519MLKEM768"}\n'
EOF
chmod 755 "$D10/bin/curl"
mkdir -p "$D10/sshshim"
# Arm A: ssh supports mlkem768x25519-sha256
cat > "$D10/sshshim/ssh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-V" ]]; then echo "OpenSSH_10.0p2 Debian-7, OpenSSL 3.5.9" >&2; exit 0; fi
if [[ "${1:-}" == "-Q" && "${2:-}" == "kex" ]]; then printf 'curve25519-sha256\nmlkem768x25519-sha256\n'; exit 0; fi
exit 64
EOF
chmod 755 "$D10/sshshim/ssh"
run_probe_harness "$D10" pqc_runtime_probe PQC_METRICS_POLL_MAX=1 PQC_METRICS_POLL_INTERVAL_S=0 STUB_LOG="$D10/ja.log"
# Arm B: ssh omits mlkem768x25519-sha256 -> must emit ssh_mlkem=no
cat > "$D10/sshshim/ssh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-V" ]]; then echo "OpenSSH_9.2p1 Debian-2, OpenSSL 3.0.15" >&2; exit 0; fi
if [[ "${1:-}" == "-Q" && "${2:-}" == "kex" ]]; then printf 'curve25519-sha256\nsntrup761x25519-sha512@openssh.com\n'; exit 0; fi
exit 64
EOF
chmod 755 "$D10/sshshim/ssh"
run_probe_harness "$D10" pqc_runtime_probe PQC_METRICS_POLL_MAX=1 PQC_METRICS_POLL_INTERVAL_S=0 STUB_LOG="$D10/jb.log"
if grep -qE 'pqc_runtime_probe node=v[0-9]+\.[0-9]+\.[0-9]+ openssl=[0-9]+\.[0-9]+\.[0-9]+.* ssh_ver=OpenSSH_10\.0p2 ssh_mlkem=yes origin_kex_cap=X25519MLKEM768' "$D10/ja.log" \
  && grep -qE 'pqc_runtime_probe node=v[0-9]+\.[0-9]+\.[0-9]+ openssl=[0-9]+\.[0-9]+\.[0-9]+.* ssh_ver=OpenSSH_9\.2p1 ssh_mlkem=no origin_kex_cap=X25519MLKEM768' "$D10/jb.log"; then
  pass "C10: real extracted pqc_runtime_probe sh -c payload parses live node + shimmed ssh -V/-Q kex (discriminates yes vs no)"
else
  fail "C10: inner sh -c execution failed (ja=$(cat "$D10/ja.log") jb=$(cat "$D10/jb.log"))"
fi

# ---------------------------------------------------------------------------
# Case 11 (#13778): PROXY_TLS_CA_ACCEPT_ALSO parity across RELAY_PROBE_JS & PQC_PEER_KEX_JS
#   - live TLS 1.3 overlap handshake when server presents OTHER_CERT_PEM (in ACCEPT_ALSO) while primary is CERT_PEM
#   - malformed ACCEPT_ALSO does NOT break valid primary CERT_PEM
#   - multi-PEM / CA:TRUE / keyCertSign-no-BC / CA:FALSE+keyCertSign / same-Subject-DN ACCEPT_ALSO rejected
#   - primary unset -> fails closed even when ACCEPT_ALSO is valid (for BOTH RELAY_PROBE_JS and PQC_PEER_KEX_JS)
#   - NODE_TLS_REJECT_UNAUTHORIZED=0 -> fails closed
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -subj "/CN=pqc-g3-catrue" -addext "basicConstraints=critical,CA:TRUE" -addext "subjectAltName=IP:127.0.0.1" \
  -keyout "$WORK/k_ca.pem" -out "$WORK/c_ca.pem" -days 2 >/dev/null 2>&1
CA_TRUE_PEM="$(cat "$WORK/c_ca.pem")"
# v3 cert with NO basicConstraints and keyUsage=keyCertSign (reports x509.ca===false yet issues leaves!)
printf 'keyUsage=keyCertSign\nsubjectAltName=IP:127.0.0.1\n' > "$WORK/kcs.ext"
openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=pqc-g3-kcs" -keyout "$WORK/k_kcs.pem" -out "$WORK/r_kcs.csr" >/dev/null 2>&1
openssl x509 -req -in "$WORK/r_kcs.csr" -signkey "$WORK/k_kcs.pem" -out "$WORK/c_kcs.pem" -days 2 -extfile "$WORK/kcs.ext" >/dev/null 2>&1
KCS_NOBC_PEM="$(cat "$WORK/c_kcs.pem")"
# Leaf signed by k_kcs.pem (non-vacuous proof: accepted if kcs cert enters ca[], rejected when leafOk() drops it)
printf 'basicConstraints=critical,CA:FALSE\nsubjectAltName=IP:127.0.0.1\n' > "$WORK/kcs_leaf.ext"
openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=pqc-g3-kcs-leaf" -keyout "$WORK/k_kcs_leaf.pem" -out "$WORK/r_kcs_leaf.csr" >/dev/null 2>&1
openssl x509 -req -in "$WORK/r_kcs_leaf.csr" -CA "$WORK/c_kcs.pem" -CAkey "$WORK/k_kcs.pem" -CAcreateserial -out "$WORK/c_kcs_leaf.pem" -days 2 -extfile "$WORK/kcs_leaf.ext" >/dev/null 2>&1
# v3 cert WITH CA:FALSE AND keyUsage=keyCertSign (isolates the 2.5.29.15 keyUsage OID check independently of basicConstraints)
printf 'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyCertSign\nsubjectAltName=IP:127.0.0.1\n' > "$WORK/cafalse_kcs.ext"
openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=pqc-g3-cafalse-kcs" -keyout "$WORK/k_cfkcs.pem" -out "$WORK/r_cfkcs.csr" >/dev/null 2>&1
openssl x509 -req -in "$WORK/r_cfkcs.csr" -signkey "$WORK/k_cfkcs.pem" -out "$WORK/c_cfkcs.pem" -days 2 -extfile "$WORK/cafalse_kcs.ext" >/dev/null 2>&1
CAFALSE_KCS_PEM="$(cat "$WORK/c_cfkcs.pem")"
# Distinct cert with SAME Subject DN as CERT_PEM (/CN=pqc-g3) + distinct SKI/AKI (so OpenSSL would accept it if subjCollision were absent!)
printf 'basicConstraints=critical,CA:FALSE\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid:always\nsubjectAltName=IP:127.0.0.1\n' > "$WORK/samesubj.ext"
openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=pqc-g3" -keyout "$WORK/k_samesubj.pem" -out "$WORK/r_samesubj.csr" >/dev/null 2>&1
openssl x509 -req -in "$WORK/r_samesubj.csr" -signkey "$WORK/k_samesubj.pem" -out "$WORK/c_samesubj.pem" -days 2 -extfile "$WORK/samesubj.ext" >/dev/null 2>&1
SAMESUBJ_PEM="$(cat "$WORK/c_samesubj.pem")"
cat > "$WORK/overlap_srv.js" <<'EOF'
const https = require("node:https"), fs = require("node:fs");
const dir = process.argv[2], keyName = process.argv[3] || "k_other.pem", certName = process.argv[4] || "c_other.pem", portFile = process.argv[5] || "ov.port";
const s = https.createServer({
  key: fs.readFileSync(dir + "/" + keyName),
  cert: fs.readFileSync(dir + "/" + certName),
  minVersion: "TLSv1.3",
}, (_q, r) => { r.writeHead(200); r.end("ok"); });
s.on("upgrade", (_q, sk) => {
  sk.write("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: x\r\n\r\n");
});
s.listen(0, "127.0.0.1", () => {
  fs.writeFileSync(dir + "/" + portFile + ".tmp", String(s.address().port) + "\n");
  fs.renameSync(dir + "/" + portFile + ".tmp", dir + "/" + portFile);
});
EOF
# Run in parent shell (never inside $(...)) so BG_PIDS+=("$p") reaches parent cleanup trap!
start_ov_srv() { # <varname> <key> <cert> <portfile>
  local _var="$1" _key="$2" _cert="$3" _pf="$4" p port=""
  node "$WORK/overlap_srv.js" "$WORK" "$_key" "$_cert" "$_pf" >/dev/null 2>"$WORK/$_pf.err" &
  p=$!
  BG_PIDS+=("$p")
  for _ in $(seq 1 100); do
    [[ -s "$WORK/$_pf" ]] && { port="$(cat "$WORK/$_pf")"; break; }
    kill -0 "$p" 2>/dev/null || break
    sleep 0.1
  done
  printf -v "$_var" '%s' "$port"
}
start_ov_srv OV_PORT k_other.pem c_other.pem ov.port
start_ov_srv CA_PORT k_ca.pem c_ca.pem ca.port
start_ov_srv KCS_PORT k_kcs_leaf.pem c_kcs_leaf.pem kcs.port
start_ov_srv CFKCS_PORT k_cfkcs.pem c_cfkcs.pem cfkcs.port
start_ov_srv SS_PORT k_samesubj.pem c_samesubj.pem ss.port
OTHER_COLLAPSED="${OTHER_CERT_PEM//$'\n'/\\n}"
sed -e "s/probe(8443)/probe($OV_PORT)/" -e "s/probe(8445)/probe($OV_PORT)/" "$WORK/pqc_peer_kex.js" > "$WORK/pqc_peer_kex_ov.js"
sed -e "s/probe(8443)/probe($CA_PORT)/" -e "s/probe(8445)/probe($CA_PORT)/" "$WORK/pqc_peer_kex.js" > "$WORK/pqc_peer_kex_ca.js"
sed -e "s/probe(8443)/probe($KCS_PORT)/" -e "s/probe(8445)/probe($KCS_PORT)/" "$WORK/pqc_peer_kex.js" > "$WORK/pqc_peer_kex_kcs.js"
sed -e "s/probe(8443)/probe($CFKCS_PORT)/" -e "s/probe(8445)/probe($CFKCS_PORT)/" "$WORK/pqc_peer_kex.js" > "$WORK/pqc_peer_kex_cfkcs.js"
sed -e "s/probe(8443)/probe($SS_PORT)/" -e "s/probe(8445)/probe($SS_PORT)/" "$WORK/pqc_peer_kex.js" > "$WORK/pqc_peer_kex_ss.js"
OV_RELAY_OK="$(RELAY_PROBE_PEER=127.0.0.1 RELAY_PROBE_PORT="$OV_PORT" PROXY_TLS_CERT="$CERT_PEM" PROXY_TLS_CA_ACCEPT_ALSO="$OTHER_COLLAPSED" RELAY_PROBE_TIMEOUT_MS=2000 timeout 10 node "$WORK/relay_probe.js" 2>/dev/null || true)"
OV_RELAY_MAL_KEEP="$(RELAY_PROBE_PEER=127.0.0.1 RELAY_PROBE_PORT="$OV_PORT" PROXY_TLS_CERT="$OTHER_CERT_PEM" PROXY_TLS_CA_ACCEPT_ALSO="not-a-cert" RELAY_PROBE_TIMEOUT_MS=2000 timeout 10 node "$WORK/relay_probe.js" 2>/dev/null || true)"
OV_RELAY_MULTI="$(RELAY_PROBE_PEER=127.0.0.1 RELAY_PROBE_PORT="$OV_PORT" PROXY_TLS_CERT="$CERT_PEM" PROXY_TLS_CA_ACCEPT_ALSO="${OTHER_CERT_PEM}"$'\n'"${CA_TRUE_PEM}" RELAY_PROBE_TIMEOUT_MS=2000 timeout 10 node "$WORK/relay_probe.js" 2>/dev/null || true)"
# Non-vacuous: CA_PORT serves c_ca.pem; KCS_PORT serves leaf signed by c_kcs.pem; CFKCS_PORT serves CA:FALSE+keyCertSign; SS_PORT serves distinct same-CN cert with SKI/AKI!
OV_RELAY_CATRUE="$(RELAY_PROBE_PEER=127.0.0.1 RELAY_PROBE_PORT="$CA_PORT" PROXY_TLS_CERT="$CERT_PEM" PROXY_TLS_CA_ACCEPT_ALSO="$CA_TRUE_PEM" RELAY_PROBE_TIMEOUT_MS=2000 timeout 10 node "$WORK/relay_probe.js" 2>/dev/null || true)"
OV_RELAY_KCS="$(RELAY_PROBE_PEER=127.0.0.1 RELAY_PROBE_PORT="$KCS_PORT" PROXY_TLS_CERT="$CERT_PEM" PROXY_TLS_CA_ACCEPT_ALSO="$KCS_NOBC_PEM" RELAY_PROBE_TIMEOUT_MS=2000 timeout 10 node "$WORK/relay_probe.js" 2>/dev/null || true)"
OV_RELAY_CFKCS="$(RELAY_PROBE_PEER=127.0.0.1 RELAY_PROBE_PORT="$CFKCS_PORT" PROXY_TLS_CERT="$CERT_PEM" PROXY_TLS_CA_ACCEPT_ALSO="$CAFALSE_KCS_PEM" RELAY_PROBE_TIMEOUT_MS=2000 timeout 10 node "$WORK/relay_probe.js" 2>/dev/null || true)"
OV_RELAY_SAMESUBJ="$(RELAY_PROBE_PEER=127.0.0.1 RELAY_PROBE_PORT="$SS_PORT" PROXY_TLS_CERT="$CERT_PEM" PROXY_TLS_CA_ACCEPT_ALSO="$SAMESUBJ_PEM" RELAY_PROBE_TIMEOUT_MS=2000 timeout 10 node "$WORK/relay_probe.js" 2>/dev/null || true)"
OV_RELAY_NOPRI="$(RELAY_PROBE_PEER=127.0.0.1 RELAY_PROBE_PORT="$OV_PORT" PROXY_TLS_CERT="" PROXY_TLS_CA_ACCEPT_ALSO="$OTHER_CERT_PEM" RELAY_PROBE_TIMEOUT_MS=2000 timeout 10 node "$WORK/relay_probe.js" 2>/dev/null || true)"
OV_RELAY_REJ0="$(NODE_TLS_REJECT_UNAUTHORIZED=0 RELAY_PROBE_PEER=127.0.0.1 RELAY_PROBE_PORT="$OV_PORT" PROXY_TLS_CERT="$OTHER_CERT_PEM" RELAY_PROBE_TIMEOUT_MS=2000 timeout 10 node "$WORK/relay_probe.js" 2>/dev/null || true)"
OV_KEX_OK="$(PQC_PEER_KEX_PEER=127.0.0.1 PROXY_TLS_CERT="$CERT_PEM" PROXY_TLS_CA_ACCEPT_ALSO="$OTHER_COLLAPSED" PQC_PEER_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_peer_kex_ov.js" 2>/dev/null || true)"
OV_KEX_MAL_KEEP="$(PQC_PEER_KEX_PEER=127.0.0.1 PROXY_TLS_CERT="$OTHER_CERT_PEM" PROXY_TLS_CA_ACCEPT_ALSO="not-a-cert" PQC_PEER_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_peer_kex_ov.js" 2>/dev/null || true)"
OV_KEX_MULTI="$(PQC_PEER_KEX_PEER=127.0.0.1 PROXY_TLS_CERT="$CERT_PEM" PROXY_TLS_CA_ACCEPT_ALSO="${OTHER_CERT_PEM}"$'\n'"${CA_TRUE_PEM}" PQC_PEER_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_peer_kex_ov.js" 2>/dev/null || true)"
OV_KEX_CATRUE="$(PQC_PEER_KEX_PEER=127.0.0.1 PROXY_TLS_CERT="$CERT_PEM" PROXY_TLS_CA_ACCEPT_ALSO="$CA_TRUE_PEM" PQC_PEER_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_peer_kex_ca.js" 2>/dev/null || true)"
OV_KEX_KCS="$(PQC_PEER_KEX_PEER=127.0.0.1 PROXY_TLS_CERT="$CERT_PEM" PROXY_TLS_CA_ACCEPT_ALSO="$KCS_NOBC_PEM" PQC_PEER_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_peer_kex_kcs.js" 2>/dev/null || true)"
OV_KEX_CFKCS="$(PQC_PEER_KEX_PEER=127.0.0.1 PROXY_TLS_CERT="$CERT_PEM" PROXY_TLS_CA_ACCEPT_ALSO="$CAFALSE_KCS_PEM" PQC_PEER_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_peer_kex_cfkcs.js" 2>/dev/null || true)"
OV_KEX_SAMESUBJ="$(PQC_PEER_KEX_PEER=127.0.0.1 PROXY_TLS_CERT="$CERT_PEM" PROXY_TLS_CA_ACCEPT_ALSO="$SAMESUBJ_PEM" PQC_PEER_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_peer_kex_ss.js" 2>/dev/null || true)"
OV_KEX_NOPRI="$(PQC_PEER_KEX_PEER=127.0.0.1 PROXY_TLS_CERT="" PROXY_TLS_CA_ACCEPT_ALSO="$OTHER_CERT_PEM" PQC_PEER_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_peer_kex_ov.js" 2>/dev/null || true)"
OV_KEX_REJ0="$(NODE_TLS_REJECT_UNAUTHORIZED=0 PQC_PEER_KEX_PEER=127.0.0.1 PROXY_TLS_CERT="$OTHER_CERT_PEM" PQC_PEER_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_peer_kex_ov.js" 2>/dev/null || true)"
if [[ "$OV_RELAY_OK" == "ok" && "$OV_RELAY_MAL_KEEP" == "ok" && "$OV_RELAY_MULTI" == "tls" && "$OV_RELAY_CATRUE" == "tls" && "$OV_RELAY_KCS" == "tls" && "$OV_RELAY_CFKCS" == "tls" && "$OV_RELAY_SAMESUBJ" == "tls" && "$OV_RELAY_NOPRI" == "tls" && "$OV_RELAY_REJ0" == "tls" ]] \
  && grep -qx "$OV_PORT TLSv1.3 X25519MLKEM768 ok" <<<"$OV_KEX_OK" \
  && grep -qx "$OV_PORT TLSv1.3 X25519MLKEM768 ok" <<<"$OV_KEX_MAL_KEEP" \
  && grep -qx "$OV_PORT none none error" <<<"$OV_KEX_MULTI" \
  && grep -qx "$CA_PORT none none error" <<<"$OV_KEX_CATRUE" \
  && grep -qx "$KCS_PORT none none error" <<<"$OV_KEX_KCS" \
  && grep -qx "$CFKCS_PORT none none error" <<<"$OV_KEX_CFKCS" \
  && grep -qx "$SS_PORT none none error" <<<"$OV_KEX_SAMESUBJ" \
  && grep -qx "$OV_PORT none none error" <<<"$OV_KEX_NOPRI" \
  && grep -qx "$OV_PORT none none error" <<<"$OV_KEX_REJ0"; then
  pass "C11: RELAY_PROBE_JS and PQC_PEER_KEX_JS honor PROXY_TLS_CA_ACCEPT_ALSO overlap, survive malformed also, reject multi-PEM/CA:TRUE/keyCertSign-no-BC/CA:FALSE+keyCertSign/same-Subject-DN/unset-primary/NODE_TLS_REJECT_UNAUTHORIZED=0"
else
  fail "C11: ACCEPT_ALSO parity mismatch (r_ok=$OV_RELAY_OK r_mal=$OV_RELAY_MAL_KEEP r_multi=$OV_RELAY_MULTI r_ca=$OV_RELAY_CATRUE r_kcs=$OV_RELAY_KCS r_cfkcs=$OV_RELAY_CFKCS r_ss=$OV_RELAY_SAMESUBJ r_nopri=$OV_RELAY_NOPRI r_rej0=$OV_RELAY_REJ0 k_ok='$OV_KEX_OK' k_cfkcs='$OV_KEX_CFKCS' k_ss='$OV_KEX_SAMESUBJ' k_nopri='$OV_KEX_NOPRI')"
fi

# ---------------------------------------------------------------------------
# Case 12 (#13778): PQC_INNGEST_KEX_JS live TLS 1.3 X25519MLKEM768 probe (1-cert & 2-cert CA bundle)
#   + negative controls (NODE_TLS_REJECT_UNAUTHORIZED=0, wrong NODE_EXTRA_CA_CERTS, empty CA, untrusted CA)
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
extract_js "$DEPLOY_SCRIPT" PQC_INNGEST_KEX_JS > "$WORK/pqc_inngest_kex.js"
cat "$WORK/c.pem" "$WORK/c_other.pem" > "$WORK/c_bundle2.pem"
: > "$WORK/c_empty.pem"
INN_OK_1="$(NODE_EXTRA_CA_CERTS="$WORK/c_other.pem" PQC_INNGEST_KEX_EXPECTED_CA="$WORK/c_other.pem" PQC_INNGEST_KEX_HOST=127.0.0.1 PQC_INNGEST_KEX_PORT="$OV_PORT" PQC_INNGEST_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_inngest_kex.js" 2>/dev/null || true)"
INN_OK_2="$(NODE_EXTRA_CA_CERTS="$WORK/c_bundle2.pem" PQC_INNGEST_KEX_EXPECTED_CA="$WORK/c_bundle2.pem" PQC_INNGEST_KEX_HOST=127.0.0.1 PQC_INNGEST_KEX_PORT="$OV_PORT" PQC_INNGEST_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_inngest_kex.js" 2>/dev/null || true)"
INN_REJ0="$(NODE_TLS_REJECT_UNAUTHORIZED=0 NODE_EXTRA_CA_CERTS="$WORK/c_other.pem" PQC_INNGEST_KEX_EXPECTED_CA="$WORK/c_other.pem" PQC_INNGEST_KEX_HOST=127.0.0.1 PQC_INNGEST_KEX_PORT="$OV_PORT" PQC_INNGEST_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_inngest_kex.js" 2>/dev/null || true)"
INN_WRONG_ENV="$(NODE_EXTRA_CA_CERTS="/tmp/wrong.pem" PQC_INNGEST_KEX_EXPECTED_CA="$WORK/c_other.pem" PQC_INNGEST_KEX_HOST=127.0.0.1 PQC_INNGEST_KEX_PORT="$OV_PORT" PQC_INNGEST_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_inngest_kex.js" 2>/dev/null || true)"
INN_EMPTY="$(NODE_EXTRA_CA_CERTS="$WORK/c_empty.pem" PQC_INNGEST_KEX_EXPECTED_CA="$WORK/c_empty.pem" PQC_INNGEST_KEX_HOST=127.0.0.1 PQC_INNGEST_KEX_PORT="$OV_PORT" PQC_INNGEST_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_inngest_kex.js" 2>/dev/null || true)"
INN_UNTRUSTED="$(NODE_EXTRA_CA_CERTS="$WORK/c.pem" PQC_INNGEST_KEX_EXPECTED_CA="$WORK/c.pem" PQC_INNGEST_KEX_HOST=127.0.0.1 PQC_INNGEST_KEX_PORT="$OV_PORT" PQC_INNGEST_KEX_TIMEOUT_MS=2000 timeout 10 node "$WORK/pqc_inngest_kex.js" 2>/dev/null || true)"
kill "${BG_PIDS[@]}" 2>/dev/null || true
wait "${BG_PIDS[@]}" 2>/dev/null || true
BG_PIDS=()
if [[ "$INN_OK_1" == "TLSv1.3 X25519MLKEM768 ok" && "$INN_OK_2" == "TLSv1.3 X25519MLKEM768 ok" \
  && "$INN_REJ0" == "none none error" && "$INN_WRONG_ENV" == "none none error" \
  && "$INN_EMPTY" == "none none error" && "$INN_UNTRUSTED" == "none none error" ]]; then
  pass "C12: PQC_INNGEST_KEX_JS negotiates TLSv1.3 X25519MLKEM768 on 1-cert & 2-cert bundles and rejects REJECT_UNAUTHORIZED=0, mismatched NODE_EXTRA_CA_CERTS, empty CA, and untrusted CA"
else
  fail "C12: PQC_INNGEST_KEX_JS mismatch (ok1='$INN_OK_1' ok2='$INN_OK_2' rej0='$INN_REJ0' wrong='$INN_WRONG_ENV' empty='$INN_EMPTY' untrusted='$INN_UNTRUSTED')"
fi

# ---------------------------------------------------------------------------
# Case 13 (#13778): pqc_inngest_kex_probe shell wrapper + ADR-323 hygiene + static placement
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D13="$(make_stub_env c13)"
write_logger_stub "$D13"
cat > "$D13/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${STUB_ARGV_LOG:-/dev/null}"
case "${STUB_MODE:-ok}" in
  ok) printf 'TLSv1.3 X25519MLKEM768 ok\n' ;;
  multiline) printf 'TLSv1.3 X25519MLKEM768 ok\nextra line\n' ;;
  extra) printf 'TLSv1.3 X25519MLKEM768 ok bonus\n' ;;
  metachar) printf 'TLSv1.3 X25519;rm-rf/ ok\n' ;;
  fail) exit 1 ;;
esac
EOF
chmod 755 "$D13/bin/docker"
: > "$D13/argv.log"
run_probe_harness "$D13" pqc_inngest_kex_probe INNGEST_BASE_URL_RESOLVED="http://10.0.1.40:8288" STUB_LOG="$D13/j_http.log" STUB_ARGV_LOG="$D13/argv_http.log"
run_probe_harness "$D13" pqc_inngest_kex_probe INNGEST_BASE_URL_RESOLVED="https://10.0.1.40:8443" STUB_MODE=ok STUB_LOG="$D13/j_ok.log" STUB_ARGV_LOG="$D13/argv.log"
run_probe_harness "$D13" pqc_inngest_kex_probe INNGEST_BASE_URL_RESOLVED="https://10.0.1.40:8443" STUB_MODE=multiline STUB_LOG="$D13/j_ml.log"
run_probe_harness "$D13" pqc_inngest_kex_probe INNGEST_BASE_URL_RESOLVED="https://10.0.1.40:8443" STUB_MODE=extra STUB_LOG="$D13/j_ex.log"
run_probe_harness "$D13" pqc_inngest_kex_probe INNGEST_BASE_URL_RESOLVED="https://10.0.1.40:8443" STUB_MODE=metachar STUB_LOG="$D13/j_mc.log"
run_probe_harness "$D13" pqc_inngest_kex_probe INNGEST_BASE_URL_RESOLVED="https://10.0.1.40:8443" STUB_MODE=fail STUB_LOG="$D13/j_fl.log"
cd_call="$(grep -E '^[0-9]+:[[:space:]]+core_dump_posture_probe \|\| true$' <<<"$webplat_arm" | head -n 1 | cut -d: -f1 || true)"
ik_call="$(grep -E '^[0-9]+:[[:space:]]+pqc_inngest_kex_probe \|\| true$' <<<"$webplat_arm" | head -n 1 | cut -d: -f1 || true)"
ik_count="$(grep -cE '^[0-9]+:[[:space:]]+pqc_inngest_kex_probe \|\| true$' <<<"$webplat_arm" || true)"
if grep -qF 'pqc_inngest_kex_probe target=10.0.1.40 port=8443 skipped=http_mode' "$D13/j_http.log" \
  && [[ ! -s "$D13/argv_http.log" ]] \
  && grep -qxF 'exec -e PQC_INNGEST_KEX_PROBE=1 soleur-web-platform node -e stub' "$D13/argv.log" \
  && grep -qF 'pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=X25519MLKEM768 result=ok' "$D13/j_ok.log" \
  && grep -qF 'pqc_inngest_kex_probe target=10.0.1.40 port=8443 skipped=exec_failed' "$D13/j_ml.log" \
  && grep -qF 'pqc_inngest_kex_probe target=10.0.1.40 port=8443 skipped=exec_failed' "$D13/j_ex.log" \
  && grep -qF 'pqc_inngest_kex_probe target=10.0.1.40 port=8443 tls=TLSv1.3 kex=unknown result=ok' "$D13/j_mc.log" \
  && grep -qF 'pqc_inngest_kex_probe target=10.0.1.40 port=8443 skipped=exec_failed' "$D13/j_fl.log" \
  && [[ -n "$cd_call" && -n "$ik_call" && "$ik_count" -eq 1 && "$cd_call" -lt "$ik_call" && "$ik_call" -lt "$done_line" ]]; then
  pass "C13: pqc_inngest_kex_probe verifies docker exec argv, logs closed grammar, rejects multiline/extra/metachar, and runs once after core_dump_posture_probe before Deploy succeeded"
else
  fail "C13: pqc_inngest_kex_probe wrapper/placement failed (cd=$cd_call ik=$ik_call count=$ik_count done=$done_line argv='$(cat "$D13/argv.log")')"
fi

echo
echo "ci-deploy-pqc-probes.test.sh: $PASS passed, $FAIL failed ($CASES cases)"

MIN_CASES=13
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] assertion accounting mismatch: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
