#!/usr/bin/env bash
# serial-source-ready-14252.sh — PR-B serial-source precondition probe (#14252).
#
# PR-B flips ci.yml's script legs to SOLEUR_TEST_JOBS=2; from then on shard
# prices must come from main-health-monitor.yml (serial, same matrices). This
# probe establishes that the monitor is a faithful price source BEFORE the flip:
#   window M = the FIRST 5 qualifying main-health-monitor.yml runs (light group)
#              with id > 51261786894
#   window G = the FIRST 5 qualifying merge_group ci.yml runs (light group)
#              with id > 51229436453
# Both windows are PINNED (#14545, CTO ruling P1, pre-registered in the tracker's
# comment 7984430030): once 5 runs qualify the members never change, so repeated
# sweeps cannot pass by chance. A pinned run that can no longer be read ends the
# probe at exit 3; it is never replaced by a later run. "Qualifying" is regen's
# own qualifying_runs() — every `test-scripts (k/N)` leg green, N/N light timing
# artifacts listed and unexpired — imported, never re-implemented (one copy of
# the rule). The two windows must agree BOTH ways:
#   * label rule (S4): their MEASURED label sets are equal, except labels whose
#     registration differs between the two windows' newest head SHAs (each
#     such label is listed, never failed). Regen prices the registered set, so
#     a label a leg failed to measure becomes a floor row, not a drift
#     violation: the probe compares the measured sets itself.
#   * drift rule: regen's imported drift_violations() over the labels measured
#     in both windows, each window as the other's baseline (it flags growth
#     only, so one direction cannot see a lower monitor window). A total over
#     its limit fails. A per-suite row fails only when the suite's per-run
#     values are fully separated between the windows (max of one below min of
#     the other), or when a window holds fewer than 5 values for it; a suite
#     whose ranges overlap is run-to-run noise, listed and not failed. A row
#     that cannot be tied to one label fails.
#
# Cost (CTO D2): the cheap pass is API-only (run lists, jobs, artifact lists)
# and ends most sweeps at NOT YET. The deciding pass downloads the 10 runs'
# light artifacts (parallelism 4, a per-download timeout), runs regen once per
# window (`--timings-dir`, redirected `--write`), and enumerates labels at the
# head SHA(s). Everything runs under an internal deadline (240 s) that stays
# inside the sweeper's 300 s FT_PROBE_TIMEOUT.
#
# Exit semantics (sweep-followthroughs.sh contract):
#   0 = PASS (both windows hold 5 runs and agree both ways; the sweeper closes
#       the tracker, the output carries both windows' run ids)
#   1 = FAIL (the windows disagree; offending rows printed after the noise
#       rows; stays open)
#   2 = NOT YET (fewer than 5 qualifying runs past a cutoff so far, which
#       includes an earlier run still in progress; or GH_TOKEN missing — a
#       `secrets=` clause fixed later)
#   3 = CANNOT ESTABLISH ("pinned window lost": a pinned run's artifacts
#       expired or were deleted, its leg count is no longer ci.yml's, or the
#       run list was cut off before the cutoff — only a new CTO ruling moves a
#       cutoff; gh or python3 not on PATH — waiting never fixes a broken
#       environment; gh/API failure, including a malformed response;
#       download failure, a non-zero regen exit, the internal deadline, an
#       enumerate failure, any uncaught internal exception (its type name
#       only, never a traceback), or a merge_group window that is no longer
#       serial — after PR-B the precondition can no longer be established
#       from merge_group)
#   78 = xtrace refusal while GH_TOKEN is set (#7797)
# Never 0 on an empty or partial window: there is one exit-0 site, at the end.
#
# Required env: GH_TOKEN (actions:read; forwarded by the sweeper under
# `secrets=GH_TOKEN`). The launcher forwards no GH_REPO, so the repo is
# hardcoded and exported for regen's `gh run list` (which passes no --repo).
# Test seams: SOLEUR_SSR_ENUMERATE_CMD (a command given the SHA as $1 that
# prints `--enumerate-commands`-shaped SUITE_COMMAND rows; default `git archive
# <sha>` + `bash scripts/test-all.sh --enumerate-commands scripts`) and
# SOLEUR_SSR_DEADLINE (seconds, 1..240; default 240).
#
# RETIREMENT: one-shot precondition probe. When the "PR-B serial-source
# precondition for #14252" tracker closes, delete this file, its .test.sh, the
# `run_suite` line in scripts/test-all.sh and its affected-paths array.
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

