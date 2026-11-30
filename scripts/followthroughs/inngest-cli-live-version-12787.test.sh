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
dt_at() { date -u -d "@$((NOW - $1))" '+%Y-%m-%d %H:%M:%S.119925'; }   # warehouse receive time
ts_at() { date -u -d "@$((NOW - $1))" '+%Y-%m-%dT%H:%M:%S.000000Z'; }   # the host's journald time

msg() { # msg <cli_version> [server_active] [host_role] [http_code] [registry_fns]; field order as the producer emits it
  printf 'SOLEUR_INNGEST_SERVER_PROBE http_code=%s server_active=%s vector_active=active uptime_s=ROWLEAK cli_version=%s cutover_flag=done probe_schema=10 host_role=%s registry_fns=%s data_luks=crypto_LUKS' \
    "${4:-200}" "${2:-active}" "$1" "${3:-dedicated}" "${5:-77}"
}
row() { # row <seconds ago> <message> [host] [host_name] [emitter] [dt seconds ago]
  jq -cn --arg dt "$(dt_at "${6:-$1}")" --arg t "$(ts_at "$1")" --arg m "$2" --arg h "${3:-soleur-inngest}" \
    --arg hn "${4:-soleur-inngest-prd}" --arg id "${5:-inngest-server-probe}" \
    '{dt:$dt, raw: ({host:$h, host_name:$hn, SYSLOG_IDENTIFIER:$id, message:$m, timestamp:$t} | tojson)}'
}
tf() { printf 'locals {\n%b}\n' "$1" > "$TMP/pin.tf"; }
PIN_NEW='  inngest_cli_version = "v1.53.0"\n'
PIN_OLD='  inngest_cli_version = "v1.45.1"\n'

cat > "$TMP/query.sh" <<'Q'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$FT_ARGS"
printf 'STDERRLEAK\n%s\n' "${FT_ERR:-}" >&2
cat "$FT_FIXTURE"
exit "${FT_RC:-0}"
Q
chmod +x "$TMP/query.sh"

RC=0; OUT=""; LEAKS=0
# The sweeper posts the output publicly: no run may print the credential, a row or reader stderr.
leak_check() { case "$OUT" in *SECRETPW*|*ROWLEAK*|*STDERRLEAK*|*'SOLEUR_INNGEST_SERVER_PROBE http'*|*'<!--'*) LEAKS=$((LEAKS + 1)); printf 'LEAK  %s\n' "$OUT" ;; esac; }
run() { # run <fixture file> [extra env...]; env -i because the sweeper runs probes that way
  local fx="$1"; shift
  RC=0
  OUT="$(env -i PATH="$PATH" HOME="$TMP" \
    BETTERSTACK_QUERY_HOST=h BETTERSTACK_QUERY_USERNAME=u BETTERSTACK_QUERY_PASSWORD=SECRETPW \
    INNGEST_SERVING_QUERY_BIN="$TMP/query.sh" FT_FIXTURE="$fx" FT_ARGS="$TMP/args" \
    INNGEST_PIN_TF="$TMP/pin.tf" FOLLOWTHROUGH_NOW="$NOW" \
    INNGEST_PROBE_ROW_LIB="$ROOT/scripts/lib/inngest-probe-row.sh" "$@" \
    bash "$SUT" 2>&1)" || RC=$?
  leak_check
}
expect() { # expect <name> <rc> <substring>
  if [[ "$RC" -eq "$2" && "$OUT" == *"$3"* ]]; then pass "$1"; else fail "$1 -- rc=$RC (want $2, '$3') out=$OUT"; fi
}
fx() { cat > "$TMP/f"; }

