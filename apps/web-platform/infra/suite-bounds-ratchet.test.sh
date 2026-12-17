#!/usr/bin/env bash
#
# Shrink-only ratchet over the infra runner's per-suite bounds (operator policy P1, 2026-12-17).
#
# A slow or timing-out suite is made faster or split onto another leg, never given a larger bound:
# raising bounds grows CI and merge-queue cycle time (policy P2: work toward <5 min, #14345). Rule
# owner: plugins/soleur/skills/test-fix-loop/references/determinism-checklist.md, section
# "Slow or timing-out tests".
#
# What is checked: the bound each suite RUNS under, observed, not read from the source. The real
# run-registered-suites.sh is executed with two stand-ins first on PATH: a `timeout` that records its
# argv and runs nothing, and a `bash` that records any suite started without a bounder and runs
# nothing. Every suite the runner's --enumerate lists must reach the bounder exactly once, as exactly
# `timeout -k 30 <int> bash <suite>`, and its <int> must equal suite-bounds-baseline.tsv (its row, or
# the baseline default when it has none). So an edit that changes an effective bound fails whatever
# its spelling (`printf -v`, `eval`, an extra `set --`, an emptied bounder, a skipped suite, a renamed
# key, an exported `timeout` function):
#   - a raised bound (a value, the default, an added entry, a removed below-default entry) -> P1;
#   - a lowered bound                                       -> TIGHTEN (tighten the baseline in this PR);
#   - a suite run unbounded, skipped, run twice or with any other argv, a stale or duplicate baseline
#     row, or a .github/ file naming a bound variable       -> CLOSED (fail closed).
# Out of scope: suites run by a dedicated or privileged workflow step, a job's `timeout-minutes` leg
# cap, env injected outside .github/ (an operator shell), and a runner written to detect the
# stand-ins. Limit: the baseline is in-tree, so a PR that raises the same value in BOTH files passes;
# the ratchet stops an accidental raise, and a deliberate co-edit of a file whose header says
# shrink-only is review's to catch.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
RUNNER="${HERE}/run-registered-suites.sh"
BASELINE="${HERE}/suite-bounds-baseline.tsv"
GH_DIR="${REPO}/.github"
REAL_BASH="$(command -v bash)"
REAL_TIMEOUT="$(command -v timeout || command -v gtimeout || true)"
if [[ -z "$REAL_TIMEOUT" ]]; then
  printf 'FATAL: no timeout/gtimeout on PATH — the runner under test could hang this suite\n' >&2
  exit 2
fi

pass=0
fail=0
ok() { pass=$((pass + 1)); printf '[ok] %s\n' "$1"; }
no() { fail=$((fail + 1)); printf '[FAIL] %s\n' "$1"; }

# Instrument self-test: ok() and no() must each move their own counter, or nothing below means anything.
ok "instrument" > /dev/null
no "instrument" > /dev/null
if [[ "$pass" -ne 1 || "$fail" -ne 1 ]]; then
  printf '[FATAL] instrument self-test: pass=%s fail=%s (want 1 and 1)\n' "$pass" "$fail" >&2
  exit 2
fi
pass=0
fail=0

# One scratch root for every case, subshells included; removed on exit.
WORK="$(mktemp -d "${TMPDIR:-/tmp}/suite-bounds-ratchet.XXXXXX")" || { printf 'FATAL: mktemp failed\n' >&2; exit 2; }
case "$WORK" in
  /tmp/?*|/var/tmp/?*|"${TMPDIR:-/nonexistent}"/?*) : ;;
  *) printf 'FATAL: scratch dir %s is not under a temp root; refusing\n' "$WORK" >&2; exit 2 ;;
esac
trap 'rm -rf "$WORK"' EXIT
newdir() { mktemp -d "$WORK/case.XXXXXX" || { printf 'FATAL: mktemp failed\n' >&2; exit 2; }; }