REPO="jikig-ai/soleur"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
REGEN="$ROOT/scripts/regenerate-shard-manifest.py"

[ -n "${GH_TOKEN:-}" ] || { echo "NOT YET: GH_TOKEN not set (secrets= clause)" >&2; exit 2; }
command -v gh      >/dev/null || { echo "CANNOT ESTABLISH (env): gh not on PATH" >&2; exit 3; }
command -v python3 >/dev/null || { echo "CANNOT ESTABLISH (env): python3 not on PATH" >&2; exit 3; }
[ -f "$REGEN" ] || { echo "CANNOT ESTABLISH (regen missing): $REGEN" >&2; exit 3; }

export GH_REPO="$REPO"
cd "$ROOT" || { echo "CANNOT ESTABLISH (checkout unreadable): $ROOT" >&2; exit 3; }

PY_SRC="$(cat <<'PY'
import concurrent.futures, importlib.util, os, re, shutil, signal, subprocess
import sys, tempfile, time, zipfile

sys.dont_write_bytecode = True  # importing regen must not drop scripts/__pycache__
ROOT, REGEN = sys.argv[1], sys.argv[2]
WINDOW = 5
PARALLEL = 4
DL_TIMEOUT = 60
deadline_s = os.environ.get("SOLEUR_SSR_DEADLINE") or "240"
if not re.fullmatch(r"[0-9]+", deadline_s) or not 1 <= int(deadline_s) <= 240:
    print(f"CANNOT ESTABLISH (bad deadline): SOLEUR_SSR_DEADLINE={deadline_s!r} "
          f"is not 1..240", file=sys.stderr)
    sys.exit(3)
DEADLINE = int(deadline_s)
T0 = time.monotonic()
CHILDREN = set()
WORK = tempfile.mkdtemp(prefix="ssr-14252.")


def remaining():
    return DEADLINE - (time.monotonic() - T0)


def finish(rc, msg=None, stream=None):
    for p in list(CHILDREN):
        try:
            p.kill()
        except OSError:
            pass
    if msg:
        print(msg, file=stream or (sys.stderr if rc in (1, 3) else sys.stdout))
    sys.stdout.flush(); sys.stderr.flush()
    shutil.rmtree(WORK, ignore_errors=True)
    os._exit(rc)


def cannot(cls, detail):
    finish(3, f"CANNOT ESTABLISH ({cls}): {detail}")


# Python's own exit code for an uncaught exception is 1, which this probe's
# contract (and the sweeper) reads as FAIL — "the windows disagree" — on a
# comparison that never ran. Route every uncaught exception (the main thread,
# and a download worker's re-raised by f.result()) to exit 3 with its type
# name only: no value, no traceback reaches a public tracker comment.
# SystemExit never reaches the hook; the probe's own exits use os._exit.
def on_uncaught(etype, _value, _tb):
    cannot("internal error", f"uncaught {etype.__name__} — no comparison ran")


sys.excepthook = on_uncaught


def on_alarm(_sig, _frm):
    cannot("deadline", f"the probe's {DEADLINE} s internal deadline passed "
           f"(the sweeper kills at 300 s)")


signal.signal(signal.SIGALRM, on_alarm)
signal.alarm(DEADLINE)

spec = importlib.util.spec_from_file_location("regen_ssr", REGEN)
regen = importlib.util.module_from_spec(spec)
try:
    spec.loader.exec_module(regen)  # __main__-guarded: no side effects
except SystemExit as e:
    cannot("regen import failed", f"{REGEN} exited {e.code} on import")


def api(what, fn, *a, **kw):
    """Call an imported regen helper; its die() (ERROR line on stderr,
    SystemExit 2) is a gh/API failure, never a short window. So is a malformed
    response: gh exiting 0 with a non-JSON body (an HTML 502 page) raises
    ValueError from json.loads, a missing field KeyError, a local I/O fault
    OSError — each is CANNOT ESTABLISH, never FAIL."""
    try:
        return fn(*a, **kw)
    except SystemExit as e:
        cannot("gh/API failure", f"{what} died (regen exit {e.code}; see the "
               f"ERROR line above)")
    except (ValueError, KeyError, OSError) as e:
        cannot("gh/API failure", f"{what} raised {type(e).__name__} (malformed "
               f"or unreadable response)")


# ---- Cheap pass: qualification only, no downloads --------------------------
# The last field pins each window: its members are the first WINDOW qualifying
# runs with a greater id. Only a new CTO ruling on #14545 may move a cutoff.
WINDOWS = [("M", regen.MONITOR_WORKFLOW, "main-health-monitor.yml", 51261786894),
           ("G", "ci.yml", "ci.yml merge_group", 51229436453)]
