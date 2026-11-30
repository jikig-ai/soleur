#!/usr/bin/env bash
# Verdict matrix for inngest-cli-live-version-12787.sh (#12787). Every row is synthetic
# (cq-test-fixtures-synthesized-only); the query is a stub behind INNGEST_SERVING_QUERY_BIN.
# The probe is notify-only: 5, 2 or 3 (78 under xtrace), never 0 or 1, because 0 would close
# the live-flip tracker. The second half runs mutated copies and requires each to change a verdict.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SUT="$HERE/inngest-cli-live-version-12787.sh"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

PASS_N=0; FAIL_N=0
pass() { PASS_N=$((PASS_N + 1)); printf 'PASS  %s\n' "$1"; }
fail() { FAIL_N=$((FAIL_N + 1)); printf 'FAIL  %s\n' "$1"; }

NOW=1796040000                      # fixed clock
at() { date -u -d "@$((NOW - $1))" '+%Y-%m-%d %H:%M:%S'; }   # at <seconds ago>

msg() { # msg <cli_version> [server_active] [host_role]
  printf 'SOLEUR_INNGEST_SERVER_PROBE http_code=200 server_active=%s cli_version=%s cutover_flag=done probe_schema=10 host_role=%s data_luks=crypto_LUKS zz_extra=1' \
    "${2:-active}" "$1" "${3:-dedicated}"
}
row() { # row <seconds ago> <message> [host] [host_name] [emitter]
  jq -cn --arg dt "$(at "$1")" --arg m "$2" --arg h "${3:-soleur-inngest}" --arg hn "${4:-soleur-inngest-prd}" \
    --arg id "${5:-inngest-server-probe}" \
    '{dt:$dt, raw: ({host:$h, host_name:$hn, SYSLOG_IDENTIFIER:$id, message:$m} | tojson)}'
}
tf() { printf 'locals {\n%b}\n' "$1" > "$TMP/pin.tf"; }
PIN_NEW='  inngest_cli_version = "v1.53.0"\n'
PIN_OLD='  inngest_cli_version = "v1.45.1"\n'

cat > "$TMP/query.sh" <<'Q'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$FT_ARGS"
cat "$FT_FIXTURE"
exit "${FT_RC:-0}"
Q
chmod +x "$TMP/query.sh"

RC=0; OUT=""
run() { # run <fixture file> [extra env...]; env -i because the sweeper runs probes that way
  local fx="$1"; shift
  RC=0
  OUT="$(env -i PATH="$PATH" HOME="$TMP" \
    BETTERSTACK_QUERY_HOST=h BETTERSTACK_QUERY_USERNAME=u BETTERSTACK_QUERY_PASSWORD=SECRETPW \
    INNGEST_SERVING_QUERY_BIN="$TMP/query.sh" FT_FIXTURE="$fx" FT_ARGS="$TMP/args" \
    INNGEST_PIN_TF="$TMP/pin.tf" FOLLOWTHROUGH_NOW="$NOW" \
    INNGEST_PROBE_ROW_LIB="$ROOT/scripts/lib/inngest-probe-row.sh" "$@" \
    bash "$SUT" 2>&1)" || RC=$?
}
expect() { # expect <name> <rc> <substring>
  if [[ "$RC" -eq "$2" && "$OUT" == *"$3"* ]]; then pass "$1"; else fail "$1 -- rc=$RC (want $2, '$3') out=$OUT"; fi
}
fx() { cat > "$TMP/f"; }

LIVE="$(msg 1.53.0-anyhash)"; OLD="$(msg 1.45.1-9059f14a7)"

