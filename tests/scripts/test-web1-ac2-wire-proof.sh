#!/usr/bin/env bash
# Hermetic TDD suite for AC2 Layer 1 loopback HCLOUD_ENDPOINT provider wire-proof harness
# (scripts/web1-ac2-hcloud-wire-proof.py, Ref #14081, CTO Rulings 2026-12-27 Items 1-3).
#
# Verifies:
#   1. Exact lockfile-pinned hetznercloud/hcloud v1.63.0 wire capture over 127.0.0.1 loopback:
#      - Scenario 1 (automount = false): POST /v1/volumes/900001/actions/attach body == {"server": 900002}
#      - Scenario 2 (negative mutant automount = true): body == {"server": 900002, "automount": true}
#      - Scenario 3 (automount omitted baseline): body == {"server": 900002}
#      - Scenario 4 (Phase F attachment destroy): 1 POST .../actions/detach, 0 DELETE /v1/volumes/*
#   2. Standalone --grade-report fail-closed refusal across 10 cmp-verified mutants.
#   3. Public-repo hygiene (zero real tokens/prod IDs, zero literal double-quoted web-1 key).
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
  MIN_CASES=24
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

REPORT="$TMPD/report.json"
STDOUT_LOG="$TMPD/harness.stdout"
STDERR_LOG="$TMPD/harness.stderr"

echo "=== 1. Live loopback HCLOUD_ENDPOINT wire-capture execution (pinned v1.63.0) ==="
RUN_RC=0
python3 "$HARNESS" --repo-root "$REPO_ROOT" --output-json "$REPORT" >"$STDOUT_LOG" 2>"$STDERR_LOG" || RUN_RC=$?
if [[ "$RUN_RC" -ne 0 ]]; then
  echo "--- harness stderr ---"
  cat "$STDERR_LOG" >&2 || true
fi

check_case "harness exits 0 on pinned hetznercloud/hcloud v1.63.0 loopback capture" test "$RUN_RC" -eq 0
check_case "stdout emits VERDICT=PASS" grep -qE '^VERDICT=PASS\b' "$STDOUT_LOG"
check_case "report file exists and is non-empty" test -s "$REPORT"

check_case "report schema_version, verdict, lockfile version 1.63.0, hashes, and 64-hex binary sha256" python3 - "$REPORT" <<'PY'
import json, re, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
assert data["schema_version"] == "soleur.ac2_provider_wire_proof.v1"
assert data["verdict"] == "PASS"
assert data["endpoint_host"] == "127.0.0.1"
assert data["lockfile_pin"]["provider"] == "registry.terraform.io/hetznercloud/hcloud"
assert data["lockfile_pin"]["version"] == "1.63.0"
assert len(data["lockfile_pin"]["hashes"]) >= 1
assert re.fullmatch(r"[0-9a-f]{64}", data["provider_binary_sha256"])
PY

check_case "repo cross-checks confirm workspaces_luks attachment, prevent_destroy, and Phase R automount=false gate" python3 - "$REPORT" <<'PY'
import json, sys
rc = json.load(open(sys.argv[1], encoding="utf-8"))["repo_cross_checks"]
assert rc["workspaces_luks_attachment_present"] is True
assert rc["workspaces_luks_prevent_destroy"] is True
assert rc["phase_r_gate_enforces_automount_false"] is True
PY

check_case "Scenario 1 (automount=false) sends POST /v1/volumes/900001/actions/attach with exact body {server:900002} and no automount key" python3 - "$REPORT" <<'PY'
import json, sys
s1 = json.load(open(sys.argv[1], encoding="utf-8"))["scenarios"]["phase_r_automount_false"]
assert s1["attach_request_count"] == 1
assert s1["attach_path"] == "/v1/volumes/900001/actions/attach"
assert s1["attach_body"] == {"server": 900002}
assert "automount" not in s1["attach_body"]
assert s1["volume_delete_count"] == 0
PY

check_case "Scenario 2 (negative mutant automount=true) sends exact body {server:900002, automount:true}" python3 - "$REPORT" <<'PY'
import json, sys
s2 = json.load(open(sys.argv[1], encoding="utf-8"))["scenarios"]["negative_mutant_automount_true"]
assert s2["attach_request_count"] == 1
assert s2["attach_path"] == "/v1/volumes/900001/actions/attach"
assert s2["attach_body"] == {"server": 900002, "automount": True}
assert s2["volume_delete_count"] == 0
PY

