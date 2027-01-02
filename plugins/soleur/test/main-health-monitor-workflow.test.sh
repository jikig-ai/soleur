#!/usr/bin/env bash
# Static guards for .github/workflows/main-health-monitor.yml (#7307).
#
# WHY THIS EXISTS. That workflow is the repo's only main-branch backstop and it
# filed ZERO issues in the four months it existed, because three of its
# properties were load-bearing and pinned by nothing:
#
#   A. a job timeout is recorded `cancelled`, never `failure`
#   B. `| tee` under the default `bash -e {0}` shell (pipefail OFF) discards the
#      suite's exit code, so a red suite reports success AND the closer then
#      auto-closes human-filed trackers
#   C. the infra suites were never covered on the main path
#
# The fix's own correctness is likewise a set of relations no test could see.
# Measured during #7307's review: a sandbox battery mutated the shipped workflow
# 28 ways and 24 survived every existing gate — including `closer if: -> always()`,
# which auto-closes the tracker while main is red, i.e. defect B's consequence
# restored. Each assertion below corresponds to a mutation that used to survive.
#
# NOT covered here, deliberately: `scripts/lint-workflow-errexit-capture.py`
# cannot see this file's PIPESTATUS idiom. Its pass 2 short-circuits on
# `if not state[cmd_pos]: continue` ("errexit was already clear when the command
# ran"), and this workflow puts `set +e` BEFORE the pipeline, so it lands in that
# exempt branch. Verified during review: moving `set -e` above the read — a
# silent false-pass, strictly worse than the original bug — leaves that linter
# reporting `clean`. Assertion (7) is the only thing that catches it.
#
# ANCHORING. Every assertion runs against a WHOLE-LINE-COMMENT-STRIPPED copy.
# This file is ~50% rationale prose that necessarily quotes the very tokens being
# asserted (`!cancelled()`, `^RED `, `PIPESTATUS`), so an unstripped body-grep
# would be satisfied by the comment explaining the guard — the collision class
# documented repo-wide. Stripping is done once, at extraction, so a future
# assertion inherits the immunity instead of having to remember it.
# SC2319: the behavioural rows pass `$([[ condition ]]; echo $?)` to row() ON PURPOSE -- the status of the
# CONDITION is the value being asserted, and nothing sits between the test and the echo to overwrite it.
# shellcheck disable=SC2319
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
WF="$REPO_ROOT/.github/workflows/main-health-monitor.yml"

# Allow a sandbox copy to be driven (mutation battery); default to the real file.
WF="${MHM_WORKFLOW:-$WF}"
# Same override for the Sentry monitor's Terraform (Guard 2, #8112), so a battery can mutate a COPY
# of it as well and not only the workflow.
SENTRY_TF="${MHM_SENTRY_TF:-$REPO_ROOT/apps/web-platform/infra/sentry/cron-monitors.tf}"
RUNNER_SH="$REPO_ROOT/scripts/test-all.sh"
INFRA_VALIDATION="${MHM_INFRA_VALIDATION:-$REPO_ROOT/.github/workflows/infra-validation.yml}"
# The (PAR) row's reference: the legs must install at least what ci.yml's same-named jobs install (#12990).
CI_WORKFLOW="${MHM_CI_WORKFLOW:-$REPO_ROOT/.github/workflows/ci.yml}"

PASS=0
FAIL=0
# CASES counts assertions DISPATCHED. It is incremented at the CALL SITE and
# never inside pass()/fail(), and that placement is the whole substance of the
# accounting-conservation check further down: a counter that moves inside both
# verdict helpers moves WITH the verdict, so stubbing fail() to a no-op drops the
# row and its count together and PASS+FAIL == CASES still holds under the exact
# fault it exists to catch.
#
# Never increment inside `$( )` — a subshell discards it. `$((` is arithmetic and
# is fine; `$(` is command substitution and is not.
CASES=0
pass() { PASS=$((PASS + 1)); echo "  [ok]   $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  [FAIL] $1 -- $2" >&2; }

echo "=== main-health-monitor.yml static guards (#7307) ==="

if [[ ! -f "$WF" ]]; then
  echo "  [FAIL] workflow not found at $WF" >&2
  exit 1
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "  [FAIL] python3 required (this suite runs in TEST_GROUP=scripts, which has it)" >&2
  exit 1
fi

# Checked here, not inside the heredoc: a failed import there surfaces only as a traceback under the
# generic "guard script did not run cleanly" FAIL. Exit 1 is this file's pre-check convention (F1 as amended).
if ! python3 -c 'import yaml' 2>/dev/null; then
  echo "  [FAIL] PyYAML required for the (PAR) parity row (python3 -c 'import yaml' failed)" >&2
  exit 1
fi
if [[ ! -f "$CI_WORKFLOW" ]]; then
  echo "  [FAIL] ci.yml not found at $CI_WORKFLOW" >&2
  exit 1
fi

RESULT_FILE="$(mktemp -t mhm-guards.XXXXXXXX)" || exit 1
trap 'rm -f "$RESULT_FILE"' EXIT

python3 - "$WF" "$RUNNER_SH" "$SENTRY_TF" "$INFRA_VALIDATION" "$CI_WORKFLOW" >"$RESULT_FILE" 2>&1 <<'PY'
import re, sys, math

wf_path = sys.argv[1]
runner_path = sys.argv[2]
sentry_tf_path = sys.argv[3]
infra_validation_path = sys.argv[4]
raw = open(wf_path).read()

# Whole-line comments only. A naive strip-from-# would truncate legitimate
# content: the issue body contains `echo "## Main branch ..."` and a label colour
# `--color "B60205"`, neither of which is a comment.
stripped = "\n".join(l for l in raw.splitlines() if not re.match(r'^\s*#', l))

results = []
def ok(msg):   results.append(("ok", msg, ""))
def bad(msg, detail): results.append(("FAIL", msg, detail))

def step_if(name):
    """The `if:` of the step whose `- name: <name>` line matches, from the
    stripped body. Returns None when the step or its `if:` is absent."""
    m = re.search(r'^      - name: ' + re.escape(name) + r'\s*$', stripped, re.M)
    if not m:
        return None
    # scan forward to the next step boundary
    rest = stripped[m.end():]
    nxt = re.search(r'^      - (name|uses):', rest, re.M)
    block = rest[:nxt.start()] if nxt else rest
    mi = re.search(r'^        if:\s*(.+)$', block, re.M)
    return mi.group(1).strip() if mi else None

FILER   = "Create issue on failure"
CLOSER  = "Close issue on success"
BEAT    = "Sentry check-in (final)"

# The six leg jobs (#12626 added test-webplat-mutations). Order is display
# order; the report job `needs` all six.
LEG_JOBS = ("test-webplat", "test-webplat-mutations", "test-bun", "test-scripts", "test-scripts-heavy", "test-infra")
import os
manifest_dir = os.path.dirname(runner_path)

# ---- (1) the filer must not inherit the implicit success() gate -------------
f_if = step_if(FILER)
if f_if is None:
    bad("(1) filer step and its if: exist", "step or if: not found")
elif "!cancelled()" not in f_if:
    bad("(1) filer if: carries !cancelled()",
        "GitHub ANDs an implicit success() into any if: with no status function, "
        "so without this the filer is SKIPPED on every setup-step failure -- "
        "the runs where the monitor knows least. if=" + f_if)
else:
    ok("(1) filer if: carries !cancelled() (defeats the implicit success())")

# ---- (2) filer fires on NOT-success, disjunctively over the six leg jobs ----
if f_if:
    has_or = "||" in f_if
    _needs_ne = [j for j in LEG_JOBS
                 if re.search(r"needs\." + j + r"\.result\s*!=\s*'success'", f_if)]
    if has_or and len(_needs_ne) == 6:
        ok("(2) filer fires on any leg result != success")
    else:
        bad("(2) filer fires on any leg result != success",
            f"matched={_needs_ne} -- a job/leg timeout is `cancelled` and a skipped leg is `skipped`; "
            "`== 'failure'` misses both, and && would need ALL to fail. if=" + f_if)

# ---- (3) closer is strict AND on success, over the six leg jobs ------------
c_if = step_if(CLOSER)
if c_if is None:
    bad("(3) closer step and its if: exist", "step or if: not found")
else:
    has_and = "&&" in c_if
    _needs_eq = [j for j in LEG_JOBS
                 if re.search(r"needs\." + j + r"\.result\s*==\s*'success'", c_if)]
    if has_and and len(_needs_eq) == 6:
        ok("(3) closer requires all six leg results == success")
    else:
        bad("(3) closer requires all six leg results == success",
            f"matched={_needs_eq} -- a loosened closer auto-closes the tracker while main is red -- "
            "defect B's consequence. if=" + c_if)
    if "always()" in c_if:
        bad("(3b) closer must NOT be always()",
            "always() closes the tracker regardless of the suite verdict")
    else:
        ok("(3b) closer is not always()")

# ---- (4) dry_run gates exactly the side-effecting steps --------------------
gated = [n for n in (FILER, CLOSER, BEAT)
         if (step_if(n) or "") and "!inputs.dry_run" in (step_if(n) or "")]
if len(gated) == 3:
    ok("(4) !inputs.dry_run gates all three side-effecting steps")
else:
    bad("(4) !inputs.dry_run gates all three side-effecting steps",
        "gated=" + repr(gated) + " -- a measurement dispatch would file, close, "
        "or post a check-in that masks a genuinely missed scheduled run")

# The boolean spelling is load-bearing: github.event.inputs.* is ALWAYS a string,
# so !github.event.inputs.dry_run is !'false' == false and would permanently
# disable all three gates -- defect A arriving through a rename.
if "github.event.inputs.dry_run" in stripped:
    bad("(4b) dry_run read via the typed `inputs` context",
        "github.event.inputs.* is a string; !'false' is false, silently disabling every gate")
else:
    ok("(4b) dry_run read via the typed `inputs` context, not github.event.inputs")

# ---- (5) the six leg jobs are the report's needs, referenced in lockstep ---
# A partial reference set means one leg's verdict is silently dropped from the
# filer, closer or heartbeat. The report job's needs: list is also asserted:
# a leg missing from it makes the report run BEFORE the leg finishes.
# The one job-block regex: every per-job body below (this check, (6), (12c), (S1)...) is cut by
# it, through _job_blocks or _in_job. A 2-space-indented `name:` line opens a block.
_JOB_BLOCK_RE = r'^  {job}:\s*\n(?P<b>(?:.*\n)*?)(?=^  [A-Za-z0-9_-]+:|\Z)'

def _job_blocks(text):
    return {m.group(1): m.group("b") for m in
            re.finditer(_JOB_BLOCK_RE.format(job=r'([A-Za-z0-9_-]+)'), text + "\n", re.M)}

_jobs_blocks = _job_blocks(stripped)
_rep = "report" in _jobs_blocks
_rep_body = _jobs_blocks.get("report", "")
_needs_decl = re.search(r'^    needs:\s*\[(?P<l>[^\]]*)\]', _rep_body, re.M)
_declared = [x.strip() for x in (_needs_decl.group("l").split(",") if _needs_decl else [])]
_missing_decl = [j for j in LEG_JOBS if j not in _declared]
if _rep and not _missing_decl:
    ok("(5) report needs: lists all six leg jobs")
else:
    bad("(5) report needs: lists all six leg jobs",
        f"declared={_declared} missing={_missing_decl} -- a leg outside needs: "
        "lets the report run before the leg finishes and drops its result")
if re.search(r'^    if:\s*always\(\)\s*$', _rep_body, re.M):
    ok("(5b) the report job runs under if: always()")
else:
    bad("(5b) the report job runs under if: always()",
        "a failed or cancelled leg would otherwise skip the reporter entirely")
_lockstep = []
for _j in LEG_JOBS:
    tok = "needs." + _j + ".result"
    _lockstep.append((tok, stripped.count(tok)))
_counts = {c for _, c in _lockstep}
if _counts and len(_counts) == 1 and _counts != {0}:
    ok(f"(5c) the six needs.*.result tokens are referenced in lockstep ({_lockstep[0][1]} each)")
else:
    bad("(5c) the six needs.*.result tokens are referenced in lockstep",
        repr(_lockstep) + " -- a partial reference set drops a leg's verdict")

# ---- (6) ceiling arithmetic -------------------------------------------------
# Each leg job's timeout-minutes must dominate the SUM of its DECLARED step ceilings plus
# MARGIN, the time the stage/upload/notice steps need to still run after a step kill: a JOB
# cancel skips every remaining step regardless of if: and the leg reports nothing -- the
# sharded shape of defect A. Every declared step ceiling counts, before or after the suite
# step: a setup step with its own ceiling (keyward-host's Setup Go, #13942 S1) spends job
# budget the suite then cannot use. An untimed step counts 0, so MARGIN holds only against
# the DECLARED ceilings. Every leg also runs untimed steps: checkout and the setup actions
# (setup-node with `cache: npm` in the webplat and bun legs, setup-terraform), the `npm ci` /
# `npm install -g` installs, the gitleaks curl, test-infra's `Install cloud-init` (bare
# apt-get, no timeout), and the webplat legs' apt step (bounded at 690 s by
# apt-install-retry.sh, W5). A stall in any of them spends the same job budget, so the
# post-kill stage/upload time is not guaranteed against them. Ceilings for those steps are
# out of scope for #13942 and deliberately not added here (CTO RV1). The
# suite's own ceiling is the step with `id: suite`, never the first in the job, and keeps
# the 10-minute leg floor. The run's envelope (what Sentry's
# max_runtime/margin must cover) is the SLOWEST leg's job ceiling plus the report job's.
# Read from parsed YAML, not an indent regex, so `- timeout-minutes: 5` as a step's first
# key and a quoted value both count; a ceiling that is not a whole number is a problem.
import yaml
MARGIN = 15
# The C loader when this PyYAML has it: the (6-C*) rows re-parse a mutated workflow each, and
# the pure-Python loader costs ~100 ms per parse. `stripped` itself is parsed once (_stripped_doc).
_YAML_LOADER = getattr(yaml, "CSafeLoader", yaml.SafeLoader)

def _load(text):
    return yaml.load(text, Loader=_YAML_LOADER)

def _jobs(doc):
    """A document that is not a mapping, or has no `jobs` mapping, is ZERO jobs (trips the
    leg-set check through bad(), never a crash)."""
    if not isinstance(doc, dict):
        return {}
    j = doc.get("jobs")
    return j if isinstance(j, dict) else {}

def _steps(doc, job):
    return _jobs(doc)[job]["steps"]

def _minutes(v):
    """A declared timeout-minutes as an int; None when absent, -1 when not a whole number."""
    if v is None:
        return None
    if isinstance(v, int) and not isinstance(v, bool):
        return v
    return int(v) if isinstance(v, str) and re.fullmatch(r'\s*\d+\s*', v) else -1

def _job_ceiling(doc, job):
    j = _jobs(doc).get(job)
    return _minutes(j.get("timeout-minutes")) if isinstance(j, dict) else None

def ceiling_problems(text, doc=None):
    """Every check (6) problem in a workflow text (or its already-parsed `doc`), plus the
    (job, ceiling, step sum) rows the checker actually visited; ([], rows) means clean."""
    jobs = _jobs(_load(text) if doc is None else doc)
    p, seen = [], []
    for j in LEG_JOBS:
        job = jobs.get(j)
        job = job if isinstance(job, dict) else {}
        jv = _minutes(job.get("timeout-minutes"))
        if jv is None or jv < 0:
            p.append(f"{j}: no job-level timeout-minutes" if jv is None else f"{j}: job timeout-minutes is not a whole number")
            continue
        steps = [s for s in (job.get("steps") or []) if isinstance(s, dict)]
        suite = next((s for s in steps if s.get("id") == "suite"), None)
        sv = _minutes(suite.get("timeout-minutes")) if suite else None
        if sv is None:
            p.append(f"{j}: no id: suite step with a timeout")
            continue
        vals = [(s.get("name") or s.get("uses") or s.get("id"), _minutes(s.get("timeout-minutes"))) for s in steps]
        odd = [str(n) for n, v in vals if v is not None and v < 0]
        if odd:
            p.append(f"{j}: step timeout-minutes not a whole number: {', '.join(odd)}")
            continue
        total = sum(v for _n, v in vals if v)
        seen.append((j, jv, total))
        if jv < total + MARGIN:
            p.append(f"{j}: job {jv} < sum of declared step ceilings {total} + {MARGIN} = {total + MARGIN}")
        if sv < 10:
            p.append(f"{j}: suite step {sv} < the 10-min leg floor")
    rj = jobs.get("report")
    rv = _minutes(rj.get("timeout-minutes")) if isinstance(rj, dict) else None
    if rv is None or rv < 0:
        p.append("report: no job-level timeout-minutes" if rv is None else "report: job timeout-minutes is not a whole number")
    return p, seen

_stripped_doc = _load(stripped)
_ceil_p, _ceil_seen = ceiling_problems(stripped, _stripped_doc)
_report_job = _job_ceiling(_stripped_doc, "report")
_leg_job_max = max([_job_ceiling(_stripped_doc, _j) or 0 for _j in LEG_JOBS] or [0])
_ROW6 = f"(6) each leg's job ceiling dominates the sum of its declared step ceilings + {MARGIN}, suite floor 10, report ceiling declared"
if _ceil_p:
    bad(_ROW6, "; ".join(_ceil_p))
else:
    ok(f"(6) leg job ceilings dominate the sum of their declared step ceilings +{MARGIN}, untimed steps 0 ("
       + ", ".join(f"{j} {jv}>={t}+{MARGIN}" for j, jv, t in _ceil_seen) + f"); report={_report_job}")

# (6) mutations: ceiling_problems runs on text, so the M-table harness below (YAML documents
# through parity/perm checks) never reaches it. Its own rows edit a copy of `stripped` inside
# one leg job and must turn it red with the NAMED problem; each first asserts the edit
# changed the text. Every needle number is derived from the unmodified workflow.
def _in_job(job, fn):
    def f(text):
        m = re.search(_JOB_BLOCK_RE.format(job=re.escape(job)), text + "\n", re.M)
        if not m:
            return text
        return (text + "\n")[:m.start("b")] + fn(m.group("b")) + (text + "\n")[m.end("b"):]
    return f

def _c_step_ceiling(step_name, minutes):
    """Set (or add) the step-level timeout-minutes of the named step; `minutes` is the literal text."""
    def f(b):
        m = re.search(r'^      - name: ' + re.escape(step_name) + r'\s*\n(?P<s>(?:(?!      - |  \S).*\n)*)', b, re.M)
        if not m:
            return b
        st = m.group("s")
        if re.search(r'^        timeout-minutes:\s*\S+', st, re.M):
            st = re.sub(r'^        timeout-minutes:\s*\S+', f"        timeout-minutes: {minutes}", st, count=1, flags=re.M)
        else:
            st = f"        timeout-minutes: {minutes}\n" + st
        return b[:m.start("s")] + st + b[m.end("s"):]
    return f

def _c_first_key_step(before_name, minutes):
    """Insert a step spelled with timeout-minutes as its list item's FIRST key."""
    def f(b):
        return re.sub(r'^(      - name: ' + re.escape(before_name) + r'\s*\n)',
                      f"      - timeout-minutes: {minutes}\n        name: Probe step\n        run: \"true\"\n" + r'\1',
                      b, count=1, flags=re.M)
    return f

def _pristine_steps(job):
    j = _jobs(_stripped_doc).get(job)
    return [s for s in ((j.get("steps") if isinstance(j, dict) else None) or []) if isinstance(s, dict)]

def _pristine_step(job, name):
    for s in _pristine_steps(job):
        if s.get("name") == name:
            return _minutes(s.get("timeout-minutes")) or 0
    return 0

def _pristine_sum(job):
    """The job's declared step-ceiling sum, from the pristine parse -- NOT from the checker's own
    _ceil_seen, so a checker that sums one job's steps wrongly cannot also write its own needle."""
    return sum(_minutes(s.get("timeout-minutes")) or 0 for s in _pristine_steps(job))

# test-webplat's untimed apt step (the step installing bubblewrap), located by its pristine run text.
_wp_apt = next((s.get("name") for s in _pristine_steps("test-webplat")
                if "apt-install-retry.sh" in str(s.get("run", "")) and s.get("timeout-minutes") is None), None)

def _c_first_last_step(first_min, last_min):
    """Give the job's FIRST and LAST steps a step-level ceiling, whatever each step's first key
    (test-bun's first step is `- uses: actions/checkout`, which _c_step_ceiling cannot name)."""
    def f(b):
        sm = re.search(r'^    steps:\s*\n', b, re.M)
        heads = list(re.finditer(r'^      - .*\n', b[sm.end():], re.M)) if sm else []
        if len(heads) < 2:
            return b
        o = sm.end()
        b = b[:o + heads[-1].end()] + f"        timeout-minutes: {last_min}\n" + b[o + heads[-1].end():]
        return b[:o + heads[0].end()] + f"        timeout-minutes: {first_min}\n" + b[o + heads[0].end():]
    return f

# C15's expected total: the pristine step sum with the first and last steps' ceilings replaced
# by 3 and 4, so a checker that drops either end of the step list (vals[1:], vals[:-1]) misses it.
_bun_steps = _pristine_steps("test-bun")
_bun_ends_sum = (_pristine_sum("test-bun") + 3 + 4
                 - sum(_minutes(s.get("timeout-minutes")) or 0 for s in (_bun_steps[:1] + _bun_steps[-1:])))

_seen = {j: (jv, t) for j, jv, t in _ceil_seen}
_bun_t = _seen.get("test-bun", (0, 0))[1]
_bun_go = _pristine_step("test-bun", "Setup Go (keyward-host)")
def _sum_needle(job, total):
    return f"{job}: job {_seen.get(job, (0, 0))[0]} < sum of declared step ceilings {total} + {MARGIN} = {total + MARGIN}"