# observe <runner> <dir>: runs <runner> from the repo root with the stand-ins first on PATH. Writes
# <dir>/enum (one suite per line, from --enumerate) and <dir>/rec (one record per bounder or unbounded
# start: BOUND<TAB>suite<TAB>secs, BADARGV<TAB>suite<TAB>argv, UNBOUNDED<TAB>suite<TAB>-) and prints
# the runner's exit code. Inherited bound variables are removed: this measures the runner's OWN bounds
# (workflow env is the .github/ scan's job).
observe() {
  local runner="$1" d="$2" rc
  mkdir -p "$d/stub"
  cat > "$d/stub/timeout" <<STUB
#!$REAL_BASH
if [[ \$# -eq 5 && "\$1" == -k && "\$2" == 30 && "\$3" =~ ^[1-9][0-9]{0,4}\$ && "\$4" == bash ]]; then
  printf 'BOUND\t%s\t%s\n' "\$5" "\$3" >> "\$RATCHET_REC"
else
  printf 'BADARGV\t%s\t%s\n' "\${!#}" "\$*" >> "\$RATCHET_REC"
fi
exit 0
STUB
  cat > "$d/stub/bash" <<STUB
#!$REAL_BASH
case "\${1:-}" in
  *.test.sh) printf 'UNBOUNDED\t%s\t-\n' "\$1" >> "\$RATCHET_REC"; exit 0 ;;
esac
exec $REAL_BASH "\$@"
STUB
  chmod +x "$d/stub/timeout" "$d/stub/bash"
  : > "$d/rec"
  local -a clean=(env -u SOLEUR_SUITE_TIMEOUT_DEFAULT -u SOLEUR_SUITE_TIMEOUTS -u SOLEUR_TIMEOUT_BIN
    -u BASH_ENV -u ENV -u SOLEUR_INFRA_SHARD -u SOLEUR_INFRA_TIMINGS -u SOLEUR_INFRA_DIR
    SOLEUR_INFRA_MANIFEST=off JOBS=16 RATCHET_REC="$d/rec" PATH="$d/stub:$PATH")
  (cd "$REPO" && "${clean[@]}" "$REAL_BASH" "$runner" --enumerate 2>/dev/null) \
    | awk -F'\t' '$1 == "SUITE_REGISTRATION" { print $2 }' > "$d/enum"
  (cd "$REPO" && "${clean[@]}" "$REAL_TIMEOUT" -k 5 180 "$REAL_BASH" "$runner" > "$d/run.log" 2>&1)
  rc=$?
  printf '%s\n' "$rc"
}

# compare <dir> <baseline> <github-dir> <runner-rc>: one line per finding, each prefixed P1:, TIGHTEN:
# or CLOSED:. Prints nothing when every listed suite ran exactly once under its baseline bound.
compare() {
  local d="$1" baseline="$2" ghdir="$3" rc="$4" bdef
  [[ "$rc" == 0 ]] || printf 'CLOSED: the runner exited %s under the stand-ins (124 = still running after 180 s: did a suite run for real?)\n' "$rc"
  grep -q . "$d/enum" || printf 'CLOSED: the runner --enumerate listed no suites\n'
  if [[ -d "$ghdir" ]]; then
    local hits
    # Any mention, not an assignment shape: YAML has quoted keys, `env:` maps and `export` lines.
    hits=$(grep -rlE 'SOLEUR_SUITE_TIMEOUT|SOLEUR_TIMEOUT_BIN' "$ghdir" 2>/dev/null | LC_ALL=C sort | tr '\n' ' ')
    [[ -z "$hits" ]] || printf 'CLOSED: %s names a suite-bound variable outside the runner: %s\n' "${ghdir##*/}" "$hits"
  else
    printf 'CLOSED: no %s directory to scan for bound overrides\n' "$ghdir"
  fi
  # The baseline: exactly one `# default=<int>` line, then `<path><TAB><int>` rows, keys unique.
  # Integers have 1-5 digits and no leading zero (bash reads 0900 as octal, and 0 means no bound).
  [[ "$(grep -c '^# default=' "$baseline")" -eq 1 ]] || printf 'CLOSED: the baseline must have exactly one `# default=` line\n'
  bdef=$(sed -n 's/^# default=\([1-9][0-9]\{0,4\}\)$/\1/p' "$baseline" | head -n 1)
  [[ -n "$bdef" ]] || printf 'CLOSED: the baseline has no `# default=<int>` line\n'
  if grep -qvE '^[^[:space:]]+	[1-9][0-9]{0,4}$' < <(grep -v '^#' "$baseline"); then
    printf 'CLOSED: a baseline row is not `<path><TAB><int>`\n'
  fi
  awk -F '\t' -v bdef="${bdef:-0}" '
    FILENAME == ARGV[1] { if ($0 !~ /^#/ && NF == 2) { if ($1 in base) dup[$1] = 1; base[$1] = $2 } next }
    FILENAME == ARGV[2] { listed[$1] = 1; order[++m] = $1; next }
    { recs[$2]++; kind[$2] = $1; val[$2] = $3 }
    END {
      for (k in dup) printf "CLOSED: duplicate baseline row %s\n", k
      for (k in base) if (!(k in listed)) printf "CLOSED: baseline row %s names no suite the runner runs (renamed or removed? its old bound no longer applies)\n", k
      for (k in recs) if (!(k in listed)) printf "CLOSED: %s reached the bounder but --enumerate does not list it\n", k
      for (i = 1; i <= m; i++) {
        s = order[i]; want = (s in base) ? base[s] : bdef
        if (!(s in recs)) { printf "CLOSED: %s never reached the bounder (skipped, or run some other way)\n", s; continue }
        if (recs[s] > 1) { printf "CLOSED: %s was dispatched %d times\n", s, recs[s]; continue }
        if (kind[s] == "UNBOUNDED") { printf "CLOSED: %s ran with no bounder\n", s; continue }
        if (kind[s] == "BADARGV") { printf "CLOSED: %s bounder argv is not `-k 30 <int> bash <suite>`: %s\n", s, val[s]; continue }
        if (val[s] + 0 > want + 0) printf "P1: %s runs under %s s; the baseline allows %s\n", s, val[s], want
        else if (val[s] + 0 < want + 0) printf "TIGHTEN: %s runs under %s s but the baseline says %s\n", s, val[s], want
      }
    }
  ' "$baseline" "$d/enum" "$d/rec" | LC_ALL=C sort
  return 0
}

# verdict <findings>: CLEAN, or the most severe prefix present.
verdict() {
  if [[ -z "$1" ]]; then printf 'CLEAN\n'
  elif grep -q '^CLOSED:' <<< "$1"; then printf 'CLOSED\n'
  elif grep -q '^P1:' <<< "$1"; then printf 'P1\n'
  else printf 'TIGHTEN\n'
  fi
}

P1_MSG='operator policy P1 (2026-12-17) forbids adding or raising a suite bound or the default: make the suite faster or split it (plugins/soleur/skills/test-fix-loop/references/determinism-checklist.md); suite-bounds-baseline.tsv is shrink-only'

# ─────────────── the real tree ───────────────
d="$(newdir)"
rc="$(observe "$RUNNER" "$d")"
out="$(compare "$d" "$BASELINE" "$GH_DIR" "$rc")"
n_enum=$(grep -c . "$d/enum")
n_rec=$(grep -c . "$d/rec")
# Totality: the runner must list and dispatch a real population, not an empty one that trivially
# matches (229 suites on 2026-12-17; the floor tolerates normal churn).
if [[ "$n_enum" -ge 150 && "$n_rec" -eq "$n_enum" ]]; then
  ok "the runner dispatched all $n_enum listed suites through the bounder, once each"
else
  no "the runner listed $n_enum suites and the bounder saw $n_rec dispatches (want >= 150, and equal)"
fi
if [[ -z "$out" ]]; then
  ok "every suite runs under exactly its suite-bounds-baseline.tsv bound ($(grep -vc '^#' "$BASELINE") rows + default)"
else
  printf '%s\n' "$out" | head -n 20
  case "$(verdict "$out")" in
    P1) no "a suite bound was added or raised — $P1_MSG" ;;
    TIGHTEN) no "the runner is tighter than suite-bounds-baseline.tsv — tighten the baseline in this PR so the old value cannot regrow" ;;
    *) no "the bounds could not be verified as the baseline's — fail closed (first lines above)" ;;
  esac
