#!/usr/bin/env bash
# Structural + PyYAML + cmp-verified mutation suite for .github/workflows/web1-host-quiesce.yml
# (Ref #14081, Vehicle #2, AP-024 credential/step separation, manual-only workflow_dispatch).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
WF_FILE="$REPO_ROOT/.github/workflows/web1-host-quiesce.yml"

# Canonical copy of plugins/soleur/test/test-helpers.sh assert_fixture_dir (#7652).
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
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
  printf 'test-web1-host-quiesce-workflow: FAIL (instrument self-test failed)\n' >&2
  exit 1
fi
PASS=$_st_p; FAIL=$_st_f

TMPD="$(mktemp -d)"
assert_fixture_dir "$TMPD"
_whqw_floor() {
  local rc="${_whqw_rc:-0}"
  assert_fixture_dir "$TMPD"
  rm -rf -- "$TMPD"
  MIN_CASES=24
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -ne "$CASES" ]]; then
    printf 'test-web1-host-quiesce-workflow: FAIL (counter conservation violated: PASS=%d FAIL=%d CASES=%d)\n' "$PASS" "$FAIL" "$CASES" >&2
    exit 1
  fi
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -lt "$MIN_CASES" ]]; then
    printf 'test-web1-host-quiesce-workflow: FAIL (only %d assertions ran; floor %d)\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
    exit 1
  fi
}
trap '_whqw_rc=$?; _whqw_floor' EXIT

cat > "$TMPD/check_wf.py" <<'PY'
import re
import sys
import yaml

wf_path = sys.argv[1]
with open(wf_path, "r", encoding="utf-8") as fh:
    raw = fh.read()

if len(raw.encode("utf-8")) > 490000:
    sys.exit("workflow exceeds 490,000 byte ceiling")

data = yaml.safe_load(raw)
if not isinstance(data, dict):
    sys.exit("workflow must parse to a YAML mapping")

def code_lines(run_str: str) -> list[str]:
    return [ln.strip() for ln in str(run_str or "").splitlines() if ln.strip() and not ln.strip().startswith("#")]

def step_by_id(job: dict, sid: str) -> dict:
    matches = [s for s in job.get("steps", []) if s.get("id") == sid]
    if len(matches) != 1:
        sys.exit(f"expected exactly 1 step with id={sid!r}, got {len(matches)}")
    return matches[0]

def require_code_patterns(lines: list[str], label: str, patterns: tuple[tuple[str, str], ...]) -> None:
    joined = "\n".join(lines)
    for pat, desc in patterns:
        if not re.search(pat, joined, re.MULTILINE):
            sys.exit(f"{label} missing required {desc} (pattern={pat!r})")

# 1. Trigger must be workflow_dispatch ONLY
on_blk = data.get("on", data.get(True))
if not isinstance(on_blk, dict) or set(on_blk.keys()) != {"workflow_dispatch"}:
    sys.exit(f"trigger must be workflow_dispatch only, got {list(on_blk.keys()) if isinstance(on_blk, dict) else on_blk!r}")

inputs = on_blk["workflow_dispatch"].get("inputs", {})
want_inputs = {
    "mode", "manifest_json", "confirm_manifest_sha256",
    "b2_evidence_json", "quiesce_evidence_json", "reason",
}
if set(inputs.keys()) != want_inputs:
    sys.exit(f"workflow_dispatch inputs mismatch: got {sorted(inputs.keys())}")
if inputs["mode"].get("options") != ["preview", "verify"] or inputs["mode"].get("default") != "preview":
    sys.exit(f"mode options/default mismatch: {inputs['mode']!r}")

# 2. #13854 hygiene: no workflow-level defaults:, no workflow-level concurrency, read-only top-level permissions
if "defaults" in data:
    sys.exit("workflow-level defaults: is forbidden (#13854)")
if "concurrency" in data:
    sys.exit("workflow-level concurrency is forbidden (use per-run job concurrency)")
if data.get("permissions") != {"contents": "read"}:
    sys.exit(f"top-level permissions must be contents:read only, got {data.get('permissions')!r}")

# 3. Jobs must be exactly preview + verify (AP-024 read-only separation)
jobs = data.get("jobs", {})
if set(jobs.keys()) != {"preview", "verify"}:
    sys.exit(f"jobs must be exactly preview and verify, got {sorted(jobs.keys())}")

# 4. Forbidden patterns across the ENTIRE workflow (non-destructive, zero Terraform, zero SSH/TOFU, zero write creds)
whole_yaml = yaml.safe_dump(data)
forbidden_tokens = [
    ("terraform ", "terraform command"),
    ("infra-credentials", "Tier-B infra-credentials action"),
    ("cf-tunnel-ssh-bridge", "SSH tunnel bridge"),
    ("DOPPLER_TOKEN", "Doppler token"),
    ("ssh-" + "keyscan", "CI keyscan (TOFU)"),
    ("upload-artifact", "workflow artifact upload"),
    ("terraform-apply-web-platform-host", "shared R2 concurrency group"),
    ("web-1-swap", "web-1-swap concurrency group"),
]
for tok, desc in forbidden_tokens:
    if tok in whole_yaml:
        sys.exit(f"forbidden {desc} ({tok!r}) found in non-destructive quiesce workflow")
