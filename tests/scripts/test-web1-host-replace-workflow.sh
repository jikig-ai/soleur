#!/usr/bin/env bash
# Structural + PyYAML + cmp-verified mutation + real-step behavioral suite for
# .github/workflows/web1-host-replace.yml (Ref #14081, Gate G4 PR-2, AP-024).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
WF_FILE="$REPO_ROOT/.github/workflows/web1-host-replace.yml"
CM_PY="$REPO_ROOT/scripts/lib/command-manifest.py"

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
  printf 'test-web1-host-replace-workflow: FAIL (instrument self-test failed)\n' >&2
  exit 1
fi
PASS=$_st_p; FAIL=$_st_f

TMPD="$(mktemp -d)"
assert_fixture_dir "$TMPD"
_whrw_floor() {
  local rc="${_whrw_rc:-0}"
  assert_fixture_dir "$TMPD"
  rm -rf -- "$TMPD"
  MIN_CASES=72
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -ne "$CASES" ]]; then
    printf 'test-web1-host-replace-workflow: FAIL (counter conservation violated: PASS=%d FAIL=%d CASES=%d)\n' "$PASS" "$FAIL" "$CASES" >&2
    exit 1
  fi
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -lt "$MIN_CASES" ]]; then
    printf 'test-web1-host-replace-workflow: FAIL (only %d assertions ran; floor %d)\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
    exit 1
  fi
}
trap '_whrw_rc=$?; _whrw_floor' EXIT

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

def strip_inline_comment(line: str) -> str:
    in_sq = False
    in_dq = False
    escaped = False
    for i, ch in enumerate(line):
        if escaped:
            escaped = False
            continue
        if in_sq:
            if ch == "'":
                in_sq = False
            continue
        if in_dq:
            if ch == "\\":
                escaped = True
            elif ch == '"':
                in_dq = False
            continue
        if ch == "\\":
            escaped = True
        elif ch == "'":
            in_sq = True
        elif ch == '"':
            in_dq = True
        elif ch == "#" and (i == 0 or line[i - 1].isspace()):
            return line[:i]
    return line

def code_lines(run_str: str) -> list[str]:
    out = []
    for raw_ln in str(run_str or "").splitlines():
        cleaned = strip_inline_comment(raw_ln).strip()
        if cleaned:
            out.append(cleaned)
    return out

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

# 1. Trigger must be workflow_dispatch ONLY, with <= 10 inputs
on_blk = data.get("on", data.get(True))
if not isinstance(on_blk, dict) or set(on_blk.keys()) != {"workflow_dispatch"}:
    sys.exit(f"trigger must be workflow_dispatch only, got {list(on_blk.keys()) if isinstance(on_blk, dict) else on_blk!r}")

inputs = on_blk["workflow_dispatch"].get("inputs", {})
want_inputs = {
    "phase", "gate_mode", "mode", "manifest_json", "confirm_manifest_sha256",
    "plan_json", "evidence_json", "attestation_json", "gate_input_json", "reason",
}
if len(inputs) > 10:
    sys.exit(f"workflow_dispatch exceeds GitHub Actions 10-input cap: {len(inputs)}")
if set(inputs.keys()) != want_inputs:
    sys.exit(f"workflow_dispatch inputs mismatch: got {sorted(inputs.keys())}")
want_phases = [
    "F", "R", "IDENTITY_ATTEST", "VERIFY", "APEX_UPDATE",
    "DEPLOY_FAILBACK", "FINAL_RELEASE", "POST_RELEASE_VERIFY", "UNPAUSE",
]
if inputs["phase"].get("options") != want_phases:
    sys.exit(f"phase options mismatch: {inputs['phase'].get('options')!r}")
if "LISTENER_HANDOFF" in (inputs["phase"].get("options") or []):
    sys.exit("LISTENER_HANDOFF must remain excluded until Gate G7")
if inputs["gate_mode"].get("options") != ["standard", "absent_create_recovery", "recovery_classify"] or inputs["gate_mode"].get("default") != "standard":
    sys.exit(f"gate_mode options/default mismatch: {inputs['gate_mode']!r}")
if inputs["mode"].get("options") != ["preview", "verify"] or inputs["mode"].get("default") != "preview":
    sys.exit(f"mode options/default mismatch: {inputs['mode']!r}")

# 2. #13854 hygiene
if "defaults" in data:
    sys.exit("workflow-level defaults: is forbidden (#13854)")
if "concurrency" in data:
    sys.exit("workflow-level concurrency is forbidden (use per-run job concurrency)")
if data.get("permissions") != {"contents": "read"}:
    sys.exit(f"top-level permissions must be contents:read only, got {data.get('permissions')!r}")

# 3. Jobs must be exactly preview + verify
jobs = data.get("jobs", {})
if set(jobs.keys()) != {"preview", "verify"}:
    sys.exit(f"jobs must be exactly preview and verify, got {sorted(jobs.keys())}")

# 4. Forbidden patterns across the ENTIRE workflow
whole_yaml = yaml.safe_dump(data)
forbidden_tokens = [
    ("terraform ", "terraform command"),
    ("infra-credentials", "Tier-B infra-credentials action"),
    ("cf-tunnel-ssh-bridge", "SSH tunnel bridge"),
    ("DOPPLER_TOKEN", "Doppler token"),
    ("HCLOUD_TOKEN", "Hetzner API token"),
    ("ssh-" + "keyscan", "CI keyscan (TOFU)"),
    ("upload-artifact", "workflow artifact upload"),
    ("terraform-apply-web-platform-host", "shared R2 concurrency group"),
    ("web-1-swap", "web-1-swap concurrency group"),
]
for tok, desc in forbidden_tokens:
    if tok in whole_yaml:
        sys.exit(f"forbidden {desc} ({tok!r}) found in read-only replace verification workflow")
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

phase_case_patterns = (
    (r'^\s*F\|R\)\s*\n\s*expected_kind="terraform_saved_plan_apply"', "F|R case arm"),
    (r'^\s*APEX_UPDATE\|DEPLOY_FAILBACK\)\s*\n\s*expected_kind="terraform_saved_plan_apply"\s*\n\s*needs_attestation=1', "APEX_UPDATE|DEPLOY_FAILBACK case arm"),
    (r'^\s*IDENTITY_ATTEST\|VERIFY\|FINAL_RELEASE\|POST_RELEASE_VERIFY\|UNPAUSE\)\s*\n\s*expected_kind="readback_verify"\s*\n\s*needs_attestation=1', "readback_verify post-create case arm"),
)

