#!/usr/bin/env bash
# Wiring suite for the git-data birth disclosure after its move to a reusable workflow (#8385 slice 2, ADR-231).
#
# The disclosure only protects the birth if four things hold. Nothing else in the repo pins any of them,
# and none of them can go wrong in the step body itself (which is copied byte for byte):
#   W1 the caller in apply-web-platform-infra.yml is exactly {name, if, permissions, uses}, with the
#      git-data-host-create `if:`, `contents: read`, and `uses:` pointing at the reusable file;
#   W2 git_data_host_create `needs:` the caller, so a failed or hung disclosure holds the birth;
#   W3 the reusable file is `on: workflow_call` only, read-only, and declares no concurrency (the job runs
#      inside the caller's run and its group; a second group here could deadlock it);
#   W4 its single job keeps the pins its rationale comment gives: `runs-on: ubuntu-24.04`,
#      `timeout-minutes: 5`, `contents: read`, no environment, no if, no continue-on-error, one step.
#
# Read from the PARSED YAML (python3 -I + yaml.safe_load, the way GitHub reads it), so prose cannot satisfy a
# check. Every mutant row below must turn a NAMED check red; the real files must turn none red. A mutant
# that does not land (the replacement matched nothing) is an error, not a pass.
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 -I - "$ROOT/.github/workflows/apply-web-platform-infra.yml" \
  "$ROOT/.github/workflows/git-data-birth-disclosure.yml" <<'PY'
import contextlib
import io
import sys

import yaml

apply_path, callee_path = sys.argv[1], sys.argv[2]
with open(apply_path, encoding="utf-8") as f:
    APPLY = f.read()
with open(callee_path, encoding="utf-8") as f:
    CALLEE = f.read()

JOB = "git_data_birth_disclosure"
USES = "./.github/workflows/git-data-birth-disclosure.yml"
IF = "github.event_name == 'workflow_dispatch' && inputs.apply_target == 'git-data-host-create'"
READ = {"contents": "read"}


def checks(apply_text, callee_text):
    """Return {check_id: ok} for every check. Never raises on a malformed document."""
    out = {}
    try:
        a = yaml.safe_load(apply_text) or {}
        c = yaml.safe_load(callee_text) or {}
    except yaml.YAMLError:
        return {"parse": False}
    jobs = a.get("jobs") or {}
    caller = jobs.get(JOB) or {}
    out["W1.keys"] = sorted(caller) == ["if", "name", "permissions", "uses"]
    out["W1.uses"] = caller.get("uses") == USES
    out["W1.if"] = caller.get("if") == IF
    out["W1.permissions"] = caller.get("permissions") == READ
    needs = (jobs.get("git_data_host_create") or {}).get("needs")
    needs = [needs] if isinstance(needs, str) else (needs or [])
    out["W2.needs"] = JOB in needs
    on = c.get("on", c.get(True))  # PyYAML 1.1 reads a bare `on:` key as boolean True
    out["W3.on"] = on == {"workflow_call": None}
    out["W3.permissions"] = c.get("permissions") == READ
    cjobs = c.get("jobs") or {}
    out["W3.no-concurrency"] = "concurrency" not in c and all(
        "concurrency" not in (j or {}) for j in cjobs.values())
    out["W4.one-job"] = list(cjobs) == [JOB]
    j = cjobs.get(JOB) or {}
    out["W4.runs-on"] = j.get("runs-on") == "ubuntu-24.04"
    out["W4.timeout"] = j.get("timeout-minutes") == 5
    out["W4.permissions"] = j.get("permissions") == READ
    out["W4.ungated"] = not ({"environment", "if", "continue-on-error"} & set(j))
    steps = j.get("steps") or []
    out["W4.one-step"] = len(steps) == 1 and not (
        {"if", "continue-on-error"} & set(steps[0] or {}))
    return out


EXPECTED_CHECKS = 14
passes = fails = 0


def ok(msg):
    global passes
    passes += 1
    print(f"  ok   {msg}")


def bad(msg):
    global fails
    fails += 1
    print(f"  FAIL {msg}")


# Positive control on the verdict helpers: each must move ONLY its own counter. A bad() that no longer
# counts (or counts as a pass) would let every red row below exit 0. Reported directly, not via the helpers,
# and with their output swallowed so a green run prints no FAIL line.
with contextlib.redirect_stdout(io.StringIO()):
    ok("control")
    bad("control")
if (passes, fails) != (1, 1):
    print(f"[FATAL] verdict helpers miscount: passes={passes} fails={fails}, expected 1 and 1")
    sys.exit(1)
passes = fails = 0

real = checks(APPLY, CALLEE)
if len(real) != EXPECTED_CHECKS:
    print(f"[FATAL] checks() returned {len(real)} checks, expected {EXPECTED_CHECKS}")
    sys.exit(1)
for cid, good in real.items():
    (ok if good else bad)(f"{cid} holds on the shipped files")

# Each mutant: (which file, old, new, the check that must go red). `old` must occur exactly once.
MUTANTS = [
    ("callee", "    timeout-minutes: 5\n", "", "W4.timeout"),
    ("callee", "    runs-on: ubuntu-24.04\n", "    runs-on: ubuntu-latest\n", "W4.runs-on"),
    ("callee", "permissions:\n  contents: read\n\njobs:\n",
     "permissions:\n  contents: read\n\nconcurrency:\n  group: x\n\njobs:\n", "W3.no-concurrency"),
    ("callee", "    runs-on: ubuntu-24.04\n", "    runs-on: ubuntu-24.04\n    environment: x\n", "W4.ungated"),
    ("apply", "    needs: [git_data_birth_disclosure]\n", "    needs: []\n", "W2.needs"),
    ("apply", f"    uses: {USES}\n", "    uses: ./.github/workflows/other.yml\n", "W1.uses"),
    ("apply", f"    if: {IF}\n    permissions:\n      contents: read\n    uses:",
     f"    if: {IF}\n    permissions:\n      contents: write\n    uses:", "W1.permissions"),
]
for which, old, new, want in MUTANTS:
    text = CALLEE if which == "callee" else APPLY
    n = text.count(old)
    if n != 1:
        bad(f"mutant {want}: anchor occurs {n} times in the {which} file (must be 1), so it did not land")
        continue
    a, c = (APPLY, text.replace(old, new)) if which == "callee" else (text.replace(old, new), CALLEE)
    got = checks(a, c)
    if got.get(want) is False:
        ok(f"mutant {want}: the named check goes red")
    else:
        bad(f"mutant {want}: the named check stayed green")

total = passes + fails
want_total = EXPECTED_CHECKS + len(MUTANTS)
print(f"RESULT: {passes} passed, {fails} failed")
if total != want_total:
    print(f"[FATAL] {total} verdicts recorded, expected {want_total}")
    sys.exit(1)
sys.exit(1 if fails else 0)
PY
