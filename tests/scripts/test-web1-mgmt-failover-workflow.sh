#!/usr/bin/env bash
# Structural + mutation tests for .github/workflows/web1-mgmt-failover.yml (Ref #14081).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
WF="$REPO_ROOT/.github/workflows/web1-mgmt-failover.yml"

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
  printf 'test-web1-mgmt-failover-workflow: FAIL (instrument self-test failed)\n' >&2
  exit 1
fi
PASS=$_st_p; FAIL=$_st_f

TMPD="$(mktemp -d)"
assert_fixture_dir "$TMPD"
_wmfw_floor() {
  local rc="${_wmfw_rc:-0}"
  assert_fixture_dir "$TMPD"
  rm -rf -- "$TMPD"
  MIN_CASES=26
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -ne "$CASES" ]]; then
    printf 'test-web1-mgmt-failover-workflow: FAIL (counter conservation violated: PASS=%d FAIL=%d CASES=%d)\n' "$PASS" "$FAIL" "$CASES" >&2
    exit 1
  fi
  if [[ "$rc" -eq 0 && $((PASS + FAIL)) -lt "$MIN_CASES" ]]; then
    printf 'test-web1-mgmt-failover-workflow: FAIL (only %d assertions ran; floor %d)\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
    exit 1
  fi
}
trap '_wmfw_rc=$?; _wmfw_floor' EXIT

cat > "$TMPD/check_wf.py" <<'PY'
import re
import sys
import yaml

wf_path = sys.argv[1]
with open(wf_path, "r", encoding="utf-8") as fh:
    raw = fh.read()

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

# 2. #13854 closed top-level env keys & zero workflow-level defaults
if "defaults" in data:
    sys.exit("workflow-level defaults: is forbidden (#13854)")
env_blk = data.get("env")
if not isinstance(env_blk, dict) or set(env_blk.keys()) != {"TERRAFORM_VERSION", "TF_VAR_terraform_version", "INFRA_DIR"}:
    sys.exit(f"workflow-level env keys must be closed set, got {env_blk!r}")
if env_blk["TERRAFORM_VERSION"] != env_blk["TF_VAR_terraform_version"]:
    sys.exit("TERRAFORM_VERSION must equal TF_VAR_terraform_version")
if env_blk["INFRA_DIR"] != "apps/web-platform/infra":
    sys.exit("INFRA_DIR must be apps/web-platform/infra")

# 3. Job-level concurrency (preview per-run; actuate shares R2 serializer; no workflow-level concurrency)
if "concurrency" in data:
    sys.exit("workflow-level concurrency must not hold the R2 serializer during read-only preview (use job-level concurrency)")

# 4. Jobs: preview (AP-024 read-only) + actuate (Tier-B environment)
jobs = data.get("jobs", {})
if set(jobs.keys()) != {"preview", "actuate"}:
    sys.exit(f"jobs must be exactly preview and actuate, got {sorted(jobs.keys())}")

preview = jobs["preview"]
if "environment" in preview:
    sys.exit("AP-024 violation: preview job must NOT declare environment:")
prev_perms = preview.get("permissions", {})
if prev_perms != {"contents": "read"}:
    sys.exit(f"AP-024 violation: preview permissions must be contents:read only, got {prev_perms!r}")
prev_conc = preview.get("concurrency")
if not isinstance(prev_conc, dict) or "github.run_id" not in str(prev_conc.get("group", "")) or prev_conc.get("cancel-in-progress") is not False:
    sys.exit(f"preview concurrency must be per-run with cancel-in-progress=false, got {prev_conc!r}")
prev_yaml = yaml.safe_dump(preview)
if "secrets." in prev_yaml or "infra-credentials" in prev_yaml or "terraform apply" in prev_yaml:
    sys.exit("AP-024 violation: preview job must hold zero secrets, infra-credentials, or terraform apply")

