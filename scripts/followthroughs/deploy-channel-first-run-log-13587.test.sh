#!/usr/bin/env bash
# Guard 4 (#13587) -- exit-code and output harness for the first-run log probe
# scripts/followthroughs/deploy-channel-first-run-log-13587.sh.
#
# PROPERTY. The probe exits 0 only when at least 2 completed drift runs after `earliest` contain the
# `deploy-channel-absent-check` job and EVERY line of each one's probe-step log is on the allowlist (the check script's
# `--vocabulary`, rendered as ##[error]/##[notice], plus the runner preamble of that step); 5 on a confirmed off-list
# line in any listed run (every listed run is read; it prints only `run <id> line <n>`, at most 20 of them, then the
# leak-response pointer as the LAST line); 2 when fewer than 2 such runs exist (a cancelled or timed-out probe step
# only makes its own run "not measured"); 3 when it cannot measure. It never prints a log line's content or length,
# and nothing at all on stderr. The fixture listing is newest-first, as `gh run list` returns it.
#
# HOW. A stub `gh` serves a run listing, per-attempt jobs JSON and per-step logs from this suite's scratch dir, and
# records its argv. The must-PASS fixture copies the SHAPE of a real per-step log (timestamps, a UTF-8 BOM, CRLF,
# `##[group]Run`, the colour-escaped echoed source, the env block with a masked token, one `##[notice]` slug) with
# synthesized content. The preamble lines, the step name and the workflow-level env are READ from the workflow file at
# run time, so a workflow edit that the probe's allowlist does not follow reds the must-PASS row here, pre-merge. The
# summary line of the present-shaped fixture is built from the committed @stems record at run time (this file spells
# no stem). The probe runs with SIGPIPE ignored and stdin at /dev/null, as in CI. The derived-floor rows build a
# throwaway git repo (constructed env: no inherited GIT_* variable, no global or system config) holding a copy of the
# probe, so `earliest` is derived from real history.
#
# Run: bash scripts/followthroughs/deploy-channel-first-run-log-13587.test.sh

set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"
case "$REPO_ROOT" in
  "" | / | // | /.) printf 'FATAL: repo root resolved to %q\n' "$REPO_ROOT" >&2; exit 2 ;;
  /*) : ;;
  *) printf 'FATAL: repo root %q is relative\n' "$REPO_ROOT" >&2; exit 2 ;;
esac
PROBE="$HERE/deploy-channel-first-run-log-13587.sh"
CHECK="$REPO_ROOT/scripts/check-deploy-channel-absent-prd-terraform.sh"
WFILE="$REPO_ROOT/.github/workflows/scheduled-terraform-drift.yml"
REAL_TSV="$REPO_ROOT/tests/scripts/trio-baseline.tsv"
for f in "$PROBE" "$CHECK" "$WFILE" "$REAL_TSV"; do [[ -f "$f" ]] || { printf 'FATAL: missing %s\n' "$f" >&2; exit 2; }; done
python3 -c 'import yaml' 2>/dev/null || { printf 'FATAL: PyYAML is not importable\n' >&2; exit 2; }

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

WORK="$(mktemp -d "$TMPDIR/dcac-probe-suite.XXXXXX")" || { printf 'FATAL: mktemp -d failed\n' >&2; exit 2; }
case "$WORK" in /*/*) : ;; *) printf 'FATAL: scratch dir %q is not absolute\n' "$WORK" >&2; exit 2 ;; esac
# shellcheck disable=SC2329 # invoked by the EXIT trap
cleanup() { [[ -n "${WORK:-}" && -d "$WORK" ]] && rm -rf -- "$WORK"; return 0; }
trap cleanup EXIT

# ── Pins read from the workflow (the probe must agree with these, or the must-PASS row reds) ────────────────────
python3 - "$WFILE" >"$WORK/pins" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
job = wf["jobs"]["deploy-channel-absent-check"]
probe = [s for s in job["steps"] if s.get("id") == "probe"][0]
print("NAME\t%s" % probe["name"])
print("RUN\t%s" % str(probe["run"]).strip())
print("SHELL\t%s" % ("set" if "shell" in probe else "none"))
print("JOBENV\t%s" % ("set" if job.get("env") else "none"))
for k, v in (wf.get("env") or {}).items():
    print("ENV\t%s\t%s" % (k, v))
for k in (probe.get("env") or {}):
    print("ENV\t%s\t***" % k)
PY
STEP_NAME="$(awk -F'\t' '$1 == "NAME" { print $2 }' "$WORK/pins")"
RUN_SRC="$(awk -F'\t' '$1 == "RUN" { print $2 }' "$WORK/pins")"
row "pins: the workflow's probe step has no shell: key and the job no env:"
if grep -qx $'SHELL\tnone' "$WORK/pins" && grep -qx $'JOBENV\tnone' "$WORK/pins"; then pass "pins: default shell, no job-level env"; else fail "pins: the probe step sets shell: or the job sets env: (the probe's preamble allowlist does not cover it)"; fi
if [[ -n "$STEP_NAME" && -n "$RUN_SRC" ]]; then pass "pins: step name and run source read from the workflow"; else fail "pins: could not read the probe step's name/run"; fi

REAL_STEM1="$(awk '$1 == "@stems" { print $2; exit }' "$REAL_TSV" | cut -d, -f1)"
[[ "$REAL_STEM1" =~ ^[A-Z][A-Z0-9_]*$ ]] || { printf 'FATAL: no stem read from the committed record\n' >&2; exit 2; }

