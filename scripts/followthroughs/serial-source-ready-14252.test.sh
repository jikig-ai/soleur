#!/usr/bin/env bash
# Guard 3 for serial-source-ready-14252.sh — the PR-B precondition probe never
# reports ready on missing evidence (#14252, plan Guard 3, CTO rulings S4/S6/D2).
#
# PROPERTY. The probe exits 0 only when window M (the FIRST 5 qualifying
# main-health-monitor.yml runs past a fixed run id) and window G (the FIRST 5
# qualifying merge_group ci.yml runs past another) both hold 5 runs with
# complete light artifacts, their MEASURED label sets agree except labels whose
# registration differs between the two windows' newest head SHAs (S4), their
# totals agree in BOTH directions, and no suite regen's drift_violations flags
# has per-run values fully separated between the windows, or fewer than 5 values
# in one (#14545, CTO ruling P1). Exit classes: 2 NOT YET (short window, no
# GH_TOKEN), 1 disagree, 3 CANNOT ESTABLISH (a pinned window lost: artifacts
# gone, matrix resized, run list cut off; gh/python3 not on PATH, gh/API incl. a
# non-JSON body, download, non-zero regen, internal deadline, any uncaught
# exception, non-serial merge_group window), 78 xtrace refusal.
#
# STUB (H1). `gh` is a fixture-backed stub on PATH that answers ONLY the exact
# argv the probe and regen's imported qualification may issue, and checks that
# `gh run list` (no --repo) sees GH_REPO=jikig-ai/soleur. Any other argv logs
# STUB-UNEXPECTED and exits 64; every probe row asserts the log holds none, so
# a stub that ignored its arguments could not keep the zero-run and API-failure
# rows green (row H1 below proves the stub refuses a wrong argv).
#
# SEAMS. SOLEUR_SSR_ENUMERATE_CMD feeds per-SHA label lists (no live `.git`);
# SOLEUR_SSR_DEADLINE lowers the internal 240 s deadline for row 8. Rows 6, 7b
# and 13 run a copied tree (probe + regen + the two workflows it reads) whose regen
# is edited: the probe resolves regen from its own directory.
#
# Values are synthesized (cq-test-fixtures-synthesized-only): every run id,
# SHA, label and timing is fabricated; artifact zips are built by python3 at
# fixture time, never downloaded.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
PROBE_NAME="serial-source-ready-14252.sh"
PROBE="$HERE/$PROBE_NAME"
REGEN="$ROOT/scripts/regenerate-shard-manifest.py"

fails=0
passes=0
cases=0
pass() { printf '  PASS: %s\n' "$1"; passes=$((passes + 1)); }
fail() { printf '  FAIL: %s\n' "$1" >&2; fails=$((fails + 1)); }
# The case counter moves at the CALL site (check, or on entry to expect), never
# inside a verdict helper — so passes+fails vs cases can diverge, and the
# accounting check + floor at the tail are real constraints (ADR-193).
check() { cases=$((cases + 1)); "$@"; }

PYC_BEFORE=0; [ -e "$ROOT/scripts/__pycache__" ] && PYC_BEFORE=1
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

WORK="$(mktemp -d -t ssr-14252-test.XXXXXX)"
assert_fixture_dir "$WORK"
trap 'rm -rf "$WORK"' EXIT

# The light leg count the probe's imported qualification expects — read through
# regen's own parser, never hardcoded, so a K change moves the fixture with it.
N="$(python3 -I -B -c '
import importlib.util, sys
sys.dont_write_bytecode = True
s = importlib.util.spec_from_file_location("regen", sys.argv[1])
m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
print(m.read_ci_leg_count("test-scripts", m.CI_YML))' "$REGEN" 2>/dev/null || true)"
if [[ ! "$N" =~ ^[0-9]+$ ]] || (( N < 1 || N > 99 )); then
  echo "FATAL: cannot derive the light leg count from ci.yml via regen (got '$N')" >&2
  exit 2
fi

SHA_A="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
SHA_B="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
# The pinned cutoffs, as this suite's own literals (never read from the probe):
# fixed outside the commit by the pre-registered comment 7984430030 on #14545.
# The first id of each window is cutoff + 1, so moving a cutoff by one is caught.
CUT_M=51261786894
CUT_G=51229436453
M_IDS=(51261786899 51261786898 51261786897 51261786896 51261786895)   # newest first, as gh lists them
G_IDS=(51229436458 51229436457 51229436456 51229436455 51229436454)