_C_ROWS = [
    ("C1", "test-bun's Setup Go ceiling raised to 10", _in_job("test-bun", _c_step_ceiling("Setup Go (keyward-host)", 10)),
     (_sum_needle("test-bun", _bun_t - _bun_go + 10),)),
    ("C2", "test-bun's suite step loses `id: suite`", _in_job("test-bun", lambda b: re.sub(r'^        id: suite\s*\n', "", b, count=1, flags=re.M)),
     ("test-bun: no id: suite step with a timeout",)),
    ("C3", "a second test-bun setup step gains a 10-minute ceiling", _in_job("test-bun", _c_step_ceiling("Setup Node.js", 10)),
     (_sum_needle("test-bun", _bun_t + 10),)),
    ("C4", "test-bun's suite ceiling lowered to 9", _in_job("test-bun", lambda b: re.sub(r'^(        id: suite\s*\n        timeout-minutes:\s*)\d+', r'\g<1>9', b, count=1, flags=re.M)),
     ("test-bun: suite step 9 < the 10-min leg floor",)),
    ("C5", "a test-bun step AFTER the suite (Stage leg report) gains a 10-minute ceiling", _in_job("test-bun", _c_step_ceiling("Stage leg report", 10)),
     (_sum_needle("test-bun", _bun_t + 10),)),
    ("C6", "test-bun loses its job-level timeout-minutes", _in_job("test-bun", lambda b: re.sub(r'^    timeout-minutes:\s*\d+\s*\n', "", b, count=1, flags=re.M)),
     ("test-bun: no job-level timeout-minutes",)),
    ("C7", "a test-bun step spelled `- timeout-minutes: 10` (first key) is counted", _in_job("test-bun", _c_first_key_step("Setup Node.js", 10)),
     (_sum_needle("test-bun", _bun_t + 10),)),
    ("C8", "test-bun's Setup Go ceiling quoted as \"10\" is counted", _in_job("test-bun", _c_step_ceiling("Setup Go (keyward-host)", '"10"')),
     (_sum_needle("test-bun", _bun_t - _bun_go + 10),)),
    ("C10", "test-bun's Setup Go ceiling set to 7.5 (not a whole number)", _in_job("test-bun", _c_step_ceiling("Setup Go (keyward-host)", "7.5")),
     ("test-bun: step timeout-minutes not a whole number: Setup Go (keyward-host)",)),
    ("C11", "report loses its job-level timeout-minutes", _in_job("report", lambda b: re.sub(r'^    timeout-minutes:\s*\d+\s*\n', "", b, count=1, flags=re.M)),
     ("report: no job-level timeout-minutes",)),
    ("C12", "report's job ceiling set to 7.5", _in_job("report", lambda b: re.sub(r'^(    timeout-minutes:\s*)\d+', r'\g<1>7.5', b, count=1, flags=re.M)),
     ("report: job timeout-minutes is not a whole number",)),
    ("C13", "report's job ceiling set to -5", _in_job("report", lambda b: re.sub(r'^(    timeout-minutes:\s*)\d+', r'\g<1>-5', b, count=1, flags=re.M)),
     ("report: job timeout-minutes is not a whole number",)),
    ("C14", "test-webplat's untimed apt step gains a 10-minute ceiling (needle from the pristine parse)",
     _in_job("test-webplat", _c_step_ceiling(_wp_apt, 10)) if _wp_apt else (lambda t: t),
     (f"test-webplat: job {_job_ceiling(_stripped_doc, 'test-webplat')} < sum of declared step ceilings "
      f"{_pristine_sum('test-webplat') + 10} + {MARGIN} = {_pristine_sum('test-webplat') + 10 + MARGIN}",)),
    ("C15", "test-bun's first and last steps gain 3- and 4-minute ceilings (needle from the pristine parse)",
     _in_job("test-bun", _c_first_last_step(3, 4)),
     (f"test-bun: job {_job_ceiling(_stripped_doc, 'test-bun')} < sum of declared step ceilings "
      f"{_bun_ends_sum} + {MARGIN} = {_bun_ends_sum + MARGIN}",)),
] + [
    (f"C9-{_j}", f"{_j}'s job ceiling lowered to one under its step sum + {MARGIN}",
     _in_job(_j, (lambda n: lambda b: re.sub(r'^(    timeout-minutes:\s*)\d+', r'\g<1>' + str(n), b, count=1, flags=re.M))(_seen.get(_j, (0, 0))[1] + MARGIN - 1)),
     (f"{_j}: job {_seen.get(_j, (0, 0))[1] + MARGIN - 1} < sum of declared step ceilings {_seen.get(_j, (0, 0))[1]} + {MARGIN}",))
    for _j in LEG_JOBS
]
for _id, _what, _fn, _needles in _C_ROWS:
    _row = f"(6-{_id}) {_what} -> red"
    if _ceil_p:
        bad(_row, "skipped: pristine check (6) is not clean, so no mutation row can discriminate")
        continue
    _mut = _fn(stripped)
    if _mut.rstrip("\n") == stripped.rstrip("\n"):
        bad(_row, "the edit did not change the text")
        continue
    _cp = ceiling_problems(_mut)[0]
    if all(any(n in q for q in _cp) for n in _needles):
        ok(_row)
    else:
        bad(_row, f"mutant survived or named the wrong problem: {_cp}")
ENVELOPE = _leg_job_max + (_report_job or 0)
if _report_job and ENVELOPE < 360:
    ok(f"(6b) the run envelope ({ENVELOPE} = slowest leg {_leg_job_max} + report {_report_job}) is under the 360-min inter-fire gap")
else:
    bad("(6b) the run envelope is under the 360-min inter-fire gap", f"envelope={ENVELOPE}")

# ---- (7) PIPESTATUS adjacency (the repo linter cannot see this) ------------
# `set -e` is a builtin, i.e. a pipeline, so bash RESETS PIPESTATUS after it.
# Anything between the pipeline and the read makes rc always 0 -- a silent false
# pass, strictly worse than the original bug.
run_lines = [l.rstrip() for l in stripped.splitlines()]
# Both invocation shapes: the test-all.sh legs and the test-webplat-mutations
# leg's direct `bash apps/web-platform/test/<battery>.test.sh` pipeline (#12626).
pipe_idx = [i for i, l in enumerate(run_lines)
            if re.search(r'bash (scripts/test-all\.sh|"apps/web-platform/test/)[^\n]*\|\s*tee', l)]
if not pipe_idx:
    bad("(7) suite invocations pipe into tee", "no `... | tee` pipeline found")
else:
    bad_sites = []
    for i in pipe_idx:
        nxt = run_lines[i + 1].strip() if i + 1 < len(run_lines) else ""
        if not re.match(r'^rc=\$\{PIPESTATUS\[0\]\}$', nxt):
            bad_sites.append((i + 1, nxt))
    if bad_sites:
        bad("(7) ${PIPESTATUS[0]} is read on the line IMMEDIATELY after the pipeline",
            f"offending={bad_sites} -- anything in between (notably `set -e`) resets "
            "PIPESTATUS and makes rc always 0")
    else:
        ok(f"(7) ${{PIPESTATUS[0]}} read immediately after each pipeline ({len(pipe_idx)} sites)")

    # and the captured rc must actually be surfaced to the engine
    if stripped.count('exit "$rc"') >= len(pipe_idx):
        ok("(7b) each captured rc is re-raised with exit \"$rc\"")
    else:
        bad("(7b) each captured rc is re-raised with exit \"$rc\"",
            "without it the step's status is `set -e`'s (0) and the whole fix is a no-op")

# ---- (8) failure marker must anchor on ^RED , not only [FAIL] -------------
# run-registered-suites.sh's own header: "a failing suite prints `RED <path>`,
# not `FAIL`. A `grep FAIL` over this runner's log returns zero hits on a failing
# run and reads as clean -- measured 2026-08-04 (#7220)."
# AMENDED 2026-08-11 (#7376): the anchor was widened to include `^UNACCOUNTED `, so this now
# asserts the two REQUIRED alternates are present rather than pinning the exact spelling.
# An exact-string pin would have to be edited for every legitimate widening, and editing it is
# indistinguishable from removing a required alternate. `^UNACCOUNTED ` is required for the
# same reason `^RED ` is: a suite whose wrapper is killed emits NEITHER PASS nor RED, so
# without it HAS_FAIL_MARKER stays 0 and the monitor titles the issue "did not complete ...
# usually a timeout" -- a cause it never measured, on the exact failure the runner's accounting
# assertion exists to catch.
# `grep [^']*-E` rather than `grep -E`: the alternates are what this asserts (see the
# comment above), so the EXTRACTOR must not pin flag adjacency. #7424 added `-m 20`, which
# left the exact-adjacency form matching nothing -- and `_alts` then came back EMPTY, which
# reports as "all three alternates missing" rather than as "the extraction broke". A check
# whose failure mode is indistinguishable from the defect it hunts is the class this file
# exists to keep out of the monitor.
#
# AMENDED for #8112: the display capture is now TWO greps (`red_hits` for `^RED |^UNACCOUNTED `,
# `fail_hits` for `^\[FAIL\]`) so early control `[FAIL]` lines cannot crowd a later `RED` out of a
# single 20-line cap. This still asserts the union of the display greps carries the three alternates;
# WHICH of them is a verdict input is (8h)'s question, and the behavioural rows below answer it.
_anchors = re.findall(r"(?:red_hits|fail_hits)=\$\(grep [^']*-E '([^']+)'", stripped)
_anchor = bool(_anchors)
_alts = "|".join(_anchors)
_required = ["^RED ", "^UNACCOUNTED ", "^\\[FAIL\\]"]
_missing = [a for a in _required if a not in _alts]
if _anchor and not _missing:
    ok("(8) failure-marker anchor carries ^RED , ^UNACCOUNTED and ^[FAIL]")
else:
    bad("(8) failure-marker anchor carries ^RED , ^UNACCOUNTED and ^[FAIL]",
        f"missing={_missing or '<anchor not found>'} in {_alts!r} -- the infra runner never "
        "emits [FAIL] itself; and without ^UNACCOUNTED a vanished suite sets no marker at all, "
        "so the monitor names a timeout that did not happen")

# ---- (8b) [KILLED] is a SEPARATE grep whose hits reach SUMMARY ------------
# scripts/test-all.sh now carries a THIRD result class. A suite terminated by a signal
# renders `[KILLED] <label> (exit=<rc>, signal-shaped 128+<n> = SIG<NAME>, <ms>ms)` and is
# NOT counted as a failure, because the runner did not measure what terminated it.
#
# Folding that marker into (8)'s grep breaks two things at once: it would set
# HAS_FAIL_MARKER, re-labelling an UNRESOLVED run "CI: main branch tests failing" -- the
# exact conflation the runner change removes -- and it would break (8) itself, whose regex
# ends on the literal `^\[FAIL\]'`. So the marker needs its own grep, its own variable, and
# its own classification arm.
KILLED_LITERAL = r"\^\\\[KILLED\\\]"        # matches the source text  ^\[KILLED\]

m_killed = re.search(
    r'^[ \t]*(?P<var>[A-Za-z_][A-Za-z0-9_]*)=\$\(grep\b.*' + KILLED_LITERAL,
    stripped, re.M)
killed_var = m_killed.group("var") if m_killed else None

if killed_var is None:
    bad("(8b) a separate grep matches the runner's ^[KILLED] marker",
        "without it a signal-terminated suite reaches the operator as either "
        "'main branch tests failing' (if folded into the ^RED grep) or as a body whose "
        "only content is tail -30 -- naming no suite at all")
elif killed_var in ("hits", "red_hits", "fail_hits", "gone_hits", "failed_breakdown", "short_fail"):
    bad("(8b) the ^[KILLED] grep uses a variable distinct from the failure greps'",
        f"var={killed_var!r} -- sharing a failure-verdict variable sets HAS_FAIL_MARKER, which "
        "re-labels an unresolved run as a failing one")
else:
    ok(f"(8b) ^[KILLED] is matched by its own grep into `{killed_var}` (not `hits`)")

    # THE APPEND IS THE WHOLE POINT. `hits` feeds BOTH HAS_FAIL_MARKER and SUMMARY; a
    # killed-only run whose hits never reach SUMMARY yields a body containing nothing but
    # `tail -30`, and the runner emits a contention epilogue plus up to four multi-line
    # infra NOTE blocks after its summary -- so a [KILLED] line 200 suites earlier is
    # outside that window. The operator gets an issue titled "terminated" naming no suite.
    if re.search(r'SUMMARY="\$\{SUMMARY\}\$\{' + re.escape(killed_var) + r'\}"', stripped):
        ok(f"(8b-i) the ^[KILLED] hits are appended to SUMMARY via ${{{killed_var}}}")
    else:
        bad(f"(8b-i) the ^[KILLED] hits are appended to SUMMARY via ${{{killed_var}}}",
            "without the append the issue body is `tail -30` only, and the [KILLED] line "
            "sits outside that window -- an issue titled 'terminated' that names no suite")

    # SHAPE-anchored, not prefix-anchored: the capture file is arbitrary suite stdout, so a
    # bare `^\[KILLED\]` is forgeable by any suite that prints it.
    if re.search(KILLED_LITERAL + r' \.\+ \\\(exit=', stripped):
        ok("(8b-ii) the ^[KILLED] grep is shape-anchored, not prefix-anchored")
    else:
        bad("(8b-ii) the ^[KILLED] grep is shape-anchored, not prefix-anchored",
            "a bare ^\\[KILLED\\] prefix is forgeable by any suite that prints the token "
            "in its own stdout (cq-assert-anchor-not-bare-token)")

    # LENGTH bound as well as line bound. One 100 KB line pushes the body past GitHub's
    # 65536-character issue limit, `gh issue create` fails, and the monitor files NOTHING
    # on a broken main -- an alarm that dies exactly when it is needed.
    killed_line = stripped[m_killed.start():].split("\n")[0]
    has_line_bound = bool(re.search(r'-m\s*\d+', killed_line) or re.search(r'head\s+-\d+', killed_line))
    has_len_bound = "cut -c1-" in killed_line
    if has_line_bound and has_len_bound:
        ok("(8b-iii) the ^[KILLED] capture is bounded in both line count and line length")
    else:
        bad("(8b-iii) the ^[KILLED] capture is bounded in both line count and line length",
            f"line_bound={bool(has_line_bound)} len_bound={bool(has_len_bound)} -- an "
            "unbounded excerpt pushes the body past GitHub's 65536-char limit and the "
            "filer creates no issue at all")

# ---- (8c) the killed grep runs BEFORE the redactor -------------------------
# The [KILLED] line's own fields carry no secret, but this change alters WHAT ENTERS the
# body (hits -> hits u killed_hits u tail), and the ordering that keeps the new content
# redacted was asserted nowhere. A later edit appending after REDACTED= would ship raw.
if m_killed:
    red_m = re.search(r'^[ \t]*REDACTED=\$\(', stripped, re.M)
    if not red_m:
        bad("(8c) the killed grep precedes the redaction pass", "no REDACTED= assignment found")
    elif m_killed.start() < red_m.start():
        ok("(8c) the ^[KILLED] hits are appended BEFORE the redaction pass")
    else:
        bad("(8c) the ^[KILLED] hits are appended BEFORE the redaction pass",
            "this repo is PUBLIC and `tee` captures raw stdout before the runner's masking "
            "pass; content appended after REDACTED= is published unredacted")

# ---- (8d) a FOURTH arm, ordered after the failure arm ----------------------
fail_arm   = re.search(r'^[ \t]*elif \[\[ "\$HAS_FAIL_MARKER" == "1" \]\]; then', stripped, re.M)
killed_arm = re.search(r'^[ \t]*elif \[\[ "\$HAS_KILLED_MARKER" == "1" \]\]; then', stripped, re.M)
if not killed_arm:
    bad("(8d) a fourth classification arm keys on HAS_KILLED_MARKER",
        "without it a terminated suite is reported under 'Run did not complete', a heading "
        "whose lede names a cause the job never measured")
elif not fail_arm or fail_arm.start() > killed_arm.start():
    bad("(8d) the killed arm is ordered AFTER the failure arm",
        "failure must dominate: a run with both a real [FAIL] and a [KILLED] is a failing "
        "run, and calling it merely 'terminated' would hide the failure")
else:
    ok("(8d) a fourth HAS_KILLED_MARKER arm exists, ordered after the failure arm")

if re.search(r'^[ \t]*HAS_KILLED_MARKER=0[ \t]*$', stripped, re.M):
    ok("(8d-i) HAS_KILLED_MARKER is initialised, like HAS_FAIL_MARKER")
else:
    bad("(8d-i) HAS_KILLED_MARKER is initialised, like HAS_FAIL_MARKER",
        "under `set -u` an unset flag aborts the step at the arm chain; without `set -u` it "
        "is the empty string and the arm can never be selected")

# ---- (8e) no LEDE names a cause the job did not measure --------------------
# The pre-existing third arm said "This is usually a step or job timeout". The job measures
# a step OUTCOME, never a reason; `usually` is not in lint-diagnosis-claims.sh's CLAIM
# regex, which is why that line survived the ADR-166 gate. It is still a miss.
lede_lines = re.findall(r'^[ \t]*LEDE=.*$', stripped, re.M)
if not lede_lines:
    bad("(8e) LEDE assignments exist", "none found")
else:
    timeouty = [l.strip()[:120] for l in lede_lines if "timeout" in l.lower()]
    if timeouty:
        bad("(8e) no LEDE names a timeout the job did not measure",
            f"offenders={timeouty} -- a step outcome of `cancelled` is what was MEASURED; "
            "the reason for it was not, and naming one sends the operator after a phantom")
    else:
        ok(f"(8e) no LEDE names a timeout the job did not measure ({len(lede_lines)} arms)")

    disclaimed = [l for l in lede_lines if "did not measure what terminated" in l]
    if disclaimed:
        ok("(8e-i) the killed arm's LEDE states the run is unresolved, not a verdict on main")
    else:
        bad("(8e-i) the killed arm's LEDE states the run is unresolved, not a verdict on main",
            "an issue that reads as 'main is broken' over a run that measured nothing is the "
            "misattribution this arm exists to prevent")

# ---- (8f) `Actions required` is derived per arm, not hardcoded -------------
# Left hardcoded, the operator gets an issue titled "...was terminated before it could
# report", a lede that says "this issue is not a statement that main is broken", and then
# three numbered instructions to find the bad commit and revert it -- the only actionable
# text on the page, and it is wrong for this arm.
if re.search(r'echo "1\. Identify the commit that introduced the failure"', stripped):
    bad("(8f) the Actions block is derived per arm, not hardcoded across all of them",
        "the revert instructions are still emitted literally, so the killed arm tells a "
        "non-technical operator to revert a commit on a run that reported no failure")
elif not re.search(r'printf .%s\\n. "\$\{ACTIONS\[@\]\}"', stripped):
    bad("(8f) the Actions block renders the per-arm ACTIONS array",
        "no `printf '%s\\n' \"${ACTIONS[@]}\"` render found in the issue body")
else:
    ok("(8f) the Actions block renders a per-arm ACTIONS array")

if killed_arm:
    tail_after = stripped[killed_arm.end():]
    arm_end = re.search(r'^[ \t]*(else|fi)[ \t]*$', tail_after, re.M)
    killed_block = tail_after[:arm_end.start()] if arm_end else tail_after
    has_rerun  = "gh workflow run main-health-monitor.yml" in killed_block
    has_revert = "revert the breaking change" in killed_block
    if has_rerun and not has_revert:
        ok("(8f-i) the killed arm's actions name a re-run and prescribe no revert")
    else:
        bad("(8f-i) the killed arm's actions name a re-run and prescribe no revert",
            f"rerun={has_rerun} revert={has_revert} -- the arm's own lede says no suite "
            "reported a failure, so a revert instruction contradicts the issue it is on")

# ---- (8g) the comment path emits the arm's LEDE ---------------------------
# Runs 2, 3, 4 ... of a flapping killed suite each append "still not passing" under a fixed
# sentence, an escalating claim that main is broken produced by a runner that measured
# nothing. The arm's LEDE is the one sentence that must survive into the comment.
cm = re.search(r'Main branch health check still not passing(?:.*\n)*?.*issue-comment\.md', stripped)
if not cm:
    bad("(8g) the existing-tracker comment path is present", "comment block not found")
elif '${LEDE}' in cm.group(0):
    ok("(8g) the existing-tracker comment emits the arm's LEDE")
else:
    bad("(8g) the existing-tracker comment emits the arm's LEDE",
        "without it every follow-up comment on a flapping killed suite reads as a stronger "
        "claim that main is broken, from a runner that measured nothing")

# ---- (8h) a bare `[FAIL]` is a DISPLAY line, never a verdict input (#8112) --
# Seven `[FAIL]` lines in #8112's body were self-labelled EXPECTED positive controls printed by
# suites that exercise their own fail() helper, yet they selected the "tests failing" arm while the
# runner's own breakdown said `0 failed`. The verdict is the runner's: a `^RED `/`^UNACCOUNTED `
# line, or a printed breakdown with at least one failed suite. Asserted structurally here (what
# feeds HAS_FAIL_MARKER) and behaviourally below (what the arms actually select).
_verdict = re.search(r'^[ \t]*if \[\[ (?P<cond>[^\n]*) \]\]; then\n[ \t]*HAS_FAIL_MARKER=1', stripped, re.M)
_vcond = _verdict.group("cond") if _verdict else ""
_bd = re.search(r"failed_breakdown=\$\(grep [^']*-E '([^']+)'", stripped)
_bd_re = _bd.group(1) if _bd else ""
_vproblems = []
if not _verdict:
    _vproblems.append("no `if [[ ... ]]; then HAS_FAIL_MARKER=1` verdict statement found")
else:
    if "red_hits" not in _vcond:
        _vproblems.append("verdict does not read the RED/UNACCOUNTED capture")
    if "failed_breakdown" not in _vcond:
        _vproblems.append("verdict does not read the runner's failed-suite breakdown")
    if "fail_hits" in _vcond:
        _vproblems.append("verdict reads the bare [FAIL] capture")
if "^RED " not in "".join(re.findall(r"red_hits=\$\(grep [^']*-E '([^']+)'", stripped)) or \
   "^UNACCOUNTED " not in "".join(re.findall(r"red_hits=\$\(grep [^']*-E '([^']+)'", stripped)):
    _vproblems.append("red_hits grep lacks ^RED / ^UNACCOUNTED")
