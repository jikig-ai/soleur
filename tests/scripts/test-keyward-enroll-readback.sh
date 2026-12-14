#!/usr/bin/env bash
# Tests for scripts/lib/keyward-enroll-readback.sh (keyward slice B-2, #13890; plan §5 "Boot verify",
# §5b, Test Scenarios 8 and 17) and for the apply workflow's readback steps.
#
# Hermetic: `doppler` is a PATH stub that records its argv and runs the command after `--`; the Better
# Stack reader is a shim (BETTERSTACK_QUERY_SCRIPT) that records the SQL and the table the LIBRARY
# pinned, and answers from a per-test spec ("<rc>|<stdout>" per read, last line repeats). The library
# runs in a child `bash -eo pipefail`, the shell a workflow step uses. All values are synthesized.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LIB="$REPO_ROOT/scripts/lib/keyward-enroll-readback.sh"
WF="$REPO_ROOT/.github/workflows/apply-web-platform-infra.yml"
LINT="$REPO_ROOT/scripts/lint-betterstack-emitter-read.sh"
REOPEN="$REPO_ROOT/apps/web-platform/infra/git-data-luks-reopen.sh"
pass=0; fail=0

_report() {
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); echo "[ok] $1"
  else fail=$((fail + 1)); echo "[FAIL] $1 ${3:-}" >&2; fi
}
_report "instrument self-test (pass arm)" ok
_report "instrument self-test (fail arm)" bad "expected — unwound below"
(( pass == 1 && fail == 1 )) || { echo "FAIL: instrument self-test" >&2; exit 1; }
pass=0; fail=0

[[ -r "$LIB" ]] || { echo "FAIL: library not readable at $LIB" >&2; exit 1; }

