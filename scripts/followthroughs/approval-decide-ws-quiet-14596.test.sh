#!/usr/bin/env bash
# Harness for approval-decide-ws-quiet-14596.sh. Its exit 0 lets the WebSocket decide path go away, so a false QUIET is the
# costly error: every row but the clean ones must end in 2 or 3, and every check of the probe must have a row that needs it.
#
# Fixtures are synthesized (cq-test-fixtures-synthesized-only) in the stored shape: `raw` is a JSON string whose `message`
# is the pino object. They are dated against the real clock, so the probe needs no clock seam. The stub checks its argv.

export TMPDIR="${TMPDIR:-/var/tmp}"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$HERE/approval-decide-ws-quiet-14596.sh"
fails=0
checks=0
cases=0
pass() { printf '  PASS: %s\n' "$1"; checks=$((checks + 1)); }
fail() { printf '  FAIL: %s\n' "$1" >&2; fails=$((fails + 1)); checks=$((checks + 1)); }
# Instrument self-test: both helpers must move their counters, or no verdict below is measured.
pass "self-test" >/dev/null; fail "self-test" 2>/dev/null
if [[ "$checks" -ne 2 || "$fails" -ne 1 ]]; then
  echo "[FATAL] instrument self-test: pass()/fail() did not record one pass and one fail" >&2; exit 2
fi
fails=0; checks=0

[[ -x "$SUT" ]] || { echo "FATAL: probe not executable at $SUT" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "FATAL: jq required" >&2; exit 1; }

WORK="$(mktemp -d)" || { echo "FATAL: mktemp failed" >&2; exit 1; }
trap 'rm -rf "$WORK" 2>/dev/null' EXIT

NOW="$(date -u +%s)"
EARLIEST="$(date -u -d "@$((NOW - 3600))" '+%Y-%m-%dT%H:%M:%SZ')"
FUTURE="$(date -u -d "@$((NOW + 86400))" '+%Y-%m-%dT%H:%M:%SZ')"
# The probe reads its own clock a moment later, so the stub accepts the day of either side of that moment (midnight UTC).
SINCE_DAY="$(date -u -d "@$((NOW - 7 * 86400))" '+%Y-%m-%d')"
SINCE_DAY_2="$(date -u -d "@$((NOW - 7 * 86400 + 1800))" '+%Y-%m-%d')"

cat > "$WORK/stub-query" <<'STUB'
#!/usr/bin/env bash
if [[ "$1" == SELECT* ]]; then
  [[ "${STUB_HOSTS_RC:-0}" == "0" ]] || exit "$STUB_HOSTS_RC"
  for want in "remote(\$BS_TABLE)" "s3Cluster(primary, \$BS_TABLE_S3)" "uniqExact(intDiv(toUnixTimestamp(dt) - " ", 3600)) AS hours"; do
    [[ "$1" == *"$want"* ]] || { echo "stub: host query lacks $want" >&2; exit 64; }
  done
  # The conditions stand in both halves of the query: the hot table and the archive.
  for want in "AND dt < '" "AND raw LIKE '%relay_probe proxy_state=%'" "'host_name') LIKE 'soleur-web-%'" "'CONTAINER_NAME') = 'soleur-web-platform'" "startsWith(JSONExtractString(raw, 'message', 'msg'), 'relay_probe proxy_state=')"; do
    rest="${1#*"$want"}"
    [[ "$rest" != "$1" && "$rest" == *"$want"* ]] || { echo "stub: host query lacks $want twice" >&2; exit 64; }
  done
  [[ "$1" == *"dt >= '${STUB_SINCE_DAY} "* || "$1" == *"dt >= '${STUB_SINCE_DAY_2} "* ]] || exit 64
  cat "$STUB_HOSTS"
  exit 0
fi
[[ "${STUB_RC:-0}" == "0" ]] || exit "$STUB_RC"
argv="$*"
[[ "$argv" == *"--since ${STUB_SINCE_DAY} "* || "$argv" == *"--since ${STUB_SINCE_DAY_2} "* ]] || { echo "stub: another window" >&2; exit 64; }
for want in "--grep SOLEUR_APPROVAL_DECIDE " "--grep SOLEUR_APPROVAL_SWEEP " "--limit 20000"; do
  [[ "$argv" == *"$want"* ]] || { echo "stub: marker query lacks $want" >&2; exit 64; }
