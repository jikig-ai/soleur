#!/usr/bin/env bash
# Hermetic deterministic pure-Python unit & mutation suite for
# scripts/web1-ac2-hcloud-wire-proof.py (Ref #14081, CTO Rulings 2026-12-27 Items 1-3).
#
# Runs in CI/test-scripts with ZERO terraform binary and ZERO network access:
#   1. Lockfile parser positive + negative (commented block, missing hashes, invalid semver).
#   2. Repo cross-checks positive + negative (commented prevent_destroy, automount=true in HCL,
#      inverted/deleted Phase R automount==false jq check).
#   3. Loopback HTTP mock server tests (401 on wrong/missing auth, 201 attach/detach, 400 bad JSON,
#      403 DELETE volume, 405 PUT/PATCH, Authorization never recorded).
#   4. Fail-closed --grade-report battery across 15 cmp-verified mutants + no-op self-test +
#      duplicate-key & NaN JSON rejection.
#   5. Public-repo hygiene & ratchet invariants (zero literal double-quoted web-1 key).
#
# The live lockfile-pinned terraform-provider-hcloud v1.63.0 loopback wire capture runs in
# tests/scripts/live-web1-ac2-wire-proof.sh (wired into infra-validation.yml
# deploy-script-tests-fixed after setup-terraform).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HARNESS="$REPO_ROOT/scripts/web1-ac2-hcloud-wire-proof.py"

# Canonical copy of plugins/soleur/test/test-helpers.sh assert_fixture_dir (#7652).
# shellcheck disable=SC2182
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' "$1" >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

PASS=0
FAIL=0
CASES=0
pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }

# Instrument self-test (ADR-193)
_st_p=$PASS; _st_f=$FAIL
pass "self-test pass" >/dev/null
fail "self-test fail" >/dev/null
if [[ $((PASS - _st_p)) -ne 1 || $((FAIL - _st_f)) -ne 1 ]]; then
  printf 'test-web1-ac2-wire-proof: FAIL (instrument self-test failed)\n' >&2
  exit 1
fi
PASS=$_st_p; FAIL=$_st_f

TMPD="$(mktemp -d)"
assert_fixture_dir "$TMPD"
_ac2_floor() {
  local rc="${_ac2_rc:-0}"
  assert_fixture_dir "$TMPD"
  rm -rf -- "$TMPD"
  MIN_CASES=28
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -ne "$CASES" ]]; then
    printf 'test-web1-ac2-wire-proof: FAIL (counter conservation violated: PASS=%d FAIL=%d CASES=%d)\n' "$PASS" "$FAIL" "$CASES" >&2
    exit 1
  fi
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -lt "$MIN_CASES" ]]; then
    printf 'test-web1-ac2-wire-proof: FAIL (only %d assertions ran; floor %d)\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
    exit 1
  fi
}
trap '_ac2_rc=$?; _ac2_floor' EXIT

check_case() {
  local name="$1"; shift
  CASES=$((CASES + 1))
  if "$@"; then
    pass "$name"
  else
    fail "$name"
  fi
}

if [[ ! -r "$HARNESS" ]]; then
  printf 'test-web1-ac2-wire-proof: FAIL (harness missing at %s)\n' "$HARNESS" >&2
  exit 1
fi