SANDBOX="$(mktemp -d -t kwrbtest.XXXXXXXX)"
trap 'rm -rf "$SANDBOX"' EXIT
export TMPDIR="$SANDBOX"
mkdir -p "$SANDBOX/bin"
cat > "$SANDBOX/bin/doppler" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${DOPPLER_ARGV_LOG:?}"
while [[ $# -gt 0 && "$1" != "--" ]]; do shift; done
shift || true
exec "$@"
STUB
chmod +x "$SANDBOX/bin/doppler"

# Canonical copy of plugins/soleur/test/test-helpers.sh's guard (the fixture-dir-operand-assert suite
# pins every tracked copy byte-identical). It guards the shim-dir writes below.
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

# mkshim <spec-line>... -> prints the shim dir
mkshim() {
  local d; d="$(mktemp -d "$SANDBOX/shim.XXXXXX")"
  printf '%s\n' "$@" > "$d/spec"; : > "$d/count"; : > "$d/doppler_argv"
  cat > "$d/reader.sh" <<'SHIM'
#!/usr/bin/env bash
d="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
n=$(( $(wc -l < "$d/count") + 1 )); echo x >> "$d/count"
total=$(wc -l < "$d/spec"); (( n > total )) && n=$total
[[ -f "$d/delay" ]] && sleep "$(cat "$d/delay")"
line="$(sed -n "${n}p" "$d/spec")"
printf '%s\n' "BS_TABLE=${BS_TABLE:-<unset>}" >> "$d/tables"
printf '%s\n----\n' "$1" >> "$d/sql"
out="${line#*|}"
[[ -n "$out" ]] && printf '%b\n' "$out"
exit "${line%%|*}"
SHIM
  chmod +x "$d/reader.sh"
  printf '%s' "$d"
}
# in_step <shimdir> <script> -> rc; output in $SANDBOX/out, step summary in $SANDBOX/summary
in_step() {
  local d="$1" rc=0
  : > "$SANDBOX/summary"
  env PATH="$SANDBOX/bin:$PATH" DOPPLER_ARGV_LOG="$d/doppler_argv" BETTERSTACK_QUERY_SCRIPT="$d/reader.sh" \
      BS_TABLE=wrong_table DOPPLER_TOKEN=dp.st.synthetic GITHUB_STEP_SUMMARY="$SANDBOX/summary" LIB="$LIB" \
      bash --noprofile --norc -eo pipefail -c ". \"\$LIB\"; $2" > "$SANDBOX/out" 2>&1 || rc=$?
  printf '%s' "$rc"
}
have()   { if grep -qF -- "$2" "$SANDBOX/out"; then _report "$1" ok; else _report "$1" bad "missing: $2 | got: $(tr '\n' ' ' < "$SANDBOX/out" | cut -c1-400)"; fi; }
havent() { if grep -qF -- "$2" "$SANDBOX/out"; then _report "$1" bad "present: $2"; else _report "$1" ok; fi; }
rc_is()  { if [[ "$3" == "$2" ]]; then _report "$1" ok; else _report "$1" bad "rc=$3 want $2 | $(tr '\n' ' ' < "$SANDBOX/out" | cut -c1-300)"; fi; }

# Helper canaries: each must be able to say NO.
printf 'canary\n' > "$SANDBOX/out"
for c in "have x __absent__" "havent x canary" "rc_is x 0 1"; do
  b=$fail; $c >/dev/null 2>&1 || :
  (( fail == b + 1 )) || { echo "FAIL: helper canary '$c' cannot fail" >&2; exit 1; }
  fail=$((fail - 1))
done

SINCE=1765000000
R1=$(printf 'a%.0s' {1..64}); A1=$(printf 'b%.0s' {1..64}); R2=$(printf 'c%.0s' {1..64}); FP=0123456789abcdef
okrow() { # okrow <epoch> <server> <label> [r] [a] [fp] [keyslots]
  printf '{"dt":"x","epoch":%s,"stage":"keyward_enroll_ok","label":"%s","server_id":"%s","host_key_fp":"%s","r_sha256":"%s","age_r_sha256":"%s","kek_version":"3","keyslots":"%s","class":"","reason":"","mode":"birth","op":"","rc":"","unlock_path":"","unlock_ms":""}' \
    "$1" "$3" "$2" "${6:-$FP}" "${4:-$R1}" "${5:-$A1}" "${7:-2}"
}
errrow() { printf '{"dt":"x","epoch":%s,"stage":"keyward_enroll","label":"prd","server_id":"%s","host_key_fp":"","r_sha256":"%s","age_r_sha256":"%s","kek_version":"","keyslots":"","class":"transport","reason":"window_closed","mode":"%s","op":"enroll","rc":"12","unlock_path":"","unlock_ms":""}' "$1" "$2" "$R1" "$A1" "${3:-birth}"; }
# launchrow <epoch> <mode> <reason>: cloud-init's launch row (op=launch, no class/rc), e.g. the
# reprint unit's reprint_enable_failed row written at birth.
launchrow() { printf '{"dt":"x","epoch":%s,"stage":"keyward_enroll","label":"prd","server_id":"4242","host_key_fp":"","r_sha256":"","age_r_sha256":"","kek_version":"","keyslots":"","class":"","reason":"%s","mode":"%s","op":"launch","rc":"","unlock_path":"","unlock_ms":""}' "$1" "$3" "$2"; }
reoprow() { printf '{"dt":"x","epoch":%s,"stage":"%s","label":"prd","server_id":"4242","host_key_fp":"","r_sha256":"","age_r_sha256":"","kek_version":"","keyslots":"","class":"","reason":"%s","op":"","rc":"","unlock_path":"%s","unlock_ms":"%s"}' "$1" "$2" "$3" "$4" "$5"; }
# fbrow <fallback_class> [kw_rc]: the projection of a luks_reopen_fallback row carrying the producer's
# tags (git-data-luks-reopen.sh); it writes no `reason`, so that column reads "".
fbrow() { printf '{"dt":"x","epoch":1765000100,"stage":"luks_reopen_fallback","label":"prd","server_id":"4242","host_key_fp":"","r_sha256":"","age_r_sha256":"","kek_version":"","keyslots":"","class":"","reason":"","mode":"","fallback_class":"%s","fallback_reason":"deadline_exceeded","kw_rc":"%s","op":"","rc":"","unlock_path":"doppler","unlock_ms":"60123"}' "$1" "${2:-12}"; }
ACK="pass show keyward/age-identity | bun apps/keyward/bin/keyward-admin.ts ack-recovery --label prd --expect-r-sha256 $R1 --expect-age-r-sha256 $A1"

# ── R1 argument gate ─────────────────────────────────────────────────────────
d=$(mkshim "0|")
rc_is "R1a bad label refused rc 2" 2 "$(in_step "$d" "keyward_enroll_readback staging 4242 $SINCE 1 0")"
rc_is "R1b non-digit server_id refused rc 2" 2 "$(in_step "$d" "keyward_enroll_readback prd \"42'or'1\" $SINCE 1 0")"
rc_is "R1c short since refused rc 2" 2 "$(in_step "$d" "keyward_enroll_readback prd 4242 12345 1 0")"
if [[ ! -s "$d/sql" ]]; then _report "R1d a refused argument never reaches the reader" ok; else _report "R1d a refused argument never reaches the reader" bad "reader was called"; fi

# ── R2 fresh row: exact ack line, field-scoped SQL, pinned table and credential route ───────────
d=$(mkshim "0|$(okrow 1765000100 4242 prd)")
rc_is "R2a fresh row rc 0" 0 "$(in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 3 0")"
have "R2b prints the exact ack-recovery line" "$ACK"
have "R2c prints host_key_fp kek_version keyslots" "host_key_fp=$FP kek_version=3 keyslots=2"
have "R2d prints the ack deadline (enroll + 24 h)" "ack deadline: $(date -u -d @$((1765000100 + 86400)) +'%Y-%m-%d %H:%M UTC')"
if grep -qF -- "$ACK" "$SANDBOX/summary"; then _report "R2e the ack line reaches the step summary" ok; else _report "R2e the ack line reaches the step summary" bad; fi
sql="$(cat "$d/sql")"
for needle in "dt > fromUnixTimestamp($SINCE)" "JSONExtractString(raw,'stage') IN ('keyward_enroll_ok','keyward_enroll')" \
              "JSONExtractString(raw,'label') = 'prd'" "JSONExtractString(raw,'server_id') = '4242'" "s3Cluster(primary"; do
  if grep -qF -- "$needle" <<<"$sql"; then _report "R2f SQL carries: $needle" ok; else _report "R2f SQL carries: $needle" bad; fi
