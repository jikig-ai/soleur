#!/usr/bin/env bash
#
# (#9175) Test suite for scripts/followthroughs/inngest-provision-rehearsal-capture.sh.
#
# EVERY ARM STUBS betterstack-query.sh (BETTERSTACK_QUERY_SH seam). The script under test is
# the thing that decides whether a paid rehearsal's evidence says PASS, so its decision
# function has to be exercised against every shape the log source can return — including the
# shapes a real rehearsal would be unlucky to produce.
#
# THE PROPERTY THAT MATTERS MOST IS THE ONE ABOUT SILENCE. Zero rows for a brand-new host is
# ambiguous between "the host booted dark" and "the instrument is broken". The script resolves
# it with a SOURCE-LIVENESS anchor, and the arms below pin both directions.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${DIR}/../.." && pwd)"
SUT="${ROOT}/scripts/followthroughs/inngest-provision-rehearsal-capture.sh"

TMP="$(mktemp -d -t ipcap.XXXXXXXX)" || { echo "mktemp failed" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT

passes=0
fails=0
FAILURES=()
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); FAILURES+=("$1"); printf '  FAIL %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2" >&2; return 0; }

printf '\n=== inngest-provision-rehearsal-capture ===\n\n'

[[ -f "$SUT" ]] || { fail "the capture script exists at ${SUT}"; printf '\n=== 0 passed, 1 failed ===\n'; exit 1; }

HOST="soleur-inngest-rehearsal-17250000001"
URL="https://github.com/jikig-ai/soleur/actions/runs/17250000001"

# ── The stub ──────────────────────────────────────────────────────────────────
# Answers by MATCHING THE SQL IT IS HANDED, not by call ordinal — a positional stub lets an
# arm PASS for a reason unrelated to the property under test. Two query shapes exist:
#   * the anchor (`count() AS n`)            -> emits {"n": <ANCHOR_N>}
#   * host/post rows (`position(raw, 'HOST')`) -> emits fixture rows, dt-bound applied
#   * TSV unless the SQL asks FORMAT JSONEachRow — the real transport's default.
#   * a host-confined anchor SQL is refused (the anchor must be source-liveness).
#   * both use the same raw/JSONEachRow contract as the real transport.
# The dt bound is read OUT of the SQL (parseDateTime64BestEffort or now()-INTERVAL), using
# the frozen STUB_NOW clock so every run is deterministic regardless of wall clock.
cat > "$TMP/bs-stub.py" <<'PY'
import json, re, sys, datetime, os
sql = sys.argv[1]
rows_path = os.environ.get("STUB_ROWS", "")
anchor_n = os.environ.get("STUB_ANCHOR", "0")
stub_now_s = os.environ.get("STUB_NOW", "2026-10-15T12:00:00")
stub_now = datetime.datetime.strptime(stub_now_s, "%Y-%m-%dT%H:%M:%S")
# Transport-faithful: the real ClickHouse HTTP default is TabSeparated; the SUT must ask
# for JSONEachRow explicitly. An anchor that carries a host needle is refused — the anchor
# must be source-liveness, not host-keyed, or "the instrument is dead" reads as a dark host.
if "FORMAT JSONEachRow" not in sql:
    print("n\n0")  # TSV: a lone column name + row, unparseable as the SUT's JSON
    sys.exit(0)
if "count()" in sql and "AS n" in sql and "position(" in sql:
    print('{"exception":"host-confined anchor refused by stub"}')
    sys.exit(0)

def cutoff(sql):
    # 3-arg form (s, precision, tz): arg 2 is PRECISION — a 2-arg (s, 'UTC') call is a
    # server-side Code 43, which is why the SUT emits the explicit precision.
    m = re.search(r"parseDateTime64BestEffort\('([0-9:\-T]+)'", sql)
    if m: return m.group(1)
    m = re.search(r"now\(\) - INTERVAL ([0-9]+) (MINUTE|HOUR|DAY|WEEK|MONTH)", sql)
    if not m: return "1970-01-01T00:00:00"
    n, unit = int(m.group(1)), m.group(2)
    mult = {"MINUTE": 60, "HOUR": 3600, "DAY": 86400, "WEEK": 604800, "MONTH": 2592000}[unit]
    return (stub_now - datetime.timedelta(seconds=n * mult)).strftime("%Y-%m-%dT%H:%M:%S")

if "count()" in sql and "AS n" in sql:
    print(json.dumps({"n": anchor_n}))
    sys.exit(0)
if not rows_path or not os.path.exists(rows_path):
    sys.exit(0)
host = re.search(r"position\(raw, '([^']+)'\)", sql).group(1)
cut = cutoff(sql)
for line in open(rows_path):
    line = line.strip()
    if not line: continue
    row = json.loads(line)
    if host not in row.get("raw", ""): continue
    if row.get("dt", "") <= cut: continue
    print(line)
PY
STUB="$TMP/bs-stub.sh"
printf '#!/usr/bin/env bash\nexec python3 "%s" "$1"\n' "$TMP/bs-stub.py" > "$STUB"
chmod +x "$STUB"

# run <label> <want-rc> <extra-env...> -- <sut args...>; asserts rc and the terminal sentinel.
# Truncates $TMP/ev.env before each invocation so tests are state-isolated (no cross-arm residue).
# The combined output survives in LAST_OUT so an arm can additionally pin WHAT the run
# printed (the verdict notes are the externally observable contract), not only its rc.
run() {
  local label="$1" wrc="$2"; shift 2
  local envs=() args=()
  while [[ "$1" != "--" ]]; do envs+=("$1"); shift; done; shift
  args=("$@")
  : > "$TMP/ev.env"
  local out rc
  out="$(env "${envs[@]}" bash "$SUT" "${args[@]}" 2>&1)"; rc=$?
  LAST_OUT="$out"
  if [[ "$rc" != "$wrc" ]]; then
    fail "$label — rc=${rc} (wanted ${wrc})" "$out"; return 1
  fi
  if ! grep -qF "INNGEST_PROVISION_CAPTURE_VERDICT=${rc}" < <(printf '%s' "$out"); then
    fail "$label — terminal sentinel missing or wrong (wanted VERDICT=${rc})" "$out"; return 1
  fi
  pass "$label"
  return 0
}

# POSIX-portable verdict-ordering helper (avoids GNU/mawk \x27 escapes).
assert_wait_before_zero_failed_pass() {
  local label="$1"
  awk -v wait_needle="WAIT: systemd-path control row absent" \
      -v pass_needle="PASS: zero 'Failed to start'" \
      'index($0, wait_needle){w=NR} index($0, pass_needle){p=NR} END{exit !(w>0 && p>0 && w<p)}' \
      < <(printf '%s\n' "$LAST_OUT") && \
    pass "$label" || fail "$label" "$LAST_OUT"
}

# Frozen UTC reference clock (determinism-checklist.md §Clocks — zero wall-clock or GNU date -d reads).
NOW="2026-10-15T12:00:00"
SINCE_B="2026-10-15T11:50:00"
CTRL_DT="2026-10-15T11:40:00"
SINCE_BOUND="2026-10-15T11:30:00"
PRIOR_DT="2026-10-15T11:00:00"
# rows <file> <dt> <raw-lines...>: JSONEachRow fixtures; every raw embeds $HOST.
rows() {
  local f="$1" dt="$2"; shift 2
  : > "$f"
  local r
  for r in "$@"; do
    printf '{"dt":"%s","raw":"%s"}\n' "$dt" "$(printf '%s' "$r" | sed 's/"/\\"/g')" >> "$f"
  done
}

BASE_ENV=(STUB_ANCHOR=500 STUB_NOW="$NOW" BETTERSTACK_QUERY_SH="$STUB" SOLEUR_TEST_MODE=1)
BASE_ARGS=(--host-name "$HOST" --evidence-url "$URL" --out "$TMP/ev.env" --window "2 HOUR")

# (#9963) The systemd-path positive-control row in its measured journald-JSON wire shape —
# emitted by inngest-server-probe.service (`logger -t systemd -p err`) and shipped by
# vector.service. Both units are installed by inngest-bootstrap.sh during phase-b only
# (absent by construction in phase-a). Every healthy phase-b and post-reboot fixture below
# carries it: a zero 'Failed to start' count is a pass only once the path that would ship
# such a row is proven live in the mode's bounded window.
CTRL_ROW="{\"SYSLOG_IDENTIFIER\":\"systemd\",\"PRIORITY\":\"3\",\"_COMM\":\"logger\",\"message\":\"SOLEUR_SYSTEMD_JOURNALD_CONTROL ts=1760222400 rides the inngest_journald PRIORITY arm (#9963)\",\"host\":\"${HOST}\"}"

# ── refusal arms (usage 64, never a verdict) ──────────────────────────────────
run "prod host name is refused (soleur-inngest is not rehearsal-scoped)" 64 "${BASE_ENV[@]}" -- \
  --host-name soleur-inngest --evidence-url "$URL" --mode phase-a --out "$TMP/e.env"
