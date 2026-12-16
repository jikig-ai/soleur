#!/usr/bin/env bash
# Guard 3 (#13587) -- the `deploy-channel-absent-check` job of `.github/workflows/scheduled-terraform-drift.yml`
# and the static shape of scripts/check-deploy-channel-absent-prd-terraform.sh.
#
# PROPERTY. The names-only check runs only outside pull_request, on main; holds the Doppler token in exactly one step
# (the probe's env); has no other route for the token or its output (GITHUB_ENV, step summary, artifact, cache, an
# xtrace shell, an expression inside a run:); prints only through the script's single printer; installs the same
# pinned Doppler CLI as the sole-copy job; and every reporter keys on the probe's verdict output, with the
# could-not-perform filer as the COMPLEMENT of clean and present (an empty verdict files) and the email step firing
# on a present verdict, on a NEWLY created could-not-read issue (`created=true`, written only as the filer's last line,
# after a successful create) and when any filer or the clear step fails; the clear step closes exactly one kind of issue
# (`gh issue close` once, inside the could-not-read branch, and no `state=closed` API write anywhere in the step) and
# dedupes its finding-issue note on a marker its own comment body carries, read from the bot's comments only; the
# gate's `clean` arm is its only arm without `exit 1`. The script closes its stderr on the line right after `set +x`,
# exports LC_ALL=C before its first `^^` case fold, and runs jq only as `env -u DOPPLER_TOKEN jq`.
# Spelling no stem is the trio census's property, not this guard's.
#
# HOW. One python verdict function `check(wf, script_text)` returns every violation as (kind, detail). The pristine
# workflow and script must return none (the must-PASS control, which also prints the step it found binding the token).
# Each mutation row edits a DEEP COPY of the parsed workflow (or a copy of the script text), asserts the edit LANDED
# (the copy differs from the pristine object), then asserts its own violation KIND is reported.
#
# COUNTING. Python prints one `  pass: ` / `  FAIL: ` line per assertion and `ROWS <n>`; the wrapper counts them and
# checks the floors with printf + exit (never through pass/fail).
#
# Run: bash plugins/soleur/test/deploy-channel-absent-check.test.sh
# Seams (mutation proofs on COPIES): DCAC_WF=/path/to/workflow.yml  DCAC_SCRIPT=/path/to/script.sh

set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

