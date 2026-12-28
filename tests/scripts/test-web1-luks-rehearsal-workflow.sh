#!/usr/bin/env bash
# tests/scripts/test-web1-luks-rehearsal-workflow.sh
#
# Structural, cmp-verified mutation, and real extracted-step suite for
# .github/workflows/web1-luks-rehearsal.yml (Ref #14081, Gate G1 Layer 2, AP-024).
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"
export LC_ALL=C

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
WF="$ROOT/.github/workflows/web1-luks-rehearsal.yml"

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

cat > "$T/check_wf.py" <<'PY'
import re
import sys
import yaml

wf_path = sys.argv[1]
raw = open(wf_path, encoding="utf-8").read()
doc = yaml.safe_load(raw)

errors = []
on_block = doc.get("on") if "on" in doc else doc.get(True)
if not isinstance(on_block, dict) or set(on_block.keys()) != {"workflow_dispatch"}:
    errors.append(f"workflow must trigger ONLY on workflow_dispatch; got {list(on_block.keys()) if isinstance(on_block, dict) else on_block}")

if "defaults" in doc or "concurrency" in doc:
    errors.append("workflow-level defaults/concurrency forbidden (each job owns its own concurrency)")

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

# AP-024 preview isolation: zero environment, zero secrets.*, zero prod apply
prev = jobs.get("preview") or {}
if "environment" in prev:
    errors.append("preview job must NOT declare environment")
prev_yaml = yaml.safe_dump(prev)
if "secrets." in prev_yaml:
    errors.append("preview job must NOT reference secrets.*")
if prev.get("permissions") != {"contents": "read"}:
    errors.append("preview permissions must be contents: read")

# Reviewer-gated jobs: environment, concurrency, timeout ceiling >= sum(step timeouts) + 10
for jname in ("rehearse", "teardown", "teardown_only"):
    job = jobs.get(jname) or {}
    if job.get("environment") != "web-platform-infra-apply":
        errors.append(f"{jname} must pin environment web-platform-infra-apply")
    if job.get("permissions") != {"contents": "read"}:
        errors.append(f"{jname} permissions must be contents: read")
    conc = job.get("concurrency") or {}
    if conc.get("group") != "web1-luks-rehearsal-state" or conc.get("cancel-in-progress") is not False:
        errors.append(f"{jname} must serialize on web1-luks-rehearsal-state with cancel-in-progress: false")
    steps = job.get("steps") or []
    step_sum = 0
    for idx, st in enumerate(steps):
        tm = st.get("timeout-minutes")
        if not isinstance(tm, int) or tm <= 0:
            errors.append(f"{jname} step[{idx}] missing positive integer timeout-minutes")
        else:
            step_sum += tm
    jtm = job.get("timeout-minutes")
    if not isinstance(jtm, int) or jtm < step_sum + 10:
        errors.append(f"{jname} timeout-minutes ({jtm}) must be >= sum(steps) + 10 ({step_sum + 10})")

# Teardown must run always() after rehearse
td = jobs.get("teardown") or {}
if td.get("needs") != "rehearse":
    errors.append("teardown must declare needs: rehearse")
if "always()" not in str(td.get("if", "")):
    errors.append("teardown if condition must include always()")

# Rehearse job security & guard invariants
reh_yaml = yaml.safe_dump(jobs.get("rehearse") or {})
for needle, desc in [
    ("refs/heads/main", "refs/heads/main guard"),
    ("REHEARSE-WEB1-LUKS", "REHEARSE-WEB1-LUKS confirm guard"),
    ("web1-luks-rehearsal-plan-shape.sh", "plan-shape guard invocation"),
    ("lockfile=readonly", "-lockfile=readonly init"),
    ("--preserve-env", "doppler run --preserve-env"),
    ("infra-credentials", "Tier-B infra-credentials action"),
    ("shred -u", "RUNNER_TEMP scratch shredding"),
]:
    if needle not in reh_yaml:
        errors.append(f"rehearse missing {desc} ({needle})")

# No SSH anywhere in workflow
if re.search(r'(?m)^\s*(ssh|scp)\s+', raw):
    errors.append("workflow contains forbidden SSH/SCP command")