run "a host name with no run suffix is refused" 64 "${BASE_ENV[@]}" -- \
  --host-name soleur-inngest-rehearsal --evidence-url "$URL" --mode phase-a --out "$TMP/e.env"
run "host/url naming DIFFERENT runs is refused" 64 "${BASE_ENV[@]}" -- \
  --host-name "$HOST" --evidence-url "https://github.com/jikig-ai/soleur/actions/runs/99999" --mode phase-a --out "$TMP/e.env"
run "a non-Actions evidence URL is refused" 64 "${BASE_ENV[@]}" -- \
  --host-name "$HOST" --evidence-url "https://example.com/x" --mode phase-a --out "$TMP/e.env"
run "an evidence URL carrying a newline injection payload is refused" 64 "${BASE_ENV[@]}" -- \
  --host-name "$HOST" --evidence-url "${URL}/"$'\n'"REHEARSAL_INJECTED=1" --mode phase-a --out "$TMP/e.env"
run "a malformed --window is refused (it reaches the SQL)" 64 "${BASE_ENV[@]}" -- \
  --host-name "$HOST" --evidence-url "$URL" --mode phase-a --window "0 DAY OR 1=1" --out "$TMP/e.env"
run "refuse --window under the hourly control emit period (unsatisfiable --window-only phase-b read)" 64 "${BASE_ENV[@]}" -- \
  --host-name "$HOST" --evidence-url "$URL" --mode phase-b --window "60 MINUTE" --out "$TMP/e.env"
run "refuse --window with an invalid-octal leading-zero count (09 MINUTE: 10# avoids octal crash)" 64 "${BASE_ENV[@]}" -- \
  --host-name "$HOST" --evidence-url "$URL" --mode phase-a --window "09 MINUTE" --out "$TMP/e.env"
run "post-reboot without --reboot-since is refused (the boundary is the whole claim)" 64 "${BASE_ENV[@]}" -- \
  --host-name "$HOST" --evidence-url "$URL" --mode post-reboot --out "$TMP/e.env"
run "a malformed --reboot-since is refused" 64 "${BASE_ENV[@]}" -- \
  --host-name "$HOST" --evidence-url "$URL" --mode post-reboot --reboot-since "yesterday" --out "$TMP/e.env"
run "an unknown --mode is refused" 64 "${BASE_ENV[@]}" -- \
  --host-name "$HOST" --evidence-url "$URL" --mode destroy --out "$TMP/e.env"

# ── TRANSIENT arms (instrument silent or dead) ────────────────────────────────
run "dead source anchor -> TRANSIENT (never FAIL)" 2 STUB_ANCHOR=0 BETTERSTACK_QUERY_SH="$STUB" -- \
  "${BASE_ARGS[@]}" --mode phase-a
cat > "$TMP/dead-stub.sh" <<'EOF'
#!/usr/bin/env bash
exit 3
EOF
chmod +x "$TMP/dead-stub.sh"
run "anchor query transport failure -> TRANSIENT" 2 STUB_ANCHOR=500 BETTERSTACK_QUERY_SH="$TMP/dead-stub.sh" -- \
  "${BASE_ARGS[@]}" --mode phase-a

# ── phase-a arms ──────────────────────────────────────────────────────────────
: > "$TMP/ev.env"
rows "$TMP/r-phasea.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=timer=enabled unit=inactive iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_timeout detail=boot=deadbee1.waited_s=150 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=2 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-nic-ABSENT detail=ip=10.0.1.60 attempt=2 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-exit-1 detail=attempt=2 why=provision-nic-ABSENT iid=abc123 \"host\":\"${HOST}\""
run "phase-a PASS: armed + 2 attempts + NIC-absent observed + zero bootstrap-done (no control row in phase-a)" 0 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-phasea.json" -- "${BASE_ARGS[@]}" --mode phase-a
grep -qF 'REHEARSAL_PHASE_A_OBSERVED=PASS' "$TMP/ev.env" && pass "evidence file carries REHEARSAL_PHASE_A_OBSERVED=PASS" \
  || fail "evidence file carries REHEARSAL_PHASE_A_OBSERVED=PASS" "$(cat "$TMP/ev.env")"
if grep -qF "PASS: zero 'Failed to start'" < <(printf '%s' "$LAST_OUT"); then
  fail "phase-a PASS must not emit vacuous PASS: zero 'Failed to start' on unshipped channel (ADR-286)" "$LAST_OUT"
else
  pass "phase-a PASS omits vacuous PASS: zero 'Failed to start' on unshipped channel (ADR-286)"
fi
grep -qF "info: zero 'Failed to start' rows observed (systemd-path control check deferred to phase-b/post-reboot" < <(printf '%s' "$LAST_OUT") && \
  pass "phase-a PASS emits anchored deferral info note for systemd-path control check" || \
  fail "phase-a PASS emits anchored deferral info note for systemd-path control check" "$LAST_OUT"

rows "$TMP/r-oneattempt.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_timeout detail=boot=deadbee1.waited_s=150 \"host\":\"${HOST}\""
run "phase-a TRANSIENT: only one attempt so far (absence polls, does not fail)" 2 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-oneattempt.json" -- "${BASE_ARGS[@]}" --mode phase-a

rows "$TMP/r-baddone.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=2 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_timeout detail=boot=deadbee1.waited_s=150 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bootstrap-done detail=attempt=2 iid=abc123 \"host\":\"${HOST}\""
run "phase-a FAIL: bootstrap-done while the NIC was absent (the property under test, broken)" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-baddone.json" -- "${BASE_ARGS[@]}" --mode phase-a

: > "$TMP/empty-rows.json"
run "phase-a TRANSIENT: live anchor but zero host rows (dark so far, not dark forever)" 2 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/empty-rows.json" -- "${BASE_ARGS[@]}" --mode phase-a

# ── phase-b arms ──────────────────────────────────────────────────────────────
# THE P0 REGRESSION CASE (architecture review): private_nic_ok is emitted ONLY by the
# nic-wait helper, which runs only when nic_present FAILS — after the attach converges the
# next attempt skips it entirely. bootstrap-done must pass with nic_ok ABSENT.
rows "$TMP/r-phaseb.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=3 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-exit-1 detail=attempt=3 why=pull-timeout iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=4 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bootstrap-done detail=attempt=4 iid=abc123 \"host\":\"${HOST}\"" \
  "$CTRL_ROW"
run "phase-b PASS: bootstrap-done ALONE (private_nic_ok is unreachable in the happy path)" 0 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-phaseb.json" -- "${BASE_ARGS[@]}" --mode phase-b
grep -qF 'REHEARSAL_PHASE_B_RECOVERY=PASS' "$TMP/ev.env" && pass "evidence file carries REHEARSAL_PHASE_B_RECOVERY=PASS" \
  || fail "evidence file carries REHEARSAL_PHASE_B_RECOVERY=PASS" "$(cat "$TMP/ev.env")"

rows "$TMP/r-nodone.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_ok detail=boot=cafe0002.waited_s=4 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=3 iid=abc123 \"host\":\"${HOST}\"" \
  "$CTRL_ROW"
run "phase-b TRANSIENT: nic converged (with control row) but bootstrap-done not yet emitted" 2 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-nodone.json" -- "${BASE_ARGS[@]}" --mode phase-b

# bootstrap-done-DEGRADED writes NO latch — a substring match must not count it as done.
# CTRL_ROW is present so rc=2 proves single-cause rejection of DEGRADED (not missing control).
rows "$TMP/r-degraded.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bootstrap-done-DEGRADED detail=attempt=4 why=.redis-inactive iid=abc123 \"host\":\"${HOST}\"" \
  "$CTRL_ROW"
run "phase-b TRANSIENT: bootstrap-done-DEGRADED is NOT bootstrap-done (no latch was written)" 2 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-degraded.json" -- "${BASE_ARGS[@]}" --mode phase-b

# ── post-reboot arms ──────────────────────────────────────────────────────────
PRE_REBOOT="2026-01-01T00:00:00"
rows "$TMP/r-latch.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bs-token-restaged detail=ok=1.boot-trace.channel.re-armed \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=some-unrelated detail=harmless \"host\":\"${HOST}\"" \
  "$CTRL_ROW"
run "post-reboot PASS: restage anchor re-emitted ON THE PHONE-HOME CHANNEL, zero provision rows after boundary" 0 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-latch.json" -- "${BASE_ARGS[@]}" --mode post-reboot --reboot-since "$PRE_REBOOT"
grep -qF 'REHEARSAL_POST_REBOOT_LATCH=PASS' "$TMP/ev.env" && pass "evidence file carries REHEARSAL_POST_REBOOT_LATCH=PASS" \
  || fail "evidence file carries REHEARSAL_POST_REBOOT_LATCH=PASS" "$(cat "$TMP/ev.env")"

rows "$TMP/r-brokenlatch.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bs-token-restaged detail=ok=1 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=5 iid=abc123 \"host\":\"${HOST}\""
run "post-reboot FAIL: a provision-attempt-start after the boundary (latch broken)" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-brokenlatch.json" -- "${BASE_ARGS[@]}" --mode post-reboot --reboot-since "$PRE_REBOOT"

