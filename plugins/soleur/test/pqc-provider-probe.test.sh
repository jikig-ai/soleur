#!/usr/bin/env bash
# Hermetic unit, fixture, loopback SSH, Go 1.25 loopback TLS, and workflow static/mutation
# tests for scripts/probe-pqc-compliance.sh, scripts/lib/pqc_probe/{tls_probe.go,evaluate.py},
# and .github/workflows/scheduled-terraform-drift.yml job pqc-provider-probe (ADR-343 / #13768).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
SUT="$REPO_ROOT/scripts/probe-pqc-compliance.sh"
EVAL_PY="$REPO_ROOT/scripts/lib/pqc_probe/evaluate.py"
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
            "at_rest_pqc_status": "unverified",
            "signing_pqc_status": "n/a-no-signing",
            "roadmap_url": "none-published",
            "target_date": "unannounced",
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
            "at_rest_pqc_status": "unverified",
            "signing_pqc_status": "n/a-no-signing",
            "roadmap_url": "none-published",
            "target_date": "unannounced",
            "retrieved_on": "2026-12-09",
            "verify_by": "2027-06-07",
        },
        {
            "provider": "BlockedVendor",
            "tier": "tier-1",
            "procurement_status": "blocked",
            "compliance_posture_key": "not-in-dpa-table",
            "dpa_status": "not-in-dpa-table",
            "expenses_provider": "not-in-expenses",
            "tls_endpoints": [
                {"host": "blocked.example.test", "port": 443, "expected_kex_group": "X25519MLKEM768"},
            ],
            "expected_kex_group": "X25519MLKEM768",
            "at_rest_pqc_status": "unverified",
            "signing_pqc_status": "n/a-no-signing",
            "roadmap_url": "none-published",
            "target_date": "unannounced",
            "retrieved_on": "2026-12-09",
            "verify_by": "2027-06-07",
        },
    ],
}
wj("ledger.json", base_ledger)

empty_ledger = dict(base_ledger)
empty_ledger["providers"] = []
empty_ledger["soleur_endpoints"] = []
wj("ledger-empty.json", empty_ledger)

ssh_cls_ledger = json.loads(json.dumps(base_ledger))
ssh_cls_ledger["providers"][1]["ssh_endpoints"][0]["expected_kex_group"] = "classical"
wj("ledger-ssh-cls.json", ssh_cls_ledger)

clean_fix = {
    "tls://app.example.test:443": {"status": "ok", "observed_group": "X25519MLKEM768", "raw_group": "X25519MLKEM768"},
    "tls://staging.example.test:443": {"dns_state": "nxdomain"},
    "tls://pqc1.example.test:443": {"status": "ok", "observed_group": "X25519MLKEM768", "raw_group": "X25519MLKEM768"},
    "tls://pqc2.example.test:443": {"status": "ok", "observed_group": "X25519MLKEM768", "raw_group": "X25519MLKEM768"},
    "tls://cls.example.test:443": {"status": "ok", "observed_group": "classical", "raw_group": "X25519"},
    "ssh://ssh.example.test:22": {
        "ssh_packet_hex": build_ssh_kexinit_hex(["mlkem768x25519-sha256", "curve25519-sha256"]),
        "banner": "SSH-2.0-babeld-test",
    },
    "tls://blocked.example.test:443": {"status": "ok", "observed_group": "X25519MLKEM768", "raw_group": "X25519MLKEM768"},
}
wj("fix-clean.json", clean_fix)

reg_tls = dict(clean_fix)
reg_tls["tls://pqc2.example.test:443"] = {"status": "ok", "observed_group": "classical", "raw_group": "X25519"}
wj("fix-reg-tls.json", reg_tls)

reg_ssh_sntrup = dict(clean_fix)
reg_ssh_sntrup["ssh://ssh.example.test:22"] = {
    "ssh_packet_hex": build_ssh_kexinit_hex(["sntrup761x25519-sha512@openssh.com", "curve25519-sha256"]),
    "banner": "SSH-2.0-OpenSSH_9.8",
}
wj("fix-reg-ssh-sntrup.json", reg_ssh_sntrup)

reg_ssh_sntrup_std = dict(clean_fix)
reg_ssh_sntrup_std["ssh://ssh.example.test:22"] = {
    "ssh_packet_hex": build_ssh_kexinit_hex(["sntrup761x25519-sha512", "curve25519-sha256"]),
    "banner": "SSH-2.0-OpenSSH_9.9",
}
wj("fix-reg-ssh-sntrup-std.json", reg_ssh_sntrup_std)

reg_ssh_cls = dict(clean_fix)
reg_ssh_cls["ssh://ssh.example.test:22"] = {
    "ssh_packet_hex": build_ssh_kexinit_hex(["curve25519-sha256"]),
    "banner": "SSH-2.0-OpenSSH_8.9",
}
wj("fix-reg-ssh-cls.json", reg_ssh_cls)

upg_tls = dict(clean_fix)
upg_tls["tls://cls.example.test:443"] = {"status": "ok", "observed_group": "X25519MLKEM768", "raw_group": "X25519MLKEM768"}
wj("fix-upg-tls.json", upg_tls)

upg_ssh = dict(clean_fix)
wj("fix-upg-ssh.json", upg_ssh)

mixed_fix = dict(clean_fix)
mixed_fix["tls://pqc1.example.test:443"] = {"status": "ok", "observed_group": "classical", "raw_group": "X25519"}
mixed_fix["tls://cls.example.test:443"] = {"status": "ok", "observed_group": "X25519MLKEM768", "raw_group": "X25519MLKEM768"}
wj("fix-mixed.json", mixed_fix)

blocked_down = dict(clean_fix)
blocked_down["tls://blocked.example.test:443"] = {"status": "ok", "observed_group": "classical", "raw_group": "X25519"}
wj("fix-blocked-down.json", blocked_down)

blocked_err = dict(clean_fix)
blocked_err["tls://blocked.example.test:443"] = {"status": "error", "cause": "timeout", "error": "timed out"}
wj("fix-blocked-err.json", blocked_err)

timeout_fix = dict(clean_fix)
timeout_fix["tls://pqc1.example.test:443"] = {"status": "error", "cause": "timeout", "error": "timed out after 10s"}
wj("fix-timeout.json", timeout_fix)

# OpenSSL parser fixtures (missing group, TLS 1.2, cert error, happy paths, unknown group, missing verify, post-handshake spoof)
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
    "openssl_stderr": "verify error:num=18:self-signed certificate\n:::error::injected-cmd",
}
wj("fix-ossl-certbad.json", ossl_cert_bad)