done
if grep -qF "keyward_escrow" <<<"$sql"; then _report "R2g SQL never selects keyward_escrow" bad; else _report "R2g SQL never selects keyward_escrow" ok; fi
# K2.2: every projected field is JSONExtractString(raw,'X') AS X, each exactly once, no alias swap.
proj_bad=""
for f in stage label server_id host_key_fp r_sha256 age_r_sha256 kek_version keyslots class reason mode op rc unlock_path unlock_ms fallback_class fallback_reason kw_rc; do
  n="$(grep -cE "JSONExtractString\(raw,'$f'\)[[:space:]]+AS $f,?\$" <<<"$sql" || true)"
  [[ "$n" == 1 ]] || proj_bad+=" $f($n)"
done
swap="$(grep -oE "JSONExtractString\(raw,'[a-z_0-9]+'\)[[:space:]]+AS [a-z_0-9]+" <<<"$sql" | sed -E "s/^JSONExtractString\(raw,'([a-z_0-9]+)'\)[[:space:]]+AS ([a-z_0-9]+)$/\1 \2/" | awk '$1 != $2 {printf "%s->%s ", $1, $2}' || true)"
if [[ -z "$proj_bad" && -z "$swap" ]]; then _report "R2j each projection is JSONExtractString(raw,'X') AS X exactly once" ok
else _report "R2j each projection is JSONExtractString(raw,'X') AS X exactly once" bad "count:${proj_bad:-ok} swap:${swap:-none}"; fi
if grep -qx 'BS_TABLE=t520508_soleur_git_data_prd_logs' "$d/tables"; then _report "R2h the library pins the git-data table" ok; else _report "R2h the library pins the git-data table" bad "$(cat "$d/tables")"; fi
if grep -qF -- "-c prd_terraform --only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD" "$d/doppler_argv"; then
  _report "R2i credentials come from prd_terraform, query trio only" ok; else _report "R2i credentials come from prd_terraform, query trio only" bad "$(cat "$d/doppler_argv")"; fi

# ── R3 rows that must be ignored: another server, another label, before the anchor, escrow ───────
for row in "$(okrow 1765000100 9999 prd)" "$(okrow 1765000100 4242 rehearsal)" "$(okrow 1764999999 4242 prd)" \
           "$(okrow 1765000100 4242 prd | sed 's/keyward_enroll_ok/keyward_escrow/')"; do
  d=$(mkshim "0|$row")
  rc="$(in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 2 0")"
  rc_is "R3 ignored row ($(jq -r '"\(.stage) \(.server_id) \(.label) \(.epoch)"' <<<"$row")) still rc 0" 0 "$rc"
  havent "R3 ignored row prints no ack line" "ack-recovery --label"
  have "R3 timeout prints the readback re-run dispatch" "gh workflow run git-data-host-reboot.yml --ref main -f mode=readback -f label=prd -f server_id=4242 -f since_epoch=$SINCE"