prev_grade = step_by_id(preview, "grade")
prev_grade_lines = code_lines(prev_grade.get("run", ""))
require_code_patterns(
    prev_grade_lines,
    "preview.grade",
    phase_case_patterns + (
        (r'^\s*case "\$-" in \*x\*\)', "xtrace refusal"),
        (r"^\s*set -euo pipefail\b", "strict shell mode"),
        (r"^\s*umask 077\b", "umask 077"),
        (r'^\s*work="\$\(mktemp -d "\$\{RUNNER_TEMP\}/', "RUNNER_TEMP scratch location"),
        (r"python3 -I scripts/lib/command-manifest\.py grade\b", "command-manifest.py grade call"),
        (r"^\s*--expected-kind \"\$expected_kind\"", "--expected-kind pin"),
        (r'^\s*--evidence-file "\$work/evidence\.json"', "--evidence-file binding"),
        (r"^\s*trap .*shred -u.*EXIT\b", "preview scratch shredding"),
        (r"^\s*(source|\.) tests/scripts/lib/plan-gate-preamble\.sh\b", "plan-gate-preamble.sh source"),
        (r"^\s*(source|\.) tests/scripts/lib/web-host-replace-gate\.sh\b", "web-host-replace-gate.sh source"),
        (r"^\s*(source|\.) tests/scripts/lib/web-host-birth-gate\.sh\b", "web-host-birth-gate.sh source"),
        (r'phase_f_old_server_id_mismatch', "Phase F old_server_id cross-binding"),
        (r'web1_replace_gate_phase_f "\$work/plan\.json" "\$work/gate_input\.json"', "Phase F gate invocation"),
        (r'web1_replace_gate_phase_r "\$work/plan\.json" "\$work/gate_input\.json"', "Phase R gate invocation"),
        (r'web1_birth_gate_recovery_absent_create "\$work/plan\.json" "\$work/gate_input\.json"', "absent-create recovery gate invocation"),
        (r'web1_recovery_classify "\$work/gate_input\.json"', "recovery classifier invocation"),
        (r'ssh_failback_forbidden', "DEPLOY_FAILBACK semantic plan gate"),
        (r'apex_must_be_proxied_a_record', "APEX_UPDATE semantic plan gate"),
        (r'^\s*echo "VERDICT=HOLD mode=preview phase=\$\{PHASE\}', "fail-closed HOLD verdict emission"),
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
want_verify_outputs = {"verdict", "reason", "manifest_sha256", "run_id"}
if not isinstance(verify.get("outputs"), dict) or set(verify["outputs"].keys()) != want_verify_outputs:
    sys.exit(f"verify.outputs must expose exactly {sorted(want_verify_outputs)}, got {verify.get('outputs')!r}")
if "secrets." in yaml.safe_dump(verify):
    sys.exit("AP-024 violation: read-only verify job must not reference secrets.* (use read-only github.token only)")
ver_conc = verify.get("concurrency")
if not isinstance(ver_conc, dict) or "github.run_id" not in str(ver_conc.get("group", "")) or ver_conc.get("cancel-in-progress") is not False:
    sys.exit(f"verify concurrency must be per-run with cancel-in-progress=false, got {ver_conc!r}")

ver_checkout = verify.get("steps", [{}])[0]
if ver_checkout.get("uses") != "actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5" or ver_checkout.get("with", {}).get("persist-credentials") is not False:
    sys.exit("verify must use pinned actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5 with persist-credentials: false")

ver_gate = step_by_id(verify, "verify_manifest")
ver_gate_lines = code_lines(ver_gate.get("run", ""))
require_code_patterns(
    ver_gate_lines,
    "verify.verify_manifest",
    phase_case_patterns + (
        (r'^\s*case "\$-" in \*x\*\)', "xtrace refusal"),
        (r'^\s*if \[\[ "\$GITHUB_REF_NAME_FULL" != "refs/heads/main" \]\]', "refs/heads/main guard"),
        (r'^\s*if \[\[ "\$RUN_ATTEMPT" != "1" \]\]', "run_attempt == 1 guard"),
        (r'^\s*if \[\[ ! "\$CONFIRM_MANIFEST_SHA256" =~ .* \|\| "\$CONFIRM_MANIFEST_SHA256" != "\$PREVIEW_MANIFEST_SHA256" \]\]', "verbatim confirm_manifest_sha256 check"),
        (r'^\s*if \[\[ "\$PREVIEW_VERDICT" != "PASS" \|\| "\$PREVIEW_RUN_ID" != "\$RUN_ID" \]\]', "preview_run_id binding"),
        (r'python3 -I scripts/lib/command-manifest\.py grade "\$work/manifest\.json"', "independent command-manifest.py grade"),
        (r"^\s*--expected-kind \"\$expected_kind\"", "--expected-kind pin"),
        (r'^\s*--evidence-file "\$work/evidence\.json"', "--evidence-file binding"),
    ),
)
wd_idx = next((i for i, l in enumerate(ver_gate_lines) if "work_dir=" in l), -1)
gr_idx = next((i for i, l in enumerate(ver_gate_lines) if "command-manifest.py grade" in l), -1)
if wd_idx < 0 or gr_idx < 0 or wd_idx >= gr_idx:
    sys.exit("verify.verify_manifest must emit work_dir before command-manifest.py grade")

ver_api = step_by_id(verify, "verify_containment")
ver_api_lines = code_lines(ver_api.get("run", ""))
ver_api_joined = "\n".join(ver_api_lines)
if "// []" in ver_api_joined:
    sys.exit("verify.verify_containment must NOT use fail-open '// []' coercion")
if re.search(r"gh api\b[^\n]*2>/dev/null", ver_api_joined):
    sys.exit("verify.verify_containment must capture gh api stderr instead of 2>/dev/null")
if re.search(r"web-platform-release\.yml/runs\?per_page=", ver_api_joined):
    sys.exit("verify.verify_containment must name explicit event=${EVENT_ARM} on web-platform-release.yml (G8)")
require_code_patterns(
    ver_api_lines,
    "verify.verify_containment",
    (
        (r'^\s*case "\$-" in \*x\*\)', "xtrace refusal"),
        (r'^\s*for EVENT_ARM in push workflow_run workflow_dispatch schedule;', "all 4 release workflow event arms"),
        (r'gh api\s+"repos/\$\{REPO\}/actions/workflows/web-platform-release\.yml/runs\?event=\$\{EVENT_ARM\}&per_page=100"', "arm-named release workflow containment query"),
        (r'gh api\s+"repos/\$\{REPO\}/actions/workflows/apply-web-platform-infra\.yml/runs\?per_page=100"', "unfiltered apply workflow containment query"),
        (r'gh api\s+"repos/\$\{REPO\}/actions/workflows/\$\{WF_NAME\}/runs\?status=\$\{ST\}&per_page=100"', "active status containment query"),
        (r"^\s*(source|\.) tests/scripts/lib/web1-quiesce-gate\.sh\b", "web1-quiesce-gate.sh source"),
        (r'web1_quiesce_verify_live_freeze_containment "\$\{WORK_DIR\}/combined_runs\.json" "\$freeze_started_at"', "live freeze containment verifier"),
        (r'phase_f_old_server_id_mismatch', "verify Phase F old_server_id cross-binding"),
        (r'web1_replace_gate_phase_f "\$\{WORK_DIR\}/plan\.json" "\$\{WORK_DIR\}/gate_input\.json"', "verify Phase F re-gate"),
        (r'web1_replace_gate_phase_r "\$\{WORK_DIR\}/plan\.json" "\$\{WORK_DIR\}/gate_input\.json"', "verify Phase R re-gate"),
        (r'web1_birth_gate_recovery_absent_create "\$\{WORK_DIR\}/plan\.json" "\$\{WORK_DIR\}/gate_input\.json"', "verify absent-create re-gate"),
        (r'web1_recovery_classify "\$\{WORK_DIR\}/gate_input\.json"', "verify recovery classifier re-gate"),
        (r'ssh_failback_forbidden', "verify DEPLOY_FAILBACK semantic plan re-gate"),
        (r'apex_must_be_proxied_a_record', "verify APEX_UPDATE semantic plan re-gate"),
    ),
)

cleanup = step_by_id(verify, "cleanup_and_verdict")
if "always()" not in str(cleanup.get("if", "")):
    sys.exit("cleanup_and_verdict step must have if: always()")
require_code_patterns(
    code_lines(cleanup.get("run", "")),
    "verify.cleanup_and_verdict",
    (
        (r'^\s*find "\$\{WORK_DIR\}" -type f -exec shred -u', "temp file shredding"),
        (r'^\s*rm -rf -- "\$\{WORK_DIR\}"', "temp dir removal"),
        (r'^\s*echo "VERDICT=VERIFIED mode=verify phase=\$\{PHASE\} gate_mode=\$\{GATE_MODE\} run_id=', "final VERDICT=VERIFIED line"),
        (r'^\s*echo "VERDICT=HOLD mode=verify phase=\$\{PHASE\} gate_mode=\$\{GATE_MODE\} reason=', "final VERDICT=HOLD line with reason="),
    ),
)

print("OK")
PY

if [[ ! -r "$WF_FILE" ]]; then
  printf 'test-web1-host-replace-workflow: FAIL (workflow missing at %s)\n' "$WF_FILE" >&2
  exit 1
fi

echo "=== 1. Baseline structural verification ==="
CASES=$((CASES + 1))
rc=0
out=$(python3 -I "$TMPD/check_wf.py" "$WF_FILE" 2>&1) || rc=$?
if [[ "$rc" -eq 0 && "$out" == "OK" ]]; then
  pass "HRW-1a: web1-host-replace.yml passes all AP-024, trigger, read-only, and gate checks"
else
  fail "HRW-1a: baseline workflow check failed (rc=$rc out='$out')"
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
  pass "HRW-1b (must-PASS non-canonical): benign read-only echo step in preview passes"
else
  fail "HRW-1b: benign step unexpectedly failed (rc=$rc out='$out')"
fi

python3 -I - "$WF_FILE" "$TMPD/wf_canonical.yml" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
yaml.safe_dump(d, open(sys.argv[2], "w", encoding="utf-8"), sort_keys=False)
PY

run_mutant() {
  local label="$1" want="$2" py_code="$3"
  local mut_file="$TMPD/mut_${CASES}.yml"
  assert_fixture_dir "$mut_file"
  local mode=""
  mode=$(python3 -I - "$WF_FILE" "$mut_file" "$py_code" <<'PY'
import sys, yaml
with open(sys.argv[1], "r", encoding="utf-8") as fh:
    raw = fh.read()
d = yaml.safe_load(raw)
def step(job, sid):
    for s in d["jobs"][job]["steps"]:
        if s.get("id") == sid:
            return s
    raise KeyError(f"{job}.{sid}")
ns = {"d": d, "raw": raw, "step": step}
exec(sys.argv[3], ns)
if "out_raw" in ns:
    open(sys.argv[2], "w", encoding="utf-8").write(ns["out_raw"])
    print("raw")
else:
    yaml.safe_dump(ns["d"], open(sys.argv[2], "w", encoding="utf-8"), sort_keys=False)
    print("dict")
PY
  )
  CASES=$((CASES + 1))
  local baseline="$TMPD/wf_canonical.yml"
  if [[ "$mode" == "raw" ]]; then
    baseline="$WF_FILE"
  fi
  if cmp -s "$baseline" "$mut_file"; then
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
run_mutant "HRW-M01: adding push trigger rejected" "workflow_dispatch only" 'onk = "on" if "on" in d else True; d[onk]["push"] = {"branches": ["main"]}'
run_mutant "HRW-M02: adding schedule trigger rejected" "workflow_dispatch only" 'onk = "on" if "on" in d else True; d[onk]["schedule"] = [{"cron": "0 0 * * *"}]'
run_mutant "HRW-M03: adding pull_request trigger rejected" "workflow_dispatch only" 'onk = "on" if "on" in d else True; d[onk]["pull_request"] = {"branches": ["main"]}'
run_mutant "HRW-M04: adding workflow_run trigger rejected" "workflow_dispatch only" 'onk = "on" if "on" in d else True; d[onk]["workflow_run"] = {"workflows": ["CI"], "types": ["completed"]}'
run_mutant "HRW-M05: adding workflow-level defaults rejected (#13854)" "defaults:" 'd["defaults"] = {"run": {"shell": "bash"}}'
run_mutant "HRW-M06: adding workflow-level concurrency rejected" "workflow-level concurrency" 'd["concurrency"] = {"group": "shared"}'
run_mutant "HRW-M07: adding environment to preview rejected (AP-024)" "preview job must NOT declare environment" 'd["jobs"]["preview"]["environment"] = "web-platform-infra-apply"'
run_mutant "HRW-M08: adding contents:write to preview rejected (AP-024)" "preview permissions" 'd["jobs"]["preview"]["permissions"]["contents"] = "write"'
# shellcheck disable=SC2016
run_mutant "HRW-M09: adding secrets ref to preview rejected (AP-024)" "zero secrets" 'step("preview", "grade")["env"]["LEAK"] = "${{ secrets.FAKE }}"'
run_mutant "HRW-M10: changing verify environment rejected" "web-platform-infra-apply" 'd["jobs"]["verify"]["environment"] = "dev"'
run_mutant "HRW-M11: granting actions:write to verify rejected" "strictly read-only" 'd["jobs"]["verify"]["permissions"]["actions"] = "write"'
# shellcheck disable=SC2016
run_mutant "HRW-M12: adding secrets ref to verify rejected (AP-024)" "must not reference secrets" 'step("verify", "cleanup_and_verdict")["env"]["LEAK"] = "${{ secrets.FAKE }}"'
run_mutant "HRW-M13: injecting terraform command rejected" "terraform command" 'd["jobs"]["verify"]["steps"].append({"name": "bad", "run": "terraform " + "apply"})'
run_mutant "HRW-M14: injecting infra-credentials rejected" "infra-credentials" 'd["jobs"]["verify"]["steps"].append({"name": "bad", "uses": "./.github/actions/infra-credentials"})'
# shellcheck disable=SC2016
run_mutant "HRW-M15: injecting HCLOUD_TOKEN rejected" "Hetzner API token" 'd["jobs"]["verify"]["steps"].append({"name": "bad", "run": "echo $HCLOUD_TOKEN"})'
run_mutant "HRW-M16: injecting keyscan rejected (TOFU)" "CI keyscan" 'd["jobs"]["verify"]["steps"].append({"name": "bad", "run": "ssh-" + "keyscan 203.0.113.10"})'
run_mutant "HRW-M17: injecting cf-tunnel-ssh-bridge rejected" "SSH tunnel bridge" 'd["jobs"]["verify"]["steps"].append({"name": "bad", "uses": "./.github/actions/cf-tunnel-ssh-bridge"})'
run_mutant "HRW-M18: sharing R2 concurrency group rejected" "shared R2 concurrency group" 'd["jobs"]["verify"]["concurrency"]["group"] = "terraform-apply-web-platform-host"'
run_mutant "HRW-M19: exposing LISTENER_HANDOFF option rejected (Gate G7)" "phase options mismatch" 'onk = "on" if "on" in d else True; d[onk]["workflow_dispatch"]["inputs"]["phase"]["options"].append("LISTENER_HANDOFF")'
run_mutant "HRW-M20: adding 11th workflow_dispatch input rejected" "10-input cap" 'onk = "on" if "on" in d else True; d[onk]["workflow_dispatch"]["inputs"]["extra"] = {"type": "string"}'
run_mutant "HRW-M21: removing refs/heads/main guard in verify rejected" "refs/heads/main" 'out_raw = raw.replace("refs/heads/main", "refs/heads/other")'
run_mutant "HRW-M22: removing if: always() on cleanup step rejected" "if: always()" 'step("verify", "cleanup_and_verdict")["if"] = "success()"'
run_mutant "HRW-M23: downgrading per_page=100 to per_page=10 rejected" "per_page=10" 'out_raw = raw.replace("per_page=100", "per_page=10")'
# shellcheck disable=SC2016
run_mutant "HRW-M24: dropping event= arm on release workflow query rejected (G8)" "explicit event=" 'step("verify", "verify_containment")["run"] = step("verify", "verify_containment")["run"].replace("web-platform-release.yml/runs?event=${EVENT_ARM}&per_page=100", "web-platform-release.yml/runs?per_page=100")'
run_mutant "HRW-M25: re-introducing fail-open // [] coercion rejected" "fail-open" 'step("verify", "verify_containment")["run"] += "\njq -s \x27.workflow_runs // []\x27\n"'
# shellcheck disable=SC2016
run_mutant "HRW-M26: redirecting gh api stderr to /dev/null rejected" "capture gh api stderr" 'step("verify", "verify_containment")["run"] = step("verify", "verify_containment")["run"].replace("2>\"${WORK_DIR}/gh_api.err\"", "2>/dev/null")'
# shellcheck disable=SC2016
run_mutant "HRW-M27: commenting out Phase R re-gate in verify rejected" "verify Phase R re-gate" 'step("verify", "verify_containment")["run"] = step("verify", "verify_containment")["run"].replace("if ! web1_replace_gate_phase_r \"${WORK_DIR}/plan.json\" \"${WORK_DIR}/gate_input.json\"", "if false; then # web1_replace_gate_phase_r \"${WORK_DIR}/plan.json\" \"${WORK_DIR}/gate_input.json\"")'
run_mutant "HRW-M28: unpinning verify actions/checkout SHA rejected" "verify must use pinned actions/checkout" 'd["jobs"]["verify"]["steps"][0]["uses"] = "actions/checkout@v4"'
run_mutant "HRW-M29: dropping verify.outputs rejected" "verify.outputs" 'del d["jobs"]["verify"]["outputs"]'
run_mutant "HRW-M30: dropping needs_attestation=1 on APEX_UPDATE|DEPLOY_FAILBACK rejected" "APEX_UPDATE|DEPLOY_FAILBACK case arm" 'step("preview", "grade")["run"] = step("preview", "grade")["run"].replace("APEX_UPDATE|DEPLOY_FAILBACK)\n    expected_kind=\"terraform_saved_plan_apply\"\n    needs_attestation=1", "APEX_UPDATE|DEPLOY_FAILBACK)\n    expected_kind=\"terraform_saved_plan_apply\"")'

echo "=== 4. Real extracted YAML step execution (behavioral tests) ==="
python3 -I - "$WF_FILE" "$TMPD" <<'PY'
import os, sys, yaml
d = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
out_dir = sys.argv[2]
def dump_step(job, sid, fname):
    for s in d["jobs"][job]["steps"]:
        if s.get("id") == sid:
            p = os.path.join(out_dir, fname)
            open(p, "w", encoding="utf-8").write(s["run"])
            os.chmod(p, 0o700)
            return
    raise KeyError(f"{job}.{sid}")
dump_step("preview", "grade", "step_preview_grade.sh")
dump_step("verify", "verify_manifest", "step_verify_manifest.sh")
dump_step("verify", "verify_containment", "step_verify_containment.sh")
dump_step("verify", "cleanup_and_verdict", "step_cleanup_verdict.sh")
PY

mkdir -p "$TMPD/bin"
cat > "$TMPD/bin/gh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
mode="${STUB_GH_MODE:-clean}"
if [[ "$mode" == "api_error" ]]; then
  echo "gh: HTTP 500 internal error" >&2
  exit 1
fi
if [[ "$mode" == "active_run" && "$*" == *"status=in_progress"* ]]; then
  echo '{"total_count":1,"workflow_runs":[{"id":999001,"status":"in_progress","created_at":"2026-12-27T12:00:00Z","updated_at":"2026-12-27T12:01:00Z"}]}'
  exit 0
fi
if [[ "$mode" == "truncated" && "$*" == *"apply-web-platform-infra.yml/runs?per_page=100"* ]]; then
  echo '{"total_count":150,"workflow_runs":[]}'
  exit 0
fi
echo '{"total_count":0,"workflow_runs":[]}'
SH
chmod +x "$TMPD/bin/gh"

IFS=$'\t' read -r TS_START TS_COL TS_VALID < <(python3 -I - <<'PY'
import datetime
now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
fmt = lambda dt: dt.strftime("%Y-%m-%dT%H:%M:%SZ")
print("\t".join([
    fmt(now - datetime.timedelta(minutes=5)),
    fmt(now - datetime.timedelta(minutes=2)),
    fmt(now + datetime.timedelta(hours=2)),
]))
PY
)

WF_SHA="$(sha256sum "$WF_FILE" | awk '{print $1}')"
COMMIT_SHA="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
W1_KEY='web-1'
W1_PRIV_IP="$(sed -nE '/^[[:space:]]*#/d; /luks_monitor_profile[[:space:]]*=[[:space:]]*"primary"/{s/.*private_ip[[:space:]]*=[[:space:]]*"([0-9.]+)".*/\1/p;q}' "$REPO_ROOT/apps/web-platform/infra/variables.tf")"
W1_DEPLOY_SVC="https://${W1_PRIV_IP}:9443"
B2_SHA="1212121212121212121212121212121212121212121212121212121212121212"
Q4_INNER_SHA="1313131313131313131313131313131313131313131313131313131313131313"
F_INNER_SHA="1414141414141414141414141414141414141414141414141414141414141414"
REND_SHA="1515151515151515151515151515151515151515151515151515151515151515"
LB_EXIT_SHA="1818181818181818181818181818181818181818181818181818181818181818"
RST_RB_SHA="1919191919191919191919191919191919191919191919191919191919191919"
DF_RB_SHA="2020202020202020202020202020202020202020202020202020202020202020"
IMG_DIGEST="sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

run_preview_and_verify() {
  local label="$1" phase="$2" gmode="$3" m_file="$4" ev_file="$5" plan_file="$6" att_file="$7" gi_file="$8" gh_mode="${9:-clean}" ref="${10:-refs/heads/main}" attempt="${11:-1}" confirm_override="${12:-}" verify_plan_override="${13:-}"
  local rtmp="$TMPD/run_${CASES}"
  mkdir -p "$rtmp"
  local pout="$rtmp/preview.out" psum="$rtmp/preview.sum"
  : > "$pout"; : > "$psum"
  local m_json ev_json plan_json="" att_json="" gi_json=""
  m_json="$(cat "$m_file")"
  ev_json="$(cat "$ev_file")"
  [[ -n "$plan_file" ]] && plan_json="$(cat "$plan_file")"
  [[ -n "$att_file" ]] && att_json="$(cat "$att_file")"
  [[ -n "$gi_file" ]] && gi_json="$(cat "$gi_file")"

  local p_rc=0 p_log=""
  p_log="$(cd "$REPO_ROOT" && env -i PATH="$TMPD/bin:$PATH" HOME="$HOME" \
    RUNNER_TEMP="$rtmp" GITHUB_OUTPUT="$pout" GITHUB_STEP_SUMMARY="$psum" \
    PHASE="$phase" GATE_MODE="$gmode" MANIFEST_JSON="$m_json" PLAN_JSON="$plan_json" \
    EVIDENCE_JSON="$ev_json" ATTESTATION_JSON="$att_json" GATE_INPUT_JSON="$gi_json" \
    REASON="Ref #14081 behavioral test ${label}" RUN_ID="7000001" COMMIT_SHA="$COMMIT_SHA" \
    bash "$TMPD/step_preview_grade.sh" 2>&1)" || p_rc=$?

  LAST_P_RC="$p_rc"
  LAST_P_LOG="$p_log"
  LAST_P_SUM="$(cat "$psum")"
  LAST_V_RC=99
  LAST_V_LOG=""
  LAST_V_SUM=""
  LAST_V_VERDICT=""
  LAST_WORK_DIR=""
  if [[ "$p_rc" -ne 0 ]]; then
    return 0
  fi

  local p_verdict p_msha p_rid confirm_sha v_plan_json
  p_verdict="$(awk -F= '$1=="verdict"{v=$2} END{print v}' "$pout")"
  p_msha="$(awk -F= '$1=="manifest_sha256"{v=$2} END{print v}' "$pout")"
  p_rid="$(awk -F= '$1=="preview_run_id"{v=$2} END{print v}' "$pout")"
  confirm_sha="${confirm_override:-$p_msha}"
  v_plan_json="$plan_json"
  if [[ -n "$verify_plan_override" ]]; then
    v_plan_json="$(cat "$verify_plan_override")"
  fi

  local vm_out="$rtmp/vm.out" vc_out="$rtmp/vc.out" cl_out="$rtmp/cl.out" vsum="$rtmp/v.sum"
  : > "$vm_out"; : > "$vc_out"; : > "$cl_out"; : > "$vsum"

  local vm_rc=0 vm_log=""
  vm_log="$(cd "$REPO_ROOT" && env -i PATH="$TMPD/bin:$PATH" HOME="$HOME" \
    RUNNER_TEMP="$rtmp" GITHUB_OUTPUT="$vm_out" GITHUB_STEP_SUMMARY="$vsum" \
    PHASE="$phase" GATE_MODE="$gmode" MANIFEST_JSON="$m_json" CONFIRM_MANIFEST_SHA256="$confirm_sha" \
    PLAN_JSON="$v_plan_json" EVIDENCE_JSON="$ev_json" ATTESTATION_JSON="$att_json" GATE_INPUT_JSON="$gi_json" \
    REASON="Ref #14081 behavioral test ${label}" PREVIEW_VERDICT="$p_verdict" \
    PREVIEW_MANIFEST_SHA256="$p_msha" PREVIEW_RUN_ID="$p_rid" \
    RUN_ID="7000001" RUN_ATTEMPT="$attempt" GITHUB_REF_NAME_FULL="$ref" COMMIT_SHA="$COMMIT_SHA" \
    bash "$TMPD/step_verify_manifest.sh" 2>&1)" || vm_rc=$?

  local wdir vm_sha vm_hold
  wdir="$(awk -F= '$1=="work_dir"{v=$2} END{print v}' "$vm_out")"
  vm_sha="$(awk -F= '$1=="manifest_sha256"{v=$2} END{print v}' "$vm_out")"
  vm_hold="$(awk -F= '$1=="hold_reason"{v=$2} END{print v}' "$vm_out")"
  LAST_WORK_DIR="$wdir"

  local vc_rc=1 vc_outcome="skipped" vc_log="" vc_verdict="" vc_hold="" vc_bid="" vc_rdiag=""
  if [[ "$vm_rc" -eq 0 ]]; then
    vc_rc=0
    vc_log="$(cd "$REPO_ROOT" && env -i PATH="$TMPD/bin:$PATH" HOME="$HOME" \
      RUNNER_TEMP="$rtmp" GITHUB_OUTPUT="$vc_out" GITHUB_STEP_SUMMARY="$vsum" \
      STUB_GH_MODE="$gh_mode" PHASE="$phase" GATE_MODE="$gmode" WORK_DIR="$wdir" \
      GH_TOKEN="stub-readonly-token" REPO="jikig-ai/soleur" \
      bash "$TMPD/step_verify_containment.sh" 2>&1)" || vc_rc=$?
    if [[ "$vc_rc" -eq 0 ]]; then
      vc_outcome="success"
    else
      vc_outcome="failure"
    fi
    vc_verdict="$(awk -F= '$1=="verdict"{v=$2} END{print v}' "$vc_out")"
    vc_hold="$(awk -F= '$1=="hold_reason"{v=$2} END{print v}' "$vc_out")"
    vc_bid="$(awk -F= '$1=="bundle_id"{v=$2} END{print v}' "$vc_out")"
    vc_rdiag="$(awk -F= '$1=="recovery_diag"{sub(/^recovery_diag=/,""); v=$0} END{print v}' "$vc_out")"
  fi

  local cl_rc=0 cl_log=""
  cl_log="$(cd "$REPO_ROOT" && env -i PATH="$TMPD/bin:$PATH" HOME="$HOME" \
    RUNNER_TEMP="$rtmp" GITHUB_OUTPUT="$cl_out" GITHUB_STEP_SUMMARY="$vsum" \
    PHASE="$phase" GATE_MODE="$gmode" WORK_DIR="$wdir" MANIFEST_SHA="$vm_sha" \
    MANIFEST_HOLD_REASON="$vm_hold" CONTAINMENT_OUTCOME="$vc_outcome" \
    CONTAINMENT_VERDICT="$vc_verdict" CONTAINMENT_HOLD_REASON="$vc_hold" \
    BUNDLE_ID="$vc_bid" RECOVERY_DIAG="$vc_rdiag" REASON="Ref #14081 behavioral test ${label}" RUN_ID="7000001" \
    bash "$TMPD/step_cleanup_verdict.sh" 2>&1)" || cl_rc=$?

  LAST_V_RC=$(( vm_rc != 0 ? vm_rc : (vc_rc != 0 ? vc_rc : cl_rc) ))
  LAST_V_LOG="${vm_log}"$'\n'"${vc_log}"$'\n'"${cl_log}"
  LAST_V_SUM="$(cat "$vsum")"
  LAST_V_VERDICT="$(awk -F= '$1=="verdict"{v=$2} END{print v}' "$cl_out")"
}

