#!/usr/bin/env bash
# Suite for bastion-kernel-marker.sh (#13157, Guard 1 of its plan): transport, refusal and seam rows.
#
# PROPERTY. The bastion emitter posts exactly one body, the one-key JSON object {"message":"<line>"}, where <line>
# is the shared SOLEUR_HOST_KERNEL grammar with role=bastion and no host=; the ingest token reaches curl only on
# stdin (never argv, never the environment curl sees); only a 2xx answer counts as delivered (402 and every other
# answer exit 75); a line outside the one anchored grammar regex is refused with 65 and never posted; a token outside
# ^[A-Za-z0-9]+$ or a malformed URL is refused with 78 and never printed; xtrace is refused with 78.
#
# The grammar parity with the shared collector (every measurement case run through both programs) lives in
# host-kernel-marker.test.sh, where those cases are built; this suite owns what only the emitter does.
#
# INSTRUMENT. A PATH-shimmed curl records its argv (one argument per line), its stdin and its environment, and
# answers the status in $BKM_FX/code ONLY for the modelled argv (every flag, in order, with the body and URL slots
# shape-checked); any other argv exits 64 and is logged to $BKM_FX/curl.refused, which every real-emitter run must
# leave empty, so a dropped or changed flag cannot pass silently. A PATH-shimmed timeout records its argv and execs
# the real one. uname and apt-get are shimmed as in the collector suite. Seams are honoured
# only under BKM_TEST=1; a row proves they are inert without it. Every token, URL and kernel here is synthesized.
#
# ANTI-VACUITY. `cases` moves at every assertion call site; mutation rows edit a COPY of the emitter and must report
# "did not land" when the edit is a no-op; the floor and passes+fails==cases are reported by printf + exit.
# shellcheck disable=SC2016,SC2319  # single-quoted mutation anchors are literal source text; "$(cond; echo $?)" turns a condition into an rc argument
set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$SCRIPT_DIR/bastion-kernel-marker.sh"
REPO_TOP="$(cd "$SCRIPT_DIR/../../.." && pwd)"
HOST_STATE="$REPO_TOP/plugins/soleur/skills/cve-exposure/scripts/host-state.sh"

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '  PASS: %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL: %s\n' "$1" >&2; }

pass "instrument self-test (pass)"
fail "instrument self-test (fail) - EXPECTED, subtracted below"
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: self-test left passes=%d fails=%d, expected 1/1.\n' "$passes" "$fails" >&2
  exit 2
fi
passes=0
fails=0

