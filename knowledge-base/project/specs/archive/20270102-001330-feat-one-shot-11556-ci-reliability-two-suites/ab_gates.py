#!/usr/bin/env python3
"""Gates for the #14252 trial: one against two suites at a time, 13 light + 2 heavy legs. Frozen with the PR head.

  ab_gates.py run <run-id>         what one run measures
  ab_gates.py gates <ledger.json>  the four gates, on a partial or a complete series
  ab_gates.py selftest

Ledger, runs in the order they were dispatched:
  {"frozen": "<sha>", "w1": "<sha>", "ended": false,
   "runs": [{"id": 1, "arm": 1, "pair": 1, "reds": [{"job": "test-scripts (4/13)", "suite": "x", "signature": "T4g",
                                                    "tabled": false, "prestep": false}]}]}
A run with reds is discarded. Its red jobs are read from GitHub and must match the declared ones; suite and signature come from
the log. `tabled`: this suite with this signature is in the frozen flake table. `prestep`: the job died before its test step.
A dead runner has the suite "-". `ended`: no further run will start (hard stop, or a stop that the rules ask for).
Exit: 0 PASS, 1 FAIL, 3 NO VERDICT, 4 go on, 2 not measured.
"""
import json, os, re, subprocess, sys, tempfile
from datetime import datetime

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = subprocess.run(["git", "rev-parse", "--show-toplevel"], cwd=HERE, capture_output=True, text=True, check=True).stdout.strip()
REPO = "jikig-ai/soleur"
GEN = os.path.join(ROOT, "scripts/regenerate-shard-manifest.py")
LEGS = {"scripts": 13, "scripts-heavy": 2}
PAIRS, CUT, MIN_POSITIVE, BALANCE = 8, 0.15, 7, 0.15


def die(why):
    print(f"NOT MEASURED: {why}")
    sys.exit(2)


def sh(*argv):
    p = subprocess.run(argv, cwd=ROOT, stdin=subprocess.DEVNULL, capture_output=True, text=True)
    if p.returncode != 0:
        die(f"{' '.join(argv[:4])}: exit {p.returncode}: {p.stderr.strip()[-300:]}")
    return p.stdout


# ---- the rules ----------------------------------------------------------------------------------------------------

def gate1(pairs, ended=False):
    """pairs = [(longest job in s at width 1, at width 2)]."""
    r = [(a - b) / a for a, b in pairs]
    low, flat = sum(x < CUT for x in r), sum(x <= 0 for x in r)
    detail = f"{len(r)} of {PAIRS} pairs, cuts [{', '.join(f'{x:.3f}' for x in r)}]"
    if flat > PAIRS - MIN_POSITIVE:
        return "FAIL", f"{detail}; {flat} pairs are not positive"
    if low >= 4:
        return "FAIL", f"{detail}; {low} cuts are below {CUT:.0%}, so the median is too"
    if len(r) < PAIRS:
        return ("NO VERDICT" if ended else "GO ON"), detail
    return "PASS", f"{detail}; median (4th smallest) {sorted(r)[3]:.3f}, {len(r) - flat} positive"


def light(job):
    return job.startswith("test-scripts (")


def gate2(runs):
    """runs = [(arm, [red, ...])] of the discarded runs, in order. The first rule that stops the series decides."""
    used = pre = 0
    w2_used, seen, serial = False, set(), set()
    for arm, reds in runs:
        at = f"width {arm}: " + ", ".join(f"{r['job']} {r.get('suite', '-')}" for r in reds)
        spent = "FAIL" if w2_used else "NO VERDICT"
        real = [r for r in reds if not r.get("prestep")]
        if not real:
            pre += 1
            if pre > 2:
                return spent, f"third job that died before its test step: {at}"
            continue
        strict = [r for r in real if arm == 2 and light(r["job"])]
        if strict:
            known = all(r.get("tabled") or (r.get("suite", "-"), r.get("signature")) in serial for r in strict)
            if w2_used or not known:
                return "FAIL", ("second" if w2_used else "unknown") + f" red in a light leg at width 2: {at}"
        plain = {r.get("suite", "-") for r in real if r not in strict} - {"-"}
        if plain & seen:
            return "NO VERDICT", f"the same suite went red twice, the head is broken: {at}"
        seen |= plain
        if arm == 1:
            serial |= {(r.get("suite", "-"), r.get("signature")) for r in real if light(r["job"]) and r.get("suite", "-") != "-"}
        used += 1
        if used > 3:
            return spent, f"more than 3 replacements: {at}"
        w2_used = w2_used or bool(strict)
    return "PASS", f"{used} of 3 replacements and {pre} of 2 pre-step replacements used"