ROW_FLOOR=59
ASSERT_FLOOR=60

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
case "$REPO_ROOT" in
  "" | / | // | /.) printf 'FATAL: repo root resolved to %q\n' "$REPO_ROOT" >&2; exit 2 ;;
  /*) : ;;
  *) printf 'FATAL: repo root %q is relative\n' "$REPO_ROOT" >&2; exit 2 ;;
esac
WF="${DCAC_WF:-$REPO_ROOT/.github/workflows/scheduled-terraform-drift.yml}"
SCRIPT="${DCAC_SCRIPT:-$REPO_ROOT/scripts/check-deploy-channel-absent-prd-terraform.sh}"
for f in "$WF" "$SCRIPT"; do [[ -f "$f" ]] || { printf 'FATAL: missing %s\n' "$f" >&2; exit 2; }; done
command -v python3 >/dev/null || { printf 'FATAL: python3 not found\n' >&2; exit 2; }
python3 -c 'import yaml' 2>/dev/null || { printf 'FATAL: PyYAML is not importable (python3 -c "import yaml" failed); this guard parses the workflow structurally\n' >&2; exit 2; }

LOG="$(mktemp "$TMPDIR/dcac-guard3.XXXXXX")" || { printf 'FATAL: mktemp failed\n' >&2; exit 2; }
trap 'rm -f -- "$LOG"' EXIT

python3 - "$WF" "$SCRIPT" >"$LOG" 2>&1 <<'PY'
import copy, re, sys, yaml

wf_path, script_path = sys.argv[1], sys.argv[2]
JOB = "deploy-channel-absent-check"
SOLE = "sole-copy-protection-check"
PROBE_RUN = "bash scripts/check-deploy-channel-absent-prd-terraform.sh"
PROBE_NAME = "Check the deploy-channel names stay out of prd_terraform"
TOKEN_EXPR = "secrets.DOPPLER_TOKEN"
IF_PROBE = "${{ !cancelled() && steps.doppler_cli.outcome == 'success' }}"
IF_FINDING = "always() && steps.probe.outputs.verdict == 'present'"
IF_CNP = "always() && steps.probe.outputs.verdict != 'clean' && steps.probe.outputs.verdict != 'present'"
IF_CLEAR = "always() && steps.probe.outputs.verdict == 'clean'"
EMAIL_TERMS = ("steps.probe.outputs.verdict == 'present'", "steps.file_cnp.outputs.created == 'true'",
               "steps.file_finding.outcome == 'failure'", "steps.file_cnp.outcome == 'failure'", "steps.clear.outcome == 'failure'")
CREATED_LINE = 'echo "created=true" >> "$GITHUB_OUTPUT"'
CLEAR_CNP_BRANCH = re.compile(r'if \[\[ "\$T" == "\$CNP" \]\]; then\n(.*?)\n[ \t]*else\n', re.S)
CLOSE = re.compile(r"\bgh issue close\b")
STATE_CLOSE = re.compile(r"state=closed|-f\s+state=")
CLEAR_FINDING_BRANCH = re.compile(r'if \[\[ "\$T" == "\$CNP" \]\]; then\n.*?\n[ \t]*else\n(.*?)\n[ \t]*fi\n[ \t]*done', re.S)
DEDUPE_TEST = re.compile(r'==\s*\*"([^"]+)"\*')
FINDING_COMMENT = re.compile(r'gh issue comment\s+"\$N"\s+--body\s+"([^"]*)"')
BOT_ONLY = 'map(select(.author.login == "github-actions"'

PASSES = FAILS = ROWS = 0
def ok(m):
    global PASSES; PASSES += 1; print("  pass: " + m)
def bad(m):
    global FAILS; FAILS += 1; print("  FAIL: " + m)
def row(m):
    global ROWS; ROWS += 1; print("-- " + m)

def norm(s):
    return re.sub(r"\s+", " ", str(s or "")).strip()

def strings(x):
    """Every string leaf AND key of a YAML subtree."""
    if isinstance(x, str):
        yield x
    elif isinstance(x, dict):
        for k, v in x.items():
            yield str(k)
            yield from strings(v)
    elif isinstance(x, list):
        for v in x:
            yield from strings(v)

def on_keys(wf):
    on = wf.get("on", wf.get(True))
    if isinstance(on, str):
        return {on}
    if isinstance(on, list):
        return set(on)
    if isinstance(on, dict):
        return set(on.keys())
    return set()

def step_by_id(job, sid):
    hits = [s for s in (job.get("steps") or []) if isinstance(s, dict) and s.get("id") == sid]
    return hits[0] if len(hits) == 1 else None

def script_code(text):
    return [l for l in text.splitlines() if not l.lstrip().startswith("#")]

def emit_body_range(lines):
    """Index range (start, end) of the emit() function body, closed by a column-0 `}`."""
    start = next((i for i, l in enumerate(lines) if re.match(r"^emit\(\)\s*\{\s*$", l)), None)
    if start is None:
        return None
    end = next((i for i in range(start + 1, len(lines)) if lines[i] == "}"), None)
    return None if end is None else (start, end)

def check(wf, script_text):
    v = []
    if not isinstance(wf, dict):
        return [("job-missing", "the workflow is not a mapping")]
    # Row 1: outside pull_request -- the trigger set is exactly workflow_dispatch.
    keys = on_keys(wf)
    if keys != {"workflow_dispatch"}:
        v.append(("on-keys", "on: is %s, want exactly {workflow_dispatch}" % sorted(map(str, keys))))
    # Workflow-level env/defaults must not carry the token or an xtrace shell.
    if any(TOKEN_EXPR in s for s in strings(wf.get("env") or {})):
        v.append(("token-binding", "the workflow-level env: binds the token"))
    jobs = wf.get("jobs") if isinstance(wf.get("jobs"), dict) else {}
    job = jobs.get(JOB)
    # Row 3: dispatch -- a missing job is a FAIL, never a skip.
    if not isinstance(job, dict):
        v.append(("job-missing", "job %s not found" % JOB))
        return v
    if "name" in job and job["name"] != JOB:
        v.append(("job-missing", "job name %r differs from its id (the log probe looks the job up by exact name)" % job["name"]))
    if norm(job.get("if")) != "github.ref == 'refs/heads/main'":
        v.append(("job-gate", "job if: is %r, want github.ref == 'refs/heads/main'" % job.get("if")))
    if "environment" in job:
        v.append(("job-gate", "the job declares an environment:"))
    steps = [s for s in (job.get("steps") or []) if isinstance(s, dict)]
    # Row 2/2b: exactly one token binding in the whole job, at the probe step's env.
    sites = []
    for k, val in job.items():
        if k == "steps":
            continue
        for s in strings({k: val}):
            if TOKEN_EXPR in s:
                sites.append("job-level " + k)
    for i, st in enumerate(steps):
        for k, val in st.items():
            for s in strings({k: val}):
                if TOKEN_EXPR in s:
                    sites.append("step %d (%s) %s" % (i, st.get("id") or st.get("name") or "?", k))
    probe = step_by_id(job, "probe")
    want_site = None
    if probe is not None:
        want_site = "step %d (probe) env" % steps.index(probe)
    if probe is None:
        v.append(("probe", "no single step with id: probe"))
    if sites != [want_site] or probe is None or norm((probe.get("env") or {}).get("DOPPLER_TOKEN")) != "${{ secrets.DOPPLER_TOKEN }}":
        v.append(("token-binding", "token bound at %s, want exactly [%s]" % (sites, want_site)))
    if probe is not None:
        if norm(probe.get("run")) != PROBE_RUN:
            v.append(("probe", "probe run: is %r, want %r" % (probe.get("run"), PROBE_RUN)))
        if probe.get("name") != PROBE_NAME:
            v.append(("probe", "probe name is %r, want %r (the log probe resolves the step by this name)" % (probe.get("name"), PROBE_NAME)))
        if norm(probe.get("if")) != IF_PROBE:
            v.append(("probe", "probe if: is %r" % probe.get("if")))
        if set((probe.get("env") or {}).keys()) != {"DOPPLER_TOKEN"}:
            v.append(("probe", "probe env keys are %s, want exactly DOPPLER_TOKEN" % sorted((probe.get("env") or {}).keys())))
    # Row 2c: no other route for the token or its output.
    for i, st in enumerate(steps):
        txt = "\n".join(strings(st))
        for tok in ("GITHUB_ENV", "GITHUB_STEP_SUMMARY"):
            if re.search(r"\b%s\b" % tok, txt):
                v.append(("leak-route", "step %d writes %s" % (i, tok)))
        uses = str(st.get("uses") or "")
        if uses.startswith(("actions/upload-artifact", "actions/cache")):
            v.append(("leak-route", "step %d uses %s" % (i, uses)))
        if "shell" in st:
            v.append(("leak-route", "step %d sets shell: %r (the default bash -e {0} is the only shape the log probe allowlists)" % (i, st["shell"])))
        run = str(st.get("run") or "")
        if re.search(r"(^|[\s;&|])(bash|sh)\s+-[a-z]*x", run) or re.search(r"\bset\s+(-[a-z]*x|-o\s+xtrace)", run):
            v.append(("leak-route", "step %d runs with xtrace" % i))
    for scope in (job.get("defaults"), wf.get("defaults")):
        if scope and "shell" in str(scope):
            v.append(("leak-route", "a defaults: block sets a shell"))
    # Row 2e: no ${{ }} inside any run: of the job (outputs reach the filers through env:).
    for i, st in enumerate(steps):
        if "${{" in str(st.get("run") or ""):
            v.append(("expr-in-run", "step %d has an expression inside run:" % i))
    # Row 4: the Doppler CLI install is byte-identical to the sole-copy job's.
    sole = jobs.get(SOLE)
    mine = step_by_id(job, "doppler_cli")
    theirs = step_by_id(sole, "doppler_cli") if isinstance(sole, dict) else None
    if mine is None or theirs is None or mine != theirs:
        v.append(("doppler-pin", "the Install Doppler CLI (pinned) step differs from %s's" % SOLE))
    # Row 5: reporters key on the verdict; the could-not-perform filer is the complement.
    for sid, want, kind in (("file_finding", IF_FINDING, "finding-if"), ("file_cnp", IF_CNP, "cnp-complement"),
                            ("clear", IF_CLEAR, "clear-if")):
        st = step_by_id(job, sid)
        if st is None or norm(st.get("if")) != want:
            v.append((kind, "step %s if: is %r, want %r" % (sid, None if st is None else st.get("if"), want)))
        elif not any("steps.probe.outputs.verdict" in s for s in strings(st.get("env") or {})):
            v.append((kind, "step %s does not receive the verdict through env:" % sid))
    gate = step_by_id(job, "gate")
    if gate is None or norm(gate.get("if")) != "always()" or steps[-1] is not gate:
        v.append(("gate", "the final step is not the always() gate"))
    # Row 5b: the gate's case statement -- `clean` is the only arm without `exit 1`, and a `*` arm exists.
    grun = str((gate or {}).get("run") or "")
    cm = re.search(r"\bcase\b.*?\bin\b(.*)\besac\b", grun, re.S)
    arms = []
    for chunk in (cm.group(1).split(";;") if cm else []):
        chunk = chunk.strip()
        if chunk:
            pat, _, body = chunk.partition(")")
            arms.append((pat.strip(), body))
    pats = [a for a, _ in arms]
    wrong = [a for a, b in arms if (a == "clean") == bool(re.search(r"\bexit 1\b", b))]
    if pats.count("clean") != 1 or "*" not in pats or wrong:
        v.append(("gate-arms", "gate arms %s; arms on the wrong side of exit 1: %s" % (pats, wrong)))
    # Row 5c: the clear step closes only the could-not-read issue.
    crun = str((step_by_id(job, "clear") or {}).get("run") or "")
    br = CLEAR_CNP_BRANCH.search(crun)
    if len(CLOSE.findall(crun)) != 1 or br is None or len(CLOSE.findall(br.group(1))) != 1:
        v.append(("clear-close", "gh issue close appears %d time(s) in the clear step, %s inside the could-not-read branch"
                  % (len(CLOSE.findall(crun)), "none" if br is None else len(CLOSE.findall(br.group(1))))))
    if STATE_CLOSE.search(crun):
        v.append(("clear-close", "the clear step writes state=closed through the API"))
    # Row 5e: the finding-issue note is deduped on a marker that its own comment body carries, from bot comments only.
    fb = CLEAR_FINDING_BRANCH.search(crun)
    fbt = fb.group(1) if fb else ""
    dm = DEDUPE_TEST.search(fbt)
    fc = FINDING_COMMENT.search(fbt)
    if fb is None or dm is None or fc is None or dm.group(1) not in fc.group(1):
        v.append(("clear-dedupe", "the finding branch's dedupe marker %r is not in its comment body %r"
                  % (dm and dm.group(1), fc and fc.group(1))))
    elif BOT_ONLY not in fbt:
        v.append(("clear-dedupe", "the finding branch's dedupe reads comments that are not the bot's"))
    # Row 5d: created=true only on the could-not-perform filer's successful create path (its last line).
    clines = [l.strip() for l in str((step_by_id(job, "file_cnp") or {}).get("run") or "").splitlines() if l.strip()]
    if sum("created=true" in l for l in clines) != 1 or not clines or clines[-1] != CREATED_LINE:
        v.append(("cnp-created", "file_cnp does not write created=true exactly once, as its last line"))
    # Row 7: the email fires when any filer or the clear step fails.
    em = step_by_id(job, "notify")
    if em is None or str(em.get("uses") or "") != "./.github/actions/notify-ops-email":
        v.append(("email", "no notify step using ./.github/actions/notify-ops-email"))
    else:
        cond = norm(em.get("if"))
        missing = [t for t in EMAIL_TERMS if t not in cond]
        if missing or not cond.startswith("always()"):
            v.append(("email", "the email if: lacks %s" % missing))
    # Job ceiling above the sum of step bounds.
    bounds = [int(s.get("timeout-minutes") or 0) for s in steps]
    if not isinstance(job.get("timeout-minutes"), int) or job["timeout-minutes"] <= sum(bounds):
        v.append(("timeouts", "job timeout-minutes %r is not above the sum of the step bounds %d" % (job.get("timeout-minutes"), sum(bounds))))
    # Row 2d / 6: the script's static shape.
    code = script_code(script_text)
    for l in code:
        if re.search(r"--token\b|\bdoppler\s+(login|configure|setup)\b", l):
            v.append(("script-auth", "script line %r authenticates the CLI another way" % l.strip()))
        if re.search(r"^\s*set\s+(-[a-z]*x|-o\s+xtrace)\b|\bbash\s+-[a-z]*x\b", l):
            v.append(("printer", "script line %r enables xtrace" % l.strip()))
    # Row 6b: the prologue order and jq's environment.
    nb = [l.strip() for l in code if l.strip()]
    sx = nb.index("set +x") if "set +x" in nb else None
    if sx is None or sx + 1 >= len(nb) or nb[sx + 1] != "exec 2>/dev/null":
        v.append(("stderr-closed", "the line right after `set +x` is not `exec 2>/dev/null`"))
    lc = next((i for i, l in enumerate(nb) if l == "export LC_ALL=C"), None)
    fold = next((i for i, l in enumerate(nb) if "^^}" in l), None)
    if lc is None or fold is None or lc > fold:
        v.append(("locale", "`export LC_ALL=C` (line %s) does not precede the first ^^ case fold (line %s)" % (lc, fold)))
    jql = [l for l in nb if re.search(r"(^|[\s|;&(])jq\b", l)]
    if not jql or any("env -u DOPPLER_TOKEN jq " not in l for l in jql):
        v.append(("jq-env", "a jq call is not `env -u DOPPLER_TOKEN jq`: %r" % jql))
    rng = emit_body_range(code)
    if rng is None:
        v.append(("printer", "no emit() printer function"))
    else:
        for i, l in enumerate(code):
            if rng[0] < i < rng[1]:
                continue
            if re.search(r"(^|[\s;&|({])(echo|printf|cat|printenv|tee)\b", l) or re.search(r"GITHUB_OUTPUT\"?\s*$|>>\s*\"?\$\{?GITHUB_OUTPUT", l):
                v.append(("printer", "script line %r prints outside emit()" % l.strip()))
    return v

wf_text = open(wf_path, encoding="utf-8").read()
script_text = open(script_path, encoding="utf-8").read()
WF0 = yaml.safe_load(wf_text)

# ── Must-PASS control ────────────────────────────────────────────────────────────────────────────────────
row("control: the pristine workflow and script")
v0 = check(WF0, script_text)
if v0:
    for k, d in v0:
        bad("control: %s -- %s" % (k, d))
else:
    ok("control: no violation on the pristine workflow and script")
try:
    job0 = WF0["jobs"][JOB]
    found = [st.get("name") for st in job0["steps"] if TOKEN_EXPR in "\n".join(strings(st))]
    if found == [PROBE_NAME]:
        ok("control: the single token binding was located at step %r" % found[0])
    else:
        bad("control: token-binding steps located: %r" % found)
except Exception as e:  # noqa: BLE001 -- a missing job is reported, never a crash
    bad("control: could not locate the job's token binding (%s)" % type(e).__name__)

def mrow(label, kind, mutate, script_mutate=None):
    row(label)
    wf = copy.deepcopy(WF0)
    st = script_text
    try:
        mutate(wf)
        if script_mutate:
            st = script_mutate(st)
    except Exception as e:  # noqa: BLE001
        bad("%s: the mutation could not be applied (%s: %s) -- the row is broken, not killed" % (label, type(e).__name__, e))
        return
    if wf == WF0 and st == script_text:
        bad("%s: the edit did not land -- the row is broken, not killed" % label)
        return
    kinds = [k for k, _ in check(wf, st)]
    if kind in kinds:
        ok("%s: RED with kind %s" % (label, kind))
    else:
        bad("%s: mutant survived (kinds reported: %s, want %s)" % (label, kinds, kind))

def J(wf):
    return wf["jobs"][JOB]
def S(wf, sid):
    return step_by_id(J(wf), sid)
def onmap(wf):
    key = "on" if "on" in wf else True
    if not isinstance(wf[key], dict):
        wf[key] = {wf[key]: None}
    return wf[key]

# Row 1
for trig in ("pull_request", "pull_request_target", "push", "schedule", "workflow_run"):
    mrow("R1 add %s to on:" % trig, "on-keys", lambda wf, t=trig: onmap(wf).__setitem__(t, None))
# Row 2 / 2b
def second_binding(wf):
    S(wf, "file_finding").setdefault("env", {})["DOPPLER_TOKEN"] = "${{ secrets.DOPPLER_TOKEN }}"
mrow("R2 bind the token in a second step (after the probe)", "token-binding", second_binding)
mrow("R2b bind the token in the job-level env:", "token-binding",
     lambda wf: J(wf).setdefault("env", {}).__setitem__("DOPPLER_TOKEN", "${{ secrets.DOPPLER_TOKEN }}"))
mrow("R2b bind the token in the workflow-level env:", "token-binding",
     lambda wf: wf.setdefault("env", {}).__setitem__("DOPPLER_TOKEN", "${{ secrets.DOPPLER_TOKEN }}"))
mrow("R2b pass the token through a step's with:", "token-binding",
     lambda wf: S(wf, "notify").setdefault("with", {}).__setitem__("token", "${{ secrets.DOPPLER_TOKEN }}"))
mrow("R2b move the probe binding to a differently named env key", "token-binding",
     lambda wf: S(wf, "probe")["env"].__setitem__("DOPPLER_TOKEN", "${{ secrets.OTHER_TOKEN }}"))
# Row 2c
mrow("R2c write GITHUB_ENV in the probe step", "leak-route",
     lambda wf: S(wf, "probe").__setitem__("run", PROBE_RUN + ' | tee -a "$GITHUB_ENV"'))
mrow("R2c write GITHUB_STEP_SUMMARY in a filer", "leak-route",
     lambda wf: S(wf, "file_finding").__setitem__("run", S(wf, "file_finding")["run"] + '\necho x >> "$GITHUB_STEP_SUMMARY"\n'))
mrow("R2c add an upload-artifact step", "leak-route",
     lambda wf: J(wf)["steps"].insert(3, {"uses": "actions/upload-artifact@v4", "with": {"path": "/tmp"}}))
mrow("R2c add an actions/cache step", "leak-route",
     lambda wf: J(wf)["steps"].insert(3, {"uses": "actions/cache@v4", "with": {"path": "/tmp", "key": "k"}}))
mrow("R2c shell: bash -x {0} on the probe", "leak-route", lambda wf: S(wf, "probe").__setitem__("shell", "bash -x {0}"))
mrow("R2c bash -x on the probe's run line", "leak-route",
     lambda wf: S(wf, "probe").__setitem__("run", PROBE_RUN.replace("bash ", "bash -x ")))
mrow("R2c a job defaults: shell", "leak-route",
     lambda wf: J(wf).__setitem__("defaults", {"run": {"shell": "bash -x {0}"}}))
# Row 2d
mrow("R2d --token on the CLI call", "script-auth", lambda wf: None,
     lambda s: s.replace("doppler secrets --only-names", 'doppler secrets --token "$DOPPLER_TOKEN" --only-names', 1))
mrow("R2d doppler login in the script", "script-auth", lambda wf: None,
     lambda s: s.replace("\nset -uo pipefail\n", "\nset -uo pipefail\ndoppler login --yes\n", 1))
mrow("R2d doppler configure in the script", "script-auth", lambda wf: None,
     lambda s: s.replace("\nset -uo pipefail\n", "\nset -uo pipefail\ndoppler configure set token x\n", 1))
# Row 2e
mrow("R2e the matched output inlined into a filer's run:", "expr-in-run",
     lambda wf: S(wf, "file_finding").__setitem__("run", 'MATCHED="${{ steps.probe.outputs.matched }}"\n' + S(wf, "file_finding")["run"]))
mrow("R2e the verdict inlined into the gate's run:", "expr-in-run",
     lambda wf: S(wf, "gate").__setitem__("run", 'VERDICT="${{ steps.probe.outputs.verdict }}"\n' + S(wf, "gate")["run"]))
# Row 3
def rename_job(wf):
    wf["jobs"]["deploy-channel-absent-check-renamed"] = wf["jobs"].pop(JOB)
mrow("R3 rename the job id", "job-missing", rename_job)
mrow("R3 give the job a display name", "job-missing", lambda wf: J(wf).__setitem__("name", "Deploy channel check"))
mrow("R3 drop the main-only gate", "job-gate", lambda wf: J(wf).pop("if"))
mrow("R3 add environment:", "job-gate", lambda wf: J(wf).__setitem__("environment", "infra-privileged"))
mrow("R3 drop the probe step id", "probe", lambda wf: S(wf, "probe").pop("id"))
mrow("R3 rename the probe step", "probe", lambda wf: S(wf, "probe").__setitem__("name", "Probe"))
# Row 4
mrow("R4 change the pinned Doppler version", "doppler-pin",
     lambda wf: S(wf, "doppler_cli")["env"].__setitem__("DOPPLER_CLI_VERSION", "3.75.4"))
mrow("R4 change the pinned Doppler sha256", "doppler-pin",
     lambda wf: S(wf, "doppler_cli")["env"].__setitem__("DOPPLER_CLI_SHA256", "0" * 64))
# Row 5
mrow("R5 the could-not-perform filer keyed on == could-not-read (an empty verdict no longer files)", "cnp-complement",
     lambda wf: S(wf, "file_cnp").__setitem__("if", "always() && steps.probe.outputs.verdict == 'could-not-read'"))
mrow("R5 the finding filer loses always()", "finding-if",
     lambda wf: S(wf, "file_finding").__setitem__("if", "steps.probe.outputs.verdict == 'present'"))
mrow("R5 the clear step keyed on an empty verdict", "clear-if",
     lambda wf: S(wf, "clear").__setitem__("if", "always() && steps.probe.outputs.verdict != 'present'"))
mrow("R5 the gate is not the last step", "gate",
     lambda wf: J(wf)["steps"].append({"name": "after", "run": "true"}))
mrow("R5 the finding filer stops receiving the verdict through env:", "finding-if",
     lambda wf: S(wf, "file_finding")["env"].pop("VERDICT"))
# Row 5b: the gate arms
mrow("R5b the gate gains a second arm without exit 1", "gate-arms",
     lambda wf: S(wf, "gate").__setitem__("run", S(wf, "gate")["run"].replace("\n  *)\n", "\n  present) echo ok ;;\n  *)\n", 1)))
mrow("R5b the gate's * arm exits 0", "gate-arms",
     lambda wf: S(wf, "gate").__setitem__("run", S(wf, "gate")["run"].replace("    exit 1 ;;", "    exit 0 ;;", 1)))
# Row 5c: the clear step's close
mrow("R5c the clear step also closes the finding issue", "clear-close",
     lambda wf: S(wf, "clear").__setitem__("run", S(wf, "clear")["run"].replace(
         '; then failed=1; fi\n    fi\n  done', '; then failed=1; fi\n      gh issue close "$N"\n    fi\n  done', 1)))
mrow("R5c the close moves out of the could-not-read branch", "clear-close",
     lambda wf: S(wf, "clear").__setitem__("run", S(wf, "clear")["run"].replace(
         '      if ! gh issue close "$N"; then failed=1; fi\n', '', 1).replace('    fi\n  done\ndone', '    fi\n    gh issue close "$N"\n  done\ndone', 1)))
mrow("R5c the clear step closes the finding issue through the API (state=closed)", "clear-close",
     lambda wf: S(wf, "clear").__setitem__("run", S(wf, "clear")["run"].replace(
         '; then failed=1; fi\n    fi\n  done', '; then failed=1; fi\n      gh api -X PATCH "repos/${GH_REPO}/issues/${N}" -f state=closed\n    fi\n  done', 1)))
# Row 5e: the clear step's finding-issue dedupe
mrow("R5e delete the clear step's dedupe test", "clear-dedupe",
     lambda wf: S(wf, "clear").__setitem__("run", re.sub(
         r'[ \t]*if \[\[ "\$LAST" == \*"[^"]+"\* \]\]; then\n.*?\n[ \t]*fi\n', '', S(wf, "clear")["run"], count=1, flags=re.S)))
mrow("R5e the finding-issue comment body stops carrying the dedupe marker", "clear-dedupe",
     lambda wf: S(wf, "clear").__setitem__("run", S(wf, "clear")["run"].replace(
         '--body "name no longer present in run', '--body "clean in run', 1)))
mrow("R5e the dedupe reads every comment, not only the bot's", "clear-dedupe",
     lambda wf: S(wf, "clear").__setitem__("run", re.sub(r"\.comments \| map\(select\([^']*?\)\) \| last", ".comments | last", S(wf, "clear")["run"], count=1)))
# Row 5d: created=true
mrow("R5d created=true is also written on the comment path", "cnp-created",
     lambda wf: S(wf, "file_cnp").__setitem__("run", S(wf, "file_cnp")["run"].replace(
         'echo "Commented on #${EXISTING}."', 'echo "Commented on #${EXISTING}."\n    ' + CREATED_LINE, 1)))
mrow("R5d created=true is dropped", "cnp-created",
     lambda wf: S(wf, "file_cnp").__setitem__("run", S(wf, "file_cnp")["run"].replace(CREATED_LINE + "\n", "", 1)))
# Row 6
mrow("R6 set -x in the script", "printer", lambda wf: None,
     lambda s: s.replace("\nset -uo pipefail\n", "\nset -uo pipefail\nset -x\n", 1))
PS_LINE = 'ps=("${PIPESTATUS[@]}")\n'
mrow("R6 an echo outside emit()", "printer", lambda wf: None,
     lambda s: s.replace(PS_LINE, PS_LINE + 'echo "$first"\n', 1))
mrow("R6 a printf outside emit()", "printer", lambda wf: None,
     lambda s: s.replace(PS_LINE, PS_LINE + 'printf "%s\\n" "${ps[@]}"\n', 1))
mrow("R6 cat of the key file", "printer", lambda wf: None,
     lambda s: s.replace(PS_LINE, PS_LINE + 'cat "$KEYS" >&2\n', 1))
# Row 6b
mrow("R6b a line between `set +x` and `exec 2>/dev/null`", "stderr-closed", lambda wf: None,
     lambda s: s.replace("set +x\nexec 2>/dev/null\n", "set +x\nunset BASH_ENV ENV\nexec 2>/dev/null\n", 1))
mrow("R6b `export LC_ALL=C` moved below the first ^^ case fold", "locale", lambda wf: None,
     lambda s: s.replace("export LC_ALL=C\n", "", 1).replace(
         '\nif [[ "${1:-}" == "--vocabulary" ]]; then\n', '\nexport LC_ALL=C\nif [[ "${1:-}" == "--vocabulary" ]]; then\n', 1))
mrow("R6b jq runs with the token in its environment", "jq-env", lambda wf: None,
     lambda s: s.replace("env -u DOPPLER_TOKEN jq", "jq", 1))
# Row 7
mrow("R7 drop the file_finding failure term from the email if:", "email",
     lambda wf: S(wf, "notify").__setitem__("if", S(wf, "notify")["if"].replace("steps.file_finding.outcome == 'failure'", "false")))
mrow("R7 drop the present-verdict term from the email if: (R-Q1)", "email",
     lambda wf: S(wf, "notify").__setitem__("if", S(wf, "notify")["if"].replace("steps.probe.outputs.verdict == 'present'", "false")))
mrow("R7 drop the could-not-read created term from the email if: (R-Q2)", "email",
     lambda wf: S(wf, "notify").__setitem__("if", S(wf, "notify")["if"].replace("steps.file_cnp.outputs.created == 'true'", "false")))
mrow("R7 remove the email step", "email",
     lambda wf: J(wf)["steps"].remove(S(wf, "notify")))
# Ceiling
mrow("ceiling: job timeout at the sum of the step bounds", "timeouts",
     lambda wf: J(wf).__setitem__("timeout-minutes", sum(int(s.get("timeout-minutes") or 0) for s in J(wf)["steps"])))

# Harness control: a non-mapping document is a FAIL kind, not a crash.
row("H: a non-mapping workflow document")
if [k for k, _ in check(None, script_text)] == ["job-missing"]:
    ok("H: a non-mapping document reports job-missing")
else:
    bad("H: a non-mapping document did not report job-missing")

print("=== Results: %d passed, %d failed ===" % (PASSES, FAILS))
print("ROWS %d" % ROWS)
PY
prc=$?
cat "$LOG"
np="$(grep -c '^  pass: ' "$LOG")"
nf="$(grep -c '^  FAIL: ' "$LOG")"
rows="$(sed -n 's/^ROWS \([0-9][0-9]*\)$/\1/p' "$LOG")"
if [[ "$prc" != "0" ]]; then printf 'FATAL: the python guard exited %s\n' "$prc" >&2; exit 1; fi
if [[ ! "$rows" =~ ^[0-9]+$ ]] || (( rows < ROW_FLOOR )); then
  printf 'FATAL: only %s rows dispatched; floor %s\n' "${rows:-0}" "$ROW_FLOOR" >&2
  exit 1
fi
if (( np + nf < ASSERT_FLOOR )); then
  printf 'FATAL: only %s assertions ran; floor %s\n' "$((np + nf))" "$ASSERT_FLOOR" >&2
  exit 1
fi
if (( nf > 0 )); then exit 1; fi
exit 0
