#!/usr/bin/env bash
# Guard 1 engine (#9454): every context required by ANY ruleset on main must be produced on
# a `merge_group` event. A required context with no merge_group producer leaves the queue
# entry pending forever (the 2026-06-30 deadlock, see the merge-queue PIR).
#
# OFFLINE and read-only: no gh, no network, no credentials. Reads
#   - scripts/ci-required-ruleset-canonical-required-status-checks.json   (CI Required)
#   - scripts/ci-cla-required-ruleset-canonical-required-status-checks.json (CLA Required)
#   - .github/workflows/*.yml
# so a context added to either ruleset is audited without editing this script. The
# canonical JSONs are held equal to the live rulesets by the daily ruleset audit.
#
# Per context (EXACTLY ONE producing job; zero is a missing producer, two is ambiguity):
#   * the workflow's `on:` must contain merge_group (map, list and string forms; PyYAML
#     parses the bare key `on` as boolean True),
#   * the job's `if:` must be absent, an event-independent status form (always(), success(),
#     !cancelled(), true, or an `&&` of those; the YAML boolean too), or name merge_group
#     POSITIVELY with every other `&&` operand able to be true (`github.run_attempt > 0 &&
#     github.event_name == 'merge_group'` is accepted). A merge_group inside `!=`, `!(...)` or
#     `!contains/startsWith/endsWith(...)`, or an `&&` with a provably false operand (`false`, `0`,
#     `!true`, `github.event_name == 'pull_request'`), excludes the event and fails closed. So do
#     failure(), cancelled(), `!= 'pull_request'` and a bare ref/actor test: none can be shown to
#     run on a merge_group. Parsing is `||` of `&&` of terms at parenthesis depth 0, string-aware,
#   * a context of the CLA Required ruleset has no real merge_group producer by design (its
#     real jobs run on pull_request_target/issue_comment). The synthetic names are DERIVED from
#     the CLA canonical JSON (no hand-typed list); each is satisfied ONLY by the synthetic
#     workflow, whose step that posts conclusion=success must be unconditional: no step-level
#     `if:`, no `continue-on-error` anywhere in the job, no job `needs:`. The set of names that
#     step posts must equal the CLA canonical names (an extra or a missing name is a failure).
#
# Checkout bound (#14911): every workflow that runs on merge_group and uses actions/checkout sets the
# two GIT_HTTP_LOW_SPEED_* variables at workflow level, unless CHECKOUT_BOUND_EXEMPT names it. Not
# examined: a `git fetch` in a `run:` step, a checkout inside a called workflow or a composite action,
# and any workflow while the queue is off (see below).
#
# Rollback guard: when infra/github/ruleset-ci-required.tf carries NO `merge_queue` token outside
# comments there is no queue and no merge_group producer is required (a rollback PR may re-add
# CodeQL). The test is a string-aware comment strip followed by a token search, the same shape as
# Guard 2's `_mq_queue_absent`, so `dynamic "merge_queue" {`, `rules { merge_queue {` on one line,
# and a `"refs/heads/*"` string followed by a later `*/` all read as queue-ON. The probe then prints `merge-group-coverage=SKIPPED (no merge_queue rule: producers not required)` and
# exits 0; that line is deliberately NOT an OK line.
#
# Output (stdout): `merge-group-coverage=OK contexts=<n> producers=<m>` and exit 0, or one
# `::error::merge-group-coverage: <context>: <reason>` line per failure, a FAIL summary and
# exit 1. Exit 2 is a usage/environment error (missing file, no PyYAML, unparseable YAML).
#
# Usage: scripts/probe-merge-group-coverage.sh [repo-root]
# Test seams (used by plugins/soleur/test/required-checks-merge-group-coverage.test.sh):
#   MGC_WORKFLOWS_DIR, MGC_CI_JSON, MGC_CLA_JSON, MGC_TF, MGC_MIN_CONTEXTS.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${1:-$(cd "$SCRIPT_DIR/.." && pwd)}"

