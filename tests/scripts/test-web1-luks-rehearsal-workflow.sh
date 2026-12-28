#!/usr/bin/env bash
# tests/scripts/test-web1-luks-rehearsal-workflow.sh
#
# Structural, cmp-verified mutation, syntax-checked (bash -n + py_compile), and real
# extracted-step suite for .github/workflows/web1-luks-rehearsal.yml (Ref #14081, Gate G1 Layer 2).
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"
export LC_ALL=C

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
WF="$ROOT/.github/workflows/web1-luks-rehearsal.yml"
GATE_LIB="$ROOT/tests/scripts/lib/web1-luks-rehearsal-gate.sh"

# Canonical copy of plugins/soleur/test/test-helpers.sh's guard.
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

T="$(mktemp -d "${TMPDIR}/web1-luks-rehearsal-wf.XXXXXX")"
trap 'rm -rf "$T"' EXIT
assert_fixture_dir "$T"

# shellcheck source=tests/scripts/lib/web1-luks-rehearsal-gate.sh
source "$GATE_LIB"

cat > "$T/check_wf.py" <<'PY'
import re
import subprocess
import sys
import tempfile
import textwrap
import yaml

wf_path = sys.argv[1]
raw = open(wf_path, encoding="utf-8").read()
doc = yaml.safe_load(raw)

errors = []
on_block = doc.get("on") if "on" in doc else doc.get(True)
if not isinstance(on_block, dict) or set(on_block.keys()) != {"workflow_dispatch"}:
    errors.append(f"workflow must trigger ONLY on workflow_dispatch; got {list(on_block.keys()) if isinstance(on_block, dict) else on_block}")

if "defaults" in doc:
    errors.append("workflow-level defaults forbidden")

wf_conc = doc.get("concurrency") or {}
if "web1-luks-rehearsal-state" not in str(wf_conc.get("group", "")) or wf_conc.get("cancel-in-progress") is not False:
    errors.append("workflow-level concurrency must serialize on web1-luks-rehearsal-state with cancel-in-progress: false")

if doc.get("permissions") != {"contents": "read"}:
    errors.append(f"workflow permissions must be contents: read only; got {doc.get('permissions')}")

inputs = ((on_block or {}).get("workflow_dispatch") or {}).get("inputs") or {}
if len(inputs) > 10:
    errors.append(f"workflow_dispatch inputs exceed 10 ({len(inputs)})")
mode_in = inputs.get("mode") or {}
if mode_in.get("default") != "preview" or set(mode_in.get("options") or []) != {"preview", "rehearse", "teardown_only"}:
    errors.append("mode input must default to preview with options preview|rehearse|teardown_only")

jobs = doc.get("jobs") or {}
if set(jobs.keys()) != {"preview", "rehearse", "teardown", "teardown_only"}:
    errors.append(f"unexpected job set: {sorted(jobs.keys())}")

def strip_shell_comments(text):
    return "\n".join(line for line in text.splitlines() if not re.match(r"^\s*#", line))

# AP-024 preview isolation: zero environment, zero secrets.*, zero prod apply
prev = jobs.get("preview") or {}
if "environment" in prev:
    errors.append("preview job must NOT declare environment")
prev_yaml = yaml.safe_dump(prev)
if re.search(r"\bsecrets(?:\.|\[)", prev_yaml):
    errors.append("preview job must NOT reference secrets")
if prev.get("permissions") != {"contents": "read"}:
    errors.append("preview permissions must be contents: read")

