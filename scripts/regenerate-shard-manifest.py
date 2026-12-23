#!/usr/bin/env python3
"""Regenerate scripts/suite-shard-legs{,-heavy}.tsv from CI suite-timings artifacts (#8006, #9232; ADR-240).

WHY THIS EXISTS
---------------
The `test-scripts` matrix legs are balanced by label, not by position: the committed
manifest maps each light-group suite label to the leg a sticky-LPT pass over
CI-measured durations produced. The runner only looks the label up; this script is
the ONLY place assignment is computed — `_shard_selects` sees one registration at a
time and can never balance a set it is still discovering. `--group heavy` applies the
same mechanics to the `test-scripts-heavy` matrix and writes a SECOND file —
per-group manifests, not a shared one, so a heavy regen never rewrites the light
table's insertion-stable surface (ADR-240 amendment).

STICKY-LPT, not plain LPT: longest-processing-time first, but a label keeps its
incumbent leg whenever that leg's running load is within epsilon of the least-loaded
leg. Regeneration therefore changes only what rebalancing requires, and the
committed file diffs small — the property ADR-235's conflict learnings demand of a
generated artifact that lands on every sibling PR.

AGGREGATION + FLOOR (#9232)
---------------------------
Weights aggregate across up to N most recent artifact-bearing green runs of
the --event-resolved population (scanning up to max(4*N, 20) candidates to
skip docs-only runs; merge_group for the ci.yml matrices, main-branch runs
for infra) by MEDIAN per label — a
sustained drift moves a weight; a one-run spike does not. A registered label
absent from every timing input is still tabled, at the floor weight
(median of the group's measured labels, else DEFAULT_SUITE_MS), marked
`src=floor` in the durations table so a later aggregation never re-reads the
estimate as a measurement. Zero usable timings degrades to an all-floor,
count-balanced manifest with a WARN — strictly better than a die.

The same `--write` also emits `suite-durations*.tsv` beside each group's
manifest (`label<TAB>ms<TAB>src`, label-sorted): the single duration source
the #8231 local parallel scheduler re-packs at an arbitrary worker count via
`--durations <table> --legs W --manifest <path> --write` — no gh calls.

INCREMENTAL REGEN (#9402, ADR-240 amd.)
--------------------------------------
`--incremental` is the add/remove path — the regen an operator runs because a
suite was registered or deleted, not because legs drifted. It fetches NO
timings (a never-run suite has no measurement): still-registered incumbent
rows pin VERBATIM, unregistered rows drop, and only newly-registered labels
place — on the least-loaded leg under incumbent leg loads priced from the
committed durations table (a src=floor row still prices its leg; the floor
for unpriced labels is the median of measured rows, else DEFAULT_SUITE_MS).
The diff stays confined to the added/removed rows — the ADR-235 property the
10-suite rebalance the issue cites violated. On --write the paired durations
table takes ONLY the parity delta the committed keys==keys lint requires:
rows for labels that left the manifest drop, and each newly-tabled label
merges in label-sorted as `label<TAB>floor_ms<TAB>floor`; every retained row
passes through byte-identical — incremental mode stamps no estimates and
recomputes no measurements. Both tables keep their `# generated-at=` line byte
for byte: an incremental run measures nothing, so the last measured stamp is
the honest one, and a stamp every suite-adding PR rewrites is a merge conflict
in both tables. A pinned incumbent leg outside 1..n refuses —
committing it would exit-2 the runner at parse. An empty incumbent falls back
to full floor assignment with a WARN (the first-ever manifest). The full
`--runs N --write` pass remains the balance-correction path and the only
consumer of fresh measurements.

INPUT
-----
`suite-timings-scripts-N` artifacts from one CI run for --group light
(`suite-timings.tsv` rows: `label<TAB>ms[<TAB>verdict|tmp_delta]`),
`suite-timings-scripts-heavy-N` for --group heavy, or `suite-timings-infra-N`
for --group infra (the deploy-script-tests legs). Boundary rows, skipped rows,
and FAIL/KILLED/TRIPWIRE verdicts are excluded — a suite that did not finish
carries a partial timing that would skew the balance. Each group's artifact
pattern is exclusive: light legs never read heavy artifacts and vice versa,
because the registered-label sets are disjoint (want_scripts vs
want_scripts_heavy) and a wrong-group row would fail the ⊆ lint while
consuming leg weight for nothing. Source precedence: `--durations` >
`--timings-dir` (repeatable — one run per dir) > gh (`--run`/`--runs`).

RUN MODE (#14252, ADR-240 amd.)
-------------------------------
test-all.sh stamps its effective worker width as `jobs=<N>` on each file's
`__run_boundary_start__` row (unstamped = legacy serial). Every window-loading
mode prints `RUN_MODE <group> jobs=<widths> source=<workflow|timings-dir>
files=<n>` (stderr; stdout under --drift-report), and `--write` /
`--durations-out` refuse a window holding any file not effectively jobs=1 —
shard prices stay serial. `--workflow main-health-monitor.yml` fetches the
serial source (qualifying_runs: green scripts legs + complete artifacts; the
whole-run conclusion is ignored).

USAGE
-----
    python3 scripts/regenerate-shard-manifest.py --runs 5 --write   # median over up to 5 artifact-bearing green runs
    python3 scripts/regenerate-shard-manifest.py --run 35840517639 --write   # single-run override
    python3 scripts/regenerate-shard-manifest.py --timings-dir /tmp/timings --write
    python3 scripts/regenerate-shard-manifest.py --group heavy --runs 5 --write
    python3 scripts/regenerate-shard-manifest.py --workflow main-health-monitor.yml --runs 5 --write   # serial source
    python3 scripts/regenerate-shard-manifest.py --group infra --run 36060795570 --write
    python3 scripts/regenerate-shard-manifest.py --incremental --write   # suite added/removed
    python3 scripts/regenerate-shard-manifest.py --durations scripts/suite-durations.tsv \\
        --legs 4 --manifest /tmp/local-legs.tsv --write            # #8231 local packing

Without --write: prints the predicted per-leg totals and the diff vs the incumbent
manifest. With --write: rewrites the group's manifest AND durations table
deterministically (header + label-sorted rows). `--legs K` may emit at any K to
an explicit `--manifest` path or in dry-run; writing K != the workflow's
declared leg count to the committed manifest is refused — a committed
n-mismatch silently degrades every leg to positional.
"""

import argparse
import glob
import hashlib
import io
import json
import os
import re
import shlex
import string
import subprocess
import sys
import tempfile
import zipfile
from datetime import datetime, timezone

REPO = "jikig-ai/soleur"
CI_YML = os.path.join(os.path.dirname(__file__), "..", ".github", "workflows", "ci.yml")
INFRA_YML = os.path.join(os.path.dirname(__file__), "..", ".github", "workflows", "infra-validation.yml")
MONITOR_YML = os.path.join(os.path.dirname(__file__), "..", ".github", "workflows", "main-health-monitor.yml")
MANIFEST = os.path.join(os.path.dirname(__file__), "suite-shard-legs.tsv")
MANIFEST_HEAVY = os.path.join(os.path.dirname(__file__), "suite-shard-legs-heavy.tsv")
MANIFEST_INFRA = os.path.join(os.path.dirname(__file__), "..", "apps", "web-platform", "infra", "suite-shard-legs.tsv")
DURATIONS = os.path.join(os.path.dirname(__file__), "suite-durations.tsv")
DURATIONS_HEAVY = os.path.join(os.path.dirname(__file__), "suite-durations-heavy.tsv")
DURATIONS_INFRA = os.path.join(os.path.dirname(__file__), "..", "apps", "web-platform", "infra", "suite-durations.tsv")
GENERATOR_VERSION = "3"
EPSILON_FRACTION = 0.05  # of mean leg load
# Weight for a registered suite no run measured: median-of-measured normally;
# this constant when nothing measured at all (the all-floor degrade).
DEFAULT_SUITE_MS = 60000
ARTIFACTS_PER_PAGE = 100
DEFAULT_RUNS = 5
OVERFETCH_MULTIPLIER = 4
OVERFETCH_MIN_CANDIDATES = 20
JOBS_PER_PAGE = 100
# Rows a pinned window's run list asks for (qualifying_runs(after=)). merge_group
# has about 20 green runs a day, so 500 reaches well past artifact retention.
PINNED_LIST_LIMIT = 500

# Run-mode provenance (#14252, ADR-240 amd.). scripts/test-all.sh stamps the
# EFFECTIVE worker width as `jobs=<N>` on the `__run_boundary_start__` row.
# Shard prices stay serial: a W>1 window inflates the total past the drift
# gate's DRIFT_TOTAL_PCT (+18.2% measured at W=2 in #14131), so every
# price-WRITING path refuses a window holding any file that is not effectively
# jobs=1 (stamped 1, or unstamped legacy — no workflow set SOLEUR_TEST_JOBS
# before the stamp existed). A malformed stamp (empty, non-integer, 0) is not
# serial: fail closed. --drift-report reads such windows and only annotates
# RUN_MODE. Once ci.yml's legs run W>1, main-health-monitor.yml (serial, same
# 12 + 3 legs) is the price source, selected by qualifying_runs().
MONITOR_WORKFLOW = "main-health-monitor.yml"
WORKFLOW_ALLOWLIST = ("ci.yml", MONITOR_WORKFLOW)
NON_SERIAL_PREFIX = "refusing to price from a non-serial window:"
SHARDING_RUNBOOK = ("knowledge-base/engineering/operations/runbooks/"
                    "ci-test-scripts-sharding.md")

# Committed-weight drift gate (#11662, G1): a --write to the group's committed
# durations table refuses when measured weight drifts past these thresholds vs
# the merge-base blob, unless --allow-growth acknowledges (and records) it.
# Per-suite is conjunctive (factor AND absolute delta) so small-weight jitter
# cannot fire it; floor rows never count per-suite — a floor→measured
# transition counts only toward the total.
DRIFT_SUITE_FACTOR = 1.5
DRIFT_ABS_MS = 10000
DRIFT_TOTAL_PCT = 0.10
GROWTH_ACK_PREFIX = "# growth-acked="
GENERATED_AT_PREFIX = "# generated-at="

# PRICE_DRIFT_ROW bound (#12016): a committed src=measured price flags when its
# fresh cross-run median diverges >= 4x in either direction AND by >= 120 s,
# timed in >= 3 sampled runs. Sized so the two known-stale rows (43x/109x)
# flag while the audit's ordinary drift band (+12%..+190%, max 2.9x) stays
# silent; the sample floor suppresses one-run contention spikes.
PRICE_DRIFT_RATIO = 4.0
PRICE_DRIFT_ABS_MS = 120000
PRICE_DRIFT_MIN_TIMED = 3

# Artifact name patterns, one per group and mutually exclusive: the heavy job's
# artifacts carry a `-heavy-` infix the light pattern cannot match, and vice versa.
# ASCII `[0-9]` (a str pattern's `\d` matches any Unicode digit) and `\Z`
# (`$` also matches before a trailing newline) — the names fail closed.
LIGHT_ARTIFACT = re.compile(r"^suite-timings-scripts-[0-9]+\Z")
HEAVY_ARTIFACT = re.compile(r"^suite-timings-scripts-heavy-[0-9]+\Z")
INFRA_ARTIFACT = re.compile(r"^suite-timings-infra-[0-9]+\Z")
# Union of every group's artifact-name family — used only to recognise "this
# dir IS a CI-artifact layout" (vs a local dir of arbitrary names like leg1/),
# so a foreign group's artifact can never launder into a group's sample via
# the arbitrary-name fallback in fetch_timings_from_dir.
# scripts/watch-shard-balance-11564.sh mirrors the scripts|scripts-heavy half
# of this predicate (ARTIFACT_NAME_RE) for its artifact-bearing check — keep
# the two copies in lockstep: the [0-9]+ end anchor is load-bearing, a non-digit
# suffix is not artifact-shaped.
ANY_ARTIFACT = re.compile(
    r"^suite-timings-(scripts|scripts-heavy|infra)-[0-9]+\Z")


def die(msg):
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(2)


