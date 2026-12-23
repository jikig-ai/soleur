#!/usr/bin/env bash
# Guard 2 (#14320) -- exit-code harness for the follow-through probe
# scripts/followthroughs/required-check-single-hop-14320.sh.
#
# PROPERTY. The probe exits 0 only when, for each of the three collapsed workflows on both `pull_request` and
# `merge_group`, at least 5 completed runs created after the floor exist and EVERY sampled run's latest-attempt job
# list has no `detect-changes` / `plan_pr` / `verify-upstream-blobs` job, no non-skipped `preflight`, and the
# required job as its only non-skipped job. 1 on any violating run, or a cell still below 5 runs more than
# DEADLINE_DAYS (14) after the floor; 2 NOT YET (a cell below 5, inside the deadline); 3 CANNOT ESTABLISH (any read,
# parse, shallow, non-repo or missing-tool failure); 78 under xtrace with GH_TOKEN set (CTO ruling D6).
#
# HOW. A stub `gh` serves the runs listings and the jobs reads from this suite's scratch dir (the fixture dir is read
# from a file next to the stub, so the `env -i` row needs no extra variable) and logs every endpoint. The clock and the
# floor are injected through RCSH_NOW_EPOCH / RCSH_PROBE_FLOOR, except in the git-history rows, which build a throwaway
# repository (constructed env: no inherited GIT_* variable, no global or system config) holding a copy of the probe.
# The fake gh does no server-side filtering, so a pre-floor fixture run reaches the probe and must be dropped there.
# Fixtures are synthesized (run ids are small integers); nothing is written outside a mktemp dir.
#
# Run: bash scripts/followthroughs/required-check-single-hop-14320.test.sh

# SC2016: the mutant anchors below are literal probe text ($floor, $live are jq variables, never shell expansions).
# SC2329: the b_* fixture builders are invoked indirectly, by name, through mutant().
# shellcheck disable=SC2016,SC2329
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"
case "$REPO_ROOT" in
  "" | / | // | /.) printf 'FATAL: repo root resolved to %q\n' "$REPO_ROOT" >&2; exit 2 ;;
  /*) : ;;
  *) printf 'FATAL: repo root %q is relative\n' "$REPO_ROOT" >&2; exit 2 ;;
esac
PROBE="$HERE/required-check-single-hop-14320.sh"
PROBE_REL='scripts/followthroughs/required-check-single-hop-14320.sh'
command -v jq >/dev/null 2>&1 || { printf 'FATAL: jq is required\n' >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { printf 'FATAL: python3 is required\n' >&2; exit 2; }

PASS=0
FAIL=0
ROWS=0
pass() { printf '  pass: %s\n' "$1"; PASS=$((PASS + 1)); }
fail() { printf '  FAIL: %s\n' "$1"; FAIL=$((FAIL + 1)); }
row() { ROWS=$((ROWS + 1)); printf -- '-- %s\n' "$1"; }
# The canonical fixture-dir assertion (byte-equal to plugins/soleur/test/test-helpers.sh; fixture-dir-operand-assert pins the
# copies): mk_git_repo's `git -C "$d"` writes must not reach the caller's repository through an empty or relative operand.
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

WORK="$(mktemp -d "$TMPDIR/rcsh-14320.XXXXXXXX")" || exit 2
assert_fixture_dir "$WORK"
trap 'rm -rf -- "$WORK"' EXIT

# instrument self-test: both helpers must move their counters, else every row below is uninterpretable
pass "self-test" >/dev/null; fail "self-test" >/dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then printf 'FATAL: instrument self-test: pass()/fail() did not each record\n'; exit 1; fi
PASS=0; FAIL=0

FLOOR="2026-12-19T10:00:00Z"
FLOOR_EPOCH="$(date -u -d "$FLOOR" +%s)"
NOW_IN=$((FLOOR_EPOCH + 3 * 86400))      # inside the 14-day deadline
NOW_LATE=$((FLOOR_EPOCH + 15 * 86400))   # past it

WFS=(apply-sentry-infra.yml apply-rundevoo-infra.yml vendor-pin-verify.yml)
EVS=(pull_request merge_group)
declare -A REQ=(
  [apply-sentry-infra.yml]=sentry-destroy-required
  [apply-rundevoo-infra.yml]=rundevoo-destroy-required
  [vendor-pin-verify.yml]=vendor-pin-required
)
declare -A WFI=([apply-sentry-infra.yml]=1 [apply-rundevoo-infra.yml]=2 [vendor-pin-verify.yml]=3)
declare -A EVI=([pull_request]=1 [merge_group]=2)

# ── the stub gh ──────────────────────────────────────────────────────────────────────────────────────────────
STUBBIN="$WORK/bin"
mkdir -p "$STUBBIN"
cat >"$STUBBIN/gh" <<'STUB'
#!/usr/bin/env bash
FX="$(cat "$(dirname "$0")/fx")"
# The stub writes only into a case fixture dir new_case created; anything else
# (an empty or foreign fx file) stops it before its first write.
case "$FX" in */case-*/fx) [[ -d "$FX" ]] || { echo "stub gh: fixture dir [$FX] missing" >&2; exit 65; } ;;
  *) echo "stub gh: refusing fixture dir [$FX]" >&2; exit 65 ;; esac