FX=""
setup() {
  FX="$WORK/fx.$((++_SETUP_N))"
  assert_fixture_dir "$FX"
  export FX  # the gh stub and the enumerate seam read it
  mkdir -p "$FX/bin"
  : > "$FX/calls.log"; : > "$FX/enum.log"
  cat > "$FX/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "$FX/calls.log"
unexpected() {
  printf 'STUB-UNEXPECTED: %s\n' "$1" >> "$FX/calls.log"
  echo "gh-stub: unexpected argv: $1" >&2
  exit 64
}
serve() { # <fixture> — a sibling <fixture>.fail injects an HTTP 500;
  # <fixture>.html a non-JSON body with gh exiting 0 (an HTML 502 page)
  if [ -f "$1.fail" ]; then echo "HTTP 500: Internal Server Error (stub)" >&2; exit 1; fi
  if [ -f "$1.html" ]; then echo "<html><body>502 Bad Gateway (stub)</body></html>"; exit 0; fi
  [ -f "$1" ] || { printf 'STUB-MISSING: %s\n' "$1" >> "$FX/calls.log"; exit 64; }
  cat "$1"
}
A="repos/jikig-ai/soleur/actions"
re_jobs="^api $A/runs/([0-9]+)/jobs\\?per_page=100&page=1\$"
re_arts="^api $A/runs/([0-9]+)/artifacts\\?per_page=100&page=1\$"
re_run="^api $A/runs/([0-9]+)\$"
re_zip="^api $A/artifacts/([0-9]+)/zip\$"
case "$*" in
  "run list --workflow main-health-monitor.yml --branch main --event workflow_dispatch -L 500 --json databaseId,status,conclusion --jq .[] | [.databaseId, .status, .conclusion] | @tsv")
    [ "${GH_REPO:-}" = "jikig-ai/soleur" ] || unexpected "GH_REPO=${GH_REPO:-unset} $*"
    serve "$FX/runs-monitor.txt"; exit 0 ;;
  "run list --workflow ci.yml --event merge_group -L 500 --json databaseId,status,conclusion --jq .[] | [.databaseId, .status, .conclusion] | @tsv")
    [ "${GH_REPO:-}" = "jikig-ai/soleur" ] || unexpected "GH_REPO=${GH_REPO:-unset} $*"
    serve "$FX/runs-ci.txt"; exit 0 ;;
esac
[ "$#" -eq 2 ] && [ "$1" = "api" ] || unexpected "$*"
if [[ "$*" =~ $re_jobs ]]; then serve "$FX/jobs-${BASH_REMATCH[1]}.json"
elif [[ "$*" =~ $re_arts ]]; then
  id="${BASH_REMATCH[1]}"
  printf 'x\n' >> "$FX/arts-$id.count"   # append-only call counter
  n=$(wc -l < "$FX/arts-$id.count" | tr -d ' ')
  # The Nth listing of a run serves arts-<id>.json.<N> when present: row 9
  # drops an artifact between qualification and download.
  if [ -f "$FX/arts-$id.json.$n" ]; then serve "$FX/arts-$id.json.$n"; else serve "$FX/arts-$id.json"; fi
elif [[ "$*" =~ $re_run ]]; then serve "$FX/run-${BASH_REMATCH[1]}.json"
elif [[ "$*" =~ $re_zip ]]; then
  aid="${BASH_REMATCH[1]}"
  [ -f "$FX/sleep-$aid" ] && sleep "$(cat "$FX/sleep-$aid")"
  serve "$FX/art-$aid.zip"
else unexpected "$*"
fi
STUB
  chmod +x "$FX/bin/gh"
  cat > "$FX/enum.sh" <<'ENUM'
#!/usr/bin/env bash
# Enumerate seam: SUITE_COMMAND rows registered at SHA $1 (fixture-fed).
printf '%s\n' "$1" >> "$FX/enum.log"
[ -f "$FX/enum-$1.txt" ] || { echo "enum-stub: no fixture for $1" >&2; exit 1; }
echo "[shard] noise line the probe must ignore"
while IFS= read -r l; do printf 'SUITE_COMMAND\t%s\tbash\tfx/%s.test.sh\n' "$l" "$l"; done < "$FX/enum-$1.txt"
ENUM
  chmod +x "$FX/enum.sh"
}
_SETUP_N=0

# --- Fixture builders --------------------------------------------------------
# labels <count> -> fx/suite-01 .. fx/suite-<count>, one per line.
labels() { local i; for i in $(seq 1 "$1"); do printf 'fx/suite-%02d\n' "$i"; done; }

# mk_enum <sha> <label-file>
mk_enum() { assert_fixture_dir "$FX"; cp "$2" "$FX/enum-$1.txt"; }

# mk_profile <file> <ms> [label-count]: every label priced at <ms>.
mk_profile() {
  local out="$1" ms="$2" cnt="${3:-12}"
  assert_fixture_dir "$out"
  labels "$cnt" | while IFS= read -r l; do printf '%s\t%s\n' "$l" "$ms"; done > "$out"
}

