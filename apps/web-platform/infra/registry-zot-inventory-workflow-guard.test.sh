#!/usr/bin/env bash
# Guard tests for the read-only zot disk-inventory lever (#7278).
#
# THREE SUBJECTS, one suite, because they share one failure mode — a gate that LOOKS present
# and does nothing:
#   1. .github/workflows/registry-zot-inventory.yml          — the #6425 self-trigger guard
#   2. the lever's AUTOMATIC producer (#7377) — scheduled-zot-restart-loop.yml dispatches it on a
#      new non-OOM tracker, and NO workflow waits on a label route to it (the label route it
#      replaced could never fire: a label applied with GITHUB_TOKEN starts no workflow run)
#   3. .github/actions/cf-tunnel-registry-bridge/action.yml  — the fail-closed skip-docker-login gate
# plus the CI wiring in .github/workflows/infra-validation.yml that makes this file run at all.
#
# EVERYTHING IS ASSERTED AGAINST THE PARSED YAML, never a grep. A grep passes on a commented-out
# step, on a guard moved onto a different job, and on a comment that merely mentions the idiom.
# The CI-wiring assertions in particular are the reason this rule is not negotiable here: a grep
# for the registration of THIS FILE would pass on a `# - run: bash ...registry-zot-inventory-
# workflow-guard.test.sh` line, i.e. the suite would certify its own de-registration.
#
# WHY THE COMPARISONS HAPPEN INSIDE PYTHON. The job `if:` string contains both spaces and single
# quotes. Round-tripping it through a shell variable into `eval` mangles the quoting and silently
# false-FAILS a correct workflow. Python emits bare `yes`/`no` tokens instead.
#
# WHY BOTH `on:` SPELLINGS ARE PROBED. `on` is YAML 1.1 truthy: pyyaml keys it as the BOOLEAN
# True, not the string "on". Probing only `"on"` reads as "this workflow has no triggers" and
# every trigger assertion PASSES VACUOUSLY. Arm 5.1b below exercises both spellings against
# synthetic fixtures so neither branch of `wf.get("on", wf.get(True))` can rot into dead code.
#
# NON-VACUITY. Arm 5.1c copies the workflow to a scratch dir, DELETES the job-level `if:`, and
# requires the guard probe to flip to `no`. Without it, "the guard is present" is a human claim
# about a test nobody has seen fail.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

WF="$REPO_ROOT/.github/workflows/registry-zot-inventory.yml"
DISPATCH_WF="$REPO_ROOT/.github/workflows/registry-zot-inventory-dispatch.yml"   # deleted by #7377
ALARM_WF="$REPO_ROOT/.github/workflows/scheduled-zot-restart-loop.yml"
WORKFLOWS_DIR="$REPO_ROOT/.github/workflows"
BRIDGE="$REPO_ROOT/.github/actions/cf-tunnel-registry-bridge/action.yml"
INFRA_WF="$REPO_ROOT/.github/workflows/infra-validation.yml"

# A skip is not a pass. TMPDIR is pinned so a runner with a tiny /tmp cannot turn the mutation
# arm into a silent no-op.
export TMPDIR="${TMPDIR:-/var/tmp}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0
assert() {
  local desc="$1" cond="$2"
  if eval "$cond"; then echo "  PASS: $desc"; PASS=$((PASS + 1));
  else echo "  FAIL: $desc"; echo "    cond: $cond"; FAIL=$((FAIL + 1)); fi
}

echo "=== registry-zot-inventory guard tests (#7278) ==="

assert "inventory workflow exists" "[[ -f '$WF' ]]"
assert "the label-dispatch workflow is GONE (#7377: it had no producer and could not have one)" "[[ ! -e '$DISPATCH_WF' ]]"
assert "restart-loop alarm workflow exists" "[[ -f '$ALARM_WF' ]]"
assert "cf-tunnel-registry-bridge composite exists" "[[ -f '$BRIDGE' ]]"
assert "infra-validation workflow exists" "[[ -f '$INFRA_WF' ]]"

for f in "$WF" "$ALARM_WF" "$BRIDGE" "$INFRA_WF"; do
  assert "YAML parses (pyyaml): ${f#"$REPO_ROOT/"}" \
    "python3 -c 'import yaml; yaml.safe_load(open(\"$f\"))'"
done