def gh(args, **kw):
    """Run gh; return stdout text. Dies with the command on failure."""
    p = subprocess.run(["gh"] + args, capture_output=True, text=True, **kw)
    if p.returncode != 0:
        die(f"gh {' '.join(args)} failed: {p.stderr.strip()}")
    return p.stdout


def green_main_runs(workflow="ci.yml", n=5, event="main"):
    """The N most recent successful runs of WORKFLOW in EVENT's population,
    newest first. EVENT populations:
      merge_group — merge-queue runs (`--event merge_group` only; NO --branch —
                    queue runs carry headBranch gh-readonly-queue/..., so a
                    --branch main filter would empty the sample while still
                    succeeding). The full required battery runs here —
                    the ci.yml groups must price off this population.
      push        — push events on main (--branch main --event push). Push
                    runs are selection-reduced (no suite-timings artifacts),
                    so this population is for diagnosis, never repricing.
      main        — every main-branch run (push+schedule+dispatch) — the
                    legacy infra-validation source.
    Uses `gh run list` rather than the REST runs-list endpoint — the latter
    answers 404 for some credential shapes while run-list and the per-run
    artifacts endpoint both work."""
    runs = run_list_ids(workflow, event, "success", n)
    if not runs:
        die(f"no successful {workflow} runs in the {event} population; "
            f"pass --run or --timings-dir/--durations explicitly")
    return runs


def run_list_ids(workflow, event, status, limit):
    """Newest-first run ids of `gh run list --workflow WORKFLOW` in EVENT's
    population (see green_main_runs; `workflow_dispatch` = main-branch
    dispatches, the main-health-monitor.yml population) with run STATUS
    (`success` | `completed`), at most LIMIT. [] when the population is empty;
    dies on a gh failure."""
    argv = ["gh", "run", "list", "--workflow", workflow]
    if event == "merge_group":
        argv += ["--event", "merge_group"]
    elif event == "push":
        argv += ["--branch", "main", "--event", "push"]
    elif event == "workflow_dispatch":
        argv += ["--branch", "main", "--event", "workflow_dispatch"]
    else:
        argv += ["--branch", "main"]
    argv += ["--status", status, "-L", str(limit), "--json", "databaseId",
             "--jq", ".[].databaseId"]
    p = subprocess.run(argv, capture_output=True, text=True)
    if p.returncode != 0:
        die(f"gh run list --workflow {workflow} failed: {p.stderr.strip()}")
    return [int(x) for x in p.stdout.split() if x and x != "null"]


class PinnedWindowError(Exception):
    """A pinned window (qualifying_runs(after=)) can no longer be established:
    waiting does not bring it back, and it must never refill with later runs."""


def pinned_candidates(workflow, event, after):
    """Run ids of WORKFLOW's EVENT population with id > AFTER, OLDEST first,
    each once, cut at the first run that has not completed: that run may still
    qualify, and would then belong in the window before any later one. For
    ci.yml a run whose conclusion is not `success` is dropped (the default
    path's `--status success`); the monitor's conclusion is ignored. Raises
    PinnedWindowError when the list was cut off before reaching AFTER."""
    argv = ["run", "list", "--workflow", workflow]
    if event == "workflow_dispatch":
        argv += ["--branch", "main"]
    argv += ["--event", event, "-L", str(PINNED_LIST_LIMIT),
             "--json", "databaseId,status,conclusion",
             "--jq", ".[] | [.databaseId, .status, .conclusion] | @tsv"]
    # Split on tabs: an uncompleted run's conclusion is an empty last field.
    rows = [ln.split("\t") for ln in gh(argv).splitlines() if ln]
    runs = {int(rid): (status, conclusion) for rid, status, conclusion in rows}
    if len(rows) >= PINNED_LIST_LIMIT and min(runs) > after:
        raise PinnedWindowError(
            f"the {workflow} run list stops at {PINNED_LIST_LIMIT} rows before "
            f"reaching run {after}, so the oldest runs past it are not visible")
    out = []
    for rid in sorted(r for r in runs if r > after):
        status, conclusion = runs[rid]
        if status != "completed":
            break
        if workflow == MONITOR_WORKFLOW or conclusion == "success":
            out.append(rid)
    return out


def list_run_jobs(run_id):
    """Every job of RUN_ID's latest attempt as [{name, status, conclusion}],
    across ALL pages (the monitor has ~25+ jobs; a page-1-only read would let a
    red leg on page 2 qualify the run). Same termination rule as
    list_run_artifacts: a short page OR total_count reached."""
    jobs = []
    total = None
    page = 1
    while True:
        chunk = json.loads(gh([
            "api",
            f"repos/{REPO}/actions/runs/{run_id}/jobs"
            f"?per_page={JOBS_PER_PAGE}&page={page}",
        ]))
        if not isinstance(chunk, dict):
            die(f"unexpected jobs response for run {run_id} page {page} "
                f"(not an object)")
        batch = chunk.get("jobs") or []
        for j in batch:
            jobs.append({"name": j.get("name", ""),
                         "status": j.get("status"),
                         "conclusion": j.get("conclusion")})
        total = chunk.get("total_count", total)
        if len(batch) < JOBS_PER_PAGE or (total is not None and len(jobs) >= total):
            return jobs
        page += 1


# The price-group -> (matrix job, artifact pattern) binding qualification
# checks; infra is not here: the monitor has no deploy-script-tests matrix.
QUALIFY_GROUPS = {"light": "test-scripts", "heavy": "test-scripts-heavy"}


def run_disqualifier(run_id, job, artifact_re, legs, pinned=False):
    """Why RUN_ID cannot supply a complete GROUP sample, or None when it can:
    every `JOB (k/LEGS)` matrix job of the run (EXACT name — `test-scripts`
    must not match `test-scripts-heavy (1/3)`) present and concluded success,
    and LEGS distinct ARTIFACT_RE artifacts listed and unexpired. List-only:
    nothing is downloaded.

    PINNED raises PinnedWindowError, instead of returning a reason to skip, for
    a run that belonged to the window but can no longer be read: its JOB matrix
    had another leg count, or its legs are green and artifacts are missing (a
    green leg always uploads, and GitHub drops an expired artifact from the
    listing, so missing means expired or deleted)."""
    want = {f"{job} ({k}/{legs})" for k in range(1, legs + 1)}
    all_jobs = list_run_jobs(run_id)
    if pinned:
        sizes = {int(m.group(1)) for j in all_jobs
                 if (m := re.fullmatch(rf"{re.escape(job)} \([0-9]+/([0-9]+)\)",
                                       j["name"]))}
        if sizes - {legs}:
            raise PinnedWindowError(
                f"run {run_id} ran {job} with {max(sizes - {legs})} legs, but "
                f"ci.yml now declares {legs}")
    legs_jobs = [j for j in all_jobs if j["name"] in want]
    seen = {j["name"] for j in legs_jobs}
    if seen != want:
        return (f"{len(seen)}/{legs} {job} matrix jobs listed "
                f"(missing: {', '.join(sorted(want - seen))})")
    bad = sorted(f"{j['name']}={j['conclusion']}" for j in legs_jobs
                 if j["conclusion"] != "success")
    if bad:
        return f"{job} leg(s) not green: {', '.join(bad)}"
    arts = [a for a in list_run_artifacts(run_id) if artifact_re.match(a["name"])]
    live = {a["name"] for a in arts if not a["expired"]}
    expired = sum(1 for a in arts if a["expired"])
    if len(live) != legs:
        why = (f"{len(live)}/{legs} live {artifact_re.pattern} artifacts "
               f"({expired} expired)")
        if pinned:
            raise PinnedWindowError(f"run {run_id} has every {job} leg green "
                                    f"but only {why}")
        return why
    return None


def qualifying_runs(workflow, group, n, after=None):
    """The newest-first run ids (at most N) of WORKFLOW whose GROUP legs form a
    complete, priceable sample — THE run-qualification rule, one copy: regen's
    `--workflow main-health-monitor.yml --runs` fetch path calls it and the
    PR-B precondition probe imports it (importlib) for both of its windows.

    WORKFLOW ∈ WORKFLOW_ALLOWLIST; GROUP ∈ {"light", "heavy"}. Population:
      main-health-monitor.yml — `--branch main --event workflow_dispatch
          --status completed`: the whole-run conclusion is IGNORED (test-infra
          has kept every monitor run red since 2026-12-10; coupling the price
          source to an unrelated job would block it indefinitely).
      ci.yml — `--event merge_group --status success` (the green queue runs).
    A candidate qualifies when run_disqualifier() returns None (every
    `<job> (k/N)` matrix job concluded success, exact names, jobs API
    paginated; N/N group artifacts listed and unexpired, no download). N is
    ci.yml's matrix count; the monitor's matrix must declare the same.
    Scans up to max(4*N, 20) candidates; each skip prints a WARN naming the
    run and reason on stderr. Returns [] when nothing qualifies (the caller
    decides what a short window means). A gh failure dies via die():
    `ERROR: ...` on stderr and SystemExit(2) — an importer must catch
    SystemExit to tell an API failure from a short window. A malformed
    response that gh served with exit 0 (a non-JSON body, a missing field)
    raises ValueError/KeyError instead — catch those too.

    AFTER (a run id) pins the window: the OLDEST N qualifying runs with id >
    AFTER, still returned newest first, so repeated calls see the same runs
    (the PR-B precondition probe, #14545). An uncompleted run ends the scan, so
    the window reads short; a window that can no longer be established raises
    PinnedWindowError."""
    if workflow not in WORKFLOW_ALLOWLIST:
        die(f"qualifying_runs: workflow {workflow!r} is not an allowed price "
            f"source (allowed: {', '.join(WORKFLOW_ALLOWLIST)})")
    if group not in QUALIFY_GROUPS:
        die(f"qualifying_runs: group {group!r} has no qualification rule "
            f"(allowed: {', '.join(QUALIFY_GROUPS)})")
    if n < 1:
        return []
    job = QUALIFY_GROUPS[group]
    artifact_re = LIGHT_ARTIFACT if group == "light" else HEAVY_ARTIFACT
    legs = read_ci_leg_count(job, CI_YML)
    if workflow == MONITOR_WORKFLOW:
        assert_monitor_legs(job, legs)
        event, status = "workflow_dispatch", "completed"
    else:
        event, status = "merge_group", "success"
    scan = max(n * OVERFETCH_MULTIPLIER, OVERFETCH_MIN_CANDIDATES)
    out = []
    cands = (run_list_ids(workflow, event, status, scan) if after is None
             else pinned_candidates(workflow, event, after))
    for rid in cands:
        why = run_disqualifier(rid, job, artifact_re, legs, pinned=after is not None)
        if why:
            print(f"WARN: run {rid} does not qualify as a {workflow} {group} "
                  f"price sample — {why}", file=sys.stderr)
            continue
        out.append(rid)
        if len(out) >= n:
            break
    return out if after is None else out[::-1]


def assert_monitor_legs(job, ci_legs):
    """Die unless main-health-monitor.yml's JOB matrix declares ci.yml's leg
    count: monitor artifacts price ci.yml's manifest, so a resized matrix on
    one side would table labels onto legs the other never runs."""
    mon_legs = read_ci_leg_count(job, MONITOR_YML)
    if mon_legs != ci_legs:
        die(f"{MONITOR_WORKFLOW} {job} matrix declares {mon_legs} legs but "
            f"ci.yml declares {ci_legs} — the serial price source must mirror "
            f"ci.yml's matrix; resize both together")