ESC=$'\x1b'
BOM=$'\xef\xbb\xbf'
TS="2026-12-07T06:00:05.1234567Z"
# preamble <file>: the runner preamble of the probe step, every line from the workflow pins.
preamble() {
  {
    printf '%s%s ##[group]Run %s\r\n' "$BOM" "$TS" "$RUN_SRC"
    printf '%s %s[36;1m%s%s[0m\n' "$TS" "$ESC" "$RUN_SRC" "$ESC"
    printf '%s shell: /usr/bin/bash -e {0}\n' "$TS"
    printf '%s env:\n' "$TS"
    awk -F'\t' -v ts="$TS" '$1 == "ENV" { printf "%s   %s: %s\n", ts, $2, $3 }' "$WORK/pins"
    printf '%s ##[endgroup]\n' "$TS"
  } >"$1"
}
clean_log() { preamble "$1"; printf '%s ##[notice]deploy_channel_names_absent\r\n%s deploy-channel-absent-check verdict=clean names_listed=196 matched=-\n' "$TS" "$TS" >>"$1"; }
present_log() {
  preamble "$1"
  printf '%s ##[error]deploy_channel_name_present\n%s deploy-channel-absent-check verdict=present names_listed=197 matched=%s_NEXT\n%s ##[error]Process completed with exit code 1.\n' \
    "$TS" "$TS" "$REAL_STEM1" "$TS" >>"$1"
}
cnr_log() { # a could-not-read run: on the allowlist, but it states nothing about the config
  preamble "$1"
  printf '%s ##[error]deploy_channel_listing_failed\n%s deploy-channel-absent-check verdict=could-not-read names_listed=0 matched=-\n%s ##[error]Process completed with exit code 2.\n' \
    "$TS" "$TS" "$TS" >>"$1"
}

# ── The stub gh ──────────────────────────────────────────────────────────────────────────────────────────────
STUBBIN="$WORK/bin"
mkdir -p "$STUBBIN"
cat >"$STUBBIN/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB_DIR/argv"
d="$STUB_DIR/fx"
case "$1 $2" in
  "run list")
    [[ -f "$d/runs.fail" ]] && exit 1
    cat "$d/runs.json"; exit 0 ;;
esac
if [[ "$1" == "api" ]]; then
  shift
  [[ "$1" == "--allow-escape-sequences" ]] && shift
  case "$1" in
    repos/jikig-ai/soleur/actions/runs/*/attempts/*/jobs*)
      p="${1#repos/jikig-ai/soleur/actions/runs/}"; id="${p%%/*}"; p="${p#*/attempts/}"; a="${p%%/*}"
      [[ -f "$d/jobs-$id-$a.fail" ]] && exit 1
      [[ -f "$d/jobs-$id-$a.json" ]] || exit 1
      cat "$d/jobs-$id-$a.json"; exit 0 ;;
    repos/jikig-ai/soleur/actions/jobs/*/steps/*/logs)
      p="${1#repos/jikig-ai/soleur/actions/jobs/}"; jid="${p%%/*}"; p="${p#*/steps/}"; n="${p%%/*}"
      # A flaky first call: `partial-124` prints the log's first 40 bytes then exits 124 (a timeout mid-stream),
      # `fail-once` exits 1; every later call serves the full log.
      if [[ -f "$d/log-$jid-$n.flaky" ]]; then
        k=$(( $(cat "$d/log-$jid-$n.calls" 2>/dev/null || echo 0) + 1 )); echo "$k" >"$d/log-$jid-$n.calls"
        if (( k == 1 )); then
          case "$(cat "$d/log-$jid-$n.flaky")" in
            partial-124) head -c 40 "$d/log-$jid-$n.txt"; exit 124 ;;
            fail-once) exit 1 ;;
          esac
        fi
      fi
      [[ -f "$d/log-$jid-$n.fail" ]] && { printf 'gh: HTTP 500 %s\n' "$(head -c 64 "$d/log-$jid-$n.txt" 2>/dev/null)" >&2; exit 1; }
      [[ -f "$d/log-$jid-$n.txt" ]] || exit 1
      cat "$d/log-$jid-$n.txt"; exit 0 ;;
  esac
fi
printf 'stub gh: unhandled %s\n' "$*" >&2
exit 1
STUB
chmod +x "$STUBBIN/gh"

EARLIEST="2026-12-06T12:00:00Z"
new_case() { # new_case <id> -- fresh fixture dir
  CASE="$WORK/case/$1"; FX="$CASE/fx"
  mkdir -p "$FX"; : >"$CASE/argv"
  printf '[]\n' >"$FX/runs.json"
}
# add_run <run id> <attempts> <createdAt> -- PREPENDS, so a fixture added oldest-first is listed newest-first, as `gh run
# list` returns it; the probe's own createdAt sort is what puts it back in order (row R3s pins that).
add_run() {
  jq --argjson id "$1" --argjson a "$2" --arg c "$3" \
    '[{databaseId: $id, attempt: $a, createdAt: $c, status: "completed", conclusion: "success", headBranch: "main", event: "workflow_dispatch"}] + .' \
    "$FX/runs.json" >"$FX/runs.tmp" && mv "$FX/runs.tmp" "$FX/runs.json"
}
# jobs <run> <attempt> <job id> [<step conclusion>] [<job conclusion>] -- the job with its probe step as number 3,
# plus a sibling job and a decoy whose name differs only by a suffix.
jobs() {
  jq -n --argjson jid "$3" --arg sc "${4:-success}" --arg jc "${5:-success}" --arg step "$STEP_NAME" '{total_count: 3, jobs: [
    {id: 900, name: "sole-copy-protection-check (web1)", status: "completed", conclusion: "success", steps: [{name: $step, number: 3, status: "completed", conclusion: "success"}]},
    {id: 901, name: "deploy-channel-absent-check (old)", status: "completed", conclusion: "success", steps: [{name: $step, number: 3, status: "completed", conclusion: "success"}]},
    {id: $jid, name: "deploy-channel-absent-check", status: "completed", conclusion: $jc,
     steps: [{name: "Set up job", number: 1, status: "completed", conclusion: "success"},
             {name: "Install Doppler CLI (pinned)", number: 2, status: "completed", conclusion: "success"},
             {name: $step, number: 3, status: "completed", conclusion: $sc}]}]}' >"$FX/jobs-$1-$2.json"
}