# The verdict helpers must be able to say no (a helper that always passes would report every row green).
must_reject() { # must_reject <name> <command...>: the command has to add one failure and no pass
  local name="$1" p="$PASS_N" f="$FAIL_N"; shift
  "$@" >/dev/null
  if [[ "$PASS_N" -ne "$p" || "$FAIL_N" -ne $((f + 1)) ]]; then printf 'FATAL: helper self-check: %s\n' "$name" >&2; exit 1; fi
  FAIL_N="$f"
}
RC=5; OUT="alpha"
must_reject "expect accepts a wrong rc" expect x 2 alpha
must_reject "expect accepts a wrong text" expect x 5 beta
OUT="a SECRETPW b"; leak_check >/dev/null
if [[ "$LEAKS" -ne 1 ]]; then printf 'FATAL: helper self-check: leak_check\n' >&2; exit 1; fi
LEAKS=0
echo 'echo SECRETPW' > "$TMP/leak.sh"; REAL="$SUT"; SUT="$TMP/leak.sh"; : > "$TMP/f"; run "$TMP/f" >/dev/null; SUT="$REAL"
if [[ "$LEAKS" -ne 1 ]]; then printf 'FATAL: helper self-check: run does not check for leaks\n' >&2; exit 1; fi
LEAKS=0

