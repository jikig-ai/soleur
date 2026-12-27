#!/usr/bin/env bash
# Suite for bastion-jump-log-read.sh (#12867 J-log, #13598): the three outcomes, the refusals, and the query shape.
# A stub query (BJR_QUERY, honoured only under BJR_TEST=1) records its argv and prints the fixture rows; times are
# fixed by BJR_NOW. Every row, boot id and address is synthesized.
# shellcheck disable=SC2016,SC2319  # single-quoted SQL tokens are literal text; "$(cond; echo $?)" turns a condition into an rc argument
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$HERE/bastion-jump-log-read.sh"
cases=0; passes=0; fails=0
pass() { passes=$((passes + 1)); printf '  PASS: %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL: %s\n' "$1" >&2; }
pass "instrument self-test (pass)"; fail "instrument self-test (fail) - EXPECTED, subtracted below"
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then printf '[FATAL] INSTRUMENT BROKEN\n' >&2; exit 2; fi
passes=0; fails=0
eq() { cases=$((cases + 1)); if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (got [$2], want [$3])"; fi; }
ok() { cases=$((cases + 1)); if [[ "$2" -eq 0 ]]; then pass "$1"; else fail "$1"; fi; }
[[ -f "$SUT" ]] || { printf 'bastion-jump-log-read: FAIL (the reader is missing)\n' >&2; exit 1; }
command -v jq > /dev/null 2>&1 || { printf '[FATAL] jq is required\n' >&2; exit 2; }

WORK="$(mktemp -d "${TMPDIR}/bjr-test.XXXXXXXX")" || exit 2
case "$WORK" in /*/*) : ;; *) printf 'FATAL: bad work dir\n' >&2; exit 2 ;; esac
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/q.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$BJR_FX/argv"
[[ -f "$BJR_FX/rc" ]] && exit "$(cat "$BJR_FX/rc")"
cat "$BJR_FX/rows" 2>/dev/null
STUB
chmod +x "$WORK/q.sh"

BOOT='0123456789abcdef0123456789abcdef'
T0=1797386400   # 2026-12-16 02:00:00 UTC: --since
row() { # <ts epoch> <event and fields> [<dt epoch>: when Better Stack received it; default the ts]
  jq -nc --arg dt "$(date -u -d "@${3:-$1}" '+%Y-%m-%d %H:%M:%S').000000" \
    --arg m "SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=${1}000000 event=$2" '{dt: $dt, raw: ({message: $m} | tojson)}' >> "$WORK/rows"
}
reset() { rm -f "$WORK/rows" "$WORK/rc" "$WORK/argv"; : > "$WORK/rows"; }
run() { # [extra args]: OUT, RC, VERDICT
  OUT="$(env -i PATH=/usr/bin:/bin BJR_TEST=1 BJR_QUERY="$WORK/q.sh" BJR_FX="$WORK" BJR_NOW="$((T0 + 10800))" \
    "$BASH" "$SUT" --since '2026-12-16 02:00:00' "$@" 2> "$WORK/err")"; RC=$?
  VERDICT="$(tail -n 1 <<< "$OUT" | sed -n 's/^SOLEUR_JUMP_LOG_VERDICT outcome=\([a-z-]*\) .*/\1/p')"
  REASON="$(tail -n 1 <<< "$OUT" | sed -n 's/^SOLEUR_JUMP_LOG_VERDICT outcome=[a-z-]* reason=\([a-z-]*\).*/\1/p')"
}

