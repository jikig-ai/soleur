#!/usr/bin/env bash
# Harness for injector-watch-routing-14436.sh. A false PASS closes the tracker with nobody paged, so that is the costly error.
# Fixtures are synthesized; the last row reads the real file, so a reshaped one is noticed here.
export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$HERE/injector-watch-routing-14436.sh"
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

[[ -x "$SUT" ]] || { echo "FATAL: probe not executable at $SUT" >&2; exit 1; }
WORK="$(mktemp -d)" || { echo "FATAL: mktemp failed" >&2; exit 1; }
trap 'rm -rf "$WORK" 2>/dev/null' EXIT

# The stub answers only the two exact reads the probe makes; any other argv is an error the probe must not read as an answer.
mkdir "$WORK/bin"
cat > "$WORK/bin/gh" <<'STUB'
#!/usr/bin/env bash
case "$1 $2" in
  "api repos/jikig-ai/soleur/contents/apps/web-platform/infra/sentry/cron-monitor-alerts.tf?ref=main")
    [[ -f "$FIX_TF" ]] || exit 1
    base64 < "$FIX_TF" ;;
  "api repos/jikig-ai/soleur/actions/workflows/scheduled-egress-injector-watch.yml/runs?event=schedule&branch=main&status=completed&per_page=1")
    [[ "$FIX_RUN" != error ]] || exit 1
    printf '%s\n' "$FIX_RUN" ;;
  *) echo "stub: unexpected argv: $*" >&2; exit 99 ;;
esac
STUB
chmod +x "$WORK/bin/gh"

# tf <map line> <list line>
tf() {
  printf '%s\n' 'locals {' '  cron_monitor_alert_unrouted = {' '    other = "x"' "$1" '  }' '}' '' \
    'resource "sentry_alert" "cron_monitor_failure" {' '  monitor_ids = [' '    sentry_cron_monitor.other.id,' "$2" '  ]' '}' > "$WORK/tf"
}
# row <name> <want rc> <want first words> <run>
row() {
  local out rc=0
  out=$(PATH="$WORK/bin:$PATH" GH_TOKEN="${TOKEN-x}" FIX_TF="${TF_FILE:-$WORK/tf}" FIX_RUN="$4" bash "$SUT" 2>&1) || rc=$?
  if [[ "$rc" -eq "$2" && "$out" == "$3"* ]]; then pass "$1"; else fail "$1: rc=$rc out=$out"; fi
}

MAP='    scheduled_egress_injector_watch = "route after first apply"'
LIST='    sentry_cron_monitor.scheduled_egress_injector_watch.id,'
OK='success https://example.test/1'
BAD='failure https://example.test/1'

tf '' "$LIST";                 row "routed" 0 "PASS:" "$BAD"
tf "$MAP" '';                  row "ok check-in and no route" 1 "FAIL:" "$OK"
tf "$MAP" '';                  row "red check-in and no route" 2 "NOT YET:" "$BAD"
tf "$MAP" '';                  row "cancelled check-in and no route" 2 "NOT YET:" "cancelled https://example.test/1"
tf "$MAP" "$LIST";             row "in both places" 3 "CANNOT ESTABLISH:" "$OK"
tf '' '';                      row "in neither place" 3 "CANNOT ESTABLISH:" "$OK"
tf "$MAP" "    # $LIST";       row "a commented route is no route" 1 "FAIL:" "$OK"
tf "    #$MAP" "$LIST";        row "a commented map line is not in the map" 0 "PASS:" "$OK"
tf "$MAP" '';                  row "no run yet" 3 "CANNOT ESTABLISH:" "null null"
tf "$MAP" '';                  row "empty run reply" 3 "CANNOT ESTABLISH:" ""
tf "$MAP" '';                  row "run read fails" 3 "CANNOT ESTABLISH:" error
printf 'locals {}\n' > "$WORK/tf"; row "reshaped file" 3 "CANNOT ESTABLISH:" "$OK"
TF_FILE="$WORK/absent"         row "file read fails" 3 "CANNOT ESTABLISH:" "$OK"
TOKEN=''                       row "no token" 3 "CANNOT ESTABLISH:" "$OK"

# The real file must be readable by both block readers, whatever the route's state is.
rc=0
PATH="$WORK/bin:$PATH" GH_TOKEN=x FIX_TF="$HERE/../../apps/web-platform/infra/sentry/cron-monitor-alerts.tf" FIX_RUN="$OK" bash "$SUT" >/dev/null 2>&1 || rc=$?
if [[ "$rc" -eq 0 || "$rc" -eq 1 ]]; then pass "the tracked file parses"; else fail "the tracked file does not parse: rc=$rc"; fi

echo "injector-watch-routing-14436: $checks checks, $fails failed"
[[ "$checks" -eq 15 ]] || { echo "FATAL: expected 15 checks" >&2; exit 1; }
[[ "$fails" -eq 0 ]]