# Fixture 1: Phase F (standard)
jq -cn --arg host "$W1_KEY" --arg b2 "$B2_SHA" --arg q4 "$Q4_INNER_SHA" --arg ts "$TS_START" --arg tc "$TS_COL" --arg tv "$TS_VALID" '
  {
    expected_host: $host, bundle_id: "q4-exit-001", bundle_sha256: $q4,
    b2_bundle_id: "b2-001", b2_bundle_sha256: $b2,
    started_at: $ts, actual_off_at: $tc, valid_until: $tv,
    offhost_positive_controls_passed: true, active_writers: 0, containers_stopped: true,
    sync_completed: true, unmount_completed: true, cryptclose_completed: true,
    mapper_path: "/dev/mapper/workspaces", mountpoint_active: false, mapper_active: false,
    provider_status: "off", acpi_only: false, bounded_poll_only: false,
    volume_delete_protection: true, direct_argv_used: false,
    volume_id: 300000001, old_server_id: 200000001
  }' > "$TMPD/f_q4_exit.json"
F_Q4_JCS_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/f_q4_exit.json" | sha256sum | awk '{print $1}')"

jq -cn '{
  format_version: "1.2",
  resource_changes: [{
    address: "hcloud_volume_attachment.workspaces_luks",
    type: "hcloud_volume_attachment",
    change: { actions: ["delete"], before: { volume_id: 300000001, server_id: 200000001, automount: false }, after: null, after_unknown: {} }
  }]
}' > "$TMPD/f_plan.json"
F_PLAN_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/f_plan.json" | sha256sum | awk '{print $1}')"

