#!/usr/bin/env bash
# Hermetic unit, fixture, Go 1.25 loopback, and workflow static/mutation tests for
# scripts/probe-pqc-compliance.sh, scripts/lib/pqc_probe/{tls_probe.go,evaluate.py},
# and .github/workflows/scheduled-terraform-drift.yml job pqc-provider-probe (ADR-343 / #13768).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
SUT="$REPO_ROOT/scripts/probe-pqc-compliance.sh"
WORKFLOW="$REPO_ROOT/.github/workflows/scheduled-terraform-drift.yml"

PASS=0
FAIL=0
CASES=0

pass() {
  printf 'PASS: %s\n' "$1"
  PASS=$((PASS + 1))
}

fail() {
  printf 'FAIL: %s\n  detail: %s\n' "$1" "${2:-}"
  FAIL=$((FAIL + 1))
}

# Instrument self-test (ADR-193): prove both pass() and fail() move counters before retracting.
CASES=$((CASES + 1)); pass "instrument self-test (pass arm)"
CASES=$((CASES + 1)); fail "instrument self-test (fail arm — expected; retracted immediately)" "self-test"
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 || "$CASES" -ne 2 ]]; then
  printf 'FATAL: instrument self-test failed (PASS=%d FAIL=%d CASES=%d)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 2
fi
PASS=0; FAIL=0; CASES=0

TMPDIR_TEST="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

# --- Synthesize minimal ledgers and fixtures under $TMPDIR_TEST (all paths anchored on $TMPDIR_TEST) ---
python3 - "$TMPDIR_TEST" <<'PY'
import json, pathlib, struct, sys

root = pathlib.Path(sys.argv[1])

def wj(name: str, obj: dict) -> None:
    (root / name).write_text(json.dumps(obj, indent=2) + "\n", encoding="utf-8")

def build_ssh_kexinit_hex(algos: list[str], *, pad_len: int = 8) -> str:
    kex_bytes = ",".join(algos).encode("ascii")
    # msg_code=20 + 16-byte cookie + kex_len + kex_bytes + trailing fields
    payload = bytes([20]) + (b"\x11" * 16) + struct.pack("!I", len(kex_bytes)) + kex_bytes + b"\x00" * 16
    pkt_len = 1 + len(payload) + pad_len
    return (struct.pack("!IB", pkt_len, pad_len) + payload + (b"\x00" * pad_len)).hex()

base_ledger = {
    "schema_version": 1,
    "store_classes": {},
    "non_store_types": [],
    "non_iac_stores": [],
    "stores": [],
    "connections": [],
    "soleur_endpoints": [
        {"host": "app.example.test", "port": 443, "protocol": "tls", "expected_kex_group": "X25519MLKEM768", "probe_status": "active"},
        {"host": "staging.example.test", "port": 443, "protocol": "tls", "expected_kex_group": "X25519MLKEM768", "probe_status": "not-yet-deployed", "tracking_issue": "#99999"},
    ],
    "providers": [
        {
            "provider": "HybridVendor",
            "tier": "tier-1",
            "procurement_status": "active",
            "compliance_posture_key": "not-in-dpa-table",
            "dpa_status": "not-in-dpa-table",
            "tls_endpoints": [
                {"host": "pqc1.example.test", "port": 443, "expected_kex_group": "X25519MLKEM768"},
                {"host": "pqc2.example.test", "port": 443, "expected_kex_group": "X25519MLKEM768"},
            ],
            "expected_kex_group": "X25519MLKEM768",
            "at_rest_pqc_status": "symmetric-256-grover-safe",
            "signing_pqc_status": "n/a-no-signing",
            "retrieved_on": "2026-12-09",
            "verify_by": "2027-06-07",
        },
        {
            "provider": "ClassicalVendor",
            "tier": "tier-1",
            "procurement_status": "active",
            "compliance_posture_key": "not-in-dpa-table",
            "dpa_status": "not-in-dpa-table",
            "tls_endpoints": [
                {"host": "cls.example.test", "port": 443, "expected_kex_group": "classical"},
            ],
            "ssh_endpoints": [
                {"host": "ssh.example.test", "port": 22, "expected_kex_group": "mlkem768x25519-sha256"},
            ],
            "expected_kex_group": "classical",
            "at_rest_pqc_status": "symmetric-256-grover-safe",
            "signing_pqc_status": "vendor-blocked",
            "retrieved_on": "2026-12-09",
            "verify_by": "2027-06-07",
        },
        {
            "provider": "BlockedVendor",
            "tier": "tier-1",
            "procurement_status": "blocked",
            "compliance_posture_key": "not-in-dpa-table",
            "dpa_status": "not-in-dpa-table",
            "tls_endpoints": [
                {"host": "blocked.example.test", "port": 443, "expected_kex_group": "X25519MLKEM768"},
            ],
            "expected_kex_group": "X25519MLKEM768",
            "at_rest_pqc_status": "unverified",
            "signing_pqc_status": "n/a-no-signing",
            "retrieved_on": "2026-12-09",
            "verify_by": "2027-06-07",
        },
    ],
}
wj("ledger.json", base_ledger)