refuse() { printf 'REFUSED %s\n' "$*" >>"$FX/refused.log"; exit 64; }
[[ "$#" -eq 2 && "$1" == "api" ]] || refuse "$@"
ep="$2"
printf '%s\n' "$ep" >>"$FX/requests.log"
case "$ep" in
  repos/jikig-ai/soleur/actions/workflows/*/runs\?event=*\&status=completed\&per_page=100\&created=%3E*)
    [[ -f "$FX/fail-runs" ]] && { echo 'gh: HTTP 500' >&2; exit 1; }
    wf="${ep#repos/jikig-ai/soleur/actions/workflows/}"; wf="${wf%%/*}"
    ev="${ep#*event=}"; ev="${ev%%&*}"
    f="$FX/runs-$wf-$ev.json" ;;
  repos/jikig-ai/soleur/actions/runs/*/jobs\?per_page=100\&filter=latest)
    [[ -f "$FX/fail-jobs" ]] && { echo 'gh: HTTP 500' >&2; exit 1; }
    r="${ep#repos/jikig-ai/soleur/actions/runs/}"; f="$FX/jobs-${r%%/*}.json" ;;
  *) refuse "$ep" ;;
esac
[[ -f "$f" ]] || { printf '{"workflow_runs":[]}\n'; exit 0; }
cat "$f"
STUB
chmod +x "$STUBBIN/gh"

CASE=""
FX=""
new_case() { CASE="$WORK/case-$1"; FX="$CASE/fx"; assert_fixture_dir "$FX"; mkdir -p "$FX"; printf '%s' "$FX" >"$STUBBIN/fx"; : >"$FX/requests.log"; }

# jobs <run id> <workflow> <shape>: compliant | detect | planpr | verify | preflight | extra | missing | twice | swapped | incomplete
jobs() {
  local id="$1" wf="$2" shape="$3" req="${REQ[$2]}"
  assert_fixture_dir "$FX"
  jq -n --arg req "$req" --arg wf "$wf" --arg shape "$shape" '
    def j($n; $c): {name: $n, status: "completed", conclusion: $c};
    (if $wf == "vendor-pin-verify.yml" then [j($req; "success")]
     else [j("preflight"; "skipped"), j($req; "success"), j("apply"; "skipped")] end) as $base
    | (if $shape == "compliant" then $base
       elif $shape == "detect" then [j("detect-changes"; "success")] + $base
       elif $shape == "planpr" then $base + [j("plan_pr"; "skipped")]
       elif $shape == "verify" then $base + [j("verify-upstream-blobs"; "skipped")]
       elif $shape == "preflight" then [j("preflight"; "success")] + ($base | map(select(.name != "preflight")))
       elif $shape == "extra" then $base + [j("zz-extra"; "success")]
       elif $shape == "missing" then $base | map(select(.name != $req))
       elif $shape == "twice" then $base + [j($req; "success")]
       elif $shape == "swapped" then ($base | map(if .name == $req then .conclusion = "skipped" else . end)) + [j("zz-other"; "success")]
       else $base end) as $jobs
    | {total_count: (if $shape == "incomplete" then ($jobs | length) + 1 else ($jobs | length) end), jobs: $jobs}' \
    >"$FX/jobs-$id.json"
}
run_id() { printf '%d%d%02d' "${WFI[$1]}" "${EVI[$2]}" "$3"; }
# cell <workflow> <event> <n> [<shape for run 1>]: n completed runs created after the floor, newest first
cell() {
  local wf="$1" ev="$2" n="$3" first="${4:-compliant}" i id ts
  local rows=()
  assert_fixture_dir "$FX"
  for ((i = n; i >= 1; i--)); do
    id="$(run_id "$wf" "$ev" "$i")"
    ts="$(date -u -d "@$((FLOOR_EPOCH + i * 3600))" +%Y-%m-%dT%H:%M:%SZ)"
    rows+=("$(jq -cn --argjson id "$id" --arg ts "$ts" --arg ev "$ev" '{id: $id, event: $ev, status: "completed", created_at: $ts}')")
    if [[ "$i" == 1 ]]; then jobs "$id" "$wf" "$first"; else jobs "$id" "$wf" compliant; fi
  done
  printf '%s\n' "${rows[@]}" | jq -s '{total_count: length, workflow_runs: .}' >"$FX/runs-$wf-$ev.json"
}
all_cells() { local wf ev; for wf in "${WFS[@]}"; do for ev in "${EVS[@]}"; do cell "$wf" "$ev" "${1:-5}"; done; done; }