# THE CHANNEL-MISMATCH CASE (architecture review): the logger'd SOLEUR_INNGEST_BS_TOKEN_RESTAGED
# rides journald -> Vector, a DIFFERENT channel than the provision markers. Vector alive while
# phone-home is dead would vouch for a silence that was never measured — TRANSIENT, not PASS.
# CTRL_ROW is present so rc=2 proves single-cause rejection of Vector-only restage.
rows "$TMP/r-vectoronly.json" "$NOW" \
  "inngest-bs-token-restage[999]: SOLEUR_INNGEST_BS_TOKEN_RESTAGED ok=1 path=/run/inngest-bs-logs-token \"host\":\"${HOST}\"" \
  "$CTRL_ROW"
run "post-reboot TRANSIENT: Vector-only restage does not vouch for the phone-home silence" 2 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-vectoronly.json" -- "${BASE_ARGS[@]}" --mode post-reboot --reboot-since "$PRE_REBOOT"

rows "$TMP/r-norestage.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=unrelated detail=harmless \"host\":\"${HOST}\"" \
  "$CTRL_ROW"
run "post-reboot TRANSIENT: restage anchor not yet emitted after the boundary" 2 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-norestage.json" -- "${BASE_ARGS[@]}" --mode post-reboot --reboot-since "$PRE_REBOOT"

# pre-boundary rows must NOT count toward post-reboot assertions — the dt bound is real.
rows "$TMP/r-preboundary.json" "$PRE_REBOOT" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bs-token-restaged detail=ok=1 \"host\":\"${HOST}\""
run "post-reboot TRANSIENT: pre-boundary rows do not count (restage row older than --reboot-since)" 2 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-preboundary.json" -- "${BASE_ARGS[@]}" --mode post-reboot --reboot-since "2026-06-01T00:00:00"

# A bootstrap-done-DEGRADED after the boundary IS a provision marker (the unit re-entered,
# even if it finished degraded) — the latch assertion is zero provision rows, no exception.
rows "$TMP/r-postdegraded.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bs-token-restaged detail=ok=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bootstrap-done-DEGRADED detail=attempt=1 iid=abc123 \"host\":\"${HOST}\""
run "post-reboot FAIL: bootstrap-done-DEGRADED after the boundary is still provision re-entry" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-postdegraded.json" -- "${BASE_ARGS[@]}" --mode post-reboot --reboot-since "2026-06-01T00:00:00"

# ── #9939+#9962 forbidden-row arms: `Failed to start <tracked-unit>*` is a VIOLATION in every mode ──
# A LUKS unit start attempted before its EnvironmentFile= files existed is the benign ordering
# noise #9939 removes; the evidence artifact must FAIL on it, not merely carry it. These rows
# are journald/systemd text — they carry no stage= field — and they ride the same host filter
# as the phone-home rows.
# The failure rows below are the REAL journald-JSON wire shape (measured on the
# run-38031062344 storm: SYSLOG_IDENTIFIER=systemd, UNIT=, JOB_RESULT=failed, message= the
# unit's console text, host= the MACHINE name).
rows "$TMP/r-luksfail-a.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=2 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_timeout detail=boot=deadbee1.waited_s=150 \"host\":\"${HOST}\"" \
  "{\"SYSLOG_IDENTIFIER\":\"systemd\",\"UNIT\":\"inngest-luks-open.service\",\"JOB_RESULT\":\"failed\",\"message\":\"Failed to start inngest-luks-open.service - Open the LUKS mapper for /mnt/data before Redis starts (#7695).\",\"host\":\"${HOST}\"}"
run "phase-a FAIL: a 'Failed to start inngest-luks*' journal row is a violation, not noise" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-luksfail-a.json" -- "${BASE_ARGS[@]}" --mode phase-a

rows "$TMP/r-luksfail-b.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=3 iid=abc123 \"host\":\"${HOST}\"" \
  "{\"SYSLOG_IDENTIFIER\":\"systemd\",\"UNIT\":\"inngest-luks-cutover.service\",\"JOB_RESULT\":\"failed\",\"message\":\"Failed to start inngest-luks-cutover.service - Inngest Redis AOF LUKS blue-green cutover oneshot (FSM: armed->copying->copied->swapped->done / rollback; #6894).\",\"host\":\"${HOST}\"}" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bootstrap-done detail=attempt=4 iid=abc123 \"host\":\"${HOST}\""
run "phase-b FAIL: bootstrap-done does not excuse a 'Failed to start inngest-luks*' row" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-luksfail-b.json" -- "${BASE_ARGS[@]}" --mode phase-b

rows "$TMP/r-luksfail-post.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bs-token-restaged detail=ok=1 \"host\":\"${HOST}\"" \
  "{\"SYSLOG_IDENTIFIER\":\"systemd\",\"UNIT\":\"inngest-luks-open.service\",\"JOB_RESULT\":\"failed\",\"message\":\"Failed to start inngest-luks-open.service - Open the LUKS mapper for /mnt/data before Redis starts (#7695).\",\"host\":\"${HOST}\"}"
run "post-reboot FAIL: a 'Failed to start inngest-luks*' row after the boundary is a violation" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-luksfail-post.json" -- "${BASE_ARGS[@]}" --mode post-reboot --reboot-since "$PRE_REBOOT"

# NEGATIVE CONTROL (measured false-positive class, 2026-10-10): the needle text inside a
# NON-systemd row's body is NOT a LUKS failure — the inngest-server control API ships
# GitHub webhook payloads, and issue #9939's own title is the needle (10 such rows shipped
# from the prod machine in one hour under ident=doppler/_COMM=inngest). The check is
# systemd-row scoped; a doppler-tagged row carrying the phrase must NOT trip it.
rows "$TMP/r-luksfp.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=2 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_timeout detail=boot=deadbee1.waited_s=150 \"host\":\"${HOST}\"" \
  "{\"SYSLOG_IDENTIFIER\":\"doppler\",\"_COMM\":\"inngest\",\"_SYSTEMD_UNIT\":\"inngest-server.service\",\"message\":\"githubEvent=issues title=Failed to start inngest-luks-open.service on fresh provision\",\"host\":\"${HOST}\"}"
run "phase-a PASS: the needle text inside a non-systemd (webhook) row is not a LUKS failure" 0 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-luksfp.json" -- "${BASE_ARGS[@]}" --mode phase-a

# ── #9962: the needle widens to `Failed to start (inngest|vector|soleur-inngest)` — the
# conditioned units now include the flip pair, provision, heartbeat, vector and server, and a
# bare `inngest` prefix is blind to `Failed to start vector.service` /
# `soleur-inngest-provision.service` (journald text is unit-name-first). Same systemd-row
# scoping: SYSLOG_IDENTIFIER=systemd or the anchored `"UNIT"`/`UNIT=` field
# (anchored so the doppler row's `_SYSTEMD_UNIT` field name cannot match).
rows "$TMP/r-flipfail.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=2 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_timeout detail=boot=deadbee1.waited_s=150 \"host\":\"${HOST}\"" \
  "{\"SYSLOG_IDENTIFIER\":\"systemd\",\"UNIT\":\"inngest-cutover-flip.service\",\"JOB_RESULT\":\"failed\",\"message\":\"Failed to start inngest-cutover-flip.service - Inngest cutover flip oneshot (FSM: armed->flipping->done / rollback; #6178).\",\"host\":\"${HOST}\"}"
run "phase-a FAIL: a 'Failed to start inngest-cutover-flip*' journal row is a violation (#9962 needle)" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-flipfail.json" -- "${BASE_ARGS[@]}" --mode phase-a

rows "$TMP/r-serverfail.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=2 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_timeout detail=boot=deadbee1.waited_s=150 \"host\":\"${HOST}\"" \
  "{\"JOB_RESULT\":\"failed\",\"UNIT\":\"inngest-server.service\",\"message\":\"Failed to start inngest-server.service - Inngest self-hosted server (:8288/:8289, firewall+nftables scoped).\",\"host\":\"${HOST}\"}"
run "phase-a FAIL: a 'Failed to start inngest-server*' row flags via the UNIT arm even without SYSLOG_IDENTIFIER" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-serverfail.json" -- "${BASE_ARGS[@]}" --mode phase-a

# The two non-`inngest`-prefixed conditioned units (review P2: a bare `inngest` prefix was
# blind to them while the comment claimed coverage).
rows "$TMP/r-vectorfail.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=2 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_timeout detail=boot=deadbee1.waited_s=150 \"host\":\"${HOST}\"" \
  "{\"SYSLOG_IDENTIFIER\":\"systemd\",\"UNIT\":\"vector.service\",\"JOB_RESULT\":\"failed\",\"message\":\"Failed to start vector.service - Vector observability shipper (journald + host_metrics -> Better Stack Logs).\",\"host\":\"${HOST}\"}"
run "phase-a FAIL: a 'Failed to start vector.service' journal row is a violation (#9962 needle)" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-vectorfail.json" -- "${BASE_ARGS[@]}" --mode phase-a

