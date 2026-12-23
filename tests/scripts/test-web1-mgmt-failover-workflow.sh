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
    /|//|/.) printf 'FATAL: fixture dir %s resolves to the filesystem root; refusing\n' "$1" >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

PASS=0
FAIL=0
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
  MIN_CASES=14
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

# 3. Concurrency shares R2 state serializer
conc = data.get("concurrency")
if not isinstance(conc, dict) or conc.get("group") != "terraform-apply-web-platform-host" or conc.get("cancel-in-progress") is not False:
    sys.exit(f"concurrency must pin terraform-apply-web-platform-host cancel-in-progress=false, got {conc!r}")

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
prev_yaml = yaml.safe_dump(preview)
if "secrets." in prev_yaml or "infra-credentials" in prev_yaml or "terraform apply" in prev_yaml:
    sys.exit("AP-024 violation: preview job must hold zero secrets, infra-credentials, or terraform apply")
prev_runs = "\n".join(str(s.get("run", "")) for s in preview.get("steps", []))
if "command-manifest.py" not in prev_runs:
    sys.exit("preview job must invoke scripts/lib/command-manifest.py")

actuate = jobs["actuate"]
if actuate.get("environment") != "web-platform-infra-apply":
    sys.exit(f"actuate must use environment: web-platform-infra-apply, got {actuate.get('environment')!r}")
if actuate.get("needs") not in ("preview", ["preview"]):
    sys.exit("actuate must declare needs: preview")
act_if = str(actuate.get("if", ""))
if "needs.preview.outputs.verdict == 'PASS'" not in act_if or "inputs.mode == 'actuate'" not in act_if:
    sys.exit(f"actuate if: must require inputs.mode == 'actuate' and needs.preview.outputs.verdict == 'PASS', got {act_if!r}")

steps = actuate.get("steps", [])
all_act_runs = "\n".join(str(s.get("run", "")) for s in steps)

# Verify refs/heads/main, run_attempt == 1, confirm_manifest_sha256, and independent command-manifest.py grade
for needle, label in (
    ("refs/heads/main", "refs/heads/main check"),
    ("run_attempt", "run_attempt == 1 check"),
    ("CONFIRM_MANIFEST_SHA256", "verbatim confirm_manifest_sha256 check"),
    ("PREVIEW_MANIFEST_SHA256", "preview manifest_sha256 binding"),
    ("command-manifest.py", "independent command-manifest.py recomputation"),
    ("ci_key_rotation_gate", "ci_key_rotation_gate call"),
    ("tf_redact_random_ids", "tf_redact_random_ids redactor"),
    ("doppler run --preserve-env", "doppler run --preserve-env (ADR-241 D6)"),
    ("umask 077", "umask 077 plan protection"),
    ("--commit-sha", "runtime commit_sha pin"),
    ("--workflow-sha256", "runtime workflow_sha256 pin"),
    ("ssh_key_path=", "ephemeral ssh_key_path terraform var"),
    ("tunnel_config_read", "live tunnel readback for MGMT_SSH #14397 convergence"),
    ("ALREADY_CONVERGED", "ALREADY_CONVERGED handling for MGMT_SSH"),
):
    if needle not in all_act_runs:
        sys.exit(f"actuate missing required {label} ({needle})")

# Both plan and apply steps must bind DOPPLER_TOKEN in env:
for sid in ("plan", "apply"):
    st = next((s for s in steps if s.get("id") == sid), None)
    if st is None or "DOPPLER_TOKEN" not in (st.get("env") or {}):
        sys.exit(f"actuate step {sid!r} must bind DOPPLER_TOKEN in env:")

# Exactly ONE terraform apply step and exact two-line pre-apply pin (F8 + C2)
apply_steps = [s for s in steps if re.search(r"\bterraform\s+apply\b", str(s.get("run", "")))]
if len(apply_steps) != 1:
    sys.exit(f"actuate must have exactly 1 terraform apply step (#13854), got {len(apply_steps)}")

apply_lines = [ln.strip() for ln in str(apply_steps[0].get("run", "")).splitlines() if ln.strip() and not ln.strip().startswith("#")]
apply_idx = next(i for i, ln in enumerate(apply_lines) if re.search(r"\bterraform\s+apply\b", ln))
# Find line index immediately before the `if ! doppler run ...` or `terraform apply` command
cmd_idx = apply_idx
if cmd_idx > 0 and apply_lines[cmd_idx - 1].endswith("\\"):
    cmd_idx -= 1
if cmd_idx < 2:
    sys.exit("pre-apply guard lines missing before terraform apply")
if "ci_key_rotation_bound" not in apply_lines[cmd_idx - 1]:
    sys.exit(f"line immediately before terraform apply must call ci_key_rotation_bound, got: {apply_lines[cmd_idx - 1]!r}")
if "connector-guard-plan" not in apply_lines[cmd_idx - 2]:
    sys.exit(f"line before ci_key_rotation_bound must call connector-guard-plan, got: {apply_lines[cmd_idx - 2]!r}")
if "--graded-plan-sha256" not in str(apply_steps[0].get("run", "")) or "--applied-plan-sha256" not in str(apply_steps[0].get("run", "")):
    sys.exit("apply step must verify SHA256(graded plan) == SHA256(applied plan)")

# No secrets: inherit, no upload-artifact
if "secrets: inherit" in raw or "upload-artifact" in raw:
    sys.exit("workflow must never use secrets: inherit or upload-artifact")

print("OK")
PY

echo "=== 1. Live workflow structural contract ==="
rc=0
out=$(python3 -I "$TMPD/check_wf.py" "$WF" 2>&1) || rc=$?
if [[ "$rc" -eq 0 && "$out" == "OK" ]]; then
  pass "WF-1a: web1-mgmt-failover.yml passes all AP-024, trigger, concurrency, and pre-apply invariants"
else
  fail "WF-1a: live workflow failed check (rc=$rc out='$out')"
fi

run_wf_mutant() {
  local label="$1" mut_file="$2" want_err="$3"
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
  run_wf_mutant "WF-M12: dropping confirm_manifest_sha256 check rejected" "$TMPD/m_conf.yml" "CONFIRM_MANIFEST_SHA256"

  # Must-PASS non-canonical: adding a benign read-only diagnostic echo step in preview still passes
  python3 -I -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
d["jobs"]["preview"]["steps"].append({"name": "Benign diagnostic echo", "run": "echo preview-diagnostic-ok"})
yaml.safe_dump(d, open(sys.argv[2], "w"), sort_keys=False)
' "$WF" "$TMPD/m_benign.yml"
  brc=0
  bout=$(python3 -I "$TMPD/check_wf.py" "$TMPD/m_benign.yml" 2>&1) || brc=$?
  if [[ "$brc" -eq 0 && "$bout" == "OK" ]]; then
    pass "WF-MP1 (must-PASS non-canonical): benign read-only step in preview passes"
  else
    fail "WF-MP1: benign step failed (rc=$brc out='$bout')"
  fi
fi

echo ""
echo "=== Results: PASS=$PASS FAIL=$FAIL ==="
if (( FAIL > 0 )); then
  exit 1
fi