LIVE="$(msg 1.53.0-d7720d230)"; OLD="$(msg 1.45.1-9059f14a7)"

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
{ row 300 "$(msg 1.53.0-d7720d230 active web)"; row 600 "$OLD"; } | fx
run "$TMP/f"; expect "3d: role web under the dedicated host pair => 2" 2 "reason=not_live"
{ row 300 "$LIVE" soleur-inngest soleur-inngest-prd doppler; row 600 "$OLD"; } | fx
run "$TMP/f"; expect "3e: event-log emitter => 2" 2 "reason=not_live"
row 600 "$(msg unknown)" | fx;                         run "$TMP/f"; expect "4a: cli_version=unknown => 3" 3 "reason=version_unreadable"
row 600 "SOLEUR_INNGEST_SERVER_PROBE server_active=active host_role=dedicated" | fx
run "$TMP/f"; expect "4b: no cli_version field => 3" 3 "reason=version_unreadable"
row 600 "$(msg 1.53.01-d7720d230)" | fx;                       run "$TMP/f"; expect "5a: 1.53.01 => 2" 2 "reason=not_live"
row 600 "$(msg 1x53.0)" | fx;                          run "$TMP/f"; expect "5b: dot is literal => 2" 2 "reason=not_live"
row 600 "$(msg 11.53.0)" | fx;                         run "$TMP/f"; expect "5c: leading digit => 2" 2 "reason=not_live"
row 600 "$(msg 1.53.0-beta.1)" | fx;                   run "$TMP/f"; expect "5d: pre-release suffix => 2" 2 "reason=not_live"
for q in 1 7 22; do row 600 "$LIVE" | fx;              run "$TMP/f" FT_RC=$q; expect "6a: query rc $q => 3" 3 "reason=query_failed rc=$q"; done
: | fx;                                                run "$TMP/f"; expect "6b: zero rows => 3" 3 "reason=channel_dark"
row 300 "$LIVE" web-1 web-1 | fx;                      run "$TMP/f"; expect "6d: only another host => 3" 3 "reason=channel_dark"
row 300 "$(msg 1.53.0-d7720d230 active web) x_host_role=dedicated" | fx; run "$TMP/f"; expect "6e: role key is anchored => 3" 3 "reason=channel_dark"
row 300 "$LIVE host_role=web" | fx;                    run "$TMP/f"; expect "6f: repeated role => 3" 3 "reason=role_unreadable"
row 600 "$LIVE" | fx;                                  run "$TMP/f" BETTERSTACK_QUERY_PASSWORD=; expect "6c: missing credential => 3" 3 "reason=credentials_unprovisioned"
row 10801 "$LIVE" | fx;                                run "$TMP/f"; expect "7a: newest row 3 h + 1 s old => 3" 3 "reason=stale_row"
row 10800 "$LIVE" | fx;                                run "$TMP/f"; expect "7b: newest row exactly 3 h old => 5" 5 "ACTION REQUIRED"
row -7200 "$LIVE" | fx;                                run "$TMP/f"; expect "7c: row dated in the future => 3" 3 "reason=stale_row"
row -301 "$LIVE" | fx;                                 run "$TMP/f"; expect "7c: skew over 5 min => 3" 3 "reason=stale_row"
row -300 "$LIVE" | fx;                                 run "$TMP/f"; expect "7c: skew of 5 min => 5" 5 "ACTION REQUIRED"
row 600 "$(msg 1.53.0-d7720d230 failed)" | fx;                 run "$TMP/f"; expect "7d: target but server failed => 2" 2 "reason=not_serving"
{ row 300 "$(msg 1.53.0-d7720d230 failed)"; row 600 "$LIVE"; } | fx
run "$TMP/f"; expect "7e: server state read from the newest row => 2" 2 "reason=not_serving"
row 600 "$(msg 1.53.0-d7720d230 inactive dedicated 000 0)" | fx
run "$TMP/f"; expect "7f: new host before op=resume => 2, with its state" 2 "server_active=inactive http_code=000 registry_fns=0"
row 600 "$(msg 1.53.0-d7720d230 active dedicated 000)" | fx; run "$TMP/f"; expect "7g: listener silent => 2" 2 "reason=not_serving"
row 600 "$(msg 1.53.0-d7720d230 active dedicated 200 0)" | fx; run "$TMP/f"; expect "7h: owns no functions => 2" 2 "reason=not_serving"
row 600 "$(msg 1.53.0-d7720d230 active dedicated 200 1abc)" | fx; run "$TMP/f"; expect "7i: function count is not a number => 2" 2 "reason=not_serving"
row 600 "$(msg 1.53.0-d7720d230 '<!--@x')" | fx;       run "$TMP/f"; expect "7j: odd state value is not echoed => 2" 2 "server_active=? "
row 600 "$(msg '<!--@x')" | fx;                        run "$TMP/f"; expect "7k: odd version is not echoed => 3" 3 "reason=version_unreadable"
row 600 "$(msg "1.53.0-$(printf 'a%.0s' {1..80})")" | fx; run "$TMP/f"; expect "7l: overlong version => 3" 3 "reason=version_unreadable"
row 600 "$LIVE cli_version=1.45.1-9059f14a7" | fx;     run "$TMP/f"; expect "7m: repeated version key => 3" 3 "reason=version_unreadable"
row 600 "$LIVE server_active=failed" | fx;             run "$TMP/f"; expect "7n: repeated state key => 2" 2 "reason=not_serving"
row 600 "$LIVE cli_version=" | fx;                     run "$TMP/f"; expect "7t: repeated empty version key => 3" 3 "reason=version_unreadable"
row 600 "$LIVE server_active=" | fx;                   run "$TMP/f"; expect "7u: repeated empty state key => 2" 2 "reason=not_serving"
row 600 "$OLD x_cli_version=1.53.0" | fx;              run "$TMP/f"; expect "7v: keys are anchored => 2" 2 "reason=not_live live=1.45.1-9059f14a7"
row 600 "$(msg 1.53.0-d7720d230 active dedicated 200 n/a)" | fx; run "$TMP/f"; expect "7w: an absent count is shown => 2" 2 "registry_fns=n/a"
row 600 "$(msg 1.53.0-d7720d230 "$(printf 'a%.0s' {1..80})")" | fx
run "$TMP/f"; expect "7x: a long state value is cut => 2" 2 "server_active=$(printf 'a%.0s' {1..40}) http_code"
# Event time decides, not the warehouse's receive time (a drained backlog) and not delivery order.
row 18000 "$LIVE" soleur-inngest soleur-inngest-prd inngest-server-probe 600 | fx
run "$TMP/f"; expect "7o: old event, fresh receive time => 3" 3 "reason=stale_row"
{ row 600 "$OLD" soleur-inngest soleur-inngest-prd inngest-server-probe 5000; row 5000 "$LIVE" soleur-inngest soleur-inngest-prd inngest-server-probe 600; } | fx
run "$TMP/f"; expect "7p: newest event wins over newest receive time => 2" 2 "reason=not_live"
{ row 600 "$OLD"; row 600 "$LIVE"; } | fx;             run "$TMP/f"; expect "7q: tied rows disagree => 3" 3 "reason=tied_rows"
{ row 600 "$LIVE"; row 600 "$OLD"; } | fx;             run "$TMP/f"; expect "7r: tied rows reversed => 3" 3 "reason=tied_rows"
{ row 600 "$LIVE"; row 600 "$LIVE"; } | fx;            run "$TMP/f"; expect "7s: the same row twice => 5" 5 "ACTION REQUIRED"
row 600 "$LIVE" | fx
tf "$PIN_OLD";                                         run "$TMP/f"; expect "8a: live target, pin old => 2" 2 "reason=pin_differs"
for v in 1.53 1.53.01 1.53.0.1; do tf "  inngest_cli_version = \"v$v\"\n"; run "$TMP/f"; expect "8c: pin $v is not the target => 2" 2 "reason=pin_differs"; done
tf "$PIN_OLD"
row 600 "$OLD" | fx;                                   run "$TMP/f"; expect "8b: pin and host both old => 2, not 5" 2 "reason=not_live"
row 600 "$LIVE" | fx
tf "  # inngest_cli_version = \"v1.53.0\"\n";          run "$TMP/f"; expect "9a: pin commented out => 3" 3 "reason=pin_unreadable"
tf "$PIN_NEW$PIN_OLD";                                 run "$TMP/f"; expect "9b: two active assignments => 3" 3 "reason=pin_unreadable"
rm -f "$TMP/pin.tf";                                   run "$TMP/f"; expect "9c: pin file missing => 3" 3 "reason=pin_unreadable"
tf "  x_inngest_cli_version = \"v1.53.0\"\n";          run "$TMP/f"; expect "9d: longer name is not the pin => 3" 3 "reason=pin_unreadable"
for v in 1.53.0 'v1 <!--' vv1.53.0; do tf "  inngest_cli_version = \"$v\"\n"; run "$TMP/f"; expect "9f: pin '$v' has another shape => 3" 3 "reason=pin_unreadable"; done
for v in v1.54.0-rc1 1.45.1; do tf "$PIN_NEW  inngest_cli_version = \"$v\"\n"; run "$TMP/f"; expect "9g: a second assignment '$v' => 3" 3 "reason=pin_unreadable"; done
tf "  inngest_cli_version = \"v1.53.0\" # note\n";     run "$TMP/f"; expect "9e: trailing comment keeps the pin => 5" 5 "ACTION REQUIRED"
tf "$PIN_NEW"
printf '%s\n' "$(row 600 "$LIVE")" 'not json' | fx;    run "$TMP/f"; expect "11a: undecodable line => 3" 3 "reason=reader_untrusted"
printf '%s\n' "$(row 600 "$LIVE")" '{"exception":"Code: 395"}' | fx
run "$TMP/f"; expect "11b: exception object => 3" 3 "reason=reader_untrusted"
printf '%s\n' '{"dt":"soon","raw":"{}"}' | fx;         run "$TMP/f"; expect "11c: no matching row => 3" 3 "reason=channel_dark"
with_ts() { row 600 "$2" | jq -c --arg t "$1" '.raw |= (fromjson | .timestamp = $t | tojson)'; }
sec="$(ts_at 600)"; sec="${sec%.*}"
{ with_ts "${sec}.900000Z" "$OLD"; with_ts "${sec}Z" "$LIVE"; } | fx
run "$TMP/f"; expect "7y: mixed precision in one second => 2" 2 "reason=not_live"
{ with_ts "${sec}.5Z" "$OLD"; with_ts "${sec}.500000Z" "$LIVE"; } | fx
run "$TMP/f"; expect "7z: one instant at two precisions is a tie => 3" 3 "reason=tied_rows"
bad_ts() { row 600 "$LIVE" | jq -c --arg t "$1" '.raw |= (fromjson | .timestamp = $t | tojson)'; }
for t in now '' 2026-99-99T99:99:99Z '2026-11-30 16:15:43Z' 2026-11-30T16:15:43; do bad_ts "$t" | fx; run "$TMP/f"; expect "11d: row time '$t' => 3" 3 "reason=row_time_unreadable"; done
{ bad_ts now; row 600 "$OLD"; } | fx;                  run "$TMP/f"; expect "11e: one unreadable row time spoils the set => 3" 3 "reason=row_time_unreadable"
{ row 7200 "$LIVE"; row 600 "$OLD" | jq -c '.raw |= .[0:120]'; } | fx
run "$TMP/f"; expect "11f: newest row truncated, older target => 3, not 5" 3 "reason=reader_untrusted"
row 600 "$LIVE" | jq -c '.raw |= fromjson' | fx;       run "$TMP/f"; expect "11g: raw is not a string => 3" 3 "reason=reader_untrusted"
other="$(row 300 "$LIVE" web-1 web-1)"; for _ in {1..500}; do printf '%s\n' "$other"; done | fx
run "$TMP/f"; expect "11h: limit full of other rows is not a dark host => 3" 3 "reason=limit_saturated"
row 600 "$LIVE" | fx
run "$TMP/f" FOLLOWTHROUGH_NOW=abc; expect "13a: unreadable clock => 3" 3 "reason=clock_unreadable"
run "$TMP/f" INNGEST_HOST=web-1 INNGEST_HOST_NAME=web-1; expect "13b: the host pins take no override => 5" 5 "ACTION REQUIRED"
run "$TMP/f" BETTERSTACK_QUERY_HOST=; expect "13c: missing host => 3" 3 "missing: BETTERSTACK_QUERY_HOST"
run "$TMP/f" BETTERSTACK_QUERY_USERNAME=; expect "13d: missing username => 3" 3 "missing: BETTERSTACK_QUERY_USERNAME"
run "$TMP/f" FT_RC=2 FT_ERR='SOLEUR_CREDENTIAL_REFUSED script=betterstack-query reason=token_shape'
expect "13e: the credential refusal marker passes through => 3" 3 "SOLEUR_CREDENTIAL_REFUSED script=betterstack-query reason=token_shape"
for e in 'SOLEUR_CREDENTIAL_REFUSED script=a reason=b STDERRLEAK' 'STDERRLEAK SOLEUR_CREDENTIAL_REFUSED script=a reason=b'; do
  run "$TMP/f" FT_RC=2 FT_ERR="$e"; expect "13f: only the exact marker line passes through => 3" 3 "reason=query_failed"
  if [[ "$OUT" == *REFUSED* ]]; then fail "13f: inexact marker printed"; else pass "13f: inexact marker dropped"; fi
