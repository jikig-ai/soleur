#!/usr/bin/env bash
# Offline structural, syntax, mutation, and real-step execution suite for
# .github/workflows/stage0-cpx32-conformance.yml (Ref #9844, #9859, #14941).
set -uo pipefail
export LC_ALL=C

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WF="${REPO_ROOT}/.github/workflows/stage0-cpx32-conformance.yml"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf 'FAIL: %s\n' "$1" >&2; }

# Positive control (ADR-193)
_p=$passes; _f=$fails
pass "self-check: pass() increments"
fail "self-check: fail() increments (expected)"
if [[ $((passes - _p)) -ne 1 || $((fails - _f)) -ne 1 ]]; then
  printf '[FATAL] verdict helpers failed to count\n' >&2
  exit 1
fi
passes=$_p; fails=$_f

# Reusable structural validator (runs on real WF and on every cmp-verified mutant)
cat > "${TMP_DIR}/check_wf.py" <<'PY'
import re, sys

text = open(sys.argv[1], encoding="utf-8").read()
errors = []

if not re.search(r'^on:\s*\n\s+workflow_dispatch:', text, re.M):
    errors.append("must_be_workflow_dispatch_only")
if re.search(r'^\s+(push|pull_request|schedule|workflow_run):', text, re.M):
    errors.append("disallowed_automatic_trigger")
if not re.search(r'^permissions:\s*\n\s+contents:\s*read\b', text, re.M):
    errors.append("workflow_permissions_not_contents_read")
if not re.search(r'cancel-in-progress:\s*false', text):
    errors.append("concurrency_must_not_cancel_in_progress")
if not re.search(r'stage0-cpx32-conformance-state', text):
    errors.append("missing_state_concurrency_group")

# Split jobs crudely by 2-space job headings under jobs:
m_jobs = re.search(r'^jobs:\n(.*)', text, re.S | re.M)
if not m_jobs:
    errors.append("missing_jobs_block")
    jobs_map = {}
else:
    jobs_block = m_jobs.group(1)
    parts = re.split(r'(?m)^  ([a-z0-9_]+):\n', jobs_block)
    jobs_map = {parts[i]: parts[i + 1] for i in range(1, len(parts), 2)}

for req_job in ("preview", "run", "teardown", "teardown_only"):
    if req_job not in jobs_map:
        errors.append(f"missing_job_{req_job}")

if "preview" in jobs_map:
    p = jobs_map["preview"]
    if re.search(r'^\s+environment:', p, re.M):
        errors.append("preview_must_have_zero_environment")
    if "secrets." in p:
        errors.append("preview_must_have_zero_secrets")
    if not re.search(r'terraform\b.*\btest\b', p) or "main.test.sh" not in p:
        errors.append("preview_missing_offline_checks")

if "run" in jobs_map:
    r = jobs_map["run"]
    if "environment: web-platform-infra-apply" not in r:
        errors.append("run_missing_reviewer_environment")
    if "github.ref == 'refs/heads/main'" not in r or "github.run_attempt == 1" not in r or "inputs.confirm == 'RUN-STAGE0-CPX32'" not in r:
        errors.append("run_missing_main_attempt1_confirm_guard")
    if "scripts/stage0-cpx32-conformance-plan-shape.sh" not in r:
        errors.append("run_missing_plan_shape_guard")
    if "betterstack-query.sh" not in r or "--preserve-env" not in r:
        errors.append("run_missing_betterstack_preserve_env_poll")

if "teardown" in jobs_map:
    t = jobs_map["teardown"]
    if "environment: infra-privileged" not in t:
        errors.append("teardown_must_use_unattended_infra_privileged")
    if "always()" not in t or "needs.run.outputs.validated == 'true'" not in t:
        errors.append("teardown_missing_always_validated_guard")
    if "working-directory: infra/stage0-cpx32-conformance" not in t:
        errors.append("teardown_missing_literal_working_directory")
    if "images?type=snapshot" not in t or "primary_ips" not in t:
        errors.append("teardown_missing_6_endpoint_orphan_check")
    if "stage0_cpx32_grade_evidence" not in t:
        errors.append("teardown_missing_evidence_grader")

if "teardown_only" in jobs_map:
    to = jobs_map["teardown_only"]
    if "environment: web-platform-infra-apply" not in to:
        errors.append("teardown_only_missing_reviewer_environment")
    if "working-directory: infra/stage0-cpx32-conformance" not in to:
        errors.append("teardown_only_missing_literal_working_directory")