eq() { # <name> <actual> <expected>
  cases=$((cases + 1))
  if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (got [$2], want [$3])"; fi
}
ok() { # <name> <rc>: 0 = holds
  cases=$((cases + 1))
  if [[ "$2" -eq 0 ]]; then pass "$1"; else fail "$1"; fi
}
no() { # <name> <rc>: non-zero = the bad thing is absent
  cases=$((cases + 1))
  if [[ "$2" -ne 0 ]]; then pass "$1"; else fail "$1"; fi
}
ST_P="$passes"; ST_F="$fails"; ST_C="$cases"
{
  eq "selftest eq (must fail)" "a" "b"
  ok "selftest ok (must fail)" 1
  no "selftest no (must fail)" 0
  eq "selftest eq (must pass)" "a" "a"
  ok "selftest ok (must pass)" 0
  no "selftest no (must pass)" 1
} > /dev/null 2>&1
if [[ "$fails" -ne $((ST_F + 3)) || "$passes" -ne $((ST_P + 3)) || "$cases" -ne $((ST_C + 6)) ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: eq/ok/no self-test left passes=%d fails=%d cases=%d, expected +3/+3/+6.\n' "$passes" "$fails" "$cases" >&2
  exit 2
fi
passes="$ST_P"; fails="$ST_F"; cases="$ST_C"

[[ -f "$SUT" ]] || { printf 'bastion-kernel-marker: FAIL (the emitter %s is missing)\n' "$SUT" >&2; exit 1; }
command -v jq > /dev/null 2>&1 || { printf '[FATAL] jq is required\n' >&2; exit 2; }

# Canonical assert_fixture_dir - byte-identical copy (fixture-scan.py requires the verbatim body).
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}

WORK="$(mktemp -d "${TMPDIR}/bastion-kernel-marker-test.XXXXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
cleanup() { [[ -n "${WORK:-}" && -d "$WORK" ]] && rm -rf "$WORK"; return 0; }
trap cleanup EXIT
STUBS="$WORK/stubs"; FX="$WORK/fx"
mkdir -p "$STUBS" "$FX"

TOKEN='FixtureTok3nBastion0000'
URL='https://s0000001.fixture-region.betterstackdata.com/'

cat > "$STUBS/uname" <<'STUB'
#!/usr/bin/env bash
cat "$BKM_FX/uname.out" 2>/dev/null
STUB
cat > "$STUBS/apt-get" <<'STUB'
#!/usr/bin/env bash
printf 'Inst libfixture1 [1.0] (1.1 Fixture:24.04/fixture-security [amd64])\n'
exit 0
STUB
# The curl stub: argv one per line, stdin and environment recorded. It answers the fixture code (and exits the
# fixture rc) only for the modelled argv; anything else is logged to curl.refused and exits 64 with no status.
cat > "$STUBS/curl" <<'STUB'
#!/usr/bin/env bash
n="$(cat "$BKM_FX/curl.n" 2>/dev/null || echo 0)"; n=$((n + 1)); printf '%s\n' "$n" > "$BKM_FX/curl.n"
printf '%s\n' "$@" > "$BKM_FX/curl.argv"
cat > "$BKM_FX/curl.stdin"
env > "$BKM_FX/curl.env"
want=(--disable --noproxy '*' --proto =https --tlsv1.2 -sS --max-time 20 -H 'Content-Type: application/json' \
  --data-binary @BODY@ -o /dev/null -w '%{http_code}' -K - @URL@)
got=("$@")
bad=0
if [[ "${#got[@]}" -ne "${#want[@]}" ]]; then
  bad=1
else
  for i in "${!want[@]}"; do
    case "${want[$i]}" in
      @BODY@) [[ "${got[$i]}" == '{"message":"'*'"}' ]] || bad=1 ;;
      @URL@) [[ "${got[$i]}" == https://*/ ]] || bad=1 ;;
      *) [[ "${got[$i]}" == "${want[$i]}" ]] || bad=1 ;;
    esac
  done
fi
if [[ "$bad" -ne 0 ]]; then printf 'refused argv: %s\n' "$*" >> "$BKM_FX/curl.refused"; exit 64; fi
printf '%s' "$(cat "$BKM_FX/code" 2>/dev/null || echo 202)"
exit "$(cat "$BKM_FX/curl.rc" 2>/dev/null || echo 0)"
STUB
# The timeout shim: records its argv (the apt budget and the KILL escalation), then runs the real timeout.
REAL_TIMEOUT="$(command -v timeout)" || { printf '[FATAL] timeout is required\n' >&2; exit 2; }
printf '#!/usr/bin/env bash\nprintf '"'"'%%s\\n'"'"' "$*" >> "$BKM_FX/timeout.argv"\nexec %q "$@"\n' "$REAL_TIMEOUT" > "$STUBS/timeout"
chmod +x "$STUBS/uname" "$STUBS/apt-get" "$STUBS/curl" "$STUBS/timeout"

reset_fx() {
  rm -f "$FX"/*
  printf '9.9.9-1-generic\n' > "$FX/uname.out"
  printf '4242.75 1.00\n' > "$FX/uptime"
  printf 'LOGS_TOKEN=%s\nLOGS_INGEST_URL=%s\n' "$TOKEN" "$URL" > "$FX/env"
  printf '202' > "$FX/code"
}
# run_bkm [extra env assignments...]: stdout -> OUT, stderr -> ERR, exit -> RC; the caller's PATH is a decoy.
run_bkm() {
  OUT="$(env -i PATH=/nonexistent-caller-path HOME=/nonexistent BKM_TEST=1 BKM_FX="$FX" BKM_STUB_BIN_DIR="$STUBS" \
    HKM_PROC_UPTIME="$FX/uptime" HKM_REBOOT_FILE="$FX/no-reboot-required" HKM_APT_TIMEOUT_S=5 BKM_ENV_FILE="$FX/env" \
    "$@" "$BASH" "${BKM_SUT:-$SUT}" 2> "$WORK/stderr")"
  RC=$?
  ERR="$(cat "$WORK/stderr")"
  # A real-emitter run (not a mutant) that the stub refused is collected; the suite asserts the log is empty.
  if [[ -z "${BKM_SUT:-}" && -s "$FX/curl.refused" ]]; then cat "$FX/curl.refused" >> "$WORK/refused.all"; fi
}
posted() { [[ -s "$FX/curl.argv" ]]; }
after() { # <flag>: the argument the stub recorded right after <flag>
  awk -v f="$1" 'p { print; exit } $0 == f { p = 1 }' "$FX/curl.argv"
}
body_of() { after --data-binary; }
msg_of() { jq -r '.message' <<< "$(body_of)" 2> /dev/null; }
APT_ARGV='apt-get -s -o Debug::NoLocking=1 upgrade'
LINE_OK='SOLEUR_HOST_KERNEL v=1 role=bastion kernel=9.9.9-1-generic uptime_s=4242 reboot_required=0 sec_updates=1'

echo "=== emitter: the canonical post ==="
reset_fx; run_bkm
eq "202: exit 0" "$RC" "0"
eq "202: stdout is exactly the built line" "$OUT" "$LINE_OK"
eq "202: stderr is empty" "$ERR" ""
eq "202: curl ran exactly once" "$(cat "$FX/curl.n" 2>/dev/null)" "1"
ok "instrument: posted() is true on the canonical post (the 'nothing posted' rows are not vacuous)" "$(posted; echo $?)"
eq "instrument: the curl stub accepted the canonical argv" "$(cat "$FX/curl.refused" 2>/dev/null)" ""
eq "curl writes the status with -w '%{http_code}'" "$(after -w)" '%{http_code}'
eq "curl discards the answer body with -o /dev/null" "$(after -o)" "/dev/null"
eq "curl sends Content-Type: application/json" "$(after -H)" "Content-Type: application/json"
eq "curl bypasses any proxy with --noproxy '*'" "$(after --noproxy)" "*"
eq "curl is bounded by --max-time 20" "$(after --max-time)" "20"
eq "apt runs under timeout -k 2 with the seam's budget" "$(cat "$FX/timeout.argv" 2>/dev/null)" "-k 2 5 $APT_ARGV"
BODY="$(body_of)"
eq "the body is a one-key JSON object" "$(jq -c 'keys' <<< "$BODY" 2>/dev/null)" '["message"]'
eq "the body's .message equals the built line" "$(jq -r '.message' <<< "$BODY" 2>/dev/null)" "$LINE_OK"
no "the token is nowhere in curl's argv" "$(grep -qF -- "$TOKEN" "$FX/curl.argv"; echo $?)"
no "the token is nowhere in the environment curl sees" "$(grep -qF -- "$TOKEN" "$FX/curl.env"; echo $?)"
no "no LOGS_ variable reaches curl's environment" "$(grep -qE '^LOGS_(TOKEN|INGEST_URL)=' "$FX/curl.env"; echo $?)"
eq "stdin carries exactly the bearer header config line" "$(cat "$FX/curl.stdin")" "header = \"Authorization: Bearer $TOKEN\""
eq "the URL is the env file's URL, last on argv" "$(tail -n 1 "$FX/curl.argv")" "$URL"
eq "curl reads its config from stdin (-K -)" "$(grep -cxF -- '-K' "$FX/curl.argv")/$(awk 'p { print; exit } $0 == "-K" { p = 1 }' "$FX/curl.argv")" "1/-"
for opt in --disable --proto =https --tlsv1.2 --max-time; do
  ok "curl carries $opt" "$(grep -qxF -- "$opt" "$FX/curl.argv"; echo $?)"
done
eq "curl's first argument is --disable (no ~/.curlrc)" "$(head -n 1 "$FX/curl.argv")" "--disable"
no "the token is not printed" "$(grep -qF -- "$TOKEN" <<< "$OUT$ERR"; echo $?)"
KRE="$(sed -n "s/^readonly KERNEL_RE='\(.*\)'\$/\1/p" "$HOST_STATE" 2> /dev/null)"
ok "host-state.sh's KERNEL_RE was read" "$([[ -n "$KRE" ]]; echo $?)"
KTOK="$(sed -n 's/.* kernel=\([^ ]*\) uptime_s=.*/\1/p' <<< "$OUT")"
ok "the posted kernel token matches host-state.sh's KERNEL_RE" "$([[ -n "$KRE" && "$KTOK" =~ $KRE ]]; echo $?)"

echo "=== emitter: only a 2xx is delivered ==="
answer() { # <label> <code> <curl-rc> <want-rc>
  reset_fx; printf '%s' "$2" > "$FX/code"; printf '%s\n' "$3" > "$FX/curl.rc"
  run_bkm
  eq "$1: exit $4" "$RC" "$4"
  eq "$1: the posted .message is the built line" "$(msg_of)" "$LINE_OK"
  if [[ "$4" -ne 0 ]]; then
    ok "$1: names the answer on stderr" "$([[ "$ERR" == *"bastion-kernel-marker: ingest http=$2"* ]]; echo $?)"
  fi
  no "$1: the token is not printed" "$(grep -qF -- "$TOKEN" <<< "$OUT$ERR"; echo $?)"
}
answer "200" 200 0 0
answer "202" 202 0 0
answer "402 (quota)" 402 0 75
answer "401 (token)" 401 0 75
answer "413" 413 0 75
answer "500" 500 0 75
answer "302" 302 0 75
answer "transport failure" 000 7 75
answer "a 2xx with a failed curl" 202 18 75

echo "=== emitter: a line outside the grammar is refused and never posted ==="
refuse_line() { # <label> <line>
  reset_fx; run_bkm BKM_LINE="$2"
  eq "refused [$1]: exit 65" "$RC" "65"
  ok "refused [$1]: names the refusal" "$([[ "$ERR" == *"bastion-kernel-marker: refused line"* ]]; echo $?)"
  no "refused [$1]: nothing posted" "$(posted; echo $?)"
}
refuse_line 'a quote after a valid line' "${LINE_OK}\"x"
refuse_line 'a backslash in the kernel' 'SOLEUR_HOST_KERNEL v=1 role=bastion kernel=9.9.9-1-gen\eric uptime_s=1 reboot_required=0 sec_updates=0'
refuse_line 'a quote in the kernel' 'SOLEUR_HOST_KERNEL v=1 role=bastion kernel=9.9.9-1"x uptime_s=1 reboot_required=0 sec_updates=0'
refuse_line 'a control character' "${LINE_OK}"$'\t'
refuse_line 'a second line' "${LINE_OK}"$'\n'"${LINE_OK}"
refuse_line 'a trailing space' "${LINE_OK} "
refuse_line 'a host= token' "${LINE_OK} host=soleur-bastion"
refuse_line 'role=web' "${LINE_OK/role=bastion/role=web}"
refuse_line 'v=2' "${LINE_OK/v=1/v=2}"
refuse_line 'a missing field' "${LINE_OK/ sec_updates=1/}"
refuse_line 'an empty line' ''
reset_fx; run_bkm BKM_LINE='SOLEUR_HOST_KERNEL v=1 role=bastion kernel=unreadable uptime_s=unknown reboot_required=unknown sec_updates=unknown'
eq "must-pass: an all-unknown line is posted" "$RC/$(jq -r .message <<< "$(body_of)")" "0/SOLEUR_HOST_KERNEL v=1 role=bastion kernel=unreadable uptime_s=unknown reboot_required=unknown sec_updates=unknown"
reset_fx; run_bkm BKM_LINE='SOLEUR_HOST_KERNEL v=1 role=bastion kernel=9.9.9-1015-generic uptime_s=0 reboot_required=1 sec_updates=0'
eq "must-pass: kernel 9.9.9-1015-generic with uptime 0 is posted (a guard that rejects everything fails here)" "$RC" "0"
eq "must-pass: the uptime-0 post's .message is that line, byte for byte" "$(msg_of)" 'SOLEUR_HOST_KERNEL v=1 role=bastion kernel=9.9.9-1015-generic uptime_s=0 reboot_required=1 sec_updates=0'

echo "=== emitter: measured long uptimes pass the refusal regex (a host up 11.6 days or 31 years still posts) ==="
for up in 1000000 1234567 999999999999; do
  reset_fx; printf '%s.50 1.00\n' "$up" > "$FX/uptime"; run_bkm
  eq "uptime $up s: exit 0 and the posted .message carries it" "$RC/$(msg_of)" "0/${LINE_OK/uptime_s=4242/uptime_s=$up}"
done

echo "=== emitter: the default apt budget (no seam) ==="
reset_fx; run_bkm HKM_APT_TIMEOUT_S=
eq "no HKM_APT_TIMEOUT_S: apt runs under timeout -k 2 20 (the unit's TimeoutStartSec=60 leaves room for the post)" "$RC/$(cat "$FX/timeout.argv" 2>/dev/null)" "0/-k 2 20 $APT_ARGV"

echo "=== emitter: configuration refusals (exit 78, nothing posted, the token never printed) ==="
conf_row() { # <label> <env-file-content>
  reset_fx; printf '%s' "$2" > "$FX/env"
  run_bkm
  eq "config [$1]: exit 78" "$RC" "78"
  no "config [$1]: nothing posted" "$(posted; echo $?)"
  no "config [$1]: no token-shaped value printed" "$(grep -qE 'Tok3n|t0k' <<< "$ERR"; echo $?)"
}
conf_row 'a quote in the token' $'LOGS_TOKEN=FixtureTok3n"x\nLOGS_INGEST_URL=https://s0000001.fixture-region.betterstackdata.com/\n'
conf_row 'a space in the token' $'LOGS_TOKEN=Fixture Tok3n\nLOGS_INGEST_URL=https://s0000001.fixture-region.betterstackdata.com/\n'
conf_row 'an empty token' $'LOGS_TOKEN=\nLOGS_INGEST_URL=https://s0000001.fixture-region.betterstackdata.com/\n'
conf_row 'no token line' $'LOGS_INGEST_URL=https://s0000001.fixture-region.betterstackdata.com/\n'
conf_row 'two token lines' $'LOGS_TOKEN=FixtureTok3n\nLOGS_TOKEN=FixtureTok3n\nLOGS_INGEST_URL=https://s0000001.fixture-region.betterstackdata.com/\n'
conf_row 'an http URL' $'LOGS_TOKEN=FixtureTok3n\nLOGS_INGEST_URL=http://s0000001.logs-fixture.test/\n'
conf_row 'a URL with a path' $'LOGS_TOKEN=FixtureTok3n\nLOGS_INGEST_URL=https://s0000001.fixture-region.betterstackdata.com/x\n'
conf_row 'a URL with a query' $'LOGS_TOKEN=FixtureTok3n\nLOGS_INGEST_URL=https://s0000001.fixture-region.betterstackdata.com/?a=1\n'
conf_row 'a URL with userinfo' $'LOGS_TOKEN=FixtureTok3n\nLOGS_INGEST_URL=https://u@s0000001.logs-fixture.test/\n'
conf_row 'no URL line' $'LOGS_TOKEN=FixtureTok3n\n'
conf_row 'a host that is not a Better Stack ingest host' $'LOGS_TOKEN=FixtureTok3n\nLOGS_INGEST_URL=https://s0000001.logs-fixture.test/\n'
conf_row 'a lookalike apex (notbetterstackdata.com)' $'LOGS_TOKEN=FixtureTok3n\nLOGS_INGEST_URL=https://s0000001.fixture-region.notbetterstackdata.com/\n'
conf_row 'the ingest name as a subdomain of another host' $'LOGS_TOKEN=FixtureTok3n\nLOGS_INGEST_URL=https://s0000001.fixture-region.betterstackdata.com.evil.test/\n'
conf_row 'the query endpoint, not an s<id> ingest host' $'LOGS_TOKEN=FixtureTok3n\nLOGS_INGEST_URL=https://fixture-connect.betterstackdata.com/\n'
conf_row 'two URL lines' $'LOGS_TOKEN=FixtureTok3n\nLOGS_INGEST_URL=https://s0000001.fixture-region.betterstackdata.com/\nLOGS_INGEST_URL=https://s0000001.fixture-region.betterstackdata.com/\n'
reset_fx; rm -f "$FX/env"; run_bkm
eq "config [env file missing]: exit 78" "$RC" "78"
no "config [env file missing]: nothing posted" "$(posted; echo $?)"
reset_fx; run_bkm LOGS_TOKEN=t0kenFromTheEnvironment LOGS_INGEST_URL=https://elsewhere.invalid/
eq "an inherited LOGS_TOKEN / LOGS_INGEST_URL never overrides the env file" "$RC/$(cat "$FX/curl.stdin")/$(tail -n 1 "$FX/curl.argv")" "0/header = \"Authorization: Bearer $TOKEN\"/$URL"
no "an inherited LOGS_TOKEN never reaches curl's environment" "$(grep -qF t0kenFromTheEnvironment "$FX/curl.env"; echo $?)"
no "an inherited EXPORTED LOGS_TOKEN does not export the FILE token to curl (the early unset strips the attribute)" "$(grep -qF -- "$TOKEN" "$FX/curl.env"; echo $?)"
eq "the inherited-env post's .message is the built line" "$(msg_of)" "$LINE_OK"

echo "=== emitter: usage and xtrace ==="
reset_fx
OUT="$(env -i PATH=/usr/bin:/bin BKM_TEST=1 BKM_FX="$FX" BKM_STUB_BIN_DIR="$STUBS" BKM_ENV_FILE="$FX/env" "$BASH" "$SUT" --role web 2> /dev/null)"; RC=$?
eq "an argument is a usage error (64)" "$RC" "64"
no "usage: nothing posted" "$(posted; echo $?)"
reset_fx
OUT="$(env -i PATH=/usr/bin:/bin BKM_TEST=1 BKM_FX="$FX" BKM_STUB_BIN_DIR="$STUBS" BKM_ENV_FILE="$FX/env" "$BASH" -x "$SUT" 2>&1)"; RC=$?
eq "xtrace is refused with 78" "$RC" "78"
no "xtrace: nothing posted" "$(posted; echo $?)"
no "xtrace: the token is not printed" "$(grep -qF -- "$TOKEN" <<< "$OUT"; echo $?)"

echo "=== emitter: the test seams are inert without BKM_TEST=1 ==="
reset_fx
OUT="$(env -i PATH=/usr/bin:/bin BKM_FX="$FX" BKM_STUB_BIN_DIR="$STUBS" BKM_ENV_FILE="$FX/env" BKM_LINE="${LINE_OK/9.9.9-1-generic/9.9.9-4242-seamsentinel}" \
  HKM_PROC_UPTIME="$FX/uptime" HKM_APT_TIMEOUT_S=1 "$BASH" "$SUT" 2> /dev/null)"; RC=$?
no "seams off: the stub curl never ran (the installed env path is read, not BKM_ENV_FILE)" "$(posted; echo $?)"
no "seams off: BKM_LINE is ignored (its sentinel kernel is not in the line; a real uname never carries it)" "$([[ "$OUT" == *"seamsentinel"* ]] && echo 0 || echo 1)"
ok "seams off: a real line was still built with the grammar" "$([[ "$OUT" =~ ^SOLEUR_HOST_KERNEL\ v=1\ role=bastion\ kernel=[^\ ]+\ uptime_s=[^\ ]+\ reboot_required=[^\ ]+\ sec_updates=[^\ ]+$ ]]; echo $?)"
eq "seams off: the default env file is the installed path" "$(sed -n 's/^ENV_FILE=\(.*\)$/\1/p' "$SUT")" "/etc/soleur/bastion-kernel-marker.env"

echo "=== mutation rows: each edit to a copy of the emitter must break the row that names its property ==="
mutate_copy() { # <from> <to> <dst>: exact single-occurrence edit
  python3 - "$SUT" "$3" "$1" "$2" <<'PY'
import sys
src, dst, a, b = sys.argv[1:]
t = open(src).read()
if t.count(a) != 1:
    print("did not land (%d occurrences)" % t.count(a)); sys.exit(1)
open(dst, "w").write(t.replace(a, b))
PY
}
mut_verdict() { # <from> <to> <check-fn>: prints `caught`, `NOT caught` or `did not land (...)`
  local m="$WORK/mut.sh"
  rm -f "$m"
  if ! mutate_copy "$1" "$2" "$m" > "$WORK/m.out"; then printf '%s' "$(cat "$WORK/m.out")"; return; fi
  if "$3" "$m"; then printf 'NOT caught'; else printf 'caught'; fi
}
mut_row() { # <label> <from> <to> <check-fn>
  local v
  v="$(mut_verdict "$2" "$3" "$4")"
  cases=$((cases + 1))
  if [[ "$v" == caught ]]; then pass "mutant: $1 is caught"; else fail "mutant: $1 ($v)"; fi
}
row_forged_refused() { reset_fx; BKM_SUT="$1" run_bkm BKM_LINE="${LINE_OK}\"x"; [[ "$RC" -eq 65 ]] && ! posted; }
row_token_off_argv() { reset_fx; BKM_SUT="$1" run_bkm; [[ "$RC" -eq 0 ]] && ! grep -qF -- "$TOKEN" "$FX/curl.argv"; }
row_402_fails() { reset_fx; printf 402 > "$FX/code"; BKM_SUT="$1" run_bkm; [[ "$RC" -eq 75 ]]; }
row_one_key() { reset_fx; BKM_SUT="$1" run_bkm; [[ "$RC" -eq 0 && "$(jq -c keys <<< "$(body_of)" 2>/dev/null)" == '["message"]' ]]; }
row_bad_token() { reset_fx; printf 'LOGS_TOKEN=a"b\nLOGS_INGEST_URL=%s\n' "$URL" > "$FX/env"; BKM_SUT="$1" run_bkm; [[ "$RC" -eq 78 ]] && ! posted; }
row_delivered() { reset_fx; BKM_SUT="$1" run_bkm; [[ "$RC" -eq 0 && ! -s "$FX/curl.refused" ]]; }
row_file_token_unexported() { reset_fx; BKM_SUT="$1" run_bkm LOGS_TOKEN=t0kenFromTheEnvironment LOGS_INGEST_URL=https://elsewhere.invalid/; [[ "$RC" -eq 0 ]] && ! grep -qF -- "$TOKEN" "$FX/curl.env"; }
row_default_apt() { reset_fx; BKM_SUT="$1" run_bkm HKM_APT_TIMEOUT_S=; [[ "$RC" -eq 0 && "$(cat "$FX/timeout.argv" 2>/dev/null)" == "-k 2 20 $APT_ARGV" ]]; }
row_uptime0_body() { reset_fx; BKM_SUT="$1" run_bkm BKM_LINE="${LINE_OK/uptime_s=4242/uptime_s=0}"; [[ "$RC" -eq 0 && "$(msg_of)" == "${LINE_OK/uptime_s=4242/uptime_s=0}" ]]; }
row_long_uptime() { reset_fx; printf '1234567.5 1.0\n' > "$FX/uptime"; BKM_SUT="$1" run_bkm; [[ "$RC" -eq 0 && "$(msg_of)" == "${LINE_OK/uptime_s=4242/uptime_s=1234567}" ]]; }
row_foreign_url() { reset_fx; printf 'LOGS_TOKEN=%s\nLOGS_INGEST_URL=https://s0000001.logs-fixture.test/\n' "$TOKEN" > "$FX/env"; BKM_SUT="$1" run_bkm; [[ "$RC" -eq 78 ]] && ! posted; }
ok "mutation instrument: every row passes on the real emitter" "$(row_forged_refused "$SUT" && row_token_off_argv "$SUT" && row_402_fails "$SUT" && row_one_key "$SUT" && row_bad_token "$SUT" && row_delivered "$SUT" && row_file_token_unexported "$SUT" && row_default_apt "$SUT" && row_uptime0_body "$SUT" && row_long_uptime "$SUT" && row_foreign_url "$SUT"; echo $?)"
eq "mutation instrument canary: a harmless edit is reported NOT caught" "$(mut_verdict '# ── Post: the token on stdin only' '# ── Post (canary): the token on stdin only' row_one_key)" "NOT caught"
ok "mutation instrument canary: an anchor that is not in the emitter reports did not land" "$([[ "$(mut_verdict 'no-such-anchor-in-the-emitter' 'x' row_one_key)" == "did not land"* ]]; echo $?)"
mut_row "the grammar regex loses its end anchor" 'sec_updates=(unknown|[0-9]{1,9})$' 'sec_updates=(unknown|[0-9]{1,9})' row_forged_refused
mut_row "the token rides argv as -H" "-K - \"\$LOGS_INGEST_URL\"" "-H \"Authorization: Bearer \$LOGS_TOKEN\" -K - \"\$LOGS_INGEST_URL\"" row_token_off_argv
mut_row "a 4xx counted as delivered" '  2[0-9][0-9]) ' '  [24][0-9][0-9]) ' row_402_fails
mut_row "the body gains a dt key" "'{\"message\":\"%s\"}'" "'{\"message\":\"%s\",\"dt\":\"now\"}'" row_one_key
mut_row "the token charset check dropped" '! [[ "$LOGS_TOKEN" =~ ^[A-Za-z0-9]+$ ]]; then' 'false; then' row_bad_token
mut_row "curl loses -w '%{http_code}'" " -o /dev/null -w '%{http_code}' " " -o /dev/null " row_delivered
mut_row "curl loses -o /dev/null" " -o /dev/null -w " " -w " row_delivered
mut_row "curl loses the Content-Type header" "-H 'Content-Type: application/json' " "" row_delivered
mut_row "curl loses --noproxy '*'" "--noproxy '*' " "" row_delivered
mut_row "curl's --max-time 20 becomes 2000" "--max-time 20 " "--max-time 2000 " row_delivered
mut_row "the early unset of an inherited export dropped" 'unset LOGS_TOKEN LOGS_INGEST_URL
' ': removed
' row_file_token_unexported
mut_row "the default apt budget raised to 600" 'APT_TIMEOUT=20' 'APT_TIMEOUT=600' row_default_apt
mut_row "timeout's KILL escalation (-k 2) dropped" 'timeout -k 2 "$APT_TIMEOUT"' 'timeout "$APT_TIMEOUT"' row_default_apt
mut_row "the posted body diverges from the printed line for uptime 0" "printf '{\"message\":\"%s\"}' \"\$line\"" "printf '{\"message\":\"%s\"}' \"\${line/ uptime_s=0 / uptime_s=7 }\"" row_uptime0_body
mut_row "the refusal regex narrows uptime to 6 digits" 'uptime_s=(unknown|[0-9]{1,12})' 'uptime_s=(unknown|[0-9]{1,6})' row_long_uptime
mut_row "the URL check admits any https host" '=~ ^https://s[0-9]+\.[a-z0-9-]+\.betterstackdata\.com/$ ]]' '=~ ^https://[a-z0-9.-]+/$ ]]' row_foreign_url

echo "=== instrument: the curl stub refused nothing the real emitter sent ==="
eq "no real-emitter run was refused by the modelled-argv stub" "$(cat "$WORK/refused.all" 2>/dev/null)" ""

echo "=== static: no durable real-world strings ==="
no "suite/emitter carry no kernel-shaped string outside the synthesized 9.9.9 family" \
  "$(grep -hoE '[0-9]+\.[0-9]+\.[0-9]+-[0-9]+-[a-z]+' "$SUT" "${BASH_SOURCE[0]}" | grep -vE '^9\.9\.9-' > /dev/null; echo $?)"

echo
# MIN_CASES is the measured count; a `-lt` floor (only a removed assertion trips it), moved up by hand when rows are added.
MIN_CASES=184
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'bastion-kernel-marker: FAIL (only %d assertions ran; floor %d - the suite may have been truncated)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf 'bastion-kernel-marker: FAIL (accounting: passes+fails=%d != cases=%d; a verdict helper was neutered)\n' "$((passes + fails))" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'bastion-kernel-marker: FAIL (%d of %d assertions failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf '%d assertions passed\n' "$cases"
printf 'bastion-kernel-marker: PASS\n'