done
[[ "$argv" != *"--no-archive"* ]] || exit 64
cat "$STUB_ROWS"
STUB

# row <seconds ago> <message, JSON> [container] -> one stored row
row() {
  jq -cn --arg dt "$(date -u -d "@$((NOW - $1))" '+%Y-%m-%d %H:%M:%S').000000" --argjson m "$2" --arg c "${3-soleur-web-platform}" \
    '{dt: $dt, raw: ({message: $m, source_kind: "app_container", host_name: "soleur-web-platform"}
      + (if $c == "" then {source_kind: "journald"} else {CONTAINER_NAME: $c} end) | tostring)}'
}
sweep() { row "$1" '{"level":40,"sec":true,"marker":"SOLEUR_APPROVAL_SWEEP","ok":true}'; }
received() { row "$1" '{"level":40,"sec":true,"marker":"SOLEUR_APPROVAL_DECIDE_RECEIVED","approval_id":"00000000-0000-4000-8000-00000000feed","path":"ws"}'; }
# decided <seconds ago> [jq edit of the clean chat decision]
decided() {
  row "$1" "$(jq -cn '{level: 40, sec: true, marker: "SOLEUR_APPROVAL_DECIDED", approval_id: "00000000-0000-4000-8000-00000000feed",
    decision: "approve", outcome: "decided", status: "approved", path: "http", ui_surface: "chat", audience: "web", sign_in: "otp"}' | jq -c "${2:-.}")"
}
# One line every 50 minutes, newest first, made once: a line per call would cost a process per line in every case.
sweep 0 | jq -c --argjson now "$NOW" '. as $row | range(1; 202) as $i | $row | .dt = (($now - $i * 3000) | strftime("%Y-%m-%d %H:%M:%S") + ".000000")' > "$WORK/sweeps"
sweeps() { cat "$WORK/sweeps"; }
# hole <seconds ago>: the sweep line of 303000 s ago stands at <seconds ago> instead; its newer neighbour is at 300000
hole() { sed '101d' "$WORK/sweeps"; sweep "$1"; }

# run <want rc> <want first words> <description> [env assignments...]: reads $WORK/rows and $WORK/hosts
PROBE="$SUT"
run() {
  local want_rc="$1" want="$2" desc="$3" rc=0; shift 3
  cases=$((cases + 1))
  OUT="$(env BETTERSTACK_QUERY_HOST=h BETTERSTACK_QUERY_USERNAME=u BETTERSTACK_QUERY_PASSWORD=synthetic-pw SOLEUR_FT_EARLIEST="$EARLIEST" \
    APPROVAL_QUIET_14596_BQ="$WORK/stub-query" STUB_ROWS="$WORK/rows" STUB_HOSTS="$WORK/hosts" STUB_SINCE_DAY="$SINCE_DAY" STUB_SINCE_DAY_2="$SINCE_DAY_2" "$@" bash "$PROBE" 2>&1)" || rc=$?
  if [[ "$rc" -ne "$want_rc" || "$OUT" != "$want"* ]]; then
    fail "$desc -- rc=$rc want=$want_rc '$want' :: ${OUT:0:200}"
  elif [[ "$(printf '%s\n' "$OUT" | wc -l)" -ne 1 || "$OUT" == *feed* || "$OUT" == *synthetic-pw* ]]; then
    fail "$desc -- the output is not one line without ids :: ${OUT:0:200}"
  else
    pass "$desc (exit=$rc)"
  fi
}
# hosts <hours of the first web host> <hours of the second> [another line]
hosts() { { printf '{"host":"soleur-web-platform","hours":%s}\n{"host":"soleur-web-2","hours":%s}\n' "$1" "$2"; [[ -z "${3:-}" ]] || printf '%s\n' "$3"; } > "$WORK/hosts"; }
hosts_ok() { hosts '"168"' 167; }
clean() { hosts_ok; { sweeps; decided 90000; } > "$WORK/rows"; }
with() { clean; "$@" >> "$WORK/rows"; }

