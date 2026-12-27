#!/usr/bin/env bash
# Suite for bastion-jump-log.sh (#12867 J-log, Guard 1 of its plan): mapping, cursor, refusal, transport and seam rows.
#
# PROPERTY. No line reaches the ingest unless it matches one of the anchored SOLEUR_BASTION_JUMP v=1 grammars; a
# selected line the mappers cannot admit is posted as event=refused, never as its text; the stored cursor never
# passes an undelivered line; a delivered line is posted again only after an interruption between its 2xx and the
# cursor write, a failed state write, or a re-read from the journal head (the reader drops exact copies); the post is
# the kernel marker's statement
# (the token only on curl's stdin, only a 2xx delivered).
#
# CONTRACT (the emitter's own header points here). Lines: `SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=<hex32>
# ts=<µs> event=<kind> ...`, kinds start (once per boot, cursor=fresh|resumed), accept (src, key_fp, pid), failed
# (reason=publickey|invalid_user|not_allowed|preauth, src=<ipv4|unparsed>), open (the nft log row's kernel line,
# dst=<ipv4>:22; the row matches jump-set members only), denied (a forward outside PermitOpen: src only, never the
# client's host text), refused
# (unit=ssh|kernel|unknown: a selected line no mapper admits; its text never leaves the host), gap (the stored
# cursor is gone: since=<µs|unknown>; or journald's "Suppressed N messages from <sshd's unit or scope>" or "Missed N
# kernel messages" notice: since=unknown)
# and alive (no post for an hour, only after a complete read: an idle hour is distinguishable from a stop). Read:
# `journalctl _EXE=<sshd> + _TRANSPORT=kernel + MESSAGE_ID=<journald suppressed|kernel missed> -o export` (sshd by
# its executable, a field the sender cannot set: after login, logind moves sshd into session-N.scope, so its unit is
# not ssh.service)
# after the stored cursor, which is checked first with --cursor (journalctl seeks silently past a rotated cursor,
# measured; a lookup that fails or times out with nothing returned exits 75 and keeps the cursor). The cursor moves (tmp + mv) only after a 2xx; at most 50 posts and 30 s of posting per run; a binary
# export field is refused, passed and ends the run.
# Exit: 0 clean, 75 not delivered or journalctl failed, 65 a refused line, 78 xtrace/config/state, 64 usage.
#
# INSTRUMENT. A PATH-shimmed journalctl serves a fixture journal in the export format and answers ONLY the two argv
# shapes the emitter is modelled to send (the --cursor lookup and the filtered read, with or without --after-cursor);
# any other argv exits 64 and is logged to $BJL_FX/journalctl.refused. A PATH-shimmed curl records each call (argv,
# stdin, environment, body) and answers per call from $BJL_FX/codes (one line per call, default 202) ONLY for the
# modelled argv; anything else exits 64 into $BJL_FX/curl.refused. Every real-emitter run must leave both refused
# logs empty. Seams are honoured only under BJL_TEST=1; a row proves them inert. Every address, key fingerprint,
# cursor, boot id, token and URL here is synthesized; the message SHAPES are the ones captured from OpenSSH 9.6p1
# (knowledge-base/project/specs/archive/20261208-083217-feat-feat-12867-jump-pr/jlog-evidence.md).
#
# ANTI-VACUITY. `cases` moves at every assertion call site; mutation rows edit a COPY of the emitter and must report
# "did not land" when the edit is a no-op; the floor and passes+fails==cases are reported by printf + exit.
# shellcheck disable=SC2016,SC2319  # single-quoted mutation anchors are literal source text; "$(cond; echo $?)" turns a condition into an rc argument
set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$SCRIPT_DIR/bastion-jump-log.sh"
BKM="$SCRIPT_DIR/bastion-kernel-marker.sh"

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

[[ -f "$SUT" ]] || { printf 'bastion-jump-log: FAIL (the emitter %s is missing)\n' "$SUT" >&2; exit 1; }
[[ -f "$BKM" ]] || { printf 'bastion-jump-log: FAIL (the kernel marker %s is missing; the post parity needs it)\n' "$BKM" >&2; exit 1; }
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

WORK="$(mktemp -d "${TMPDIR}/bastion-jump-log-test.XXXXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
cleanup() { [[ -n "${WORK:-}" && -d "$WORK" ]] && rm -rf "$WORK"; return 0; }
trap cleanup EXIT
STUBS="$WORK/stubs"; FX="$WORK/fx"; STATE="$WORK/state"
mkdir -p "$STUBS" "$FX" "$STATE"

TOKEN='FixtureTok3nJumpLog0000'
URL='https://s0000001.fixture-region.betterstackdata.com/'
BOOT_A='0123456789abcdef0123456789abcdef'
BOOT_B='fedcba9876543210fedcba9876543210'
SEQID='aaaaaaaabbbbbbbbccccccccdddddddd'
FP='SHA256:FixtureFingerprintFixtureFingerprintFixture'
SRC='10.0.1.11'
FIELDS_ARG='--output-fields=__CURSOR,__REALTIME_TIMESTAMP,_TRANSPORT,_EXE,_PID,MESSAGE'