jq -cn --arg fsa "$TS_START" '{phase: "F", freeze_started_at: $fsa}' > "$TMPD/f_ev.json"
F_EV_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/f_ev.json" | sha256sum | awk '{print $1}')"

jq -cn --arg c "$COMMIT_SHA" --arg wf "$WF_SHA" --arg ps "$F_PLAN_SHA" --arg q4 "$F_Q4_JCS_SHA" --arg ev "$F_EV_SHA" --arg tc "$TS_COL" --arg tv "$TS_VALID" '
  {
    schema_version: "soleur.command_manifest.v1", phase: "F", command_index: 9,
    command: {
      kind: "terraform_saved_plan_apply", workflow: ".github/workflows/web1-host-replace.yml",
      ref: "refs/heads/main", commit_sha: $c,
      inputs: { q4_exit_bundle_sha256: $q4, expected_volume_id: "300000001", detach_mode: "removed_destroy_true", allow_server_mutation: false },
      targets: ["hcloud_volume_attachment.workspaces_luks"], saved_plan_sha256: $ps, secret_refs: []
    },
    identity: {
      identity_phase: "existing", old_server_id: "200000001", new_server_id: null, computed_server_ref: null,
      config_sha: $c, workflow_sha256: $wf, rendered_template_sha256: null, app_image_digest: null,
      hetzner_image_id: null, provider_pins: { hcloud: "1.63.0" }
    },
    evidence_bundle: { bundle_id: "phase-f-ev-001", bundle_sha256: $ev, collected_at: $tc, valid_until: $tv },
    parent_run_id: null, prior_run_id: null, prior_attestation_sha256: null
  }' > "$TMPD/f_manifest.json"

CASES=$((CASES + 1))
run_preview_and_verify "F-ok" "F" "standard" "$TMPD/f_manifest.json" "$TMPD/f_ev.json" "$TMPD/f_plan.json" "" "$TMPD/f_q4_exit.json"
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -eq 0 && "$LAST_V_VERDICT" == "VERIFIED" && ! -e "$LAST_WORK_DIR" ]]; then
  pass "HRW-B01: Phase F standard preview+verify passes and shreds scratch dir"
else
  fail "HRW-B01: Phase F failed (p_rc=$LAST_P_RC v_rc=$LAST_V_RC verdict=$LAST_V_VERDICT log='$LAST_P_LOG $LAST_V_LOG')"
fi

# Negative: active release run during freeze fails verify_containment and shreds work_dir
CASES=$((CASES + 1))
run_preview_and_verify "F-active-run" "F" "standard" "$TMPD/f_manifest.json" "$TMPD/f_ev.json" "$TMPD/f_plan.json" "" "$TMPD/f_q4_exit.json" "active_run"
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -ne 0 && "$LAST_V_VERDICT" == "HOLD" && ! -e "$LAST_WORK_DIR" ]]; then
  pass "HRW-B02: active release run triggers verify HOLD and shreds scratch dir"
else
  fail "HRW-B02: active run not caught (p_rc=$LAST_P_RC v_rc=$LAST_V_RC verdict=$LAST_V_VERDICT)"
fi

# Negative: non-main ref fails verify_manifest
CASES=$((CASES + 1))
run_preview_and_verify "F-non-main" "F" "standard" "$TMPD/f_manifest.json" "$TMPD/f_ev.json" "$TMPD/f_plan.json" "" "$TMPD/f_q4_exit.json" "clean" "refs/heads/feat" "1"
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -ne 0 && "$LAST_V_VERDICT" == "HOLD" && "$LAST_V_LOG" == *"non_main_ref"* && ! -e "$LAST_WORK_DIR" ]]; then
  pass "HRW-B03: non-main ref triggers verify HOLD (non_main_ref)"
else
  fail "HRW-B03: non-main ref not caught (v_rc=$LAST_V_RC verdict=$LAST_V_VERDICT)"
fi

# Negative: run_attempt=2 fails verify_manifest
CASES=$((CASES + 1))
run_preview_and_verify "F-rerun" "F" "standard" "$TMPD/f_manifest.json" "$TMPD/f_ev.json" "$TMPD/f_plan.json" "" "$TMPD/f_q4_exit.json" "clean" "refs/heads/main" "2"
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -ne 0 && "$LAST_V_VERDICT" == "HOLD" && "$LAST_V_LOG" == *"rerun_attempt_refused"* && ! -e "$LAST_WORK_DIR" ]]; then
  pass "HRW-B04: run_attempt=2 triggers verify HOLD (rerun_attempt_refused)"
else
  fail "HRW-B04: rerun not caught (v_rc=$LAST_V_RC verdict=$LAST_V_VERDICT)"
fi

# Negative: confirm_manifest_sha256 mismatch fails verify_manifest
CASES=$((CASES + 1))
run_preview_and_verify "F-bad-confirm" "F" "standard" "$TMPD/f_manifest.json" "$TMPD/f_ev.json" "$TMPD/f_plan.json" "" "$TMPD/f_q4_exit.json" "clean" "refs/heads/main" "1" "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff"
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -ne 0 && "$LAST_V_VERDICT" == "HOLD" && "$LAST_V_LOG" == *"confirm_manifest_sha256_mismatch"* && ! -e "$LAST_WORK_DIR" ]]; then
  pass "HRW-B04b: mismatched confirm_manifest_sha256 rejected by verify_manifest"
else
  fail "HRW-B04b: confirm mismatch not caught (v_rc=$LAST_V_RC log='$LAST_V_LOG')"
fi

# Negative: post-write verify_manifest failure (tampered plan in verify only) shreds populated work_dir
jq '.resource_changes[0].change.actions = ["update"]' "$TMPD/f_plan.json" > "$TMPD/f_plan_tampered.json"
CASES=$((CASES + 1))
run_preview_and_verify "F-verify-postwrite-shred" "F" "standard" "$TMPD/f_manifest.json" "$TMPD/f_ev.json" "$TMPD/f_plan.json" "" "$TMPD/f_q4_exit.json" "clean" "refs/heads/main" "1" "" "$TMPD/f_plan_tampered.json"
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -ne 0 && "$LAST_V_VERDICT" == "HOLD" && "$LAST_V_LOG" == *"manifest_grade_failed"* && ! -e "$LAST_WORK_DIR" ]]; then
  pass "HRW-B04c: post-write verify_manifest failure still shreds populated work_dir"
else
  fail "HRW-B04c: post-write verify failure/shred failed (v_rc=$LAST_V_RC wdir_exists=$(test -e "$LAST_WORK_DIR" && echo yes || echo no))"
fi

# Negative: tampered plan_json fails preview
CASES=$((CASES + 1))
run_preview_and_verify "F-tampered-plan" "F" "standard" "$TMPD/f_manifest.json" "$TMPD/f_ev.json" "$TMPD/f_plan_tampered.json" "" "$TMPD/f_q4_exit.json"
if [[ "$LAST_P_RC" -ne 0 && "$LAST_P_LOG" == *"VERDICT=HOLD"* && "$LAST_P_LOG" == *"manifest_grade_failed"* ]]; then
  pass "HRW-B05: tampered plan_json rejected in preview by saved_plan_sha256 binding"
else
  fail "HRW-B05: tampered plan not caught (p_rc=$LAST_P_RC log='$LAST_P_LOG')"
fi