at_limit() { local s; s="$(sweep 3600)"; clean; ROW="$s" awk 'BEGIN { for (i = 0; i < 20000; i++) print ENVIRON["ROW"] }' >> "$WORK/rows"; }

echo "== approval-decide-ws-quiet-14596.sh =="

clean; run 0 "QUIET: for 7 days" "a clean window"
# Guard Contract row 1
with received 80000; run 2 "NOT YET: decisions still arrive over the WebSocket" "1: one WebSocket arrival among HTTP decisions"
with decided 80000 '{level,sec,marker,outcome,path:"ws"}'; run 2 "NOT YET: decisions still arrive over the WebSocket" "1b: a decision recorded over the WebSocket, its arrival line lost"
# row 2
with decided 80000 'del(.path, .ui_surface, .audience, .sign_in)'; run 2 "NOT YET: a decision was logged by an older release" "2: a decision line without path"
for f in ui_surface audience sign_in; do
  with decided 80000 "del(.$f)"; run 2 "NOT YET: a decision was logged by an older release" "2b: an HTTP decision line without $f"
done
with decided 80000 '.path = "carrier-pigeon"'; run 2 "NOT YET: a decision was logged by an older release" "2c: an unknown path is never counted as HTTP"
# row 3
clean; : > "$WORK/rows"; run 3 "CANNOT ESTABLISH: the regular sweep line is missing" "3: no line at all"
clean; decided 90000 > "$WORK/rows"; run 3 "CANNOT ESTABLISH: the regular sweep line is missing" "3b: a decision but no sweep line"
# row 4
clean; run 3 "CANNOT ESTABLISH: the marker query failed" "4: the query fails" STUB_RC=22
clean; run 3 "CANNOT ESTABLISH: the marker query failed" "4b: the query asks for another window (the stub refuses)" STUB_SINCE_DAY=1999-01-01 STUB_SINCE_DAY_2=1999-01-01
clean; { sweep 3600; sweep 40000; decided 50000; } > "$WORK/rows"; run 3 "CANNOT ESTABLISH: the regular sweep line is missing" "4c: only the last hours are answered"
clean; { sweeps | tail -n +60; decided 300000; } > "$WORK/rows"; run 3 "CANNOT ESTABLISH: the regular sweep line is missing" "4d: the log went silent two days ago"
clean; { sweeps | sed '60,90d'; decided 90000; } > "$WORK/rows"; run 3 "CANNOT ESTABLISH: the regular sweep line is missing" "4e: a hole of a day"
clean; { hole 303600; decided 90000; } > "$WORK/rows"; run 0 "QUIET: for 7 days" "4e2: a gap of exactly one hour"
clean; { hole 303601; decided 90000; } > "$WORK/rows"; run 3 "CANNOT ESTABLISH: the regular sweep line is missing" "4e3: a gap of one hour and one second"
clean; run 3 "CANNOT ESTABLISH: the host query failed" "4f: the host query fails" STUB_HOSTS_RC=22
clean; printf '%s\n' '{"host":"soleur-web-platform","hours":168}' > "$WORK/hosts"; run 3 "CANNOT ESTABLISH: the app log of web host soleur-web-2" "4g: one web host shipped nothing"
clean; hosts 166 168; run 3 "CANNOT ESTABLISH: the app log of web host soleur-web-platform" "4h: one web host lacks two hours"
clean; hosts 168 168 '{"host":"soleur-web-3","hours":20}'; run 3 "CANNOT ESTABLISH: the host answer names a web host" "4i: a web host that is not on the list"
clean; echo '<html>maintenance</html>' > "$WORK/hosts"; run 3 "CANNOT ESTABLISH: the host answer names a web host" "4j: the host answer is a page"
at_limit; run 3 "CANNOT ESTABLISH: the marker query reached its" "4k: the answer is cut at the row limit"
# rows that cannot be read are never skipped
with echo '<html>maintenance</html>'; run 3 "CANNOT ESTABLISH: a row could not be read" "a line that is no stored row"
with echo '{"dt":"2026-01-01 00:00:00","raw":"SOLEUR_APPROVAL_DECIDE_RECEIVED not json"}'; run 3 "CANNOT ESTABLISH: a row could not be read" "a row whose raw is not JSON"
with row 80000 '"ctx {\n{\"marker\":\"SOLEUR_APPROVAL_DECIDE_RECEIVED\",\"path\":\"ws\"}"'; run 3 "CANNOT ESTABLISH: a row could not be read" "an arrival glued into another app log line"
with row 80000 '{"marker":"SOLEUR_APPROVAL_DECIDE_RECEIVED","path":"ws"}' soleur-web-platform-canary; run 3 "CANNOT ESTABLISH: a row could not be read" "an arrival from another container"
with row 80000 '{"marker":"SOLEUR_APPROVAL_DECIDED","path":"ws"}' ""; run 3 "CANNOT ESTABLISH: a row could not be read" "a decision without a container name"
# row 5
clean; { sweeps; decided 90000 '.ui_surface = "unspecified"'; } > "$WORK/rows"; run 2 "NOT YET: nobody recorded a decision from the chat" "5: HTTP decisions from the landing page only"
clean; { sweeps; decided 90000 '.outcome = "expired"'; } > "$WORK/rows"; run 2 "NOT YET: nobody recorded a decision from the chat" "5b: only the outcome expired"
clean; sweeps > "$WORK/rows"; run 2 "NOT YET: nobody recorded a decision from the chat" "5c: a covered window with no decision"
# row 6
with decided 80000 '.audience = "runtime"'; run 2 "NOT YET: an HTTP decision came without a browser session" "6: a clean decision, then one with audience runtime"
with decided 80000 '.audience = "other"'; run 2 "NOT YET: an HTTP decision came without a browser session" "6b: an audience outside the set"
for c in other missing; do
  with decided 80000 ".sign_in = \"$c\""; run 2 "NOT YET: an HTTP decision has a sign-in class" "6c: sign-in class $c"
