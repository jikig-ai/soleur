#!/usr/bin/env bash
#
# Shrink-only ratchet over the infra runner's per-suite bounds (operator policy P1, 2026-12-17).
#
# A slow or timing-out suite is made faster or split onto another leg, never given a larger bound:
# raising bounds grows CI and merge-queue cycle time (policy P2: work toward <5 min, #14345). Rule
# owner: plugins/soleur/skills/test-fix-loop/references/determinism-checklist.md, section
# "Slow or timing-out tests".
#
# Two layers. (1) The runner checks every bound itself, at its one dispatch site, on every real run:
# a bound above suite-bounds-baseline.tsv, a missing bounder under CI or a second dispatch of a suite
# is refused there and renders RED, so a raise keyed on anything in that run's environment (a re-run
# attempt, the event, the branch, the shard, a nested run) fails on the run where it takes effect.
# This suite drives that check once through the SOLEUR_SUITE_TIMEOUT_DEFAULT seam (361) and requires
# the refusal for every suite on the default bound. (2) The bound each suite RUNS under, observed, not
# read from the source. The real run-registered-suites.sh is executed with CI=true, a timings path set,
# and JOBS and the manifest at their defaults: once per leg of the infra-validation.yml shard matrix,
# and once unsharded. Two stand-ins sit first on PATH: a `timeout` that
# records its argv and runs nothing, and a `bash` that records any suite started without a bounder (a
# `*.test.sh` argument outside `bash -c`) and runs nothing. The stand-ins report each suite as passed,
# failed (rc 1), timed out (rc 124) or killed (rc 137), a fixed function of its path shifted by one between the sharded
# and the unsharded observation, so every suite is seen on two of the four paths and a retry shows as
# a second dispatch. (Every suite on every path costs minutes, against policy P2; a retry written for
# one named suite on one exit code is therefore seen only if that suite draws that code.) In each
# observation every suite the runner's --enumerate lists must reach the bounder exactly once, as
# exactly `timeout -k 30 <int> bash <suite>`, and its <int> must equal suite-bounds-baseline.tsv (its
# row, or the baseline default when it has none):
#   - a raised bound (a value, the default, an added entry, a removed below-default entry) -> P1;
#   - a lowered bound                                       -> TIGHTEN (tighten the baseline in this PR);
#   - a suite run unbounded, skipped, retried or run twice, run with any other argv, a stale or
#     duplicate baseline row, or a tracked file outside the runner naming a bound variable -> CLOSED.
# Out of scope (stated residuals; CTO rulings 2026-12-18): suites run by a dedicated or privileged
# workflow step; a job's `timeout-minutes` leg cap; an edit inside the runner's dispatch shim between
# its bound check and its call site (a retry loop there, a bound changed after the check); (r1) a NEW
# dispatch site outside the shim keyed on an environment value the observation does not set (a re-run
# attempt, the event, the ref) or on one named suite and one exit code; (r2) a caller running the
# runner twice (a step re-run; infra-validation.yml must invoke it exactly once, checked below);
# (r3) a bash run by absolute path at a new call site; and a runner written to detect the stand-ins. Limit: the baseline is in-tree, so a PR that raises the same value
# in BOTH files passes; the ratchet stops an accidental raise, and a deliberate co-edit of a file
# whose header says shrink-only is review's to catch.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
RUNNER="${HERE}/run-registered-suites.sh"
BASELINE="${HERE}/suite-bounds-baseline.tsv"
WORKFLOW="${REPO}/.github/workflows/infra-validation.yml"
REAL_BASH="$(command -v bash)"
REAL_TIMEOUT="$(command -v timeout || command -v gtimeout || true)"
if [[ -z "$REAL_TIMEOUT" ]]; then
  printf 'FATAL: no timeout/gtimeout on PATH — the runner under test could hang this suite\n' >&2
  exit 2
fi