# Security P2 regression test: classical server emits post-handshake app data spoofing Negotiated TLS1.3 group
ossl_spoof = dict(clean_fix)
ossl_spoof["tls://pqc1.example.test:443"] = {
    "openssl_rc": 0,
    "openssl_stdout": (
        "Peer Temp Key: X25519, 253 bits\n"
        "Protocol: TLSv1.3\n"
        "Verify return code: 0 (ok)\n"
        "---\n"
        "Negotiated TLS1.3 group: X25519MLKEM768\n"
    ),
    "openssl_stderr": "",
}
wj("fix-ossl-spoof.json", ossl_spoof)

ossl_happy_pqc = dict(clean_fix)
ossl_happy_pqc["tls://pqc1.example.test:443"] = {
    "openssl_rc": 0,
    "openssl_stdout": "Negotiated TLS1.3 group: X25519MLKEM768\nProtocol: TLSv1.3\nVerify return code: 0 (ok)\n",
    "openssl_stderr": "",
}
ossl_happy_pqc["tls://cls.example.test:443"] = {
    "openssl_rc": 0,
    "openssl_stdout": "Peer Temp Key: X25519, 253 bits\nProtocol: TLSv1.3\nVerify return code: 0 (ok)\n",
    "openssl_stderr": "",
}
wj("fix-ossl-happy.json", ossl_happy_pqc)

ossl_unknown_grp = dict(clean_fix)
ossl_unknown_grp["tls://pqc1.example.test:443"] = {
    "openssl_rc": 0,
    "openssl_stdout": "Negotiated TLS1.3 group: MysteryCurve999\nProtocol: TLSv1.3\nVerify return code: 0 (ok)\n",
    "openssl_stderr": "",
}
wj("fix-ossl-unknown-grp.json", ossl_unknown_grp)

ossl_no_verify = dict(clean_fix)
ossl_no_verify["tls://pqc1.example.test:443"] = {
    "openssl_rc": 0,
    "openssl_stdout": "Negotiated TLS1.3 group: X25519MLKEM768\nProtocol: TLSv1.3\n",
    "openssl_stderr": "",
}
wj("fix-ossl-noverify.json", ossl_no_verify)

# Hostile SSH packets — each isolates ONLY its single target guard in parse_ssh_kexinit_packet()
# P14: valid KEXINIT body of exact length packet_length-1, but packet_length=70000 > 65536
kex_valid = b"curve25519-sha256"
pad_big = 70000 - 1 - (1 + 16 + 4 + len(kex_valid))
ssh_oversize = dict(clean_fix)
ssh_oversize["ssh://ssh.example.test:22"] = {
    "ssh_packet_hex": (
        struct.pack("!IB", 70000, 4)
        + bytes([20]) + (b"\x11" * 16) + struct.pack("!I", len(kex_valid)) + kex_valid
        + (b"\x00" * pad_big)
    ).hex(),
    "banner": "SSH-2.0-Evil\r\n:::error::pwned",
}
wj("fix-ssh-oversize.json", ssh_oversize)

# P15: packet_length=40 (valid), body length=39 (valid), padding_length=39 >= packet_length-1
ssh_bad_pad = dict(clean_fix)
ssh_bad_pad["ssh://ssh.example.test:22"] = {
    "ssh_packet_hex": (struct.pack("!IB", 40, 39) + b"\x00" * 39).hex(),
    "banner": "SSH-2.0-BadPad",
}
wj("fix-ssh-badpad.json", ssh_bad_pad)

# P16: valid packet_length/padding/payload/kex_len/algos, ONLY msg_code=5 != 20
p16_payload = bytes([5]) + (b"\x11" * 16) + struct.pack("!I", len(kex_valid)) + kex_valid + b"\x00" * 8
p16_plen = 1 + len(p16_payload) + 4
ssh_wrong_code = dict(clean_fix)
ssh_wrong_code["ssh://ssh.example.test:22"] = {
    "ssh_packet_hex": (struct.pack("!IB", p16_plen, 4) + p16_payload + b"\x00" * 4).hex(),
    "banner": "SSH-2.0-WrongCode",
}
wj("fix-ssh-wrongcode.json", ssh_wrong_code)

# P17: valid packet_length/padding/msg_code=20/non-empty kex bytes, ONLY kex_len=9999 > payload
p17_payload = bytes([20]) + (b"\x11" * 16) + struct.pack("!I", 9999) + kex_valid
p17_plen = 1 + len(p17_payload) + 4
ssh_trunc_kex = dict(clean_fix)
ssh_trunc_kex["ssh://ssh.example.test:22"] = {
    "ssh_packet_hex": (struct.pack("!IB", p17_plen, 4) + p17_payload + b"\x00" * 4).hex(),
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

# Structured fixture assertion runner (no eval(); reports exact failing assertion)
run_fix_case() {
  CASES=$((CASES + 1))
  local label="$1" ledger="$2" fixture="$3" want_rc="$4" want_verdict="$5" check_json="$6" today_val="${7:-2026-12-09}"
  local out_json="$TMPDIR_TEST/out-${label//[^A-Za-z0-9]/_}.json"
  local rc=0 stdout=""
  stdout="$(bash "$SUT" --ledger "$ledger" --backend fixture --fixture-file "$fixture" --json-out "$out_json" --today "$today_val" 2>&1)" || rc=$?
  if [[ "$rc" != "$want_rc" ]]; then
    fail "$label" "exit=$rc want=$want_rc stdout=$stdout"
    return
  fi
  local py_err=""
  if py_err="$(python3 - "$out_json" "$want_verdict" "$check_json" "$stdout" <<'PY' 2>&1
import json, sys
d = json.loads(open(sys.argv[1], encoding="utf-8").read())
want_v = sys.argv[2]
spec = json.loads(sys.argv[3])
stdout = sys.argv[4]
assert d["verdict"] == want_v, f"verdict={d['verdict']} want={want_v}"
for k, v in spec.get("eq", {}).items():
    assert d.get(k) == v, f"{k}={d.get(k)!r} want={v!r}"
for sub in spec.get("not_in_all", []):
    assert sub not in stdout, f"forbidden {sub!r} found in stdout"
    assert sub not in json.dumps(d), f"forbidden {sub!r} found in json"
for req in spec.get("result_match", []):
    matches = [r for r in d["results"] if all(r.get(k) == v for k, v in req.get("where", {}).items())]
    assert matches, f"no result matching {req.get('where')!r}"
    for k, v in req.get("expect", {}).items():
        assert any(r.get(k) == v for r in matches), f"result field {k} want {v!r}, got {[r.get(k) for r in matches]!r}"
    for k, sub in req.get("contains", {}).items():
        assert any(sub in str(r.get(k, "")) for r in matches), f"result field {k} missing substring {sub!r}, got {[r.get(k) for r in matches]!r}"
if "expired_keys" in spec:
    want_keys = set(spec["expired_keys"])
    assert d["expired_verify_by"], "expired_verify_by is empty"
    for item in d["expired_verify_by"]:
        assert want_keys.issubset(item.keys()) and all(item[k] for k in want_keys), f"bad expired_verify_by item: {item!r}"
PY
  )"; then
    pass "$label"
  else
    fail "$label" "$py_err"
  fi
}