empty_ledger = dict(base_ledger, soleur_endpoints=[], providers=[])
wj("ledger-empty.json", empty_ledger)

ssh_cls_ledger = {
    **base_ledger,
    "soleur_endpoints": [],
    "providers": [
        {
            **base_ledger["providers"][1],
            "ssh_endpoints": [
                {"host": "ssh.example.test", "port": 22, "expected_kex_group": "classical"},
            ],
        }
    ],
}
wj("ledger-ssh-cls.json", ssh_cls_ledger)

# Clean fixture
clean_fix = {
    "tls://app.example.test:443": {"status": "ok", "observed_group": "X25519MLKEM768", "raw_group": "X25519MLKEM768"},
    "tls://staging.example.test:443": {"dns_state": "nxdomain"},
    "tls://pqc1.example.test:443": {"status": "ok", "observed_group": "X25519MLKEM768", "raw_group": "X25519MLKEM768"},
    "tls://pqc2.example.test:443": {"status": "ok", "observed_group": "X25519MLKEM768", "raw_group": "X25519MLKEM768"},
    "tls://cls.example.test:443": {"status": "ok", "observed_group": "classical", "raw_group": "X25519"},
    "ssh://ssh.example.test:22": {"ssh_packet_hex": build_ssh_kexinit_hex(["mlkem768x25519-sha256", "curve25519-sha256"]), "banner": "SSH-2.0-Test"},
    "tls://blocked.example.test:443": {"status": "ok", "observed_group": "X25519MLKEM768", "raw_group": "X25519MLKEM768"},
}
wj("fix-clean.json", clean_fix)

# TLS regression on 2nd endpoint of multi-endpoint provider (proves no early break)
reg_tls = dict(clean_fix)
reg_tls["tls://pqc2.example.test:443"] = {"status": "ok", "observed_group": "classical", "raw_group": "X25519"}
wj("fix-reg-tls.json", reg_tls)

# SSH regression mlkem -> sntrup
reg_ssh_sntrup = dict(clean_fix)
reg_ssh_sntrup["ssh://ssh.example.test:22"] = {"ssh_packet_hex": build_ssh_kexinit_hex(["sntrup761x25519-sha512@openssh.com", "curve25519-sha256"]), "banner": "SSH-2.0-Old"}
wj("fix-reg-ssh-sntrup.json", reg_ssh_sntrup)

# SSH regression mlkem -> classical
reg_ssh_cls = dict(clean_fix)
reg_ssh_cls["ssh://ssh.example.test:22"] = {"ssh_packet_hex": build_ssh_kexinit_hex(["curve25519-sha256"]), "banner": "SSH-2.0-Cls"}
wj("fix-reg-ssh-cls.json", reg_ssh_cls)

# TLS upgrade ratchet
upg_tls = dict(clean_fix)
upg_tls["tls://cls.example.test:443"] = {"status": "ok", "observed_group": "X25519MLKEM768", "raw_group": "X25519MLKEM768"}
wj("fix-upg-tls.json", upg_tls)

# SSH upgrade ratchet (classical -> mlkem)
upg_ssh = {
    "tls://cls.example.test:443": {"status": "ok", "observed_group": "classical", "raw_group": "X25519"},
    "ssh://ssh.example.test:22": {"ssh_packet_hex": build_ssh_kexinit_hex(["mlkem768x25519-sha256"]), "banner": "SSH-2.0-New"},
}
wj("fix-upg-ssh.json", upg_ssh)