if "[1-9][0-9]* failed" not in _bd_re:
    _vproblems.append("breakdown regex does not require a NON-ZERO failed count ([1-9][0-9]* failed)")
if _vproblems:
    bad("(8h) the verdict reads RED/UNACCOUNTED and a failing breakdown, never a bare [FAIL]",
        "; ".join(_vproblems))
else:
    ok("(8h) the verdict reads RED/UNACCOUNTED and a failing breakdown, never a bare [FAIL]")

# The breakdown shape is the RUNNER's. Derive a sample line from the `=== $suites suites:` echo in
# scripts/test-all.sh instead of typing one, so a runner-side rename reds this suite rather than
# leaving the workflow matching a line the runner no longer prints.
_echo = None
for _l in open(runner_path).read().splitlines():
    if re.match(r'^\s*echo "=== \$suites suites: ', _l):
        _echo = _l.strip()
        break
if _echo is None or not _bd_re:
    bad("(8h-i) the breakdown regex matches the line the runner prints",
        f"runner echo found={_echo is not None} workflow regex found={bool(_bd_re)}")
else:
    def _sample(failed, killed):
        t = _echo[len('echo "'):-1]
        t = t.replace("$failed", str(failed)).replace("$killed", str(killed))
        t = re.sub(r"\$\(\(.*?\)\)", "7", t)
        t = re.sub(r"\$\{[A-Za-z_]+\}", "", t)
        t = re.sub(r"\$[A-Za-z_]+", "9", t)
        return t
    try:
        _rx = re.compile(_bd_re)
        _m_fail = bool(_rx.search(_sample(2, 0)))
        _m_zero = bool(_rx.search(_sample(0, 0)))
        _m_kill = bool(_rx.search(_sample(0, 3)))
    except re.error as e:
        _m_fail = _m_zero = _m_kill = None
        bad("(8h-i) the breakdown regex matches the line the runner prints", f"regex error: {e}")
    if _m_fail is not None:
        if _m_fail and not _m_zero and not _m_kill:
            ok("(8h-i) the breakdown regex matches the runner's failing line and rejects 0-failed and killed-only")
        else:
            bad("(8h-i) the breakdown regex matches the runner's failing line and rejects 0-failed and killed-only",
                f"failed=2 -> {_m_fail}; failed=0 -> {_m_zero}; killed-only -> {_m_kill}; "
                f"sample={_sample(2, 0)!r}")

# ---- (8i) the unfiltered raw tail append is gone (#8112) -------------------
# `SUMMARY="${SUMMARY}$(tail -30 "$file")"` re-added the raw last 30 lines after the filtered
# append, which duplicated the tail in the body AND defeated the `SOLEUR| ` filter on a PUBLIC
# issue. The behavioural harness evaluated only the filtered expression, so nothing guarded it.
_raw_tail = re.findall(r'\$\(tail -\d+ "\$file"\)', stripped)
if _raw_tail:
    bad("(8i) no unfiltered `tail` of the capture reaches the public body",
        f"found {len(_raw_tail)} raw tail append(s); the `grep -v '^SOLEUR| '` filter is bypassed")
else:
    ok("(8i) no unfiltered `tail` of the capture reaches the public body")

# ---- (8k) each leg's elapsed seconds reach the status.env + notice (#8112) --
# A step the ceiling kills never writes elapsed_s, so an absent figure marks
# that sample as CENSORED: the next ceiling derivation reads uncensored figures
# from ordinary runs. The WIRING is the property, asserted per leg job: the
# suite step starts t0 and writes elapsed_s BEFORE `exit "$rc"`; the stage step
# writes it (numeric-guarded) into status.env and the ${LEG_ID}_elapsed_s token
# of the leg's ::notice::.
def _step_block(name):
    # `stripped` is a "\n".join — it never ends in a newline, so `(?:.*\n)*?`
    # cannot consume the file's LAST line and the `\Z` arm of the lookahead
    # never fires. Search the newline-completed text so the last step is
    # extractable too (#9082's MWb row caught this on its first run).
    m = re.search(r'^      - name: ' + re.escape(name) + r'\s*$(?P<b>(?:.*\n)*?)(?=^      - (?:name|uses):|\Z)',
                  stripped + "\n", re.M)
    return m.group("b") if m else ""

_kproblems = []
for _sname in ("Run test suite", "Run infra suites", "Run mutation battery"):
    for _m in re.finditer(r'^      - name: ' + re.escape(_sname) + r'\s*$', stripped, re.M):
        _rest = stripped[_m.end():]
        _nxt = re.search(r'^      - (?:name|uses):', _rest, re.M)
        _sb = _rest[:_nxt.start()] if _nxt else _rest
        _w = _sb.find('echo "elapsed_s=${elapsed}" >> "$GITHUB_OUTPUT"')
        _x = _sb.find('exit "$rc"')
        if _w < 0:
            _kproblems.append(f"a {_sname!r} step never writes elapsed_s")
        elif _x < 0 or _w > _x:
            _kproblems.append(f"a {_sname!r} step writes elapsed_s after exit")
        if "t0=$SECONDS" not in _sb:
            _kproblems.append(f"a {_sname!r} step never starts its timer")
_n_suite = len(re.findall(r'^        id: suite\s*$', stripped, re.M))
if _n_suite != 6:
    _kproblems.append(f"expected 6 `id: suite` leg suite steps, found {_n_suite}")
_n_status = stripped.count("printf 'elapsed_s=%s\\n'")
if _n_status != 6:
    _kproblems.append(f"expected 6 status.env elapsed_s writes, found {_n_status}")
if stripped.count("${LEG_ID}_elapsed_s") < 6:
    _kproblems.append("fewer than 6 ${LEG_ID}_elapsed_s notice tokens")
if stripped.count("^[0-9]+$") < 12:
    _kproblems.append(f"numeric guards (^[[0-9]+$) found {stripped.count('^[0-9]+$')}, expected >= 12 (stage step x2 per leg)")
_rbb = _step_block("Record step outcomes")
if 'mint=${{ steps.mintwatch.outputs.verdict }}' not in _rbb and "mint=" not in _rbb:
    _kproblems.append("the aggregate notice lacks mint=")
if "legs=${reported}/${expected}" not in _rbb:
    _kproblems.append("the aggregate notice lacks legs=<reported>/<expected>")
if _kproblems:
    bad("(8k) per-leg elapsed seconds reach status.env and the leg notice", "; ".join(_kproblems))
else:
    ok("(8k) per-leg elapsed seconds reach status.env and the leg notice")

# ---- (G2) Guard 2: the Sentry cron monitor's envelope tracks the job ceiling (#8112) --------
# The monitor sends ONE terminal check-in, so max_runtime_minutes is decorative and the margin
# must cover the WHOLE run. Both are coupled to the workflow's job-level timeout-minutes and
# nothing pinned the relation: the TF comments said 65 while the workflow said 75.
_tf = open(sentry_tf_path).read()
_tf_s = "\n".join(l for l in _tf.splitlines() if not re.match(r'^\s*#', l))
_blocks = re.findall(r'^resource "sentry_cron_monitor" "[^"]+" \{\n(.*?)^\}', _tf_s, re.M | re.S)
_mine = [b for b in _blocks if re.search(r'^\s*name\s*=\s*"main-health-monitor"\s*$', b, re.M)]
if len(_mine) != 1:
    bad("(G2) exactly one sentry_cron_monitor block is named main-health-monitor",
        f"found {len(_mine)} of {len(_blocks)} sentry_cron_monitor block(s) -- a missing block must "
        "be a RED, not a skip, or the parity guard passes over zero blocks")
elif not (_report_job and _leg_job_max):
    bad("(G2) the workflow's run envelope is readable", "no leg job / report timeout-minutes")
else:
    _mr = re.search(r'^\s*max_runtime_minutes\s*=\s*(\d+)\s*$', _mine[0], re.M)
    _cm = re.search(r'^\s*checkin_margin_minutes\s*=\s*(\d+)\s*$', _mine[0], re.M)
    if not _mr or not _cm:
        bad("(G2) max_runtime_minutes and checkin_margin_minutes are numeric literals",
            f"max_runtime={bool(_mr)} margin={bool(_cm)}")
    else:
        _job = ENVELOPE; _mrv = int(_mr.group(1)); _cmv = int(_cm.group(1))
        _gp = []
        if _mrv != _job:
            _gp.append(f"max_runtime_minutes={_mrv} != run envelope={_job} (slowest leg {_leg_job_max} + report {_report_job})")
        if _cmv < _job + 25:
            _gp.append(f"checkin_margin_minutes={_cmv} < envelope+25={_job + 25} (a healthy slow run would page)")
        if _cmv >= 360:
            _gp.append(f"checkin_margin_minutes={_cmv} >= the 360-min inter-fire gap (a dropped run would never page)")
        if _gp:
            bad("(G2) Sentry max_runtime/margin track the workflow run envelope", "; ".join(_gp))
        else:
            ok(f"(G2) Sentry max_runtime ({_mrv}) == run envelope ({_job}); margin {_cmv} in [{_job + 25}, 360)")

# The heartbeat's monitor-slug must be the Terraform resource's `name`: a typo'd slug checks in to
# a monitor that does not exist, so the real one pages as missed on every healthy run.
_slug = re.search(r'^\s*monitor-slug:\s*(\S+)\s*$', stripped, re.M)
if _slug and _slug.group(1) == "main-health-monitor":
    ok("(G2b) the Sentry heartbeat's monitor-slug is the Terraform monitor's name")
else:
    bad("(G2b) the Sentry heartbeat's monitor-slug is the Terraform monitor's name",
        f"slug={_slug.group(1) if _slug else None!r}")

# ---- (CG) a dry run must not share the cron run's concurrency group (#8112) ----------------
# A healthy run is ~110 minutes, so a manual or measurement dispatch queued in the same group
# within that window before a 6-hourly slot delays the scheduled run past the Sentry margin, and a
# dry run sends no check-in to say so.
if re.search(r"^  group: main-health-monitor\$\{\{ inputs\.dry_run && '[^']+' \|\| '' \}\}\s*$", stripped, re.M):
    ok("(CG) a dry run gets its own concurrency group")
else:
    bad("(CG) a dry run gets its own concurrency group",
        "the group does not branch on inputs.dry_run: a manual dispatch can queue the scheduled run "
        "behind it and trip the Sentry missed-check-in alarm")

# ---- (9) closer may only retire trackers this monitor filed ---------------
sentinel = "<!-- soleur:main-health-monitor -->"
if stripped.count(sentinel) >= 2:
    ok("(9) filer writes a sentinel and the closer consults it")
else:
    bad("(9) filer writes a sentinel and the closer consults it",
        f"occurrences={stripped.count(sentinel)} -- selecting on the label alone lets "
        "this job close a HUMAN-filed tracker about a failure class it never ran "
        "(#5393 Playwright-401 and #5372 dev-Supabase are real examples)")

# ---- (10) no pipeline whose status is discarded in setup steps ------------
# defect B's shape: `cmd | tail` under bash -e (pipefail OFF) always exits 0.
#
# AMENDED 2026-08-10 (#7376) — deliberately, not worked around. The excerpt builder gained
# `grep -v '^SOLEUR| ' "$file" | tail -30`, which matches all three offender conditions and
# would otherwise red this check.
#
# The exemption is sound because defect B is about DISCARDING A PRODUCER'S VERDICT. This
# producer has no verdict to discard: it is a display filter over a file whose non-emptiness
# the enclosing `if [[ -s "$file" ]]` already established, and `grep -v`'s exit status here
# encodes only "did every line match the filter" — which is not an error condition, it is the
# fully-dumped case. Propagating it would make the monitor abort and file NOTHING in exactly
# the situation it exists to report.
#
# Keyed on the literal filter, so this exempts THAT line and nothing else — any other
# `| tail` still trips. Deliberately NOT spelled `grep -E -v` to slip past the substring
# exemption above, which would have widened the blind spot instead of narrowing it.
DISPLAY_FILTER_EXEMPT = "grep -v '^SOLEUR| '"
offenders = [l.strip() for l in run_lines
             if re.search(r'\|\s*(tail|head)\b', l)
             and 'PIPESTATUS' not in l
             and 'grep -E' not in l
             and DISPLAY_FILTER_EXEMPT not in l]
if offenders:
    bad("(10) no setup pipeline silently discards its producer's exit status",
        f"offenders={offenders} -- this is defect B's exact shape")
else:
    ok("(10) no setup pipeline silently discards its producer's exit status")

# ---- (12) JOBS: no pin ANYWHERE now ------------------------------------------
# #9410 removed the last pin: it existed only because the `all` step nested the
# infra runner on a branch diff, and no leg runs `all` any more. The soak
# probe's `pins >= 2` gate on main reads the same comment-stripped file, so a
# restored pin at ANY scope must red here.
JOBS_TOKEN = re.compile(r'(?<![A-Za-z0-9_])["\']?JOBS["\']?\s*[:=]')
_n_jobs = len(JOBS_TOKEN.findall(stripped))
if _n_jobs == 0:
    ok("(12) no JOBS assignment exists anywhere in the workflow")
else:
    bad("(12) no JOBS assignment exists anywhere in the workflow",
        f"found {_n_jobs} -- no leg runs TEST_GROUP=all, so no nested infra run needs the pin")

# ---- (12c) every job on the pinned runner label ------------------------------
# The soak evidence ran on ubuntu-24.04; `ubuntu-latest` floats to a newer
# image. Every job in this workflow -- legs and report -- is pinned to the same
# label infra-validation's deploy-script-tests job uses, so one cannot drift
# off the other.
def _job_runs_on_all(text):
    out = {}
    for _name, _body in _job_blocks(text).items():
        r = re.search(r'^    runs-on:\s*(\S+)\s*$', _body, re.M)
        out[_name] = r.group(1) if r else None
    return out

_iv_raw = open(infra_validation_path).read()
_iv_stripped = "\n".join(l for l in _iv_raw.splitlines() if not re.match(r'^\s*#', l))
_iv_ro = _job_runs_on_all(_iv_stripped).get("deploy-script-tests")
_ro_map = {k: v for k, v in _job_runs_on_all(stripped).items() if k in LEG_JOBS + ("report",)}
_bad_ro = {k: v for k, v in _ro_map.items() if v != _iv_ro or (v and "latest" in v)}
if _iv_ro and not _bad_ro and len(_ro_map) == 7:
    ok(f"(12c) all seven jobs run on {_iv_ro}, the same pinned label as deploy-script-tests")
else:
    bad("(12c) all seven jobs run on the same pinned label as deploy-script-tests",
        f"iv={_iv_ro} monitor={_ro_map} bad={_bad_ro}")

# ---- (S1) the matrices match the ADR-240 manifests' declared n --------------
# The manifest is the assignment; the matrix's literal N must equal the `# n=`
# line or the runner degrades to positional assignment and the duration-aware
# pin is silently dead.
def _manifest_n(path):
    try:
        for _l in open(path).read().splitlines():
            if _l.startswith("# n="):
                return int(_l[4:])
    except OSError:
        pass
    return None
def _job_matrix(job):
    _b = _jobs_blocks.get(job, "")
    _m = re.search(r'^        shard:\s*\[(?P<l>[^\]]*)\]', _b, re.M)
    return [x.strip().strip('"\'') for x in (_m.group("l").split(",") if _m else [])]
_s1p = []
_n_by_group = {}
for _job, _mf in (("test-scripts", "suite-shard-legs.tsv"),
                  ("test-scripts-heavy", "suite-shard-legs-heavy.tsv")):
    _n = _manifest_n(manifest_dir + "/" + _mf)
    _n_by_group[_job] = _n
    _sh = _job_matrix(_job)
    _want = [f"{i}/{_n}" for i in range(1, (_n or 0) + 1)]
    if _n is None:
        _s1p.append(f"{_mf}: no # n= line")
    elif _sh != _want:
        _s1p.append(f"{_job} matrix={_sh} != manifest n={_n} ({_want})")
if _job_matrix("test-webplat") != ["1/2", "2/2"]:
    _s1p.append(f"test-webplat matrix={_job_matrix('test-webplat')} != 1/2..2/2")
if _s1p:
    bad("(S1) shard matrices match the ADR-240 manifests", "; ".join(_s1p))
else:
    ok(f"(S1) shard matrices match the ADR-240 manifests "
       f"(light={_n_by_group['test-scripts']}, "
       f"heavy={_n_by_group['test-scripts-heavy']}, webplat=2)")

# ---- (S2) SCRIPTS_SHARD is bound to matrix.shard on the two scripts jobs ------
_s2p = []
for _j in ("test-scripts", "test-scripts-heavy"):
    _b = _jobs_blocks.get(_j, "")
    if "SCRIPTS_SHARD: ${{ matrix.shard }}" not in _b:
        _s2p.append(f"{_j}: SCRIPTS_SHARD not bound to matrix.shard")
    if not re.search(r'TEST_GROUP:\s*' + _j.replace("test-", "scripts" if _j == "test-scripts" else "scripts-heavy") + r'\b', _b):
        pass  # TEST_GROUP check folded below
if _s2p:
    bad("(S2) SCRIPTS_SHARD bound to matrix.shard on both scripts jobs", "; ".join(_s2p))
else:
    ok("(S2) SCRIPTS_SHARD bound to matrix.shard on test-scripts and test-scripts-heavy")

# The group each leg asks for: a leg whose TEST_GROUP drifts silently runs a
# different suite set under the same leg name.
_tg = {"test-webplat": "webplat", "test-bun": "bun", "test-scripts": "scripts",
       "test-scripts-heavy": "scripts-heavy", "test-infra": "infra"}
_tgp = [f"{j}: TEST_GROUP={_tg[j]} not found" for j in _tg
        if not re.search(r'TEST_GROUP:\s*' + _tg[j] + r'\s*$', _jobs_blocks.get(j, ""), re.M)]
if _tgp:
    bad("(S2b) every leg declares its TEST_GROUP", "; ".join(_tgp))
else:
    ok("(S2b) every leg declares its TEST_GROUP")

# ---- (S3) leg reports: one artifact per leg, one download, one expected set ---
_s3p = []
if "pattern: monitor-leg-*" not in stripped:
    _s3p.append("report job does not download pattern monitor-leg-*")
if "path: /tmp/leg-reports" not in stripped:
    _s3p.append("leg reports are not downloaded to /tmp/leg-reports")
_up = re.findall(r'name:\s*monitor-leg-([A-Za-z0-9_${{}}.\-]+)', stripped)
if len(_up) != 6:
    _s3p.append(f"expected 6 monitor-leg-* upload steps, found {len(_up)}: {_up}")
if _s3p:
    bad("(S3) one monitor-leg-* artifact per leg job and a patterned download", "; ".join(_s3p))
else:
    ok("(S3) one monitor-leg-* artifact per leg job and a patterned download")

# EXPECTED_LEGS must equal the derived set: webplat x2 + mut x5 + bun +
# scripts xN + heavy xM + infra (#12626/#13318). The mut-* leg ids are derived
# from the matrix include entries exactly as the Compute leg identity step
# derives them — mut-<battery> plus -rows-<range> only for rows arms — so a
# dropped arm or identity drift reds here. The scripts/heavy counts come from
# the committed manifests' `# n=` lines — restating them as literals here is
# exactly the drift this guard exists to catch.
_light_n = _manifest_n(manifest_dir + "/suite-shard-legs.tsv") or 0
_heavy_n = _manifest_n(manifest_dir + "/suite-shard-legs-heavy.tsv") or 0
_mut_b = _jobs_blocks.get("test-webplat-mutations", "")
_mut_entries = []
for _em in re.finditer(r'^\s*- battery:\s*([^\n]+)\n(?:\s+rows:\s*"([^"]+)"\n)?', _mut_b, re.M):
    _bat = _em.group(1).strip().strip('"\'')
    _rows = _em.group(2)
    _mut_entries.append((_bat, _rows))
_mut_bats = [b for b, _ in _mut_entries]
_mut_ids = ["mut-" + b + (("-rows-" + r) if r else "") for b, r in _mut_entries]
_exp = re.search(r'^      EXPECTED_LEGS:\s*"([^"]+)"', stripped, re.M)
_exp_legs = _exp.group(1).split() if _exp else []
_derived = (["webplat-0", "webplat-1", "bun"] +
            _mut_ids +
            [f"scripts-{i}" for i in range(_light_n)] +
            [f"heavy-{i}" for i in range(_heavy_n)] +
            ["infra"])
if sorted(_exp_legs) == sorted(_derived) and len(_mut_ids) == 6 and len(set(_mut_ids)) == 6:
    ok(f"(S4) EXPECTED_LEGS enumerates all {len(_derived)} legs")
else:
    bad(f"(S4) EXPECTED_LEGS enumerates all {len(_derived)} legs",
        f"expected={_derived} got={_exp_legs} -- a leg outside the list is invisible "
        "to the report's missing-leg accounting")
if len(_mut_ids) == 6 and len(set(_mut_ids)) == 6:
    ok("(S4b) the six mutation matrix children derive unique leg identities")
else:
    bad("(S4b) the six mutation matrix children derive unique leg identities", repr(_mut_ids))

# ---- (S7) the mutation legs carry the batteries the webplat leg declines (#12626) ----
# The three web-platform mutation batteries are the coverage this job exists
# for; approval is split into four rows arms (#13318/#14893), making six matrix
# children. Asserted here: exact battery/rows coupling, a DIRECT battery
# invocation through the argv array (never test-all.sh — its shard gate would
# decline the registrations), fail-closed shape validation, derived artifact
# identity, and no VITEST_SHARD or TEST_GROUP env sneaking back in.
_mut_p = []
if _mut_bats != ["approval-guard1-mutation", "approval-guard1-mutation", "approval-guard1-mutation", "approval-guard1-mutation", "destroy-ask-mutation", "home-census-mutations"]:
    _mut_p.append(f"matrix.battery sequence={_mut_bats} != approval x4 + destroy + home-census")
if [r for _, r in _mut_entries[:4]] != ["1-202", "203-363", "364-480", "481-609"]:
    _mut_p.append(f"approval rows arms={[r for _, r in _mut_entries[:4]]} != 1-202,203-363,364-480,481-609")
