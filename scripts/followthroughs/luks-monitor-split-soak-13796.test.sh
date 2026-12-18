#!/usr/bin/env bash
# Tests for luks-monitor-split-soak-13796.sh. A stub `gh` on PATH serves fixture runs,
# artifact lists, attempt-1 records and timing zips; no network, no real token.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$HERE/luks-monitor-split-soak-13796.sh"
PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$1"; }

# Instrument self-test: both counters must move, or every verdict below is meaningless.
ok "instrument: ok() counts"; bad "instrument: bad() counts (expected, cleared below)"
if [ "$PASS" -ne 1 ] || [ "$FAIL" -ne 1 ]; then
  printf 'INSTRUMENT BROKEN: PASS=%s FAIL=%s\n' "$PASS" "$FAIL"; exit 1
fi
PASS=0; FAIL=0

ROOT="$(mktemp -d)" || { printf 'mktemp failed\n'; exit 1; }
trap 'rm -rf -- "$ROOT"' EXIT
CUT="2026-12-18T00:00:00Z"
# Feed labels (data in synthetic timing rows, not suites this test runs).
INFRA_DIR="apps/web-platform/infra"
MAIN="$INFRA_DIR/luks-monitor-install.test.sh"
G34="$INFRA_DIR/luks-monitor-install-g34.test.sh"

new_fixture() {
  export F="$ROOT/$1"; mkdir -p "$F/bin" "$F/zips"; : > "$F/runs.jsonl"
  cat > "$F/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -u
url=""
while [ $# -gt 0 ]; do
  case "$1" in
    api|--paginate) shift ;;
    *) url="$1"; shift ;;
  esac
done
printf '%s\n' "$url" >> "$F/calls.log"
case "$url" in
  repos/jikig-ai/soleur/actions/workflows/infra-validation.yml/runs*)
    [ -f "$F/runs-fail" ] && { echo "HTTP 502" >&2; exit 1; }
    # Honour a status filter the way the API does, so a probe that re-adds one is caught.
    case "$url" in
      *status=completed*) jq -s '{workflow_runs: map(select(.status == "completed"))}' "$F/runs.jsonl" ;;
      *) jq -s '{workflow_runs: .}' "$F/runs.jsonl" ;;
    esac ;;
  repos/jikig-ai/soleur/actions/runs/*/attempts/1/jobs*)
    id="${url#repos/jikig-ai/soleur/actions/runs/}"; id="${id%%/*}"
    [ -f "$F/jobs-fail-$id" ] && { echo "HTTP 502" >&2; exit 1; }
    if [ -f "$F/jobs-$id.json" ]; then cat "$F/jobs-$id.json"
    else echo '{"jobs": [{"name": "deploy-script-tests-fixed", "conclusion": "success"}, {"name": "deploy-script-tests (2/4)", "conclusion": "success"}]}'; fi ;;
  repos/jikig-ai/soleur/actions/runs/*/attempts/1)
    id="${url#repos/jikig-ai/soleur/actions/runs/}"; id="${id%%/*}"
    [ -f "$F/att-fail-$id" ] && { echo "HTTP 404" >&2; exit 1; }
    if [ -f "$F/att-$id.json" ]; then cat "$F/att-$id.json"
    else echo '{"status": "completed", "updated_at": "2026-12-31T00:00:00Z"}'; fi ;;
  repos/jikig-ai/soleur/actions/runs/*/artifacts*)
    id="${url#repos/jikig-ai/soleur/actions/runs/}"; id="${id%%/*}"
    [ -f "$F/arts-$id.json" ] || { echo "HTTP 500" >&2; exit 1; }
    cat "$F/arts-$id.json" ;;
  repos/jikig-ai/soleur/actions/artifacts/*/zip)
    aid="${url#repos/jikig-ai/soleur/actions/artifacts/}"; aid="${aid%%/*}"
    [ -f "$F/zips/$aid.zip" ] || { echo "HTTP 410" >&2; exit 1; }
    cat "$F/zips/$aid.zip" ;;
  *) echo "STUB-UNEXPECTED $url" >&2; exit 64 ;;
esac
STUB
  chmod +x "$F/bin/gh"
}

ts() { printf '2026-12-19T%02d:%02d:00Z' $((10 + $1 / 60)) $(($1 % 60)); }

