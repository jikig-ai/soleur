#!/usr/bin/env python3
"""Gate arithmetic for the #14252 W=1 vs W=2 series. Frozen with the PR head.

Every statistic comes from the AC4 probe's --measure mode, so the series and the
post-merge check share one implementation. This file only compares numbers.

  ab_gates.py ratio <run-id>...            mean per-run balance ratio, no completeness check
  ab_gates.py gates --frozen <sha> --w1-sha <sha> --pair <w1>:<w2>... [--red <arm>:<pair>:<kind>:<suite>]...
                                           the four gates; --red in the order the reds happened
  ab_gates.py selftest

--red kinds: prestep (red before the test step), lost (runner lost during it), tabled (every red
suite is in the frozen flake table), other (anything else, including a cancelled W=2 leg).
Exit: 0 all gates PASS, 1 a gate FAILs, 3 NO VERDICT, 4 extend by exactly 3 pairs, 2 not measured.
"""
import math, os, re, subprocess, sys

ROOT = subprocess.run(["git", "rev-parse", "--show-toplevel"], cwd=os.path.dirname(os.path.abspath(__file__)),
                      capture_output=True, text=True, check=True).stdout.strip()
PROBE = os.path.join(ROOT, "scripts/followthroughs/w2-rollout-drift-14252.sh")


def median(xs):  # nearest rank
    return sorted(xs)[math.ceil(len(xs) / 2) - 1]


def gate1(pairs, stopped=False):
    """pairs = [(slowest W=1 leg s, slowest W=2 leg s)]. -> (state, detail)"""
    r = [(a - b) / a for a, b in pairs]
    n, k = len(r), sum(x > 0 for x in r)
    if n not in (5, 8):
        dead = stopped and n < 5 and (n - k >= 2 or sum(x < 0.10 for x in r) >= 3)
        return ("FAIL" if dead else "NO VERDICT"), f"n={n}, " + ("already unreachable" if dead else "series not complete")
    m = median(r)
    detail = f"n={n}, median cut {m:.3f}, {k} of {n} positive, r = [{', '.join(f'{x:.3f}' for x in r)}]"
    if m >= 0.15 and k >= (5 if n == 5 else 7):
        return "PASS", detail
    if n == 5 and m >= 0.10 and k >= 4:
        return "EXTEND", detail
    return "FAIL", detail


def gate2(reds):
    """reds = [(arm, pair, kind, suite)] in order. The first rule that stops the series decides."""
    free = tabled = 0
    slot, w2_suites, w2_retry = {}, set(), False
    for arm, pair, kind, suite in reds:
        at = f"{arm} pair {pair} ({kind}, {suite})"
        if kind == "prestep" or (kind == "lost" and arm == "W1"):
            free += 1
            if free > 2:
                return "NO VERDICT", f"third re-dispatch without a test result: {at}"
            continue
        if kind != "tabled":
            return ("FAIL" if arm == "W2" else "NO VERDICT"), f"red outside the retry rules: {at}"
        if arm == "W2" and suite in w2_suites:
            return "FAIL", f"the same suite went red twice at W=2: {at}"
        slot[(arm, pair)] = slot.get((arm, pair), 0) + 1
        tabled += 1
        if slot[(arm, pair)] > 1 or tabled > 2:
            return ("FAIL" if arm == "W2" and w2_retry else "NO VERDICT"), f"retry budget spent: {at}"
        if arm == "W2":
            w2_suites.add(suite)
            w2_retry = True
    return "PASS", f"{len(reds)} discarded run(s), {tabled} of 2 retries used"


def gate3(m1, m2):
    d = m2["mean"] - m1["mean"]
    new = sorted(set(m2["drift"]) - set(m1["drift"]))
    detail = (f"mean ratio {m1['mean']:.3f} -> {m2['mean']:.3f}, change {d:+.3f} (limit 0.15); new price-drift labels: "
              + (", ".join(new) or "none"))
    return ("PASS" if d <= 0.15 + 1e-9 and not new else "FAIL"), detail


def measure(*args):
    p = subprocess.run(["bash", PROBE, "--measure", *args], capture_output=True, text=True)
    rows = [l.split("\t") for l in p.stdout.splitlines()]
    if p.returncode == 5:
        return {"incomplete": ["\t".join(r[1:]) for r in rows if r[0] == "INCOMPLETE"]}
    if p.returncode != 0:
        print(p.stdout + p.stderr, file=sys.stderr)
        print(f"NOT MEASURED: --measure exited {p.returncode}")
        sys.exit(2)
    one = {r[0]: r[1] for r in rows if len(r) == 2}
    return {"runs": {int(r[1]): {"sha": r[3], "slow": int(r[6])} for r in rows if r[0] == "RUN"},
            "mean": float(one["MEAN_RATIO"]), "p50": int(one["P50_S"]),
            "window": float(one.get("WINDOW_RATIO", "nan")),
            "drift": [r[1] for r in rows if r[0] == "DRIFT"], "raw": p.stdout}