check_case "Scenario 3 (automount omitted baseline) matches Scenario 1 wire body {server:900002}" python3 - "$REPORT" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
s1 = data["scenarios"]["phase_r_automount_false"]
s3 = data["scenarios"]["baseline_automount_omitted"]
assert s3["attach_request_count"] == 1
assert s3["attach_body"] == {"server": 900002}
assert s3["attach_body"] == s1["attach_body"]
assert s3["volume_delete_count"] == 0
PY

check_case "Scenario 4 (Phase F attachment destroy) sends 1 POST /actions/detach and 0 DELETE /v1/volumes/*" python3 - "$REPORT" <<'PY'
import json, sys
s4 = json.load(open(sys.argv[1], encoding="utf-8"))["scenarios"]["phase_f_attachment_destroy"]
assert s4["detach_request_count"] == 1
assert s4["detach_path"] == "/v1/volumes/900001/actions/detach"
assert s4["volume_delete_count"] == 0
PY

check_case "report contains zero Authorization tokens or dummy 64-zero token strings" python3 - "$REPORT" <<'PY'
import sys
raw = open(sys.argv[1], encoding="utf-8").read()
assert ("0" * 64) not in raw
assert "Bearer " not in raw
PY

check_case "standalone --grade-report exits 0 on valid report" python3 "$HARNESS" --grade-report "$REPORT" >/dev/null 2>&1

echo "=== 2. Fail-closed report grading mutants (10 cmp-verified mutants) ==="
run_mutant() {
  local label="$1"
  local py_patch="$2"
  local mut_file="$TMPD/mut-${label}.json"
  python3 - "$REPORT" "$mut_file" "$py_patch" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
exec(sys.argv[3], {"data": data})
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2, sort_keys=True)
PY
  CASES=$((CASES + 1))
  if cmp -s "$REPORT" "$mut_file"; then
    fail "mutant $label did not differ from baseline report"
    return
  fi
  if python3 "$HARNESS" --grade-report "$mut_file" >/dev/null 2>&1; then
    fail "mutant $label unexpectedly passed --grade-report"
  else
    pass "mutant $label rejected by --grade-report"
  fi
}

run_mutant "m1-automount-true-on-false" 'data["scenarios"]["phase_r_automount_false"]["attach_body"]["automount"] = True'
run_mutant "m2-missing-mutant-automount-true" 'data["scenarios"]["negative_mutant_automount_true"]["attach_body"].pop("automount", None)'
run_mutant "m3-baseline-automount-true" 'data["scenarios"]["baseline_automount_omitted"]["attach_body"]["automount"] = True'
run_mutant "m4-destroy-volume-delete" 'data["scenarios"]["phase_f_attachment_destroy"]["volume_delete_count"] = 1'
run_mutant "m5-destroy-zero-detach" 'data["scenarios"]["phase_f_attachment_destroy"]["detach_request_count"] = 0'
run_mutant "m6-empty-lockfile-hashes" 'data["lockfile_pin"]["hashes"] = []'
run_mutant "m7-non-loopback-endpoint" 'data["endpoint_host"] = "api.hetzner.cloud"'
run_mutant "m8-missing-phase-r-gate-check" 'data["repo_cross_checks"]["phase_r_gate_enforces_automount_false"] = False'
run_mutant "m9-bearer-leak-in-report" 'data["scenarios"]["phase_r_automount_false"]["captured_requests"][0]["headers"] = {"authorization": "Bearer leaked"}'
run_mutant "m10-invalid-provider-sha" 'data["provider_binary_sha256"] = "not-a-sha"'

echo "=== 3. Public-repo hygiene & ratchet invariants ==="
FORBIDDEN_KEY="\"web-""1\""
check_case "zero literal double-quoted web-1 key in harness" bash -c "! grep -qF '$FORBIDDEN_KEY' '$HARNESS'"
check_case "zero literal double-quoted web-1 key in test suite" bash -c "! grep -qF '$FORBIDDEN_KEY' '$SCRIPT_DIR/test-web1-ac2-wire-proof.sh'"
check_case "harness uses tempfile.TemporaryDirectory for cleanup (lint-trap-tempfile-ownership)" grep -q 'TemporaryDirectory' "$HARNESS"

echo ""
echo "test-web1-ac2-wire-proof: PASS=$PASS FAIL=$FAIL CASES=$CASES"
if [[ "$FAIL" -ne 0 ]]; then
  exit 1
fi
