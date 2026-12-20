#!/usr/bin/env bash
# Structural pins for the three single-job, step-gated required checks
# (#14320; ADR-032 `## Amendment — 2026-12-18 (#14320)`):
#
#   .github/workflows/apply-sentry-infra.yml    job sentry-destroy-required
#   .github/workflows/apply-rundevoo-infra.yml  job rundevoo-destroy-required
#   .github/workflows/vendor-pin-verify.yml     job vendor-pin-required
#
# Each job is: one checkout -> detect step `id: filter` -> heavy steps guarded on
# the changed flag, the last one `id: gate` -> a final `if: always()` verdict
# step that runs scripts/<x>-gate-verdict.sh under `env -i`. The verdict binds
# the flag, so a guard that skips the heavy steps on a changed surface reds.
# These pins keep that shape from eroding one edit at a time.
#
# Pins are EXACT EQUALITY over closed sets (CTO D8b), never substring checks:
# a substring predicate passes `always() || <guard>`, a partly wrapped
# `${{ x }} == 'true'`, a `|| 'false'` on the verdict flag, or an unguarded
# step after `gate`. The loader raises on a duplicate YAML key (PyYAML
# otherwise keeps the last value silently). An executed row (E-row) runs each
# verdict step's real `run:` line, with a `|| true` control that proves it ran;
# a D-row runs each detect step's real `run:` with a stub grep (rc 2/1/0).
# An in-suite mutation self-test proves each text pin can go red, and a
# control per executed row (E: `|| true`; D: a clamp after the rc capture)
# proves the executed rows discriminate. A census
# (k) over EVERY workflow file proves each required context is posted by
# exactly one job tree-wide (a second, skipped job with the same check name
# would read as passing). report() is itself driven once before any row and
# the run aborts unless it counted exactly one pass and one fail.
#
# Offline: PyYAML + bash only. No network, no git.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 -I - "$REPO_ROOT" <<'PYEOF'
import copy, glob, os, re, subprocess, sys, tempfile
import yaml

ROOT = sys.argv[1]
AMEND = "[ADR-032 2026-12-18 amendment, #14320]"
PASSES = 0
FAILS = 0


def report(ok, label, detail=""):
    global PASSES, FAILS
    if ok:
        PASSES += 1
        print(f"[ok] {label}")
    else:
        FAILS += 1
        print(f"[FAIL] {AMEND} {label} {detail}", file=sys.stderr)


def _instrument():
    """report() is the instrument every row goes through: prove it counts before trusting it."""
    global PASSES, FAILS
    import contextlib, io
    p0, f0 = PASSES, FAILS
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
        report(True, "instrument-pass")
        report(False, "instrument-fail")
    if (PASSES - p0, FAILS - f0) != (1, 1):
        sys.stderr.write("[FATAL] instrument self-test: report() did not count exactly one pass and one fail\n")
        sys.exit(1)
    PASSES, FAILS = p0, f0


_instrument()


# ── loader: a duplicate key is an error, not a silent last-wins ─────────────
class DupKeyLoader(yaml.SafeLoader):
    pass


def _construct_mapping(loader, node, deep=False):
    loader.flatten_mapping(node)
    seen = set()
    for key_node, _ in node.value:
        key = loader.construct_object(key_node, deep=deep)
        if key in seen:
            raise yaml.constructor.ConstructorError(
                None, None, f"duplicate key {key!r}", key_node.start_mark)
        seen.add(key)
    return yaml.SafeLoader.construct_mapping(loader, node, deep=deep)


DupKeyLoader.add_constructor(
    yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, _construct_mapping)


def load(text):
    return yaml.load(text, Loader=DupKeyLoader)


class NormError(Exception):
    pass


def norm_if(v):
    """Whole-wrapper-only normalization of an `if:` value."""
    if not isinstance(v, str):
        raise NormError(f"if: is not a string ({v!r}); `if: true` parses to a bool")
    m = re.fullmatch(r"\s*\$\{\{(.*)\}\}\s*", v, re.S)
    if m:
        v = m.group(1)
    if "${{" in v:
        raise NormError(f"if: {v!r} still holds a ${{{{ after whole-wrapper stripping "
                        "(a partly wrapped expression is a truthy string that always runs)")
    return " ".join(v.split())


PR_MG = "github.event_name == 'pull_request' || github.event_name == 'merge_group'"
PUSH_DISPATCH = "github.event_name == 'push' || github.event_name == 'workflow_dispatch'"
FETCH_DEPTH = "${{ github.event_name == 'pull_request' && '0' || '1' }}"
TRIGGERS = {"push", "pull_request", "merge_group", "workflow_dispatch"}
SECRETISH = re.compile(r"\$\{\{[^}]*\b(secrets\b|github\.token\b)|(?i:doppler)|GITHUB_TOKEN")


def verdict_run(script):
    return ('env -i PATH="$PATH" HOME="$HOME" GITHUB_STEP_SUMMARY="${GITHUB_STEP_SUMMARY:-}" '
            f'bash scripts/{script} "$DETECT_OUTCOME" "$HEAVY_OUTCOME" "$FLAG"')


CFGS = [
    dict(key="sentry", file="apply-sentry-infra.yml", job="sentry-destroy-required", flag="sentry",
         script="sentry-destroy-gate-verdict.sh", job_if=PR_MG,
         perms={"contents": "read", "actions": "read", "pull-requests": "read"},
         guard="github.event_name == 'pull_request' && steps.filter.outputs.sentry == 'true'",
         post_gate=["sweep", "upload", "verdict"],
         apply_group="terraform-apply-sentry-infra-${{ github.ref }}"),
    dict(key="rundevoo", file="apply-rundevoo-infra.yml", job="rundevoo-destroy-required", flag="rundevoo",
         script="rundevoo-destroy-gate-verdict.sh", job_if=PR_MG,
         perms={"contents": "read", "pull-requests": "read"},
         guard="github.event_name == 'pull_request' && steps.filter.outputs.rundevoo == 'true'",
         post_gate=["verdict"],
         apply_group="terraform-apply-rundevoo-infra-${{ github.ref }}"),
    dict(key="vendor", file="vendor-pin-verify.yml", job="vendor-pin-required", flag="vendor",
         script="vendor-pin-gate-verdict.sh", job_if=None,
         perms={"contents": "read"},
         guard="steps.filter.outputs.vendor == 'true'",
         post_gate=["verdict"],
         apply_group=None),
]
SWEEP_IF = "failure() && github.event_name == 'pull_request' && steps.filter.outputs.sentry == 'true'"
UPLOAD_IF = "failure() && steps.sweep.outcome == 'success'"


def verdict_env(flag):
    return {"DETECT_OUTCOME": "${{ steps.filter.outcome }}",
            "HEAVY_OUTCOME": "${{ steps.gate.outcome }}",
            "FLAG": "${{ steps.filter.outputs.%s }}" % flag}


def written_outputs(run):
    keys = set()
    for line in (run or "").split("\n"):
        if "GITHUB_OUTPUT" not in line:
            continue
        for m in re.finditer(r"""(?:printf\s+'|echo\s+")([A-Za-z_][A-Za-z0-9_]*)=""", line):
            keys.add(m.group(1))
    return keys