fi

# ─────────────── self-tests over a synthesized runner ───────────────
# Each case writes a SYNTHESIZED three-suite runner and baseline (nothing read from the live tree, so a
# red on the live tree cannot also break these), applies one edit, observes it through the same
# stand-ins and grades the verdict. A case whose edit does not land is an instrument failure (rc 2).

# case_run <label> <want: P1|TIGHTEN|CLOSED|CLEAN> <python expr on s (runner)> [<python expr on b (baseline)>] [<workflow yml body>]
case_run() {
  local label="$1" want="$2" rexpr="$3" bexpr="${4:-b}" wf="${5:-}" cd got crc cout
  cd="$(newdir)"
  mkdir -p "$cd/.github/workflows"
  if ! python3 - "$cd/runner.sh" "$cd/baseline.tsv" "$rexpr" "$bexpr" <<'PY'
import sys
out_r, out_b, rexpr, bexpr = sys.argv[1:5]
s = """#!/usr/bin/env bash
SUITES=(a/one.test.sh a/two.test.sh a/three.test.sh)
if [[ "${1:-}" == --enumerate ]]; then
  for s in "${SUITES[@]}"; do printf 'SUITE_REGISTRATION\\t%s\\n' "$s"; done
  exit 0
fi
DEFAULT="${SOLEUR_SUITE_TIMEOUT_DEFAULT:-360}"
BOUNDS=("a/one.test.sh=900" "a/two.test.sh=60")
TB="$(command -v timeout)"
for s in "${SUITES[@]}"; do
  bound="$DEFAULT"
  for kv in "${BOUNDS[@]}"; do [[ "${kv%%=*}" == "$s" ]] && bound="${kv##*=}"; done
  set -- "$TB" -k 30 "$bound"
  "$@" bash "$s"
done
"""
b = """# synthesized baseline
# default=360
a/one.test.sh\t900
a/two.test.sh\t60
"""
s2 = eval(rexpr); b2 = eval(bexpr)
if s2 == s and b2 == b and rexpr != "s":
    sys.exit("edit did not land")
open(out_r, "w").write(s2); open(out_b, "w").write(b2)
PY
  then
    printf '[FATAL] self-test %s: the fixture edit did not apply (instrument)\n' "$label" >&2
    exit 2
  fi
  [[ -z "$wf" ]] || printf '%s\n' "$wf" > "$cd/.github/workflows/fixture.yml"
  crc="$(observe "$cd/runner.sh" "$cd")"
  cout="$(compare "$cd" "$cd/baseline.tsv" "$cd/.github" "$crc")"
  got="$(verdict "$cout")"
  if [[ "$got" == "$want" ]]; then
    ok "self-test $label -> $got"
  else
    no "self-test $label -> $got, want $want: $(head -n 2 <<< "$cout" | tr '\n' ' ')"
  fi
}