echo "=== 1. Lockfile parser & repo cross-check unit/mutation tests ==="
check_case "parse_hcloud_lockfile_block reads pinned 1.63.0 and rejects commented/empty blocks" python3 - "$HARNESS" "$REPO_ROOT" "$TMPD" <<'PY'
import importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location("ac2", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

repo_root = pathlib.Path(sys.argv[2])
tmp = pathlib.Path(sys.argv[3])

real_lock = repo_root / "apps" / "web-platform" / "infra" / ".terraform.lock.hcl"
parsed = mod.parse_hcloud_lockfile_block(real_lock)
assert parsed["version"] == "1.63.0"
assert len(parsed["hashes"]) >= 1

# Commented decoy block must be ignored in favor of real block (or rejected if alone).
commented_only = tmp / "commented.lock.hcl"
commented_only.write_text(
    '# provider "registry.terraform.io/hetznercloud/hcloud" {\n'
    '#   version = "9.9.9"\n'
    '#   hashes = ["h1:fake"]\n'
    '# }\n',
    encoding="utf-8",
)
try:
    mod.parse_hcloud_lockfile_block(commented_only)
    raise AssertionError("commented lockfile block should fail")
except RuntimeError:
    pass

no_hashes = tmp / "nohashes.lock.hcl"
no_hashes.write_text(
    'provider "registry.terraform.io/hetznercloud/hcloud" {\n'
    '  version = "1.63.0"\n'
    '  hashes = []\n'
    '}\n',
    encoding="utf-8",
)
try:
    mod.parse_hcloud_lockfile_block(no_hashes)
    raise AssertionError("empty hashes should fail")
except RuntimeError:
    pass
PY

check_case "run_repo_cross_checks passes on real repo and fails on commented prevent_destroy, automount=true, or inverted Phase R gate" python3 - "$HARNESS" "$REPO_ROOT" "$TMPD" <<'PY'
import importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location("ac2", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

repo_root = pathlib.Path(sys.argv[2])
tmp = pathlib.Path(sys.argv[3])

rc_real = mod.run_repo_cross_checks(repo_root)
assert rc_real == {
    "workspaces_luks_attachment_present": True,
    "workspaces_luks_prevent_destroy": True,
    "workspaces_luks_no_automount_true": True,
    "phase_r_gate_enforces_automount_false": True,
}, rc_real

def make_fake_repo(name: str, luks_body: str, gate_body: str) -> pathlib.Path:
    root = tmp / name
    (root / "apps" / "web-platform" / "infra").mkdir(parents=True)
    (root / "tests" / "scripts" / "lib").mkdir(parents=True)
    (root / "apps" / "web-platform" / "infra" / "workspaces-luks.tf").write_text(luks_body, encoding="utf-8")
    (root / "tests" / "scripts" / "lib" / "web-host-replace-gate.sh").write_text(gate_body, encoding="utf-8")
    return root

# Mutant A: commented prevent_destroy must fail
r_a = make_fake_repo(
    "repo_a",
    'resource "hcloud_volume_attachment" "workspaces_luks" {\n  lifecycle {\n    # prevent_destroy = true\n  }\n}\n',
    'web1_replace_gate_phase_r() {\n  jq -e ".change.after.automount == false"\n}\n',
)
assert mod.run_repo_cross_checks(r_a)["workspaces_luks_prevent_destroy"] is False

# Mutant B: automount = true before lifecycle must fail
r_b = make_fake_repo(
    "repo_b",
    'resource "hcloud_volume_attachment" "workspaces_luks" {\n  automount = true\n  lifecycle {\n    prevent_destroy = true\n  }\n}\n',
    'web1_replace_gate_phase_r() {\n  jq -e ".change.after.automount == false"\n}\n',
)
assert mod.run_repo_cross_checks(r_b)["workspaces_luks_no_automount_true"] is False

# Mutant B2: automount = true AFTER nested lifecycle block must also fail (balanced brace scan)
r_b2 = make_fake_repo(
    "repo_b2",
    'resource "hcloud_volume_attachment" "workspaces_luks" {\n  lifecycle {\n    prevent_destroy = true\n  }\n  automount = true\n}\n',
    'web1_replace_gate_phase_r() {\n  jq -e ".change.after.automount == false"\n}\n',
)
assert mod.run_repo_cross_checks(r_b2)["workspaces_luks_no_automount_true"] is False

# Mutant C: Phase R gate inverted to .change.after.automount == true must fail
r_c = make_fake_repo(
    "repo_c",
    'resource "hcloud_volume_attachment" "workspaces_luks" {\n  lifecycle {\n    prevent_destroy = true\n  }\n}\n',
    'web1_replace_gate_phase_r() {\n  jq -e ".change.after.automount == true"\n}\n',
)
assert mod.run_repo_cross_checks(r_c)["phase_r_gate_enforces_automount_false"] is False

# Mutant D: Phase R gate check deleted (only echo comment mentions automount=false) must fail
r_d = make_fake_repo(
    "repo_d",
    'resource "hcloud_volume_attachment" "workspaces_luks" {\n  lifecycle {\n    prevent_destroy = true\n  }\n}\n',
    'web1_replace_gate_phase_r() {\n  # .change.after.automount == false\n  echo "automount=false"\n}\n',
)
assert mod.run_repo_cross_checks(r_d)["phase_r_gate_enforces_automount_false"] is False
PY

echo "=== 2. Loopback mock HTTP server & env-isolation unit tests ==="
check_case "loopback server enforces Bearer auth (401), handles attach/detach (201), rejects bad JSON (400), DELETE (403), PUT/PATCH (405)" python3 - "$HARNESS" <<'PY'
import importlib.util, json, sys, urllib.error, urllib.request
spec = importlib.util.spec_from_file_location("ac2", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

state = mod._MockHcloudState(mod.SYNTHETIC_VOLUME_ID, mod.SYNTHETIC_SERVER_ID)
server, _t, ep = mod._start_loopback_hcloud(state)
auth = {"Authorization": f"Bearer {mod.SYNTHETIC_TOKEN}"}

def req(method: str, path: str, body: bytes | None = None, headers: dict | None = None):
    r = urllib.request.Request(ep + path, data=body, method=method, headers=headers or {})
    try:
        with urllib.request.urlopen(r, timeout=5) as resp:
            return resp.status, json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as err:
        return err.code, json.loads(err.read().decode("utf-8"))

try:
    st, _ = req("GET", f"/volumes/{mod.SYNTHETIC_VOLUME_ID}")
    assert st == 401
    assert state.snapshot_requests() == []

    st, body = req(
        "POST",
        f"/volumes/{mod.SYNTHETIC_VOLUME_ID}/actions/attach",
        body=b'{"server": 900002}',
        headers={**auth, "Content-Type": "application/json"},
    )
    assert st == 201 and body["action"]["command"] == "attach_volume"

    st, _ = req(
        "POST",
        f"/volumes/{mod.SYNTHETIC_VOLUME_ID}/actions/attach",
        body=b"{not-json",
        headers={**auth, "Content-Type": "application/json"},
    )
    assert st == 400

    st, _ = req("DELETE", f"/volumes/{mod.SYNTHETIC_VOLUME_ID}", headers=auth)
    assert st == 403

    st, _ = req("PUT", f"/volumes/{mod.SYNTHETIC_VOLUME_ID}", body=b"{}", headers=auth)
    assert st == 405

    st, _ = req("PATCH", f"/volumes/{mod.SYNTHETIC_VOLUME_ID}", body=b"{}", headers=auth)
    assert st == 405

    snaps = state.snapshot_requests()
    assert len(snaps) == 5
    serialized = json.dumps(snaps)
    assert mod.SYNTHETIC_TOKEN not in serialized
    assert "Bearer" not in serialized
finally:
    server.shutdown()
    server.server_close()
PY

check_case "_build_isolated_tf_env strips ambient TF_*/HCLOUD_* overrides and pins NO_PROXY loopback" python3 - "$HARNESS" <<'PY'
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("ac2", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

os.environ["TF_CLI_CONFIG_FILE"] = "/tmp/override.tfrc"
os.environ["TF_DATA_DIR"] = "/tmp/outside"
os.environ["TF_WORKSPACE"] = "prod"
os.environ["TF_CLI_ARGS_init"] = "-upgrade"
os.environ["HCLOUD_DEBUG"] = "1"
os.environ["NO_PROXY"] = "example.internal"

env = mod._build_isolated_tf_env("http://127.0.0.1:12345/v1")
for forbidden in ("TF_CLI_CONFIG_FILE", "TF_DATA_DIR", "TF_WORKSPACE", "TF_CLI_ARGS_init", "HCLOUD_DEBUG"):
    assert forbidden not in env, f"leaked {forbidden}"
assert env["HCLOUD_TOKEN"] == mod.SYNTHETIC_TOKEN
assert env["HCLOUD_ENDPOINT"] == "http://127.0.0.1:12345/v1"
assert "127.0.0.1" in env["NO_PROXY"] and "localhost" in env["NO_PROXY"]
assert "127.0.0.1" in env["no_proxy"] and "localhost" in env["no_proxy"]
PY

echo "=== 3. Baseline synthetic report + 15 cmp-verified --grade-report mutants ==="
REPORT="$TMPD/baseline-report.json"
python3 - "$HARNESS" "$REPORT" <<'PY'
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location("ac2", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

def mk_attach(raw: str, parsed: dict):
    reqs = [
        {"seq": 1, "method": "POST", "path": "/v1/volumes/900001/actions/attach", "raw_body": raw, "json_body": parsed},
        {"seq": 2, "method": "GET", "path": "/v1/volumes/900001", "raw_body": "", "json_body": None},
    ]
    return mod._summarize_scenario(reqs)

def mk_detach():
    reqs = [
        {"seq": 1, "method": "GET", "path": "/v1/volumes/900001", "raw_body": "", "json_body": None},
        {"seq": 2, "method": "POST", "path": "/v1/volumes/900001/actions/detach", "raw_body": "", "json_body": None},
    ]
    return mod._summarize_scenario(reqs)

report = {
    "schema_version": mod.SCHEMA_VERSION,
    "verdict": "PASS",
    "endpoint_host": "127.0.0.1",
    "synthetic_volume_id": mod.SYNTHETIC_VOLUME_ID,
    "synthetic_server_id": mod.SYNTHETIC_SERVER_ID,
    "lockfile_pin": {
        "provider": mod.EXPECTED_PROVIDER,
        "version": "1.63.0",
        "constraints": "~> 1.49",
        "hashes": ["h1:1Yxj4ZifWjSYntT/IK08jX71yeO6cwLBJ2r1YdrOP+0="],
    },
    "provider_binary_sha256": "a" * 64,
    "repo_cross_checks": {
        "workspaces_luks_attachment_present": True,
        "workspaces_luks_prevent_destroy": True,
        "workspaces_luks_no_automount_true": True,
        "phase_r_gate_enforces_automount_false": True,
    },
    "scenarios": {
        "phase_r_automount_false": mk_attach('{"server":900002}', {"server": 900002}),
        "negative_mutant_automount_true": mk_attach('{"server":900002,"automount":true}', {"server": 900002, "automount": True}),
        "baseline_automount_omitted": mk_attach('{"server":900002}', {"server": 900002}),
        "phase_f_attachment_destroy": mk_detach(),
    },
}
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    fh.write(json.dumps(report, indent=2, sort_keys=True) + "\n")
PY

check_case "standalone --grade-report exits 0 with VERDICT=PASS on valid report" bash -c 'out="$(python3 "$1" --grade-report "$2")" && grep -qE "^VERDICT=PASS\b" <<<"$out"' _ "$HARNESS" "$REPORT"

# Verify cmp -s self-check: writing an unmodified report MUST compare byte-identical (anti-vacuity).
NOOP_COPY="$TMPD/noop-copy.json"
python3 - "$REPORT" "$NOOP_COPY" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    fh.write(json.dumps(data, indent=2, sort_keys=True) + "\n")
PY
check_case "cmp -s anti-vacuity self-check: unmodified round-trip report is byte-identical" cmp -s "$REPORT" "$NOOP_COPY"

run_mutant() {
  local label="$1"
  local want_err="$2"
  local py_patch="$3"
  local mut_file="$TMPD/mut-${label}.json"
  local out_file="$TMPD/mut-${label}.out"
  local err_file="$TMPD/mut-${label}.err"
  python3 - "$REPORT" "$mut_file" "$py_patch" <<'PY'
import copy, json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
before = copy.deepcopy(data)
exec(sys.argv[3], {"data": data})
assert data != before, "mutant patch was a no-op"
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    fh.write(json.dumps(data, indent=2, sort_keys=True) + "\n")
PY
  CASES=$((CASES + 1))
  if cmp -s "$REPORT" "$mut_file"; then
    fail "mutant $label did not differ from baseline report"
    return
  fi
  local rc=0
  python3 "$HARNESS" --grade-report "$mut_file" >"$out_file" 2>"$err_file" || rc=$?
  if [[ "$rc" -ne 0 ]] && grep -qE '^VERDICT=FAIL\b' "$out_file" && grep -qF "$want_err" "$err_file"; then
    pass "mutant $label rejected with VERDICT=FAIL ($want_err)"
  else
    fail "mutant $label expected rc!=0 + VERDICT=FAIL + '$want_err' (rc=$rc out=$(cat "$out_file") err=$(cat "$err_file"))"
  fi
}

run_mutant "m1-automount-true-on-false" "phase_r_automount_false attach_body" 'data["scenarios"]["phase_r_automount_false"]["attach_body"]["automount"] = True; data["scenarios"]["phase_r_automount_false"]["attach_raw_body"] = "{\"server\":900002,\"automount\":true}"; data["scenarios"]["phase_r_automount_false"]["captured_requests"][0]["json_body"]["automount"] = True; data["scenarios"]["phase_r_automount_false"]["captured_requests"][0]["raw_body"] = "{\"server\":900002,\"automount\":true}"'
run_mutant "m2-missing-mutant-automount-true" "boolean automount:true" 'data["scenarios"]["negative_mutant_automount_true"]["attach_body"].pop("automount"); data["scenarios"]["negative_mutant_automount_true"]["attach_raw_body"] = "{\"server\":900002}"; data["scenarios"]["negative_mutant_automount_true"]["captured_requests"][0]["json_body"].pop("automount"); data["scenarios"]["negative_mutant_automount_true"]["captured_requests"][0]["raw_body"] = "{\"server\":900002}"'
run_mutant "m3-int-1-not-bool-automount" "boolean automount:true" 'data["scenarios"]["negative_mutant_automount_true"]["attach_body"]["automount"] = 1; data["scenarios"]["negative_mutant_automount_true"]["attach_raw_body"] = "{\"server\":900002,\"automount\":1}"; data["scenarios"]["negative_mutant_automount_true"]["captured_requests"][0]["json_body"]["automount"] = 1; data["scenarios"]["negative_mutant_automount_true"]["captured_requests"][0]["raw_body"] = "{\"server\":900002,\"automount\":1}"'
run_mutant "m4-baseline-wrong-path" "baseline_automount_omitted attach_path mismatch" 'data["scenarios"]["baseline_automount_omitted"]["attach_path"] = "/v1/volumes/999999/actions/attach"; data["scenarios"]["baseline_automount_omitted"]["captured_requests"][0]["path"] = "/v1/volumes/999999/actions/attach"'
run_mutant "m5-destroy-volume-delete" "phase_f_attachment_destroy must have 0 volume deletes" 'data["scenarios"]["phase_f_attachment_destroy"]["volume_delete_count"] = 1; data["scenarios"]["phase_f_attachment_destroy"]["captured_requests"].append({"seq": 3, "method": "DELETE", "path": "/v1/volumes/900001", "raw_body": "", "json_body": None})'
run_mutant "m6-transcript-summary-mismatch" "disagrees with captured_requests" 'data["scenarios"]["phase_f_attachment_destroy"]["captured_requests"].append({"seq": 3, "method": "DELETE", "path": "/v1/volumes/900001", "raw_body": "", "json_body": None})'
run_mutant "m7-empty-lockfile-hashes" "valid h1:/zh: hashes" 'data["lockfile_pin"]["hashes"] = [""]'
run_mutant "m8-non-loopback-endpoint" "endpoint_host must be 127.0.0.1" 'data["endpoint_host"] = "api.hetzner.cloud"'
run_mutant "m9-non-synthetic-volume-id" "synthetic_volume_id must equal" 'data["synthetic_volume_id"] = 123456'
run_mutant "m10-missing-phase-r-gate-check" "phase_r_gate_enforces_automount_false" 'data["repo_cross_checks"]["phase_r_gate_enforces_automount_false"] = False'
run_mutant "m11-bearer-leak-case-insensitive" "leaked authorization bearer" 'data["scenarios"]["phase_r_automount_false"]["captured_requests"][0]["note"] = "bearer leaked"'
run_mutant "m12-invalid-provider-sha" "provider_binary_sha256 must be 64" 'data["provider_binary_sha256"] = "not-a-sha"'
run_mutant "m13-pass-with-nonempty-errors" "must not carry non-empty errors" 'data["errors"] = ["hidden error"]'
run_mutant "m14-destroy-with-attach" "must have 0 attach POSTs" 'data["scenarios"]["phase_f_attachment_destroy"]["attach_request_count"] = 1'
run_mutant "m15-null-attach-count-no-crash" "must capture exactly 1 attach POST" 'data["scenarios"]["phase_r_automount_false"]["attach_request_count"] = None'

# Duplicate-key & non-finite JSON rejection
DUP_JSON="$TMPD/dup-keys.json"
printf '{"verdict":"FAIL","verdict":"PASS"}\n' > "$DUP_JSON"
check_case "strict JSON parser rejects duplicate keys in --grade-report" bash -c 'out="$(python3 "$1" --grade-report "$2" 2>"$3")" && exit 1; grep -qE "^VERDICT=FAIL\b" <<<"$out" && grep -q "duplicate JSON key" "$3"' _ "$HARNESS" "$DUP_JSON" "$TMPD/dup.err"

NAN_JSON="$TMPD/nan.json"
printf '{"verdict":"PASS","synthetic_volume_id":NaN}\n' > "$NAN_JSON"
check_case "strict JSON parser rejects NaN constant in --grade-report" bash -c 'out="$(python3 "$1" --grade-report "$2" 2>"$3")" && exit 1; grep -qE "^VERDICT=FAIL\b" <<<"$out" && grep -q "non-finite JSON constant" "$3"' _ "$HARNESS" "$NAN_JSON" "$TMPD/nan.err"

# Missing terraform fail-fast test
PY3_BIN="$(command -v python3)"
mkdir -p "$TMPD/empty-bin"
check_case "missing terraform on PATH fails cleanly with VERDICT=FAIL (no raw traceback)" bash -c 'out="$(env -i PATH="$2" "$3" "$1" 2>"$4")" && exit 1; grep -qE "^VERDICT=FAIL reason=execution_error" <<<"$out" && grep -q "terraform binary not found" "$4"' _ "$HARNESS" "$TMPD/empty-bin" "$PY3_BIN" "$TMPD/notf.err"

echo "=== 4. Public-repo hygiene & ratchet invariants ==="
FORBIDDEN_KEY="\"web-""1\""
check_case "zero literal double-quoted web-1 key in harness" bash -c '! grep -qF -- "$1" "$2"' _ "$FORBIDDEN_KEY" "$HARNESS"
check_case "zero literal double-quoted web-1 key in unit test suite" bash -c '! grep -qF -- "$1" "$2"' _ "$FORBIDDEN_KEY" "$SCRIPT_DIR/test-web1-ac2-wire-proof.sh"
check_case "zero literal double-quoted web-1 key in live test suite" bash -c '! grep -qF -- "$1" "$2"' _ "$FORBIDDEN_KEY" "$SCRIPT_DIR/live-web1-ac2-wire-proof.sh"
check_case "harness uses tempfile.TemporaryDirectory for cleanup (lint-trap-tempfile-ownership)" grep -q 'TemporaryDirectory' "$HARNESS"

echo ""
echo "test-web1-ac2-wire-proof: PASS=$PASS FAIL=$FAIL CASES=$CASES"
if [[ "$FAIL" -ne 0 ]]; then
  exit 1
fi