# Environment split: rehearse & teardown_only on reviewer-gated web-platform-infra-apply;
# teardown on unattended main-only infra-privileged so automatic cleanup never stalls.
expected_env = {
    "rehearse": "web-platform-infra-apply",
    "teardown": "infra-privileged",
    "teardown_only": "web-platform-infra-apply",
}
for jname, exp_env in expected_env.items():
    job = jobs.get(jname) or {}
    if job.get("environment") != exp_env:
        errors.append(f"{jname} must pin environment {exp_env} (got {job.get('environment')})")
    if job.get("permissions") != {"contents": "read"}:
        errors.append(f"{jname} permissions must be contents: read")
    jif = str(job.get("if", ""))
    for tok in ("refs/heads/main", "REHEARSE-WEB1-LUKS"):
        if tok not in jif:
            errors.append(f"{jname} job-level if missing {tok}")
    steps = job.get("steps") or []
    step_sum = 0
    has_loader = False
    for idx, st in enumerate(steps):
        tm = st.get("timeout-minutes")
        if not isinstance(tm, int) or tm <= 0:
            errors.append(f"{jname} step[{idx}] missing positive integer timeout-minutes")
        else:
            step_sum += tm
        if st.get("uses") == "./.github/actions/infra-credentials":
            has_loader = True
            if (st.get("with") or {}).get("doppler-token-tf") is not None:
                errors.append(f"{jname} must NOT opt into unnecessary doppler-token-tf")
        run_body = st.get("run")
        if isinstance(run_body, str):
            code = strip_shell_comments(run_body)
            # Every doppler command must bind DOPPLER_TOKEN in step env
            if re.search(r"\bdoppler\s+(run|secrets)\b", code):
                senv = st.get("env") or {}
                if "DOPPLER_TOKEN" not in senv:
                    errors.append(f"{jname} step[{idx}] invokes doppler without DOPPLER_TOKEN in env")
            # Every doppler run must pass --preserve-env
            for m in re.finditer(r"\bdoppler\s+run\b([^\n]*)", code):
                if "--preserve-env" not in m.group(1):
                    errors.append(f"{jname} step[{idx}] doppler run missing --preserve-env")
            # No bare terraform destroy (plan -destroy is allowed and checked by plan-shape.sh)
            if re.search(r"\bterraform\b(?:\s+-chdir=\S+)?\s+destroy\b", code):
                errors.append(f"{jname} step[{idx}] uses bare terraform destroy instead of guarded plan -destroy")
            # Syntax check every bash run block
            res = subprocess.run(["bash", "-n"], input=run_body, text=True, capture_output=True)
            if res.returncode != 0:
                errors.append(f"{jname} step[{idx}] bash -n failed: {res.stderr.strip()}")
            # Compile-check every inline python3 heredoc (single-quoted, double-quoted, or unquoted; no dedent so bad indentation fails)
            for pm in re.finditer(r"python3[^\n]*<<-?\s*['\"]?PY['\"]?\n(.*?)\n([ \t]*)PY\b", run_body, re.S):
                if pm.group(2):
                    errors.append(f"{jname} step[{idx}] python heredoc closing PY is indented")
                py_src = pm.group(1)
                with tempfile.NamedTemporaryFile("w", suffix=".py", delete=True) as tf:
                    tf.write(py_src)
                    tf.flush()
                    py_res = subprocess.run(["python3", "-m", "py_compile", tf.name], capture_output=True, text=True)
                    if py_res.returncode != 0:
                        errors.append(f"{jname} step[{idx}] python py_compile failed: {py_res.stderr.strip()}")
    if not has_loader:
        errors.append(f"{jname} missing ./.github/actions/infra-credentials loader step")
    jtm = job.get("timeout-minutes")
    if not isinstance(jtm, int) or jtm < step_sum + 10:
        errors.append(f"{jname} timeout-minutes ({jtm}) must be >= sum(steps) + 10 ({step_sum + 10})")

# Teardown must run always() after rehearse and finalize+grade evidence
td = jobs.get("teardown") or {}
if td.get("needs") != "rehearse":
    errors.append("teardown must declare needs: rehearse")
if "always()" not in str(td.get("if", "")) or "needs.rehearse.outputs.validated == 'true'" not in str(td.get("if", "")):
    errors.append("teardown if condition must include always() and needs.rehearse.outputs.validated == 'true'")