run_probe() { # run_probe [extra env...]
  (
    trap '' PIPE
    env -i PATH="$STUBBIN:/usr/local/bin:/usr/bin:/bin" HOME="$WORK" GH_TOKEN="ghs_synthetic_suite_token" \
      RCSH_PROBE_FLOOR="$FLOOR" RCSH_NOW_EPOCH="$NOW_IN" "$@" bash "${PROBE_UNDER_TEST:-$PROBE}" </dev/null >"$CASE/out" 2>"$CASE/err"
  )
  RC=$?
}
want_rc() { if [[ "$RC" == "$1" ]]; then pass "$2: exit $1"; else fail "$2: exit $RC, want $1 (stdout: $(head -c 400 "$CASE/out"))"; fi; }
want_line() { if grep -qxF -- "$2" "$CASE/out"; then pass "$1: stdout has [$2]"; else fail "$1: stdout lacks [$2] (got: $(head -c 400 "$CASE/out"))"; fi; }
want_grep() { if grep -qE -- "$2" "$CASE/out"; then pass "$1: stdout matches /$2/"; else fail "$1: stdout does not match /$2/ (got: $(head -c 400 "$CASE/out"))"; fi; }
want_err_empty() { if [[ ! -s "$CASE/err" ]]; then pass "$1: stderr empty"; else fail "$1: stderr carried $(wc -c <"$CASE/err") bytes"; fi; }

PASS_LINE="PASS: 6 of 6 cells hold >= 5 completed runs since $FLOOR, and every sampled run's only non-skipped job is the required one"

row "S the stub gh refuses a fixture dir that is not a case dir, before any write"
SX="$WORK/stub-refusal"; mkdir -p "$SX/bin"; cp "$STUBBIN/gh" "$SX/bin/gh"
for bad in "" "$WORK" "$SX/not-a-case/fx"; do
  printf '%s' "$bad" >"$SX/bin/fx"
  rc=0; "$SX/bin/gh" api repos/x >/dev/null 2>"$SX/err" || rc=$?
  if [[ "$rc" == 65 ]] && [[ -z "$(find "$SX" "$WORK" -maxdepth 1 -name 'requests.log')" ]]; then
    pass "S: fx=[${bad:-<empty>}] refused with 65 and nothing written"
  else
    fail "S: fx=[${bad:-<empty>}] rc=$rc (want 65) or a requests.log was written"
  fi
done

# ── P: the must-PASS row ─────────────────────────────────────────────────────────────────────────────────────
row "P every cell holds 5 compliant runs -> 0"
new_case p; all_cells 5; run_probe
want_rc 0 P; want_line P "$PASS_LINE"; want_err_empty P
want_line P "cell apply-sentry-infra.yml merge_group sampled=5"
want_line P "cell vendor-pin-verify.yml pull_request sampled=5"
n_jobs_reads="$(grep -c '/jobs?per_page=100&filter=latest$' "$FX/requests.log")"
if [[ "$n_jobs_reads" == 30 ]]; then pass "P: 30 jobs reads (5 per cell)"; else fail "P: $n_jobs_reads jobs reads, want 30"; fi
if grep -qxF "repos/jikig-ai/soleur/actions/workflows/apply-rundevoo-infra.yml/runs?event=merge_group&status=completed&per_page=100&created=%3E$FLOOR" "$FX/requests.log"; then
  pass "P: the runs listing carries status=completed and created=>floor"
else
  fail "P: the runs listing request shape [$(grep -m1 '/runs?' "$FX/requests.log")]"
fi
if [[ ! -s "$FX/refused.log" ]]; then pass "P: the stub refused no request"; else fail "P: the stub refused [$(head -1 "$FX/refused.log")]"; fi

row "P6 a cell holding more than 5 runs samples the newest 5"
new_case p6; all_cells 5; cell vendor-pin-verify.yml merge_group 8; run_probe
want_rc 0 P6; want_line P6 "cell vendor-pin-verify.yml merge_group sampled=5"
if grep -q "actions/runs/$(run_id vendor-pin-verify.yml merge_group 1)/jobs" "$FX/requests.log"; then
  fail "P6: the oldest run was read although 7 newer ones exist"
else
  pass "P6: the oldest of 8 runs was not sampled"
fi

# ── W1 (Ruled by CTO agent, 2026-12-18): a FULL runs page is the normal state days after merge ───────────────
# full_cell <workflow> <event> <violator index> <newest|oldest> <violator shape>: 100 post-floor runs, ten minutes
# apart, every run compliant except index <violator index>; served newest first or oldest first.
full_cell() {
  local wf="$1" ev="$2" bad="$3" order="$4" shape="$5" i id ts
  local rows=()
  assert_fixture_dir "$FX"
  for ((i = 100; i >= 1; i--)); do
    id="$(run_id "$wf" "$ev" "$i")"
    ts="$(date -u -d "@$((FLOOR_EPOCH + i * 600))" +%Y-%m-%dT%H:%M:%SZ)"
    rows+=("$(jq -cn --argjson id "$id" --arg ts "$ts" --arg ev "$ev" '{id: $id, event: $ev, status: "completed", created_at: $ts}')")
    if [[ "$i" == "$bad" ]]; then jobs "$id" "$wf" "$shape"; else jobs "$id" "$wf" compliant; fi
  done
  if [[ "$order" == oldest ]]; then
    printf '%s\n' "${rows[@]}" | jq -s '{total_count: 2500, workflow_runs: reverse}' >"$FX/runs-$wf-$ev.json"
  else
    printf '%s\n' "${rows[@]}" | jq -s '{total_count: 2500, workflow_runs: .}' >"$FX/runs-$wf-$ev.json"
  fi
}
sampled_ids() { # the run ids of one cell whose jobs were read, sorted
  grep -oE "actions/runs/${WFI[$1]}${EVI[$2]}[0-9]+/jobs" "$FX/requests.log" | grep -oE '[0-9]+' | sort -n | tr '\n' ' '
}
NEWEST5="$(for i in 96 97 98 99 100; do run_id vendor-pin-verify.yml pull_request "$i"; printf ' '; done)"