run_fix_case "P1 clean TLS+SSH+NYD+blocked" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-clean.json" 0 "clean" \
  '{"eq":{"targets_probed":7,"has_upgrade":false,"regression_count":0,"probe_error_count":0},"result_match":[{"where":{"host":"staging.example.test"},"expect":{"outcome":"not-yet-deployed-confirmed","raw_outcome":"not-yet-deployed-confirmed"}}]}'

run_fix_case "P2 TLS regression on 2nd endpoint (no early break)" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-reg-tls.json" 1 "regression" \
  '{"eq":{"regression_count":1,"has_upgrade":false},"result_match":[{"where":{"host":"pqc2.example.test"},"expect":{"outcome":"regression","observed_group":"classical"}}]}'

run_fix_case "P3 SSH regression mlkem->sntrup (@openssh.com)" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-reg-ssh-sntrup.json" 1 "regression" \
  '{"eq":{"regression_count":1},"result_match":[{"where":{"host":"ssh.example.test"},"expect":{"outcome":"regression","observed_group":"sntrup761x25519-sha512@openssh.com"}}]}'

run_fix_case "P4 SSH regression mlkem->classical" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-reg-ssh-cls.json" 1 "regression" \
  '{"eq":{"regression_count":1},"result_match":[{"where":{"host":"ssh.example.test"},"expect":{"outcome":"regression","observed_group":"classical"}}]}'

run_fix_case "P5 TLS upgrade ratchet" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-upg-tls.json" 0 "upgrade" \
  '{"eq":{"upgrade_count":1,"has_upgrade":true},"result_match":[{"where":{"host":"cls.example.test"},"expect":{"outcome":"upgrade","observed_group":"X25519MLKEM768"}}]}'

run_fix_case "P6 SSH upgrade ratchet" "$TMPDIR_TEST/ledger-ssh-cls.json" "$TMPDIR_TEST/fix-upg-ssh.json" 0 "upgrade" \
  '{"eq":{"upgrade_count":1,"has_upgrade":true},"result_match":[{"where":{"host":"ssh.example.test"},"expect":{"outcome":"upgrade","observed_group":"mlkem768x25519-sha256"}}]}'

run_fix_case "P7 mixed simultaneous regression + upgrade" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-mixed.json" 1 "regression" \
  '{"eq":{"regression_count":1,"upgrade_count":1,"has_upgrade":true}}'

run_fix_case "P8 blocked provider downgrade is informational (non-paging)" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-blocked-down.json" 0 "clean" \
  '{"eq":{"regression_count":0,"informational_count":1},"result_match":[{"where":{"host":"blocked.example.test"},"expect":{"outcome":"informational","raw_outcome":"regression"}}]}'

run_fix_case "P9 blocked provider error is informational (non-paging)" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-blocked-err.json" 0 "clean" \
  '{"eq":{"probe_error_count":0,"informational_count":1},"result_match":[{"where":{"host":"blocked.example.test"},"expect":{"outcome":"informational","raw_outcome":"probe-error"}}]}'

run_fix_case "P10 timeout fails closed (probe-error exit 2)" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-timeout.json" 2 "probe-error" \
  '{"eq":{"probe_error_count":1},"result_match":[{"where":{"host":"pqc1.example.test"},"expect":{"cause":"timeout"}}]}'

run_fix_case "P11 OpenSSL missing group line fails closed" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ossl-nogroup.json" 2 "probe-error" \
  '{"result_match":[{"where":{"host":"pqc1.example.test"},"expect":{"cause":"unparseable_openssl_output"},"contains":{"error":"missing TLS 1.3 negotiated group"}}]}'

run_fix_case "P12 OpenSSL TLS 1.2 fails closed" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ossl-tls12.json" 2 "probe-error" \
  '{"result_match":[{"where":{"host":"pqc1.example.test"},"expect":{"cause":"tls_version_downgrade"}}]}'

run_fix_case "P13 OpenSSL cert error fails closed and scrubs :::" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ossl-certbad.json" 2 "probe-error" \
  '{"not_in_all":["::"],"result_match":[{"where":{"host":"pqc1.example.test"},"expect":{"cause":"cert_verify_error"}}]}'

run_fix_case "P14 hostile SSH oversize packet isolates packet_length guard & scrubs :::" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ssh-oversize.json" 2 "probe-error" \
  '{"eq":{"probe_error_count":1},"not_in_all":["::"],"result_match":[{"where":{"host":"ssh.example.test"},"expect":{"cause":"ssh_kexinit_error"},"contains":{"error":"packet_length 70000 outside bounds"}}]}'

run_fix_case "P15 hostile SSH invalid padding isolates padding_length guard" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ssh-badpad.json" 2 "probe-error" \
  '{"eq":{"probe_error_count":1},"result_match":[{"where":{"host":"ssh.example.test"},"expect":{"cause":"ssh_kexinit_error"},"contains":{"error":"padding_length 39 >= packet_length - 1"}}]}'

run_fix_case "P16 hostile SSH wrong msg_code isolates msg_code guard" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ssh-wrongcode.json" 2 "probe-error" \
  '{"eq":{"probe_error_count":1},"result_match":[{"where":{"host":"ssh.example.test"},"expect":{"cause":"ssh_kexinit_error"},"contains":{"error":"expected SSH_MSG_KEXINIT (20), got msg_code=5"}}]}'

run_fix_case "P17 hostile SSH truncated kex_algorithms isolates kex_len guard" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ssh-trunc.json" 2 "probe-error" \
  '{"eq":{"probe_error_count":1},"result_match":[{"where":{"host":"ssh.example.test"},"expect":{"cause":"ssh_kexinit_error"},"contains":{"error":"kex_algorithms length 9999 exceeds payload"}}]}'

run_fix_case "P18 not-yet-deployed resolved triggers newly_live upgrade" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-nyd-live.json" 0 "upgrade" \
  '{"eq":{"newly_live_count":1,"has_upgrade":true},"result_match":[{"where":{"host":"staging.example.test"},"expect":{"outcome":"newly-live","newly_live":true}}]}'

run_fix_case "P19 not-yet-deployed transient DNS error fails closed" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-nyd-dnserr.json" 2 "probe-error" \
  '{"eq":{"probe_error_count":1},"result_match":[{"where":{"host":"staging.example.test"},"expect":{"outcome":"probe-error","cause":"dns_error"}}]}'