def median(xs):
    """Median of a sorted-or-unsorted int list: the middle value, or the mean
    of the two middles for an even sample count (deterministic)."""
    xs = sorted(xs)
    m = len(xs)
    return xs[m // 2] if m % 2 else (xs[m // 2 - 1] + xs[m // 2]) // 2


def list_run_artifacts(run_id):
    """Every artifact of RUN_ID as [{id, name, expired}], across ALL pages.

    `per_page=100` alone truncates at the first page — a >100-artifact run
    silently drops entries, and a truncated page reads identically to a leg
    that died before its feed write. Terminates on a short page OR
    `total_count` reached, so an API regression that drops total_count still
    exits. (No `gh --paginate`+`--jq`: gh applies --jq per page, yielding
    multi-document output json.loads cannot parse; a pure page loop keeps
    this operator-run tool's only dependency on `gh` itself.)"""
    arts = []
    seen = set()
    total = None
    page = 1
    while True:
        chunk = json.loads(gh([
            "api",
            f"repos/{REPO}/actions/runs/{run_id}/artifacts"
            f"?per_page={ARTIFACTS_PER_PAGE}&page={page}",
        ]))
        if not isinstance(chunk, dict):
            die(f"unexpected artifacts response for page {page} (not an object)")
        batch = chunk.get("artifacts") or []
        for a in batch:
            if a["id"] not in seen:  # dedupe: offset paging can resurface a row
                seen.add(a["id"])    # at a boundary mid-enumeration
                arts.append({
                    "id": a["id"],
                    "name": a["name"],
                    "expired": bool(a.get("expired", False)),
                })
        total = chunk.get("total_count", total)
        if len(batch) < ARTIFACTS_PER_PAGE or (total is not None and len(arts) >= total):
            return arts
        page += 1


def fetch_timings_from_run(run_id, artifact_re, expected_legs=None, allow_empty=False,
                           stamps=None):
    """Return {label: ms} merged across the group's timing artifacts of RUN_ID.
    Under --runs candidate scanning (allow_empty) a run that uploaded no live
    artifacts or zero usable timings warns and contributes nothing instead of
    dying — one shape-dead or expired run must not void the rest. STAMPS, when
    given, collects one (where, jobs-stamp) per artifact file of a run that
    contributed (see merge_tsv) — the window's run-mode evidence."""
    arts = list_run_artifacts(run_id)
    names = [a for a in arts if artifact_re.match(a["name"])]
    if not names:
        if allow_empty:
            print(f"WARN: run {run_id} has no {artifact_re.pattern} artifacts — "
                  f"it contributes nothing to the aggregation", file=sys.stderr)
            return {}
        die(f"run {run_id} has no {artifact_re.pattern} artifacts")
    expired = [a for a in names if a.get("expired")]
    if expired:
        if allow_empty:
            names = [a for a in names if not a.get("expired")]
            if not names:
                print(f"WARN: run {run_id} matching {artifact_re.pattern} "
                      f"artifact(s) are expired — it contributes nothing to "
                      f"the aggregation", file=sys.stderr)
                return {}
            print(f"WARN: run {run_id} has {len(expired)} expired "
                  f"{artifact_re.pattern} artifact(s) — skipping expired entries",
                  file=sys.stderr)
        else:
            die(f"run {run_id} has {len(expired)} expired "
                f"{artifact_re.pattern} artifact(s)")
    if expected_legs is not None and len(names) != expected_legs:
        print(f"WARN: run {run_id} produced {len(names)} {artifact_re.pattern} "
              f"artifact(s), expected {expected_legs} — a leg died before its "
              f"feed write; suites it would have timed carry the floor weight "
              f"in the regenerated manifest.", file=sys.stderr)
    merged = {}
    run_stamps = []
    with tempfile.TemporaryDirectory() as td:
        for a in names:
            # Binary payload — capture_output bytes, not the text-mode gh() helper.
            # int() pins the id into the URL and zip filename — a non-numeric
            # API id could otherwise escape `td` via os.path.join.
            aid = int(a["id"])
            p = subprocess.run(
                ["gh", "api", f"repos/{REPO}/actions/artifacts/{aid}/zip"],
                capture_output=True)
            if p.returncode != 0:
                die(f"artifact {aid} download failed")
            zpath = os.path.join(td, f"{aid}.zip")
            with open(zpath, "wb") as f:
                f.write(p.stdout)
            with zipfile.ZipFile(zpath) as z:
                try:
                    tf = z.open("suite-timings.tsv")
                except KeyError:
                    die(f"artifact {a['name']} (id {a['id']}) contains no "
                        f"suite-timings.tsv — a leg uploaded a different shape")
                with tf:
                    run_stamps.append((
                        f"run {run_id} ({a['name']})",
                        merge_tsv(io.TextIOWrapper(tf, encoding="utf-8"),
                                  merged, source=a["name"])))
    if not merged:
        if allow_empty:
            print(f"WARN: run {run_id} artifacts ({len(names)}) yielded zero "
                  f"usable timings — it contributes nothing to the aggregation",
                  file=sys.stderr)
            return {}
        die(f"run {run_id} artifacts ({len(names)}) yielded zero usable timings")
    if stamps is not None:
        stamps.extend(run_stamps)
    return merged


def fetch_timings_from_dir(d, artifact_re=None, stamps=None):
    """Return {label: ms} merged across suite-timings.tsv files under D. When
    ARTIFACT_RE is given, a nested dir must match it — a mixed download dir
    (light + heavy legs side by side) merges only the requested group's files.
    STAMPS, when given, collects one (where, jobs-stamp) per merged file."""
    merged = {}
    nested_all = glob.glob(os.path.join(d, "*", "suite-timings.tsv"))
    matching = ([p for p in nested_all
                 if artifact_re.match(os.path.basename(os.path.dirname(p)))]
                if artifact_re is not None else [])
    # A dir that IS a CI-artifact layout (suite-timings-<family>-N-named dirs)
    # but carries only OTHER groups' artifacts yields THIS group a zero-row
    # sample — the arbitrary-name fallback exists for local dirs (leg1/, leg2/
    # with no artifact naming), and letting it engage on a foreign-only
    # artifact layout would merge the wrong group's rows into this sample.
    artifact_layout = (artifact_re is not None and any(
        ANY_ARTIFACT.match(os.path.basename(os.path.dirname(p)))
        for p in nested_all))
    nested = matching if artifact_layout else (matching or nested_all)
    # Flat files must be *timings*.tsv, not *.tsv — a stray notes.tsv in the
    # dir would merge garbage labels or die on a bad ms field. They merge only
    # outside an artifact layout: inside one, artifacts are the only source —
    # and a loose flat file beside them is skipped LOUDLY, never silently:
    # a dropped input is indistinguishable from a measurement that never ran.
    flat = glob.glob(os.path.join(d, "*timings*.tsv"))
    if artifact_layout:
        if flat:
            print(f"WARN: {d}: skipping {len(flat)} loose *timings*.tsv "
                  f"file(s) at the top level of a CI-artifact-layout dir — "
                  f"artifact dirs are the only source inside a layout "
                  f"({', '.join(sorted(os.path.basename(p) for p in flat))})",
                  file=sys.stderr)
        flat = []
    paths = sorted(nested + flat)
    if not paths:
        if artifact_layout:
            return merged  # foreign-group-only run dir: a legit zero-row sample
        die(f"no suite-timings.tsv files found under {d}")
    for p in paths:
        with open(p, encoding="utf-8") as f:
            st = merge_tsv(f, merged, source=p)
        if stamps is not None:
            stamps.append((f"dir {d} ({os.path.relpath(p, d)})", st))
    return merged


def merge_tsv(fh, merged, source):
    """Fold one suite-timings.tsv into {label: max_ms}. Warns on cross-leg dups.

    Returns the file's run-mode stamp: the raw `jobs=` value of its
    `__run_boundary_start__` row ("1" when no start row carries one — legacy
    serial). The END row never counts. A file with several start rows reports
    a not-serial value when any of them is not serial (is_serial_stamp)."""
    stamp = None
    for lineno, raw in enumerate(fh, 1):
        line = raw.rstrip("\n")
        if not line:
            continue
        fields = line.split("\t")
        label, ms_s = fields[0], fields[1] if len(fields) > 1 else ""
        verdict = fields[2] if len(fields) > 2 else ""
        if label.startswith("__run_boundary"):
            if label == "__run_boundary_start__":
                for f in fields[1:]:
                    if f.startswith("jobs="):
                        v = f[len("jobs="):]
                        if stamp is None or (is_serial_stamp(stamp)
                                             and not is_serial_stamp(v)):
                            stamp = v
            continue
        if verdict.startswith("skip=") or verdict in ("FAIL", "KILLED", "TRIPWIRE"):
            continue
        if not re.fullmatch(r"[0-9]+", ms_s or ""):
            die(f"{source}:{lineno}: bad ms field in {line!r}")
        ms = int(ms_s)
        if label in merged:
            print(f"WARN: {label!r} timed on multiple legs "
                  f"({merged[label]}ms vs {ms}ms in {source}) — keeping max",
                  file=sys.stderr)
        merged[label] = max(merged.get(label, 0), ms)
    return "1" if stamp is None else stamp


def is_serial_stamp(v):
    """True only for a well-formed jobs=1 stamp value: a positive integer equal
    to 1. Empty, non-integer, 0 and non-ASCII digits (`jobs=١`) are malformed
    — never serial (fail closed)."""
    return _is_ascii_int(v) and int(v) == 1


def _is_ascii_int(v):
    """ASCII digits only: a str pattern's `\\d` matches any Unicode decimal digit
    and int() accepts them, so `jobs=١` would otherwise read as jobs=1."""
    return bool(re.fullmatch(r"[0-9]+", v))


def _stamp_display(v):
    return v if v != "" else "(empty)"


def run_mode_line(group, stamps, source):
    """`RUN_MODE <group> jobs=<sorted distinct widths> source=<src> files=<n>`
    over a window's (where, stamp) pairs; integers sort numerically, malformed
    values after them. `jobs=none` for a zero-file window."""
    vals = sorted({v for _w, v in stamps},
                  key=lambda v: (0, int(v), v) if _is_ascii_int(v)
                  else (1, 0, v))
    widths = ",".join(_stamp_display(v) for v in vals) or "none"
    return f"RUN_MODE {group} jobs={widths} source={source} files={len(stamps)}"


def _drop_flag(argv, flag, only=None):
    """ARGV without FLAG's `flag value` / `flag=value` occurrences (only those
    whose value is in ONLY, when given)."""
    out, i = [], 0
    while i < len(argv):
        a = argv[i]
        if a == flag and i + 1 < len(argv):
            if only is None or argv[i + 1] in only:
                i += 2
                continue
        elif a.startswith(flag + "="):
            if only is None or a[len(flag) + 1:] in only:
                i += 1
                continue
        out.append(a)
        i += 1
    return out


def _to_monitor(argv):
    """ARGV re-pointed at the serial price source: any --run, --workflow and
    --event dropped (--run wins over --workflow; the monitor refuses an
    explicit --event), `--workflow main-health-monitor.yml` appended."""
    for flag in ("--run", "--workflow", "--event"):
        argv = _drop_flag(argv, flag)
    return argv + ["--workflow", MONITOR_WORKFLOW]


def refuse_non_serial(stamps, input_mode, argv=None, timings_dirs=()):
    """THE price-writing refusal (one predicate): die before any output opens
    when any file of the window is not effectively jobs=1. INPUT_MODE selects
    the remedy, and ARGV (default sys.argv[1:]) the full re-runnable command
    the message prints — a remedy that names a flag the agent already passed
    would loop:
      timings-dir   — drop the non-serial dirs of TIMINGS_DIRS (all of them
                      non-serial: fetch the monitor instead);
      fetch-run     — an explicit --run wins over --workflow, so drop --run;
      fetch-ci      — the ci.yml window: fetch --workflow main-health-monitor.yml;
      fetch-monitor — the serial source itself is not serial: no flag fixes
                      it; dispatch a fresh serial monitor run, then re-run."""
    bad = [(w, v) for w, v in stamps if not is_serial_stamp(v)]
    if not bad:
        return
    argv = list(sys.argv[1:] if argv is None else argv)
    trigger = None
    if input_mode == "timings-dir":
        bad_dirs = [d for d in timings_dirs
                    if any(w.startswith(f"dir {d} (") for w, _v in bad)]
        if len(bad_dirs) < len(timings_dirs):
            remedy = (f"drop the non-serial --timings-dir dir(s) "
                      f"{', '.join(bad_dirs)}; price from the serial ones only "
                      f"(artifacts whose __run_boundary_start__ row is stamped "
                      f"jobs=1, or unstamped legacy artifacts)")
            rerun = _drop_flag(argv, "--timings-dir", only=set(bad_dirs))
        else:
            remedy = (f"no --timings-dir dir is serial; fetch the serial price "
                      f"source instead ({MONITOR_WORKFLOW} — its legs never set "
                      f"SOLEUR_TEST_JOBS)")
            rerun = _to_monitor(_drop_flag(argv, "--timings-dir"))
    elif input_mode == "fetch-run":
        rids = sorted({w.split(" ", 2)[1] for w, _v in bad})
        remedy = (f"run(s) {', '.join(rids)} are not serial, and --run wins over "
                  f"--workflow, so adding --workflow alone re-fetches the same "
                  f"run. Drop --run: price from the newest qualifying "
                  f"{MONITOR_WORKFLOW} runs (below), or pass --run <a "
                  f"{MONITOR_WORKFLOW} run id> instead")
        rerun = _to_monitor(argv)
    elif input_mode == "fetch-monitor":
        remedy = (f"the serial price source itself served a non-serial window "
                  f"— no flag fixes this, and re-running now refuses again. "
                  f"Check that {MONITOR_WORKFLOW} sets no SOLEUR_TEST_JOBS on "
                  f"its test-scripts legs, then dispatch a fresh serial run "
                  f"(trigger, below). The window is the newest --runs N "
                  f"qualifying runs, so the run(s) above age out after N fresh "
                  f"serial runs; or pass --run <a fresh serial "
                  f"{MONITOR_WORKFLOW} run id>")
        trigger = ["gh", "workflow", "run", MONITOR_WORKFLOW, "--ref", "main",
                   "-f", "dry_run=true"]
        rerun = argv
    else:  # fetch-ci
        remedy = (f"the ci.yml window is not serial; fetch the serial price "
                  f"source instead: --workflow {MONITOR_WORKFLOW} (its legs "
                  f"never set SOLEUR_TEST_JOBS)")
        rerun = _to_monitor(argv)
    lines = [f"{w}: jobs={v}" + ("" if _is_ascii_int(v) and int(v) > 1
                                 else " (malformed stamp — not serial)")
             for w, v in bad]
    cmd = shlex.join(["python3", sys.argv[0] or "scripts/regenerate-shard-manifest.py"]
                     + rerun)
    die(f"{NON_SERIAL_PREFIX} {len(bad)} of {len(stamps)} timing file(s) are "
        f"not effectively jobs=1 — shard prices stay serial (ADR-240 amd.)\n  "
        + "\n  ".join(lines)
        + f"\nremedy: {remedy}"
        + (f"\ntrigger: {shlex.join(trigger)}" if trigger else "")
        + (f"\nrerun (once a fresh serial run completes): {cmd}" if trigger
           else f"\nrerun: {cmd}")
        + f"\nsee {SHARDING_RUNBOOK}")


def read_ci_leg_count(job, workflow=None, key="shard"):
    """N of JOB's matrix — `test-scripts`/`test-scripts-heavy` in ci.yml (key
    `shard:`), or `deploy-script-tests` in infra-validation.yml (key `leg:`) —
    scoped to the named job block so leg counts can never be confused."""
    with open(workflow or CI_YML, encoding="utf-8") as fh:
        txt = fh.read()
    # The continuation is bounded to lines indented >= 4 (or blank): a `shard:`/
    # `leg:` line absent from THIS job cannot silently match the NEXT job's — the
    # next `^  job:` key at indent 2 terminates the scan and the match fails.
    m = re.search(r"^  %s:\n(?: {4}.*\n| *\n)*? {8}%s: \[\"1/(\d+)\"" % (re.escape(job), key),
                  txt, re.M)
    if not m:
        die(f"could not find {job} matrix {key} declaration in {os.path.basename(workflow or CI_YML)}")
    return int(m.group(1))


def registered_labels(group):
    """The group's registered label set via the runner's own enumerate — the
    same set the ⊆ lint derives. Timing rows for labels that are not registered
    (fixture leaks like `slowfixture`, renamed-away suites, or the OTHER group's
    labels) must not be tabled: they would red the lint and consume leg weight
    for nothing."""
    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    # Scrub the shard carriers: an exported shard variable would silently shard
    # the enumerate, and the generated manifest would table one leg's subset.
    env = {k: v for k, v in os.environ.items()
           if k not in ("SCRIPTS_SHARD", "TEST_GROUP",
                        "SOLEUR_SHARD_MANIFEST", "SOLEUR_SHARD_MANIFEST_HEAVY",
                        "SOLEUR_INFRA_SHARD", "SOLEUR_INFRA_MANIFEST",
                        "SOLEUR_INFRA_DIR", "SOLEUR_INFRA_TIMINGS",
                        "INFRA_ORPHAN_LIST")}
    if group == "infra":
        p = subprocess.run(
            ["bash", "apps/web-platform/infra/run-registered-suites.sh", "--enumerate"],
            cwd=repo_root, capture_output=True, text=True, env=env)
    else:
        p = subprocess.run(
            ["bash", "scripts/test-all.sh", "--enumerate", group],
            cwd=repo_root, capture_output=True, text=True, env=env)
    if p.returncode != 0:
        die(f"enumerate failed (rc={p.returncode}): {p.stderr.strip()[:400]}")
    return {ln.split("\t", 1)[1] for ln in p.stdout.splitlines()
            if ln.startswith("SUITE_REGISTRATION\t")}


def read_incumbent(path, strict=False):
    """{label: leg} from an existing manifest; {} if absent. strict dies on an
    unparseable data row — under --incremental a corrupt row would otherwise be
    silently re-dealt as a "new" label, defeating the pin-verbatim contract."""
    out = {}
    if not os.path.exists(path):
        return out
    with open(path, encoding="utf-8") as fh:
        for lineno, raw in enumerate(fh, 1):
            if raw.startswith("#") or not raw.strip():
                continue
            parts = raw.rstrip("\n").split("\t")
            if len(parts) == 2 and parts[1].isdigit():
                out[parts[0]] = int(parts[1])
            elif strict:
                die(f"{path}:{lineno}: unparseable manifest row "
                    f"{raw.rstrip()!r} — refusing --incremental; fix the row or "
                    f"regenerate with a full --runs pass")
    return out


def aggregate_runs(per_run):
    """{label: median_ms} across a list of per-run {label: ms} merges.
    Median, not max or mean: a sustained drift must move the weight, a one-run
    contention spike must not entrench itself (ADR-240 amd., #8163's 2.4x
    contended-vs-isolated measurement)."""
    samples = {}
    for timings in per_run:
        for label, ms in timings.items():
            samples.setdefault(label, []).append(ms)
    return {label: median(xs) for label, xs in samples.items()}


def read_durations_rows(path):
    """{label: (ms, src)} per data row of a committed durations table; None when
    the file is absent. The single parser every durations reader funnels
    through — row-shape rules live here only."""
    if not os.path.exists(path):
        return None
    rows = {}
    with open(path, encoding="utf-8") as fh:
        for lineno, raw in enumerate(fh, 1):
            line = raw.rstrip("\n")
            if not line or line.startswith("#"):
                continue
            parts = line.split("\t")
            if len(parts) != 3 or not parts[1].isdigit() \
                    or parts[2] not in ("measured", "floor", "estimate"):
                die(f"{path}:{lineno}: malformed durations row {line!r} — "
                    f"expected 'label<TAB>ms<TAB>src' with src in "
                    "(measured|floor|estimate)")
            rows[parts[0]] = (int(parts[1]), parts[2])
    return rows


def read_durations(path):
    """Read a committed durations table (`label<TAB>ms<TAB>src`).

    Returns (weights, floor_labels, est_labels): src=measured and src=estimate
    rows both supply weight — an estimate is a declared seeded price, never a
    measurement, so it prices its leg but must stay out of the floor median
    and every measured-only accounting; src=floor rows supply NO weight — they
    re-derive at floor_ms on this invocation, so an estimate can never launder
    into a measurement across regenerations."""
    rows = read_durations_rows(path)
    if rows is None:
        die(f"--durations file not found: {path}")
    weights = {l: ms for l, (ms, src) in rows.items()
               if src in ("measured", "estimate")}
    floors = {l for l, (ms, src) in rows.items() if src == "floor"}
    ests = {l for l, (ms, src) in rows.items() if src == "estimate"}
    return weights, floors, ests


def repo_root():
    return os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def merge_base_blob(relpath):
    """Committed file RELPATH at `git merge-base HEAD origin/main`, or None
    when the merge-base commit has no such blob (first-ever table — the
    bootstrap carve-out). Dies on an unresolvable base: fail closed, never
    diff against a moving remote tip."""
    root = repo_root()
    p = subprocess.run(["git", "-C", root, "merge-base", "HEAD", "origin/main"],
                       capture_output=True, text=True)
    mb = p.stdout.strip()
    if p.returncode != 0 or not mb:
        die("drift gate: cannot resolve merge-base vs origin/main "
            f"({p.stderr.strip() or 'empty result'}) — re-run inside the repo "
            "checkout or pass --baseline-durations <path>")
    q = subprocess.run(["git", "-C", root, "show", f"{mb}:{relpath}"],
                       capture_output=True, text=True)
    if q.returncode != 0:
        if "does not exist" in q.stderr:
            return None
        die("drift gate: cannot read baseline blob "
            f"{mb}:{relpath} ({q.stderr.strip()}) — could not measure, "
            "refusing rather than bootstrapping past the gate")
    return q.stdout


def parse_durations_text(text, source):
    """{label: (ms, src)} from durations-table text — the shared row parser for
    baseline and to-be-written tables in the drift gate."""
    rows = {}
    for lineno, raw in enumerate(text.splitlines(), 1):
        line = raw.rstrip("\n")
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) != 3 or not parts[1].isdigit() \
                or parts[2] not in ("measured", "floor", "estimate"):
            die(f"{source}:{lineno}: malformed durations row {line!r} — "
                f"expected 'label<TAB>ms<TAB>src' with src in "
                "(measured|floor|estimate)")
        rows[parts[0]] = (int(parts[1]), parts[2])
    return rows