row "W1a a full runs page whose older row violates -> 0, the older run is never read"
new_case w1a; all_cells 5; full_cell vendor-pin-verify.yml pull_request 50 newest detect; run_probe
want_rc 0 W1a; want_line W1a "cell vendor-pin-verify.yml pull_request sampled=5"
if grep -q "actions/runs/$(run_id vendor-pin-verify.yml pull_request 50)/jobs" "$FX/requests.log"; then
  fail "W1a: the jobs of the older violating run were read"
else
  pass "W1a: the older violating run below the newest 5 was not read"
fi

row "W1b a full runs page with the violator among the newest 5 -> 1"
new_case w1b; all_cells 5; full_cell vendor-pin-verify.yml pull_request 98 newest detect; run_probe
want_rc 1 W1b
want_line W1b "vendor-pin-verify.yml pull_request run=$(run_id vendor-pin-verify.yml pull_request 98) retired-job"

row "W1c the same full page served oldest first samples the same newest 5 run ids"
new_case w1c; all_cells 5; full_cell vendor-pin-verify.yml pull_request 50 oldest detect; run_probe
want_rc 0 W1c
got="$(sampled_ids vendor-pin-verify.yml pull_request)"
if [[ "$got" == "$NEWEST5" ]]; then pass "W1c: sampled [$got]"; else fail "W1c: sampled [$got], want [$NEWEST5]"; fi

# ── Guard 2 matrix rows ──────────────────────────────────────────────────────────────────────────────────────
row "1 one sampled run carries a detect-changes job -> 1"
new_case r1; all_cells 5; cell apply-sentry-infra.yml pull_request 5 detect; run_probe
want_rc 1 R1; want_err_empty R1
want_line R1 "apply-sentry-infra.yml pull_request run=$(run_id apply-sentry-infra.yml pull_request 1) retired-job"
want_grep R1 '^FAIL: 1 sampled run\(s\) break the single-hop property'

row "1b a plan_pr job (even skipped) -> 1"
new_case r1b; all_cells 5; cell apply-rundevoo-infra.yml merge_group 5 planpr; run_probe
want_rc 1 R1b; want_line R1b "apply-rundevoo-infra.yml merge_group run=$(run_id apply-rundevoo-infra.yml merge_group 1) retired-job"

row "1c a verify-upstream-blobs job -> 1"
new_case r1c; all_cells 5; cell vendor-pin-verify.yml merge_group 5 verify; run_probe
want_rc 1 R1c; want_line R1c "vendor-pin-verify.yml merge_group run=$(run_id vendor-pin-verify.yml merge_group 1) retired-job"

row "1d a second non-skipped job beside the required one -> 1"
new_case r1d; all_cells 5; cell apply-sentry-infra.yml merge_group 5 extra; run_probe
want_rc 1 R1d; want_line R1d "apply-sentry-infra.yml merge_group run=$(run_id apply-sentry-infra.yml merge_group 1) not-single-hop"

row "1e the required job absent -> 1"
new_case r1e; all_cells 5; cell vendor-pin-verify.yml pull_request 5 missing; run_probe
want_rc 1 R1e; want_line R1e "vendor-pin-verify.yml pull_request run=$(run_id vendor-pin-verify.yml pull_request 1) not-single-hop"

row "1f the required job listed twice -> 1"
new_case r1f; all_cells 5; cell apply-rundevoo-infra.yml pull_request 5 twice; run_probe
want_rc 1 R1f; want_line R1f "apply-rundevoo-infra.yml pull_request run=$(run_id apply-rundevoo-infra.yml pull_request 1) not-single-hop"

row "1g exactly one live job, and it is not the required one -> 1"
new_case r1g; all_cells 5; cell apply-sentry-infra.yml pull_request 5 swapped; run_probe
want_rc 1 R1g; want_line R1g "apply-sentry-infra.yml pull_request run=$(run_id apply-sentry-infra.yml pull_request 1) not-single-hop"

row "2 (probe mutant) the sample loop iterates zero workflows -> 2, never a vacuous 0"
new_case r2; all_cells 5
mkdir -p "$WORK/mut/scripts/followthroughs"
MUT="$WORK/mut/scripts/followthroughs/mut-empty.sh"
if python3 - "$PROBE" "$MUT" <<'PY'
import sys
src, dst = sys.argv[1:3]
s = open(src).read()
old = "WORKFLOWS=(apply-sentry-infra.yml apply-rundevoo-infra.yml vendor-pin-verify.yml)"
if s.count(old) != 1:
    sys.exit(3)