# ---------------------------------------------------------------------------
# The trigger/guard probe. Takes a workflow path + a check name, prints yes/no.
# Parameterised by PATH on purpose: the mutation arm re-runs it against a mutated copy.
# ---------------------------------------------------------------------------
probe_wf() {
  python3 - "$1" "$2" <<'PY'
import sys, yaml

wf = yaml.safe_load(open(sys.argv[1])) or {}
# `on` is YAML 1.1 truthy — pyyaml keys it as boolean True. Probe BOTH spellings or a bare
# `on:` workflow reads as "no triggers" and every trigger check passes vacuously.
on = wf.get("on", wf.get(True)) or {}
jobs = wf.get("jobs") or {}
GUARD = "github.event_name == 'workflow_dispatch'"

def every_job_guarded():
    # ITERATE ALL JOBS, never pin one. Pinning a single key lets a future second job ship
    # unguarded and fire on every registration push — the #6425 class re-entering through the
    # one door the guard does not watch. An empty jobs map is NOT a pass.
    if not jobs:
        return False
    # CONTAINMENT IS NOT THE PROPERTY. `GUARD in cond` is satisfied by
    #     if: github.event_name == 'workflow_dispatch' || github.event_name == 'push'
    # which is #6425 verbatim — every push to main that touches this file dials the
    # PRODUCTION registry — and it passed this assertion 52/52. The arm below only
    # ever deleted `if:` entirely, the one form nobody would actually write.
    #
    # Require the condition to be EXACTLY the guard (whitespace-normalised). Any
    # disjunction, any added clause, any weakening is a different expression and
    # must red. A legitimate tightening (`&&`) also reds — that is correct: this
    # guard's expression is a contract, and changing it should be deliberate.
    for j in jobs.values():
        cond = " ".join(str(j.get("if", "")).split())
        if cond != GUARD:
            return False
    return True

def dispatch_input_is_single_choice():
    inp = ((on.get("workflow_dispatch") or {}).get("inputs") or {}).get("action")
    if not isinstance(inp, dict):
        return False
    return inp.get("type") == "choice" and list(inp.get("options") or []) == ["inventory"]

def push_paths_self_scoped():
    paths = list((on.get("push") or {}).get("paths") or [])
    return len(paths) == 1 and paths[0].endswith(sys.argv[1].rsplit("/", 1)[-1])

def checkout_sha_pinned():
    for j in jobs.values():
        for s in (j.get("steps") or []):
            u = str(s.get("uses", ""))
            if u.startswith("actions/checkout@"):
                ref = u.split("@", 1)[1]
                # 40-hex = a SHA pin. A tag or branch ref is not a pin.
                if len(ref) == 40 and all(c in "0123456789abcdef" for c in ref.lower()):
                    return True
                return False
    return False

def _bridge_with(field):
    """The value the bridge step passes for `field`, normalised to a string. None if absent."""
    for j in jobs.values():
        for s in (j.get("steps") or []):
            if "cf-tunnel-registry-bridge" in str(s.get("uses", "")):
                with_ = s.get("with") or {}
                if field not in with_:
                    return None
                v = with_[field]
                # A YAML-bare `true` parses as a Python bool; Actions renders it as the string
                # 'true'. Normalise so the gate's literal-string contract can be asserted
                # without a bare-vs-quoted false RED.
                return "true" if v is True else ("false" if v is False else str(v))
    return None

def bridge_passes_literal(field, want):
    return _bridge_with(field) == want

def bridge_passes_secret(field, secret_name):
    # Asserted by CONTAINMENT, not equality: the value is a `${{ secrets.X }}` expression, and
    # pinning its exact whitespace would red on a harmless reformat. What must hold is which
    # secret is named — DOPPLER_TOKEN_PRD, never the prd_terraform-scoped DOPPLER_TOKEN, which
    # cannot read the prd root at all.
    v = _bridge_with(field)
    return v is not None and secret_name in v and "secrets." in v

def bridge_forwards(field):
    for j in jobs.values():
        for s in (j.get("steps") or []):
            if "cf-tunnel-registry-bridge" in str(s.get("uses", "")):
                return field in (s.get("with") or {})
    return False

def has_teardown_always():
    # Anchored at line-start on the ACTUAL command, matching comments_on_7339's fix. The prior
    # bare-substring form was satisfied by the comment DESCRIBING the teardown, so replacing the
    # real `docker logout` with `: # was: docker logout 127.0.0.1:5000` kept the suite 52/52
    # while the push-authenticated docker session survived to the end of the job.
    import re as _re
    for j in jobs.values():
        for s in (j.get("steps") or []):
            if _re.search(r"(?m)^\s*docker logout 127\.0\.0\.1:5000\b", str(s.get("run", ""))):
                return str(s.get("if", "")).strip() == "always()"
    return False

def concurrency_serialised():
    for j in jobs.values():
        c = j.get("concurrency")
        if isinstance(c, dict) and c.get("group") == "registry-zot-inventory":
            return c.get("cancel-in-progress") is False
    return False

def perms():
    p = wf.get("permissions") or {}
    return p.get("contents") == "read" and p.get("issues") == "write"

def comments_on_7339():
    # #7278 is CLOSED by the PR that adds this lever, so it is not a valid recording target.
    # #7247 CLOSED 2026-08-06T13:18:32Z mid-review. #7339 is the dedicated OPEN
    # follow-through whose sole directive is to receive this number.
    blob = "\n".join(str(s.get("run", "")) for j in jobs.values() for s in (j.get("steps") or []))
    # Anchored at line-start on the ACTUAL command, so a `#` comment mentioning
    # the old number cannot satisfy it. A prior form matched the bare substring
    # anywhere in the run body, so posting to the wrong issue while leaving
    # `# historical note: used to be gh issue comment 7247` above it passed 52/52.
    import re as _re
    return bool(_re.search(r"(?m)^\s*gh issue comment 7339\b", blob))

checks = {
    "push": "push" in on,
    "dispatch": "workflow_dispatch" in on,
    "guard_every_job": every_job_guarded(),
    "jobs_exact_inventory": set(jobs) == {"inventory"},
    "single_choice_input": dispatch_input_is_single_choice(),
    "push_paths_self": push_paths_self_scoped(),
    "checkout_pinned": checkout_sha_pinned(),
    "timeout_set": all(isinstance(j.get("timeout-minutes"), int) for j in jobs.values()) and bool(jobs),
    "concurrency": concurrency_serialised(),
    "permissions": perms(),
    "skip_docker_login_true": bridge_passes_literal("skip-docker-login", "true"),
    "bridge_token_prd": bridge_passes_secret("doppler-token", "DOPPLER_TOKEN_PRD"),
    # NEGATIVE CONTROL for the check above. `DOPPLER_TOKEN_PRD` CONTAINS `DOPPLER_TOKEN` as a
    # substring, so a containment test alone would pass on the wrong secret. Requiring the
    # rendered value NOT to name the bare token discriminates the two.
    "bridge_not_bare_token": (_bridge_with("doppler-token") or "").replace(
        "DOPPLER_TOKEN_PRD", "") .find("DOPPLER_TOKEN") == -1,
    "forwards_verdict": bridge_forwards("token-verdict"),
    "forwards_checked_at": bridge_forwards("token-checked-at"),
    "forwards_cause": bridge_forwards("token-cause"),
    "teardown_always": has_teardown_always(),
    "comments_7339": comments_on_7339(),
}
print("yes" if checks[sys.argv[2]] else "no")
PY
}