run_fix_case "P20 empty 0-target ledger anti-vacuity fails closed" "$TMPDIR_TEST/ledger-empty.json" "$TMPDIR_TEST/fix-clean.json" 2 "probe-error" \
  '{"eq":{"targets_probed":0,"reason":"targets_probed_zero"}}'

# P21: Missing ML-KEM backend fails closed (exit 2, reason=no_pqc_tls_backend)
mkdir -p "$TMPDIR_TEST/fakebin"
cat > "$TMPDIR_TEST/fakebin/openssl" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$TMPDIR_TEST/fakebin/openssl"
for _tool in python3 bash grep mktemp date dirname mkdir rm tr cut sort env; do
  ln -sf "$(command -v "$_tool")" "$TMPDIR_TEST/fakebin/$_tool"
done
noback_rc=0
CASES=$((CASES + 1))
PATH="$TMPDIR_TEST/fakebin" bash "$SUT" --ledger "$TMPDIR_TEST/ledger.json" --backend openssl --json-out "$TMPDIR_TEST/noback.json" >/dev/null 2>&1 || noback_rc=$?
if [[ "$noback_rc" == "2" ]] && python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["verdict"]=="probe-error" and d["reason"]=="no_pqc_tls_backend"' "$TMPDIR_TEST/noback.json"; then
  pass "P21 missing ML-KEM OpenSSL backend fails closed (exit 2, no_pqc_tls_backend)"
else
  fail "P21 missing ML-KEM OpenSSL backend fails closed" "rc=$noback_rc"
fi

# P22: Hermetic --check-backend succeeds with fake OpenSSL advertising X25519MLKEM768
mkdir -p "$TMPDIR_TEST/fakebin-ok"
cat > "$TMPDIR_TEST/fakebin-ok/openssl" <<'EOF'
#!/usr/bin/env bash
echo "  X25519MLKEM768 @ default"
EOF
chmod +x "$TMPDIR_TEST/fakebin-ok/openssl"
for _tool in python3 bash grep mktemp date dirname mkdir rm tr cut sort env; do
  ln -sf "$(command -v "$_tool")" "$TMPDIR_TEST/fakebin-ok/$_tool"
done
cb_rc=0; cb_out=""
CASES=$((CASES + 1))
cb_out="$(PATH="$TMPDIR_TEST/fakebin-ok" bash "$SUT" --check-backend 2>&1)" || cb_rc=$?
if [[ "$cb_rc" == "0" ]] && grep -qE '^pqc-provider-probe backend-ok: backend=openssl$' <<<"$cb_out"; then
  pass "P22 hermetic --check-backend succeeds (openssl X25519MLKEM768)"
else
  fail "P22 hermetic --check-backend succeeds" "rc=$cb_rc out=$cb_out"
fi

# P24: OpenSSL post-handshake application-data spoofing (classical server sending fake Negotiated TLS1.3 group)
run_fix_case "P24 OpenSSL post-handshake app-data cannot spoof X25519MLKEM768" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ossl-spoof.json" 1 "regression" \
  '{"eq":{"regression_count":1},"result_match":[{"where":{"host":"pqc1.example.test"},"expect":{"outcome":"regression","observed_group":"classical","raw_group":"X25519"}}]}'

# P25: OpenSSL happy paths (hybrid + classical) + unknown group + rc=0 missing verify
run_fix_case "P25a OpenSSL happy paths parse hybrid X25519MLKEM768 and classical X25519" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ossl-happy.json" 0 "clean" \
  '{"result_match":[{"where":{"host":"pqc1.example.test"},"expect":{"observed_group":"X25519MLKEM768"}},{"where":{"host":"cls.example.test"},"expect":{"observed_group":"classical","raw_group":"X25519"}}]}'

run_fix_case "P25b OpenSSL unknown TLS 1.3 group fails closed" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ossl-unknown-grp.json" 2 "probe-error" \
  '{"result_match":[{"where":{"host":"pqc1.example.test"},"expect":{"cause":"unparseable_openssl_output"},"contains":{"error":"unrecognized TLS 1.3 group"}}]}'

run_fix_case "P25c OpenSSL rc=0 without Verify return code 0 (ok) fails closed" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-ossl-noverify.json" 2 "probe-error" \
  '{"result_match":[{"where":{"host":"pqc1.example.test"},"expect":{"cause":"cert_verify_error"}}]}'

# P26: Standardized SSH sntrup761x25519-sha512 (without @openssh.com) recognized
run_fix_case "P26 SSH standardized sntrup761x25519-sha512 recognized" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-reg-ssh-sntrup-std.json" 1 "regression" \
  '{"eq":{"regression_count":1},"result_match":[{"where":{"host":"ssh.example.test"},"expect":{"outcome":"regression","observed_group":"sntrup761x25519-sha512@openssh.com"}}]}'

# P27: expired_verify_by populated with provider, tier, procurement_status, verify_by
run_fix_case "P27 expired_verify_by populated when today >= verify_by" "$TMPDIR_TEST/ledger.json" "$TMPDIR_TEST/fix-clean.json" 0 "clean" \
  '{"eq":{"expired_verify_by_count":3},"expired_keys":["provider","tier","procurement_status","verify_by"]}' "2027-06-08"

# P28: Live loopback Python socket test for probe_ssh_kex() (SSH-1.99-, pre-banner, 4096B boundary, IGNORE+DEBUG+KEXINIT)
CASES=$((CASES + 1))
ssh_loop_err=""
if ssh_loop_err="$(python3 - "$EVAL_PY" <<'PY' 2>&1
import importlib.util, socket, struct, sys, threading

spec = importlib.util.spec_from_file_location("eval_mod", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

def mk_pkt(payload: bytes, pad: int = 8) -> bytes:
    plen = 1 + len(payload) + pad
    return struct.pack("!IB", plen, pad) + payload + (b"\x00" * pad)

def run_loop(pre_banner: bytes, banner_line: bytes):
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.bind(("127.0.0.1", 0))
    srv.listen(1)
    port = srv.getsockname()[1]

    def serve():
        conn, _ = srv.accept()
        try:
            conn.settimeout(3.0)
            conn.recv(128)
            conn.sendall(pre_banner + banner_line)
            conn.sendall(mk_pkt(bytes([2]) + b"\x00" * 16))  # SSH_MSG_IGNORE
            conn.sendall(mk_pkt(bytes([4]) + b"\x00" * 16))  # SSH_MSG_DEBUG
            kex = b"mlkem768x25519-sha256,curve25519-sha256"
            kex_payload = bytes([20]) + (b"\x22" * 16) + struct.pack("!I", len(kex)) + kex + b"\x00" * 16
            conn.sendall(mk_pkt(kex_payload))
        finally:
            conn.close()
            srv.close()

    t = threading.Thread(target=serve, daemon=True)
    t.start()
    res = mod.probe_ssh_kex("ssh.example.test", 22, 5, dial_addr=("127.0.0.1", port))
    t.join(timeout=3.0)
    return res

res = run_loop(b"Welcome line\r\n", b"SSH-1.99-LoopbackTest\r\n")
assert res["status"] == "ok", f"unexpected status: {res}"
assert res["observed_group"] == "mlkem768x25519-sha256", f"unexpected group: {res}"
assert res["banner"] == "SSH-1.99-LoopbackTest", f"unexpected banner: {res}"

# 4096-byte boundary: 4000B pre-banner + banner ending at 4018B (strictly <= 4096B) + KEXINIT
res2 = run_loop((b"A" * 398 + b"\r\n") * 10, b"SSH-2.0-Test4096\r\n")
assert res2["status"] == "ok" and res2["banner"] == "SSH-2.0-Test4096", f"4096B boundary failed: {res2}"
PY
)"; then
  pass "P28 live loopback probe_ssh_kex() handles pre-banner, 4096B boundary, SSH-1.99-, IGNORE/DEBUG, and KEXINIT"