done
# row 8: must pass
clean; { decided 90000 '.outcome = "revoked" | .new_field = {a: 1} | .sign_in = "oauth"'; sweeps | tac; decided 200000 '.ui_surface = "unspecified" | .sign_in = "password"'
  row 80000 '{"message":"synthetic text quoting SOLEUR_APPROVAL_DECIDE_RECEIVED path=ws"}' ""; } > "$WORK/rows"
run 0 "QUIET: for 7 days" "8: unknown fields, mixed order and another service quoting the marker"
[[ "$OUT" == *"websocket=no older_release=no http=yes http_not_web=no sign_in_unknown=no sign_in_password=yes chat_recorded=yes"* ]] && pass "8b: yes or no, never a number" || fail "8b: yes or no, never a number :: $OUT"
clean; { sweeps; decided 90000; } | jq -c '.raw |= (fromjson | .message |= tostring | tostring)' > "$WORK/rows"; run 0 "QUIET: for 7 days" "8c: the message stored as text"

with received 80000; jq -c 'if (.raw | contains("DECIDE_RECEIVED")) then .raw |= (fromjson | .message = "cut" | .rest = "SOLEUR_APPROVAL_DECIDE_RECEIVED" | tostring) else . end' "$WORK/rows" > "$WORK/moved" && mv "$WORK/moved" "$WORK/rows"
run 3 "CANNOT ESTABLISH: a row could not be read" "4x: an app row that names the marker outside its message"