# mk_runs <monitor|ci> <head-sha> <stamp|-> <id:kind[:profile]>...
# Writes the run list in the order given (newest first, tab-separated
# `id status conclusion`) and each run's jobs, artifacts, head SHA and leg zips.
# Kinds: ok; red (a red test-scripts leg); gone (every leg green, the light
# artifacts vanished from the listing, as expired ones do); running (in progress:
# its conclusion field is EMPTY, as gh prints it). Profile rows are dealt
# round-robin onto the N legs. Every monitor run concludes `failure`, as its red
# test-infra job makes it: the probe must ignore that.
mk_runs() {
  local wf="$1" sha="$2" stamp="$3"; shift 3
  assert_fixture_dir "$FX"
  python3 -I -B - "$FX" "$wf" "$sha" "$stamp" "$N" "$@" <<'PY'
import json, os, sys, zipfile
fx, wf, sha, stamp, n = sys.argv[1:6]
n = int(n)
listed = []
for spec in sys.argv[6:]:
    rid, kind, profile = (spec.split(":", 2) + ["", ""])[:3]
    rid = int(rid)
    if kind == "running":
        listed.append(f"{rid}\tin_progress\t\n")
        continue
    red = kind == "red"
    listed.append(f"{rid}\tcompleted\t{'failure' if red or wf == 'monitor' else 'success'}\n")
    rows = [ln.rstrip("\n").split("\t") for ln in open(profile, encoding="utf-8") if ln.strip()]
    jobs = [{"name": f"test-scripts ({k}/{n})", "status": "completed",
             "conclusion": "failure" if (red and k == 1) else "success"}
            for k in range(1, n + 1)]
    jobs += [{"name": f"test-scripts-heavy ({k}/3)", "status": "completed",
              "conclusion": "success"} for k in range(1, 4)]
    jobs.append({"name": "test-infra", "status": "completed", "conclusion": "failure"})
    json.dump({"total_count": len(jobs), "jobs": jobs},
              open(os.path.join(fx, f"jobs-{rid}.json"), "w"))
    arts = [] if kind == "gone" else [
        {"id": rid * 100 + k, "name": f"suite-timings-scripts-{k - 1}",
         "expired": False} for k in range(1, n + 1)]
    arts.append({"id": rid * 100 + 99, "name": "suite-timings-scripts-heavy-0",
                 "expired": False})
    json.dump({"total_count": len(arts), "artifacts": arts},
              open(os.path.join(fx, f"arts-{rid}.json"), "w"))
    json.dump({"id": rid, "head_sha": sha},
              open(os.path.join(fx, f"run-{rid}.json"), "w"))
    for k in range(1, n + 1):
        start = "__run_boundary_start__\t0\tbytes_tmp=1\tbytes_tmpdir=1"
        if stamp != "-":
            start += f"\tjobs={stamp}"
        body = [start]
        body += [f"{l}\t{ms}" for i, (l, ms) in enumerate(rows) if i % n == k - 1]
        body.append("__run_boundary_end__\t0\tbytes_tmp=1\tbytes_tmpdir=1")
        with zipfile.ZipFile(os.path.join(fx, f"art-{rid * 100 + k}.zip"), "w") as z:
            z.writestr("suite-timings.tsv", "\n".join(body) + "\n")
with open(os.path.join(fx, f"runs-{wf}.txt"), "w") as f:
    f.write("".join(listed))
PY
}

# mk_window <monitor|ci> <head-sha> <profile> <stamp|-> <count> [profile-of-run]...
# The oldest <count> runs of the window, all qualifying. Extra arguments give the
# runs their own profiles, newest first; the rest use <profile>.
mk_window() {
  local wf="$1" sha="$2" profile="$3" stamp="$4" q="$5" i; shift 5
  local -a ids specs=()
  if [ "$wf" = monitor ]; then ids=("${M_IDS[@]}"); else ids=("${G_IDS[@]}"); fi
  ids=("${ids[@]:$((${#ids[@]} - q))}")
  for i in "${ids[@]}"; do specs+=("$i:ok:${1:-$profile}"); [ "$#" -eq 0 ] || shift; done
  mk_runs "$wf" "$sha" "$stamp" "${specs[@]}"
}

# with_ms <out> <label-number> <ms|-> [base]: a copy of base (default the healthy
# profile) with one suite repriced, or not measured at all (`-`).
with_ms() {
  local out="$1" l="fx/suite-$2" ms="$3" base="${4:-$FX/prof.tsv}"
  assert_fixture_dir "$out"
  awk -F'\t' -v OFS='\t' -v l="$l" -v ms="$ms" \
    '$1 == l { if (ms == "-") next; $2 = ms } { print }' "$base" > "$out"
}

# Baseline healthy fixture: both windows full, same head SHA, identical profile.
mk_healthy() {
  assert_fixture_dir "$FX"
  labels 12 > "$FX/reg.txt"; mk_enum "$SHA_A" "$FX/reg.txt"
  mk_profile "$FX/prof.tsv" 100000
  mk_window monitor "$SHA_A" "$FX/prof.tsv" - 5
  mk_window ci "$SHA_A" "$FX/prof.tsv" 1 5
}

# mk_tree: a copied tree (probe + regen + the two workflows regen reads); echo
# the copied probe path. The probe resolves regen from its own directory.
mk_tree() {
  local t="$FX/tree"
  assert_fixture_dir "$t"
  assert_fixture_dir "$ROOT"
  mkdir -p "$t/scripts/followthroughs" "$t/.github/workflows"
  cp "$PROBE" "$t/scripts/followthroughs/$PROBE_NAME"
  cp "$REGEN" "$t/scripts/regenerate-shard-manifest.py"
  cp "$ROOT/.github/workflows/ci.yml" "$ROOT/.github/workflows/main-health-monitor.yml" \
     "$t/.github/workflows/"
  printf '%s\n' "$t/scripts/followthroughs/$PROBE_NAME"
}

