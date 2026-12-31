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

# Reusable YAML-parsed structural validator (runs on real WF and on every cmp-verified mutant)
cat > "${TMP_DIR}/check_wf.py" <<'PY'
import re, sys, yaml

raw_text = open(sys.argv[1], encoding="utf-8").read()
doc = yaml.safe_load(raw_text)
errors = []

if not isinstance(doc, dict):
    print("FAIL: non_dict_yaml", file=sys.stderr)
    sys.exit(1)

on_cfg = doc.get("on") if "on" in doc else doc.get(True)
if not isinstance(on_cfg, dict) or set(on_cfg.keys()) != {"workflow_dispatch"}:
    errors.append("must_be_workflow_dispatch_only")
else:
    inputs = (on_cfg.get("workflow_dispatch") or {}).get("inputs") or {}
    mode_inp = inputs.get("mode") or {}
    if mode_inp.get("default") != "preview":
        errors.append("mode_default_must_be_preview")

perms = doc.get("permissions")
if perms != {"contents": "read"}:
    errors.append("workflow_permissions_not_contents_read")

conc = doc.get("concurrency") or {}
if conc.get("cancel-in-progress") is not False:
    errors.append("concurrency_must_not_cancel_in_progress")
if "stage0-cpx32-conformance-state" not in str(conc.get("group", "")):
    errors.append("missing_state_concurrency_group")

jobs = doc.get("jobs") or {}
for req_job in ("preview", "run", "teardown", "teardown_only"):
    if req_job not in jobs:
        errors.append(f"missing_job_{req_job}")

def strip_sh_comments(script: str) -> str:
    return "\n".join(ln for ln in script.splitlines() if not ln.lstrip().startswith("#"))

def job_runs(job_obj) -> str:
    return "\n".join(strip_sh_comments(str(s.get("run", ""))) for s in (job_obj.get("steps") or []) if isinstance(s, dict))

def job_has_plan_shape_before_apply(job_obj) -> bool:
    for s in (job_obj.get("steps") or []):
        if not isinstance(s, dict) or "run" not in s:
            continue
        body = strip_sh_comments(str(s["run"]))
        idx_guard = body.find("scripts/stage0-cpx32-conformance-plan-shape.sh")
        idx_apply = body.find("terraform apply")
        if idx_guard != -1 and idx_apply != -1 and idx_guard < idx_apply:
            return True
    return False

if "preview" in jobs:
    p = jobs["preview"]
    if "environment" in p:
        errors.append("preview_must_have_zero_environment")
    if "secrets." in yaml.safe_dump(p):
        errors.append("preview_must_have_zero_secrets")
    p_run = job_runs(p)
    if not re.search(r'terraform\b.*\btest\b', p_run) or "main.test.sh" not in p_run:
        errors.append("preview_missing_offline_checks")

if "run" in jobs:
    r = jobs["run"]
    if r.get("environment") != "web-platform-infra-apply":
        errors.append("run_missing_reviewer_environment")
    r_if = str(r.get("if", ""))
    if "github.ref == 'refs/heads/main'" not in r_if or "github.run_attempt == 1" not in r_if or "inputs.confirm == 'RUN-STAGE0-CPX32'" not in r_if:
        errors.append("run_missing_main_attempt1_confirm_guard")
    if not job_has_plan_shape_before_apply(r):
        errors.append("run_missing_plan_shape_before_apply")
    r_run = job_runs(r)
    if "betterstack-query.sh" not in r_run or "--preserve-env" not in r_run or "s3Cluster" not in r_run or "JSONExtractRaw(raw, 'message_json') AS msg_json" not in r_run:
        errors.append("run_missing_betterstack_preserve_env_s3cluster_or_message_json")
    if "::add-mask::" not in r_run:
        errors.append("run_missing_bs_token_mask")