LOOP='  set -- "$TB" -k 30 "$bound"\n'
case_run "0 unchanged copy" CLEAN 's'
case_run "1 raise one value" P1 's.replace("two.test.sh=60", "two.test.sh=61", 1)'
case_run "2 raise the default" P1 's.replace(":-360}", ":-361}", 1)'
case_run "3 add an entry above the default" P1 's.replace("\"a/two.test.sh=60\")", "\"a/two.test.sh=60\" \"a/three.test.sh=720\")", 1)'
case_run "4 remove an entry below the default" P1 's.replace(" \"a/two.test.sh=60\"", "", 1)'
case_run "5 printf -v on the bound" P1 "s.replace('$LOOP', '  printf -v bound %s 3600\n$LOOP', 1)"
case_run "6 an assignment behind an echo" P1 "s.replace('$LOOP', '  echo x >/dev/null; bound=3600\n$LOOP', 1)"
case_run "7 arithmetic on the bound" P1 "s.replace('$LOOP', '  (( bound *= 2 ))\n$LOOP', 1)"
case_run "8 eval of a split name" P1 "s.replace('$LOOP', '  eval \"bou\"\"nd=3600\"\n$LOOP', 1)"
case_run "9 the bounder emptied" CLOSED 's.replace("set -- \"$TB\" -k 30 \"$bound\"", "set --", 1)'
case_run "10 a unit suffix on the bound" CLOSED 's.replace("-k 30 \"$bound\"", "-k 30 \"${bound}m\"", 1)'
case_run "11 a longer kill grace" CLOSED 's.replace("-k 30 ", "-k 300 ", 1)'
case_run "12 a suite skipped" CLOSED "s.replace('$LOOP', '  [[ \$s == a/three.test.sh ]] && continue\n$LOOP', 1)"
case_run "13 a default past 64-bit arithmetic" CLOSED 's.replace(":-360}", ":-18446744073709551976}", 1)'
case_run "14 an exported timeout function" CLOSED 's.replace("TB=", "timeout() { :; }; export -f timeout\nTB=", 1)'
case_run "15 a renamed suite keeps a stale row" CLOSED 's.replace("a/two.test.sh a/three", "a/two-renamed.test.sh a/three", 1)'
case_run "16 a duplicate baseline row" CLOSED 's' 'b + "a/two.test.sh\t60\n"'
case_run "17 a second baseline default" CLOSED 's.replace(":-360}", ":-900}", 1)' 'b + "# default=900\n"'
case_run "18 an octal-looking default" CLOSED 's.replace(":-360}", ":-0900}", 1)' 'b.replace("# default=360", "# default=0900", 1)'
case_run "19 a workflow env override" CLOSED 's' 'b' $'jobs:\n  t:\n    env:\n      "SOLEUR_SUITE_TIMEOUT_DEFAULT": 720'
case_run "20 shrink one value, baseline untouched" TIGHTEN 's.replace("two.test.sh=60", "two.test.sh=59", 1)'
case_run "21 shrink with the baseline tightened too" CLEAN 's.replace("two.test.sh=60", "two.test.sh=59", 1)' 'b.replace("two.test.sh\t60", "two.test.sh\t59", 1)'
case_run "22 remove an entry above the default" TIGHTEN 's.replace("\"a/one.test.sh=900\" ", "", 1)'
case_run "23 add an entry below the default" TIGHTEN 's.replace("\"a/two.test.sh=60\")", "\"a/two.test.sh=60\" \"a/three.test.sh=30\")", 1)'

# The grader itself must be able to fail: a case graded against the wrong verdict has to print [FAIL].
# It runs in a subshell, so its deliberate failure does not count here.
meta="$(case_run "meta wrong want" P1 's')"
if grep -qF '[FAIL] self-test meta wrong want -> CLEAN, want P1' <<< "$meta"; then
  ok "the self-test grader reports a verdict that differs from the one wanted"
else
  no "the self-test grader passed a case graded against the wrong verdict: $meta"
fi

printf '%s passed, %s failed\n' "$pass" "$fail"
# Anti-vacuity floor over every verdict reached (pass + fail), so a P1 red is not misreported as a
# truncated run: 2 real-tree verdicts + 24 self-tests + the grader check. The threshold sits on the
# line directly above its `if`.
total=$((pass + fail))
MIN_ASSERTIONS=27
if [[ "$total" -lt "$MIN_ASSERTIONS" ]]; then
  printf 'FAIL - only %s verdicts were reached (floor %s) — a block stopped running\n' "$total" "$MIN_ASSERTIONS"
  exit 1
fi
[[ "$fail" -eq 0 ]] || exit 1
