#!/usr/bin/env bash
# w2-rollout-drift-14252.sh — did SOLEUR_TEST_JOBS=2 hold on merge_group? (#14252 AC4)
#
# PR #14581 runs two suites at a time in ci.yml's `test-scripts` legs. This
# probe judges the FIRST five merge_group runs after that merge whose legs are
# all green. The window is fixed: a run whose evidence is lost is never replaced
# by a later one (CTO P3). Runs with no `test-scripts` legs and cancelled runs
# are passed over; a run that has not completed stops the walk.
#
# Clauses (baseline = the serial runs in the BASELINE block, CTO P2):
#   (a) no PRICE_DRIFT_ROW label (regen --drift-report, tables pinned at
#       BASELINE_SHA) that the baseline does not list
#   (b) mean per-run balance ratio (max leg / mean leg suite time)
#       <= baseline mean + 0.15
#   (c) slowest-leg p50 <= 0.85 x baseline p50
#   (d) at most one red leg over ALL attempts of every run walked, cancelled
#       runs included, and it traces to a FLAKES row whose issue was open when
#       the leg failed. A leg cancelled at the job's time limit is red and never
#       traces (CTO P12).
#
# Exit semantics (sweep-followthroughs.sh contract), checked in this order:
#   3 = CANNOT ESTABLISH (API, download or git failure, deadline, uncaught
#       exception, empty baseline). From day 10 after the merge these exit 5.
#   1 = FAIL (a clause failed, one untraced red leg, or two red legs)
#   5 = ACTION REQUIRED (lost evidence, a run not stamped jobs=2, or the window
#       still unfilled 10 days after the merge)
#   2 = NOT YET (PR not merged, or fewer than 5 green runs)
#   0 = PASS (one exit site, at the end)
#   78 = xtrace refusal while GH_TOKEN is set (#7797); 64 = usage
#
# Measure mode: `--measure --width <n> [--tables <rev>] <run-id>...` prints the
# same statistics for the given runs through the same evidence loader, exits 5
# on incomplete evidence or a wrong stamp, and never prints a verdict.
# `--measure --ratio-only <run-id>...` skips the completeness and green-leg
# checks, for runs older than the width stamp. The A/B evaluator and the baseline step use both.
#
# Known gap (CTO P3 iii): a deleted run is not detectable; ids and run_number
# are printed so a reader can look for one.
#
# Required env: GH_TOKEN (actions:read, contents:read, issues:read). Test seams:
# SOLEUR_W2RD_NOW, SOLEUR_W2RD_DEADLINE (1..240 s; measure mode uses 1800 s), SOLEUR_W2RD_RETRY_SLEEP. The
# sweeper forwards only the names in `secrets=`, so none can be set there.
#
# RETIREMENT: when #14252 closes, delete this file, its .test.sh, the `run_suite`
# line in scripts/test-all.sh and its affected-paths array.
set -uo pipefail