# The journalctl stub: the fixture journal is $BJL_FX/journal (export entries, blank-line separated, each with a
# __CURSOR whose i= is the entry's hex sequence number). Two modelled shapes only.
cat > "$STUBS/journalctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$BJL_FX/journalctl.calls"
# SIGPIPE's disposition as journalctl sees it (systemd services start with it ignored; a lookup that relies on sed's q
# then reads to the end of the journal).
# Read with builtins: awk and other tools set their own SIGPIPE handling and would report that instead.
# One read into a variable: /proc rebuilds the file on every read, so a line-by-line loop can lose SigIgn
# (#14555; measured in PR #14764: 26 to 42 of 3000 such reads lost it, and none with one read).
st=""; { st="$(</proc/$$/status)"; } 2>/dev/null
sig=""; while read -r k v; do [[ "$k" == SigIgn: ]] && sig="$v"; done <<< "$st"
printf '%s\n' "${sig:-unknown}" >> "$BJL_FX/journalctl.sigign"
emit_from() { # <mode: at|after|all> <cursor>: print whole entries from the fixture journal
  awk -v mode="$1" -v want="$2" '
    function seq(c,   m) { if (match(c, /;i=[0-9a-f]+;/)) return strtonum("0x" substr(c, RSTART + 3, RLENGTH - 4)); return -1 }
    BEGIN { RS = ""; ORS = "\n\n"; ws = seq(want) }
    {
      split($0, ls, "\n"); c = ls[1]; sub(/^__CURSOR=/, "", c)
      if (mode == "all") { print; next }
      s = seq(c)
      if (mode == "after" && s > ws) print
      if (mode == "at" && s >= ws) print
    }' "$BJL_FX/journal" 2>/dev/null
}
if [[ $# -eq 5 && "$1" == --cursor=* && "$2" == -o && "$3" == export && "$4" == --no-pager && "$5" == --output-fields=__CURSOR ]]; then
  [[ -f "$BJL_FX/journalctl.seek_fail" ]] && { echo 'Failed to seek to cursor: Invalid argument' >&2; exit 1; }
  [[ -f "$BJL_FX/journalctl.probe_rc" ]] && exit "$(cat "$BJL_FX/journalctl.probe_rc")"
  emit_from at "${1#--cursor=}" | sed -n '/^__CURSOR=/p'
  exit 0
fi
want=(_EXE=/usr/sbin/sshd _EXE=/usr/lib/openssh/sshd-session _EXE=/usr/lib/openssh/sshd-auth + _TRANSPORT=kernel + MESSAGE_ID=a596d6fe7bfa4994828e72309e95d61e MESSAGE_ID=e9bf28e6e834481bb6f48f548ad13606 -o export --no-pager "$BJL_FIELDS_ARG")
got=("$@")
after=""
if [[ "${#got[@]}" -eq $((${#want[@]} + 1)) && "${got[-1]}" == --after-cursor=* ]]; then after="${got[-1]#--after-cursor=}"; unset 'got[-1]'; fi
if [[ "${got[*]}" == "${want[*]}" && "${#got[@]}" -eq "${#want[@]}" ]]; then
  [[ -f "$BJL_FX/journalctl.rc" ]] && exit "$(cat "$BJL_FX/journalctl.rc")"
  # journal.raw: the read's bytes verbatim (a read cut mid-line, as timeout or head -c leaves it), then exit 124.
  [[ -f "$BJL_FX/journal.raw" ]] && { cat "$BJL_FX/journal.raw"; exit 124; }
  if [[ -n "$after" ]]; then emit_from after "$after"; else emit_from all ""; fi
  exit 0
fi
printf 'refused argv: %s\n' "$*" >> "$BJL_FX/journalctl.refused"
exit 64
STUB
# The curl stub: one record per call; the modelled argv only.
cat > "$STUBS/curl" <<'STUB'
#!/usr/bin/env bash
n="$(cat "$BJL_FX/curl.n" 2>/dev/null || echo 0)"; n=$((n + 1)); printf '%s\n' "$n" > "$BJL_FX/curl.n"
printf '%s\n' "$@" > "$BJL_FX/curl.argv"
cat > "$BJL_FX/curl.stdin"
env > "$BJL_FX/curl.env"
want=(--disable --noproxy '*' --proto =https --tlsv1.2 -sS --max-time 20 -H 'Content-Type: application/json' \
  --data-binary @BODY@ -o /dev/null -w '%{http_code}' -K - @URL@)
got=("$@")
bad=0
if [[ "${#got[@]}" -ne "${#want[@]}" ]]; then
  bad=1
else
  for i in "${!want[@]}"; do
    case "${want[$i]}" in
      @BODY@) [[ "${got[$i]}" == '{"message":"'*'"}' ]] || bad=1; body="${got[$i]}" ;;
      @URL@) [[ "${got[$i]}" == https://*/ ]] || bad=1 ;;
      *) [[ "${got[$i]}" == "${want[$i]}" ]] || bad=1 ;;
    esac
  done
fi
if [[ "$bad" -ne 0 ]]; then printf 'refused argv: %s\n' "$*" >> "$BJL_FX/curl.refused"; exit 64; fi
code="$(sed -n "${n}p" "$BJL_FX/codes" 2>/dev/null)"; [[ -n "$code" ]] || code=202
rc="$(sed -n "${n}p" "$BJL_FX/rcs" 2>/dev/null)"; [[ -n "$rc" ]] || rc=0
[[ -f "$BJL_FX/curl.sleep" ]] && sleep "$(cat "$BJL_FX/curl.sleep")"
printf '%s\t%s\n' "$code" "$body" >> "$BJL_FX/curl.bodies"
printf '%s' "$code"
exit "$rc"
STUB
chmod +x "$STUBS/journalctl" "$STUBS/curl"

reset_fx() {
  rm -rf "${FX:?}"/* "${STATE:?}"/* "$STATE"/.[!.]* 2> /dev/null
  printf 'LOGS_TOKEN=%s\nLOGS_INGEST_URL=%s\n' "$TOKEN" "$URL" > "$FX/env"
  printf '%s\n' "${BOOT_A:0:8}-${BOOT_A:8:4}-${BOOT_A:12:4}-${BOOT_A:16:4}-${BOOT_A:20}" > "$FX/boot_id"
  : > "$FX/journal"
}
cur() { printf 's=%s;i=%x;b=%s;m=%x;t=%x;x=%016x' "$SEQID" "$1" "$BOOT_A" "$((1000 + $1))" "$((1796600000000000 + $1))" "$1"; }
ts_of() { printf '%s' "$((1796600000000000 + $1))"; }
ent() { # <seq> <ssh|sess|auth|kernel|other|driver> <message> [pid]: append one export entry to the fixture journal
  local tr=syslog unit=ssh.service exe=/usr/sbin/sshd
  case "$2" in
    sess) unit=session-3.scope; exe=/usr/lib/openssh/sshd-session ;;
    auth) unit=ssh.service; exe=/usr/lib/openssh/sshd-auth ;;
    kernel) tr=kernel; unit=""; exe="" ;;
    other) unit=cron.service; exe=/usr/bin/python3.12 ;;
    driver) tr=driver; unit=systemd-journald.service; exe=/usr/lib/systemd/systemd-journald ;;
  esac
  {
    printf '__CURSOR=%s\n__REALTIME_TIMESTAMP=%s\n__MONOTONIC_TIMESTAMP=%s\n_BOOT_ID=%s\n_TRANSPORT=%s\n' "$(cur "$1")" "$(ts_of "$1")" "$((1000 + $1))" "$BOOT_A" "$tr"
    [[ -n "$unit" ]] && printf '_SYSTEMD_UNIT=%s\n' "$unit"
    [[ -n "$exe" ]] && printf '_EXE=%s\n' "$exe"
    printf '_PID=%s\nMESSAGE=%s\n\n' "${4:-4242}" "$3"
  } >> "$FX/journal"
}
acc() { printf 'Accepted publickey for soleur-jump from %s port %s ssh2: ED25519 %s' "${2:-$SRC}" "${1:-40001}" "$FP"; }
# run_bjl [extra env assignments...]: stdout -> OUT, stderr -> ERR, exit -> RC; the caller's PATH is a decoy.
run_bjl() {
  OUT="$(env -i PATH=/nonexistent-caller-path HOME=/nonexistent BJL_TEST=1 BJL_FX="$FX" BJL_FIELDS_ARG="$FIELDS_ARG" \
    BJL_STUB_BIN_DIR="$STUBS" BJL_ENV_FILE="$FX/env" BJL_STATE_DIR="$STATE" \
    BJL_BOOT_ID_FILE="$FX/boot_id" "$@" ${BJL_IGNPIPE:+"$BASH" -c 'trap "" PIPE; exec "$0" "$1"'} "$BASH" "${BJL_SUT:-$SUT}" 2> "$WORK/stderr")"
  RC=$?
  ERR="$(cat "$WORK/stderr")"
  if [[ -z "${BJL_SUT:-}" ]]; then
    [[ -s "$FX/curl.refused" ]] && cat "$FX/curl.refused" >> "$WORK/refused.all"
    [[ -s "$FX/journalctl.refused" ]] && cat "$FX/journalctl.refused" >> "$WORK/refused.all"
  fi
  rm -f "$FX/curl.refused" "$FX/journalctl.refused"
}
# msgs: the .message of every delivered (2xx) post, in order; all_msgs: every attempted post.
msgs() { awk -F'\t' '$1 ~ /^2/ { print $2 }' "$FX/curl.bodies" 2>/dev/null | jq -r '.message' 2>/dev/null; }
all_msgs() { cut -f2- "$FX/curl.bodies" 2>/dev/null | jq -r '.message' 2>/dev/null; }
events() { msgs | sed -E 's/^SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=[0-9a-f]{32} ts=[0-9]+ event=//'; }
stored_cursor() { cat "$STATE/cursor" 2>/dev/null; }
new_run() { rm -f "$FX/curl.bodies" "$FX/curl.n" "$FX/codes" "$FX/rcs"; }
H="SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT_A"

echo "=== a first run: start, then one accept ==="
reset_fx; ent 1 ssh "$(acc)" 777; run_bjl
eq "first run: exit 0" "$RC" "0"
eq "first run: start then accept" "$(events)" "start cursor=fresh
accept src=$SRC key_fp=$FP pid=777"
reset_fx; ent 1 auth "$(acc)" 888; run_bjl
eq "OpenSSH 10.2p1 sshd-auth split binary: accept maps cleanly" "$RC/$(events | sed -n 2p)" "0/accept src=$SRC key_fp=$FP pid=888"
reset_fx; ent 1 ssh "$(acc)" 777; run_bjl
eq "first run: the accept line carries the entry's own timestamp" "$(msgs | sed -n 2p)" "$H ts=$(ts_of 1) event=accept src=$SRC key_fp=$FP pid=777"
ok "first run: the start line carries a µs timestamp" "$([[ "$(msgs | sed -n 1p)" =~ ^"$H"\ ts=[0-9]{16}\ event=start\ cursor=fresh$ ]]; echo $?)"
eq "first run: the cursor is the accept entry's" "$(stored_cursor)" "$(cur 1)"
eq "first run: the boot id is recorded" "$(cat "$STATE/boot_id" 2>/dev/null)" "$BOOT_A"
eq "first run: stdout is the delivered lines" "$OUT" "$(msgs)"
eq "first run: stderr is empty" "$ERR" ""
eq "first run: the read had no --after-cursor (the journal head)" "$(grep -c -- '--after-cursor' "$FX/journalctl.calls")" "0"
new_run; run_bjl
eq "second run: exit 0 and nothing posted" "$RC/$(cat "$FX/curl.n" 2>/dev/null || echo 0)" "0/0"
eq "second run: the read starts after the stored cursor" "$(tail -n 1 "$FX/journalctl.calls")" "_EXE=/usr/sbin/sshd _EXE=/usr/lib/openssh/sshd-session _EXE=/usr/lib/openssh/sshd-auth + _TRANSPORT=kernel + MESSAGE_ID=a596d6fe7bfa4994828e72309e95d61e MESSAGE_ID=e9bf28e6e834481bb6f48f548ad13606 -o export --no-pager $FIELDS_ARG --after-cursor=$(cur 1)"
eq "second run: the cursor was looked up first" "$(sed -n 2p "$FX/journalctl.calls" 2>/dev/null; true)" "--cursor=$(cur 1) -o export --no-pager --output-fields=__CURSOR"

echo "=== the transport (the kernel marker's post) ==="
reset_fx; ent 1 ssh "$(acc)"; run_bjl
eq "curl writes the status with -w '%{http_code}'" "$(awk 'p { print; exit } $0 == "-w" { p = 1 }' "$FX/curl.argv")" '%{http_code}'
eq "stdin carries exactly the bearer header config line" "$(cat "$FX/curl.stdin")" "header = \"Authorization: Bearer $TOKEN\""
no "the token is nowhere in curl's argv" "$(grep -qF -- "$TOKEN" "$FX/curl.argv"; echo $?)"
no "the token is nowhere in the environment curl sees" "$(grep -qF -- "$TOKEN" "$FX/curl.env"; echo $?)"
no "no LOGS_ variable reaches curl's environment" "$(grep -qE '^LOGS_(TOKEN|INGEST_URL)=' "$FX/curl.env"; echo $?)"
eq "the URL is the env file's, last on argv" "$(tail -n 1 "$FX/curl.argv")" "$URL"
eq "each body is a one-key JSON object" "$(cut -f2- "$FX/curl.bodies" | jq -c 'keys' | sort -u)" '["message"]'
no "the token is not printed" "$(grep -qF -- "$TOKEN" <<< "$OUT$ERR"; echo $?)"
# Parity: the post statement (body build through the code check) equals the kernel marker's, line for line, with
# indentation ignored and only the kernel marker's `unset LOGS_TOKEN` (a one-shot emitter's) dropped.
post_block() { # <file>
  awk '/^[[:space:]]*body="\$\(printf .\{"message":"%s"\}. "\$line"\)"$/ { p = 1 } p { sub(/^[[:space:]]+/, ""); if ($0 != "unset LOGS_TOKEN") print } p && /code=000$/ { exit }' "$1"
}
eq "parity: the post statement is the kernel marker's" "$(post_block "$SUT")" "$(post_block "$BKM")"
ok "parity: the extracted block is the six-line statement (not an empty match on both sides)" "$([[ "$(post_block "$BKM" | wc -l)" -eq 6 ]]; echo $?)"
# Parity of the env-file read (token and URL checks) and the startup guards, with the program name normalised.
env_block() { # <file>
  awk '/^mapfile -t toks < / { p = 1 } p { gsub(/bastion-(kernel-marker|jump-log): /, "PROG: "); print } p && /LOGS_TOKEN is missing, repeated or malformed/ { n = 1; next } n && /^fi$/ { exit }' "$1"
}
start_block() { # <file>
  awk '/^case "\$-" in$/ { p = 1 } p && /^#/ { next } p { gsub(/bastion-(kernel-marker|jump-log): /, "PROG: "); print } p && /^unset LOGS_TOKEN LOGS_INGEST_URL$/ { exit }' "$1"
}
eq "parity: the env-file read is the kernel marker's" "$(env_block "$SUT")" "$(env_block "$BKM")"
ok "parity: the env-file block is not an empty match (14 lines)" "$([[ "$(env_block "$BKM" | wc -l)" -eq 14 ]]; echo $?)"
eq "parity: the startup guards (xtrace refusal, umask, early unset) are the kernel marker's" "$(start_block "$SUT")" "$(start_block "$BKM")"
ok "parity: the startup block is not an empty match" "$([[ "$(start_block "$BKM" | wc -l)" -ge 5 ]]; echo $?)"
reset_fx; ent 1 ssh "$(acc)"; run_bjl LOGS_TOKEN=t0kenFromTheEnvironment LOGS_INGEST_URL=https://elsewhere.invalid/
eq "an inherited LOGS_TOKEN export: the run uses the file's values" "$RC/$(tail -n 1 "$FX/curl.argv")" "0/$URL"
no "an inherited LOGS_TOKEN export: the file's token does not reach curl's environment" "$(grep -qF -- "$TOKEN" "$FX/curl.env"; echo $?)"
eq "one curl call site in the emitter" "$(grep -cE '(^|[^-])\bcurl --disable' "$SUT")" "1"
eq "one mv in the emitter (the one state write)" "$(grep -v '^[[:space:]]*#' "$SUT" | grep -cE '(^|[[:space:];&|])mv ')" "1"

echo "=== only a 2xx is delivered; the cursor holds at the last delivered line ==="
reset_fx
for i in 1 2 3 4 5; do ent "$i" ssh "$(acc "4000$i")"; done
printf '202\n202\n202\n503\n' > "$FX/codes"   # call 1 is start; call 4 is entry 3
run_bjl
eq "503 on line 3 of 5: exit 75" "$RC" "75"
eq "503 on line 3 of 5: lines 1-2 delivered after the start" "$(events | cut -d' ' -f1 | tr '\n' ' ')" "start accept accept "
eq "503 on line 3 of 5: the cursor is after line 2" "$(stored_cursor)" "$(cur 2)"
ok "503: names the answer on stderr" "$([[ "$ERR" == *"bastion-jump-log: ingest http=503"* ]]; echo $?)"
new_run; run_bjl
eq "next run: exit 0" "$RC" "0"
eq "next run: lines 3-5 are posted, nothing again" "$(events | sed -E 's/.* port ([0-9]+).*/\1/; s/^accept src=[^ ]+ key_fp=[^ ]+ pid=([0-9]+)$/x/' | tr '\n' ' ')" "x x x "
eq "next run: three posts, no start (same boot)" "$(cat "$FX/curl.n")" "3"
eq "next run: the cursor is after line 5" "$(stored_cursor)" "$(cur 5)"
answer() { # <label> <code> <curl-rc>
  reset_fx; ent 1 ssh "$(acc)"; printf '202\n%s\n' "$2" > "$FX/codes"; printf '0\n%s\n' "$3" > "$FX/rcs"
  run_bjl
  eq "$1: exit 75" "$RC" "75"
  eq "$1: the cursor did not move" "$(stored_cursor)" ""
  no "$1: the token is not printed" "$(grep -qF -- "$TOKEN" <<< "$OUT$ERR"; echo $?)"
}
answer "429" 429 0
answer "402 (quota)" 402 0
answer "a stalled server (curl 28)" 000 28
answer "a reset connection (curl 56)" 000 56
answer "a 2xx with a failed curl" 202 18
reset_fx; ent 1 ssh "$(acc)"; printf '500\n' > "$FX/codes"; run_bjl
eq "a failed start post: exit 75, no boot id, nothing else posted" "$RC/$(cat "$STATE/boot_id" 2>/dev/null)/$(cat "$FX/curl.n")" "75//1"

echo "=== mapping: each sshd and kernel shape ==="
reset_fx
ent 1 ssh "pam_unix(sshd:session): session opened for user soleur-jump(uid=999) by soleur-jump(uid=0)"
ent 2 ssh "Connection closed by authenticating user soleur-jump $SRC port 42582 [preauth]"
ent 3 ssh "Invalid user nobodyx from $SRC port 42586"
ent 4 ssh "Connection closed by invalid user nobodyx $SRC port 42586 [preauth]"
ent 5 ssh "User root from $SRC not allowed because not listed in AllowUsers"
ent 6 ssh "Connection reset by $SRC port 42602"
ent 7 ssh "Connection closed by $SRC port 42603 [preauth]"
ent 8 ssh "Received request from $SRC port 42552 to connect to host 127.0.0.1 port 2299, but the request was denied."
ent 9 ssh "Received request from $SRC port 42566 to connect to host 10.0.1.20 port 22, but the request was denied."
ent 10 ssh "error: kex_exchange_identification: read: Connection reset by peer"
ent 11 kernel "soleur-jump-open IN= OUT=enp7s0 SRC=10.0.1.70 DST=10.0.1.20 LEN=60 TOS=0x00 PREC=0x00 TTL=64 ID=1 DF PROTO=TCP SPT=40000 DPT=22 WINDOW=64240 RES=0x00 SYN URGP=0"
ent 12 kernel "soleur-jump-open IN= OUT=enp7s0 SRC=10.0.1.70 DST=10.0.1.99 LEN=60 TOS=0x00 PREC=0x00 TTL=64 ID=1 DF PROTO=TCP SPT=40001 DPT=22 WINDOW=64240 RES=0x00 SYN URGP=0"
ent 13 kernel "audit: type=1400 audit(0.0:1): some other kernel line"
ent 14 other "Accepted publickey for soleur-jump from 6.6.6.6 port 1 ssh2: ED25519 $FP"
ent 15 driver "Suppressed 1234 messages from ssh.service"
ent 16 driver "Suppressed 7 messages from cron.service"
ent 17 sess "Received request from $SRC port 42570 to connect to host 10.0.1.12 port 22, but the request was denied."
ent 18 driver "Missed 12 kernel messages"
ent 19 driver "Suppressed 40 messages from /system.slice/ssh.service"
ent 20 other "Accepted publickey for soleur-jump from 6.6.6.7 port 1 ssh2: ED25519 $FP"
ent 21 ssh "pam_unix(sshd:session): session closed for user soleur-jump"
run_bjl
eq "mapping: exit 0" "$RC" "0"
eq "mapping: one line per jump shape, in order, the rest skipped (a python process's Accepted line included)" "$(events)" "start cursor=fresh
failed reason=publickey src=$SRC
failed reason=invalid_user src=$SRC
failed reason=not_allowed src=$SRC
failed reason=preauth src=$SRC
failed reason=preauth src=$SRC
denied src=$SRC
denied src=$SRC
open dst=10.0.1.20:22
open dst=10.0.1.99:22
gap since=unknown
denied src=$SRC
gap since=unknown
gap since=unknown"
eq "mapping: the trailing skipped entries are passed (cursor at the last entry read)" "$(stored_cursor)" "$(cur 21)"
MAPPED_N="$(events | grep -vc '^start ')"
eq "mapping: 13 lines mapped from 21 fixtures (a mapper returning nothing reds here)" "$MAPPED_N" "13"

echo "=== client-supplied text never leaves the host ==="
reset_fx
ent 1 ssh "Invalid user a\"b from 6.6.6.6 port 1 from $SRC port 5555"
ent 2 ssh "Received request from $SRC port 1 to connect to host evil\"host port 22, but the request was denied."
ent 3 ssh "User x\"y from $SRC not allowed because not listed in AllowUsers"
ent 4 ssh "Invalid user nobody"
run_bjl
eq "injection: exit 0 and the source read from the right" "$RC/$(events | tr '\n' '|')" "0/start cursor=fresh|failed reason=invalid_user src=$SRC|denied src=$SRC|failed reason=not_allowed src=$SRC|failed reason=invalid_user src=unparsed|"
no "injection: no posted line carries a quote or a user name" "$(all_msgs | grep -E '"|nobody|evil|a.b|x.y' >/dev/null; echo $?)"

echo "=== the grammar, alone (BJL_CHECK_LINE) ==="
gram() { # <label> <line> <want-rc>
  env -i PATH=/usr/bin:/bin BJL_TEST=1 BJL_CHECK_LINE="$2" "$BASH" "${BJL_SUT:-$SUT}" > /dev/null 2>&1
  eq "grammar [$1]" "$?" "$3"
}
G="$H ts=1796600000000001 event="
gram "start fresh" "${G}start cursor=fresh" 0
gram "accept" "${G}accept src=$SRC key_fp=$FP pid=1" 0
gram "failed not_allowed" "${G}failed reason=not_allowed src=$SRC" 0
gram "failed unparsed" "${G}failed reason=preauth src=unparsed" 0
gram "open" "${G}open dst=10.0.1.20:22" 0
gram "open other (no longer a value)" "${G}open dst=other:22" 65
gram "denied" "${G}denied src=unparsed" 0
gram "denied with a dst" "${G}denied src=$SRC dst=10.0.1.20" 65
gram "refused kernel" "${G}refused unit=kernel" 0
gram "gap unknown" "${G}gap since=unknown" 0
gram "alive" "${G}alive" 0
gram "alive with a field" "${G}alive x=1" 65
gram "a quote in key_fp" "${G}accept src=$SRC key_fp=${FP:0:49}\" pid=1" 65
gram "a backslash in key_fp" "${G}accept src=$SRC key_fp=${FP:0:49}\\\\ pid=1" 65
gram "a user name as src" "${G}failed reason=invalid_user src=root" 65
gram "an unknown reason" "${G}failed reason=password src=$SRC" 65
gram "a host name as dst" "${G}denied src=$SRC dst=evil.test" 65
gram "a trailing space" "${G}start cursor=fresh " 65
gram "a second line" "${G}start cursor=fresh"$'\n'"${G}start cursor=fresh" 65
gram "a control character" "${G}refused unit=ssh"$'\t' 65
gram "role=web" "${G/role=bastion/role=web}start cursor=fresh" 65
gram "a short boot id" "${G/$BOOT_A/0123}start cursor=fresh" 65
gram "an unknown event" "${G}login src=$SRC" 65

echo "=== refused: a selected line the grammar cannot admit ==="
reset_fx
ent 1 ssh "$(acc)"
ent 2 ssh "Accepted publickey for soleur-jump from $SRC port 4 ssh2: ED25519 SHA256:bad\"quote"
ent 3 ssh "Accepted password for soleur-jump from $SRC port 5 ssh2"
ent 4 kernel "soleur-jump-open IN= OUT=enp7s0 SRC=10.0.1.70 DST=10.0.1.20 PROTO=TCP SPT=1 DPT=2222 SYN"
ent 5 ssh "$(acc 40005)"
run_bjl
eq "refused: exit 65" "$RC" "65"
eq "refused: posted as refused, never as text, and the walk continues" "$(events | cut -d' ' -f1-2 | tr '\n' '|')" "start cursor=fresh|accept src=$SRC|refused unit=ssh|refused unit=ssh|refused unit=kernel|accept src=$SRC|"
eq "refused: the cursor passes the refused lines" "$(stored_cursor)" "$(cur 5)"
ok "refused: says so on stderr" "$([[ "$ERR" == *"refused a line it could not admit"* ]]; echo $?)"
no "refused: no quote in any posted line" "$(all_msgs | grep -F '"' >/dev/null; echo $?)"

echo "=== binary field: refused, the cursor passes it, the run ends ==="
reset_fx; ent 1 ssh "$(acc)"
{
  printf '__CURSOR=%s\n__REALTIME_TIMESTAMP=%s\n__MONOTONIC_TIMESTAMP=1\n_BOOT_ID=%s\n_TRANSPORT=syslog\n_EXE=/usr/sbin/sshd\n_PID=1\nMESSAGE\n' "$(cur 2)" "$(ts_of 2)" "$BOOT_A"
  printf '\x05\x00\x00\x00\x00\x00\x00\x00a\nb\x01c\n\n'
} >> "$FX/journal"
ent 3 ssh "$(acc 40003)"
run_bjl
eq "binary: exit 65, refused unit=ssh, entry 3 not read this run" "$RC/$(events | cut -d' ' -f1-2 | tr '\n' '|')" "65/start cursor=fresh|accept src=$SRC|refused unit=ssh|"
eq "binary: the cursor is the binary entry's" "$(stored_cursor)" "$(cur 2)"
new_run; run_bjl
eq "binary: the next run reads entry 3" "$RC/$(events | cut -d' ' -f1-2)" "0/accept src=$SRC"

echo "=== a read cut mid-line (timeout or the byte cap) ==="
reset_fx; ent 1 ssh "$(acc)"; cp "$FX/journal" "$FX/journal.raw"
printf '__CURSOR=%s\n__REALTIME_TIMESTAMP=%s\n_TRANSPORT=syslog\n_SYSTEMD_UN' "$(cur 2)" "$(ts_of 2)" >> "$FX/journal.raw"
run_bjl
eq "cut read: exit 0, the partial entry is neither posted nor refused" "$RC/$(events | cut -d' ' -f1-2 | tr '\n' '|')" "0/start cursor=fresh|accept src=$SRC|"
eq "cut read: the cursor stops at the last whole entry" "$(stored_cursor)" "$(cur 1)"

echo "=== gap: the stored cursor is no longer in the journal ==="
reset_fx; for i in 5 6; do ent "$i" ssh "$(acc "4000$i")"; done
printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf '%s\n' "$(cur 2)" > "$STATE/cursor"
run_bjl
eq "gap: one gap line naming the stored cursor's time, then the head read" "$RC/$(events | cut -d' ' -f1-2 | tr '\n' '|')" "0/gap since=$(ts_of 2)|accept src=$SRC|accept src=$SRC|"
eq "gap: the read after the gap had no --after-cursor" "$(tail -n 1 "$FX/journalctl.calls")" "_EXE=/usr/sbin/sshd _EXE=/usr/lib/openssh/sshd-session _EXE=/usr/lib/openssh/sshd-auth + _TRANSPORT=kernel + MESSAGE_ID=a596d6fe7bfa4994828e72309e95d61e MESSAGE_ID=e9bf28e6e834481bb6f48f548ad13606 -o export --no-pager $FIELDS_ARG"
eq "gap: the cursor is after the last entry" "$(stored_cursor)" "$(cur 6)"
new_run; run_bjl
eq "gap: posted once (the next run posts nothing)" "$RC/$(cat "$FX/curl.n" 2>/dev/null || echo 0)" "0/0"
reset_fx; ent 5 ssh "$(acc)"; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf 'not-a-cursor\n' > "$STATE/cursor"
run_bjl
eq "gap: a malformed stored cursor is a gap with since=unknown (no lookup)" "$RC/$(events | head -n 1)/$(grep -c -- '--cursor=' "$FX/journalctl.calls")" "0/gap since=unknown/0"
reset_fx; ent 3 ssh "$(acc)"; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf '%s\n' "$(cur 1)" > "$STATE/cursor"
printf '503\n' > "$FX/codes"; run_bjl
eq "gap: a failed gap post exits 75 and keeps the stored cursor (retried)" "$RC/$(stored_cursor)" "75/$(cur 1)"

reset_fx; ent 3 ssh "$(acc)"; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf '%s\n' "$(cur 1)" > "$STATE/cursor"; printf '124' > "$FX/journalctl.probe_rc"; run_bjl
eq "gap: a cursor lookup that timed out (124) exits 75, posts nothing and keeps the cursor" "$RC/$(cat "$FX/curl.n" 2>/dev/null || echo 0)/$(stored_cursor)" "75/0/$(cur 1)"
reset_fx; ent 3 ssh "$(acc)"; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf '%s\n' "$(cur 1)" > "$STATE/cursor"; : > "$FX/journalctl.seek_fail"; run_bjl
eq "gap: a cursor lookup that fails (1) exits 75 and keeps the cursor" "$RC/$(cat "$FX/curl.n" 2>/dev/null || echo 0)/$(stored_cursor)" "75/0/$(cur 1)"
reset_fx; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf '%s\n' "$(cur 1)" > "$STATE/cursor"; run_bjl
eq "gap: a lookup that answers nothing (exit 0, the journal rotated empty) is a gap" "$RC/$(events | cut -d' ' -f1-2)" "0/gap since=$(ts_of 1)"

echo "=== journalctl gets SIGPIPE back under a service's ignored SIGPIPE ==="
pipe_state() { # one word per recorded journalctl call, in order: default, ignored or unknown
  local m out=""
  while read -r m; do
    if ! [[ "$m" =~ ^[0-9a-f]{16}$ ]]; then out+="unknown "
    elif (( 16#$m & 0x1000 )); then out+="ignored "
    else out+="default "; fi
  done 2>/dev/null < "$FX/journalctl.sigign"
  printf '%s' "${out% }"
}
# 0 when both calls were seen with SIGPIPE at its default. Two calls: the fixture stores a cursor, so the emitter looks
# it up and then reads.
pipe_ok() { [[ "$(pipe_state)" == "default default" ]]; }
reset_fx; ent 1 ssh "$(acc)"; ent 3 ssh "$(acc)"; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf '%s\n' "$(cur 1)" > "$STATE/cursor"
BJL_IGNPIPE=1 run_bjl
eq "ignored SIGPIPE: the run still posts the entry" "$RC/$(events | cut -d' ' -f1-2)" "0/accept src=$SRC"
eq "ignored SIGPIPE: both journalctl calls (lookup and read) ran" "$(grep -c . "$FX/journalctl.sigign")" "2"
eq "ignored SIGPIPE: each journalctl call has SIGPIPE at its default (sed's q ends the lookup)" "$(pipe_state)" "default default"
# The run above takes one path through the emitter. This row covers a call on any other branch, or by absolute path.
eq "every journalctl call in the emitter restores SIGPIPE (shielded calls / other mentions, its error text aside / sourced files)" \
  "$(grep -v '^ *#' "$SUT" | grep -o ' env --default-signal=PIPE journalctl ' | wc -l | tr -d ' ')/$(grep -v '^ *#' "$SUT" | sed 's/ env --default-signal=PIPE journalctl / /g; s/bastion-jump-log: journalctl exited//' | grep -c journalctl)/$(grep -cE '(^|[;&|]) *(source|\.) ' "$SUT")" "2/0/0"
# The check itself, on synthesized records (#14555): a lost record must never read as a clean run.
pipe_rec() { # <mask...>: judge these records; none = no record file
  reset_fx; [[ $# -eq 0 ]] || printf '%s\n' "$@" > "$FX/journalctl.sigign"; pipe_ok
}
PIPE_CLEAN=0000000000000000
ok "SIGPIPE check: two clean records pass" "$(pipe_rec "$PIPE_CLEAN" "$PIPE_CLEAN"; echo $?)"
ok "SIGPIPE check: another ignored signal is not SIGPIPE" "$(pipe_rec 0000000000000004 0000000000000004; echo $?)"
no "SIGPIPE check: one clean record (the other was lost) fails" "$(pipe_rec "$PIPE_CLEAN"; echo $?)"
no "SIGPIPE check: SIGPIPE ignored in the second record, with another signal, fails" "$(pipe_rec "$PIPE_CLEAN" 0000000000001004; echo $?)"
no "SIGPIPE check: a mask the recorder could not read fails" "$(pipe_rec "$PIPE_CLEAN" unknown; echo $?)"
no "SIGPIPE check: three records (an unmodelled extra call) fail" "$(pipe_rec "$PIPE_CLEAN" "$PIPE_CLEAN" "$PIPE_CLEAN"; echo $?)"
no "SIGPIPE check: no record at all fails" "$(pipe_rec; echo $?)"
# The whole block, so another way to read /proc, or a clean mask where "unknown" belongs, is red without the race.
recorder="$(cat <<'RECORDER'
st=""; { st="$(</proc/$$/status)"; } 2>/dev/null
sig=""; while read -r k v; do [[ "$k" == SigIgn: ]] && sig="$v"; done <<< "$st"
printf '%s\n' "${sig:-unknown}" >> "$BJL_FX/journalctl.sigign"
RECORDER
)"
eq "the recorder reads /proc once, into a variable, and records a lost mask as unknown (#14555)" \
  "$(grep -A2 -xF -- "${recorder%%$'\n'*}" "$STUBS/journalctl")/$(grep -v '^ *#' "$STUBS/journalctl" | grep -c /proc/)" "$recorder/1"

echo "=== start: once per boot ==="
reset_fx; ent 1 ssh "$(acc)"; printf '%s\n' "$BOOT_B" > "$STATE/boot_id"; printf '%s\n' "$(cur 1)" > "$STATE/cursor"
run_bjl
eq "a new boot id: start cursor=resumed, then nothing (the cursor holds)" "$RC/$(events)" "0/start cursor=resumed"
eq "a new boot id: recorded" "$(cat "$STATE/boot_id")" "$BOOT_A"
reset_fx; run_bjl
eq "an empty state dir: start cursor=fresh" "$RC/$(events)" "0/start cursor=fresh"

echo "=== alive: one line an hour when idle ==="
reset_fx; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf '%s\n' "$(( $(date +%s) - 4000 ))" > "$STATE/last_post"; run_bjl
eq "idle for over an hour: exit 0 and one alive line" "$RC/$(events)" "0/alive"
ok "alive: last_post moved to now" "$([[ "$(cat "$STATE/last_post")" -ge $(( $(date +%s) - 60 )) ]]; echo $?)"
new_run; run_bjl
eq "alive: not again within the hour" "$RC/$(cat "$FX/curl.n" 2>/dev/null || echo 0)" "0/0"
reset_fx; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf 'garbage\n' > "$STATE/last_post"; run_bjl
eq "alive: an unreadable last_post counts as never" "$RC/$(events)" "0/alive"
reset_fx; run_bjl
eq "alive: the first run's start is its post for the hour (no alive)" "$RC/$(events)" "0/start cursor=fresh"
reset_fx; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf '%s\n' "$(( $(date +%s) - 4000 ))" > "$STATE/last_post"; printf '503\n' > "$FX/codes"; run_bjl
eq "alive: an undelivered alive exits 75" "$RC" "75"
reset_fx; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf '%s\n' "$(( $(date +%s) - 4000 ))" > "$STATE/last_post"; printf '124' > "$FX/journalctl.rc"; run_bjl
eq "alive: not posted after an incomplete read (the read timed out)" "$RC/$(cat "$FX/curl.n" 2>/dev/null || echo 0)" "0/0"

echo "=== the per-run caps ==="
reset_fx; for i in $(seq 1 60); do ent "$i" ssh "$(acc "$((40000 + i))")"; done
run_bjl
eq "cap: 50 posts per run (start + 49), exit 0" "$RC/$(cat "$FX/curl.n")" "0/50"
eq "cap: the cursor is the 49th entry" "$(stored_cursor)" "$(cur 49)"
new_run; run_bjl
eq "cap: the next run posts the other 11" "$RC/$(cat "$FX/curl.n")" "0/11"
reset_fx; for i in 1 2 3 4 5; do ent "$i" ssh "$(acc "4000$i")"; done; printf '1.2' > "$FX/curl.sleep"
SECONDS=0; run_bjl BJL_BUDGET_S=2; took="$SECONDS"
eq "budget: exit 0, stopped before the fifth line" "$RC/$([[ "$(cat "$FX/curl.n")" -lt 5 ]] && echo short)" "0/short"
ok "budget: the run ended within budget + one post (took ${took}s)" "$([[ "$took" -le 5 ]]; echo $?)"
n_bud="$(cat "$FX/curl.n")"; want_bud=""; [[ "$n_bud" -gt 1 ]] && want_bud="$(cur "$((n_bud - 1))")"
eq "budget: the cursor is the last delivered line (none when only the start was posted)" "$(stored_cursor)" "$want_bud"

echo "=== journal read failures ==="
reset_fx; ent 1 ssh "$(acc)"; printf '1' > "$FX/journalctl.rc"; run_bjl
eq "journalctl exits 1: exit 75 (after start), nothing else posted" "$RC/$(cat "$FX/curl.n")" "75/1"
ok "journalctl exits 1: named on stderr" "$([[ "$ERR" == *"journalctl exited 1"* ]]; echo $?)"
reset_fx; ent 1 ssh "$(acc)"; printf '124' > "$FX/journalctl.rc"; run_bjl
eq "journalctl timed out (124) with nothing read: exit 0" "$RC" "0"

echo "=== configuration refusals (exit 78, nothing posted) ==="
conf_row() { # <label> <setup-fn>
  reset_fx; ent 1 ssh "$(acc)"; "$2"; run_bjl
  eq "config [$1]: exit 78" "$RC" "78"
  eq "config [$1]: nothing posted" "$(cat "$FX/curl.n" 2>/dev/null || echo 0)" "0"
  no "config [$1]: no token-shaped value printed" "$(grep -qE 'Tok3n' <<< "$OUT$ERR"; echo $?)"
}
c_tok_quote() { printf 'LOGS_TOKEN=Fixture"Tok3n\nLOGS_INGEST_URL=%s\n' "$URL" > "$FX/env"; }
c_two_tok() { printf 'LOGS_TOKEN=a\nLOGS_TOKEN=b\nLOGS_INGEST_URL=%s\n' "$URL" > "$FX/env"; }
c_bad_url() { printf 'LOGS_TOKEN=%s\nLOGS_INGEST_URL=https://s0000001.logs-fixture.test/\n' "$TOKEN" > "$FX/env"; }
c_no_env() { rm -f "$FX/env"; }
c_bad_boot() { printf 'not-a-boot-id\n' > "$FX/boot_id"; }
c_no_state() { rm -rf "$STATE"; }
conf_row "a quote in the token" c_tok_quote
conf_row "two token lines" c_two_tok
conf_row "a host that is not a Better Stack ingest host" c_bad_url
conf_row "the env file missing" c_no_env
conf_row "an unreadable boot id" c_bad_boot
conf_row "no state dir" c_no_state
mkdir -p "$STATE"

echo "=== usage, xtrace and the seams ==="
reset_fx
OUT="$(env -i PATH=/usr/bin:/bin BJL_TEST=1 BJL_FX="$FX" BJL_STUB_BIN_DIR="$STUBS" BJL_ENV_FILE="$FX/env" "$BASH" "$SUT" --x 2> /dev/null)"; RC=$?
eq "an argument is a usage error (64)" "$RC" "64"
OUT="$(env -i PATH=/usr/bin:/bin BJL_TEST=1 BJL_FX="$FX" BJL_STUB_BIN_DIR="$STUBS" BJL_ENV_FILE="$FX/env" "$BASH" -x "$SUT" 2>&1)"; RC=$?
eq "xtrace is refused with 78" "$RC/$(cat "$FX/curl.n" 2>/dev/null || echo 0)" "78/0"
reset_fx; ent 1 ssh "$(acc)"
OUT="$(env -i PATH=/usr/bin:/bin BJL_FX="$FX" BJL_FIELDS_ARG="$FIELDS_ARG" BJL_STUB_BIN_DIR="$STUBS" BJL_ENV_FILE="$FX/env" \
  BJL_STATE_DIR="$STATE" BJL_BOOT_ID_FILE="$FX/boot_id" "$BASH" "$SUT" 2> /dev/null)"; RC=$?
no "seams off: the stub curl never ran" "$([[ -s "$FX/curl.n" ]]; echo $?)"
no "seams off: the stub journalctl never ran" "$([[ -s "$FX/journalctl.calls" ]]; echo $?)"
no "seams off: the fixture state dir was not written" "$([[ -e "$STATE/boot_id" ]]; echo $?)"
eq "seams off: the default env file is the kernel marker's" "$(sed -n 's/^ENV_FILE=\(.*\)$/\1/p' "$SUT")" "/etc/soleur/bastion-kernel-marker.env"
eq "seams off: the default state dir is the unit's StateDirectory" "$(sed -n 's/^STATE_DIR=\(.*\)$/\1/p' "$SUT")" "/var/lib/bastion-jump-log"

echo "=== the selected MESSAGE_IDs, checked against systemd's own catalog (not against the stub) ==="
# The journalctl stub pins the IDs by copying them, so an ID wrong in both the emitter and the stub passes every row
# above (review of #13671: the OOM-killer ID shipped as "Suppressed"). The catalog is a source neither file writes.
CATALOG=/usr/lib/systemd/catalog/systemd.catalog
skipped=0 # rows this host cannot run; counted as cases, so a skip leaves no room under the floor to delete other rows
cat_subject() { awk -v id="-- $1" '$0 == id { f = 1; next } f && /^Subject: / { sub(/^Subject: /, ""); print; exit }' "$CATALOG"; }
if [[ -r "$CATALOG" ]]; then
  ids="$(grep -m1 '^args=(_EXE=' "$SUT" | grep -oE 'MESSAGE_ID=[0-9a-f]{32}' | cut -d= -f2 | tr '\n' ' ')"
  eq "the emitter selects exactly two journald notices" "$(wc -w <<< "$ids" | tr -d ' ')" "2"
  read -r id_a id_b <<< "$ids"
  eq "first ID is journald's suppression notice" "$(cat_subject "$id_a")" "Messages from a service have been suppressed"
  eq "second ID is journald's missed-messages notice" "$(cat_subject "$id_b")" "Journal messages have been missed"
elif [[ -n "${CI:-}" ]]; then
  fail "systemd catalog unreadable at $CATALOG on CI: the MESSAGE_ID cross-check cannot run"
  skipped=2; cases=$((cases + 1 + skipped))
else
  printf '  SKIP: no systemd catalog at %s (the MESSAGE_ID cross-check runs on CI)\n' "$CATALOG"
  skipped=3; cases=$((cases + skipped))
fi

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
row_quote_refused() { env -i PATH=/usr/bin:/bin BJL_TEST=1 BJL_CHECK_LINE="$H ts=1 event=accept src=$SRC key_fp=SHA256:bad\"quoteFixtureFixtureFixtureFixtureFixtur pid=1" "$BASH" "$1" > /dev/null 2>&1; [[ "$?" -eq 65 ]]; }
row_one_curl() { [[ "$(grep -cE '(^|[^-])\bcurl --disable' "$1")" -eq 1 ]]; }
row_cursor_after_2xx() { reset_fx; ent 1 ssh "$(acc)"; printf '202\n503\n' > "$FX/codes"; BJL_SUT="$1" run_bjl; [[ "$RC" -eq 75 && -z "$(stored_cursor)" ]]; }
# A mapper that drifts from the grammar must not stall the cursor: its line is posted as refused and passed. The
# drift is applied to the copy under test, so the row proves the substitution, not the mapper.
row_second_refused() {
  python3 -c 'import sys; t = open(sys.argv[1]).read(); a = "(SHA256:[A-Za-z0-9+/]{43})$ ]]"; assert t.count(a) == 1; open(sys.argv[2], "w").write(t.replace(a, "(SHA256:.*)$ ]]"))' "$1" "$WORK/drift.sh" || return 1
  reset_fx; ent 1 ssh "$(acc)"; ent 2 ssh "Accepted publickey for soleur-jump from $SRC port 4 ssh2: ED25519 SHA256:x\"y"; ent 3 ssh "$(acc 40003)"
  BJL_SUT="$WORK/drift.sh" run_bjl
  [[ "$RC" -eq 65 && "$(events | sed -n 3p)" == "refused unit=ssh" && "$(stored_cursor)" == "$(cur 3)" ]] && ! all_msgs | grep -F '"' >/dev/null
}
row_accept_maps() { reset_fx; ent 1 ssh "$(acc)" 9; BJL_SUT="$1" run_bjl; [[ "$RC" -eq 0 && "$(events | sed -n 2p)" == "accept src=$SRC key_fp=$FP pid=9" ]]; }
row_per_line_cursor() { reset_fx; for i in 1 2 3 4 5; do ent "$i" ssh "$(acc "4000$i")"; done; printf '202\n202\n202\n503\n' > "$FX/codes"; BJL_SUT="$1" run_bjl; [[ "$RC" -eq 75 && "$(stored_cursor)" == "$(cur 2)" ]]; }
row_gap() { reset_fx; ent 5 ssh "$(acc)"; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf '%s\n' "$(cur 2)" > "$STATE/cursor"; BJL_SUT="$1" run_bjl; [[ "$RC" -eq 0 && "$(events | head -n 1)" == "gap since=$(ts_of 2)" ]]; }
row_start_once() { reset_fx; ent 1 ssh "$(acc)"; BJL_SUT="$1" run_bjl; new_run; BJL_SUT="$1" run_bjl; [[ "$RC" -eq 0 && ! -s "$FX/curl.n" ]]; }
row_denied_enum() { reset_fx; ent 1 ssh "Received request from $SRC port 1 to connect to host 6.6.6.6 port 22, but the request was denied."; BJL_SUT="$1" run_bjl; [[ "$(events | sed -n 2p)" == "denied src=$SRC" ]]; }
row_suppressed() { reset_fx; ent 1 driver "Suppressed 9 messages from ssh.service"; BJL_SUT="$1" run_bjl; [[ "$RC" -eq 0 && "$(events | sed -n 2p)" == "gap since=unknown" ]]; }
row_probe_75() { reset_fx; ent 3 ssh "$(acc)"; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf '%s\n' "$(cur 1)" > "$STATE/cursor"; printf '124' > "$FX/journalctl.probe_rc"; BJL_SUT="$1" run_bjl; [[ "$RC" -eq 75 && "$(stored_cursor)" == "$(cur 1)" ]]; }
row_alive_complete() { reset_fx; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf '%s\n' "$(( $(date +%s) - 4000 ))" > "$STATE/last_post"; printf '124' > "$FX/journalctl.rc"; BJL_SUT="$1" run_bjl; [[ "$RC" -eq 0 && ! -s "$FX/curl.n" ]]; }
row_binary_stop() { reset_fx; ent 1 ssh "$(acc)"; { printf '__CURSOR=%s\n_TRANSPORT=syslog\n_EXE=/usr/sbin/sshd\nMESSAGE\n\x02\x00\x00\x00\x00\x00\x00\x00a\x01\n\n' "$(cur 2)"; } >> "$FX/journal"; BJL_SUT="$1" run_bjl; [[ "$RC" -eq 65 && "$(stored_cursor)" == "$(cur 2)" ]]; }
row_src_from_right() { reset_fx; ent 1 ssh "Invalid user a from 6.6.6.6 port 1 from $SRC port 5555"; BJL_SUT="$1" run_bjl; [[ "$(events | sed -n 2p)" == "failed reason=invalid_user src=$SRC" ]]; }
row_alive() { reset_fx; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf '%s\n' "$(( $(date +%s) - 4000 ))" > "$STATE/last_post"; BJL_SUT="$1" run_bjl; [[ "$RC" -eq 0 && "$(events)" == alive ]] || return 1; new_run; BJL_SUT="$1" run_bjl; [[ ! -s "$FX/curl.n" ]]; }
row_cut_read() { reset_fx; ent 1 ssh "$(acc)"; cp "$FX/journal" "$FX/journal.raw"; printf '__CURSOR=%s\n_TRANSPORT=syslog\n_SYSTEMD_UN' "$(cur 2)" >> "$FX/journal.raw"; BJL_SUT="$1" run_bjl; [[ "$RC" -eq 0 && "$(stored_cursor)" == "$(cur 1)" ]]; }
row_pipe() { reset_fx; ent 1 ssh "$(acc)"; ent 3 ssh "$(acc)"; printf '%s\n' "$BOOT_A" > "$STATE/boot_id"; printf '%s\n' "$(cur 1)" > "$STATE/cursor"; BJL_IGNPIPE=1 BJL_SUT="$1" run_bjl; pipe_ok; }
row_session() { reset_fx; ent 1 sess "Received request from $SRC port 1 to connect to host 6.6.6.6 port 22, but the request was denied."; BJL_SUT="$1" run_bjl; [[ "$(events | sed -n 2p)" == "denied src=$SRC" ]]; }
row_sshd_auth() { reset_fx; ent 1 auth "$(acc)" 888; BJL_SUT="$1" run_bjl; [[ "$RC" -eq 0 && "$(events | sed -n 2p)" == "accept src=$SRC key_fp=$FP pid=888" ]]; }
row_exe_gate() { reset_fx; ent 1 other "$(acc)"; BJL_SUT="$1" run_bjl; [[ "$RC" -eq 0 && "$(events)" == "start cursor=fresh" ]]; }
row_file_token_unexported() { reset_fx; ent 1 ssh "$(acc)"; BJL_SUT="$1" run_bjl LOGS_TOKEN=t0kenFromTheEnvironment LOGS_INGEST_URL=https://elsewhere.invalid/; [[ "$RC" -eq 0 ]] && ! grep -qF -- "$TOKEN" "$FX/curl.env"; }
row_budget() { reset_fx; for i in 1 2 3 4 5; do ent "$i" ssh "$(acc "4000$i")"; done; printf '1.2' > "$FX/curl.sleep"; BJL_SUT="$1" run_bjl BJL_BUDGET_S=2; [[ "$RC" -eq 0 && "$(cat "$FX/curl.n")" -lt 5 ]]; }
INSTRUMENT_ROWS=(row_quote_refused row_one_curl row_cursor_after_2xx row_second_refused row_accept_maps row_per_line_cursor row_gap row_start_once row_denied_enum row_binary_stop row_src_from_right row_budget row_alive row_cut_read row_suppressed row_probe_75 row_alive_complete row_pipe row_session row_sshd_auth row_exe_gate row_file_token_unexported)
# Each row in its own subshell; the first failing row is named, so a failure here says which row to read.
inst_fail="$(for r in "${INSTRUMENT_ROWS[@]}"; do ( "$r" "$SUT" ) > /dev/null 2>&1 || { printf '%s' "$r"; break; }; done)"
eq "mutation instrument: every row passes on the real emitter" "${inst_fail:-none}" "none"
eq "mutation instrument canary: a harmless edit is reported NOT caught" "$(mut_verdict 'local h m="$E_MSG"' 'local h m="$E_MSG"  ' row_accept_maps)" "NOT caught"
ok "mutation instrument canary: an anchor not in the emitter reports did not land" "$([[ "$(mut_verdict 'no-such-anchor-in-the-emitter' 'x' row_accept_maps)" == "did not land"* ]]; echo $?)"
# Guard 1's matrix, rows 1-6.
mut_row "G1-1: the key_fp token class admits a quote" "key_fp=SHA256:[A-Za-z0-9+/]{43} pid" 'key_fp=SHA256:[A-Za-z0-9+/\"]{43,} pid' row_quote_refused
mut_row "G1-2: a second curl call outside the post function" 'STARTED="$SECONDS"' 'STARTED="$SECONDS"; : curl --disable --noproxy x' row_one_curl
mut_row "G1-3: the cursor written before the POST answers" '  post "$1" || prc=$?' '  [[ -n "$2" ]] && save cursor "$2"
  post "$1" || prc=$?' row_cursor_after_2xx
mut_row "G1-4: a line the grammar refuses is not turned into event=refused" '  if ! grammar_ok "$line"; then' '  if false; then' row_second_refused
mut_row "G1-5: the accept mapper returns nothing" "        printf '%saccept src=%s key_fp=%s pid=%s' \"\$h\" \"\${BASH_REMATCH[1]}\" \"\${BASH_REMATCH[2]}\" \"\$E_PID\"" "        printf skip" row_accept_maps
mut_row "G1-6: the cursor written once at the end of the run instead of per line" '  if [[ -n "$2" ]]; then
    save cursor "$2"' '  if false; then
    save cursor "$2"' row_per_line_cursor
mut_row "the gap check dropped (a rotated-away cursor read as present)" '  if [[ "$found" == "$stored" ]]; then' '  if true; then' row_gap
mut_row "start posted on every run" '  save boot_id "$boot" ||' '  : ||' row_start_once
mut_row "denied src read past the client's host text" '^Received\ request\ from\ $ip\ port\ [0-9]{1,5}\ to\ connect\ to\ host\  ]]' '^Received\ request\ from\ .*$ip\ port\ [0-9]{1,5} ]]' row_denied_enum
mut_row "the journald suppression notice skipped" "&& printf '%sgap since=unknown' \"\$h\" || printf skip" "&& printf skip || printf skip" row_suppressed
mut_row "a failed cursor lookup read as a gap" '    if [[ -z "$found" && "$prc" -ne 0 ]]; then' '    if false; then' row_probe_75
mut_row "alive posted after an incomplete read" 'if [[ "${jrc[*]}" == "0 0" && "$walk" -eq 0 ]] && ' 'if ' row_alive_complete
mut_row "a binary entry skipped without moving the cursor" '      handle_entry
      walk=$?' '      walk=2' row_binary_stop
mut_row "the failed mapper loses its suffix anchor (the first address wins)" '[0-9]{1,3})$4"' '[0-9]{1,3})"' row_src_from_right
mut_row "alive never posted" '(( EPOCHSECONDS - last >= 3600 ))' '(( 0 ))' row_alive
mut_row "a delivered post does not record last_post" 'then save last_post "$EPOCHSECONDS" || :; return 0; fi' 'then return 0; fi' row_alive
mut_row "a cut final line read as a field" 'while IFS= read -r l; do' 'while IFS= read -r l || [[ -n "$l" ]]; do' row_cut_read
mut_row "the cursor lookup inherits an ignored SIGPIPE" 'found="$(timeout -k 2 5 env --default-signal=PIPE journalctl' 'found="$(timeout -k 2 5 env journalctl' row_pipe
eq "the lookup mutant changed only the lookup" "$(pipe_state)" "ignored default"
mut_row "the journal read inherits an ignored SIGPIPE" 'timeout -k 2 5 env --default-signal=PIPE journalctl "${args[@]}"' 'timeout -k 2 5 env journalctl "${args[@]}"' row_pipe
eq "the read mutant changed only the read" "$(pipe_state)" "default ignored"
mut_row "sshd selected by its unit (misses session-N.scope)" 'args=(_EXE=/usr/sbin/sshd _EXE=/usr/lib/openssh/sshd-session _EXE=/usr/lib/openssh/sshd-auth' 'args=(_SYSTEMD_UNIT=ssh.service' row_session
mut_row "the mapper drops OpenSSH 10.2p1 sshd-auth" '  [[ "$E_EXE" =~ ^/usr/(sbin/sshd|lib/openssh/sshd-(session|auth))$ ]] || { printf skip; return; }' '  [[ "$E_EXE" =~ ^/usr/(sbin/sshd|lib/openssh/sshd-session)$ ]] || { printf skip; return; }' row_sshd_auth
mut_row "the mapper admits any executable" '  [[ "$E_EXE" =~ ^/usr/(sbin/sshd|lib/openssh/sshd-(session|auth))$ ]] || { printf skip; return; }' '  :' row_exe_gate
mut_row "the early unset of an inherited export dropped" 'unset LOGS_TOKEN LOGS_INGEST_URL
' ': removed
' row_file_token_unexported
mut_row "the run budget ignored" '|| SECONDS - STARTED >= BUDGET_S ))' '))' row_budget

echo "=== instrument: the stubs refused nothing the real emitter sent ==="
eq "no real-emitter run was refused by the modelled-argv stubs" "$(cat "$WORK/refused.all" 2>/dev/null)" ""

echo
# MIN_CASES is the measured count; a `-lt` floor (only a removed assertion trips it), moved up by hand when rows are added.
MIN_CASES=192
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'bastion-jump-log: FAIL (only %d assertions ran; floor %d - the suite may have been truncated)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails + skipped)) -ne "$cases" ]]; then
  printf 'bastion-jump-log: FAIL (accounting: passes+fails+skipped=%d != cases=%d; a verdict helper was neutered)\n' "$((passes + fails + skipped))" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'bastion-jump-log: FAIL (%d of %d assertions failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf '%d assertions passed, %d skipped\n' "$passes" "$skipped"
printf 'bastion-jump-log: PASS\n'