if re.search(r'\b(ssh|scp)\s+', text):
    errors.append("ssh_or_scp_forbidden")

if errors:
    print("FAIL: " + ",".join(errors), file=sys.stderr)
    sys.exit(1)
print("OK")
PY

cases=$((cases + 1))
if python3 "${TMP_DIR}/check_wf.py" "${WF}" >/dev/null 2>&1; then
  pass "real workflow passes all structural invariants"
else
  fail "real workflow failed structural invariants"
fi

# 2. Extract and syntax-check every shell `run: |` block (bash -n) and embedded python3 blocks (py_compile)
cases=$((cases + 1))
if python3 - "${WF}" "${TMP_DIR}" <<'PY'
import pathlib, py_compile, re, subprocess, sys, textwrap

wf_text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
tmp = pathlib.Path(sys.argv[2])
lines = wf_text.splitlines()
blocks = []
i = 0
while i < len(lines):
    m = re.match(r'^(\s+)run:\s*\|\s*$', lines[i])
    if m:
        base_indent = len(m.group(1))
        i += 1
        body = []
        while i < len(lines):
            ln = lines[i]
            if ln.strip() == "":
                body.append("")
                i += 1
                continue
            indent = len(ln) - len(ln.lstrip(" "))
            if indent <= base_indent:
                break
            body.append(ln)
            i += 1
        blocks.append(textwrap.dedent("\n".join(body)))
    else:
        i += 1

if len(blocks) < 10:
    raise SystemExit(f"expected >=10 run blocks, found {len(blocks)}")