if any(r for _, r in _mut_entries[4:]):
    _mut_p.append("an unsplit mutation battery carries rows")
if 'bash "apps/web-platform/test/${MATRIX_BATTERY}.test.sh" "${args[@]}"' not in _mut_b:
    _mut_p.append("the leg does not invoke the battery script directly through its argv array")
for _tok in ("MATRIX_ROWS: ${{ matrix.rows }}", "MATRIX_BATTERY: ${{ matrix.battery }}", 'args+=(--rows "$MATRIX_ROWS")'):
    if _tok not in _mut_b:
        _mut_p.append(f"missing rows-array wiring token {_tok!r}")
for _tok in ("approval-guard1-mutation matrix child carries no --rows arm", "carries rows=$MATRIX_ROWS; refusing partial coverage"):
    if _tok not in _mut_b:
        _mut_p.append(f"missing fail-closed rows-shape token {_tok!r}")
if 'leg_id="mut-$MATRIX_BATTERY"' not in _mut_b or 'if [ -n "$MATRIX_ROWS" ]; then leg_id="$leg_id-rows-$MATRIX_ROWS"; fi' not in _mut_b:
    _mut_p.append("Compute leg identity does not derive mut-<battery>[-rows-<range>] in shell")
if 'LEG_ID: ${{ steps.leg.outputs.leg_id }}' not in _mut_b or 'name: monitor-leg-${{ steps.leg.outputs.leg_id }}' not in _mut_b:
    _mut_p.append("LEG_ID/artifact do not consume the computed leg identity")
if re.search(r'bash scripts/test-all\.sh', _mut_b):
    _mut_p.append("the leg invokes test-all.sh — its VITEST_SHARD gate declines every battery registration")
if "VITEST_SHARD" in _mut_b or "TEST_GROUP" in _mut_b:
    _mut_p.append("VITEST_SHARD/TEST_GROUP set on the mutation leg — the batteries must run whole")
if _mut_p:
    bad("(S7) test-webplat-mutations carries rows-aware battery arms via direct invocation", "; ".join(_mut_p))
else:
    ok("(S7) test-webplat-mutations carries rows-aware battery arms via direct invocation")

# ---- (S8) a completed-but-failing mut leg emits a `RED ` verdict (#12626 review) ----
# The filer's cap_fail gate recognizes only the runner's own verdict tokens
# (`^RED `, `^UNACCOUNTED `, a `=== N suites:` failed breakdown, or the
# [FAIL]+short-terminal pairing). The batteries emit NONE of those, so a leg
# that runs to completion and legitimately fails would title "did not
# complete" — censored-leg semantics applied to a verdict-bearing capture.
# The leg must emit `RED <path>` into the teed capture on non-zero exit; a
# censored leg never reaches the emit, which preserves the complete-vs-timeout
# split the filer relies on.
if re.search(r'RED apps/web-platform/test/\$\{\{ matrix\.battery \}\}\.test\.sh', _mut_b):
    ok("(S8) mut leg emits a `RED ` verdict into the capture on non-zero exit")
else:
    bad("(S8) mut leg emits a `RED ` verdict into the capture on non-zero exit",
        "no `RED ` emit found — a completed-but-failing battery leg files as "
        "'did not complete' instead of 'tests failing'")

# ---- (S5) exactly one Sentry check-in owner -----------------------------------
_n_beat = len(re.findall(r'uses:\s*\./\.github/actions/sentry-heartbeat', stripped))
if _n_beat == 1:
    ok("(S5) exactly one sentry-heartbeat invocation (the report job owns the check-in)")
else:
    bad("(S5) exactly one sentry-heartbeat invocation",
        f"found {_n_beat} -- per-leg check-ins would each satisfy the monitor's margin "
        "and mask a leg that never ran")

# ---- (S6) every leg emits its own SOLEUR_MAIN_HEALTH notice -------------------
_n_notice = len(re.findall(r'::notice title=main-health-outcomes::SOLEUR_MAIN_HEALTH \$\{LEG_ID\}=\$\{SUITE_OUTCOME\}', stripped))
if _n_notice == 6:
    ok("(S6) every leg job emits its SOLEUR_MAIN_HEALTH per-leg notice")
else:
    bad("(S6) every leg job emits its SOLEUR_MAIN_HEALTH per-leg notice",
        f"found {_n_notice} -- the probe and post-hoc readers lose that leg's verdict")

# ---- (11) the machine-readable verdict annotation --------------------------
# GitHub exposes no REST field for job summaries; annotations ARE retrievable via
# gh api .../check-runs/<id>/annotations. Without this the verdict is unreadable
# by any agent on the green and dry-run paths.
if "::notice title=main-health-outcomes::" in stripped:
    ok("(11) verdict is mirrored to an API-retrievable ::notice:: annotation")
else:
    bad("(11) verdict is mirrored to an API-retrievable ::notice:: annotation",
        "the $GITHUB_STEP_SUMMARY write is human-only -- no REST field exposes it")

# ---- (MW) the mint-conclusion watch (#9082) ----------------------------------
# The mint-inngest-bootstrap-tag.yml workflow's own conclusion is a monitor
# input: a red run otherwise reaches the operator only via its Slack step, which
# is absent when SLACK_RELEASES_WEBHOOK_URL is unset. The mintwatch step must read
# the newest completed run on main via `gh run list --json` piped to STANDALONE
# jq (never `gh --jq`, which does not forward --arg — #9533), count `failure` and
# `startup_failure` as red, and feed the filer, the closer, and the Sentry
# check-in. An API failure must be ::error::-visible (fail-open), never a silent
# green. And the step carries NO timeout-minutes: a step-level kill skips its
# `echo "verdict=..." >> $GITHUB_OUTPUT` line, the verdict is then empty, and the
# closer's and the Sentry check-in's `verdict != 'red'` read empty as green, so a
# red mint run would be reported green. (Check (6) sums only the leg jobs; this
# step runs in `report`.) The bounded part is the `timeout`-wrapped gh call inside.
_mw = _step_block("Read newest mint-inngest-bootstrap-tag run (slow-path)")
_mw_p = []
if not _mw:
    _mw_p.append("the mintwatch step is absent")
else:
    if "id: mintwatch" not in _mw:
        _mw_p.append("no `id: mintwatch` — the verdict output is unreferenceable")
    if "continue-on-error: true" not in _mw:
        _mw_p.append("no continue-on-error — an API blip could fail the job before the filer")
    if "timeout-minutes:" in _mw:
        _mw_p.append("declares timeout-minutes — a step kill skips the verdict line, and the closer reads an empty verdict as green (`!= 'red'`)")
    for tok in ("gh run list", "--workflow=mint-inngest-bootstrap-tag.yml", "--branch main", "--json"):
        if tok not in _mw:
            _mw_p.append(f"missing `{tok}` — it must read the newest mint run on main as JSON")
    if not re.search(r'\|\s*jq\b', _mw):
        _mw_p.append("the --json output never reaches a standalone jq")
    if "--jq" in _mw:
        _mw_p.append("uses `gh --jq` — it does not forward --arg (#9533); standalone jq only")
    if re.search(r'\|\s*grep -q', _mw):
        _mw_p.append("a pipe-fed `grep -q` decides a predicate — the banned SIGPIPE class")
    for concl in ("failure|", "startup_failure"):
        if concl not in _mw:
            _mw_p.append(f"conclusion {concl!r} not in the red set")
    if "::error::" not in _mw:
        _mw_p.append("no ::error:: — an API failure would be a silent green")
    if "verdict=" not in _mw or "GITHUB_OUTPUT" not in _mw:
        _mw_p.append("never emits `verdict=` to $GITHUB_OUTPUT")
    if "unknown" not in _mw:
        _mw_p.append("no `unknown` verdict — the fail-open third state is absent")
if _mw_p:
    bad("(MW) mintwatch reads the newest mint run, reds on failure|startup_failure, fails open loud",
        "; ".join(_mw_p))
else:
    ok("(MW) mintwatch reads the newest mint run, reds on failure|startup_failure, fails open loud")

# ---- (APT) the bubblewrap/socat install steps (#13512) ----------------------
# Both legs install through .github/scripts/apt-install-retry.sh, whose own caps bound the step
# (690 s worst case). The step carries NO timeout-minutes: check (6) sums every step ceiling into
# the job budget, and the apt step is already bounded by apt-install-retry.sh (W5 in
# .github/scripts/test/test-apt-install-retry.sh pins its 690 s), so a second ceiling there would only
# spend job budget twice.
_apt_name = "Install bubblewrap (C4 render sandbox) and socat (SDK sandbox startup check)"
_apt_blocks = [m.group("b") for m in re.finditer(
    r'^      - name: ' + re.escape(_apt_name) + r'\s*$(?P<b>(?:.*\n)*?)(?=^      - (?:name|uses):|\Z)',
    stripped + "\n", re.M)]
_apt_p = []
if len(_apt_blocks) != 2:
    _apt_p.append(f"expected 2 apt steps (one per webplat leg), found {len(_apt_blocks)}")
for _i, _ab in enumerate(_apt_blocks, 1):
    if not re.search(r'(?m)^\s*bash \.github/scripts/apt-install-retry\.sh bubblewrap socat\s*$', _ab):
        _apt_p.append(f"apt step {_i} does not call the helper")
    if "apt-get" in _ab:
        _apt_p.append(f"apt step {_i} calls apt-get directly")
    if "timeout-minutes:" in _ab:
        _apt_p.append(f"apt step {_i} declares timeout-minutes — check (6) sums every step ceiling into the job budget, and the apt step is already bounded by apt-install-retry.sh (W5 pins its 690 s)")
if _apt_p:
    bad("(APT) both apt steps call the bounded helper and carry no step ceiling", "; ".join(_apt_p))
else:
    ok("(APT) both apt steps call the bounded helper and carry no step ceiling")

# The verdict's THREE consumers — computed but unread is the feature's vacuous form.
_mw_w = []
_f_if = step_if(FILER) or ""
_c_if = step_if(CLOSER) or ""
# The heartbeat's verdict input is the `status:` expression, not an if: — check
# the expression itself. (_step_block now searches newline-completed text, so it
# can bound BEAT despite it being the job's LAST step; the direct regex stays
# because it names the exact input this row guards.)
_mw_status = re.search(r'^\s*status:\s*\$\{\{.*\}\}\s*$', stripped, re.M)
_mw_status = _mw_status.group(0) if _mw_status else ""
if "steps.mintwatch.outputs.verdict == 'red'" not in _f_if:
    _mw_w.append("the filer if: lacks `steps.mintwatch.outputs.verdict == 'red'` (a red mint never files)")
if "steps.mintwatch.outputs.verdict != 'red'" not in _c_if:
    _mw_w.append("the closer if: lacks `steps.mintwatch.outputs.verdict != 'red'` (a green-suite sweep retires a mint tracker)")
if "steps.mintwatch.outputs.verdict" not in _mw_status:
    _mw_w.append("the Sentry check-in's status: does not read the verdict (a red mint checks in ok)")
if _mw_w:
    bad("(MWb) the verdict reaches filer / closer / heartbeat", "; ".join(_mw_w))
else:
    ok("(MWb) the verdict reaches filer / closer / heartbeat")

# The filer's own arm: a mint-red run with green suites must not take the
# setup-failure arm — AP-021 requires the body to name what was measured.
_fblk = _step_block(FILER)
if "MINT_VERDICT" in _fblk and 'TITLE="CI: inngest-bootstrap auto-mint' in _fblk:
    ok("(MWc) the filer has a mint-red arm that names the measured conclusion")
else:
    bad("(MWc) the filer has a mint-red arm that names the measured conclusion",
        "a mint-red-only run would fall into the setup-failure arm and file a body "
        "naming nothing this run measured")

# ---- (PAR) the monitor's legs carry ci.yml's install steps verbatim (#12990) -------------------
#
# test-bun drifted: ci.yml added `npm ci` in plugins/soleur/lib/kb-semantic, the monitor did not,
# and with CI=true the kb-semantic AT4 probe ran against a module that was never installed.
# WHAT THIS CHECKS (and only this):
#   1. the leg set: every ci.yml `test-*` job is a monitor leg, and every monitor leg except
#      MONITOR_ONLY_LEGS is a ci.yml `test-*` job;
#   2. every INSTALL STEP in a paired ci.yml job appears in the same-named monitor job with the
#      same (effective working-directory, run text), or for a local action the same (uses, with).
#      An install step is a run: holding an npm ci-family command (ci, clean-install, ic,
#      install-clean, cit, install-ci-test; also `npm --prefix X ci`), a local npm install / i /
#      add / it / install-test or abbreviation (not -g/--global/--location=global), a
#      bun|pnpm|yarn install|i|add|ci, or a bare `yarn`; or any `uses: ./` step. Detection reads
#      every line (backslash continuations joined) and every shell segment (&&, ||, ;, |, &).
#      Over-detection only ever reds. A monitor step (or job) carrying `if:` or a truthy
#      `continue-on-error` matches nothing. ci.yml is the reference; the monitor may install MORE;
#   3. each matched monitor install step runs BEFORE the leg's suite step (the first step that
#      runs scripts/test-all.sh), so an install moved after the tests reds;
#   4. every monitor install step's working directory exists (with package-lock.json for npm ci)
#      and every monitor setup-node cache-dependency-path entry resolves, so a stale monitor-only
#      install reds in the PR that deletes the directory.
# OUT OF SCOPE: installs run inside scripts (`bash scripts/x.sh`, make), container/services
# images, matrix values (pinned by EXPECTED_LEGS), step or job env (npm_config_*, NODE_ENV), a
# step's `shell:`, post-install steps, actions/cache steps, a setup-node `cache:` key, the
# existence of a `--prefix`/`cd` target (only the step's working directory is checked), and the
# apt / likec4 / `npm -g` classes (F1). Both files are parsed with PyYAML: ci.yml mentions
# `npm ci` in comments, and key order varies.
import copy, glob, json, posixpath

ci_path = sys.argv[5]
repo_root = os.path.dirname(manifest_dir)
MONITOR_ONLY_LEGS = ("test-infra",)
KB_DIR = "plugins/soleur/lib/kb-semantic"
_MON = ".github/workflows/main-health-monitor.yml"
_FIX = (f"copy the ci.yml step into {_MON}'s same-named job verbatim (same working-directory and run "
        "text), before its suite step; if the ci.yml step also runs the tests, first move its install "
        "into its own step in ci.yml")

# _jobs / _steps are defined with check (6) above.
_NPM_CI = re.compile(r'\bnpm\b[^\n]*?\s(ci|clean-install|ic|install-clean|isntall-clean|cit|install-ci-test)(?![\w-])')
_NPM_INSTALL = re.compile(r'\bnpm\b[^\n]*?\s(install|i|in|ins|inst|insta|instal|isnt|isnta|isntal|isntall|add|it|install-test)(?![\w-])')
_NPM_GLOBAL = re.compile(r'(^|\s)(-g|--global|--location=global)(?![\w-])')
_OTHER_PM = re.compile(r'\b(bun|pnpm|yarn)\s+(install|i|add|ci)(?![\w-])')
_BARE_YARN = re.compile(r'^\s*\(?\s*yarn(\s+-\S+)*\s*\)?\s*$')
_SEGMENT = re.compile(r'&&|\|\||;|\||&')

def _run_installs(run):
    """(is_install, uses_npm_ci) for one run: text, judged per shell segment after joining
    backslash-newline continuations; blank and whole-line # comments are skipped."""
    hit = npm_ci = False
    for line in run.replace("\\\n", " ").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        for seg in _SEGMENT.split(line):
            if _NPM_CI.search(seg):
                hit = npm_ci = True
            elif _OTHER_PM.search(seg) or _BARE_YARN.match(seg):
                hit = True
            elif _NPM_INSTALL.search(seg) and not _NPM_GLOBAL.search(seg):
                hit = True
    return hit, npm_ci

def _gated(node):
    return isinstance(node, dict) and ("if" in node or bool(node.get("continue-on-error")))

def install_steps(doc, job_name, monitor=False):
    """{key: (label, step index)} of the install steps in one job. key = ("run", normpath(effective
    wd), stripped run) or ("uses", uses, canonical with). The effective working directory is step
    -> job defaults.run -> workflow defaults.run -> `.`. With monitor=True, a gated step or job
    contributes nothing."""
    out = {}
    job = _jobs(doc).get(job_name)
    if not isinstance(job, dict) or (monitor and _gated(job)):
        return out
    wf_wd = ((doc.get("defaults") or {}).get("run") or {}).get("working-directory")
    job_wd = ((job.get("defaults") or {}).get("run") or {}).get("working-directory")
    for i, step in enumerate(job.get("steps") or []):
        if not isinstance(step, dict) or (monitor and _gated(step)):
            continue
        label = step.get("name") or step.get("uses") or f"step#{i}"
        uses, run = step.get("uses"), step.get("run")
        if isinstance(uses, str) and uses.startswith("./"):
            out[("uses", uses, json.dumps(step.get("with") or {}, sort_keys=True))] = (label, i)
        elif isinstance(run, str) and _run_installs(run)[0]:
            wd = posixpath.normpath(str(step.get("working-directory") or job_wd or wf_wd or "."))
            out[("run", wd, run.strip())] = (label, i)
    return out

def _suite_idx(doc, job_name):
    job = _jobs(doc).get(job_name)
    for i, step in enumerate((job.get("steps") or []) if isinstance(job, dict) else []):
        if isinstance(step, dict) and "scripts/test-all.sh" in str(step.get("run", "")):
            return i
    return None

def _is_setup(step, action):
    """The one setup-step predicate: an actions/<action>@ step, selected by `uses`, never by position."""
    return isinstance(step, dict) and str(step.get("uses", "")).startswith(f"actions/{action}@")

def stale_paths(mon_doc, root):
    """Monitor install directories / lockfiles / setup-node and setup-go cache entries that do not exist."""
    out = []
    for j in LEG_JOBS:
        for key, (label, _i) in install_steps(mon_doc, j).items():
            if key[0] != "run":
                continue
            d = os.path.join(root, key[1])
            if not os.path.isdir(d):
                out.append(("stale-dir", f"{_MON} {j}: step '{label}' runs in {key[1]}, which does not exist; delete the step or fix its working-directory"))
            elif _run_installs(key[2])[1] and not os.path.isfile(os.path.join(d, "package-lock.json")):
                out.append(("stale-lockfile", f"{_MON} {j}: step '{label}' runs npm ci in {key[1]}, which has no package-lock.json; delete the step or fix its working-directory"))
        job = _jobs(mon_doc).get(j)
        for step in (job.get("steps") or []) if isinstance(job, dict) else []:
            if not isinstance(step, dict):
                continue
            w = step.get("with")
            action = next((a for a in ("setup-node", "setup-go") if _is_setup(step, a)), None)
            if not (action and isinstance(w, dict)):
                continue
            cdp = w.get("cache-dependency-path")
            for entry in (cdp.splitlines() if isinstance(cdp, str) else []):
                entry = entry.strip()
                if entry and not glob.glob(os.path.join(root, entry)):
                    out.append(("stale-cache", f"{_MON} {j}: {action} cache-dependency-path entry {entry} does not exist; remove or fix it"))
    return out

def parity_violations(mon_doc, ci_doc, root=repo_root):
    """Every violation, each tagged with its kind; plus the paired legs and the install count."""
    out = []
    mon_jobs, ci_jobs = _jobs(mon_doc), _jobs(ci_doc)
    ci_legs = {j for j in ci_jobs if isinstance(j, str) and j.startswith("test-")}
    want = set(LEG_JOBS) - set(MONITOR_ONLY_LEGS)
    for j in sorted(ci_legs - want):
        out.append(("leg-set", f"ci.yml job {j} has no monitor leg: add it to {_MON} and to LEG_JOBS in this suite"
                    + (" (or drop it from MONITOR_ONLY_LEGS)" if j in MONITOR_ONLY_LEGS else "")))
    for j in sorted(want - ci_legs):
        out.append(("leg-set", f"monitor leg {j} has no ci.yml job of that name: rename the {_MON} job and its LEG_JOBS entry to match ci.yml, or remove both"))
    for j in sorted(want - set(mon_jobs)):
        out.append(("leg-set", f"monitor leg {j} is in LEG_JOBS but not in {_MON}: add the job or drop it from LEG_JOBS"))
    pairs = sorted(ci_legs & want & set(mon_jobs))
    with_installs = 0
    for j in pairs:
        ci_steps = install_steps(ci_doc, j)
        m_steps = install_steps(mon_doc, j, monitor=True)
        if ci_steps:
            with_installs += 1
        suite = _suite_idx(mon_doc, j)
        for key in sorted(ci_steps):
            label = ci_steps[key][0]
            if key in m_steps:
                if suite is not None and m_steps[key][1] > suite:
                    out.append(("install-after-suite", f"{_MON} {j}: step '{m_steps[key][0]}' runs after the suite step; move it above 'Run test suite'"))
                continue
            near = [l for k, (l, _i) in m_steps.items() if k[0] == key[0] and k[1] == key[1]]
            hint = (f"; monitor step '{near[0]}' in the same place differs from ci.yml, so edit it to match rather than adding a copy"
                    if near else "; fix: " + _FIX)
            out.append(("missing-install", f"{j}: ci.yml step '{label}' ({key[0]} in {key[1]}) has no verbatim, ungated copy in {_MON}{hint}"))
    if len(pairs) < 5:
        out.append(("pairs<5", f"only {len(pairs)} leg job(s) paired with ci.yml: {pairs}; unpaired: {sorted(want - set(pairs))} (defence in depth behind the leg-set row)"))
    if with_installs < 3:
        out.append(("installs<3", f"only {with_installs} paired job(s) carry an install step in ci.yml; the detector or ci.yml changed, so check the (PAR-DET) row"))
    out.extend(stale_paths(mon_doc, root))
    return out, pairs, with_installs