# Negative (Security F-03): Phase F q4_exit old_server_id != manifest.identity.old_server_id rejected
jq '.old_server_id = 200000099' "$TMPD/f_q4_exit.json" > "$TMPD/f_q4_wrong_old.json"
F_Q4_WOLD_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/f_q4_wrong_old.json" | sha256sum | awk '{print $1}')"
jq '.resource_changes[0].change.before.server_id = 200000099' "$TMPD/f_plan.json" > "$TMPD/f_plan_wrong_old.json"
F_PWOLD_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/f_plan_wrong_old.json" | sha256sum | awk '{print $1}')"
jq --arg q4 "$F_Q4_WOLD_SHA" --arg ps "$F_PWOLD_SHA" '.command.inputs.q4_exit_bundle_sha256 = $q4 | .command.saved_plan_sha256 = $ps' "$TMPD/f_manifest.json" > "$TMPD/f_manifest_wrong_old.json"
CASES=$((CASES + 1))
run_preview_and_verify "F-wrong-old-sid" "F" "standard" "$TMPD/f_manifest_wrong_old.json" "$TMPD/f_ev.json" "$TMPD/f_plan_wrong_old.json" "" "$TMPD/f_q4_wrong_old.json"
if [[ "$LAST_P_RC" -ne 0 && "$LAST_P_LOG" == *"phase_f_old_server_id_mismatch"* ]]; then
  pass "HRW-B05b (F-03): Phase F q4_exit old_server_id != manifest.identity.old_server_id rejected"
else
  fail "HRW-B05b: old_server_id mismatch not caught (p_rc=$LAST_P_RC log='$LAST_P_LOG')"
fi

# Negative (SF P2-1): malformed gate_input_json emits structured VERDICT=HOLD in preview
printf '{bad json' > "$TMPD/bad_gate_input.json"
CASES=$((CASES + 1))
run_preview_and_verify "F-malformed-gi" "F" "standard" "$TMPD/f_manifest.json" "$TMPD/f_ev.json" "$TMPD/f_plan.json" "" "$TMPD/bad_gate_input.json"
if [[ "$LAST_P_RC" -ne 0 && "$LAST_P_LOG" == *"VERDICT=HOLD"* && "$LAST_P_LOG" == *"gate_input_json_invalid"* ]]; then
  pass "HRW-B05c: malformed gate_input_json emits structured VERDICT=HOLD reason=gate_input_json_invalid"
else
  fail "HRW-B05c: malformed gate_input not handled cleanly (p_rc=$LAST_P_RC log='$LAST_P_LOG')"
fi

# Negative (SF P2-4): truncated GitHub API response (total_count > len) triggers verify HOLD
CASES=$((CASES + 1))
run_preview_and_verify "F-truncated-api" "F" "standard" "$TMPD/f_manifest.json" "$TMPD/f_ev.json" "$TMPD/f_plan.json" "" "$TMPD/f_q4_exit.json" "truncated"
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -ne 0 && "$LAST_V_VERDICT" == "HOLD" && ! -e "$LAST_WORK_DIR" ]]; then
  pass "HRW-B05d: truncated GitHub API total_count > len(workflow_runs) triggers verify HOLD"
else
  fail "HRW-B05d: API truncation not caught (v_rc=$LAST_V_RC verdict=$LAST_V_VERDICT log='$LAST_V_LOG')"
fi

# Fixture 2: Phase R (standard)
jq -cn --arg fsha "$F_INNER_SHA" --arg q4sha "$Q4_INNER_SHA" --arg tc "$TS_COL" --arg tv "$TS_VALID" '
  {
    readback_verified: true, volume_unassigned: true, attached_server_id: null,
    old_server_off: true, volume_delete_protection: true, volume_id: 300000001,
    old_server_id: 200000001, bundle_id: "f-unassigned-001", bundle_sha256: $fsha,
    q4_bundle_sha256: $q4sha, collected_at: $tc, valid_until: $tv
  }' > "$TMPD/r_f_unassigned.json"
R_FU_JCS_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/r_f_unassigned.json" | sha256sum | awk '{print $1}')"

jq -cn --arg w1 "$W1_KEY" '
  {
    format_version: "1.2",
    resource_changes: [
      {
        address: ("hcloud_server.web[" + ($w1 | tojson) + "]"), type: "hcloud_server",
        change: { actions: ["delete", "create"], before: { id: 200000001, placement_group_id: 400000001, keep_disk: true, shutdown_before_deletion: false }, after: { placement_group_id: 400000001, keep_disk: true, shutdown_before_deletion: false }, after_unknown: { id: true, ipv4_address: true } }
      },
      {
        address: ("hcloud_server_network.web[" + ($w1 | tojson) + "]"), type: "hcloud_server_network",
        change: { actions: ["delete", "create"], before: { ip: "10.0.1.12", network_id: 1 }, after: { ip: "10.0.1.12", network_id: 1 }, after_unknown: { id: true, server_id: true } }
      },
      {
        address: "hcloud_volume_attachment.workspaces_luks", type: "hcloud_volume_attachment",
        change: { actions: ["create"], before: null, after: { volume_id: 300000001, automount: false }, after_unknown: { id: true, server_id: true } }
      },
      {
        address: "hcloud_firewall_attachment.web", type: "hcloud_firewall_attachment",
        change: { actions: ["update"], before: { server_ids: [200000001, 200000099] }, after: { server_ids: [null, 200000099] }, after_unknown: { server_ids: [true, false] } }
      }
    ],
    configuration: {
      root_module: {
        resources: [
          { address: "hcloud_server.web", lifecycle: { create_before_destroy: false, ignore_changes: [] } },
          { address: "hcloud_volume_attachment.workspaces_luks", lifecycle: { prevent_destroy: true }, expressions: { server_id: { references: [("hcloud_server.web[" + ($w1 | tojson) + "].id"), ("hcloud_server.web[" + ($w1 | tojson) + "]")] } } }
        ]
      }
    }
  }' > "$TMPD/r_plan.json"
R_PLAN_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/r_plan.json" | sha256sum | awk '{print $1}')"

jq -cn --arg fsa "$TS_START" '{phase: "R", freeze_started_at: $fsa, expected_web2_server_id: "200000099"}' > "$TMPD/r_ev.json"
R_EV_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/r_ev.json" | sha256sum | awk '{print $1}')"

jq -cn --arg w1 "$W1_KEY" --arg c "$COMMIT_SHA" --arg wf "$WF_SHA" --arg ps "$R_PLAN_SHA" --arg fu "$R_FU_JCS_SHA" --arg ev "$R_EV_SHA" --arg rend "$REND_SHA" --arg img "$IMG_DIGEST" --arg tc "$TS_COL" --arg tv "$TS_VALID" '
  ("hcloud_server.web[" + ($w1 | tojson) + "]") as $srv
  | ("hcloud_server_network.web[" + ($w1 | tojson) + "]") as $nic
  | {
    schema_version: "soleur.command_manifest.v1", phase: "R", command_index: 10,
    command: {
      kind: "terraform_saved_plan_apply", workflow: ".github/workflows/web1-host-replace.yml",
      ref: "refs/heads/main", commit_sha: $c,
      inputs: { f_unassigned_bundle_sha256: $fu, expected_volume_id: "300000001", expected_placement_group_id: "400000001", shutdown_before_deletion: false, keep_disk: true, automount: false, prevent_destroy: true },
      targets: [$srv, $nic, "hcloud_volume_attachment.workspaces_luks", "hcloud_firewall_attachment.web"],
      saved_plan_sha256: $ps, secret_refs: []
    },
    identity: {
      identity_phase: "pre_create", old_server_id: "200000001", new_server_id: null, computed_server_ref: ($srv + ".id"),
      config_sha: $c, workflow_sha256: $wf, rendered_template_sha256: $rend, app_image_digest: $img,
      hetzner_image_id: "300000099", provider_pins: { hcloud: "1.63.0" }
    },
    evidence_bundle: { bundle_id: "phase-r-ev-001", bundle_sha256: $ev, collected_at: $tc, valid_until: $tv },
    parent_run_id: null, prior_run_id: null, prior_attestation_sha256: null
  }' > "$TMPD/r_manifest.json"

CASES=$((CASES + 1))
run_preview_and_verify "R-ok" "R" "standard" "$TMPD/r_manifest.json" "$TMPD/r_ev.json" "$TMPD/r_plan.json" "" "$TMPD/r_f_unassigned.json"
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -eq 0 && "$LAST_V_VERDICT" == "VERIFIED" && ! -e "$LAST_WORK_DIR" ]]; then
  pass "HRW-B06: Phase R standard preview+verify passes"
else
  fail "HRW-B06: Phase R failed (p_rc=$LAST_P_RC v_rc=$LAST_V_RC verdict=$LAST_V_VERDICT log='$LAST_P_LOG $LAST_V_LOG')"
fi

# Fixture 3: Phase R absent_create_recovery
jq -cn --arg ts "$TS_START" --arg tc "$TS_COL" --arg tv "$TS_VALID" '
  {
    inventory_source: "live_server_and_volume_inventory", inventory_complete: true, epoch_correlated: true,
    apply_epoch: $ts, collected_at: $tc, valid_until: $tv, web1_absent_live: true, live_web1_server_count: 0,
    volume_id: 300000001, placement_group_id: 400000001, expected_web2_server_id: 200000099,
    expected_private_ip: "10.0.1.12", volume_unassigned: true, attached_server_id: null,
    volume_delete_protection: true, mounts_active: 0, active_writers: 0,
    image_tag: "sha-0123456789abcdef", luks_profile: "primary", coherent_recovery_pair: true,
    qf_equivalent_proven: true, run_attempt: 1, prior_run_id: "9000000001", run_id: "9000000002"
  }' > "$TMPD/rec_ev.json"
REC_EV_JCS_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/rec_ev.json" | sha256sum | awk '{print $1}')"

jq '.resource_changes[0].change.actions = ["create"] | .resource_changes[0].change.before = null | .resource_changes[1].change.actions = ["create"] | .resource_changes[1].change.before = null | .resource_changes[3].change.before.server_ids = [200000099]' \
  "$TMPD/r_plan.json" > "$TMPD/rec_plan.json"
REC_PLAN_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/rec_plan.json" | sha256sum | awk '{print $1}')"

jq -cn --arg fsa "$TS_START" --arg rsha "$REC_EV_JCS_SHA" '{phase: "R", freeze_started_at: $fsa, expected_web2_server_id: "200000099", recovery_evidence_sha256: $rsha}' > "$TMPD/rec_wrap_ev.json"
REC_WRAP_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/rec_wrap_ev.json" | sha256sum | awk '{print $1}')"
jq --arg ps "$REC_PLAN_SHA" --arg ev "$REC_WRAP_SHA" '.command.saved_plan_sha256 = $ps | .evidence_bundle.bundle_sha256 = $ev' \
  "$TMPD/r_manifest.json" > "$TMPD/rec_manifest.json"

CASES=$((CASES + 1))
run_preview_and_verify "R-absent-create" "R" "absent_create_recovery" "$TMPD/rec_manifest.json" "$TMPD/rec_wrap_ev.json" "$TMPD/rec_plan.json" "" "$TMPD/rec_ev.json"
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -eq 0 && "$LAST_V_VERDICT" == "VERIFIED" && ! -e "$LAST_WORK_DIR" ]]; then
  pass "HRW-B07: Phase R absent_create_recovery preview+verify passes"
else
  fail "HRW-B07: absent_create_recovery failed (p_rc=$LAST_P_RC v_rc=$LAST_V_RC verdict=$LAST_V_VERDICT log='$LAST_P_LOG $LAST_V_LOG')"