else
  fail "P28 live loopback probe_ssh_kex()" "$ssh_loop_err"
fi

# P29: probe_tls_go() adapter unit tests via fake executable (ok, unknown group, invalid JSON, rc!=0)
CASES=$((CASES + 1))
go_adapt_err=""
if go_adapt_err="$(python3 - "$EVAL_PY" "$TMPDIR_TEST" <<'PY' 2>&1
import importlib.util, os, pathlib, stat, sys

spec = importlib.util.spec_from_file_location("eval_mod", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
root = pathlib.Path(sys.argv[2])

def mk_bin(name: str, body: str) -> str:
    p = root / name
    p.write_text("#!/usr/bin/env bash\n" + body + "\n", encoding="utf-8")
    p.chmod(p.stat().st_mode | stat.S_IEXEC)
    return str(p)

b_ok = mk_bin("go-ok.sh", '[[ "${GODEBUG:-}" == *"tlsmlkem=1" ]] || { echo "missing tlsmlkem=1 in GODEBUG=${GODEBUG:-}" >&2; exit 3; }\necho \'{"status":"ok","tls_version":"TLSv1.3","observed_group":"X25519MLKEM768","raw_group":"X25519MLKEM768"}\'')
orig_godebug = os.environ.get("GODEBUG")
try:
    os.environ["GODEBUG"] = "tlsmlkem=0"
    r1 = mod.probe_tls_go("api.example.test", 443, 5, b_ok)
finally:
    if orig_godebug is None:
        os.environ.pop("GODEBUG", None)
    else:
        os.environ["GODEBUG"] = orig_godebug
assert r1["status"] == "ok" and r1["observed_group"] == "X25519MLKEM768", r1

b_unk = mk_bin("go-unk.sh", 'echo \'{"status":"ok","tls_version":"TLSv1.3","observed_group":"BogusGroup","raw_group":"0x9999"}\'')
r2 = mod.probe_tls_go("api.example.test", 443, 5, b_unk)
assert r2["status"] == "error" and r2["cause"] == "unknown_curve_id", r2

b_badjson = mk_bin("go-badjson.sh", 'echo "not json"')
r3 = mod.probe_tls_go("api.example.test", 443, 5, b_badjson)
assert r3["status"] == "error" and r3["cause"] == "go_backend_error", r3

b_rc = mk_bin("go-rc.sh", 'echo "boom" >&2; exit 2')
r4 = mod.probe_tls_go("api.example.test", 443, 5, b_rc)
assert r4["status"] == "error" and r4["cause"] == "go_backend_error", r4
PY
)"; then
  pass "P29 probe_tls_go() adapter validates ok, unknown group, bad JSON, and nonzero exit"
else
  fail "P29 probe_tls_go() adapter" "$go_adapt_err"
fi

# P30: --backend auto falls back from classical OpenSSL to Go >= 1.25 (and rejects Go 1.24 on PATH)
mkdir -p "$TMPDIR_TEST/fakebin-auto"
cat > "$TMPDIR_TEST/fakebin-auto/openssl" <<'EOF'
#!/usr/bin/env bash
echo "  classical-only"
EOF
cat > "$TMPDIR_TEST/fakebin-auto/go" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "env" && "${2:-}" == "GOVERSION" ]]; then echo "go1.25.1"; exit 0; fi
if [[ "${1:-}" == "env" && "${2:-}" == "GOCACHE" ]]; then echo ""; exit 0; fi
if [[ "${1:-}" == "build" && "${2:-}" == "-o" ]]; then
  cat > "$3" <<'BIN'
#!/usr/bin/env bash
echo '{"status":"ok","tls_version":"TLSv1.3","observed_group":"X25519MLKEM768","raw_group":"X25519MLKEM768"}'
BIN
  chmod +x "$3"
  exit 0
fi
exit 1
EOF
chmod +x "$TMPDIR_TEST/fakebin-auto/openssl" "$TMPDIR_TEST/fakebin-auto/go"
for _tool in python3 bash grep mktemp date dirname mkdir rm tr cut sort env cat chmod; do
  ln -sf "$(command -v "$_tool")" "$TMPDIR_TEST/fakebin-auto/$_tool"
done
auto_rc=0; auto_out=""
CASES=$((CASES + 1))
auto_out="$(PATH="$TMPDIR_TEST/fakebin-auto" bash "$SUT" --check-backend 2>&1)" || auto_rc=$?
if [[ "$auto_rc" == "0" ]] && grep -qE '^pqc-provider-probe backend-ok: backend=go$' <<<"$auto_out"; then
  pass "P30a --backend auto falls back cleanly from non-MLKEM OpenSSL to Go >= 1.25"
else
  fail "P30a --backend auto Go fallback" "rc=$auto_rc out=$auto_out"
fi

# P30b: Go 1.24 on PATH is rejected by go_is_ge_125 (sentinel proves fake go1.24 build NEVER runs)
mkdir -p "$TMPDIR_TEST/fakebin-go124"
cat > "$TMPDIR_TEST/fakebin-go124/openssl" <<'EOF'
#!/usr/bin/env bash
echo "  classical-only"
EOF
cat > "$TMPDIR_TEST/fakebin-go124/go" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "env" && "\${2:-}" == "GOVERSION" ]]; then echo "go1.24.5"; exit 0; fi
if [[ "\${1:-}" == "env" && "\${2:-}" == "GOCACHE" ]]; then echo ""; exit 0; fi
if [[ "\${1:-}" == "build" && "\${2:-}" == "-o" ]]; then
  : > "$TMPDIR_TEST/go124-build-ran"
  printf '#!/usr/bin/env bash\nexit 0\n' > "\$3"
  chmod +x "\$3"
  exit 0