# run_probe [probe-path] -> rc; stdout in $FX/out.log, stderr in $FX/err.log.
run_probe() {
  local p="${1:-$PROBE}"
  assert_fixture_dir "$FX"
  PATH="$FX/bin:$PATH" GH_TOKEN=fake \
    SOLEUR_SSR_ENUMERATE_CMD="bash $FX/enum.sh" \
    SOLEUR_SSR_DEADLINE="${SOLEUR_SSR_DEADLINE:-}" \
    bash "$p" >"$FX/out.log" 2>"$FX/err.log"
  echo $?
}

# expect <label> <want-rc> <stream:out|err> <fixed-string the probe must print> [probe-path]
# Asserts the exit code AND the probe's own class line, and that the gh stub saw
# no argv outside its contract.
expect() {
  local label="$1" want="$2" stream="$3" needle="$4" p="${5:-$PROBE}" rc
  cases=$((cases + 1))
  rc="$(run_probe "$p")"
  if [ "$rc" != "$want" ]; then
    fail "$label: rc=$rc, want $want — out: $(tail -3 "$FX/out.log" | tr '\n' '|') err: $(tail -4 "$FX/err.log" | tr '\n' '|')"
  elif ! grep -qF -- "$needle" "$FX/$stream.log"; then
    fail "$label: rc=$rc but $stream lacks '$needle' — $(tail -4 "$FX/$stream.log" | tr '\n' '|')"
  elif grep -q '^STUB-UNEXPECTED' "$FX/calls.log"; then
    fail "$label: probe issued an argv outside the stub contract: $(grep '^STUB-UNEXPECTED' "$FX/calls.log" | head -2 | tr '\n' '|')"
  else
    pass "$label (rc=$rc)"
  fi
}

echo "=== serial-source-ready-14252 guard (N=$N light legs) ==="

# --- Preconditions -------------------------------------------------------------
setup; assert_fixture_dir "$FX"; mk_healthy
rc="$(env -u GH_TOKEN PATH="$FX/bin:$PATH" bash "$PROBE" >/dev/null 2>&1; echo $?)"
if [ "$rc" = 2 ]; then check pass "no GH_TOKEN -> NOT YET (rc=2)"; else check fail "no GH_TOKEN: rc=$rc want 2"; fi
rc="$(PATH="$FX/bin:$PATH" GH_TOKEN=fake bash -x "$PROBE" >/dev/null 2>&1; echo $?)"
if [ "$rc" = 78 ]; then check pass "xtrace with a live GH_TOKEN -> refused (rc=78)"; else check fail "xtrace: rc=$rc want 78"; fi

# A missing gh or python3 is a broken environment: CANNOT ESTABLISH (3), never
# NOT YET (2) — waiting does not fix it. PATH holds only what the probe runs
# before the check (dirname, plus the other binary), under a scrubbed env.
BASH_BIN="$(command -v bash)"
mkdir -p "$FX/nogh" "$FX/nopy"
ln -s "$(command -v dirname)" "$FX/nogh/dirname"; ln -s "$(command -v python3)" "$FX/nogh/python3"
ln -s "$(command -v dirname)" "$FX/nopy/dirname"; ln -s "$FX/bin/gh" "$FX/nopy/gh"
for _ssr_t in gh python3; do
  _ssr_d="$FX/nogh"; [ "$_ssr_t" = python3 ] && _ssr_d="$FX/nopy"
  rc="$(env -i PATH="$_ssr_d" HOME="$FX" FX="$FX" GH_TOKEN=fake "$BASH_BIN" "$PROBE" >"$FX/out.log" 2>"$FX/err.log"; echo $?)"
  if [ "$rc" = 3 ] && grep -qF "CANNOT ESTABLISH (env): $_ssr_t not on PATH" "$FX/err.log"; then
    check pass "$_ssr_t not on PATH -> CANNOT ESTABLISH (env) (rc=3)"
  else
    check fail "$_ssr_t not on PATH: rc=$rc want 3 — $(tr '\n' '|' < "$FX/err.log")"
  fi
done

# --- H1: the stub asserts its argv ----------------------------------------------
setup; assert_fixture_dir "$FX"; mk_healthy
# Each call is the probe's exact monitor query with ONE defect.
H1_JQ='.[] | [.databaseId, .status, .conclusion] | @tsv'
rc="$(PATH="$FX/bin:$PATH" GH_REPO=jikig-ai/soleur gh run list --workflow main-health-monitor.yml \
      --branch main --event workflow_dispatch --status completed -L 500 \
      --json databaseId,status,conclusion --jq "$H1_JQ" >/dev/null 2>&1; echo $?)"