# Mixed simultaneous regression + upgrade (regression wins exit 1, has_upgrade stays true)
mixed = dict(clean_fix)
mixed["tls://pqc1.example.test:443"] = {"status": "ok", "observed_group": "classical", "raw_group": "X25519"}
mixed["tls://cls.example.test:443"] = {"status": "ok", "observed_group": "X25519MLKEM768", "raw_group": "X25519MLKEM768"}
wj("fix-mixed.json", mixed)

# Blocked vendor downgrade + error -> informational only, exit 0
blocked_down = dict(clean_fix)
blocked_down["tls://blocked.example.test:443"] = {"status": "ok", "observed_group": "classical", "raw_group": "X25519"}
wj("fix-blocked-down.json", blocked_down)

blocked_err = dict(clean_fix)
blocked_err["tls://blocked.example.test:443"] = {"status": "error", "cause": "timeout", "error": "timed out"}
wj("fix-blocked-err.json", blocked_err)

# Timeout fail-closed
timeout_fix = dict(clean_fix)
timeout_fix["tls://pqc1.example.test:443"] = {"status": "error", "cause": "timeout", "error": "timed out"}
wj("fix-timeout.json", timeout_fix)

# OpenSSL parser fail-closed arms: missing group, TLS 1.2, cert verify fail, unknown group, CR/LF+:: scrubbing
ossl_missing_grp = dict(clean_fix)
ossl_missing_grp["tls://pqc1.example.test:443"] = {
    "openssl_rc": 0,
    "openssl_stdout": "Protocol: TLSv1.3\nVerify return code: 0 (ok)\n",
    "openssl_stderr": "",
}
wj("fix-ossl-nogroup.json", ossl_missing_grp)

ossl_tls12 = dict(clean_fix)
ossl_tls12["tls://pqc1.example.test:443"] = {
    "openssl_rc": 0,
    "openssl_stdout": "Protocol: TLSv1.2\nPeer Temp Key: X25519, 253 bits\nVerify return code: 0 (ok)\n",
    "openssl_stderr": "",
}
wj("fix-ossl-tls12.json", ossl_tls12)

ossl_cert_bad = dict(clean_fix)
ossl_cert_bad["tls://pqc1.example.test:443"] = {
    "openssl_rc": 1,
    "openssl_stdout": "",
    "openssl_stderr": "verify error:num=18:self-signed certificate\n::error::injected-cmd",
}
wj("fix-ossl-certbad.json", ossl_cert_bad)

# Hostile SSH packets + :: injection scrubbing
ssh_oversize = dict(clean_fix)
ssh_oversize["ssh://ssh.example.test:22"] = {
    "ssh_packet_hex": (struct.pack("!IB", 70000, 4) + b"\x00" * 16).hex(),
    "banner": "SSH-2.0-Evil\r\n::error::pwned",
}
wj("fix-ssh-oversize.json", ssh_oversize)

ssh_bad_pad = dict(clean_fix)
ssh_bad_pad["ssh://ssh.example.test:22"] = {
    "ssh_packet_hex": (struct.pack("!IB", 10, 9) + b"\x00" * 9).hex(),
    "banner": "SSH-2.0-BadPad",
}
wj("fix-ssh-badpad.json", ssh_bad_pad)

ssh_wrong_code = dict(clean_fix)
ssh_wrong_code["ssh://ssh.example.test:22"] = {
    "ssh_packet_hex": (struct.pack("!IB", 30, 4) + bytes([5]) + b"\x00" * 28).hex(),
    "banner": "SSH-2.0-WrongCode",
}
wj("fix-ssh-wrongcode.json", ssh_wrong_code)

ssh_trunc_kex = dict(clean_fix)
ssh_trunc_kex["ssh://ssh.example.test:22"] = {
    "ssh_packet_hex": (struct.pack("!IB", 26, 4) + bytes([20]) + b"\x11" * 16 + struct.pack("!I", 9999) + b"\x00" * 4).hex(),
    "banner": "SSH-2.0-Trunc",
}
wj("fix-ssh-trunc.json", ssh_trunc_kex)