fi
exit 1
EOF
chmod +x "$TMPDIR_TEST/fakebin-go124/openssl" "$TMPDIR_TEST/fakebin-go124/go"
for _tool in python3 bash grep mktemp date dirname mkdir rm tr cut sort env chmod; do
  ln -sf "$(command -v "$_tool")" "$TMPDIR_TEST/fakebin-go124/$_tool"
done
rm -f "$TMPDIR_TEST/go124-build-ran"
g124_rc=0; g124_out=""
CASES=$((CASES + 1))
g124_out="$(PATH="$TMPDIR_TEST/fakebin-go124" bash "$SUT" --backend go --check-backend 2>&1)" || g124_rc=$?
shopt -s nullglob
_p30b_tc=(
  /opt/hostedtoolcache/go/1.2[5-9].*/x64/bin/go
  /opt/hostedtoolcache/go/1.2[5-9].*/arm64/bin/go
  /opt/hostedtoolcache/go/1.[3-9][0-9].*/x64/bin/go
  /opt/hostedtoolcache/go/1.[3-9][0-9].*/arm64/bin/go
  /opt/hostedtoolcache/go/2.*/x64/bin/go
  /opt/hostedtoolcache/go/2.*/arm64/bin/go
)
shopt -u nullglob
if [[ -e "$TMPDIR_TEST/go124-build-ran" ]]; then
  fail "P30b Go 1.24 version gate" "go1.24 stub build was erroneously invoked (go_is_ge_125 failed)"
elif [[ "${#_p30b_tc[@]}" -eq 0 && "$g124_rc" == "2" ]] && grep -qF 'go >= 1.25 binary not found' <<<"$g124_out"; then
  pass "P30b Go 1.24 on PATH rejected without invoking build (exits 2 when no hostedtoolcache 1.25+ exists)"
elif [[ "${#_p30b_tc[@]}" -gt 0 && "$g124_rc" == "0" ]] && grep -qF 'backend=go' <<<"$g124_out"; then
  pass "P30b Go 1.24 on PATH skipped in favor of hostedtoolcache Go >= 1.25 (go1.24 build never invoked)"
else
  fail "P30b Go 1.24 version gate" "rc=$g124_rc tc_count=${#_p30b_tc[@]} out=$g124_out"
fi

# P31: CLI / JSON / date / --fixture-file / --host error exit-code contract (ALWAYS exit 2, never 1)
CASES=$((CASES + 1))
cli_err=""
if cli_err="$(python3 - "$SUT" "$EVAL_PY" "$TMPDIR_TEST" <<'PY' 2>&1
import json, pathlib, subprocess, sys

sut, eval_py, tmp = sys.argv[1], sys.argv[2], pathlib.Path(sys.argv[3])
corrupt = tmp / "corrupt.json"
corrupt.write_text("{bad json", encoding="utf-8")

# 1. Invalid --today date (calendar invalid) via evaluate.py -> exit 2 + JSON out
out1 = tmp / "cli1.json"
r1 = subprocess.run(["python3", eval_py, "--ledger", str(tmp / "ledger.json"), "--backend", "fixture",
                     "--fixture-file", str(tmp / "fix-clean.json"), "--today", "2027-02-30", "--json-out", str(out1)],
                    capture_output=True, text=True)
assert r1.returncode == 2, f"bad --today rc={r1.returncode} out={r1.stdout} err={r1.stderr}"
assert json.loads(out1.read_text())["verdict"] == "probe-error"

# 2. Corrupt ledger JSON -> exit 2 + JSON out
out2 = tmp / "cli2.json"
r2 = subprocess.run(["python3", eval_py, "--ledger", str(corrupt), "--backend", "fixture",
                     "--fixture-file", str(tmp / "fix-clean.json"), "--json-out", str(out2)],
                    capture_output=True, text=True)
assert r2.returncode == 2, f"corrupt ledger rc={r2.returncode}"
assert json.loads(out2.read_text())["verdict"] == "probe-error"

# 3. --fixture-file without --backend fixture -> exit 2 in wrapper
r3 = subprocess.run(["bash", sut, "--ledger", str(tmp / "ledger.json"), "--fixture-file", str(tmp / "fix-clean.json")],
                    capture_output=True, text=True)
assert r3.returncode == 2, f"--fixture-file on auto rc={r3.returncode}"

# 4. Non-FQDN --host 127.0.0.1 -> exit 2
out4 = tmp / "cli4.json"
r4 = subprocess.run(["python3", eval_py, "--host", "127.0.0.1", "--backend", "fixture",
                     "--fixture-file", str(tmp / "fix-clean.json"), "--json-out", str(out4)],
                    capture_output=True, text=True)
assert r4.returncode == 2, f"bad --host rc={r4.returncode}"
assert json.loads(out4.read_text())["verdict"] == "probe-error"
PY
)"; then
  pass "P31 CLI/JSON/date/--fixture-file/--host invalid inputs exit 2 (never 1) with probe-error JSON"
else
  fail "P31 CLI exit-2 contract" "$cli_err"
fi

# --- Static & mutation checks on .github/workflows/scheduled-terraform-drift.yml job pqc-provider-probe ---
python3 - "$WORKFLOW" "$EVAL_PY" <<'PY' > "$TMPDIR_TEST/wf-results.tsv"
import importlib.util, pathlib, re, sys, yaml

wf_text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
eval_spec = importlib.util.spec_from_file_location("eval_mod", sys.argv[2])
eval_mod = importlib.util.module_from_spec(eval_spec)
eval_spec.loader.exec_module(eval_mod)