fi

# Negative (SF P3-2): absent_create_recovery reusing f_unassigned_bundle_sha256 rejected
jq --arg fu "$R_FU_JCS_SHA" '.recovery_evidence_sha256 = $fu' "$TMPD/rec_wrap_ev.json" > "$TMPD/rec_wrap_reuse.json"
REC_WR_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/rec_wrap_reuse.json" | sha256sum | awk '{print $1}')"
jq --arg ev "$REC_WR_SHA" '.evidence_bundle.bundle_sha256 = $ev' "$TMPD/rec_manifest.json" > "$TMPD/rec_manifest_reuse.json"
CASES=$((CASES + 1))
run_preview_and_verify "R-absent-reuse" "R" "absent_create_recovery" "$TMPD/rec_manifest_reuse.json" "$TMPD/rec_wrap_reuse.json" "$TMPD/rec_plan.json" "" "$TMPD/r_f_unassigned.json"
if [[ "$LAST_P_RC" -ne 0 && "$LAST_P_LOG" == *"evidence_envelope_invalid"* ]]; then
  pass "HRW-B07b: absent_create_recovery reusing f_unassigned_bundle_sha256 rejected"
else
  fail "HRW-B07b: reuse not caught (p_rc=$LAST_P_RC log='$LAST_P_LOG')"
fi

# Negative: absent_create_recovery with phase=F rejected
CASES=$((CASES + 1))
run_preview_and_verify "F-absent-create-reject" "F" "absent_create_recovery" "$TMPD/f_manifest.json" "$TMPD/f_ev.json" "$TMPD/f_plan.json" "" "$TMPD/f_q4_exit.json"
if [[ "$LAST_P_RC" -ne 0 && "$LAST_P_LOG" == *"absent_create_requires_phase_r"* ]]; then
  pass "HRW-B08: absent_create_recovery rejected for non-R phase"
else
  fail "HRW-B08: absent_create_recovery allowed for non-R (p_rc=$LAST_P_RC log='$LAST_P_LOG')"
fi

# Fixture 4: recovery_classify (OK + actionable CLASSIFIED + HOLD + phase mismatch + non-object JSON)
jq -cn '{phase: "F", command_index: 9, command_failed: false, dispatch_continued: false, always_readonly_boundary: true, always_mutated: false, last_success_marker: "Q4_VERIFIED", fresh_live_state: {source: "live_api", inventory_complete: true, epoch_correlated: true, volume_attachment_state: "unassigned", volume_delete_protection: true, readback_verified: true}}' > "$TMPD/rc_ok.json"
RC_OK_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/rc_ok.json" | sha256sum | awk '{print $1}')"
jq -cn --arg fsa "$TS_START" --arg rsha "$RC_OK_SHA" '{phase: "F", freeze_started_at: $fsa, recovery_input_sha256: $rsha}' > "$TMPD/rc_ev.json"
RC_EV_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/rc_ev.json" | sha256sum | awk '{print $1}')"
jq --arg ev "$RC_EV_SHA" '.command.saved_plan_sha256 = null | .evidence_bundle.bundle_sha256 = $ev' "$TMPD/f_manifest.json" > "$TMPD/rc_manifest.json"

CASES=$((CASES + 1))
run_preview_and_verify "RC-ok" "F" "recovery_classify" "$TMPD/rc_manifest.json" "$TMPD/rc_ev.json" "" "" "$TMPD/rc_ok.json"
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -eq 0 && "$LAST_V_VERDICT" == "VERIFIED" && "$LAST_P_SUM" == *"recovery_classification"* && "$LAST_V_SUM" == *"recovery_classification"* ]]; then
  pass "HRW-B09: recovery_classify preview+verify passes on OK state and surfaces classification in summary"
else
  fail "HRW-B09: recovery_classify failed (p_rc=$LAST_P_RC v_rc=$LAST_V_RC verdict=$LAST_V_VERDICT sum='$LAST_V_SUM')"
fi

# Actionable CLASSIFIED recovery arm (Phase R absent-create route)
jq -cn '{phase: "R", command_index: 10, command_failed: true, dispatch_continued: false, always_readonly_boundary: true, always_mutated: false, last_success_marker: "F_UNASSIGNED", failure_class: "absent", fresh_live_state: {source: "live_api", inventory_complete: true, epoch_correlated: true, web1_server_present: false, volume_attachment_state: "unassigned", volume_delete_protection: true, mounts_active: 0, active_writers: 0, readback_verified: true}}' > "$TMPD/rc_cls.json"
RC_CLS_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/rc_cls.json" | sha256sum | awk '{print $1}')"
jq -cn --arg fsa "$TS_START" --arg rsha "$RC_CLS_SHA" '{phase: "R", freeze_started_at: $fsa, recovery_input_sha256: $rsha}' > "$TMPD/rc_cls_ev.json"
RC_CEV_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/rc_cls_ev.json" | sha256sum | awk '{print $1}')"
jq --arg ev "$RC_CEV_SHA" '.command.saved_plan_sha256 = null | .evidence_bundle.bundle_sha256 = $ev' "$TMPD/r_manifest.json" > "$TMPD/rc_cls_manifest.json"
CASES=$((CASES + 1))
run_preview_and_verify "RC-classified" "R" "recovery_classify" "$TMPD/rc_cls_manifest.json" "$TMPD/rc_cls_ev.json" "" "" "$TMPD/rc_cls.json"
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -eq 0 && "$LAST_V_VERDICT" == "VERIFIED" && "$LAST_V_LOG" == *"route=absent_create_recovery"* ]]; then
  pass "HRW-B09b: recovery_classify passes actionable CLASSIFIED arm and emits route diagnostics"
else
  fail "HRW-B09b: CLASSIFIED arm failed (p_rc=$LAST_P_RC v_rc=$LAST_V_RC log='$LAST_P_LOG $LAST_V_LOG')"
fi

# Negative: recovery_phase_mismatch (manifest=F, gate_input.phase=R)
jq '.phase = "R"' "$TMPD/rc_ok.json" > "$TMPD/rc_wrong_phase.json"
RC_WP_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/rc_wrong_phase.json" | sha256sum | awk '{print $1}')"
jq -cn --arg fsa "$TS_START" --arg rsha "$RC_WP_SHA" '{phase: "F", freeze_started_at: $fsa, recovery_input_sha256: $rsha}' > "$TMPD/rc_wp_ev.json"
RC_WPEV_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/rc_wp_ev.json" | sha256sum | awk '{print $1}')"
jq --arg ev "$RC_WPEV_SHA" '.evidence_bundle.bundle_sha256 = $ev' "$TMPD/rc_manifest.json" > "$TMPD/rc_wp_manifest.json"
CASES=$((CASES + 1))
run_preview_and_verify "RC-wrong-phase" "F" "recovery_classify" "$TMPD/rc_wp_manifest.json" "$TMPD/rc_wp_ev.json" "" "" "$TMPD/rc_wrong_phase.json"
if [[ "$LAST_P_RC" -ne 0 && "$LAST_P_LOG" == *"recovery_phase_mismatch"* ]]; then
  pass "HRW-B09c: recovery_classify rejects phase mismatch between manifest and gate_input"
else
  fail "HRW-B09c: phase mismatch not caught (p_rc=$LAST_P_RC log='$LAST_P_LOG')"
fi

# Negative (SF P2-2): non-object JSON in recovery_classify emits structured VERDICT=HOLD
printf '[]' > "$TMPD/rc_arr.json"
RC_ARR_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/rc_arr.json" | sha256sum | awk '{print $1}')"
jq -cn --arg fsa "$TS_START" --arg rsha "$RC_ARR_SHA" '{phase: "F", freeze_started_at: $fsa, recovery_input_sha256: $rsha}' > "$TMPD/rc_arr_ev.json"
RC_AEV_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/rc_arr_ev.json" | sha256sum | awk '{print $1}')"
jq --arg ev "$RC_AEV_SHA" '.evidence_bundle.bundle_sha256 = $ev' "$TMPD/rc_manifest.json" > "$TMPD/rc_arr_manifest.json"
CASES=$((CASES + 1))
run_preview_and_verify "RC-non-object" "F" "recovery_classify" "$TMPD/rc_arr_manifest.json" "$TMPD/rc_arr_ev.json" "" "" "$TMPD/rc_arr.json"
if [[ "$LAST_P_RC" -ne 0 && "$LAST_P_LOG" == *"VERDICT=HOLD"* && "$LAST_P_LOG" == *"recovery_phase_mismatch"* ]]; then
  pass "HRW-B09d: non-object JSON [] in recovery_classify emits structured VERDICT=HOLD"
else
  fail "HRW-B09d: non-object recovery_classify not handled cleanly (p_rc=$LAST_P_RC log='$LAST_P_LOG')"
fi

jq '.command_failed = true | .dispatch_continued = true' "$TMPD/rc_ok.json" > "$TMPD/rc_bad.json"
RC_BAD_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/rc_bad.json" | sha256sum | awk '{print $1}')"
jq -cn --arg fsa "$TS_START" --arg rsha "$RC_BAD_SHA" '{phase: "F", freeze_started_at: $fsa, recovery_input_sha256: $rsha}' > "$TMPD/rc_bad_ev.json"
RC_BEV_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/rc_bad_ev.json" | sha256sum | awk '{print $1}')"
jq --arg ev "$RC_BEV_SHA" '.evidence_bundle.bundle_sha256 = $ev' "$TMPD/rc_manifest.json" > "$TMPD/rc_bad_manifest.json"

CASES=$((CASES + 1))
run_preview_and_verify "RC-hold" "F" "recovery_classify" "$TMPD/rc_bad_manifest.json" "$TMPD/rc_bad_ev.json" "" "" "$TMPD/rc_bad.json"
if [[ "$LAST_P_RC" -ne 0 && "$LAST_P_LOG" == *"recovery_classify_hold"* ]]; then
  pass "HRW-B10: recovery_classify rejects dispatch_continued=true HOLD state"
else
  fail "HRW-B10: recovery_classify did not reject HOLD state (p_rc=$LAST_P_RC log='$LAST_P_LOG')"
fi

# Shared post-create attestation fixture
jq -cn --arg c "$COMMIT_SHA" --arg rend "$REND_SHA" --arg img "$IMG_DIGEST" --arg psha "$B2_SHA" --arg host "$W1_KEY" '
  {
    schema_version: "soleur.identity_attestation.v1", read_only: true, authorizes_mutation: false,
    new_server_id: "200000002", new_hetzner_image_id: "300000099", old_hetzner_image_id: "300000001",
    config_merge_sha: $c, source_template_sha256: $rend, rendered_template_sha256: $rend,
    app_image_digest: $img, terraform_version: "1.10.5", provider_pins: { hcloud: "1.63.0" },
    primary_render: { volume_id: "300000001", luks_profile: "primary", mapper_path: "/dev/mapper/workspaces", no_format: true },
    volume_id: "300000001", attachment_state: "attached",
    retained_root_disk: { id: "9001", state: "retained", size_gb: 80, image: "ubuntu-24.04", attachment: "detached", purpose: "rollback", disposition: "delete_after_b5" },
    primary_ip: { id: "8001", address: "198.51.100.10", attachment: "200000002" },
    apply_epoch: 1766840000, host_name: $host, boot_id: "11111111-2222-3333-4444-555555555555",
    parent_manifest_sha256: $psha, run_id: "7000000"
  }' > "$TMPD/att.json"