# XTRACE REFUSAL (#7797): tracing echoes commands after expansion, so the
# credential would reach the transcript. Refuse while one is set.
case "$-" in
  *x*)
    if [ -n "${GH_TOKEN:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
REGEN="$ROOT/scripts/regenerate-shard-manifest.py"

[ -n "${GH_TOKEN:-}" ] || { echo "CANNOT ESTABLISH (env): GH_TOKEN not set — the directive needs secrets=GH_TOKEN"; exit 3; }
for _t in gh git python3; do
  command -v "$_t" >/dev/null || { echo "CANNOT ESTABLISH (env): $_t not on PATH"; exit 3; }
done
[ -f "$REGEN" ] || { echo "CANNOT ESTABLISH (regen missing): $REGEN"; exit 3; }

export GH_REPO="jikig-ai/soleur"
cd "$ROOT" || { echo "CANNOT ESTABLISH (checkout unreadable): $ROOT"; exit 3; }

PY_SRC="$(cat <<'PY'
import base64, concurrent.futures, datetime, importlib.util, json, math, os, re
import shutil, signal, subprocess, sys, tempfile, time, zipfile

sys.dont_write_bytecode = True  # importing regen must not drop scripts/__pycache__

# BASELINE-BEGIN (computed once, after the A/B gates pass; mirrored in ab-measurements.md)
BASELINE_RUNS = []
BASELINE_MEAN_RATIO = None
BASELINE_P50_S = None
BASELINE_SHA = ""
BASELINE_DRIFT_LABELS = []
BASELINE_NEWEST5 = ""
# BASELINE-END

# FLAKES-BEGIN (frozen before the A/B smoke: suite -> open issue citing a red of it in a serial leg)
FLAKES = {
    "scripts/content-publisher": 14572,
    "tests/scripts/keyward-enroll-readback": 14559,
    "tests/scripts/scratch-residue": 13330,
    "plugins/soleur/test/review-seat-guard-hook.test.sh": 13964,
    "scripts/test-contention": 12254,
    "plugins/soleur/test/cf-token-scope.test.sh": 13380,
    "plugins/soleur/test/hold-gate-eval.test.sh": 13508,
    "scripts/test-all-killed-classification": 14587,
}
# FLAKES-END

PR = 14581
WIDTH = 2
WINDOW = 5
RATIO_SLACK = 0.15
SPEED_FACTOR = 0.85
LATE_DAYS = 10
JOB = "test-scripts"
STEP = "Run scripts-side tests (bash + python3 + bun)"
LEGS_TSV = "scripts/suite-shard-legs.tsv"
DURATIONS_TSV = "scripts/suite-durations.tsv"
MAX_TSV_BYTES = 4 * 1024 * 1024
RED_ROWS = ("FAIL", "KILLED", "TRIPWIRE")

ROOT, REGEN, ARGS = sys.argv[1], sys.argv[2], sys.argv[3:]
CHILDREN = set()
WORK = tempfile.mkdtemp(prefix="w2rd-14252.")
LATE = False  # set once merged_at is known: exit 3 becomes exit 5 from day 10
T0 = time.monotonic()


def finish(rc, *lines):
    for p in list(CHILDREN):
        try:
            p.kill()
        except OSError:
            pass
    for ln in lines:
        print(ln)
    sys.stdout.flush()
    shutil.rmtree(WORK, ignore_errors=True)
    os._exit(rc)


def cannot(cls, detail):
    if LATE:
        finish(5, f"ACTION REQUIRED: CANNOT ESTABLISH ({cls}): {detail}",
               f"This is {LATE_DAYS} days or more after the merge, so the probe asks for "
               f"help instead of retrying.", *remedy_lost())
    finish(3, f"CANNOT ESTABLISH ({cls}): {detail}")


# Python exits 1 on an uncaught exception, which the sweeper reads as FAIL.
# Type name only: no value and no traceback reaches a public issue comment.
sys.excepthook = lambda etype, _v, _tb: cannot(
    "internal error", f"uncaught {etype.__name__} — nothing was judged")

deadline_s = os.environ.get("SOLEUR_W2RD_DEADLINE") or "240"
if not re.fullmatch(r"[0-9]+", deadline_s) or not 1 <= int(deadline_s) <= 240:
    cannot("bad deadline", f"SOLEUR_W2RD_DEADLINE={deadline_s!r} is not 1..240")
MEASURE = ARGS[:1] == ["--measure"]
DEADLINE = 1800 if MEASURE else int(deadline_s)  # the sweeper never runs measure mode
RETRY_SLEEP = float(os.environ.get("SOLEUR_W2RD_RETRY_SLEEP") or "2")


def remaining():
    return DEADLINE - (time.monotonic() - T0)


signal.signal(signal.SIGALRM, lambda _s, _f: cannot(
    "deadline", f"the probe's {DEADLINE} s internal deadline passed"))

spec = importlib.util.spec_from_file_location("regen_w2rd", REGEN)
regen = importlib.util.module_from_spec(spec)
try:
    spec.loader.exec_module(regen)  # __main__-guarded: no side effects
except SystemExit as e:
    cannot("regen import failed", f"exit {e.code}")

API = f"repos/{regen.REPO}"


def api(what, fn, *a):
    """Call FN up to three times. regen's die() raises SystemExit; a non-JSON
    body with gh rc 0 raises ValueError. Neither is ever a short window."""
    for attempt in range(3):
        try:
            return fn(*a)
        except (SystemExit, ValueError, KeyError, OSError) as e:
            why = type(e).__name__
        if attempt < 2:
            time.sleep(RETRY_SLEEP)
    cannot("gh/API failure", f"{what} failed three times ({why})")


def get(what, path):
    def read():
        o = json.loads(regen.gh(["api", path]))
        if not isinstance(o, dict):
            raise ValueError("not an object")
        return o
    return api(what, read)


def pages(what, path, key):
    out, page = [], 1
    while True:
        chunk = get(f"{what} page {page}", f"{path}&per_page=100&page={page}")
        batch = chunk.get(key) or []
        out += batch
        if len(batch) < 100 or len(out) >= chunk.get("total_count", len(out) + 1):
            return out
        page += 1


def ts(s):
    return datetime.datetime.fromisoformat(s.replace("Z", "+00:00"))


def nearest_rank_median(xs):
    return sorted(xs)[math.ceil(len(xs) / 2) - 1]


# ---- ci.yml: leg count, time limit, runner step ------------------------------
LEGS = api("ci.yml leg count", regen.read_ci_leg_count, JOB, regen.CI_YML)
with open(regen.CI_YML, encoding="utf-8") as f:
    _m = re.search(r"(?m)^  %s:\n((?:(?!  \S).*\n)*)" % re.escape(JOB), f.read())
_block = _m.group(1) if _m else ""
_t = re.search(r"(?m)^    timeout-minutes: (\d+)$", _block)
if not _t or f"- name: {STEP}\n" not in _block:
    cannot("ci.yml unreadable", f"no timeout-minutes or no step {STEP!r} in job {JOB}")
LIMIT_S = int(_t.group(1)) * 60
LEG_NAME = re.compile(r"%s \(([0-9]+)/([0-9]+)\)\Z" % re.escape(JOB))


# ---- One run's legs ------------------------------------------------------------
def leg_jobs(rid):
    """Every leg job of every attempt. A re-run copies the untouched legs into
    the new attempt with their old timestamps: keep one row per execution."""
    seen = {}
    for j in pages(f"jobs of run {rid}", f"{API}/actions/runs/{rid}/jobs?filter=all", "jobs"):
        m = LEG_NAME.match(j.get("name", ""))
        if not m:
            continue
        step = next((s for s in j.get("steps") or [] if s.get("name") == STEP), None)
        row = {"k": int(m.group(1)), "n": int(m.group(2)), "attempt": j.get("run_attempt") or 1,
               "conclusion": j.get("conclusion"), "start": j.get("started_at"),
               "end": j.get("completed_at"),
               "ran": bool(step and step.get("started_at") and step.get("conclusion") != "skipped")}
        key = (row["k"], row["n"], row["start"], row["end"], row["conclusion"])
        if key not in seen or row["attempt"] > seen[key]["attempt"]:
            row["first"] = min(row["attempt"], seen[key]["first"]) if key in seen else row["attempt"]
            seen[key] = row
        else:
            seen[key]["first"] = min(seen[key]["first"], row["attempt"])
    return list(seen.values())


def seconds(leg):
    return int((ts(leg["end"]) - ts(leg["start"])).total_seconds())


def latest(legs):
    out = {}
    for l in legs:
        if l["k"] not in out or l["attempt"] > out[l["k"]]["attempt"]:
            out[l["k"]] = l
    return out


def leg_state(legs):
    """'green', 'red' or 'resized' for the latest attempt's legs."""
    last = latest(legs)
    if {l["n"] for l in last.values()} != {LEGS} or set(last) != set(range(1, LEGS + 1)):
        return "resized", last
    return ("green" if all(l["conclusion"] == "success" for l in last.values()) else "red"), last


def is_red(leg):
    if leg["conclusion"] in ("failure", "timed_out"):
        return True
    return leg["conclusion"] == "cancelled" and seconds(leg) >= LIMIT_S - 60


# ---- Artifacts --------------------------------------------------------------------
def light_artifacts(rid):
    return [a for a in api(f"artifact list of run {rid}", regen.list_run_artifacts, rid)
            if regen.LIGHT_ARTIFACT.match(a["name"])]


def download(job):
    """One artifact zip -> <WORK>/<dest>/suite-timings.tsv; None, or why not."""
    aid, dest = job
    d = os.path.join(WORK, dest)
    os.makedirs(d, exist_ok=True)
    zpath = os.path.join(d, "a.zip")
    for attempt in range(3):
        if attempt:
            time.sleep(RETRY_SLEEP)
        budget = min(60, remaining())
        if budget <= 0:
            return "deadline"
        with open(zpath, "wb") as out:
            p = subprocess.Popen(["gh", "api", f"{API}/actions/artifacts/{aid}/zip"],
                                 stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.DEVNULL)
            CHILDREN.add(p)
            try:
                rc = p.wait(timeout=budget)
            except subprocess.TimeoutExpired:
                p.kill(); p.wait()
                rc = "timeout"
            finally:
                CHILDREN.discard(p)
        if rc == 0:
            break
    else:
        return f"artifact {aid}: gh {rc}"
    try:
        with zipfile.ZipFile(zpath) as z, z.open("suite-timings.tsv") as tf:
            data = tf.read(MAX_TSV_BYTES + 1)
    except (KeyError, zipfile.BadZipFile, OSError) as e:
        return f"artifact {aid}: not a suite-timings zip ({type(e).__name__})"
    if len(data) > MAX_TSV_BYTES:
        return f"artifact {aid}: timing file over {MAX_TSV_BYTES} bytes"
    with open(os.path.join(d, "suite-timings.tsv"), "wb") as f:
        f.write(data)
    os.unlink(zpath)
    return None


def download_all(jobs):
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        errors = [e for e in pool.map(download, jobs) if e]
    if "deadline" in errors or remaining() <= 0:
        cannot("deadline", f"downloads ran past the {DEADLINE} s internal deadline")
    if errors:
        cannot("download failure", "; ".join(errors[:3]))


def read_tsv(dest):
    with open(os.path.join(WORK, dest, "suite-timings.tsv"), encoding="utf-8", errors="replace") as f:
        return [ln.split("\t") for ln in f.read().splitlines() if ln]


def label_table(sha):
    """{label: leg} at SHA through the contents API: a run dropped from the
    queue never reaches main, so its head may not be in this checkout."""
    def read():
        o = json.loads(regen.gh(["api", f"{API}/contents/{LEGS_TSV}?ref={sha}"]))
        path = os.path.join(WORK, f"table-{sha}.tsv")
        with open(path, "wb") as f:
            f.write(base64.b64decode(o["content"]))
        table = regen.read_incumbent(path, strict=True)
        if not table:
            raise ValueError("no rows")
        return table
    return api(f"label table at {sha[:12]}", read)


def load_evidence(runs, width):
    """THE evidence loader: every clause and measure mode read its output.
    Per run, the highest unexpired artifact id of each leg name. Fills
    run['totals'] ({leg: suite ms}) and returns the list of defects. WIDTH None
    skips the completeness and stamp checks (--ratio-only)."""
    lost, jobs, have = [], [], {}
    for run in runs:
        best = {}
        for a in light_artifacts(run["id"]):
            if not a["expired"] and int(a["id"]) > best.get(a["name"], 0):
                best[a["name"]] = int(a["id"])
        want = {f"suite-timings-scripts-{k}": k + 1 for k in range(LEGS)}
        missing = sorted(set(want) - set(best), key=want.get)
        if missing:
            lost.append(f"run {run['id']}: no live artifact for {', '.join(missing)}")
            continue
        have[run["id"]] = {want[n]: f"{run['id']}/{n}" for n in want}
        jobs += [(best[n], f"{run['id']}/{n}") for n in want]
    download_all(jobs)
    for run in runs:
        if run["id"] not in have:
            continue
        run["totals"], labels = {}, set()
        for k, dest in sorted(have[run["id"]].items()):
            merged = {}
            with open(os.path.join(WORK, dest, "suite-timings.tsv"), encoding="utf-8") as f:
                api(f"timing rows of run {run['id']} leg {k}", regen.merge_tsv, f, merged, dest)
            run["totals"][k] = sum(merged.values())
            if width is None:
                continue
            where = f"run {run['id']} leg {k}"
            rows = read_tsv(dest)
            starts = [r for r in rows if r[0] == "__run_boundary_start__"]
            if not starts or rows[0][0] != "__run_boundary_start__":
                lost.append(f"{where}: no start row")
            if not rows or rows[-1][0] != "__run_boundary_end__":
                lost.append(f"{where}: no end row, the file is truncated")
            for r in starts:
                stamp = next((c for c in r[1:] if c.startswith("jobs=")), None)
                if stamp != f"jobs={width}":
                    lost.append(f"{where}: not run at width {width} ({stamp or 'unstamped'})")
            for r in rows:
                if r[0].startswith("__run_boundary"):
                    continue
                labels.add(r[0])
                v = r[2] if len(r) > 2 else ""
                if v in RED_ROWS or v.startswith("skip="):
                    lost.append(f"{where}: {r[0]} has a {v} row")
        if width is None:
            continue
        run["table"] = label_table(run["sha"])
        for what, diff in (("tabled but not timed", set(run["table"]) - labels),
                           ("timed but not tabled", labels - set(run["table"]))):
            if diff:
                lost.append(f"run {run['id']}: {len(diff)} label(s) {what}: "
                            f"{', '.join(sorted(diff)[:3])}")
    for run in runs:
        t = run.get("totals")
        if t and sum(t.values()):
            run["ratio"] = max(t.values()) / (sum(t.values()) / LEGS)
        elif t:
            lost.append(f"run {run['id']}: no timed suite")
    return lost


def git_show(rev, relpath):
    p = subprocess.run(["git", "-C", ROOT, "show", f"{rev}:{relpath}"],
                       stdin=subprocess.DEVNULL, capture_output=True)
    if p.returncode != 0:
        cannot("git show failed", f"{rev}:{relpath}")
    path = os.path.join(WORK, f"pinned-{os.path.basename(relpath)}")
    with open(path, "wb") as f:
        f.write(p.stdout)
    return path


def drift_report(runs, rev):
    """(PRICE_DRIFT_ROW labels, window ratio) from regen's own --drift-report
    against the shard tables at REV."""
    argv = [sys.executable, "-I", "-B", REGEN, "--drift-report", "--group", "light",
            "--manifest", git_show(rev, LEGS_TSV), "--durations", git_show(rev, DURATIONS_TSV)]
    for run in runs:
        argv += ["--timings-dir", os.path.join(WORK, str(run["id"]))]
    p = subprocess.run(argv, cwd=ROOT, stdin=subprocess.DEVNULL, capture_output=True, text=True)
    if p.returncode != 0:
        cannot("drift report failed", f"regen exited {p.returncode}: {p.stderr.strip()[-200:]}")
    labels = re.findall(r"(?m)^PRICE_DRIFT_ROW light (.+) \d+ \d+ \d+/\d+$", p.stdout)
    obs = [int(x) for x in re.findall(r"(?m)^LEG_OBSERVED light \d+ (\d+)$", p.stdout)]
    bound = re.search(r"(?m)^BOUND_PERFECT light (\d+)$", p.stdout)
    if not obs or not bound or not int(bound.group(1)):
        cannot("drift report failed", "no LEG_OBSERVED or BOUND_PERFECT row")
    return sorted(labels), max(obs) / int(bound.group(1))


def mean(xs):
    return sum(xs) / len(xs)


# ---- Measure mode ------------------------------------------------------------------
def usage(why):
    finish(64, f"usage ({why}): --measure (--width <n> [--tables <rev>] | --ratio-only) <run-id>...")


def measure(argv):
    width, tables, ratio_only, ids = None, "HEAD", False, []
    it = iter(argv)
    for a in it:
        if a == "--width":
            width = next(it, "")
            if not re.fullmatch(r"[1-9][0-9]*", width):
                usage("bad --width")
        elif a == "--tables":
            tables = next(it, "")
            if not re.fullmatch(r"HEAD|[0-9a-f]{40}", tables):
                usage("bad --tables")
        elif a == "--ratio-only":
            ratio_only = True
        elif re.fullmatch(r"[0-9]+", a):
            ids.append(int(a))
        else:
            usage(f"unknown argument {a!r}")
    if not ids or ratio_only == (width is not None):
        usage("give run ids and exactly one of --width and --ratio-only")
    runs, lost = [], []
    for rid in ids:
        r = get(f"run {rid}", f"{API}/actions/runs/{rid}")
        run = {"id": rid, "num": r["run_number"], "sha": r["head_sha"], "created": r["created_at"]}
        state, last = leg_state(leg_jobs(rid))
        if state == "resized" or (state == "red" and not ratio_only):
            lost.append(f"run {rid}: its {LEGS} legs are not all green")
        else:
            run["slow_k"], slow = max(last.items(), key=lambda kv: seconds(kv[1]))
            run["slow"] = seconds(slow)
            runs.append(run)
    lost += load_evidence(runs, width)
    if lost:
        finish(5, *(f"INCOMPLETE\t{x}" for x in lost))
    out = [f"RUN\t{r['id']}\t{r['num']}\t{r['sha']}\t{r['created']}\t{r['ratio']:.6f}\t"
           f"{r['slow']}\t{r['slow_k']}\tjobs={width or 'any'}" for r in runs]
    out += [f"MEAN_RATIO\t{mean([r['ratio'] for r in runs]):.6f}",
            f"P50_S\t{nearest_rank_median([r['slow'] for r in runs])}"]
    if not ratio_only:
        labels, window_ratio = drift_report(runs, tables)
        out.append(f"WINDOW_RATIO\t{window_ratio:.6f}")
        out.append(f"DRIFT_LABELS\t{len(labels)}")
        out += [f"DRIFT\t{l}" for l in labels]
    finish(0, *out)


# ---- Verdict mode --------------------------------------------------------------------
RESUME = ("Resume prompt: /soleur:go #14252 AC4 probe reported the result above; "
          "follow its remedy.")


def remedy_fail(triage):
    out = []
    if triage:
        out.append("Remedy, triage first: one red leg does not trace to a known flake. Read its "
                   "log and decide whether running two suites at once caused it.")
    out += ["If serial runs stay clean where these did not: open a PR that deletes only the SOLEUR_TEST_JOBS line "
            "from the test-scripts job in ci.yml. Do not revert the PR-B commit; that would delete "
            "this probe while #14252 still names it. Record the outcome on #14252, then remove its "
            "follow-through label.",
            "Otherwise: record the evidence and clauses (a) to (c) on #14252, remove the "
            "follow-through label, then close it. Closing with the label on reopens it.", RESUME]
    return out


def remedy_lost():
    return ["Remedy: this window cannot be completed by waiting. Judge clauses (a) to (d) by hand "
            "from the runs above, or from --measure --width 2 on five later green merge_group runs, "
            "and record the result on #14252. A leg stamped jobs=1 means ci.yml fell back to serial: "
            "fix that first. End by removing the follow-through label.", RESUME]


def trace(red):
    """Why RED does not trace to a frozen flake row, or None when it does."""
    leg, rid = red["leg"], red["run"]["id"]
    if leg["conclusion"] == "cancelled":
        return "cancelled at the job's time limit"
    name = f"suite-timings-scripts-{leg['k'] - 1}"
    aid = None
    for a in light_artifacts(rid):
        if a["name"] != name or a["expired"]:
            continue
        created = get(f"artifact {a['id']}", f"{API}/actions/artifacts/{a['id']}").get("created_at")
        if created and ts(leg["start"]) <= ts(created) <= ts(leg["end"]):
            aid = int(a["id"])
    if aid is None:
        return "its timing artifact is gone"
    dest = f"red/{rid}-{leg['k']}-{aid}"
    download_all([(aid, dest)])
    bad = [(r[0], r[2]) for r in read_tsv(dest) if len(r) > 2 and r[2] in RED_ROWS]
    if not any(v == "FAIL" for _l, v in bad):
        return "no FAIL row names a suite"
    for l, v in bad:
        if v != "FAIL" or l not in FLAKES:
            return f"{l} ({v}) is not in the frozen flake table"
        i = get(f"issue {FLAKES[l]}", f"{API}/issues/{FLAKES[l]}")
        if i.get("state") != "open" and not (i.get("closed_at") and ts(i["closed_at"]) > ts(leg["end"])):
            return f"{l}: issue #{FLAKES[l]} was already closed"
    red["suites"] = ", ".join(f"{l} #{FLAKES[l]}" for l, _v in bad)
    return None


def verdict():
    global LATE
    merged = get(f"PR {PR}", f"{API}/pulls/{PR}").get("merged_at")
    if not merged:
        finish(2, f"NOT YET: PR #{PR} is not merged.")
    now_s = os.environ.get("SOLEUR_W2RD_NOW")
    now = ts(now_s) if now_s else datetime.datetime.now(datetime.timezone.utc)
    LATE = now >= ts(merged) + datetime.timedelta(days=LATE_DAYS)
    if not (len(BASELINE_RUNS) >= 5 and BASELINE_MEAN_RATIO and BASELINE_P50_S and BASELINE_SHA):
        cannot("empty baseline", "the serial baseline constants are not filled in")

    listed = pages("merge_group run list", f"{API}/actions/workflows/ci.yml/runs?event=merge_group"
                   f"&created=%3E{merged}", "workflow_runs")
    walk = sorted({r["id"]: r for r in listed if ts(r["created_at"]) > ts(merged)}.values(),
                  key=lambda r: (r["created_at"], r["id"]))
    green, reds, lost, info = [], [], [], []
    for r in walk:
        run = {"id": r["id"], "num": r["run_number"], "sha": r["head_sha"]}
        if r["status"] != "completed":
            info.append(f"run {run['id']} has not completed; the walk stops there")
            break
        legs = leg_jobs(run["id"])
        if not legs:
            continue
        for l in sorted(legs, key=lambda l: (l["first"], l["k"])):
            if not is_red(l):
                continue
            if l["ran"]:
                reds.append({"run": run, "leg": l})
            else:
                info.append(f"run {run['id']} leg {l['k']} attempt {l['first']}: "
                            f"{l['conclusion']}, but its test step never started; not counted")
        if r["conclusion"] == "cancelled":
            continue
        state, last = leg_state(legs)
        if state == "resized":
            lost.append(f"run {run['id']}: its legs are not the {LEGS} that ci.yml declares here")
        elif state == "green":
            run["slow"] = max(seconds(l) for l in last.values())
            green.append(run)
            if len(green) == WINDOW:
                break

    untraced = 0
    for red in reds:
        why = trace(red)
        untraced += why is not None
        red["why"] = f"UNTRACED, {why}" if why else f"traced to {red['suites']}"
    lost += load_evidence(green, WIDTH)

    full = len(green) == WINDOW
    clause = {c: ("n/a", f"needs {WINDOW} complete runs") for c in "abc"}
    if full:
        p50 = nearest_rank_median([r["slow"] for r in green])
        cap = SPEED_FACTOR * BASELINE_P50_S
        clause["c"] = ("PASS" if p50 <= cap else "FAIL",
                       f"slowest-leg p50 {p50} s, limit {cap:.0f} s (0.85 x {BASELINE_P50_S})")
    if full and not lost:
        labels, _window_ratio = drift_report(green, BASELINE_SHA)
        new = sorted(set(labels) - set(BASELINE_DRIFT_LABELS))
        clause["a"] = ("FAIL" if new else "PASS", f"{len(new)} new PRICE_DRIFT_ROW label(s)"
                       + (f": {', '.join(new[:5])}" if new else ""))
        ratio, limit = mean([r["ratio"] for r in green]), BASELINE_MEAN_RATIO + RATIO_SLACK
        clause["b"] = ("PASS" if ratio <= limit + 1e-9 else "FAIL",
                       f"mean balance ratio {ratio:.3f}, limit {limit:.3f}")
        pinned = regen.read_incumbent(os.path.join(WORK, "pinned-suite-shard-legs.tsv"))
        moved = pinned != green[-1]["table"]
        info.append(f"suite-shard-legs.tsv {'changed' if moved else 'is unchanged'} since the "
                    f"baseline pin {BASELINE_SHA[:12]}")
    n = len(reds)
    clause["d"] = ("FAIL" if untraced or n > 1 else "PASS",
                   f"{n} red leg{'' if n == 1 else 's'} over all attempts, {untraced} untraced")

    failed = [c for c in "abcd" if clause[c][0] == "FAIL"]
    for c in "abcd":
        print(f"clause ({c}) {clause[c][0]}: {clause[c][1]}")
    for ln in info[:20]:
        print(f"info: {ln}")
    print(f"info: baseline is {len(BASELINE_RUNS)} serial runs; its newest 5 read "
          f"{BASELINE_NEWEST5 or 'n/a'}")
    tail = [f"  run {r['id']} (run_number {r['num']}): slowest leg {r['slow']} s"
            + (f", ratio {r['ratio']:.3f}" if "ratio" in r else "") for r in green]
    tail += [f"  red: run {x['run']['id']} leg {x['leg']['k']} attempt {x['leg']['first']}: "
             f"{x['why'][:200]}" for x in reds[:4]]
    tail += [f"  evidence: {x[:200]}" for x in lost[:5]]

    if failed:
        finish(1, "FAIL: two suites at a time did not hold on merge_group, clause "
               + ", ".join(f"({c})" for c in failed) + ".", *tail,
               *remedy_fail(triage=failed == ["d"] and n == 1))
    if lost:
        finish(5, f"ACTION REQUIRED: the evidence of the fixed window is incomplete "
               f"({len(lost)} defect(s)).", *tail, *remedy_lost())
    if not full:
        head = f"{len(green)}/{WINDOW} green runs since the merge at {merged}"
        if LATE:
            finish(5, f"ACTION REQUIRED: {head}, {LATE_DAYS} days or more after it.", *tail,
                   *remedy_lost())
        finish(2, f"NOT YET: {head}.", *tail)
    finish(0, f"PASS: the first {WINDOW} green merge_group runs after PR #{PR} ran two suites at a "
           f"time and meet clauses (a) to (d).", *tail)


signal.alarm(DEADLINE)
if MEASURE:
    measure(ARGS[1:])
elif ARGS:
    usage(f"unknown argument {ARGS[0]!r}")
else:
    verdict()
PY
)"

exec python3 -I -B -c "$PY_SRC" "$ROOT" "$REGEN" "$@"