def drift_violations(new_rows, base_rows):
    """Per-suite and total measured-weight drift of NEW_ROWS vs BASE_ROWS,
    each {label: (ms, src)}. floor→measured and estimate→measured are exempt
    per-suite but count toward the total; measured→floor and
    measured→estimate are named report lines; count growth is reported, never
    gated. Returns (violations, notes)."""
    violations, notes = [], []
    new_m = {l: ms for l, (ms, s) in new_rows.items() if s == "measured"}
    base_m = {l: ms for l, (ms, s) in base_rows.items() if s == "measured"}
    base_f = {l for l, (ms, s) in base_rows.items() if s == "floor"}
    base_e = {l for l, (ms, s) in base_rows.items() if s == "estimate"}
    for l in sorted(new_m):
        if l in base_m:
            b, n = base_m[l], new_m[l]
            if n > DRIFT_SUITE_FACTOR * b and n - b > DRIFT_ABS_MS:
                violations.append(
                    f"per-suite drift {l!r}: {b}ms → {n}ms "
                    f"(>{DRIFT_SUITE_FACTOR}x AND >{DRIFT_ABS_MS}ms delta)")
        elif l in base_f:
            notes.append(f"floor→measured {l!r}: {new_m[l]}ms "
                         "(exempt per-suite, counts toward total)")
        elif l in base_e:
            notes.append(f"estimate→measured {l!r}: {new_m[l]}ms "
                         "(exempt per-suite, counts toward total)")
    for l in sorted(base_m):
        if l in new_rows and new_rows[l][1] == "floor":
            notes.append(f"measured→floor {l!r}: was {base_m[l]}ms "
                         "(stopped producing timings — a finding if persistent)")
        elif l in new_rows and new_rows[l][1] == "estimate":
            notes.append(f"measured→estimate {l!r}: was {base_m[l]}ms "
                         "(downgraded to a seeded estimate — a finding if "
                         "persistent)")
    if base_m:
        growth = sum(new_m.values()) - sum(base_m.values())
        if growth > DRIFT_TOTAL_PCT * sum(base_m.values()):
            violations.append(
                f"total measured weight {sum(base_m.values())}ms → "
                f"{sum(new_m.values())}ms (+{growth}ms exceeds "
                f"{DRIFT_TOTAL_PCT:.0%} of baseline)")
    count_delta = len(new_rows) - len(base_rows)
    if count_delta > 0:
        notes.append(f"count growth: +{count_delta} new row(s) "
                     "(registrations accrete — reported, never gated)")
    return violations, notes