prev_grade = step_by_id(preview, "grade")
require_code_patterns(
    code_lines(prev_grade.get("run", "")),
    "preview.grade",
    (
        (r"command-manifest\.py\s+digest\b", "manifest digest computation"),
        (r"command-manifest\.py\s+grade\b", "manifest grade computation"),
        (r"--expected-kind\s+terraform_saved_plan_apply\b", "apply-kind pin in preview"),
        (r"--commit-sha\s+\"\$GITHUB_SHA\"", "commit_sha pin in preview"),
        (r"--workflow-sha256\s+\"\$wf_sha\"", "workflow_sha256 pin in preview"),
        (r"--eligibility-file\b", "eligibility binding in preview"),
        (r"\bweb1_mgmt_verify_web2_eligibility\b", "web-2 eligibility verifier in preview"),
        (r"VERDICT=PASS\b", "machine-parseable preview VERDICT=PASS"),
        (r"VERDICT=HOLD\b", "machine-parseable preview VERDICT=HOLD"),
    ),
)

actuate = jobs["actuate"]
if actuate.get("environment") != "web-platform-infra-apply":
    sys.exit(f"actuate must use environment: web-platform-infra-apply, got {actuate.get('environment')!r}")
if actuate.get("needs") not in ("preview", ["preview"]):
    sys.exit("actuate must declare needs: preview")
act_conc = actuate.get("concurrency")
if not isinstance(act_conc, dict) or act_conc.get("group") != "terraform-apply-web-platform-host" or act_conc.get("cancel-in-progress") is not False:
    sys.exit(f"actuate concurrency must pin terraform-apply-web-platform-host cancel-in-progress=false, got {act_conc!r}")
act_if = str(actuate.get("if", ""))
if "needs.preview.outputs.verdict == 'PASS'" not in act_if or "inputs.mode == 'actuate'" not in act_if:
    sys.exit(f"actuate if: must require inputs.mode == 'actuate' and needs.preview.outputs.verdict == 'PASS', got {act_if!r}")

steps = actuate.get("steps", [])

# Step-scoped verification on verify_approval
verify_step = step_by_id(actuate, "verify_approval")
require_code_patterns(
    code_lines(verify_step.get("run", "")),
    "actuate.verify_approval",
    (
        (r'"\$GITHUB_REF"\s*!=\s*refs/heads/main', "refs/heads/main guard"),
        (r'"\$RUN_ATTEMPT"\s*!=\s*"1"', "run_attempt == 1 guard"),
        (r'"\$CRED_SOURCE"\s*!=\s*"tier_b"', "Tier-B CRED_SOURCE guard"),
        (r'CONFIRM_MANIFEST_SHA256.*PREVIEW_MANIFEST_SHA256', "verbatim confirm_manifest_sha256 == preview binding"),
        (r"command-manifest\.py\s+grade\b", "independent command-manifest.py grade"),
        (r"--expected-kind\s+terraform_saved_plan_apply\b", "apply-kind pin in verify_approval"),
        (r"--commit-sha\b", "runtime commit_sha pin"),
        (r"--workflow-sha256\b", "runtime workflow_sha256 pin"),
        (r"--eligibility-file\b", "eligibility file binding"),
        (r"^umask\s+077$", "umask 077"),
    ),
)

# Step-scoped verification on plan
plan_step = step_by_id(actuate, "plan")
if "DOPPLER_TOKEN" not in (plan_step.get("env") or {}):
    sys.exit("actuate step 'plan' must bind DOPPLER_TOKEN in env:")
plan_lines = code_lines(plan_step.get("run", ""))
if any(re.search(r"-target(?:=|\s+)[\"']?\$", ln) for ln in plan_lines):
    sys.exit("actuate.plan must use literal -target= addresses, never a variable ($target)")
