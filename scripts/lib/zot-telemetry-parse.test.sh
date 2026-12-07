#!/usr/bin/env bash
# zot-telemetry-parse.test.sh — suite for the shared SOLEUR_ZOT_DISK parse helpers (#10463).
#
# Pins zot_samples_json, the JSON-aware trusted-region parse the fill-rate probe sources, and
# one property each of the line-oriented helpers it sits beside. zot_samples_json exists because
# zot_trusted_region cuts to END OF LINE, which on a JSONEachRow row also removes the closing
# quote and brace: the row no longer decodes. The fill-rate probe therefore kept a private copy of
# the three invariants; this suite pins the one shared copy instead.
#
# Spoof fixtures put the FIRST match inside the trusted region on a value the parse must refuse
# (pcent=-1, boot_id=unknown) and the spoof in the zot_last_err tail. A tail spoof placed after a
# VALID trusted value proves nothing: re.search stops at the trusted match, so it survives deleting
# the cut.
#
# Auto-globbed by test-all.sh (`scripts/lib/*.test.sh`); no run_suite line needed.
# Values are synthesized (cq-test-fixtures-synthesized-only).

set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LIB="$REPO_ROOT/scripts/lib/zot-telemetry-parse.sh"

SANDBOX="$(mktemp -d -t zot-telemetry-parse.XXXXXXXX)" || { echo "mktemp -d failed" >&2; exit 2; }
trap 'rm -rf "$SANDBOX"' EXIT

fails=0
passes=0
pass() { passes=$((passes + 1)); echo "[ok] $1"; }
fail() { fails=$((fails + 1)); echo "[FAIL] $1" >&2; }

# Instrument self-test: drive both helpers once, require both counters to move, then reset.
pass "instrument self-test (pass arm)" >/dev/null
fail "instrument self-test (fail arm)" 2>/dev/null
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf 'instrument self-test failed: passes=%s fails=%s\n' "$passes" "$fails" >&2
  exit 1
fi
passes=0
fails=0

[[ -f "$LIB" ]] || { printf 'library missing at scripts/lib/zot-telemetry-parse.sh\n' >&2; exit 1; }

# The lib must load with no side effects: no output, no shell-option change.
before="$-"
# shellcheck source=scripts/lib/zot-telemetry-parse.sh
load_out="$(source "$LIB" 2>&1; printf 'opts=%s' "$-")"
if [[ "$load_out" == "opts=$before" ]]; then pass "sourcing the lib prints nothing and changes no shell option"
else fail "sourcing the lib had side effects: '$load_out' (expected 'opts=$before')"; fi

# shellcheck source=scripts/lib/zot-telemetry-parse.sh
source "$LIB"

if declare -F zot_samples_json >/dev/null; then pass "zot_samples_json is defined"
else fail "zot_samples_json is not defined by the lib"; fi

A=aaaaaaaa-0000-4000-8000-000000000001
B=bbbbbbbb-0000-4000-8000-000000000002
# row <dt> <message>: one JSONEachRow line shaped like a Better Stack envelope row.
row() {
  python3 -c 'import json,sys
print(json.dumps({"dt":sys.argv[1],"raw":json.dumps({"message":sys.argv[2]},separators=(",",":"))},separators=(",",":")))' "$1" "$2"
}
msg() { # msg <pcent-text> <boot> [tail]
  printf 'SOLEUR_ZOT_DISK pcent=%s fs_size_gb=59 zot_restarts=0 boot_id=%s zot_image_digest=deadbeefcafe%s' "$1" "$2" "${3:-}"
}
# 2026-01-01 00:00:00 UTC
T0="2026-01-01 00:00:00.000000"; E0=1767225600
T1="2026-01-01 00:05:00.000000"; E1=1767225900
T2="2026-01-01 00:10:00.000000"; E2=1767226200

# run <input>: OUT = stdout, ERR = stderr, RC = rc, BOOT = boot-id file content.
run() {
  local bf="$SANDBOX/boot"
  : > "$bf"
  OUT="$(printf '%s' "$1" | zot_samples_json "$bf" 2>"$SANDBOX/err")"; RC=$?
  ERR="$(cat "$SANDBOX/err")"
  BOOT="$(cat "$bf")"
}
check() { # check <label> <want-out> <want-boot>
  if [[ "$RC" == 0 && "$OUT" == "$2" && "$BOOT" == "$3" && -z "$ERR" ]]; then pass "$1"
  else fail "$1 — rc=$RC out='$OUT' (want '$2') boot='$BOOT' (want '$3') err='$ERR'"; fi
}