run_probe() { # run_probe [extra env...]
  (
    trap '' PIPE
    env -i PATH="$STUBBIN:/usr/local/bin:/usr/bin:/bin" GH_TOKEN="ghs_synthetic_suite_token" STUB_DIR="$CASE" \
      DCAC_PROBE_EARLIEST="$EARLIEST" DCAC_RETRY_SLEEP=0 "$@" bash "${PROBE_UNDER_TEST:-$PROBE}" </dev/null >"$CASE/out" 2>"$CASE/err"
  )
  RC=$?
}
want_rc() { if [[ "$RC" == "$1" ]]; then pass "$2: exit $1"; else fail "$2: exit $RC, want $1 (stdout: $(head -c 300 "$CASE/out"))"; fi; }
want_out() { local got; got="$(cat "$CASE/out")"; if [[ "$got" == "$2" ]]; then pass "$1: stdout exact"; else fail "$1: stdout [$got], want [$2]"; fi; }
want_err_empty() { if [[ ! -s "$CASE/err" ]]; then pass "$1: stderr empty"; else fail "$1: stderr carried $(wc -c <"$CASE/err") bytes"; fi; }
want_absent() { if grep -qaF -- "$2" "$CASE/out" "$CASE/err"; then fail "$1: [$2] reached the probe's output"; else pass "$1: [$2] is in neither stdout nor stderr"; fi; }

PASS_LINE="PASS: 2 completed run(s) since ${EARLIEST} carry only the closed vocabulary in the probe step"
NOTYET0="NOT YET: 0 qualifying run(s) since ${EARLIEST}; PASS needs 2"
NOTYET1="NOT YET: 1 qualifying run(s) since ${EARLIEST}; PASS needs 2"
AR="ACTION REQUIRED: off-vocabulary line(s) in the deploy-channel-absent-check probe step log; follow the leak response: knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md#leak-response-follow-through-exit-5"
ar() { # ar <location lines>: the exit-5 stdout = locations, the distinct run ids, then the pointer LAST
  printf '%s\nruns: %s\n%s' "$1" "$(printf '%s\n' "$1" | awk '/^run /{ print $2 }' | awk '!seen[$0]++' | paste -sd ' ' -)" "$AR"
}

two_clean() { # two clean runs 1001 (job 777) and 1002 (job 778)
  add_run 1001 1 "2026-12-06T18:00:01Z"; jobs 1001 1 777; clean_log "$FX/log-777-3.txt"
  add_run 1002 1 "2026-12-07T06:00:01Z"; jobs 1002 1 778; present_log "$FX/log-778-3.txt"
}

# ── Must-PASS ────────────────────────────────────────────────────────────────────────────────────────────────
row "MP two completed runs, real-shape logs (clean and present verdicts) -> PASS"
new_case mp; two_clean; run_probe
want_rc 0 MP; want_out MP "$PASS_LINE"; want_err_empty MP
if grep -qx -- 'api --allow-escape-sequences repos/jikig-ai/soleur/actions/jobs/777/steps/3/logs' "$CASE/argv" \
  && ! grep -q 'actions/jobs/90[01]/' "$CASE/argv"; then
  pass "MP: the log fetched is the exact-name job's step 3 (not the sibling or the suffixed decoy)"
else
  fail "MP: the fetched job/step was not the exact-name lookup's: $(grep 'actions/jobs/' "$CASE/argv" | head -3)"
fi
if grep -q -- '--branch main' "$CASE/argv" && grep -q -- '--event workflow_dispatch' "$CASE/argv" && grep -q -- '--status completed' "$CASE/argv" \
  && grep -q -- "--created >=${EARLIEST}" "$CASE/argv" && grep -q -- '--limit 200' "$CASE/argv"; then
  pass "MP: the run lookup is main / workflow_dispatch / completed / created>=earliest / limit 200"
else
  fail "MP: the run lookup argv was [$(grep '^run list' "$CASE/argv")]"
fi

row "MP2 a ##[debug] line whose payload is on the allowlist"
new_case mp2; two_clean; printf '%s ##[debug]deploy-channel-absent-check verdict=clean names_listed=196 matched=-\n' "$TS" >>"$FX/log-777-3.txt"; run_probe
want_rc 0 MP2; want_out MP2 "$PASS_LINE"