def perm_violations(doc):
    """The workflow default is read-only; every leg is read-only (no block, or only read/none);
    `report` holds exactly {contents: read, issues: write}; no other job declares permissions."""
    out = []
    def _ro(p):
        return p == "read-all" or (isinstance(p, dict) and all(v in ("read", "none") for v in p.values()))
    if not _ro(doc.get("permissions") if isinstance(doc, dict) else None):
        out.append(f"workflow-level permissions must be read-only, got {doc.get('permissions') if isinstance(doc, dict) else None!r}")
    for j, d in _jobs(doc).items():
        p = d.get("permissions") if isinstance(d, dict) else None
        if j == "report":
            if p != {"contents": "read", "issues": "write"}:
                out.append(f"report must declare exactly {{contents: read, issues: write}}, got {p!r}")
        elif p is not None and not _ro(p):
            out.append(f"job {j} declares {p!r}; legs run third-party code and must stay read-only")
    return out

try:
    _mon_doc = _load(raw)
    _ci_doc = _load(open(ci_path).read())
except Exception as e:  # a parse failure is a red, never a skipped row
    _mon_doc, _ci_doc = None, None
    bad("(PAR) both workflows parse as YAML", f"{type(e).__name__}: {e}")

_viol, _pairs, _ninst = parity_violations(_mon_doc, _ci_doc)
for _kinds, _row in ((("leg-set",), "(PAR) the monitor's legs are exactly ci.yml's test-* jobs (plus test-infra)"),
                     (("missing-install",), "(PAR) the monitor's legs carry every ci.yml install step verbatim"),
                     (("install-after-suite",), "(PAR) every matched monitor install step runs before the leg's suite step"),
                     (("stale-dir", "stale-lockfile", "stale-cache"), "(PAR) every monitor install directory and cache path exists")):
    _miss = [d for k, d in _viol if k in _kinds]
    if _miss:
        bad(_row, "; ".join(_miss))
    else:
        ok(_row)
_floor = [d for k, d in _viol if k in ("pairs<5", "installs<3")]
if _floor:
    bad("(PAR) parity floors (>= 5 paired legs, >= 3 with installs)", "; ".join(_floor))
else:
    ok(f"(PAR) parity floors (>= 5 paired legs, >= 3 with installs): {len(_pairs)} paired, {_ninst} with installs")

# Permissions (#12990 review): only `report` writes issues; the legs, which load third-party code
# (the kb-semantic tree: onnxruntime, sharp), hold a read-only token.
_pv = perm_violations(_mon_doc)
if _pv:
    bad("(PAR-PERM) the workflow and every leg are read-only; only report holds issues: write", "; ".join(_pv))
else:
    ok("(PAR-PERM) the workflow and every leg are read-only; only report holds issues: write")

# The detector itself, table-driven: every install spelling is detected, and the excluded classes
# (global installs, non-install commands) are not.
_DET_YES = ["npm ci", "npm clean-install", "npm ic", "npm install-clean", "npm cit", "npm install-ci-test",
            "npm it", "npm install-test", "npm i", "npm in", "npm install --no-save", "npm add x",
            "npm --prefix x ci", "npm \\\nci", "CI=true npm ci", "pnpm install", "pnpm i", "yarn",
            "yarn --frozen-lockfile", "yarn install", "bun install", "bun i", "bun add x", "bun ci",
            "set -euo pipefail\nnpm ci", "npm i -g pnpm && npm install", "npm install a & npm install -g b"]
_DET_NO = ["npm install -g likec4@1.60.0 --ignore-scripts   # literals", "npm i --global x",
           "npm install --location=global x", "npm run test", "echo hi", "bash scripts/test-all.sh bun",
           "# npm ci", "npm install --global-style -g x"]
_det_bad = [f"missed: {r!r}" for r in _DET_YES if not _run_installs(r)[0]] + \
           [f"false hit: {r!r}" for r in _DET_NO if _run_installs(r)[0]]
if _det_bad:
    bad("(PAR-DET) every install spelling is detected and global/non-install commands are not", "; ".join(_det_bad))
else:
    ok("(PAR-DET) every install spelling is detected and global/non-install commands are not")

# Mutation rows: each edits DEEP COPIES, asserts the edit LANDED, then asserts the verdict
# function reports its own kind. Clean rows assert a landed edit reports NOTHING.
def _kb_idx(doc, job="test-bun"):
    for i, s in enumerate(_steps(doc, job)):
        if isinstance(s, dict) and posixpath.normpath(str(s.get("working-directory") or ".")) == KB_DIR:
            return i
    return None

def _kb(doc):
    i = _kb_idx(doc)
    if i is None:
        raise LookupError(f"no {KB_DIR} install step in test-bun; update KB_DIR in this suite")
    return _steps(doc, "test-bun")[i]

def _mutant_kinds(docs_fn):
    """(landed, kinds, error) for one mutation; never raises."""
    mon, ci = copy.deepcopy(_mon_doc), copy.deepcopy(_ci_doc)
    try:
        landed = docs_fn(mon, ci)
        if not landed or (mon == _mon_doc and ci == _ci_doc):
            return False, set(), "the edit did not change either document"
        return True, {k for k, _ in parity_violations(mon, ci)[0]} | ({"perm"} if perm_violations(mon) else set()), ""
    except Exception as e:
        return False, set(), f"{type(e).__name__}: {e}"

def _m_set(side, **kv):
    def f(mon, ci):
        s = _kb(mon if side == "mon" else ci)
        for k, v in kv.items():
            if v is None:
                s.pop(k, None)
            else:
                s[k] = v
        return True
    return f
def _m_append(job, step, side="ci"):
    def f(mon, ci):
        _steps(ci if side == "ci" else mon, job).append(copy.deepcopy(step)); return True
    return f
def _m_del_mon_kb(mon, ci):
    del _steps(mon, "test-bun")[_steps(mon, "test-bun").index(_kb(mon))]; return True
def _m_rename_ci(mon, ci):
    _jobs(ci)["test-bun-renamed"] = _jobs(ci).pop("test-bun"); return True
def _m_new_ci_leg(mon, ci):
    _jobs(ci)["test-python"] = {"steps": [{"working-directory": "tools/py", "run": "npm ci"}]}; return True
def _m_line2(mon, ci):
    """A multi-line step whose FIRST line is not an install gains an install on a later line."""
    for s in _steps(ci, "test-scripts"):
        if isinstance(s, dict) and isinstance(s.get("run"), str) and "likec4" in s["run"]:
            s["run"] = s["run"].rstrip("\n") + "\nnpm ci --prefix plugins/soleur/lib/kb-semantic\n"; return True
    return False
def _m_uses_with(mon, ci):
    step = {"uses": "./.github/actions/install-deps", "with": {"dir": "a"}}
    _steps(mon, "test-bun").insert(0, copy.deepcopy(step))
    _steps(ci, "test-bun").append(dict(step, **{"with": {"dir": "b"}})); return True
def _m_no_installs_webplat(mon, ci):
    st = _steps(ci, "test-webplat")
    keep = [s for s in st if not (isinstance(s, dict) and isinstance(s.get("run"), str) and _run_installs(s["run"])[0])]
    landed = len(keep) < len(st)
    st[:] = keep; return landed
def _m_ci_empty(mon, ci):
    ci.clear(); return True
def _m_kb_dir(path):
    def f(mon, ci):
        _kb(mon)["working-directory"] = path; _kb(ci)["working-directory"] = path; return True
    return f
def _setup_step(mon, action, job="test-bun"):
    """The job's actions/<action>@ step, by the same _is_setup predicate stale_paths uses."""
    for s in _steps(mon, job):
        if _is_setup(s, action):
            return s
    return None
def _m_stale_cache(mon, ci):
    s = _setup_step(mon, "setup-node")
    w = s.get("with") if s else None
    if not (isinstance(w, dict) and isinstance(w.get("cache-dependency-path"), str)):
        return False
    w["cache-dependency-path"] = w["cache-dependency-path"].replace("kb-semantic/", "kb-semantic-gone/"); return True
def _m_stale_go_cache(mon, ci):
    s = _setup_step(mon, "setup-go")
    if s is None:
        return False
    w = s.setdefault("with", {})
    if not isinstance(w, dict):
        return False
    w["cache-dependency-path"] = "apps/keyward/host/go.sum-gone"; return True
def _m_after_suite(mon, ci):
    st = _steps(mon, "test-bun"); s = _kb(mon); st.remove(s); st.append(s); return True
def _move_wd(level, job_level_too=None):
    """Move the kb-semantic working-directory to job or workflow defaults (other installs pinned to
    `.`). NOTE: M8/M8b kill a broken resolver only because the kb and root installs share the run
    text `npm ci --ignore-scripts`; the clean M8-job/M8-workflow rows pin the resolution itself."""
    def f(mon, ci):
        s = _kb(ci); wd = s.pop("working-directory")
        target = _jobs(ci)["test-bun"] if level == "job" else ci
        target.setdefault("defaults", {}).setdefault("run", {})["working-directory"] = wd
        if job_level_too:
            ci.setdefault("defaults", {}).setdefault("run", {})["working-directory"] = job_level_too
        for st in _steps(ci, "test-bun"):
            if st is not s and isinstance(st, dict) and isinstance(st.get("run"), str) and _run_installs(st["run"])[0]:
                st["working-directory"] = "."
        return True
    return f
def _then_del(fn):
    return lambda mon, ci: fn(mon, ci) and _m_del_mon_kb(mon, ci)
def _m_job_gate(mon, ci):
    _jobs(mon)["test-bun"]["if"] = "${{ false }}"; return True
def _m_perm(job, value, wf=False):
    def f(mon, ci):
        if wf:
            mon["permissions"] = value
        else:
            _jobs(mon)[job]["permissions"] = value
        return True
    return f

_ROWS = [
    ("M1", "the monitor's kb-semantic install is deleted", _m_del_mon_kb, "missing-install"),
    ("M2", "the monitor's install drops --ignore-scripts", _m_set("mon", run="npm ci"), "missing-install"),
    ("M3", "ci.yml renames test-bun", _m_rename_ci, "leg-set"),
    ("M4", "ci.yml adds an npm ci to another leg", _m_append("test-webplat-mutations", {"name": "spike deps", "working-directory": "spike", "run": "npm ci"}), "missing-install"),
    ("M5", "ci.yml runs `cd X && npm ci`", _m_set("ci", **{"working-directory": None, "run": "cd plugins/soleur/lib/kb-semantic && npm ci --ignore-scripts"}), "missing-install"),
    ("M5b", "ci.yml adds an install on a later line of a non-install step", _m_line2, "missing-install"),
    ("M5c", "ci.yml adds `npm --prefix X ci`", _m_append("test-bun", {"name": "x", "run": "npm --prefix plugins/x ci"}), "missing-install"),
    ("M5d", "ci.yml switches the kb install to bun install", _m_set("ci", run="bun install"), "missing-install"),
    ("M5e", "ci.yml adds a local npm install", _m_append("test-bun", {"working-directory": "apps/x", "run": "npm install --no-save"}), "missing-install"),
    ("M5f", "ci.yml adds a local composite action", _m_append("test-bun", {"uses": "./.github/actions/install-deps"}), "missing-install"),
    ("M5g", "ci.yml adds an install split by a backslash continuation", _m_append("test-bun", {"run": "npm --prefix plugins/x \\\nci"}), "missing-install"),
    ("M5h", "ci.yml adds `npm i -g X && npm install`", _m_append("test-bun", {"working-directory": "apps/x", "run": "npm i -g pnpm && npm install"}), "missing-install"),
    ("M5j", "a shared local action's `with:` drifts", _m_uses_with, "missing-install"),
    ("M6", "ci.yml is emptied", _m_ci_empty, "leg-set"),
    ("M7", "the monitor's kb install gains `if: false`", _m_set("mon", **{"if": "${{ false }}"}), "missing-install"),
    ("M7b", "the monitor's kb install gains continue-on-error", _m_set("mon", **{"continue-on-error": True}), "missing-install"),
    ("M7c", "the monitor's test-bun JOB gains `if: false`", _m_job_gate, "missing-install"),
    ("M8", "job-level working-directory resolves (then the monitor step is deleted)", _then_del(_move_wd("job")), "missing-install"),
    ("M8b", "workflow-level working-directory resolves (then the monitor step is deleted)", _then_del(_move_wd("workflow")), "missing-install"),
    ("M9", "ci.yml gains a test-* leg the monitor lacks", _m_new_ci_leg, "leg-set"),
    ("M10", "ci.yml test-webplat loses its installs (installs floor)", _m_no_installs_webplat, "installs<3"),
    ("M11", "the kb install directory is renamed in both files", _m_kb_dir("plugins/soleur/lib/kb-semantic-gone"), "stale-dir"),
    ("M11b", "the kb install points at a directory with no lockfile in both files", _m_kb_dir("plugins/soleur/lib"), "stale-lockfile"),
    ("M12", "the monitor's cache path names a removed lockfile", _m_stale_cache, "stale-cache"),
    ("M12b", "the monitor's setup-go cache path names a missing go.sum", _m_stale_go_cache, "stale-cache"),
    ("M13", "the monitor's kb install moves after the suite step", _m_after_suite, "install-after-suite"),
    ("PERM-M1", "a leg gains permissions: write-all", _m_perm("test-bun", "write-all"), "perm"),
    ("PERM-M2", "a leg gains contents: write", _m_perm("test-bun", {"contents": "write"}), "perm"),
    ("PERM-M3", "the workflow default regains issues: write", _m_perm(None, {"contents": "read", "issues": "write"}, wf=True), "perm"),
]
_CLEAN = [
    ("M8-job", "a job-level working-directory with the monitor intact is clean", _move_wd("job")),
    ("M8-workflow", "a workflow-level working-directory with the monitor intact is clean", _move_wd("workflow")),
    ("M8c", "the job-level working-directory wins over a different workflow-level one", _move_wd("job", job_level_too="plugins/soleur")),
    ("CTL", "a harmless monitor edit reports no violation", _m_append("test-scripts", {"name": "echo", "run": "echo hi"}, side="mon")),
    ("H2", "a monitor installing more than ci.yml passes", _m_append("test-scripts", {"name": "extra", "working-directory": "apps/web-platform", "run": "npm ci"}, side="mon")),
    ("H3", "renaming the monitor's install step changes nothing", _m_set("mon", name="renamed install step")),
    ("H4", "an `if:` on the ci.yml side is ignored", _m_set("ci", **{"if": "steps.detect.outputs.run_battery != 'false'"})),
    ("H5", "continue-on-error: false on the monitor step is not a gate", _m_set("mon", **{"continue-on-error": False})),
    ("H6", "`./X/` and a trailing newline normalise to the same key", _m_set("ci", **{"working-directory": "./" + KB_DIR + "/", "run": "npm ci --ignore-scripts\n\n"})),
]

if _mon_doc is None or _ci_doc is None or _viol or _pv:
    # One red per row, so the assertion count holds and the floor does not also trip.
    for _id, _what, *_ in _ROWS + _CLEAN + [("M6b", "a None ci.yml document reds as leg-set, not a crash")]:
        bad(f"(PAR-{_id}) {_what}", "skipped: pristine parity is not clean, so no mutation row can discriminate")
else:
    for _id, _what, _fn, _kind in _ROWS:
        _landed, _kinds, _err = _mutant_kinds(_fn)
        _row = f"(PAR-{_id}) {_what} -> {_kind}"
        if not _landed:
            bad(_row, f"mutation did not land: {_err}")
        elif _kind in _kinds:
            ok(_row)
        else:
            bad(_row, f"mutant survived; kinds={sorted(_kinds)}")
    for _id, _what, _fn in _CLEAN:
        _landed, _kinds, _err = _mutant_kinds(_fn)
        _row = f"(PAR-{_id}) {_what}"
        if _landed and not _kinds:
            ok(_row)
        else:
            bad(_row, f"landed={_landed} kinds={sorted(_kinds)} {_err}")
    # M6b: the literal None that safe_load returns for an empty document reds, never crashes.
    if "leg-set" in {k for k, _ in parity_violations(_mon_doc, None)[0]}:
        ok("(PAR-M6b) a None ci.yml document reds as leg-set, not a crash")
    else:
        bad("(PAR-M6b) a None ci.yml document reds as leg-set, not a crash", "no leg-set violation")

for status, msg, detail in results:
    print(f"{status}\t{msg}\t{detail}")
PY

rc=$?
if [[ $rc -ne 0 ]]; then
  echo "  [FAIL] guard script did not run cleanly (rc=$rc)" >&2
  sed -n '1,40p' "$RESULT_FILE" >&2
  exit 1
fi

while IFS=$'\t' read -r status msg detail; do
  [[ -n "${status:-}" ]] || continue
  CASES=$((CASES + 1))
  if [[ "$status" == "ok" ]]; then pass "$msg"; else fail "$msg" "$detail"; fi
done < "$RESULT_FILE"

# ── (13) the dump filter's EFFECT, not its spelling (#7376) ───────────────────────────────────
#
# Everything above parses the YAML with a python regex and NEVER EXECUTES THE SHELL, so an
# assertion that the literal `grep -v '^SOLEUR| '` appears would pin the filter's PRESENCE and
# say nothing about what it does. The compliance clearance for this change depends on the
# EFFECT: run-registered-suites.sh now prints per-suite diagnostics that must not reach a
# public issue body. So extract the excerpt expression from the workflow and run it.
#
# Extracted, not re-typed. A hand-copied duplicate of the pipeline is a second source of truth
# that drifts silently — this test would keep passing against a workflow that had stopped
# filtering.
# Extract ANY `grep -v '<pattern>' "$file" | tail -N` shape, not just today's sentinel. Pinning
# the extraction to `^SOLEUR| ` would make a WIDENED filter (a bare `^| `) unextractable, and it
# would then fail as "could not extract" — a correct verdict for the wrong reason, which reads
# as a missing filter rather than as the over-broad one that 13c exists to catch.
EXCERPT_EXPR="$(grep -oE "grep -v '[^']*' \"\\\$file\" \| tail -[0-9]+" "$WF" | head -1)"
if [[ -n "$EXCERPT_EXPR" ]]; then
  _fix="$(mktemp)"; _out="$(mktemp)"

  # DERIVE the sentinel from the runner instead of typing it. This is the only guard on the
  # producer->consumer direction: a runner-side rename plus its own test update (the natural
  # single-PR edit, both files under apps/web-platform/infra/) leaves this filter matching a
  # prefix the runner no longer emits, and every dumped byte — including the `[FAIL]` lines 10
  # registered suites print at column 0 — reaches the PUBLIC issue body and the monitor's
  # title derivation. Mirrors T8c's technique for MARKER_ERE in the runner's own suite.
  _RUNNER="$REPO_ROOT/apps/web-platform/infra/run-registered-suites.sh"
  SP="$(sed -n "s/^SENTINEL_PREFIX='\(.*\)'$/\1/p" "$_RUNNER")"
  CASES=$((CASES + 1))
  if [[ -z "$SP" ]]; then
    fail "(13) could not read SENTINEL_PREFIX from the runner" "$_RUNNER"
    SP='SOLEUR| '
  elif ! grep -qF "grep -v '^${SP}'" "$WF"; then
    fail "(13d) the workflow filters '^<other>' but the runner emits '${SP}'" \
      "a runner-side sentinel rename would publish every dumped diagnostic line"
  else
    pass "(13d) the workflow's filter pattern is derived from the runner's SENTINEL_PREFIX"
  fi

  # The fixture must exceed the tail window, or `tail -30` is a no-op and the ORDER of
  # `grep -v | tail` — the entire point — goes untested. A real capture puts ~46 prefixed
  # lines between the RED names and EOF, so the swapped order yields an EMPTY body.
  {
    echo "RED  apps/web-platform/infra/inngest.test.sh"
    echo "UNACCOUNTED  apps/web-platform/infra/zot-liveness.test.sh"
    echo "PASS apps/web-platform/infra/other.test.sh"
    printf "${SP}filler diagnostic line %s\n" $(seq 1 40)
    echo "${SP}[FAIL] a dumped marker that must NOT reach the public issue body"
    echo "${SP}retained per-suite log dir: /var/tmp/infra-suites.deadbeef"
    echo "| Service | Provider | Category |"
    echo "=== registered infra suites: 91 passed, 1 failed, 1 unaccounted (of 93) ==="
  } > "$_fix"
  # `file` IS read — by the workflow expression under `eval` below, which shellcheck cannot see
  # into. That indirection is the point: the expression is extracted from the YAML rather than
  # re-typed, so it reads the same variable name the workflow's own loop does.
  # shellcheck disable=SC2034
  file="$_fix"; eval "$EXCERPT_EXPR" > "$_out" 2>/dev/null || true

  CASES=$((CASES + 1))
  if ! grep -q '^SOLEUR| ' "$_out"; then
    pass "(13a) the excerpt drops every dumped diagnostic line"
  else
    fail "(13a) dumped diagnostic lines survive into the published excerpt" "$(grep -c '^SOLEUR| ' "$_out") line(s)"
  fi

  # WHITELIST, not an absence check. "no SOLEUR| line" is satisfied by a filter that drops
  # EVERYTHING, which would silently gut the issue body. Assert positively that the signal
  # the operator actually needs survived.
  CASES=$((CASES + 1))
  if grep -q '=== registered infra suites: 91 passed, 1 failed, 1 unaccounted (of 93) ===' "$_out" \
     && grep -q '^RED  *apps/web-platform/infra/inngest.test.sh' "$_out" \
     && grep -q '^UNACCOUNTED  *apps/web-platform/infra/zot-liveness.test.sh' "$_out"; then
    pass "(13b) the summary count, the RED name and the UNACCOUNTED name survive the filter"
  else
    fail "(13b) the filter removed signal the issue body depends on" "$(head -5 "$_out")"
  fi

  # The tests half of the same loop: expenses-verify-by-check prints markdown tables at
  # column 0. A bare `^| ` sentinel would have deleted them from the public excerpt; this is
  # the assertion that keeps the sentinel distinctive.
  CASES=$((CASES + 1))
  if grep -q '^| Service | Provider' "$_out"; then
    pass "(13c) a legitimate column-0 markdown table is NOT stripped"
  else
    fail "(13c) the filter stripped a markdown table — the sentinel is too broad"
  fi
  rm -f "$_fix" "$_out"