ids = {}
# Select BOTH windows before any verdict: a short window must not hide that the
# other one is already lost.
for key, wf, desc, after in WINDOWS:
    try:
        ids[key] = api(f"qualifying_runs({wf})", regen.qualifying_runs, wf,
                       "light", WINDOW, after=after)
    except regen.PinnedWindowError as e:
        cannot("pinned window lost", f"window {key} ({desc}): {e}")
short = [f"window {key} ({desc}) holds {len(ids[key])}/{WINDOW} qualifying runs "
         f"past run {after}: {','.join(map(str, ids[key])) or 'none'}"
         for key, _wf, desc, after in WINDOWS if len(ids[key]) < WINDOW]
if short:
    finish(2, "NOT YET: " + "; ".join(short) + " (qualifying: every test-scripts "
              "leg green, all light timing artifacts live)")
legs = api("ci.yml test-scripts leg count", regen.read_ci_leg_count,
           "test-scripts", regen.CI_YML)

# ---- Deciding pass ----------------------------------------------------------
# Re-list each run's light artifacts: one that aged out since qualification
# loses the pinned window (it never refills), and is never a disagreement.
plan = {}  # key -> [(rid, [(aid, name)])]
for key, _wf, desc, _after in WINDOWS:
    plan[key] = []
    for rid in ids[key]:
        arts = [a for a in api(f"artifact list of run {rid}",
                               regen.list_run_artifacts, rid)
                if regen.LIGHT_ARTIFACT.match(a["name"])]
        live = [a for a in arts if not a["expired"]]
        if len(live) != legs or len({a["name"] for a in live}) != legs:
            cannot("pinned window lost", f"window {key} run {rid} light "
                   f"artifacts expired mid-sweep ({len(live)}/{legs} live)")
        plan[key].append((rid, [(int(a["id"]), a["name"]) for a in live]))


def download(key, rid, aid, name):
    """One artifact zip -> <WORK>/<key>/<rid>/<name>/suite-timings.tsv. Output
    goes to files (never a pipe a stray grandchild could hold open)."""
    d = os.path.join(WORK, key, str(rid))
    zpath = os.path.join(d, f"{aid}.zip")
    errpath = zpath + ".err"
    budget = min(DL_TIMEOUT, remaining())
    if budget <= 0:
        return "deadline"
    with open(zpath, "wb") as out, open(errpath, "wb") as err:
        p = subprocess.Popen(["gh", "api", f"repos/{regen.REPO}/actions/artifacts/{aid}/zip"],
                             stdin=subprocess.DEVNULL, stdout=out, stderr=err)
        CHILDREN.add(p)
        try:
            rc = p.wait(timeout=budget)
        except subprocess.TimeoutExpired:
            p.kill(); p.wait()
            return "deadline" if remaining() <= 0 else f"artifact {aid} timed out after {int(budget)} s"
        finally:
            CHILDREN.discard(p)
    if rc != 0:
        with open(errpath, encoding="utf-8", errors="replace") as f:
            return f"artifact {aid} ({name}) of run {rid}: gh exited {rc}: {f.read().strip()[:200]}"
    try:
        with zipfile.ZipFile(zpath) as z, z.open("suite-timings.tsv") as tf:
            data = tf.read()
    except (KeyError, zipfile.BadZipFile, OSError) as e:
        return f"artifact {aid} ({name}) of run {rid}: not a suite-timings zip ({type(e).__name__})"
    os.makedirs(os.path.join(d, name), exist_ok=True)  # name matched LIGHT_ARTIFACT
    with open(os.path.join(d, name, "suite-timings.tsv"), "wb") as f:
        f.write(data)
    os.unlink(zpath)
    return None


jobs = []
for key in plan:
    for rid, arts in plan[key]:
        os.makedirs(os.path.join(WORK, key, str(rid)), exist_ok=True)
        jobs += [(key, rid, aid, name) for aid, name in arts]
pool = concurrent.futures.ThreadPoolExecutor(max_workers=PARALLEL)
errors = [f.result() for f in [pool.submit(download, *j) for j in jobs]]
pool.shutdown(wait=True)
errors = [e for e in errors if e]
if "deadline" in errors or remaining() <= 0:
    cannot("deadline", f"artifact downloads ran past the probe's {DEADLINE} s "
           f"internal deadline")