# not-yet-deployed transitions: resolved (newly-live) and transient DNS error
nyd_live = dict(clean_fix)
nyd_live["tls://staging.example.test:443"] = {"dns_state": "resolved", "status": "ok", "observed_group": "X25519MLKEM768", "raw_group": "X25519MLKEM768"}
wj("fix-nyd-live.json", nyd_live)

nyd_dnserr = dict(clean_fix)
nyd_dnserr["tls://staging.example.test:443"] = {"dns_state": "dns_error", "dns_detail": "EAI_AGAIN"}
wj("fix-nyd-dnserr.json", nyd_dnserr)
PY

run_fix_case() {
  CASES=$((CASES + 1))
  local label="$1" ledger="$2" fixture="$3" want_rc="$4" want_verdict="$5" extra_py="${6:-True}"
  local out_json="$TMPDIR_TEST/out-${label//[^A-Za-z0-9]/_}.json"
  local rc=0 stdout=""
  stdout="$(bash "$SUT" --ledger "$ledger" --backend fixture --fixture-file "$fixture" --json-out "$out_json" --today 2026-12-09 2>&1)" || rc=$?
  if [[ "$rc" != "$want_rc" ]]; then
    fail "$label" "exit=$rc want=$want_rc stdout=$stdout"
    return
  fi
  if python3 - "$out_json" "$want_verdict" "$extra_py" "$stdout" <<'PY'
import json, sys
d = json.loads(open(sys.argv[1], encoding="utf-8").read())
want_v = sys.argv[2]
expr = sys.argv[3]
stdout = sys.argv[4]
assert d["verdict"] == want_v, f"verdict={d['verdict']} want={want_v}"
assert eval(expr, {"d": d, "stdout": stdout, "json": json}), f"predicate failed: {expr} on {d}"
PY
  then
    pass "$label"
  else
    fail "$label" "json/predicate assertion failed"
  fi
}

run_fix_case "P1 clean TLS+SSH+NYD+blocked" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-clean.json" 0 "clean" \
  "d['targets_probed'] == 7 and d['has_upgrade'] is False and d['regression_count'] == 0 and d['probe_error_count'] == 0"

run_fix_case "P2 TLS regression on 2nd endpoint (no early break)" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-reg-tls.json" 1 "regression" \
  "d['regression_count'] == 1 and d['has_upgrade'] is False"

run_fix_case "P3 SSH regression mlkem->sntrup" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-reg-ssh-sntrup.json" 1 "regression" \
  "d['regression_count'] == 1"

run_fix_case "P4 SSH regression mlkem->classical" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-reg-ssh-cls.json" 1 "regression" \
  "d['regression_count'] == 1"

run_fix_case "P5 TLS upgrade ratchet" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-upg-tls.json" 0 "upgrade" \
  "d['upgrade_count'] == 1 and d['has_upgrade'] is True"

run_fix_case "P6 SSH upgrade ratchet" "$TMPDIR_TEST/ledger-ssh-cls.json" "$TMPDIR_TEST/fix-upg-ssh.json" 0 "upgrade" \
  "d['upgrade_count'] == 1 and d['has_upgrade'] is True"

run_fix_case "P7 mixed simultaneous regression + upgrade" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-mixed.json" 1 "regression" \
  "d['regression_count'] == 1 and d['upgrade_count'] == 1 and d['has_upgrade'] is True"

run_fix_case "P8 blocked provider downgrade is informational (non-paging)" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-blocked-down.json" 0 "clean" \
  "d['regression_count'] == 0 and d['informational_count'] == 1"

run_fix_case "P9 blocked provider error is informational (non-paging)" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-blocked-err.json" 0 "clean" \
  "d['probe_error_count'] == 0 and d['informational_count'] == 1"

run_fix_case "P10 timeout fails closed (probe-error exit 2)" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-timeout.json" 2 "probe-error" \
  "d['probe_error_count'] == 1"

run_fix_case "P11 OpenSSL missing group line fails closed" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ossl-nogroup.json" 2 "probe-error" \
  "any(r['cause'] == 'unparseable_openssl_output' for r in d['results'])"

run_fix_case "P12 OpenSSL TLS 1.2 fails closed" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ossl-tls12.json" 2 "probe-error" \
  "any(r['cause'] == 'tls_version_downgrade' for r in d['results'])"