def gate3(one, two):
    """one, two = {"ratios": [per run], "drift": [price-drift labels]}."""
    mean = lambda xs: sum(xs) / len(xs)
    a, b = mean(one["ratios"]), mean(two["ratios"])
    new = sorted(set(two["drift"]) - set(one["drift"]))
    detail = f"mean ratio {a:.3f} -> {b:.3f}, change {b - a:+.3f} (limit {BALANCE}); new price-drift labels: {', '.join(new) or 'none'}"
    return ("PASS" if b - a <= BALANCE + 1e-9 and not new else "FAIL"), detail


def result(states, ended):
    if "FAIL" in states:
        return 1
    if "NO VERDICT" in states or (ended and "GO ON" in states):
        return 3
    return 4 if "GO ON" in states else 0


# ---- what a run measures ------------------------------------------------------------------------------------------

def needed_jobs(rev):
    import yaml
    return yaml.safe_load(sh("git", "show", f"{rev}:.github/workflows/ci.yml"))["jobs"]["test"]["needs"]


def table(rev, group):
    name = "suite-shard-legs-heavy.tsv" if group == "scripts-heavy" else "suite-shard-legs.tsv"
    rows = [l.split("\t") for l in sh("git", "show", f"{rev}:scripts/{name}").splitlines() if l and not l.startswith("#")]
    return {label: int(leg) for label, leg in rows}


def load(rid, rev, cache):
    """Jobs, longest job, per-leg suite time and width stamps of one run. `defects` is what gate 4 reports."""
    run = json.loads(sh("gh", "api", f"repos/{REPO}/actions/runs/{rid}"))
    if run["status"] != "completed":
        die(f"run {rid} is {run['status']}")
    if run["run_attempt"] != 1:
        die(f"run {rid} was re-run; the rules ask for a fresh dispatch")
    pages = json.loads(sh("gh", "api", "--paginate", "--slurp", f"repos/{REPO}/actions/runs/{rid}/jobs?per_page=100"))
    needs = set(needed_jobs(rev))
    jobs = {j["name"]: j for p in pages for j in p["jobs"] if j["name"].split(" (")[0] in needs}
    ts = lambda s: datetime.fromisoformat(s.replace("Z", "+00:00"))
    secs = {n: int((ts(j["completed_at"]) - ts(j["started_at"])).total_seconds()) for n, j in jobs.items() if j["conclusion"] != "skipped"}
    out = {"id": rid, "sha": run["head_sha"], "event": run["event"], "defects": [], "totals": {}, "stamps": {},
           "state": {n: "skipped" if j["conclusion"] == "skipped" else "ran" for n, j in jobs.items()},
           "reds": sorted(n for n, j in jobs.items() if j["conclusion"] not in ("success", "skipped"))}
    missing = needs - {n.split(" (")[0] for n in jobs}
    if missing or not secs:
        die(f"run {rid}: no job for {sorted(missing)}")
    out["job"], out["slow"] = max(secs.items(), key=lambda kv: kv[1])
    if out["reds"]:
        return out
    d = os.path.join(cache, str(rid))
    if not os.path.isdir(d):
        sh("gh", "run", "download", str(rid), "-R", REPO, "-p", "suite-timings-scripts*", "-D", d)
    for group, n in LEGS.items():
        want = table(rev, group)
        for k in range(n):
            where, path = f"run {rid} {group} leg {k + 1}", os.path.join(d, f"suite-timings-{group}-{k}", "suite-timings.tsv")
            if not os.path.isfile(path):
                out["defects"].append(f"{where}: no timing file")
                continue
            rows = [l.split("\t") for l in open(path, encoding="utf-8", errors="replace").read().splitlines() if l]
            if not rows or rows[0][0] != "__run_boundary_start__" or rows[-1][0] != "__run_boundary_end__":
                out["defects"].append(f"{where}: timing file is not complete")
                continue
            stamp = next((c[5:] for c in rows[0] if c.startswith("jobs=")), "none")
            suites = {r[0]: r for r in rows if not r[0].startswith("__run_boundary")}
            bad = [l for l, r in suites.items() if len(r) > 2 and (r[2] in ("FAIL", "KILLED", "TRIPWIRE") or r[2].startswith("skip="))]
            own = {l for l, leg in want.items() if leg == k + 1}
            if bad or set(suites) != own:
                out["defects"].append(f"{where}: {len(bad)} suites did not pass, {len(set(suites) ^ own)} differ from the shard table")
            out["stamps"].setdefault(group, set()).add(stamp)
            if group == "scripts":
                out["totals"][k + 1] = sum(int(r[1]) for r in suites.values())
    if len(out["totals"]) == LEGS["scripts"]:
        out["ratio"] = max(out["totals"].values()) / (sum(out["totals"].values()) / LEGS["scripts"])
    return out