done
d=$(mkshim "0|")
rc_is "R3e no row at all -> rc 0 (never fails the replace)" 0 "$(in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 2 0")"
have "R3e no row -> ::warning" "::warning title=keyward enroll readback::"
if [[ "$(wc -l < "$d/count")" == 2 ]]; then _report "R3f polls exactly max_polls times" ok; else _report "R3f polls exactly max_polls times" bad "$(wc -l < "$d/count")"; fi
# K2.6: 4 polls x 1 s is a 4 s wall clock; 2 s reads leave room for 2 reads, never 4.
d=$(mkshim "0|"); assert_fixture_dir "$d" || exit 2; echo 2 > "$d/delay"
rc_is "R3g a slow read path still ends rc 0" 0 "$(in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 4 1")"
if [[ "$(wc -l < "$d/count")" == 2 ]]; then _report "R3g no read starts past max_polls x interval_s" ok; else _report "R3g no read starts past max_polls x interval_s" bad "reads=$(wc -l < "$d/count")"; fi
have "R3h the timeout warning counts the reads actually made, not max_polls (FR-F2)" "within 2 reads over "
# FR-Q2: a leading-zero interval is base-8 in bash arithmetic; refused as a bad budget.
d=$(mkshim "0|")
rc_is "R3i interval 08 refused rc 2 (enroll readback)" 2 "$(in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 1 08")"
rc_is "R3j interval 08 refused rc 2 (reopen verify)" 2 "$(in_step "$d" "keyward_reopen_verify prd 4242 $SINCE any 1 08")"
rc_is "R3k interval 0 still accepted" 0 "$(in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 1 0")"

# ── R4 failure row stops early and prints no ack line ───────────────────────────────────────────
d=$(mkshim "0|$(errrow 1765000200 4242)\n$(okrow 1765000100 4242 prd)")
rc_is "R4a enroll failure row -> rc 0" 0 "$(in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 5 0")"
have "R4b ::error title=keyward enroll failed:: with class/reason/op/rc" "::error title=keyward enroll failed::class=transport reason=window_closed op=enroll rc=12"
havent "R4c no ack-recovery line from a failure row" "ack-recovery --label"
if [[ "$(wc -l < "$d/count")" == 1 ]]; then _report "R4d stops at the first read" ok; else _report "R4d stops at the first read" bad; fi
d=$(mkshim "0|$(errrow 1765000200 4242 reprint)\n$(okrow 1765000100 4242 prd)")
rc_is "R4e a newer reprint failure row -> rc 0" 0 "$(in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 1 0")"
have "R4f a reprint failure is warned as a reprint fault" "::warning title=keyward reprint failed::class=transport reason=window_closed op=enroll rc=12"
have "R4g the consistent ok rows still print the ack line" "$ACK"
# C4: a mode=reprint row never decides birth state. Alone, it is warned once and the poll goes on.
C4W="reprint fault on an enrolled host (or launch fault at birth): not a birth verdict; no replace."
d=$(mkshim "0|$(errrow 1765000200 4242 reprint)")
rc_is "R4h0 a reprint failure with no ok row -> rc 0" 0 "$(in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 3 0")"
havent "R4h a reprint failure with no ok row is NOT an enroll failure (C4)" "::error title=keyward enroll failed::"
have "R4h2 ...it is warned as not a birth verdict" "$C4W"
[[ "$(grep -cF -- "$C4W" "$SANDBOX/out")" == 1 ]] && _report "R4h3 ...once, not once per read" ok || _report "R4h3 ...once, not once per read" bad "$(grep -cF -- "$C4W" "$SANDBOX/out")"
[[ "$(wc -l < "$d/count")" == 3 ]] && _report "R4h4 ...and the poll keeps reading (max_polls reads)" ok || _report "R4h4 ...and the poll keeps reading" bad "$(wc -l < "$d/count")"
havent "R4i ...and prints no ack line" "ack-recovery --label"
d=$(mkshim "0|$(launchrow 1765000050 reprint reprint_enable_failed)" "0|$(launchrow 1765000050 reprint reprint_enable_failed)\n$(okrow 1765000040 4242 prd)")
in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 3 0" >/dev/null
have "R4j the birth launch row for the reprint unit is warned, not a verdict (C4)" "$C4W"
havent "R4j2 ...no enroll failure from it" "::error title=keyward enroll failed::"
have "R4j3 a later read with the ok row prints the ack line" "$ACK"
d=$(mkshim "0|$(errrow 1765000300 4242 reprint)\n$(errrow 1765000200 4242 birth)")
in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 1 0" >/dev/null
have "R4k a birth failure under a newer reprint row still decides" "::error title=keyward enroll failed::"
d=$(mkshim "0|$(launchrow 1765000050 birth launch_failed)")
in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 1 0" >/dev/null
have "R4l the birth launch_failed row (mode=birth) is an enroll failure" "::error title=keyward enroll failed::class=unknown reason=launch_failed op=launch rc=unknown"

