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
#   - C11: Round-trip emitter->parser contract test into scripts/followthroughs/web-platform-node24-pqc-13769.sh
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
DEPLOY_SCRIPT="$SCRIPT_DIR/ci-deploy.sh"
WRR_LIB="$REPO_ROOT/scripts/lib/web2-relay-rows.sh"
APT_LIB="$SCRIPT_DIR/lib/apt-bounded.sh"
FT_SCRIPT="$REPO_ROOT/scripts/followthroughs/web-platform-node24-pqc-13769.sh"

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

# Mint synthesized ECDSA certs for live TLS server tests (good cert + separate untrusted cert).
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -subj "/CN=pqc-g3" -addext "subjectAltName=IP:127.0.0.1" \
  -keyout "$WORK/k.pem" -out "$WORK/c.pem" -days 2 >/dev/null 2>&1
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -subj "/CN=pqc-g3-other" -addext "subjectAltName=IP:127.0.0.1" \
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
    extract_fn "$DEPLOY_SCRIPT" pqc_runtime_probe
    printf 'readonly PQC_PEER_KEX_JS="stub"\n'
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
# Case 11: Cross-file emitter -> parser round-trip into web-platform-node24-pqc-13769.sh
# ---------------------------------------------------------------------------
CASES=$((CASES + 1))
D11="$(make_stub_env c11)"
PRIMARY_KEY="web""-1"
cat > "$D11/vars.tf" <<EOF
variable "web_hosts" {
  default = {
    "$PRIMARY_KEY" = { private_ip = "10.0.1.91", luks_monitor_profile = "primary" }
    "web-2" = { private_ip = "10.0.1.92", luks_monitor_profile = "secondary" }
  }
}
EOF
# Strip the leading `-t ci-deploy ` logger prefix from C4/C8's real emitted lines to build Better Stack JSONL rows.
RT_LINE="$(sed 's/^-t ci-deploy //' "$D8/j.log" | head -n 1)"
PK_W1_8443="$(sed 's/^-t ci-deploy //' "$D4/journal.log" | grep 'peer=10.0.1.92 port=8443' | head -n 1)"
PK_W1_8445="$(sed 's/^-t ci-deploy //' "$D4/journal.log" | grep 'peer=10.0.1.92 port=8445' | head -n 1)"
PK_W2_8443="${PK_W1_8443/10.0.1.92/10.0.1.91}"
PK_W2_8445="${PK_W1_8445/10.0.1.92/10.0.1.91}"
python3 - "$RT_LINE" "$PK_W1_8443" "$PK_W1_8445" "$PK_W2_8443" "$PK_W2_8445" > "$D11/rt.jsonl" <<'PY'
import json, sys
rt, p1_8443, p1_8445, p2_8443, p2_8445 = sys.argv[1:6]
rows = [
    ("2026-12-09 13:00:00", "1796821200000000", "soleur-web-platform", rt),
    ("2026-12-09 13:00:35", "1796821235000000", "soleur-web-platform", p1_8443),
    ("2026-12-09 13:00:36", "1796821236000000", "soleur-web-platform", p1_8445),
    ("2026-12-09 13:00:20", "1796821220000000", "soleur-web-2", rt),
    ("2026-12-09 13:00:25", "1796821225000000", "soleur-web-2", p2_8443),
    ("2026-12-09 13:00:26", "1796821226000000", "soleur-web-2", p2_8445),
]
for dt, ts, host, msg in rows:
    print(json.dumps({"dt": dt, "raw": json.dumps({"host_name": host, "SYSLOG_IDENTIFIER": "ci-deploy", "__REALTIME_TIMESTAMP": ts, "message": msg})}))
PY
cat > "$D11/fake-bq.sh" <<EOF
#!/usr/bin/env bash
cat "$D11/rt.jsonl"
EOF
chmod 755 "$D11/fake-bq.sh"
rt_rc=0
rt_out="$(
  PQC_FT_13769_BQ="$D11/fake-bq.sh" \
  PQC_FT_13769_VARS_TF="$D11/vars.tf" \
  BETTERSTACK_QUERY_HOST="eu-north-1-connect.betterstackdata.com" \
  BETTERSTACK_QUERY_USERNAME="u" \
  BETTERSTACK_QUERY_PASSWORD="p" \
  SOLEUR_FT_EARLIEST="2026-12-09T12:00:00Z" \
  bash "$FT_SCRIPT" 2>&1
)" || rt_rc=$?
if [[ "$rt_rc" -eq 5 && "$rt_out" == *"VERIFIED_READY_FOR_LEDGER_FLIP"* ]]; then
  pass "C11: round-trip emitter->parser contract verified (ci-deploy.sh lines -> web-platform-node24-pqc-13769.sh VERIFIED_READY_FOR_LEDGER_FLIP)"
else
  fail "C11: round-trip contract failed (rc=$rt_rc out=$rt_out)"
fi

echo
echo "ci-deploy-pqc-probes.test.sh: $PASS passed, $FAIL failed ($CASES cases)"

MIN_CASES=11
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: ran %s cases, expected at least %s\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$((PASS + FAIL))" -ne "$CASES" ]]; then
  printf '[FATAL] assertion accounting mismatch: PASS(%s)+FAIL(%s) != CASES(%s)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