if errors:
    cannot("download failure", "; ".join(errors[:3]))


def run_sha(rid):
    import json
    try:
        sha = json.loads(regen.gh(["api", f"repos/{regen.REPO}/actions/runs/{rid}"])).get("head_sha", "")
    except SystemExit as e:
        cannot("gh/API failure", f"run {rid} head SHA read died (regen exit {e.code})")
    except ValueError:
        cannot("gh/API failure", f"run {rid} response is not JSON")
    if not re.fullmatch(r"[0-9a-f]{40}", sha or ""):
        cannot("gh/API failure", f"run {rid} head_sha {sha!r} is not a 40-hex SHA")
    return sha


def enumerate_labels(sha):
    """Labels registered at SHA: SUITE_COMMAND rows of the runner's own
    --enumerate-commands (the S4 label rule), via the seam when set."""
    budget = remaining()
    if budget <= 0:
        cannot("deadline", "no time left to enumerate registrations")
    cmd = os.environ.get("SOLEUR_SSR_ENUMERATE_CMD")
    try:
        if cmd:
            p = subprocess.run(["sh", "-c", cmd + ' "$1"', "ssr-enumerate", sha],
                               stdin=subprocess.DEVNULL, capture_output=True,
                               text=True, timeout=budget)
        else:
            tree = tempfile.mkdtemp(prefix=f"tree-{sha[:12]}.", dir=WORK)
            # Full tree (the sweeper checks out with fetch-depth 0); SHA is
            # 40-hex validated and rides argv, never shell text.
            a = subprocess.run(
                ["bash", "-o", "pipefail", "-c",
                 'git -C "$1" archive "$2" | tar -x -C "$3"', "ssr-archive",
                 ROOT, sha, tree],
                stdin=subprocess.DEVNULL, capture_output=True, text=True,
                timeout=budget)
            if a.returncode != 0:
                cannot("enumerate failure", f"git archive {sha} failed: {a.stderr.strip()[:200]}")
            p = subprocess.run(["bash", "scripts/test-all.sh", "--enumerate-commands", "scripts"],
                               cwd=tree, stdin=subprocess.DEVNULL, capture_output=True,
                               text=True, timeout=max(1, remaining()),
                               env={"PATH": os.environ.get("PATH", "/usr/bin:/bin"),
                                    "HOME": os.environ.get("HOME", WORK)})
            shutil.rmtree(tree, ignore_errors=True)
    except subprocess.TimeoutExpired:
        cannot("deadline", f"enumerating registrations at {sha} ran past the deadline")
    if p.returncode != 0:
        cannot("enumerate failure", f"enumerate at {sha} exited {p.returncode}: {p.stderr.strip()[:200]}")
    labels = {ln.split("\t")[1] for ln in p.stdout.splitlines()
              if ln.startswith("SUITE_COMMAND\t") and len(ln.split("\t")) > 1}
    if not labels:
        cannot("enumerate failure", f"enumerate at {sha} produced no SUITE_COMMAND rows")
    return labels


heads = {key: run_sha(ids[key][0]) for key in ids}
reg_by_sha = {}
for sha in dict.fromkeys(heads.values()):
    reg_by_sha[sha] = enumerate_labels(sha)
reg = {key: reg_by_sha[heads[key]] for key in heads}
reg_diff = reg["M"] ^ reg["G"]
registered_union = reg["M"] | reg["G"]
reg_file = os.path.join(WORK, "registered.txt")
with open(reg_file, "w", encoding="utf-8") as f:
    f.write("".join(f"{l}\n" for l in sorted(registered_union)))