done
# Selector library: each broken shape is selector_unavailable, and one that exits still cannot produce 0 or 1.
LIB="$ROOT/scripts/lib/inngest-probe-row.sh"
for code in 0 1 2 4 5 78; do echo "exit $code" > "$TMP/lib.sh"; run "$TMP/f" INNGEST_PROBE_ROW_LIB="$TMP/lib.sh"; expect "14a: lib that exits $code => 3" 3 "reason=unplanned_exit rc=$code"; done
{ cat "$LIB"; echo 'INNGEST_PROBE_ROW_JQ="def inngest_probe_row: true;"'; } > "$TMP/lib.sh"
run "$TMP/f" INNGEST_PROBE_ROW_LIB="$TMP/lib.sh"; expect "14b: permissive selector fails its selftest => 3" 3 "reason=selector_unavailable"
run "$TMP/f" INNGEST_PROBE_ROW_LIB="$TMP/absent.sh"; expect "14c: missing lib => 3" 3 "reason=selector_unavailable"
printf 'INNGEST_PROBE_MARKER=SOLEUR_INNGEST_SERVER_PROBE\ninngest_probe_row_selftest() { :; }\n' > "$TMP/lib.sh"
run "$TMP/f" INNGEST_PROBE_ROW_LIB="$TMP/lib.sh" INNGEST_PROBE_ROW_JQ='def inngest_probe_row: true;'
expect "14d: an inherited selector is not used => 3" 3 "reason=selector_failed"
mkdir "$TMP/bin"; printf '#!/usr/bin/env bash\ncase " $* " in *" --arg hn "*) exit 5 ;; esac\nexec %q "$@"\n' "$(command -v jq)" > "$TMP/bin/jq"; chmod +x "$TMP/bin/jq"
run "$TMP/f" PATH="$TMP/bin:$PATH"; expect "14e: jq fails in the selector => 3" 3 "reason=selector_failed jq_rc=5"
row 600 "$LIVE" | fx;                                  run "$TMP/f" INNGEST_PROBE_ROW_LIB=/dev/null; expect "12: selector lib defines nothing => 3" 3 "reason=selector_unavailable"