# ── Row 1 / 1b / 2: an off-list line -> 5, location only ─────────────────────────────────────────────────────
LEAK="dp.st.SYNTHLEAKVALUE0123456789"
row "R1 a value-shaped line in the probe step"
new_case r1; two_clean; printf '%s %s\n' "$TS" "$LEAK" >>"$FX/log-777-3.txt"; run_probe
want_rc 5 R1; want_out R1 "$(ar 'run 1001 line 11')"; want_err_empty R1; want_absent R1 "$LEAK"

row "R1b run 1 clean, run 2 carries the bad line"
new_case r1b; two_clean; printf '%s %s\n' "$TS" "$LEAK" >>"$FX/log-778-3.txt"; run_probe
want_rc 5 R1b; want_out R1b "$(ar 'run 1002 line 12')"; want_absent R1b "$LEAK"

row "R2 a valid summary followed by a bad line"
new_case r2; two_clean
printf '%s deploy-channel-absent-check verdict=clean names_listed=196 matched=-\n%s AWS_SECRET=%s\n' "$TS" "$TS" "$LEAK" >>"$FX/log-777-3.txt"; run_probe
want_rc 5 R2; want_out R2 "$(ar 'run 1001 line 12')"; want_absent R2 "$LEAK"

row "R2b an earlier attempt of a re-run carries the bad line"
new_case r2b; two_clean
jq '(.[] | select(.databaseId == 1002) | .attempt) = 2' "$FX/runs.json" >"$FX/runs.tmp" && mv "$FX/runs.tmp" "$FX/runs.json"
jobs 1002 2 779; clean_log "$FX/log-779-3.txt"
printf '%s %s\n' "$TS" "$LEAK" >>"$FX/log-778-3.txt"; run_probe
want_rc 5 R2b; want_out R2b "$(ar 'run 1002 line 12')"

row "R2c the latest attempt of a re-run carries the bad line"
new_case r2c; two_clean
jq '(.[] | select(.databaseId == 1002) | .attempt) = 2' "$FX/runs.json" >"$FX/runs.tmp" && mv "$FX/runs.tmp" "$FX/runs.json"
jobs 1002 2 779; clean_log "$FX/log-779-3.txt"
printf '%s %s\n' "$TS" "$LEAK" >>"$FX/log-779-3.txt"; run_probe
want_rc 5 R2c; want_out R2c "$(ar 'run 1002 line 11')"

# ── Row 3: cannot establish ──────────────────────────────────────────────────────────────────────────────────
row "R3 the probe step log has zero lines"
new_case r3; two_clean; : >"$FX/log-777-3.txt"; run_probe
want_rc 3 R3; want_out R3 "CANNOT ESTABLISH: step-log-empty run 1001"; want_err_empty R3
row "R3' the probe step cannot be resolved by name"
new_case r3n; two_clean
jq '(.jobs[] | select(.id == 777) | .steps) |= map(select(.number != 3))' "$FX/jobs-1001-1.json" >"$FX/j.tmp" && mv "$FX/j.tmp" "$FX/jobs-1001-1.json"; run_probe
want_rc 3 "R3'"; want_out "R3'" "CANNOT ESTABLISH: step-unresolved run 1001"
row "R3'' two steps carry the probe step's name"
new_case r3d; two_clean
jq --arg s "$STEP_NAME" '(.jobs[] | select(.id == 777) | .steps) += [{name: $s, number: 4, status: "completed", conclusion: "success"}]' "$FX/jobs-1001-1.json" >"$FX/j.tmp" && mv "$FX/j.tmp" "$FX/jobs-1001-1.json"; run_probe
want_rc 3 "R3''"; want_out "R3''" "CANNOT ESTABLISH: step-unresolved run 1001"
row "R3''' two jobs carry the exact job name"
new_case r3j; two_clean
jq '.jobs += [.jobs[2] | .id = 780] | .total_count = 4' "$FX/jobs-1001-1.json" >"$FX/j.tmp" && mv "$FX/j.tmp" "$FX/jobs-1001-1.json"; run_probe
want_rc 3 "R3'''"; want_out "R3'''" "CANNOT ESTABLISH: job-ambiguous run 1001"
row "R3'''' the jobs page is incomplete (total_count above the returned jobs)"
new_case r3p; two_clean
jq '.total_count = 150' "$FX/jobs-1001-1.json" >"$FX/j.tmp" && mv "$FX/j.tmp" "$FX/jobs-1001-1.json"; run_probe
want_rc 3 "R3''''"; want_out "R3''''" "CANNOT ESTABLISH: jobs-page-incomplete run 1001"