echo "=== outcomes (window 02:00 to now = 05:00) ==="
reset; row $((T0 - 600)) 'start cursor=fresh'; row $((T0 + 3000)) 'alive'; row $((T0 + 6600)) 'alive'; row $((T0 + 10000)) 'alive'; run
eq "no-jump-use: hourly lines, no hole" "$RC/$VERDICT" "0/no-jump-use"
reset; row $((T0 - 600)) 'start cursor=fresh'; row $((T0 + 1200)) 'accept src=10.0.1.11 key_fp=SHA256:FixtureFingerprintFixtureFingerprintFixture pid=7'; row $((T0 + 5000)) 'alive'; row $((T0 + 9000)) 'alive'; run
eq "jump-use: an accept in the window" "$RC/$VERDICT" "4/jump-use"
ok "jump-use: the accept line is printed, tagged EVENT" "$(grep -q "^EVENT .* event=accept src=10.0.1.11" <<< "$OUT"; echo $?)"
reset; row $((T0 - 600)) 'start cursor=fresh'; run
eq "not-flowing: nothing after the start (no tail proof)" "$RC/$VERDICT" "2/not-flowing"
reset; run
eq "not-flowing: no rows at all" "$RC/$VERDICT" "2/not-flowing"
reset; row $((T0 - 600)) 'start cursor=fresh'; row $((T0 + 3000)) 'alive'; row $((T0 + 6000)) 'gap since=1'; row $((T0 + 9000)) 'alive'; run
eq "not-flowing: a gap line in the window" "$RC/$VERDICT" "2/not-flowing"
reset; row $((T0 - 600)) 'start cursor=fresh'; row $((T0 + 3000)) 'alive'; row $((T0 + 6000)) 'refused unit=ssh'; row $((T0 + 9000)) 'alive'; run
eq "not-flowing: a refused line in the window" "$RC/$VERDICT" "2/not-flowing"
reset; row $((T0 + 600)) 'alive'; row $((T0 + 3000)) 'alive'; row $((T0 + 6600)) 'alive'; row $((T0 + 10000)) 'alive'; run
eq "not-flowing: no line at or before --since (the head is unproven)" "$RC/$VERDICT" "2/not-flowing"
reset; row $((T0 - 600)) 'start cursor=fresh'; row $((T0 + 9000)) 'alive'; run
eq "not-flowing: a 2.6 h hole mid-window" "$RC/$VERDICT" "2/not-flowing"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 3000)) 'alive'; row $((T0 + 5400)) 'alive'; row $((T0 + 7300)) 'alive'; run --until '2026-12-16 03:30:00'
eq "a past --until bounded by a line after it" "$RC/$VERDICT" "0/no-jump-use"

reset; row $((T0 - 600)) 'alive'; row $((T0 + 3000)) 'alive'; row $((T0 + 6600)) 'alive'; run
eq "the default --until: the newest line other than start/gap" "$RC/$VERDICT/$REASON/$(tail -n 1 <<< "$OUT" | sed -n 's/.* until=\([0-9]*\)$/\1/p')" "0/no-jump-use/none/$((T0 + 6600))"