rows "$TMP/r-provisionfail.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=2 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_timeout detail=boot=deadbee1.waited_s=150 \"host\":\"${HOST}\"" \
  "{\"SYSLOG_IDENTIFIER\":\"systemd\",\"UNIT\":\"soleur-inngest-provision.service\",\"JOB_RESULT\":\"failed\",\"message\":\"Failed to start soleur-inngest-provision.service - Provision the dedicated inngest host from its pinned bootstrap image, retrying until one attempt succeeds (#8562).\",\"host\":\"${HOST}\"}"
run "phase-a FAIL: a 'Failed to start soleur-inngest-provision*' journal row is a violation (#9962 needle)" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-provisionfail.json" -- "${BASE_ARGS[@]}" --mode phase-a

# EMBEDDED-JOURNALCTL FALSE-POSITIVE GUARD (review P2): post-boot-health rows carry
# `journalctl -u ... -n` output verbatim in jl= — a prior life's `systemd[N]: Failed to
# start inngest-*` console text can ride a CURRENT-life BOOT_STAGE row. A real systemd
# failure row never carries the SOLEUR_INNGEST_BOOT_STAGE marker, so marker rows are
# excluded before the scope arms run. This fixture must PASS (the embedded text is noise).
rows "$TMP/r-jlembedded.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=2 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_timeout detail=boot=deadbee1.waited_s=150 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=post-boot-health detail=iid=abc123 jl=[systemd[1]: Failed to start inngest-server.service - Inngest self-hosted server. ; systemd[1]: Failed to start vector.service - Vector observability shipper.] \"host\":\"${HOST}\""
run "phase-a PASS: a BOOT_STAGE row embedding journalctl 'Failed to start' text is not a violation" 0 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-jlembedded.json" -- "${BASE_ARGS[@]}" --mode phase-a

# ── #9786: `stage=unpointed_raw_refused` on a rehearsal host is a VIOLATION in every mode ──
# The rehearsal host is the one place the unpointed arm is allowed to format; the refusal there means the
# allowlist and the rehearsal config drifted apart. The row is the luks_emit shape the template really writes
# (stage=<name> rc=<n> blkid_type=<t> ... — a blank device reads BLK_TYPE empty, which luks_err emits as
# `unknown`). One arm per mode: the check is wired at three call sites and each needs its own proof.
REFUSED_ROW="SOLEUR_INNGEST_LUKS_STAGE stage=unpointed_raw_refused rc=1 blkid_type=unknown detail=FATAL \"host\":\"${HOST}\""
rows "$TMP/r-unprefused-a.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=2 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_timeout detail=boot=deadbee1.waited_s=150 \"host\":\"${HOST}\"" \
  "$REFUSED_ROW"
run "phase-a FAIL: a stage=unpointed_raw_refused row is a violation" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-unprefused-a.json" -- "${BASE_ARGS[@]}" --mode phase-a

rows "$TMP/r-unprefused-b.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bootstrap-done detail=iid=abc123 \"host\":\"${HOST}\"" \
  "$REFUSED_ROW"
run "phase-b FAIL: a stage=unpointed_raw_refused row is a violation even beside bootstrap-done" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-unprefused-b.json" -- "${BASE_ARGS[@]}" --mode phase-b

rows "$TMP/r-unprefused-post.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bs-token-restaged detail=ok=1 \"host\":\"${HOST}\"" \
  "$REFUSED_ROW"
run "post-reboot FAIL: a stage=unpointed_raw_refused row after the boundary is a violation" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-unprefused-post.json" -- "${BASE_ARGS[@]}" --mode post-reboot --reboot-since "$PRE_REBOOT"

# The second needle alternative: the inngest-luks-FAILED phone-home carries the failing stage in its detail
# (`stage=inngest-luks-FAILED stage=<name> rc=<n>`). Without an arm of its own, deleting that alternative leaves the
# suite green, and a drift in the phone-home row shape would then go unnoticed.
rows "$TMP/r-unprefused-ph.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=2 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_timeout detail=boot=deadbee1.waited_s=150 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=inngest-luks-FAILED stage=unpointed_raw_refused rc=1 \"host\":\"${HOST}\""
run "phase-a FAIL: the inngest-luks-FAILED phone-home row naming the refusal is a violation too" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-unprefused-ph.json" -- "${BASE_ARGS[@]}" --mode phase-a

# NEGATIVE CONTROL: the bare stage name inside a NON-journal row (a webhook payload quoting #9786's text) is not a
# refusal. The needle is anchored on the row shape, so a doppler-tagged body carrying the token must PASS.
rows "$TMP/r-unprefused-fp.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=2 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_timeout detail=boot=deadbee1.waited_s=150 \"host\":\"${HOST}\"" \
  "{\"SYSLOG_IDENTIFIER\":\"doppler\",\"_COMM\":\"inngest\",\"_SYSTEMD_UNIT\":\"inngest-server.service\",\"message\":\"githubEvent=issues title=strip the plaintext arm stage=unpointed_raw_refused is the new refusal\",\"host\":\"${HOST}\"}"
run "phase-a PASS: the bare stage name inside a non-journal (webhook) row is not a refusal" 0 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-unprefused-fp.json" -- "${BASE_ARGS[@]}" --mode phase-a

# --since IS THE SAME-RUN-ID RE-RUN GATE (the workflow passes it on every capture call): a
# prior life's bootstrap-done inside the window would trip the no-done check, but the bound
# excludes it — this arm proves the bound is wired, not just parsed.
# rows() truncates its output file each call, so the prior-life batch lands in a
# sibling file and is cat'd into the fixture — the pre-boundary rows are the
# entire point of this arm. The prior rows are dated INSIDE the 2h fallback
# window (PRIOR_DT = 60m before NOW) but BEFORE SINCE_BOUND (30m before NOW),
# and one carries a shape the iid join cannot rescue: a systemd 'Failed to start'
# journal row is host+window scoped by design (no iid=). A dropped --since flips
# this arm — the prior failure row re-enters HOST_ROWS and flags.
rows "$TMP/r-since-old.json" "$PRIOR_DT" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=zzz999 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bootstrap-done detail=attempt=9 iid=zzz999 \"host\":\"${HOST}\"" \
  "{\"SYSLOG_IDENTIFIER\":\"systemd\",\"PRIORITY\":\"3\",\"message\":\"Failed to start inngest-server.service\",\"host\":\"${HOST}\"}"
rows "$TMP/r-since.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-unit-armed detail=iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=1 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=2 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=private_nic_timeout detail=boot=deadbee1.waited_s=150 \"host\":\"${HOST}\""
cat "$TMP/r-since-old.json" >> "$TMP/r-since.json"
run "phase-a PASS under --since: a prior life's rows are excluded by the bound" 0 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-since.json" -- "${BASE_ARGS[@]}" --mode phase-a --since "$SINCE_BOUND" --out "$TMP/ev-since.env"
run "phase-a FAIL without --since: the same fixture's prior-life systemd failure row re-enters the window and flags (the arm's discrimination witness)" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-since.json" -- "${BASE_ARGS[@]}" --mode phase-a --out "$TMP/ev-nosince.env"


# ── #9963 systemd-path positive-control arms (phase-b and post-reboot) ────────
# The zero-'Failed to start' count is only as good as the channel that would carry such a
# row: a silently dead SYSLOG_IDENTIFIER=systemd delivery path reads as a green zero. The
# control row ($CTRL_ROW above) rides the SAME PRIORITY 3-4 admission arm a real failure row
# does, so marker AND systemd-tag must both be present before phase-b or post-reboot passes
# — the discriminator under test is that field shape, not the marker alone. Both units
# (inngest-server-probe.service and vector.service) install during phase-b bootstrap.

# (a) control PRESENT in phase-b: marker + SYSLOG_IDENTIFIER=systemd on the same row ->
# the arm proceeds and phase-b can PASS.
rows "$TMP/r-ctrlpresent.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=3 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bootstrap-done detail=attempt=4 iid=abc123 \"host\":\"${HOST}\"" \
  "$CTRL_ROW"
run "phase-b PASS: the systemd-path control row is observed (marker + SYSLOG_IDENTIFIER=systemd)" 0 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-ctrlpresent.json" -- "${BASE_ARGS[@]}" --mode phase-b
grep -qF 'systemd-path control row observed' < <(printf '%s' "$LAST_OUT") && \
  pass "control-present arm reports the control row observed" || \
  fail "control-present arm reports the control row observed" "$LAST_OUT"

# (b) control ABSENT in phase-b: bootstrap-done present but no control row -> a zero
# count is a `want` (TRANSIENT, keep polling), never a pass on an unproven channel, and
# the WAIT line must print before the zero-'Failed to start' PASS line (#9963 ordering).
rows "$TMP/r-noctrl.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=3 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bootstrap-done detail=attempt=4 iid=abc123 \"host\":\"${HOST}\"" \
  "{\"SYSLOG_IDENTIFIER\":\"systemd\",\"PRIORITY\":\"3\",\"message\":\"unrelated systemd noise with NO control marker\",\"host\":\"${HOST}\"}"