echo ""
echo "--- 5.1 / 5.1a: the #6425 self-trigger guard, asserted over ALL jobs ---"

# Premise: the guard is only meaningful while BOTH triggers exist. Stated rather than
# silently passed — if the registration push is ever dropped, the guard is moot.
assert "inventory workflow carries the registration push trigger (guard premise)" \
  "[[ \$(probe_wf '$WF' push) == 'yes' ]]"
assert "inventory workflow carries workflow_dispatch (the real entry point)" \
  "[[ \$(probe_wf '$WF' dispatch) == 'yes' ]]"
assert "push trigger is scoped to this workflow file only (registration, not a content trigger)" \
  "[[ \$(probe_wf '$WF' push_paths_self) == 'yes' ]]"
assert "EVERY job is gated on workflow_dispatch (not just one pinned job key)" \
  "[[ \$(probe_wf '$WF' guard_every_job) == 'yes' ]]"
assert "the job set is exactly {inventory} (a new job must be added to the guard deliberately)" \
  "[[ \$(probe_wf '$WF' jobs_exact_inventory) == 'yes' ]]"

echo ""
echo "--- 3.1 / 3.1a: dispatch surface, permissions, serialisation, pinning ---"

assert "the action dispatch input is a single-value choice {inventory} (tracker, #7377, is a validated number)" \
  "[[ \$(probe_wf '$WF' single_choice_input) == 'yes' ]]"
assert "actions/checkout is SHA-pinned (40-hex), not tag-pinned" \
  "[[ \$(probe_wf '$WF' checkout_pinned) == 'yes' ]]"
assert "every job carries a timeout-minutes cap" \
  "[[ \$(probe_wf '$WF' timeout_set) == 'yes' ]]"
assert "concurrency group registry-zot-inventory with cancel-in-progress: false" \
  "[[ \$(probe_wf '$WF' concurrency) == 'yes' ]]"
assert "permissions are contents:read AND issues:write (read-only cannot record the number)" \
  "[[ \$(probe_wf '$WF' permissions) == 'yes' ]]"
assert "the recording target is #7339 (open tracker), not #7247 (closed 13:18:32Z) or #7278" \
  "[[ \$(probe_wf '$WF' comments_7339) == 'yes' ]]"

echo ""
echo "--- 3.2: the bridge call forwards what the job MEASURED (ADR-166) ---"

assert "the bridge is called with skip-docker-login: 'true'" \
  "[[ \$(probe_wf '$WF' skip_docker_login_true) == 'yes' ]]"
assert "the bridge gets DOPPLER_TOKEN_PRD (branch configs do NOT inherit from the prd root)" \
  "[[ \$(probe_wf '$WF' bridge_token_prd) == 'yes' ]]"
assert "and it is NOT the bare prd_terraform-scoped DOPPLER_TOKEN (substring discriminator)" \
  "[[ \$(probe_wf '$WF' bridge_not_bare_token) == 'yes' ]]"
for f in token-verdict token-checked-at token-cause; do
  key="forwards_${f//-/_}"
  key="${key/token_verdict/verdict}"; key="${key/token_checked_at/checked_at}"; key="${key/token_cause/cause}"
  assert "the bridge call forwards $f (omitting it commits the ADR-166 defect the preflight exists to avoid)" \
    "[[ \$(probe_wf '$WF' $key) == 'yes' ]]"
done
assert "an if: always() teardown copied from the composite's documented contract is present" \
  "[[ \$(probe_wf '$WF' teardown_always) == 'yes' ]]"

echo ""
echo "--- 3.4 (#7377): no label route to the lever anywhere; the alarm is its automatic producer ---"

# Scans EVERY workflow file, not the deleted filename: the class is "a listener nothing can
# fire", and it could be re-added under any name. Prints the offender list (empty = clean) on
# line 1 and the scanned-file count on line 2, so the caller can floor the count — an empty
# glob would otherwise report "no offenders" over nothing.
probe_label_routes() {
  python3 - "$1" <<'PY2'
import glob, os, sys, yaml
offenders, scanned = [], 0
for path in sorted(glob.glob(os.path.join(sys.argv[1], "*.yml")) + glob.glob(os.path.join(sys.argv[1], "*.yaml"))):
    scanned += 1
    wf = yaml.safe_load(open(path)) or {}
    on = wf.get("on", wf.get(True)) or {}
    if isinstance(on, str):
        on = {on: None}
    elif isinstance(on, list):
        on = {k: None for k in on}
    # ANY `labeled` trigger (issues, pull_request, pull_request_target, …), in map or list form.
    # A bare `on: [issues]` fires on every issue activity type, labeled included.
    labeled = False
    for ev, cfg in on.items():
        types = (cfg or {}).get("types") if isinstance(cfg, dict) else None
        if (types and "labeled" in types) or (ev == "issues" and not types):
            labeled = True
    if not labeled:
        continue
    # The listener can key the label anywhere in a job — job `if:`, step `if:`, a `contains()`
    # expression, or a `run:` block — so search the whole serialised jobs map, not one field.
    for name, job in (wf.get("jobs") or {}).items():
        if "zot-inventory" in yaml.safe_dump(job or {}):
            offenders.append(os.path.basename(path) + ":" + name)
print(",".join(offenders))
print(scanned)
PY2
}