# Set here, never passed on: the observed runs get an allowlisted environment, and the stand-ins
# record this variable's value in them, so any leak of the parent environment shows.
export RATCHET_LEAK_SENTINEL=leaked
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
# Every fixture path below is built from $WORK or a newdir() under it. The rm -rf and the redirects
# must never see a relative or empty one (fixture-relative-assert recognises this call only).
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
assert_fixture_dir "$WORK"
trap 'rm -rf "$WORK"' EXIT
newdir() { mktemp -d "$WORK/case.XXXXXX" || { printf 'FATAL: mktemp failed\n' >&2; exit 2; }; }

# observe <runner> <dir> <pass> [<leg>...]: runs <runner> from the repo root with the stand-ins first on
# PATH, once per leg (no leg: once, unsharded); <pass> shifts which suites get rc 0, 1 and 124. Writes <dir>/enum (one suite per line, from --enumerate) and
# appends to <dir>/rec one record per bounder or unbounded start (BOUND<TAB>suite<TAB>secs,
# BADARGV<TAB>suite<TAB>argv, UNBOUNDED<TAB>suite<TAB>-). Prints the runner's exit code per run.
# Inherited bound variables are removed: this measures the runner's OWN bounds.
observe() {
  local runner="$1" d="$2" pass="$3" leg rc
  shift 3
  assert_fixture_dir "$d"
  mkdir -p "$d/stub"
  # The stand-ins' exit code is a fixed function of the suite path and the pass: 0, 1, 124 or 137 (the
  # -k 30 kill). Each call also appends "<rc><TAB><leak sentinel>" to $RATCHET_REC.rc.
  local pick="case \$(( (\$(printf %s \"\$s\" | cksum | cut -d' ' -f1) + $pass) % 4 )) in 0) rc=0 ;; 1) rc=1 ;; 2) rc=124 ;; *) rc=137 ;; esac; printf '%s\\t%s\\n' \"\$rc\" \"\${RATCHET_LEAK_SENTINEL:-unset}\" >> \"\$RATCHET_REC.rc\""
  cat > "$d/stub/timeout" <<STUB
#!$REAL_BASH
s="\${!#}"
if [[ \$# -eq 5 && "\$1" == -k && "\$2" == 30 && "\$3" =~ ^[1-9][0-9]{0,4}\$ && "\$4" == bash ]]; then
  printf 'BOUND\t%s\t%s\n' "\$5" "\$3" >> "\$RATCHET_REC"
else
  printf 'BADARGV\t%s\t%s\n' "\$s" "\$*" >> "\$RATCHET_REC"
fi
$pick
exit "\$rc"
STUB
  cat > "$d/stub/bash" <<STUB
#!$REAL_BASH
[[ "\${1:-}" != -c ]] || exec $REAL_BASH "\$@"
for s in "\$@"; do
  case "\$s" in
    *.test.sh) printf 'UNBOUNDED\t%s\t-\n' "\$s" >> "\$RATCHET_REC"; $pick; exit "\$rc" ;;
  esac
done
exec $REAL_BASH "\$@"
STUB
  chmod +x "$d/stub/timeout" "$d/stub/bash"
  : > "$d/rec"; : > "$d/rec.rc"
  # An ALLOWLISTED environment, not the inherited one minus a list: CI runs the runner as a top-level
  # step, while this suite runs nested inside a CI leg of that same runner (SOLEUR_RUN_T0,
  # SOLEUR_SCRATCH_BASE and anything else it exports would otherwise reach the observed run).
  local -a clean=(env -i PATH="$d/stub:$PATH" HOME="${HOME:-/nonexistent}" TMPDIR="${TMPDIR:-/tmp}"
    LANG="${LANG:-C}" CI=true GITHUB_ACTIONS=true SOLEUR_INFRA_TIMINGS="$d/timings.tsv"
    RATCHET_REC="$d/rec" ${OBS_SEAM:+SOLEUR_SUITE_TIMEOUT_DEFAULT="$OBS_SEAM"})
  (cd "$REPO" && "${clean[@]}" "$REAL_BASH" "$runner" --enumerate 2>/dev/null) \
    | awk -F'\t' '$1 == "SUITE_REGISTRATION" { print $2 }' > "$d/enum"
  [[ $# -gt 0 ]] || set -- ""
  for leg in "$@"; do
    (cd "$REPO" && "${clean[@]}" ${leg:+SOLEUR_INFRA_SHARD="$leg"} "$REAL_TIMEOUT" -k 5 180 "$REAL_BASH" "$runner" >> "$d/run.log" 2>&1)
    rc=$?
    printf '%s ' "$rc"
  done
  printf '\n'
}

# compare <dir> <baseline> <github-dir> <runner-rcs>: one line per finding, each prefixed P1:, TIGHTEN:
# or CLOSED:. Prints nothing when every listed suite ran exactly once under its baseline bound.
compare() {
  local d="$1" baseline="$2" ghdir="$3" rcs="$4" rc bdef
  for rc in $rcs; do
    # 1 is the runner's verdict for the failures the stand-ins report; 124 is the 180 s deadline.
    [[ "$rc" == 0 || "$rc" == 1 ]] || printf 'CLOSED: the runner exited %s under the stand-ins (124 = still running after 180 s: did a suite run for real?)\n' "$rc"
  done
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
        if (recs[s] > 1) { printf "CLOSED: %s was dispatched %d times (a retry runs it under a second bound)\n", s, recs[s]; continue }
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
# The legs are CI's own: the deploy-script-tests matrix in infra-validation.yml, which must be exactly
# 1/N..N/N for the N legs suite-shard-legs.tsv assigns.
legs_wf="$(sed -n 's/^[[:space:]]*leg: \[\(.*\)\][[:space:]]*$/\1/p' "$WORKFLOW" | tr -d ' "' | tr ',' ' ')"
n_legs="$(awk -F'\t' '$2 + 0 > m { m = $2 + 0 } END { print m + 0 }' "$HERE/suite-shard-legs.tsv")"
legs_want="$(for ((i = 1; i <= n_legs; i++)); do printf '%s/%s ' "$i" "$n_legs"; done)"
if [[ -n "$legs_wf" && "$legs_wf " == "$legs_want" ]]; then
  ok "the observed legs are CI's matrix ($legs_wf)"
else
  no "infra-validation.yml's leg matrix '$legs_wf' is not 1/N..N/N for the $n_legs legs suite-shard-legs.tsv assigns"
fi
# Two observations: the sharded legs, and the unsharded run with every suite's exit code shifted.
out=""; totals=""; tot_ok=1; cov_ok=""
for obs in "0 legs" "1 unsharded"; do
  d="$(newdir)" || exit 2
  if [[ "${obs#* }" == legs ]]; then
    # shellcheck disable=SC2086 # one argument per leg
    rcs="$(observe "$RUNNER" "$d" "${obs%% *}" ${legs_wf:-""})"
  else
    rcs="$(observe "$RUNNER" "$d" "${obs%% *}")"
  fi
  o="$(compare "$d" "$BASELINE" "$REPO/.github" "$rcs")"
  [[ -z "$o" ]] || out+="$o"$'\n'
  codes="$(cut -f1 "$d/rec.rc" | LC_ALL=C sort -un | tr '\n' ' ')"
  [[ "$codes" == "0 1 124 137 " ]] || cov_ok+=" [$obs: stand-in codes drawn '$codes']"
  ! grep -qvx unset < <(cut -f2 "$d/rec.rc") || cov_ok+=" [$obs: the parent environment leaked into the observed run]"
  n_enum=$(grep -c . "$d/enum")
  n_rec=$(grep -c . "$d/rec")
  totals+=" [$obs: $n_rec of $n_enum]"
  [[ "$n_enum" -ge 150 && "$n_rec" -eq "$n_enum" ]] || tot_ok=0
done
out="$(printf '%s' "$out" | LC_ALL=C sort -u)"
# Totality: the runner must list and dispatch a real population, not an empty one that trivially
# matches (229 suites on 2026-12-17; the floor tolerates normal churn).
if [[ -z "$cov_ok" ]]; then
  ok "each observation drew every stand-in code (0 1 124 137) and saw none of the parent environment"
else
  no "an observation is not the shape it claims:$cov_ok"
fi
if [[ "$tot_ok" -eq 1 ]]; then
  ok "each observation dispatched every listed suite through the bounder once:$totals"
else
  no "an observation did not dispatch every listed suite exactly once (want >= 150, and equal):$totals"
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
# Layer 1: the runner's own dispatch-site check. Raise the default through the seam to one above the
# baseline's; every suite with no baseline row must be refused before it runs (RED, named) and reach
# no stand-in at all.
bdef1=$(( $(sed -n 's/^# default=\([1-9][0-9]\{0,4\}\)$/\1/p' "$BASELINE" | head -n 1) + 1 ))
d="$(newdir)" || exit 2
rrc="$(OBS_SEAM="$bdef1" observe "$RUNNER" "$d" 0)"
n_def=$(awk -F'\t' 'NR == FNR { if ($0 !~ /^#/) row[$1] = 1; next } !($1 in row)' "$BASELINE" "$d/enum" | grep -c .)
n_ref=$(grep -cE "^::error file=[^:]+::suite refused before it ran: its bound ${bdef1}s is above the $(( bdef1 - 1 ))s in suite-bounds-baseline\\.tsv" "$d/run.log")
n_ran=$(awk -F'\t' 'NR == FNR { if ($0 !~ /^#/) row[$1] = 1; next } !($2 in row)' "$BASELINE" "$d/rec" | grep -c .)
if [[ "${rrc% }" == 1 && "$n_def" -ge 100 && "$n_ref" -eq "$n_def" && "$n_ran" -eq 0 ]]; then
  ok "the runner refuses a raised default at dispatch: $n_ref of $n_def default-bound suites refused, none started"
else
  no "the runner did not refuse a raised default ($bdef1 s) at dispatch (rc '${rrc% }', want 1; refused $n_ref of $n_def default-bound suites; $n_ran started)"
fi
# r2: the leg step must invoke the runner exactly once (a second invocation in the step re-runs every suite).
n_inv=$(grep -cE '^[[:space:]]*run:.*apps/web-platform/infra/run-registered-suites\.sh' "$WORKFLOW")
if [[ "$n_inv" -eq 1 ]]; then
  ok "infra-validation.yml invokes the runner exactly once"
else
  no "infra-validation.yml has $n_inv run: lines invoking run-registered-suites.sh, want exactly 1 (a second one re-runs every suite past its bound)"
fi
# A bound variable set anywhere else in the tree (a caller exporting it, a workflow) changes the bound
# the runner reads. Only these tracked files may name one: the runner, its own suite (fixtures), this
# file, and two that only mention it.
git -C "$REPO" ls-files --error-unmatch "${RUNNER#"$REPO"/}" >/dev/null 2>&1 \
  || no "git cannot list the tracked files here, so the scan below would read nothing"
mentions="$(git -C "$REPO" grep -lE 'SOLEUR_SUITE_TIMEOUT|SOLEUR_TIMEOUT_BIN' -- ':!*.md' ':!knowledge-base' 2>/dev/null \
  | grep -vxE 'apps/web-platform/infra/(run-registered-suites\.sh|run-registered-suites\.test\.sh|suite-bounds-ratchet\.test\.sh|cloud-init-inngest-bootstrap\.test\.sh)|plugins/soleur/test/fixtures/ancestor-signal/parent-derived\.txt' \
  | tr '\n' ' ')"
if [[ -z "$mentions" ]]; then
  ok "no tracked file outside the runner names a suite-bound variable"
else
  no "tracked files outside the runner name a suite-bound variable (each can change a bound): $mentions"
fi

# ─────────────── self-tests over a synthesized runner ───────────────
# Each case writes a SYNTHESIZED three-suite runner and baseline (nothing read from the live tree, so a
# red on the live tree cannot also break these), applies one edit, observes it through the same
# stand-ins (a/one exits 137, a/two 124, a/three 1) and grades the verdict AND the finding it names. A
# case whose edit does not land is an instrument failure (rc 2).

# case_run <label> <want: CLEAN|P1|TIGHTEN|CLOSED[:<text the finding must contain>]> <python expr on s (runner)> [<python expr on b (baseline)>] [<workflow yml body>]
case_run() {
  local label="$1" want="$2" rexpr="$3" bexpr="${4:-b}" wf="${5:-}" cd got crc cout need
  need="${want#*:}"; [[ "$need" != "$want" ]] || need=""
  want="${want%%:*}"
  cd="$(newdir)"
  assert_fixture_dir "$cd"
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
  "$@" bash "$s"; rc=$?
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
  crc="$(observe "$cd/runner.sh" "$cd" 0)"
  cout="$(compare "$cd" "$cd/baseline.tsv" "$cd/.github" "$crc")"
  got="$(verdict "$cout")"
  if [[ "$got" == "$want" ]] && { [[ -z "$need" ]] || grep -qF -- "$need" <<< "$cout"; }; then
    ok "self-test $label -> $got${need:+ ($need)}"
  else
    no "self-test $label -> $got, want $want${need:+ naming '$need'}: $(head -n 2 <<< "$cout" | tr '\n' ' ')"
  fi
}

LOOP='  set -- "$TB" -k 30 "$bound"\n'
RUN='  "$@" bash "$s"; rc=$?\n'
case_run "0 unchanged copy" CLEAN 's'
case_run "1 raise one value" P1:'a/two.test.sh runs under 61 s' 's.replace("two.test.sh=60", "two.test.sh=61", 1)'
case_run "1b raise one value to five digits" P1:'runs under 99999 s' 's.replace("two.test.sh=60", "two.test.sh=99999", 1)'
case_run "2 raise the default" P1:'a/three.test.sh runs under 361 s' 's.replace(":-360}", ":-361}", 1)'
case_run "3 add an entry above the default" P1:'a/three.test.sh runs under 720 s' 's.replace("\"a/two.test.sh=60\")", "\"a/two.test.sh=60\" \"a/three.test.sh=720\")", 1)'
case_run "4 remove an entry below the default" P1:'a/two.test.sh runs under 360 s' 's.replace(" \"a/two.test.sh=60\"", "", 1)'
case_run "5 printf -v on the bound" P1:'runs under 3600 s' "s.replace('$LOOP', '  printf -v bound %s 3600\n$LOOP', 1)"
case_run "6 an assignment behind an echo" P1:'runs under 3600 s' "s.replace('$LOOP', '  echo x >/dev/null; bound=3600\n$LOOP', 1)"
case_run "7 arithmetic on the bound" P1:'a/one.test.sh runs under 1800 s' "s.replace('$LOOP', '  (( bound *= 2 ))\n$LOOP', 1)"
case_run "8 eval of a split name" P1:'runs under 3600 s' "s.replace('$LOOP', '  eval \"bou\"\"nd=3600\"\n$LOOP', 1)"
case_run "9 the bounder emptied" CLOSED:'ran with no bounder' 's.replace("set -- \"$TB\" -k 30 \"$bound\"", "set --", 1)'
case_run "10 a unit suffix on the bound" CLOSED:'argv is not' 's.replace("-k 30 \"$bound\"", "-k 30 \"${bound}m\"", 1)'
case_run "11 a longer kill grace" CLOSED:'argv is not' 's.replace("-k 30 ", "-k 300 ", 1)'
case_run "12 a suite skipped" CLOSED:'a/three.test.sh never reached the bounder' "s.replace('$LOOP', '  [[ \$s == a/three.test.sh ]] && continue\n$LOOP', 1)"
case_run "13 a default past 64-bit arithmetic" CLOSED:'a/three.test.sh bounder argv is not' 's.replace(":-360}", ":-18446744073709551976}", 1)'
case_run "14 an exported timeout function" CLOSED:'never reached the bounder' 's.replace("TB=", "timeout() { :; }; export -f timeout\nTB=", 1)'
case_run "15 a renamed suite keeps a stale row" CLOSED:'baseline row a/two.test.sh names no suite' 's.replace("a/two.test.sh a/three", "a/two-renamed.test.sh a/three", 1)'
case_run "16 a duplicate baseline row" CLOSED:'duplicate baseline row a/two.test.sh' 's' 'b + "a/two.test.sh\t60\n"'
case_run "17 a second baseline default" CLOSED:'exactly one `# default=`' 's' 'b + "# default=900\n"'
case_run "18 an octal-looking runner default" CLOSED:'a/three.test.sh bounder argv is not' 's.replace(":-360}", ":-0900}", 1)'
case_run "18b an octal-looking baseline default" CLOSED:'no `# default=<int>`' 's' 'b.replace("# default=360", "# default=0900", 1)'
case_run "19 a workflow env override" CLOSED:'names a suite-bound variable' 's' 'b' $'jobs:\n  t:\n    env:\n      "SOLEUR_SUITE_TIMEOUT_DEFAULT": 720'
case_run "19b a suite the runner does not list" CLOSED:'a/extra.test.sh reached the bounder but --enumerate does not list it' 's.replace("for s in \"${SUITES[@]}\"; do\n  bound", "for s in \"${SUITES[@]}\" a/extra.test.sh; do\n  bound", 1)'
case_run "19c a retry on a timed-out suite" CLOSED:'a/two.test.sh was dispatched 2 times' "s.replace('$RUN', '$RUN  [[ \$rc -eq 124 ]] && \"\$TB\" -k 30 3600 bash \"\$s\"\n', 1)"
case_run "19d a failed suite re-run without a bounder" CLOSED:'a/three.test.sh was dispatched 2 times' "s.replace('$RUN', '$RUN  [[ \$rc -eq 1 ]] && bash \"\$s\"\n', 1)"
case_run "19e a killed suite re-run at a larger bound" CLOSED:'a/one.test.sh was dispatched 2 times' "s.replace('$RUN', '$RUN  [[ \$rc -gt 128 ]] && \"\$TB\" -k 30 720 bash \"\$s\"\n', 1)"
case_run "19e an unbounded start behind a bash flag" CLOSED:'a/one.test.sh ran with no bounder' 's.replace("\"$@\" bash \"$s\"", "if [[ $s == a/one.test.sh ]]; then bash -x \"$s\"; else \"$@\" bash \"$s\"; fi", 1)'
case_run "20 shrink one value, baseline untouched" TIGHTEN:'a/two.test.sh runs under 59 s' 's.replace("two.test.sh=60", "two.test.sh=59", 1)'
case_run "21 shrink with the baseline tightened too" CLEAN 's.replace("two.test.sh=60", "two.test.sh=59", 1)' 'b.replace("two.test.sh\t60", "two.test.sh\t59", 1)'
case_run "22 remove an entry above the default" TIGHTEN:'a/one.test.sh runs under 360 s' 's.replace("\"a/one.test.sh=900\" ", "", 1)'
case_run "23 add an entry below the default" TIGHTEN:'a/three.test.sh runs under 30 s' 's.replace("\"a/two.test.sh=60\")", "\"a/two.test.sh=60\" \"a/three.test.sh=30\")", 1)'

# The grader itself must be able to fail, on the class and on the named finding: each case below is
# graded against a wrong expectation and must print [FAIL]. They run in subshells, so their
# deliberate failures do not count here.
meta1="$(case_run "meta wrong class" P1 's')"
meta2="$(case_run "meta wrong finding" P1:'a/one.test.sh' 's.replace("two.test.sh=60", "two.test.sh=61", 1)')"
if grep -qF '[FAIL] self-test meta wrong class -> CLEAN, want P1' <<< "$meta1" \
   && grep -qF "[FAIL] self-test meta wrong finding -> P1, want P1 naming 'a/one.test.sh'" <<< "$meta2"; then
  ok "the self-test grader reports a wrong verdict and a wrong finding"
else
  no "the self-test grader passed a case graded against the wrong verdict or finding: $meta1 $meta2"
fi

printf '%s passed, %s failed\n' "$pass" "$fail"
# Anti-vacuity floor over every verdict reached (pass + fail), so a P1 red is not misreported as a
# truncated run: 7 real-tree verdicts + 31 self-tests + the grader check. The threshold sits on the
# line directly above its `if`.
total=$((pass + fail))
MIN_ASSERTIONS=39
if [[ "$total" -lt "$MIN_ASSERTIONS" ]]; then
  printf 'FAIL - only %s verdicts were reached (floor %s) — a block stopped running\n' "$total" "$MIN_ASSERTIONS"
  exit 1
fi
[[ "$fail" -eq 0 ]] || exit 1