if "teardown" in jobs:
    t = jobs["teardown"]
    if t.get("environment") != "infra-privileged":
        errors.append("teardown_must_use_unattended_infra_privileged")
    t_if = str(t.get("if", ""))
    if "always()" not in t_if or "needs.run.outputs.validated == 'true'" not in t_if:
        errors.append("teardown_missing_always_validated_guard")
    if not any(s.get("working-directory") == "infra/stage0-cpx32-conformance" for s in (t.get("steps") or []) if isinstance(s, dict)):
        errors.append("teardown_missing_literal_working_directory")
    if not job_has_plan_shape_before_apply(t):
        errors.append("teardown_missing_plan_shape_before_apply")
    t_run = job_runs(t)
    for ep in ("v1/servers?", "v1/volumes?", "v1/primary_ips?", "v1/firewalls?", "v1/ssh_keys?", "v1/images?type=snapshot"):
        if ep not in t_run:
            errors.append(f"teardown_missing_endpoint_{ep}")
    if "stage0_cpx32_grade_evidence" not in t_run:
        errors.append("teardown_missing_evidence_grader")

if "teardown_only" in jobs:
    to = jobs["teardown_only"]
    if to.get("environment") != "web-platform-infra-apply":
        errors.append("teardown_only_missing_reviewer_environment")
    if not any(s.get("working-directory") == "infra/stage0-cpx32-conformance" for s in (to.get("steps") or []) if isinstance(s, dict)):
        errors.append("teardown_only_missing_literal_working_directory")
    if not job_has_plan_shape_before_apply(to):
        errors.append("teardown_only_missing_plan_shape_before_apply")

all_runs = "\n".join(job_runs(j) for j in jobs.values() if isinstance(j, dict))
if re.search(r'\b(ssh|scp)\s+', all_runs):
    errors.append("ssh_or_scp_forbidden")

if errors:
    print("FAIL: " + ",".join(errors), file=sys.stderr)
    sys.exit(1)
print("OK")
PY

cases=$((cases + 1))
if python3 "${TMP_DIR}/check_wf.py" "${WF}" >/dev/null 2>&1; then
  pass "real workflow passes all YAML-parsed structural invariants"
else
  fail "real workflow failed YAML-parsed structural invariants"
fi

# 2. Extract via yaml.safe_load and syntax-check every shell `run` block (bash -n) and RAW un-dedented Python heredocs (py_compile)
cases=$((cases + 1))
if python3 - "${WF}" "${TMP_DIR}" <<'PY'
import pathlib, py_compile, re, subprocess, sys, yaml