echo "=== placement by the line's own ts, not by when it arrived (design review S1-S5) ==="
reset; row $((T0 - 300)) 'alive'; run
eq "S1: the log stopped before --since; a read at now is tail-unproven, not clean" "$RC/$VERDICT/$REASON" "2/not-flowing/tail-unproven"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 1800)) "accept src=10.0.1.11 key_fp=SHA256:FixtureFingerprintFixtureFingerprintFixture pid=7" $((T0 + 4200)); row $((T0 + 4300)) 'alive'; run --until '2026-12-16 03:00:00'
eq "S2: an accept that arrived after --until is placed by its ts (jump-use)" "$RC/$VERDICT" "4/jump-use"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 3580)) "open dst=10.0.1.20:22" $((T0 + 3630)); row $((T0 + 3700)) 'alive'; run --until '2026-12-16 03:00:00'
eq "S3: a line posted a minute late, just inside --until (jump-use)" "$RC/$VERDICT" "4/jump-use"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 2400)) 'start cursor=fresh'; row $((T0 + 4000)) 'alive'; run --until '2026-12-16 03:00:00'
eq "S4: a new host's start cursor=fresh inside the window breaks coverage" "$RC/$VERDICT/$REASON" "2/not-flowing/start"
reset; row $((T0 - 600)) 'start cursor=resumed'; row $((T0 + 300)) 'alive'; row $((T0 + 3900)) 'alive'; run --until '2026-12-16 03:00:00'
eq "a start cursor=resumed before --since does not touch the window" "$RC/$VERDICT" "0/no-jump-use"
reset; row $((T0 - 1800)) 'alive'; row $((T0 + 900)) 'start cursor=resumed'; row $((T0 + 4500)) 'alive'; run --until '2026-12-16 03:00:00'
eq "a start cursor=resumed inside the window (an in-place reboot may lose the journal tail) breaks coverage" "$RC/$VERDICT/$REASON" "2/not-flowing/start"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 600)) "accept src=10.0.1.11 key_fp=SHA256:FixtureFingerprintFixtureFingerprintFixture pid=7"; row $((T0 + 600)) "accept src=10.0.1.11 key_fp=SHA256:FixtureFingerprintFixtureFingerprintFixture pid=7" $((T0 + 700)); row $((T0 + 3700)) 'alive'; run --until '2026-12-16 03:00:00'
eq "an exact re-post of a line counts once" "$RC/$VERDICT/$(tail -n 1 <<< "$OUT" | sed -n 's/.* events=\([0-9]*\) .*/\1/p')" "4/jump-use/1"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 3000)) 'alive'; row $((T0 + 6000)) 'alive'; row $((T0 + 6900)) "gap since=$((T0 + 600))000000"; row $((T0 + 6950)) 'alive'; run --until '2026-12-16 03:00:00'
eq "S5: a gap posted after --until whose since is inside the window" "$RC/$VERDICT/$REASON" "2/not-flowing/gap"
reset; for k in 0 1 2 3 4 5 6; do row $((T0 - 600 + k * 3500)) 'alive'; done; row $((T0 + 20000)) 'gap since=unknown'; run --until '2026-12-16 03:00:00'
eq "a gap since=unknown long after the window (ts - 2 h past --until) does not touch it" "$RC/$VERDICT" "0/no-jump-use"
reset; for k in 0 1 2 3; do row $((T0 - 600 + k * 3500)) 'alive'; done; row $((T0 + 3000)) 'gap since=unknown'; run --until '2026-12-16 03:00:00'
eq "a gap since=unknown inside the window" "$RC/$VERDICT/$REASON" "2/not-flowing/gap"
reset; for k in 0 1 2 3; do row $((T0 - 600 + k * 3500)) 'alive'; done; row $((T0 - 86400)) "accept src=10.0.1.11 key_fp=SHA256:FixtureFingerprintFixtureFingerprintFixture pid=7" $((T0 + 1000)); run --until '2026-12-16 03:00:00'
eq "an old accept re-posted inside the window's arrival times stays at its own ts" "$RC/$VERDICT" "0/no-jump-use"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 3000)) 'alive'; run --until '2026-12-16 03:00:00'
eq "an explicit --until with no line after it is tail-unproven" "$RC/$VERDICT/$REASON" "2/not-flowing/tail-unproven"

echo "=== coverage still applies when jump lines exist; the default --until must be fresh ==="
reset; row $((T0 - 600)) 'alive'; row $((T0 + 600)) "accept src=10.0.1.11 key_fp=SHA256:FixtureFingerprintFixtureFingerprintFixture pid=7"; row $((T0 + 5000)) "gap since=$((T0 + 1200))000000"; row $((T0 + 5100)) 'alive'; run --until '2026-12-16 03:00:00'
eq "jump-use with a gap in the window: exit 2 (not covered), reason=gap" "$RC/$VERDICT/$REASON" "2/jump-use/gap"
ok "jump-use with a gap: the gap line is printed, tagged WARN" "$(grep -q '^WARN .* event=gap since=' <<< "$OUT"; echo $?)"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 600)) 'alive'; run
eq "the log stopped: the newest line is over 2 h old, so the default --until is stale" "$RC/$VERDICT/$REASON" "2/not-flowing/stale"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 600)) 'alive'; row $((T0 + 4200)) 'alive'; run --until '2026-12-16 03:00:00'
eq "an explicit --until is not judged stale (the tail proof is what counts)" "$RC/$VERDICT/$REASON" "0/no-jump-use/none"