open(dst, "w").write(s.replace(old, "WORKFLOWS=()"))
PY
then pass "R2: the empty-array mutation landed"; else fail "R2: the WORKFLOWS anchor is not in the probe"; fi
PROBE_UNDER_TEST="$MUT" run_probe
want_rc 2 R2; want_grep R2 '^NOT YET: 0 of 6 cells'

row "2b-i the jobs read fails -> 3"
new_case r2bi; all_cells 5; touch "$FX/fail-jobs"; run_probe
want_rc 3 R2b-i; want_grep R2b-i '^CANNOT ESTABLISH: jobs-read-failed run=[0-9]+$'; want_err_empty R2b-i

row "2b-ii the runs listing fails -> 3"
new_case r2bii; all_cells 5; touch "$FX/fail-runs"; run_probe
want_rc 3 R2b-ii; want_line R2b-ii "CANNOT ESTABLISH: run-list-failed apply-sentry-infra.yml pull_request"

row "2b-iii a malformed runs listing -> 3"
new_case r2biii; all_cells 5; assert_fixture_dir "$FX"; printf '{"message":"x"}\n' >"$FX/runs-vendor-pin-verify.yml-pull_request.json"; run_probe
want_rc 3 R2b-iii; want_line R2b-iii "CANNOT ESTABLISH: run-list-unreadable vendor-pin-verify.yml pull_request"

row "2b-iv a jobs page whose total_count exceeds the listed jobs -> 3"
new_case r2biv; all_cells 5; cell apply-sentry-infra.yml pull_request 5 incomplete; run_probe
want_rc 3 R2b-iv; want_line R2b-iv "CANNOT ESTABLISH: jobs-page-incomplete run=$(run_id apply-sentry-infra.yml pull_request 1)"

row "2b-v a malformed jobs body -> 3"
new_case r2bv; all_cells 5; assert_fixture_dir "$FX"; printf 'not json\n' >"$FX/jobs-$(run_id apply-rundevoo-infra.yml pull_request 3).json"; run_probe
want_rc 3 R2b-v; want_line R2b-v "CANNOT ESTABLISH: jobs-read-failed run=$(run_id apply-rundevoo-infra.yml pull_request 3)"

row "2b-vi GH_TOKEN unset -> 3"
new_case r2bvi; all_cells 5; run_probe GH_TOKEN=
want_rc 3 R2b-vi; want_line R2b-vi "CANNOT ESTABLISH: gh-token-unset"
if [[ ! -s "$FX/requests.log" ]]; then pass "R2b-vi: gh was never called"; else fail "R2b-vi: gh was called"; fi

row "2b-vii a required tool missing from PATH -> 3"
new_case r2bvii; all_cells 5
NOJQ="$WORK/nojq-bin"; mkdir -p "$NOJQ"; ln -sf "$STUBBIN/gh" "$NOJQ/gh"; cp "$STUBBIN/fx" "$NOJQ/fx"
for t in bash date git tail sort head; do p="$(command -v "$t")" && ln -sf "$p" "$NOJQ/$t"; done
( trap '' PIPE; env -i PATH="$NOJQ" HOME="$WORK" GH_TOKEN="ghs_synthetic_suite_token" RCSH_PROBE_FLOOR="$FLOOR" RCSH_NOW_EPOCH="$NOW_IN" \
    "$NOJQ/bash" "$PROBE" </dev/null >"$CASE/out" 2>"$CASE/err" ); RC=$?
want_rc 3 R2b-vii; want_line R2b-vii "CANNOT ESTABLISH: jq is not installed"

row "2c a cell still holds 4 runs at floor + 15 days -> 1 (deadline)"
new_case r2c; all_cells 5; cell apply-rundevoo-infra.yml merge_group 4; run_probe RCSH_NOW_EPOCH="$NOW_LATE"
want_rc 1 R2c; want_grep R2c '^FAIL: deadline: 1 cell\(s\) still below 5 runs 15 days after the floor'
want_line R2c "cell apply-rundevoo-infra.yml merge_group sampled=4"

row "2d xtrace with GH_TOKEN set -> 78, the token printed nowhere, gh never called"
new_case r2d; all_cells 5
( trap '' PIPE; env -i PATH="$STUBBIN:/usr/local/bin:/usr/bin:/bin" HOME="$WORK" GH_TOKEN="ghs_synthetic_suite_token" \
    RCSH_PROBE_FLOOR="$FLOOR" RCSH_NOW_EPOCH="$NOW_IN" bash -x "$PROBE" </dev/null >"$CASE/out" 2>"$CASE/err" ); RC=$?
want_rc 78 R2d
if grep -q 'ghs_synthetic_suite_token' "$CASE/out" "$CASE/err"; then fail "R2d: the token reached the trace"; else pass "R2d: the token reached neither stdout nor the trace"; fi
if [[ ! -s "$FX/requests.log" ]]; then pass "R2d: gh was never called"; else fail "R2d: gh was called under xtrace"; fi