doc = yaml.safe_load(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
tmp = pathlib.Path(sys.argv[2])
blocks = []
for jname, job in (doc.get("jobs") or {}).items():
    for sidx, step in enumerate(job.get("steps") or []):
        if isinstance(step, dict) and isinstance(step.get("run"), str):
            blocks.append((f"{jname}_{sidx}", step["run"]))

if len(blocks) < 10:
    raise SystemExit(f"expected >=10 run blocks, found {len(blocks)}")

py_count = 0
for label, blk in blocks:
    sh_path = tmp / f"step_{label}.sh"
    sh_path.write_text(blk, encoding="utf-8")
    r = subprocess.run(["bash", "-n", str(sh_path)], capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit(f"step_{label}.sh bash -n failed: {r.stderr}")
    for pm in re.finditer(r"<<'PY'\n(.*?)\n[ \t]*PY\b", blk, re.S):
        py_count += 1
        py_path = tmp / f"step_{label}_{py_count}.py"
        # Compile RAW un-dedented heredoc body directly (no textwrap.dedent)
        py_path.write_text(pm.group(1), encoding="utf-8")
        py_compile.compile(str(py_path), doraise=True)

if py_count < 7:
    raise SystemExit(f"expected >=7 embedded python blocks, found {py_count}")
print(f"checked_sh={len(blocks)} checked_py={py_count}")
PY
then
  pass "all extracted workflow shell (bash -n) and raw un-dedented python3 (py_compile) blocks pass"
else
  fail "extracted workflow shell/python syntax check failed"
fi

# 3. 22 cmp-verified structural mutations — every mutant must be killed by check_wf.py
python3 - "${WF}" "${TMP_DIR}" <<'PY'
import pathlib, sys
src = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
tmp = pathlib.Path(sys.argv[2])
muts = [
    ("push-trigger", "  workflow_dispatch:", "  push:\n    branches: [main]\n  workflow_dispatch:"),
    ("mode-default-run", "        default: preview", "        default: run"),
    ("write-perms", "permissions:\n  contents: read", "permissions:\n  contents: write"),
    ("cancel-true", "cancel-in-progress: false", "cancel-in-progress: true"),
    ("conc-group", "|| 'stage0-cpx32-conformance-state'", "|| 'stage0-cpx32-other-group'"),
    ("preview-env", "    runs-on: ubuntu-24.04\n    timeout-minutes: 15", "    runs-on: ubuntu-24.04\n    environment: infra-privileged\n    timeout-minutes: 15"),
    ("preview-secret", "REASON: ${{ inputs.reason }}", "REASON: ${{ inputs.reason }}\n          LEAK: ${{ secrets.DOPPLER_TOKEN }}"),
    ("run-no-env", "    environment: web-platform-infra-apply\n    permissions:\n      contents: read\n    outputs:", "    permissions:\n      contents: read\n    outputs:"),
    ("run-no-attempt1", "&& github.run_attempt == 1 &&", "&&"),
    ("run-no-main", "github.ref == 'refs/heads/main' && github.run_attempt == 1", "github.run_attempt == 1"),
    ("run-no-confirm", "&& inputs.confirm == 'RUN-STAGE0-CPX32'\n    runs-on: ubuntu-24.04\n    environment: web-platform-infra-apply", "\n    runs-on: ubuntu-24.04\n    environment: web-platform-infra-apply"),
    ("run-no-plan-shape", '          bash "${GITHUB_WORKSPACE}/scripts/stage0-cpx32-conformance-plan-shape.sh" "${PLAN_JSON}" create\n', ""),
    ("no-preserve-env", " --preserve-env ", " "),
    ("no-message-json", ", JSONExtractRaw(raw, 'message_json') AS msg_json", ""),
    ("no-add-mask", "::add-mask::", "::notice::"),
    ("td-wrong-env", "    environment: infra-privileged", "    environment: web-platform-infra-apply"),
    ("td-no-always", "if: always() && inputs.mode == 'run'", "if: inputs.mode == 'run'"),
    ("td-no-validated", "&& needs.run.outputs.validated == 'true'", ""),
    ("td-no-plan-shape", '          bash "${GITHUB_WORKSPACE}/scripts/stage0-cpx32-conformance-plan-shape.sh" "${PLAN_JSON}" destroy\n          terraform apply -input=false "${PLAN_BIN}"\n\n      - name: Six-endpoint paginated Hetzner zero-orphan readback\n        id: orphan_check', '          terraform apply -input=false "${PLAN_BIN}"\n\n      - name: Six-endpoint paginated Hetzner zero-orphan readback\n        id: orphan_check'),
    ("to-no-plan-shape", '          bash "${GITHUB_WORKSPACE}/scripts/stage0-cpx32-conformance-plan-shape.sh" "${PLAN_JSON}" destroy\n          terraform apply -input=false "${PLAN_BIN}"\n\n      - name: Six-endpoint paginated Hetzner zero-orphan readback (recovery)', '          terraform apply -input=false "${PLAN_BIN}"\n\n      - name: Six-endpoint paginated Hetzner zero-orphan readback (recovery)'),
    ("td-no-snapshots", '              ("images", "https://api.hetzner.cloud/v1/images?type=snapshot&per_page=50"),\n', ""),
    ("ssh-injected", "echo \"VERDICT=PASS", "ssh root@1.2.3.4 true\n          echo \"VERDICT=PASS"),
]
for name, old, new in muts:
    assert old in src, f"anchor missing for mutant {name}"
    out = src.replace(old, new, 1)
    assert out != src, f"mutant {name} did not change bytes"
    (tmp / f"mut-{name}.yml").write_text(out, encoding="utf-8")
PY

for mut_name in push-trigger mode-default-run write-perms cancel-true conc-group preview-env preview-secret run-no-env run-no-attempt1 run-no-main run-no-confirm run-no-plan-shape no-preserve-env no-message-json no-add-mask td-wrong-env td-no-always td-no-validated td-no-plan-shape to-no-plan-shape td-no-snapshots ssh-injected; do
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

# 4. Real-step execution of extracted `validate` and `finalize_evidence` steps via yaml.safe_load
python3 - "${WF}" "${TMP_DIR}/validate-step.sh" "${TMP_DIR}/finalize-step.sh" <<'PY'
import pathlib, sys, yaml
doc = yaml.safe_load(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
val = next(s["run"] for s in doc["jobs"]["run"]["steps"] if s.get("id") == "validate")
fin = next(s["run"] for s in doc["jobs"]["teardown"]["steps"] if s.get("id") == "finalize_evidence")
pathlib.Path(sys.argv[2]).write_text(val, encoding="utf-8")
pathlib.Path(sys.argv[3]).write_text(fin, encoding="utf-8")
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

# Real finalize_evidence step execution (valid + missing + corrupt pre-teardown evidence)
mkdir -p "${TMP_DIR}/fin-ok" "${TMP_DIR}/fin-missing" "${TMP_DIR}/fin-corrupt"
python3 - "${TMP_DIR}/fin-ok/stage0-cpx32-evidence-pre-teardown.json" "${TMP_DIR}/fin-corrupt/stage0-cpx32-evidence-pre-teardown.json" <<'PY'
import json, pathlib, sys
valid = {
    "schema": "soleur.stage0_cpx32_evidence.v1",
    "run_id": "1234567890",
    "repo_commit_sha": "a" * 40,
    "report_sha256": "b" * 64,
    "report_sha256_verified": True,
    "server_type": "cpx32",
    "location": "hel1",
    "image": "ubuntu-26.04",
    "max_hours": 2,
    "worst_case_vat_incl_usd": 0.1406,
    "pre_k3s_ordering_verified": True,
    "stages": {
        "baseline": {"status": "ok"},
        "arm_a_s2": {"status": "ok"},
        "s5_nftables": {"status": "ok"},
        "s6_parity": {"status": "ok", "stage0_pre_luks_cpx32_parity": True, "inner_bwrap_disabled": True},
        "arm_b_k3s": {"status": "ok"},
    },
    "summary": {"status": "ok", "evaluation": {"overallPassed": True, "selectedArm": "arm_a_bespoke_runsc"}},
}
pathlib.Path(sys.argv[1]).write_text(json.dumps(valid), encoding="utf-8")
corrupt = dict(valid)
corrupt["report_sha256_verified"] = False
pathlib.Path(sys.argv[2]).write_text(json.dumps(corrupt), encoding="utf-8")
PY

for fin_case in "fin-ok:0:real finalize_evidence step grades valid evidence PASS" "fin-missing:1:real finalize_evidence step fails closed on missing pre-teardown file" "fin-corrupt:1:real finalize_evidence step fails closed on unverified report_sha256"; do
  IFS=: read -r fin_dir want_rc fin_label <<< "${fin_case}"
  cases=$((cases + 1))
  rc=0
  (cd "${REPO_ROOT}" && RUNNER_TEMP="${TMP_DIR}/${fin_dir}" bash "${TMP_DIR}/finalize-step.sh" >/dev/null 2>&1) || rc=$?
  if [[ "$rc" -eq "$want_rc" ]]; then
    pass "${fin_label}"
  else
    fail "${fin_label} (got rc=${rc}, want ${want_rc})"
  fi
done

# 5. Real poll-step Python execution against split Better Stack `message_json`, inline `json=`, and `status=failed`
python3 - "${WF}" "${TMP_DIR}/poll-scan.py" "${TMP_DIR}/poll-assemble.py" <<'PY'
import pathlib, re, sys, yaml
doc = yaml.safe_load(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
poll_run = next(s["run"] for s in doc["jobs"]["run"]["steps"] if s.get("id") == "poll")
py_blocks = [m.group(1) for m in re.finditer(r"<<'PY'\n(.*?)\n[ \t]*PY\b", poll_run, re.S)]
if len(py_blocks) != 2:
    raise SystemExit(f"expected 2 python blocks in poll step, found {len(py_blocks)}")
pathlib.Path(sys.argv[2]).write_text(py_blocks[0], encoding="utf-8")
pathlib.Path(sys.argv[3]).write_text(py_blocks[1], encoding="utf-8")
PY

for poll_mode in split_json_str inline_json failed_summary; do
  cases=$((cases + 1))
  if python3 - "${TMP_DIR}/poll-scan.py" "${TMP_DIR}/poll-assemble.py" "${TMP_DIR}/poll-${poll_mode}.jsonl" "${TMP_DIR}/ev-${poll_mode}.json" "${poll_mode}" <<'PY'
import hashlib, json, pathlib, subprocess, sys

scan_py, asm_py, in_jsonl, out_ev, mode = sys.argv[1:6]
run_id = "52849563741"
repo_sha = "a" * 40
stages = {
    "baseline": {"status": "ok", "cpus": 4, "nativeGitCloneP95Ms": 169.53},
    "arm_a_s2": {"status": "ok", "coldStartP95Ms": 123.87},
    "s5_nftables": {"status": "ok", "blockedImds": True},
    "s6_parity": {"status": "ok", "canaryLeaks": 0, "stage0_pre_luks_cpx32_parity": True, "inner_bwrap_disabled": True},
    "arm_b_k3s": {"status": "ok", "bringupSeconds": 106.44, "idleControlPlaneRssMiB": 762.51},
    "summary": {"status": "ok", "pre_k3s_ordering_verified": True, "evaluation": {"overallPassed": True}},
}
canonical_sha = hashlib.sha256(
    json.dumps({k: stages[k] for k in ("baseline", "arm_a_s2", "s5_nftables", "s6_parity", "arm_b_k3s", "summary")},
               separators=(",", ":"), sort_keys=True, ensure_ascii=False).encode("utf-8")
).hexdigest()

rows = []
if mode == "failed_summary":
    rows.append({
        "msg": f"SOLEUR_STAGE0_CPX32 run_id={run_id} stage=summary status=failed json=",
        "msg_json": json.dumps({"status": "failed", "evaluation": {"overallPassed": False}}),
    })
else:
    for sname, sbody in stages.items():
        # Deliberately serialize with unsorted keys (and multiline indent on baseline for split_json_str)
        unsorted = json.dumps(sbody, indent=2, sort_keys=False) if (mode == "split_json_str" and sname == "baseline") else json.dumps(sbody, separators=(",", ":"), sort_keys=False)
        if mode == "split_json_str":
            rows.append({"msg": f"SOLEUR_STAGE0_CPX32 run_id={run_id} stage={sname} status=ok json=", "msg_json": unsorted})
        else:
            rows.append({"msg": f"SOLEUR_STAGE0_CPX32 run_id={run_id} stage={sname} status=ok json={unsorted}", "msg_json": ""})
    if mode == "split_json_str":
        # Verify null msg and malformed braced msg_json rows are safely ignored without crashing scan or assemble
        rows.append({"msg": None, "msg_json": ""})
        rows.append({"msg": f"SOLEUR_STAGE0_CPX32 run_id={run_id} stage=baseline status=ok json=", "msg_json": "{not: valid json}"})
    rows.append({
        "msg": f"SOLEUR_STAGE0_CPX32 run_id={run_id} stage=complete status=ok repo_sha={repo_sha} report_sha256={canonical_sha}",
        "msg_json": "",
    })

pathlib.Path(in_jsonl).write_text("\n".join(json.dumps(r) for r in rows) + "\n", encoding="utf-8")
scan_res = subprocess.run(["python3", scan_py, in_jsonl, run_id, repo_sha], capture_output=True, text=True)
if mode == "failed_summary":
    if scan_res.returncode != 2:
        raise SystemExit(f"expected rc=2 on failed_summary, got {scan_res.returncode}: {scan_res.stderr}")
    if "stage=summary status=failed json=" not in scan_res.stderr or '"overallPassed":false' not in scan_res.stderr:
        raise SystemExit(f"failed_summary stderr missing reconstructed summary payload: {scan_res.stderr!r}")
    sys.exit(0)
if scan_res.returncode != 0:
    raise SystemExit(f"poll scan failed on {mode}: rc={scan_res.returncode} stderr={scan_res.stderr}")
complete_line = scan_res.stdout.strip()
asm_res = subprocess.run(["python3", asm_py, in_jsonl, complete_line, out_ev, run_id, repo_sha, "2", "0.1405"], capture_output=True, text=True)
if asm_res.returncode != 0:
    raise SystemExit(f"poll assemble failed on {mode}: rc={asm_res.returncode} stderr={asm_res.stderr}")
ev = json.loads(pathlib.Path(out_ev).read_text(encoding="utf-8"))
if not ev.get("report_sha256_verified") or ev.get("report_sha256") != canonical_sha:
    raise SystemExit(f"evidence sha mismatch on {mode}: {ev}")
PY
  then
    pass "real poll step python handles ${poll_mode}"
  else
    fail "real poll step python failed on ${poll_mode}"
  fi
done

MIN_CASES=36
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