echo "=== every use kind counts; the boundaries ==="
reset; row $((T0 - 600)) 'alive'; row $((T0 + 600)) 'failed reason=publickey src=10.0.1.11'; row $((T0 + 3700)) 'alive'; run --until '2026-12-16 03:00:00'
eq "a failed line in the window is jump-use" "$RC/$VERDICT" "4/jump-use"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 600)) 'denied src=unparsed'; row $((T0 + 3700)) 'alive'; run --until '2026-12-16 03:00:00'
eq "a denied line in the window is jump-use" "$RC/$VERDICT" "4/jump-use"
reset; row $((T0 - 600)) 'alive'; row $((T0 - 100)) "gap since=$((T0 - 300))000000"; row $((T0 + 3000)) 'alive'; row $((T0 + 3700)) 'alive'; run --until '2026-12-16 03:00:00'
eq "a gap wholly before --since does not touch the window" "$RC/$VERDICT" "0/no-jump-use"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 3000)) 'alive'; row $((T0 + 3700)) 'refused unit=ssh'; run --until '2026-12-16 03:00:00'
eq "a refused line after --until is a tail proof (posted after the read)" "$RC/$VERDICT" "0/no-jump-use"
reset; row $((T0)) 'alive'; run
eq "a default --until equal to --since is no window (tail-unproven)" "$RC/$VERDICT/$REASON" "2/not-flowing/tail-unproven"
reset; row $((T0)) 'alive'; row $((T0 + 3000)) 'alive'; row $((T0 + 3700)) 'alive'; run --until '2026-12-16 03:00:00'
eq "a line exactly at --since proves the head" "$RC/$VERDICT" "0/no-jump-use"
reset; for k in 0 1 2 3; do row $((T0 - 600 + k * 1800)) 'alive'; done; row $((T0 + 9000)) "gap since=$((T0 + 9500))000000"; row $((T0 + 9100)) 'alive'; run --until '2026-12-16 02:30:00'
eq "a gap whose since is after its own ts (a clock step) reaches back, not forward" "$RC/$VERDICT/$REASON" "2/not-flowing/gap"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 900)) 'alive'; row $((T0 + 10000)) 'gap since=unknown'; row $((T0 + 10100)) 'alive'; run --until '2026-12-16 02:30:00'
eq "a gap since=unknown reaches back to the line before it, even past 2 h" "$RC/$VERDICT/$REASON" "2/not-flowing/gap"

reset; row $((T0 - 600)) 'alive'; row $((T0 + 3000)) 'alive'; row $((T0 + 3700)) 'start cursor=resumed'; run --until '2026-12-16 03:00:00'
eq "a start line after --until is not a tail proof" "$RC/$VERDICT/$REASON" "2/not-flowing/tail-unproven"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 3000)) 'alive'; row $((T0 + 9000)) 'start cursor=resumed'; run --until '2026-12-16 06:00:00'
ok "a start line newer than every other line is printed when --until is past now" "$(grep -qE '^WARN .* event=start cursor=resumed$' <<< "$OUT"; echo $?)"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 3000)) 'alive'; row $((T0 + 3700)) "gap since=$((T0 + 3650))000000"; run --until '2026-12-16 03:00:00'
eq "a gap line after --until is not a tail proof" "$RC/$VERDICT/$REASON" "2/not-flowing/tail-unproven"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 3000)) 'alive'; row $((T0 + 3650)) 'start cursor=fresh'; row $((T0 + 4000)) 'alive'; run --until '2026-12-16 03:00:00'
eq "a start between --until and the tail proof breaks coverage (the proof is what is bounded)" "$RC/$VERDICT/$REASON" "2/not-flowing/start"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 1800)) 'alive'; row $((T0 + 3500)) 'alive'; row $((T0 + 4000)) 'gap since=unknown'; row $((T0 + 4100)) 'alive'; run --until '2026-12-16 03:00:00'
eq "a gap since=unknown posted after --until reaches back into the window" "$RC/$VERDICT/$REASON" "2/not-flowing/gap"
reset; row $((T0 - 600)) 'alive'; row $((T0 + 1800)) 'alive'; row $((T0 + 3500)) 'alive'; row $((T0 + 3700)) "gap since=$((T0 + 3650))000000"; row $((T0 + 3800)) 'alive'; run --until '2026-12-16 03:00:00'
eq "a known since after --until is honoured (the gap misses the window)" "$RC/$VERDICT/$REASON" "0/no-jump-use/none"