# Every terraform apply in rehearse/teardown/teardown_only must be preceded in the same step by plan-shape.sh
phase_checks = {
    ("rehearse", "seed"): False,
    ("rehearse", "detach"): False,
    ("rehearse", "adopt"): False,
    ("teardown", "destroy"): False,
    ("teardown_only", "destroy"): False,
}
for jname in ("rehearse", "teardown", "teardown_only"):
    for st in (jobs.get(jname) or {}).get("steps") or []:
        code = strip_shell_comments(st.get("run") or "")
        if "terraform " in code and " apply " in code:
            for phase in ("seed", "detach", "adopt", "destroy"):
                ps_m = re.search(rf'web1-luks-rehearsal-plan-shape\.sh"? "\$\{{PLAN_JSON\}}" {phase}\b', code)
                ap_idx = code.find(' apply -input=false "${PLAN_BIN}"')
                if ps_m is not None and ap_idx != -1 and ps_m.start() < ap_idx:
                    if (jname, phase) in phase_checks:
                        phase_checks[(jname, phase)] = True
for key, ok in phase_checks.items():
    if not ok:
        errors.append(f"missing plan-shape.sh before terraform apply for {key}")

# Check lockfile=readonly, per_page=50 pagination, and shred -u
raw_code = strip_shell_comments(raw)
for needle, desc in [
    ("-lockfile=readonly", "lockfile=readonly init"),
    ("per_page=50", "paginated Hetzner teardown readback"),
    ("web1_luks_rehearsal_grade_evidence", "teardown self-grade of finalized evidence"),
    ("shred -u", "RUNNER_TEMP scratch shredding"),
]:
    if needle not in raw_code:
        errors.append(f"workflow missing {desc} ({needle})")

# No SSH/SCP command anywhere in non-comment workflow code
if re.search(r"(?<![A-Za-z0-9_/-])(ssh|scp)\s+", raw_code):
    errors.append("workflow contains forbidden SSH/SCP command")

if errors:
    for e in errors:
        print(f"ERROR: {e}", file=sys.stderr)
    sys.exit(1)
print("OK")
PY

# 1. Baseline control: real workflow must pass
cases=$((cases + 1))
if python3 "$T/check_wf.py" "$WF" >/dev/null 2>&1; then
  pass "real web1-luks-rehearsal.yml passes structural, AP-024, bash -n, and py_compile checks"
else
  fail "real web1-luks-rehearsal.yml failed structural check: $(python3 "$T/check_wf.py" "$WF" 2>&1)"
fi

# 2. cmp-verified mutation matrix (including per-phase single-occurrence mutants)
run_mutant() {
  local label="$1" py_mut="$2"
  local mut
  mut="$T/mut-$(printf '%s' "$label" | tr -cs 'A-Za-z0-9' '_').yml"
  cp "$WF" "$mut"
  python3 - "$mut" "$py_mut" <<'PY'
import sys
path, expr = sys.argv[1], sys.argv[2]
txt = open(path, encoding="utf-8").read()
ns = {"txt": txt}
exec(expr, ns)
open(path, "w", encoding="utf-8").write(ns["txt"])
PY
  cases=$((cases + 1))
  if cmp -s "$WF" "$mut"; then
    fail "mutant '$label' did not change workflow bytes (vacuous)"
    return
  fi
  if python3 "$T/check_wf.py" "$mut" >/dev/null 2>&1; then
    fail "mutant '$label' was NOT rejected"
  else
    pass "mutant killed: $label"
  fi
}