if re.search(r"per_page=10(?![0-9])", whole_yaml):
    sys.exit("forbidden per_page=10 pagination found (must use per_page=100)")

# 5. preview job (AP-024 credential-free read-only)
preview = jobs["preview"]
if "environment" in preview:
    sys.exit("AP-024 violation: preview job must NOT declare environment:")
if preview.get("permissions") != {"contents": "read"}:
    sys.exit(f"AP-024 violation: preview permissions must be contents:read only, got {preview.get('permissions')!r}")
prev_conc = preview.get("concurrency")
if not isinstance(prev_conc, dict) or "github.run_id" not in str(prev_conc.get("group", "")) or prev_conc.get("cancel-in-progress") is not False:
    sys.exit(f"preview concurrency must be per-run with cancel-in-progress=false, got {prev_conc!r}")
if "secrets." in yaml.safe_dump(preview):
    sys.exit("AP-024 violation: preview job must hold zero secrets")

prev_checkout = preview.get("steps", [{}])[0]
if prev_checkout.get("uses") != "actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5" or prev_checkout.get("with", {}).get("persist-credentials") is not False:
    sys.exit("preview must use pinned actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 with persist-credentials: false")

prev_grade = step_by_id(preview, "grade")
require_code_patterns(
    code_lines(prev_grade.get("run", "")),
    "preview.grade",
    (
        (r'case "\$-" in \*x\*\)', "xtrace refusal"),
        (r"set -euo pipefail", "strict shell mode"),
        (r"umask 077", "umask 077"),
        (r"command-manifest\.py\s+grade\b", "command-manifest.py grade call"),
        (r"--phase\s+Q4\b", "--phase Q4 pin"),
        (r"--expected-kind\s+host_quiesce\b", "--expected-kind host_quiesce pin"),
        (r"--evidence-file\b", "--evidence-file binding"),
        (r"RUNNER_TEMP", "RUNNER_TEMP scratch location"),
        (r"shred -u", "preview scratch shredding"),
        (r"web1-quiesce-gate\.sh", "web1-quiesce-gate.sh source"),
        (r"web1_quiesce_grade_q4_bundle", "Q4 bundle grader invocation"),
        (r"VERDICT=HOLD", "fail-closed HOLD verdict emission"),
    ),
)

# 6. verify job (AP-024 independently reviewer-gated read-only)
verify = jobs["verify"]
if verify.get("needs") != ["preview"]:
    sys.exit(f"verify must depend on [preview], got {verify.get('needs')!r}")
verify_if = str(verify.get("if", ""))
for needle in ("github.event_name == 'workflow_dispatch'", "inputs.mode == 'verify'", "needs.preview.outputs.verdict == 'PASS'"):
    if needle not in verify_if:
        sys.exit(f"verify.if missing {needle!r}: {verify_if!r}")
if verify.get("environment") != "web-platform-infra-apply":
    sys.exit(f"verify environment must be web-platform-infra-apply, got {verify.get('environment')!r}")
want_verify_perms = {"contents": "read", "pull-requests": "read", "actions": "read"}
if verify.get("permissions") != want_verify_perms:
    sys.exit(f"verify permissions must be strictly read-only {want_verify_perms!r}, got {verify.get('permissions')!r}")
if "secrets." in yaml.safe_dump(verify):
    sys.exit("AP-024 violation: read-only verify job must not reference secrets.* (use read-only github.token only)")
ver_conc = verify.get("concurrency")
if not isinstance(ver_conc, dict) or "github.run_id" not in str(ver_conc.get("group", "")) or ver_conc.get("cancel-in-progress") is not False:
    sys.exit(f"verify concurrency must be per-run with cancel-in-progress=false, got {ver_conc!r}")