ATT_JCS_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/att.json" | sha256sum | awk '{print $1}')"

# Fixture 5: APEX_UPDATE (valid + mutated unproxied plan rejected by F-01 semantic plan gate)
jq -cn '{format_version:"1.2", resource_changes:[{address:"cloudflare_record.app", type:"cloudflare_record", change:{actions:["update"], before:{type:"A", proxied:true, content:"198.51.100.1"}, after:{type:"A", proxied:true, content:"198.51.100.10"}, after_unknown:{}}}]}' > "$TMPD/apex_plan.json"
APEX_PLAN_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/apex_plan.json" | sha256sum | awk '{print $1}')"
jq -cn --arg fsa "$TS_START" '{phase: "APEX_UPDATE", freeze_started_at: $fsa}' > "$TMPD/apex_ev.json"
APEX_EV_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/apex_ev.json" | sha256sum | awk '{print $1}')"

jq -cn --arg w1 "$W1_KEY" --arg c "$COMMIT_SHA" --arg wf "$WF_SHA" --arg ps "$APEX_PLAN_SHA" --arg lbe "$LB_EXIT_SHA" --arg ev "$APEX_EV_SHA" --arg att "$ATT_JCS_SHA" --arg rend "$REND_SHA" --arg img "$IMG_DIGEST" --arg tc "$TS_COL" --arg tv "$TS_VALID" '
  {
    schema_version: "soleur.command_manifest.v1", phase: "APEX_UPDATE", command_index: 15,
    command: {
      kind: "terraform_saved_plan_apply", workflow: ".github/workflows/web1-host-replace.yml",
      ref: "refs/heads/main", commit_sha: $c,
      inputs: { route: "apex_primary", proxied: true, record_type: "A", target_host: $w1, target_ipv4: "198.51.100.10", lb_exit_bundle_sha256: $lbe },
      targets: ["cloudflare_record.app"], saved_plan_sha256: $ps, secret_refs: []
    },
    identity: {
      identity_phase: "post_create", old_server_id: "200000001", new_server_id: "200000002", computed_server_ref: null,
      config_sha: $c, workflow_sha256: $wf, rendered_template_sha256: $rend, app_image_digest: $img,
      hetzner_image_id: "300000099", provider_pins: { hcloud: "1.63.0" }
    },
    evidence_bundle: { bundle_id: "apex-ev-001", bundle_sha256: $ev, collected_at: $tc, valid_until: $tv },
    parent_run_id: null, prior_run_id: null, prior_attestation_sha256: $att
  }' > "$TMPD/apex_manifest.json"

CASES=$((CASES + 1))
run_preview_and_verify "APEX-ok" "APEX_UPDATE" "standard" "$TMPD/apex_manifest.json" "$TMPD/apex_ev.json" "$TMPD/apex_plan.json" "$TMPD/att.json" ""
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -eq 0 && "$LAST_V_VERDICT" == "VERIFIED" ]]; then
  pass "HRW-B11: APEX_UPDATE preview+verify passes with attestation + semantic plan gate"
else
  fail "HRW-B11: APEX_UPDATE failed (p_rc=$LAST_P_RC v_rc=$LAST_V_RC verdict=$LAST_V_VERDICT log='$LAST_P_LOG $LAST_V_LOG')"
fi

# Negative (F-01): APEX_UPDATE plan with proxied=false rejected even with matching saved_plan_sha256
jq '.resource_changes[0].change.after.proxied = false' "$TMPD/apex_plan.json" > "$TMPD/apex_plan_unprox.json"
AP_UP_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/apex_plan_unprox.json" | sha256sum | awk '{print $1}')"
jq --arg ps "$AP_UP_SHA" '.command.saved_plan_sha256 = $ps' "$TMPD/apex_manifest.json" > "$TMPD/apex_manifest_unprox.json"
CASES=$((CASES + 1))
run_preview_and_verify "APEX-unprox-plan" "APEX_UPDATE" "standard" "$TMPD/apex_manifest_unprox.json" "$TMPD/apex_ev.json" "$TMPD/apex_plan_unprox.json" "$TMPD/att.json" ""
if [[ "$LAST_P_RC" -ne 0 && "$LAST_P_LOG" == *"post_r_plan_gate_failed"* && "$LAST_P_LOG" == *"apex_must_be_proxied_a_record"* ]]; then
  pass "HRW-B11b (F-01): APEX_UPDATE unproxied plan rejected by semantic plan gate"
else
  fail "HRW-B11b: unproxied apex plan not caught (p_rc=$LAST_P_RC log='$LAST_P_LOG')"
fi

# Negative: APEX_UPDATE missing attestation_json fails preview
CASES=$((CASES + 1))
run_preview_and_verify "APEX-no-att" "APEX_UPDATE" "standard" "$TMPD/apex_manifest.json" "$TMPD/apex_ev.json" "$TMPD/apex_plan.json" "" ""
if [[ "$LAST_P_RC" -ne 0 && "$LAST_P_LOG" == *"missing_attestation_json"* ]]; then
  pass "HRW-B12: post_create APEX_UPDATE missing attestation_json rejected in preview"
else
  fail "HRW-B12: missing attestation not caught (p_rc=$LAST_P_RC log='$LAST_P_LOG')"
fi

# Fixture 6: DEPLOY_FAILBACK (valid + SSH failback plan rejected by F-01)
W2_DEPLOY_SVC="$(sed -nE 's/^CANONICAL_WEB2_DEPLOY_SERVICE = "(.*)"$/\1/p' "$CM_PY")"
jq -cn --arg svc "$W1_DEPLOY_SVC" --arg svc2 "$W2_DEPLOY_SVC" '{
  format_version: "1.2",
  resource_changes: [{
    address: "cloudflare_zero_trust_tunnel_cloudflared_config.web",
    type: "cloudflare_zero_trust_tunnel_cloudflared_config",
    change: {
      actions: ["update"],
      before: { config: [{ ingress_rule: [
        { hostname: "deploy.soleur.ai", path: "", service: "https://10.0.1.11:9443", origin_request: [{ ca_pool: "/etc/soleur/webhook-tls-ca.pem", no_tls_verify: false }] },
        { hostname: "ssh.soleur.ai", path: "", service: "ssh://10.0.1.70:22" },
        { hostname: "registry.soleur.ai", path: "", service: "tcp://10.0.1.30:5000" },
        { hostname: "deploy-web-1.soleur.ai", path: "", service: $svc, origin_request: [{ ca_pool: "/etc/soleur/webhook-tls-ca.pem", no_tls_verify: false }] },
        { hostname: "deploy-web-2.soleur.ai", path: "", service: $svc2, origin_request: [{ ca_pool: "/etc/soleur/webhook-tls-ca.pem", no_tls_verify: false }] },
        { hostname: "", service: "http_status:404" }
      ] }] },
      after: { config: [{ ingress_rule: [
        { hostname: "deploy.soleur.ai", path: "", service: $svc, origin_request: [{ ca_pool: "/etc/soleur/webhook-tls-ca.pem", no_tls_verify: false }] },
        { hostname: "ssh.soleur.ai", path: "", service: "ssh://10.0.1.70:22" },
        { hostname: "registry.soleur.ai", path: "", service: "tcp://10.0.1.30:5000" },
        { hostname: "deploy-web-1.soleur.ai", path: "", service: $svc, origin_request: [{ ca_pool: "/etc/soleur/webhook-tls-ca.pem", no_tls_verify: false }] },
        { hostname: "deploy-web-2.soleur.ai", path: "", service: $svc2, origin_request: [{ ca_pool: "/etc/soleur/webhook-tls-ca.pem", no_tls_verify: false }] },
        { hostname: "", service: "http_status:404" }
      ] }] },
      after_unknown: {}
    }
  }]
}' > "$TMPD/df_plan.json"
DF_PLAN_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/df_plan.json" | sha256sum | awk '{print $1}')"
jq -cn --arg fsa "$TS_START" '{phase: "DEPLOY_FAILBACK", freeze_started_at: $fsa}' > "$TMPD/df_ev.json"
DF_EV_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/df_ev.json" | sha256sum | awk '{print $1}')"
jq --arg ps "$DF_PLAN_SHA" --arg rrb "$RST_RB_SHA" --arg ev "$DF_EV_SHA" --arg svc "$W1_DEPLOY_SVC" \
  '.phase = "DEPLOY_FAILBACK" | .command_index = 17 | .command.targets = ["cloudflare_zero_trust_tunnel_cloudflared_config.web"] | .command.saved_plan_sha256 = $ps | .command.inputs = {route: "deploy_failback", target_service: $svc, ca_pool: "/etc/soleur/webhook-tls-ca.pem", no_tls_verify: false, allow_ssh_failback: false, restore_readback_bundle_sha256: $rrb} | .evidence_bundle.bundle_sha256 = $ev' \
  "$TMPD/apex_manifest.json" > "$TMPD/df_manifest.json"

CASES=$((CASES + 1))
run_preview_and_verify "DF-ok" "DEPLOY_FAILBACK" "standard" "$TMPD/df_manifest.json" "$TMPD/df_ev.json" "$TMPD/df_plan.json" "$TMPD/att.json" ""
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -eq 0 && "$LAST_V_VERDICT" == "VERIFIED" ]]; then
  pass "HRW-B12b: DEPLOY_FAILBACK preview+verify passes semantic tunnel plan gate"
else
  fail "HRW-B12b: DEPLOY_FAILBACK failed (p_rc=$LAST_P_RC v_rc=$LAST_V_RC log='$LAST_P_LOG $LAST_V_LOG')"
fi

# Negative (F-01): DEPLOY_FAILBACK plan failing back ssh.soleur.ai to primary web host rejected
jq --arg ssh_svc "ssh://${W1_PRIV_IP}:22" '.resource_changes[0].change.after.config[0].ingress_rule[1].service = $ssh_svc' "$TMPD/df_plan.json" > "$TMPD/df_plan_sshfb.json"
DF_SSH_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/df_plan_sshfb.json" | sha256sum | awk '{print $1}')"
jq --arg ps "$DF_SSH_SHA" '.command.saved_plan_sha256 = $ps' "$TMPD/df_manifest.json" > "$TMPD/df_manifest_sshfb.json"
CASES=$((CASES + 1))
run_preview_and_verify "DF-ssh-fb" "DEPLOY_FAILBACK" "standard" "$TMPD/df_manifest_sshfb.json" "$TMPD/df_ev.json" "$TMPD/df_plan_sshfb.json" "$TMPD/att.json" ""
if [[ "$LAST_P_RC" -ne 0 && "$LAST_P_LOG" == *"post_r_plan_gate_failed"* && "$LAST_P_LOG" == *"ssh_failback_forbidden"* ]]; then
  pass "HRW-B12c (F-01): DEPLOY_FAILBACK plan mutating ssh.soleur.ai rejected (ssh_failback_forbidden)"
else
  fail "HRW-B12c: ssh failback plan not caught (p_rc=$LAST_P_RC log='$LAST_P_LOG')"