run "phase-b TRANSIENT: control absent -> want (a zero failed-count on an unproven path is not a pass)" 2 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-noctrl.json" -- "${BASE_ARGS[@]}" --mode phase-b
grep -qF 'systemd-path control row absent' < <(printf '%s' "$LAST_OUT") && \
  pass "control-absent arm names the missing control in its want" || \
  fail "control-absent arm names the missing control in its want" "$LAST_OUT"
assert_wait_before_zero_failed_pass "phase-b control-absent WAIT prints before PASS: zero 'Failed to start'"

# (c) CONTAMINATED in phase-b — the measured forgery classes riding one row set; each must
# NOT satisfy the own-field check; the arm stays TRANSIENT and never reports the control
# observed:
#   i. doppler-tagged marker row (webhook payloads quote repo text verbatim),
#  ii. marker + `SYSLOG_IDENTIFIER=systemd` PROSE on the same doppler row — the
#      commit-message/issue-body shape (an `=`-form substring the loose check
#      would have counted),
# iii. a PREFIX-IDENT row — `"SYSLOG_IDENTIFIER":"systemd-journald"` — and a
#      suffix FIELD-NAME row `"SYSLOG_IDENTIFIER_X":"systemd"` — both rejected
#      because the row's own SYSLOG_IDENTIFIER is not exactly 'systemd',
#  iv. a doppler row quoting the exact escaped field fragment verbatim — the
#      residual the text-level anchor could not close (security-review P2);
#      jq's own-field extraction makes the quoted text irrelevant,
#   v. the marker + field text embedded inside a BOOT_STAGE row's journal payload
#      (post-boot-health embeds `journalctl` output verbatim in jl= — the same
#      exclusion count_inngest_failed carries),
#  vi. a newline-split SYSLOG_IDENTIFIER (`"doppler\nsystemd"`) — rejected because
#      exact equality runs inside jq before stdout line splitting.
rows "$TMP/r-ctrlforge.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=3 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bootstrap-done detail=attempt=4 iid=abc123 \"host\":\"${HOST}\"" \
  "{\"SYSLOG_IDENTIFIER\":\"doppler\",\"_COMM\":\"inngest\",\"_SYSTEMD_UNIT\":\"inngest-server.service\",\"message\":\"SOLEUR_SYSTEMD_JOURNALD_CONTROL ts=1760222400 quoted inside a webhook payload\",\"host\":\"${HOST}\"}" \
  "{\"SYSLOG_IDENTIFIER\":\"doppler\",\"_COMM\":\"inngest\",\"message\":\"SOLEUR_SYSTEMD_JOURNALD_CONTROL ts=1760222400 and SYSLOG_IDENTIFIER=systemd prose quoted from the repo\",\"host\":\"${HOST}\"}" \
  "{\"SYSLOG_IDENTIFIER\":\"systemd-journald\",\"_COMM\":\"systemd-journald\",\"message\":\"SOLEUR_SYSTEMD_JOURNALD_CONTROL ts=1760222400 prefix-ident noise\",\"host\":\"${HOST}\"}" \
  "{\"SYSLOG_IDENTIFIER_X\":\"systemd\",\"message\":\"SOLEUR_SYSTEMD_JOURNALD_CONTROL suffix field-name noise\",\"host\":\"${HOST}\"}"
# Emit rows (iv), (v), and (vi) via json.dumps so quoting never relies on non-POSIX printf
# backslash handling, then verify the entire fixture round-trips cleanly.
python3 - "$TMP/r-ctrlforge.json" "$NOW" "$HOST" <<'PYEOF'
import json, sys
path, now, host = sys.argv[1], sys.argv[2], sys.argv[3]
extra_raws = [
    # (iv) valid inner JSON carrying verbatim "SYSLOG_IDENTIFIER":"systemd" in message
    json.dumps({
        "SYSLOG_IDENTIFIER": "doppler",
        "_COMM": "inngest",
        "message": 'SOLEUR_SYSTEMD_JOURNALD_CONTROL plus the verbatim fragment "SYSLOG_IDENTIFIER":"systemd" quoted from the repo',
        "host": host,
    }, separators=(",", ":")),
    # (v) BOOT_STAGE row embedding escaped journalctl excerpt in jl=
    f'SOLEUR_INNGEST_BOOT_STAGE stage=post-boot-health jl="journalctl excerpt: \\"SYSLOG_IDENTIFIER\\":\\"systemd\\" SOLEUR_SYSTEMD_JOURNALD_CONTROL embedded" "host":"{host}"',
    # (vi) newline-split SYSLOG_IDENTIFIER attempting line-oriented grep bypass
    json.dumps({
        "SYSLOG_IDENTIFIER": "doppler\nsystemd",
        "_COMM": "inngest",
        "message": "SOLEUR_SYSTEMD_JOURNALD_CONTROL newline-split ident forgery",
        "host": host,
    }, separators=(",", ":")),
]
with open(path, "a") as fh:
    for raw in extra_raws:
        fh.write(json.dumps({"dt": now, "raw": raw}, separators=(",", ":")) + "\n")
PYEOF
if python3 - "$TMP/r-ctrlforge.json" "$HOST" <<'PYEOF'
import json, sys
path, host = sys.argv[1], sys.argv[2]
inner_json_count = 0
found_iv = False
found_v = False
found_vi = False
sql_host_needle = f'"host":"{host}"'
for i, line in enumerate(open(path), 1):
    line = line.strip()
    if not line:
        continue
    o = json.loads(line)
    raw = o["raw"]
    assert sql_host_needle in raw, f"line {i} missing SQL host predicate {sql_host_needle}"
    if raw.startswith("SOLEUR_INNGEST_BOOT_STAGE"):
        if "jl=" in raw and "SOLEUR_SYSTEMD_JOURNALD_CONTROL" in raw and r'\"SYSLOG_IDENTIFIER\":\"systemd\"' in raw:
            found_v = True
        continue
    inner = json.loads(raw)
    assert isinstance(inner, dict), f"line {i} inner raw must decode to JSON object"
    inner_json_count += 1
    if inner.get("SYSLOG_IDENTIFIER") == "doppler" and "verbatim fragment" in inner.get("message", ""):
        found_iv = True
        assert '"SYSLOG_IDENTIFIER":"systemd"' in inner["message"], \
            "row (iv) must carry the verbatim field pair inside its message"
    if inner.get("SYSLOG_IDENTIFIER") == "doppler\nsystemd":
        found_vi = True
assert inner_json_count == 6, f"expected 6 inner JSON forgery rows, got {inner_json_count}"
assert found_iv, "escaped-fragment row (iv) must decode to a valid inner object"
assert found_v, "BOOT_STAGE-embedded row (v) must carry jl=, marker, and field pair"
assert found_vi, "newline-split row (vi) must decode with literal newline in SYSLOG_IDENTIFIER"
PYEOF
then
  pass "r-ctrlforge.json round-trip guard: all 6 JSON forgery rows + BOOT_STAGE row (v) valid"
else
  fail "r-ctrlforge.json round-trip guard: fixture structure invalid"
fi
run "phase-b TRANSIENT: contaminated rows (doppler, =-prose, prefix-ident, newline-split, BOOT_STAGE embed) do NOT satisfy the control" 2 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-ctrlforge.json" -- "${BASE_ARGS[@]}" --mode phase-b
if grep -qF 'systemd-path control row observed' < <(printf '%s' "$LAST_OUT"); then
  fail "contaminated arm never reports the control row observed" "$LAST_OUT"
else
  pass "contaminated arm never reports the control row observed"
fi
# The TRANSIENT must come from the evaluation, not a dead transport: a stub crash
# also exits 2 but never prints the want line — pin it positively (arm b's shape).
grep -qF 'systemd-path control row absent' < <(printf '%s' "$LAST_OUT") && \
  pass "contaminated arm's TRANSIENT is the want, not a transport fault" || \
  fail "contaminated arm's TRANSIENT is the want, not a transport fault" "$LAST_OUT"

# (d) PHASE-B --since ISOLATION, CANONICAL --since PASS, & --window-only FALLBACK (CTO Item 2B):
# inngest-bootstrap.sh starts inngest-server-probe.service and vector.service strictly
# after phase-b-since.txt and before bootstrap-done, so phase-b binds systemd_path_check
# to --since-scoped HOST_ROWS. A stale pre-since control row (e.g. from a prior attempt
# sharing the same run id) must NOT satisfy phase-b --since (arm d1), a fresh post-since
# control row PASSes canonical phase-b --since (arm d1b), and a manual --window-only
# invocation (no --since, including at exact 61 MINUTE floor) observes rows inside --window (arm d2).
rows "$TMP/r-phaseb-ctrl.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=3 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-exit-1 detail=attempt=3 why=pull-timeout iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=4 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bootstrap-done detail=attempt=4 iid=abc123 \"host\":\"${HOST}\""
rows "$TMP/r-phaseb-ctrl-old.json" "$CTRL_DT" "$CTRL_ROW"
cat "$TMP/r-phaseb-ctrl-old.json" >> "$TMP/r-phaseb-ctrl.json"
run "phase-b TRANSIENT under --since: a stale pre-since control row does NOT satisfy phase-b (same-run-id isolation)" 2 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-phaseb-ctrl.json" -- "${BASE_ARGS[@]}" --mode phase-b --since "$SINCE_B"
grep -qF 'systemd-path control row absent' < <(printf '%s' "$LAST_OUT") && \
  pass "phase-b --since rejects stale pre-since control row" || \
  fail "phase-b --since rejects stale pre-since control row" "$LAST_OUT"