rc2="$(env -u GH_REPO PATH="$FX/bin:$PATH" gh run list --workflow main-health-monitor.yml \
      --branch main --event workflow_dispatch -L 500 \
      --json databaseId,status,conclusion --jq "$H1_JQ" >/dev/null 2>&1; echo $?)"
rc3="$(PATH="$FX/bin:$PATH" GH_REPO=jikig-ai/soleur gh run list --workflow main-health-monitor.yml \
      --branch main --event workflow_dispatch -L 500 \
      --json databaseId,status,conclusion --jq "$H1_JQ" >/dev/null 2>&1; echo $?)"
if [ "$rc" = 64 ] && [ "$rc2" = 64 ] && [ "$rc3" = 0 ] && [ "$(grep -c '^STUB-UNEXPECTED' "$FX/calls.log")" = 2 ]; then
  check pass "H1: stub refuses a --status monitor list and a GH_REPO-less list (64, logged), and accepts the exact query"
else
  check fail "H1: stub accepted a wrong argv, or refused the right one (rc=$rc rc2=$rc2 rc3=$rc3) — a canned stub would keep rows vacuously green"
fi

# --- PASS: both windows full and agreeing ----------------------------------------
setup; assert_fixture_dir "$FX"; mk_healthy
expect "both windows full, identical, same head -> PASS" 0 out "PASS:"
ids_ok=1
for i in "${M_IDS[@]}" "${G_IDS[@]}"; do grep -q "\b$i\b" "$FX/out.log" || ids_ok=0; done
if [ "$ids_ok" = 1 ]; then check pass "PASS output carries all 10 run ids (both windows)"
else check fail "PASS output lacks a window run id: $(tr '\n' '|' < "$FX/out.log")"; fi
if grep -q -- '--branch main --event workflow_dispatch -L 500 ' "$FX/calls.log" \
   && grep -q -- '--event merge_group -L 500 ' "$FX/calls.log"; then
  check pass "both windows were selected through regen's pinned qualification argv"
else check fail "qualification argv missing from calls.log"; fi

# --- Row 1: empty monitor window -> NOT YET --------------------------------------
setup; assert_fixture_dir "$FX"; mk_healthy; : > "$FX/runs-monitor.txt"
expect "row 1: zero monitor runs -> NOT YET" 2 out "NOT YET:"

# --- Row 2: four qualifying runs past the cutoff -> NOT YET ------------------------
# A run AT the cutoff id qualifies on every other count and must stay outside the
# window (the cutoff is exclusive); row 2 also lists a red-leg run.
setup; assert_fixture_dir "$FX"; mk_healthy
mk_runs monitor "$SHA_A" - "${M_IDS[0]}:red:$FX/prof.tsv" "${M_IDS[1]}:ok:$FX/prof.tsv" \
  "${M_IDS[2]}:ok:$FX/prof.tsv" "${M_IDS[3]}:ok:$FX/prof.tsv" "${M_IDS[4]}:ok:$FX/prof.tsv" \
  "$CUT_M:ok:$FX/prof.tsv"
expect "row 2: 4 qualifying monitor runs past the cutoff, a red-leg run, one AT the cutoff -> NOT YET" 2 out "holds 4/5"
setup; assert_fixture_dir "$FX"; mk_healthy
mk_runs ci "$SHA_A" 1 "${G_IDS[1]}:ok:$FX/prof.tsv" "${G_IDS[2]}:ok:$FX/prof.tsv" \
  "${G_IDS[3]}:ok:$FX/prof.tsv" "${G_IDS[4]}:ok:$FX/prof.tsv" "$CUT_G:ok:$FX/prof.tsv"
expect "row 2b: 4 qualifying merge_group runs past the cutoff, one AT the cutoff -> NOT YET" 2 out "holds 4/5"

# --- Row 3: one-way comparison (mirror rows) ---------------------------------------
setup; assert_fixture_dir "$FX"; mk_healthy
mk_profile "$FX/low.tsv" 80000
mk_window monitor "$SHA_A" "$FX/low.tsv" - 5
expect "row 3a: monitor window 20% lower than merge_group -> FAIL" 1 err "total measured weight"
setup; assert_fixture_dir "$FX"; mk_healthy
mk_profile "$FX/high.tsv" 120000
mk_window monitor "$SHA_A" "$FX/high.tsv" - 5
expect "row 3b: monitor window 20% higher than merge_group -> FAIL" 1 err "total measured weight"

# --- Row 4: a monitor leg missing two labels, registration unchanged -> FAIL -------
setup; assert_fixture_dir "$FX"; mk_healthy
mk_enum "$SHA_B" "$FX/reg.txt"           # different head, same registration
head -n 10 "$FX/prof.tsv" > "$FX/short.tsv"
mk_window monitor "$SHA_B" "$FX/short.tsv" - 5
expect "row 4: monitor window missing 2 labels (registration unchanged) -> FAIL" 1 err "fx/suite-11"
if grep -qF "fx/suite-12" "$FX/err.log"; then check pass "row 4: both missing labels are named"
else check fail "row 4: fx/suite-12 not named: $(tr '\n' '|' < "$FX/err.log")"; fi