# ── Row 3b / 5: not yet ──────────────────────────────────────────────────────────────────────────────────────
row "R3b no completed run contains the job"
new_case r3b; add_run 1001 1 "2026-12-06T18:00:01Z"; jobs 1001 1 777
jq '.jobs |= map(select(.name != "deploy-channel-absent-check")) | .total_count = 2' "$FX/jobs-1001-1.json" >"$FX/j.tmp" && mv "$FX/j.tmp" "$FX/jobs-1001-1.json"; run_probe
want_rc 2 R3b; want_out R3b "$NOTYET0"
row "R5 no completed run after earliest"
new_case r5; run_probe
want_rc 2 R5; want_out R5 "$NOTYET0"; want_err_empty R5
row "R5b exactly one clean run"
new_case r5b; add_run 1001 1 "2026-12-06T18:00:01Z"; jobs 1001 1 777; clean_log "$FX/log-777-3.txt"; run_probe
want_rc 2 R5b; want_out R5b "$NOTYET1"
row "R5c a run whose job was skipped is not a measurement"
new_case r5c; two_clean; jobs 1002 1 778 skipped skipped; run_probe
want_rc 2 R5c; want_out R5c "$NOTYET1"
row "R5c2 the job concluded failure and its probe step was skipped"
new_case r5c2; two_clean; jobs 1002 1 778 skipped failure; run_probe
want_rc 2 R5c2; want_out R5c2 "$NOTYET1"
row "R5c3 only the job was skipped (its step record says success)"
new_case r5c3; two_clean; jobs 1002 1 778 success skipped; run_probe
want_rc 2 R5c3; want_out R5c3 "$NOTYET1"
row "R5f two could-not-read runs are not measurements"
new_case r5f
add_run 1001 1 "2026-12-06T18:00:01Z"; jobs 1001 1 777; cnr_log "$FX/log-777-3.txt"
add_run 1002 1 "2026-12-07T06:00:01Z"; jobs 1002 1 778; cnr_log "$FX/log-778-3.txt"
run_probe
want_rc 2 R5f; want_out R5f "$NOTYET0"; want_err_empty R5f
row "R5g every listed run is read: runs 1-2 qualify, run 3 carries an off-list line"
new_case r5g; two_clean
add_run 1003 1 "2026-12-07T18:00:01Z"; jobs 1003 1 781; clean_log "$FX/log-781-3.txt"; printf '%s %s\n' "$TS" "dp.st.SYNTHLATERRUN" >>"$FX/log-781-3.txt"
run_probe
want_rc 5 R5g; want_out R5g "$(ar 'run 1003 line 11')"; want_absent R5g "dp.st.SYNTHLATERRUN"
if grep -q 'actions/jobs/781/steps/3/logs' "$CASE/argv"; then pass "R5g: run 1003's log was read after 2 runs qualified"; else fail "R5g: run 1003's log was never read"; fi
row "R5h an unestablished run does not stop the reading: run 1 empty, runs 2-3 clean, run 4 off-list"
new_case r5h
add_run 1001 1 "2026-12-06T18:00:01Z"; jobs 1001 1 777; : >"$FX/log-777-3.txt"
add_run 1002 1 "2026-12-07T06:00:01Z"; jobs 1002 1 778; clean_log "$FX/log-778-3.txt"
add_run 1003 1 "2026-12-07T18:00:01Z"; jobs 1003 1 781; clean_log "$FX/log-781-3.txt"
add_run 1004 1 "2026-12-08T06:00:01Z"; jobs 1004 1 782; clean_log "$FX/log-782-3.txt"; printf '%s %s\n' "$TS" "$LEAK" >>"$FX/log-782-3.txt"
run_probe
want_rc 5 R5h; want_out R5h "$(ar 'run 1004 line 11')"; want_err_empty R5h; want_absent R5h "$LEAK"
row "R3s the probe reads runs in createdAt order, not in the listing's newest-first order"
new_case r3s; two_clean; : >"$FX/log-777-3.txt"; : >"$FX/log-778-3.txt"
if [[ "$(jq -r '.[0].databaseId' "$FX/runs.json")" == 1002 ]]; then pass "R3s: the fixture listing is newest-first"; else fail "R3s: the fixture listing is not newest-first"; fi
run_probe
want_rc 3 R3s; want_out R3s "CANNOT ESTABLISH: step-log-empty run 1001"
row "R5d a run before earliest is ignored"
new_case r5d; two_clean
jq '(.[] | select(.databaseId == 1001) | .createdAt) = "2026-12-05T06:00:00Z"' "$FX/runs.json" >"$FX/runs.tmp" && mv "$FX/runs.tmp" "$FX/runs.json"; run_probe
want_rc 2 R5d; want_out R5d "$NOTYET1"
row "R5e a run on another branch is ignored"
new_case r5e; two_clean
jq '(.[] | select(.databaseId == 1001) | .headBranch) = "feat-x"' "$FX/runs.json" >"$FX/runs.tmp" && mv "$FX/runs.tmp" "$FX/runs.json"; run_probe
want_rc 2 R5e; want_out R5e "$NOTYET1"

# ── Row 3c: allowlist precision ──────────────────────────────────────────────────────────────────────────────
r3c() { # <id> <label> <line content>
  row "R3c $2"
  new_case "$1"; two_clean; printf '%s %s\n' "$TS" "$3" >>"$FX/log-777-3.txt"; run_probe
  want_rc 5 "R3c $2"; want_out "R3c $2" "$(ar 'run 1001 line 11')"; want_err_empty "R3c $2"
}
r3c r3c1 "a summary whose matched= carries a value-shaped token" "deploy-channel-absent-check verdict=present names_listed=3 matched=dp.st.abc123"
r3c r3c2 "an env line with an unmasked token" "  DOPPLER_TOKEN: dp.st.abc123"
r3c r3c3 "a run: echo that differs from the workflow source" "${ESC}[36;1mbash scripts/other.sh${ESC}[0m"
r3c r3c4 "a workflow-level env line with a non-version value" "  TERRAFORM_VERSION: dp.st.abc123"
r3c r3c5 "a ##[debug] line whose payload is off the allowlist" "##[debug]Evaluating: secrets.DOPPLER_TOKEN => dp.st.abc123"
r3c r3c6 "an ::error:: slug the check script never prints" "##[error]deploy_channel_value_dump"
r3c r3c7 "a second summary-shaped line with a trailing value" "deploy-channel-absent-check verdict=clean names_listed=196 matched=- dp.st.abc"

