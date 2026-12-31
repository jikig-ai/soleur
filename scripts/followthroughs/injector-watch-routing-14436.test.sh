#!/usr/bin/env bash
# Harness for injector-watch-routing-14436.sh. A false PASS closes the tracker with nobody paged, so that is the costly error.
# Fixtures are synthesized; the last row reads the real file, so a reshaped one is noticed here. `curl` is a stub that records
# every call, refuses any other URL and a token among its arguments, and answers with a synthesized reply.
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
mkdir -p "$WORK/bin" "$WORK/scripts/lib" "${TF%/*}" "${SUT%/*}"
cp "$PROBE" "$SUT"
cp "$HERE/../lib/bearer-curl.sh" "$WORK/scripts/lib/"
CALLS="$WORK/curl-calls"

# FIX_REPLY is "<HTTP code> <body>", or "refused" for a request that never gets an answer.
cat > "$WORK/bin/curl" <<'STUB'
#!/usr/bin/env bash
echo call >> "$CALLS"
[[ "$*" != *synthesized-token* ]] || { echo "stub: the token is an argument" >&2; exit 98; }
urls=$(printf '%s\n' "$@" | grep '://')
[[ "$urls" == "https://de.sentry.io/api/0/organizations/jikigai-eu/monitors/scheduled-egress-injector-findings/checkins/?per_page=1" ]] ||
  { echo "stub: unexpected URL" >&2; exit 99; }
[[ "$(cat)" == *'Authorization: Bearer synthesized-token"'* ]] || { echo "stub: no token on the config channel" >&2; exit 97; }
[[ "$FIX_REPLY" != refused ]] || { echo "curl: (7) Failed to connect" >&2; exit 7; }
printf '%s\n%s' "${FIX_REPLY#* }" "${FIX_REPLY%% *}"
STUB
# The old probe asked GitHub. Nothing here may.
printf '#!/usr/bin/env bash\necho "stub: gh must not be called" >&2\nexit 96\n' > "$WORK/bin/gh"
chmod +x "$WORK/bin/curl" "$WORK/bin/gh"

W=scheduled_egress_injector_watch
F=scheduled_egress_injector_findings
map() { printf '    %s = "route after first apply (#1)"' "$1"; }
list() { printf '    sentry_cron_monitor.%s.id,' "$1"; }
# tf <map lines> <list lines>
tf() {
  printf '%s\n' 'locals {' '  cron_monitor_alert_unrouted = {' '    other = "x"' "$1" '  }' '}' '' \
    'resource "sentry_alert" "cron_monitor_failure" {' '  monitor_ids = [' '    sentry_cron_monitor.other.id,' "$2" '  ]' '}' > "$TF"
}
# checkin <status>: a good reply with one check-in. The other fields must never be printed.
checkin() { printf '200 [{"id":"secret-id","environment":"secret-env","status":"%s"}]' "$1"; }
# row <name> <want rc> <want calls> <want in the output, a glob> <reply> [bash option]
row() {
  local out rc=0 calls
  : > "$CALLS"
  out=$(PATH="$WORK/bin:$PATH" CALLS="$CALLS" SENTRY_ACTIONS_RO_TOKEN="${TOKEN-synthesized-token}" FIX_REPLY="$5" bash ${6:+"$6"} "$SUT" 2>&1) || rc=$?
  calls=$(grep -c . "$CALLS")
  # shellcheck disable=SC2053  # the pattern is a glob on purpose
  if [[ "$rc" -eq "$2" && "$calls" -eq "$3" && "$out" == $4 && "$out" != *synthesized-token* && "$out" != *secret-* && "$out" != *secretword* && "$out" != *in_progress* ]]; then
    pass "$1"
  else
    fail "$1: rc=$rc calls=$calls out=$out"
  fi
}
BOTH="$(list "$W")"$'\n'"$(list "$F")"

# The missing token's fix. The next step belongs only to an unrouted findings monitor, so the end of the text is compared too.
TOKEN_FIX='CANNOT ESTABLISH:*directive*#14995*secrets=SENTRY_ACTIONS_RO_TOKEN.'

# Both routed: a good newest check-in is the one way to close the tracker.
tf '' "$BOTH"
row "both routed, check-in ok" 0 1 "PASS:*" "$(checkin ok)"
for st in error missed timeout; do
  row "both routed, check-in $st" 5 1 "ACTION REQUIRED:*reads $st*before this red*came later*newest scheduled run*" "$(checkin "$st")"
done
row "both routed, no check-in" 3 1 "CANNOT ESTABLISH:*no check-in*" "200 []"
row "both routed, check-in in_progress" 3 1 "CANNOT ESTABLISH:*" "$(checkin in_progress)"
row "both routed, HTTP 404" 3 1 "CANNOT ESTABLISH:*404*" '404 {"detail":"secret-text"}'
TOKEN='' row "both routed, no token" 3 0 "$TOKEN_FIX" "$(checkin ok)"