def growth_ack_digest(path):
    """The violation digest of an in-tree table's `# growth-acked=` stamp, or
    None. The stamp is scoped to the violation set it acknowledged — a
    different violation set must earn its own --allow-growth, so a stale
    stamp can never auto-ack new drift."""
    try:
        with open(path, encoding="utf-8") as f:
            for l in f:
                if l.startswith(GROWTH_ACK_PREFIX):
                    return l.split("=", 1)[1].strip() or None
    except OSError:
        return None
    return None


def violations_digest(violations):
    return hashlib.sha256("\n".join(sorted(violations)).encode()).hexdigest()


def drift_gate(new_rows, args, baseline_path, committed_write, write_target):
    """Refuse (exit 2) a durations-table write whose measured weight drifts
    past the pinned thresholds without an acknowledgement.

    Arms on committed-table writes (write_target == the group's committed
    default durations table) and whenever --baseline-durations is supplied — the fixture
    seam; a plain redirected emission is never gated (spec R5).

    Baseline precedence: --baseline-durations > merge-base blob; an absent
    blob is the bootstrap carve-out (nothing to drift against), not a
    fail-close. The ack is --allow-growth now, or a `# growth-acked=` header
    already in the in-tree table at WRITE_TARGET. Returns True when the
    emitted table must carry a fresh ack stamp."""
    if baseline_path:
        try:
            with open(baseline_path, encoding="utf-8") as f:
                base_text = f.read()
        except OSError as e:
            die(f"--baseline-durations unreadable: {e}")
    elif committed_write:
        base_text = merge_base_blob(
            os.path.relpath(write_target, repo_root()))
    else:
        return False
    if base_text is None:
        print("drift gate: no baseline blob — first-ever table "
              "(bootstrap carve-out, nothing to drift against)")
        return False
    violations, notes = drift_violations(
        new_rows, parse_durations_text(base_text, "baseline"))
    for n in notes:
        print(f"drift gate: {n}")
    if not violations:
        return None
    digest = violations_digest(violations)
    acked = (args.allow_growth
             or growth_ack_digest(write_target) == digest)
    if not acked:
        die("weight drift refusal — committed durations table exceeds "
            "thresholds vs merge-base:\n  " + "\n  ".join(violations) +
            "\nre-run with --allow-growth to acknowledge (recorded via a "
            "# growth-acked= header stamp scoped to these violations)")
    print(f"drift gate: {len(violations)} violation(s) acknowledged "
          f"({'--allow-growth' if args.allow_growth else 'recorded ack'})")
    # The stamp carries the acked violation digest — re-emitted whenever the
    # gate is satisfied, so a recorded ack persists while the violation set is
    # identical; a changed set produces a different digest and re-refuses.
    return digest


def read_durations_ms(path):
    """(all_ms, measured_ms) from a committed durations table for incremental
    mode: all_ms maps EVERY row's label to its ms — a src=floor or
    src=estimate row still prices its leg in a load tally — while measured_ms
    collects only src=measured values so the floor median never launders an
    estimate into a measurement. An absent file yields ({}, []): the caller
    floors at DEFAULT_SUITE_MS, which is the honest degrade for a pre-#9232
    manifest."""
    rows = read_durations_rows(path) or {}
    all_ms = {l: ms for l, (ms, _src) in rows.items()}
    measured = [ms for _l, (ms, src) in rows.items() if src == "measured"]
    return all_ms, measured


def drift_report_group(group, manifest_path, durations_path, dirs,
                       artifact_re, n_wf):
    """Emit the --drift-report rows for ONE group (#11564).

    Read-only comparison of fresh cross-run medians against the committed
    pricing. Emission contract (stdout, one row per line):
      RUN_MODE <group> jobs=<sorted distinct widths> source=timings-dir files=<n>
        — the window's run mode (#14252): annotated, never refused — W>1
        windows are what Gate 3, the AC4 probe and the weekly watch read.
      DRIFT_ROW <group> <label> <committed_ms> <fresh_median_ms> <timed>/<sampled>
        — one per src=floor or src=estimate row that measured in >= 1 sampled
        run (an estimate that finally measures IS the drift event this probe
        exists to name).
      PRICE_DRIFT_ROW <group> <label> <committed_ms> <fresh_median_ms> <timed>/<sampled>
        — one per src=measured row whose fresh median diverges past the flag
        bound: ratio >= PRICE_DRIFT_RATIO in EITHER direction AND |delta| >=
        PRICE_DRIFT_ABS_MS, timed in >= PRICE_DRIFT_MIN_TIMED sampled runs
        (#12016 — a wrong-but-present measured price looks authoritative where
        a floor row is honest about being an estimate).
      GROUP_SHAPE <group> <n_suites> <n_legs>
        — suite count (len(incumbent)) and distinct leg count (len(legs_sorted))
        for the group, letting watch-shard-balance-11564.sh gate leg-predicted
        on packability (n_suites > n_legs) so atomic 1-suite-per-leg groups
        never emit unactionable balance noise (#14042).
      LEG_PREDICTED <group> <leg> <sum_ms>
        — committed durations summed through the incumbent manifest.
      LEG_OBSERVED light <leg> <sum_ms>
        — fresh medians summed through the incumbent manifest; LIGHT ONLY:
          heavy-leg artifacts must never enter light leg sums (the per-leg-sums
          pollution gotcha) and heavy legs are one-suite-per-leg atomic floors
          with no packing lever for the assertion to move (T7).
      BOUND_PERFECT light <ms> — observed total / legs.
      FLOOR_UNMEASURED <group> <count> — floor and estimate rows absent from
        every sample (informational: an unmeasured row cannot exceed a cost
        bound; the token stays FLOOR_UNMEASURED —
        watch-shard-balance-11564.sh parses it literally)."""
    rows = read_durations_rows(durations_path)
    if rows is None:
        die(f"--drift-report: comparison-base durations table not found: "
            f"{durations_path}")
    incumbent = read_incumbent(manifest_path)
    stamps = []
    per_run = [fetch_timings_from_dir(d, artifact_re, stamps=stamps)
               for d in dirs]
    # Annotate, never refuse: Gate 3, the AC4 probe and the weekly watch all
    # read W>1 windows through this report (#14252).
    print(run_mode_line(group, stamps, "timings-dir"))
    sampled = len(per_run)
    samples = {}
    for timings in per_run:
        for label, ms in timings.items():
            samples.setdefault(label, []).append(ms)
    fresh = {label: median(xs) for label, xs in samples.items()}
    timed_n = {label: len(xs) for label, xs in samples.items()}

    floor_labels = {l for l, (_ms, src) in rows.items()
                    if src in ("floor", "estimate")}
    for label in sorted(floor_labels & set(fresh)):
        print(f"DRIFT_ROW {group} {label} {rows[label][0]} "
              f"{fresh[label]} {timed_n[label]}/{sampled}")
    print(f"FLOOR_UNMEASURED {group} {len(floor_labels - set(fresh))}")

    measured_labels = {l for l, (_ms, src) in rows.items()
                       if src == "measured"}
    for label in sorted(measured_labels & set(fresh)):
        committed, f = rows[label][0], fresh[label]
        # Delta first: it is the cheap conjunct and a base-0 row is only
        # ever an under/overflow when the delta alone already exceeds the
        # bound (committed=0→big or big→0 is an unbounded ratio — emit it,
        # never divide by it).
        if (timed_n[label] >= PRICE_DRIFT_MIN_TIMED
                and abs(f - committed) >= PRICE_DRIFT_ABS_MS):
            base = min(committed, f)
            if base == 0 or max(committed, f) / base >= PRICE_DRIFT_RATIO:
                print(f"PRICE_DRIFT_ROW {group} {label} {committed} "
                      f"{f} {timed_n[label]}/{sampled}")

    # Predicted: every committed row prices its incumbent leg (floor rows
    # included — the manifest's own accounting).
    legs_sorted = sorted(set(incumbent.values()))
    print(f"GROUP_SHAPE {group} {len(incumbent)} {len(legs_sorted)}")
    for leg in legs_sorted:
        s = sum(rows.get(l, (0, ""))[0]
                for l, l_leg in incumbent.items() if l_leg == leg)
        print(f"LEG_PREDICTED {group} {leg} {s}")

    if group == "light":
        obs = {leg: sum(fresh[l] for l, l_leg in incumbent.items()
                        if l_leg == leg and l in fresh)
               for leg in legs_sorted}
        for leg in legs_sorted:
            print(f"LEG_OBSERVED light {leg} {obs[leg]}")
        # The perfect-balance bound is over the SAME label population the
        # observed legs sum (untabled fresh labels cannot be leg-summed), over
        # the manifest's own leg count — ci.yml's n only fills the
        # manifest-less degrade.
        n_legs = len(legs_sorted) if legs_sorted else n_wf
        print(f"BOUND_PERFECT light {sum(obs.values()) // max(n_legs, 1)}")