# The alarm's dispatch, asserted on the PARSED step body with comment lines removed — a
# commented-out `# gh workflow run …` must not satisfy it.
probe_alarm() {
  python3 - "$1" "$2" <<'PY2'
import re, sys, yaml
wf = yaml.safe_load(open(sys.argv[1])) or {}
perms = wf.get("permissions") or {}
jobs = wf.get("jobs") or {}
dj = jobs.get("dispatch-inventory") or {}
steps = [s for j in jobs.values() for s in (j.get("steps") or [])]
fire = [s for s in steps if s.get("name") == "Dispatch the read-only store inventory (new non-OOM tracker)"]
body = "\n".join(l for l in str(fire[0].get("run", "")).splitlines()
                 if not l.lstrip().startswith("#")) if fire else ""
checks = {
    # actions: write is held ONLY by the dispatch job (it can dispatch ANY workflow_dispatch
    # workflow), never at workflow scope where the checkout + telemetry-parsing job gets it too.
    "actions_write": (dj.get("permissions") or {}).get("actions") == "write"
        and perms.get("actions") is None
        and not any((j.get("permissions") or {}).get("actions") for k, j in jobs.items() if k != "dispatch-inventory"),
    "dispatch_line": bool(re.search(r"(?m)^\s*if gh workflow run registry-zot-inventory\.yml\b.*--ref main\b.*-f action=inventory\b", body)),
}
print("yes" if checks[sys.argv[2]] else "no")
PY2
}

LABEL_SCAN="$(probe_label_routes "$WORKFLOWS_DIR")"
LABEL_OFFENDERS="$(sed -n 1p <<<"$LABEL_SCAN")"
LABEL_SCANNED="$(sed -n 2p <<<"$LABEL_SCAN")"
assert "the label-route scan read a real workflow set (>= 50 files, else 'no offenders' is vacuous)" \
  "[[ '${LABEL_SCANNED:-0}' -ge 50 ]]"
assert "no workflow listens on issues for the registry-zot-inventory label (offenders: '${LABEL_OFFENDERS}')" \
  "[[ -z '${LABEL_OFFENDERS}' ]]"