row "3 the first workflow compliant, a later workflow's run has a non-skipped preflight -> 1"
new_case r3; all_cells 5; cell apply-rundevoo-infra.yml pull_request 5 preflight; run_probe
want_rc 1 R3; want_line R3 "apply-rundevoo-infra.yml pull_request run=$(run_id apply-rundevoo-infra.yml pull_request 1) preflight-ran"
if grep -q 'actions/workflows/vendor-pin-verify.yml/runs' "$FX/requests.log"; then pass "R3: the probe read the remaining workflow after the violation"; else fail "R3: the probe stopped before vendor-pin-verify.yml"; fi

row "4 a cell holds 4 runs inside the deadline -> 2"
new_case r4; all_cells 5; cell vendor-pin-verify.yml pull_request 4; run_probe
want_rc 2 R4; want_grep R4 '^NOT YET: 5 of 6 cells hold >= 5 runs'
want_line R4 "cell vendor-pin-verify.yml pull_request sampled=4"

row "4b a cell with no runs at all inside the deadline -> 2"
new_case r4b; all_cells 5; assert_fixture_dir "$FX"; rm -f "$FX/runs-apply-sentry-infra.yml-merge_group.json"; run_probe
want_rc 2 R4b; want_line R4b "cell apply-sentry-infra.yml merge_group sampled=0"

row "5 a pre-floor run carrying detect-changes is outside the window -> 0"
new_case r5; all_cells 5; assert_fixture_dir "$FX"
PRE_ID=999
jobs "$PRE_ID" apply-sentry-infra.yml detect
jq --argjson id "$PRE_ID" --arg ts "$(date -u -d "@$((FLOOR_EPOCH - 3600))" +%Y-%m-%dT%H:%M:%SZ)" \
  '.workflow_runs += [{id: $id, event: "pull_request", status: "completed", created_at: $ts}] | .total_count += 1' \
  "$FX/runs-apply-sentry-infra.yml-pull_request.json" >"$FX/t.json" && mv "$FX/t.json" "$FX/runs-apply-sentry-infra.yml-pull_request.json"
run_probe
want_rc 0 R5; want_line R5 "$PASS_LINE"
if grep -q "actions/runs/$PRE_ID/jobs" "$FX/requests.log"; then fail "R5: the pre-floor run was read"; else pass "R5: the pre-floor run was never read"; fi

row "5b a pre-floor run alone does not count toward the floor -> 2"
new_case r5b; all_cells 5; cell vendor-pin-verify.yml merge_group 4; assert_fixture_dir "$FX"
jobs 998 vendor-pin-verify.yml compliant
jq --arg ts "$(date -u -d "@$((FLOOR_EPOCH - 60))" +%Y-%m-%dT%H:%M:%SZ)" \
  '.workflow_runs += [{id: 998, event: "merge_group", status: "completed", created_at: $ts}] | .total_count += 1' \
  "$FX/runs-vendor-pin-verify.yml-merge_group.json" >"$FX/t.json" && mv "$FX/t.json" "$FX/runs-vendor-pin-verify.yml-merge_group.json"
run_probe
want_rc 2 R5b; want_line R5b "cell vendor-pin-verify.yml merge_group sampled=4"

row "5c a run of the wrong event in a listing is not counted -> 2"
new_case r5c; all_cells 5; cell apply-sentry-infra.yml merge_group 4; assert_fixture_dir "$FX"
jobs 997 apply-sentry-infra.yml compliant
jq --arg ts "$(date -u -d "@$((FLOOR_EPOCH + 60))" +%Y-%m-%dT%H:%M:%SZ)" \
  '.workflow_runs += [{id: 997, event: "push", status: "completed", created_at: $ts}] | .total_count += 1' \
  "$FX/runs-apply-sentry-infra.yml-merge_group.json" >"$FX/t.json" && mv "$FX/t.json" "$FX/runs-apply-sentry-infra.yml-merge_group.json"
run_probe
want_rc 2 R5c; want_line R5c "cell apply-sentry-infra.yml merge_group sampled=4"

row "V a violation outranks a read failure elsewhere -> 1"
new_case v; all_cells 5; cell apply-sentry-infra.yml pull_request 5 detect; assert_fixture_dir "$FX"
printf 'not json\n' >"$FX/jobs-$(run_id vendor-pin-verify.yml merge_group 2).json"; run_probe
want_rc 1 V; want_grep V 'retired-job$'

row "B a bad injected clock or floor -> 3"
new_case b; all_cells 5; run_probe RCSH_NOW_EPOCH=yesterday
want_rc 3 B-clock; want_line B-clock "CANNOT ESTABLISH: clock-unreadable"
new_case b2; all_cells 5; run_probe RCSH_PROBE_FLOOR="2026-12-19 10:00"
want_rc 3 B-floor; want_line B-floor "CANNOT ESTABLISH: floor-unknown"