run "$TMP/f"
if [[ "$(cat "$TMP/args")" == "--since 6h --grep SOLEUR_INNGEST_SERVER_PROBE --limit 500" ]]; then pass "exact query arguments"; else fail "query args: $(cat "$TMP/args")"; fi
# No override at all, the way the sweeper runs it: default paths, real clock.
D="$TMP/tree"; mkdir -p "$D/scripts/followthroughs" "$D/scripts/lib" "$D/apps/web-platform/infra"
cp "$SUT" "$D/scripts/followthroughs/p.sh"; cp "$LIB" "$D/scripts/lib/"; cp "$TMP/query.sh" "$D/scripts/betterstack-query.sh"; cp "$TMP/pin.tf" "$D/apps/web-platform/infra/inngest.tf"
(NOW="$(date -u +%s)"; row 600 "$LIVE") > "$TMP/f2"
RC=0; OUT="$(env -i PATH="$PATH" HOME="$TMP" BETTERSTACK_QUERY_HOST=h BETTERSTACK_QUERY_USERNAME=u BETTERSTACK_QUERY_PASSWORD=SECRETPW \
  FT_FIXTURE="$TMP/f2" FT_ARGS="$TMP/args" bash "$D/scripts/followthroughs/p.sh" 2>&1)" || RC=$?