grep -qF 'PASS: bootstrap-done emitted' < <(printf '%s' "$LAST_OUT") && \
  pass "phase-b --since stale-control arm confirms bootstrap-done passed (rc=2 is solely missing control)" || \
  fail "phase-b --since stale-control arm confirms bootstrap-done passed (rc=2 is solely missing control)" "$LAST_OUT"

rows "$TMP/r-phaseb-since-fresh.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=provision-attempt-start detail=attempt=3 iid=abc123 \"host\":\"${HOST}\"" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bootstrap-done detail=attempt=4 iid=abc123 \"host\":\"${HOST}\"" \
  "$CTRL_ROW"
run "phase-b PASS under --since: fresh post-since control row satisfies canonical workflow invocation" 0 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-phaseb-since-fresh.json" -- "${BASE_ARGS[@]}" --mode phase-b --since "$SINCE_B"
grep -qF 'systemd-path control row observed' < <(printf '%s' "$LAST_OUT") && \
  pass "phase-b --since canonical PASS reports control row observed" || \
  fail "phase-b --since canonical PASS reports control row observed" "$LAST_OUT"
grep -qF 'REHEARSAL_PHASE_B_RECOVERY=PASS' "$TMP/ev.env" && \
  pass "phase-b --since canonical PASS writes REHEARSAL_PHASE_B_RECOVERY=PASS" || \
  fail "phase-b --since canonical PASS writes REHEARSAL_PHASE_B_RECOVERY=PASS" "$(cat "$TMP/ev.env")"

run "phase-b PASS without --since at 61 MINUTE lower boundary: --window-only mode observes control row inside --window" 0 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-phaseb-ctrl.json" -- \
  --host-name "$HOST" --evidence-url "$URL" --out "$TMP/ev.env" --window "61 MINUTE" --mode phase-b
grep -qF 'systemd-path control row observed' < <(printf '%s' "$LAST_OUT") && \
  pass "phase-b --window-only arm reports the control row observed" || \
  fail "phase-b --window-only arm reports the control row observed" "$LAST_OUT"

rows "$TMP/r-phaseb-noctrl.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bootstrap-done detail=attempt=4 iid=abc123 \"host\":\"${HOST}\""
run "phase-b TRANSIENT: no control row under --since -> want (still not a pass)" 2 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-phaseb-noctrl.json" -- "${BASE_ARGS[@]}" --mode phase-b --since "$SINCE_B"
grep -qF 'systemd-path control row absent' < <(printf '%s' "$LAST_OUT") && \
  pass "phase-b absent arm names the missing control" || \
  fail "phase-b absent arm names the missing control" "$LAST_OUT"

# (e) POST-REBOOT CONTROL ISOLATION & CANONICAL PASS: post-reboot binds systemd_path_check
# to POST_ROWS (dt > --reboot-since). A pre-reboot control row inside --window/--since must
# NOT satisfy post-reboot (e1), while a fresh post-reboot control row PASSes canonical
# --since + --reboot-since invocation (e2).
REBOOT_BOUND="$SINCE_B"
rows "$TMP/r-post-noctrl.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bs-token-restaged detail=ok=1.boot-trace.channel.re-armed \"host\":\"${HOST}\""
rows "$TMP/r-post-prectrl.json" "$CTRL_DT" "$CTRL_ROW"
cat "$TMP/r-post-prectrl.json" >> "$TMP/r-post-noctrl.json"
run "post-reboot TRANSIENT: pre-reboot control row does NOT satisfy post-reboot (POST_ROWS bound)" 2 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-post-noctrl.json" -- "${BASE_ARGS[@]}" --mode post-reboot --since "$PRIOR_DT" --reboot-since "$REBOOT_BOUND"
grep -qF 'systemd-path control row absent' < <(printf '%s' "$LAST_OUT") && \
  pass "post-reboot control-absent arm names the missing control" || \
  fail "post-reboot control-absent arm names the missing control" "$LAST_OUT"
grep -qF 'token-restage anchor re-emitted post-reboot' < <(printf '%s' "$LAST_OUT") && \
  pass "post-reboot control-absent arm confirms restage anchor passed (rc=2 is solely missing control)" || \
  fail "post-reboot control-absent arm confirms restage anchor passed (rc=2 is solely missing control)" "$LAST_OUT"
assert_wait_before_zero_failed_pass "post-reboot control-absent WAIT prints before PASS: zero 'Failed to start'"

rows "$TMP/r-post-fresh.json" "$NOW" \
  "SOLEUR_INNGEST_BOOT_STAGE stage=bs-token-restaged detail=ok=1.boot-trace.channel.re-armed \"host\":\"${HOST}\"" \
  "$CTRL_ROW"
run "post-reboot PASS under --since + --reboot-since: fresh post-reboot control row satisfies canonical workflow invocation" 0 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-post-fresh.json" -- "${BASE_ARGS[@]}" --mode post-reboot --since "$PRIOR_DT" --reboot-since "$REBOOT_BOUND"
grep -qF 'REHEARSAL_POST_REBOOT_LATCH=PASS' "$TMP/ev.env" && \
  pass "post-reboot canonical PASS writes REHEARSAL_POST_REBOOT_LATCH=PASS" || \
  fail "post-reboot canonical PASS writes REHEARSAL_POST_REBOOT_LATCH=PASS" "$(cat "$TMP/ev.env")"

# ── #14638 Phase-B soleur-inngest-provision.service retry disambiguation ──────
# Reusable Python compact-JSON fixture writer (single batched Python invocation writing
# all fixtures via open(path, "w") — zero shell redirects on positional $1, preserving
# fixture-relative-assert.baseline.txt SITES=2; json.dumps(..., separators=(",", ":"))
# + host-needle round-trip assert on every row).
python3 - "$TMP" "$NOW" "$HOST" "$CTRL_ROW" <<'PYEOF'
import json, os, sys

tmp_dir, dt, host, ctrl_row = sys.argv[1:5]
sql_host_needle = f'"host":"{host}"'

def jdump(obj):
    return json.dumps(obj, separators=(",", ":"), ensure_ascii=False)

def wrap_raw(raw_str, extra_outer=None):
    assert sql_host_needle in raw_str, f"fixture raw missing {sql_host_needle}: {raw_str[:120]}"
    outer = {"dt": dt, "raw": raw_str}
    if extra_outer:
        outer.update(extra_outer)
    return jdump(outer)

def prov(drop=(), **overrides):
    d = {
        "SYSLOG_IDENTIFIER": "systemd",
        "UNIT": "soleur-inngest-provision.service",
        "JOB_RESULT": "failed",
        "message": "Failed to start soleur-inngest-provision.service.",
        "host": host,
    }
    for k in drop:
        d.pop(k, None)
    d.update(overrides)
    return jdump(d)

boot_done = f'SOLEUR_INNGEST_BOOT_STAGE stage=bootstrap-done detail=attempt=4 iid=abc123 "host":"{host}"'
restaged = f'SOLEUR_INNGEST_BOOT_STAGE stage=bs-token-restaged detail=ok=1.boot-trace.channel.re-armed "host":"{host}"'
valid_prov_with_desc = prov(message="Failed to start soleur-inngest-provision.service - Provision inngest host (#8562).")
valid_prov_no_job_result = prov(drop=("JOB_RESULT",))
doppler_quote = jdump({
    "SYSLOG_IDENTIFIER": "doppler",
    "_COMM": "inngest",
    "_SYSTEMD_UNIT": "inngest-server.service",
    "message": "githubEvent=issues title=Failed to start soleur-inngest-provision.service on Phase A",
    "host": host,
})
tls_fail = prov(UNIT="soleur-inngest-tls.service", message="Failed to start soleur-inngest-tls.service - Inngest link TLS terminator.")

def raw_escape_F(raw_json):
    # Replace first literal "Failed to start" inside JSON string with RFC 8259 \u0046ailed to start
    return raw_json.replace("Failed to start", r"\u0046ailed to start", 1)

