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
row() { # <epoch> <event and fields>
  jq -nc --arg dt "$(date -u -d "@$1" '+%Y-%m-%d %H:%M:%S').000000" \
    --arg m "SOLEUR_BASTION_JUMP v=1 role=bastion boot_id=$BOOT ts=${1}000000 event=$2" '{dt: $dt, raw: ({message: $m} | tojson)}' >> "$WORK/rows"
}
reset() { rm -f "$WORK/rows" "$WORK/rc" "$WORK/argv"; : > "$WORK/rows"; }
run() { # [extra args]: OUT, RC, VERDICT
  OUT="$(env -i PATH=/usr/bin:/bin BJR_TEST=1 BJR_QUERY="$WORK/q.sh" BJR_FX="$WORK" BJR_NOW="$((T0 + 10800))" \
    "$BASH" "$SUT" --since '2026-12-16 02:00:00' "$@" 2> "$WORK/err")"; RC=$?
  VERDICT="$(tail -n 1 <<< "$OUT" | sed -n 's/^SOLEUR_JUMP_LOG_VERDICT outcome=\([a-z-]*\) .*/\1/p')"
}

echo "=== outcomes (window 02:00 to now = 05:00) ==="
reset; row $((T0 - 600)) 'start cursor=fresh'; row $((T0 + 3000)) 'alive'; row $((T0 + 6600)) 'alive'; row $((T0 + 10000)) 'alive'; run
eq "no-jump-use: hourly lines, no hole" "$RC/$VERDICT" "0/no-jump-use"
reset; row $((T0 - 600)) 'start cursor=fresh'; row $((T0 + 1200)) 'accept src=10.0.1.11 key_fp=SHA256:FixtureFingerprintFixtureFingerprintFixture pid=7'; row $((T0 + 5000)) 'alive'; row $((T0 + 9000)) 'alive'; run
eq "jump-use: an accept in the window" "$RC/$VERDICT" "0/jump-use"
ok "jump-use: the accept line is printed" "$([[ "$OUT" == *"event=accept src=10.0.1.11"* ]]; echo $?)"
reset; row $((T0 - 600)) 'start cursor=fresh'; run
eq "not-flowing: nothing after the start (a 3 h tail hole)" "$RC/$VERDICT" "2/not-flowing"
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

echo "=== refusals ==="
reset; printf '{"dt":"2026-12-16 02:10:00.000000","raw":"{\\"message\\":\\"SOLEUR_BASTION_JUMP v=1 role=bastion forged\\"}"}\n' >> "$WORK/rows"; run
eq "a row outside the grammar: exit 3, no verdict" "$RC/$VERDICT" "3/"
reset; printf '1\n' > "$WORK/rc"; run
eq "a failed query: exit 3, no verdict" "$RC/$VERDICT" "3/"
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

echo
MIN_CASES=18
if [[ "$cases" -lt "$MIN_CASES" ]]; then printf 'bastion-jump-log-read: FAIL (only %d assertions; floor %d)\n' "$cases" "$MIN_CASES" >&2; exit 1; fi
if [[ $((passes + fails)) -ne "$cases" ]]; then printf 'bastion-jump-log-read: FAIL (accounting)\n' >&2; exit 1; fi
if [[ "$fails" -gt 0 ]]; then printf 'bastion-jump-log-read: FAIL (%d of %d failed)\n' "$fails" "$cases" >&2; exit 1; fi
printf '%d assertions passed\nbastion-jump-log-read: PASS\n' "$cases"