# MUTATION: re-add a label listener under a DIFFERENT filename; the scan must name it.
mkdir -p "$TMP/wf-mutant"
cp "$WORKFLOWS_DIR"/*.yml "$TMP/wf-mutant/"
cat > "$TMP/wf-mutant/renamed-inventory-label-route.yml" <<'YML'
name: renamed label route
on:
  issues:
    types: [labeled]
jobs:
  go:
    if: github.event.label.name == 'registry-zot-inventory' && github.event.issue.user.type == 'Bot'
    runs-on: ubuntu-latest
    steps:
      - run: gh workflow run registry-zot-inventory.yml
YML
MUT_SCAN="$(probe_label_routes "$TMP/wf-mutant")"
assert "MUTATION: a label listener re-added under another filename is caught" \
  "[[ '$(sed -n 1p <<<"$MUT_SCAN")' == 'renamed-inventory-label-route.yml:go' ]]"
# must-PASS: a label route for a DIFFERENT label is not this defect (the Inngest watchdog's
# inngest-desync-restart route has a real App-token producer).
# More listener shapes the scan must catch, each added alone beside the real workflow set.
for shape in step_if contains_expr run_text prt; do
  rm -rf "$TMP/wf-shape"; mkdir -p "$TMP/wf-shape"; cp "$WORKFLOWS_DIR"/*.yml "$TMP/wf-shape/"
  case "$shape" in
    step_if) printf '%s\n' 'on:' '  issues:' '    types: [labeled]' 'jobs:' '  go:' '    runs-on: ubuntu-latest' '    steps:' "      - if: github.event.label.name == 'registry-zot-inventory'" '        run: echo hi' ;;
    contains_expr) printf '%s\n' 'on:' '  issues:' '    types: [labeled]' 'jobs:' '  go:' "    if: contains(github.event.label.name, 'zot-inventory')" '    runs-on: ubuntu-latest' '    steps:' '      - run: echo hi' ;;
    run_text) printf '%s\n' 'on:' '  issues:' '    types: [labeled]' 'jobs:' '  go:' '    runs-on: ubuntu-latest' '    steps:' '      - run: gh workflow run registry-zot-inventory.yml' ;;
    prt) printf '%s\n' 'on:' '  pull_request_target:' '    types: [labeled]' 'jobs:' '  go:' "    if: github.event.label.name == 'registry-zot-inventory'" '    runs-on: ubuntu-latest' '    steps:' '      - run: echo hi' ;;
  esac > "$TMP/wf-shape/shape-$shape.yml"
  SHAPE_SCAN="$(probe_label_routes "$TMP/wf-shape")"
  assert "MUTATION: a '$shape' label listener is caught" \
    "[[ '$(sed -n 1p <<<"$SHAPE_SCAN")' == shape-$shape.yml:go ]]"
done

assert "must-PASS: the inngest-desync-restart label route is not flagged" \
  "[[ -f '$WORKFLOWS_DIR/inngest-watchdog-restart-dispatch.yml' && '${LABEL_OFFENDERS}' != *inngest-watchdog* ]]"

assert "actions: write is held ONLY by the dispatch-inventory job (never at workflow scope)" \
  "[[ \$(probe_alarm '$ALARM_WF' actions_write) == 'yes' ]]"
assert "the dispatch step carries a live (non-comment) 'gh workflow run registry-zot-inventory.yml --ref main -f action=inventory'" \
  "[[ \$(probe_alarm '$ALARM_WF' dispatch_line) == 'yes' ]]"
# MUTATION: comment the dispatch out; the probe must go red.
python3 - "$ALARM_WF" "$TMP/alarm-no-dispatch.yml" <<'PY2'
import sys
s = open(sys.argv[1]).read()
old = "if gh workflow run registry-zot-inventory.yml"
assert s.count(old) == 1
open(sys.argv[2], "w").write(s.replace(old, "# if gh workflow run registry-zot-inventory.yml"))
PY2
assert "MUTATION: a commented-out dispatch is rejected" \
  "[[ \$(probe_alarm '$TMP/alarm-no-dispatch.yml' dispatch_line) == 'no' ]]"

echo ""
echo "--- 5.1b: BOTH \`on:\` key spellings are exercised, so neither .get arm is dead code ---"

# Without this pair, `wf.get("on", wf.get(True))` has one live branch and one that has never
# executed. pyyaml keys a BARE `on:` as boolean True and a QUOTED `"on":` as the string "on".
cat > "$TMP/bare-on.yml" <<'YML'
name: fixture bare on
on:
  workflow_dispatch: {}
  push:
    branches: [main]
    paths:
      - '.github/workflows/bare-on.yml'
jobs:
  inventory:
    if: github.event_name == 'workflow_dispatch'
    runs-on: ubuntu-latest
    timeout-minutes: 5
    steps:
      - run: 'true'
YML
cat > "$TMP/quoted-on.yml" <<'YML'
name: fixture quoted on
"on":
  workflow_dispatch: {}
  push:
    branches: [main]
    paths:
      - '.github/workflows/quoted-on.yml'
jobs:
  inventory:
    if: github.event_name == 'workflow_dispatch'
    runs-on: ubuntu-latest
    timeout-minutes: 5
    steps:
      - run: 'true'
YML

assert "pyyaml really does key a BARE \`on:\` as boolean True (the premise this probe defends against)" \
  "python3 -c 'import yaml,sys; d=yaml.safe_load(open(\"$TMP/bare-on.yml\")); sys.exit(0 if (True in d and \"on\" not in d) else 1)'"
assert "the trigger probe reads a BARE \`on:\` fixture (wf.get(True) arm is live)" \
  "[[ \$(probe_wf '$TMP/bare-on.yml' dispatch) == 'yes' ]]"
assert "the trigger probe reads a QUOTED \`\"on\":\` fixture (wf.get(\"on\") arm is live)" \
  "[[ \$(probe_wf '$TMP/quoted-on.yml' dispatch) == 'yes' ]]"
assert "the guard probe passes on the bare-on fixture (positive control for the mutation below)" \
  "[[ \$(probe_wf '$TMP/bare-on.yml' guard_every_job) == 'yes' ]]"

echo ""
echo "--- 5.1c: MUTATION ARM — the guard probe must be able to go RED ---"

# Copy the REAL workflow, delete the job-level `if:` from every job, re-probe. A guard test
# that has never been observed failing is indistinguishable from one that cannot fail.
python3 - "$WF" "$TMP/mutant-no-guard.yml" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1])) or {}
for j in (wf.get("jobs") or {}).values():
    j.pop("if", None)
yaml.safe_dump(wf, open(sys.argv[2], "w"), sort_keys=False)
PY

# LANDING ASSERTION FIRST. A mutation that did not land is a null result wearing a pass's
# clothes — if the copy still carries an `if:`, the RED below would prove nothing.
assert "mutation landed: the scratch copy carries no job-level if:" \
  "python3 -c 'import yaml,sys; d=yaml.safe_load(open(\"$TMP/mutant-no-guard.yml\")); sys.exit(0 if all(\"if\" not in j for j in d[\"jobs\"].values()) else 1)'"
assert "guard-deleted mutant is REJECTED by the guard probe (probe returns no)" \
  "[[ \$(probe_wf '$TMP/mutant-no-guard.yml' guard_every_job) == 'no' ]]"

# Second mutant: a SECOND job added without the guard. This is the exact hole a single-pinned
# job key leaves open, and it is why the probe iterates instead of indexing.
python3 - "$WF" "$TMP/mutant-second-job.yml" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1])) or {}
wf["jobs"]["sneaky"] = {"runs-on": "ubuntu-latest", "steps": [{"run": "echo hi"}]}
yaml.safe_dump(wf, open(sys.argv[2], "w"), sort_keys=False)
PY
assert "mutation landed: the scratch copy carries a second, unguarded job" \
  "python3 -c 'import yaml,sys; d=yaml.safe_load(open(\"$TMP/mutant-second-job.yml\")); sys.exit(0 if \"sneaky\" in d[\"jobs\"] else 1)'"
assert "an unguarded SECOND job is REJECTED (a pinned job key would have passed this)" \
  "[[ \$(probe_wf '$TMP/mutant-second-job.yml' guard_every_job) == 'no' ]]"
assert "an unexpected second job is also caught by the job-set assertion" \
  "[[ \$(probe_wf '$TMP/mutant-second-job.yml' jobs_exact_inventory) == 'no' ]]"

echo ""
echo "--- 2.3: the composite's skip-docker-login gate, DURABLE invariants only ---"

# Deliberately NOT asserted: "no caller passes skip-docker-login". The inventory workflow
# (this suite's subject) is a caller that does, so that assertion would be RED on the same
# commit that introduced it. The one-shot migration check (a `git diff` showing no `with:`
# change on the callers that predated it) belongs in AC5 evidence, not in a permanent
# test. What IS permanent is invariant (i) below: a login condition of exactly `!= 'true'`
# guarantees "unchanged for any caller that does not pass the input" for ALL future callers.
probe_bridge() {
  python3 - "$BRIDGE" "$1" <<'PY'
import sys, yaml

a = yaml.safe_load(open(sys.argv[1])) or {}
inputs = a.get("inputs") or {}
steps = ((a.get("runs") or {}).get("steps")) or []
skip = inputs.get("skip-docker-login") or {}

def login_step():
    for s in steps:
        if "docker login" in str(s.get("name", "")).lower():
            return s
    return None

def login_gate_exact():
    s = login_step()
    if s is None:
        return False
    # EXACTLY `!= 'true'`. `== 'false'` inverts the failure direction: a typo'd or empty value
    # would then evaluate false and SILENTLY STRIP the push credential from every push caller.
    return str(s.get("if", "")).strip() == "inputs.skip-docker-login != 'true'"

def rejects_malformed():
    # The `case ... in true|false) ;; *) exit 1` normalizer, on an UNGATED step. Gating a
    # validator on the value it validates makes it unreachable for the values it rejects.
    #
    # Anchored on shell SYNTAX at line-start, and required to name the input it validates.
    # The prior form tested bare containment of "true|false)" and "exit 1" anywhere in the
    # body, so (a) the comment explaining the normalizer satisfied it — deleting the whole
    # case statement left 52/52 — and (b) it never checked WHICH input was validated, so a
    # normalizer pointed at some other variable passed just as well.
    import re as _re
    for s in steps:
        body = str(s.get("run", ""))
        if (_re.search(r"(?m)^\s*true\|false\)", body)
                and _re.search(r"(?m)^\s*exit 1\b", body)
                and _re.search(r"SKIP|skip-docker-login|skip_docker_login", body)):
            return s.get("if") is None
    return False

def default_is_false():
    d = skip.get("default")
    return d == "false" or d is False

checks = {
    "input_exists": bool(skip),
    "default_false": default_is_false(),
    "not_required": skip.get("required") in (False, None),
    "login_gate_exact": login_gate_exact(),
    "rejects_malformed": rejects_malformed(),
}
print("yes" if checks[sys.argv[2]] else "no")
PY
}

assert "composite declares the skip-docker-login input" \
  "[[ \$(probe_bridge input_exists) == 'yes' ]]"
assert "its default is the literal 'false' (zero behaviour change for every existing caller)" \
  "[[ \$(probe_bridge default_false) == 'yes' ]]"
assert "it is optional, so no existing caller is forced to change" \
  "[[ \$(probe_bridge not_required) == 'yes' ]]"
assert "the login gate is EXACTLY \`inputs.skip-docker-login != 'true'\` (fail CLOSED, never == 'false')" \
  "[[ \$(probe_bridge login_gate_exact) == 'yes' ]]"
assert "a malformed value is rejected by an UNGATED normalizer step (case true|false / exit 1)" \
  "[[ \$(probe_bridge rejects_malformed) == 'yes' ]]"

# (ii) Discovered-set scan. The caller set must be NON-EMPTY first — an empty set trivially
# satisfies "every caller is well-formed", and an empty set is exactly what a renamed action
# directory would produce.
callers_scan() {
  python3 - "$REPO_ROOT" "$1" <<'PY'
import sys, os, yaml

root, mode = sys.argv[1], sys.argv[2]
wfdir = os.path.join(root, ".github", "workflows")
callers, bad = [], []
for fn in sorted(os.listdir(wfdir)):
    if not fn.endswith((".yml", ".yaml")):
        continue
    try:
        wf = yaml.safe_load(open(os.path.join(wfdir, fn))) or {}
    except Exception:
        continue
    for j in (wf.get("jobs") or {}).values():
        for s in (j.get("steps") or []):
            if "cf-tunnel-registry-bridge" not in str(s.get("uses", "")):
                continue
            callers.append(fn)
            v = (s.get("with") or {}).get("skip-docker-login", None)
            if v is None:
                continue  # omitting the key is the correct, zero-change form
            sv = "true" if v is True else ("false" if v is False else str(v))
            # An expression here would make the gate's value a runtime unknown, which is
            # precisely what a fail-closed literal exists to prevent.
            if "${{" in sv or sv not in ("true", "false"):
                bad.append(f"{fn}:{sv}")

if mode == "nonempty":
    print("yes" if len(callers) >= 4 else "no")
elif mode == "all_literal":
    print("yes" if not bad else "no")
elif mode == "list":
    print(" ".join(sorted(set(callers))))
PY
}

# MEMBERSHIP, not cardinality. `>= 4` samples the set's SIZE and is satisfiable by
# SUBSTITUTION: rewriting the bridge `uses:` out of reusable-release.yml (the release path)
# while any other workflow gained one kept the count at 4 and passed 52/52, so a caller could
# silently stop using the guarded bridge. The member list is the thing the assertion is about,
# so assert the member list. A legitimate new adopter now produces a diff that NAMES the file
# instead of a count mismatch that blames duplication.
EXPECTED_CALLERS="apply-web-platform-infra.yml build-inngest-bootstrap-image.yml build-inngest-config-bundle.yml iron-proxy-image-mirror.yml registry-zot-inventory.yml reusable-release.yml"
assert "the caller set is exactly the enumerated members (an empty or substituted set proves nothing)" \
  "[[ \"\$(callers_scan list)\" == \"\$EXPECTED_CALLERS\" ]]"
assert "every caller either omits skip-docker-login or sets a LITERAL true/false (never a \${{ }} expression)" \
  "[[ \$(callers_scan all_literal) == 'yes' ]]"
echo "  (discovered callers: $(callers_scan list))"

echo ""
echo "--- 5.2 / 5.2a: the CI wiring, asserted from PARSED YAML (a grep passes on a comment) ---"

# probe_infra <check> [workflow-file]. The optional second argument points the probe at a
# synthetic fixture (Guard 3 row below); every other call reads the real infra-validation.yml.
probe_infra() {
  python3 - "${2:-$INFRA_WF}" "$1" <<'PY'
import os, re, sys, yaml

class Unsupported(Exception):
    pass

# GitHub filter-pattern compiler, FAIL-CLOSED (#13327, CTO ruling). `?` is zero-or-one of the
# preceding char, `+` one-or-more, `[...]` a class: no consumer uses them and a home-made
# emulation is a bug surface, so they RAISE instead of compiling to a guess, and so does `\`
# (an escape this compiler does not model). A leading `**/` and a middle `/**/` match ZERO or
# more directories (`**/x.yml` matches a top-level `x.yml`, `docs/**/*.md` matches
# `docs/README.md`), GitHub's real behaviour; elsewhere `**` crosses `/` and `*` stops at it.
def gh_glob(p):
    for c in "?+[]\\":
        if c in p:
            raise Unsupported("unsupported glob syntax %r in paths pattern %r" % (c, p))
    out, i = "", 0
    if p.startswith("**/"):
        out, i = "(?:.*/)?", 3
    while i < len(p):
        if p.startswith("/**/", i):
            out += "/(?:.*/)?"; i += 4
        elif p.startswith("**", i):
            out += ".*"; i += 2
        elif p[i] == "*":
            out += "[^/]*"; i += 1
        else:
            out += re.escape(p[i]); i += 1
    return re.compile(out + r"\Z")

# Every pattern is compiled BEFORE any is matched, so an unsupported entry anywhere in the list
# raises even when an earlier supported entry already includes the path. Unsupported propagates.
def gh_paths_include(patterns, path):
    compiled = [(p.startswith("!"), gh_glob(p[1:] if p.startswith("!") else p)) for p in patterns]
    included = False
    for neg, rx in compiled:
        if rx.match(path):
            included = not neg
    return included

def callers_paths(patterns):
    callers = os.environ.get("EXPECTED_CALLERS", "").split()
    try:
        return bool(callers) and all(
            gh_paths_include(patterns, ".github/workflows/" + c) for c in callers)
    except Unsupported as e:
        print("callers_paths: %s -- answering no (fail closed)" % e, file=sys.stderr)
        return False

# Exercises the PRODUCTION gh_glob/gh_paths_include above (not a copy), so reverting either
# body reds this row.
def glob_selftest():
    def raises(p):
        try:
            gh_glob(p)
        except Unsupported:
            return True
        return False
    def raises_list(ps, path):
        try:
            gh_paths_include(ps, path)
        except Unsupported:
            return True
        return False
    m = lambda p, s: bool(gh_glob(p).match(s))
    return all([
        m("**/x.yml", "x.yml"),                 # zero directories
        m("**/x.yml", "a/b/x.yml"),
        not m("**/x.yml", "a/bx.yml"),
        m("*.yml", "x.yml"),
        not m("*.yml", "a/x.yml"),              # `*` does not cross `/`
        m("a/**", "a/b/c/x.yml"),               # `**` crosses
        gh_paths_include(["a/**"], "a/b.yml"),
        not gh_paths_include(["a/**", "!a/b.yml"], "a/b.yml"),   # later `!` excludes
        gh_paths_include(["a/**", "!a/b.yml"], "a/c.yml"),
        raises("a?.yml"),
        raises("a+.yml"),
        raises("[ab].yml"),
        raises_list(["a/**", "a?.yml"], "a/b.yml"),  # supported first, unsupported second
        m("docs/**/*.md", "docs/README.md"),     # a middle `/**/` matches zero directories
        m("docs/**/*.md", "docs/a/b/c.md"),
        not m("docs/**/*.md", "docsx/a.md"),
        not m("x/**/foo.yml", "x/barfoo.yml"),   # `/(?:.*/)?` not `/.*`: the name must start a path segment
        not gh_paths_include(["x/**", "!x/**/foo.yml"], "x/foo.yml"),  # so a `!` with it excludes
        raises("a\\*.yml"),                       # an escape raises, it does not mis-compile
    ])


wf = yaml.safe_load(open(sys.argv[1])) or {}
on = wf.get("on", wf.get(True)) or {}
jobs = wf.get("jobs") or {}
job = jobs.get("deploy-script-tests") or {}
steps = (job.get("steps") or [])
runs = [str(s.get("run", "")) for s in steps]
# The shard env must sit ON the runner step — a sibling-step env would satisfy
# a job-wide scan while the runner leg executes unsharded (the gate's own arm).
runner_steps = [s for s in steps
    if str(s.get("run", "")).strip() == "bash apps/web-platform/infra/run-registered-suites.sh"]
pr_paths = list((on.get("pull_request") or {}).get("paths") or [])

checks = {
    "job_exists": bool(job),
    # Since #8736 the registration under test is the CONNECTION, not a per-suite
    # step: presence under apps/web-platform/infra/ IS registration (the runner
    # glob-derives it), so this suite runs iff the matrix legs invoke the runner
    # with the shard wiring. Asserting a literal `run: bash <this file>` step
    # would assert a shape the contract deliberately removed.
    "suite_registered": len(runner_steps) == 1
        and "SOLEUR_INFRA_SHARD" in str(runner_steps[0].get("env", {}) or {}),
    "inventory_wf_path": ".github/workflows/registry-zot-inventory.yml" in pr_paths,
    # #7377: the deleted label route must not linger as a path filter, and the alarm that now
    # dispatches the lever must trip this suite when edited.
    "dispatch_wf_path_gone": ".github/workflows/registry-zot-inventory-dispatch.yml" not in pr_paths,
    "alarm_wf_path": ".github/workflows/scheduled-zot-restart-loop.yml" in pr_paths,
    "bridge_action_path": ".github/actions/cf-tunnel-registry-bridge/action.yml" in pr_paths,
    # Every bridge caller trips this suite when edited alone (EXPECTED_CALLERS comes from env).
    # Matched with GitHub's filter-pattern semantics, not fnmatch: `*` stops at `/`, `**`
    # crosses it, a later `!pattern` excludes what an earlier one included, and `?`/`+`/`[]`
    # answer `no` (fail closed, #13327).
    "callers_paths": lambda: callers_paths(pr_paths),
    "glob_selftest": glob_selftest,
}
v = checks[sys.argv[2]]
print("yes" if (v() if callable(v) else v) else "no")
PY
}

assert "infra-validation.yml still has a deploy-script-tests job" \
  "[[ \$(probe_infra job_exists) == 'yes' ]]"
assert "this suite's runner is invoked (with shard wiring) in deploy-script-tests" \
  "[[ \$(probe_infra suite_registered) == 'yes' ]]"
assert "registry-zot-inventory.yml is in that workflow's pull_request.paths" \
  "[[ \$(probe_infra inventory_wf_path) == 'yes' ]]"
assert "the deleted registry-zot-inventory-dispatch.yml is no longer a path filter" \
  "[[ \$(probe_infra dispatch_wf_path_gone) == 'yes' ]]"
assert "scheduled-zot-restart-loop.yml (the lever's producer) is in that workflow's pull_request.paths" \
  "[[ \$(probe_infra alarm_wf_path) == 'yes' ]]"
assert "cf-tunnel-registry-bridge/action.yml is in that workflow's pull_request.paths" \
  "[[ \$(probe_infra bridge_action_path) == 'yes' ]]"
assert "every bridge caller (EXPECTED_CALLERS) is in that workflow's pull_request.paths" \
  "[[ \$(EXPECTED_CALLERS=\"\$EXPECTED_CALLERS\" probe_infra callers_paths) == 'yes' ]]"

# Guard 3 (#13327): the path probe fails CLOSED on glob syntax it does not implement.
assert "glob_selftest: the production gh_glob honours a leading **/ and a middle /**/ (zero or more dirs), *, **, ! and raises on ? + [ ] and a backslash escape" \
  "[[ \$(probe_infra glob_selftest) == 'yes' ]]"
# The fixture puts a supported catch-all FIRST, so a probe that short-circuits on the first hit
# (or still compiles `?`) answers yes; only compile-every-pattern + raise answers no.
printf '%s\n' 'on:' '  pull_request:' '    paths:' \
  "      - '.github/workflows/**'" "      - '.github/workflows/*-mirror?.yml'" \
  > "$TMP/infra-unsupported-glob.yml"
assert "a paths entry '.github/workflows/*-mirror?.yml' makes callers_paths answer no and name the pattern" \
  "[[ \$(EXPECTED_CALLERS=\"\$EXPECTED_CALLERS\" probe_infra callers_paths '$TMP/infra-unsupported-glob.yml' 2>'$TMP/glob.err') == 'no' ]] && grep -qF -- '*-mirror?.yml' '$TMP/glob.err'"

echo ""
echo "--- AC6: the two touched files under apps/*/infra/ are Terraform-INERT ---"

# AC6 is "this change edits no Terraform", enforced by a pathspec that includes
# `apps/web-platform/infra/**` wholesale. Two files in this change live under it:
#   - this suite, which sits here because that is where deploy-script-tests' registered
#     suites live and nowhere else;
#   - restart-inngest-workflow-guard.test.sh, which received the iterate-all-jobs back-port
#     (the same hole, fleet-wide — a two-line fix that would otherwise need its own PR).
# Both are carve-outs, and a carve-out is only defensible while no Terraform reads the file.
# So the suite PROVES that rather than asserting it, and it proves it for both.
#
# `find | xargs grep` rather than `grep --include`: the -r/--include form silently depends on
# flag placement and on whatever `grep` resolves to in the caller's shell, and a filter that
# quietly stops filtering turns this into a vacuous check.
tf_consumers() {
  find "$REPO_ROOT/apps" "$REPO_ROOT/infra" -name '*.tf' -type f -print0 2>/dev/null \
    | xargs -0 grep -lF -- "$1" 2>/dev/null || true
}

# POSITIVE CONTROL FIRST. If the discovery finds no .tf files at all, every "not consumed"
# assertion below is satisfied trivially — and zero .tf files is what a moved infra root or a
# broken $REPO_ROOT produces.
assert "the .tf discovery set is non-empty (an empty set would satisfy the negatives vacuously)" \
  "[[ \$(find '$REPO_ROOT/apps' '$REPO_ROOT/infra' -name '*.tf' -type f 2>/dev/null | wc -l) -gt 0 ]]"
assert "no .tf consumes THIS suite (templatefile()/file() or otherwise)" \
  "[[ -z \"\$(tf_consumers registry-zot-inventory-workflow-guard.test.sh)\" ]]"
assert "no .tf consumes restart-inngest-workflow-guard.test.sh (the second AC6 carve-out)" \
  "[[ -z \"\$(tf_consumers restart-inngest-workflow-guard.test.sh)\" ]]"

echo ""
echo "=== Results: $PASS/$((PASS + FAIL)) passed ==="

# ANTI-VACUITY FLOOR. The only gate below is `FAIL > 0`, so removing the assert calls yields
# PASS=0 FAIL=0 and exit 0 — a suite that asserts NOTHING is indistinguishable from one that
# passed, and CI reads only the exit code. Measured: stripping 45 of the 52 assert statements
# left this file reporting "7/7 passed" and exiting 0.
#
# A FLOOR, never an equality: `-eq` would turn every legitimately-added assertion into a
# spurious failure. Raise it in lockstep when assertions are added.
# 52 before #7377 (label-route asserts swapped for the no-label-route + alarm-producer set);
# 63 floor (64 measured) before #13327, + 2 Guard 3 rows (glob_selftest, unsupported-glob fixture).
MIN_ASSERTIONS=66  # measured: a full run reports 66/66 (#13327)
if (( PASS + FAIL < MIN_ASSERTIONS )); then
  echo "FAIL: only $((PASS + FAIL)) assertions ran, below the floor of ${MIN_ASSERTIONS}."
  echo "      The suite was truncated or its assert calls were removed. Nothing below this"
  echo "      line certifies the workflow; treat this as UN-RUN, not as a pass."
  exit 1
fi

if (( FAIL > 0 )); then
  echo "FAIL: $FAIL test(s) failed"
  exit 1
fi