# ── R5 refusals: disagreeing rows, malformed values ─────────────────────────────────────────────
d=$(mkshim "0|$(okrow 1765000300 4242 prd "$R2")\n$(okrow 1765000100 4242 prd)")
rc_is "R5a disagreeing r_sha256 -> rc 0" 0 "$(in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 1 0")"
have "R5b disagreeing rows refused" "::error title=keyward readback refused::"
havent "R5c no ack line on disagreement" "ack-recovery --label"
d=$(mkshim "0|$(okrow 1765000100 4242 prd "ABC")")
in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 1 0" >/dev/null
have "R5d malformed r_sha256 refused" "fails the r_sha256/age_r_sha256/host_key_fp shape"
havent "R5e no ack line on a malformed value" "ack-recovery --label"
d=$(mkshim "0|$(okrow 1765000100 4242 prd "$R1" "$A1" "0123")")
in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 1 0" >/dev/null
have "R5f a 4-hex host_key_fp refused" "fails the r_sha256/age_r_sha256/host_key_fp shape"
d=$(mkshim "0|$(okrow 1765000300 4242 prd)\n$(okrow 1765000100 4242 prd)")
in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 1 0" >/dev/null
have "R5g two agreeing rows (birth + reprint) still print" "$ACK"
d=$(mkshim "0|$(okrow 1765000100 4242 prd "$R1" "$A1" "$FP" 17)")
in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 1 0" >/dev/null
have "R5h keyslots >= 16 warns" "::warning title=keyward keyslots::keyslots=17"

# ── R6 unreadable reads ─────────────────────────────────────────────────────────────────────────
d=$(mkshim "28|")
rc_is "R6a every read fails -> rc 0" 0 "$(in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 2 0")"
have "R6b the warning names the read class" "last class="
d=$(mkshim '0|{"dt":"x"}\nCode: 241. DB::Exception: Memory limit')
in_step "$d" "keyward_enroll_readback prd 4242 $SINCE 1 0" >/dev/null
havent "R6c a partial (exception-carrying) answer prints no ack line" "ack-recovery --label"

# ── R7 keyward_enroll_row_present ───────────────────────────────────────────────────────────────
d=$(mkshim "0|$(okrow 1765000100 4242 prd)")
rc_is "R7a row present -> 0" 0 "$(in_step "$d" "keyward_enroll_row_present prd 4242")"
d=$(mkshim "0|$(errrow 1765000100 4242)")
rc_is "R7b a failure row also counts as present -> 0" 0 "$(in_step "$d" "keyward_enroll_row_present prd 4242")"
d=$(mkshim "0|$(errrow 1765000100 4242 reprint)")
rc_is "R7b2 a reprint failure row alone is NOT present -> 1 (C4)" 1 "$(in_step "$d" "keyward_enroll_row_present prd 4242")"
d=$(mkshim "0|$(launchrow 1765000100 reprint reprint_enable_failed)")
rc_is "R7b3 the birth launch row for the reprint unit is NOT present -> 1 (C4: the interlock holds)" 1 "$(in_step "$d" "keyward_enroll_row_present prd 4242")"
d=$(mkshim "0|$(launchrow 1765000100 birth launch_failed)")
rc_is "R7b4 the birth launch_failed row counts as present -> 0" 0 "$(in_step "$d" "keyward_enroll_row_present prd 4242")"
d=$(mkshim "0|$(launchrow 1765000200 reprint reprint_enable_failed)\n$(okrow 1765000100 4242 prd)")
rc_is "R7b5 a reprint row over an ok row is present -> 0" 0 "$(in_step "$d" "keyward_enroll_row_present prd 4242")"
d=$(mkshim "0|")
rc_is "R7c answered, no row -> 1" 1 "$(in_step "$d" "keyward_enroll_row_present prd 4242")"
d=$(mkshim "28|")
rc_is "R7d unreadable -> 2" 2 "$(in_step "$d" "keyward_enroll_row_present prd 4242")"
rc_is "R7e bad server id -> 2" 2 "$(in_step "$d" "keyward_enroll_row_present prd x")"
d=$(mkshim "0|$(okrow 1765000100 4242 prd)")
in_step "$d" "keyward_enroll_row_present prd 4242 1764999700" >/dev/null
grep -qF "dt > fromUnixTimestamp(1764999700)" "$d/sql" && _report "R7f an explicit since anchors the read (D-5)" ok || _report "R7f an explicit since anchors the read (D-5)" bad
d=$(mkshim "0|")
in_step "$d" "keyward_enroll_row_present prd 4242" >/dev/null
grep -qF "dt > fromUnixTimestamp(1000000000)" "$d/sql" && _report "R7g no since reads the whole archive" ok || _report "R7g no since reads the whole archive" bad
rc_is "R7h a malformed since -> 2" 2 "$(in_step "$d" "keyward_enroll_row_present prd 4242 123")"