def drift(rev, ids, cache):
    """Price-drift labels of the light group, from the generator's own report."""
    with tempfile.TemporaryDirectory() as tmp:
        argv = [sys.executable, "-I", "-B", GEN, "--drift-report", "--group", "light"]
        for flag, name in (("--manifest", "suite-shard-legs.tsv"), ("--durations", "suite-durations.tsv")):
            path = os.path.join(tmp, name)
            with open(path, "w", encoding="utf-8") as f:
                f.write(sh("git", "show", f"{rev}:scripts/{name}"))
            argv += [flag, path]
        for i in ids:
            argv += ["--timings-dir", os.path.join(cache, str(i))]
        report = sh(*argv)
    if "LEG_OBSERVED light" not in report:
        die("the drift report has no LEG_OBSERVED row")
    return re.findall(r"(?m)^PRICE_DRIFT_ROW light (.+) \d+ \d+ \d+/\d+$", report)


def gates(path, cache):
    led = json.load(open(path, encoding="utf-8"))
    frozen, w1, ended = led["frozen"], led["w1"], led.get("ended", False)
    diff = sh("git", "diff", "--numstat", frozen, w1).split()
    if diff != ["0", "1", ".github/workflows/ci.yml"]:
        die(f"the width-1 tip is not the frozen head minus one line: {diff}")
    good, discarded, defects, slots = {}, [], [], {}
    for r in led["runs"]:
        m = load(r["id"], frozen, cache)
        if m["sha"] != (frozen if r["arm"] == 2 else w1) or m["event"] != "workflow_dispatch":
            die(f"run {r['id']} is not a dispatch on its arm's commit")
        declared = sorted(x["job"] for x in r.get("reds", []))
        if m["reds"] != declared:
            die(f"run {r['id']}: red jobs {m['reds']}, declared {declared}")
        if declared:
            discarded.append((r["arm"], r["reds"]))
            continue
        if (r["arm"], r["pair"]) in good:
            die(f"two green runs for width {r['arm']}, pair {r['pair']}")
        good[r["arm"], r["pair"]] = m
        defects += m["defects"]
        for group, want in (("scripts", str(r["arm"])), ("scripts-heavy", "1")):
            if m["stamps"].get(group) != {want}:
                defects.append(f"run {r['id']}: {group} stamped {sorted(m['stamps'].get(group, []))}, expected {want}")
        slots[r["id"]] = m["state"]
    if len({json.dumps(s, sort_keys=True) for s in slots.values()}) > 1:
        defects.append("the runs did not all have the same jobs")
    pairs = sorted(p for a, p in good if a == 1 and (2, p) in good)
    print("| Pair | Width 1 | Longest job (s) | Ratio | Width 2 | Longest job (s) | Ratio | Cut |\n|---|---|---|---|---|---|---|---|")
    for p in pairs:
        a, b = good[1, p], good[2, p]
        print(f"| {p} | {a['id']} | {a['slow']} `{a['job']}` | {a.get('ratio', 0):.3f} | {b['id']} | {b['slow']} `{b['job']}` | "
              f"{b.get('ratio', 0):.3f} | {(a['slow'] - b['slow']) / a['slow']:.1%} |")
    out = {"1 speed": gate1([(good[1, p]["slow"], good[2, p]["slow"]) for p in pairs], ended), "2 reliability": gate2(discarded)}
    out["4 completeness"] = ("FAIL", "; ".join(defects[:5])) if defects else ("PASS", f"{len(good)} runs, 13 light and 2 heavy files each")
    if defects or not pairs:
        out["3 balance"] = ("GO ON", "needs complete pairs")
    else:
        side = lambda a: {"ratios": [good[a, p]["ratio"] for p in pairs], "drift": drift(frozen, [good[a, p]["id"] for p in pairs], cache)}
        state, detail = gate3(side(1), side(2))
        # Balance is judged on the complete series; before that it is information.
        out["3 balance"] = (state if len(pairs) == PAIRS else "GO ON", detail)
    print("\n| Gate | Result | Measured |\n|---|---|---|")
    for g in sorted(out):
        print(f"| {g} | {out[g][0]} | {out[g][1]} |")
    rc = result([s for s, _ in out.values()], ended)
    print("\nRESULT: " + {0: "PASS", 1: "FAIL", 3: "NO VERDICT", 4: "go on"}[rc])
    sys.exit(rc)