# add_run <run-id> <created_at> <attempt> <conclusion> <event> <branch> <artifact-spec>...
#   artifact-spec = aid|index|created_at|expired|main_ms|main_verdict|g34_ms|g34_verdict
#   (an ms of "-" omits that half's row; "DUP" in main_ms writes the main row twice, "BAD" a
#   non-numeric ms, "BIG" a 6 MB member; an index of "logs" names the artifact
#   infra-suite-logs-2, the log bundle a failing leg also uploads)
#   A conclusion of "in_progress" lists the run with status in_progress.
add_run() {
  local id="$1" created="$2" attempt="$3" concl="$4" ev="$5" br="$6"; shift 6
  jq -cn --argjson id "$id" --arg c "$created" --argjson a "$attempt" --arg k "$concl" \
    --arg e "$ev" --arg b "$br" \
    '{id: $id, created_at: $c, run_attempt: $a, event: $e, head_branch: $b}
     + (if $k == "in_progress" then {status: "in_progress", conclusion: null}
        else {status: "completed", conclusion: $k} end)' \
    >> "$F/runs.jsonl"
  local arts="[]" spec aid idx acr exp mms mv gms gv key
  for spec in "$@"; do
    IFS='|' read -r aid idx acr exp mms mv gms gv <<< "$spec"
    local aname="suite-timings-infra-$idx"; [ "$idx" = "logs" ] && aname="infra-suite-logs-2"
    arts="$(jq -c --argjson a "$aid" --arg n "$aname" --arg c "$acr" \
      --argjson x "$exp" '. + [{id: $a, name: $n, created_at: $c, expired: $x}]' <<< "$arts")"
    key="$ROOT/cache-$mms-$mv-$gms-$gv.zip"
    [ -f "$key" ] || python3 -I - "$key.$BASHPID" "$MAIN" "$mms" "$mv" "$G34" "$gms" "$gv" <<'PY'
import sys, zipfile
key, m, mms, mv, g, gms, gv = sys.argv[1:]
rows = ["apps/web-platform/infra/other.test.sh\t9999\tPASS"]
if mms == "DUP":
    rows += [f"{m}\t60000\tPASS", f"{m}\t60000\tPASS"]
elif mms == "BAD":
    rows += [f"{m}\t12x\tPASS"]
elif mms == "BIG":
    rows += ["x" * (6 * 1024 * 1024)]
elif mms != "-":
    rows.append(f"{m}\t{mms}\t{mv}")
if gms != "-":
    rows.append(f"{g}\t{gms}\t{gv}")
with zipfile.ZipFile(key, "w") as z:
    z.writestr("suite-timings.tsv", "\n".join(rows) + "\n")
PY
    [ -f "$key" ] || mv -f "$key.$BASHPID" "$key" 2>/dev/null; rm -f "$key.$BASHPID"
    cp "$key" "$F/zips/$aid.zip"
  done
  printf '{"artifacts": %s}\n' "$arts" > "$F/arts-$id.json"
}

# green <run-id> <n> [main_ms] [g34_ms] [main_v]: one main push run, both halves in one feed.
green() {
  add_run "$1" "$(ts "$2")" 1 success push main \
    "$(( $1 * 10 ))|2|$(ts "$2")|false|${3:-60000}|${5:-PASS}|${4:-45000}|PASS"
}
# add_runs <count> <first-id> [main_ms] [g34_ms]: green runs, written NEWEST FIRST so the
# probe's own oldest-first ordering is what puts them in sequence.
add_runs() {
  local i
  for ((i = $1 - 1; i >= 0; i--)); do green "$(( $2 + i ))" "$(( $2 - 100 + i ))" "${3:-60000}" "${4:-45000}"; done
}

probe() {
  RC=0
  OUT="$(PATH="$F/bin:$PATH" GH_TOKEN=fake SOLEUR_FT_EARLIEST="${1-$CUT}" \
    timeout 120 bash "$PROBE" 2>&1)" || RC=$?
}

expect() { # expect <name> <rc> <substring>
  if [ "$RC" -eq "$2" ] && [[ "$OUT" == *"$3"* ]]; then ok "$1"
  else bad "$1 (rc=$RC want $2; out: ${OUT:0:300})"; fi
}