run_fix_case "P13 OpenSSL cert error fails closed and scrubs ::" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ossl-certbad.json" 2 "probe-error" \
  "any(r['cause'] == 'cert_verify_error' for r in d['results']) and '::error::' not in stdout and '::error::' not in json.dumps(d)"

run_fix_case "P14 hostile SSH oversize packet fails closed and scrubs banner ::" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ssh-oversize.json" 2 "probe-error" \
  "d['probe_error_count'] == 1 and '::error::' not in stdout and '::error::' not in json.dumps(d)"

run_fix_case "P15 hostile SSH invalid padding fails closed" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ssh-badpad.json" 2 "probe-error" \
  "d['probe_error_count'] == 1"

run_fix_case "P16 hostile SSH wrong msg_code fails closed" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ssh-wrongcode.json" 2 "probe-error" \
  "d['probe_error_count'] == 1"

run_fix_case "P17 hostile SSH truncated kex_algorithms fails closed" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ssh-trunc.json" 2 "probe-error" \
  "d['probe_error_count'] == 1"

run_fix_case "P18 not-yet-deployed resolved triggers newly_live upgrade" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-nyd-live.json" 0 "upgrade" \
  "d['newly_live_count'] == 1 and d['has_upgrade'] is True"

run_fix_case "P19 not-yet-deployed transient DNS error fails closed" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-nyd-dnserr.json" 2 "probe-error" \
  "d['probe_error_count'] == 1"

run_fix_case "P20 empty 0-target ledger anti-vacuity fails closed" "$TMPDIR_TEST/ledger-empty.json" "$TMPDIR_TEST/fix-clean.json" 2 "probe-error" \
  "d['targets_probed'] == 0 and d['reason'] == 'targets_probed_zero'"

# P21: Missing ML-KEM backend fails closed (exit 2, reason=no_pqc_tls_backend)
mkdir -p "$TMPDIR_TEST/fakebin"
cat > "$TMPDIR_TEST/fakebin/openssl" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$TMPDIR_TEST/fakebin/openssl"
ln -sf "$(command -v python3)" "$TMPDIR_TEST/fakebin/python3"
ln -sf "$(command -v bash)" "$TMPDIR_TEST/fakebin/bash"
ln -sf "$(command -v grep)" "$TMPDIR_TEST/fakebin/grep"
ln -sf "$(command -v mktemp)" "$TMPDIR_TEST/fakebin/mktemp"
ln -sf "$(command -v date)" "$TMPDIR_TEST/fakebin/date"
ln -sf "$(command -v dirname)" "$TMPDIR_TEST/fakebin/dirname"
ln -sf "$(command -v mkdir)" "$TMPDIR_TEST/fakebin/mkdir"
ln -sf "$(command -v rm)" "$TMPDIR_TEST/fakebin/rm"
ln -sf "$(command -v tr)" "$TMPDIR_TEST/fakebin/tr"
ln -sf "$(command -v cut)" "$TMPDIR_TEST/fakebin/cut"
noback_rc=0
CASES=$((CASES + 1))
PATH="$TMPDIR_TEST/fakebin" bash "$SUT" --ledger "$TMPDIR_TEST/ledger.json" --backend openssl --json-out "$TMPDIR_TEST/noback.json" >/dev/null 2>&1 || noback_rc=$?
if [[ "$noback_rc" == "2" ]] && python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["verdict"]=="probe-error" and d["reason"]=="no_pqc_tls_backend"' "$TMPDIR_TEST/noback.json"; then
  pass "P21 missing ML-KEM OpenSSL backend fails closed (exit 2, no_pqc_tls_backend)"
else
  fail "P21 missing ML-KEM OpenSSL backend fails closed" "rc=$noback_rc"
fi

# P22: --check-backend succeeds on host
cb_rc=0; cb_out=""
CASES=$((CASES + 1))
cb_out="$(bash "$SUT" --check-backend 2>&1)" || cb_rc=$?
if [[ "$cb_rc" == "0" ]] && grep -qE 'backend-ok: backend=(openssl|go)' <<<"$cb_out"; then
  pass "P22 --check-backend succeeds ($cb_out)"
else
  fail "P22 --check-backend succeeds" "rc=$cb_rc out=$cb_out"
fi