def price(key, desc):
    """Regen prices the window into a scratch durations table. A non-zero exit
    is CANNOT ESTABLISH, never a verdict (regen's exit 2 is overloaded)."""
    out = os.path.join(WORK, f"durations-{key}.tsv")
    argv = [sys.executable, "-I", "-B", REGEN, "--group", "light", "--write",
            "--manifest", os.path.join(WORK, f"manifest-{key}.tsv"),
            "--durations-out", out, "--registered-file", reg_file]
    for rid in ids[key]:
        argv += ["--timings-dir", os.path.join(WORK, key, str(rid))]
    budget = remaining()
    if budget <= 0:
        cannot("deadline", f"no time left to price window {key}")
    logp = os.path.join(WORK, f"regen-{key}.log")
    with open(logp, "w") as log:
        try:
            p = subprocess.run(argv, cwd=ROOT, stdin=subprocess.DEVNULL,
                               stdout=log, stderr=subprocess.STDOUT, timeout=budget)
        except subprocess.TimeoutExpired:
            cannot("deadline", f"regen pricing window {key} ran past the deadline")
    with open(logp, encoding="utf-8", errors="replace") as f:
        text = f.read()
    if p.returncode != 0:
        if regen.NON_SERIAL_PREFIX in text:
            if key == "G":
                cannot("merge_group window is no longer serial",
                       "regen refused window G as a non-serial price window "
                       "— after PR-B the precondition cannot be established "
                       "from merge_group; " + text.strip().splitlines()[-1][:200])
            cannot(f"regen exited {p.returncode}",
                   f"the monitor window is not serial: {text.strip()[:300]}")
        err = [ln for ln in text.splitlines() if ln.startswith("ERROR:")]
        cannot(f"regen exited {p.returncode}",
               f"pricing window {key} ({desc}): "
               f"{(err[-1] if err else text.strip()[-300:])[:300]}")
    try:
        return regen.read_durations_rows(out) or {}
    except SystemExit:
        cannot("regen exited 0 with an unreadable table", out)


rows = {key: price(key, desc) for key, _wf, desc, _after in WINDOWS}
signal.alarm(0)
# Each run's own {label: ms}, by the same merge regen priced the windows with.
samples = {key: [api(f"timings of run {rid}", regen.fetch_timings_from_dir,
                     os.path.join(WORK, key, str(rid)), regen.LIGHT_ARTIFACT)
                 for rid in ids[key]] for key in ids}
measured = {k: {l for l, (_ms, s) in r.items() if s == "measured"} for k, r in rows.items()}
if not measured["M"] or not measured["G"]:
    cannot("empty measurement", "a window priced zero measured rows "
           f"(M={len(measured['M'])}, G={len(measured['G'])})")

findings = []
for l in sorted((measured["M"] ^ measured["G"]) - reg_diff):
    where = "G (ci.yml merge_group)" if l in measured["G"] else "M (main-health-monitor.yml)"
    findings.append(f"label {l!r} measured only in window {where} — registered at "
                    f"both heads, so a leg uploaded short")
common = measured["M"] & measured["G"]
sub = {k: {l: rows[k][l] for l in common} for k in rows}
noise = []
for new, base in (("M", "G"), ("G", "M")):
    viol, _notes = regen.drift_violations(sub[new], sub[base])
    for v in viol:
        row = f"window {new} vs window {base} as baseline: {v}"
        label = next((l for l in common
                      if v.startswith(f"per-suite drift {l!r}: ")), None)
        if label is None:  # the total, or a string no single label explains
            findings.append(row)
            continue
        vals = {k: [t[label] for t in samples[k] if label in t] for k in ("M", "G")}
        ranges = "per-run values " + ", ".join(
            f"{k} {min(x)}-{max(x)} ms" for k, x in vals.items())
        few = [f"{len(x)} value(s) in window {k}" for k, x in vals.items()
               if len(x) < WINDOW]
        if few:
            findings.append(f"{row} — {ranges}; only {' and '.join(few)}, "
                            f"{WINDOW} needed to call it noise")
        # Flagged means NEW's median is the higher one, so NEW cannot lie wholly
        # below BASE; the loop's other pass covers the opposite direction.
        elif max(vals[base]) < min(vals[new]):
            findings.append(f"{row} — {ranges}: separated")
        else:
            noise.append(f"noise, not failed: {row} — {ranges}: overlapping")

summary = [f"window M main-health-monitor.yml runs: {','.join(map(str, ids['M']))} (head {heads['M']})",
           f"window G ci.yml merge_group runs: {','.join(map(str, ids['G']))} (head {heads['G']})",
           f"labels compared: {len(common)} measured in both windows"]
for l in sorted(reg_diff):
    side = "G" if l in reg["G"] else "M"
    summary.append(f"registration differs between heads: {l} (registered only at window {side}'s head) — excused")
summary += noise

if findings:
    print("FAIL: the serial monitor window and the merge_group window disagree:", file=sys.stderr)
    for s in summary + findings:
        print(f"  {s}", file=sys.stderr)
    finish(1)
print("PASS: main-health-monitor.yml prices agree with merge_group both ways "
      "(regen's drift_violations with overlapping suites as noise, S4 label rule) — the PR-B serial source is ready.")
for s in summary:
    print(f"  {s}")
finish(0)
PY
)"

exec python3 -I -B -c "$PY_SRC" "$ROOT" "$REGEN"