# 1. Well-formed row.
run "$(row "$T0" "$(msg 42 "$A")")"
check "a well-formed row yields '<epoch> <pcent>' and its boot id" "$E0 42" "$A"

# 2. pcent spoof: the trusted value is the df-failure sentinel, the tail carries pcent=99.
run "$(row "$T0" "$(msg 7 "$A")")
$(row "$T1" "$(msg -1 "$A" " zot_last_err={message:cleanup pcent=99}")")"
check "a pcent=-1 row with a pcent=99 tail is dropped, not read as 99" "$E0 7" "$A"

# 3. boot spoof: the trusted boot is unknown, the tail carries a real-looking one.
run "$(row "$T0" "$(msg 7 "$A")")
$(row "$T1" "SOLEUR_ZOT_DISK pcent=50 boot_id=unknown zot_last_err={message:x boot_id=deadbeef}")"
check "a boot_id=unknown row with a boot_id tail is dropped, not scoped to the tail's boot" "$E0 7" "$A"

# 4. boot_id=unknown alone is not an identity.
run "$(row "$T0" "SOLEUR_ZOT_DISK pcent=50 boot_id=unknown")"
check "only boot_id=unknown rows yield no samples and no boot" "" ""

# 5. Over-long digit strings drop the row; a 5000-digit one does not crash int().
LONG="$(head -c 5000 /dev/zero | tr '\0' 9)"
run "$(row "$T0" "$(msg 7 "$A")")
$(row "$T1" "$(msg 1234 "$A")")
$(row "$T2" "$(msg "$LONG" "$A")")"
check "4-digit and 5000-digit pcent rows are dropped without a crash" "$E0 7" "$A"

# 6. Naive dt is UTC whatever the host zone says.
OUT="$(printf '%s' "$(row "$T0" "$(msg 42 "$A")")" | TZ=Asia/Tokyo zot_samples_json "$SANDBOX/boot" 2>&1)"; RC=$?
if [[ "$RC" == 0 && "$OUT" == "$E0 42" ]]; then pass "a naive dt is read as UTC under TZ=Asia/Tokyo"
else fail "naive dt under TZ=Asia/Tokyo — rc=$RC out='$OUT' (want '$E0 42')"; fi

# 7. Two boots, rows out of order: only the newest boot (by dt) is emitted, sorted.
run "$(row "$T2" "$(msg 9 "$B")")
$(row "$T0" "$(msg 80 "$A")")
$(row "$T1" "$(msg 8 "$B")")"
check "only the newest boot by dt is emitted, in time order" "$E1 8
$E2 9" "$B"

# 8. Empty input: no output, rc 0, boot file untouched.
run ""
check "empty input yields nothing and rc 0" "" ""

# 9. Undecodable lines are skipped, not fatal.
run "not json
$(row "$T0" "$(msg 42 "$A")")"
check "an undecodable line is skipped" "$E0 42" "$A"

# 10. The boot-id path is required.
if (printf '' | zot_samples_json) >/dev/null 2>&1; then fail "zot_samples_json without a path returned 0"
else pass "zot_samples_json refuses to run without its boot-id path"; fi

# 11. zot_trusted_region keeps its exact semantics: cut at ' zot_last_err=' WITH the leading space.
got="$(printf '%s\n' 'b pcent=1 zot_last_err=x' 'a pcent=2zot_last_err=y' | zot_trusted_region)"
want="$(printf '%s\n' 'a pcent=2zot_last_err=y' 'b pcent=1')"
if [[ "$got" == "$want" ]]; then pass "zot_trusted_region sorts and cuts only at ' zot_last_err='"
else fail "zot_trusted_region changed: got '$got' want '$want'"; fi

total=$((passes + fails))
MIN_ASSERTIONS=13
if (( total < MIN_ASSERTIONS )); then
  printf 'suite ran only %s assertions, expected at least %s -- assertions are not running\n' "$total" "$MIN_ASSERTIONS" >&2
  exit 1
fi
echo "zot-telemetry-parse: $passes/$total passed"
(( fails == 0 )) || exit 1