leak_check; expect "default paths and clock => 5" 5 "ACTION REQUIRED"
for f in scripts/betterstack-query.sh scripts/lib/inngest-probe-row.sh apps/web-platform/infra/inngest.tf; do
  if [[ -f "$ROOT/$f" ]]; then pass "default path exists: $f"; else fail "default path missing: $f"; fi
done
# The keys are the producer's: a rename there must fail here instead of reading CANNOT ESTABLISH forever.
emit="$(grep -E '^[^#]*SOLEUR_INNGEST_SERVER_PROBE http_code=' "$ROOT/apps/web-platform/infra/inngest-bootstrap.sh")"
for k in http_code server_active cli_version host_role registry_fns; do
  if [[ " $emit" =~ [[:space:]]$k= ]]; then pass "the producer emits $k"; else fail "the producer does not emit $k"; fi
done
if grep -qE '&& host_role=dedicated( |$)' "$ROOT/apps/web-platform/infra/inngest-bootstrap.sh"; then pass "the producer sets host_role=dedicated"; else fail "the producer no longer sets host_role=dedicated"; fi
# The workdir is removed on every exit.
run "$TMP/f" TMPDIR="$TMP/none"; expect "unusable TMPDIR => 3" 3 "reason=no_work_dir"
mkdir "$TMP/td"; run "$TMP/f" TMPDIR="$TMP/td"
if [[ "$RC" -eq 5 && -z "$(ls -A "$TMP/td")" ]]; then pass "work dir removed"; else fail "work dir left: $(ls -A "$TMP/td")"; fi
rc=0; OUT="$(env -i PATH="$PATH" BETTERSTACK_QUERY_PASSWORD=SECRETPW bash -x "$SUT" 2>&1)" || rc=$?
[[ "$rc" -eq 78 && "$OUT" != *SECRETPW* ]] && pass "xtrace with a credential => 78" || fail "xtrace rc=$rc"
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
  run "$TMP/f"
  if [[ "$RC" -eq "$wrong" ]]; then fail "mutant '$name': the unmutated probe already returns $wrong"; return; fi
  SUT="$TMP/mut.sh"; run "$TMP/f"; SUT="$REAL_SUT"
  if [[ "$RC" -eq "$wrong" ]]; then pass "mutant changes the verdict: $name"; else fail "mutant not seen: $name (rc=$RC, want $wrong)"; fi
}
tf "$PIN_NEW"; row 600 "$LIVE" | fx
must_reject "mutant accepts a missing anchor" mutant x 'no such text' '' 5
must_reject "mutant accepts an unchanged verdict" mutant x 'LIMIT=500' 'LIMIT=501' 2
tf "$PIN_NEW"
{ row 7200 "$OLD"; row 600 "$LIVE"; } | fx;            mutant "oldest row instead of newest" 'sort_by(.t) | last' 'sort_by(.t) | first' 2
{ row 600 "$LIVE"; row 7200 "$OLD"; } | fx;            mutant "position instead of time" 'sort_by(.t) | last' 'last' 2
{ row 600 "$OLD"; row 600 "$LIVE"; } | fx;             mutant "ties not refused" '.t == $n.t and' 'false and' 5
{ row 300 "$LIVE" web-1 soleur-inngest-prd; row 600 "$OLD"; } | fx
mutant "host pin dropped" '.host == $h and' '' 5
{ row 300 "$LIVE" soleur-inngest web-1; row 600 "$OLD"; } | fx
mutant "host_name pin dropped" '.host_name == $hn' 'true' 5
{ row 300 "$(msg 1.53.0-d7720d230 active web)"; row 600 "$OLD"; } | fx
mutant "role pin dropped" 'host_role=dedicated( |$)' 'host_role=' 3
row 600 "$(msg 1.53.01-d7720d230)" | fx;                       mutant "version boundary dropped" '(-[0-9a-f]{7,40})?$' '' 5
row 10801 "$LIVE" | fx;                                mutant "freshness limit widened" 'MAX_AGE_S=10800' 'MAX_AGE_S=99999' 5
row 600 "$(msg 1.53.0-d7720d230 failed)" | fx;                 mutant "server state ignored" '[ "$active" != "active" ] ||' '' 5
row 600 "$(msg 1.53.0-d7720d230 active dedicated 000)" | fx; mutant "listener ignored" '|| [ "$code" != "200" ]' '' 5
row 600 "$(msg 1.53.0-d7720d230 active dedicated 200 0)" | fx; mutant "function count ignored" '^[1-9][0-9]*$' '^[0-9]+$' 5
{ row 7200 "$LIVE"; row 600 "$OLD" | jq -c '.raw |= .[0:120]'; } | fx
mutant "undecodable rows skipped" 'and ((.raw | fromjson? // null) | type) == "object")' ')' 5
row 600 "$OLD" | fx; tf "$PIN_OLD";                    mutant "target literal edited" 'TARGET="1.53.0"' 'TARGET="1.45.1"' 5
row 600 "$LIVE" | fx; tf "$PIN_NEW";                   mutant "notify exit becomes 0 is remapped" $'\nexit 5\n' $'\nexit 0\n' 3