tf "$PIN_NEW"
row 600 "$LIVE" | fx;                                  run "$TMP/f"; expect "target row and target pin => 5" 5 "ACTION REQUIRED"
row 600 "$(msg 1.53.0)" | fx;                          run "$TMP/f"; expect "bare version without a hash => 5" 5 "ACTION REQUIRED"
{ row 600 "$OLD"; row 7200 "$LIVE"; } | fx;            run "$TMP/f"; expect "1: newest old, older target => 2" 2 "reason=not_live"
{ row 600 "$LIVE"; row 7200 "$OLD"; } | fx;            run "$TMP/f"; expect "2a: newest target, delivered first => 5" 5 "ACTION REQUIRED"
{ row 7200 "$OLD"; row 600 "$LIVE"; } | fx;            run "$TMP/f"; expect "2b: same rows reversed => 5" 5 "ACTION REQUIRED"
{ row 300 "$LIVE" web-1 web-1; row 600 "$OLD"; } | fx; run "$TMP/f"; expect "3a: other host at the target => 2" 2 "reason=not_live"
{ row 300 "$LIVE" soleur-inngest web-1; row 600 "$OLD"; } | fx
run "$TMP/f"; expect "3b: host matches, host_name differs => 2" 2 "reason=not_live"
{ row 300 "$LIVE" web-1 soleur-inngest-prd; row 600 "$OLD"; } | fx
run "$TMP/f"; expect "3c: host_name matches, host differs => 2" 2 "reason=not_live"
{ row 300 "$(msg 1.53.0-x active web)"; row 600 "$OLD"; } | fx
run "$TMP/f"; expect "3d: role web under the dedicated host pair => 2" 2 "reason=not_live"
{ row 300 "$LIVE" soleur-inngest soleur-inngest-prd doppler; row 600 "$OLD"; } | fx
run "$TMP/f"; expect "3e: event-log emitter => 2" 2 "reason=not_live"
row 600 "$(msg unknown)" | fx;                         run "$TMP/f"; expect "4a: cli_version=unknown => 3" 3 "reason=version_unreadable"
row 600 "SOLEUR_INNGEST_SERVER_PROBE server_active=active host_role=dedicated" | fx
run "$TMP/f"; expect "4b: no cli_version field => 3" 3 "reason=version_unreadable"
row 600 "$(msg 1.53.01-x)" | fx;                       run "$TMP/f"; expect "5a: 1.53.01 => 2" 2 "reason=not_live"
row 600 "$(msg 1x53.0)" | fx;                          run "$TMP/f"; expect "5b: dot is literal => 2" 2 "reason=not_live"
row 600 "$(msg 11.53.0)" | fx;                         run "$TMP/f"; expect "5c: leading digit => 2" 2 "reason=not_live"
row 600 "$LIVE" | fx;                                  run "$TMP/f" FT_RC=7; expect "6a: query fails => 3" 3 "reason=query_failed"
: | fx;                                                run "$TMP/f"; expect "6b: zero rows => 3" 3 "reason=channel_dark"
row 600 "$LIVE" | fx;                                  run "$TMP/f" BETTERSTACK_QUERY_PASSWORD=; expect "6c: missing credential => 3" 3 "reason=credentials_unprovisioned"
row 10801 "$LIVE" | fx;                                run "$TMP/f"; expect "7a: newest row 3 h + 1 s old => 3" 3 "reason=stale_row"
row 10800 "$LIVE" | fx;                                run "$TMP/f"; expect "7b: newest row exactly 3 h old => 5" 5 "ACTION REQUIRED"
row -7200 "$LIVE" | fx;                                run "$TMP/f"; expect "7c: row dated in the future => 3" 3 "reason=stale_row"
row 600 "$(msg 1.53.0-x failed)" | fx;                 run "$TMP/f"; expect "7d: target but server failed => 2" 2 "reason=not_active"
{ row 300 "$(msg 1.53.0-x failed)"; row 600 "$LIVE"; } | fx
run "$TMP/f"; expect "7e: server state read from the newest row => 2" 2 "reason=not_active"
row 600 "$LIVE" | fx
tf "$PIN_OLD";                                         run "$TMP/f"; expect "8a: live target, pin old => 2" 2 "reason=pin_differs"
row 600 "$OLD" | fx;                                   run "$TMP/f"; expect "8b: pin and host both old => 2, not 5" 2 "reason=not_live"
row 600 "$LIVE" | fx
tf "  # inngest_cli_version = \"v1.53.0\"\n";          run "$TMP/f"; expect "9a: pin commented out => 3" 3 "reason=pin_unreadable"
tf "$PIN_NEW$PIN_OLD";                                 run "$TMP/f"; expect "9b: two active assignments => 3" 3 "reason=pin_unreadable"
rm -f "$TMP/pin.tf";                                   run "$TMP/f"; expect "9c: pin file missing => 3" 3 "reason=pin_unreadable"
tf "  x_inngest_cli_version = \"v1.53.0\"\n";          run "$TMP/f"; expect "9d: longer name is not the pin => 3" 3 "reason=pin_unreadable"
tf "  inngest_cli_version = \"v1.53.0\" # note\n";     run "$TMP/f"; expect "9e: trailing comment keeps the pin => 5" 5 "ACTION REQUIRED"
tf "$PIN_NEW"
printf '%s\n' "$(row 600 "$LIVE")" 'not json' | fx;    run "$TMP/f"; expect "11a: undecodable line => 3" 3 "reason=reader_untrusted"
printf '%s\n' "$(row 600 "$LIVE")" '{"exception":"Code: 395"}' | fx
run "$TMP/f"; expect "11b: exception object => 3" 3 "reason=reader_untrusted"
printf '%s\n' '{"dt":"soon","raw":"{}"}' | fx;         run "$TMP/f"; expect "11c: no matching row => 3" 3 "reason=channel_dark"
row 600 "$LIVE" | sed 's/"dt":"[^"]*"/"dt":"soon"/' | fx; run "$TMP/f"; expect "11d: unparseable dt => 3" 3 "reason=stale_row"
row 600 "$LIVE" | fx;                                  run "$TMP/f" INNGEST_PROBE_ROW_LIB=/dev/null; expect "12: selector lib defines nothing => 3" 3 "reason=selector_unavailable"