py_count = 0
for idx, blk in enumerate(blocks):
    sh_path = tmp / f"step_{idx}.sh"
    sh_path.write_text(blk, encoding="utf-8")
    r = subprocess.run(["bash", "-n", str(sh_path)], capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit(f"step_{idx}.sh bash -n failed: {r.stderr}")
    for pm in re.finditer(r"<<'PY'\n(.*?)\nPY\b", blk, re.S):
        py_count += 1
        py_path = tmp / f"step_{idx}_{py_count}.py"
        py_path.write_text(textwrap.dedent(pm.group(1)), encoding="utf-8")
        py_compile.compile(str(py_path), doraise=True)

if py_count < 7:
    raise SystemExit(f"expected >=7 embedded python blocks, found {py_count}")
print(f"checked_sh={len(blocks)} checked_py={py_count}")
PY
then
  pass "all extracted workflow shell (bash -n) and embedded python3 (py_compile) blocks pass"
else
  fail "extracted workflow shell/python syntax check failed"
fi

# 3. 14 cmp-verified structural mutations — every mutant must be killed by check_wf.py
python3 - "${WF}" "${TMP_DIR}" <<'PY'
import pathlib, sys
src = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
tmp = pathlib.Path(sys.argv[2])
muts = [
    ("push-trigger", "  workflow_dispatch:", "  push:\n    branches: [main]\n  workflow_dispatch:"),
    ("write-perms", "permissions:\n  contents: read", "permissions:\n  contents: write"),
    ("cancel-true", "cancel-in-progress: false", "cancel-in-progress: true"),
    ("preview-env", "    runs-on: ubuntu-24.04\n    timeout-minutes: 15", "    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    timeout-minutes: 15"),
    ("preview-secret", "REASON: ${{ inputs.reason }}", "REASON: ${{ inputs.reason }}\n          LEAK: ${{ secrets.DOPPLER_TOKEN }}"),
    ("run-no-env", "    environment: web-platform-infra-apply\n    permissions:\n      contents: read\n    outputs:", "    permissions:\n      contents: read\n    outputs:"),
    ("run-no-attempt1", "&& github.run_attempt == 1 &&", "&&"),
    ("run-no-main", "github.ref == 'refs/heads/main' && github.run_attempt == 1", "github.run_attempt == 1"),
    ("run-no-confirm", "&& inputs.confirm == 'RUN-STAGE0-CPX32'\n    runs-on: ubuntu-24.04\n    environment: web-platform-infra-apply", "\n    runs-on: ubuntu-24.04\n    environment: web-platform-infra-apply"),
    ("td-wrong-env", "    environment: infra-privileged", "    environment: web-platform-infra-apply"),
    ("td-no-always", "if: always() && inputs.mode == 'run'", "if: inputs.mode == 'run'"),
    ("td-no-validated", "&& needs.run.outputs.validated == 'true'", ""),
    ("td-no-snapshots", '              ("images", "https://api.hetzner.cloud/v1/images?type=snapshot&per_page=50"),\n', ""),
    ("ssh-injected", "echo \"VERDICT=PASS", "ssh root@1.2.3.4 true\n          echo \"VERDICT=PASS"),
]
for name, old, new in muts:
    assert old in src, f"anchor missing for mutant {name}"
    out = src.replace(old, new, 1)
    assert out != src, f"mutant {name} did not change bytes"
    (tmp / f"mut-{name}.yml").write_text(out, encoding="utf-8")
PY

for mut_name in push-trigger write-perms cancel-true preview-env preview-secret run-no-env run-no-attempt1 run-no-main run-no-confirm td-wrong-env td-no-always td-no-validated td-no-snapshots ssh-injected; do
  cases=$((cases + 1))
  if cmp -s "${WF}" "${TMP_DIR}/mut-${mut_name}.yml"; then
    fail "mutant ${mut_name} identical to source"
    continue
  fi
  rc=0
  python3 "${TMP_DIR}/check_wf.py" "${TMP_DIR}/mut-${mut_name}.yml" >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    pass "mutant killed: ${mut_name}"
  else
    fail "mutant survived: ${mut_name}"
  fi
done

# 4. Real-step execution of extracted `validate` step body (valid + 5 negative cases)
python3 - "${WF}" "${TMP_DIR}/validate-step.sh" <<'PY'
import pathlib, re, sys, textwrap
wf = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
m = re.search(r'- name: Validate dispatch contract, confirm token, and \$5\.00 USD NTE cap.*?run: \|\n(.*?)\n\n      - name:', wf, re.S)
assert m, "could not extract validate step"
pathlib.Path(sys.argv[2]).write_text(textwrap.dedent(m.group(1)), encoding="utf-8")
PY

run_validate_step() {
  local label="$1" want_rc="$2"
  shift 2
  cases=$((cases + 1))
  local out_file="${TMP_DIR}/gh-out-${cases}.txt"
  : > "${out_file}"
  local rc=0
  env "$@" GITHUB_OUTPUT="${out_file}" CONFORMANCE_PREFIX="soleur-stage0-cpx32-" bash "${TMP_DIR}/validate-step.sh" >/dev/null 2>&1 || rc=$?
  if [[ "$rc" -eq "$want_rc" ]]; then
    if [[ "$want_rc" -eq 0 ]] && ! grep -q '^validated=true$' "${out_file}"; then
      fail "$label (missing validated=true in GITHUB_OUTPUT)"
    else
      pass "$label"
    fi
  else
    fail "$label (got rc=${rc}, want ${want_rc})"
  fi
}

run_validate_step "real validate step passes on valid inputs" 0 CONFIRM=RUN-STAGE0-CPX32 MAX_HOURS=4 REASON="Stage-0 run" GH_REF=refs/heads/main RUN_ATTEMPT=1 RUN_ID=999
run_validate_step "real validate step rejects non-main ref" 1 CONFIRM=RUN-STAGE0-CPX32 MAX_HOURS=2 REASON="Stage-0 run" GH_REF=refs/heads/feat RUN_ATTEMPT=1 RUN_ID=999
run_validate_step "real validate step rejects run_attempt=2" 1 CONFIRM=RUN-STAGE0-CPX32 MAX_HOURS=2 REASON="Stage-0 run" GH_REF=refs/heads/main RUN_ATTEMPT=2 RUN_ID=999
run_validate_step "real validate step rejects wrong confirm" 1 CONFIRM=WRONG MAX_HOURS=2 REASON="Stage-0 run" GH_REF=refs/heads/main RUN_ATTEMPT=1 RUN_ID=999
run_validate_step "real validate step rejects max_hours=5" 1 CONFIRM=RUN-STAGE0-CPX32 MAX_HOURS=5 REASON="Stage-0 run" GH_REF=refs/heads/main RUN_ATTEMPT=1 RUN_ID=999
run_validate_step "real validate step rejects blank reason" 1 CONFIRM=RUN-STAGE0-CPX32 MAX_HOURS=2 REASON="   " GH_REF=refs/heads/main RUN_ATTEMPT=1 RUN_ID=999

MIN_CASES=22
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] case count %d below MIN_CASES %d\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf '[FATAL] accounting mismatch: passes(%d) + fails(%d) != cases(%d)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'tests/scripts/test-stage0-cpx32-conformance-workflow.sh: FAIL (%d/%d failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf 'tests/scripts/test-stage0-cpx32-conformance-workflow.sh: PASS (%d/%d)\n' "$passes" "$cases"