# P23: Mandatory CI=true Go >= 1.25 build + loopback tls_probe_test.go (and runs locally when go exists)
CASES=$((CASES + 1))
GO_TEST_BIN=""
if command -v go >/dev/null 2>&1; then
  GO_TEST_BIN="$(command -v go)"
else
  for _gc in /opt/hostedtoolcache/go/1.2[5-9].*/x64/bin/go /opt/hostedtoolcache/go/1.[3-9][0-9].*/x64/bin/go; do
    if [[ -x "$_gc" ]]; then GO_TEST_BIN="$_gc"; fi
  done
fi
if [[ -n "$GO_TEST_BIN" ]]; then
  go_rc=0; go_out=""
  go_out="$(GOWORK=off "$GO_TEST_BIN" test -v "$REPO_ROOT/scripts/lib/pqc_probe/tls_probe.go" "$REPO_ROOT/scripts/lib/pqc_probe/tls_probe_test.go" 2>&1)" || go_rc=$?
  if [[ "$go_rc" == "0" ]]; then
    pass "P23 Go >= 1.25 tls_probe.go build + loopback TLS 1.3 tests pass"
  else
    fail "P23 Go >= 1.25 tls_probe.go build + loopback TLS 1.3 tests pass" "rc=$go_rc out=$go_out"
  fi
elif [[ "${CI:-}" == "true" ]]; then
  fail "P23 Go >= 1.25 required on CI=true for tls_probe.go verification" "go >= 1.25 not found in PATH or hostedtoolcache"
else
  pass "P23 Go >= 1.25 absent on local dev host (CI=true enforces mandatory loopback build+test)"
fi

# --- Static & mutation checks on .github/workflows/scheduled-terraform-drift.yml job pqc-provider-probe ---
python3 - "$WORKFLOW" <<'PY' > "$TMPDIR_TEST/wf-results.tsv"
import re, sys, pathlib

wf_text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")

def extract_job_block(text: str, job_name: str) -> str:
    m = re.search(rf"^  {re.escape(job_name)}:\n(.*?)(?=^  (?:# |[a-z0-9-]+:\n)|\Z)", text, re.MULTILINE | re.DOTALL)
    return m.group(0) if m else ""

def check_pqc_job(text: str) -> list[str]:
    errs: list[str] = []
    pos_dep = text.find("\n  deploy-channel-absent-check:\n")
    pos_pqc = text.find("\n  pqc-provider-probe:\n")
    pos_r2 = text.find("\n  rung2-rehearsal-orphan-sweep:\n")
    if not (pos_dep != -1 and pos_pqc != -1 and pos_r2 != -1 and pos_dep < pos_pqc < pos_r2):
        errs.append("slot: pqc-provider-probe must sit strictly between deploy-channel-absent-check and rung2-rehearsal-orphan-sweep")
    block = extract_job_block(text, "pqc-provider-probe")
    if not block:
        return errs + ["missing pqc-provider-probe job"]
    if re.search(r"secrets\.", block):
        errs.append("zero-secret breach: found secrets.* in pqc-provider-probe")
    if re.search(r"^\s*environment\s*:", block, re.MULTILINE):
        errs.append("unprivileged breach: found environment: in pqc-provider-probe")
    if "notify-ops-email" in block or "sentry-heartbeat" in block:
        errs.append("zero-secret/$0-sentry breach: found notify-ops-email or sentry-heartbeat")
    if "api.hetzner.cloud" in block or "HCLOUD_TOKEN" in block:
        errs.append("R7 LISTERS collision: found api.hetzner.cloud or HCLOUD_TOKEN in pqc-provider-probe")
    m_jt = re.search(r"^    timeout-minutes:\s*(\d+)\s*$", block, re.MULTILINE)
    step_ts = [int(x) for x in re.findall(r"^        timeout-minutes:\s*(\d+)\s*$", block, re.MULTILINE)]
    if not m_jt or not step_ts or int(m_jt.group(1)) <= sum(step_ts):
        errs.append(f"timeout budget: job={m_jt.group(1) if m_jt else None} must be > sum(steps)={sum(step_ts)}")
    idx_win = block.find("id: pqc_window")
    idx_co = block.find("id: pqc_checkout")
    if idx_win == -1 or idx_co == -1 or idx_win > idx_co:
        errs.append("order: pqc_window must precede pqc_checkout")
    m_clear = re.search(r"id: pqc_clear\n(.*?)(?=\n      - name:|\Z)", block, re.DOTALL)
    if not m_clear:
        errs.append("missing pqc_clear step")
    else:
        cb = m_clear.group(1)
        if "steps.pqc_probe.outcome == 'success'" not in cb:
            errs.append("pqc_clear must require steps.pqc_probe.outcome == 'success'")
        if "skipped-window" in cb or "verdict == ''" in cb:
            errs.append("pqc_clear must never run on skipped-window or empty verdict")
        if "verdict == 'clean'" not in cb or "verdict == 'upgrade'" not in cb:
            errs.append("pqc_clear must gate explicitly on clean or upgrade")
    # Every gh issue step must carry always()
    for step_id in ("pqc_file_regression", "pqc_file_upgrade", "pqc_clear"):
        ms = re.search(rf"id: {step_id}\n(.*?)(?=\n      - name:|\Z)", block, re.DOTALL)
        if not ms or "always()" not in ms.group(1):
            errs.append(f"{step_id} missing always()")
    return errs