# Output is posted publicly by the sweeper: no credential and no raw row may appear.
row 600 "$LIVE" | fx; run "$TMP/f"
if [[ "$OUT" != *SECRETPW* && "$OUT" != *SOLEUR_INNGEST_SERVER_PROBE\ http* ]]; then pass "output carries no credential and no raw row"; else fail "output leaks: $OUT"; fi
grep -q -- '--grep SOLEUR_INNGEST_SERVER_PROBE' "$TMP/args" && ! grep -q -- '--no-archive' "$TMP/args" \
  && pass "query greps the marker and reads the archive" || fail "query args: $(cat "$TMP/args")"
rc=0; env -i PATH="$PATH" BETTERSTACK_QUERY_PASSWORD=SECRETPW bash -x "$SUT" >/dev/null 2>&1 || rc=$?
[[ "$rc" -eq 78 ]] && pass "xtrace with a credential => 78" || fail "xtrace rc=$rc"
# The committed pin file parses today: a healthy row yields 2 (pin not bumped yet) or 5, never 3.
row 600 "$LIVE" | fx; run "$TMP/f" INNGEST_PIN_TF="$ROOT/apps/web-platform/infra/inngest.tf"
[[ "$RC" -eq 2 || "$RC" -eq 5 ]] && pass "the committed inngest.tf has one readable pin" || fail "committed pin: rc=$RC $OUT"

# --- mutation half: each edit must move the named case off its verdict -----------------------
REAL_SUT="$SUT"
mutant() { # mutant <name> <old text> <new text> <exact wrong rc>; an exact rc so a broken copy is not a kill
  local name="$1" old="$2" new="$3" wrong="$4"
  if ! python3 -I - "$REAL_SUT" "$TMP/mut.sh" "$old" "$new" <<'PY'
import sys
src = open(sys.argv[1]).read()
if src.count(sys.argv[3]) != 1:
    sys.exit(1)
open(sys.argv[2], "w").write(src.replace(sys.argv[3], sys.argv[4]))
PY
  then fail "mutant '$name': anchor not found exactly once"; return; fi
  SUT="$TMP/mut.sh"; run "$TMP/f"; SUT="$REAL_SUT"
  if [[ "$RC" -eq "$wrong" ]]; then pass "mutant changes the verdict: $name"; else fail "mutant not seen: $name (rc=$RC, want $wrong)"; fi
}
tf "$PIN_NEW"
{ row 7200 "$OLD"; row 600 "$LIVE"; } | fx;            mutant "oldest row instead of newest" 'sort_by(.dt) | last' 'sort_by(.dt) | first' 2
{ row 600 "$LIVE"; row 7200 "$OLD"; } | fx;            mutant "position instead of dt" 'sort_by(.dt) | last' 'last' 2
{ row 300 "$LIVE" web-1 soleur-inngest-prd; row 600 "$OLD"; } | fx
mutant "host pin dropped" '.host == $h and' '' 5
{ row 300 "$LIVE" soleur-inngest web-1; row 600 "$OLD"; } | fx
mutant "host_name pin dropped" '.host_name == $hn' 'true' 5
{ row 300 "$(msg 1.53.0-x active web)"; row 600 "$OLD"; } | fx
mutant "role pin dropped" 'host_role=dedicated( |$)' 'host_role=' 5
row 600 "$(msg 1.53.01-x)" | fx;                       mutant "version boundary dropped" '(-[A-Za-z0-9._+-]+)?$' '' 5
row 10801 "$LIVE" | fx;                                mutant "freshness limit widened" 'MAX_AGE_S=10800' 'MAX_AGE_S=99999' 5
row 600 "$(msg 1.53.0-x failed)" | fx;                 mutant "server state ignored" '[ "$active" = "active" ] ||' 'true ||' 5
row 600 "$OLD" | fx; tf "$PIN_OLD";                    mutant "target moves with the pin" 'TARGET="1.53.0"' 'TARGET="1.45.1"' 5
row 600 "$LIVE" | fx; tf "$PIN_NEW";                   mutant "notify exit becomes 0" 'exit 5' 'exit 0' 0

# No path of the probe may exit 0 or 1 (0 closes the tracker, 1 reports a failure).
if grep -nE '^[^#]*\bexit (0|1)([^0-9]|$)' "$REAL_SUT"; then fail "probe has an exit 0 or 1"; else pass "no exit 0 or exit 1 in the probe"; fi

printf '\ninngest-cli-live-version-12787.test.sh: %d passed, %d failed\n' "$PASS_N" "$FAIL_N"
MIN_PASS=50
if [ "$PASS_N" -lt "$MIN_PASS" ]; then
  printf 'FATAL: pass-count floor: only %d passed, expected >= %d\n' "$PASS_N" "$MIN_PASS" >&2
  exit 1
fi
[ "$FAIL_N" -eq 0 ]