# ── Row 3d: a field that breaks the parser -> 3, content nowhere ─────────────────────────────────────────────
r3d() { # <id> <label> -- the caller appends to $FX/log-777-3.txt after two_clean
  run_probe
  want_rc 3 "R3d $2"; want_out "R3d $2" "CANNOT ESTABLISH: step-log-unparseable run 1001"; want_err_empty "R3d $2"; want_absent "R3d $2" "$LEAK"
}
row "R3d a stray tab"; new_case r3d1; two_clean; printf '%s KEY\t%s\n' "$TS" "$LEAK" >>"$FX/log-777-3.txt"; r3d r3d1 "stray tab"
row "R3d a NUL byte"; new_case r3d2; two_clean; printf '%s KEY\000%s\n' "$TS" "$LEAK" >>"$FX/log-777-3.txt"; r3d r3d2 "NUL byte"
row "R3d an overlong line"; new_case r3d3; two_clean; { printf '%s %s' "$TS" "$LEAK"; head -c 5000 /dev/zero | tr '\0' 'A'; printf '\n'; } >>"$FX/log-777-3.txt"; r3d r3d3 "overlong line"
row "R3d a line with no timestamp"; new_case r3d4; two_clean; printf '%s\n' "$LEAK" >>"$FX/log-777-3.txt"; r3d r3d4 "no timestamp"

# ── Row 4: gh failures -> 3, never 5 ─────────────────────────────────────────────────────────────────────────
row "R4 gh fails on the log fetch (and its error text quotes the log)"
new_case r4; two_clean; printf '%s %s\n' "$TS" "$LEAK" >>"$FX/log-777-3.txt"; : >"$FX/log-777-3.fail"; run_probe
want_rc 3 R4; want_out R4 "CANNOT ESTABLISH: step-log-fetch-failed run 1001"; want_err_empty R4; want_absent R4 "$LEAK"
row "R4b gh fails on the run listing"
new_case r4b; two_clean; : >"$FX/runs.fail"; run_probe
want_rc 3 R4b; want_out R4b "CANNOT ESTABLISH: run-list-failed"
row "R4c gh fails on the jobs read"
new_case r4c; two_clean; : >"$FX/jobs-1002-1.fail"; run_probe
want_rc 3 R4c; want_out R4c "CANNOT ESTABLISH: jobs-read-failed run 1002"
row "R4d the run listing fills the limit"
new_case r4d
jq -n '[range(0; 200) | {databaseId: (5000 + .), attempt: 1, createdAt: "2026-12-07T06:00:01Z", status: "completed", conclusion: "success", headBranch: "main", event: "workflow_dispatch"}]' >"$FX/runs.json"
run_probe
want_rc 3 R4d; want_out R4d "CANNOT ESTABLISH: run-list-saturated"
row "R4e GH_TOKEN unset"
new_case r4e; two_clean
( trap '' PIPE; env -i PATH="$STUBBIN:/usr/local/bin:/usr/bin:/bin" STUB_DIR="$CASE" DCAC_PROBE_EARLIEST="$EARLIEST" bash "$PROBE" </dev/null >"$CASE/out" 2>"$CASE/err" ); RC=$?
want_rc 3 R4e; want_out R4e "CANNOT ESTABLISH: gh-token-unset"
row "R4f a malformed earliest override"
new_case r4f; two_clean; run_probe DCAC_PROBE_EARLIEST="yesterday"
want_rc 3 R4f; want_out R4f "CANNOT ESTABLISH: earliest-unknown"

# ── Row 7: a gh attempt that fails mid-stream never concatenates with its retry ──────────────────────────────
row "R7a the log fetch prints part of the log then exits 124; the retry serves it whole"
new_case r7a; two_clean; printf 'partial-124\n' >"$FX/log-777-3.flaky"; run_probe
want_rc 0 R7a; want_out R7a "$PASS_LINE"; want_err_empty R7a
n_fetch="$(grep -c -- 'actions/jobs/777/steps/3/logs' "$CASE/argv")"
if [[ "$n_fetch" == "2" ]]; then pass "R7a: the log was fetched twice (first attempt discarded)"; else fail "R7a: the log was fetched $n_fetch time(s)"; fi
row "R7b the log fetch fails once, then succeeds (the retry is real)"
new_case r7b; two_clean; printf 'fail-once\n' >"$FX/log-777-3.flaky"; run_probe
want_rc 0 R7b; want_out R7b "$PASS_LINE"
n_fetch="$(grep -c -- 'actions/jobs/777/steps/3/logs' "$CASE/argv")"
if [[ "$n_fetch" == "2" ]]; then pass "R7b: the log was fetched twice"; else fail "R7b: the log was fetched $n_fetch time(s)"; fi