CASES=()
# --- verdicts over the sample -------------------------------------------------------------
c_pass() {
new_fixture pass;  add_runs 20 100; probe
expect "20 green main runs under budget -> PASS" 0 "PASS: luks-monitor-install.test.sh: n=20"

}
CASES+=(c_pass)
c_short() {
new_fixture short; add_runs 19 100; probe
expect "19 runs -> NOT YET" 2 "19/20 samples"

}
CASES+=(c_short)
c_p90() {
new_fixture p90;   add_runs 20 100 200000; probe
expect "p90 over budget -> FAIL" 1 "FAIL: luks-monitor-install.test.sh: n=20 p90=200000"

}
CASES+=(c_p90)
c_edge() {
new_fixture edge;  add_runs 20 100 60000 180000; probe
expect "p90 exactly at the budget -> FAIL (budget is strict)" 1 "p90=180000"

}
CASES+=(c_edge)
# Nearest-rank p90 of 20 is the 18th smallest. Two slow runs leave it fast; three do not.
c_rank2() {
new_fixture rank2; add_runs 18 100; green 200 30 190000; green 201 31 190000; probe
expect "two slow samples in 20 -> p90 is the 18th smallest (PASS)" 0 "luks-monitor-install.test.sh: n=20 p90=60000"
}
CASES+=(c_rank2)
c_rank3() {
new_fixture rank3; add_runs 17 100; green 200 30 190000; green 201 31 190000; green 202 32 190000; probe
expect "three slow samples in 20 -> p90 is slow (FAIL)" 1 "p90=190000"

}
CASES+=(c_rank3)
c_kill() {
new_fixture kill;  add_runs 19 100; green 500 50 360000 45000 FAIL; probe
expect "a kill recorded at exactly the bound -> FAIL" 1 "verdict=FAIL at 360000 ms"

}
CASES+=(c_kill)
c_lowbound() {
new_fixture lowbound; add_runs 19 100; green 500 50 300000 45000 FAIL; probe
expect "a kill at a lowered bound (any FAIL row) -> FAIL" 1 "verdict=FAIL at 300000 ms"

}
CASES+=(c_lowbound)
c_redbelow() {
new_fixture redbelow; add_runs 19 100; green 500 50 5000 45000 FAIL; probe
expect "an assertion failure below the bound fails the soak" 1 "verdict=FAIL at 5000 ms"

}
CASES+=(c_redbelow)
c_unacc() {
new_fixture unacc; add_runs 19 100; green 500 50 0 45000 skip=unaccounted; probe
expect "a suite the runner lost (skip=unaccounted) fails the soak" 1 "verdict=skip=unaccounted"

}
CASES+=(c_unacc)
c_earlykill() {
new_fixture earlykill; green 500 0 360000 45000 FAIL; probe
expect "a kill before 20 runs have landed -> FAIL at once, not NOT YET" 1 "verdict=FAIL"

}
CASES+=(c_earlykill)
# --- the sample is the FIXED earliest prefix ------------------------------------------------
c_oldestkill() {
new_fixture oldestkill; add_runs 20 100
add_run 990 "2026-12-19T09:00:00Z" 1 failure push main "9900|2|2026-12-19T09:00:00Z|false|360000|FAIL|45000|PASS"; probe
expect "a kill in the earliest run (listed last, highest id) is inside the sample" 1 "run 990:"

}
CASES+=(c_oldestkill)
c_after20() {
new_fixture after20; add_runs 20 100; green 900 90 360000 45000 FAIL; probe
expect "a kill after the first 20 runs is outside the fixed sample -> PASS" 0 "PASS"
if ! grep -q 'runs/900/artifacts' "$F/calls.log"; then ok "runs past the sample are never downloaded"
else bad "runs past the sample are never downloaded"; fi

}
CASES+=(c_after20)
c_old() {
new_fixture old; add_runs 20 100; probe "2026-12-20T00:00:00Z"
expect "runs created before the cutoff are not counted" 2 "0/20 samples"

}
CASES+=(c_old)
c_prruns() {
new_fixture prruns; add_runs 20 100
add_run 800 "$(ts 1)" 1 failure pull_request feat-x "8000|2|$(ts 1)|false|360000|FAIL|45000|PASS"
add_run 801 "$(ts 2)" 1 failure push other "8010|2|$(ts 2)|false|360000|FAIL|45000|PASS"; probe
expect "pull_request and non-main runs are not part of the sample" 0 "PASS"

}
CASES+=(c_prruns)
c_pronly() {
new_fixture pronly; for i in $(seq 0 19); do
  add_run "$((300 + i))" "$(ts "$i")" 1 success pull_request feat-x "$((3000 + i))|2|$(ts "$i")|false|60000|PASS|45000|PASS"
done; probe
expect "20 green pull_request runs are not 20 samples" 2 "0/20 samples"

}
CASES+=(c_pronly)
c_skipped() {
new_fixture skipped; add_runs 20 100; add_run 40 "2026-12-19T09:00:00Z" 1 skipped push main
printf '{"jobs": []}\n' > "$F/jobs-40.json"; probe
expect "a run whose attempt 1 ran no job is not part of the sample" 0 "PASS"

}
CASES+=(c_skipped)
# --- attempt 1 only --------------------------------------------------------------------------
# Run 600 was re-run. Its attempt-1 feed holds a kill; the re-run's feed (created after attempt
# 1 ended) passes and has the LOWER id, so lowest-id alone would read the wrong attempt.
c_attempt1() {
new_fixture attempt1; add_runs 19 100
add_run 600 "$(ts 50)" 2 success push main \
  "6005|2|2026-12-19T12:00:00Z|false|360000|FAIL|45000|PASS" \
  "6001|2|2026-12-19T12:30:00Z|false|60000|PASS|45000|PASS"
printf '{"status": "completed", "updated_at": "2026-12-19T12:00:09Z"}\n' > "$F/att-600.json"; probe
expect "a re-run's passing feed cannot hide the attempt-1 kill" 1 "run 600:"

}
CASES+=(c_attempt1)
c_attfail() {
new_fixture attfail; add_runs 19 100
add_run 600 "$(ts 50)" 2 success push main "6001|2|$(ts 50)|false|60000|PASS|45000|PASS"
touch "$F/att-fail-600"; probe
expect "an unreadable attempt-1 record -> CANNOT ESTABLISH" 3 "attempt 1 of run 600 unreadable"

}
CASES+=(c_attfail)
# --- every run in the sample must be readable -----------------------------------------------
c_expired() {
new_fixture expired; add_runs 19 100
add_run 700 "$(ts 50)" 1 failure push main "7000|2|$(ts 50)|true|360000|FAIL|45000|PASS"; probe
expect "an expired attempt-1 feed in the sample -> CANNOT ESTABLISH, never PASS" 3 "has expired"

}
CASES+=(c_expired)
c_nofeed() {
new_fixture nofeed; add_runs 19 100; add_run 700 "$(ts 50)" 1 failure push main; probe
expect "a run whose leg ran but left no timing feed -> CANNOT ESTABLISH, stated as permanent" 3 "luks-monitor-install.test.sh has 0 rows in its feeds (want exactly 1); this run is inside the fixed sample"

}
CASES+=(c_nofeed)
c_nog34() {
new_fixture nog34; add_runs 19 100
add_run 700 "$(ts 50)" 1 success push main "7000|2|$(ts 50)|false|60000|PASS|-|-"; probe
expect "a run missing one half -> CANNOT ESTABLISH" 3 "luks-monitor-install-g34.test.sh has 0 rows"

}
CASES+=(c_nog34)
c_split() {
new_fixture split; add_runs 19 100
add_run 700 "$(ts 50)" 1 success push main \
  "7000|2|$(ts 50)|false|60000|PASS|-|-" "7001|3|$(ts 50)|false|-|-|45000|PASS"; probe
expect "halves on two legs (two feeds) are both read" 0 "PASS"

}
CASES+=(c_split)
c_dup() {
new_fixture dup; add_runs 19 100
add_run 700 "$(ts 50)" 1 success push main "7000|2|$(ts 50)|false|DUP|PASS|45000|PASS"; probe
expect "a half with two rows in one run -> CANNOT ESTABLISH" 3 "has 2 rows"

}
CASES+=(c_dup)
# --- the sample is not fixed while an attempt 1 is still running ----------------------------
c_pending() {
new_fixture pending; add_runs 20 100; add_run 30 "2026-12-19T09:00:00Z" 1 in_progress push main
printf '{"status": "in_progress", "updated_at": "2026-12-19T09:05:00Z"}\n' > "$F/att-30.json"; probe
expect "an earliest run still on attempt 1 -> NOT YET, not a shifted sample" 2 "attempt 1 of run 30 is in_progress"

}
CASES+=(c_pending)
# Run 31 holds an attempt-1 kill and is being re-run (status in_progress). A status filter would
# drop it from the list and the 20 later green runs would PASS.
c_rerunning() {
new_fixture rerunning; add_runs 20 100
add_run 31 "2026-12-19T09:00:00Z" 2 in_progress push main "310|2|2026-12-19T09:10:00Z|false|360000|FAIL|45000|PASS"
printf '{"status": "completed", "updated_at": "2026-12-19T09:20:00Z"}\n' > "$F/att-31.json"; probe
expect "a run being re-run stays in the sample; its attempt-1 kill fails the soak" 1 "run 31:"

}
CASES+=(c_rerunning)
c_killpending() {
new_fixture killpending; green 500 0 360000 45000 FAIL; add_run 501 "$(ts 1)" 1 in_progress push main
printf '{"status": "in_progress", "updated_at": "%s"}\n' "$(ts 1)" > "$F/att-501.json"; probe
expect "a kill already read outranks a later run still in progress" 1 "run 500:"

}
CASES+=(c_killpending)
c_killunread() {
new_fixture killunread; green 500 0 360000 45000 FAIL; add_run 501 "$(ts 1)" 1 failure push main; probe
expect "a kill already read outranks a later unreadable run" 1 "run 500:"

}
CASES+=(c_killunread)
c_legsred() {
new_fixture legsred; add_runs 20 100; add_run 43 "2026-12-19T09:00:00Z" 1 failure push main "430|2|2026-12-19T09:00:00Z|false|360000|FAIL|45000|PASS"
printf '{"jobs": [{"name": "deploy-script-tests (1/4)", "conclusion": "failure"}, {"name": "deploy-script-tests (2/4)", "conclusion": "cancelled"}, {"name": "deploy-script-tests (3/4)", "conclusion": "timed_out"}]}\n' > "$F/jobs-43.json"; probe
expect "a leg that failed, was cancelled or timed out still ran: its kill is read" 1 "run 43:"
}
CASES+=(c_legsred)
c_queued() {
new_fixture queued; add_runs 20 100; add_run 44 "2026-12-19T09:00:00Z" 1 in_progress push main
printf '{"status": "queued", "updated_at": "2026-12-19T09:00:00Z"}\n' > "$F/att-44.json"
printf '{"jobs": [{"name": "deploy-script-tests (2/4)", "conclusion": null}]}\n' > "$F/jobs-44.json"; probe
expect "an attempt 1 that is queued (not only in_progress) -> NOT YET" 2 "attempt 1 of run 44 is queued"
}
CASES+=(c_queued)
c_killthendl() {
new_fixture killthendl; add_runs 19 100
add_run 700 "$(ts 50)" 1 failure push main "7000|2|$(ts 50)|false|360000|FAIL|-|-" "7001|3|$(ts 50)|false|-|-|45000|PASS"
rm "$F/zips/7001.zip"; probe
expect "a kill read from one feed outranks a failed download of the run's next feed" 1 "run 700:"
}
CASES+=(c_killthendl)
c_laterpending() {
new_fixture laterpending; add_runs 20 100; add_run 999 "2026-12-19T15:00:00Z" 1 in_progress push main
printf '{"status": "in_progress", "updated_at": "2026-12-19T15:00:00Z"}\n' > "$F/att-999.json"; probe
expect "a run still in progress after the 20-run sample does not hold the verdict" 0 "PASS"
}
CASES+=(c_laterpending)
# --- which runs are in the sample ---------------------------------------------------------------
c_duppush() {
new_fixture duppush; add_runs 20 100; add_run 41 "2026-12-19T09:00:00Z" 1 success push main
# shellcheck disable=SC2016  # the literal ${{ }} is the unexpanded matrix name GitHub reports
printf '{"jobs": [{"name": "deploy-script-tests (${{ matrix.leg }}/4)", "conclusion": "skipped"}, {"name": "deploy-script-tests-done", "conclusion": "success"}]}\n' > "$F/jobs-41.json"; probe
expect "a duplicate push (deploy-script-tests skipped, no feed) is not part of the sample" 0 "PASS"

}
CASES+=(c_duppush)
c_fixedonly() {
new_fixture fixedonly; add_runs 20 100; add_run 42 "2026-12-19T09:00:00Z" 1 success push main
printf '{"jobs": [{"name": "deploy-script-tests-fixed", "conclusion": "success"}]}\n' > "$F/jobs-42.json"; probe
expect "only the matrix legs count as a deploy-script-tests leg" 0 "PASS"

}
CASES+=(c_fixedonly)
c_jobsfail() {
new_fixture jobsfail; add_runs 20 100; touch "$F/jobs-fail-100"; probe
expect "an unreadable attempt-1 job list -> CANNOT ESTABLISH" 3 "attempt-1 jobs of run 100 unreadable"

}
CASES+=(c_jobsfail)
# --- attempt-1 artifact selection ----------------------------------------------------------------
c_lowestid() {
new_fixture lowestid; add_runs 19 100
add_run 610 "$(ts 50)" 1 success push main \
  "6100|2|$(ts 50)|false|360000|FAIL|45000|PASS" "6109|2|$(ts 51)|false|60000|PASS|45000|PASS"; probe
expect "two copies of one feed inside attempt 1's window -> the lowest id is read" 1 "run 610:"

}
CASES+=(c_lowestid)
c_logs() {
new_fixture logs; add_runs 19 100
add_run 620 "$(ts 50)" 1 failure push main \
  "6200|2|$(ts 50)|false|360000|FAIL|45000|PASS" "6201|logs|$(ts 50)|false|1|PASS|1|PASS"; probe
expect "a failing leg's log bundle beside the feed is ignored, the kill is read" 1 "run 620:"

}
CASES+=(c_logs)
c_atedge() {
new_fixture atedge; add_runs 19 100
add_run 630 "$(ts 50)" 2 success push main "6300|2|2026-12-19T12:00:09Z|false|360000|FAIL|45000|PASS"
printf '{"status": "completed", "updated_at": "2026-12-19T12:00:09Z"}\n' > "$F/att-630.json"; probe
expect "a feed created at the second attempt 1 ended is attempt 1's" 1 "run 630:"

}
CASES+=(c_atedge)
c_noend() {
new_fixture noend; add_runs 19 100
add_run 640 "$(ts 50)" 2 success push main "6400|2|$(ts 50)|false|60000|PASS|45000|PASS"
printf '{"status": "completed", "updated_at": null}\n' > "$F/att-640.json"; probe
expect "an attempt 1 with no updated_at -> CANNOT ESTABLISH" 3 "no usable updated_at"

}
CASES+=(c_noend)
c_manyfeeds() {
new_fixture manyfeeds; add_runs 19 100
add_run 650 "$(ts 50)" 1 success push main "6500|2|$(ts 50)|false|60000|PASS|45000|PASS" \
  "6501|11|$(ts 50)|false|-|-|-|-" "6502|12|$(ts 50)|false|-|-|-|-" "6503|13|$(ts 50)|false|-|-|-|-" \
  "6504|14|$(ts 50)|false|-|-|-|-" "6505|15|$(ts 50)|false|-|-|-|-" "6506|16|$(ts 50)|false|-|-|-|-" \
  "6507|17|$(ts 50)|false|-|-|-|-" "6508|18|$(ts 50)|false|-|-|-|-"; probe
expect "more than 8 timing feeds in one run -> CANNOT ESTABLISH" 3 "more than 8 timing feeds"

}
CASES+=(c_manyfeeds)
c_bigzip() {
new_fixture bigzip; add_runs 19 100
add_run 660 "$(ts 50)" 1 success push main "6600|2|$(ts 50)|false|BIG|PASS|45000|PASS"; probe
expect "an oversized zip member -> CANNOT ESTABLISH" 3 "not a readable timings zip"

}
CASES+=(c_bigzip)
c_noverdict() {
new_fixture noverdict; add_runs 19 100
add_run 670 "$(ts 50)" 1 success push main "6700|2|$(ts 50)|false|60000||45000|PASS"; probe
expect "a luks row with an empty verdict -> CANNOT ESTABLISH" 3 "not a readable timings zip"

}
CASES+=(c_noverdict)
# --- transport and parse failures -------------------------------------------------------------
c_apifail() {
new_fixture apifail; touch "$F/runs-fail"; probe
expect "runs list failure -> CANNOT ESTABLISH" 3 "gh api runs list failed"

}
CASES+=(c_apifail)
c_artsfail() {
new_fixture artsfail; add_runs 20 100; rm "$F/arts-100.json"; probe
expect "artifact list failure -> CANNOT ESTABLISH" 3 "artifact list for run 100 unreadable"

}
CASES+=(c_artsfail)
c_dlfail() {
new_fixture dlfail; add_runs 20 100; rm "$F/zips/1000.zip"; probe
expect "artifact download failure -> CANNOT ESTABLISH (stderr kept)" 3 "HTTP 410"

}
CASES+=(c_dlfail)
c_badzip() {
new_fixture badzip; add_runs 20 100; printf 'not a zip' > "$F/zips/1000.zip"; probe
expect "unreadable artifact -> CANNOT ESTABLISH" 3 "not a readable timings zip"

}
CASES+=(c_badzip)
c_badms() {
new_fixture badms; add_runs 19 100
add_run 700 "$(ts 50)" 1 success push main "7000|2|$(ts 50)|false|BAD|PASS|45000|PASS"; probe
expect "a malformed luks row -> CANNOT ESTABLISH" 3 "not a readable timings zip"

}
CASES+=(c_badms)
c_badid() {
new_fixture badid; printf '{"id": "12x", "created_at": "%s", "run_attempt": 1, "conclusion": "success", "event": "push", "head_branch": "main"}\n' "$(ts 1)" > "$F/runs.jsonl"; probe
expect "a non-numeric run id -> CANNOT ESTABLISH" 3 "malformed run id"

}
CASES+=(c_badid)
# --- preconditions -------------------------------------------------------------------------------
c_nocut() {
new_fixture nocut; add_runs 20 100; probe ""
expect "unset cutoff -> NOT YET" 2 "NOT YET: cutoff"

}
CASES+=(c_nocut)
c_badcut() {
new_fixture badcut; probe "2026-12-18"
expect "malformed cutoff -> NOT YET" 2 "not ISO-8601"

}
CASES+=(c_badcut)
c_notoken() {
new_fixture notoken; RC=0
OUT="$(PATH="$F/bin:$PATH" GH_TOKEN="" SOLEUR_FT_EARLIEST="$CUT" bash "$PROBE" 2>&1)" || RC=$?
expect "no GH_TOKEN -> NOT YET" 2 "GH_TOKEN not set"

}
CASES+=(c_notoken)
c_xtrace() {
new_fixture xtrace; RC=0
OUT="$(PATH="$F/bin:$PATH" GH_TOKEN=fake SOLEUR_FT_EARLIEST="$CUT" bash -x "$PROBE" 2>&1)" || RC=$?
expect "xtrace with a token set -> refused (78)" 78 "refusing to trace"


}
CASES+=(c_xtrace)
# Cases are independent fixtures: run them in parallel, then count the ok/FAIL lines.
JOBS="$(nproc 2>/dev/null || echo 4)"
for c in "${CASES[@]}"; do
  while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do wait -n; done
  ( "$c" ) > "$ROOT/out-$c.txt" 2>&1 &
done
wait
for c in "${CASES[@]}"; do cat "$ROOT/out-$c.txt"; done
PASS="$(cat "$ROOT"/out-c_*.txt | grep -c '^ok ')"
FAIL="$(cat "$ROOT"/out-c_*.txt | grep -c '^FAIL ')"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
MIN_ASSERTIONS=53
if [ $((PASS + FAIL)) -lt "$MIN_ASSERTIONS" ]; then
  printf 'ANTI-VACUITY: %s assertions ran, floor is %s\n' "$((PASS + FAIL))" "$MIN_ASSERTIONS"  >&2
  exit 1
fi
[ "$FAIL" -eq 0 ]