def check(doc, c):
    """Return a list of '(letter) message' strings; empty means the shape holds."""
    errs = []

    def e(letter, msg):
        errs.append(f"({letter}) {c['file']}: {msg}")

    def bail():
        # An early return must not let the letters it skipped report ok.
        have = {x[1] for x in errs}
        for letter in "abcdefghij":
            if letter not in have:
                e(letter, "not evaluated (an earlier structural failure stopped the check)")
        return errs

    jobs = doc.get("jobs") or {}
    job = jobs.get(c["job"])
    if not isinstance(job, dict):
        e("a", f"required job {c['job']!r} is missing")
        return bail()
    # (a) key == context, no name:, no needs:, event-literal if: (or none).
    if "name" in job:
        e("a", "the required job has a name: key (the job key IS the required context)")
    if "needs" in job:
        e("a", "the required job has needs: (a detector-derived skip would post green)")
    if c["job_if"] is None:
        if "if" in job:
            e("a", f"vendor-pin's required job must have no if: (got {job['if']!r})")
    else:
        try:
            got = norm_if(job.get("if"))
            if got != c["job_if"]:
                e("a", f"job if: {got!r} != {c['job_if']!r}")
        except NormError as x:
            e("a", f"job if: {x}")
    # (b) exact permissions, no environment.
    if job.get("permissions") != c["perms"]:
        e("b", f"permissions {job.get('permissions')!r} != {c['perms']!r}")
    if "environment" in job:
        e("b", "the required job declares environment:")
    if "concurrency" in job:
        e("i", "the required job declares concurrency: (pending-run eviction would land on the required context)")
    steps = job.get("steps") or []
    if not isinstance(steps, list) or not steps:
        e("c", "the required job has no steps")
        return bail()
    ids = [s.get("id") for s in steps]
    if ids.count("filter") != 1:
        e("d", f"want exactly one step id: filter, found {ids.count('filter')}")
        return bail()
    fi = ids.index("filter")
    # (c) exactly one checkout before filter.
    pre = steps[:fi]
    if len(pre) != 1 or not str(pre[0].get("uses", "")).startswith("actions/checkout@"):
        e("c", f"steps before filter must be exactly [checkout], got {[s.get('uses') or s.get('name') for s in pre]}")
    else:
        co = pre[0]
        if "if" in co:
            e("c", f"the checkout has an if: ({co['if']!r}); a skipped checkout leaves the gate with no tree")
        w = co.get("with") or {}
        if set(w) != {"fetch-depth", "persist-credentials"}:
            e("c", f"checkout with: keys {sorted(w)} != ['fetch-depth', 'persist-credentials']")
        if w.get("persist-credentials") is not False:
            e("c", f"checkout persist-credentials {w.get('persist-credentials')!r} != false (CTO D3)")
        if w.get("fetch-depth") != FETCH_DEPTH:
            e("c", f"checkout fetch-depth {w.get('fetch-depth')!r} != {FETCH_DEPTH!r} (the string '0', not a falsy 0)")
    # (d) detect step: no if:, exactly one output key == flag.
    flt = steps[fi]
    if "if" in flt:
        e("d", f"the detect step has an if: ({flt['if']!r})")
    outs = written_outputs(flt.get("run"))
    if outs != {c["flag"]}:
        e("d", f"the detect step writes outputs {sorted(outs)}; want exactly [{c['flag']!r}] (the key every guard and FLAG read)")
    # (d) the anchor grep fails closed: its rc is captured once, and rc>1 exits 1
    # before the rc==0 arm (a tool error must never read as "no match" -> flag=false).
    lines = [ln.strip() for ln in str(flt.get("run") or "").splitlines()
             if ln.strip() and not ln.strip().startswith("#")]
    caps = [i for i, ln in enumerate(lines) if ln.endswith("|| grep_rc=$?")]
    if lines.count("grep_rc=0") != 1 or len(caps) != 1:
        e("d", "the anchor grep's exit code is not captured exactly once with `|| grep_rc=$?`")
    elif not (lines[caps[0]] == "|| grep_rc=$?" and caps[0] > 0
              and lines[caps[0] - 1].startswith("grep -qE '^(")
              and lines[caps[0] - 1].endswith('<<<"$CHANGED" \\')):
        e("d", "`|| grep_rc=$?` is not the continuation of the `grep -qE '^(...)' <<<\"$CHANGED\"` anchor grep")
    elif lines.count("if (( grep_rc > 1 )); then") != 1 or lines.count("elif (( grep_rc == 0 )); then") != 1:
        e("d", "the anchor grep lacks exactly one rc>1 arm and one rc==0 arm")
    else:
        k = lines.index("if (( grep_rc > 1 )); then")
        z = lines.index("elif (( grep_rc == 0 )); then")
        if not (k < z and "exit 1" in lines[k + 1:z]):
            e("d", "the anchor grep's rc>1 arm does not `exit 1` (fail closed) before the rc==0 arm")
    # (f) exactly one gate; closed tail after it.
    if ids.count("gate") != 1:
        e("f", f"want exactly one step id: gate, found {ids.count('gate')}")
        return bail()
    gi = ids.index("gate")
    if gi <= fi:
        e("f", "the gate step sits before the detect step")
        return bail()
    tail = steps[gi + 1:]
    kinds = []
    for idx, s in enumerate(tail):
        if idx == len(tail) - 1:
            kinds.append("verdict")
        elif s.get("id") == "sweep":
            kinds.append("sweep")
        elif str(s.get("uses", "")).startswith("actions/upload-artifact@"):
            kinds.append("upload")
        else:
            kinds.append(f"other:{s.get('name') or s.get('uses') or s.get('id')}")
    if kinds != c["post_gate"]:
        e("f", f"steps after gate are {kinds}; want exactly {c['post_gate']}")
    # (e) every step strictly between filter and the verdict: exact guard.
    for s in steps[fi + 1:len(steps) - 1]:
        label = s.get("name") or s.get("uses") or s.get("id")
        if c["key"] == "sentry" and s.get("id") == "sweep":
            want = SWEEP_IF
        elif c["key"] == "sentry" and str(s.get("uses", "")).startswith("actions/upload-artifact@"):
            want = UPLOAD_IF
        else:
            want = c["guard"]
        try:
            got = norm_if(s.get("if"))
        except NormError as x:
            e("e", f"step {label!r}: {x}")
            continue
        if got != want:
            e("e", f"step {label!r} if: {got!r} != {want!r}")
    # (g) the verdict step.
    v = steps[-1]
    if set(v) != {"name", "if", "env", "run"}:
        e("g", f"verdict step keys {sorted(v)} != ['env', 'if', 'name', 'run']")
    try:
        if norm_if(v.get("if")) != "always()":
            e("g", f"verdict if: {v.get('if')!r} != 'always()'")
    except NormError as x:
        e("g", f"verdict if: {x}")
    if v.get("env") != verdict_env(c["flag"]):
        e("g", f"verdict env {v.get('env')!r} != {verdict_env(c['flag'])!r}")
    if v.get("run") != verdict_run(c["script"]):
        e("g", f"verdict run {v.get('run')!r} != {verdict_run(c['script'])!r}")
    # (h) no continue-on-error, no shell on gate/verdict, no defaults, no env hooks.
    for s in steps:
        if "continue-on-error" in s:
            e("h", f"step {s.get('name') or s.get('id')!r} has continue-on-error")
    for s in (steps[gi], v):
        if "shell" in s:
            e("h", f"step {s.get('name') or s.get('id')!r} declares shell:")
    if "continue-on-error" in job:
        e("h", "the required job has continue-on-error")
    if "defaults" in doc:
        e("h", "workflow-level defaults:")
    if "defaults" in job:
        e("h", "job-level defaults:")
    for where, env in (("workflow", doc.get("env") or {}), ("job", job.get("env") or {})):
        for k, val in env.items():
            if k in ("BASH_ENV", "ENV", "SHELLOPTS"):
                e("h", f"{where}-level env sets {k}")
            if SECRETISH.search(str(val)):
                e("h", f"{where}-level env {k} carries a secret/token reference (it would reach checkout and detect)")
    # (i) no top-level concurrency; apply-scoped group; gated preflight.
    if "concurrency" in doc:
        e("i", "workflow-level concurrency: is back (a job-level group with the same name self-deadlocks)")
    if c["apply_group"] is not None:
        ap = jobs.get("apply") or {}
        want = {"group": c["apply_group"], "cancel-in-progress": False}
        if ap.get("concurrency") != want:
            e("i", f"jobs.apply.concurrency {ap.get('concurrency')!r} != {want!r}")
        try:
            if norm_if((jobs.get("preflight") or {}).get("if")) != PUSH_DISPATCH:
                e("i", f"jobs.preflight.if != {PUSH_DISPATCH!r}")
        except NormError as x:
            e("i", f"jobs.preflight.if: {x}")
    else:
        for jn, j in jobs.items():
            if isinstance(j, dict) and "concurrency" in j:
                e("i", f"job {jn!r} declares concurrency: (CTO F3: no group anywhere in vendor-pin)")
    # (j) trigger event keys (never the paths: lists).
    on = doc.get("on", doc.get(True))
    keys = set(on) if isinstance(on, dict) else set()
    if keys != TRIGGERS:
        e("j", f"trigger events {sorted(keys)} != {sorted(TRIGGERS)}")
    # (j) the required job must run on EVERY PR and merge group: no paths:,
    # paths-ignore:, types: or tag filters there (a filtered-out run posts no
    # check, and the PR or merge queue waits forever). pull_request keeps
    # exactly `branches: [main]`; merge_group takes no filter at all.
    elif on.get("pull_request") != {"branches": ["main"]}:
        e("j", f"pull_request filter {on.get('pull_request')!r} != {{'branches': ['main']}} (a paths/types filter can leave the required context unposted; widen this pin deliberately if a filter is ever needed)")
    elif on.get("merge_group") is not None:
        e("j", f"merge_group carries a filter {on.get('merge_group')!r}")
    return errs