# --- H2: a label added between the two heads is listed and does not fail -----------
setup; assert_fixture_dir "$FX"; mk_healthy
labels 13 > "$FX/reg13.txt"; mk_enum "$SHA_B" "$FX/reg13.txt"
mk_profile "$FX/prof13.tsv" 100000 13
mk_window ci "$SHA_B" "$FX/prof13.tsv" 1 5
expect "H2: label registered only at merge_group head -> PASS, listed" 0 out "fx/suite-13"
if grep -qx "$SHA_A" "$FX/enum.log" && grep -qx "$SHA_B" "$FX/enum.log"; then
  check pass "H2: the enumerate seam ran at both windows' newest head SHAs"
else
  check fail "H2: enumerate seam calls: $(tr '\n' ' ' < "$FX/enum.log")"
fi

# --- Row 5: gh API failure inside regen's qualification -> CANNOT ESTABLISH --------
setup; assert_fixture_dir "$FX"; mk_healthy; : > "$FX/jobs-${M_IDS[2]}.json.fail"
expect "row 5: jobs API 500 during qualification -> CANNOT ESTABLISH" 3 err "CANNOT ESTABLISH (gh/API failure)"
setup; assert_fixture_dir "$FX"; mk_healthy; : > "$FX/art-${G_IDS[3]}03.zip.fail"
expect "row 5b: artifact download 500 -> CANNOT ESTABLISH" 3 err "CANNOT ESTABLISH (download failure)"

# --- Row 5c: gh exits 0 with a non-JSON body (an HTML 502 page) -> CANNOT ESTABLISH --
# json.loads raises ValueError, not regen's SystemExit: it must not escape as
# Python's exit 1 (= FAIL, "windows disagree") with a traceback.
setup; assert_fixture_dir "$FX"; mk_healthy; : > "$FX/jobs-${M_IDS[2]}.json.html"
expect "row 5c: non-JSON gh body with rc 0 -> CANNOT ESTABLISH" 3 err "raised JSONDecodeError"
if grep -q 'Traceback' "$FX/err.log"; then
  check fail "row 5c: a Python traceback reached stderr: $(grep -m1 -A2 Traceback "$FX/err.log" | tr '\n' '|')"
else
  check pass "row 5c: no Python traceback on stderr"
fi

# --- Row 5d: an exception outside api() -> exit 3 via the excepthook ----------------
# The deciding pass re-lists the third monitor run (listing 2) and reads an artifact id that
# is not an integer: int() raises ValueError in the probe's own code.
setup; assert_fixture_dir "$FX"; mk_healthy
python3 -I -B - "$FX/arts-${M_IDS[2]}.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
d["artifacts"][0]["id"] = "not-an-int"
json.dump(d, open(p + ".2", "w"))
PY
expect "row 5d: uncaught ValueError in the probe -> CANNOT ESTABLISH (internal error)" 3 err "CANNOT ESTABLISH (internal error): uncaught ValueError"

# --- Row 6: a non-zero regen exit is never a verdict --------------------------------
setup; assert_fixture_dir "$FX"; mk_healthy
T="$(mk_tree)"; TR="$FX/tree/scripts/regenerate-shard-manifest.py"
python3 -I -B - "$TR" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
s = s.replace("def main():\n", "def main():\n    die('injected regen failure (stub regen)')\n", 1)
open(p, "w").write(s)
PY
if grep -q "injected regen failure" "$TR"; then
  expect "row 6: stub regen exiting 2 -> CANNOT ESTABLISH, not FAIL" 3 err "CANNOT ESTABLISH (regen exited 2" "$T"
else
  check fail "row 6: regen stub injection did not land"
fi
setup; assert_fixture_dir "$FX"; mk_healthy
python3 -I -B - "$FX/art-${M_IDS[4]}05.zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("suite-timings.tsv", "fx/suite-05\tnot-a-number\n")
PY
expect "row 6b: regen subprocess dies on a malformed timing row -> CANNOT ESTABLISH" 3 err "CANNOT ESTABLISH (regen exited 2"

# --- Row 7: thresholds are regen's, imported — never copied ------------------------
# fx/suite-01 runs 2.33x and +40 s slower on merge_group (per-suite drift at
# DRIFT_SUITE_FACTOR=1.5) while the total moves ~3.5% (under DRIFT_TOTAL_PCT).
setup; assert_fixture_dir "$FX"; mk_healthy
sed 's/^fx\/suite-01\t.*/fx\/suite-01\t30000/' "$FX/prof.tsv" > "$FX/m7.tsv"
sed 's/^fx\/suite-01\t.*/fx\/suite-01\t70000/' "$FX/prof.tsv" > "$FX/g7.tsv"
mk_window monitor "$SHA_A" "$FX/m7.tsv" - 5
mk_window ci "$SHA_A" "$FX/g7.tsv" 1 5
expect "row 7a: one suite 2.33x slower under regen's factor 1.5 -> FAIL" 1 err "per-suite drift 'fx/suite-01'"
rm -f "$FX"/arts-*.count
T="$(mk_tree)"; TR="$FX/tree/scripts/regenerate-shard-manifest.py"
sed -i 's/^DRIFT_SUITE_FACTOR = 1\.5$/DRIFT_SUITE_FACTOR = 3.0/' "$TR"
if grep -q '^DRIFT_SUITE_FACTOR = 3\.0$' "$TR"; then
  expect "row 7b: same windows, copied regen with DRIFT_SUITE_FACTOR=3.0 -> PASS (verdict flips)" 0 out "PASS:" "$T"