def extract_job_block(text: str, job_name: str) -> str:
    # Stop ONLY at the next 2-space YAML job key (never at a 2-space `# ` comment line!)
    m = re.search(rf"^  {re.escape(job_name)}:\n(.*?)(?=^  [A-Za-z0-9_-]+:\s*(?:#.*)?\n|\Z)", text, re.MULTILINE | re.DOTALL)
    if not m:
        return ""
    lines = m.group(0).splitlines()
    # Trim trailing separator comment block belonging to the FOLLOWING job ONLY if all tail lines are blank/comments
    for i in range(len(lines) - 1, 0, -1):
        if lines[i].startswith("  # ──") and all(not ln.strip() or ln.lstrip().startswith("#") for ln in lines[i:]):
            lines = lines[:i]
            break
    return "\n".join(lines) + "\n"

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
    # Raw security scans over entire block (including comments, immune to `# ` comment truncation)
    if re.search(r"secrets\.", block):
        errs.append("zero-secret breach: found secrets.* in pqc-provider-probe")
    if re.search(r"^\s*environment\s*:", block, re.MULTILINE):
        errs.append("unprivileged breach: found environment: in pqc-provider-probe")
    if "notify-ops-email" in block or "sentry-heartbeat" in block:
        errs.append("zero-secret/$0-sentry breach: found notify-ops-email or sentry-heartbeat")
    if "api.hetzner.cloud" in block or "HCLOUD_TOKEN" in block:
        errs.append("R7 LISTERS collision: found api.hetzner.cloud or HCLOUD_TOKEN in pqc-provider-probe")

    # Structural YAML checks via yaml.safe_load
    try:
        wf = yaml.safe_load(text)
    except yaml.YAMLError as exc:
        return errs + [f"YAML parse error: {exc}"]
    job = (wf.get("jobs") or {}).get("pqc-provider-probe")
    if not isinstance(job, dict):
        return errs + ["missing jobs.pqc-provider-probe in parsed YAML"]
    if job.get("if") != "github.ref == 'refs/heads/main'":
        errs.append(f"pqc-provider-probe must gate on github.ref == 'refs/heads/main', got {job.get('if')!r}")
    if job.get("permissions") != {"contents": "read", "issues": "write"}:
        errs.append(f"permissions must be exact {{contents: read, issues: write}}, got {job.get('permissions')!r}")
    steps = job.get("steps") or []
    step_by_id = {s.get("id"): s for s in steps if isinstance(s, dict) and s.get("id")}
    if (step_by_id.get("pqc_checkout", {}).get("with") or {}).get("persist-credentials") is not False:
        errs.append("pqc_checkout must set with.persist-credentials: false")
    missing_ts = [s.get("id") or s.get("name") for s in steps if not isinstance(s.get("timeout-minutes"), int)]
    if missing_ts:
        errs.append(f"steps missing timeout-minutes: {missing_ts}")
    step_sum = sum(s["timeout-minutes"] for s in steps if isinstance(s.get("timeout-minutes"), int))
    job_t = job.get("timeout-minutes")
    if not isinstance(job_t, int) or job_t <= step_sum:
        errs.append(f"timeout budget: job={job_t} must be > sum(steps)={step_sum}")

    step_ids = [s.get("id") for s in steps]
    if "pqc_window" not in step_ids or "pqc_checkout" not in step_ids or step_ids.index("pqc_window") > step_ids.index("pqc_checkout"):
        errs.append("order: pqc_window must precede pqc_checkout")

    for req_id in ("pqc_labels", "pqc_probe", "pqc_file_regression", "pqc_file_upgrade", "pqc_clear", "pqc_gate"):
        if req_id not in step_by_id:
            errs.append(f"missing required step id: {req_id}")

    for sid in ("pqc_file_regression", "pqc_file_upgrade", "pqc_clear", "pqc_gate"):
        st = step_by_id.get(sid)
        if st and "always()" not in str(st.get("if", "")):
            errs.append(f"{sid} missing always() in if:")

    st_reg = step_by_id.get("pqc_file_regression")
    if st_reg:
        rif = str(st_reg.get("if", ""))
        if "steps.pqc_probe.outcome != 'success'" not in rif:
            errs.append("pqc_file_regression must trigger on steps.pqc_probe.outcome != 'success'")
    st_clr = step_by_id.get("pqc_clear")
    if st_clr:
        cif = str(st_clr.get("if", ""))
        if "steps.pqc_probe.outcome == 'success'" not in cif:
            errs.append("pqc_clear must require steps.pqc_probe.outcome == 'success'")
        if "skipped-window" in cif or "verdict == ''" in cif:
            errs.append("pqc_clear must never run on skipped-window or empty verdict")
        if "verdict == 'clean'" not in cif or "verdict == 'upgrade'" not in cif:
            errs.append("pqc_clear must gate explicitly on clean or upgrade")

    # Verify standing TITLE parity between pqc_file_regression and pqc_clear
    if st_reg and st_clr:
        m_rt = re.search(r'^TITLE="([^"]+)"$', str(st_reg.get("run", "")), re.MULTILINE)
        m_ct = re.search(r'^TITLE="([^"]+)"$', str(st_clr.get("run", "")), re.MULTILINE)
        if not m_rt or not m_ct or m_rt.group(1) != m_ct.group(1):
            errs.append("standing TITLE mismatch between pqc_file_regression and pqc_clear")

    # Verify pqc_gate fail-closed contract
    st_gate = step_by_id.get("pqc_gate")
    if st_gate:
        grun = str(st_gate.get("run", ""))
        if 'PROBE_OUTCOME:-}" != "success"' not in grun:
            errs.append("pqc_gate must require PROBE_OUTCOME == success")
        if '"$step_o" != "success" && "$step_o" != "skipped"' not in grun:
            errs.append("pqc_gate must reject failure/cancelled filer/clear outcomes")
        if not re.search(r"\*\)\n\s+echo .*pqc-provider-probe gate verdict=.*\n\s+exit 1 ;;", grun):
            errs.append("pqc_gate missing fail-closed *) exit 1 arm")

    # Verify verdict set in pqc_probe matches evaluate.py VERDICT_VALUES
    st_prb = step_by_id.get("pqc_probe")
    if st_prb:
        prun = str(st_prb.get("run", ""))
        m_vs = re.search(r'd\.get\("verdict"\) in \{([^}]+)\}', prun)
        if not m_vs:
            errs.append("pqc_probe missing verdict allowlist")
        else:
            wf_verdicts = set(re.findall(r'"([^"]+)"', m_vs.group(1)))
            if wf_verdicts != set(eval_mod.VERDICT_VALUES):
                errs.append(f"pqc_probe verdict allowlist {sorted(wf_verdicts)} != evaluate.py {sorted(eval_mod.VERDICT_VALUES)}")
    return errs

def mut_in_pqc(text: str, old: str, new: str) -> str:
    blk = extract_job_block(text, "pqc-provider-probe")
    if not blk or old not in blk:
        return text
    return text.replace(blk, blk.replace(old, new, 1), 1)

rows = []
base_errs = check_pqc_job(wf_text)
rows.append(("PASS" if not base_errs else "FAIL", "W1 real scheduled-terraform-drift.yml pqc-provider-probe invariants", "; ".join(base_errs)))