# ── the floor from git history (no override), and 2e: the sweeper's env -i shape ───────────────────────────
GITENV=(env -i PATH="/usr/local/bin:/usr/bin:/bin" HOME="$WORK" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
  GIT_AUTHOR_NAME=suite GIT_AUTHOR_EMAIL=suite@example.invalid GIT_COMMITTER_NAME=suite GIT_COMMITTER_EMAIL=suite@example.invalid)
mk_git_repo() { # <dir> <committer ISO of the adding commit> -- a later commit edits the probe copy
  local d="$1"
  assert_fixture_dir "$d"
  mkdir -p "$d/scripts/followthroughs"
  cp "$PROBE" "$d/$PROBE_REL"
  "${GITENV[@]}" git -C "$d" init -q -b main
  "${GITENV[@]}" git -C "$d" add scripts
  "${GITENV[@]}" GIT_AUTHOR_DATE="2026-11-01T00:00:00Z" GIT_COMMITTER_DATE="$2" git -C "$d" commit -q -m add
  printf '# a later edit\n' >>"$d/$PROBE_REL"
  printf 'x\n' >"$d/other"; "${GITENV[@]}" git -C "$d" add other scripts
  "${GITENV[@]}" GIT_COMMITTER_DATE="2026-12-30T09:30:00Z" git -C "$d" commit -q -m later
}

row "G the floor is the committer time of the commit that added the probe (a later commit edits it)"
new_case g; all_cells 5
mk_git_repo "$WORK/git-a" "2026-12-19T11:00:00+01:00"
PROBE_UNDER_TEST="$WORK/git-a/$PROBE_REL" run_probe RCSH_PROBE_FLOOR=
want_rc 0 G; want_line G "$PASS_LINE"
if grep -qF "created=%3E2026-12-19T10:00:00Z" "$FX/requests.log"; then pass "G: the listing used the derived floor (UTC)"; else fail "G: requests [$(grep -m1 '/runs?' "$FX/requests.log")]"; fi

row "2b-viii a shallow checkout is refused -> 3"
new_case gs; all_cells 5
mk_git_repo "$WORK/git-b" "2026-12-19T10:00:00Z"
"${GITENV[@]}" git clone -q --depth 1 "file://$WORK/git-b" "$WORK/git-b-shallow"
if [[ "$("${GITENV[@]}" git -C "$WORK/git-b-shallow" rev-parse --is-shallow-repository)" == true ]]; then pass "R2b-viii: the fixture clone is shallow"; else fail "R2b-viii: the fixture clone is not shallow"; fi
PROBE_UNDER_TEST="$WORK/git-b-shallow/$PROBE_REL" run_probe RCSH_PROBE_FLOOR=
want_rc 3 R2b-viii; want_line R2b-viii "CANNOT ESTABLISH: history-shallow"; want_err_empty R2b-viii

row "2b-ix a checkout that is not a repository is refused as such -> 3"
new_case gn; all_cells 5
mkdir -p "$WORK/nogit/scripts/followthroughs"; cp "$PROBE" "$WORK/nogit/$PROBE_REL"
PROBE_UNDER_TEST="$WORK/nogit/$PROBE_REL" run_probe RCSH_PROBE_FLOOR= GIT_CEILING_DIRECTORIES="$WORK"
want_rc 3 R2b-ix; want_line R2b-ix "CANNOT ESTABLISH: not-a-repository"; want_err_empty R2b-ix

row "2e under env -i with only PATH, HOME and GH_TOKEN (the sweeper's env) the probe runs to its verdict"
new_case e; all_cells 5
mk_git_repo "$WORK/git-e" "2026-12-19T10:00:00Z"
( trap '' PIPE; env -i PATH="$STUBBIN:/usr/local/bin:/usr/bin:/bin" HOME="$WORK" GH_TOKEN="ghs_synthetic_suite_token" \
    bash "$WORK/git-e/$PROBE_REL" </dev/null >"$CASE/out" 2>"$CASE/err" ); RC=$?
# no clock seam here: every cell holds 5 compliant runs, so the verdict is PASS whatever the real clock reads
want_rc 0 R2e; want_line R2e "$PASS_LINE"; want_err_empty R2e
if grep -q 'unbound variable' "$CASE/out" "$CASE/err"; then fail "R2e: an unbound variable crashed the probe"; else pass "R2e: no unbound-variable crash"; fi