rows = []
base_errs = check_pqc_job(wf_text)
rows.append(("PASS" if not base_errs else "FAIL", "W1 real scheduled-terraform-drift.yml pqc-provider-probe invariants", "; ".join(base_errs)))

mutants = [
    ("W2-mut inject secrets.*", lambda s: s.replace("id: pqc_probe\n", "id: pqc_probe\n        env:\n          X: ${{ secrets.FOO }}\n", 1)),
    ("W3-mut inject api.hetzner.cloud comment", lambda s: s.replace("id: pqc_window\n", "id: pqc_window\n        # api.hetzner.cloud\n", 1)),
    ("W4-mut inject environment: infra-privileged", lambda s: s.replace("  pqc-provider-probe:\n", "  pqc-provider-probe:\n    environment: infra-privileged\n", 1)),
    ("W5-mut shrink job timeout-minutes below step sum", lambda s: s.replace("    timeout-minutes: 25\n    if: github.ref == 'refs/heads/main'\n    permissions:", "    timeout-minutes: 15\n    if: github.ref == 'refs/heads/main'\n    permissions:", 1)),
    ("W6-mut drop outcome==success from pqc_clear", lambda s: s.replace("&& steps.pqc_probe.outcome == 'success'\n          && (steps.pqc_probe.outputs.verdict == 'clean'", "&& (steps.pqc_probe.outputs.verdict == 'clean'", 1)),
    ("W7-mut swap pqc_checkout before pqc_window", lambda s: s.replace("id: pqc_window", "id: TMP_W", 1).replace("id: pqc_checkout", "id: pqc_window", 1).replace("id: TMP_W", "id: pqc_checkout", 1)),
    ("W8-mut drop always() from pqc_file_upgrade", lambda s: s.replace("id: pqc_file_upgrade\n        timeout-minutes: 2\n        if: >-\n          always()", "id: pqc_file_upgrade\n        timeout-minutes: 2\n        if: >-\n          success()", 1)),
]
for name, fn in mutants:
    m_txt = fn(wf_text)
    if m_txt == wf_text:
        rows.append(("FAIL", name, "mutation did not land"))
        continue
    m_errs = check_pqc_job(m_txt)
    if m_errs:
        rows.append(("PASS", name, ""))
    else:
        rows.append(("FAIL", name, "mutant escaped static check"))

for st, lbl, det in rows:
    print(f"{st}\t{lbl}\t{det}")
PY

while IFS=$'\t' read -r wf_st wf_lbl wf_det; do
  CASES=$((CASES + 1))
  if [[ "$wf_st" == "PASS" ]]; then
    pass "$wf_lbl"
  else
    fail "$wf_lbl" "$wf_det"
  fi
done < "$TMPDIR_TEST/wf-results.tsv"

printf '\nPASS=%d FAIL=%d CASES=%d\n' "$PASS" "$FAIL" "$CASES"
MIN_CASES=31
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: only %d assertions ran (expected >= %d)\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((PASS + FAIL)) -ne "$CASES" ]]; then
  printf '[FATAL] accounting mismatch PASS(%d)+FAIL(%d) != CASES(%d)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