# ── Row 8: a cancelled or timed-out step makes ITS run "not measured" (never 5 on the runner's own lines, never a
# probe-wide 3) ──────────────────────────────────────────────────────────────────────────────────────────────
row "R8a the runner's cancel line"
new_case r8a; two_clean; printf '%s ##[error]The operation was canceled.\n' "$TS" >>"$FX/log-777-3.txt"; run_probe
want_rc 2 R8a; want_out R8a "$NOTYET1"; want_err_empty R8a
row "R8b the runner's timeout line"
new_case r8b; two_clean; printf '%s ##[error]The action has timed out.\n' "$TS" >>"$FX/log-777-3.txt"; run_probe
want_rc 2 R8b; want_out R8b "$NOTYET1"
row "R8c the probe step concluded cancelled"
new_case r8c; two_clean; jobs 1001 1 777 cancelled cancelled; run_probe
want_rc 2 R8c; want_out R8c "$NOTYET1"
row "R8e one cancelled run, then two clean runs -> PASS"
new_case r8e
add_run 1000 1 "2026-12-06T13:00:01Z"; jobs 1000 1 776; clean_log "$FX/log-776-3.txt"
printf '%s ##[error]The operation was canceled.\n' "$TS" >>"$FX/log-776-3.txt"
two_clean; run_probe
want_rc 0 R8e; want_out R8e "$PASS_LINE"; want_err_empty R8e
row "R8d a cancel line does not hide an off-list line in the same log"
new_case r8d; two_clean; printf '%s %s\n%s ##[error]The operation was canceled.\n' "$TS" "$LEAK" "$TS" >>"$FX/log-777-3.txt"; run_probe
want_rc 5 R8d; want_out R8d "$(ar 'run 1001 line 11')"; want_absent R8d "$LEAK"

# ── Row 10: many off-list lines -> 20 location lines, a count, and the pointer LAST (inside the sweeper's 4 KB tail)
row "R10 400 off-list lines in one log"
new_case r10; two_clean
for ((i = 0; i < 400; i++)); do printf '%s %s%s\n' "$TS" "$LEAK" "$i"; done >>"$FX/log-777-3.txt"
run_probe
want_rc 5 R10; want_err_empty R10; want_absent R10 "$LEAK"
if grep -qxF -- "$AR" < <(tail -c 4000 "$CASE/out"); then pass "R10: the pointer is within the last 4000 bytes of stdout"; else fail "R10: the pointer is not within the last 4000 bytes of stdout"; fi
if [[ "$(tail -n 1 "$CASE/out")" == "$AR" ]]; then pass "R10: the pointer is the last line"; else fail "R10: the last line is [$(tail -n 1 "$CASE/out" | head -c 80)]"; fi
if [[ "$(grep -c '^run 1001 line [0-9]*$' "$CASE/out")" == 20 ]] && grep -qx 'and 380 more' "$CASE/out" \
  && [[ "$(head -n 1 "$CASE/out")" == "run 1001 line 11" ]]; then
  pass "R10: 20 location lines (the first is line 11), then 'and 380 more'"
else
  fail "R10: location lines $(grep -c '^run ' "$CASE/out"), count line [$(grep '^and ' "$CASE/out")]"
fi
row "R10b one noisy run does not hide another leaking run's id"
new_case r10b; two_clean
for ((i = 0; i < 30; i++)); do printf '%s %s%s\n' "$TS" "$LEAK" "$i"; done >>"$FX/log-777-3.txt"
printf '%s %s\n' "$TS" "$LEAK" >>"$FX/log-778-3.txt"
run_probe
want_rc 5 R10b; want_err_empty R10b
if grep -qx 'runs: 1001 1002' "$CASE/out"; then pass "R10b: both leaking run ids are named"; else fail "R10b: runs line [$(grep '^runs: ' "$CASE/out")]"; fi

# ── Row 9: `earliest` derived from git history (no override) ─────────────────────────────────────────────────
GITENV=(env -i PATH="/usr/local/bin:/usr/bin:/bin" HOME="$WORK" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
  GIT_AUTHOR_NAME=suite GIT_AUTHOR_EMAIL=suite@example.invalid GIT_COMMITTER_NAME=suite GIT_COMMITTER_EMAIL=suite@example.invalid)
mk_git_repo() { # <dir> <commits: 1|2> -- the probe copy added in commit 1 at a fixed committer time
  local d="$1"
  assert_fixture_dir "$d"
  mkdir -p "$d/scripts/followthroughs"
  cp "$PROBE" "$d/scripts/followthroughs/deploy-channel-first-run-log-13587.sh"
  "${GITENV[@]}" git -C "$d" init -q -b main
  "${GITENV[@]}" git -C "$d" add scripts
  "${GITENV[@]}" GIT_AUTHOR_DATE="2026-11-01T00:00:00Z" GIT_COMMITTER_DATE="2026-12-06T09:30:00+01:00" git -C "$d" commit -q -m add
  if [[ "$2" == 2 ]]; then
    # A later commit that EDITS the probe copy (a comment line): the floor must stay at the adding commit's time.
    printf '# a later edit\n' >>"$d/scripts/followthroughs/deploy-channel-first-run-log-13587.sh"
    printf 'x\n' >"$d/other"; "${GITENV[@]}" git -C "$d" add other scripts
    "${GITENV[@]}" GIT_COMMITTER_DATE="2026-12-08T09:30:00Z" git -C "$d" commit -q -m later
  fi
}
row "R9a the floor is the committer time of the commit that added the probe (a later commit edits it)"
new_case r9a; mk_git_repo "$WORK/git-a" 2
if [[ "$("${GITENV[@]}" git -C "$WORK/git-a" log --format=%H -- scripts/followthroughs/deploy-channel-first-run-log-13587.sh | wc -l)" == 2 ]]; then
  pass "R9a: two commits touch the probe copy"
else
  fail "R9a: the fixture repo does not have two commits touching the probe copy"