echo "=== the grammar: per event, the emitter's ==="
gram_row() { # <label> <event and fields> <want rc>
  reset; row $((T0 - 600)) 'alive'; row $((T0 + 600)) "$2"; row $((T0 + 3700)) 'alive'; run --until '2026-12-16 03:00:00'
  eq "grammar: $1" "$RC" "$3"
}
gram_row "alive with a field" 'alive x=1' 3
gram_row "accept with no fields" 'accept' 3
gram_row "denied with a dst" 'denied src=10.0.1.11 dst=10.0.1.20' 3
gram_row "open with a name" 'open dst=evil:22' 3
gram_row "an unknown reason" 'failed reason=password src=10.0.1.11' 3
gram_row "open to an address" 'open dst=10.0.1.20:22' 4
reset; row $((T0 - 600)) 'alive'; jq -nc --arg m "SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=$((T0 + 600))000000 event=alive"$'\n' '{dt: "2026-12-16 02:10:00.000000", raw: ({message: $m} | tojson)}' >> "$WORK/rows"; run
eq "grammar: a trailing newline is refused" "$RC/$REASON" "3/grammar"
EMIT="$HERE/../apps/web-platform/infra/bastion-jump-log.sh"
kinds_e="$(sed -n 's/^GRAMMAR_[A-Z]*="${HEAD}\([a-z]*\).*/\1/p' "$EMIT" | sort | tr '\n' ' ')"
kinds_r="$(grep -oE '(^EV\+?="|\|)[a-z]+ ' "$SUT" | grep -oE '[a-z]+ $' | tr -d ' ' ; grep -oE '\|alive"' "$SUT" | tr -d '|"')"
kinds_r="$(sort <<< "$kinds_r" | tr '\n' ' ')"
eq "the reader's event list is the emitter's" "$kinds_r" "$kinds_e"
ok "the event lists are not empty" "$([[ "$(wc -w <<< "$kinds_e")" -ge 8 ]]; echo $?)"

echo "=== the hole limit and the emitter's alive interval ==="
HOLE="$(sed -n 's/^MAX_HOLE_S=\([0-9]*\)$/\1/p' "$SUT")"
ALIVE="$(sed -n 's/.*(( EPOCHSECONDS - last >= \([0-9]*\) )).*/\1/p' "$HERE/../apps/web-platform/infra/bastion-jump-log.sh")"
ok "the reader's hole limit ($HOLE) is at least twice the emitter's alive interval ($ALIVE)" "$([[ "$HOLE" =~ ^[0-9]+$ && "$ALIVE" =~ ^[0-9]+$ && "$HOLE" -ge $((2 * ALIVE)) ]]; echo $?)"