# The EXIT trap is what makes 0 and 1 unreachable: exactly one, installed before any other work, never bypassed.
code="$(grep -vE '^[[:space:]]*#' "$REAL_SUT")"
if [[ "$(grep -cE '\btrap\b' <<<"$code")" -eq 1 ]] && ! grep -qE '(^|[^[:alnum:]_])(exec|kill)([^[:alnum:]_]|$)' <<<"$code" \
  && [[ "$(sed -n '/^trap _on_exit EXIT$/q;p' <<<"$code" | grep -cE '(^|[^[:alnum:]_])(source|mktemp|date|jq)([^[:alnum:]_]|$)')" -eq 0 ]]
then pass "one exit trap, installed first"; else fail "the exit trap is not single and first"; fi
if [[ "$LEAKS" -eq 0 ]]; then pass "no run printed the credential, a row or reader stderr"; else fail "$LEAKS runs leaked"; fi

printf '\ninngest-cli-live-version-12787.test.sh: %d passed, %d failed\n' "$PASS_N" "$FAIL_N"
MIN_PASS=130
if [ "$PASS_N" -lt "$MIN_PASS" ]; then
  printf 'FATAL: pass-count floor: only %d passed, expected >= %d\n' "$PASS_N" "$MIN_PASS" >&2
  exit 1
fi
[ "$FAIL_N" -eq 0 ]