else
  check fail "row 7b: DRIFT_SUITE_FACTOR edit did not land in the copied regen"
fi

# --- Row 7c: the mirror of 7a — the monitor window is the slower one --------------
setup; assert_fixture_dir "$FX"; mk_healthy
with_ms "$FX/s30.tsv" 01 30000; with_ms "$FX/s70.tsv" 01 70000
mk_window monitor "$SHA_A" "$FX/s70.tsv" - 5
mk_window ci "$SHA_A" "$FX/s30.tsv" 1 5
expect "row 7c: one suite 2.33x slower on the monitor -> FAIL" 1 err "window M vs window G as baseline: per-suite drift 'fx/suite-01'"

# --- Row 8: the internal deadline bounds the deciding pass --------------------------
setup; assert_fixture_dir "$FX"; mk_healthy; echo 8 > "$FX/sleep-${G_IDS[4]}01"
SOLEUR_SSR_DEADLINE=4 expect "row 8: a download sleeping past a 4 s deadline -> CANNOT ESTABLISH" 3 err "CANNOT ESTABLISH (deadline)"

# --- Row 9: an artifact gone between qualification and download -> window lost -----
# A pinned window never refills, so waiting does not help: 3, not 2.
setup; assert_fixture_dir "$FX"; mk_healthy
python3 -I -B - "$FX/arts-${M_IDS[2]}.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
del d["artifacts"][2]
d["total_count"] -= 1
json.dump(d, open(p + ".2", "w"))
PY
expect "row 9: an artifact gone mid-sweep -> CANNOT ESTABLISH (pinned window lost)" 3 err "CANNOT ESTABLISH (pinned window lost): window M run ${M_IDS[2]}"

# --- Row 10: a jobs=2 merge_group artifact -> CANNOT ESTABLISH ----------------------
setup; assert_fixture_dir "$FX"; mk_healthy
mk_window ci "$SHA_A" "$FX/prof.tsv" 2 5
expect "row 10: jobs=2 merge_group window -> CANNOT ESTABLISH" 3 err "merge_group window is no longer serial"

# --- Rows 11-13: a flagged suite fails only on separated values ----------------------
# noisy_m: suite-01 at 30 s in four monitor runs and 70 s in the oldest. Against
# 70 s x5 on merge_group its median drifts 2.33x (flagged) and the ranges touch.
noisy_m() {
  with_ms "$FX/s30.tsv" 01 30000; with_ms "$FX/s70.tsv" 01 70000
  mk_window monitor "$SHA_A" "$FX/s30.tsv" - 5 "$FX/s30.tsv" "$FX/s30.tsv" "$FX/s30.tsv" "$FX/s30.tsv" "$FX/s70.tsv"
  mk_window ci "$SHA_A" "$FX/s70.tsv" 1 5
}
setup; assert_fixture_dir "$FX"; mk_healthy; noisy_m
expect "row 11a: a flagged suite whose per-run ranges touch -> PASS" 0 out "PASS:"
if grep -qE "^  noise, not failed: window G vs window M .*per-suite drift 'fx/suite-01': .*M 30000-70000 ms, G 70000-70000 ms: overlapping\$" "$FX/out.log"; then
  check pass "row 11a: the overlapping suite is listed as noise with both ranges"
else check fail "row 11a: noise line missing or without ranges: $(tr '\n' '|' < "$FX/out.log")"; fi

setup; assert_fixture_dir "$FX"; mk_healthy; noisy_m
with_ms "$FX/m30.tsv" 02 30000 "$FX/s30.tsv"; with_ms "$FX/m70.tsv" 02 30000 "$FX/s70.tsv"
with_ms "$FX/g.tsv" 02 70000 "$FX/s70.tsv"
mk_window monitor "$SHA_A" "$FX/m30.tsv" - 5 "$FX/m30.tsv" "$FX/m30.tsv" "$FX/m30.tsv" "$FX/m30.tsv" "$FX/m70.tsv"
mk_window ci "$SHA_A" "$FX/g.tsv" 1 5
expect "row 11b: one suite overlaps, the next is separated -> FAIL" 1 err "per-suite drift 'fx/suite-02'"