# The watch monitor's route was moved back.
tf "$(map "$W")" "$(list "$F")";   TOKEN='' row "only the findings monitor routed, no token" 5 0 "ACTION REQUIRED:*moved the route*back*" "$(checkin ok)"
tf "$(map "$W")"$'\n'"$(map "$F")" ''; row "neither routed" 5 0 "ACTION REQUIRED:*moved the route*back*" "$(checkin ok)"
tf "$(map "$W")" "    # $(list "$W")"$'\n'"$(list "$F")"; row "a commented route of the watch is no route" 5 0 "ACTION REQUIRED:*moved the route*back*" "$(checkin ok)"

tf "    \"$W\": \"route after first apply (#1)\"," "$BOTH"; row "a quoted map key with a colon is a map entry" 3 0 "CANNOT ESTABLISH:*$W*" "$(checkin ok)"

# A label in both places or in neither.
tf "$(map "$W")" "$BOTH";          row "the watch in both places" 3 0 "CANNOT ESTABLISH:*$W*" "$(checkin ok)"
tf "$(map "$F")" "$BOTH";          row "the findings monitor in both places" 3 0 "CANNOT ESTABLISH:*$F*" "$(checkin ok)"
tf '' "$(list "$F")";              row "the watch in neither place" 3 0 "CANNOT ESTABLISH:*$W*" "$(checkin ok)"
tf '' "$(list "$W")";              row "the findings monitor in neither place" 3 0 "CANNOT ESTABLISH:*$F*" "$(checkin ok)"

# Only the watch routed: the newest check-in decides.
tf "$(map "$F")" "$(list "$W")"
DUE='ACTION REQUIRED:*incident*muted*findings=clear*alert pull request*'
row "check-in ok" 5 1 "$DUE" "$(checkin ok)"
row "check-in error" 2 1 "NOT YET:*error*" "$(checkin error)"
row "check-in missed" 2 1 "NOT YET:*missed*" "$(checkin missed)"
row "check-in timeout" 2 1 "NOT YET:*timeout*" "$(checkin timeout)"
row "check-in in_progress" 3 1 "CANNOT ESTABLISH:*" "$(checkin in_progress)"
row "an unknown lower-case word is not printed" 3 1 "CANNOT ESTABLISH:*" "$(checkin secretword)"
row "no check-in yet" 2 1 "NOT YET:*no check-in*" "200 []"
row "a status that is not a word" 3 1 "CANNOT ESTABLISH:*" "$(checkin 'secret-OK')"
row "a check-in without a status" 3 1 "CANNOT ESTABLISH:*" '200 [{"id":"secret-id"}]'
row "a reply that is not a list" 3 1 "CANNOT ESTABLISH:*" '200 {"detail":"secret-text","status":"ok"}'
row "a reply that is not JSON" 3 1 "CANNOT ESTABLISH:*" '200 secret-page'
row "HTTP 403 with a list" 3 1 "CANNOT ESTABLISH:*403*" "403 $(checkin ok | cut -c5-)"
row "HTTP 404" 3 1 "CANNOT ESTABLISH:*404*" '404 {"detail":"secret-text"}'
row "no answer" 3 1 "curl: (7)*CANNOT ESTABLISH: the request to Sentry failed (curl exit 7)" refused
NO_TOKEN="$TOKEN_FIX"' Next step: route scheduled_egress_injector_findings once the newest scheduled check-in*reads ok*'
TOKEN='' row "no token" 3 0 "$NO_TOKEN" "$(checkin ok)"
TOKEN='synthesized-token" x' row "a malformed token" 3 0 "$NO_TOKEN" "$(checkin ok)"
row "refuses xtrace, and prints no token" 78 0 "*refusing to trace*" "$(checkin ok)" -x

tf "$(map "$F")" "$(list "$W")"$'\n'"    # $(list "$F")"
row "a commented route of the findings monitor is no route" 5 1 "$DUE" "$(checkin ok)"
rm "$TF"
row "no Terraform file" 3 0 "CANNOT ESTABLISH: the Terraform file * is not readable" "$(checkin ok)"

# The real file must name both monitors once and route the watch monitor. The findings monitor may be in either place.
cp "$HERE/../../apps/web-platform/infra/sentry/cron-monitor-alerts.tf" "$TF"
rc=0
PATH="$WORK/bin:$PATH" CALLS="$CALLS" SENTRY_ACTIONS_RO_TOKEN=synthesized-token FIX_REPLY="$(checkin ok)" bash "$SUT" >"$WORK/tracked" 2>&1 || rc=$?
if [[ "$rc" -eq 0 || "$rc" -eq 5 ]] && ! grep -q 'moved the route' "$WORK/tracked"; then
  pass "the tracked file parses, and the watch monitor is routed"
else
  fail "the tracked file: rc=$rc out=$(cat "$WORK/tracked")"
fi

echo "injector-watch-routing-14436: $checks checks, $fails failed"
[[ "$checks" -eq 36 ]] || { echo "FATAL: expected 36 checks" >&2; exit 1; }
[[ "$fails" -eq 0 ]]