ver_gate = step_by_id(verify, "verify_manifest")
ver_gate_lines = code_lines(ver_gate.get("run", ""))
require_code_patterns(
    ver_gate_lines,
    "verify.verify_manifest",
    (
        (r'case "\$-" in \*x\*\)', "xtrace refusal"),
        (r"refs/heads/main", "refs/heads/main guard"),
        (r'RUN_ATTEMPT.*!=.*["\x27]?1', "run_attempt == 1 guard"),
        (r"CONFIRM_MANIFEST_SHA256", "verbatim confirm_manifest_sha256 check"),
        (r"PREVIEW_RUN_ID", "preview_run_id binding"),
        (r"command-manifest\.py\s+grade\b", "independent command-manifest.py grade"),
        (r"--phase\s+Q4\b", "--phase Q4 pin"),
        (r"--expected-kind\s+host_quiesce\b", "--expected-kind host_quiesce pin"),
        (r"--evidence-file\b", "--evidence-file binding"),
    ),
)
wd_idx = next((i for i, l in enumerate(ver_gate_lines) if "work_dir=" in l), -1)
gr_idx = next((i for i, l in enumerate(ver_gate_lines) if "command-manifest.py grade" in l), -1)
if wd_idx < 0 or gr_idx < 0 or wd_idx >= gr_idx:
    sys.exit("verify.verify_manifest must emit work_dir before command-manifest.py grade")

ver_api = step_by_id(verify, "verify_containment")
require_code_patterns(
    code_lines(ver_api.get("run", "")),
    "verify.verify_containment",
    (
        (r'case "\$-" in \*x\*\)', "xtrace refusal"),
        (r"gh api\b", "read-only gh api containment check"),
        (r"web-platform-release\.yml", "release workflow exclusion check"),
        (r"workflow_run", "workflow_run event arm check"),
        (r"workflow_dispatch", "workflow_dispatch event arm check"),
        (r"apply-web-platform-infra\.yml", "apply workflow exclusion check"),
        (r"per_page=100", "per_page=100 pagination"),
        (r"web1_quiesce_verify_live_freeze_containment", "live freeze containment verifier"),
        (r"web1_quiesce_grade_q4_bundle", "Q4 bundle grader with live runs"),
    ),
)

cleanup = step_by_id(verify, "cleanup_and_verdict")
if "always()" not in str(cleanup.get("if", "")):
    sys.exit("cleanup_and_verdict step must have if: always()")
require_code_patterns(
    code_lines(cleanup.get("run", "")),
    "verify.cleanup_and_verdict",
    (
        (r"shred|rm -rf", "temp file shred/removal"),
        (r"VERDICT=", "final machine-parseable VERDICT line"),
    ),
)

print("OK")
PY

if [[ ! -r "$WF_FILE" ]]; then
  printf 'test-web1-host-quiesce-workflow: FAIL (workflow missing at %s)\n' "$WF_FILE" >&2
  exit 1
fi

echo "=== 1. Baseline structural verification ==="
CASES=$((CASES + 1))
rc=0
out=$(python3 -I "$TMPD/check_wf.py" "$WF_FILE" 2>&1) || rc=$?
if [[ "$rc" -eq 0 && "$out" == "OK" ]]; then
  pass "HQW-1a: web1-host-quiesce.yml passes all AP-024, trigger, read-only, and Q4 checks"
else
  fail "HQW-1a: baseline workflow check failed (rc=$rc out='$out')"
fi

echo "=== 2. Must-PASS non-canonical benign step addition ==="
python3 -I - "$WF_FILE" "$TMPD/wf_benign.yml" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
d["jobs"]["preview"]["steps"].append({"name": "Benign diagnostic echo", "run": "echo preview-diagnostic-ok"})
yaml.safe_dump(d, open(sys.argv[2], "w", encoding="utf-8"), sort_keys=False)
PY
CASES=$((CASES + 1))
rc=0
out=$(python3 -I "$TMPD/check_wf.py" "$TMPD/wf_benign.yml" 2>&1) || rc=$?
if [[ "$rc" -eq 0 && "$out" == "OK" ]]; then
  pass "HQW-1b (must-PASS non-canonical): benign read-only echo step in preview passes"
else
  fail "HQW-1b: benign step unexpectedly failed (rc=$rc out='$out')"
fi

run_mutant() {
  local label="$1" want="$2" py_code="$3"
  local mut_file="$TMPD/mut_${CASES}.yml"
  assert_fixture_dir "$mut_file"
  python3 -I - "$WF_FILE" "$mut_file" "$py_code" <<'PY'
import sys, yaml
with open(sys.argv[1], "r", encoding="utf-8") as fh:
    raw = fh.read()
d = yaml.safe_load(raw)
ns = {"d": d, "raw": raw}
exec(sys.argv[3], ns)
if "out_raw" in ns:
    open(sys.argv[2], "w", encoding="utf-8").write(ns["out_raw"])
else:
    yaml.safe_dump(ns["d"], open(sys.argv[2], "w", encoding="utf-8"), sort_keys=False)
PY
  CASES=$((CASES + 1))
  if cmp -s "$WF_FILE" "$mut_file"; then
    fail "$label (mutant did not alter workflow)"
    return
  fi
  local rc=0 out=""
  out=$(python3 -I "$TMPD/check_wf.py" "$mut_file" 2>&1) || rc=$?
  if [[ "$rc" -ne 0 && "$out" == *"$want"* ]]; then
    pass "$label"
  else
    fail "$label (want rc!=0 + '$want', got rc=$rc out='$out')"
  fi
}