fixtures = {
    "r-pb-pos.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(valid_prov_with_desc), wrap_raw(valid_prov_no_job_result), wrap_raw(doppler_quote)],
    "r-pb-doppler.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(doppler_quote)],
    "r-pb-bootstage-json.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(detail="SOLEUR_INNGEST_BOOT_STAGE"))],
    "r-pb-mixed.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(valid_prov_with_desc), wrap_raw(tls_fail)],
    "r-pb-timer.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(UNIT="soleur-inngest-provision.timer", message="Failed to start soleur-inngest-provision.timer - Provision retry timer."))],
    "r-phaseb-missing-syslog-ident.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(drop=("SYSLOG_IDENTIFIER",)))],
    "r-phaseb-non-systemd-ident.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(SYSLOG_IDENTIFIER="doppler"))],
    "r-phaseb-job-result-timeout.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(JOB_RESULT="timeout"))],
    "r-phaseb-job-result-null.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(JOB_RESULT=None))],
    "r-phaseb-mixed-field-a.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(message="Failed to start soleur-inngest-tls.service."))],
    "r-phaseb-mixed-field-b.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(UNIT="soleur-inngest-tls.service"))],
    "r-phaseb-prefix-garbage.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(message="ALERT prod; Failed to start soleur-inngest-provision.service."))],
    "r-phaseb-u2028.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(message="Failed to start soleur-inngest-provision.service - ok\u2028extra"))],
    "r-phaseb-u2029.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(message="Failed to start soleur-inngest-provision.service - ok\u2029extra"))],
    "r-phaseb-u0085-nel.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(message="Failed to start soleur-inngest-provision.service - ok\u0085extra"))],
    "r-phaseb-inner-sibling-message.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(MESSAGE="Failed to start soleur-inngest-tls.service."))],
    "r-phaseb-outer-sibling-extra.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(valid_prov_no_job_result, extra_outer={"extra": "Failed to start soleur-inngest-tls.service."})],
    "r-phaseb-dup-unit-key.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw('{"SYSLOG_IDENTIFIER":"systemd","UNIT":"soleur-inngest-tls.service","UNIT":"soleur-inngest-provision.service","JOB_RESULT":"failed","message":"Failed to start soleur-inngest-provision.service.","host":"' + host + '"}')],
    "r-phaseb-u0046-inner-sibling.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(raw_escape_F(prov(MESSAGE="Failed to start soleur-inngest-tls.service.")))],
    "r-phaseb-u0046-outer-sibling.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(raw_escape_F(valid_prov_no_job_result), extra_outer={"extra": "Failed to start soleur-inngest-tls.service."})],
    "r-phaseb-u0055nit-dup.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw('{"SYSLOG_IDENTIFIER":"systemd","UNIT":"soleur-inngest-tls.service","\\u0055NIT":"soleur-inngest-provision.service","JOB_RESULT":"failed","message":"Failed to start soleur-inngest-provision.service.","host":"' + host + '"}')],
    "r-phaseb-dup-outer-raw.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), '{"dt":' + jdump(dt) + ',"raw":' + jdump(tls_fail) + ',"raw":' + jdump(valid_prov_no_job_result) + '}'],
    "r-phaseb-dup-syslog-ident.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw('{"SYSLOG_IDENTIFIER":"doppler","SYSLOG_IDENTIFIER":"systemd","UNIT":"soleur-inngest-provision.service","JOB_RESULT":"failed","message":"Failed to start soleur-inngest-provision.service.","host":"' + host + '"}')],
    "r-phaseb-dup-job-result.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw('{"SYSLOG_IDENTIFIER":"systemd","UNIT":"soleur-inngest-provision.service","JOB_RESULT":"timeout","JOB_RESULT":"failed","message":"Failed to start soleur-inngest-provision.service.","host":"' + host + '"}')],
    "r-phaseb-nonstring-message.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(message=["Failed to start soleur-inngest-provision.service."]))],
    "r-phaseb-multiline-lf.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(message="Failed to start soleur-inngest-provision.service - ok\nFailed to start soleur-inngest-tls.service"))],
    "r-phaseb-multiline-cr.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(message="Failed to start soleur-inngest-provision.service - ok\rFailed to start soleur-inngest-tls.service"))],
    "r-phaseb-singleline-dual.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(message="Failed to start soleur-inngest-provision.service - ok Failed to start soleur-inngest-tls.service"))],
    "r-phaseb-doublespace-dual.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(message="Failed to start soleur-inngest-provision.service - ok Failed to start  soleur-inngest-tls.service"))],
    "r-phaseb-slash-smuggle.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(prov(message="Failed to start soleur-inngest-provision.service/vector.service"))],
    "r-phaseb-nonjson-console.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(f'systemd[1]: Failed to start soleur-inngest-provision.service - Provision inngest host. "host":"{host}"')],
    "r-phaseb-array-raw.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(jdump([{"host": host, "SYSLOG_IDENTIFIER": "systemd", "message": "Failed to start soleur-inngest-tls.service"}]))],
    "r-pb-jqfault.json": [wrap_raw(boot_done), wrap_raw(ctrl_row), wrap_raw(tls_fail)],
    "r-post-prov.json": [wrap_raw(restaged), wrap_raw(ctrl_row), wrap_raw(valid_prov_with_desc)],
}

for fname, lines in fixtures.items():
    with open(os.path.join(tmp_dir, fname), "w") as fh:
        for ln in lines:
            json.loads(ln)
            fh.write(ln + "\n")
PYEOF

# 1. Positive Phase-B exemption (2 valid provision retries + 1 doppler quote -> exempted 2, PASS)
run "phase-b PASS: 2 valid soleur-inngest-provision.service retries exempted + doppler quote ignored (#14638)" 0 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-pb-pos.json" -- "${BASE_ARGS[@]}" --mode phase-b
if grep -qF "info: exempted 2 Phase-B 'Failed to start soleur-inngest-provision.service' retry row(s)" < <(printf '%s' "$LAST_OUT"); then
  pass "phase-b positive arm reports exact count (info: exempted 2, not counting doppler quote)"
else
  fail "phase-b positive arm reports exact count (info: exempted 2, not counting doppler quote)" "$LAST_OUT"
fi
if grep -qF "PASS: zero 'Failed to start' journal rows for tracked units" < <(printf '%s' "$LAST_OUT"); then
  pass "phase-b positive arm preserves PASS: zero 'Failed to start' journal rows for tracked units"
else
  fail "phase-b positive arm preserves PASS: zero 'Failed to start' journal rows for tracked units" "$LAST_OUT"
fi
if grep -qF 'REHEARSAL_PHASE_B_RECOVERY=PASS' "$TMP/ev.env"; then
  pass "phase-b positive arm writes REHEARSAL_PHASE_B_RECOVERY=PASS"
else
  fail "phase-b positive arm writes REHEARSAL_PHASE_B_RECOVERY=PASS" "$(cat "$TMP/ev.env")"
fi

# 2. Standalone doppler-quote and BOOT_STAGE JSON PASS arms (zero info: exempted line)
run "phase-b PASS: standalone doppler quote row passes without triggering exemption note" 0 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-pb-doppler.json" -- "${BASE_ARGS[@]}" --mode phase-b
if grep -qF "info: exempted " < <(printf '%s' "$LAST_OUT"); then
  fail "phase-b doppler-only arm must not emit info: exempted line" "$LAST_OUT"
else
  pass "phase-b doppler-only arm emits zero info: exempted line"
fi

run "phase-b PASS: JSON provision row carrying SOLEUR_INNGEST_BOOT_STAGE is not counted as exempted (parity with count_inngest_failed)" 0 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-pb-bootstage-json.json" -- "${BASE_ARGS[@]}" --mode phase-b
if grep -qF "info: exempted " < <(printf '%s' "$LAST_OUT"); then
  fail "phase-b BOOT_STAGE JSON row must not emit info: exempted line" "$LAST_OUT"
else
  pass "phase-b BOOT_STAGE JSON row emits zero info: exempted line"
fi

# 3. Mixed-batch and prefix look-alike FAIL arms (single-cause: bootstrap-done + CTRL_ROW present)
run "phase-b FAIL: valid provision retry alongside Failed to start soleur-inngest-tls.service still violates" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-pb-mixed.json" -- "${BASE_ARGS[@]}" --mode phase-b
if grep -qF "info: exempted 1 Phase-B" < <(printf '%s' "$LAST_OUT") && grep -qF "VIOLATION: 1 'Failed to start" < <(printf '%s' "$LAST_OUT"); then
  pass "phase-b mixed-batch reports info: exempted 1 AND VIOLATION: 1 'Failed to start'"
else
  fail "phase-b mixed-batch reports info: exempted 1 AND VIOLATION: 1 'Failed to start'" "$LAST_OUT"
fi

run "phase-b FAIL: prefix look-alike soleur-inngest-provision.timer is NOT exempted" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-pb-timer.json" -- "${BASE_ARGS[@]}" --mode phase-b