# ── probe mutants (each must turn its named row red) ─────────────────────────────────────────────────────────
MUT_RUN=0
MUT_CAUGHT=0
mutant() { # <name> <old> <new> <case-builder fn> <pristine rc> <mutant rc>: caught only when the pristine probe gives
  # <pristine rc> on the fixture AND the mutant gives exactly <mutant rc> (never "any other exit", which a crash satisfies)
  local name="$1" old="$2" new="$3" build="$4" want="$5" mwant="$6" m="$WORK/mut/scripts/followthroughs/mut-$1.sh" prc
  MUT_RUN=$((MUT_RUN + 1))
  if ! python3 - "$PROBE" "$m" "$old" "$new" <<'PY'
import sys
src, dst, old, new = sys.argv[1:5]
s = open(src).read()
if s.count(old) != 1:
    sys.exit(3)
open(dst, "w").write(s.replace(old, new))
PY
  then
    fail "mutant $name: the anchor did NOT land"; return
  fi
  new_case "mut-$name-pristine"; "$build"; run_probe; prc="$RC"
  new_case "mut-$name"; "$build"
  PROBE_UNDER_TEST="$m" run_probe
  if [[ "$prc" == "$want" && "$RC" == "$mwant" ]]; then MUT_CAUGHT=$((MUT_CAUGHT + 1)); pass "mutant $name caught (pristine exit $prc, mutant exit $RC)"
  else fail "mutant $name SURVIVED or misfired (pristine exit $prc want $want, mutant exit $RC want $mwant)"; fi
}
b_preflight() { all_cells 5; cell apply-rundevoo-infra.yml pull_request 5 preflight; }
b_planpr() { all_cells 5; cell apply-rundevoo-infra.yml merge_group 5 planpr; }
# 4 post-floor runs plus one pre-floor run carrying detect-changes: only a dropped window filter samples it
b_prefloor() {
  assert_fixture_dir "$FX"; all_cells 5; cell apply-sentry-infra.yml pull_request 4; jobs 999 apply-sentry-infra.yml detect
  jq --arg ts "$(date -u -d "@$((FLOOR_EPOCH - 3600))" +%Y-%m-%dT%H:%M:%SZ)" \
    '.workflow_runs += [{id: 999, event: "pull_request", status: "completed", created_at: $ts}]' \
    "$FX/runs-apply-sentry-infra.yml-pull_request.json" >"$FX/t.json" && mv "$FX/t.json" "$FX/runs-apply-sentry-infra.yml-pull_request.json"
}
b_four() { all_cells 5; cell vendor-pin-verify.yml pull_request 4; }
b_extra() { all_cells 5; cell apply-sentry-infra.yml merge_group 5 extra; }
b_swapped() { all_cells 5; cell apply-sentry-infra.yml pull_request 5 swapped; }
b_jobsfail() { all_cells 5; touch "$FX/fail-jobs"; }
mutant M1-retired '.name == "detect-changes" or .name == "plan_pr" or .name == "verify-upstream-blobs"' '.name == "detect-changes" or .name == "verify-upstream-blobs"' b_planpr 1 0
mutant M2-window 'select(.created_at > $floor and .event == $ev)' 'select(.event == $ev)' b_prefloor 2 1
mutant M3-need 'NEED=5' 'NEED=4' b_four 2 0
mutant M4-single '($live | length) != 1 or' 'false or' b_extra 1 0
mutant M5-jobsfail '|| { cannot_record jobs-read-failed "run=$id"; continue; }' '|| { continue; }' b_jobsfail 3 0
mutant M6-reqname 'or $live[0].name != $req then' 'or false then' b_swapped 1 0
if [[ "$MUT_RUN" == 6 && "$MUT_CAUGHT" == 6 ]]; then pass "MUTANTS: $MUT_CAUGHT of $MUT_RUN caught"; else fail "MUTANTS: $MUT_CAUGHT of $MUT_RUN caught (every mutant must be caught)"; fi

# ── harness row: an always-PASS probe must be refused by the rows ────────────────────────────────────────────
row "H an always-PASS probe turns the red rows red"
ALWAYS="$WORK/always-pass.sh"; printf '#!/usr/bin/env bash\necho PASS\nexit 0\n' >"$ALWAYS"
new_case h1; b_preflight; PROBE_UNDER_TEST="$ALWAYS" run_probe; h1="$RC"
new_case h2; b_four; PROBE_UNDER_TEST="$ALWAYS" run_probe; h2="$RC"
new_case h3; b_jobsfail; PROBE_UNDER_TEST="$ALWAYS" run_probe; h3="$RC"
if [[ "$h1" != 1 && "$h2" != 2 && "$h3" != 3 ]]; then pass "H: the always-PASS probe misses rows 3, 4 and 2b (so those rows can fail)"; else fail "H: the always-PASS probe matched a row's expected exit ($h1 $h2 $h3)"; fi

# ── Floors (printf + exit, never through pass/fail) ──────────────────────────────────────────────────────────
printf '\n=== Results: %s passed, %s failed (%s assertions, %s rows) ===\n' "$PASS" "$FAIL" "$((PASS + FAIL))" "$ROWS"
# The floor literals sit directly above the floor (scripts/guard-vacuity-floor.test.sh slices this block into a neutered
# mutant and needs the bindings in the slice): raise them in the same commit as a new row.
ROW_FLOOR=36
ASSERT_FLOOR=105
if (( ROWS < ROW_FLOOR )); then
  printf 'FATAL: only %s rows dispatched; floor %s\n' "$ROWS" "$ROW_FLOOR" >&2
  exit 1
fi
if (( PASS + FAIL < ASSERT_FLOOR )); then
  printf 'FATAL: only %s assertions ran; floor %s\n' "$((PASS + FAIL))" "$ASSERT_FLOOR" >&2
  exit 1
fi
if (( FAIL > 0 )); then exit 1; fi
exit 0