else
  CASES=$((CASES + 1))
  fail "(13) could not extract the excerpt filter from the workflow" \
    "the dump filter is missing, or its shape changed and this pin went blind"
fi

# ── (14) the redaction set actually redacts (#7376) ───────────────────────────────────────────
#
# This channel now carries per-suite diagnostic output into a PUBLIC issue body, so the
# redaction pass is load-bearing rather than belt-and-braces. Asserted by EXTRACTING the sed
# expressions from the workflow and running them — a re-typed copy would be a second source of
# truth that drifts silently.
#
# Every fixture is SYNTHESIZED (cq-test-fixtures-synthesized-only) and assembled by
# CONCATENATION, so no contiguous token-shaped literal exists in this file. A real-shaped
# literal would trip GitHub Push Protection and block the push even though the value is fake.
mapfile -t _SED_EXPRS < <(awk '/REDACTED=\$\(printf/,/^ *$/' "$WF" | grep -oE "^ *-e '.*'" | sed -E "s/^ *-e '//; s/'$//")
if (( ${#_SED_EXPRS[@]} >= 12 )); then
  _args=(); for e in "${_SED_EXPRS[@]}"; do _args+=(-e "$e"); done

  _hdr='-----BEGIN'; _ftr='-----END'
  _corpus="$(
    printf '%s\n' \
      "token gh""p_0123456789abcdefghij0123456789abcdef" \
      "jwt ey""J0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dBjftJeZ4CVPmB92K27uhbUJU1p1r_wW1gFWFOEjXk" \
      "supa sbp_""v0_0123456789abcdef0123456789abcdef01234567" \
      "stripe rk_""live_0123456789abcdefghij0123456789" \
      "whsec wh""sec_0123456789abcdefghij0123456789" \
      "doppler dp""."'scim'".0123456789abcdefghij0123456789abcdef0123" \
      "sentry sn""trys_0123456789abcdefghij0123456789abcdef" \
      "dsn https://0123456789abcdef0123456789abcdef@o123.ingest.sentry.io/456" \
      "Authorization: Bea""rer abcdefghijklmnop0123456789" \
      "${_hdr} RSA PRIVATE KEY-----" \
      "MIIEowIBAAKCAQEAsecretbodythatmustnotsurvive0123456789" \
      "${_ftr} RSA PRIVATE KEY-----" \
      "keepme: this ordinary diagnostic line must survive"
  )"
  _red="$(printf '%s' "$_corpus" | sed -E "${_args[@]}")"

  # Anchor on the SECRET-BEARING substrings, not on the word "redacted": asserting the
  # replacement text appears would pass even if one rule silently stopped matching.
  _leaks=()
  grep -q '0123456789abcdefghij0123456789abcdef' <<<"$_red" && _leaks+=("gh-token")
  grep -q 'dBjftJeZ4CVPmB92K27uhbUJU1p1r_wW1gFWFOEjXk' <<<"$_red" && _leaks+=("jwt")
  grep -q 'sbp_v0_' <<<"$_red" && _leaks+=("supabase")
  grep -qE '(rk_live|whsec)_[A-Za-z0-9]{16,}' <<<"$_red" && _leaks+=("stripe")
  grep -q 'scim\.0123456789' <<<"$_red" && _leaks+=("doppler-scim")
  grep -q 'sntrys_0123' <<<"$_red" && _leaks+=("sentry-token")
  grep -q 'o123.ingest.sentry.io' <<<"$_red" && _leaks+=("sentry-dsn")
  grep -q 'abcdefghijklmnop0123456789' <<<"$_red" && _leaks+=("authorization")
  grep -q 'MIIEowIBAAKCAQEAsecretbody' <<<"$_red" && _leaks+=("pem-body")

  CASES=$((CASES + 1))
  if (( ${#_leaks[@]} == 0 )); then
    pass "(14a) every synthesized secret shape is redacted (${#_SED_EXPRS[@]} rules)"
  else
    fail "(14a) secret shapes SURVIVED redaction" "leaked: ${_leaks[*]}"
  fi

  # The PEM rule is a RANGE. A header-only rule is an anti-mitigation: it strips the marker
  # that makes a leaked key recognisable and leaves the base64 body behind.
  CASES=$((CASES + 1))
  if ! grep -q 'MIIEowIBAAKCAQEA' <<<"$_red" && ! grep -q 'END RSA PRIVATE KEY' <<<"$_red"; then
    pass "(14b) the PEM rule removes the whole key BLOCK, not just its header"
  else
    fail "(14b) the PEM body or END line survived — the rule is header-only"
  fi

  # WHITELIST: redaction that eats everything is not a pass.
  CASES=$((CASES + 1))
  if grep -q 'keepme: this ordinary diagnostic line must survive' <<<"$_red"; then
    pass "(14c) ordinary diagnostic text survives redaction"
  else
    fail "(14c) redaction destroyed non-secret diagnostic text"
  fi
else
  CASES=$((CASES + 1))
  fail "(14) could not extract the redaction rules from the workflow" \
    "found ${#_SED_EXPRS[@]} -e expressions, expected >= 12"
fi
# =============================================================================
# BEHAVIOURAL ARMS -- the filer's `run:` body, EXECUTED (AC21 / AC22 / AC23)
# =============================================================================
# Every assertion above is a grep over source text, and a grep cannot see what the filer
# PRODUCES. The three properties that matter to the operator are all runtime facts:
#   * a `ghp_`-shaped token on a [KILLED] line is redacted out of the published body,
#   * a FORGED marker (a suite that merely prints `[KILLED] fake`) does not select the
#     fourth arm,
#   * the killed body's `Actions required` block is actionable and prescribes no revert.
#
# So this section extracts the step's real body from the live YAML and runs it against
# fixture captures with a stubbed `gh`. Two shells per scenario, and that is deliberate:
# a bare `run:` with no `shell:` key is `bash -e {0}` -- errexit ON, **pipefail OFF** (the
# 2026-07-30 correction in knowledge-base/project/learnings/best-practices/
# 2026-07-02-gha-run-default-shell-has-pipefail-guard-grep-substitutions.md). An explicit
# `shell: bash` is what adds `-o pipefail`. Running only the loose shell would let a
# pipefail-fragile capture ship; running only the strict one would model a shell this file
# does not use. Both, same expected outcome, is the only honest pair.
BEHAVE_DIR="$(mktemp -d -t mhm-behave.XXXXXXXX)" || exit 1
trap 'rm -f "$RESULT_FILE"; rm -rf "$BEHAVE_DIR"' EXIT

mkdir -p "$BEHAVE_DIR/bin" "$BEHAVE_DIR/run"

# `gh` stub: one argv element per line, so an assertion can match a WHOLE title rather
# than a substring of a space-joined blob.
cat > "$BEHAVE_DIR/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$MHM_GH_LOG"
if [[ "${1:-}" == "issue" && "${2:-}" == "list" ]]; then
  cat "$MHM_GH_LIST_JSON"
fi
exit 0
STUB
chmod +x "$BEHAVE_DIR/bin/gh"

# Extract the filer's run: body and repoint its hardcoded /tmp/ paths at the sandbox.
# `$SANDBOX/` substitution is the ONLY rewrite: any other edit would make this harness
# assert something the workflow does not do.
CASES=$((CASES + 1))
if ! python3 - "$WF" "$BEHAVE_DIR/run" > "$BEHAVE_DIR/filer.sh" 2>"$BEHAVE_DIR/extract.err"; then
  fail "(B0) the filer's run: body extracts cleanly" "$(head -5 "$BEHAVE_DIR/extract.err")"
else
  pass "(B0) the filer's run: body extracts cleanly from the live workflow"
fi <<'PY'
import re, sys
raw = open(sys.argv[1]).read().splitlines()
sandbox = sys.argv[2].rstrip("/") + "/"

start = next(i for i, l in enumerate(raw) if l == "      - name: Create issue on failure")
j = start
while raw[j].strip() != "run: |":
    j += 1
body = []
for line in raw[j + 1:]:
    if line.strip() == "":
        body.append("")
        continue
    if not line.startswith("          "):
        break
    body.append(line[10:])
text = "\n".join(body) + "\n"

# ANTI-VACUITY. An empty or truncated extraction would run cleanly and assert nothing.
assert len(body) > 100, f"extracted only {len(body)} lines"
assert "gh issue create" in text, "extraction missed the filer's create call"
# A `${{ }}` expression is interpolated by the Actions engine, not by bash, so its presence
# would mean this harness is executing something the runner never executes.
assert "${{" not in text, "run: body contains a ${{ }} expression -- not executable as-is"
sys.stdout.write(text.replace("/tmp/", sandbox))
PY

# Fixture captures. Built by concatenation on purpose: a contiguous `ghp_`-shaped literal
# in a tracked file is blocked by GitHub Push Protection even when it is synthetic, and by
# this repo's own gitleaks gate (cq-test-fixtures-synthesized-only).
_TOK="ghp_"; _TOK="${_TOK}0123456789abcdefghijklmnopqrstuv"

# 34 lines of runner epilogue after the terminal marker, so `tail -30` CANNOT reach the
# [KILLED] line. This is what makes the SUMMARY-append assertion non-vacuous: delete the
# append and the body still ends with a plausible-looking tail, naming no suite.
_epilogue() { local i; for i in $(seq 1 34); do echo "[contention] epilogue line $i"; done; }

{
  echo "PASS scripts/aaa.test.sh"
  echo "[KILLED] scripts/leaky-${_TOK}.test.sh (exit=137, signal-shaped 128+9 = SIGKILL, 42ms) — UNRESOLVED, not a failure: this runner did not measure what terminated it."
  echo "[KILLED] tests/scripts/registry-gate-mutation-battery (exit=143, signal-shaped 128+15 = SIGTERM, 560931ms) — UNRESOLVED, not a failure: this runner did not measure what terminated it."
  echo "=== 131 suites: 129 passed, 0 failed, 2 killed (unresolved — coverage not obtained) ==="
  echo "=== 129/131 suites passed ==="
  _epilogue
} > "$BEHAVE_DIR/fx-killed.txt"

{
  echo "PASS scripts/aaa.test.sh"
  echo "[KILLED] fake"
  echo "[KILLED] something the suite printed itself"
  echo "=== 131/131 suites passed ==="
  _epilogue
} > "$BEHAVE_DIR/fx-forged.txt"

# Shape-VALID [KILLED] line with no breakdown line to corroborate it: one line of suite
# stdout must not be able to select the fourth arm on its own.
{
  echo "PASS scripts/aaa.test.sh"
  echo "[KILLED] tests/scripts/forged-battery (exit=143, signal-shaped 128+15 = SIGTERM, 10ms) — printed by a suite, not by the runner"
  echo "=== 131/131 suites passed ==="
  _epilogue
} > "$BEHAVE_DIR/fx-uncorroborated.txt"

{
  echo "[FAIL] scripts/really-broken.test.sh (exit=1, 12ms)"
  echo "[KILLED] tests/scripts/registry-gate-mutation-battery (exit=143, signal-shaped 128+15 = SIGTERM, 560931ms) — UNRESOLVED, not a failure: this runner did not measure what terminated it."
  echo "=== 131 suites: 129 passed, 1 failed, 1 killed (unresolved — coverage not obtained) ==="
  echo "=== 129/131 suites passed ==="
  _epilogue
} > "$BEHAVE_DIR/fx-both.txt"

# ---- #8112 fixtures. Each is the LIVE shape of a capture, not a tidied one. -----------------
# The seven EXPECTED control lines quoted verbatim from #8112's body, then the epilogue of an
# orphaned runner that outlived the killed step: 413/414 passed, 0 failed.
{
  echo "[FAIL] dispatcher self-test: fail() increments (EXPECTED)"
  echo "[FAIL] accounting-control: fail() increments (EXPECTED, not a defect)"
  echo "[FAIL] accounting-control: fail() increments (EXPECTED, not a defect)"
  echo "[FAIL] instrument self-test: the FAIL arm records (EXPECTED — subtracted) "
  echo "[FAIL] instrument self-test (fail path — EXPECTED, discounted below)"
  echo "[FAIL] instrument self-test (fail path — EXPECTED, discounted below)"
  echo "[FAIL] positive control: bad() increments the fail counter (this FAIL line is expected)"
  _epilogue
  echo "=== 414 suites: 413 passed, 0 failed, 0 killed (unresolved — coverage not obtained), 1 skipped (declined — not relevant to this diff) ==="
  echo "=== 413/414 suites passed ==="
} > "$BEHAVE_DIR/fx-controls-zero-failed.txt"

# Run 36903587088's shape: the step ceiling killed the parent shell, the runner's parent-death
# watchdog killed the in-flight suite (rendered `[FAIL]`), and the runner died before it could
# print a breakdown. A `[FAIL]` line with NO verdict behind it.
{
  echo "PASS scripts/aaa.test.sh"
  echo "[FAIL] scripts/test-affected-kb-consumers (198336ms) log=/var/tmp/x.log"
  echo "ERROR: parent process gone — orphaned test-all run terminating itself and in-flight suite children (#8993)"
} > "$BEHAVE_DIR/fx-fail-no-breakdown.txt"

# The must-PASS non-canonical input: a label with SPACES, a `log=` suffix and a printed breakdown
# with failures. A classifier that rejects everything it does not recognise fails this one.
{
  echo "PASS scripts/aaa.test.sh"
  echo "[FAIL] apps/web-platform [unit] (1234ms) log=/var/tmp/y.log"
  echo "=== 414 suites: 412 passed, 2 failed, 0 killed (unresolved — coverage not obtained), 0 skipped (declined — not relevant to this diff) ==="
  echo "=== 412/414 suites passed ==="
} > "$BEHAVE_DIR/fx-fail-corroborated.txt"

# Infra-style failure: the infra runner prints `RED  <path>`, never `[FAIL]`, and no breakdown.
{
  echo "PASS apps/web-platform/infra/aaa.test.sh"
  echo "RED  apps/web-platform/infra/x.test.sh"
} > "$BEHAVE_DIR/fx-red-only.txt"

# The infra tail of run 36903587088: the step ceiling SIGTERMed the nested runner, which the
# top-level runner renders as a killed suite with a killed-only breakdown.
{
  echo "PASS apps/web-platform/infra/git-data-root-key.test.sh"
  echo "[KILLED] apps/web-platform/infra/run-registered-suites.sh (exit=143, signal-shaped 128+15 = SIGTERM, 1207161ms) — UNRESOLVED, not a failure: this runner did not measure what terminated it."
  echo "=== 1 suites: 0 passed, 0 failed, 1 killed (unresolved — coverage not obtained), 0 skipped (declined — not relevant to this diff) ==="
} > "$BEHAVE_DIR/fx-infra-killed.txt"

# Evidence fixtures. Each carries the 34-line epilogue AFTER the evidence lines, so `tail -30` CANNOT
# reach them: the only way they reach the body is the dedicated appends. A secret rides on every one
# of those lines to pin the redaction ORDER of the new display blocks.
{
  echo "[FAIL] scripts/evidence-a (11ms) log=/var/tmp/e.log ${_TOK}"
  echo "RED  apps/web-platform/infra/evidence-red.test.sh ${_TOK}"
  echo "ERROR: parent process gone — orphaned test-all run terminating itself ${_TOK}"
  _epilogue
} > "$BEHAVE_DIR/fx-evidence-above-tail.txt"
{
  echo "[FAIL] scripts/evidence-b (11ms) log=/var/tmp/e.log"
  echo "ERROR: parent process gone — orphaned test-all run terminating itself"
  _epilogue
} > "$BEHAVE_DIR/fx-unconfirmed-above-tail.txt"
# A plain failing run: the runner printed NO `=== N suites:` breakdown (nothing killed, skipped or
# declined) and only the terminal marker, with a short numerator.
{
  echo "PASS scripts/aaa.test.sh"
  echo "[FAIL] apps/web-platform [unit] (12ms) log=/var/tmp/z.log"
  echo "=== 3/4 suites passed ==="
} > "$BEHAVE_DIR/fx-fail-short-terminal.txt"
{
  cat "$BEHAVE_DIR/fx-fail-short-terminal.txt"
  echo "ERROR: parent process gone — orphaned test-all run terminating itself"
} > "$BEHAVE_DIR/fx-short-terminal-gone.txt"
# A NESTED runner's short marker, then the outer runner's full one: the LAST marker decides.
{
  echo "[FAIL] scripts/nested-control (1ms) log=/var/tmp/n.log"
  echo "=== 2/3 suites passed ==="
  echo "PASS scripts/zzz.test.sh"
  echo "=== 4/4 suites passed ==="
} > "$BEHAVE_DIR/fx-nested-short-then-full.txt"
# A NUL byte makes GNU grep treat the file as binary.
printf 'RED  apps/web-platform/infra/nul.test.sh\n\0\nPASS x\n' > "$BEHAVE_DIR/fx-nul.txt"
# Infra capture holding only a bare [FAIL] (no verdict behind it).
{
  echo "[FAIL] apps/web-platform/infra/bare-fail (3ms) log=/var/tmp/b.log"
} > "$BEHAVE_DIR/fx-bare-fail.txt"

# A killed suite whose label contains SPACES (the real `apps/web-platform [unit]` labels do).
{
  echo "[KILLED] apps/web-platform [unit] (exit=143, signal-shaped 128+15 = SIGTERM, 1234ms) — UNRESOLVED, not a failure: this runner did not measure what terminated it."
  echo "=== 5 suites: 4 passed, 0 failed, 1 killed (unresolved — coverage not obtained), 0 skipped (declined — not relevant to this diff) ==="
  _epilogue
} > "$BEHAVE_DIR/fx-killed-spaced.txt"

# Leak fixtures: `SOLEUR| ` diagnostic lines INSIDE the last 30 lines, and a unique final line.
# The tail block must appear exactly once and none of the diagnostic lines may reach the body.
_leak_tail() { local i; for i in 1 2 3 4 5 6; do echo "SOLEUR| leaked per-suite diagnostic $i"; done; echo "TAILMARK-8112-unique-last-line"; }
{
  echo "RED  apps/web-platform/infra/leaky.test.sh"
  echo "=== 5 suites: 3 passed, 2 failed, 0 killed (unresolved — coverage not obtained), 0 skipped (declined — not relevant to this diff) ==="
  _leak_tail
} > "$BEHAVE_DIR/fx-leak-failing.txt"
{
  echo "[KILLED] scripts/leaky.test.sh (exit=143, signal-shaped 128+15 = SIGTERM, 5ms) — UNRESOLVED, not a failure: this runner did not measure what terminated it."
  echo "=== 5 suites: 4 passed, 0 failed, 1 killed (unresolved — coverage not obtained), 0 skipped (declined — not relevant to this diff) ==="
  _leak_tail
} > "$BEHAVE_DIR/fx-leak-killed.txt"

# $1 tests fixture, $2 gh-issue-list JSON, $3 shell flags, $4 infra fixture (default: empty
# capture), $5 INFRA_OUTCOME (default success), $6 TESTS_OUTCOME (default failure). Echoes
# nothing; leaves artefacts at $BEHAVE_DIR/run/{issue-body.md,issue-comment.md,gh.log,stdout.txt}
# and sets B_RC. The second-capture arguments exist because the filer's classification
# quantifies over BOTH captures (#8112 Guard 1, mutation 3): a loop that stops at the first
# compliant capture is only visible with a second member that is not.
B_RC=0
# The filer now reads leg artifact dirs, not two /tmp files: $1 (tests fixture)
# becomes monitor-leg-scripts-0's capture and $4 (infra fixture) becomes
# monitor-leg-infra's. The other legs report outcome=success with no
# capture, so their sections are skipped — the two-capture quantification the
# B16/B23/B24 rows need is still exercised. `outcome=` empty in status.env is
# the harness's "the step never ran" marker; an absent status.env would mean
# "no leg report" instead (see the B26a row).
# The census comes from the workflow's own EXPECTED_LEGS literal — a restated
# copy here would silently agree with a stale yml on the next K bump, the same
# drift class S4 exists to catch (a guard cannot pin what it restates).
EXPECTED_LEGS_FULL="$(sed -n 's/^      EXPECTED_LEGS: "\(.*\)"$/\1/p' "$WF")"
if [[ -z "$EXPECTED_LEGS_FULL" ]]; then
  echo "  [FATAL] EXPECTED_LEGS literal not extractable from $WF" >&2
  exit 1
fi
_leg_dir() { # $1 leg id, $2 outcome, $3 elapsed-or-empty, $4 fixture-or-empty
  local d="$BEHAVE_DIR/run/leg-reports/monitor-leg-$1"
  mkdir -p "$d"
  if [[ -n "${4:-}" ]]; then cp "$4" "$d/capture.txt"; else : > "$d/capture.txt"; fi
  { printf 'outcome=%s\n' "$2"; printf 'elapsed_s=%s\n' "${3:-}"; } > "$d/status.env"
}
run_filer() {
  rm -rf "${BEHAVE_DIR:?}/run"
  mkdir -p "$BEHAVE_DIR/run/leg-reports"
  printf '%s' "$2" > "$BEHAVE_DIR/run/list.json"
  : > "$BEHAVE_DIR/run/gh.log"
  B_RC=0
  # `-` selects an EMPTY outcome ("the step never ran"), which a plain default cannot express.
  local _to="${6:-failure}" _io="${5:-success}"
  [[ "$_to" == "-" ]] && _to=""
  [[ "$_io" == "-" ]] && _io=""
  _leg_dir scripts-0 "$_to" "${B_TESTS_ELAPSED_S:-}" "$1"
  _leg_dir infra "$_io" "${B_INFRA_ELAPSED_S:-}" "${4:-}"
  # shellcheck disable=SC2086
  for _l in $EXPECTED_LEGS_FULL; do
    [[ "$_l" == "scripts-0" || "$_l" == "infra" ]] && continue
    _leg_dir "$_l" success "" ""
  done
  # shellcheck disable=SC2086
  env PATH="$BEHAVE_DIR/bin:$PATH" \
      MHM_GH_LOG="$BEHAVE_DIR/run/gh.log" \
      MHM_GH_LIST_JSON="$BEHAVE_DIR/run/list.json" \
      GH_TOKEN=stub \
      RUN_URL="https://example.invalid/actions/runs/1" \
      COMMIT_SHA=deadbeefdeadbeef \
      EXPECTED_LEGS="$EXPECTED_LEGS_FULL" \
      R_WEBPLAT=success R_MUT=success R_BUN=success R_SCRIPTS="$_to" R_HEAVY=success R_INFRA="$_io" \
      MINT_VERDICT="${B_MINT_VERDICT:-green}" MINT_RUN_ID= MINT_CONCLUSION= \
      bash --noprofile --norc $3 "$BEHAVE_DIR/filer.sh" \
      > "$BEHAVE_DIR/run/stdout.txt" 2>&1 || B_RC=$?
}

b_body() { cat "$BEHAVE_DIR/run/issue-body.md" 2>/dev/null; }
# $1 description, $2 detail on failure, $3 status (0 = holds). The CALL SITE bumps CASES.
row() { if [[ "$3" == "0" ]]; then pass "$1"; else fail "$1" "$2"; fi; }
# Anchored, whole-line greps over the body: a substring grep is satisfied by the arm-4 ACTIONS
# prose, which quotes the same phrases (B11b collided with item 3 that way).
b_has_line() { grep -qxF -- "$1" "$BEHAVE_DIR/run/issue-body.md" 2>/dev/null; }
b_count_re() { grep -c -- "$1" "$BEHAVE_DIR/run/issue-body.md" 2>/dev/null; }
b_title() { grep -m1 '^CI: ' "$BEHAVE_DIR/run/gh.log" 2>/dev/null; }

NO_TRACKER='[]'
HAS_TRACKER='[{"number":4242,"body":"tracker <!-- soleur:main-health-monitor --> body"}]'

ARM_E=0; ARM_PF=0
for SHELLOPTS_ARM in "-e" "-eo pipefail"; do
  ARM="[${SHELLOPTS_ARM}]"
  if [[ "$SHELLOPTS_ARM" == "-e" ]]; then ARM_E=$((ARM_E + 1)); else ARM_PF=$((ARM_PF + 1)); fi

  # --- AC21: redaction, and the [KILLED] line reaching the body at all -------
  run_filer "$BEHAVE_DIR/fx-killed.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  if [[ "$B_RC" -ne 0 ]]; then
    fail "(B1)$ARM the filer completes on a killed-only capture" \
      "rc=$B_RC -- under errexit an unguarded capture ABORTS the step, and everything below it (the issue body, the ::error::) never runs. stdout: $(tail -3 "$BEHAVE_DIR/run/stdout.txt" | tr '\n' ' ')"
  else
    pass "(B1)$ARM the filer completes on a killed-only capture"
  fi

  CASES=$((CASES + 1))
  if grep -qF -- 'registry-gate-mutation-battery' "$BEHAVE_DIR/run/issue-body.md"; then
    pass "(B2)$ARM the issue body NAMES the terminated suite"
  else
    fail "(B2)$ARM the issue body NAMES the terminated suite" \
      "the [KILLED] line sits 36 lines above the end of the capture, outside tail -30, so without the SUMMARY append the operator gets an issue titled 'terminated' naming no suite"
  fi

  CASES=$((CASES + 1))
  if grep -qF -- '<redacted-gh-token>' "$BEHAVE_DIR/run/issue-body.md"; then
    pass "(B3)$ARM a token on a [KILLED] line is redacted in the published body"
  else
    fail "(B3)$ARM a token on a [KILLED] line is redacted in the published body" \
      "this repo is PUBLIC; content appended AFTER the REDACTED= pass ships raw"
  fi
  CASES=$((CASES + 1))
  if grep -qF -- "$_TOK" "$BEHAVE_DIR/run/issue-body.md"; then
    fail "(B3b)$ARM the raw token literal does NOT survive into the body" \
      "the killed hits were appended after the redactor"
  else
    pass "(B3b)$ARM the raw token literal does not survive into the body"
  fi

  # --- AC23: the operator's killed issue is actionable ----------------------
  CASES=$((CASES + 1))
  if [[ "$(b_title)" == "CI: main-branch health check was terminated before it could report" ]]; then
    pass "(B4)$ARM a killed-only run selects the fourth (terminated) title"
  else
    fail "(B4)$ARM a killed-only run selects the fourth (terminated) title" \
      "title=$(b_title) -- 'tests failing' would assert a failure no suite reported"
  fi

  CASES=$((CASES + 1))
  if grep -qF -- 'gh workflow run main-health-monitor.yml' "$BEHAVE_DIR/run/issue-body.md"; then
    pass "(B5)$ARM the killed body's Actions block names a re-run command"
  else
    fail "(B5)$ARM the killed body's Actions block names a re-run command" \
      "the only actionable text on the page must match the arm it is on"
  fi
  CASES=$((CASES + 1))
  if [[ "$B_RC" -ne 0 ]] || grep -qF -- 'Fix the tests or revert the breaking change' "$BEHAVE_DIR/run/issue-body.md"; then
    fail "(B6)$ARM the killed body prescribes no revert" \
      "a non-technical operator is told to find and revert a commit on a run whose own lede says no suite reported a failure"
  else
    pass "(B6)$ARM the killed body prescribes no revert"
  fi
  CASES=$((CASES + 1))
  if grep -qF -- '### Actions required' "$BEHAVE_DIR/run/issue-body.md"; then
    pass "(B6b)$ARM the killed body still carries an Actions required block"
  else
    fail "(B6b)$ARM the killed body still carries an Actions required block" \
      "dropping the block entirely would pass (B6) while leaving the operator nothing"
  fi

  # --- AC22: a forged marker does not select the fourth arm -----------------
  # Asserted POSITIVELY (rc 0 AND the third arm's exact title), never as "not the
  # terminated title". A step that ABORTS writes no body and logs no title, so the
  # negative form is satisfied by the filer dying — measured: it let a mutation that
  # strips the `|| killed_hits=""` guard survive the whole battery. Under `-eo pipefail`
  # a no-match grep is exit 1 and errexit kills the step at that line, taking the issue
  # body, the ::error:: and the whole report with it.
  run_filer "$BEHAVE_DIR/fx-forged.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  if [[ "$B_RC" -eq 0 && "$(b_title)" == "CI: main-branch health check did not complete" ]]; then
    pass "(B7)$ARM a shape-invalid [KILLED] line does not select the fourth arm"
  else
    fail "(B7)$ARM a shape-invalid [KILLED] line does not select the fourth arm" \
      "rc=$B_RC title=$(b_title) -- either a suite that merely prints '[KILLED] fake' re-titles the operator's issue, or the no-match grep aborted the step outright"
  fi

  run_filer "$BEHAVE_DIR/fx-uncorroborated.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  if [[ "$B_RC" -eq 0 && "$(b_title)" == "CI: main-branch health check did not complete" ]]; then
    pass "(B8)$ARM a [KILLED] line with no runner breakdown line does not select the arm"
  else
    fail "(B8)$ARM a [KILLED] line with no runner breakdown line does not select the arm" \
      "rc=$B_RC title=$(b_title) -- the runner emits its breakdown line exactly once, after every suite has run; without corroboration one forged line of suite stdout re-titles the issue"
  fi

  # --- failure dominates ----------------------------------------------------
  run_filer "$BEHAVE_DIR/fx-both.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  if [[ "$(b_title)" == "CI: main branch tests failing" ]]; then
    pass "(B9)$ARM a capture with BOTH markers is reported as a failure"
  else
    fail "(B9)$ARM a capture with BOTH markers is reported as a failure" \
      "title=$(b_title) -- calling a run with a real [FAIL] merely 'terminated' hides it"
  fi
  CASES=$((CASES + 1))
  if grep -qF -- 'Fix the tests or revert the breaking change' "$BEHAVE_DIR/run/issue-body.md"; then
    pass "(B9b)$ARM the failure arm keeps its pre-existing Actions wording"
  else
    fail "(B9b)$ARM the failure arm keeps its pre-existing Actions wording" \
      "the per-arm refactor must not rewrite the arms it was not about"
  fi

  # --- AC23 (comment path): the arm's LEDE survives into the comment --------
  run_filer "$BEHAVE_DIR/fx-killed.txt" "$HAS_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  if grep -qF 'did not measure what terminated the suite' "$BEHAVE_DIR/run/issue-comment.md" 2>/dev/null; then
    pass "(B10)$ARM the existing-tracker comment carries the killed arm's LEDE"
  else
    fail "(B10)$ARM the existing-tracker comment carries the killed arm's LEDE" \
      "runs 2, 3, 4 ... of a flapping killed suite otherwise append only 'still not passing' -- an escalating claim that main is broken, from a runner that measured nothing"
  fi

  # --- #8112: a bare [FAIL] is not a verdict ---------------------------------
  # Titles are asserted POSITIVELY with rc 0 (see B7): a filer that aborts writes no title, so a
  # "not the failing title" assertion is satisfied by the filer dying.
  T_FAIL="CI: main branch tests failing"
  T_DNC="CI: main-branch health check did not complete"
  T_TERM="CI: main-branch health check was terminated before it could report"

  # P1: the seven EXPECTED control lines plus a 0-failed breakdown are not "tests failing".
  run_filer "$BEHAVE_DIR/fx-controls-zero-failed.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  if [[ "$B_RC" -eq 0 && "$(b_title)" == "$T_DNC" ]]; then
    pass "(B11)$ARM expected-control [FAIL] lines + a 0-failed breakdown select 'did not complete', not 'tests failing'"
  else
    fail "(B11)$ARM expected-control [FAIL] lines + a 0-failed breakdown select 'did not complete', not 'tests failing'" \
      "rc=$B_RC title=$(b_title) -- #8112: the runner's own breakdown said 0 failed and the tracker named a failing suite that does not exist"
  fi
  # B11b/B12b: evidence lines sit ABOVE the tail window (34-line epilogue after them), so only the
  # dedicated appends can put them in the body, and the labels are matched as WHOLE LINES.
  run_filer "$BEHAVE_DIR/fx-unconfirmed-above-tail.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  row "(B11b)$ARM an unconfirmed [FAIL] line above the tail window is shown under its own label" \
    "rc=$B_RC -- a bare [FAIL] under an arm-4 lede reads as a verdict unless labelled, and only the append can show it here" \
    "$([[ "$B_RC" -eq 0 ]] && b_has_line '--- unconfirmed [FAIL]-shaped lines (no failing breakdown) ---' \
        && grep -qxF -A0 '[FAIL] scripts/evidence-b (11ms) log=/var/tmp/e.log' "$BEHAVE_DIR/run/issue-body.md"; echo $?)"
  CASES=$((CASES + 1))
  row "(B12b)$ARM the runner's parent-process-gone line is shown under its own label" \
    "without it the reader infers a kill from a missing breakdown instead of reading the runner say so" \
    "$(b_has_line '--- runner evidence of a kill ---' \
        && grep -A1 -xF -- '--- runner evidence of a kill ---' "$BEHAVE_DIR/run/issue-body.md" | grep -c >/dev/null '^ERROR: parent process gone'; echo $?)"

  # P2: a [FAIL] artefact of a kill, with no breakdown at all, is not "tests failing" either.
  run_filer "$BEHAVE_DIR/fx-fail-no-breakdown.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  if [[ "$B_RC" -eq 0 && "$(b_title)" == "$T_DNC" ]]; then
    pass "(B12)$ARM a [FAIL] line with NO breakdown (the live shape of a killed step) selects 'did not complete'"
  else
    fail "(B12)$ARM a [FAIL] line with NO breakdown (the live shape of a killed step) selects 'did not complete'" \
      "rc=$B_RC title=$(b_title) -- run 36903587088: the parent-death watchdog rendered an in-flight suite as [FAIL] and the runner died before printing a verdict"
  fi

  # P3 (must-PASS, non-canonical): a real failure still titles "tests failing". The spaced
  # label and `log=` suffix are what a classifier written against the clean shape would reject.
  run_filer "$BEHAVE_DIR/fx-fail-corroborated.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  if [[ "$B_RC" -eq 0 && "$(b_title)" == "$T_FAIL" ]]; then
    pass "(B13)$ARM a [FAIL] line with spaces + a breakdown reporting 2 failed selects 'tests failing'"
  else
    fail "(B13)$ARM a [FAIL] line with spaces + a breakdown reporting 2 failed selects 'tests failing'" \
      "rc=$B_RC title=$(b_title) -- a classifier that rejects everything it does not recognise reports a genuinely broken main as healthy"
  fi
  CASES=$((CASES + 1))
  if [[ "$B_RC" -ne 0 ]] || grep -qF -- 'unconfirmed [FAIL]-shaped lines' "$BEHAVE_DIR/run/issue-body.md" 2>/dev/null; then
    fail "(B13b)$ARM a CONFIRMED failure does not label its [FAIL] lines unconfirmed" \
      "the label is for lines with no verdict behind them; here the runner's breakdown corroborates them"
  else
    pass "(B13b)$ARM a CONFIRMED failure does not label its [FAIL] lines unconfirmed"
  fi

  run_filer "$BEHAVE_DIR/fx-red-only.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  if [[ "$B_RC" -eq 0 && "$(b_title)" == "$T_FAIL" ]]; then
    pass "(B14)$ARM a bare RED line (no breakdown) still selects 'tests failing'"
  else
    fail "(B14)$ARM a bare RED line (no breakdown) still selects 'tests failing'" \
      "rc=$B_RC title=$(b_title) -- the infra runner's own verdict token must stay a verdict input"
  fi

  # P2b: an infra step killed at its ceiling keeps arm 3 ("terminated"), not arm 4.
  run_filer "$BEHAVE_DIR/fx-controls-zero-failed.txt" "$NO_TRACKER" "$SHELLOPTS_ARM" "$BEHAVE_DIR/fx-infra-killed.txt" failure success
  CASES=$((CASES + 1))
  if [[ "$B_RC" -eq 0 && "$(b_title)" == "$T_TERM" ]]; then
    pass "(B15)$ARM an infra capture ending in the runner's killed breakdown selects 'terminated'"
  else
    fail "(B15)$ARM an infra capture ending in the runner's killed breakdown selects 'terminated'" \
      "rc=$B_RC title=$(b_title) -- run 36903587088's infra step; arm 4 would drop the signal-shaped-exit guidance"
  fi

  # Guard 1 mutation 3: a compliant FIRST member (controls-only, 0 failed) must not hide a RED in
  # the SECOND capture. A loop that stops at the first capture yields arm 4 instead of arm 2.
  run_filer "$BEHAVE_DIR/fx-controls-zero-failed.txt" "$NO_TRACKER" "$SHELLOPTS_ARM" "$BEHAVE_DIR/fx-red-only.txt" failure failure
  CASES=$((CASES + 1))
  if [[ "$B_RC" -eq 0 && "$(b_title)" == "$T_FAIL" ]]; then
    pass "(B16)$ARM a compliant tests capture does not hide a RED in the infra capture"
  else
    fail "(B16)$ARM a compliant tests capture does not hide a RED in the infra capture" \
      "rc=$B_RC title=$(b_title) -- the classification must quantify over BOTH captures"
  fi

  # P6: the public body shows the tail once and carries no SOLEUR| diagnostic line, on the
  # failing arm and the killed arm. The leak was the unfiltered second `tail -30`.
  for _arm_fx in failing killed; do
    run_filer "$BEHAVE_DIR/fx-leak-${_arm_fx}.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
    CASES=$((CASES + 1))
    _leaked="$(grep -c '^SOLEUR| ' "$BEHAVE_DIR/run/issue-body.md" 2>/dev/null)"
    _tails="$(grep -c '^TAILMARK-8112-unique-last-line$' "$BEHAVE_DIR/run/issue-body.md" 2>/dev/null)"
    _label="$(grep -c -- '^--- (tail) ---$' "$BEHAVE_DIR/run/issue-body.md" 2>/dev/null)"
    if [[ "$B_RC" -eq 0 && "${_leaked:-x}" == "0" && "${_tails:-x}" == "1" && "${_label:-x}" == "0" ]]; then
      pass "(B17)$ARM the ${_arm_fx} arm's body has no SOLEUR| line, the tail exactly once, and no '--- (tail) ---' label"
    else
      fail "(B17)$ARM the ${_arm_fx} arm's body has no SOLEUR| line, the tail exactly once, and no '--- (tail) ---' label" \
        "rc=$B_RC soleur_lines=${_leaked:-?} tail_copies=${_tails:-?} tail_labels=${_label:-?} -- a raw unfiltered tail append publishes per-suite diagnostics to a PUBLIC issue and duplicates the tail"
    fi
  done

  # Arm 4's actions: main is UNVERIFIED, not known-broken, so no revert instruction.
  run_filer "$BEHAVE_DIR/fx-controls-zero-failed.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  row "(B18)$ARM the 'did not complete' arm says no failing suite was confirmed" \
    "arm 4 must tell the reader main is unverified, not known broken" \
    "$([[ "$B_RC" -eq 0 ]] && grep -qF -- 'confirmed no failing suite' "$BEHAVE_DIR/run/issue-body.md"; echo $?)"
  CASES=$((CASES + 1))
  row "(B18b)$ARM the 'did not complete' arm prescribes no revert and names the step-list command" \
    "arm 4 inherited the default ACTIONS ('identify the commit and revert it'), or lost its re-derivation hint" \
    "$([[ "$B_RC" -eq 0 ]] \
        && ! grep -qF -- 'Fix the tests or revert the breaking change' "$BEHAVE_DIR/run/issue-body.md" \
        && ! grep -qF -- 'Identify the commit that introduced the failure' "$BEHAVE_DIR/run/issue-body.md" \
        && grep -qF -- 'gh run view' "$BEHAVE_DIR/run/issue-body.md"; echo $?)"

  # Elapsed seconds, when the step recorded them, appear next to the outcomes in the body.
  B_TESTS_ELAPSED_S=2412 run_filer "$BEHAVE_DIR/fx-fail-no-breakdown.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  if grep -qE 'elapsed_s=2412' "$BEHAVE_DIR/run/issue-body.md" 2>/dev/null; then
    pass "(B19)$ARM the step-outcomes line carries the tests step's elapsed seconds"
  else
    fail "(B19)$ARM the step-outcomes line carries the tests step's elapsed seconds" \
      "without the figure the reader cannot compare the step's elapsed time with its ceiling"
  fi
  # A non-numeric value must not reach the body at all (the value arrives from \$GITHUB_OUTPUT,
  # which every suite child inherits).
  B_TESTS_ELAPSED_S='12::error::injected' run_filer "$BEHAVE_DIR/fx-fail-no-breakdown.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  if [[ "$B_RC" -ne 0 || "$(b_title)" != "$T_DNC" ]] || grep -qF -- 'injected' "$BEHAVE_DIR/run/issue-body.md" 2>/dev/null; then
    fail "(B19b)$ARM a non-numeric elapsed value is dropped, not echoed" \
      "the value could be written by any suite child that inherits \$GITHUB_OUTPUT"
  else
    pass "(B19b)$ARM a non-numeric elapsed value is dropped, not echoed"
  fi
  # The infra figure and the existing-tracker COMMENT path carry it too.
  B_INFRA_ELAPSED_S=2326 run_filer "$BEHAVE_DIR/fx-fail-no-breakdown.txt" "$NO_TRACKER" "$SHELLOPTS_ARM" "$BEHAVE_DIR/fx-red-only.txt" failure failure
  CASES=$((CASES + 1))
  row "(B19c)$ARM the step-outcomes line carries the infra step's elapsed seconds" \
    "rc=$B_RC -- the infra half of the figure pair was unpinned" \
    "$([[ "$B_RC" -eq 0 ]] && grep -qF -- 'elapsed_s=2326' "$BEHAVE_DIR/run/issue-body.md"; echo $?)"
  B_TESTS_ELAPSED_S=2412 run_filer "$BEHAVE_DIR/fx-fail-no-breakdown.txt" "$HAS_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  row "(B19d)$ARM the existing-tracker comment carries the elapsed seconds too" \
    "rc=$B_RC -- a flapping run's later comments would lose the figure the first body had" \
    "$([[ "$B_RC" -eq 0 ]] && grep -qF -- 'elapsed_s=2412' "$BEHAVE_DIR/run/issue-comment.md"; echo $?)"

  # --- the runner prints no breakdown on a plain failing run: the fallback --------------------
  run_filer "$BEHAVE_DIR/fx-fail-short-terminal.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  row "(B20)$ARM a [FAIL] line + a short terminal marker and NO breakdown selects 'tests failing'" \
    "rc=$B_RC title=$(b_title) -- scripts/test-all.sh prints its breakdown only when something was killed/skipped/declined, so a plain failing run would otherwise read as 'did not complete'" \
    "$([[ "$B_RC" -eq 0 && "$(b_title)" == "$T_FAIL" ]]; echo $?)"
  run_filer "$BEHAVE_DIR/fx-short-terminal-gone.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  row "(B20b)$ARM the parent-death line disqualifies the fallback (a kill is not a verdict)" \
    "rc=$B_RC title=$(b_title)" \
    "$([[ "$B_RC" -eq 0 && "$(b_title)" == "$T_DNC" ]]; echo $?)"
  run_filer "$BEHAVE_DIR/fx-nested-short-then-full.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  row "(B20c)$ARM a nested runner's short marker followed by the outer full marker is not a failure" \
    "rc=$B_RC title=$(b_title) -- the LAST terminal marker is the outer runner's" \
    "$([[ "$B_RC" -eq 0 && "$(b_title)" == "$T_DNC" ]]; echo $?)"
  # The #8112 capture itself (0-failed breakdown AND a short terminal marker) must stay arm 4:
  # a printed breakdown is authoritative and disables the fallback.
  run_filer "$BEHAVE_DIR/fx-controls-zero-failed.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  row "(B20d)$ARM a printed 0-failed breakdown disables the terminal-marker fallback" \
    "rc=$B_RC title=$(b_title) -- the exact #8112 capture would re-title itself 'tests failing'" \
    "$([[ "$B_RC" -eq 0 && "$(b_title)" == "$T_DNC" ]]; echo $?)"

  run_filer "$BEHAVE_DIR/fx-killed-spaced.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  row "(B20e)$ARM a killed suite whose label contains spaces still selects 'terminated' and is named" \
    "rc=$B_RC title=$(b_title) -- the anchor required a label with no space, so the real 'apps/web-platform [unit]' labels were never named" \
    "$([[ "$B_RC" -eq 0 && "$(b_title)" == "$T_TERM" ]] && grep -q '^\[KILLED\] apps/web-platform \[unit\]' "$BEHAVE_DIR/run/issue-body.md"; echo $?)"

  # --- binary captures, redaction order of the new blocks, per-capture state, outcome shapes ---
  run_filer "$BEHAVE_DIR/fx-nul.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  row "(B21)$ARM a NUL byte in the capture does not hide a RED line from the verdict" \
    "rc=$B_RC title=$(b_title) -- GNU grep prints 'Binary file matches' for a file with a NUL unless -a is given" \
    "$([[ "$B_RC" -eq 0 && "$(b_title)" == "$T_FAIL" ]]; echo $?)"
  run_filer "$BEHAVE_DIR/fx-evidence-above-tail.txt" "$NO_TRACKER" "$SHELLOPTS_ARM"
  CASES=$((CASES + 1))
  row "(B22)$ARM a token on a [FAIL], a RED and a parent-process-gone line is redacted in the public body" \
    "rc=$B_RC -- the new display blocks must be appended BEFORE the redaction pass" \
    "$([[ "$B_RC" -eq 0 ]] \
        && [[ "$(grep -c -- '<redacted-gh-token>' "$BEHAVE_DIR/run/issue-body.md")" -ge 3 ]] \
        && ! grep -qF -- "$_TOK" "$BEHAVE_DIR/run/issue-body.md"; echo $?)"
  CASES=$((CASES + 1))
  row "(B22b)$ARM the RED, [FAIL] and gone lines above the tail window all reach the body" \
    "the dedicated appends are the only way these lines (34 lines above the end) get published" \
    "$(grep -q '^RED  apps/web-platform/infra/evidence-red.test.sh' "$BEHAVE_DIR/run/issue-body.md" \
        && grep -q '^\[FAIL\] scripts/evidence-a' "$BEHAVE_DIR/run/issue-body.md" \
        && grep -q '^ERROR: parent process gone' "$BEHAVE_DIR/run/issue-body.md"; echo $?)"
  # cap_fail is PER CAPTURE: a confirmed tests capture must not launder a bare [FAIL] in infra.
  run_filer "$BEHAVE_DIR/fx-fail-corroborated.txt" "$NO_TRACKER" "$SHELLOPTS_ARM" "$BEHAVE_DIR/fx-bare-fail.txt" failure failure
  CASES=$((CASES + 1))
  row "(B23)$ARM a confirmed tests capture does not launder an unconfirmed [FAIL] in the infra capture" \
    "rc=$B_RC title=$(b_title) unconfirmed_labels=$(b_count_re '^--- unconfirmed')" \
    "$([[ "$B_RC" -eq 0 && "$(b_title)" == "$T_FAIL" && "$(b_count_re '^--- unconfirmed')" == "1" ]]; echo $?)"
  # Outcome shapes: success + failure, cancelled, and an empty (never ran) outcome.
  run_filer "$BEHAVE_DIR/fx-controls-zero-failed.txt" "$NO_TRACKER" "$SHELLOPTS_ARM" "$BEHAVE_DIR/fx-red-only.txt" failure success
  CASES=$((CASES + 1))
  row "(B24)$ARM tests=success with infra=failure reports ONLY the infra capture" \
    "rc=$B_RC title=$(b_title) -- a deleted success-skip re-adds the other step's PASS lines to the body" \
    "$([[ "$B_RC" -eq 0 && "$(b_title)" == "$T_FAIL" ]] \
        && b_has_line '--- infra (outcome=failure) ---' \
        && ! grep -q '^--- scripts-0 ' "$BEHAVE_DIR/run/issue-body.md"; echo $?)"
  run_filer "$BEHAVE_DIR/fx-controls-zero-failed.txt" "$NO_TRACKER" "$SHELLOPTS_ARM" "" cancelled cancelled
  CASES=$((CASES + 1))
  row "(B25)$ARM a cancelled step with no confirmed failure selects 'did not complete'" \
    "rc=$B_RC title=$(b_title) -- a step-ceiling kill is outcome cancelled, never a failure verdict" \
    "$([[ "$B_RC" -eq 0 && "$(b_title)" == "$T_DNC" ]]; echo $?)"
  run_filer "$BEHAVE_DIR/fx-controls-zero-failed.txt" "$NO_TRACKER" "$SHELLOPTS_ARM" "" - -
  CASES=$((CASES + 1))
  row "(B26)$ARM two steps that never ran select 'could not run'" \
    "rc=$B_RC title=$(b_title) -- an unconditional RAN_ANY=1 makes this arm unreachable" \
    "$([[ "$B_RC" -eq 0 && "$(b_title)" == "CI: main-branch health check could not run" ]]; echo $?)"
done

# Both shell arms must each have run exactly once: `for ARM in "-e" "-e"` would keep the count and
# silently never run the pipefail arm.
CASES=$((CASES + 1))
if [[ "$ARM_E" -eq 1 && "$ARM_PF" -eq 1 ]]; then
  pass "(B27) both shell arms (-e and -eo pipefail) each ran the behavioural rows exactly once"
else
  fail "(B27) both shell arms (-e and -eo pipefail) each ran the behavioural rows exactly once" \
    "-e ran $ARM_E time(s), -eo pipefail ran $ARM_PF time(s)"
fi

# ---- the Record step outcomes `run:` body, EXECUTED (the numeric guard feeds a workflow command) ----
# $GITHUB_OUTPUT is inherited by every suite child, so the elapsed values are suite-controlled input
# that reaches `echo "::notice ..."`. Only an executed body can show a value cannot smuggle a command.
CASES=$((CASES + 1))
if ! python3 - "$WF" "$BEHAVE_DIR/run" > "$BEHAVE_DIR/record.sh" 2>"$BEHAVE_DIR/record.err" <<'PY'
import sys
raw = open(sys.argv[1]).read().splitlines()
start = next(i for i, l in enumerate(raw) if l == "      - name: Record step outcomes")
j = start
while raw[j].strip() != "run: |":
    j += 1
body = []
for line in raw[j + 1:]:
    if line.strip() == "":
        body.append("")
        continue
    if not line.startswith("          "):
        break
    body.append(line[10:])
text = "\n".join(body) + "\n"
assert len(body) >= 8, f"extracted only {len(body)} lines"
sandbox = sys.argv[2].rstrip("/") + "/"
text = text.replace("${{ steps.mintwatch.outputs.verdict }}", "green").replace("/tmp/", sandbox)
# Any `${{ }}` still present is an expression the engine would interpolate INTO the script.
assert "${{" not in text, "Record step body still contains a ${{ }} expression after the mint substitution"
sys.stdout.write(text)
PY
then
  fail "(R0) the Record step's run: body extracts with no workflow expression left beyond the mint substitution" "$(head -3 "$BEHAVE_DIR/record.err")"
else
  pass "(R0) the Record step's run: body extracts with no workflow expression left beyond the mint substitution"
fi
rec() { # $1 number of status.env legs to stage -> the ::notice line
  rm -rf "$BEHAVE_DIR/run/leg-reports"
  mkdir -p "$BEHAVE_DIR/run/leg-reports"
  local i=0 l
  for l in $EXPECTED_LEGS_FULL; do
    [[ "$i" -lt "$1" ]] || break
    mkdir -p "$BEHAVE_DIR/run/leg-reports/monitor-leg-$l"
    printf 'outcome=success\n' > "$BEHAVE_DIR/run/leg-reports/monitor-leg-$l/status.env"
    i=$((i + 1))
  done
  env EXPECTED_LEGS="$EXPECTED_LEGS_FULL" \
      R_WEBPLAT=success R_MUT=success R_BUN=success R_SCRIPTS=failure R_HEAVY=success R_INFRA=success \
      GITHUB_STEP_SUMMARY="$BEHAVE_DIR/summary.txt" \
      bash --noprofile --norc -e "$BEHAVE_DIR/record.sh" 2>&1 | grep -a '^::notice' | head -1
}
_N='::notice title=main-health-outcomes::SOLEUR_MAIN_HEALTH webplat=success mut=success bun=success scripts=failure heavy=success infra=success mint=green'
# shellcheck disable=SC2086
_NLEGS=$(wc -w <<<"$EXPECTED_LEGS_FULL")
CASES=$((CASES + 1))
row "(R1) a full ${_NLEGS}-leg report reaches the ::notice annotation" "got: $(rec "$_NLEGS")" \
  "$([[ "$(rec "$_NLEGS")" == "$_N legs=${_NLEGS}/${_NLEGS}" ]]; echo $?)"
CASES=$((CASES + 1))
row "(R2) a partial report counts only staged legs" "got: $(rec 3)" \
  "$([[ "$(rec 3)" == "$_N legs=3/${_NLEGS}" ]]; echo $?)"
CASES=$((CASES + 1))
row "(R3) no leg reports still emits the annotation with legs=0/${_NLEGS}" "got: $(rec 0)" \
  "$([[ "$(rec 0)" == "$_N legs=0/${_NLEGS}" ]]; echo $?)"

# ── (MWd) the mintwatch step body, EXECUTED (#9082) ────────────────────────────
#
# The MW static rows pin TOKENS (gh flags, the red-set members, ::error::) — a
# verdict-polarity swap (`failure|startup_failure) VERDICT="green"`) survives all
# of them. The convention this suite established for the filer and the Record
# step applies here too: extract the real run: body and EXECUTE it, with a stub
# `gh` feeding each fixture, and read the $GITHUB_OUTPUT the step writes. An
# API-error arm is asserted to emit ::error:: AND verdict=unknown — never a
# silent green.
CASES=$((CASES + 1))
if ! python3 - "$WF" > "$BEHAVE_DIR/mintwatch.sh" 2>"$BEHAVE_DIR/mintwatch.err" <<'PY'
import sys
raw = open(sys.argv[1]).read().splitlines()
start = next(i for i, l in enumerate(raw)
             if l == "      - name: Read newest mint-inngest-bootstrap-tag run (slow-path)")
j = start
while raw[j].strip() != "run: |":
    j += 1
body = []
for line in raw[j + 1:]:
    if line.strip() == "":
        body.append("")
        continue
    if not line.startswith("          "):
        break
    body.append(line[10:])
text = "\n".join(body) + "\n"
assert len(body) >= 20, f"extracted only {len(body)} lines"
assert "${{" not in text, "mintwatch body still contains a ${{ }} expression"
sys.stdout.write(text)
PY
then
  fail "(MWd0) the mintwatch step's run: body extracts with no workflow expression left" "$(head -3 "$BEHAVE_DIR/mintwatch.err")"
else
  pass "(MWd0) the mintwatch step's run: body extracts with no workflow expression left"
fi

# The stub answers `gh run list` only — every other gh call fails loudly so a new
# producer sneaking in cannot silently succeed under the fixture. Written once,
# with the fixture path baked in (the child env does not export BEHAVE_DIR).
mkdir -p "$BEHAVE_DIR/mintstub"
GH_STUB="$BEHAVE_DIR/mintstub/gh"
cat > "$GH_STUB" <<EOF
#!/usr/bin/env bash
if [[ "\$1" == "run" && "\$2" == "list" ]]; then
  fx="\$(cat "$BEHAVE_DIR/mintstub/fx.txt")"
  if [[ "\$fx" == "@FAIL" ]]; then echo "gh: api error (stub)" >&2; exit 1; fi
  cat "$BEHAVE_DIR/mintstub/fx.txt"
else
  echo "gh stub: unexpected argv: \$*" >&2; exit 2
fi
EOF
chmod +x "$GH_STUB"
mwv() { # $1 = fixture file (JSON emitted by the stub; a file whose content is
        # "@FAIL" makes gh exit 1)  -> prints the verdict line the step emitted
  local fx="$1" out="$BEHAVE_DIR/mintstub/out.txt"
  : > "$out"
  cp "$fx" "$BEHAVE_DIR/mintstub/fx.txt"
  env PATH="$BEHAVE_DIR/mintstub:/usr/bin:/bin" GH_TOKEN=dummy GITHUB_OUTPUT="$out" \
    bash --noprofile --norc "$BEHAVE_DIR/mintwatch.sh" > "$BEHAVE_DIR/mintstub/stdout.txt" 2>&1
  grep -oE 'verdict=[a-z]+' "$out" | tail -1
}
MWFX="$BEHAVE_DIR/mintstub/fixtures"; mkdir -p "$MWFX"
printf '%s' '[{"databaseId":1,"conclusion":"failure","status":"completed","createdAt":"2026-10-06T00:00:00Z","headSha":"abc"}]' > "$MWFX/failure.json"
printf '%s' '[{"databaseId":1,"conclusion":"startup_failure","status":"completed","createdAt":"2026-10-06T00:00:00Z","headSha":"abc"}]' > "$MWFX/startup_failure.json"
printf '%s' '[{"databaseId":1,"conclusion":"success","status":"completed","createdAt":"2026-10-06T00:00:00Z","headSha":"abc"}]' > "$MWFX/success.json"
printf '%s' '[]' > "$MWFX/none.json"
printf '%s' '[{"databaseId":1,"conclusion":null,"status":"in_progress","createdAt":"2026-10-06T00:00:00Z","headSha":"abc"}]' > "$MWFX/inflight.json"
printf '%s' '[{"databaseId":1,"conclusion":"failure","status":"completed","createdAt":"2026-10-05T00:00:00Z","headSha":"abc"},{"databaseId":2,"conclusion":"success","status":"completed","createdAt":"2026-10-06T00:00:00Z","headSha":"def"}]' > "$MWFX/newest-completed-wins.json"
printf '%s' 'not-json' > "$MWFX/invalid.json"
printf '%s' '@FAIL' > "$MWFX/api-error.txt"
for _fx in failure:red startup_failure:red success:green none:green inflight:green newest-completed-wins:green; do
  _name="${_fx%%:*}"; _want="${_fx##*:}"
  CASES=$((CASES + 1))
  _got="$(mwv "$MWFX/$_name.json")"
  if [[ "$_got" == "verdict=${_want}" ]]; then
    pass "(MWd) a $_name completed-run verdict maps to ${_want}"
  else
    fail "(MWd) a $_name completed-run verdict maps to ${_want}" "got: $_got stdout: $(tail -2 "$BEHAVE_DIR/mintstub/stdout.txt" | tr '\n' ' ')"
  fi
done
CASES=$((CASES + 1))
_got="$(mwv "$MWFX/invalid.json")"
if [[ "$_got" == "verdict=unknown" ]] && grep -q '^::error::' "$BEHAVE_DIR/mintstub/stdout.txt"; then
  pass "(MWd) unparseable gh output emits ::error:: and verdict=unknown — never a silent green"
else
  fail "(MWd) unparseable gh output emits ::error:: and verdict=unknown" "got: $_got stdout: $(tail -2 "$BEHAVE_DIR/mintstub/stdout.txt" | tr '\n' ' ')"
fi
CASES=$((CASES + 1))
_got="$(mwv "$MWFX/api-error.txt")"
if [[ "$_got" == "verdict=unknown" ]] && grep -q '^::error::' "$BEHAVE_DIR/mintstub/stdout.txt"; then
  pass "(MWd) a gh failure emits ::error:: and verdict=unknown — never a silent green"
else
  fail "(MWd) a gh failure emits ::error:: and verdict=unknown" "got: $_got stdout: $(tail -2 "$BEHAVE_DIR/mintstub/stdout.txt" | tr '\n' ' ')"
fi

# ACCOUNTING CONSERVATION. Placed BEFORE the positive control on purpose: the
# control below also trips on a neutered pass()/fail(), and whichever check runs
# first is the one that names the fault. This one names it most precisely --
# "N assertions were dispatched and only M verdicts came back" -- and it covers
# a case the control cannot: a dispatch site whose verdict is silently dropped
# while pass()/fail() themselves still work.
#
# Reported with `printf >&2` + `exit 1` DIRECTLY, never through fail(): a check
# that reports by calling fail() increments the same counter the exit status
# reads, so neutering fail() silences the rows AND the check that exists to
# notice the silence.
if [[ $((PASS + FAIL)) -ne "$CASES" ]]; then
  printf '\n[FATAL] accounting: PASS+FAIL (%d) != CASES (%d).\n' \
    "$((PASS + FAIL))" "$CASES" >&2
  if [[ $((PASS + FAIL)) -lt "$CASES" ]]; then
    printf '  An assertion was dispatched but its verdict was not recorded — that is what a neutered pass()/fail() looks like.\n' >&2
  else
    printf '  A verdict was recorded at a call site with no `CASES=$((CASES + 1))` before it. This is a harness bug, not a product failure: add the increment at that call site.\n' >&2
  fi
  echo "=== Results: $PASS passed, $FAIL failed ($CASES assertions dispatched) ==="
  exit 1
fi

# POSITIVE CONTROL. The floor below counts PASS+FAIL, so it catches a dispatch
# layer that stops emitting entirely -- but NOT a `fail()` neutered to a no-op,
# which would keep the count while making the suite structurally incapable of
# reddening. Exercise both counters and prove each moved.
_p0=$PASS; _f0=$FAIL
pass "positive-control probe" >/dev/null
fail "positive-control probe" "deliberate" 2>/dev/null
if [[ "$PASS" -eq $((_p0 + 1)) && "$FAIL" -eq $((_f0 + 1)) ]]; then
  PASS=$((_p0 + 1)); FAIL=$_f0   # keep the pass, retract the deliberate fail
  echo "  [ok]   positive control: pass() and fail() both mutate their counters"
else
  echo "  [FAIL] positive control: pass()/fail() do not mutate their counters" >&2
  echo "         PASS $_p0->$PASS  FAIL $_f0->$FAIL" >&2
  exit 1
fi

# ANTI-VACUITY FLOOR. Every assertion above is dispatched through pass()/fail(),
# so deleting the python block, or having it emit nothing, would otherwise exit 0
# having asserted nothing -- the exact "a check that cannot report is
# indistinguishable from one that passed" class. A FLOOR, not equality: a new
# assertion must not require editing this number.
# Calibrated to the CURRENT count, not left at the pre-#7424 value of 14. Slack in this
# floor IS the budget a stranded layer has to hide in: at 14-against-56, making the static
# block emit nothing reported 28 assertions / exit 0 (all nine #7424 static guards gone),
# and stranding the behavioural battery reported 30 / exit 0 (all 26 AC21/AC22/AC23
# assertions gone, incl. redaction and forged-marker rejection).
#
# Reported with `printf >&2` + `exit 1` DIRECTLY, never by bumping FAIL. A floor
# that reports itself through FAIL increments the same counter the exit status
# reads, so neutering pass()/fail() silences every row AND the floor that exists
# to notice the silence -- the suite prints a total and exits 0. A floor enforced
# through the suspect cannot witness the suspect.
# Raised from 63 to 135 in #8112 (the classifier, leak, elapsed-annotation and Sentry-parity rows;
# every behavioural row runs in BOTH shell arms, so count rows x 2). Re-read the current total
# from the `anti-vacuity: N assertions ran` line rather than carrying this literal forward.
# Recalibrated to 155 for #9410 (the sharded-leg rewrite): the JOBS-pin mutation matrix and the
# tests/infra two-step rows retired with the single-job shape; new shard guards (S1-S6, needs-lockstep,
# per-leg elapsed) landed in their place. Recalibrated to 156 for #12626 (the test-webplat-mutations
# leg: S7 plus the 18-leg census rows). Set to the MEASURED count (the `anti-vacuity: N assertions ran`
# line), not below it: slack here is budget for deleted rows to hide in. Raised to 158 for #13512
# (the (APT) pin; the floor had also lagged the measured count by one). Raised to 173 for #12990
# (the (PAR) parity row). Raised to 189 in #12990's review, when (PAR) became a verbatim install-step comparison:
# 4 property rows, PAR-PERM, 19 mutation rows (M1-M12 with lettered variants), M6b, M8-job/M8-workflow, CTL, H2-H4.
# Raised to 203 in the fix round: 5 property rows, PAR-PERM, PAR-DET, 28 mutation rows (M1-M13 with lettered variants,
# PERM-M1..M3), 9 clean rows (M8-job, M8-workflow, M8c, CTL, H2-H6), M6b = 45 (PAR) rows; a dirty pristine still emits 45.
# Raised to 209 for #13942 S1 (CTO G4): check (6)'s own mutation rows 6-C1..C4 and PAR-M12b (the setup-go
# cache path); (PAR) is now 46 rows, and a dirty pristine (6) still emits all four C rows as red.
# Raised to 219 in #13969's review (F15-F17): 6-C5..C8 (a timed step after the suite, a missing job
# ceiling, the first-key and quoted spellings) and one 6-C9 row per leg job; a dirty pristine (6) still
# emits all 14 C rows as red.
# Raised to 224 in #13969's fix round 1 (G3a-G3c): 6-C10 (a non-whole step ceiling), 6-C11..C13 (report
# ceiling missing, 7.5, -5) and 6-C14 (test-webplat's apt step, needle from the pristine parse); a dirty
# pristine (6) still emits all 19 C rows as red.
# Raised to 225 in #13969's review round 2: 6-C15 (test-bun's first and last steps gain 3- and
# 4-minute ceilings, so a checker that drops either end of the step list fails); a dirty pristine (6)
# still emits all 20 C rows as red.
MIN_ASSERTIONS=225
TOTAL=$((PASS + FAIL))
if [[ "$TOTAL" -lt "$MIN_ASSERTIONS" ]]; then
  printf '\n[FATAL] anti-vacuity floor: only %d assertion(s) ran, expected >= %d.\n' \
    "$TOTAL" "$MIN_ASSERTIONS" >&2
  echo "=== Results: $PASS passed, $FAIL failed ($CASES assertions dispatched) ==="
  exit 1
fi
pass "anti-vacuity: $TOTAL assertions ran (floor $MIN_ASSERTIONS)"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[[ "$FAIL" -eq 0 ]]