def gates(argv):
    opt = {"--frozen": [], "--w1-sha": [], "--pair": [], "--red": []}
    it = iter(argv)
    for a in it:
        opt[a].append(next(it))
    frozen, w1_sha = opt["--frozen"][0], opt["--w1-sha"][0]
    pairs = [tuple(map(int, p.split(":"))) for p in opt["--pair"]]
    reds = [tuple(r.split(":", 3)) for r in opt["--red"]]
    diff = subprocess.run(["git", "diff", "--numstat", frozen, w1_sha], cwd=ROOT, capture_output=True, text=True, check=True)
    if diff.stdout.split() != ["0", "1", ".github/workflows/ci.yml"]:
        sys.exit(f"NOT MEASURED: the W=1 tip is not the frozen head minus one line: {diff.stdout!r}")
    ids1, ids2 = [str(a) for a, _ in pairs], [str(b) for _, b in pairs]
    m1 = measure("--width", "1", "--tables", frozen, *ids1)
    m2 = measure("--width", "2", "--tables", frozen, *ids2)
    out = {"2 reliability": gate2(reds)}
    bad = m1.get("incomplete", []) + m2.get("incomplete", [])
    if bad:
        out["4 completeness"] = ("FAIL", "; ".join(bad[:5]))
        out["1 speed"] = out["3 balance"] = ("n/a", "needs complete runs")
    else:
        off = [i for i, r in m1["runs"].items() if r["sha"] != w1_sha] + [i for i, r in m2["runs"].items() if r["sha"] != frozen]
        if off:
            sys.exit(f"NOT MEASURED: runs not on their arm's SHA: {off}")
        print(m1["raw"] + m2["raw"])
        print(f"information only, Q2 window ratio: {m1['window']:.3f} -> {m2['window']:.3f}\n")
        stopped = out["2 reliability"][0] != "PASS"
        out["1 speed"] = gate1([(m1["runs"][a]["slow"], m2["runs"][b]["slow"]) for a, b in pairs], stopped)
        out["3 balance"] = gate3(m1, m2)
        out["4 completeness"] = ("PASS", f"{len(ids1) + len(ids2)} runs, 12 complete files each, stamped with their arm's width")
    print("| Gate | Result | Measured |\n|---|---|---|")
    for g in sorted(out):
        print(f"| {g} | {out[g][0]} | {out[g][1]} |")
    states = [s for s, _ in out.values()]
    rc = 1 if "FAIL" in states else 3 if "NO VERDICT" in states else 4 if "EXTEND" in states else 0
    print(f"\nRESULT: {({0: 'all four gates PASS', 1: 'a gate FAILs', 3: 'NO VERDICT', 4: 'run exactly 3 more pairs'})[rc]}")
    sys.exit(rc)


def selftest():
    eq = lambda got, want: got == want or sys.exit(f"SELFTEST FAIL: {got!r} != {want!r}")
    p = lambda *cuts: [(1000, round(1000 * (1 - c))) for c in cuts]
    eq(gate1(p(.15, .15, .15, .01, .3))[0], "PASS")
    eq(gate1(p(.149, .149, .149, .01, .3))[0], "EXTEND")
    eq(gate1(p(.2, .2, .2, -.01, .3))[0], "EXTEND")
    eq(gate1(p(.2, .2, .2, 0, 0))[0], "FAIL")
    eq(gate1(p(.099, .099, .099, .3, .3))[0], "FAIL")
    eq(gate1(p(.15, .15, .15, .15, .2, .2, .2, -.1))[0], "PASS")
    eq(gate1(p(.15, .15, .15, .15, .2, .2, -.1, -.1))[0], "FAIL")
    eq(gate1(p(.14, .14, .14, .14, .2, .2, .2, .2))[0], "FAIL")
    eq(gate1(p(.2, .2, .2))[0], "NO VERDICT")
    eq(gate1(p(-.1, -.1, .2), True)[0], "FAIL")
    eq(gate1(p(.2, .2, .2), True)[0], "NO VERDICT")
    T = lambda arm, pair, suite="s": (arm, pair, "tabled", suite)
    eq(gate2([])[0], "PASS")
    eq(gate2([T("W1", 1), T("W2", 1)])[0], "PASS")
    eq(gate2([T("W1", 1), T("W1", 1)])[0], "NO VERDICT")
    eq(gate2([T("W2", 1, "a"), T("W2", 1, "b")])[0], "FAIL")
    eq(gate2([T("W2", 1, "a"), T("W2", 3, "a")])[0], "FAIL")
    eq(gate2([T("W1", 1), T("W1", 2), T("W2", 3)])[0], "NO VERDICT")
    eq(gate2([T("W1", 1), T("W2", 2, "a"), T("W2", 3, "b")])[0], "FAIL")
    eq(gate2([("W2", 1, "other", "x")])[0], "FAIL")
    eq(gate2([("W1", 1, "other", "x")])[0], "NO VERDICT")
    eq(gate2([("W2", 1, "lost", "-")])[0], "FAIL")
    eq(gate2([("W1", 1, "lost", "-"), ("W2", 2, "prestep", "-")])[0], "PASS")
    eq(gate2([("W1", 1, "lost", "-")] * 3)[0], "NO VERDICT")
    m = lambda mean, *drift: {"mean": mean, "drift": list(drift)}
    eq(gate3(m(1.5), m(1.65))[0], "PASS")
    eq(gate3(m(1.5), m(1.651))[0], "FAIL")
    eq(gate3(m(1.5, "a"), m(1.4, "a"))[0], "PASS")
    eq(gate3(m(1.5), m(1.4, "a"))[0], "FAIL")
    print("SELFTEST PASS: 27 checks")


if __name__ == "__main__":
    cmd, rest = (sys.argv[1:2] or [""])[0], sys.argv[2:]
    if cmd == "selftest":
        selftest()
    elif cmd == "ratio" and rest and all(re.fullmatch(r"[0-9]+", x) for x in rest):
        print(f"{measure('--ratio-only', *rest)['mean']:.3f}")
    elif cmd == "gates":
        gates(rest)
    else:
        sys.exit(__doc__)
