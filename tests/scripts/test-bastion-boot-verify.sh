#!/usr/bin/env bash
# Suite for scripts/lib/bastion-boot-verify.sh (#12866, Phase 4.2).
#
# PROPERTY. The bastion birth is ready ONLY when the strict reader prints exactly one
# `verdict=ready` and exits 0. Every other outcome (not_ready, skipped, no verdict, two verdicts, a
# ready line beside a non-zero exit, an unreadable reader) powers soleur-bastion off through the
# Hetzner API, prints the recovery step, files one action-required issue titled BASTION_ALERT_TITLE, and returns 1, so
# a wrong host never sits running on the private network. A server that existed BEFORE the apply (the
# pre-apply id set, the 4th argument) is never read or powered off, on either route.
#
# INSTRUMENT. The reader is a stub that prints a scripted body and exit code; curl and gh are PATH
# stubs that log their argv (and the curl config on stdin) and refuse anything they were not taught.
# Mutation rows edit a sandbox copy of the library and require the matching row to flip.
#
# ANTI-VACUITY. `cases` moves at every assertion; floor and passes+fails==cases by printf + exit (ADR-193).
# Run: bash tests/scripts/test-bastion-boot-verify.sh
# shellcheck disable=SC2319  # each row passes a [[ ]] test's own status as its verdict, by design
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${DIR}/../.." && pwd)"
LIB="${ROOT}/scripts/lib/bastion-boot-verify.sh"

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL %s\n' "$1"; [[ -z "${2:-}" ]] || printf '       %s\n' "$(head -c 900 <<<"$2")"; }
pass "instrument self-test (pass)" >/dev/null
fail "instrument self-test (fail)" >/dev/null
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf 'FATAL: INSTRUMENT BROKEN (passes=%d fails=%d)\n' "$passes" "$fails" >&2; exit 2
fi
passes=0
fails=0
harness() { printf 'HARNESS: %s\n' "$1" >&2; exit 2; }
WORK="$(mktemp -d "${TMPDIR}/bbv.XXXXXXXX")" || harness "mktemp failed"
case "$WORK" in /*/bbv.*) : ;; *) harness "mktemp returned '$WORK'" ;; esac
trap 'rm -rf "${WORK:?}"' EXIT
BIN="$WORK/bin"; mkdir -p "$BIN"
# Every mutant of the library is written to $WORK/mut<N>.sh and sources bearer-curl.sh from its own
# directory: without this copy each mutant fails to load (exit 98) and every mutation row would be
# "caught" by a library that never ran. MUT_LOADED below proves the copies load.
cp "$ROOT/scripts/lib/bearer-curl.sh" "$WORK/bearer-curl.sh" || harness "cannot stage bearer-curl.sh beside the mutants"
# Synthesized workspaces for #13915 connector-guard checks (so existing rows are invariant across C-b's lock flip).
_mkws() {
  local d="$WORK/$1" lock_line="$2"
  mkdir -p "$d/apps/web-platform/infra" "$d/scripts" "$d/tests/scripts/lib"
  cp "$ROOT/scripts/tunnel-connector-census.sh" "$d/scripts/tunnel-connector-census.sh" || harness "cannot stage tunnel-connector-census.sh"
  printf '%s\n' "$lock_line" > "$d/apps/web-platform/infra/tunnel-connector-holders.lock"
  cat > "$d/tests/scripts/lib/bastion-host-replace-gate.sh" <<'GATE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$BBV_LOG/gate.log"
exit "${BBV_GATE_RC:-0}"
GATE
  chmod +x "$d/tests/scripts/lib/bastion-host-replace-gate.sh"
}
WS1="$WORK/ws1"; _mkws ws1 "tunnel_connector_holders 1"
WS2="$WORK/ws2"; _mkws ws2 "tunnel_connector_holders 2"
WSBAD="$WORK/wsbad"; _mkws wsbad "tunnel_connector_holders bogus"
WSNOLOCK="$WORK/wsnolock"; _mkws wsnolock "tunnel_connector_holders 1"; rm -f "$WSNOLOCK/apps/web-platform/infra/tunnel-connector-holders.lock"
WSNOGATE="$WORK/wsnogate"; _mkws wsnogate "tunnel_connector_holders 2"; rm -f "$WSNOGATE/tests/scripts/lib/bastion-host-replace-gate.sh"

# Reader stub: prints $BBV_READER_OUT and exits $BBV_READER_RC; records its env.
cat > "$WORK/reader.sh" <<'STUB'
#!/usr/bin/env bash
printf 'STRICT=%s HOST=%s HID=%s SINCE=%s JOB=%s LABEL=%s\n' "${BOOT_TRAIL_STRICT:-}" "${BOOT_TRAIL_HOST_NAME:-}" "${BOOT_TRAIL_HOST_ID:-}" "${BOOT_TRAIL_SINCE:-}" "${JOB_STATUS:-}" "${DISPATCH_LABEL:-}" > "$BBV_LOG/reader.env"
printf '%b' "$BBV_READER_OUT"
exit "$BBV_READER_RC"
STUB
# sleep stub: the power-off poll's 3 s is skipped, and the connector check's 15 s and 30 s (logged); the streaming reader keeps its real 0.1 s.
cat > "$BIN/sleep" <<'STUB'
#!/bin/sh
case "$*" in 3) ;; 15|30) echo "$*" >> "$BBV_LOG/naps" ;; *) exec /usr/bin/sleep "$@" ;; esac
STUB
# curl stub: Hetzner servers lookup and poweroff only.
cat > "$BIN/curl" <<'STUB'
#!/bin/sh
out=""; url=""; method=GET
printf '%s\n' "$*" >> "$BBV_LOG/curl.argv"
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift ;;
    -X) method="$2"; shift ;;
    -w|--max-time|--retry|--retry-max-time|--config|-H|--data|-d) shift ;;
    https://*) url="$1" ;;
  esac
  shift
done
cfg=$(cat)
printf '%s %s\n' "$method" "$url" >> "$BBV_LOG/curl.log"
printf '%s\n' "$cfg" >> "$BBV_LOG/curl.cfg"
# Like real curl: the body goes to -o when given, else to stdout, and -w's '\n%{http_code}' follows it.
emit() { if [ -n "$out" ]; then printf '%s' "$1" > "$out"; printf '%s' "$2"; else printf '%s\n%s' "$1" "$2"; fi; }
case "$method $url" in
  "GET https://api.hetzner.cloud/v1/servers?name=soleur-bastion")
    [ "${BBV_LOOKUP_CODE:-200}" = 200 ] || { emit "${BBV_LOOKUP_ERRBODY:-{\}}" "$BBV_LOOKUP_CODE"; exit 0; }
    if [ -n "${BBV_LOOKUP_BODY:-}" ]; then emit "$BBV_LOOKUP_BODY" 200
    else emit '{"servers":[{"id":4242,"name":"soleur-bastion"}]}' 200; fi ;;
  "POST https://api.hetzner.cloud/v1/servers/"*"/actions/poweroff")
    if [ -n "${BBV_POWEROFF_BODY:-}" ]; then emit "$BBV_POWEROFF_BODY" 201
    else emit '{"action":{"id":1,"status":"running"}}' "${BBV_POWEROFF_CODE:-201}"; fi ;;
  "GET https://api.hetzner.cloud/v1/actions/1")
    emit "{\"action\":{\"id\":1,\"status\":\"${BBV_ACTION_STATUS:-success}\"}}" 200 ;;
  "GET https://de.sentry.io/api/0/organizations/jikigai-eu/events/?query="*)
    # The Nth line of BBV_EVENTS (the last one repeats); BBV_EVENTS_CODE until the read BBV_EVENTS_OK_FROM, then BBV_EVENTS2.
    n=$(grep -c 'de.sentry.io' "$BBV_LOG/curl.log"); m=$(printf '%s\n' "$BBV_EVENTS" | grep -c .); [ "$n" -le "$m" ] || m_=1
    if [ -n "${BBV_EVENTS_OK_FROM:-}" ] && [ "$n" -ge "$BBV_EVENTS_OK_FROM" ]; then emit "$BBV_EVENTS2" 200
    else [ -z "${m_:-}" ] && l=$n || l=$m; emit "$(printf '%s\n' "$BBV_EVENTS" | sed -n "${l}p")" "${BBV_EVENTS_CODE:-200}"; fi ;;
  *) emit '' 000; exit 7 ;;
esac
STUB
cat > "$BIN/gh" <<'STUB'
#!/bin/sh
# `issue create` (the derived title, the one load-bearing label, a body) and the three single-flag edits of the URL
# that create printed. argv is logged BEFORE a refusal, so a row that claims a filed issue also
# requires CR=posted (filed(), body_is(), or its own conjunct). Like real gh: no token is an error, and a warning on stderr does not fail the call.
printf '%s\n' "$*" >> "$BBV_LOG/gh.log"
[ -n "${GH_TOKEN:-}" ] || exit 9
url=https://github.com/o/r/issues/77
case "$1 $2" in
  "issue create")
    shift 2
    [ "$1" != --repo ] || { [ "$2" = "$GITHUB_REPOSITORY" ] || exit 9; shift 2; }
    [ $# -eq 6 ] && [ "$1" = --title ] && [ "$2" = "$BBV_TITLE" ] && [ "$3 $4" = "--label action-required" ] || exit 9
    [ "$5" = --body ] && [ -n "$6" ] || exit 9
    [ "${BBV_GH_RC:-0}" -eq 0 ] || exit "$BBV_GH_RC"
    echo "stub gh: a warning on stderr" >&2
    printf '%s\n' "$url" ;;
  "issue edit")
    [ "$3" = "$url" ] || exit 9
    shift 3
    [ "$1" != --repo ] || { [ "$2" = "$GITHUB_REPOSITORY" ] || exit 9; shift 2; }
    [ $# -eq 1 ] || exit 9
    case "$1" in "--add-label=priority/p1-high"|"--add-label=domain/engineering"|"--milestone=Post-MVP / Later") ;; *) exit 9 ;; esac
    # What the run had recorded when the first edit started (no file: no edit ran, or the control rows below).
    [ -z "${GITHUB_OUTPUT:-}" ] || [ -e "$BBV_LOG/at-edit" ] || cat "$GITHUB_OUTPUT" "$GITHUB_STEP_SUMMARY" > "$BBV_LOG/at-edit"
    [ "${BBV_GH_EDIT_RC:-0}" -eq 0 ] || echo "stub gh: the edit failed" >&2
    exit "${BBV_GH_EDIT_RC:-0}" ;;
  *) exit 9 ;;
esac
STUB
chmod +x "$WORK/reader.sh" "$BIN/curl" "$BIN/gh" "$BIN/sleep"
[[ "$(PATH="$BIN:$PATH" type -P sleep)" == "$BIN/sleep" ]] || harness "the sleep stub is not the sleep the runs resolve"

# The alert title is DERIVED from the library in the repo (never from a mutant, never stored a second time).
mapfile -t TITLES < <(sed -nE 's/^BASTION_ALERT_TITLE="([^"$`\\ ][^"$`\\]*)"$/\1/p' "$LIB")
[[ "${#TITLES[@]}" -eq 1 && "$(grep -c '^BASTION_ALERT_TITLE=' "$LIB")" -eq 1 && "${TITLES[0]}" != *9421* ]] \
  || harness "BASTION_ALERT_TITLE is not exactly one plain assignment naming no epic (found ${#TITLES[@]})"
TITLE="${TITLES[0]}"

LIB_UNDER_TEST="$LIB"
LABEL_ARG=""   # bastion_boot_verify's 3rd argument (the dispatch label); empty = bastion-host-create
PRE_ARG=none   # bastion_boot_verify's 4th argument (the pre-apply id set, required, Q-R8); __unset__ omits it
# run <case> <reader-out> <reader-rc> <apply-outcome> [VAR=value...] -> RC, OUT, PO (poweroff_result),
# SUM (step summary), logs in $WORK/<case>/
run() {
  local name="$1" rout="$2" rrc="$3" apply="$4"; shift 4
  local log="$WORK/$name"; rm -rf "$log"; mkdir -p "$log"; : > "$log/curl.log"; : > "$log/curl.cfg"; : > "$log/gh.log"; : > "$log/gate.log"; : > "$log/out"; : > "$log/sum"
  RC=0
  OUT="$(env -i PATH="$BIN:/usr/bin:/bin" HOME="$WORK" TMPDIR="$TMPDIR" GITHUB_WORKSPACE="$WS1" BBV_LOG="$log" BBV_READER_OUT="$rout" BBV_READER_RC="$rrc" \
    BASTION_BOOT_TRAIL="$WORK/reader.sh" HCLOUD_TOKEN=hcloudtok123 GH_TOKEN=ghtok RUN_URL="https://github.com/o/r/actions/runs/1" \
    GITHUB_OUTPUT="$log/out" GITHUB_STEP_SUMMARY="$log/sum" BBV_TITLE="$TITLE" \
    "$@" bash -c 'source "$1" || exit 98; if [[ "$4" == __unset__ ]]; then bastion_boot_verify 1790000000 "$2" "${3:-bastion-host-create}"; else bastion_boot_verify 1790000000 "$2" "${3:-bastion-host-create}" "$4"; fi' _ "$LIB_UNDER_TEST" "$apply" "$LABEL_ARG" "$PRE_ARG" 2>&1)" || RC=$?
  CURL="$(cat "$log/curl.log")"; GH="$(cat "$log/gh.log")"; GATE="$(cat "$log/gate.log")"; CFG="$(cat "$log/curl.cfg")"; RENV="$(cat "$log/reader.env" 2>/dev/null)"
  PO="$(sed -n 's/^poweroff_result=//p' "$log/out")"; SUM="$(cat "$log/sum")"; CR="$(sed -n 's/^comment_result=//p' "$log/out")"; CO="$(grep '^comment_' "$log/out")"; RUN_LIB="$LIB_UNDER_TEST"; ATEDIT="$(cat "$log/at-edit" 2>/dev/null)"
}
# filed: the alert issue was created (the stub accepted it, so CR=posted) with the derived title. [[ ]] operands are
# quoted: the title holds a glob class.
filed() { [[ "$CR" == posted && "$(grep -c '^issue create ' <<<"$GH")" -eq 1 && "$GH" == *"issue create --title $TITLE --label action-required "* ]]; }
RUNU="https://github.com/o/r/actions/runs/1"
# body_is <text>: filed, with exactly this body.
body_is() { filed && grep -qxF -- "issue create --title $TITLE --label action-required --body $1" <<<"$GH"; }
EDIT="issue edit https://github.com/o/r/issues/77"
edits_shape() { [[ "$CR" == posted && "$(grep -c . <<<"$GH")" -eq 4 && "$(grep '^issue edit ' <<<"$GH")" == "$EDIT --add-label=priority/p1-high"$'\n'"$EDIT --add-label=domain/engineering"$'\n'"$EDIT --milestone=Post-MVP / Later" ]]; }
no_epic_shape() { local rc=0; grep -qE '\b9421\b' "$RUN_LIB" || rc=$?; [[ "$rc" -eq 1 ]]; }  # an unreadable file is rc 2, RED
POWEROFF="POST https://api.hetzner.cloud/v1/servers/4242/actions/poweroff"
t() { cases=$((cases + 1)); if [[ "$2" -eq 0 ]]; then pass "$1"; else fail "$1" "rc=$RC out=$OUT curl=$CURL gh=$GH"; fi; }
not_ready_shape() { filed && [[ "$RC" -eq 1 && "$CURL" == *"$POWEROFF"* && "$OUT" == *"bastion-host-replace"* ]]; }

RC=0 CURL="" GH=""
t "the library exists at scripts/lib/bastion-boot-verify.sh" "$([[ -s "$LIB" ]]; echo $?)"

ready_bound_shape() { [[ "$RC" -eq 0 && "$CURL" != *POST* && -z "$GH" && "$RENV" == "STRICT=1 HOST=soleur-bastion HID=4242 SINCE=1790000000 JOB=success LABEL=bastion-host-create" ]]; }
echo "verdicts"
run ready 'verdict=ready\n' 0 success
t "ready: exactly one verdict=ready and exit 0 returns 0" "$([[ "$RC" -eq 0 ]]; echo $?)"
t "ready: nothing is powered off and no issue is filed" "$([[ "$CURL" != *POST* && -z "$GH" ]]; echo $?)"
t "ready: the reader ran strict for soleur-bastion, bound to the created server's id, with the anchor and job=success" "$(ready_bound_shape; echo $?)"
t "ready: poweroff_result=not_needed and the summary says READY" "$([[ "$PO" == not_needed && "$SUM" == *"**READY**"* ]]; echo $?)"
t "ready: the ready server's id is written as server_id for the pin read-back" "$(grep -qx 'server_id=4242' "$WORK/ready/out"; echo $?)"
run notready 'verdict=not_ready\n' 1 success
t "not_ready: powers off, files the alert issue, names the recovery, returns 1" "$(not_ready_shape; echo $?)"
t "not_ready: poweroff_result=powered_off and the summary says it was powered off" "$([[ "$PO" == powered_off && "$SUM" == *"was powered off"* ]]; echo $?)"
t "the reader's trail is printed exactly once (streamed, not re-printed)" "$([[ "$(grep -c '^verdict=not_ready$' <<<"$OUT")" -eq 1 ]]; echo $?)"
t "the recovery names the live replace route, never 'not yet available'" "$([[ "$OUT" == *"-f apply_target=bastion-host-replace -f confirm=REPLACE-bastion -f expected_bastion_server_id=4242"* && "$OUT" != *"not yet available"* ]]; echo $?)"
t "the recovery line says a replace destroys the kept disk" "$([[ "$OUT" == *"fix bastion-cloud-init.yml if it is a template fault, then replace (this destroys the kept disk)"* ]]; echo $?)"
t "the create label keeps its own advice (the birth gate refuses a second create)" "$([[ "$OUT" == *"Do not re-run bastion-host-create"* ]]; echo $?)"
target_shape() { [[ "$CO" == "comment_target=$TITLE"$'\n'"comment_result=posted" ]]; }
stderr_shape() { filed && grep -qxF 'stub gh: a warning on stderr' <<<"$OUT"; }
t "the create's stderr reaches the log and never the URL" "$(stderr_shape; echo $?)"
t "a filed issue records comment_target (the title), then comment_result=posted" "$(target_shape; echo $?)"
t "the summary names the issue's title, label and URL" "$([[ "$SUM" == *"$TITLE"*"label action-required"*"https://github.com/o/r/issues/77"* ]]; echo $?)"
t "the filed issue gets the priority, the domain and the milestone, one edit each" "$(edits_shape; echo $?)"
no_refusal_shape() { [[ "$OUT" != *"was not set"* ]]; }
t "no edit is refused on the happy path (the milestone stays one argument)" "$(no_refusal_shape; echo $?)"
t "the library names no retired epic, a comment included" "$(no_epic_shape; echo $?)"
t "nothing in any gh call names the retired epic" "$([[ "$GH" != *9421* ]]; echo $?)"
run skipped 'verdict=skipped\n' 2 success
t "skipped (an unread boot) is not ready: powers off and returns 1" "$(not_ready_shape; echo $?)"
run noverdict 'boot-trail: something\n' 0 success
t "no verdict line is not ready, even with exit 0" "$(not_ready_shape; echo $?)"
run twoverdicts 'verdict=ready\nverdict=ready\n' 0 success
t "two verdict lines are not ready" "$(not_ready_shape; echo $?)"
run mixedverdicts 'verdict=not_ready\nverdict=ready\n' 0 success
t "a not_ready verdict beside a ready one is not ready" "$(not_ready_shape; echo $?)"
run readyrc1 'verdict=ready\n' 1 success
t "verdict=ready beside a non-zero exit is not ready" "$(not_ready_shape; echo $?)"
run readyspace 'verdict=ready \n' 0 success
t "a verdict with trailing bytes is not ready" "$(not_ready_shape; echo $?)"
run applyfail 'verdict=not_ready\n' 1 failure
t "a failed apply reads the trail with job=failure (no id lookup first)" "$([[ "$RENV" == *"HID= "*"JOB=failure"* ]]; echo $?)"
t "a failed apply that created the server still powers it off" "$(not_ready_shape; echo $?)"
run noreader 'verdict=ready\n' 0 success BASTION_BOOT_TRAIL="$WORK/missing.sh"
t "an unreadable reader is not ready" "$(not_ready_shape; echo $?)"
run goneafterapply 'verdict=ready\n' 0 success BBV_LOOKUP_BODY='{"servers":[]}'
t "a successful apply with no soleur-bastion server is not ready, and the trail is not read" "$(filed && [[ "$RC" -eq 1 && -z "$RENV" && "$PO" == absent && "$OUT" == *"no soleur-bastion server exists; the boot trail was not read"* ]]; echo $?)"
run lookupblip 'verdict=ready\n' 0 success BBV_LOOKUP_CODE=503
t "a failed pre-read lookup is named and the read proceeds bound by host_name only" "$([[ "$RC" -eq 0 && "$RENV" == *"HID= "* && "$OUT" == *"bound by host_name only"* ]]; echo $?)"
LABEL_ARG=bastion-host-replace PRE_ARG=4343   # the replace label requires the pre-apply id set (#12879)
run replacelabel 'verdict=not_ready\n' 1 success
LABEL_ARG="" PRE_ARG=none
t "a dispatch label reaches the reader and the issue, and the create-only advice is dropped" \
  "$(filed && [[ "$RENV" == *"LABEL=bastion-host-replace"* && "$GH" == *"bastion-host-replace did not reach ready"* && "$OUT" != *"Do not re-run bastion-host-create"* ]]; echo $?)"
LABEL_ARG=bastion-host-replace PRE_ARG=4343
run readyreplace 'verdict=ready\n' 0 success
LABEL_ARG="" PRE_ARG=none
t "ready on the replace label: nothing is filed" "$([[ "$RC" -eq 0 && -z "$GH" && -z "$CO" ]]; echo $?)"
# The library's DEFAULT reader path (no override) reaches the real strict reader: an unbound Sentry
# token there is the reader's own named skip, so its strict line in the output proves which file ran.
run defaultreader 'unused' 0 failure BASTION_BOOT_TRAIL=
t "with no BASTION_BOOT_TRAIL the real reader at the default path runs (its strict skip line is printed)" \
  "$([[ "$RC" -eq 1 && "$OUT" == *"boot-trail strict: the Sentry token is not bound (unbound token)"* && "$OUT" == *"verdict=skipped"* ]]; echo $?)"

echo "streaming"
# The library runs with stdout on a REGULAR FILE (an operator's `> log`, not the pipe the rows above
# use). The reader stub prints a trail line, then polls that file for it before printing its verdict:
# `streamed=yes` means the line reached the run log while the reader was still running. The line the
# shell printed before the call must survive (a reopened /dev/fd/N truncates it).
cat > "$WORK/reader-stream.sh" <<'STUB'
#!/usr/bin/env bash
printf 'boot-trail: stage1\n'
s=no
for _ in $(seq 1 50); do grep -qx 'boot-trail: stage1' "$BBV_STDOUT" 2>/dev/null && { s=yes; break; }; sleep 0.1; done
printf '%s\n' "$s" > "$BBV_LOG/streamed"
printf 'verdict=ready\n'
STUB
chmod +x "$WORK/reader-stream.sh"
stream_row() {
  local log="$WORK/stream"; rm -rf "$log"; mkdir -p "$log"; : > "$log/curl.log"; : > "$log/gh.log"; : > "$log/out"; : > "$log/sum"
  RC=0
  env -i PATH="$BIN:/usr/bin:/bin" HOME="$WORK" TMPDIR="$TMPDIR" BBV_LOG="$log" BBV_STDOUT="$log/stdout" \
    BASTION_BOOT_TRAIL="$WORK/reader-stream.sh" HCLOUD_TOKEN=hcloudtok123 GH_TOKEN=ghtok RUN_URL="https://github.com/o/r/actions/runs/1" \
    GITHUB_OUTPUT="$log/out" GITHUB_STEP_SUMMARY="$log/sum" \
    bash -c 'source "$1" || exit 98; echo BEFORE-CALL; bastion_boot_verify 1790000000 success bastion-host-create none' _ "$LIB_UNDER_TEST" > "$log/stdout" 2>&1 || RC=$?
  STREAMED="$(cat "$log/streamed" 2>/dev/null)"; OUT="$(tr -d '\000' < "$log/stdout")"; CURL="$(cat "$log/curl.log")"; GH="$(cat "$log/gh.log")"
}
stream_shape() { [[ "$RC" -eq 0 && "$STREAMED" == yes && "$(grep -cx 'BEFORE-CALL' <<<"$OUT")" -eq 1 && "$(grep -cx 'boot-trail: stage1' <<<"$OUT")" -eq 1 && "$OUT" == *"READY"* ]]; }
stream_row
t "the trail reaches a file stdout while the reader runs, once, and the line printed before the call survives" "$(stream_shape; echo $?)"
# srow <label> <from> <to>: stream_shape holds on the real library and fails on the mutant.
srow() {
  local label="$1" from="$2" to="$3"
  MUT=$((MUT + 1))
  python3 - "$LIB" "$WORK/mut$MUT.sh" "$from" "$to" <<'PY2' || { cases=$((cases + 1)); fail "mutation $label did not land"; return; }
import sys
s, d, a, b = sys.argv[1:]
t = open(s).read()
if t.count(a) != 1: sys.exit(1)
open(d, "w").write(t.replace(a, b))
PY2
  stream_row; local before=1; stream_shape && before=0
  LIB_UNDER_TEST="$WORK/mut$MUT.sh" stream_row; local after=1; stream_shape && after=0
  LIB_UNDER_TEST="$LIB"
  cases=$((cases + 1))
  if [[ "$RC" -eq 98 ]]; then fail "mutant did not load (exit 98): $label"; return; fi
  if [[ "$before" -eq 0 && "$after" -ne 0 ]]; then pass "mutation caught: $label"; else fail "mutation SURVIVED: $label (predicate before=$before after=$after)"; fi
}
MUT=0
srow "the trail printed only after the reader ends" 'printf '"'"'%s\n'"'"' "$line" >&"$fd"; printf '"'"'%s\n'"'"' "$line"; done; }
      exit "${PIPESTATUS[0]}")" || rc=$?' 'printf '"'"'%s\n'"'"' "$line"; done; }
      exit "${PIPESTATUS[0]}")" || rc=$?; printf '"'"'%s\n'"'"' "$out"'
srow "the trail teed by reopening /dev/fd/N" '      | { while IFS= read -r line || [[ -n "$line" ]]; do printf '"'"'%s\n'"'"' "$line" >&"$fd"; printf '"'"'%s\n'"'"' "$line"; done; }' '      | tee "/dev/fd/${fd}"'

echo "power-off arm"
run noserver 'verdict=not_ready\n' 1 failure BBV_LOOKUP_BODY='{"servers":[]}'
t "no soleur-bastion server: nothing to power off, still returns 1 and files the issue" "$(filed && [[ "$RC" -eq 1 && "$CURL" != *POST* && "$OUT" == *"no soleur-bastion server"* && "$PO" == absent ]]; echo $?)"
REPLACE_CMD="-f apply_target=bastion-host-replace" BIRTH_CMD="gh workflow run apply-web-platform-infra.yml -f apply_target=bastion-host-create -f confirm=BIRTH-bastion -f plan_only=true"
create_absent_shape() { filed && [[ "$RC" -eq 1 && "$PO" == absent && "$OUT" == *"::error::Recovery:"*"Partial birth"*"$BIRTH_CMD"* && "$OUT" != *"$REPLACE_CMD"* && "$OUT" != *"Do not re-run bastion-host-create"* && "$OUT" != *"kept disk"* ]]; }
t "create label, no server (partial birth): the recovery re-dispatches the birth, never the replace route" "$(create_absent_shape; echo $?)"
t "create label, no server: the issue names the birth, never 'Recovery is bastion-host-replace'" "$(body_is "bastion-host-create did not reach ready (no soleur-bastion server exists, nothing to power off). Run: $RUNU. Recovery is a bastion-host-create re-dispatch (runbook: Partial birth). Close when handled."; echo $?)"
LABEL_ARG=bastion-host-replace PRE_ARG=4343
run replacenoserver 'verdict=not_ready\n' 1 failure BBV_LOOKUP_BODY='{"servers":[]}'
LABEL_ARG="" PRE_ARG=none
t "replace label, no server: the recovery arm (pin none), never a birth, and no claim of a kept disk" \
  "$([[ "$RC" -eq 1 && "$PO" == absent && "$OUT" == *"$REPLACE_CMD"*"expected_bastion_server_id=none"* && "$OUT" != *"BIRTH-bastion"* && "$OUT" != *"destroys the kept disk"* ]]; echo $?)"
t "replace label, no server: the issue says nothing was powered off" "$(body_is "bastion-host-replace did not reach ready (no soleur-bastion server exists, nothing to power off). Run: $RUNU. Recovery is bastion-host-replace. Close when handled."; echo $?)"
run twoservers 'verdict=not_ready\n' 1 success BBV_LOOKUP_BODY='{"servers":[{"id":4242,"name":"soleur-bastion"},{"id":4343,"name":"soleur-bastion"}]}'
two_servers_shape() { filed && [[ "$RC" -eq 1 && "$CURL" != *POST* && "$OUT" == *"2 servers"* && "$PO" == failed && "$GH" == *"power-off FAILED"* ]]; }
t "two servers named soleur-bastion: refuses to guess, powers off nothing, returns 1, still files the failure" "$(two_servers_shape; echo $?)"
lookup_failed_shape() { filed && [[ "$RC" -eq 1 && "$CURL" != *POST* && "$OUT" == *"server lookup failed"* && "$OUT" != *"nothing to power off"* && "$PO" == failed ]]; }
run lookup500 'verdict=not_ready\n' 1 failure BBV_LOOKUP_CODE=500
t "an unreadable server lookup is named as failed (never 'nothing to power off'), still returns 1 and files the issue" "$(lookup_failed_shape; echo $?)"
t "a failed lookup's summary says the power-off FAILED, never that the host was powered off" "$([[ "$SUM" == *"power-off FAILED"* && "$SUM" != *"was powered off"* ]]; echo $?)"
# The connector guard has not judged this server, so the advice names the server check and web-2's connector, in that order,
# before the power-off (#13918): a power-off on bad evidence darkens deploy., ssh. and registry.
hand_off_order() { [[ "$1" == *"not in the pre-apply set"*"then confirm that web-2's connector is live"*"Powering the bastion off to pass the guard"*"only then power that server off, on the owner's typed go"*"leave the server running"* && "$1" != *"off in the Hetzner console now"* ]]; }
hand_off_log() { hand_off_order "$(grep -F 'could NOT be powered off' <<<"$OUT")"; }
t "a failed lookup's error names the server check and web-2's connector before the power-off" "$(hand_off_log; echo $?)"
t "the failed summary names the server check and web-2's connector before the power-off" "$(hand_off_order "$(grep -F 'power-off FAILED' <<<"$SUM")"; echo $?)"
run lookupnoarray 'verdict=not_ready\n' 1 failure BBV_LOOKUP_BODY='{}'
t "a 200 lookup without a servers array is a failed lookup, not an absent server" "$(lookup_failed_shape; echo $?)"
run poweroff500 'verdict=not_ready\n' 1 success BBV_POWEROFF_CODE=500
# <text of the ::error:: line>: that line and the summary give the advice for a server the connector guard did not refuse.
advice_after_guard() { local l; for l in "$(grep -F "$1" <<<"$OUT")" "$(grep -F 'power-off FAILED' <<<"$SUM")"; do [[ "$l" == *"The connector guard did not refuse server 4242 in this run. Read its status"*"confirm that web-2's connector is live, then power it off on the owner's typed go"* && "$l" != *"pre-apply set"* && "$l" != *"Hetzner console"* ]] || return 1; done; }
guard_passed_advice() { advice_after_guard 'the poweroff call for server'; }
advice_action_error() { advice_after_guard 'ended in error'; }
advice_unfinished() { advice_after_guard 'did not finish'; }
advice_no_action_id() { advice_after_guard 'carried no action id'; }
t "a power-off that failed after the guard passed: the log and the summary give the same advice" "$(guard_passed_advice; echo $?)"
t "a failed poweroff call is an error naming the manual step, returns 1" "$([[ "$RC" -eq 1 && "$OUT" == *"::error::"*"poweroff"* && "$PO" == failed ]]; echo $?)"
poweroff_failed_issue_shape() { body_is "bastion-host-create did not reach ready (the power-off FAILED, soleur-bastion may still be running). Run: $RUNU. Recovery is bastion-host-replace. Close when handled." && [[ "$SUM" == *"power-off FAILED"* ]]; }
t "a failed poweroff: the issue and the summary say the power-off FAILED" "$(poweroff_failed_issue_shape; echo $?)"
LABEL_ARG=bastion-host-replace PRE_ARG=4343
run replacepofail 'verdict=not_ready\n' 1 success BBV_POWEROFF_CODE=500
LABEL_ARG="" PRE_ARG=none
t "a failed poweroff on the replace label files the issue too" "$(body_is "bastion-host-replace did not reach ready (the power-off FAILED, soleur-bastion may still be running). Run: $RUNU. Recovery is bastion-host-replace. Close when handled."; echo $?)"
run badserverid 'verdict=not_ready\n' 1 failure 'BBV_LOOKUP_BODY={"servers":[{"id":"x","name":"soleur-bastion"}]}'
t "a non-numeric server id is a failed power-off, and the issue is filed" "$(filed && [[ "$RC" -eq 1 && "$CURL" != *POST* && "$PO" == failed && "$OUT" == *"is not numeric"* ]]; echo $?)"
PRE_ARG=4343
run prefilter 'verdict=not_ready\n' 1 failure 'BBV_LOOKUP_BODY={"servers":[1]}'
PRE_ARG=none
t "an answer the pre-apply set cannot filter is a failed power-off, and the issue is filed" "$(filed && [[ "$RC" -eq 1 && "$CURL" != *POST* && "$PO" == failed && "$OUT" == *"could not be filtered"* ]]; echo $?)"
LABEL_ARG='Bad Label'
run badlabel 'verdict=not_ready\n' 1 success
LABEL_ARG=""
t "a malformed dispatch label falls back to the create label and still files" "$(filed && [[ "$RC" -eq 1 && "$GH" == *"--body bastion-host-create did not reach ready"* ]]; echo $?)"
run actionerror 'verdict=not_ready\n' 1 success BBV_ACTION_STATUS=error
t "an accepted poweroff whose action ends in error is a failed power-off, never 'powered off'" "$(filed && [[ "$RC" -eq 1 && "$PO" == failed && "$OUT" == *"ended in error"* && "$SUM" == *"power-off FAILED"* ]]; echo $?)"
t "a power-off that ended in error: the log and the summary give the same advice" "$(advice_action_error; echo $?)"
run neverends 'verdict=not_ready\n' 1 success BBV_ACTION_STATUS=running
t "a power-off that never finished: the log and the summary give the same advice" "$(advice_unfinished; echo $?)"
unfinished_shape() { filed && [[ "$RC" -eq 1 && "$PO" == failed && "$OUT" == *"did not finish (last status 'running')"* ]]; }
t "a power-off action that never finishes is a failed power-off, and the issue is filed" "$(unfinished_shape; echo $?)"
run noactionid 'verdict=not_ready\n' 1 success 'BBV_POWEROFF_BODY={}'
t "a poweroff answer with no action id is a failed power-off, and the issue is filed" "$(filed && [[ "$RC" -eq 1 && "$PO" == failed && "$OUT" == *"carried no action id"* ]]; echo $?)"
t "a poweroff answer with no action id: the log and the summary give the same advice" "$(advice_no_action_id; echo $?)"
run notoken 'verdict=not_ready\n' 1 success HCLOUD_TOKEN=
t "no HCLOUD_TOKEN: no API call, an error, returns 1, still files the issue" "$(filed && [[ "$RC" -eq 1 && -z "$CURL" && "$OUT" == *"HCLOUD_TOKEN"* && "$PO" == failed ]]; echo $?)"
run notready 'verdict=not_ready\n' 1 success
t "the Hetzner token rides the stdin config, never curl's argv" "$([[ "$CFG" == *"hcloudtok123"* ]] && ! grep -q hcloudtok123 "$WORK/notready/curl.log"; echo $?)"
t "the issue body, exactly: label, power-off, run URL, recovery, close" "$(body_is "bastion-host-create did not reach ready (soleur-bastion powered off, disk kept). Run: $RUNU. Recovery is bastion-host-replace. Close when handled."; echo $?)"
run repo 'verdict=not_ready\n' 1 success GITHUB_REPOSITORY=o/r
t "GITHUB_REPOSITORY set: the create and all three edits name the repo" "$([[ "$CR" == posted && "$GH" == "issue create --repo o/r --title "*$'\n'"$EDIT --repo o/r --add-label=priority"*$'\n'"$EDIT --repo o/r --add-label=domain"*$'\n'"$EDIT --repo o/r --milestone="* ]]; echo $?)"
nogh_shape() { [[ "$RC" -eq 1 && "$CURL" == *"$POWEROFF"* && -z "$GH" && "$OUT" == *"GH_TOKEN is not set"* ]]; }
run nogh 'verdict=not_ready\n' 1 success GH_TOKEN=
t "no GH_TOKEN: the issue is skipped by name, the power-off still happens" "$(nogh_shape; echo $?)"

echo "mutation rows"
# MUT_LOADED (harness): a byte-different but behaviour-identical copy of the library, staged exactly as
# every mutant is, loads and still yields the not-ready power-off. Reported by printf + exit, never pass().
printf '\n# mutant-load control\n' | cat "$LIB" - > "$WORK/mut-control.sh"
LIB_UNDER_TEST="$WORK/mut-control.sh" run mutcontrol 'verdict=not_ready\n' 1 success
LIB_UNDER_TEST="$LIB"
if [[ "$RC" -eq 98 ]] || ! not_ready_shape; then
  printf 'test-bastion-boot-verify: FAIL (MUT_LOADED: a staged library copy does not load or behave, rc=%s; every mutation row would be vacuous)\n' "$RC" >&2
  exit 1
fi
mrow() { # <label> <from> <to> <predicate> <case-args...>: the predicate holds on the real library and fails on the mutant
  local label="$1" from="$2" to="$3" pred="$4"; shift 4
  MUT=$((MUT + 1))
  python3 - "$LIB" "$WORK/mut$MUT.sh" "$from" "$to" <<'PY' || { cases=$((cases + 1)); fail "mutation $label did not land"; return; }
import sys
s, d, a, b = sys.argv[1:]
t = open(s).read()
if t.count(a) != 1: sys.exit(1)
open(d, "w").write(t.replace(a, b))
PY
  run "$@"; local before=1; "$pred" && before=0
  LIB_UNDER_TEST="$WORK/mut$MUT.sh" run "$@"; local after=1; "$pred" && after=0
  LIB_UNDER_TEST="$LIB"
  cases=$((cases + 1))
  if [[ "$RC" -eq 98 ]]; then fail "mutant did not load (exit 98): $label"; return; fi
  if [[ "$before" -eq 0 && "$after" -ne 0 ]]; then pass "mutation caught: $label"; else fail "mutation SURVIVED: $label (predicate before=$before after=$after)"; fi
}
mrow "skipped accepted as ready" '[[ "$verdicts" == "verdict=ready" && "$rc" -eq 0 ]]' '[[ ( "$verdicts" == "verdict=ready" || "$verdicts" == "verdict=skipped" ) ]]' not_ready_shape skipped 'verdict=skipped\n' 2 success
mrow "the exit code ignored" '[[ "$verdicts" == "verdict=ready" && "$rc" -eq 0 ]]' '[[ "$verdicts" == "verdict=ready" ]]' not_ready_shape readyrc1 'verdict=ready\n' 1 success
mrow "the poweroff call removed" '"https://api.hetzner.cloud/v1/servers/${_BBV_SERVER_ID}/actions/poweroff"' '"https://api.hetzner.cloud/v1/servers/${_BBV_SERVER_ID}/actions/reboot"' not_ready_shape notready 'verdict=not_ready\n' 1 success
# The two mutants that survived the pre-review suite (PR #12873 test-design review), then the new arms.
mrow "a failed lookup treated as an absent server" '  if [[ "$lrc" -eq 3 ]]; then
    echo "bastion-boot-verify: no soleur-bastion server exists (the apply' '  if [[ "$lrc" -ne 0 ]]; then
    echo "bastion-boot-verify: no soleur-bastion server exists (the apply' lookup_failed_shape lookup500 'verdict=not_ready\n' 1 failure BBV_LOOKUP_CODE=500
mrow "the GH_TOKEN-unset warning deleted" '    echo "::warning::bastion-boot-verify: GH_TOKEN is not set; ${not_filed}"' '    :' nogh_shape nogh 'verdict=not_ready\n' 1 success GH_TOKEN=
mrow "a lookup without a servers array read as empty" "'.servers | arrays | length'" "'.servers | length'" lookup_failed_shape lookupnoarray 'verdict=not_ready\n' 1 failure 'BBV_LOOKUP_BODY={}'
mrow "the read not bound to the created server" 'BOOT_TRAIL_HOST_ID="$host_id"' 'BOOT_TRAIL_HOST_ID=""' ready_bound_shape ready 'verdict=ready\n' 0 success
mrow "the issue claims a power-off that failed" '    *) poweroff_note="the power-off FAILED, soleur-bastion may still be running"' '    *) poweroff_note="soleur-bastion powered off, disk kept"' poweroff_failed_issue_shape poweroff500 'verdict=not_ready\n' 1 success BBV_POWEROFF_CODE=500
mrow "the issue only on a successful power-off" 'if [[ -n "${GH_TOKEN:-}" ]]; then' 'if [[ -n "${GH_TOKEN:-}" && "$_BBV_POWEROFF" == powered_off ]]; then' two_servers_shape twoservers 'verdict=not_ready\n' 1 success 'BBV_LOOKUP_BODY={"servers":[{"id":4242,"name":"soleur-bastion"},{"id":4343,"name":"soleur-bastion"}]}'
mrow "the lookup takes the first of two servers" '  if [[ "$n" -ne 1 ]]; then' '  if [[ "$n" -lt 1 ]]; then' two_servers_shape twoservers 'verdict=not_ready\n' 1 success 'BBV_LOOKUP_BODY={"servers":[{"id":4242,"name":"soleur-bastion"},{"id":4343,"name":"soleur-bastion"}]}'

echo "the replace label (#12879)"
LABEL_ARG=bastion-host-replace PRE_ARG=4343
run replacenr 'verdict=not_ready\n' 1 success
LABEL_ARG="" PRE_ARG=none
t "replace label, not ready: powers off the new server and prints the ready-to-run replace dispatch for it" \
  "$([[ "$RC" -eq 1 && "$CURL" == *"$POWEROFF"* && "$OUT" == *"gh workflow run apply-web-platform-infra.yml -f apply_target=bastion-host-replace -f confirm=REPLACE-bastion -f expected_bastion_server_id=4242"* ]]; echo $?)"
t "replace label: never 'not yet available', never 'Do not re-run bastion-host-create'" \
  "$([[ "$OUT" != *"not yet available"* && "$OUT" != *"Do not re-run bastion-host-create"* ]]; echo $?)"
t "replace label: the issue is filed and its body names the label" "$(body_is "bastion-host-replace did not reach ready (soleur-bastion powered off, disk kept). Run: $RUNU. Recovery is bastion-host-replace. Close when handled."; echo $?)"

echo "the pre-apply id set (4th argument; _bbv_poweroff [pre-ids])"
# The API holds only the pre-apply server: an apply that failed before the destroy. It is never touched.
old_untouched_shape() { [[ "$RC" -eq 1 && "$CURL" != *POST* && "$PO" == old_untouched && "$SUM" == *"pre-apply"* && "$SUM" == *"untouched"* ]] && body_is "bastion-host-replace did not reach ready (the only soleur-bastion is the pre-apply server 4242, left untouched). Run: $RUNU. Recovery is bastion-host-replace. Close when handled."; }
LABEL_ARG=bastion-host-replace PRE_ARG=4242
run preapplyfail 'verdict=not_ready\n' 1 failure
LABEL_ARG="" PRE_ARG=none
t "failed-apply path: a pre-apply id is never powered off (poweroff_result=old_untouched, its own summary and issue)" "$(old_untouched_shape; echo $?)"
t "failed-apply path: the old_untouched recovery keeps the same pin" "$([[ "$OUT" == *"expected_bastion_server_id=4242"* ]]; echo $?)"
LABEL_ARG=bastion-host-replace PRE_ARG=4242
run preapplyok 'verdict=ready\n' 0 success
LABEL_ARG="" PRE_ARG=none
t "a successful apply whose API still shows only the pre-apply id is not ready, and nothing is powered off" \
  "$(filed && [[ "$RC" -eq 1 && "$CURL" != *POST* && -z "$RENV" && "$PO" == old_untouched ]]; echo $?)"
# Positive control: a DIFFERENT id that is not ready IS powered off (the curl fake logs the id in the URL).
LABEL_ARG=bastion-host-replace PRE_ARG=4343
run precontrol 'verdict=not_ready\n' 1 failure
LABEL_ARG="" PRE_ARG=none
t "positive control: a server outside the pre-apply set (4242, set 4343) IS powered off" "$([[ "$RC" -eq 1 && "$CURL" == *"POST https://api.hetzner.cloud/v1/servers/4242/actions/poweroff"* && "$PO" == powered_off ]]; echo $?)"
# Both the old (pre-apply) and the new server exist: only the new one is read and powered off.
BOTH='{"servers":[{"id":4242,"name":"soleur-bastion"},{"id":5555,"name":"soleur-bastion"}]}'
LABEL_ARG=bastion-host-replace PRE_ARG=4242
run preboth 'verdict=not_ready\n' 1 success "BBV_LOOKUP_BODY=$BOTH"
LABEL_ARG="" PRE_ARG=none
t "old and new both present: the new one (5555) is powered off, the pre-apply one (4242) never" \
  "$([[ "$CURL" == *"POST https://api.hetzner.cloud/v1/servers/5555/actions/poweroff"* && "$CURL" != *"servers/4242/actions"* && "$RENV" == *"HID=5555"* ]]; echo $?)"
LABEL_ARG=bastion-host-replace PRE_ARG=none
run prenone 'verdict=not_ready\n' 1 success
LABEL_ARG="" PRE_ARG=none
t "an empty set (none, the recovery arm) behaves exactly as today" "$([[ "$RC" -eq 1 && "$CURL" == *"$POWEROFF"* && "$PO" == powered_off ]]; echo $?)"
LABEL_ARG=bastion-host-replace PRE_ARG=""
run premissing 'verdict=not_ready\n' 1 success
LABEL_ARG="" PRE_ARG=none
refused_shape() { filed && [[ "$RC" -eq 1 && "$CURL" != *POST* && "$PO" == refused_no_preids && "$OUT" == *"pre-apply id set"* ]]; }
t "a missing set on the replace label fails closed (refused_no_preids, nothing powered off)" "$(refused_shape; echo $?)"
LABEL_ARG=bastion-host-replace PRE_ARG="4242;rm"
run premalformed 'verdict=not_ready\n' 1 success
LABEL_ARG="" PRE_ARG=none
t "a refused power-off: the issue says nothing was powered off" "$(body_is "bastion-host-replace did not reach ready (the pre-apply id set was missing or malformed, so nothing was powered off). Run: $RUNU. Recovery is bastion-host-replace. Close when handled."; echo $?)"
t "a malformed set fails closed (refused_no_preids)" "$(refused_shape; echo $?)"
LABEL_ARG=bastion-host-create PRE_ARG=4242
run precreate 'verdict=not_ready\n' 1 failure
LABEL_ARG="" PRE_ARG=none
t "the birth route passes the set too: a live bastion that predates a failed birth is never powered off" "$([[ "$CURL" != *POST* && "$PO" == old_untouched ]]; echo $?)"
create_lost_shape() { filed && [[ "$RC" -eq 1 && "$PO" == old_untouched && "$OUT" == *"::error::Recovery: LOST STATE"*"soleur-bastion 4242"*"take it to the owner"*"#13117"* && "$OUT" != *"gh workflow run"* && "$OUT" != *"same pin"* ]]; }
t "create label, only a pre-apply server (lost state): stop and take it to the owner, no command printed" "$(create_lost_shape; echo $?)"
t "create label, lost state: the issue says lost state, never 'Recovery is bastion-host-replace'" "$(body_is "bastion-host-create did not reach ready (the only soleur-bastion is the pre-apply server 4242, left untouched). Run: $RUNU. Recovery: LOST STATE, stop and take it to the owner (runbook: Lost state). Close when handled."; echo $?)"
# The cancel path calls _bbv_poweroff directly.
run_po() { # <case> <args...>: sources the library, calls _bbv_poweroff with the args -> RC OUT CURL POR GATE
  local name="$1"; shift
  local log="$WORK/$name"; rm -rf "$log"; mkdir -p "$log"; : > "$log/curl.log"; : > "$log/curl.cfg"; : > "$log/gh.log"; : > "$log/gate.log"
  RC=0
  OUT="$(env -i PATH="$BIN:/usr/bin:/bin" HOME="$WORK" TMPDIR="$TMPDIR" GITHUB_WORKSPACE="${BBV_WS:-$WS1}" BBV_LOG="$log" HCLOUD_TOKEN=hcloudtok123 \
    BBV_GATE_RC="${BBV_GATE_RC:-0}" \
    bash -c 'source "$1" || exit 98; shift; _bbv_poweroff "$@"; r=$?; echo "POWEROFF=${_BBV_POWEROFF}"; exit "$r"' _ "$LIB_UNDER_TEST" "$@" 2>&1)" || RC=$?
  CURL="$(cat "$log/curl.log")"; GH=""; GATE="$(cat "$log/gate.log")"; POR="$(sed -n 's/^POWEROFF=//p' <<<"$OUT")"
}
run_po cancelpre 4242
t "cancel path: _bbv_poweroff with the pre-apply id never powers it off (old_untouched)" "$([[ "$RC" -eq 0 && "$CURL" != *POST* && "$POR" == old_untouched ]]; echo $?)"
run_po cancelcontrol 4343
t "cancel path control: an id outside the set is powered off" "$([[ "$RC" -eq 0 && "$CURL" == *"$POWEROFF"* && "$POR" == powered_off ]]; echo $?)"
run_po cancelempty ""
t "cancel path: an explicitly empty set refuses (refused_no_preids)" "$([[ "$RC" -ne 0 && "$CURL" != *POST* && "$POR" == refused_no_preids ]]; echo $?)"
run_po cancellegacy
t "cancel path: no argument at all refuses (refused_no_preids, Q-R8: there is no 2a no-arg form)" "$([[ "$RC" -ne 0 && "$CURL" != *POST* && "$POR" == refused_no_preids ]]; echo $?)"
run_po cancelnone none
t "cancel path: the empty set spelled none powers off the one soleur-bastion (the birth's case)" "$([[ "$RC" -eq 0 && "$CURL" == *"$POWEROFF"* && "$POR" == powered_off ]]; echo $?)"
# No 3-argument form on ANY label (Q-R8): the trail is not read and the power-off refuses.
refused_top_shape() { filed && [[ "$RC" -eq 1 && -z "$RENV" && "$CURL" != *POST* && "$PO" == refused_no_preids && "$OUT" == *"pre-apply id set is missing or malformed; the boot trail was not read"* ]]; }
LABEL_ARG=bastion-host-create PRE_ARG="__unset__"
run createnoset 'verdict=ready\n' 0 success
LABEL_ARG="" PRE_ARG=none
t "the create label with no 4th argument is refused: the trail is not read and nothing is powered off" "$(refused_top_shape; echo $?)"
LABEL_ARG=bastion-host-replace PRE_ARG="__unset__"
run replacenoset 'verdict=ready\n' 0 success
LABEL_ARG="" PRE_ARG=none
t "the replace label with no 4th argument is refused the same way" "$(refused_top_shape; echo $?)"

echo "comment_result"
NOT_FILED="the issue '$TITLE' was NOT filed. File it by hand with the run URL and label action-required."
failed_out() { [[ "$RC" -eq 1 && "$CO" == "comment_target=$TITLE"$'\n'"comment_result=failed" && "$(grep -c . <<<"$GH")" -eq 1 && "$GH" != *"issue edit"* ]]; }
run createfailed 'verdict=not_ready\n' 1 success BBV_GH_RC=1
t "a failed create on the create label: comment_target, comment_result=failed and a ::warning::" "$(failed_out && [[ "$OUT" == *"::warning::bastion-boot-verify: $NOT_FILED"* ]]; echo $?)"
LABEL_ARG=bastion-host-replace PRE_ARG=4343
run createfailedr 'verdict=not_ready\n' 1 success BBV_GH_RC=1
LABEL_ARG="" PRE_ARG=none
t "a failed create on the replace label: comment_target, comment_result=failed and an ::error::" "$(failed_out && [[ "$OUT" == *"::error::bastion-boot-verify: $NOT_FILED"* ]]; echo $?)"
t "a failed create: the summary never claims the issue was filed" "$([[ "$SUM" != *"a new issue was filed"* ]] && grep -qxF -- "- boot-verify: $NOT_FILED" <<<"$SUM"; echo $?)"
run editfailed 'verdict=not_ready\n' 1 success BBV_GH_EDIT_RC=1
edit_failed_shape() {
  local m; [[ "$RC" -eq 1 ]] && edits_shape || return 1
  [[ "$(grep -cxF 'stub gh: the edit failed' <<<"$OUT")" -eq 3 ]] || return 1
  for m in "add-label=priority/p1-high" "add-label=domain/engineering" "milestone=Post-MVP / Later"; do
    [[ "$(grep -cxF -- "::warning::bastion-boot-verify: the alert issue was filed but $m was not set." <<<"$OUT")" -eq 1 ]] || return 1
  done
}
t "failed edits: still comment_result=posted, all three are tried, one ::warning:: each" "$(edit_failed_shape; echo $?)"
EDITFAILOUT="$OUT"
recorded_first_shape() { [[ "$ATEDIT" == *"comment_target=$TITLE"$'\n'"comment_result=posted"* && "$ATEDIT" == *"https://github.com/o/r/issues/77"* ]]; }
t "the filing and its URL are recorded before the first edit starts" "$(recorded_first_shape; echo $?)"
run notokengh 'verdict=not_ready\n' 1 success GH_TOKEN=
t "no GH_TOKEN: comment_target, comment_result=no_token, and both the log and the summary say to file it by hand" \
  "$([[ "$CO" == "comment_target=$TITLE"$'\n'"comment_result=no_token" && "$SUM" != *"a new issue was filed"* && "$OUT" == *"::warning::bastion-boot-verify: GH_TOKEN is not set; $NOT_FILED"* ]] && grep -qxF -- "- boot-verify: GH_TOKEN is not set; $NOT_FILED" <<<"$SUM"; echo $?)"
# The fake gh and the filing predicates must still be able to REJECT (and the fake to accept).
gh_rc() { mkdir -p "$WORK/ghctl"; env -i PATH=/usr/bin:/bin BBV_LOG="$WORK/ghctl" BBV_TITLE="$TITLE" GITHUB_REPOSITORY=o/r GH_TOKEN="${GHTOK-x}" "$BIN/gh" "$@" >/dev/null 2>&1; echo $?; }
gctl() { local want="$1" label="$2"; shift 2; t "fake gh: $label" "$([[ "$(gh_rc "$@")" == "$want" ]]; echo $?)"; }
U=https://github.com/o/r/issues/77
gctl 0 "the reviewed create is accepted" issue create --repo o/r --title "$TITLE" --label action-required --body b
gctl 0 "a reviewed edit is accepted" issue edit "$U" --repo o/r "--milestone=Post-MVP / Later"
gctl 9 "another label is refused" issue create --title "$TITLE" --label type/bug --body b
gctl 9 "a second label on the create is refused" issue create --title "$TITLE" --label action-required --label x --body b
gctl 9 "an argument after the body is refused" issue create --title "$TITLE" --label action-required --body b extra
gctl 9 "another priority is refused" issue edit "$U" --add-label=priority/p2-medium
gctl 9 "another domain is refused" issue edit "$U" --add-label=domain/product
gctl 9 "another repo on the edit is refused" issue edit "$U" --repo o/other "--milestone=Post-MVP / Later"
gctl 9 "another title is refused" issue create --title other --label action-required --body b
gctl 9 "an empty body is refused" issue create --title "$TITLE" --label action-required --body ""
gctl 9 "another repo is refused" issue create --repo o/other --title "$TITLE" --label action-required --body b
GHTOK="" gctl 9 "no token is refused" issue create --title "$TITLE" --label action-required --body b
gctl 9 "another milestone is refused" issue edit "$U" --milestone=other
gctl 9 "another issue is refused" issue edit https://github.com/o/r/issues/9421 "--milestone=Post-MVP / Later"
gctl 9 "two flags in one edit are refused" issue edit "$U" --add-label=priority/p1-high --add-label=domain/engineering
gctl 9 "a comment is refused" issue comment 9421 --body b
GOODGH="issue create --title $TITLE --label action-required --body b"
t "filed() rejects a create the fake refused" "$(CR=failed GH="$GOODGH"; ! filed; echo $?)"
t "filed() rejects a recorded filing with no create" "$(CR=posted GH=""; ! filed; echo $?)"
t "body_is() rejects a longer body" "$(CR=posted GH="$GOODGH and more"; ! body_is b; echo $?)"
t "failed_out() rejects an edit in place of the create" "$(RC=1 CO="comment_target=$TITLE"$'\n'"comment_result=failed" GH="$EDIT x"; ! failed_out; echo $?)"
t "failed_out() accepts one create and no edit (positive control)" "$(RC=1 CO="comment_target=$TITLE"$'\n'"comment_result=failed" GH="$GOODGH"; failed_out; echo $?)"
t "failed_out() rejects a second create" "$(RC=1 CO="comment_target=$TITLE"$'\n'"comment_result=failed" GH="$GOODGH"$'\n'"$GOODGH"; ! failed_out; echo $?)"
t "failed_out() rejects a run that returned 0" "$(RC=0 CO="comment_target=$TITLE"$'\n'"comment_result=failed" GH="$GOODGH"; ! failed_out; echo $?)"
t "recorded_first_shape() rejects a snapshot with no URL" "$(ATEDIT="comment_target=$TITLE"$'\n'"comment_result=posted"; ! recorded_first_shape; echo $?)"
t "recorded_first_shape() rejects a snapshot with no comment_result" "$(ATEDIT="x https://github.com/o/r/issues/77"; ! recorded_first_shape; echo $?)"
FOURCALLS="$GOODGH"$'\n'"$EDIT --add-label=priority/p1-high"$'\n'"$EDIT --add-label=domain/engineering"$'\n'"$EDIT --milestone=Post-MVP / Later"
t "edits_shape() accepts the create and its three edits" "$(CR=posted GH="$FOURCALLS"; edits_shape; echo $?)"
t "edits_shape() rejects an extra gh call" "$(CR=posted GH="$FOURCALLS"$'\n'"issue close $U"; ! edits_shape; echo $?)"
t "edit_failed_shape() rejects a run that returned 0" "$(RC=0 CR=posted GH="$FOURCALLS" OUT="$EDITFAILOUT"; ! edit_failed_shape; echo $?)"
t "edit_failed_shape() accepts the same run returning 1" "$(RC=1 CR=posted GH="$FOURCALLS" OUT="$EDITFAILOUT"; edit_failed_shape; echo $?)"
t "body_is() rejects a body whose filing failed" "$(CR=failed GH="$GOODGH"; ! body_is b; echo $?)"
t "no_epic_shape() rejects an unreadable library" "$(RUN_LIB="$WORK/no-such-lib.sh"; ! no_epic_shape 2>/dev/null; echo $?)"
t "filed() rejects two creates" "$(CR=posted GH="$GOODGH"$'\n'"$GOODGH"; ! filed; echo $?)"

echo "_bbv_servers_doc <out-file> (the one Hetzner reader of the replace route)"
run_doc() { # <case> [VAR=value...] -> RC OUT DOC
  local name="$1"; shift
  local log="$WORK/$name"; rm -rf "$log"; mkdir -p "$log"; : > "$log/curl.log"; : > "$log/curl.cfg"
  RC=0
  OUT="$(env -i PATH="$BIN:/usr/bin:/bin" HOME="$WORK" TMPDIR="$TMPDIR" BBV_LOG="$log" HCLOUD_TOKEN=hcloudtok123 "$@" \
    bash -c 'source "$1" || exit 98; _bbv_servers_doc "$2"' _ "$LIB_UNDER_TEST" "$log/doc.json" 2>&1)" || RC=$?
  DOC="$(cat "$log/doc.json" 2>/dev/null)"; CURL="$(cat "$log/curl.log")"; CFG="$(cat "$log/curl.cfg")"
}
run_doc docok
t "HTTP 200 with a servers array: rc 0 and the document is saved" "$([[ "$RC" -eq 0 && "$DOC" == *'"servers"'* ]]; echo $?)"
t "the token rides bc_curl's stdin config, never argv" "$([[ "$CFG" == *hcloudtok123* && "$CURL" != *hcloudtok123* ]]; echo $?)"
run_doc doc403 BBV_LOOKUP_CODE=403 'BBV_LOOKUP_ERRBODY={"error":{"code":"forbidden","message":"SECRET-BODY-TEXT"}}'
t "HTTP 403: non-zero, names http=403 and .error.code, never the body's message" "$([[ "$RC" -ne 0 && "$OUT" == *"http=403"* && "$OUT" == *"forbidden"* && "$OUT" != *"SECRET-BODY-TEXT"* ]]; echo $?)"
run_doc docnoarray 'BBV_LOOKUP_BODY={"servers":{}}'
t "HTTP 200 with a non-array servers: non-zero (unreadable is not zero)" "$([[ "$RC" -ne 0 && "$OUT" == *"http=200"* ]]; echo $?)"
run_doc docnotoken HCLOUD_TOKEN=
t "no HCLOUD_TOKEN: non-zero and no API call" "$([[ "$RC" -ne 0 && -z "$CURL" ]]; echo $?)"

echo "bastion_birth_readiness <label> (F1)"
RLIB="${ROOT}/scripts/lib/bastion-birth-readiness.sh"
t "the readiness library exists at scripts/lib/bastion-birth-readiness.sh" "$([[ -s "$RLIB" ]]; echo $?)"
GOOD_CI="$WORK/ci-good.yml"; printf 'runcmd:\n  - echo fresh_boot_ready\n  - echo fresh_boot_not_ready_x\n  - echo cloud_init_complete\n' > "$GOOD_CI"
COMMENT_CI="$WORK/ci-comment.yml"; printf 'runcmd:\n  - echo fresh_boot_ready\n  # fresh_boot_not_ready_x only in a comment\n  - echo cloud_init_complete\n' > "$COMMENT_CI"
RLIB_UNDER_TEST="$RLIB"
run_rd() { # <label> <cloud-init> [VAR=value...] -> RC OUT. Runs under -e -o pipefail, as a workflow step does.
  local label="$1" ci="$2"; shift 2
  RC=0
  OUT="$(env -i PATH="/usr/bin:/bin" HOME="$WORK" BASTION_CLOUD_INIT="$ci" SENTRY_ACTIONS_RO_TOKEN=sntryu_abc123 "$@" \
    bash -eo pipefail -c 'source "$1" || exit 98; bastion_birth_readiness "$2"' _ "$RLIB_UNDER_TEST" "$label" 2>&1)" || RC=$?
}
# rdrow <label> <from> <to> <predicate> <run_rd-args...>: the predicate holds on the real readiness library and fails on the mutant.
rdrow() {
  local label="$1" from="$2" to="$3" pred="$4" before=1 after=1; shift 4
  MUT=$((MUT + 1))
  python3 - "$RLIB" "$WORK/mut$MUT.sh" "$from" "$to" <<'PY4' || { cases=$((cases + 1)); fail "mutation $label did not land"; return; }
import sys
s, d, a, b = sys.argv[1:]
t = open(s).read()
if t.count(a) != 1: sys.exit(1)
open(d, "w").write(t.replace(a, b))
PY4
  run_rd "$@"; "$pred" && before=0
  RLIB_UNDER_TEST="$WORK/mut$MUT.sh" run_rd "$@"; "$pred" && after=0
  RLIB_UNDER_TEST="$RLIB"
  cases=$((cases + 1))
  if [[ "$RC" -eq 98 ]]; then fail "mutant did not load (exit 98): $label"; return; fi
  if [[ "$before" -eq 0 && "$after" -ne 0 ]]; then pass "mutation caught: $label"; else fail "mutation SURVIVED: $label (predicate before=$before after=$after)"; fi
}
# RD_LOADED (harness): a byte-different but behaviour-identical staged copy of the readiness library loads
# and passes, as rdrow stages its mutants; else every rdrow would be "caught" by a library that never ran.
{ cat "$RLIB"; printf '\n# RD_LOADED staged copy\n'; } > "$WORK/rd-loaded.sh"
RLIB_UNDER_TEST="$WORK/rd-loaded.sh" run_rd bastion-host-replace "$GOOD_CI"; RLIB_UNDER_TEST="$RLIB"
if [[ "$RC" -ne 0 || "$OUT" != *"PASSED"* ]]; then
  printf 'test-bastion-boot-verify: FAIL (RD_LOADED: a staged readiness-library copy does not load or pass, rc=%s; every rdrow would be vacuous)\n' "$RC" >&2
  exit 1
fi
run_rd bastion-host-replace "$GOOD_CI"
t "readiness passes on a good emitter and a well-formed token" "$([[ "$RC" -eq 0 && "$OUT" == *"PASSED"* ]]; echo $?)"
run_rd bastion-host-replace "$COMMENT_CI"
t "a literal only in a comment is missing: the replace label is HELD" "$([[ "$RC" -ne 0 && "$OUT" == *"bastion-host-replace is HELD"*"fresh_boot_not_ready_"* ]]; echo $?)"
run_rd bastion-host-create "$COMMENT_CI"
t "the create label says bastion-host-create is HELD" "$([[ "$RC" -ne 0 && "$OUT" == *"bastion-host-create is HELD"* && "$OUT" != *"bastion-host-replace"* ]]; echo $?)"
run_rd bastion-host-replace "$GOOD_CI" SENTRY_ACTIONS_RO_TOKEN=
t "an unbound boot-trail token is HELD" "$([[ "$RC" -ne 0 && "$OUT" == *"bastion-host-replace is HELD: SENTRY_ACTIONS_RO_TOKEN is not bound"* ]]; echo $?)"
run_rd bastion-host-replace "$GOOD_CI" 'SENTRY_ACTIONS_RO_TOKEN=bad token!'
t "a malformed boot-trail token is HELD" "$([[ "$RC" -ne 0 && "$OUT" == *"token-shape check"* ]]; echo $?)"
run_rd bastion-host-replace "$WORK/no-such-ci.yml"
t "an unreadable cloud-init is HELD, never a pass" "$([[ "$RC" -ne 0 && "$OUT" == *"is HELD"* ]]; echo $?)"
run_rd 'x;y' "$GOOD_CI"
t "a malformed label is refused" "$([[ "$RC" -ne 0 ]]; echo $?)"
ONLYCOMMENT_CI="$WORK/ci-onlycomment.yml"; printf '# fresh_boot_ready\n# fresh_boot_not_ready_x\n# cloud_init_complete\n' > "$ONLYCOMMENT_CI"
onlycomment_shape() { [[ "$RC" -ne 0 && "$OUT" == *"::error::bastion-host-replace is HELD: bastion-cloud-init.yml at"*"holds no line outside a comment"* ]]; }
run_rd bastion-host-replace "$ONLYCOMMENT_CI"
t "a comment-only template under set -e -o pipefail is a named HELD, never a silent exit" "$(onlycomment_shape; echo $?)"
rdrow "the comment-only template read back as a bare assignment (dies silently under set -e)" '  if ! body="$(grep -vE '"'"'^[[:space:]]*#'"'"' "$ci")"; then' '  body="$(grep -vE '"'"'^[[:space:]]*#'"'"' "$ci")"; if false; then' onlycomment_shape bastion-host-replace "$ONLYCOMMENT_CI"
cinit_held_shape() { [[ "$RC" -ne 0 && "$OUT" == *"::error::bastion-host-replace is HELD: BASTION_CLOUD_INIT is a test-only override"* && "$OUT" != *"PASSED"* ]]; }
run_rd bastion-host-replace "$GOOD_CI" GITHUB_ACTIONS=true
t "BASTION_CLOUD_INIT set under GITHUB_ACTIONS=true: HELD, even on a good template" "$(cinit_held_shape; echo $?)"
rdrow "the BASTION_CLOUD_INIT guard dropped" '-n "${BASTION_CLOUD_INIT+set}" && "${GITHUB_ACTIONS:-}" == true' '-n "${BASTION_CLOUD_INIT+set}" && "${GITHUB_ACTIONS:-}" == never' cinit_held_shape bastion-host-replace "$GOOD_CI" GITHUB_ACTIONS=true

echo "mutation rows (#12879: the pre-apply id set and comment_result)"
LABEL_ARG=bastion-host-replace PRE_ARG=4242
mrow "the pre-apply exclusion dropped from the lookup" '  if [[ -n "$pre" ]]; then
    _BBV_PRE_PRESENT=' '  if false; then
    _BBV_PRE_PRESENT=' old_untouched_shape preapplyfail 'verdict=not_ready\n' 1 failure
LABEL_ARG=bastion-host-replace PRE_ARG=""
mrow "the pre-id check dropped from _bbv_poweroff (the lowest level)" '  if ! _bbv_preids_ok "$pre"; then
    echo "::error::bastion-boot-verify: the pre-apply id set' '  if false; then
    echo "::error::bastion-boot-verify: the pre-apply id set' refused_shape premissing 'verdict=not_ready\n' 1 success
LABEL_ARG=bastion-host-create PRE_ARG=4242
mrow "the birth's lost-state recovery folded into the replace one" '    bastion-host-create/old_untouched)' '    never/old_untouched)' create_lost_shape precreate 'verdict=not_ready\n' 1 failure
LABEL_ARG=bastion-host-create PRE_ARG=none
mrow "the birth's no-server recovery folded into the replace one" '    bastion-host-create/absent)' '    never/absent)' create_absent_shape noserver 'verdict=not_ready\n' 1 failure 'BBV_LOOKUP_BODY={"servers":[]}'
LABEL_ARG=bastion-host-create PRE_ARG="__unset__"
mrow "the required set dropped from bastion_boot_verify (the 3-argument create form restored)" '  if ! _bbv_preids_ok "$pre"; then
    reason=' '  if [[ $# -ge 4 ]] && ! _bbv_preids_ok "$pre"; then
    reason=' refused_top_shape createnoset 'verdict=ready\n' 0 success
LABEL_ARG="" PRE_ARG=none
# porow <label> <from> <to>: _bbv_poweroff with NO argument refuses on the real library and powers off on the mutant.
porow() {
  local label="$1" from="$2" to="$3" before=1 after=1
  MUT=$((MUT + 1))
  python3 - "$LIB" "$WORK/mut$MUT.sh" "$from" "$to" <<'PY3' || { cases=$((cases + 1)); fail "mutation $label did not land"; return; }
import sys
s, d, a, b = sys.argv[1:]
t = open(s).read()
if t.count(a) != 1: sys.exit(1)
open(d, "w").write(t.replace(a, b))
PY3
  run_po po_before; [[ "$POR" == refused_no_preids && "$CURL" != *POST* ]] && before=0
  LIB_UNDER_TEST="$WORK/mut$MUT.sh" run_po po_after; [[ "$POR" == refused_no_preids && "$CURL" != *POST* ]] && after=0
  LIB_UNDER_TEST="$LIB"
  cases=$((cases + 1))
  if [[ "$RC" -eq 98 ]]; then fail "mutant did not load (exit 98): $label"; return; fi
  if [[ "$before" -eq 0 && "$after" -ne 0 ]]; then pass "mutation caught: $label"; else fail "mutation SURVIVED: $label (predicate before=$before after=$after)"; fi
}
porow "the no-argument _bbv_poweroff form restored (2a behaviour)" '  if ! _bbv_preids_ok "$pre"; then
    echo "::error::bastion-boot-verify: the pre-apply id set' '  if [[ $# -ge 1 ]] && ! _bbv_preids_ok "$pre"; then
    echo "::error::bastion-boot-verify: the pre-apply id set'

echo "test-only seams under GITHUB_ACTIONS=true (Q-R10)"
seam_held_shape() { filed && [[ "$RC" -eq 1 && -z "$RENV" && "$OUT" == *"::error::bastion-host-create is HELD: BASTION_BOOT_TRAIL is a test-only override"* && "$CURL" == *"$POWEROFF"* && "$PO" == powered_off ]]; }
run seamheld 'verdict=ready\n' 0 success GITHUB_ACTIONS=true
t "BASTION_BOOT_TRAIL set under GITHUB_ACTIONS=true: HELD, the override is not run, the host is powered off as not ready" "$(seam_held_shape; echo $?)"
mrow "the BASTION_BOOT_TRAIL guard dropped" '-n "${BASTION_BOOT_TRAIL+set}" && "${GITHUB_ACTIONS:-}" == true' '-n "${BASTION_BOOT_TRAIL+set}" && "${GITHUB_ACTIONS:-}" == never' seam_held_shape seamheld 'verdict=ready\n' 0 success GITHUB_ACTIONS=true
LABEL_ARG=bastion-host-replace PRE_ARG=4343
create_failed_shape() { failed_out && [[ "$SUM" == *"was NOT filed"* ]]; }
mrow "a failed create recorded as posted" '      _bbv_record_comment failed ' '      _bbv_record_comment posted ' create_failed_shape createfailedr 'verdict=not_ready\n' 1 success BBV_GH_RC=1
LABEL_ARG="" PRE_ARG=none
mrow "a hard-coded title instead of the constant" '--title "$BASTION_ALERT_TITLE"' '--title "[alert] synthetic other title"' not_ready_shape notready 'verdict=not_ready\n' 1 success
mrow "the action-required label dropped" '--label action-required ' '' not_ready_shape notready 'verdict=not_ready\n' 1 success
mrow "the comment_target write dropped" "printf 'comment_target=%s\\n' \"\$BASTION_ALERT_TITLE\"" ':' target_shape notready 'verdict=not_ready\n' 1 success
mrow "comment_result written before comment_target" "printf 'comment_target=%s\\n' \"\$BASTION_ALERT_TITLE\" >> \"\$GITHUB_OUTPUT\"
  [[ -z \"\${GITHUB_OUTPUT:-}\" ]] || printf 'comment_result=%s\\n' \"\$1\" >> \"\$GITHUB_OUTPUT\"" "printf 'comment_result=%s\\n' \"\$1\" >> \"\$GITHUB_OUTPUT\"
  [[ -z \"\${GITHUB_OUTPUT:-}\" ]] || printf 'comment_target=%s\\n' \"\$BASTION_ALERT_TITLE\" >> \"\$GITHUB_OUTPUT\"" target_shape notready 'verdict=not_ready\n' 1 success
WARN='|| echo "::warning::bastion-boot-verify: the alert issue was filed but ${meta#--} was not set."'
mrow "a failed edit recorded as a failed create" "$WARN" '|| _bbv_record_comment failed "x"' edit_failed_shape editfailed 'verdict=not_ready\n' 1 success BBV_GH_EDIT_RC=1
mrow "the edits stop after the first failure" "$WARN" '|| { echo "::warning::x"; break; }' edit_failed_shape editfailed 'verdict=not_ready\n' 1 success BBV_GH_EDIT_RC=1
mrow "the create's stderr suppressed" 'url="$(gh issue create' 'url="$(gh 2>/dev/null issue create' stderr_shape notready 'verdict=not_ready\n' 1 success
mrow "an edit's stderr suppressed" '"$meta" >/dev/null' '"$meta" >/dev/null 2>&1' edit_failed_shape editfailed 'verdict=not_ready\n' 1 success BBV_GH_EDIT_RC=1
mrow "the edit's argument unquoted" '"${repo[@]}" "$meta"' '"${repo[@]}" $meta' no_refusal_shape notready 'verdict=not_ready\n' 1 success
mrow "the filing recorded after the first edit" '      _bbv_record_comment posted "- boot-verify: a new issue was filed' '      gh issue edit "$url" "${repo[@]}" --add-label=domain/engineering >/dev/null; _bbv_record_comment posted "- boot-verify: a new issue was filed' recorded_first_shape notready 'verdict=not_ready\n' 1 success
mrow "the priority edit dropped" '"--add-label=priority/p1-high" ' '' edits_shape notready 'verdict=not_ready\n' 1 success
mrow "gh's stderr merged into the issue URL" 'Close when handled.")"; then' 'Close when handled." 2>&1)"; then' edits_shape notready 'verdict=not_ready\n' 1 success
mrow "the epic back in the library's text" 'the alert issue was filed but' 'the issue 9421 alert was filed but' no_epic_shape notready 'verdict=not_ready\n' 1 success
LABEL_ARG=bastion-host-replace PRE_ARG=""
mrow "no alert when the power-off is refused" 'if [[ -n "${GH_TOKEN:-}" ]]; then' 'if [[ -n "${GH_TOKEN:-}" && "$_BBV_POWEROFF" != refused_no_preids ]]; then' refused_shape premissing 'verdict=not_ready\n' 1 success
LABEL_ARG="" PRE_ARG=none

echo "connector guard before poweroff (#13915)"
cg_refused_shape() { filed && [[ "$RC" -eq 1 && "$PO" == refused_connector_guard && "$CURL" != *POST* && "$GATE" == "connector-guard bastion 4242" && "$SUM" == *"REFUSED by the connector guard"* && "$OUT" == *"restore web-2's connector first"*"expected_bastion_server_id=4242"* ]]; }
run cg1 'verdict=not_ready\n' 1 success GITHUB_WORKSPACE="$WS1" BBV_GATE_RC=1
t "lock=1: bastion cannot hold a connector, so connector-guard is skipped and host powers off" "$([[ "$RC" -eq 1 && "$PO" == powered_off && "$CURL" == *"$POWEROFF"* && -z "$GATE" ]]; echo $?)"
run cg2pass 'verdict=not_ready\n' 1 success GITHUB_WORKSPACE="$WS2" BBV_GATE_RC=0
t "lock=2 + guard exit 0: connector-guard runs on server 4242 and poweroff proceeds" "$([[ "$RC" -eq 1 && "$PO" == powered_off && "$CURL" == *"$POWEROFF"* && "$GATE" == "connector-guard bastion 4242" ]]; echo $?)"
run cg2refuse 'verdict=not_ready\n' 1 success GITHUB_WORKSPACE="$WS2" BBV_GATE_RC=1
t "lock=2 + guard exit 1: poweroff is REFUSED (no POST), host left running, alert filed" "$(cg_refused_shape; echo $?)"
t "lock=2 + guard refusal: alert body warns not to power off until web-2 connector is live" "$(body_is "bastion-host-create did not reach ready (connector guard REFUSED power-off — server 4242 was left running: its connector may be the sole live tunnel connector, the bastion's sent ids contradict each other, or the census, an identity or a file the guard needs did not read). Run: $RUNU. Do NOT power off soleur-bastion until web-2's connector is live. On IDENTITY CONTRADICTED, replace neither host. Otherwise replace once it is live. Close when handled."; echo $?)"
t "lock=2 + guard refusal: the recovery line and the summary name the three causes" "$([[ "$(grep -F 'Recovery: connector guard REFUSED' <<<"$OUT")" == *"sole live tunnel connector, the bastion's sent ids contradict each other, or the census, an identity or a file the guard needs did not read"*"On IDENTITY CONTRADICTED, replace neither host. Otherwise fix the read that line names, or restore web-2's connector first (only if it is not running; if it may be, take it to the owner"*"then replace: "* && "$SUM" == *"sole live tunnel connector, the bastion's sent ids contradict each other, or the census, an identity or a file the guard needs did not read"*"Do NOT power it off until web-2's connector is confirmed live"* ]]; echo $?)"
run cgbadlock 'verdict=not_ready\n' 1 success GITHUB_WORKSPACE="$WSBAD" BBV_GATE_RC=0
t "malformed holders lock fails closed as refused_connector_guard (no POST, alert filed)" "$(filed && [[ "$RC" -eq 1 && "$PO" == refused_connector_guard && "$CURL" != *POST* && -z "$GATE" ]]; echo $?)"
run cgnolock 'verdict=not_ready\n' 1 success GITHUB_WORKSPACE="$WSNOLOCK" BBV_GATE_RC=0
t "readable census with missing lock fails closed as refused_connector_guard (no POST, alert filed)" "$(filed && [[ "$RC" -eq 1 && "$PO" == refused_connector_guard && "$CURL" != *POST* && -z "$GATE" && "$OUT" == *"tunnel-connector-holders.lock"* ]]; echo $?)"
run cgnogate 'verdict=not_ready\n' 1 success GITHUB_WORKSPACE="$WSNOGATE" BBV_GATE_RC=0
t "lock=2 with missing gate script fails closed as refused_connector_guard (no POST, alert filed)" "$(filed && [[ "$RC" -eq 1 && "$PO" == refused_connector_guard && "$CURL" != *POST* && "$OUT" == *"bastion-host-replace-gate.sh"* ]]; echo $?)"
run cgmissingcensus 'verdict=not_ready\n' 1 success GITHUB_WORKSPACE="$WORK/no-such-ws" BBV_GATE_RC=0
t "missing census script fails closed as refused_connector_guard (no POST, alert filed)" "$(filed && [[ "$RC" -eq 1 && "$PO" == refused_connector_guard && "$CURL" != *POST* && "$OUT" == *"tunnel-connector-census.sh"* ]]; echo $?)"
CG_NONNUM_RC=0
CG_NONNUM_OUT="$(env -i PATH="$BIN:/usr/bin:/bin" HOME="$WORK" TMPDIR="$TMPDIR" GITHUB_WORKSPACE="$WS2" BBV_LOG="$WORK/cg2refuse" \
  bash -c 'source "$1" || exit 98; _bbv_connector_guard none' _ "$LIB_UNDER_TEST" 2>&1)" || CG_NONNUM_RC=$?
t "non-numeric server id ('none') fails closed in _bbv_connector_guard" "$([[ "$CG_NONNUM_RC" -ne 0 && "$CG_NONNUM_OUT" == *"is not numeric"* ]]; echo $?)"
BBV_WS="$WS2" BBV_GATE_RC=1 run_po cancelcg 4343
t "cancel path (_bbv_poweroff direct): lock=2 + guard refusal returns 1, refused_connector_guard, no POST" "$([[ "$RC" -ne 0 && "$POR" == refused_connector_guard && "$CURL" != *POST* && "$GATE" == "connector-guard bastion 4242" ]]; echo $?)"
BBV_WS="$WS1" BBV_GATE_RC=0
mrow "the summary's advice ignores that the guard passed" 'may still be running. ${_BBV_ADVICE}' 'may still be running. ${_BBV_BY_HAND}' guard_passed_advice poweroff500 'verdict=not_ready\n' 1 success BBV_POWEROFF_CODE=500
mrow "the advice dropped from the action that ended in error" 'ended in error. ${_BBV_ADVICE}' 'ended in error.' advice_action_error actionerror 'verdict=not_ready\n' 1 success BBV_ACTION_STATUS=error
mrow "the advice dropped from the action that did not finish" "(last status '\${status:-unread}'). \${_BBV_ADVICE}" "(last status '\${status:-unread}')." advice_unfinished neverends 'verdict=not_ready\n' 1 success BBV_ACTION_STATUS=running
mrow "the advice dropped from the answer without an action id" 'carried no action id. ${_BBV_ADVICE}' 'carried no action id.' advice_no_action_id noactionid 'verdict=not_ready\n' 1 success 'BBV_POWEROFF_BODY={}'
mrow "the web-2 check reversed in the hand power-off text" 'then confirm that web-2' 'then you need not confirm that web-2' hand_off_log lookup500 'verdict=not_ready\n' 1 failure BBV_LOOKUP_CODE=500
mrow "the connector guard call dropped from _bbv_poweroff" '  if ! _bbv_connector_guard "$_BBV_SERVER_ID"; then' '  if false; then' cg_refused_shape cg2refuse 'verdict=not_ready\n' 1 success GITHUB_WORKSPACE="$WS2" BBV_GATE_RC=1
mrow "the expected >= 2 threshold raised to 3" '  if [[ "$expected" -lt 2 ]]; then' '  if [[ "$expected" -lt 3 ]]; then' cg_refused_shape cg2refuse 'verdict=not_ready\n' 1 success GITHUB_WORKSPACE="$WS2" BBV_GATE_RC=1

echo "connector check after READY (#12868 PR 1)"
# A workspace with two holders whose gate answers `sent-id` from BBV_ID (or the Nth line of it, the last one repeating).
WSCN="$WORK/wscn"; _mkws wscn "tunnel_connector_holders 2"
cat > "$WSCN/tests/scripts/lib/bastion-host-replace-gate.sh" <<'GATE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$BBV_LOG/gate.log"
[[ "$1" == sent-id ]] || exit 2
n="$(grep -c . "$BBV_LOG/gate.log")"; m="$(grep -c . <<<"$BBV_ID")"; l="$(sed -n "$((n < m ? n : m))p" <<<"$BBV_ID")"
[[ "$l" != slow ]] || exec /usr/bin/sleep 5
echo "$l"; [[ "$l" != unread ]]
GATE
CN_S=1790000000 CN_ID=aaaaaaaa-0000-4000-8000-000000000001
cn_e() { printf '{"timestamp":"%s","stage":"%s","host_name":"%s","host_id":"%s","detail":"%s"}' "$(date -ud "@$((CN_S + $1))" +%Y-%m-%dT%H:%M:%S+00:00)" "$2" "${4:-soleur-bastion}" "${5:-4242}" "$3"; }
cn_b() { local IFS=,; printf '{"data":[%s]}' "$*"; }
OKD="verified=10.0.1.12:9443,10.0.1.11:9443 reachable=10.0.1.30:5000 missing=none"
E_OK="$(cn_e 100 tunnel_origin_probe "$OKD")"; B_OK="$(cn_b "$E_OK")"; B_NONE='{"data":[]}'
# cn <case> <events-body, one per line, the last repeating> <ids> [VAR=value...]: RC, OUT, CNR (connector_result), SUM, CURL, GATE, NAPS
CN_SID=4242 CN_PRE=4141 CN_SINCE=$CN_S CN_WS="$WSCN"
cn() {
  local log="$WORK/cn-$1" ev="$2" ids="$3"; shift 3
  rm -rf "$log"; mkdir -p "$log"; : > "$log/curl.log"; : > "$log/curl.cfg"; : > "$log/gh.log"; : > "$log/gate.log"; : > "$log/naps"; : > "$log/out"; : > "$log/sum"
  RC=0
  OUT="$(env -i PATH="$BIN:/usr/bin:/bin" HOME="$WORK" TMPDIR="$TMPDIR" GITHUB_WORKSPACE="$CN_WS" BBV_LOG="$log" BBV_EVENTS="$ev" BBV_ID="$ids" HCLOUD_TOKEN=hcloudtok123 \
    SENTRY_ACTIONS_RO_TOKEN=sentrytok123 GH_TOKEN=ghtok GITHUB_OUTPUT="$log/out" GITHUB_STEP_SUMMARY="$log/sum" "$@" \
    bash -c 'set -uo pipefail; source "$1" || exit 98; _BBV_CN_POLL_S="${BBV_POLL:-$_BBV_CN_POLL_S}"; _BBV_CN_ID_S="${BBV_ID_S:-$_BBV_CN_ID_S}"; bastion_connector_verify "$2" "$3" "$4"' _ "$LIB_UNDER_TEST" "$CN_SINCE" "$CN_SID" "$CN_PRE" 2>&1)" || RC=$?
  CURL="$(cat "$log/curl.log")"; GH="$(cat "$log/gh.log")"; GATE="$(cat "$log/gate.log")"; SUM="$(cat "$log/sum")"; NAPS="$(paste -sd, "$log/naps")"
  CNR="$(sed -n 's/^connector_result=//p' "$log/out")"
}
cn_reads() { grep -c 'de.sentry.io' <<<"$CURL"; }
# cn_is <result> <event reads> <naps> <text>: the whole outcome. Never a power-off, never an issue; a red outcome says so.
cn_is() {
  local rc=1; [[ "$1" != proven && "$1" != not_a_holder ]] || rc=0
  [[ "$RC" -eq "$rc" && "$CNR" == "$1" && "$(cn_reads)" -eq "$2" && "$NAPS" == "$3" && "$OUT" == *"$4"* && "$CURL" != *POST* && -z "$GH" && "$(grep -c . <<<"$SUM")" -eq 1 ]] \
    && [[ "$rc" -eq 0 || ( "$SUM" == *"NOT PROVEN"*"READY and running"*"$4"*"Nothing was powered off"* && "$OUT" == *"host READY and running, connector not proven"*"Powering the bastion off to pass the guard"*"owner's typed go"* ) ]]
}
ID1="$CN_ID $((CN_S + 110))"; POLL="15,15,15,15,15,15"
cn_ok() { cn ok "$B_OK" "$ID1"; cn_is proven 2 30 "connector aaaaaaaa, $OKD" && [[ "$GATE" == $'sent-id 4242\nsent-id 4242' && "$OUT$SUM" != *"$CN_ID"* && "$SUM" == *PROVEN*"$OKD"* ]] && grep -q sentrytok123 "$WORK/cn-ok/curl.cfg" && ! grep -q hcloudtok123 "$WORK/cn-ok/curl.cfg" && grep -q -- '--max-time 15 ' "$WORK/cn-ok/curl.argv" && ! grep -q -- '--retry' "$WORK/cn-ok/curl.argv"; }
cn_ok; t "connector: a full probe and a sent id, read twice 30 s apart: proven, the origins named, only 8 characters of the id printed" $?
t "connector: the events query names the project, the six stages, the host name and the server id" "$([[ "$CURL" == *"project%3Aweb-platform%20stage%3A%5Btunnel_origin_probe%2Ctunnel_connector_install%2Ctunnel_connector_probe%2Ctunnel_connector_start%2Ctunnel_connector_degraded%2Ctunnel_connector_id%5D%20host_name%3Asoleur-bastion%20host_id%3A4242&statsPeriod=2h&dataset=errors&per_page=100&sort=-timestamp&field=timestamp&field=stage&field=host_name&field=host_id&field=detail"* ]]; echo $?)"
cn two "$(cn_b "$E_OK" "$E_OK")" "$ID1"; t "connector: the probe event sent twice (the sender retries) is still proven" "$(cn_is proven 2 30 aaaaaaaa; echo $?)"
cn late "$B_NONE"$'\n'"$B_NONE"$'\n'"$B_OK" "$ID1"; t "connector: events that arrive late are waited for" "$(cn_is proven 4 15,15,30 aaaaaaaa; echo $?)"
cn idlate "$B_OK" $'none\n'"$ID1"; t "connector: an id that arrives late is waited for" "$(cn_is proven 3 15,30 aaaaaaaa; echo $?)"
# Each stage with a detail its sender really prints: cloud-init sends systemctl's own text for _start.
for s in "install|why=sha256|why=sha256" "probe|why=unreachable 10.0.1.12:9443 10.0.1.11:9443|why=unreachable 10.0.1.12:9443 10.0.1.11:9443" \
  "start|Job for soleur-cloudflared.service failed.|no why= in its detail" \
  "degraded|verified=10.0.1.12:9443 reachable=10.0.1.12:22 missing=10.0.1.11:9443,10.0.1.30:5000|verified=10.0.1.12:9443 reachable=10.0.1.12:22 missing=10.0.1.11:9443,10.0.1.30:5000"; do
  IFS='|' read -r s sd sw <<<"$s"
  cn "bad-$s" "$(cn_b "$E_OK" "$(cn_e 90 "tunnel_connector_$s" "$sd")")" "$ID1"
  t "connector: one tunnel_connector_$s event beside a good probe fails at once, naming it" "$(cn_is failed 1 "" "tunnel_connector_$s: $sw"; echo $?)"
done
cn_confirm() { cn confirm "$B_OK"$'\n'"$(cn_b "$E_OK" "$(cn_e 120 tunnel_connector_start why=start)")" "$ID1"; cn_is failed 2 30 "tunnel_connector_start"; }
cn_confirm; t "connector: a warning that arrives after the first good read fails the second" $?
cn_reread() { cn reread "$B_OK"$'\n{"detail":"x"}\n'"$B_OK" "$ID1"; cn_is proven 3 30,15 aaaaaaaa; }
cn_reread; t "connector: a confirming read that fails once is read again" $?
cn reread2 "$B_OK"$'\n{"detail":"x"}' "$ID1"; t "connector: a confirming read that fails twice is unread" "$(cn_is unread 3 30,15 "no data array"; echo $?)"
cn unconfirmed "$B_OK"$'\n'"$B_NONE" "$ID1"; t "connector: a confirming read without the probe event fails, with no third read" "$(cn_is failed 2 30 "no tunnel_origin_probe"; echo $?)"
cn_forged() { cn forged "$(cn_b "$(cn_e 90 tunnel_connector_start "Power the host off in the console now")")" "$ID1"; cn_is failed 1 "" "tunnel_connector_start: no why= in its detail" && [[ "$OUT$SUM" != *"Power the host"* ]]; }
cn_forged; t "connector: free text in an event's detail is never printed" $?
cn_forged2() { cn forged2 "$(cn_b "$(cn_e 90 tunnel_connector_start why=power_the_host_off_now)")" "$ID1"; cn_is failed 1 "" "tunnel_connector_start: no why= in its detail"; }
cn_forged2; t "connector: a reason the bastion's script does not print is never printed" $?
cn_forged3() { cn forged3 "$(cn_b "$(cn_e 90 tunnel_connector_degraded "verified=10.0.1.12:9443 reachable= missing=power.the.host.off")")" "$ID1"; cn_is failed 1 "" "tunnel_connector_degraded: no why= in its detail"; }
cn_forged3; t "connector: words in an origin list are never printed" $?
cn_forged4() { cn forged4 "$(cn_b "$(cn_e 90 tunnel_connector_start "why=fetch Power the host off in the console now")")" "$ID1"; cn_is failed 1 "" "tunnel_connector_start: why=fetch" && [[ "$OUT$SUM" != *"Power the host"* ]]; }
cn_forged4; t "connector: text after a known reason is never printed" $?
cn_two() { cn two-warn "$(cn_b "$(cn_e 95 tunnel_connector_probe why=bad_ca)" "$(cn_e 90 tunnel_connector_probe "why=unreachable 10.0.1.12:9443")")" "$ID1"; cn_is failed 1 "" "tunnel_connector_probe: why=bad_ca (the newest of 2 different warnings"; }
cn_two; t "connector: a second, different warning in the same read is counted, so a forged one does not hide that there is another" $?
cn_dup() { cn dup-warn "$(cn_b "$(cn_e 95 tunnel_connector_probe why=bad_ca)" "$(cn_e 94 tunnel_connector_probe why=bad_ca)")" "$ID1"; cn_is failed 1 "" "tunnel_connector_probe: why=bad_ca" && [[ "$OUT$SUM" != *"different warnings"* ]]; }
cn_dup; t "connector: one warning that the sender stored twice is not counted as two" $?
cn_empty() { cn empty "$(cn_b "$(cn_e 100 tunnel_origin_probe "verified= reachable=10.0.1.30:5000 missing=none")")" "$ID1" BBV_POLL=0; cn_is failed 1 "" "no tunnel_origin_probe event yet"; }
cn_empty; t "connector: a probe event that verified no origin is no proof" $?
reasons_ok() { # every why= the script can print is one the check prints, and the reverse
  diff <(grep -oE 'why=[a-z][a-z0-9_]*' "$REPO_CONN" | sort -u) <(sed -nE 's/.*why=\(([a-z0-9_|]+)\).*/\1/p' "$LIB" | tr '|' '\n' | sed 's/^/why=/' | sort -u)
}
REPO_CONN="$(cd "$(dirname "$LIB")/../.." && pwd)/apps/web-platform/infra/bastion-connector.sh"
reasons_ok; t "connector: the check knows exactly the reasons bastion-connector.sh prints" $?
cn_noprobe() { cn noprobe "$B_NONE" "$ID1"; cn_is failed 7 "$POLL" "no tunnel_origin_probe event yet"; }
cn_noprobe; t "connector: no probe event in the whole poll fails, and never passes on the id alone" $?
cn_limit() { cn limit "$B_NONE" "$ID1" BBV_POLL=0; cn_is failed 1 "" "no tunnel_origin_probe event yet"; }
cn_limit; t "connector: no read starts after the poll limit" $?
cn_noid() { cn noid "$B_OK" none; cn_is failed 7 "$POLL" "no connector id sent yet"; }
cn_noid; t "connector: no sent id in the whole poll fails" $?
cn_missing() { cn missing "$(cn_b "$(cn_e 100 tunnel_origin_probe "verified=10.0.1.12:9443 reachable= missing=10.0.1.11:9443")")" "$ID1"; cn_is failed 7 "$POLL" "no tunnel_origin_probe"; }
cn_missing; t "connector: a probe event that misses an origin is not a pass" $?
cn_warn() { cn warn "$(cn_b "$E_OK" "$(cn_e 110 tunnel_connector_id why=no_id)")" "$ID1"; cn_is failed 7 "$POLL" "last tunnel_connector_id warning"; }
cn_warn; t "connector: an id warning with no id sent after it fails" $?
cn warnold "$(cn_b "$E_OK" "$(cn_e 109 tunnel_connector_id why=no_id)")" "$ID1"; t "connector: an id sent one second after the id warning is a pass" "$(cn_is proven 2 30 aaaaaaaa; echo $?)"
cn_oldid() { cn oldid "$B_OK" "$CN_ID $((CN_S - 1))"; cn_is failed 7 "$POLL" "after the run anchor"; }
cn_oldid; t "connector: an id sent before the run anchor is not this boot's" $?
cn_other() { cn other "$(cn_b "$(cn_e 100 tunnel_origin_probe "$OKD" soleur-bastion 4141)" "$(cn_e 100 tunnel_origin_probe "$OKD" soleur-web-2)" "$(cn_e -1 tunnel_origin_probe "$OKD")")" "$ID1"; cn_is failed 7 "$POLL" "no tunnel_origin_probe"; }
cn_other; t "connector: another server's, another host name's and an earlier probe event never count" $?
cn_full() { cn full "$(jq -nc --argjson e "$E_OK" '{data: [range(100) | $e]}')" "$ID1"; cn_is unread 7 "$POLL" "a full page of events"; }
cn_full; t "connector: a full page is unread, never a pass" $?
cn_null() { cn null "$(cn_b "$E_OK" "$(cn_e 90 tunnel_connector_start x | jq -c '.host_id = null')")" "$ID1"; cn_is unread 7 "$POLL" "lacks a column"; }
cn_null; t "connector: an event without its host_id is unread, never skipped" $?
cn err '{"detail":"x"}' "$ID1" BBV_EVENTS_CODE=500; t "connector: HTTP 500 on the events is unread" "$(cn_is unread 7 "$POLL" "did not read (HTTP 500"; echo $?)"
cn noarr '{"detail":"x"}' "$ID1"; t "connector: a 200 without a data array is unread" "$(cn_is unread 7 "$POLL" "no data array"; echo $?)"
cn blip "$B_NONE" "$ID1" BBV_EVENTS_CODE=503 BBV_EVENTS_OK_FROM=2 BBV_EVENTS2="$B_OK"; t "connector: one failed events read is read again" "$(cn_is proven 3 15,30 aaaaaaaa; echo $?)"
cn_idun() { cn idun "$B_OK" unread; cn_is unread 7 "$POLL" "the connector id did not read"; }
cn_idun; t "connector: an identity read that fails is unread" $?
cn_idslow() { cn idslow "$B_OK" slow BBV_POLL=0 BBV_ID_S=1; cn_is unread 1 "" "the connector id read passed 1 s"; }
cn_idslow; t "connector: an identity read that hangs is cut off, and says so" $?
cn idbad "$B_OK" "aaaaaaaa $((CN_S + 110))"; t "connector: a malformed id is unread" "$(cn_is unread 7 "$POLL" "did not parse"; echo $?)"
cn idnt "$B_OK" "$CN_ID -"; t "connector: an id without its time is unread" "$(cn_is unread 7 "$POLL" "did not parse"; echo $?)"
CN_WS="$WS1"; cn one "$B_OK" "$ID1"; t "connector: one committed holder: not_a_holder, green, nothing read" "$([[ "$RC" -eq 0 && "$CNR" == not_a_holder && -z "$CURL" && -z "$GATE" ]]; echo $?)"
for w in "$WSBAD" "$WSNOLOCK" "$WORK/no-such-ws"; do CN_WS="$w"; cn "lock-${w##*/}" "$B_OK" "$ID1"; t "connector: an unreadable holders lock (${w##*/}) is unread, nothing else is read" "$(cn_is unread 0 "" "holders.lock did not read"; echo $?)"; done
CN_WS="$WSCN"
CN_SID=unread; cn sid "$B_OK" "$ID1"; t "connector: an unread server id is looked up again, outside the pre-apply set" "$(cn_is proven 2 30 "server 4242" && [[ "$CURL" == *"servers?name=soleur-bastion"* ]]; echo $?)"
cn_sidbad() { CN_SID=unread cn sidbad "$B_OK" "$ID1" BBV_LOOKUP_CODE=500; cn_is unread 0 "" "server's id did not read"; }
cn_sidbad; t "connector: a server id that does not read again is unread, never bound by the host name" $?
CN_PRE=4242; cn sidpre "$B_OK" "$ID1"; t "connector: the pre-apply server is never taken for the new one" "$(cn_is unread 0 "" "server's id did not read"; echo $?)"
CN_PRE=""; cn nopre "$B_OK" "$ID1"; t "connector: an unread server id without the pre-apply set is unread, no lookup" "$(cn_is unread 0 "" "server's id did not read" && [[ -z "$CURL" ]]; echo $?)"
CN_SID=4242 CN_PRE=4141 CN_SINCE=""; cn noanchor "$B_OK" "$ID1"; t "connector: a missing run anchor is unread" "$(cn_is unread 0 "" "run anchor"; echo $?)"
CN_SINCE=$CN_S
t "connector: the tokens never reach a printed line" "$([[ "$OUT$SUM" != *sentrytok123* && "$OUT$SUM" != *hcloudtok123* ]]; echo $?)"
# cnmut <label> <from> <to> <row-fn>: the row holds on the library and fails on the mutant, which still loads.
cnmut() {
  local f="$WORK/cnmut$cases.sh" a b; cases=$((cases + 1))
  if ! python3 -I - "$LIB" "$f" "$2" "$3" <<'PY' || ! bash -n "$f"; then fail "connector mutation did not land: $1"; return; fi
import sys
s, d, a, b = sys.argv[1:]; t = open(s).read()
sys.exit("anchor found %d times" % t.count(a)) if t.count(a) != 1 else open(d, "w").write(t.replace(a, b))
PY
  "$4"; a=$?; LIB_UNDER_TEST="$f"; "$4"; b=$?; LIB_UNDER_TEST="$LIB"
  if [[ "$a" -eq 0 && "$b" -ne 0 && "$RC" -ne 98 ]]; then pass "connector mutation caught: $1"; else fail "connector mutation SURVIVED: $1 (library=$a mutant=$b rc=$RC)" "$OUT"; fi
}
cnmut "a warning beside a good probe ignored" 'if $bad != null then' 'if false then' cn_confirm
cnmut "one good read taken as proof" '        [[ "$passed" -eq 0 ]] || break' '        break' cn_confirm
cnmut "the server id not checked on the rows" '(.host_id | tostring) == $sid and t >= $since' 't >= $since' cn_other
cnmut "the run anchor not checked on the rows" '(.host_id | tostring) == $sid and t >= $since' '(.host_id | tostring) == $sid' cn_other
cnmut "the host name not checked on the rows" 'select(.host_name == "soleur-bastion" and ' 'select(' cn_other
cnmut "a probe that misses an origin accepted" 'test(" missing=none$")' 'test(" missing=")' cn_missing
cnmut "a full page accepted" 'if (.data | length) >= 100 then' 'if false then' cn_full
cnmut "a row without a column skipped" '| any(. == null) then' '| false then' cn_null
cnmut "an id as old as the id warning accepted" 'at <= warn' 'at < warn' cn_warn
cnmut "an id from before the anchor accepted" 'at < since || ' '' cn_oldid
cnmut "no sent id accepted" 'if [[ "$out" == none ]]; then _BBV_CN_STATE=pending' 'if [[ "$out" == none ]]; then _BBV_CN_STATE=proven' cn_noid
cnmut "no probe event accepted" 'else "pending 0 no' 'else "ok 0 no' cn_noprobe
cnmut "a failed identity read taken as none" '"$gate" sent-id "$sid")" || rc=$?' '"$gate" sent-id "$sid")" || out=none' cn_idun
cnmut "a confirming read that failed ends the check" 'then [[ "$_BBV_CN_STATE" == unread ]] || break' 'then break' cn_reread
cnmut "the poll limit ignored" 'elif ((SECONDS - t0 >= _BBV_CN_POLL_S)); then break; fi' 'fi' cn_limit
cnmut "another credential sent to Sentry" 'bastion-boot-verify '\''Authorization:Bearer :SENTRY_ACTIONS_RO_TOKEN'\'' -- -sS --max-time "$_BBV_CN_EVENTS_S"' 'bastion-boot-verify '\''Authorization:Bearer :HCLOUD_TOKEN'\'' -- -sS --max-time "$_BBV_CN_EVENTS_S"' cn_ok
cnmut "a repeated warning counted as two" '| unique | length' '| length' cn_dup
cnmut "any lowercase reason printed" 'id_send_failed)(?!' 'id_send_failed|[a-z_]+)(?!' cn_forged2
cnmut "text after a known reason printed" '( [0-9.:]+)*)").x)' '.*)").x)' cn_forged4
cnmut "the id read without a time limit" 'timeout "$_BBV_CN_ID_S" ' '' cn_idslow
cnmut "a retry that puts a failed body before the good one" '--max-time "$_BBV_CN_EVENTS_S" -w' '--max-time "$_BBV_CN_EVENTS_S" --retry 1 -w' cn_ok
cnmut "words in an origin list printed" 'missing=(none|[0-9.:,]+)' 'missing=[0-9a-z.:,]+' cn_forged3
cnmut "an event's free text printed" '// "no why= in its detail, so read the boot trail"' '// $d' cn_forged
cnmut "the check bound by nothing when the server id is unread" '_bbv_lookup "$pre" && sid="$_BBV_SERVER_ID"; }; then' 'sid=4242; }; then' cn_sidbad
cnmut "an unproven connector returned as success" $'was powered off."\n  return 1\n}\n_bbv_cn_record' $'was powered off."\n  return 0\n}\n_bbv_cn_record' cn_noid

echo
MIN_CASES=266  # measured 2026-12-29 (#12868 PR 1: 193 -> 266, the connector check after READY and its 25 mutants); (#13918: 181 -> 193, the hand power-off texts before and after the guard, and the causes of a guard refusal); 2026-12-16 (#13915: 169 -> 181, +10 behavioral + 2 mutation rows for _bbv_connector_guard; earlier #13127: 105 -> 169)
if [[ "$cases" -lt "$MIN_CASES" ]]; then printf 'test-bastion-boot-verify: FAIL (only %d assertions ran; floor %d)\n' "$cases" "$MIN_CASES" >&2; exit 1; fi
if [[ $((passes + fails)) -ne "$cases" ]]; then printf 'test-bastion-boot-verify: FAIL (accounting: passes+fails=%d != cases=%d)\n' "$((passes + fails))" "$cases" >&2; exit 1; fi
if [[ "$fails" -gt 0 ]]; then printf 'test-bastion-boot-verify: FAIL (%d of %d assertions failed)\n' "$fails" "$cases" >&2; exit 1; fi
printf 'test-bastion-boot-verify: PASS (%d assertions, 0 failed)\n' "$cases"