require_code_patterns(
    plan_lines,
    "actuate.plan",
    (
        (r"^umask\s+077$", "umask 077"),
        (r"\b_bearer_ok\b", "stdin-bearer _bearer_ok validation in plan"),
        (r"\bweb1_mgmt_verify_connector_census\b", "live strict connector census before planning"),
        (r"\bshred\s+-u\b.*ci_ssh_key", "immediate shred of ephemeral private SSH key"),
        (r"doppler\s+run\s+--preserve-env\b", "doppler run --preserve-env (ADR-241 D6)"),
        (r"\bterraform\s+plan\b.*-var=\"ssh_key_path=", "ephemeral ssh_key_path terraform var"),
        (r'-target="cloudflare_zero_trust_tunnel_cloudflared_config\.web"', "literal tunnel -target"),
        (r'-target="cloudflare_record\.app"', "literal fallback -target"),
        (r"\|\s*tf_redact_random_ids\b", "tf_redact_random_ids redactor on plan"),
        (r"\btunnel_config_read\b", "live tunnel readback for convergence"),
        (r"\bweb1_mgmt_failover_gate_ssh\b", "MGMT_SSH saved-plan gate"),
        (r"\bweb1_mgmt_failover_gate_deploy\b", "MGMT_DEPLOY saved-plan gate"),
        (r"\bweb1_mgmt_failover_gate_fallback\b", "MGMT_FALLBACK saved-plan gate"),
        (r"\bALREADY_CONVERGED\b", "ALREADY_CONVERGED handling"),
        (r"^ci_key_rotation_gate\b", "ci_key_rotation_gate call"),
    ),
)

# Step-scoped verification on apply: exactly ONE terraform apply step + single terraform apply line + exact two-line pre-apply pin (F8 + C2)
apply_steps = [s for s in steps if any(re.search(r"\bterraform\s+apply\b", ln) for ln in code_lines(s.get("run", "")))]
if len(apply_steps) != 1 or apply_steps[0].get("id") != "apply":
    sys.exit(f"actuate must have exactly 1 terraform apply step (id=apply), got {[s.get('id') for s in apply_steps]!r}")
apply_step = apply_steps[0]
if "DOPPLER_TOKEN" not in (apply_step.get("env") or {}):
    sys.exit("actuate step 'apply' must bind DOPPLER_TOKEN in env:")
apply_lines = code_lines(apply_step.get("run", ""))
require_code_patterns(
    apply_lines,
    "actuate.apply",
    (
        (r"^umask\s+077$", "umask 077"),
        (r"--expected-kind\s+terraform_saved_plan_apply\b", "apply-kind pin in apply"),
        (r"--graded-plan-sha256\b", "graded plan sha256 binding"),
        (r"--applied-plan-sha256\b", "applied plan sha256 binding"),
        (r"doppler\s+run\s+--preserve-env\b", "doppler run --preserve-env (ADR-241 D6)"),
        (r"\|\s*tf_redact_random_ids\b", "tf_redact_random_ids redactor on apply"),
        (r"\b_bearer_ok\b", "stdin-bearer _bearer_ok validation in apply"),
        (r"\bweb1_mgmt_verify_tunnel_readback\b", "post-apply live tunnel readback"),
        (r"\bweb1_mgmt_verify_apex_fallback_readback\b", "post-apply live apex fallback readback"),
    ),
)
apply_idxs = [i for i, ln in enumerate(apply_lines) if re.search(r"\bterraform\s+apply\b", ln)]
if len(apply_idxs) != 1:
    sys.exit(f"actuate.apply must contain exactly 1 terraform apply line, got {len(apply_idxs)}")
apply_idx = apply_idxs[0]
cmd_idx = apply_idx
while cmd_idx > 0 and apply_lines[cmd_idx - 1].endswith("\\"):
    cmd_idx -= 1
if cmd_idx < 2:
    sys.exit("pre-apply guard lines missing before terraform apply")
if not re.match(r"^ci_key_rotation_bound\b", apply_lines[cmd_idx - 1]):
    sys.exit(f"line immediately before terraform apply must call ci_key_rotation_bound, got: {apply_lines[cmd_idx - 1]!r}")
if not re.match(r'^bash\s+"?\$\{GITHUB_WORKSPACE\}/tests/scripts/lib/bastion-host-replace-gate\.sh"?\s+connector-guard-plan\b', apply_lines[cmd_idx - 2]):
    sys.exit(f"line before ci_key_rotation_bound must call connector-guard-plan, got: {apply_lines[cmd_idx - 2]!r}")