command -v python3 >/dev/null 2>&1 || { echo "::error::merge-group-coverage: python3 not found" >&2; exit 2; }

# SCRIPT_DIR goes in as argv[2]: the heredoc has no __file__, and the shared splitter lives in
# "$SCRIPT_DIR/lib" (never resolved from ROOT: the coverage suite runs this under env -i from a sandbox).
exec python3 - "$ROOT" "$SCRIPT_DIR" <<'PY'
import glob
import json
import os
import re
import sys

try:
    import yaml
except ImportError:
    print("::error::merge-group-coverage: python3 has no PyYAML module")
    sys.exit(2)

# The quote-aware depth-0 splitter is shared with the A8 cancellation census
# (plugins/soleur/test/pr-fanout-ledger.test.sh, #14319); one copy, in scripts/lib/gha_if_split.py.
# Fail closed unless THIS tree's module is the one imported: `python3 -` keeps CWD (and
# PYTHONPATH) on sys.path, so a missing file must not fall through to a same-named shadow.
_lib = os.path.join(sys.argv[2], "lib")
sys.path.insert(0, _lib)
try:
    if not os.path.isfile(os.path.join(_lib, "gha_if_split.py")):
        raise ImportError("not found under %s" % _lib)
    from gha_if_split import _split_top, _wrapped_in_parens
except Exception as exc:
    print("::error::merge-group-coverage: cannot import scripts/lib/gha_if_split.py (%s)" % exc)
    sys.exit(2)

# The synthetic workflow; the contexts it (and only it) covers on merge_group are the CLA
# canonical's, derived below.
SYNTHETIC_WORKFLOW = "merge-queue-cla-synthetics.yml"
# Floor on the number of contexts examined: an empty or relocated canonical must not read
# as "all covered". 13 = 11 CI (post-#12089 umbrella consolidation 23 -> 10, +two S4/PR3b
# contexts made required by #10859, -1 for the S4 ratchet context retired 2026-11-09) + 2 CLA.
MIN_CONTEXTS_DEFAULT = 13

root = sys.argv[1]
wf_dir = os.environ.get("MGC_WORKFLOWS_DIR") or os.path.join(root, ".github", "workflows")
ci_json = os.environ.get("MGC_CI_JSON") or os.path.join(
    root, "scripts", "ci-required-ruleset-canonical-required-status-checks.json")
cla_json = os.environ.get("MGC_CLA_JSON") or os.path.join(
    root, "scripts", "ci-cla-required-ruleset-canonical-required-status-checks.json")
tf_path = os.environ.get("MGC_TF") or os.path.join(root, "infra", "github", "ruleset-ci-required.tf")
min_contexts = int(os.environ.get("MGC_MIN_CONTEXTS") or MIN_CONTEXTS_DEFAULT)

failures = []


def fail(ctx, reason):
    failures.append((ctx, reason))
    print("::error::merge-group-coverage: %s: %s" % (ctx, reason))


def die(msg):
    print("::error::merge-group-coverage: %s" % msg)
    sys.exit(2)


def read_contexts(path):
    if not os.path.isfile(path):
        die("canonical file not found: %s" % path)
    try:
        with open(path) as fh:
            data = json.load(fh)
    except ValueError as exc:
        die("canonical file is not valid JSON: %s (%s)" % (path, exc))
    if not isinstance(data, list):
        die("canonical file is not a JSON array: %s" % path)
    out = []
    for item in data:
        if not isinstance(item, dict) or not isinstance(item.get("context"), str) or not item["context"]:
            die("canonical entry without a string context in %s" % path)
        out.append(item["context"])
    return out


def on_of(d):
    # PyYAML (YAML 1.1) parses the bare key `on` as the boolean True.
    for k in ("on", True):
        if k in d:
            return d[k]
    return None