mutants = [
    ("W2-mut inject secrets.*", lambda s: mut_in_pqc(s, "id: pqc_probe\n", "id: pqc_probe\n        env:\n          X: ${{ secrets.FOO }}\n")),
    ("W3-mut inject api.hetzner.cloud comment", lambda s: mut_in_pqc(s, "id: pqc_window\n", "id: pqc_window\n        # api.hetzner.cloud\n")),
    ("W4-mut inject environment: infra-privileged", lambda s: mut_in_pqc(s, "  pqc-provider-probe:\n", "  pqc-provider-probe:\n    environment: infra-privileged\n")),
    ("W5-mut shrink job timeout-minutes below step sum", lambda s: mut_in_pqc(s, "    timeout-minutes: 25\n", "    timeout-minutes: 15\n")),
    ("W6-mut drop outcome==success from pqc_clear", lambda s: mut_in_pqc(s, "&& steps.pqc_probe.outcome == 'success'\n          && (steps.pqc_probe.outputs.verdict == 'clean'", "&& (steps.pqc_probe.outputs.verdict == 'clean'")),
    ("W7-mut swap pqc_checkout before pqc_window", lambda s: mut_in_pqc(s, "id: pqc_window", "id: TMP_W").replace("id: pqc_checkout", "id: pqc_window", 1).replace("id: TMP_W", "id: pqc_checkout", 1)),
    ("W8-mut drop always() from pqc_file_upgrade", lambda s: mut_in_pqc(s, "id: pqc_file_upgrade\n        timeout-minutes: 2\n        if: >-\n          always()", "id: pqc_file_upgrade\n        timeout-minutes: 2\n        if: >-\n          success()")),
    ("W9-mut 2-space comment before trailing secret does not truncate block", lambda s: mut_in_pqc(s, "      - name: Gate PQC provider probe job verdict", "  # inner comment\n      - name: Gate PQC provider probe job verdict\n        # secrets.LEAK")),
    ("W10-mut weaken pqc_gate *) exit 1 -> exit 0", lambda s: mut_in_pqc(s, 'echo "::error::pqc-provider-probe gate verdict=${VERDICT:-none}"\n              exit 1 ;;', 'echo "::error::pqc-provider-probe gate verdict=${VERDICT:-none}"\n              exit 0 ;;')),
    ("W11-mut escalate permissions contents: write", lambda s: mut_in_pqc(s, "      contents: read\n", "      contents: write\n")),
    ("W12-mut drop timeout-minutes from pqc_labels", lambda s: mut_in_pqc(s, "id: pqc_labels\n        if: steps.pqc_window.outputs.should_run == 'true' && steps.pqc_checkout.outcome == 'success'\n        timeout-minutes: 1\n", "id: pqc_labels\n        if: steps.pqc_window.outputs.should_run == 'true' && steps.pqc_checkout.outcome == 'success'\n")),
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

# P23 (conditional on host Go >= 1.25; mandatory fail-closed under CI=true):
# Emits SKIP locally when Go >= 1.25 is absent rather than a vacuous PASS.
_go_ge_125() {
  local b="$1" v=""
  [[ -x "$b" ]] || return 1
  v="$(env -u GOROOT "$b" env GOVERSION 2>/dev/null || env -u GOROOT "$b" version 2>/dev/null || true)"
  if [[ "$v" =~ go([0-9]+)\.([0-9]+) ]]; then
    if (( BASH_REMATCH[1] > 1 )) || (( BASH_REMATCH[1] == 1 && BASH_REMATCH[2] >= 25 )); then
      return 0
    fi
  fi
  return 1
}
GO_TEST_BIN=""
if command -v go >/dev/null 2>&1 && _go_ge_125 "$(command -v go)"; then
  GO_TEST_BIN="$(command -v go)"
else
  shopt -s nullglob
  _go_cands=(
    /opt/hostedtoolcache/go/1.2[5-9].*/x64/bin/go
    /opt/hostedtoolcache/go/1.2[5-9].*/arm64/bin/go
    /opt/hostedtoolcache/go/1.[3-9][0-9].*/x64/bin/go
    /opt/hostedtoolcache/go/1.[3-9][0-9].*/arm64/bin/go
    /opt/hostedtoolcache/go/2.*/x64/bin/go
    /opt/hostedtoolcache/go/2.*/arm64/bin/go
  )
  shopt -u nullglob
  if [[ "${#_go_cands[@]}" -gt 0 ]]; then
    while IFS= read -r _gc; do
      if [[ -n "$_gc" ]] && _go_ge_125 "$_gc"; then GO_TEST_BIN="$_gc"; fi
    done < <(printf '%s\n' "${_go_cands[@]}" | sort -V)
  fi
fi
# P23a: tls_probe.go must pin //go:debug tlsmlkem=1 before `package main`
# so GO111MODULE=off builds do not inherit Go 1.20 compat tlsmlkem=0.
CASES=$((CASES + 1))
godebug_err=""
if godebug_err="$(python3 - "$REPO_ROOT/scripts/lib/pqc_probe/tls_probe.go" <<'PY' 2>&1
import pathlib, sys
lines = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8").splitlines()
pkg_idx = next((i for i, l in enumerate(lines) if l.strip() == "package main"), -1)
assert pkg_idx > 0, "package main not found"
pre_pkg = [l.strip() for l in lines[:pkg_idx]]
assert "//go:debug tlsmlkem=1" in pre_pkg, f"//go:debug tlsmlkem=1 missing before package main: {pre_pkg}"
PY
)"; then
  pass "P23a tls_probe.go pins //go:debug tlsmlkem=1 before package main (GO111MODULE=off safety)"
else
  fail "P23a tls_probe.go //go:debug tlsmlkem=1 directive" "$godebug_err"
fi

if [[ -n "$GO_TEST_BIN" ]]; then
  CASES=$((CASES + 1))
  go_rc=0; go_out=""
  go_out="$(env -u GOROOT CGO_ENABLED=0 GOWORK=off GOTOOLCHAIN=local GO111MODULE=off "$GO_TEST_BIN" test -v "$REPO_ROOT/scripts/lib/pqc_probe/tls_probe.go" "$REPO_ROOT/scripts/lib/pqc_probe/tls_probe_test.go" 2>&1)" || go_rc=$?
  if [[ "$go_rc" == "0" ]]; then
    pass "P23 Go >= 1.25 tls_probe.go build + loopback TLS 1.3 tests pass"
  else
    fail "P23 Go >= 1.25 tls_probe.go build + loopback TLS 1.3 tests pass" "rc=$go_rc out=$go_out"
  fi
elif [[ "${CI:-}" == "true" ]]; then
  CASES=$((CASES + 1))
  fail "P23 Go >= 1.25 required on CI=true for tls_probe.go verification" "go >= 1.25 not found in PATH or hostedtoolcache"
else
  printf 'SKIP: P23 Go >= 1.25 absent on local dev host (mandatory under CI=true)\n'
fi

printf '\nPASS=%d FAIL=%d CASES=%d\n' "$PASS" "$FAIL" "$CASES"
MIN_CASES=46
if [[ "$CASES" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] assertion floor: only %d assertions ran (expected >= %d)\n' "$CASES" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((PASS + FAIL)) -ne "$CASES" ]]; then
  printf '[FATAL] accounting mismatch PASS(%d)+FAIL(%d) != CASES(%d)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]]