run_mutant "inject push trigger" 'txt = txt.replace("workflow_dispatch:\n", "push:\n    branches: [main]\n  workflow_dispatch:\n", 1)'
run_mutant "add environment to preview" 'txt = txt.replace("  preview:\n    if: inputs.mode == '\''preview'\''\n", "  preview:\n    if: inputs.mode == '\''preview'\''\n    environment: web-platform-infra-apply\n", 1)'
# shellcheck disable=SC2016
run_mutant "leak secrets into preview" 'txt = txt.replace("REASON: ${{ inputs.reason }}", "REASON: ${{ secrets.DOPPLER_TOKEN }}", 1)'
run_mutant "change default mode to rehearse" 'txt = txt.replace("default: preview", "default: rehearse", 1)'
run_mutant "move teardown back to reviewer-gated environment" 'txt = txt.replace("\n    environment: infra-privileged\n", "\n    environment: web-platform-infra-apply\n", 1)'
run_mutant "drop always() from teardown" 'txt = txt.replace("if: always() && inputs.mode == '\''rehearse'\''", "if: inputs.mode == '\''rehearse'\''", 1)'
run_mutant "drop --preserve-env from doppler run" 'txt = txt.replace("doppler run --preserve-env", "doppler run", 1)'
# shellcheck disable=SC2016
run_mutant "drop DOPPLER_TOKEN env from seed_poll" 'txt = txt.replace("          DOPPLER_TOKEN: ${{ secrets.DOPPLER_TOKEN }}\n          RUN_ID: ${{ github.run_id }}\n", "          RUN_ID: ${{ github.run_id }}\n", 1)'
# shellcheck disable=SC2016
run_mutant "drop plan-shape guard from seed only" 'txt = txt.replace("bash scripts/web1-luks-rehearsal-plan-shape.sh \"${PLAN_JSON}\" seed", "true", 1)'
# shellcheck disable=SC2016
run_mutant "drop plan-shape guard from adopt only" 'txt = txt.replace("bash scripts/web1-luks-rehearsal-plan-shape.sh \"${PLAN_JSON}\" adopt", "true", 1)'
# shellcheck disable=SC2016
run_mutant "drop plan-shape guard from teardown destroy" 'txt = txt.replace("bash \"${GITHUB_WORKSPACE}/scripts/web1-luks-rehearsal-plan-shape.sh\" \"${PLAN_JSON}\" destroy", "true", 1)'
run_mutant "drop pagination per_page=50" 'txt = txt.replace("per_page=50", "per_page=25")'
run_mutant "drop lockfile=readonly" 'txt = txt.replace("-lockfile=readonly", "")'
run_mutant "shrink rehearse timeout below step sum" 'txt = txt.replace("timeout-minutes: 85", "timeout-minutes: 40", 1)'
run_mutant "grant contents: write at workflow level" 'txt = txt.replace("permissions:\n  contents: read", "permissions:\n  contents: write", 1)'

# 3. Real extracted step execution: validate step + GITHUB_OUTPUT assertions
python3 - "$WF" "$T/validate_step.sh" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
for st in doc["jobs"]["rehearse"]["steps"]:
    if st.get("id") == "validate":
        open(sys.argv[2], "w", encoding="utf-8").write(st["run"])
        sys.exit(0)
raise SystemExit("validate step not found")
PY

run_validate_step() {
  local label="$1" want_rc="$2" want_out="${3:-}"
  shift 3
  local gh_out="$T/gh_out_$$_${cases}"
  : > "$gh_out"
  local rc=0
  env "$@" GITHUB_OUTPUT="$gh_out" bash "$T/validate_step.sh" >/dev/null 2>&1 || rc=$?
  cases=$((cases + 1))
  if [[ "$rc" -ne "$want_rc" ]]; then
    fail "extracted validate step: $label (want rc=$want_rc got rc=$rc)"
  elif [[ -n "$want_out" ]] && ! grep -qF "$want_out" "$gh_out"; then
    fail "extracted validate step: $label (missing '$want_out' in GITHUB_OUTPUT)"
  else
    pass "extracted validate step: $label"
  fi
}