def triggers(d):
    on = on_of(d)
    if isinstance(on, dict):
        return set(str(k) for k in on)
    if isinstance(on, list):
        return set(str(k) for k in on)
    if isinstance(on, str):
        return {on}
    return set()


def _strip_negations(s):
    """Delete every negated sub-expression: `!(...)`, `!fn(...)` (balanced parentheses) and
    `!token`. `!=` is not a negation operator and is handled separately."""
    out = []
    i = 0
    n = len(s)
    while i < n:
        c = s[i]
        if c == "!" and not (i + 1 < n and s[i + 1] == "="):
            j = i + 1
            while j < n and s[j].isspace():
                j += 1
            k = j
            while k < n and (s[k].isalnum() or s[k] in "_.-"):
                k += 1
            while k < n and s[k].isspace():
                k += 1
            if k < n and s[k] == "(":
                depth = 0
                while k < n:
                    if s[k] == "(":
                        depth += 1
                    elif s[k] == ")":
                        depth -= 1
                        if depth == 0:
                            k += 1
                            break
                    k += 1
                i = k
            else:
                i = max(j, k if k > j else j)
                while i < n and (s[i].isalnum() or s[i] in "_.-'\""):
                    i += 1
            out.append(" ")
            continue
        out.append(c)
        i += 1
    return "".join(out)


# Terms that do not depend on the event: they run on a merge_group exactly as on any other event.
_STATUS_TERMS = {"always()", "success()", "!cancelled()", "true", "1"}
_FALSE_TERMS = {"false", "0", "''", '""', "null", "!true", "!1", "!always()", "!(true)", "!(1)", "!(always())"}
_TRUE_TERMS = {"!false", "!0", "!null", "!''", '!""', "!(false)", "!(0)", "!(null)"}


def _term(t):
    """Classify one `&&`-operand. Returns (can_run, positive, status): can_run is False when the term
    is provably false on a merge_group event; positive when it names merge_group outside a negation;
    status when it is an event-independent always-true term (always(), success(), !cancelled(), true).
    A term this parser does not understand is neutral (can_run True, not positive, not status): it
    never makes a job acceptable by itself."""
    t = t.strip()
    if t == "":
        return (True, False, True)
    if _wrapped_in_parens(t):
        return _expr(t[1:-1])
    low = re.sub(r"\s+", "", t)
    if low in _FALSE_TERMS:
        return (False, False, False)
    if low in _STATUS_TERMS or low in _TRUE_TERMS:
        return (True, False, True)
    # event_name is decidable on this path: it IS 'merge_group'.
    m = re.fullmatch(r"github\.event_name(==|!=)'([^']*)'|'([^']*)'(==|!=)github\.event_name", low)
    if m:
        op = m.group(1) or m.group(4)
        lit = m.group(2) if m.group(1) else m.group(3)
        holds = (lit == "merge_group") if op == "==" else (lit != "merge_group")
        # `== 'merge_group'` names the event positively; `!= 'merge_group'` is provably false here;
        # `== 'pull_request'` is provably false here; `!= 'pull_request'` can run but does not name
        # merge_group, so it is never sufficient (the header rule: name merge_group positively).
        if not holds:
            return (False, False, False)
        return (True, op == "==" and lit == "merge_group", False)
    if low.startswith("!") and "merge_group" in low:
        # A negation that names merge_group (`!(github.event_name == 'merge_group')`, `!contains(..)`)
        # excludes the event, or at best can exclude it: fail closed.
        return (False, False, False)
    pos = re.sub(r"!=\s*['\"]merge_group['\"]|['\"]merge_group['\"]\s*!=", "", t)
    pos = _strip_negations(pos)
    return (True, "merge_group" in pos, False)


def _conj(c):
    terms = [_term(x) for x in _split_top(c, "&&")]
    return (all(x[0] for x in terms), any(x[1] for x in terms), all(x[2] for x in terms))