# ── R8 keyward_reopen_verify ────────────────────────────────────────────────────────────────────
d=$(mkshim "0|$(reoprow 1765000100 luks_reopen_ok opened keyward 2140)")
rc_is "R8a keyward reopen, verify -> 0" 0 "$(in_step "$d" "keyward_reopen_verify prd 4242 $SINCE verify 2 0")"
have "R8b prints unlock_path reason unlock_ms" "unlock_path=keyward reason=opened unlock_ms=2140"
grep -qF "IN ('luks_reopen_ok','luks_reopen_fallback')" "$d/sql" && _report "R8c reopen SQL selects the two reopen stages" ok || _report "R8c reopen SQL selects the two reopen stages" bad
d=$(mkshim "0|$(fbrow network)")
rc_is "R8d doppler fallback, verify -> 1" 1 "$(in_step "$d" "keyward_reopen_verify prd 4242 $SINCE verify 2 0")"
have "R8d2 the verify refusal names the fallback class" "not keyward"
have "R8d3 the fallback row prints fallback_class, fallback_reason, kw_rc" "unlock_path=doppler reason=none unlock_ms=60123 fallback_class=network fallback_reason=deadline_exceeded kw_rc=12"
rc_is "R8e doppler fallback, any -> 1 (the fallback row is sent before the mount)" 1 "$(in_step "$d" "keyward_reopen_verify prd 4242 $SINCE any 2 0")"
have "R8e3 ...it prints the fallback row" "stage=luks_reopen_fallback unlock_path=doppler"
have "R8e4 ...and says the fallback row is no mount proof (FR-DI3)" "sent before the mount; a later luks_reopen fatal means it did not mount"
d5=$(mkshim "0|$(reoprow 1765000100 luks_reopen_ok local_not_enrolled doppler 900)")
rc_is "R8e5 luks_reopen_ok through doppler, any -> 0" 0 "$(in_step "$d5" "keyward_reopen_verify prd 4242 $SINCE any 1 0")"
rc_is "R8e2 a malformed fallback_class -> 1" 1 "$(in_step "$(mkshim "0|$(fbrow 'x;rm')")" "keyward_reopen_verify prd 4242 $SINCE any 1 0")"
# The reader's fallback fields are the producer's own tag names on its luks_reopen_fallback emit.
fb_emit="$(grep -E '^TAGS=\(' "$REOPEN"; awk '/luks_reopen_fallback error/{p=1} p{print; if ($0 !~ /\\$/) exit}' "$REOPEN")"
fb_bad=""
for t in unlock_path unlock_ms fallback_class fallback_reason kw_rc; do
  grep -qF "\"$t=" <<<"$fb_emit" || fb_bad+=" producer:$t"
  grep -qF "JSONExtractString(raw,'$t')" "$d/sql" || fb_bad+=" sql:$t"