fi
PROBE_UNDER_TEST="$WORK/git-a/scripts/followthroughs/deploy-channel-first-run-log-13587.sh" run_probe DCAC_PROBE_EARLIEST= DCAC_CHECK_SCRIPT="$CHECK"
want_rc 2 R9a; want_out R9a "NOT YET: 0 qualifying run(s) since 2026-12-06T08:30:00Z; PASS needs 2"; want_err_empty R9a
if grep -q -- '--created >=2026-12-06T08:30:00Z' "$CASE/argv"; then pass "R9a: the run lookup used the derived floor"; else fail "R9a: the run lookup argv was [$(grep '^run list' "$CASE/argv")]"; fi
row "R9b a shallow checkout is refused"
new_case r9b; mk_git_repo "$WORK/git-b" 2
"${GITENV[@]}" git clone -q --depth 1 "file://$WORK/git-b" "$WORK/git-b-shallow"
if [[ "$("${GITENV[@]}" git -C "$WORK/git-b-shallow" rev-parse --is-shallow-repository)" == true ]]; then pass "R9b: the fixture clone is shallow"; else fail "R9b: the fixture clone is not shallow"; fi
PROBE_UNDER_TEST="$WORK/git-b-shallow/scripts/followthroughs/deploy-channel-first-run-log-13587.sh" run_probe DCAC_PROBE_EARLIEST= DCAC_CHECK_SCRIPT="$CHECK"
want_rc 3 R9b; want_out R9b "CANNOT ESTABLISH: history-shallow"; want_err_empty R9b
row "R9c a checkout that is not a repository is refused as such (not as shallow)"
new_case r9c; mkdir -p "$WORK/nogit/scripts/followthroughs"
cp "$PROBE" "$WORK/nogit/scripts/followthroughs/deploy-channel-first-run-log-13587.sh"
PROBE_UNDER_TEST="$WORK/nogit/scripts/followthroughs/deploy-channel-first-run-log-13587.sh" run_probe DCAC_PROBE_EARLIEST= DCAC_CHECK_SCRIPT="$CHECK" GIT_CEILING_DIRECTORIES="$WORK"
want_rc 3 R9c; want_out R9c "CANNOT ESTABLISH: not-a-repository"; want_err_empty R9c

# ── Row 6: a new slug in the check script is accepted with no probe edit ─────────────────────────────────────
row "R6 the check script gains a slug -> the probe accepts it through --vocabulary"
new_case r6; two_clean; printf '%s ##[error]deploy_channel_new_slug\n' "$TS" >>"$FX/log-777-3.txt"
run_probe
want_rc 5 "R6 control (pristine check script)"
COPY="$WORK/check-copy.sh"
sed 's/deploy_channel_stems_unparseable deploy_channel_name_present deploy_channel_check_incomplete; do/deploy_channel_stems_unparseable deploy_channel_name_present deploy_channel_check_incomplete deploy_channel_new_slug; do/' "$CHECK" >"$COPY"
if cmp -s "$COPY" "$CHECK"; then fail "R6: the slug edit did not land on the copy"; else pass "R6: the slug edit landed on the copy"; fi
new_case r6b; two_clean; printf '%s ##[error]deploy_channel_new_slug\n' "$TS" >>"$FX/log-777-3.txt"
run_probe DCAC_CHECK_SCRIPT="$COPY" TRIO_BASELINE_TSV="$REAL_TSV"
want_rc 0 R6; want_out R6 "$PASS_LINE"
row "R6b the check script's --vocabulary fails -> 3"
new_case r6c; two_clean; run_probe DCAC_CHECK_SCRIPT="$WORK/no-such-script.sh"
want_rc 3 R6b; want_out R6b "CANNOT ESTABLISH: vocabulary-unreadable"
row "R6c an allowlist pattern grep cannot compile -> 3, never 'no off-list line'"
BADVOCAB="$WORK/check-bad-vocab.sh"
printf 'bash %q --vocabulary || exit 2\nprintf "%%s\\n" "^deploy_channel_(unclosed"\n' "$CHECK" >"$BADVOCAB"
new_case r6d; two_clean; run_probe DCAC_CHECK_SCRIPT="$BADVOCAB"
want_rc 3 R6c; want_out R6c "CANNOT ESTABLISH: vocabulary-unreadable"; want_err_empty R6c

# ── xtrace refusal ───────────────────────────────────────────────────────────────────────────────────────────
row "X the probe refuses to run under xtrace while GH_TOKEN is set"
new_case x; two_clean
( trap '' PIPE; env -i PATH="$STUBBIN:/usr/local/bin:/usr/bin:/bin" GH_TOKEN="ghs_synthetic_suite_token" STUB_DIR="$CASE" bash -x "$PROBE" </dev/null >"$CASE/out" 2>"$CASE/err" ); RC=$?
want_rc 78 X
if grep -q 'ghs_synthetic_suite_token' "$CASE/out" "$CASE/err"; then fail "X: the token reached the trace"; else pass "X: the token reached neither stdout nor the trace"; fi
if [[ ! -s "$CASE/argv" ]]; then pass "X: gh was never called"; else fail "X: gh was called under xtrace"; fi

# ── Floors (printf + exit, never through pass/fail) ──────────────────────────────────────────────────────────
printf '\n=== Results: %s passed, %s failed (%s assertions, %s rows) ===\n' "$PASS" "$FAIL" "$((PASS + FAIL))" "$ROWS"
# The floor literals sit directly above the floor (scripts/guard-vacuity-floor.test.sh slices this block into a neutered
# mutant and needs the bindings in the slice): raise them in the same commit as a new row.
ROW_FLOOR=58
ASSERT_FLOOR=169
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