# 4. Clause-killing, forgery, smuggling, & fail-closed FAIL arms (each in its own invocation)
for _pb_fail_pair in \
  "phaseb-missing-syslog-ident:phase-b FAIL: missing SYSLOG_IDENTIFIER with UNIT=provision is NOT exempted" \
  "phaseb-non-systemd-ident:phase-b FAIL: non-systemd SYSLOG_IDENTIFIER with UNIT=provision is NOT exempted" \
  "phaseb-job-result-timeout:phase-b FAIL: JOB_RESULT=timeout is NOT exempted" \
  "phaseb-job-result-null:phase-b FAIL: explicit JSON null JOB_RESULT is NOT exempted" \
  "phaseb-mixed-field-a:phase-b FAIL: mixed-field UNIT=provision with message=tls is NOT exempted" \
  "phaseb-mixed-field-b:phase-b FAIL: mixed-field UNIT=tls with message=provision is NOT exempted" \
  "phaseb-prefix-garbage:phase-b FAIL: prefix garbage before Failed to start is NOT exempted" \
  "phaseb-u2028:phase-b FAIL: U+2028 line separator in message is NOT exempted" \
  "phaseb-u2029:phase-b FAIL: U+2029 paragraph separator in message is NOT exempted" \
  "phaseb-u0085-nel:phase-b FAIL: U+0085 NEL separator in message is NOT exempted" \
  "phaseb-inner-sibling-message:phase-b FAIL: inner sibling MESSAGE smuggling is NOT exempted" \
  "phaseb-outer-sibling-extra:phase-b FAIL: outer sibling extra field smuggling is NOT exempted" \
  "phaseb-dup-unit-key:phase-b FAIL: duplicate UNIT key smuggling is NOT exempted" \
  "phaseb-u0046-inner-sibling:phase-b FAIL: RFC 8259 \\u0046 inner sibling MESSAGE smuggling is NOT exempted" \
  "phaseb-u0046-outer-sibling:phase-b FAIL: RFC 8259 \\u0046 outer sibling extra smuggling is NOT exempted" \
  "phaseb-u0055nit-dup:phase-b FAIL: RFC 8259 \\u0055NIT duplicate key smuggling is NOT exempted" \
  "phaseb-dup-outer-raw:phase-b FAIL: duplicate outer raw key smuggling is NOT exempted" \
  "phaseb-dup-syslog-ident:phase-b FAIL: duplicate SYSLOG_IDENTIFIER key smuggling is NOT exempted" \
  "phaseb-dup-job-result:phase-b FAIL: duplicate JOB_RESULT key smuggling is NOT exempted" \
  "phaseb-nonstring-message:phase-b FAIL: non-string array message reaches type guard and fails closed as VIOLATION (never jq crash)" \
  "phaseb-multiline-lf:phase-b FAIL: multi-line LF dual-message smuggling is NOT exempted" \
  "phaseb-multiline-cr:phase-b FAIL: multi-line CR dual-message smuggling is NOT exempted" \
  "phaseb-singleline-dual:phase-b FAIL: single-line dual Failed to start message is NOT exempted" \
  "phaseb-doublespace-dual:phase-b FAIL: double-space dual Failed to start message is NOT exempted" \
  "phaseb-slash-smuggle:phase-b FAIL: slash-smuggled soleur-inngest-provision.service/vector.service is NOT exempted" \
  "phaseb-nonjson-console:phase-b FAIL: non-JSON plain-text console row fails closed (NOT exempted)" \
  "phaseb-array-raw:phase-b FAIL: compact JSON array-of-object .raw fails closed (NOT exempted)" \
  ; do
  _fkind="${_pb_fail_pair%%:*}"; _flbl="${_pb_fail_pair#*:}"
  run "$_flbl" 1 "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-${_fkind}.json" -- "${BASE_ARGS[@]}" --mode phase-b
  if grep -qF "VIOLATION: 1 'Failed to start" < <(printf '%s' "$LAST_OUT"); then
    pass "${_fkind} reports VIOLATION: 1 'Failed to start'"
  else
    fail "${_fkind} reports VIOLATION: 1 'Failed to start'" "$LAST_OUT"
  fi
done

# 5. Non-vacuous PATH-shimmed jq and sed fault-injection arms (rc=2 TRANSIENT, never false-PASS)
REAL_JQ="$(command -v jq)"
mkdir -p "$TMP/jq-fault-bin"
cat > "$TMP/jq-fault-bin/jq" <<JQF
#!/usr/bin/env bash
if [[ "\$*" == *"soleur-inngest-provision.service"* ]]; then
  cat >/dev/null
  : > "$TMP/jq-fault.hit"
  exit 3
fi
exec "$REAL_JQ" "\$@"
JQF
chmod +x "$TMP/jq-fault-bin/jq"
rm -f "$TMP/jq-fault.hit"
run "phase-b TRANSIENT: jq partition failure fails closed (exit 2, never empty-row false-PASS)" 2 \
  "${BASE_ENV[@]}" PATH="$TMP/jq-fault-bin:$PATH" STUB_ROWS="$TMP/r-pb-jqfault.json" -- "${BASE_ARGS[@]}" --mode phase-b
if [[ -f "$TMP/jq-fault.hit" ]]; then
  pass "jq fault-injection shim was actually invoked on the Phase-B provision partition"
else
  fail "jq fault-injection shim was NOT hit (test would be vacuous)" "$LAST_OUT"
fi
if grep -qF "anchor: source is answering" < <(printf '%s' "$LAST_OUT"); then
  pass "jq fault-injection ran past live anchor"
else
  fail "jq fault-injection ran past live anchor" "$LAST_OUT"
fi
if grep -qF "systemd-path control row observed" < <(printf '%s' "$LAST_OUT"); then
  pass "jq fault-injection ran past systemd-path control check"
else
  fail "jq fault-injection ran past systemd-path control check" "$LAST_OUT"
fi
if grep -qF "TRANSIENT: phase-b provision-retry partition failed" < <(printf '%s' "$LAST_OUT"); then
  pass "jq fault-injection emits TRANSIENT: phase-b provision-retry partition failed"
else
  fail "jq fault-injection emits TRANSIENT: phase-b provision-retry partition failed" "$LAST_OUT"
fi
if [[ ! -s "$TMP/ev.env" ]]; then
  pass "jq fault-injection leaves evidence file empty (write-on-PASS preserved)"
else
  fail "jq fault-injection wrote to evidence file" "$(cat "$TMP/ev.env")"
fi

REAL_SED="$(command -v sed)"
mkdir -p "$TMP/sed-fault-bin"
cat > "$TMP/sed-fault-bin/sed" <<SEDF
#!/usr/bin/env bash
if [[ "\$*" == *"s/^K://p"* ]]; then
  cat >/dev/null
  : > "$TMP/sed-fault.hit"
  exit 3
fi
exec "$REAL_SED" "\$@"
SEDF
chmod +x "$TMP/sed-fault-bin/sed"
rm -f "$TMP/sed-fault.hit"
run "phase-b TRANSIENT: sed strip failure fails closed (exit 2, never empty-row false-PASS)" 2 \
  "${BASE_ENV[@]}" PATH="$TMP/sed-fault-bin:$PATH" STUB_ROWS="$TMP/r-pb-jqfault.json" -- "${BASE_ARGS[@]}" --mode phase-b
if [[ -f "$TMP/sed-fault.hit" ]]; then
  pass "sed fault-injection shim was actually invoked on the Phase-B strip step"
else
  fail "sed fault-injection shim was NOT hit (test would be vacuous)" "$LAST_OUT"
fi
if grep -qF "TRANSIENT: phase-b provision-retry strip failed" < <(printf '%s' "$LAST_OUT"); then
  pass "sed fault-injection emits TRANSIENT: phase-b provision-retry strip failed"
else
  fail "sed fault-injection emits TRANSIENT: phase-b provision-retry strip failed" "$LAST_OUT"
fi
if [[ ! -s "$TMP/ev.env" ]]; then
  pass "sed fault-injection leaves evidence file empty (write-on-PASS preserved)"
else
  fail "sed fault-injection wrote to evidence file" "$(cat "$TMP/ev.env")"
fi

# 6. post-reboot strictness FAIL arm on the exact same valid provision-retry row
run "post-reboot FAIL: exact same valid soleur-inngest-provision.service row is NOT exempted post-reboot" 1 \
  "${BASE_ENV[@]}" STUB_ROWS="$TMP/r-post-prov.json" -- "${BASE_ARGS[@]}" --mode post-reboot --reboot-since "$PRE_REBOOT"

# ── floors (ADR-193): the ledger, never a bare counter ────────────────────────
# `fails` is a scalar counter for exactly this floor: the vacuity guard's mutant slice
# initializes counters (`X=$((X+1))` increments) but not the FAILURES array — a floor on
# `${#FAILURES[@]}` dies unbound under set -u and scores CONSTRUCTION, not FIRES. And MIN
# must sit ADJACENT to the `if` — the mutant builder's walk-back stops at any comment.
MIN=148
if (( passes + fails < MIN )); then
  printf '[FATAL] anti-vacuity floor: only %s assertions ran, floor is %s\n' "$((passes + fails))" "$MIN" >&2
  exit 1
fi
printf '\n=== %s passed, %s failed ===\n\n' "$passes" "${#FAILURES[@]}"
for f in ${FAILURES[@]+"${FAILURES[@]}"}; do printf '  FAIL %s\n' "$f"; done
exit $(( ${#FAILURES[@]} > 0 ))