done
[[ -z "$fb_bad" ]] && _report "R8k the fallback fields match the producer's emit tags" ok || _report "R8k the fallback fields match the producer's emit tags" bad "$fb_bad"
d=$(mkshim "0|")
rc_is "R8f no row (answered) -> 1" 1 "$(in_step "$d" "keyward_reopen_verify prd 4242 $SINCE verify 2 0")"
have "R8f2 verify no-row names the replace route" "the remedy is the replace route"
rc_is "R8f3 no row (answered), any -> 1" 1 "$(in_step "$d" "keyward_reopen_verify prd 4242 $SINCE any 1 0")"
have "R8f4 any no-row says the host has not rebooted since <since>" "no reopen since $SINCE: the host has not rebooted since then"
havent "R8f5 ...and names no replace route" "replace route"
d=$(mkshim "28|")
rc_is "R8g unreadable -> 2" 2 "$(in_step "$d" "keyward_reopen_verify prd 4242 $SINCE verify 2 0")"
d=$(mkshim "0|$(reoprow 1765000100 luks_reopen_ok 'x;rm' keyward 1)")
rc_is "R8h malformed body -> 1" 1 "$(in_step "$d" "keyward_reopen_verify prd 4242 $SINCE any 1 0")"
d=$(mkshim "0|$(reoprow 1765000100 luks_reopen_ok opened keyward 1 | sed 's/"server_id":"4242"/"server_id":"77"/')")
rc_is "R8i a row from another server is not a verdict -> 1" 1 "$(in_step "$d" "keyward_reopen_verify prd 4242 $SINCE verify 1 0")"
rc_is "R8j bad mode -> 2" 2 "$(in_step "$d" "keyward_reopen_verify prd 4242 $SINCE remedy 1 0")"

# ── R9 the apply workflow's readback steps (order, gating, thin body) ───────────────────────────
python3 -I - "$WF" > "$SANDBOX/wf.txt" <<'PY' || _report "R9 workflow parse" bad
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1]))
for job in ("git_data_host_replace", "git_data_host_create"):
    steps = wf["jobs"][job]["steps"]
    names = [s.get("name", "") for s in steps]
    rb = [i for i, n in enumerate(names) if n.startswith("Keyward enroll readback")]
    pin = [i for i, s in enumerate(steps) if s.get("id") == "pin_load"]
    poll = [i for i, s in enumerate(steps) if s.get("id") == "poll"]
    summ = [i for i, n in enumerate(names) if n == "Dispatch summary"]
    note = [i for i, n in enumerate(names) if n.startswith("Post-replace readiness note")]
    ok = len(rb) == 1 and len(pin) == 1 and len(summ) == 1 and rb[0] > pin[0] > poll[0] and rb[0] < summ[0]
    if job == "git_data_host_replace":
        ok = ok and len(note) == 1 and rb[0] > note[0]
    print(f"{job} order {'ok' if ok else 'bad'}")
    if rb:
        s = steps[rb[0]]
        run = s.get("run", "")
        print(f"{job} setpipefail {'ok' if run.lstrip().startswith('set -euo pipefail') else 'bad'}")
        print(f"{job} noinputs {'ok' if '${{' not in run else 'bad'}")
        want_run = 'set -euo pipefail\nsource "${GITHUB_WORKSPACE}/scripts/lib/keyward-enroll-readback.sh"\nkeyward_enroll_readback_step prd "${SINCE:-}"\n'
        want_if = "${{ !cancelled() && steps.apply.outcome == 'success' }}"
        print(job, "call", "ok" if run == want_run else "bad")
        print(job, "gated", "ok" if s.get("if") == want_if else "bad")
        print(f"{job} since {'ok' if s.get('env', {}).get('SINCE') == '${{ steps.boot_anchor.outputs.epoch }}' else 'bad'}")
        print(f"{job} nofail {'ok' if 'continue-on-error' not in s else 'bad'}")
PY
while read -r job what verdict; do
  _report "R9 $job: readback step $what" "$verdict"
done < "$SANDBOX/wf.txt"
[[ "$(wc -l < "$SANDBOX/wf.txt")" == 14 ]] && _report "R9 both jobs measured (14 rows)" ok || _report "R9 both jobs measured (14 rows)" bad "$(cat "$SANDBOX/wf.txt")"

# ── R10 the emitter-read census knows this reader ───────────────────────────────────────────────
if grep -qF '["scripts/lib/keyward-enroll-readback.sh"]=' "$LINT"; then _report "R10 lint-betterstack-emitter-read.sh carries an ALLOW entry" ok
else _report "R10 lint-betterstack-emitter-read.sh carries an ALLOW entry" bad; fi

echo "keyward-enroll-readback: $pass passed, $fail failed"
(( fail == 0 ))
