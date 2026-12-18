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
MAIN="apps/web-platform/infra/luks-monitor-install.test.sh"
G34="apps/web-platform/infra/luks-monitor-install-g34.test.sh"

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
    jq -s '{workflow_runs: .}' "$F/runs.jsonl" ;;
  repos/jikig-ai/soleur/actions/runs/*/attempts/1)
    id="${url#repos/jikig-ai/soleur/actions/runs/}"; id="${id%%/*}"
    [ -f "$F/att-$id.json" ] || { echo "HTTP 404" >&2; exit 1; }
    cat "$F/att-$id.json" ;;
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
#   (an ms of "-" omits that half's row; "DUP" in main_ms writes the main row twice)
add_run() {
  local id="$1" created="$2" attempt="$3" concl="$4" ev="$5" br="$6"; shift 6
  jq -cn --argjson id "$id" --arg c "$created" --argjson a "$attempt" --arg k "$concl" \
    --arg e "$ev" --arg b "$br" \
    '{id: $id, created_at: $c, run_attempt: $a, conclusion: $k, event: $e, head_branch: $b}' \
    >> "$F/runs.jsonl"
  local arts="[]" spec aid idx acr exp mms mv gms gv key
  for spec in "$@"; do
    IFS='|' read -r aid idx acr exp mms mv gms gv <<< "$spec"
    arts="$(jq -c --argjson a "$aid" --arg n "suite-timings-infra-$idx" --arg c "$acr" \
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
    bash "$PROBE" 2>&1)" || RC=$?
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
add_run 50 "2026-12-19T09:00:00Z" 1 failure push main "500|2|2026-12-19T09:00:00Z|false|360000|FAIL|45000|PASS"; probe
expect "a kill in the earliest run (listed last) is inside the sample" 1 "run 50:"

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
new_fixture skipped; add_runs 20 100; add_run 40 "$(ts 0)" 1 skipped push main; probe
expect "a skipped run (no job ran) is not part of the sample" 0 "PASS"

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
printf '{"run_attempt": 1, "updated_at": "2026-12-19T12:00:09Z"}\n' > "$F/att-600.json"; probe
expect "a re-run's passing feed cannot hide the attempt-1 kill" 1 "run 600:"

}
CASES+=(c_attempt1)
c_attfail() {
new_fixture attfail; add_runs 19 100
add_run 600 "$(ts 50)" 2 success push main "6001|2|$(ts 50)|false|60000|PASS|45000|PASS"; probe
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
expect "a run with no timing feed -> CANNOT ESTABLISH" 3 "run 700: luks-monitor-install.test.sh has 0 rows"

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
expect "a non-numeric run id -> CANNOT ESTABLISH" 3 "malformed run entry"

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
MIN_ASSERTIONS=35
if [ $((PASS + FAIL)) -lt "$MIN_ASSERTIONS" ]; then
  printf 'ANTI-VACUITY: %s assertions ran, floor is %s\n' "$((PASS + FAIL))" "$MIN_ASSERTIONS"  >&2
  exit 1
fi
[ "$FAIL" -eq 0 ]