def selftest():
    n = 0

    def eq(got, want):
        nonlocal n
        n += 1
        if got != want:
            sys.exit(f"SELFTEST FAIL, check {n}: {got!r} != {want!r}")

    p = lambda *cuts: [(1000, round(1000 * (1 - c))) for c in cuts]
    eq(gate1(p(.15, .15, .15, .15, .2, .2, .2, -.1))[0], "PASS")    # one pair may be negative
    eq(gate1(p(.0, .01, .14, .15, .2, .2, .2, .2))[0], "PASS")      # 4th smallest exactly 15%, 7 positive
    eq(gate1(p(.01, .01, .14, .14, .2, .2, .2, .2))[0], "FAIL")     # 4th smallest 14%
    eq(gate1(p(-.1, .0, .2, .2, .2, .2, .2, .2))[0], "FAIL")        # two pairs not positive
    eq(gate1(p(.3, -.1, -.1))[0], "FAIL")                           # early stop: second pair that is not positive
    eq(gate1(p(.1, .1, .1, .1))[0], "FAIL")                         # early stop: fourth cut below 15%
    eq(gate1(p(.1, .1, .1, .3))[0], "GO ON")
    eq(gate1(p(.5, .5, .5, .5, .5, .5, .5))[0], "GO ON")            # no early success
    eq(gate1(p(.5, .5, .5), ended=True)[0], "NO VERDICT")
    eq(gate1(p(.3, -.1, -.1), ended=True)[0], "FAIL")
    R = lambda arm, job, suite="s", sig="x", **k: (arm, [{"job": job, "suite": suite, "signature": sig, **k}])
    L, H, B = "test-scripts (4/13)", "test-scripts-heavy (1/2)", "test-bun"
    eq(gate2([])[0], "PASS")
    eq(gate2([R(1, L)])[0], "PASS")                                 # a red in a serial run is replaceable, tabled or not
    eq(gate2([R(2, B), R(2, H, "t"), R(1, B, "u")])[0], "PASS")     # outside the light legs, either arm
    eq(gate2([R(1, B, "-"), R(2, B, "-")])[0], "PASS")              # lost runners carry no suite
    eq(gate2([R(2, L)])[0], "FAIL")                                 # unknown red at width 2
    eq(gate2([R(2, L, "-", None)])[0], "FAIL")                      # lost runner in a light leg at width 2
    eq(gate2([R(2, L, tabled=True)])[0], "PASS")
    eq(gate2([R(1, L), R(2, L)])[0], "PASS")                        # seen in the serial arm with this signature
    eq(gate2([R(1, L), R(2, L, sig="y")])[0], "FAIL")               # same suite, other signature
    eq(gate2([R(1, H), R(2, L)])[0], "FAIL")                        # seen only in a heavy leg
    eq(gate2([R(2, L, tabled=True), R(2, L, "t", tabled=True)])[0], "FAIL")
    eq(gate2([(2, R(2, B)[1] + R(2, L, "t")[1])])[0], "FAIL")       # both kinds in one run: the stricter rule
    eq(gate2([R(1, L), R(1, L)])[0], "NO VERDICT")                  # same suite twice
    eq(gate2([R(1, L, s) for s in "abc"])[0], "PASS")
    eq(gate2([R(1, L, s) for s in "abcd"])[0], "NO VERDICT")
    eq(gate2([R(2, L, "t", tabled=True)] + [R(1, L, s) for s in "abc"])[0], "FAIL")
    eq(gate2([R(1, L, prestep=True), R(2, L, prestep=True)])[0], "PASS")
    eq(gate2([R(2, L, prestep=True)] * 3)[0], "NO VERDICT")
    eq(gate2([R(2, L, "t", tabled=True)] + [R(1, B, prestep=True)] * 3)[0], "FAIL")
    m = lambda mean, *labels: {"ratios": [mean], "drift": list(labels)}
    eq(gate3(m(1.5), m(1.65))[0], "PASS")
    eq(gate3(m(1.5), m(1.651))[0], "FAIL")
    eq(gate3(m(1.5, "a"), m(1.4, "a"))[0], "PASS")
    eq(gate3(m(1.5), m(1.4, "a"))[0], "FAIL")
    eq([result(s, e) for s, e in ((["PASS"] * 4, False), (["PASS", "GO ON"], False), (["PASS", "GO ON"], True),
                                  (["GO ON", "NO VERDICT"], False), (["NO VERDICT", "FAIL"], False))], [0, 4, 3, 3, 1])
    print(f"SELFTEST PASS: {n} checks")


if __name__ == "__main__":
    cmd, rest = (sys.argv[1:2] or [""])[0], sys.argv[2:]
    cache = os.environ.get("AB_CACHE") or tempfile.mkdtemp(prefix="ab-gates-")
    if cmd == "selftest":
        selftest()
    elif cmd == "run" and len(rest) == 1 and rest[0].isdigit():
        m = load(int(rest[0]), "HEAD", cache)
        print(json.dumps({k: m[k] for k in ("id", "sha", "event", "slow", "job", "reds", "defects", "totals")} | {
            "ratio": round(m.get("ratio", 0), 3), "stamps": {g: sorted(s) for g, s in m["stamps"].items()}}, indent=1))
    elif cmd == "gates" and len(rest) == 1:
        gates(rest[0], cache)
    else:
        sys.exit(__doc__)