DOCS = {}
for c in CFGS:
    path = os.path.join(ROOT, ".github/workflows", c["file"])
    try:
        DOCS[c["key"]] = load(open(path).read())
    except Exception as x:  # noqa: BLE001 — any load error is a FAIL row
        report(False, f"{c['file']}: loads with the duplicate-key loader", str(x))

# ── the pins against the real files ─────────────────────────────────────────
for c in CFGS:
    if c["key"] not in DOCS:
        continue
    errs = check(DOCS[c["key"]], c)
    for letter in "abcdefghij":
        mine = [x for x in errs if x.startswith(f"({letter})")]
        report(not mine, f"{c['file']} {c['job']} ({letter})", "; ".join(mine))

# ── E-row: execute the real verdict run line ────────────────────────────────
E_CELLS = [(("success", "success", "true"), 0), (("success", "skipped", "false"), 0),
           (("success", "skipped", "true"), 1), (("success", "skipped", ""), 1),
           (("success", "success", "false"), 1)]


def run_verdict(step, flag, cell, suffix=""):
    if "shell" in step:
        return None, "the verdict step declares shell:"
    exprs = {"${{ steps.filter.outcome }}": cell[0], "${{ steps.gate.outcome }}": cell[1],
             "${{ steps.filter.outputs.%s }}" % flag: cell[2]}
    env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": os.environ.get("HOME", "/tmp")}
    for k, val in (step.get("env") or {}).items():
        if val not in exprs:
            return None, f"unrecognized env expression {k}={val!r}"
        env[k] = exprs[val]
    # The shell Actions uses for a bare run: block.
    p = subprocess.run(["bash", "--noprofile", "--norc", "-eo", "pipefail", "-c", step["run"] + suffix],
                       cwd=ROOT, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return p.returncode, ""


for c in CFGS:
    if c["key"] not in DOCS:
        continue
    steps = ((DOCS[c["key"]].get("jobs") or {}).get(c["job"]) or {}).get("steps") or []
    if not steps or not isinstance(steps[-1].get("run"), str):
        report(False, f"{c['file']} E-row", "no verdict run line to execute")
        continue
    v = steps[-1]
    for cell, want in E_CELLS:
        rc, why = run_verdict(v, c["flag"], cell)
        report(rc == want, f"{c['file']} E-row {cell} -> rc {want}", f"got rc={rc} {why}")
    rc, why = run_verdict(v, c["flag"], ("success", "skipped", "true"), " || true")
    report(rc == 0, f"{c['file']} E-row control (H3): '|| true' flips (success,skipped,true) to 0",
           f"got rc={rc} {why} — the E-row is not executing the real run line")


# ── D-row: execute the real detect run: with a stub grep (rc 2/1/0) ─────────
# The (d) text pin cannot see an edit that clamps grep_rc after the capture;
# running the step's own bytes can. git is stubbed to print one path; grep
# returns the cell's rc. A tool error (2) must fail the step and write no flag.
D_CELLS = [(2, "fail", None), (1, 0, "false"), (0, 0, "true")]


def run_detect(step, flag, grep_rc):
    with tempfile.TemporaryDirectory() as td:
        stub = os.path.join(td, "bin")
        os.mkdir(stub)
        with open(os.path.join(stub, "git"), "w") as f:
            f.write("#!/usr/bin/env bash\nprintf 'README.md\\0'\n")
        with open(os.path.join(stub, "grep"), "w") as f:
            f.write(f"#!/usr/bin/env bash\ncat >/dev/null\nexit {grep_rc}\n")
        for x in ("git", "grep"):
            os.chmod(os.path.join(stub, x), 0o755)
        out = os.path.join(td, "out")
        open(out, "w").close()
        env = {"PATH": stub + os.pathsep + os.environ.get("PATH", "/usr/bin:/bin"),
               "HOME": td, "GITHUB_OUTPUT": out, "EVENT_NAME": "pull_request", "BASE_REF": "main"}
        # The shell Actions uses for a bare run: block.
        p = subprocess.run(["bash", "--noprofile", "--norc", "-eo", "pipefail", "-c", step["run"]], cwd=td, env=env,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        vals = [ln.split("=", 1)[1] for ln in open(out).read().splitlines() if ln.startswith(flag + "=")]
        return p.returncode, vals


for c in CFGS:
    if c["key"] not in DOCS:
        continue
    st = ((DOCS[c["key"]].get("jobs") or {}).get(c["job"]) or {}).get("steps") or []
    flt = [x for x in st if x.get("id") == "filter"]
    if len(flt) != 1 or not isinstance(flt[0].get("run"), str):
        for g, _, _ in D_CELLS:
            report(False, f"{c['file']} D-row grep rc={g}", "no single detect run: to execute")
        continue
    for g, want_rc, want_flag in D_CELLS:
        rc, vals = run_detect(flt[0], c["flag"], g)
        ok = (rc != 0 if want_rc == "fail" else rc == want_rc) and vals == ([want_flag] if want_flag else [])
        report(ok, f"{c['file']} D-row grep rc={g} -> {'step fails, no flag' if want_flag is None else c['flag'] + '=' + want_flag}",
               f"got rc={rc} flag lines={vals}")
    # Control: clamping grep_rc after the capture (the #14395 FR-1 mutant) must
    # turn the rc=2 cell green-with-false, or the D-row is not reading the step.
    cap = "|| grep_rc=$?\n"
    if flt[0]["run"].count(cap) == 1:
        m = dict(flt[0], run=flt[0]["run"].replace(cap, cap + "grep_rc=$(( grep_rc > 1 ? 1 : grep_rc ))\n"))
        rc, vals = run_detect(m, c["flag"], 2)
        report(rc == 0 and vals == ["false"], f"{c['file']} D-row control: a grep_rc clamp flips rc=2 to {c['flag']}=false",
               f"got rc={rc} flag lines={vals} — the D-row is not executing the real detect step")
    else:
        report(False, f"{c['file']} D-row control", "no single `|| grep_rc=$?` line to mutate")

# ── mutation self-test: each assertion can go red ───────────────────────────
def steps_of(d, c):
    return d["jobs"][c["job"]]["steps"]


def gate_idx(d, c):
    return [s.get("id") for s in steps_of(d, c)].index("gate")


def guarded_heavy(d, c):
    st = steps_of(d, c)
    fi = [s.get("id") for s in st].index("filter")
    return [s for s in st[fi + 1:gate_idx(d, c) + 1]]


def m_set(path_fn, key, val):
    def f(d, c):
        path_fn(d, c)[key] = val
    return f


def m_del(path_fn, key):
    def f(d, c):
        path_fn(d, c).pop(key, None)
    return f


JOB = lambda d, c: d["jobs"][c["job"]]
CO = lambda d, c: steps_of(d, c)[0]["with"]
VERD = lambda d, c: steps_of(d, c)[-1]


def FLT(d, c):
    st = steps_of(d, c)
    return st[[s.get("id") for s in st].index("filter")]


def m_rc_true(d, c):
    f = FLT(d, c)
    assert "|| grep_rc=$?" in f["run"]
    f["run"] = f["run"].replace("|| grep_rc=$?", "|| true")


def m_rc_detached(d, c):
    f = FLT(d, c)
    assert "grep -qE '^(" in f["run"]
    f["run"] = f["run"].replace("grep -qE '^(", "true; grep -qE '^(", 1)


def m_rc_noexit(d, c):
    f = FLT(d, c)
    new = re.sub(r"(if \(\( grep_rc > 1 \)\); then\n[^\n]*\n\s*)exit 1", r"\1:", f["run"], count=1)
    assert new != f["run"]
    f["run"] = new
VENV = lambda d, c: steps_of(d, c)[-1]["env"]
GATE = lambda d, c: steps_of(d, c)[gate_idx(d, c)]


def m_second_heavy_unguarded(d, c):
    hv = guarded_heavy(d, c)
    (hv[1] if len(hv) > 1 else hv[0]).pop("if", None)


def m_always_or(d, c):
    GATE(d, c)["if"] = "always() || " + c["guard"]


def m_partly_wrapped(d, c):
    GATE(d, c)["if"] = "${{ steps.filter.outputs.%s }} == 'true'" % c["flag"]


def m_toggle_event_conjunct(d, c):
    # sentry/rundevoo: drop the pull_request conjunct (Guard 1 row 25);
    # vendor-pin: add one (its guard is flag-only and verifies on push too).
    bare = "steps.filter.outputs.%s == 'true'" % c["flag"]
    GATE(d, c)["if"] = bare if c["guard"] != bare else "github.event_name == 'pull_request' && " + bare


def m_guard_typo(d, c):
    GATE(d, c)["if"] = c["guard"].replace("outputs.%s " % c["flag"], "outputs.%sy " % c["flag"])


def m_gate_moved_earlier(d, c):
    hv = guarded_heavy(d, c)
    if len(hv) < 2:
        st = steps_of(d, c)
        st.insert(gate_idx(d, c), {"name": "earlier heavy", "if": c["guard"], "run": "true", "id": "gate"})
        st[gate_idx(d, c) + 1].pop("id")
        return
    hv[-1].pop("id")
    hv[-2]["id"] = "gate"


def m_guarded_after_gate(d, c):
    steps_of(d, c).insert(gate_idx(d, c) + 1, {"name": "late heavy", "if": c["guard"], "run": "true"})


def m_unguarded_doppler_after_gate(d, c):
    steps_of(d, c).insert(gate_idx(d, c) + 1, {"uses": "DopplerHQ/cli-action@deadbeef"})


def m_filter_writes_changed(d, c):
    st = steps_of(d, c)
    f = st[[s.get("id") for s in st].index("filter")]
    f["run"] = f["run"].replace(f"{c['flag']}=", "changed=")


def m_wf_defaults(d, c):
    d["defaults"] = {"run": {"shell": "true {0}"}}


def m_wf_bash_env(d, c):
    d.setdefault("env", {})["BASH_ENV"] = "/tmp/x"


def m_job_env_secret(d, c):
    JOB(d, c)["env"] = {"T": "${{ secrets.DOPPLER_TOKEN }}"}


def m_heavy_conclusion_coe(d, c):
    VENV(d, c)["HEAVY_OUTCOME"] = "${{ steps.gate.conclusion }}"
    GATE(d, c)["continue-on-error"] = True


def m_gate_coe_only(d, c):
    GATE(d, c)["continue-on-error"] = True


def m_top_concurrency(d, c):
    d["concurrency"] = {"group": "x", "cancel-in-progress": False}


def m_apply_group(d, c):
    if c["apply_group"] is None:
        d["jobs"]["extra"] = {"runs-on": "x", "concurrency": {"group": "g"}, "steps": []}
    else:
        d["jobs"]["apply"]["concurrency"]["group"] = "terraform-apply-other"


def m_preflight_ungated(d, c):
    if c["apply_group"] is None:
        JOB(d, c)["concurrency"] = {"group": "g", "cancel-in-progress": False}
    else:
        d["jobs"]["preflight"].pop("if", None)


def m_trigger_added(d, c):
    d.get("on", d.get(True))["pull_request_target"] = None


def m_pr_paths(d, c):
    d.get("on", d.get(True))["pull_request"]["paths"] = ["infra/**"]


def m_mg_types(d, c):
    d.get("on", d.get(True))["merge_group"] = {"types": ["checks_requested"], "branches": ["release"]}


def m_job_if_pr_only(d, c):
    JOB(d, c)["if"] = "github.event_name == 'pull_request'"


def m_if_bool(d, c):
    GATE(d, c)["if"] = True


def m_perms(d, c):
    p = JOB(d, c)["permissions"]
    if "pull-requests" in p:
        del p["pull-requests"]
    else:
        p["issues"] = "write"


MUTATIONS = [
    ("a", "a name: key", m_set(JOB, "name", "x")),
    ("a", "a needs: key", m_set(JOB, "needs", ["detect"])),
    ("a", "job if: drops merge_group (or vendor-pin gains one)", m_job_if_pr_only),
    ("b", "permissions drop pull-requests / gain issues: write", m_perms),
    ("b", "an environment: key", m_set(JOB, "environment", "x")),
    ("c", "persist-credentials: true", m_set(CO, "persist-credentials", True)),
    ("c", "the checkout gains an if:", lambda d, c: steps_of(d, c)[0].update({"if": "github.event_name == 'push'"})),
    ("c", "fetch-depth with a falsy unquoted 0", m_set(CO, "fetch-depth", "${{ github.event_name == 'pull_request' && 0 || 1 }}")),
    ("d", "the detect step writes changed= instead of the flag", m_filter_writes_changed),
    ("d", "the anchor grep capture becomes || true", m_rc_true),
    ("d", "the anchor grep's rc>1 arm no longer exits", m_rc_noexit),
    ("d", "the rc capture is detached from the anchor grep", m_rc_detached),
    ("e", "a second heavy step loses its guard", m_second_heavy_unguarded),
    ("e", "`always() || <guard>` on the gate", m_always_or),
    ("e", "a partly wrapped `${{ flag }} == 'true'`", m_partly_wrapped),
    ("e", "`if: true` (a bool) on the gate", m_if_bool),
    ("e", "the gate guard gains/drops the pull_request conjunct", m_toggle_event_conjunct),
    ("e", "the gate guard reads a typo'd flag output (always skipped)", m_guard_typo),
    ("f", "id: gate moved to an earlier heavy step", m_gate_moved_earlier),
    ("f", "a guarded heavy step appended after gate", m_guarded_after_gate),
    ("e", "an unguarded Doppler step after gate", m_unguarded_doppler_after_gate),
    ("g", "the verdict loses if: always()", m_del(VERD, "if")),
    ("g", "FLAG gains || 'false'", lambda d, c: VENV(d, c).update({"FLAG": "${{ steps.filter.outputs.%s || 'false' }}" % c["flag"]})),
    ("g", "the verdict run gains || true", lambda d, c: VERD(d, c).update({"run": VERD(d, c)["run"] + " || true"})),
    ("g", "HEAVY_OUTCOME reads .conclusion (+ continue-on-error on gate)", m_heavy_conclusion_coe),
    ("h", "continue-on-error on gate", m_gate_coe_only),
    ("g", "FLAG is the literal 'false'", lambda d, c: VENV(d, c).update({"FLAG": "false"})),
    ("g", "the verdict run drops env -i", lambda d, c: VERD(d, c).update({"run": VERD(d, c)["run"].split(" ", 4)[-1]})),
    ("h", "workflow defaults: run: shell", m_wf_defaults),
    ("h", "workflow env BASH_ENV", m_wf_bash_env),
    ("h", "job env carries a secret", m_job_env_secret),
    ("h", "a shell: key on the verdict", lambda d, c: VERD(d, c).update({"shell": "bash"})),
    ("i", "workflow-level concurrency: is back", m_top_concurrency),
    ("i", "apply group changed (vendor-pin: a job gains a group)", m_apply_group),
    ("i", "preflight loses its event gate (vendor-pin: required job gains a group)", m_preflight_ungated),
    ("j", "a pull_request_target trigger is added", m_trigger_added),
    ("j", "pull_request gains a paths: filter", m_pr_paths),
    ("j", "merge_group gains a types:+branches: filter", m_mg_types),
]
for c in CFGS:
    if c["key"] not in DOCS:
        continue
    base = check(DOCS[c["key"]], c)
    for letter, what, fn in MUTATIONS:
        d = copy.deepcopy(DOCS[c["key"]])
        try:
            fn(d, c)
        except Exception as x:  # noqa: BLE001 — a mutant that cannot land is a FAIL row
            report(False, f"mutant {c['key']} ({letter}) {what}", f"could not land: {x!r}")
            continue
        got = [x for x in check(d, c) if x not in base and x.startswith(f"({letter})")]
        report(bool(got), f"mutant {c['key']} ({letter}) {what} -> red")

# ── (k) census: exactly one job in the whole workflow tree posts each context ─
EXPR = re.compile(r"\$\{\{.*?\}\}", re.S)


def name_could_be(nm, ctx):
    """True when a job name could post `ctx`: each ${{ }} part may expand to anything."""
    if not isinstance(nm, str):
        return False
    parts = EXPR.split(nm)
    if len(parts) == 1:
        return nm == ctx
    return re.fullmatch(".*".join(re.escape(x) for x in parts), ctx, re.S) is not None


def census(docs_by_file):
    """{context: [file:jobkey, ...]} for every job whose check-run name is, or could expand to, a required context."""
    want = {c["job"] for c in CFGS}
    found = {w: [] for w in want}
    for fn, d in docs_by_file.items():
        jobs = d.get("jobs") if isinstance(d, dict) else None
        if not isinstance(jobs, dict):
            continue
        for jk, j in jobs.items():
            nm = j.get("name", jk) if isinstance(j, dict) and j.get("name") is not None else jk
            for w in want:
                if name_could_be(nm, w):
                    found[w].append(f"{fn}:{jk}")
    return found


WF_DIR = os.path.join(ROOT, ".github/workflows")
ALL, LOAD_ERR = {}, []
for fn in sorted(os.listdir(WF_DIR)):
    if fn.endswith((".yml", ".yaml")):
        try:
            ALL[fn] = load(open(os.path.join(WF_DIR, fn)).read())
        except Exception as x:  # noqa: BLE001 — an unreadable file is a census gap: every (k) row reds
            LOAD_ERR.append(f"{fn}: {x}")
BASE_CENSUS = census(ALL)
for c in CFGS:
    got = BASE_CENSUS[c["job"]]
    report(not LOAD_ERR and got == [f"{c['file']}:{c['job']}"],
           f"(k) census: {c['job']!r} is posted by exactly one job tree-wide",
           f"got {got}; load errors {LOAD_ERR[:3]}")
for c in CFGS:
    other = next(f for f in ("ci.yml",) + tuple(ALL) if f in ALL and f != c["file"])
    for what, key, job in (
            ("a skipped shadow job with the same name:", "shadow",
             {"name": c["job"], "if": "false", "runs-on": "ubuntu-latest", "steps": [{"run": "true"}]}),
            ("a job keyed like it", c["job"], {"runs-on": "ubuntu-latest", "steps": [{"run": "true"}]}),
            ("an expression-named job that expands to it", "shadow_expr",
             {"name": "${{ '%s' }}" % c["job"], "runs-on": "ubuntu-latest", "steps": [{"run": "true"}]})):
        mut = copy.deepcopy(ALL)
        mut[other].setdefault("jobs", {})[key] = job
        report(census(mut)[c["job"]] != [f"{c['file']}:{c['job']}"],
               f"mutant {c['key']} (k) {what} in {other} -> red")

# ── loader and normalization self-tests ─────────────────────────────────────
try:
    load("a: 1\na: 2\n")
    report(False, "loader: a duplicate key raises", "it loaded silently")
except yaml.constructor.ConstructorError:
    report(True, "loader: a duplicate key raises")
for bad in (True, "${{ steps.filter.outputs.sentry }} == 'true'"):
    try:
        norm_if(bad)
        report(False, f"norm_if refuses {bad!r}", "it normalized")
    except NormError:
        report(True, f"norm_if refuses {bad!r}")
report(norm_if("${{ always() }}") == "always()" and norm_if(" a  &&\n b ") == "a && b",
       "norm_if strips a whole wrapper and collapses whitespace")

# ── L-row: the anchors cover every repo file the job executes or reads ──────
# Derived, not hand-listed: a hand list missed three files (#14395). l_assess()
# builds the derived set for one job from these sources:
#   * the job's own workflow file (GitHub reads it to run the job);
#   * every path token in each step's run: text, and in the string values of its
#     env:/with: and the job/workflow env: (a path held in a variable), resolved
#     against the repo root, the step's working-directory (or defaults.run's)
#     and any directory the text names or `cd`s into. In the `id: filter` step
#     only the grep -qE pattern is dropped: it is the thing under test;
#   * a token holding `*` is globbed against those directories (never `**`); a
#     glob that matches nothing is reported missing;
#   * each .sh/.py a token reaches is followed: its tokens resolve against its own
#     dir, the root and any directory it names (`filter_dir="$(dirname ..)/../x"`
#     then `"$filter_dir/y.jq"`, `$SCRIPT_DIR/../NOTICE`, `"$HERE/common"`);
#   * every file under a step's working-directory and under a `uses: ./<dir>`
#     action, dotfiles (.terraform.lock.hcl) and symlink targets included, is
#     read; a walked .sh is followed only when a token also reaches it. A local
#     terraform module `source` and a `file()`/`templatefile()` path in a walked
#     .tf are read too, and a composite action's own run: steps are parsed;
#   * the `path:` entries of a reached NOTICE (vendoring manifest).
# Whole-line comments are stripped. A call (bash/python3/jq -f/source/`.`) whose
# path resolves nowhere is reported missing, as is a missing working-directory,
# `uses:` dir or NOTICE entry.
# Not derived, by design: checkout-level inputs (.gitattributes) - a change that
# breaks script bytes breaks every suite and reds the required `test` check;
# Python os.path.join-split paths and names built by string concatenation, and
# files a program finds by listing a directory (find, grep -r, git ls-files) -
# none of the three jobs does either today.
TOKEN = re.compile(r"(?:\.\./|\.?[A-Za-z0-9_*])[A-Za-z0-9_./*-]*")
VAR_DIR = r"(\$\{?[A-Za-z_]+\}?/|\$\(dirname [^)]*\)/)?"
CALL_EXT = re.compile(r"(?:\bbash|\bpython3|\bjq\s+-f)\s+\"?" + VAR_DIR + r"([A-Za-z0-9_./-]+\.(?:sh|py|jq))\b")
CALL_SRC = re.compile(r"(?:\bsource|(?:^|[;&|]\s*)\.)\s+\"?" + VAR_DIR + r"([A-Za-z0-9_./-]+)", re.M)
CD = re.compile(r"\bcd\s+\"?([A-Za-z0-9_./-]+)")
ANCHOR = re.compile(r"grep -qE '(\^\([^']*)'")
# The quoted arguments of echo/printf: a mention there is a message, not a call.
MSG_ARGS = re.compile(r"""\b(?:echo|printf)\b(?:\s+-[A-Za-z]+)*((?:\s+(?:"(?:[^"\\]|\\.)*"|'[^']*'))+)""")
HEREDOC = re.compile(r"""\bcat\b[^\n]*<<-?\s*['"]?([A-Za-z_]+)['"]?""")


# Reviewed exclusions: a file the job only NAMES inside a message (a quoted
# echo/printf argument or a `cat <<EOF` body), never runs. A token reaching an
# excluded file does not follow it, and does not count it as read unless a
# walked tree holds it. The row reds when an entry is named anywhere outside a
# message (it may be run now) or is named nowhere (stale).
L_EXCLUDE = {
    "sentry": {"tests/scripts/test-destroy-guard-counter-sentry.sh":
               "named only in scope-guard's remedy echo; the job never runs it"},
    "rundevoo": {"infra/rundevoo-run/bootstrap.sh":
                 "named only in an ::error:: remedy echo; walked as part of the "
                 "terraform root (so still anchored), but never run, so its "
                 "callees are not the job's"},
}


# Accepted gaps (ADR-032: record every accepted gap): a file the job reads but
# deliberately does not anchor, each naming the REQUIRED check that covers it
# instead. The entry must still be derived, or the row reds as stale.
L_ACCEPTED = {
    "vendor": {"plugins/soleur/skills/incident/NOTICE":
               "the skills/*/NOTICE loop reads it, but it is a prose NOTICE that "
               "vendor-bundle-coverage.test.sh TS6 forbids enrolling here; once it "
               "declares upstream: and pinned-commit:, TS3 and TS4 there red the "
               "required `test` check (upstream: alone stays non-conforming, and "
               "the verify loop skips it too)"},
}


def strip_comments(text):
    return "\n".join(l for l in text.splitlines() if not l.lstrip().startswith("#"))


def blank_heredocs(text):
    out, tag = [], None
    for l in text.splitlines():
        if tag is not None:
            out.append("")
            tag = None if l.strip() == tag else tag
            continue
        m = HEREDOC.search(l)
        tag = m.group(1) if m else None
        out.append(l)
    return "\n".join(out)


def names(line, path):
    return re.search(r"(?<![A-Za-z0-9_.-])" + re.escape(os.path.basename(path)) + r"(?![A-Za-z0-9_-])", line)


def outside_messages(line):
    return MSG_ARGS.sub(" ", line)


def executed_files(steps, root=None, exclude=frozenset(), env=None, default_wd=None):
    """(files, missing, texts): texts are the stripped run texts and followed
    bodies, read by the exclusion check."""
    root = root or ROOT
    rootp = os.path.realpath(root)

    def norm(rel):
        return os.path.normpath(rel)

    def inside(rel):
        a = os.path.realpath(os.path.join(root, rel))
        return a == rootp or a.startswith(rootp + os.sep)

    def isfile(rel):
        return not rel.startswith("..") and inside(rel) and os.path.isfile(os.path.join(root, rel))

    def isdir(rel):
        return not rel.startswith("..") and inside(rel) and os.path.isdir(os.path.join(root, rel))

    def with_target(rel):
        # rel plus every hop of a symlink chain inside the repo
        out, cur = {norm(rel)}, norm(rel)
        for _ in range(16):
            a = os.path.join(root, cur)
            if not os.path.islink(a):
                break
            cur = norm(os.path.join(os.path.dirname(cur), os.readlink(a)))
            out.add(cur)
        return {r for r in out if isfile(r)}

    def tokens(text):
        toks = set()
        for mt in TOKEN.finditer(text):
            t, s0 = mt.group(0).rstrip("/"), mt.start()
            if t.endswith(".") and not t.endswith(".."):
                t = t[:-1]  # sentence punctuation, not part of the path
            after_var = s0 >= 2 and text[s0 - 1] == "/" and (
                text[s0 - 2] in "})" or re.search(r"\$\{?[A-Za-z_]+\}?\"$", text[max(0, s0 - 40):s0 - 1]))
            if s0 and text[s0 - 1] == "/" and not after_var and (s0 < 2 or text[s0 - 2] in " \t\n\"'=(:|;&>"):
                continue  # an absolute path (/dev/null, /etc/x) is not a repo file
            if s0 and text[s0 - 1] == "$":
                if "/" not in t:
                    continue  # a bare $VAR
                t, after_var = t.partition("/")[2], True
            if "*" in t and ("**" in t or ("/" in t and "*" in t.split("/")[0])
                             or ("/" not in t and not re.fullmatch(r"[A-Za-z0-9_.-]*\*[A-Za-z0-9_-]*\.[A-Za-z0-9]+", t))):
                continue  # a glob: a literal first dir, or one `name*.ext` segment; never `**`
            if t and (after_var or "/" in t or "." in t or "*" in t):
                toks.add(t)
        return toks

    def resolve(text, bases):
        """(files, dirs, empty globs)."""
        toks = tokens(text)
        dirs = set(bases) | {d for d in (norm(c) for c in CD.findall(text)) if isdir(d)}
        for t in toks:
            for b in list(dirs):
                r = norm(os.path.join(b, t))
                if ("/" in t or t == "..") and isdir(r):
                    dirs.add(r)
        files, empty = set(), set()
        for t in toks:
            hit = False
            for b in dirs:
                if "*" in t:
                    for g in glob.glob(os.path.join(root, b, t)):
                        rel = os.path.relpath(g, root)
                        if isfile(rel):
                            files |= with_target(rel)
                            hit = True
                else:
                    r = norm(os.path.join(b, t))
                    if isfile(r):
                        files |= with_target(r)
            if "*" in t and not hit:
                empty.add(f"glob:{t}")
        return files, dirs, empty

    def missing_calls(text, bases, dirs):
        out = set()
        for rx in (CALL_EXT, CALL_SRC):
            for var, rest in rx.findall(text):
                if var:  # the var names some dir the text resolved
                    ok = any(isfile(norm(os.path.join(d, rest))) for d in dirs)
                else:
                    ok = any(isfile(norm(os.path.join(b, rest))) for b in set(bases) | {"."})
                if not ok:
                    out.add(f"{var}{rest}")
        return out

    def walk(d):
        out = set()
        for dp, dn, fn in os.walk(os.path.join(root, d), followlinks=True):
            dn[:] = [n for n in dn if n not in (".terraform", ".git") and inside(os.path.relpath(os.path.join(dp, n), root))]
            for n in fn:
                out |= with_target(os.path.relpath(os.path.join(dp, n), root))
        return out

    def tf_refs(p):
        # a local module source, file()/templatefile() path in a walked .tf
        body = open(os.path.join(root, p), errors="replace").read()
        d, out, dirs = os.path.dirname(p) or ".", set(), set()
        for s in re.findall(r'^\s*source\s*=\s*"(\.{1,2}/[^"]+)"', body, re.M):
            dirs.add(norm(os.path.join(d, s)))
        for s in re.findall(r'\b(?:file|templatefile)\(\s*"(?:\$\{path\.module\}/)?([^"$]+)"', body):
            out.add(norm(os.path.join(d, s)))
        return out, dirs

    texts, missing, todo, walked, reached = [], set(), set(), set(), set()
    queue = list(steps)
    while queue:
        x = queue.pop(0)
        senv = {**(env or {}), **(x.get("env") or {})}
        wd = x.get("working-directory") or (default_wd if "run" in x else None)
        bases = {"."}
        if isinstance(wd, str):
            w = norm(re.sub(r"\$\{\{\s*env\.([A-Za-z_]+)\s*\}\}",
                            lambda m: str(senv.get(m.group(1), m.group(0))), wd))
            if "${{" in w or not isdir(w):
                missing.add(f"working-directory:{wd}")
            else:
                bases.add(w)
                walked |= walk(w)
        u = x.get("uses")
        if isinstance(u, str) and u.startswith("./"):
            ud = norm(u)
            if not isdir(ud):
                missing.add(f"uses:{u}")
            else:
                walked |= walk(ud)
                for an in ("action.yml", "action.yaml"):
                    if isfile(os.path.join(ud, an)):
                        act = yaml.safe_load(open(os.path.join(root, ud, an))) or {}
                        queue += ((act.get("runs") or {}).get("steps") or [])
        vals = [str(v) for v in list(senv.values()) + list((x.get("with") or {}).values())]
        run = x.get("run") if isinstance(x.get("run"), str) else ""
        if x.get("id") == "filter":
            run = ANCHOR.sub("grep -qE ''", run)
        text = strip_comments(run + "\n" + "\n".join(vals))
        texts.append(text)
        got, dirs, empty = resolve(text, bases)
        todo |= got
        reached |= got
        missing |= missing_calls(text, bases, dirs) | empty
    for p in sorted(walked):
        if p.endswith(".tf"):
            refs, mdirs = tf_refs(p)
            for r in refs:
                (walked if isfile(r) else missing).add(r)
            for md in mdirs:
                if isdir(md):
                    walked |= walk(md)
                else:
                    missing.add(f"module:{md}")
    todo |= walked
    seen = set()
    while todo:
        p = todo.pop()
        if p in seen:
            continue
        if p in exclude and p not in walked:
            continue
        seen.add(p)
        if p in exclude:
            continue  # walked, so read; never followed
        if os.path.basename(p) == "NOTICE":
            nd = os.path.dirname(p) or "."
            for q in re.findall(r"^\s*-?\s*path:\s*(\S+)", open(os.path.join(root, p), errors="replace").read(), re.M):
                r = norm(os.path.join(nd, q))
                if isfile(r):
                    todo |= with_target(r)
                else:
                    missing.add(r)
        if p.endswith((".sh", ".py")) and p in reached:  # a walked-only script is read, not run
            body = strip_comments(open(os.path.join(root, p), errors="replace").read())
            texts.append(body)
            d = os.path.dirname(p) or "."
            got, dirs, empty = resolve(body, {d, "."})
            todo |= got
            reached |= got
            missing |= missing_calls(body, {d, "."}, dirs) | empty
    return seen, sorted(missing), texts


def one_anchor(run):
    am = list(ANCHOR.finditer(run))
    return am[0] if len(am) == 1 else None  # exactly one anchor grep, or None


def uncovered(paths, pattern):
    return sorted(p for p in paths
                  if subprocess.run(["grep", "-qE", pattern], input=p + "\n", text=True).returncode != 0)


def l_assess(doc, job_name, wf_rel, verdict_rel, exclude, accepted, root=None):
    """Everything one L-row reports, for a workflow doc, in one place."""
    job = (doc.get("jobs") or {}).get(job_name) or {}
    st = job.get("steps") or []
    flt = [x for x in st if x.get("id") == "filter"]
    m = one_anchor(flt[0].get("run", "")) if len(flt) == 1 else None
    why = ("no `id: filter` step" if not flt else
           f"{len(ANCHOR.findall(flt[0].get('run', '')))} anchor greps in the filter step (need exactly 1)")
    wenv = {**(doc.get("env") or {}), **(job.get("env") or {})}
    dwd = (((job.get("defaults") or {}).get("run") or {}).get("working-directory")
           or ((doc.get("defaults") or {}).get("run") or {}).get("working-directory"))
    files, missing, texts = executed_files(st, root=root, exclude=set(exclude), env=wenv, default_wd=dwd)
    files = files | {wf_rel}  # GitHub reads the job's own workflow file
    lines = [l.strip() for t in texts for l in blank_heredocs(t).splitlines()]
    stale = sorted(e for e in exclude if not any(names(l, e) for l in lines))
    stale += sorted(set(accepted) - files)
    lived = sorted(e for e in exclude if any(names(outside_messages(l), e) for l in lines))
    unanchored = uncovered(files - set(accepted), m.group(1)) if m else []
    return dict(anchor=m.group(1) if m else None, why=why, files=files, missing=missing,
                stale=stale, lived=lived, unanchored=unanchored, verdict=verdict_rel in files)


def l_ok(r):
    return not (r["unanchored"] or r["missing"] or r["stale"] or r["lived"])


def l_advice(r, wf, job_name):
    return (f"job {job_name}: unanchored {r['unanchored']} -> add each to the `id: filter` grep -qE anchor in {wf}; "
            f"if a suite forbids anchoring it, add it to L_ACCEPTED with the required check that covers it; "
            f"L_EXCLUDE only for a file the job merely names in a message. missing {r['missing']} -> fix the "
            f"reference in the step or script that names it. stale {r['stale']} -> delete that L_EXCLUDE/L_ACCEPTED "
            f"entry. L_EXCLUDE named outside a message {r['lived']} -> delete the L_EXCLUDE entry and anchor the file")


# L-row self-tests: a synthetic workflow and tree with one member per source, one
# missing reference per call form, and the exclusion/accepted rules both ways,
# all driven through l_assess(), the function the live rows use.
with tempfile.TemporaryDirectory() as sx:
    def put(rel, body):
        os.makedirs(os.path.dirname(os.path.join(sx, rel)), exist_ok=True)
        open(os.path.join(sx, rel), "w").write(body)
    put(".github/workflows/w.yml", "x\n")
    put("scripts/entry.sh", 'HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"\n'
        'bash "$HERE/callee.sh"\n'
        'source "$HERE/common"\n'
        'filter_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib/f" && pwd)"\n'
        'jq -f "$filter_dir/x.jq" plan.json\n'
        'bash "${HERE}/gone2.sh"\n'
        'source "$HERE/gone3"\n'
        'python3 scripts/gone4.py\n'
        '. scripts/gone5.sh\n'
        'jq -f "$filter_dir/gone6.jq" plan.json\n'
        'bash "$HERE/lib.sh"\n'
        'source "$HERE"/quoted.sh\n'
        'cat /etc/hosts /dev/null\n'
        'echo "see docs/lib.sh" >&2\n'
        'echo "then read docs/end.md." >&2\n'
        'echo "run scripts/mention.sh to fix it" >&2\n'
        'cat <<EOF\nthen run scripts/mention.sh\nEOF\n')
    put("docs/lib.sh", "true\n")
    put("scripts/quoted.sh", "true\n")
    put("docs/end.md", "x\n")
    put("infra/x/.cfg/c.json", "{}\n")
    put("etc/hosts", "x\n")  # must NOT be derived from `/etc/hosts`
    put("scripts/callee.sh", "source scripts/deep.sh\n")
    put("scripts/deep.sh", "# bash scripts/comment-only.sh\nbash scripts/gone.sh\n")
    put("scripts/comment-only.sh", "true\n")
    put("scripts/mention.sh", "bash scripts/never-followed.sh\n")
    put("scripts/never-followed.sh", "true\n")
    put("scripts/common", "true\n")
    put("scripts/envhelper.sh", "true\n")
    put("scripts/filter-helper.sh", "true\n")
    put("scripts/from-action.sh", "true\n")
    put("scripts/from-walked.sh", "true\n")
    put("scripts/zz-a.sh", "true\n")
    put("tools/inner/run.sh", 'HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"\n'
        'UP="$(cd "$HERE/.." && pwd)"\nbash "$UP/lib2/up2.sh"\n')
    put("tools/lib2/up2.sh", "true\n")
    put("tools/rel.sh", "true\n")
    put("lib/f/x.jq", ".\n")
    put("lib/filteronly", "x\n")
    put(".github/scripts/d.sh", "true\n")
    put("plugins/p/scripts/n.sh", 'SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"\ncat "$SCRIPT_DIR/../NOTICE"\n')
    put("plugins/p/NOTICE", "lifted-files:\n  - path: references/r.md\n  - path: references/gone.md\n")
    put("plugins/p/references/r.md", "x\n")
    put("plugins/q/NOTICE", "x\n")
    put("infra/x/main.tf", 'module "m" {\n  source = "../../modules/m"\n}\n'
        'locals { t = templatefile("${path.module}/../tpl/t.tftpl", {}) }\n')
    put("infra/x/.terraform.lock.hcl", "x\n")
    put("infra/x/helper.sh", "bash scripts/from-walked.sh\n")
    put("infra/x/unrun.sh", "bash scripts/never-followed.sh\n")
    put("infra/tpl/t.tftpl", "x\n")
    put("modules/m/main.tf", "x\n")
    put("shared/s.tf", "x\n")
    os.symlink("../../shared/s.tf", os.path.join(sx, "infra/x/link.tf"))
    put(".github/actions/a/action.yml", "runs:\n  using: composite\n  steps:\n    - run: bash scripts/from-action.sh\n")
    doc = {"env": {"D": "infra/x"}, "jobs": {"j": {
        "defaults": {"run": {"working-directory": "tools"}},
        "steps": [
            {"id": "filter", "run": "source scripts/filter-helper.sh\ngrep -qE '^(lib/filteronly$)' x"},
            {"run": 'bash "${GITHUB_WORKSPACE}/scripts/entry.sh"\nbash plugins/p/scripts/n.sh\n'
                    'for n in plugins/*/NOTICE; do :; done\nfor z in plugins/*/none-*.md; do :; done\n'
                    'bash .github/scripts/d.sh\nbash "$HELPER"\nbash infra/x/helper.sh\n'
                    'bash ./rel.sh\nbash tools/inner/run.sh\n(cd scripts && for f in zz-*.sh; do :; done)',
             "env": {"HELPER": "scripts/envhelper.sh"}},
            {"run": "terraform plan", "working-directory": "${{ env.D }}"},
            {"uses": "./.github/actions/a"},
            {"uses": "./.github/actions/gone"},
            {"run": "terraform plan", "working-directory": "infra/none"}]}}}
    r = l_assess(doc, "j", ".github/workflows/w.yml", "scripts/entry.sh",
                 {"scripts/mention.sh"}, {}, root=sx)
    want = {".github/workflows/w.yml", "scripts/entry.sh", "scripts/callee.sh", "scripts/deep.sh", "lib/f/x.jq",
            "scripts/common", "docs/lib.sh", "scripts/quoted.sh", "docs/end.md", "infra/x/.cfg/c.json", "scripts/envhelper.sh", "scripts/filter-helper.sh",
            "scripts/from-action.sh", "scripts/from-walked.sh", "scripts/zz-a.sh", "tools/inner/run.sh", "tools/lib2/up2.sh",
            "tools/rel.sh", ".github/scripts/d.sh", "plugins/p/scripts/n.sh", "plugins/p/NOTICE",
            "plugins/q/NOTICE", "plugins/p/references/r.md", "infra/x/main.tf", "infra/x/.terraform.lock.hcl",
            "infra/x/helper.sh", "infra/x/unrun.sh", "infra/x/link.tf", "shared/s.tf", "infra/tpl/t.tftpl",
            "modules/m/main.tf", ".github/actions/a/action.yml"}
    want_missing = ["$HERE/gone3", "$HERE/lib.sh", "$filter_dir/gone6.jq", "${HERE}/gone2.sh",
                    "glob:plugins/*/none-*.md", "plugins/p/references/gone.md", "scripts/gone.sh",
                    "scripts/gone4.py", "scripts/gone5.sh", "uses:./.github/actions/gone",
                    "working-directory:infra/none"]
    report(r["files"] == want and r["missing"] == want_missing and r["verdict"] and not l_ok(r),
           "L-row extractor self-test: every source resolves (workflow file, HERE, extensionless, dirname-dir, "
           "$HERE/.., SCRIPT_DIR/.., dot-dirs, env/defaults/working-directory bases, glob, NOTICE path:, walked "
           "dotfiles and symlinks, terraform module/templatefile, uses: ./ and its run steps); the filter pattern, "
           "comments, excluded and walked-only bodies are not followed; each missing call form is reported",
           f"got {sorted(r['files'])} missing={r['missing']}")
    report(r["stale"] == [] and r["lived"] == [] and r["anchor"] == "^(lib/filteronly$)",
           "L-row self-test: an exclusion named only in an echo argument or a heredoc body is message-only",
           f"stale={r['stale']} lived={r['lived']} anchor={r['anchor']}")
    doc2 = {"jobs": {"j": {"steps": [
        {"id": "filter", "run": "grep -qE '^(scripts/entry\\.sh$|scripts/[cq]|lib/|tools/)' x"},
        {"run": 'bash scripts/entry.sh\nbash scripts/mention.sh || echo "failed" >&2'}]}}}
    r2 = l_assess(doc2, "j", ".github/workflows/w.yml", "scripts/entry.sh",
                  {"scripts/mention.sh", "scripts/named-nowhere.sh"},
                  {"scripts/deep.sh": "x", "scripts/never-derived.sh": "x"}, root=sx)
    two = l_assess({"jobs": {"j": {"steps": [{"id": "filter", "run": "grep -qE '^(a/)' x\ngrep -qE '^(b/)' y"}]}}},
                   "j", ".github/workflows/w.yml", "x", set(), {}, root=sx)
    report(r2["lived"] == ["scripts/mention.sh"]
           and r2["stale"] == ["scripts/named-nowhere.sh", "scripts/never-derived.sh"]
           and r2["unanchored"] == [".github/workflows/w.yml", "docs/end.md", "docs/lib.sh"]
           and two["anchor"] is None and "2 anchor greps" in two["why"] and not two["verdict"],
           "L-row self-test: an exclusion run on a line that also echoes reds; stale exclusions and accepted gaps "
           "red; an accepted gap leaves coverage; an unanchored transitive file reds; two anchor greps are refused",
           f"lived={r2['lived']} stale={r2['stale']} unanchored={r2['unanchored']} two={two['anchor']}")
    adv = l_advice(r2, "w.yml", "j")
    empty_r = dict(unanchored=[], missing=[], stale=[], lived=[])
    report(l_ok(empty_r) and not any(l_ok({**empty_r, k: ["x"]}) for k in empty_r) and all(s in adv for s in ("job j", "`id: filter` grep -qE anchor in w.yml", "L_ACCEPTED",
                                  "delete the L_EXCLUDE entry and anchor", "scripts/mention.sh")),
           "L-row self-test: the failure text names the job, the anchor to edit, L_ACCEPTED and the remedy per bucket",
           adv)


for c in CFGS:
    if c["key"] not in DOCS:
        continue
    r = l_assess(DOCS[c["key"]], c["job"], f".github/workflows/{c['file']}", f"scripts/{c['script']}",
                 set(L_EXCLUDE.get(c["key"], {})), L_ACCEPTED.get(c["key"], {}))
    report(r["anchor"] is not None and r["verdict"],
           f"{c['file']} L-row extractor: anchor regex found and the verdict script is in the derived set ({len(r['files'])} files)",
           f"job {c['job']}: anchor={'found' if r['anchor'] else 'missing: ' + r['why']} "
           f"verdict scripts/{c['script']} derived={r['verdict']}")
    if r["anchor"] is None:
        report(False, f"{c['file']} L-row coverage", "no anchor regex")
        report(False, f"{c['file']} L-row control", "no anchor regex")
        continue
    report(l_ok(r),
           f"{c['file']} L-row: every executed/read repo file matches the detect anchors",
           l_advice(r, c["file"], c["job"]))
    ctl = uncovered(r["files"] | {"scripts/zz-unanchored-callee-14395.sh"}, r["anchor"])
    report("scripts/zz-unanchored-callee-14395.sh" in ctl, f"{c['file']} L-row control: an injected unanchored path reds",
           f"got {ctl}")


# ── count floor: an exact literal, emitted outside report() ──────────────────
# 3 files x 10 pins + 3 x 6 E-rows + 3 x 38 mutants + 3 census rows
# + 3 x 3 census mutants + 3 x 4 D-rows (3 cells + control) + 3 x 3 L-rows
# (extractor, coverage, control) + 4 self-tests + 4 L-row self-tests = 203.
# A literal, not derived from len(MUTATIONS): deleting a mutant must red here.
EXPECTED = 203
ran = PASSES + FAILS
print(f"=== {PASSES} passed, {FAILS} failed ===")
if ran != EXPECTED:
    print(f"[FATAL] ran {ran} assertion(s), expected {EXPECTED} — the suite was gutted or a file failed to load",
          file=sys.stderr)
    sys.exit(1)
sys.exit(1 if FAILS else 0)
PYEOF
