#!/usr/bin/env bash
# Guard 1 for w2-rollout-drift-14252.sh — the AC4 probe never passes on missing
# or non-parallel evidence (#14252 PR-B, plan Guard Contract, CTO P2-P6, P9, P12, P13).
#
# PROPERTY. The probe exits 0 if and only if the first five green merge_group
# runs after the PR-B merge are complete, stamped jobs=2, and satisfy clauses
# (a) to (d) against the recorded baseline.
#
# FIXTURES. A bad-evidence row is the passing fixture plus ONE defect in one leg
# of one run, with five other clean green runs available, so an unguarded probe
# would exit 0. The checkout is a scratch git repo (probe copy, regen, ci.yml,
# the two shard tables) whose probe carries a synthetic baseline and flake
# table: the committed constants can change without touching this file. The
# scratch ci.yml has 3 legs for speed; one row runs the unmodified ci.yml.
#
# STUB (H1). `gh` answers ONLY the exact argv the probe and regen's imported
# artifact listing may issue; anything else logs STUB-UNEXPECTED and exits 64,
# and every row asserts the log holds none.
#
# Values are synthesized (cq-test-fixtures-synthesized-only).
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
PROBE_NAME="w2-rollout-drift-14252.sh"
PROBE="$HERE/$PROBE_NAME"

fails=0
passes=0
cases=0
pass() { printf '  PASS: %s\n' "$1"; passes=$((passes + 1)); }
fail() { printf '  FAIL: %s\n' "$1" >&2; fails=$((fails + 1)); }
# The case counter moves at the CALL site, never inside a verdict helper, so
# passes+fails and cases can diverge (ADR-193).
check() { cases=$((cases + 1)); "$@"; }

# Canonical fixture-dir guard (byte-identical to the tracked copies; P1a pins them).
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

# A leaked GIT_DIR (a lefthook parent) would beat `git -C` on the scratch repo.
while IFS= read -r _v; do unset "$_v"; done < <(compgen -v GIT_)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

WORK="$(mktemp -d -t w2rd-14252-test.XXXXXX)"
assert_fixture_dir "$WORK"
trap 'rm -rf "$WORK"' EXIT

[ -f "$PROBE" ] || { echo "FATAL: $PROBE does not exist" >&2; exit 1; }

# --- The gh stub ---------------------------------------------------------------
assert_fixture_dir "$WORK"
mkdir -p "$WORK/bin" "$WORK/lib"
cat > "$WORK/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "$FX/calls.log"
unexpected() {
  printf 'STUB-UNEXPECTED: %s\n' "$1" >> "$FX/calls.log"
  echo "gh-stub: unexpected argv: $1" >&2
  exit 64
}
serve() { # a sibling <fixture>.fail injects an HTTP 500, <fixture>.html a non-JSON body
  if [ -f "$1.fail" ]; then echo "HTTP 500: Internal Server Error (stub)" >&2; exit 1; fi
  if [ -f "$1.html" ]; then echo "<html><body>502 Bad Gateway (stub)</body></html>"; exit 0; fi
  [ -f "$1" ] || { printf 'STUB-MISSING: %s\n' "$1" >> "$FX/calls.log"; echo "HTTP 404 (stub)" >&2; exit 1; }
  cat "$1"
}
[ "$#" -eq 2 ] && [ "$1" = "api" ] || unexpected "$*"
R="repos/jikig-ai/soleur"
A="$R/actions"
re_list="^$A/workflows/ci\\.yml/runs\\?event=merge_group&created=%3E2027-01-10T00:00:00Z&per_page=100&page=([0-9]+)\$"
re_jobs="^$A/runs/([0-9]+)/jobs\\?filter=all&per_page=100&page=([0-9]+)\$"
re_arts="^$A/runs/([0-9]+)/artifacts\\?per_page=100&page=1\$"
re_run="^$A/runs/([0-9]+)\$"
re_zip="^$A/artifacts/([0-9]+)/zip\$"
re_art="^$A/artifacts/([0-9]+)\$"
re_table="^$R/contents/scripts/suite-shard-legs\\.tsv\\?ref=([0-9a-f]{40})\$"
re_issue="^$R/issues/([0-9]+)\$"
if [ "$2" = "$R/pulls/14581" ]; then serve "$FX/pull.json"
elif [[ "$2" =~ $re_list ]]; then serve "$FX/runs-p${BASH_REMATCH[1]}.json"
elif [[ "$2" =~ $re_jobs ]]; then serve "$FX/jobs-${BASH_REMATCH[1]}-p${BASH_REMATCH[2]}.json"
elif [[ "$2" =~ $re_arts ]]; then serve "$FX/arts-${BASH_REMATCH[1]}.json"
elif [[ "$2" =~ $re_run ]]; then serve "$FX/run-${BASH_REMATCH[1]}.json"
elif [[ "$2" =~ $re_zip ]]; then
  [ -f "$FX/sleep-${BASH_REMATCH[1]}" ] && sleep "$(cat "$FX/sleep-${BASH_REMATCH[1]}")"
  serve "$FX/art-${BASH_REMATCH[1]}.zip"