run_validate_step "valid main attempt-1 cpx22 4h emits validated=true" 0 "validated=true" \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cpx22" MAX_HOURS="4" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/main" RUN_ATTEMPT="1"
run_validate_step "valid main attempt-1 cpx32 72h emits worst_case_vat_incl_eur=4.38" 0 "worst_case_vat_incl_eur=4.38" \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cpx32" MAX_HOURS="72" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/main" RUN_ATTEMPT="1"
run_validate_step "rejects non-main ref" 1 "" \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cpx22" MAX_HOURS="4" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/feat-branch" RUN_ATTEMPT="1"
run_validate_step "rejects run_attempt == 2" 1 "" \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cpx22" MAX_HOURS="4" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/main" RUN_ATTEMPT="2"
run_validate_step "rejects wrong confirm token" 1 "" \
  CONFIRM="WRONG" SERVER_TYPE="cpx22" MAX_HOURS="4" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/main" RUN_ATTEMPT="1"
run_validate_step "rejects max_hours == 0" 1 "" \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cpx22" MAX_HOURS="0" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/main" RUN_ATTEMPT="1"
run_validate_step "rejects max_hours == 73" 1 "" \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cpx22" MAX_HOURS="73" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/main" RUN_ATTEMPT="1"
run_validate_step "rejects non-numeric max_hours" 1 "" \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cpx22" MAX_HOURS="4abc" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/main" RUN_ATTEMPT="1"
run_validate_step "rejects disallowed server_type cx33" 1 "" \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cx33" MAX_HOURS="4" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/main" RUN_ATTEMPT="1"
run_validate_step "rejects blank reason" 1 "" \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cpx22" MAX_HOURS="4" REASON="   " GH_REF="refs/heads/main" RUN_ATTEMPT="1"

# 4. End-to-end extracted finalize_evidence round-trip through web1_luks_rehearsal_grade_evidence
mkdir -p "$T/evidence-in"
cat > "$T/evidence-in/web1-luks-rehearsal-phase-ab.json" <<'JSON'
{
  "schema": "soleur.web1_luks_rehearsal_evidence.v1",
  "nonreusable_for_ac2_exact_tuple": true,
  "server_type": "cpx22",
  "max_hours": 4,
  "worst_case_vat_incl_eur": 0.14,
  "seed": {"status": "ok", "attach_seconds": 15, "automount_observed": false},
  "detach": {"volume_unassigned_verified": true},
  "adopt": {
    "status": "ok", "profile": "primary", "mapper": "/dev/mapper/workspaces",
    "attach_seconds": 10, "automount_observed": false, "blkid_type": "crypto_LUKS",
    "luks_uuid_match": true, "header_sha256_match": true, "sentinel_sha256_match": true
  },
  "teardown": {"destroy_ok": false, "surviving_rehearsal_resources": -1}
}
JSON

python3 - "$WF" "$T/finalize_step.sh" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
for st in doc["jobs"]["teardown"]["steps"]:
    if st.get("id") == "finalize_evidence":
        open(sys.argv[2], "w", encoding="utf-8").write(st["run"])
        sys.exit(0)
raise SystemExit("finalize_evidence step not found")
PY

cases=$((cases + 1))
_fin_out="$T/fin_gh_out"
: > "$_fin_out"
if (cd "$ROOT" && RUNNER_TEMP="$T" GITHUB_OUTPUT="$_fin_out" bash "$T/finalize_step.sh" >/dev/null 2>&1) \
   && web1_luks_rehearsal_grade_evidence "$T/web1-luks-rehearsal-evidence.json" >/dev/null 2>&1; then
  pass "extracted finalize_evidence patches teardown fields and passes web1_luks_rehearsal_grade_evidence"
else
  fail "extracted finalize_evidence round-trip failed"
fi

MIN_CASES=27
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] case count %d below MIN_CASES %d\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf '[FATAL] accounting mismatch: passes(%d) + fails(%d) != cases(%d)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'test-web1-luks-rehearsal-workflow: FAIL (%d/%d failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf 'test-web1-luks-rehearsal-workflow: PASS (%d/%d)\n' "$passes" "$cases"
