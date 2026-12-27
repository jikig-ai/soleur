#!/usr/bin/env bash
# Live lockfile-pinned hetznercloud/hcloud v1.63.0 loopback HCLOUD_ENDPOINT wire-capture suite
# (scripts/web1-ac2-hcloud-wire-proof.py, Ref #14081, CTO Rulings 2026-12-27 Items 1-3).
#
# Requires terraform on PATH (wired into .github/workflows/infra-validation.yml
# deploy-script-tests-fixed after setup-terraform; fails closed if terraform is absent).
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
  printf 'test-web1-ac2-wire-proof-live: FAIL (instrument self-test failed)\n' >&2
  exit 1
fi
PASS=$_st_p; FAIL=$_st_f

TMPD="$(mktemp -d)"
assert_fixture_dir "$TMPD"
_ac2_live_floor() {
  local rc="${_ac2_live_rc:-0}"
  assert_fixture_dir "$TMPD"
  rm -rf -- "$TMPD"
  MIN_CASES=11
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -ne "$CASES" ]]; then
    printf 'test-web1-ac2-wire-proof-live: FAIL (counter conservation violated: PASS=%d FAIL=%d CASES=%d)\n' "$PASS" "$FAIL" "$CASES" >&2
    exit 1
  fi
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -lt "$MIN_CASES" ]]; then
    printf 'test-web1-ac2-wire-proof-live: FAIL (only %d assertions ran; floor %d)\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
    exit 1
  fi
}
trap '_ac2_live_rc=$?; _ac2_live_floor' EXIT

check_case() {
  local name="$1"; shift
  CASES=$((CASES + 1))
  if "$@"; then
    pass "$name"
  else
    fail "$name"
  fi
}

if ! command -v terraform >/dev/null 2>&1; then
  printf 'test-web1-ac2-wire-proof-live: FAIL (terraform binary required on PATH; never silent-skip)\n' >&2
  exit 1
fi

REPORT="$TMPD/live-report.json"
STDOUT_LOG="$TMPD/harness.stdout"
STDERR_LOG="$TMPD/harness.stderr"

echo "=== Live loopback HCLOUD_ENDPOINT wire-capture execution (pinned v1.63.0) ==="
RUN_RC=0
python3 "$HARNESS" --repo-root "$REPO_ROOT" --output-json "$REPORT" >"$STDOUT_LOG" 2>"$STDERR_LOG" || RUN_RC=$?
if [[ "$RUN_RC" -ne 0 ]]; then
  echo "--- harness stderr ---" >&2
  cat "$STDERR_LOG" >&2 || true
  printf 'test-web1-ac2-wire-proof-live: FAIL (harness exited rc=%d)\n' "$RUN_RC" >&2
  exit 1
fi

check_case "harness exits 0 on pinned hetznercloud/hcloud v1.63.0 loopback capture" test "$RUN_RC" -eq 0
check_case "stdout emits VERDICT=PASS mode=capture" grep -qE '^VERDICT=PASS mode=capture\b' "$STDOUT_LOG"
check_case "report file exists and is non-empty" test -s "$REPORT"

check_case "report metadata, lockfile version 1.63.0, hashes, and 64-hex binary sha256" python3 - "$REPORT" <<'PY'
import json, re, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
assert data["schema_version"] == "soleur.ac2_provider_wire_proof.v1"
assert data["verdict"] == "PASS"
assert data["endpoint_host"] == "127.0.0.1"
assert data["synthetic_volume_id"] == 900001
assert data["synthetic_server_id"] == 900002
assert data["lockfile_pin"]["provider"] == "registry.terraform.io/hetznercloud/hcloud"
assert data["lockfile_pin"]["version"] == "1.63.0"
assert len(data["lockfile_pin"]["hashes"]) >= 1
assert re.fullmatch(r"[0-9a-f]{64}", data["provider_binary_sha256"])
PY

check_case "repo cross-checks all true (attachment, prevent_destroy, no automount=true, Phase R gate)" python3 - "$REPORT" <<'PY'
import json, sys
rc = json.load(open(sys.argv[1], encoding="utf-8"))["repo_cross_checks"]
assert rc == {
    "workspaces_luks_attachment_present": True,
    "workspaces_luks_prevent_destroy": True,
    "workspaces_luks_no_automount_true": True,
    "phase_r_gate_enforces_automount_false": True,
}
PY

check_case "Scenario 1 (automount=false) sends POST /v1/volumes/900001/actions/attach with exact body {server:900002}" python3 - "$REPORT" <<'PY'
import json, sys
s1 = json.load(open(sys.argv[1], encoding="utf-8"))["scenarios"]["phase_r_automount_false"]
assert s1["attach_request_count"] == 1
assert s1["detach_request_count"] == 0
assert s1["attach_path"] == "/v1/volumes/900001/actions/attach"
assert s1["attach_body"] == {"server": 900002}
assert "automount" not in s1["attach_body"]
assert s1["volume_delete_count"] == 0
PY

check_case "Scenario 2 (negative mutant automount=true) sends exact body {server:900002, automount:true}" python3 - "$REPORT" <<'PY'
import json, sys
s2 = json.load(open(sys.argv[1], encoding="utf-8"))["scenarios"]["negative_mutant_automount_true"]
assert s2["attach_request_count"] == 1
assert s2["detach_request_count"] == 0
assert s2["attach_path"] == "/v1/volumes/900001/actions/attach"
assert s2["attach_body"] == {"server": 900002, "automount": True}
assert type(s2["attach_body"]["automount"]) is bool
assert s2["volume_delete_count"] == 0
PY

check_case "Scenario 3 (automount omitted baseline) matches Scenario 1 wire body {server:900002}" python3 - "$REPORT" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
s1 = data["scenarios"]["phase_r_automount_false"]
s3 = data["scenarios"]["baseline_automount_omitted"]
assert s3["attach_request_count"] == 1
assert s3["detach_request_count"] == 0
assert s3["attach_path"] == "/v1/volumes/900001/actions/attach"
assert s3["attach_body"] == {"server": 900002}
assert s3["attach_body"] == s1["attach_body"]
assert s3["volume_delete_count"] == 0
PY

check_case "Scenario 4 (Phase F attachment destroy) sends 1 POST /actions/detach, 0 attach, and 0 DELETE /v1/volumes/*" python3 - "$REPORT" <<'PY'
import json, sys
s4 = json.load(open(sys.argv[1], encoding="utf-8"))["scenarios"]["phase_f_attachment_destroy"]
assert s4["attach_request_count"] == 0
assert s4["detach_request_count"] == 1
assert s4["detach_path"] == "/v1/volumes/900001/actions/detach"
assert s4["volume_delete_count"] == 0
PY

check_case "report contains zero Authorization tokens or dummy 64-zero token strings" python3 - "$REPORT" <<'PY'
import re, sys
raw = open(sys.argv[1], encoding="utf-8").read()
assert ("0" * 64) not in raw
assert not re.search(r"\bbearer\s+", raw, re.IGNORECASE)
PY

check_case "standalone --grade-report exits 0 with VERDICT=PASS on live-captured report" bash -c 'out="$(python3 "$1" --grade-report "$2")" && grep -qE "^VERDICT=PASS\b" <<<"$out"' _ "$HARNESS" "$REPORT"

echo ""
echo "test-web1-ac2-wire-proof-live: PASS=$PASS FAIL=$FAIL CASES=$CASES"
if [[ "$FAIL" -ne 0 ]]; then
  exit 1
fi