# Step-scoped verification on final_verdict (if: always() cleanup + VERDICT emission)
fv_step = step_by_id(actuate, "final_verdict")
if str(fv_step.get("if", "")).strip() != "always()":
    sys.exit(f"actuate.final_verdict must run with if: always(), got {fv_step.get('if')!r}")
require_code_patterns(
    code_lines(fv_step.get("run", "")),
    "actuate.final_verdict",
    (
        (r"\bshred\s+-u\b", "shred -u cleanup of runner-local plan files"),
        (r'VERDICT=\$\{verdict\}', "structured final VERDICT output"),
    ),
)

# No secrets: inherit, no upload-artifact
if "secrets: inherit" in raw or "upload-artifact" in raw:
    sys.exit("workflow must never use secrets: inherit or upload-artifact")

print("OK")
PY

echo "=== 1. Live workflow structural contract ==="
rc=0
out=$(python3 -I "$TMPD/check_wf.py" "$WF" 2>&1) || rc=$?
CASES=$((CASES + 1))
if [[ "$rc" -eq 0 && "$out" == "OK" ]]; then
  pass "WF-1a: web1-mgmt-failover.yml passes all AP-024, trigger, concurrency, step-scoped, and pre-apply invariants"
else
  fail "WF-1a: live workflow failed check (rc=$rc out='$out')"
fi

run_wf_mutant() {
  local label="$1" mut_file="$2" want_err="$3"
  CASES=$((CASES + 1))
  if [[ ! -f "$WF" ]]; then
    fail "$label: workflow file missing"
    return
  fi
  if cmp -s "$WF" "$mut_file"; then
    fail "$label: mutant did not alter workflow file"
    return
  fi
  local mrc=0 mout=""
  mout=$(python3 -I "$TMPD/check_wf.py" "$mut_file" 2>&1) || mrc=$?
  if [[ "$mrc" -ne 0 && "$mout" == *"$want_err"* ]]; then
    pass "$label"
  else
    fail "$label (want rc!=0 + '$want_err', got rc=$mrc out='$mout')"
  fi
}

echo "=== 2. Workflow mutation matrix (cmp-verified) ==="
if [[ -f "$WF" ]]; then
  # M1: push trigger added
  python3 -I -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
onk = "on" if "on" in d else True
d[onk]["push"] = {"branches": ["main"]}
yaml.safe_dump(d, open(sys.argv[2], "w"), sort_keys=False)
' "$WF" "$TMPD/m_push.yml"
  run_wf_mutant "WF-M1: adding push trigger rejected" "$TMPD/m_push.yml" "workflow_dispatch only"

  # M2: schedule trigger added
  python3 -I -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
onk = "on" if "on" in d else True
d[onk]["schedule"] = [{"cron": "0 * * * *"}]
yaml.safe_dump(d, open(sys.argv[2], "w"), sort_keys=False)
' "$WF" "$TMPD/m_sched.yml"
  run_wf_mutant "WF-M2: adding schedule trigger rejected" "$TMPD/m_sched.yml" "workflow_dispatch only"

  # M3: workflow-level defaults added (#13854)
  python3 -I -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
d["defaults"] = {"run": {"shell": "bash"}}
yaml.safe_dump(d, open(sys.argv[2], "w"), sort_keys=False)
' "$WF" "$TMPD/m_defaults.yml"
  run_wf_mutant "WF-M3: workflow-level defaults rejected (#13854)" "$TMPD/m_defaults.yml" "defaults: is forbidden"

  # M4: preview job given environment (AP-024 violation)
  python3 -I -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
d["jobs"]["preview"]["environment"] = "web-platform-infra-apply"
yaml.safe_dump(d, open(sys.argv[2], "w"), sort_keys=False)
' "$WF" "$TMPD/m_prev_env.yml"
  run_wf_mutant "WF-M4: preview job with environment rejected (AP-024)" "$TMPD/m_prev_env.yml" "AP-024 violation"

  # M5: preview job given contents:write (AP-024 violation)
  python3 -I -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