elif [[ "$2" =~ $re_art ]]; then serve "$FX/art-${BASH_REMATCH[1]}.json"
elif [[ "$2" =~ $re_table ]]; then serve "$FX/table-${BASH_REMATCH[1]}.json"
elif [[ "$2" =~ $re_issue ]]; then serve "$FX/issue-${BASH_REMATCH[1]}.json"
else unexpected "$*"
fi
STUB
chmod +x "$WORK/bin/gh"

# --- The fixture library: a run model, the healthy window, and the writer --------
cat > "$WORK/lib/fx.py" <<'PY'
import base64, datetime as dt, json, os, zipfile
FX = os.environ["FX"]
N = int(os.environ.get("FX_LEGS", "3"))
PER_LEG = 3
STEP = "Run scripts-side tests (bash + python3 + bun)"
T0 = dt.datetime(2027, 1, 10, tzinfo=dt.timezone.utc)
iso = lambda t: t.strftime("%Y-%m-%dT%H:%M:%SZ")
label = lambda i: f"fx/suite-{i:02d}"
# suite i sits on leg (i-1)//PER_LEG + 1
TABLE = {label(i): (i - 1) // PER_LEG + 1 for i in range(1, N * PER_LEG + 1)}


def leg(run, k, conclusion="success", attempt=1, dur=None, step="ran", start=None):
    return {"k": k, "attempt": attempt, "conclusion": conclusion, "step": step,
            "start": start or run["created"] + dt.timedelta(minutes=1),
            "dur": dur if dur is not None else 1600 if k == 1 else 1000}


def art(run, k, aid, rows=None, stamp="2", start=True, end=True, expired=False, created=None):
    if rows is None:
        rows = [(l, 100000, "tmp_delta=0") for l, g in run["table"].items() if g == k]
    return {"k": k, "id": aid, "rows": rows, "stamp": stamp, "start": start, "end": end,
            "expired": expired,
            "created": created or run["created"] + dt.timedelta(minutes=15)}


def mkrun(i, **kw):
    """Run number i of the window, one per hour after the merge."""
    r = {"id": 1000 + i, "num": 500 + i, "created": T0 + dt.timedelta(hours=i),
         "status": "completed", "conclusion": "success", "sha": f"{i:040x}",
         "table": dict(TABLE)}
    r["legs"] = [leg(r, k) for k in range(1, N + 1)]
    r["arts"] = [art(r, k, r["id"] * 100 + k) for k in range(1, N + 1)]
    r.update(kw)
    return r


def base(n=10):
    """The passing fixture: n clean green runs, ratio 1.0, slowest leg 1600 s."""
    return [mkrun(i) for i in range(1, n + 1)]


def docs_only(i):
    return mkrun(i, legs=[], arts=[])


def fail_row(run, k, *labels, verdict="FAIL"):
    """The rows a red leg uploads: its suites up to and including the red ones."""
    return [(l, 100000, verdict if l in labels else "tmp_delta=0")
            for l, g in run["table"].items() if g == k]


def red_then_green(run, k, *labels):
    """Leg k red in attempt 1 (its artifact names LABELS), green in attempt 2;
    the untouched legs are copied into attempt 2 with their old timestamps."""
    late = run["created"] + dt.timedelta(minutes=40)
    run["legs"] = [leg(run, j, "failure" if j == k else "success") for j in range(1, N + 1)] + \
                  [leg(run, j, attempt=2, start=late if j == k else None) for j in range(1, N + 1)]
    old = next(a for a in run["arts"] if a["k"] == k)
    old["rows"] = fail_row(run, k, *labels)
    run["arts"].append(art(run, k, old["id"] + 50, created=late + dt.timedelta(minutes=15)))


def set_ms(run, ms_by_label):
    for a in run["arts"]:
        a["rows"] = [(l, ms_by_label.get(l, ms), v) for l, ms, v in a["rows"]]


def dump(name, obj):
    with open(os.path.join(FX, name), "w", encoding="utf-8") as f:
        json.dump(obj, f)


def issue(n, state="open", closed_at=None):
    dump(f"issue-{n}.json", {"number": n, "state": state, "closed_at": closed_at})


def write(runs, merged_at=iso(T0)):
    dump("pull.json", {"number": 14581, "merged_at": merged_at})
    issue(9001); issue(9002)
    newest = sorted(runs, key=lambda r: r["created"], reverse=True)
    rows = [{"id": r["id"], "run_number": r["num"], "created_at": iso(r["created"]),
             "status": r["status"], "conclusion": r["conclusion"], "head_sha": r["sha"]}
            for r in newest]
    for p in range(0, max(1, (len(rows) + 99) // 100)):
        dump(f"runs-p{p + 1}.json", {"total_count": len(rows), "workflow_runs": rows[p * 100:p * 100 + 100]})
    for r, row in zip(newest, rows):
        dump(f"run-{r['id']}.json", row)
        jobs = [{"id": 1, "name": "test-infra", "run_attempt": 1, "status": "completed",
                 "conclusion": "failure", "started_at": iso(r["created"]), "completed_at": iso(r["created"]), "steps": []},
                {"id": 2, "name": "test-scripts-heavy (1/3)", "run_attempt": 1, "status": "completed",
                 "conclusion": "failure", "started_at": iso(r["created"]), "completed_at": iso(r["created"]), "steps": []}]
        if not r["legs"]:
            jobs.append({"id": 3, "name": "test-scripts", "run_attempt": 1, "status": "completed",
                         "conclusion": "skipped", "started_at": iso(r["created"]), "completed_at": iso(r["created"]), "steps": []})
        for n, l in enumerate(r["legs"]):
            end = l["start"] + dt.timedelta(seconds=l["dur"])
            ran = l["step"] == "ran"
            jobs.append({"id": 100 + n, "name": f"test-scripts ({l['k']}/{N})", "run_attempt": l["attempt"],
                         "status": "completed", "conclusion": l["conclusion"],
                         "started_at": iso(l["start"]), "completed_at": iso(end),
                         "steps": [{"name": "Set up job", "status": "completed", "conclusion": "success", "started_at": iso(l["start"])},
                                   {"name": STEP, "status": "completed",
                                    "conclusion": l["conclusion"] if ran else "skipped",
                                    "started_at": iso(l["start"]) if ran else None}]})
        dump(f"jobs-{r['id']}-p1.json", {"total_count": len(jobs), "jobs": jobs})
        arts = [{"id": a["id"], "name": f"suite-timings-scripts-{a['k'] - 1}", "expired": a["expired"],
                 "created_at": iso(a["created"])} for a in r["arts"]]
        dump(f"arts-{r['id']}.json", {"total_count": len(arts) + 1, "artifacts": arts + [
            {"id": r["id"] * 100 + 99, "name": "suite-timings-scripts-heavy-0", "expired": False, "created_at": iso(r["created"])}]})
        for a, j in zip(r["arts"], arts):
            dump(f"art-{a['id']}.json", j)
            body = []
            if a["start"]:
                body.append("__run_boundary_start__\t0\tbytes_tmp=1\tbytes_tmpdir=1"
                            + (f"\tjobs={a['stamp']}" if a["stamp"] is not None else ""))
            body += [f"{l}\t{ms}\t{v}" for l, ms, v in a["rows"]]
            if a["end"]:
                body.append("__run_boundary_end__\t0\tbytes_tmp=1\tbytes_tmpdir=1")
            with zipfile.ZipFile(os.path.join(FX, f"art-{a['id']}.zip"), "w") as z:
                z.writestr("suite-timings.tsv", "\n".join(body) + "\n")
        text = "# suite-shard-legs.tsv\n" + "".join(f"{l}\t{g}\n" for l, g in r["table"].items())
        dump(f"table-{r['sha']}.json", {"encoding": "base64", "size": len(text),
                                        "content": base64.encodebytes(text.encode()).decode()})
PY

# --- The scratch checkout ----------------------------------------------------------
# mk_tree <dir> <legs>: probe + regen + ci.yml + the two shard tables, committed;
# the probe copy carries the synthetic baseline and flake table. <legs>=0 keeps
# the real ci.yml matrix.
mk_tree() {
  local t="$1" legs="$2"
  assert_fixture_dir "$t"
  mkdir -p "$t/scripts/followthroughs" "$t/.github/workflows"
  cp "$PROBE" "$t/scripts/followthroughs/$PROBE_NAME"
  cp "$ROOT/scripts/regenerate-shard-manifest.py" "$t/scripts/regenerate-shard-manifest.py"
  cp "$ROOT/.github/workflows/ci.yml" "$t/.github/workflows/ci.yml"
  FX="$WORK" FX_LEGS="$LEGS_REAL" python3 -B - "$t" "$legs" "$WORK/lib" <<'PY' || return 1
import os, re, sys
t, legs, lib = sys.argv[1], int(sys.argv[2]), sys.argv[3]
if legs:
    os.environ["FX_LEGS"] = str(legs)
    p = os.path.join(t, ".github/workflows/ci.yml")
    s = open(p, encoding="utf-8").read()
    s, n = re.subn(r'(?m)^(  test-scripts:\n(?:(?!  \S).*\n)*?        shard: )\[.*\]$',
                   lambda m: m.group(1) + "[" + ", ".join(f'"{k}/{legs}"' for k in range(1, legs + 1)) + "]", s, count=1)
    assert n == 1, "ci.yml matrix rewrite did not land"
    open(p, "w", encoding="utf-8").write(s)
sys.path.insert(0, lib)
import fx
with open(os.path.join(t, "scripts/suite-shard-legs.tsv"), "w") as f:
    f.write("# fixture\n" + "".join(f"{l}\t{g}\n" for l, g in fx.TABLE.items()))
with open(os.path.join(t, "scripts/suite-durations.tsv"), "w") as f:
    f.write("# fixture\n" + "".join(f"{l}\t100000\tmeasured\n" for l in fx.TABLE))
PY
  git -C "$t" init -q && git -C "$t" add -A \
    && git -C "$t" -c user.name=fx -c user.email=fx@example.invalid -c commit.gpgsign=false commit -qm fx || return 1
  local sha; sha="$(git -C "$t" rev-parse HEAD)" || return 1
  python3 -I -B - "$t/scripts/followthroughs/$PROBE_NAME" "$sha" <<'PY'
import re, sys
p, sha = sys.argv[1:]
s = open(p, encoding="utf-8").read()
def block(name, body):
    global s
    s, n = re.subn(rf"(?ms)^# {name}-BEGIN.*?^# {name}-END$", lambda m: f"# {name}-BEGIN\n{body}\n# {name}-END", s)
    assert n == 1, f"{name} block: {n} matches"
block("BASELINE", f'''BASELINE_RUNS = [901, 902, 903, 904, 905]
BASELINE_MEAN_RATIO = 1.10
BASELINE_P50_S = 2000
BASELINE_SHA = "{sha}"
BASELINE_DRIFT_LABELS = ["fx/suite-02", "fx/suite-05", "fx/suite-08"]
BASELINE_NEWEST5 = "ratio 1.120, p50 2010 s"''')
block("FLAKES", 'FLAKES = {"fx/suite-03": 9001, "fx/suite-06": 9002}')
open(p, "w", encoding="utf-8").write(s)
PY
}

LEGS_REAL="$(sed -n '/^  test-scripts:$/,/^  test-scripts-heavy:$/s/^        shard: \["1\/\([0-9]*\)".*/\1/p' "$ROOT/.github/workflows/ci.yml")"
[[ "$LEGS_REAL" =~ ^[0-9]+$ ]] || { echo "FATAL: cannot read the test-scripts matrix from ci.yml (got '$LEGS_REAL')" >&2; exit 2; }
mk_tree "$WORK/tree" 3 || { echo "FATAL: scratch checkout setup failed" >&2; exit 2; }
SUT="$WORK/tree/scripts/followthroughs/$PROBE_NAME"

_N=0
# scenario: read a python body on stdin; it builds $FX through the fx library.
scenario() {
  _N=$((_N + 1)); FX="$WORK/fx.$_N"; export FX
  assert_fixture_dir "$FX"
  mkdir -p "$FX"; : > "$FX/calls.log"
  { printf 'import sys\nsys.path.insert(0, %s)\nfrom fx import *\n' "'$WORK/lib'"; cat; } > "$FX/scenario.py"
  python3 -B "$FX/scenario.py" || { echo "FATAL: scenario $_N failed to build" >&2; exit 2; }
}

NOW_DEFAULT="2027-01-12T00:00:00Z"
run_probe() { # <probe> [args...] -> rc; everything in $FX/out.log
  local p="$1"; shift
  assert_fixture_dir "$FX"
  PATH="$WORK/bin:$PATH" GH_TOKEN=fake SOLEUR_W2RD_NOW="${NOW:-$NOW_DEFAULT}" \
    SOLEUR_W2RD_DEADLINE="${DEADLINE:-}" SOLEUR_W2RD_RETRY_SLEEP=0 \
    bash "$p" "$@" >"$FX/out.log" 2>&1
  echo $?
}

# verdict <label> <want-rc> <fixed string> [probe] [args...]
verdict() {
  local label="$1" want="$2" needle="$3" p="${4:-$SUT}" rc
  shift 3; [ "$#" -gt 0 ] && shift
  cases=$((cases + 1))
  rc="$(run_probe "$p" "$@")"
  if [ "$rc" != "$want" ]; then
    fail "$label: rc=$rc, want $want — $(tail -12 "$FX/out.log" | tr '\n' '|')"
  elif ! grep -qF -- "$needle" "$FX/out.log"; then
    fail "$label: rc=$rc but the output lacks '$needle' — $(tail -12 "$FX/out.log" | tr '\n' '|')"
  elif grep -q '^STUB-' "$FX/calls.log"; then
    fail "$label: argv outside the stub contract: $(grep '^STUB-' "$FX/calls.log" | head -2 | tr '\n' '|')"
  elif grep -q '^+\|Traceback' "$FX/out.log"; then
    fail "$label: a line the sweeper drops, or a traceback: $(grep -m2 '^+\|Traceback' "$FX/out.log" | tr '\n' '|')"
  else
    pass "$label (rc=$rc)"
  fi
}

echo "=== w2-rollout-drift-14252 guard ($LEGS_REAL legs in ci.yml, 3 in the scratch copy) ==="

# --- Preconditions ---------------------------------------------------------------
scenario <<'PY'
write(base())
PY
rc="$(env -u GH_TOKEN PATH="$WORK/bin:$PATH" bash "$SUT" >/dev/null 2>&1; echo $?)"
if [ "$rc" = 3 ]; then check pass "no GH_TOKEN -> CANNOT ESTABLISH (rc=3)"; else check fail "no GH_TOKEN: rc=$rc want 3"; fi
rc="$(PATH="$WORK/bin:$PATH" GH_TOKEN=fake bash -x "$SUT" >/dev/null 2>&1; echo $?)"
if [ "$rc" = 78 ]; then check pass "xtrace with a live GH_TOKEN -> refused (rc=78)"; else check fail "xtrace: rc=$rc want 78"; fi

# --- H1: the stub asserts its argv -------------------------------------------------
bad=0
for a in "repos/jikig-ai/soleur/pulls/14582" \
         "repos/jikig-ai/soleur/actions/runs/1001/jobs?per_page=100&page=1" \
         "repos/jikig-ai/soleur/actions/workflows/ci.yml/runs?event=push&per_page=100&page=1"; do
  PATH="$WORK/bin:$PATH" gh api "$a" >/dev/null 2>&1; [ "$?" = 64 ] || bad=1
done
if [ "$bad" = 0 ] && [ "$(grep -c '^STUB-UNEXPECTED' "$FX/calls.log")" = 3 ]; then
  check pass "H1: stub refuses another PR number, a jobs read without filter=all, and another event"
else check fail "H1: the stub accepted a wrong argv"; fi

# --- PASS and NOT YET ----------------------------------------------------------------
scenario <<'PY'
write(base())
PY
verdict "clean window -> PASS" 0 "PASS:"
scenario <<'PY'
write(base(), merged_at=None)
PY
verdict "PR not merged -> NOT YET" 2 "not merged"
if [ "$(wc -l < "$FX/calls.log")" -eq 1 ]; then check pass "an unmerged PR is read before anything else (1 call)"
else check fail "an unmerged PR still issued: $(tr '\n' '|' < "$FX/calls.log")"; fi
scenario <<'PY'
write([])
PY
verdict "no run since the merge -> NOT YET" 2 "0/5 green runs"
scenario <<'PY'
write(base(4))
PY
verdict "four green runs -> NOT YET" 2 "4/5 green runs"

# --- Row 1: a run with a lost artifact is never passed over ------------------------------
scenario <<'PY'
w = base(); w[2]["arts"][1]["expired"] = True; write(w)
PY
verdict "row 1: an expired artifact in the window -> lost evidence" 5 "run 1003"
scenario <<'PY'
w = base(); del w[2]["arts"][1]; write(w)
PY
verdict "row 1b: an artifact that was never uploaded -> lost evidence" 5 "run 1003"
scenario <<'PY'
w = base(3); w[2]["arts"][1]["expired"] = True; write(w)
PY
verdict "row 1c: lost evidence is reported before the window fills" 5 "ACTION REQUIRED"

# --- Row 2: one label missing from one run -------------------------------------------------
scenario <<'PY'
w = base(); w[1]["arts"][0]["rows"].pop(); write(w)
PY
verdict "row 2: one label missing from one run -> lost evidence" 5 "fx/suite-03"
scenario <<'PY'
w = base(); w[1]["arts"][0]["rows"].append(("fx/untabled", 5, "tmp_delta=0")); write(w)
PY
verdict "row 2b: a label the run's own table lacks -> lost evidence" 5 "fx/untabled"

# --- Row 3: a truncated timing file ----------------------------------------------------------
scenario <<'PY'
w = base(); w[3]["arts"][2]["end"] = False; write(w)
PY
verdict "row 3: no end boundary row -> lost evidence" 5 "no end row"
scenario <<'PY'
w = base(); w[3]["arts"][2]["start"] = False; write(w)
PY
verdict "row 3b: no start boundary row -> lost evidence" 5 "no start row"
scenario <<'PY'
w = base(); w[3]["arts"][2]["rows"][0] = (w[3]["arts"][2]["rows"][0][0], 0, "skip=relevance"); write(w)
PY
verdict "row 3c: a skip= row -> lost evidence" 5 "skip=relevance"

# --- Row 4: all attempts are read ----------------------------------------------------------------
scenario <<'PY'
w = base(); red_then_green(w[1], 2, "fx/suite-04"); write(w)
PY
verdict "row 4: a red-then-green leg with an untabled suite -> FAIL, triage first" 1 "triage first"

scenario <<'PY'
w = base(); r = w[1]; red_then_green(r, 1, "fx/suite-03")
for l in r["legs"]:
    if l["attempt"] == 2: l["attempt"] = 3
r["legs"] += [leg(r, k, "failure" if k == 1 else "success", attempt=2) for k in range(1, N + 1)]; write(w)
PY
verdict "row 4b: a red leg copied into the next attempt counts once -> PASS" 0 "1 red leg over"

# --- Row 5: a duplicated artifact name -------------------------------------------------------------
scenario <<'PY'
w = base(); r = w[1]
r["arts"].insert(0, art(r, 1, r["id"] * 100 - 40, stamp="1")); write(w)
PY
verdict "row 5: the older duplicate is stamped jobs=1, the newer one counts -> PASS" 0 "PASS:"

# --- Row 6: every start row's stamp ------------------------------------------------------------------
scenario <<'PY'
w = base(); w[4]["arts"][2]["stamp"] = "1"; write(w)
PY
verdict "row 6: one leg stamped jobs=1 -> not parallel" 5 "jobs=1"
scenario <<'PY'
w = base(); w[4]["arts"][2]["stamp"] = None; write(w)
PY
verdict "row 6b: one leg without a stamp -> not parallel" 5 "unstamped"

# --- Row 7: a run that has not completed stops the walk --------------------------------------------------
scenario <<'PY'
w = base(); w[2].update(status="in_progress", conclusion=None); write(w)
PY
verdict "row 7: a pending run inside the span -> NOT YET" 2 "2/5 green runs"

# --- Row 8: the table and the issue state -----------------------------------------------------------------
scenario <<'PY'
w = base(); red_then_green(w[1], 1, "fx/suite-03"); write(w)
issue(9001, "closed", "2027-01-10T01:00:00Z")
PY
verdict "row 8: the tabled issue was closed before the leg failed -> FAIL" 1 "triage first"
scenario <<'PY'
w = base(); red_then_green(w[1], 1, "fx/suite-03"); write(w)
issue(9001, "closed", "2027-01-11T01:00:00Z")
PY
verdict "row 8b: the tabled issue closed after the leg failed -> PASS" 0 "PASS:"
scenario <<'PY'
w = base(); red_then_green(w[1], 1, "fx/suite-03", "fx/suite-02"); write(w)
PY
verdict "row 8c: a tabled and an untabled suite in one red leg -> FAIL" 1 "triage first"

# --- Row 9: every page of the run list ------------------------------------------------------------------------
scenario <<'PY'
w = [mkrun(i) for i in range(1, 11)] + [docs_only(i) for i in range(11, 41)]
w += [mkrun(i) for i in range(41, 106)]
for i, r in enumerate(w): r["created"] = T0 + dt.timedelta(minutes=10 * (i + 1))
red_then_green(w[0], 2, "fx/suite-04"); write(w)
PY
verdict "row 9: a red leg on the older page of the run list -> FAIL" 1 "triage first"

# --- Row 10: each clause, just outside and just inside ------------------------------------------------------------
scenario <<'PY'
w = base()
for r in w: set_ms(r, {label(i): 400000 for i in (1, 4, 7)})
write(w)
PY
verdict "row 10a: three new PRICE_DRIFT_ROW labels -> FAIL" 1 "clause (a) FAIL"
scenario <<'PY'
w = base()
for r in w: set_ms(r, {label(i): 399999 for i in (1, 4, 7)})
write(w)
PY
verdict "row 10a': just under the price-drift ratio -> PASS" 0 "clause (a) PASS"
scenario <<'PY'
w = base()
for r in w: set_ms(r, {label(i): 400000 for i in (2, 5, 8)})
write(w)
PY
verdict "row 10a'': drift labels already in the baseline -> PASS" 0 "clause (a) PASS"
scenario <<'PY'
w = base()
for r in w: set_ms(r, {label(i): 144000 for i in (1, 2, 3)})
write(w)
PY
verdict "row 10b: mean ratio 1.256 against 1.10 + 0.15 -> FAIL" 1 "clause (b) FAIL"
scenario <<'PY'
w = base()
for r in w: set_ms(r, {label(i): 142857 for i in (1, 2, 3)})
write(w)
PY
verdict "row 10b': mean ratio 1.250 -> PASS" 0 "clause (b) PASS"
scenario <<'PY'
w = base()
for r in w: r["legs"][0]["dur"] = 1701
write(w)
PY
verdict "row 10c: slowest-leg p50 1701 s against 0.85 x 2000 -> FAIL" 1 "clause (c) FAIL"
scenario <<'PY'
w = base()
for r in w: r["legs"][0]["dur"] = 1700
write(w)
PY
verdict "row 10c': slowest-leg p50 1700 s -> PASS" 0 "clause (c) PASS"

# --- Row 11: the cap on traced red legs ------------------------------------------------------------------------------
scenario <<'PY'
w = base(); red_then_green(w[0], 1, "fx/suite-03"); red_then_green(w[2], 2, "fx/suite-06"); write(w)
PY
verdict "row 11: two red legs, both tabled -> FAIL" 1 "2 red legs"
scenario <<'PY'
w = base(2); red_then_green(w[0], 1, "fx/suite-03"); red_then_green(w[1], 2, "fx/suite-06"); write(w)
PY
verdict "row 11b: two red legs fail at once, before five runs" 1 "2 red legs"

# --- Row 12: red legs that are easy to miss ------------------------------------------------------------------------------
scenario <<'PY'
w = base(); r = w[1]; r["conclusion"] = "cancelled"
r["legs"][1]["conclusion"] = "failure"; r["arts"][1]["rows"] = fail_row(r, 2, "fx/suite-04"); write(w)
PY
verdict "row 12a: a red leg in a cancelled run -> FAIL" 1 "triage first"
scenario <<'PY'
w = base(); r = w[1]; r["conclusion"] = "cancelled"; r["legs"][1].update(conclusion="cancelled", dur=3541); write(w)
PY
verdict "row 12b: a leg cancelled at the 60 min limit -> FAIL" 1 "triage first"
scenario <<'PY'
w = base(); r = w[1]; r["conclusion"] = "failure"
r["legs"][0]["conclusion"] = "failure"; r["arts"][0].update(rows=[], end=False); write(w)
PY
verdict "row 12c: a red leg whose artifact holds only a start row -> FAIL" 1 "triage first"
scenario <<'PY'
w = base(); r = w[1]; r["conclusion"] = "cancelled"; r["legs"][1].update(conclusion="cancelled", dur=240); write(w)
PY
verdict "row 12d: a leg cancelled after 4 minutes does not count -> PASS" 0 "PASS:"
scenario <<'PY'
w = base(); r = w[1]; r["conclusion"] = "failure"; r["legs"][1].update(conclusion="failure", step="never"); write(w)
PY
verdict "row 12e: a leg red before its test step is printed, not counted -> PASS" 0 "test step never started"

# --- Row 13: the empty baseline --------------------------------------------------------------------------------------------
sed -e 's/^BASELINE_RUNS = .*/BASELINE_RUNS = []/' -e 's/^BASELINE_MEAN_RATIO = .*/BASELINE_MEAN_RATIO = None/' \
    "$SUT" > "$WORK/tree/scripts/followthroughs/empty-baseline.sh"
scenario <<'PY'
write(base())
PY
verdict "row 13: empty baseline constants -> CANNOT ESTABLISH" 3 "baseline" "$WORK/tree/scripts/followthroughs/empty-baseline.sh"

# --- Row 14: the run's own label table ----------------------------------------------------------------------------------------
scenario <<'PY'
w = base(); r = w[1]
r["table"]["fx/suite-new"] = 3; r["arts"][2]["rows"].append(("fx/suite-new", 100, "tmp_delta=0")); write(w)
PY
verdict "row 14: a run whose head is not in the checkout is judged by its own table -> PASS" 0 "PASS:"

# --- Exit 3, its day-10 form, and the order of exits --------------------------------------------------------------------------------
scenario <<'PY'
write(base()); open(FX + "/jobs-1003-p1.json.fail", "w").close()
PY
verdict "a jobs API 500 -> CANNOT ESTABLISH" 3 "CANNOT ESTABLISH (gh/API failure)"
NOW=2027-01-20T00:00:00Z verdict "the same failure 10 days after the merge -> ACTION REQUIRED" 5 "10 days"
scenario <<'PY'
write(base()); open(FX + "/arts-1003.json.html", "w").close()
PY
verdict "a non-JSON body with gh rc 0 -> CANNOT ESTABLISH" 3 "CANNOT ESTABLISH (gh/API failure)"
scenario <<'PY'
write(base()); open(FX + "/art-100302.zip.fail", "w").close()
PY
verdict "an artifact download 500 -> CANNOT ESTABLISH" 3 "CANNOT ESTABLISH (download failure)"
scenario <<'PY'
write(base()); os.remove(FX + f"/table-{3:040x}.json"); open(FX + f"/table-{3:040x}.json.fail", "w").close()
PY
verdict "an unreadable label table -> CANNOT ESTABLISH" 3 "CANNOT ESTABLISH (gh/API failure)"
scenario <<'PY'
write(base()); open(FX + "/sleep-100101", "w").write("8")
PY
DEADLINE=4 verdict "a download past the deadline -> CANNOT ESTABLISH" 3 "CANNOT ESTABLISH (deadline)"
scenario <<'PY'
write(base(4))
PY
NOW=2027-01-19T23:59:59Z verdict "an unfilled window one second before day 10 -> NOT YET" 2 "4/5 green runs"
NOW=2027-01-20T00:00:00Z verdict "an unfilled window at day 10 -> ACTION REQUIRED" 5 "ACTION REQUIRED"
scenario <<'PY'
w = base(); w[0]["arts"][0]["expired"] = True
for r in w: r["legs"][0]["dur"] = 1999
write(w)
PY
NOW=2027-01-20T00:00:00Z verdict "a failed clause outranks lost evidence and day 10 -> FAIL" 1 "clause (c) FAIL"

# --- H2: must pass, and the sweeper's 4000-byte tail holds the verdict --------------------------------------------------------------
scenario <<'PY'
w = base(); w[0] = docs_only(1)
w[1]["conclusion"] = "cancelled"; w[1]["legs"] = [leg(w[1], k, "cancelled", dur=60) for k in range(1, N + 1)]; w[1]["arts"] = []
red_then_green(w[3], 1, "fx/suite-03"); write(w)
PY
verdict "H2: docs-only run, cancelled run, one tabled red-then-green leg -> PASS" 0 "1 red leg"
tail -c 4000 "$FX/out.log" > "$FX/tail.log"
miss=""; for i in 1003 1004 1005 1006 1007; do grep -q "$i" "$FX/tail.log" || miss="$miss $i"; done
if [ -z "$miss" ] && grep -q '^PASS:' "$FX/tail.log"; then check pass "H2: the last 4000 bytes hold the verdict and all five run ids"
else check fail "H2: the tail lacks:$miss or the verdict"; fi

# --- The 12-leg matrix of the real ci.yml -----------------------------------------------------------------------------------------------
mk_tree "$WORK/tree12" 0 || { echo "FATAL: second scratch checkout failed" >&2; exit 2; }
export FX_LEGS="$LEGS_REAL"
scenario <<'PY'
write(base(5))
PY
verdict "the unmodified ci.yml: leg count, step name and time limit are readable -> PASS" 0 "PASS:" "$WORK/tree12/scripts/followthroughs/$PROBE_NAME"
unset FX_LEGS

# --- H3: measure mode ----------------------------------------------------------------------------------------------------------------------
scenario <<'PY'
write(base(5))
PY
verdict "measure: complete runs print the mean ratio" 0 $'MEAN_RATIO\t1.000000' "$SUT" --measure --width 2 1001 1002 1003
if grep -qF $'P50_S\t1600' "$FX/out.log" && [ "$(grep -c '^RUN' "$FX/out.log")" = 3 ] \
   && ! grep -q 'PASS\|FAIL' "$FX/out.log"; then check pass "measure: p50, one row per run, no verdict word"
else check fail "measure output: $(tr '\n' '|' < "$FX/out.log")"; fi
verdict "measure: the wrong width -> incomplete" 5 "jobs=2" "$SUT" --measure --width 1 1001 1002
scenario <<'PY'
w = base(5); w[1]["arts"][1]["expired"] = True; write(w)
PY
verdict "H3: measure on a run with a lost artifact -> incomplete" 5 "run 1002" "$SUT" --measure --width 2 1001 1002
scenario <<'PY'
w = base(5); w[1]["legs"][2]["conclusion"] = "failure"; write(w)
PY
verdict "measure on a run with a red leg -> incomplete" 5 "run 1002" "$SUT" --measure --width 2 1001 1002
scenario <<'PY'
w = base(5)
for r in w:
    for a in r["arts"]: a["stamp"] = None
w[1]["legs"][2]["conclusion"] = "failure"  # the December W=4 arm has red legs
write(w)
PY
verdict "measure --ratio-only reads unstamped runs" 0 $'MEAN_RATIO\t1.000000' "$SUT" --measure --ratio-only 1001 1002
verdict "measure without a width -> usage error" 64 "usage" "$SUT" --measure 1001

# --- Accounting + exact case count (ADR-193): printf + exit, never through fail() ------------------------------------------------------------
if [ "$((passes + fails))" -ne "$cases" ]; then
  printf '[FATAL] accounting: passes+fails=%d but cases=%d\n' "$((passes + fails))" "$cases" >&2
  exit 1
fi
EXPECTED_CASES=61
if [ "$cases" -ne "$EXPECTED_CASES" ]; then
  printf '[FATAL] %d checks ran, expected exactly %d. The suite did not run to completion, or a row was added without the count.\n' "$cases" "$EXPECTED_CASES" >&2
  exit 1
fi
echo ""
echo "w2-rollout-drift-14252.test.sh: $cases checks, $passes passed, $fails failed"
[ "$fails" -eq 0 ] || exit 1
echo "All tests passed"
