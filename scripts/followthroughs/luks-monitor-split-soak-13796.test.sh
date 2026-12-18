#!/usr/bin/env bash
# Tests for luks-monitor-split-soak-13796.sh. A stub `gh` on PATH serves fixture runs,
# artifact lists and timing zips; no network, no real token.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$HERE/luks-monitor-split-soak-13796.sh"
MIN_ASSERTIONS=13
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
jqf=""; url=""
while [ $# -gt 0 ]; do
  case "$1" in
    api|--paginate) shift ;;
    --jq) jqf="$2"; shift 2 ;;
    *) url="$1"; shift ;;
  esac
done
case "$url" in
  repos/jikig-ai/soleur/actions/workflows/infra-validation.yml/runs*)
    [ -f "$F/runs-fail" ] && exit 1
    jq -s '{workflow_runs: .}' "$F/runs.jsonl" | jq -r "$jqf" ;;
  repos/jikig-ai/soleur/actions/runs/*/artifacts*)
    id="${url#repos/jikig-ai/soleur/actions/runs/}"; id="${id%%/*}"
    cat "$F/arts-$id.json" ;;
  repos/jikig-ai/soleur/actions/artifacts/*/zip)
    aid="${url#repos/jikig-ai/soleur/actions/artifacts/}"; aid="${aid%%/*}"
    cat "$F/zips/$aid.zip" ;;
  *) echo "STUB-UNEXPECTED $url" >&2; exit 64 ;;
esac
STUB
  chmod +x "$F/bin/gh"
}

# add_run <run-id> <created_at> <artifact-spec>...
#   artifact-spec = <artifact-id>:<name-index>:<main_ms>:<main_verdict>:<g34_ms>:<g34_verdict>
add_run() {
  local id="$1" created="$2"; shift 2
  printf '{"id": %s, "created_at": "%s"}\n' "$id" "$created" >> "$F/runs.jsonl"
  local arts="[]" spec aid idx mms mv gms gv
  for spec in "$@"; do
    IFS=: read -r aid idx mms mv gms gv <<< "$spec"
    arts="$(jq -c --argjson a "$aid" --arg n "suite-timings-infra-$idx" \
      '. + [{id: $a, name: $n, expired: false}]' <<< "$arts")"
    # One python spawn per distinct row set; identical zips are copied (keeps the suite fast).
    local key="$ROOT/cache-$mms-$mv-$gms-$gv.zip"
    [ -f "$key" ] || python3 -I - "$key" "$MAIN	$mms	$mv" "$G34	$gms	$gv" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("suite-timings.tsv", "apps/web-platform/infra/other.test.sh\t9999\tPASS\n"
               + "\n".join(sys.argv[2:]) + "\n")
PY
    cp "$key" "$F/zips/$aid.zip"
  done
  printf '{"artifacts": %s}\n' "$arts" > "$F/arts-$id.json"
}

# add_runs <count> <first-id> <main_ms> <g34_ms>: green runs after the cutoff.
add_runs() {
  local i
  for ((i = 0; i < $1; i++)); do
    add_run "$(( $2 + i ))" "2026-12-19T10:00:00Z" "$(( ($2 + i) * 10 )):1:$3:PASS:$4:PASS"
  done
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

new_fixture pass;  add_runs 20 100 60000 45000; probe
expect "20 green runs under budget -> PASS" 0 "PASS: luks-monitor-install.test.sh: n=20"

new_fixture short; add_runs 19 100 60000 45000; probe
expect "19 runs -> NOT YET" 2 "NOT YET"

new_fixture p90;   add_runs 20 100 200000 45000; probe
expect "p90 over budget -> FAIL" 1 "FAIL: luks-monitor-install.test.sh: n=20 p90=200000"

new_fixture kill;  add_runs 20 100 60000 45000
add_run 500 "2026-12-19T11:00:00Z" "5000:2:60000:PASS:360004:FAIL"; probe
expect "a kill at the bound -> FAIL even with enough samples" 1 "killed at 360004 ms"

new_fixture attempt1; add_runs 20 100 60000 45000
add_run 600 "2026-12-19T11:00:00Z" "6000:3:361000:FAIL:45000:PASS" "6001:3:60000:PASS:45000:PASS"; probe
expect "attempt-1 artifact (lowest id) is read, a re-run's pass cannot hide a kill" 1 "run 600"

new_fixture redbelow; add_runs 20 100 60000 45000
add_run 700 "2026-12-19T11:00:00Z" "7000:1:5000:FAIL:45000:PASS"; probe
expect "an assertion failure below the bound is not a timing sample and not a kill" 0 "PASS"

new_fixture old;   add_runs 20 100 60000 45000; probe "2026-12-20T00:00:00Z"
expect "runs created before the cutoff are not counted" 2 "0/20 samples"

new_fixture nocut; add_runs 20 100 60000 45000; probe ""
expect "unset cutoff -> NOT YET" 2 "NOT YET: cutoff"

new_fixture badcut; probe "2026-12-18"
expect "malformed cutoff -> NOT YET" 2 "not ISO-8601"

new_fixture apifail; touch "$F/runs-fail"; probe
expect "runs list failure -> CANNOT ESTABLISH" 3 "gh api runs list failed"

new_fixture badzip; add_runs 20 100 60000 45000
printf 'not a zip' > "$F/zips/1000.zip"; probe
expect "unreadable artifact -> CANNOT ESTABLISH" 3 "not a readable timings zip"

new_fixture badms; add_run 800 "2026-12-19T11:00:00Z" "8000:1:12x:PASS:45000:PASS"; probe
expect "a non-numeric ms field -> CANNOT ESTABLISH" 3 "CANNOT ESTABLISH"

new_fixture notoken; RC=0
OUT="$(PATH="$F/bin:$PATH" GH_TOKEN="" SOLEUR_FT_EARLIEST="$CUT" bash "$PROBE" 2>&1)" || RC=$?
expect "no GH_TOKEN -> NOT YET" 2 "GH_TOKEN not set"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
if [ $((PASS + FAIL)) -lt "$MIN_ASSERTIONS" ]; then
  printf 'ANTI-VACUITY: %s assertions ran, floor is %s\n' "$((PASS + FAIL))" "$MIN_ASSERTIONS"
  exit 1
fi
[ "$FAIL" -eq 0 ]