d["jobs"]["preview"]["permissions"] = {"contents": "write"}
yaml.safe_dump(d, open(sys.argv[2], "w"), sort_keys=False)
' "$WF" "$TMPD/m_prev_perm.yml"
  run_wf_mutant "WF-M5: preview job with write permissions rejected (AP-024)" "$TMPD/m_prev_perm.yml" "AP-024 violation"

  # M6: preview job reading a secret (AP-024 violation)
  sed 's/python3 -I scripts\/lib\/command-manifest.py/echo "${{ secrets.DOPPLER_TOKEN }}" \&\& python3 -I scripts\/lib\/command-manifest.py/' "$WF" > "$TMPD/m_prev_sec.yml"
  run_wf_mutant "WF-M6: preview job referencing secrets rejected (AP-024)" "$TMPD/m_prev_sec.yml" "AP-024 violation"

  # M7: actuate environment downgraded
  sed 's/environment: web-platform-infra-apply/environment: infra-privileged/' "$WF" > "$TMPD/m_env.yml"
  run_wf_mutant "WF-M7: actuate downgraded off web-platform-infra-apply rejected" "$TMPD/m_env.yml" "web-platform-infra-apply"

  # M8: ci_key_rotation_bound dropped
  sed '/ci_key_rotation_bound/d' "$WF" > "$TMPD/m_c2.yml"
  run_wf_mutant "WF-M8: dropping ci_key_rotation_bound rejected" "$TMPD/m_c2.yml" "ci_key_rotation_bound"

  # M9: connector-guard-plan dropped
  sed '/connector-guard-plan/d' "$WF" > "$TMPD/m_f8.yml"
  run_wf_mutant "WF-M9: dropping connector-guard-plan rejected" "$TMPD/m_f8.yml" "connector-guard-plan"

  # M10: tf_redact_random_ids dropped
  sed 's/| tf_redact_random_ids//g' "$WF" > "$TMPD/m_redact.yml"
  run_wf_mutant "WF-M10: dropping tf_redact_random_ids rejected" "$TMPD/m_redact.yml" "tf_redact_random_ids"

  # M11: --preserve-env dropped
  sed 's/doppler run --preserve-env/doppler run/g' "$WF" > "$TMPD/m_pres.yml"
  run_wf_mutant "WF-M11: dropping --preserve-env rejected" "$TMPD/m_pres.yml" "preserve-env"

  # M12: confirm_manifest_sha256 check dropped
  sed 's/CONFIRM_MANIFEST_SHA256/CONFIRM_DROPPED/g' "$WF" > "$TMPD/m_conf.yml"
  run_wf_mutant "WF-M12: dropping confirm_manifest_sha256 check rejected" "$TMPD/m_conf.yml" "confirm_manifest_sha256"

  # M13: commenting out ci_key_rotation_bound rejected (proves comment stripping)
  sed 's/ci_key_rotation_bound/# ci_key_rotation_bound/' "$WF" > "$TMPD/m_c2_comment.yml"
  run_wf_mutant "WF-M13: commenting out ci_key_rotation_bound rejected" "$TMPD/m_c2_comment.yml" "ci_key_rotation_bound"

  # M14: deleting verify_approval step rejected
  python3 -I -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
d["jobs"]["actuate"]["steps"] = [s for s in d["jobs"]["actuate"]["steps"] if s.get("id") != "verify_approval"]
yaml.safe_dump(d, open(sys.argv[2], "w"), sort_keys=False)
' "$WF" "$TMPD/m_del_verify.yml"
  run_wf_mutant "WF-M14: deleting verify_approval step rejected" "$TMPD/m_del_verify.yml" "verify_approval"

  # M15: dropping Tier-B CRED_SOURCE check rejected
  sed 's/"$CRED_SOURCE" != "tier_b"/"$CRED_SOURCE" != "anything"/' "$WF" > "$TMPD/m_cred_src.yml"
  run_wf_mutant "WF-M15: weakening CRED_SOURCE != tier_b guard rejected" "$TMPD/m_cred_src.yml" "CRED_SOURCE"

  # M16: dropping live strict connector census from plan step rejected
  sed 's/web1_mgmt_verify_connector_census/true/' "$WF" > "$TMPD/m_no_census.yml"
  run_wf_mutant "WF-M16: dropping live strict connector census from plan rejected" "$TMPD/m_no_census.yml" "connector census"

  # M17: dropping post-apply live tunnel readback from apply step rejected
  sed 's/web1_mgmt_verify_tunnel_readback/true/' "$WF" > "$TMPD/m_no_post_rb.yml"
  run_wf_mutant "WF-M17: dropping post-apply live tunnel readback rejected" "$TMPD/m_no_post_rb.yml" "post-apply live tunnel readback"

  # M18: dropping shred -u from final_verdict rejected
  sed 's/find "${PLAN_DIR}" -type f -exec shred -u/find "${PLAN_DIR}" -type f -exec rm -f/' "$WF" > "$TMPD/m_no_shred.yml"
  run_wf_mutant "WF-M18: dropping shred -u cleanup from final_verdict rejected" "$TMPD/m_no_shred.yml" "shred -u"

  # M19: re-introducing workflow-level concurrency rejected
  python3 -I -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