def _expr(s):
    """(can_run, positive, status) of a disjunction. Optimistic across `||`: any runnable disjunct
    counts, because `merge_group || pull_request` runs on a merge_group."""
    parts = [_conj(d) for d in _split_top(s, "||")]
    live = [p for p in parts if p[0] and (p[1] or p[2])]
    if live:
        return (True, any(p[1] for p in live), any(p[2] for p in live))
    return (any(p[0] for p in parts), False, False)


def if_ok(expr, ctx):
    """True only when the job `if:` provably lets the job run on a merge_group event: absent, a
    boolean true, an event-independent status form (always(), success(), !cancelled(), true, or an
    `&&` of those), or an expression that names merge_group POSITIVELY with every other `&&`
    operand able to be true. Fails closed on anything this parser cannot prove (failure(),
    cancelled(), `!= 'pull_request'`, a bare ref/actor test, ...)."""
    # YAML `if: true` loads as the boolean True, `if: false` as False.
    if expr is None:
        return True
    if isinstance(expr, bool):
        return expr
    s = re.sub(r"\$\{\{|\}\}", "", str(expr)).strip()
    if s == "":
        return True
    can_run, positive, status = _expr(s)
    return can_run and (positive or status)


try:
    Loader = yaml.CSafeLoader
except AttributeError:
    Loader = yaml.SafeLoader

if not os.path.isdir(wf_dir):
    die("workflows directory not found: %s" % wf_dir)

# producers_by_name: resolved job name (else job id) -> [(file, job id, triggers, if)]
workflows = {}
producers_by_name = {}
for path in sorted(glob.glob(os.path.join(wf_dir, "*.yml")) + glob.glob(os.path.join(wf_dir, "*.yaml"))):
    try:
        with open(path) as fh:
            d = yaml.load(fh, Loader=Loader)
    except yaml.YAMLError as exc:
        die("cannot parse %s: %s" % (path, str(exc).splitlines()[0]))
    if not isinstance(d, dict):
        continue
    base = os.path.basename(path)
    workflows[base] = d
    trig = triggers(d)
    jobs = d.get("jobs")
    if not isinstance(jobs, dict):
        continue
    for jid, job in jobs.items():
        if not isinstance(job, dict):
            continue
        name = job.get("name", jid)
        if not isinstance(name, str) or "${{" in name:
            continue
        producers_by_name.setdefault(name, []).append((base, str(jid), trig, job.get("if")))


def success_posting_steps(job):
    """Steps that post a check-run with conclusion=success: (step, names). A step that only posts
    failure (the failure-report step) produces no green context and is not a producer."""
    out = []
    steps = job.get("steps")
    if not isinstance(steps, list):
        return out
    for step in steps:
        run = step.get("run") if isinstance(step, dict) else None
        if not isinstance(run, str) or "check-runs" not in run or not re.search(r"conclusion=success\b", run):
            continue
        names = set()
        for m in re.finditer(r"\bfor\s+\w+\s+in\s+([^;\n]+?)\s*;\s*do\b", run):
            names.update(m.group(1).split())
        for m in re.finditer(r"\bname=\"?([A-Za-z0-9_.-]+)\"?", run):
            names.add(m.group(1))
        out.append((step, names))
    return out


def synthetic_status(ctx):
    """None when the synthetic covers ctx on merge_group, else a reason string."""
    d = workflows.get(SYNTHETIC_WORKFLOW)
    if d is None:
        return "synthetic workflow %s is missing" % SYNTHETIC_WORKFLOW
    if "merge_group" not in triggers(d):
        return "synthetic workflow %s does not trigger on merge_group" % SYNTHETIC_WORKFLOW
    jobs = d.get("jobs") if isinstance(d.get("jobs"), dict) else {}
    for jid, job in jobs.items():
        if not isinstance(job, dict):
            continue
        for step, names in success_posting_steps(job):
            if ctx not in names:
                continue
            if not if_ok(job.get("if"), ctx):
                return "synthetic job %s has an if that excludes merge_group" % jid
            if "needs" in job:
                return "synthetic job %s has needs: (a skipped dependency skips the job)" % jid
            if "continue-on-error" in job or any(
                    isinstance(st, dict) and "continue-on-error" in st for st in job.get("steps", [])):
                return "synthetic job %s has continue-on-error (a failed step would not fail the job)" % jid
            if "if" in step:
                return "the step posting %s in synthetic job %s has a step-level if" % (ctx, jid)
            return None
    return "synthetic workflow %s does not post %s with conclusion=success" % (SYNTHETIC_WORKFLOW, ctx)


