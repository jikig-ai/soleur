#!/usr/bin/env bash
# Harness for injector-watch-routing-14436.sh. A false PASS closes the tracker with nobody paged, so that is the costly error.
# Fixtures are synthesized; the last row reads the real file, so a reshaped one is noticed here. `gh` is a stub that runs the
# probe's own --jq expression over a synthesized API reply.
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$HERE/injector-watch-routing-14436.sh"
fails=0
checks=0
pass() { printf '  PASS: %s\n' "$1"; checks=$((checks + 1)); }
fail() { printf '  FAIL: %s\n' "$1" >&2; fails=$((fails + 1)); checks=$((checks + 1)); }
# Both helpers must move their counters, or no verdict below is measured.
pass "self-test" >/dev/null; fail "self-test" 2>/dev/null
if [[ "$checks" -ne 2 || "$fails" -ne 1 ]]; then
  echo "[FATAL] instrument self-test: pass()/fail() did not record one pass and one fail" >&2; exit 2
fi
fails=0; checks=0

[[ -x "$PROBE" ]] || { echo "FATAL: probe not executable at $PROBE" >&2; exit 1; }
WORK="$(mktemp -d)" || { echo "FATAL: mktemp failed" >&2; exit 1; }
trap 'rm -rf "$WORK" 2>/dev/null' EXIT

# The probe reads the Terraform file next to it, so it runs from a copy of the tree's layout.
TF="$WORK/apps/web-platform/infra/sentry/cron-monitor-alerts.tf"
SUT="$WORK/scripts/followthroughs/probe.sh"
mkdir -p "$WORK/bin" "${TF%/*}" "${SUT%/*}"
cp "$PROBE" "$SUT"

# Answers only the one exact read the probe makes; any other argv fails.
cat > "$WORK/bin/gh" <<'STUB'
#!/usr/bin/env bash
if [[ $# -ne 4 || "$1" != api || "$3" != --jq ||
  "$2" != "repos/jikig-ai/soleur/actions/workflows/scheduled-egress-injector-watch.yml/runs?event=schedule&branch=main&status=completed&per_page=1" ]]; then
  echo "stub: unexpected argv: $*" >&2; exit 99
fi
[[ "$FIX_RUN" != error ]] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
echo "warning: a notice from gh, see https://example.test/notice" >&2
printf '%s' "$FIX_RUN" | jq -r "$4"
STUB
chmod +x "$WORK/bin/gh"

# tf <map line> <list line>
tf() {
  printf '%s\n' 'locals {' '  cron_monitor_alert_unrouted = {' '    other = "x"' "$1" '  }' '}' '' \
    'resource "sentry_alert" "cron_monitor_failure" {' '  monitor_ids = [' '    sentry_cron_monitor.other.id,' "$2" '  ]' '}' > "$TF"
}
# run_json <conclusion>: the API's reply with one finished run
run_json() { printf '{"total_count":9,"workflow_runs":[{"id":1,"status":"completed","conclusion":"%s","html_url":"https://example.test/1","url":"https://api.example.test/1"}]}' "$1"; }
# row <name> <want rc> <want in the output, a glob> <run reply> [bash option]
row() {
  local out rc=0
  out=$(PATH="$WORK/bin:$PATH" GH_TOKEN="${TOKEN-synthesized-token}" FIX_RUN="$4" bash ${5:+"$5"} "$SUT" 2>&1) || rc=$?
  # shellcheck disable=SC2053  # the pattern is a glob on purpose
  if [[ "$rc" -eq "$2" && "$out" == $3 && "$out" != *synthesized-token* ]]; then pass "$1"; else fail "$1: rc=$rc out=$out"; fi
}

MAP='    scheduled_egress_injector_watch = "route after first apply"'
LIST='    sentry_cron_monitor.scheduled_egress_injector_watch.id,'
OK=$(run_json success)
BAD=$(run_json failure)

tf '' "$LIST";                 row "routed" 0 "PASS:*" "$BAD"
tf "$MAP" '';                  row "successful run and no route" 5 "ACTION REQUIRED:*(https://example.test/1)*" "$OK"
tf "$MAP" '';                  row "red run and no route" 2 "NOT YET:*ended failure (https://example.test/1)*" "$BAD"
tf "$MAP" "$LIST";             row "in both places" 3 "CANNOT ESTABLISH:*" "$OK"
tf '' '';                      row "in neither place" 3 "CANNOT ESTABLISH:*" "$OK"
tf "$MAP" "    # $LIST";       row "a commented route is no route" 5 "ACTION REQUIRED:*" "$OK"
tf "$MAP" '';                  row "no run yet" 3 "CANNOT ESTABLISH: no finished*" '{"total_count":0,"workflow_runs":[]}'
tf "$MAP" '';                  row "the run read fails, with gh's reason" 3 "CANNOT ESTABLISH:*HTTP 404*" error
tf "$MAP" '';                  TOKEN='' row "no token" 3 "CANNOT ESTABLISH: GH_TOKEN*" "$OK"
tf "$MAP" '';                  row "refuses xtrace, and prints no token" 78 "*refusing to trace*" "$OK" -x
rm "$TF";                      row "no Terraform file" 3 "*CANNOT ESTABLISH:*" "$OK"

# The real file must name the monitor once, whatever the route's state is.
cp "$HERE/../../apps/web-platform/infra/sentry/cron-monitor-alerts.tf" "$TF"
rc=0
PATH="$WORK/bin:$PATH" GH_TOKEN=x FIX_RUN="$OK" bash "$SUT" >/dev/null 2>&1 || rc=$?
if [[ "$rc" -eq 0 || "$rc" -eq 5 ]]; then pass "the tracked file parses"; else fail "the tracked file does not parse: rc=$rc"; fi

echo "injector-watch-routing-14436: $checks checks, $fails failed"
[[ "$checks" -eq 12 ]] || { echo "FATAL: expected 12 checks" >&2; exit 1; }
[[ "$fails" -eq 0 ]]