echo "=== refusals ==="
reset; printf '{"dt":"2026-12-16 02:10:00.000000","raw":"{\\"message\\":\\"SOLEUR_BASTION_JUMP v=1 role=bastion forged\\"}"}\n' >> "$WORK/rows"; run
eq "a row outside the grammar: exit 3, outcome=no-verdict reason=grammar" "$RC/$VERDICT/$REASON" "3/no-verdict/grammar"
reset; printf '1\n' > "$WORK/rc"; run
eq "a failed query: exit 3, outcome=no-verdict reason=query-failed" "$RC/$VERDICT/$REASON" "3/no-verdict/query-failed"
reset; awk -v b="$BOOT" -v t="$T0" 'BEGIN { for (i = 0; i < 20000; i++) printf "{\"dt\":\"2026-12-16 02:10:00.000000\",\"raw\":\"{\\\"message\\\":\\\"SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=%s ts=%d000000 event=alive\\\"}\"}\n", b, t + i }' > "$WORK/rows"
ok "the cap fixture's rows are valid (one decodes to the grammar)" "$(head -n 1 "$WORK/rows" | jq -e '.raw | fromjson | .message | test("^SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=[0-9a-f]{32} ts=[0-9]+ event=alive$")' > /dev/null; echo $?)"
run
eq "a read that hit the row cap: exit 3, outcome=no-verdict reason=row-cap" "$RC/$VERDICT/$REASON" "3/no-verdict/row-cap"
OUT="$(env -i PATH=/usr/bin:/bin BJR_TEST=1 BJR_QUERY="$WORK/q.sh" BJR_FX="$WORK" "$BASH" "$SUT" 2>/dev/null)"
eq "no --since: usage (64)" "$?" "64"
reset
OUT="$(env -i PATH=/usr/bin:/bin BJR_TEST=1 BJR_QUERY="$WORK/q.sh" BJR_FX="$WORK" "$BASH" "$SUT" --since "x'); DROP" 2>/dev/null)"
eq "a malformed time: usage (64), nothing queried" "$?/$([[ -f "$WORK/argv" ]] && echo queried)" "64/"

echo "=== the query ==="
reset; run
ARGV="$(cat "$WORK/argv")"
eq "the table is the bastion's own" "$(sed -n 2p <<< "$ARGV")/$(sed -n 4p <<< "$ARGV")" "t520508_soleur_bastion_logs_prd_logs/t520508_soleur_bastion_logs_prd_s3"
ok "only SOLEUR_BASTION_JUMP rows are selected" "$([[ "$ARGV" == *"startsWith(JSONExtractString(raw,'message'),'SOLEUR_BASTION_JUMP v=1 role=bastion ')"* ]]; echo $?)"
ok "both the hot and the archive tables are read" "$([[ "$ARGV" == *'remote($BS_TABLE)'* && "$ARGV" == *'s3Cluster(primary, $BS_TABLE_S3) WHERE _row_type = 1'* ]]; echo $?)"
OUT="$(env -i PATH=/usr/bin:/bin BJR_QUERY="$WORK/q.sh" BJR_FX="$WORK" "$BASH" -c 'grep -c "BJR_TEST:-" "$1"' _ "$SUT")"
eq "the seams sit behind BJR_TEST=1" "$OUT" "1"
no_hi="$([[ "$ARGV" != *'dt <='* ]]; echo $?)"
ok "without --until the fetch has no upper dt bound (late rows are read)" "$no_hi"
reset; run --until '2026-12-16 03:00:00'
ok "with --until the fetch is bounded a day past it" "$([[ "$(cat "$WORK/argv")" == *"dt <= toDateTime('2026-12-17 03:00:00')"* ]]; echo $?)"

echo
MIN_CASES=63
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'bastion-jump-log-read: FAIL (only %d assertions; floor %d)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then printf 'bastion-jump-log-read: FAIL (accounting)\n' >&2; exit 1; fi
if [[ "$fails" -gt 0 ]]; then printf 'bastion-jump-log-read: FAIL (%d of %d failed)\n' "$fails" "$cases" >&2; exit 1; fi
printf '%d assertions passed\nbastion-jump-log-read: PASS\n' "$cases"