def synthetic_posted_names():
    d = workflows.get(SYNTHETIC_WORKFLOW)
    names = set()
    if isinstance(d, dict) and isinstance(d.get("jobs"), dict):
        for job in d["jobs"].values():
            if isinstance(job, dict):
                for _step, step_names in success_posting_steps(job):
                    names |= step_names
    return names


def strip_hcl_comments(s):
    """Strip HCL comments (/* */ blocks, `#` and `//` line comments) OUTSIDE string literals, keeping
    line structure. Ported from _mq_strip_hcl in tests/scripts/test-audit-ruleset-bypass.sh (Guard 2);
    the coverage suite holds the two to the same verdict on the shapes that matter. Returns
    (text, terminated): terminated is False for an unterminated block comment."""
    out = []
    i = 0
    n = len(s)
    instr = False
    while i < n:
        c = s[i]
        if instr:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(s[i + 1])
                i += 2
                continue
            if c == '"':
                instr = False
            i += 1
            continue
        if c == '"':
            instr = True
            out.append(c)
            i += 1
            continue
        if s.startswith("/*", i):
            j = s.find("*/", i + 2)
            if j < 0:
                return "".join(out), False
            out.append("\n" * s.count("\n", i, j))
            i = j + 2
            continue
        if c == "#" or s.startswith("//", i):
            while i < n and s[i] != "\n":
                i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out), True


def merge_queue_present(path):
    """True when ANY `merge_queue` token survives comment stripping. Token-based on purpose (as in
    Guard 2's `_mq_queue_absent`): `dynamic "merge_queue" {`, `rules { merge_queue {` on one line and a
    `"refs/heads/*"` string followed later by `*/` are all queue-ON shapes and must never read as off.
    An unterminated block comment is a parse error in HCL: fail closed (run the full check)."""
    if not os.path.isfile(path):
        die("ruleset terraform file not found: %s" % path)
    with open(path, encoding="utf-8", errors="replace") as fh:
        text = fh.read()
    stripped, terminated = strip_hcl_comments(text)
    if not terminated:
        return True
    return "merge_queue" in stripped


cla_contexts = read_contexts(cla_json)
SYNTHETIC_CONTEXTS = tuple(cla_contexts)
contexts = []
for ctx in read_contexts(ci_json) + cla_contexts:
    if ctx not in contexts:
        contexts.append(ctx)

if not merge_queue_present(tf_path):
    print("merge-group-coverage=SKIPPED (no merge_queue rule: producers not required)")
    sys.exit(0)

if len(contexts) < min_contexts:
    fail("(floor)", "%d contexts examined (floor %d): the canonical required-check lists are empty or truncated"
         % (len(contexts), min_contexts))