fi

# (#12868) The per-host deploy rules are part of the closed set: each off-shape plan is refused with its own reason.
df_refused() { # <label> <expected reason> <jq edit of the after rules>
  jq "(.resource_changes[0].change.after.config[0].ingress_rule) |= ($3)" "$TMPD/df_plan.json" > "$TMPD/df_plan_host.json"
  local sha; sha="$(python3 -I "$CM_PY" canonicalize "$TMPD/df_plan_host.json" | sha256sum | awk '{print $1}')"
  jq --arg ps "$sha" '.command.saved_plan_sha256 = $ps' "$TMPD/df_manifest.json" > "$TMPD/df_manifest_host.json"
  CASES=$((CASES + 1))
  run_preview_and_verify "DF-host" "DEPLOY_FAILBACK" "standard" "$TMPD/df_manifest_host.json" "$TMPD/df_ev.json" "$TMPD/df_plan_host.json" "$TMPD/att.json" ""
  if [[ "$LAST_P_RC" -ne 0 && "$LAST_P_LOG" == *"post_r_plan_gate_failed"* && "$LAST_P_LOG" == *"$2"* ]]; then
    pass "HRW-B12c/$1 (#12868): refused ($2)"
  else
    fail "HRW-B12c/$1: not refused with $2 (p_rc=$LAST_P_RC log='$LAST_P_LOG')"
  fi
}
df_refused "four-rules" "tunnel_ingress_must_have_6_rules" '.[0:3] + .[5:]'
df_refused "swapped-origins" "host_deploy_service_mismatch:deploy-web-1.soleur.ai" '(.[3].service) as $a | (.[4].service) as $b | .[3].service = $b | .[4].service = $a'
df_refused "web-2-no-ca-pool" "host_deploy_tls_pin_violated" 'del(.[4].origin_request[0].ca_pool)'
df_refused "duplicate-host" "unexpected_ingress_hostname:deploy-web-1.soleur.ai" '.[4] = .[3]'
df_refused "catch-all-first" "tunnel_catchall_not_last" '[.[5]] + .[0:5]'
df_refused "registry-path" "ssh_or_registry_rule_path_invalid" '.[2].path = "/v2"'
df_refused "registry-origin" "registry_rule_forbidden" '.[2].service = "tcp://10.0.1.31:5000"'
df_refused "ssh-bastion-mode" "ssh_or_registry_origin_request_forbidden" '.[1].origin_request = [{bastion_mode: true}]'
df_refused "registry-proxy-type" "ssh_or_registry_origin_request_forbidden" '.[2].origin_request = [{proxy_type: "socks"}]'
# A preview refusal never reaches the verify job's copy of the gate, so the two copies must be the same text.
CASES=$((CASES + 1))
if python3 -I - "$WF_FILE" <<'PY'
import re, sys
blocks = re.findall(r"\n( +cfg0 = cfgs\[0\]\n.*?PASS semantic_plan_gate[^\n]*)", open(sys.argv[1]).read(), re.S)
sys.exit(0 if len(blocks) == 2 and blocks[0] == blocks[1] else 1)
PY
then pass "HRW-B12c/copies: the preview and verify plan gates are identical"
else fail "HRW-B12c/copies: the preview and verify plan gates differ, or are not exactly two"; fi

# Fixture 7: Remaining 4 readback_verify post-create phases (IDENTITY_ATTEST, VERIFY, FINAL_RELEASE, POST_RELEASE_VERIFY) + UNPAUSE
jq -cn --arg fsa "$TS_START" '{phase: "IDENTITY_ATTEST", freeze_started_at: $fsa}' > "$TMPD/ida_ev.json"
IDA_EV_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/ida_ev.json" | sha256sum | awk '{print $1}')"
jq --arg w1 "$W1_KEY" --arg ev "$IDA_EV_SHA" \
  '.phase = "IDENTITY_ATTEST" | .command_index = 11 | .command.kind = "readback_verify" | .command.targets = [] | .command.saved_plan_sha256 = null | .command.inputs = {stage: "identity_attest_readback", expected_host: $w1} | .evidence_bundle.bundle_sha256 = $ev' \
  "$TMPD/apex_manifest.json" > "$TMPD/ida_manifest.json"
CASES=$((CASES + 1))
run_preview_and_verify "IDA-ok" "IDENTITY_ATTEST" "standard" "$TMPD/ida_manifest.json" "$TMPD/ida_ev.json" "" "$TMPD/att.json" ""
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -eq 0 && "$LAST_V_VERDICT" == "VERIFIED" ]]; then
  pass "HRW-B12d: IDENTITY_ATTEST readback_verify preview+verify passes"
else
  fail "HRW-B12d: IDENTITY_ATTEST failed (p_rc=$LAST_P_RC v_rc=$LAST_V_RC log='$LAST_P_LOG $LAST_V_LOG')"
fi

jq -cn --arg fsa "$TS_START" '{phase: "VERIFY", freeze_started_at: $fsa}' > "$TMPD/ver_ev.json"
VER_EV_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/ver_ev.json" | sha256sum | awk '{print $1}')"
jq --arg w1 "$W1_KEY" --arg ev "$VER_EV_SHA" \
  '.phase = "VERIFY" | .command_index = 13 | .command.inputs = {stage: "post_r_verify", expected_host: $w1, boundary_name: "B3"} | .evidence_bundle.bundle_sha256 = $ev' \
  "$TMPD/ida_manifest.json" > "$TMPD/ver_manifest.json"
CASES=$((CASES + 1))
run_preview_and_verify "VERIFY-ok" "VERIFY" "standard" "$TMPD/ver_manifest.json" "$TMPD/ver_ev.json" "" "$TMPD/att.json" ""
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -eq 0 && "$LAST_V_VERDICT" == "VERIFIED" ]]; then
  pass "HRW-B12e: VERIFY readback_verify preview+verify passes"
else
  fail "HRW-B12e: VERIFY failed (p_rc=$LAST_P_RC v_rc=$LAST_V_RC log='$LAST_P_LOG $LAST_V_LOG')"
fi

jq -cn --arg fsa "$TS_START" '{phase: "FINAL_RELEASE", freeze_started_at: $fsa}' > "$TMPD/fr_ev.json"
FR_EV_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/fr_ev.json" | sha256sum | awk '{print $1}')"
jq --arg w1 "$W1_KEY" --arg c "$COMMIT_SHA" --arg dfrb "$DF_RB_SHA" --arg ev "$FR_EV_SHA" \
  '.phase = "FINAL_RELEASE" | .command_index = 18 | .command.inputs = {stage: "final_release_gate", expected_host: $w1, release_sha: $c, allow_web2_exception: false, deploy_failback_readback_sha256: $dfrb} | .evidence_bundle.bundle_sha256 = $ev' \
  "$TMPD/ida_manifest.json" > "$TMPD/fr_manifest.json"
CASES=$((CASES + 1))
run_preview_and_verify "FR-ok" "FINAL_RELEASE" "standard" "$TMPD/fr_manifest.json" "$TMPD/fr_ev.json" "" "$TMPD/att.json" ""
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -eq 0 && "$LAST_V_VERDICT" == "VERIFIED" ]]; then
  pass "HRW-B12f: FINAL_RELEASE readback_verify preview+verify passes"
else
  fail "HRW-B12f: FINAL_RELEASE failed (p_rc=$LAST_P_RC v_rc=$LAST_V_RC log='$LAST_P_LOG $LAST_V_LOG')"
fi

jq -cn --arg fsa "$TS_START" '{phase: "POST_RELEASE_VERIFY", freeze_started_at: $fsa}' > "$TMPD/prv_ev.json"
PRV_EV_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/prv_ev.json" | sha256sum | awk '{print $1}')"
jq --arg w1 "$W1_KEY" --arg ev "$PRV_EV_SHA" \
  '.phase = "POST_RELEASE_VERIFY" | .command_index = 19 | .command.inputs = {stage: "post_release_verify", expected_host: $w1, boundary_name: "B5"} | .evidence_bundle.bundle_sha256 = $ev' \
  "$TMPD/ida_manifest.json" > "$TMPD/prv_manifest.json"
CASES=$((CASES + 1))
run_preview_and_verify "PRV-ok" "POST_RELEASE_VERIFY" "standard" "$TMPD/prv_manifest.json" "$TMPD/prv_ev.json" "" "$TMPD/att.json" ""
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -eq 0 && "$LAST_V_VERDICT" == "VERIFIED" ]]; then
  pass "HRW-B12g: POST_RELEASE_VERIFY readback_verify preview+verify passes"
else
  fail "HRW-B12g: POST_RELEASE_VERIFY failed (p_rc=$LAST_P_RC v_rc=$LAST_V_RC log='$LAST_P_LOG $LAST_V_LOG')"
fi

# UNPAUSE
jq -cn --arg fsa "$TS_START" '{phase: "UNPAUSE", freeze_started_at: $fsa}' > "$TMPD/unp_ev.json"
UNP_EV_SHA="$(python3 -I "$CM_PY" canonicalize "$TMPD/unp_ev.json" | sha256sum | awk '{print $1}')"
jq --arg w1 "$W1_KEY" --arg b5 "$B2_SHA" --arg ev "$UNP_EV_SHA" \
  '.phase = "UNPAUSE" | .command_index = 20 | .command.inputs = {stage: "unpause_gate", expected_host: $w1, b5_bundle_sha256: $b5, require_b5_inventory_match: true, allow_partial_unpause: false} | .evidence_bundle.bundle_sha256 = $ev' \
  "$TMPD/ida_manifest.json" > "$TMPD/unp_manifest.json"

CASES=$((CASES + 1))
run_preview_and_verify "UNPAUSE-ok" "UNPAUSE" "standard" "$TMPD/unp_manifest.json" "$TMPD/unp_ev.json" "" "$TMPD/att.json" ""
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -eq 0 && "$LAST_V_VERDICT" == "VERIFIED" ]]; then
  pass "HRW-B13: UNPAUSE readback_verify preview+verify passes"
else
  fail "HRW-B13: UNPAUSE failed (p_rc=$LAST_P_RC v_rc=$LAST_V_RC verdict=$LAST_V_VERDICT log='$LAST_P_LOG $LAST_V_LOG')"
fi

# Negative: GitHub API error fails verify_containment cleanly and shreds scratch dir
CASES=$((CASES + 1))
run_preview_and_verify "UNPAUSE-api-err" "UNPAUSE" "standard" "$TMPD/unp_manifest.json" "$TMPD/unp_ev.json" "" "$TMPD/att.json" "" "api_error"
if [[ "$LAST_P_RC" -eq 0 && "$LAST_V_RC" -ne 0 && "$LAST_V_VERDICT" == "HOLD" && "$LAST_V_LOG" == *"gh_api_release_failed"* && ! -e "$LAST_WORK_DIR" ]]; then
  pass "HRW-B14: GitHub API error fails verify_containment (gh_api_release_failed) and shreds scratch dir"
else
  fail "HRW-B14: API error not caught (v_rc=$LAST_V_RC verdict=$LAST_V_VERDICT log='$LAST_V_LOG')"
fi

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL CASES=$CASES ==="
if (( FAIL > 0 )); then
  exit 1
fi