echo "=== 3. cmp-verified workflow mutation battery ==="
run_mutant "HQW-M01: adding push trigger rejected" "workflow_dispatch only" 'onk = "on" if "on" in d else True; d[onk]["push"] = {"branches": ["main"]}'
run_mutant "HQW-M02: adding schedule trigger rejected" "workflow_dispatch only" 'onk = "on" if "on" in d else True; d[onk]["schedule"] = [{"cron": "0 0 * * *"}]'
run_mutant "HQW-M03: adding pull_request trigger rejected" "workflow_dispatch only" 'onk = "on" if "on" in d else True; d[onk]["pull_request"] = {"branches": ["main"]}'
run_mutant "HQW-M04: adding workflow_run trigger rejected" "workflow_dispatch only" 'onk = "on" if "on" in d else True; d[onk]["workflow_run"] = {"workflows": ["CI"], "types": ["completed"]}'
run_mutant "HQW-M05: adding workflow-level defaults rejected (#13854)" "defaults:" 'd["defaults"] = {"run": {"shell": "bash"}}'
run_mutant "HQW-M06: adding workflow-level concurrency rejected" "workflow-level concurrency" 'd["concurrency"] = {"group": "shared"}'
run_mutant "HQW-M07: adding environment to preview rejected (AP-024)" "preview job must NOT declare environment" 'd["jobs"]["preview"]["environment"] = "web-platform-infra-apply"'
run_mutant "HQW-M08: adding contents:write to preview rejected (AP-024)" "preview permissions" 'd["jobs"]["preview"]["permissions"]["contents"] = "write"'
# shellcheck disable=SC2016
run_mutant "HQW-M09: adding secrets ref to preview rejected (AP-024)" "zero secrets" 'd["jobs"]["preview"]["steps"][-1]["env"]["LEAK"] = "${{ secrets.FAKE }}"'
run_mutant "HQW-M10: changing verify environment rejected" "web-platform-infra-apply" 'd["jobs"]["verify"]["environment"] = "dev"'
run_mutant "HQW-M11: granting actions:write to verify rejected" "strictly read-only" 'd["jobs"]["verify"]["permissions"]["actions"] = "write"'
# shellcheck disable=SC2016
run_mutant "HQW-M12: adding secrets ref to verify rejected (AP-024)" "must not reference secrets" 'd["jobs"]["verify"]["steps"][-1]["env"] = {"LEAK": "${{ secrets.FAKE }}"}'
run_mutant "HQW-M13: injecting terraform command rejected" "terraform command" 'd["jobs"]["verify"]["steps"].append({"name": "bad", "run": "terraform " + "apply"})'
run_mutant "HQW-M14: injecting infra-credentials rejected" "infra-credentials" 'd["jobs"]["verify"]["steps"].append({"name": "bad", "uses": "./.github/actions/infra-credentials"})'
run_mutant "HQW-M15: injecting keyscan rejected (TOFU)" "CI keyscan" 'd["jobs"]["verify"]["steps"].append({"name": "bad", "run": "ssh-" + "keyscan 203.0.113.10"})'
run_mutant "HQW-M16: injecting cf-tunnel-ssh-bridge rejected" "SSH tunnel bridge" 'd["jobs"]["verify"]["steps"].append({"name": "bad", "uses": "./.github/actions/cf-tunnel-ssh-bridge"})'
run_mutant "HQW-M17: sharing R2 concurrency group rejected" "shared R2 concurrency group" 'd["jobs"]["verify"]["concurrency"]["group"] = "terraform-apply-web-platform-host"'
run_mutant "HQW-M18: weakening --expected-kind host_quiesce in preview rejected" "--expected-kind host_quiesce" 'd["jobs"]["preview"]["steps"][-1]["run"] = d["jobs"]["preview"]["steps"][-1]["run"].replace("--expected-kind host_quiesce", "--expected-kind readback_verify")'
run_mutant "HQW-M19: removing refs/heads/main guard in verify rejected" "refs/heads/main" 'out_raw = raw.replace("refs/heads/main", "refs/heads/other")'
run_mutant "HQW-M20: removing if: always() on cleanup step rejected" "if: always()" 'd["jobs"]["verify"]["steps"][-1]["if"] = "success()"'
run_mutant "HQW-M21: downgrading per_page=100 to per_page=10 rejected" "per_page=10" 'out_raw = raw.replace("per_page=100", "per_page=10")'
run_mutant "HQW-M22: removing live freeze containment verifier rejected" "web1_quiesce_verify_live_freeze_containment" 'out_raw = raw.replace("web1_quiesce_verify_live_freeze_containment", "true # bypassed")'

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL CASES=$CASES ==="
if (( FAIL > 0 )); then
  exit 1
fi