producer_jobs = set()
for ctx in contexts:
    if ctx in SYNTHETIC_CONTEXTS:
        reason = synthetic_status(ctx)
        if reason is None:
            producer_jobs.add((SYNTHETIC_WORKFLOW, "synthetic"))
        else:
            fail(ctx, "no merge_group producer (%s)" % reason)
        continue
    prods = producers_by_name.get(ctx, [])
    if not prods:
        fail(ctx, "no merge_group producer (no job in .github/workflows is named or id'd %s)" % ctx)
        continue
    if len(prods) > 1:
        fail(ctx, "ambiguous producer (%d jobs: %s)"
             % (len(prods), ", ".join("%s:%s" % (p[0], p[1]) for p in prods)))
        continue
    f, jid, trig, cond = prods[0]
    if "merge_group" not in trig:
        fail(ctx, "no merge_group producer (%s job %s does not trigger on merge_group)" % (f, jid))
        continue
    if not if_ok(cond, ctx):
        fail(ctx, "no merge_group producer (%s job %s has an if that excludes merge_group: %s)"
             % (f, jid, str(cond).strip()))
        continue
    producer_jobs.add((f, jid))

# The synthetic must post exactly the CLA ruleset's names: a name it posts that the ruleset does
# not require (or the reverse, reported above per context) is drift between the two.
for extra in sorted(synthetic_posted_names() - set(SYNTHETIC_CONTEXTS)):
    fail(extra, "posted by %s with conclusion=success but not required by the CLA ruleset canonical" % SYNTHETIC_WORKFLOW)

# Checkout bound (#14911): git ends a fetch that stays under LIMIT bytes/s for TIME seconds, and
# actions/checkout then tries again. Without the two variables a stalled fetch runs to the job limit
# and the queue drops a green PR. Values and exemptions: ADR-270, addendum 2026-12-29.
CHECKOUT_BOUND = {"GIT_HTTP_LOW_SPEED_LIMIT": "1000", "GIT_HTTP_LOW_SPEED_TIME": "60"}
CHECKOUT_BOUND_EXEMPT = {
    "apply-rundevoo-infra.yml": "an edit starts a plan that reads prd_terraform (#14929)",
    "apply-sentry-infra.yml": "an edit starts a plan that reads prd_terraform (#14929)",
    "tenant-integration.yml": "an edit starts the tenant suite with a Doppler read (#14929)",
    SYNTHETIC_WORKFLOW: "pinned by sha256, and wiring check W14 refuses a workflow env (#14929)",
}


def env_of(node):
    env = node.get("env")
    return env if isinstance(env, dict) else {}


def is_checkout(step):
    return str(step.get("uses", "")).startswith("actions/checkout@")


bound_examined = set()
for f, d in sorted(workflows.items()):
    # job id -> the job itself and its steps: the nodes whose `env:` can override the workflow's
    nodes = {
        jid: [j] + [s for s in (j.get("steps") or []) if isinstance(s, dict)]
        for jid, j in (d.get("jobs") or {}).items() if isinstance(j, dict)
    }
    if "merge_group" not in triggers(d) or not any(is_checkout(n) for ns in nodes.values() for n in ns):
        continue
    bound_examined.add(f)
    unset = ["%s=%s" % kv for kv in CHECKOUT_BOUND.items() if env_of(d).get(kv[0]) != kv[1]]
    if f in CHECKOUT_BOUND_EXEMPT:
        if not unset:
            fail(f, "stale checkout-bound exemption: it now sets both variables, so remove it from CHECKOUT_BOUND_EXEMPT")
        continue
    if unset:
        fail(f, "checkout without the stall bound: workflow-level env must set the string(s) %s" % ", ".join(unset))
    over = ["%s in job %s" % (k, jid) for jid, ns in nodes.items() for k in CHECKOUT_BOUND if any(k in env_of(n) for n in ns)]
    if over:
        fail(f, "a job or step env overrides the workflow-level checkout bound, remove it: %s" % ", ".join(over))
if "ci.yml" in workflows and "ci.yml" not in bound_examined:
    fail("ci.yml", "its checkouts were not examined for the stall bound: restore its merge_group trigger, or fix is_checkout in this script")

if failures:
    print("merge-group-coverage=FAIL contexts=%d failures=%d" % (len(contexts), len(failures)))
    sys.exit(1)

print("merge-group-coverage=OK contexts=%d producers=%d" % (len(contexts), len(producer_jobs)))
PY