# The probe's host list is the web_hosts map, under the names of local.web_host_name (server.tf).
cases=$((cases + 1))
TF="$(dirname "$SUT")/../../apps/web-platform/infra"
# server.tf: one host key has a name of its own, every other key K is soleur-K.
MAP="$(sed -nE 's/^  web_host_name = \{ for k, _ in var\.web_hosts : k => k == "([a-z0-9-]+)" \? "([a-z0-9-]+)" : "soleur-\$\{k\}" \}$/\1 \2/p' "$TF/server.tf")"
WANT="$(awk -v key="${MAP% *}" -v name="${MAP#* }" '/^variable "web_hosts"/ { v = 1 } v && /^  default = \{/ { d = 1; next } d && /^  \}/ { exit } d && match($0, /^    "[^"]+"/) { k = substr($0, 6, RLENGTH - 6); print (k == key ? name : "soleur-" k) }' "$TF/variables.tf" | sort | tr '\n' ' ')"
HAVE="$(sed -n 's/^readonly WEB_HOSTS="\(.*\)"$/\1/p' "$SUT" | tr ' ' '\n' | sort | tr '\n' ' ')"
if [[ -n "$MAP" && -n "$WANT" && "$WANT" == "$HAVE" ]]; then pass "the probe knows exactly the hosts of web_hosts"; else fail "hosts: probe '$HAVE', web_hosts '$WANT'"; fi

# the evidence gate and the environment
clean; run 2 "NOT YET: the 7 days after the release are not over" "earliest in the future" SOLEUR_FT_EARLIEST="$FUTURE"
clean; run 3 "CANNOT ESTABLISH: SOLEUR_FT_EARLIEST" "no earliest" SOLEUR_FT_EARLIEST=
clean; run 3 "CANNOT ESTABLISH: SOLEUR_FT_EARLIEST" "earliest is not an instant" SOLEUR_FT_EARLIEST=yesterday
clean; run 3 "CANNOT ESTABLISH: the clock or SOLEUR_FT_EARLIEST" "earliest is no real date" SOLEUR_FT_EARLIEST=2026-13-45T00:00:00Z
clean; run 3 "CANNOT ESTABLISH: BETTERSTACK_QUERY_PASSWORD" "no credentials" BETTERSTACK_QUERY_PASSWORD=
clean; run 3 "CANNOT ESTABLISH: the Better Stack query script" "no query script" APPROVAL_QUIET_14596_BQ="$WORK/none"
cases=$((cases + 1)); rc=0
OUT="$(env BETTERSTACK_QUERY_HOST=h BETTERSTACK_QUERY_USERNAME=u BETTERSTACK_QUERY_PASSWORD=synthetic-pw bash -x "$SUT" 2>&1)" || rc=$?
if [[ "$rc" -eq 78 && "$OUT" != *synthetic-pw* ]]; then pass "refuses to run under xtrace (exit=78)"; else fail "xtrace -- rc=$rc"; fi

# row 7: each check deleted from a copy must let a bad window through, which proves that its row above needs it
PROBE="$WORK/mutant.sh"
mutant() { # <text at the start of the deleted line> <description>
  if [[ "$(grep -cF -- "$1" "$SUT")" -ne 1 ]]; then fail "7: '$1' is not one line of the probe"; return 1; fi
  grep -vF -- "$1" "$SUT" > "$PROBE"
}
mutant '(( WS == 0 ))' && { with received 80000; run 0 "QUIET" "7: without the WebSocket check the bad window passes"; }
mutant '(( OLD == 0 ))' && { with decided 80000 'del(.path)'; run 0 "QUIET" "7b: without the older-release check"; }
mutant '(( NOT_WEB == 0 ))' && { with decided 80000 '.audience = "runtime"'; run 0 "QUIET" "7c: without the audience check"; }
mutant '(( ODD_SIGN_IN == 0 ))' && { with decided 80000 '.sign_in = "other"'; run 0 "QUIET" "7d: without the sign-in check"; }
mutant '(( UNREADABLE == 0 ))' && { with echo '<html>'; run 0 "QUIET" "7e: without the unreadable-row check"; }
mutant '(( GAP <= MAX_GAP_S ))' && { clean; decided 90000 > "$WORK/rows"; run 0 "QUIET" "7f: without the coverage check"; }
mutant '(( CHAT > 0 ))' && { clean; sweeps > "$WORK/rows"; run 0 "QUIET" "7g: without the real-use check"; }
mutant '[[ "$LIVE" == "1" ]]' && { clean; : > "$WORK/hosts"; run 0 "QUIET" "7h: without the host check"; }
mutant '(( ROWS < ROW_LIMIT ))' && { at_limit; run 0 "QUIET" "7i: without the row-limit check"; }

# The floor literal sits directly above the floor (scripts/guard-vacuity-floor.test.sh slices this block): raise it with every new row.
MIN_CASES=55
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf '[FATAL] vacuity guard: only %s cases ran (floor %s)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ "$checks" -lt "$cases" ]]; then
  printf '[FATAL] accounting: %s cases ran but only %s verdicts were recorded\n' "$cases" "$checks" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then echo "FAILED: $fails of $checks check(s)" >&2; exit 1; fi
echo "OK: all $checks checks passed ($cases cases)"