d["concurrency"] = {"group": "terraform-apply-web-platform-host", "cancel-in-progress": False}
yaml.safe_dump(d, open(sys.argv[2], "w"), sort_keys=False)
' "$WF" "$TMPD/m_wf_conc.yml"
  run_wf_mutant "WF-M19: workflow-level concurrency blocking preview rejected" "$TMPD/m_wf_conc.yml" "workflow-level concurrency"

  # M20: dropping MGMT_FALLBACK gate call from plan step rejected
  sed 's/web1_mgmt_failover_gate_fallback/true/' "$WF" > "$TMPD/m_no_fb_gate.yml"
  run_wf_mutant "WF-M20: dropping MGMT_FALLBACK gate call rejected" "$TMPD/m_no_fb_gate.yml" "MGMT_FALLBACK saved-plan gate"

  # M21: dropping --expected-kind terraform_saved_plan_apply pin rejected
  sed 's/--expected-kind terraform_saved_plan_apply //g' "$WF" > "$TMPD/m_no_kind.yml"
  run_wf_mutant "WF-M21: dropping --expected-kind terraform_saved_plan_apply rejected" "$TMPD/m_no_kind.yml" "apply-kind pin"

  # M22: dropping _bearer_ok guard rejected
  sed 's/_bearer_ok/true/g' "$WF" > "$TMPD/m_no_bearer.yml"
  run_wf_mutant "WF-M22: dropping _bearer_ok stdin-bearer guard rejected" "$TMPD/m_no_bearer.yml" "_bearer_ok"

  # M23: dropping post-apply MGMT_FALLBACK apex readback rejected
  sed 's/web1_mgmt_verify_apex_fallback_readback/true/' "$WF" > "$TMPD/m_no_apex_rb.yml"
  run_wf_mutant "WF-M23: dropping post-apply apex fallback readback rejected" "$TMPD/m_no_apex_rb.yml" "post-apply live apex fallback readback"

  # M24: replacing literal -target with variable -target="$target" rejected
  sed 's/-target="cloudflare_record\.app"/-target="$target"/' "$WF" > "$TMPD/m_var_target.yml"
  run_wf_mutant "WF-M24: non-literal -target=\$target variable rejected" "$TMPD/m_var_target.yml" "literal -target="

  # Must-PASS non-canonical: adding a benign read-only diagnostic echo step in preview still passes
  python3 -I -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
d["jobs"]["preview"]["steps"].append({"name": "Benign diagnostic echo", "run": "echo preview-diagnostic-ok"})
yaml.safe_dump(d, open(sys.argv[2], "w"), sort_keys=False)
' "$WF" "$TMPD/m_benign.yml"
  brc=0
  bout=$(python3 -I "$TMPD/check_wf.py" "$TMPD/m_benign.yml" 2>&1) || brc=$?
  CASES=$((CASES + 1))
  if [[ "$brc" -eq 0 && "$bout" == "OK" ]]; then
    pass "WF-MP1 (must-PASS non-canonical): benign read-only step in preview passes"
  else
    fail "WF-MP1: benign step failed (rc=$brc out='$bout')"
  fi
fi

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL CASES=$CASES ==="
if (( FAIL > 0 )); then
  exit 1
fi