# No raw doppler run without --preserve-env
for m in re.finditer(r'doppler\s+run\b([^\n]*)', raw):
    if "--preserve-env" not in m.group(1):
        errors.append(f"doppler run missing --preserve-env: {m.group(0)}")

if errors:
    for e in errors:
        print(f"ERROR: {e}", file=sys.stderr)
    sys.exit(1)
print("OK")
PY

# 1. Baseline control: real workflow must pass
cases=$((cases + 1))
if python3 "$T/check_wf.py" "$WF" >/dev/null 2>&1; then
  pass "real web1-luks-rehearsal.yml passes structural & AP-024 contract"
else
  fail "real web1-luks-rehearsal.yml failed structural check: $(python3 "$T/check_wf.py" "$WF" 2>&1)"
fi

# 2. cmp-verified mutation matrix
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
run_mutant "drop always() from teardown" 'txt = txt.replace("if: always() && inputs.mode == '\''rehearse'\''", "if: inputs.mode == '\''rehearse'\''", 1)'
run_mutant "drop --preserve-env from doppler run" 'txt = txt.replace("doppler run --preserve-env", "doppler run", 1)'
run_mutant "drop plan-shape guard invocation" 'txt = txt.replace("web1-luks-rehearsal-plan-shape.sh", "true-noop.sh")'
run_mutant "drop lockfile=readonly" 'txt = txt.replace("-lockfile=readonly", "")'
run_mutant "drop confirm guard" 'txt = txt.replace("REHEARSE-WEB1-LUKS", "ANY-TOKEN")'
run_mutant "shrink rehearse timeout below step sum" 'txt = txt.replace("timeout-minutes: 85", "timeout-minutes: 40", 1)'
run_mutant "grant contents: write at workflow level" 'txt = txt.replace("permissions:\n  contents: read", "permissions:\n  contents: write", 1)'

# 3. Real extracted step execution: extract rehearse `Validate dispatch contract` step and run it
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
  local label="$1" want_rc="$2"
  shift 2
  local gh_out="$T/gh_out_$$_${cases}"
  : > "$gh_out"
  local rc=0
  env "$@" GITHUB_OUTPUT="$gh_out" bash "$T/validate_step.sh" >/dev/null 2>&1 || rc=$?
  cases=$((cases + 1))
  if [[ "$rc" -eq "$want_rc" ]]; then
    pass "extracted validate step: $label"
  else
    fail "extracted validate step: $label (want rc=$want_rc got rc=$rc)"
  fi
}

run_validate_step "valid main attempt-1 cpx22 4h passes" 0 \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cpx22" MAX_HOURS="4" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/main" RUN_ATTEMPT="1"
run_validate_step "valid main attempt-1 cpx32 72h passes" 0 \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cpx32" MAX_HOURS="72" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/main" RUN_ATTEMPT="1"
run_validate_step "rejects non-main ref" 1 \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cpx22" MAX_HOURS="4" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/feat-branch" RUN_ATTEMPT="1"
run_validate_step "rejects run_attempt == 2" 1 \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cpx22" MAX_HOURS="4" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/main" RUN_ATTEMPT="2"
run_validate_step "rejects wrong confirm token" 1 \
  CONFIRM="WRONG" SERVER_TYPE="cpx22" MAX_HOURS="4" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/main" RUN_ATTEMPT="1"
run_validate_step "rejects max_hours == 73" 1 \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cpx22" MAX_HOURS="73" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/main" RUN_ATTEMPT="1"
run_validate_step "rejects disallowed server_type cx33" 1 \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cx33" MAX_HOURS="4" REASON="Ref #14081 rehearsal" GH_REF="refs/heads/main" RUN_ATTEMPT="1"
run_validate_step "rejects blank reason" 1 \
  CONFIRM="REHEARSE-WEB1-LUKS" SERVER_TYPE="cpx22" MAX_HOURS="4" REASON="   " GH_REF="refs/heads/main" RUN_ATTEMPT="1"

MIN_CASES=20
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