# Rows 12: the ranges overlap, but one window measured the suite in 4 of 5 runs.
setup; assert_fixture_dir "$FX"; mk_healthy; noisy_m
with_ms "$FX/none.tsv" 01 -
mk_window monitor "$SHA_A" "$FX/s30.tsv" - 5 "$FX/none.tsv" "$FX/s30.tsv" "$FX/s30.tsv" "$FX/s30.tsv" "$FX/s70.tsv"
expect "row 12a: a flagged suite with 4 values in window M -> FAIL" 1 err "4 value(s) in window M"
setup; assert_fixture_dir "$FX"; mk_healthy; noisy_m
with_ms "$FX/none.tsv" 01 -
mk_window ci "$SHA_A" "$FX/s70.tsv" 1 5 "$FX/none.tsv"
expect "row 12b: a flagged suite with 4 values in window G -> FAIL" 1 err "4 value(s) in window G"

# Row 13: 11a's data, but regen words its per-suite message differently, so the
# string cannot be tied to one label: it fails, it is never written off as noise.
setup; assert_fixture_dir "$FX"; mk_healthy; noisy_m
T="$(mk_tree)"; TR="$FX/tree/scripts/regenerate-shard-manifest.py"
sed -i 's/f"per-suite drift {l!r}: /f"suite {l!r} drifted: /' "$TR"
if grep -qF 'f"suite {l!r} drifted: ' "$TR"; then
  expect "row 13: a violation string no label explains -> FAIL" 1 err "suite 'fx/suite-01' drifted" "$T"
else
  check fail "row 13: the message edit did not land in the copied regen"
fi

# --- Row 15: the FIRST 5 past the cutoff, not the newest 5 --------------------------
# Oldest to newest: a red run, 5 qualifying, a 6th qualifying, one in progress.
setup; assert_fixture_dir "$FX"; mk_healthy
mk_runs monitor "$SHA_A" - "51261786902:running" "51261786901:ok:$FX/prof.tsv" \
  "51261786900:ok:$FX/prof.tsv" "51261786899:ok:$FX/prof.tsv" "51261786898:ok:$FX/prof.tsv" \
  "51261786897:ok:$FX/prof.tsv" "51261786896:ok:$FX/prof.tsv" "51261786895:red:$FX/prof.tsv"
expect "row 15: the first 5 qualifying runs are the window, listed newest first -> PASS" 0 out \
  "runs: 51261786900,51261786899,51261786898,51261786897,51261786896 (head"

# --- Row 16: an expired pinned run is reported, and before a short window hides it --
# Window M is short AND window G's second run lost its artifacts, with enough later
# runs to refill G: 3 naming the run, not NOT YET and not a slid window.
setup; assert_fixture_dir "$FX"; mk_healthy
mk_window monitor "$SHA_A" "$FX/prof.tsv" - 4
mk_runs ci "$SHA_A" 1 "51229436459:ok:$FX/prof.tsv" "51229436458:ok:$FX/prof.tsv" \
  "51229436457:ok:$FX/prof.tsv" "51229436456:ok:$FX/prof.tsv" \
  "51229436455:gone:$FX/prof.tsv" "51229436454:ok:$FX/prof.tsv"
expect "row 16: a pinned run's artifacts are gone while window M is short -> CANNOT ESTABLISH" 3 err \
  "CANNOT ESTABLISH (pinned window lost): window G (ci.yml merge_group): run 51229436455"

# --- Row 17: a run list cut off before the cutoff ------------------------------------
# 500 rows, all past the cutoff; the oldest 5 are the healthy window, so a probe that
# did not notice the cut would PASS.
setup; assert_fixture_dir "$FX"; mk_healthy
seq 51261787394 -1 51261786895 | awk -v OFS='\t' '{ print $1, "completed", "failure" }' > "$FX/runs-monitor.txt"
expect "row 17: a 500-row list that never reaches the cutoff -> CANNOT ESTABLISH" 3 err \
  "CANNOT ESTABLISH (pinned window lost): window M (main-health-monitor.yml): "

# --- Hygiene: importing regen leaves no bytecode cache --------------------------------
if [ "$PYC_BEFORE" = 0 ] && [ -e "$ROOT/scripts/__pycache__" ]; then
  check fail "a bytecode cache appeared under scripts/__pycache__ (importlib without dont_write_bytecode)"
else
  check pass "no bytecode cache written under scripts/ by the probe's regen import"
fi

# --- Accounting + ASSERTION FLOOR (ADR-193) ---------------------------------------
# printf + exit, NEVER through fail(): a neutered fail(), an early exit 0 or a
# deleted block of rows cannot keep the suite green.
if [ "$((passes + fails))" -ne "$cases" ]; then
  printf '[FATAL] accounting: passes+fails=%d but cases=%d — a verdict was counted or discarded without its pair.\n' "$((passes + fails))" "$cases" >&2
  exit 1
fi
MIN_CASES=40
if [ "$cases" -lt "$MIN_CASES" ]; then
  printf '[FATAL] anti-vacuity floor: only %d check(s) ran, expected >= %d. The suite did not run to completion.\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi

echo ""
echo "serial-source-ready-14252.test.sh: $cases checks, $passes passed, $fails failed"
[ "$fails" -eq 0 ] || exit 1
echo "All tests passed"