def write_durations_delta(path_in, path_out, legs, floor_ms, growth_ack=False):
    """Apply the minimal parity delta to a durations table under
    --incremental: drop rows whose label left the manifest, and merge a
    `label<TAB>floor_ms<TAB>floor` row for every manifest label the table
    lacks, label-sorted into place — the committed check_durations lint
    requires the two tables' label sets equal and the rows label-sorted.
    Every retained row passes through byte-identical: a delta never recomputes
    or reorders a measurement. The `# default-weight-ms` header field is
    refreshed to the delta's floor; the `# generated-at=` line is kept byte
    for byte — an incremental run measures nothing, so the last measured stamp
    is the honest one, and only a full --runs/--timings-dir regen restamps;
    any mid-table comment/blank survives in
    place as a trailer rather than being hoisted into the header. Caller
    guarantees PATH_IN exists. Returns (added, dropped) row counts."""
    header, rows, trailer = [], {}, []
    seen_data = False
    with open(path_in, encoding="utf-8") as f:
        for raw in f:
            line = raw.rstrip("\n")
            if not line or line.startswith("#"):
                (trailer if seen_data else header).append(line)
                continue
            seen_data = True
            key = line.split("\t", 1)[0]
            if key in rows:
                print(f"WARN: {path_in}: duplicate durations row {key!r} — "
                      f"last wins", file=sys.stderr)
            rows[key] = line
    dropped = sorted(set(rows) - set(legs))
    added = sorted(set(legs) - set(rows))
    keep = {l: rows[l] for l in rows if l in legs}
    out_header = [f"# default-weight-ms={floor_ms}"
                  if h.startswith("# default-weight-ms=") else h
                  for h in header]
    # The stamp is scoped to the acked violation set — a NEW ack (different
    # digest) must REPLACE a stale stamp, never be blocked by it.
    if growth_ack:
        if any(h.startswith(GROWTH_ACK_PREFIX) for h in out_header):
            out_header = [f"{GROWTH_ACK_PREFIX}{growth_ack}"
                          if h.startswith(GROWTH_ACK_PREFIX) else h
                          for h in out_header]
        else:
            out_header.append(f"{GROWTH_ACK_PREFIX}{growth_ack}")
    lines = out_header + [
        keep[l] if l in keep else f"{l}\t{floor_ms}\tfloor"
        for l in sorted(set(keep) | set(added))] + trailer
    with open(path_out, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    return len(added), len(dropped)


def render_durations(weights, src_map, group, prov, floor_ms, growth_ack=None):
    """The committed `label<TAB>ms<TAB>src` table — the single duration source
    both the CI regen and the #8231 local scheduler consume. GROWTH_ACK is a
    violations digest stamped as `# growth-acked=<digest>`; it
    persists only while the SAME violation set is re-acknowledged — a changed
    violation set digests differently and re-refuses."""
    ts = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    fname = {"light": "suite-durations.tsv", "heavy": "suite-durations-heavy.tsv",
             "infra": "suite-durations.tsv"}[group]
    lines = [
        f"# {fname} — aggregated per-suite durations (ADR-240 amd.)",
        f"# group={group}",
        f"# generated-from-runs={prov}",
        f"# default-weight-ms={floor_ms}",
        f"# generated-at={ts}",
        f"# generator=regenerate-shard-manifest.py v{GENERATOR_VERSION}",
    ]
    if growth_ack:
        lines.append(f"{GROWTH_ACK_PREFIX}{growth_ack}")
    lines += [f"{label}\t{weights[label]}\t{src_map[label]}"
              for label in sorted(weights)]
    return "\n".join(lines) + "\n"


def assign(timings, n, incumbent):
    """Sticky-LPT: desc-ms order; least-loaded leg wins unless the incumbent leg is
    within epsilon of it. Deterministic: ties break on label sort."""
    total = sum(timings.values())
    eps = EPSILON_FRACTION * (total / n) if n else 0
    loads = [0] * n
    legs = {}
    for label in sorted(timings, key=lambda l: (-timings[l], l)):
        ms = timings[label]
        least = min(range(n), key=lambda i: loads[i])
        inc = incumbent.get(label)  # 1-based leg, as written in the manifest
        leg = inc - 1 if (inc is not None and 1 <= inc <= n
                          and loads[inc - 1] <= loads[least] + eps) else least
        legs[label] = leg + 1
        loads[leg] += ms
    separate_arm_groups(legs, loads, timings.get, n)
    return legs, loads


def separate_arm_groups(legs, loads, weight_of, n):
    """Arm separation (#11562): labels sharing a `-<letter>` suffix are --rows
    arms of one battery — scripts-shard-totality.test.sh requires them on
    DISTINCT legs (co-located halves defeat the split while totality still
    holds). Neither LPT nor the incremental deal honours the constraint, so
    every write path calls this post-pass: a duplicated arm relocates onto the
    least-loaded leg carrying no sibling. Deterministic: groups and members in
    sorted order. weight_of(label) -> ms for the load bookkeeping."""
    groups = {}
    for label in legs:
        stem = (label[:-2] if len(label) > 2
                and label[-2] == "-" and label[-1] in string.ascii_lowercase
                else None)
        if stem is not None:
            groups.setdefault(stem, []).append(label)
    for stem in sorted(groups):
        members = sorted(groups[stem], key=lambda l: (-(weight_of(l) or 0), l))
        if len(members) < 2:
            continue
        if len(members) > n:
            print(f"WARN: {len(members)} '-<letter>' siblings under {stem!r} "
                  f"exceed {n} legs — arms cannot all land on distinct legs "
                  f"(the totality guard will refuse this manifest)",
                  file=sys.stderr)
            continue
        used = set()
        for label in members:
            leg = legs[label] - 1
            if leg in used:
                best = min((i for i in range(n) if i not in used),
                           key=lambda i: loads[i])
                loads[leg] -= weight_of(label) or 0
                loads[best] += weight_of(label) or 0
                legs[label] = best + 1
                leg = best
            used.add(leg)


GENERATED_AT_RE = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\Z")


def read_generated_at(path):
    """The value of PATH's first `# generated-at=` header line (before the
    first data row); None when the file is absent, has no such line, or the
    value is not a well-formed UTC stamp — a damaged value (a hand-merged
    header, say) restamps instead of being re-emitted forever. The
    incremental path re-emits it through render()."""
    if not os.path.exists(path):
        return None
    with open(path, encoding="utf-8") as fh:
        for raw in fh:
            line = raw.rstrip("\n")
            if line.startswith(GENERATED_AT_PREFIX):
                value = line[len(GENERATED_AT_PREFIX):]
                return value if GENERATED_AT_RE.match(value) else None
            if line.strip() and not line.startswith("#"):
                return None
    return None


def render(legs, n, prov, group, runs_csv=None, floor_ms=None,
           generated_at=None):
    """The manifest text. GENERATED_AT is the stamp to keep (the incremental
    path passes the incumbent's); None stamps now — every full regen."""
    ts = (generated_at if generated_at is not None
          else datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"))
    fname = {"light": "suite-shard-legs.tsv", "heavy": "suite-shard-legs-heavy.tsv",
             "infra": "suite-shard-legs.tsv"}[group]
    regen = {"light": "", "heavy": "--group heavy ", "infra": "--group infra "}[group]
    runner = ("apps/web-platform/infra/run-registered-suites.sh manifest/hashing assignment"
              if group == "infra" else
              "scripts/test-all.sh `_shard_selects`")
    lines = [
        f"# {fname} — duration-aware shard assignment (ADR-240)",
        f"# n={n}",
        # Both keys are written on purpose: the manifest lint anchors on
        # `^# generated-from-run=` (singular), which `runs=` does not satisfy.
        f"# generated-from-run={prov}",
        f"# generated-from-runs={runs_csv or prov}",
        f"# default-weight-ms={floor_ms}",
        f"{GENERATED_AT_PREFIX}{ts}",
        f"# generator=regenerate-shard-manifest.py v{GENERATOR_VERSION}",
        f"# regen: python3 scripts/regenerate-shard-manifest.py {regen}--incremental --write   "
        f"# suite added/removed; {regen}--runs 5 --write rebalances",
        f"# runner: {runner} (untabled labels hash-fallback)",
    ]
    lines += [f"{label}\t{legs[label]}" for label in sorted(legs)]
    return "\n".join(lines) + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--group", choices=["light", "heavy", "infra"], default="light",
                    help="which matrix's manifest to build: test-scripts (light), "
                         "test-scripts-heavy, or deploy-script-tests (infra)")
    ap.add_argument("--run", type=int, default=None,
                    help="CI run id to read timings from (explicit single-run "
                         "override; fails closed if that run lacks matching "
                         "live artifacts or usable timings)")
    ap.add_argument("--runs", type=int, default=None,
                    help="aggregate timings over up to N most recent "
                         "artifact-bearing green runs of the group's "
                         "--event-resolved population (scanning up to "
                         "max(4*N, 20) candidates to skip docs-only runs; "
                         "merge_group for the ci.yml matrices, main pushes "
                         "for infra) by per-label median (default: 5)")
    ap.add_argument("--timings-dir", action="append", default=None,
                    help="read suite-timings.tsv files from a local dir instead "
                         "of gh; repeatable — each dir is one run's artifact set")
    ap.add_argument("--durations", default=None,
                    help="read a committed suite-durations table instead of "
                         "fetching timings (src=floor rows re-derive at the "
                         "floor, never as measured); under --incremental it is "
                         "the weight source for incumbent leg loads, the floor "
                         "median, and the parity delta's default write target")
    ap.add_argument("--incremental", action="store_true",
                    help="add/remove regen: pin still-registered incumbent rows "
                         "verbatim and place only newly-registered labels on "
                         "the least-loaded leg by incumbent leg loads (priced "
                         "from the durations table; new labels carry the "
                         "floor). No timing fetch; the durations table takes "
                         "only the keys-parity delta — refuses "
                         "--run/--runs/--timings-dir")
    ap.add_argument("--durations-out", default=None,
                    help="write the aggregated durations table to this path "
                         "(default: the group's committed suite-durations.tsv); "
                         "under --incremental it redirects the parity delta "
                         "(default: the table that priced the loads)")
    ap.add_argument("--legs", type=int, default=None,
                    help="emit the packing at K legs instead of the workflow's "
                         "declared count — arbitrary-K emission for #8231's "
                         "local scheduler; --write to the committed manifest "
                         "with K != the workflow N is refused")
    ap.add_argument("--write", action="store_true",
                    help="rewrite the manifest + durations table; default is a "
                         "dry-run report")
    ap.add_argument("--drift-report", action="store_true",
                    help="read-only drift probe (#11564): compare fresh "
                         "cross-run medians from repeated --timings-dir dirs "
                         "against the committed durations/manifest pricing and "
                         "emit DRIFT_ROW / PRICE_DRIFT_ROW / FLOOR_UNMEASURED / "
                         "GROUP_SHAPE / LEG_PREDICTED / LEG_OBSERVED / "
                         "BOUND_PERFECT rows; writes nothing, exits 0 on "
                         "--write/--incremental/--legs/--run/--runs/"
                         "--durations-out/--registered-file/--event")
    ap.add_argument("--manifest", default=None,
                    help="manifest path (default: the group's committed manifest)")
    ap.add_argument("--registered-file", default=None,
                    help="file of registered labels (default: derive via --enumerate)")
    ap.add_argument("--allow-growth", action="store_true",
                    help="acknowledge committed-weight drift past the "
                         "thresholds and record it via a '# growth-acked=' "
                         "header stamp in the emitted durations table "
                         "(repeat regens on the branch do not re-fire)")
    ap.add_argument("--baseline-durations", default=None,
                    help="committed-baseline durations table for the drift "
                         "gate (default: the merge-base blob of the group's "
                         "committed suite-durations.tsv). Supplying it also "
                         "arms the gate on redirected --manifest/"
                         "--durations-out emissions — the fixture seam")
    ap.add_argument("--event", choices=("auto", "push", "merge_group"),
                    default="auto",
                    help="event population that --runs samples "
                         "from (default auto: merge_group for the ci.yml test "
                         "matrices — push runs on main carry no suite-timings "
                         "artifacts — and every main-branch run for "
                         "infra-validation). Refused under --incremental/"
                         "--drift-report (no fetch); ignored with a WARN "
                         "under --durations/--timings-dir/--run")
    ap.add_argument("--workflow", default=None,
                    help="workflow whose runs --run/--runs fetch (default "
                         "ci.yml; allow-list: ci.yml, main-health-monitor.yml). "
                         "main-health-monitor.yml is the serial price source "
                         "once ci.yml runs W>1: --runs takes main-branch "
                         "workflow_dispatch runs whose test-scripts (or "
                         "test-scripts-heavy) legs all concluded success with "
                         "every timing artifact live, ignoring the whole-run "
                         "conclusion. Refused with --group infra, "
                         "--incremental, --drift-report, and an explicit "
                         "--event push/merge_group under the monitor")
    ap.add_argument("--allow-all-floor", action="store_true",
                    help="acknowledge a committed --write whose sample "
                         "contains zero measured rows — an all-floor "
                         "count-balanced table replacing committed prices. "
                         "Refused by default: a battery-less population "
                         "(push runs on main ship no suite-timings "
                         "artifacts) silently zeroes the sample")
    args = ap.parse_args()

    if args.legs is not None and args.legs < 1:
        die("--legs must be >= 1")
    if args.run is not None and args.run < 1:
        die("--run must be >= 1")
    if args.runs is not None and args.runs < 1:
        die("--runs must be >= 1")

    # --drift-report refusals fire BEFORE the incremental-combination refusal
    # so every contradiction names this mode. Emission runs after the group
    # bindings below.
    if args.drift_report:
        if args.write:
            die("--drift-report is read-only — it refuses --write")
        if args.incremental:
            die("--drift-report cannot combine with --incremental — report "
                "mode fetches no timing-free incumbent state")
        if args.legs is not None:
            die("--drift-report emits no packing — refusing --legs")
        if args.run is not None or args.runs is not None:
            die("--drift-report reads local artifact dirs only — refusing "
                "--run/--runs (download runs to per-run dirs first)")
        if args.event != "auto":
            die("--drift-report reads local artifact dirs only — refusing "
                "--event (it selects the gh run population a fetch would "
                "sample, and report mode fetches nothing)")
        if args.workflow is not None:
            die("--drift-report reads local artifact dirs only — refusing "
                "--workflow (it selects the gh workflow a fetch would "
                "sample, and report mode fetches nothing)")
        if args.durations_out is not None:
            die("--drift-report writes nothing — refusing --durations-out "
                "(the comparison base is --durations or the committed table)")
        if args.registered_file is not None:
            die("--drift-report derives its comparison base from "
                "--manifest/--durations or the committed tables — refusing "
                "--registered-file")
        if not args.timings_dir:
            die("--drift-report requires --timings-dir (repeatable — one dir "
                "per sampled run)")

    if args.incremental and (args.run is not None or args.runs is not None
                             or args.timings_dir):
        die("--incremental cannot be combined with --run/--runs/--timings-dir — "
            "incremental mode fetches no timings (incumbent rows pin verbatim; "
            "new labels price at the durations-table floor)")
    if args.incremental and args.event != "auto":
        die("--incremental fetches no timings — refusing --event (it selects "
            "the gh run population a fetch would sample)")
    if args.incremental and args.workflow is not None:
        die("--incremental fetches no timings — refusing --workflow (it "
            "selects the gh workflow a fetch would sample)")
    if args.workflow is not None and args.workflow not in WORKFLOW_ALLOWLIST:
        die(f"--workflow {args.workflow} is not an allowed price source "
            f"(allowed: {', '.join(WORKFLOW_ALLOWLIST)})")
    if args.workflow is not None and args.group == "infra":
        die("--workflow cannot combine with --group infra — the infra group "
            "prices off infra-validation.yml, and main-health-monitor.yml has "
            "no deploy-script-tests matrix")
    fetch_workflow = args.workflow or "ci.yml"
    if fetch_workflow == MONITOR_WORKFLOW and args.event != "auto":
        die(f"--event {args.event} cannot combine with --workflow "
            f"{MONITOR_WORKFLOW} — the monitor's population is main-branch "
            f"workflow_dispatch runs (--event auto resolves to it)")

    if args.group == "heavy":
        job, group, artifact_re = "test-scripts-heavy", "scripts-heavy", HEAVY_ARTIFACT
        default_manifest = MANIFEST_HEAVY
        default_durations = DURATIONS_HEAVY
        workflow, key = CI_YML, "shard"
    elif args.group == "infra":
        job, group, artifact_re = "deploy-script-tests", "infra", INFRA_ARTIFACT
        default_manifest = MANIFEST_INFRA
        default_durations = DURATIONS_INFRA
        workflow, key = INFRA_YML, "leg"
    else:
        job, group, artifact_re = "test-scripts", "scripts", LIGHT_ARTIFACT
        default_manifest = MANIFEST
        default_durations = DURATIONS
        workflow, key = CI_YML, "shard"
    # --event resolution: the ci.yml test matrices price off merge_group runs
    # — the full required battery; push runs on main are selection-reduced and
    # ship no suite-timings artifacts (the zero-measured footgun the committed
    # --write refusal below guards). infra-validation keeps its main-branch
    # population.
    if fetch_workflow == MONITOR_WORKFLOW:
        event = "workflow_dispatch"
    else:
        event = args.event if args.event != "auto" else (
            "merge_group" if args.group in ("light", "heavy") else "main")
    manifest_path = args.manifest if args.manifest else default_manifest
    if args.durations_out:
        durations_path = args.durations_out
    elif os.path.abspath(manifest_path) == os.path.abspath(default_manifest):
        durations_path = default_durations
    else:
        # A redirected --manifest is an isolated emission (fixture, local #8231
        # pack): its durations table pairs with THAT manifest, never the
        # committed one — otherwise every --write fixture would clobber the
        # group's committed suite-durations.tsv.
        durations_path = manifest_path + ".durations.tsv"

    # n_wf is ALWAYS the workflow's declared leg count — the artifact-completeness
    # WARN and the committed-manifest n-pin bind to it. --legs reshapes only the
    # emitted packing.
    n_wf = read_ci_leg_count(job, workflow, key)
    n = args.legs if args.legs is not None else n_wf
    if fetch_workflow == MONITOR_WORKFLOW:
        assert_monitor_legs(job, n_wf)

    # A committed manifest whose n disagrees with the workflow matrix silently
    # degrades every leg to positional while reading as applied — refuse the
    # write BEFORE computing anything; dry-run and explicit --manifest are the
    # sanctioned K-simulation paths.
    if args.write and args.legs is not None and args.legs != n_wf \
            and os.path.abspath(manifest_path) == os.path.abspath(default_manifest):
        die(f"--legs {args.legs} mismatches the {job} matrix's declared {n_wf} "
            f"legs — refusing to commit an n-mismatched {os.path.basename(default_manifest)}. "
            f"Pass --manifest <path> to emit at K={args.legs} elsewhere.")

    # --drift-report: the read-only measurement half of the shard-balance watch
    # (#11564). Measurement lives here because this file is the only
    # implementation of the merge semantics (verdict exclusions, per-group
    # artifact filters); the watch script owns policy and consumes the rows.
    if args.drift_report:
        if args.manifest or args.durations:
            # Single-group mode: --durations/--manifest are the comparison-
            # base overrides (the fixture seam); the group follows --group.
            dur_src = args.durations or (
                default_durations
                if os.path.abspath(manifest_path) == os.path.abspath(default_manifest)
                else manifest_path + ".durations.tsv")
            drift_report_group(args.group, manifest_path, dur_src,
                               args.timings_dir, artifact_re, n_wf)
        else:
            # Committed-tables loop: the dirs carry both artifact families, so
            # the default (light) invocation covers light + heavy; an explicit
            # --group narrows to that group.
            pairs = [(args.group, default_manifest, default_durations,
                      artifact_re)] if args.group != "light" else [
                ("light", MANIFEST, DURATIONS, LIGHT_ARTIFACT),
                ("heavy", MANIFEST_HEAVY, DURATIONS_HEAVY, HEAVY_ARTIFACT)]
            for gname, mpath, dpath, are in pairs:
                drift_report_group(gname, mpath, dpath, args.timings_dir,
                                   are, n_wf)
        return

    # --incremental: the add/remove regen path (#9402, ADR-240 amd.). Row-set
    # construction is {incumbent ∩ registered, leg pinned verbatim} ∪
    # {registered − incumbent → least-loaded leg by incumbent leg loads};
    # unregistered incumbent rows drop out. No timing fetch — a suite that has
    # never run has no measurement, so new labels carry floor_ms (the median of
    # the durations table's measured rows, else DEFAULT_SUITE_MS). The
    # durations table takes only the parity delta — dropping stale rows and
    # merging floor rows; stamping recomputed medians over live measurements
    # is exactly what a no-measurement regen must not do.
    if args.incremental:
        incumbent = read_incumbent(manifest_path, strict=True)
        if args.registered_file:
            with open(args.registered_file, encoding="utf-8") as f:
                registered = {ln.strip() for ln in f if ln.strip()}
        else:
            registered = registered_labels(group)
        # A vacuous registered set would write a zero-row manifest and drop
        # every durations row — exactly when a broken --enumerate or mispathed
        # --registered-file is in play. Refuse.
        if not registered:
            die("registered set is empty — refusing to regenerate "
                "(enumerate produced no SUITE_REGISTRATION rows, or the "
                "--registered-file is empty/mispathed)")
        # Weight read-source is the table PAIRED with the manifest — never
        # --durations-out, which only redirects the delta WRITE. Reading the
        # out-path as the source would price every leg at floor and (when it
        # does not exist) skip the delta entirely.
        dur_src = args.durations or (default_durations
            if os.path.abspath(manifest_path) == os.path.abspath(default_manifest)
            else manifest_path + ".durations.tsv")
        weights_ms, measured_ms = read_durations_ms(dur_src)
        floor_ms = max(median(measured_ms) if measured_ms
                       else DEFAULT_SUITE_MS, 1)
        if not os.path.exists(dur_src):
            print(f"WARN: durations table {dur_src} absent — incumbent legs "
                  f"and new labels all price at floor {floor_ms}ms",
                  file=sys.stderr)
        elif not measured_ms:
            print(f"WARN: {dur_src} has no measured rows — new labels floor "
                  f"at {floor_ms}ms", file=sys.stderr)
        if not incumbent:
            print(f"WARN: {manifest_path} carries no incumbent rows — "
                  f"falling back to full floor assignment (the first-ever "
                  f"manifest shape)", file=sys.stderr)
        kept = {label: leg for label, leg in incumbent.items()
                if label in registered}
        # A kept row whose leg is outside 1..n would exit-2 the runner at
        # parse — refuse rather than launder a corrupt pin into a fresh table.
        bad = sorted(f"{l}={leg}" for l, leg in kept.items()
                     if not 1 <= leg <= n)
        if bad:
            die(f"incumbent manifest pins out-of-range leg(s): "
                f"{', '.join(bad)} (n={n}) — fix {manifest_path} or regenerate "
                f"with a full --runs pass")
        dropped_rows = sorted(set(incumbent) - registered)
        for label in dropped_rows:
            print(f"WARN: dropping unregistered incumbent row {label!r}",
                  file=sys.stderr)
        loads = [0] * n
        legs = dict(kept)
        for label, leg in kept.items():
            loads[leg - 1] += weights_ms.get(label, floor_ms)
        # New labels deal onto least-loaded legs in label order — the running
        # tally updates, so consecutive additions spread instead of piling.
        new_labels = sorted(registered - set(incumbent))
        for label in new_labels:
            least = min(range(n), key=lambda i: loads[i])
            legs[label] = least + 1
            loads[least] += floor_ms
        # Arm separation holds on this path too (#11562): a newly-registered
        # arm may deal onto a leg already holding a sibling — without the pass
        # the manifest writes a state the totality checker refuses.
        separate_arm_groups(
            legs, loads, lambda l: weights_ms.get(l, floor_ms), n)

        # The durations delta the committed check_durations lint requires to
        # stay exact: rows for labels that left the manifest drop, and every
        # manifest label the table lacks gains a floor-stamped row (both
        # directions of the keys==keys contract). --durations-out redirects
        # the delta write (default: the same table that priced the loads).
        dur_out = args.durations_out or dur_src
        dur_add = sorted(set(legs) - set(weights_ms))
        dur_drop = sorted(set(weights_ms) - set(legs))

        print(f"source: incremental (incumbent={os.path.basename(manifest_path)}, "
              f"weights={os.path.basename(dur_src)})")
        print(f"suites: {len(legs)} tabled ({len(kept)} pinned verbatim, "
              f"{len(new_labels)} new at floor {floor_ms}ms, "
              f"{len(dropped_rows)} unregistered dropped)")
        for i, ms in enumerate(loads, 1):
            print(f"  leg {i}/{n}: ~{ms}ms ({ms / 1000:.1f}s)")
        spread = max(loads) - min(loads)
        print(f"spread: ~{spread}ms ({spread / 1000:.1f}s)")
        print(f"durations delta: +{len(dur_add)} floor row(s), "
              f"-{len(dur_drop)} stale row(s) → {os.path.basename(dur_out)}")
        if incumbent:
            moved = sum(1 for l in legs
                        if l in incumbent and incumbent[l] != legs[l])
            print(f"vs incumbent: {moved} moved, {len(new_labels)} new, "
                  f"{len(dropped_rows)} no longer registered")
        growth_ack = False
        if args.write:
            # Drift gate BEFORE any write: the delta's measured rows pass
            # through byte-identical, so incumbent-diff sees no drift — the
            # baseline is the merge-base blob (R1 per-PR ratchet), catching
            # slow regrow that byte-identical pass-through hides.
            base_rows = {}
            if os.path.exists(dur_src):
                with open(dur_src, encoding="utf-8") as f:
                    base_rows = parse_durations_text(f.read(), dur_src)
            new_rows = {l: base_rows[l] if l in base_rows else
                        (floor_ms, "floor") for l in legs}
            # Arms on the durations write-target alone — the table is the
            # guarded artifact, so --durations-out at the committed path is
            # gated even with a redirected manifest.
            committed_write = (
                os.path.abspath(dur_out) == os.path.abspath(default_durations))
            growth_ack = drift_gate(new_rows, args, args.baseline_durations,
                                    committed_write, dur_out)
            # Keep the incumbent's stamp: an incremental run measures
            # nothing, and a restamp is the line two suite-adding PRs both
            # rewrite (the only conflict in both tables on #13467/#13216).
            kept_stamp = read_generated_at(manifest_path)
            with open(manifest_path, "w", encoding="utf-8") as f:
                f.write(render(legs, n, "incremental", args.group,
                               runs_csv="incremental", floor_ms=floor_ms,
                               generated_at=kept_stamp))
            print(f"wrote {manifest_path} ({len(legs)} rows)")
            if os.path.exists(dur_src):
                if dur_add or dur_drop or dur_out != dur_src or growth_ack:
                    n_add, n_drop = write_durations_delta(
                        dur_src, dur_out, legs, floor_ms, growth_ack)
                    print(f"wrote {dur_out} (parity delta: +{n_add} floor "
                          f"row(s), -{n_drop} stale row(s); retained rows "
                          f"byte-identical)")
                else:
                    print(f"durations table {os.path.basename(dur_src)} "
                          f"already in parity — untouched")
            elif dur_add or dur_drop:
                print(f"WARN: {dur_src} absent — no durations table to "
                      f"delta; a full --runs/--write rebuilds it",
                      file=sys.stderr)
        else:
            print("dry-run — pass --write to update the manifest")
        return

    # Input-source precedence mirrors the file's pairing rule: whichever source
    # actually fed stamps the provenance. --durations > --timings-dir > gh.
    if args.event != "auto" and (args.durations or args.timings_dir or args.run is not None):
        print("WARN: --event selects the gh run population — it has no "
              "effect with --durations/--timings-dir/--run", file=sys.stderr)
    if args.workflow is not None and (args.durations or args.timings_dir):
        print("WARN: --workflow selects the gh workflow a fetch samples — it "
              "has no effect with --durations/--timings-dir", file=sys.stderr)
    floor_inputs = set()
    est_inputs = set()
    run_ids = []
    per_run = []
    # (where, jobs-stamp) per timing file of the window — every window-loading
    # source fills it; the price-writing refusal and RUN_MODE read it.
    stamps = []
    window_source = None
    if args.durations:
        weights, floor_inputs, est_inputs = read_durations(args.durations)
        src = f"durations:{args.durations}"
        if args.timings_dir or args.run is not None or args.runs is not None:
            print(f"WARN: --durations wins over "
                  f"--timings-dir/--run/--runs (source precedence)",
                  file=sys.stderr)
    elif args.timings_dir:
        window_source = "timings-dir"
        for d in args.timings_dir:
            t = fetch_timings_from_dir(d, artifact_re, stamps=stamps)
            if not t:
                # A dir that contributes nothing — foreign-group artifacts
                # only, a non-digit suffix, or every row excluded — must say
                # so: an invisible zero-row sample reads like a measurement.
                print(f"WARN: --timings-dir {d} contributed no timings for "
                      f"this group ({artifact_re.pattern}) — it adds nothing "
                      f"to the aggregation", file=sys.stderr)
            per_run.append((f"dir:{d}", t))
        src = "dir:" + ",".join(
            os.path.basename(os.path.abspath(d)) for d in args.timings_dir)
    else:
        window_source = (fetch_workflow if args.group != "infra"
                         else os.path.basename(workflow))
        if args.run is not None:
            run_ids = [args.run]
            per_run.append((f"run:{args.run}",
                            fetch_timings_from_run(
                                args.run, artifact_re, expected_legs=n_wf,
                                allow_empty=False, stamps=stamps)))
        else:
            target_n = args.runs if args.runs is not None else DEFAULT_RUNS
            if fetch_workflow == MONITOR_WORKFLOW:
                # Qualified, not merely listed: one copy of the rule
                # (qualifying_runs), shared with the PR-B precondition probe.
                cand_ids = qualifying_runs(MONITOR_WORKFLOW, args.group,
                                           target_n)
                if not cand_ids:
                    die(f"no qualifying {MONITOR_WORKFLOW} runs for --group "
                        f"{args.group} (completed main-branch "
                        f"workflow_dispatch runs with every {job} leg green "
                        f"and {n_wf}/{n_wf} live timing artifacts); pass "
                        f"--run or --timings-dir explicitly")
            else:
                scan_n = max(target_n * OVERFETCH_MULTIPLIER,
                             OVERFETCH_MIN_CANDIDATES)
                cand_ids = green_main_runs(os.path.basename(workflow),
                                           scan_n, event)
            bearing_ids = []
            for r in cand_ids:
                t = fetch_timings_from_run(
                    r, artifact_re, expected_legs=n_wf, allow_empty=True,
                    stamps=stamps)
                if t:
                    bearing_ids.append(r)
                    per_run.append((f"run:{r}", t))
                    if len(bearing_ids) >= target_n:
                        break
            if len(bearing_ids) < target_n:
                print(f"WARN: only {len(bearing_ids)}/{target_n} requested "
                      f"artifact-bearing run(s) yielded usable "
                      f"{artifact_re.pattern} timings "
                      f"(scanned {len(cand_ids)} candidates)",
                      file=sys.stderr)
            run_ids = bearing_ids if bearing_ids else cand_ids[:target_n]
        src = "run:" + ",".join(str(r) for r in run_ids)

    # Run-mode provenance (#14252): every window-loading source reports its
    # mode on stderr (stdout stays the dry-run report), and a price-WRITING
    # invocation (--write, or --durations-out) refuses a non-serial window
    # HERE — before the registered set is derived and before any output opens.
    if window_source is not None:
        print(run_mode_line(args.group, stamps, window_source), file=sys.stderr)
        if args.write or args.durations_out:
            if args.timings_dir:
                mode = "timings-dir"
            elif args.run is not None:
                mode = "fetch-run"
            elif fetch_workflow == MONITOR_WORKFLOW:
                mode = "fetch-monitor"
            else:
                mode = "fetch-ci"
            refuse_non_serial(stamps, mode, timings_dirs=args.timings_dir or ())

    if args.durations:
        measured = weights
    else:
        measured = aggregate_runs([t for _, t in per_run])

    if args.registered_file:
        with open(args.registered_file, encoding="utf-8") as f:
            registered = {ln.strip() for ln in f if ln.strip()}
    else:
        registered = registered_labels(group)
    if not registered:
        die("registered set is empty — refusing to regenerate "
            "(enumerate produced no SUITE_REGISTRATION rows, or the "
            "--registered-file is empty/mispathed)")
    dropped = sorted(set(measured) - registered)
    for label in dropped:
        print(f"WARN: dropping priced-but-unregistered label {label!r}",
              file=sys.stderr)
        del measured[label]
    dropped_floor = sorted(floor_inputs - registered)
    for label in dropped_floor:
        print(f"WARN: dropping floor-row label {label!r} — not a registered "
              f"{group} suite", file=sys.stderr)

    # Floor tabling (#9232): a registered label absent from every timing input
    # still carries weight — floor_ms is the median of the measured set, else
    # DEFAULT_SUITE_MS. Floor rows are marked src=floor so a later aggregation
    # never entrenches its own estimate as "measured". A timings-empty
    # invocation produces an all-floor count-balanced manifest with a WARN —
    # strictly better than the die this replaces.
    # The `max(..., 1)` matters: merge_tsv accepts ms=0 rows, so a measured set
    # that is >50% zero-ms would median to 0, and every floored label would then
    # carry zero weight — the pile-onto-one-leg degeneracy floor tabling exists
    # to avoid (oracle review, PR #9233).
    # The median population is measured-ONLY: under --durations `measured` is
    # the weights dict, which also carries src=estimate rows (they price their
    # legs but are declared estimates, not measurements — an estimate must
    # never anchor the floor median, mirroring the incremental path's
    # measured-only median). An est-only input empties the pool: floor falls
    # back to DEFAULT_SUITE_MS with a WARN, exactly like incremental.
    measured_only = {l: ms for l, ms in measured.items()
                     if l not in est_inputs}
    floor_ms = max(median(measured_only.values()) if measured_only
                   else DEFAULT_SUITE_MS, 1)
    if measured and not measured_only:
        print(f"WARN: {args.durations} has no measured rows (estimates only) "
              f"— new labels floor at {floor_ms}ms", file=sys.stderr)
    timings = dict(measured)
    src_map = {label: "estimate" if label in est_inputs else "measured"
               for label in measured}
    floored = 0
    for label in sorted(registered):
        if label not in timings:
            timings[label] = floor_ms
            src_map[label] = "floor"
            floored += 1
    if floored:
        print(f"WARN: {floored} registered label(s) have no measured timing — "
              f"tabled at floor {floor_ms}ms (src=floor)", file=sys.stderr)
    if not measured:
        print(f"WARN: no usable suite timings from {src} — producing an "
              f"all-floor count-balanced manifest (floor={floor_ms}ms)",
              file=sys.stderr)

    incumbent = read_incumbent(manifest_path)
    legs, loads = assign(timings, n, incumbent)

    print(f"source: {src}")
    for label_src, t in per_run:
        print(f"  {label_src}: {len(t)} timed label(s)")
    n_est = sum(1 for l in measured if l in est_inputs)
    est_frag = f", {n_est} estimate" if n_est else ""
    print(f"suites: {len(timings)} tabled ({len(measured) - n_est} measured"
          f"{est_frag}, {floored} at floor {floor_ms}ms)  "
          f"total: {sum(timings.values())}ms")
    for i, ms in enumerate(loads, 1):
        print(f"  leg {i}/{n}: {ms}ms ({ms / 1000:.1f}s)")
    spread = max(loads) - min(loads)
    print(f"spread: {spread}ms ({spread / 1000:.1f}s)")

    if incumbent:
        moved = sum(1 for l, leg in legs.items() if incumbent.get(l) != leg)
        new = sum(1 for l in legs if l not in incumbent)
        gone = sum(1 for l in incumbent if l not in legs)
        print(f"vs incumbent: {moved} moved, {new} new, {gone} no longer timed")

    if args.write:
        # Drift gate BEFORE any write: committed-table writes diff against the
        # merge-base blob (R1 per-PR ratchet); redirected emissions are gated
        # only when --baseline-durations is supplied (the fixture seam).
        new_rows = {l: (timings[l], src_map[l]) for l in timings}
        committed_write = (
            os.path.abspath(durations_path) == os.path.abspath(default_durations))
        committed_manifest = (
            os.path.abspath(manifest_path) == os.path.abspath(default_manifest))
        # Zero-measured refusal BEFORE the gate and the opens: a committed
        # write whose sample carries no measured rows replaces every committed
        # price with an all-floor count-balanced table — the exact output a
        # battery-less --runs population (push runs on main ship no
        # suite-timings artifacts) or an all-floor --durations input produces.
        # The conjunct covers EITHER committed artifact: --durations-out can
        # redirect the durations file while the committed manifest still takes
        # the same all-floor packing. Redirected emissions stay writable
        # (fixtures, local packs), and --allow-all-floor acknowledges an
        # intentional floor rewrite.
        measured_n = sum(1 for s in src_map.values() if s == "measured")
        if (committed_write or committed_manifest) and measured_n == 0 \
                and not args.allow_all_floor:
            names = ([os.path.basename(durations_path)] if committed_write
                     else []) + \
                    ([os.path.basename(manifest_path)] if committed_manifest
                     else [])
            die(f"refusing to write {' and '.join(names)}: the "
                f"sample has zero measured rows — an all-floor count-balanced "
                f"table would replace the committed prices. Feed measured "
                f"input (--timings-dir, or --run/--runs over the merge_group "
                f"population), or acknowledge an intentional floor rewrite "
                f"with --allow-all-floor")
        growth_ack = drift_gate(new_rows, args, args.baseline_durations,
                                committed_write, durations_path)
        # Provenance follows the SOURCE the timings actually came from — a
        # `--run` flag paired with `--timings-dir`/`--durations` must not stamp
        # a run id on data that run never produced.
        if args.durations:
            prov = f"durations:{os.path.basename(os.path.abspath(args.durations))}"
            runs_csv = prov
        elif args.timings_dir:
            prov = "local:" + ",".join(
                os.path.basename(os.path.abspath(d)) for d in args.timings_dir)
            runs_csv = prov
        else:
            prov = str(run_ids[0])
            runs_csv = ",".join(str(r) for r in run_ids)
        with open(manifest_path, "w", encoding="utf-8") as f:
            f.write(render(legs, n, prov, args.group,
                           runs_csv=runs_csv, floor_ms=floor_ms))
        print(f"wrote {manifest_path} ({len(legs)} rows)")
        with open(durations_path, "w", encoding="utf-8") as f:
            f.write(render_durations(timings, src_map, args.group,
                                     runs_csv, floor_ms, growth_ack))
        print(f"wrote {durations_path} ({len(timings)} rows)")
    else:
        print("dry-run — pass --write to update the manifest")


if __name__ == "__main__":
    main()
