#!/usr/bin/env bash
# #6604 — structural gates for the /workspaces LUKS drift observability plumbing (Phase 2).
# Asserts the emit envelope carries the sentry-alert filter tags (DP-8) and reads the BAKED DSN
# first (DP-9), the daily probe reads the passphrase via the pinned scoped-config form (R9) and
# never `doppler run/download --config prd_workspaces_luks`, the cadence is DAILY (not a 5-min
# poll), and the Vector tag + Sentry alert + heartbeat are wired. Every grep is anchored on a
# syntactic construct, never a bare token that also appears in a comment (cq-assert-anchor-not-bare-token).
#
# Run: bash apps/web-platform/infra/luks-monitor.test.sh
# SC2218: the harness sourced below redefines ok()/no() (reclaimed on purpose, see the RECLAIM note), so
# the linter binds the early calls to the later definition. The first definitions at the top are the live ones.
# shellcheck disable=SC2218
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EMIT="$DIR/workspaces-luks-emit.sh"
PROBE="$DIR/luks-monitor.sh"
SERVICE="$DIR/luks-monitor.service"
TIMER="$DIR/luks-monitor.timer"
VECTOR="$DIR/vector.toml"
SENTRY="$DIR/sentry/issue-alerts.tf"
UPTIME="$DIR/uptime-alerts.tf"

passes=0
fails=0
ok()   { passes=$((passes + 1)); echo "[ok] $1"; }
no()   { fails=$((fails + 1)); echo "[FAIL] $1" >&2; }
have() { grep -qE "$1" "$2"; }

# (a) Vector allowlist carries the luks-monitor tag as a quoted list member (not a comment).
if have '^[[:space:]]*"luks-monitor",[[:space:]]*$' "$VECTOR"; then
  ok "vector.toml include_matches.SYSLOG_IDENTIFIER contains \"luks-monitor\""
else
  no "vector.toml must list \"luks-monitor\", in include_matches.SYSLOG_IDENTIFIER"
fi

# (b) The emit envelope carries BOTH filter tags (DP-8) — the sentry_issue_alert filter_match=all
#     requires both, and Vector never reaches Sentry, so the page depends on this envelope.
if have '"feature":"workspaces-luks"' "$EMIT" && have '"op":"workspaces-luks-drift"' "$EMIT"; then
  ok "workspaces-luks-emit.sh envelope carries feature=workspaces-luks AND op=workspaces-luks-drift (DP-8)"
else
  no "workspaces-luks-emit.sh must carry BOTH feature=workspaces-luks and op=workspaces-luks-drift tags"
fi

# (b2) All nine discriminating fields are present in the envelope.
missing=""
for f in device_type mount_source mapper_present luks_open_result header_uuid_match \
         cryptsetup_unit_result doppler_reachable mountpoint_ok host reason; do
  have "\"$f\":\"%s\"" "$EMIT" || missing="$missing $f"
done
if [ -z "$missing" ]; then
  ok "workspaces-luks-emit.sh envelope carries all nine discriminating fields"
else
  no "workspaces-luks-emit.sh envelope missing discriminating field(s):$missing"
fi

# (b3) DP-9: the emit reads the BAKED /etc/default/luks-monitor DSN BEFORE any `doppler secrets get`.
# Anchor `baked_ln` on the CODE construct (the `[ -r … ]` guard), NOT the bare path — the path also
# appears in the header COMMENT above the code, so a bare-token `head -1` would match the comment and
# pass even if the code were reordered doppler-first (the exact vacuity this check exists to prevent).
baked_ln=$(grep -nE '\[ -r /etc/default/luks-monitor \]' "$EMIT" | sed -n '1p' | cut -d: -f1 || true)
dop_ln=$(grep -nE 'doppler secrets get SENTRY_DSN' "$EMIT" | sed -n '1p' | cut -d: -f1 || true)
if [ -n "$baked_ln" ] && { [ -z "$dop_ln" ] || [ "$baked_ln" -lt "$dop_ln" ]; }; then
  ok "workspaces-luks-emit.sh reads the BAKED DSN before any Doppler fallback (DP-9)"
else
  no "workspaces-luks-emit.sh must read /etc/default/luks-monitor BEFORE the doppler secrets get fallback (DP-9; baked=$baked_ln doppler=$dop_ln)"
fi

# (c) R9: the probe reads the passphrase via the PINNED scoped-config form, never doppler run/download. #9377: the
# config name is PARAMETERIZED (read from the boot env file, validated against a closed set), so the pinned form is
# `--config "$KEY_CONFIG"`; the un-suffixed name survives only as that variable's documented absent-file default.
if have 'doppler secrets get WORKSPACES_LUKS_KEY --plain --config "\$KEY_CONFIG"' "$PROBE"; then
  ok "luks-monitor.sh reads WORKSPACES_LUKS_KEY via the pinned 'secrets get --plain --config \"\$KEY_CONFIG\"' form (R9, #9377)"
else
  no "luks-monitor.sh must read WORKSPACES_LUKS_KEY via 'doppler secrets get … --plain --config \"\$KEY_CONFIG\"' (R9, #9377)"
fi
# `doppler run --name x --config prd_workspaces_luks` (contains an `n`) would slip the guard. grep is
# already line-scoped, so `.*` is the correct "rest of the line".
if grep -qE 'doppler (run|secrets download).*--config prd_workspaces_luks' "$PROBE"; then
  no "luks-monitor.sh must NEVER use 'doppler run/download --config prd_workspaces_luks' (R9 CWE-522 hole)"
else
  ok "luks-monitor.sh never uses doppler run/download against prd_workspaces_luks (R9)"
fi

# (d) The escrow re-test uses luksOpen --test-passphrase against the real device.
if have 'cryptsetup luksOpen --test-passphrase --key-file -' "$PROBE"; then
  ok "luks-monitor.sh escrow proof uses 'cryptsetup luksOpen --test-passphrase --key-file -'"
else
  no "luks-monitor.sh must use 'cryptsetup luksOpen --test-passphrase --key-file -' for the escrow proof"
fi

# (e) DAILY cadence, not a 5-min poll.
if have '^OnCalendar=daily$' "$TIMER"; then
  ok "luks-monitor.timer fires OnCalendar=daily (not a 5-min poll)"
else
  no "luks-monitor.timer must fire OnCalendar=daily"
fi
if grep -qE 'OnUnitActiveSec|OnCalendar=(minutely|hourly|\*:0/[0-9])' "$TIMER"; then
  no "luks-monitor.timer must NOT be a sub-daily poll (minutely/hourly/*:0/N — the mount state is boot-immutable)"
else
  ok "luks-monitor.timer is not a sub-daily poll"
fi

# (f) The service tags journald as luks-monitor (else Vector never sees the unit's own stderr).
if have '^SyslogIdentifier=luks-monitor$' "$SERVICE"; then
  ok "luks-monitor.service sets SyslogIdentifier=luks-monitor"
else
  no "luks-monitor.service must set SyslogIdentifier=luks-monitor"
fi

# (g) LOG_TAG is a REAL assignment (the drift-fixture contract).
if have '^LOG_TAG="luks-monitor"$' "$PROBE"; then
  ok "luks-monitor.sh assigns LOG_TAG=\"luks-monitor\" (drift-fixture contract)"
else
  no "luks-monitor.sh must assign LOG_TAG=\"luks-monitor\" as a real assignment"
fi

# (h) The Sentry drift alert filters on BOTH tags the emit sets, ANDed. Extract the drift resource
# block and assert WITHIN it — an unscoped grep would pass even if the tags lived in two different
# alerts, or if the two were OR-ed (either tag alone then pages, on every LUKS event).
#
# REBOUND for #7650 Phase 2: this rule is now `sentry_alert`, not `sentry_issue_alert`. The
# semantics are unchanged and so is what this asserts — only the spelling moved:
#   filters_v2 + filter_match = "all"  ->  action_filters[].conditions[] + logic_type = "all"
# The old anchor did not fail loudly when the type changed; it simply extracted an EMPTY block
# and reported the alert misconfigured. That is the right direction to fail in, and it is why
# the anchor is rebound rather than relaxed.
#
# The `logic_type` count is part of the assertion, not decoration. Multiple `action_filters`
# ELEMENTS are OR-ed against each other, so "both tags appear somewhere in this resource, and
# some element says all" is satisfiable by a config that pages on either tag alone — the exact
# defect this case exists to catch, reintroduced through the new shape. Requiring exactly ONE
# element means the single `logic_type = "all"` provably governs both tags. A future second
# element reds this and forces a human to re-read it.
drift_block="$(awk '/^resource "sentry_alert" "workspaces_luks_drift"/{p=1} p{print} p&&/^}/{exit}' "$SENTRY")"
drift_logic_n="$(printf '%s\n' "$drift_block" | grep -cE '^[[:space:]]*logic_type[[:space:]]*=' || true)"
if printf '%s\n' "$drift_block" | grep -c 'value = "workspaces-luks"' >/dev/null \
  && printf '%s\n' "$drift_block" | grep -c 'value = "workspaces-luks-drift"' >/dev/null \
  && [ "$drift_logic_n" = "1" ] \
  && printf '%s\n' "$drift_block" | grep -cE '^[[:space:]]*logic_type[[:space:]]*=[[:space:]]*"all"' >/dev/null; then
  ok "sentry_alert.workspaces_luks_drift ANDs (one action_filter, logic_type=all) feature=workspaces-luks AND op=workspaces-luks-drift"
else
  no "sentry_alert.workspaces_luks_drift must carry exactly ONE action_filters element with logic_type=\"all\" over BOTH feature=workspaces-luks and op=workspaces-luks-drift (a single-tag rule, logic_type=any, or a second OR-ed element all page on either tag alone). Found ${drift_logic_n} logic_type line(s)."
fi

# (i) The daily-probe heartbeat resource exists (the dead-probe switch — P1-4).
if have 'resource "betteruptime_heartbeat" "workspaces_luks"' "$UPTIME"; then
  ok "betteruptime_heartbeat.workspaces_luks exists (daily dead-probe switch)"
else
  no "uptime-alerts.tf must declare betteruptime_heartbeat.workspaces_luks"
fi

# (j) The baked structural gate carries RequiresMountsFor=/mnt/data + chattr +i (C2).
# (#6931) The baked-but-never-invoked soleur-luks-structural-gate was removed; its properties are now
# owned by the provisioner cloud-init actually runs.
PROVISION="$DIR/workspaces-luks-provision.sh"
if have 'RequiresMountsFor=/mnt/data' "$PROVISION" && have 'chattr \+i' "$PROVISION"; then
  ok "workspaces-luks-provision.sh carries the structural gate (RequiresMountsFor=/mnt/data + chattr +i)"
else
  no "workspaces-luks-provision.sh must carry RequiresMountsFor=/mnt/data + chattr +i (C2 structural gate)"
fi

# ===========================================================================
# #6807 — BEHAVIOURAL cases on the execution seam.
#
# Everything above is a static grep. That was the whole suite until #6807, which is why the
# readiness/inventory logic could not be covered here at all: luks-monitor.sh had no
# sourced-detection guard, so `source`ing it ran the entire probe, and the file was never executed
# under stubs. The guard plus run_monitor_case (mock-PATH stub binaries) is that seam.
# ===========================================================================

# The canonical fixture-dir guard (byte-identical to every tracked copy; fixture-dir-operand-assert).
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
# shellcheck source=apps/web-platform/infra/workspaces-luks-harness.sh
. "$DIR/workspaces-luks-harness.sh"

# RECLAIM the reporters. The harness defines its own ok()/no() against ITS counters (pass/fail),
# and sourcing it silently overrode the ones this file has used since line 24 — which report into
# passes/fails, the pair the summary prints AND the exit gate reads. Left alone, every behavioural
# case below would have incremented a counter nothing checks: a failing case would print FAIL and
# the suite would still exit 0. That is precisely the fail-open, green-when-broken shape this whole
# change exists to remove, so it does not get to live in the suite enforcing it.
ok()   { passes=$((passes + 1)); echo "[ok] $1"; }
no()   { fails=$((fails + 1)); echo "[FAIL] $1" >&2; }
# Canary for the above: if a future edit re-orders the source below these definitions, this pins the
# regression immediately rather than at the next real failure.
_acct_before="$passes"
ok "reporter accounting is wired to the suite's own counters (fail-open guard)"
[ "$passes" -eq "$((_acct_before + 1))" ] || { echo "[FAIL] reporter accounting is NOT wired — the exit gate cannot see behavioural failures" >&2; exit 1; }

seed_count() { printf 'WORKSPACES_COUNT=%s\n' "$1" >> "$STATE/state"; }
# One heartbeat push attempt = one recorded stdin-config `url = "` line (the URL never rides argv, #9757).
hbcnt() { cnt '^hbcfg url = "https://uptime\.betterstack\.test/'; }

# (k) THE SEAM ITSELF. Sourcing must define the functions and run NOTHING — if this regresses,
# every behavioural case below silently tests a script that already ran to completion on import.
# shellcheck disable=SC1090  # $PROBE is the repo file under test
guard_out="$(. "$PROBE" 2>&1; echo "RC=$?")"
if [ "$guard_out" = "RC=0" ]; then
  ok "luks-monitor.sh sourced-detection guard: sourcing defines functions and runs no probe"
else
  no "luks-monitor.sh ran its main body when sourced — the test seam is impossible: [$guard_out]"
fi

# (l) SEAM-UNSET COMPANION for WORKSPACES_MAPPER_PATH. The behavioural cases below all drive that
# override, so without this they would pass identically against a build whose PRODUCTION default
# had drifted. Anchored on the assignment construct, not the bare path (the path also appears in
# prose above it).
if have '^MAPPER="\$\{WORKSPACES_MAPPER_PATH:-/dev/mapper/\$\{MAPPER_NAME\}\}"$' "$PROBE"; then
  ok "luks-monitor.sh MAPPER defaults to /dev/mapper/\$MAPPER_NAME when the override is unset"
else
  no "luks-monitor.sh MAPPER production default drifted behind the test override"
fi

# (m) FLAG UNSET => readyz is never probed. The `ran` half is load-bearing: a bare negative
# ("no readyz call") passes trivially if the probe aborted early at not_mounted, having never
# reached the block at all.
run_monitor_case "$PROBE"
if monRan && nhas 'curl .*readyz'; then
  ok "flag unset: readyz is never probed AND the probe still completes (paired positive control)"
else
  no "flag-unset arm wrong (rc=$MON_RC readyz_probed=$(cnt 'curl .*readyz')): ${MON_OUT:0:200}"
fi

# (n) FLAG SET => readyz IS probed. The positive half of the pair.
run_monitor_case "$PROBE" LUKS_MONITOR_ASSERT_READYZ=1
if has 'curl .*readyz'; then
  ok "flag set: readyz IS probed"
else
  no "flag set but readyz was never probed — the assert silently did not run: ${MON_OUT:0:200}"
fi

# (n2) FLAG SET => readyz is probed INSIDE the container (docker exec), not a bare host curl. A
# host-side curl of the bridge-published port reaches the app with the docker bridge gateway as its
# peer → 403 (readyz_gate_regression). Anchor on the FULL transport (cq-assert-anchor-not-bare-token):
# a revert to bare host curl still satisfies (n) above but must red here.
# The container literal `soleur-web-platform` is asserted DELIBERATELY, not wildcarded: it locks that
# the probe targets the RIGHT container (a wrong-but-running container answering ready:true is a
# false-green vector — see the pinned-constant mitigation), and reds loudly on an incomplete rename.
# SIBLING: workspaces-luks-freeze.test.sh T22d covers the OTHER consumer (cutover app_canary) through
# the OTHER docker stub (the docker() shell-function form) — both delegations need independent cover.
if has 'docker exec soleur-web-platform curl'; then
  ok "flag set: readyz is probed via docker exec into the container (genuine-loopback peer, not the bridge gateway)"
else
  no "flag set but readyz probe is a bare host curl — the bridge-gateway peer gets 403 in prod: ${MON_OUT:0:200}"
fi

# (o) FAIL CLOSED on a missing baseline. A missing operand must never become a SKIPPED comparison —
# that is the same green-probe-that-cannot-fail defect #6807 exists to remove.
run_monitor_case "$PROBE" LUKS_MONITOR_ASSERT_READYZ=1
if [ "$MON_RC" -ne 0 ] && monOut 'workspace_count_baseline_missing'; then
  ok "missing WORKSPACES_COUNT fails CLOSED with workspace_count_baseline_missing (never a skipped comparison)"
else
  no "a missing inventory baseline did not fail closed (rc=$MON_RC): ${MON_OUT:0:300}"
fi

# (o2)–(o6) #9123 DELIVERED-STATE asserts — the daily probe re-checks what the boot-unlock
# installer left behind (fstab exactly-one-mapper, the §(e) covered-inode flag). The harness
# seeds a canonical fixture fstab + healthy peek attrs in mon_prepare/mon_run; each failing arm
# below rewrites the fixture or sets MON_PEEK_*. Every reason must exit 1 via emit_and_die
# (at-rest drift class in the verify workflow's classifier).
mon_prepare "$PROBE"
: > "$MON_DIR/fstab"
mon_run
if [ "$MON_RC" -eq 1 ] && monOut 'fstab_mnt_data_lines'; then
  ok "fstab with zero /mnt/data entries -> fstab_mnt_data_lines (rc=1, drift)"
else
  no "empty fstab did not fail fstab_mnt_data_lines (rc=$MON_RC): ${MON_OUT:0:200}"
fi

mon_prepare "$PROBE"
printf '/dev/mapper/workspaces /mnt/data ext4 defaults,nofail 0 2\n/dev/mapper/workspaces /mnt/data ext4 ro 0 2\n' > "$MON_DIR/fstab"
mon_run
if [ "$MON_RC" -eq 1 ] && monOut 'fstab_mnt_data_lines'; then
  ok "fstab with TWO /mnt/data entries -> fstab_mnt_data_lines (exactly-one assert)"
else
  no "duplicate fstab line did not fail fstab_mnt_data_lines (rc=$MON_RC): ${MON_OUT:0:200}"
fi

mon_prepare "$PROBE"
printf '/dev/disk/by-label/WRONG /mnt/data ext4 defaults,nofail 0 2\n' > "$MON_DIR/fstab"
mon_run
if [ "$MON_RC" -eq 1 ] && monOut 'fstab_mapper_line_missing'; then
  ok "a non-mapper /mnt/data fstab line -> fstab_mapper_line_missing (rc=1, drift)"
else
  no "wrong-source fstab did not fail fstab_mapper_line_missing (rc=$MON_RC): ${MON_OUT:0:200}"
fi

mon_prepare "$PROBE"
MON_PEEK_FAIL=1 mon_run
if [ "$MON_RC" -eq 1 ] && monOut 'covered_inode_peek_failed'; then
  ok "peek bind failure -> covered_inode_peek_failed (probe-integrity, proves nothing)"
else
  no "a failed peek did not fail covered_inode_peek_failed (rc=$MON_RC): ${MON_OUT:0:200}"
fi

mon_prepare "$PROBE"
MON_PEEK_ATTRS='---------------e------' mon_run
if [ "$MON_RC" -eq 1 ] && monOut 'covered_inode_not_immutable'; then
  ok "covered inode WITHOUT +i -> covered_inode_not_immutable (rc=1, drift)"
else
  no "non-immutable covered inode did not fail covered_inode_not_immutable (rc=$MON_RC): ${MON_OUT:0:200}"
fi

# Positive control for the new asserts: the default fixture fstab + healthy attrs keep the
# probe green — run_monitor_case "$PROBE" (no flags) in (m) above already proves the healthy
# arm end-to-end through them.

# (p)(q)(r) INVENTORY, on ONE fixture exercised three ways. The fixture carries exactly the four
# things session-metrics.ts excludes, plus a stray regular file: an unfiltered `ls | wc -l` reads 6
# here and would certify a real shrink green, which is the whole reason parity is load-bearing.
mon_prepare "$PROBE"
mkdir -p "$WSDIR/ws-a" "$WSDIR/ws-b" "$WSDIR/lost+found" "$WSDIR/.cron" "$WSDIR/.orphaned-old"
touch "$WSDIR/stray-file"

# (p) parity + (r) the verdict line the workflow's positive control greps for, verbatim.
seed_count 2
mon_run LUKS_MONITOR_ASSERT_READYZ=1
if monRan && monOut 'SOLEUR_WORKSPACES_READYZ ready=true' && monOut 'workspace_count=2 expected=2'; then
  ok "inventory parity with countWorkspaceDirsAt (lost+found/.cron/.orphaned-*/stray file excluded) + verdict line emitted"
else
  no "count diverged from countWorkspaceDirsAt's exclusions, or no verdict line (rc=$MON_RC): ${MON_OUT:0:300}"
fi

# A GROWN inventory is healthy — users create workspaces between cutovers. Only a SHRINK is the
# data-loss signal, so the comparison must be `-lt`, not `-ne`.
seed_count 1
mon_run LUKS_MONITOR_ASSERT_READYZ=1
monRan && ok "count ABOVE the baseline passes (growth is not a shortfall)" \
       || no "a grown inventory was reported as drift (rc=$MON_RC): ${MON_OUT:0:200}"

# (q) SHORTFALL => exit 3 (readiness class), distinct from at-rest drift's exit 1.
seed_count 8
mon_run LUKS_MONITOR_ASSERT_READYZ=1
if [ "$MON_RC" -eq 3 ] && monOut 'workspace_count_shortfall'; then
  ok "count < expected exits 3 with workspace_count_shortfall (readiness class, not at-rest drift)"
else
  no "an inventory shrink did not produce exit 3 + workspace_count_shortfall (rc=$MON_RC): ${MON_OUT:0:300}"
fi

# (s) READINESS FAILURE => exit 3, and it happens BEFORE the heartbeat push, so a host that cannot
# serve never pushes a healthy beat.
run_monitor_case "$PROBE" LUKS_MONITOR_ASSERT_READYZ=1 \
  MON_READYZ_CODE=503 MON_READYZ_BODY='{"ready":false,"checks":{"workspaces_writable":false,"workspaces_populated":true}}'
if [ "$MON_RC" -eq 3 ] && monOut 'readyz_not_ready' && nhas '^hbcfg |curl .*--config -'; then
  ok "readyz ready=false exits 3 and no heartbeat is pushed (assert ordered before the beat)"
else
  no "not-ready arm wrong or a healthy beat was pushed anyway (rc=$MON_RC): ${MON_OUT:0:300}"
fi

# (t) FLAG-LEAK GUARD. The cutover channel writes DOPPLER_TOKEN into /etc/default/luks-monitor;
# if it ever wrote the assert flag there too, the DAILY timer would silently start probing readyz
# (luks-monitor.service reads that file with EnvironmentFile=-), changing the daily unit's
# behaviour and its time-to-page without anyone deciding to.
CUT="$DIR/workspaces-cutover.sh"
# Anchor on the WRITE construct, not the bare token: a future comment in the cutover that merely
# NAMES the flag ("we deliberately never write LUKS_MONITOR_ASSERT_READYZ here") would flip this
# negative guard to a false FAIL. A write is `>>`/`tee`/`printf … EnvironmentFile` carrying the token.
if grep -qE 'LUKS_MONITOR_ASSERT_READYZ[^=]*=[^=].*(>>|tee|/etc/default/luks-monitor)|(>>|tee).*LUKS_MONITOR_ASSERT_READYZ' "$CUT"; then
  no "workspaces-cutover.sh WRITES LUKS_MONITOR_ASSERT_READYZ to host state — the daily timer would inherit the verify-only flag"
else
  ok "the cutover channel never writes LUKS_MONITOR_ASSERT_READYZ into /etc/default/luks-monitor"
fi

# (u) ZERO baseline is rejected as missing. `0` is digits, so a naive `''|*[!0-9]*` guard admits it —
# and `count -lt 0` is false for EVERY count, an absorbing green a total wipe would pass.
mon_prepare "$PROBE"
mkdir -p "$WSDIR/ws-a"
seed_count 0
mon_run LUKS_MONITOR_ASSERT_READYZ=1
if [ "$MON_RC" -eq 3 ] && monOut 'workspace_count_baseline_missing'; then
  ok "a zero baseline is rejected as missing (not an unfailable floor)"
else
  no "WORKSPACES_COUNT=0 was accepted as a real baseline (rc=$MON_RC): ${MON_OUT:0:200}"
fi

# (v) INCOHERENT mapper-path override is refused (the #5274 re-open guard). The seam flag is what
# separates the harness's legitimate fixture path from a stray host env var.
mon_prepare "$PROBE"
mkdir -p "$WSDIR/ws-a"; seed_count 1
# Point the override at a path that is NOT /dev/mapper/$MAPPER_NAME, WITHOUT the test-seam flag.
MON_OUT="$(
  env LUKS_MONITOR_ASSERT_READYZ=1 \
    PATH="$MON_DIR/bin:$PATH" CALLS="$CALLS" MARKER_LOG="$MARKER_LOG" FAKE_MAPPER="$MON_DIR/fake-mapper" \
    WORKSPACES_MOUNT="$MNT" WORKSPACES_MAPPER_PATH="$MON_DIR/fake-mapper" \
    WORKSPACES_STATE_DIR="$STATE" LUKS_MONITOR_WORKSPACES_DIR="$WSDIR" \
  bash "$PROBE" 2>&1
)"; MON_RC=$?
if [ "$MON_RC" -ne 0 ] && monOut 'mapper_path_override_refused'; then
  ok "an incoherent WORKSPACES_MAPPER_PATH override without the test seam is refused (#5274 re-open guard)"
else
  no "a stray mapper-path override was accepted, splitting the mount-identity gate from the escrow assert (rc=$MON_RC): ${MON_OUT:0:200}"
fi

# ---------------------------------------------------------------------------
# (w) wl_count_workspace_dirs — DIRECT unit tests. It is the parity twin of countWorkspaceDirsAt and
# the sole operand proving the inventory survived, yet it was reachable only through app_canary —
# function coverage zero. Source the shared leaf directly (its direct-exec guard does not fire under
# `source`) and drive it against roots the integration fixtures cannot construct.
# ---------------------------------------------------------------------------
# shellcheck source=apps/web-platform/infra/workspaces-luks-emit.sh
. "$EMIT"
# Under the harness's already-trapped RUN_SCRATCH (cleanup_scratch on EXIT/INT/TERM/HUP) rather than
# a fresh untrapped mktemp — no new class-b tempfile-ownership debt.
wc_root="$RUN_SCRATCH/wc-unit"; mkdir -p "$wc_root"
# empty root => 0, rc 0
out="$(wl_count_workspace_dirs "$wc_root")"; rc=$?
[ "$out" = "0" ] && [ "$rc" -eq 0 ] && ok "wl_count_workspace_dirs: empty root => 0 rc0" \
  || no "wl_count_workspace_dirs empty root wrong (out=$out rc=$rc)"
# missing root => rc!=0 (caller fails closed)
wl_count_workspace_dirs "$wc_root/nope" >/dev/null; rc=$?
[ "$rc" -ne 0 ] && ok "wl_count_workspace_dirs: missing root fails closed (rc=$rc)" \
  || no "wl_count_workspace_dirs missing root returned success"
# UNREADABLE root (exists, mode 000) => rc!=0. THE DI-F1 catastrophic path: a rc0+count0 here would
# persist an absorbing-zero baseline. Skip only if running as root (mode 000 is not enforced for uid 0).
mkdir -p "$wc_root/unread/ws-a"; chmod 000 "$wc_root/unread"
if [ "$(id -u)" -ne 0 ]; then
  wl_count_workspace_dirs "$wc_root/unread" >/dev/null 2>&1; rc=$?
  [ "$rc" -ne 0 ] && ok "wl_count_workspace_dirs: unreadable root fails closed (rc=$rc) — no absorbing-zero baseline" \
    || no "wl_count_workspace_dirs unreadable root returned SUCCESS — DI-F1 catastrophic path is open (rc=$rc)"
else
  ok "wl_count_workspace_dirs: unreadable-root case skipped (running as root; mode 000 not enforced)"
fi
chmod 755 "$wc_root/unread"
# exclusions + dotglob invariance. Under dotglob, `*/` also matches hidden dirs; the count MUST be
# identical with and without it (else a shopt set in one caller's process inflates one operand).
mkdir -p "$wc_root/pop/ws-a" "$wc_root/pop/.hidden-real" "$wc_root/pop/lost+found" "$wc_root/pop/.cron" "$wc_root/pop/.orphaned-x"
touch "$wc_root/pop/stray-file"
c_plain="$(wl_count_workspace_dirs "$wc_root/pop")"
c_dot="$(shopt -s dotglob; wl_count_workspace_dirs "$wc_root/pop")"
if [ "$c_plain" = "2" ] && [ "$c_dot" = "2" ]; then
  ok "wl_count_workspace_dirs: exclusions honored AND dotglob-invariant (ws-a + .hidden-real = 2 either way)"
else
  no "wl_count_workspace_dirs count/dotglob wrong (plain=$c_plain dot=$c_dot want 2/2)"
fi
# The function must not LEAK dotglob back to the caller (it restores what it found).
shopt -u dotglob; wl_count_workspace_dirs "$wc_root/pop" >/dev/null
shopt -q dotglob && no "wl_count_workspace_dirs leaked dotglob=on to the caller" \
  || ok "wl_count_workspace_dirs restores the caller's glob state"
rm -rf "$wc_root"

# (x) DEAD-MAN OBSERVABILITY (#6812, #9045, #9098). A successful remount silently undid the 2026-07-20
# cutover; the fire, the arm, the disarm, and both remount outcomes must each emit a marker. #9045
# added the arm's refusal/failure rows, the disarm's verified-failure row, the unarmed-rollback row
# and one outcome row per abort, and retired the false `reason=canary_passed` (rollback() used to
# log it). Every row shares the full prefix below, so ONE Better Stack grep finds the whole story.
# #9098 K: `_deadman_row` now PREPENDS that prefix itself and call sites pass `result=…`, so the
# fire rows (literal, inside the self-contained systemd-run string) and the _deadman_row rows are
# checked separately. Every check reads COMMENT-STRIPPED source: a call commented out is gone.
DM_PFX='SOLEUR_WORKSPACES_LUKS_DEADMAN feature=workspaces-luks op=workspaces-luks-deadman'
DM_SRC="$(grep -vE '^[[:space:]]*#' "$CUT")"
for pat in \
  "result=fired reason=timer_elapsed" \
  "result=ok reason=plaintext_remounted" \
  "result=fail reason=remount_failed" \
  "result=fail reason=mapper_close_failed" \
  "result=fail reason=refused_plaintext_wiped" \
  "result=fail reason=refused_plaintext_record_gone"; do
  if grep -qF "$DM_PFX $pat" <<<"$DM_SRC"; then
    ok "dead-man FIRE emits marker: $pat"
  else
    no "dead-man FIRE MISSING marker ($pat) — the #6812 blind spot is not closed"
  fi
done
if grep -qF "local row=\"$DM_PFX \$1\"" <<<"$DM_SRC"; then
  ok "_deadman_row prepends the full dead-man prefix to every row"
else
  no "_deadman_row does not prepend '$DM_PFX' — its rows would not be found by the one prefix grep"
fi
for pat in \
  "result=armed reason=freeze_engaged" \
  "result=arm_refused reason=already_armed" \
  "result=arm_refused reason=fire_in_progress" \
  "result=arm_refused reason=plaintext_dev_unrestorable" \
  "result=arm_failed reason=systemd_run_refused" \
  "result=arm_failed reason=timer_not_waiting" \
  'result=disarmed reason=${reason}' \
  'result=disarm_failed reason=${reason} check=${check}' \
  "result=disarm_failed reason=rollback_engaged check=fire_stuck" \
  "result=not_armed reason=rollback_engaged prior=" \
  "result=already_disarmed reason=rollback_engaged" \
  'result=cutover_aborted outcome=${outcome}${abnormal}${fields}${detail}' \
  'result=cutover_aborted outcome=${outcome} mode=rollback' \
  'result=cutover_aborted outcome=${2} mode=rollback' \
  'result=cutover_aborted outcome=wipe_retired"'; do
  if grep -qF "_deadman_row \"$pat" <<<"$DM_SRC"; then
    ok "dead-man emits marker: $pat"
  else
    no "dead-man MISSING marker ($pat) — the #6812 blind spot is not closed"
  fi
done
# The closed OUTCOME vocabulary of cleanup() (#9098 B): each value is assigned somewhere, and the
# abnormal-exit field exists. A renamed outcome would silently orphan the runbook's triage row.
# (#6604 PR B: `wipe_aborted` left with the retired CONFIRM_WIPE mode; the tombstone's literal
# `outcome=wipe_retired` row is pinned in the marker list above and behaviourally in
# workspaces-luks-rollback-refusal.test.sh's Guard B1 rows.)
for o in rolled_back rollback_stacked rollback_remount_failed post_canary_luks_retained post_canary_restart_failed \
         post_canary_mount_not_mapper arm_aborted clean_stray pre_freeze dry_run refused_plaintext_wiped \
         refused_plaintext_record_gone; do
  if grep -qE "(^|[;[:space:]])outcome=${o}([;[:space:]]|\$)" <<<"$DM_SRC"; then
    ok "cleanup() outcome vocabulary carries outcome=$o"
  else
    no "cleanup() outcome=$o is never assigned — its runbook row is orphaned"
  fi
done
for rr in 'rollback_refused_plaintext_wiped refused_plaintext_wiped' 'rollback_refused_plaintext_record_gone refused_plaintext_record_gone' \
          'rollback_refused_post_cutover refused_post_cutover'; do
  if grep -qE "^[[:space:]]*_rollback_refuse ${rr} \"" <<<"$DM_SRC"; then
    ok "ROLLBACK-mode refusal '${rr%% *}' goes through _rollback_refuse with outcome=${rr##* } (never a false pre_freeze)"
  else
    no "ROLLBACK-mode refusal '${rr%% *}' does not use _rollback_refuse with outcome ${rr##* } — its row would read pre_freeze"
  fi
done
if grep -qF 'abnormal=" abnormal_exit=1"' <<<"$DM_SRC"; then
  ok "cleanup() marks a signal/incomplete exit with abnormal_exit=1"
else
  no "cleanup() never emits abnormal_exit=1 — a signal-driven abort is indistinguishable from a die"
fi
# Each reason of the CLOSED disarm vocabulary has exactly its call site (comment-stripped), and the
# retired reason is gone: `canary_passed` described a rollback as a pass.
for site in "disarm_dead_man host_canary_passed" "disarm_dead_man rollback_engaged" "disarm_dead_man arm_aborted"; do
  if grep -qE "(^|[[:space:];&|{])${site}([[:space:]]|;|\$)" <<<"$DM_SRC"; then
    ok "dead-man disarm call site present: $site"
  else
    no "dead-man disarm call site MISSING: $site — that reason can no longer be emitted"
  fi
done
if grep -qE '(^|[^_])canary_passed' <<<"$DM_SRC"; then
  no "dead-man still carries the retired bare canary_passed reason (a rollback logged as a pass)"
else
  ok "dead-man carries no retired reason=canary_passed"
fi

# (y) VERDICT-LINE ANCHOR PARITY. The verify workflow's positive control greps the probe output with
# `^\[luks-monitor\] SOLEUR_WORKSPACES_READYZ ready=true `. That anchor depends on log()'s
# `[luks-monitor] ` prefix and the exact field order. If the emitted line and the workflow anchor
# drift, the workflow fails CLOSED on EVERY run (the opposite failure, but still wrong). Extract the
# literal grep pattern from the workflow and run it against a real success emission — producer and
# consumer pinned to each other, not both to a hand-copied string.
VERIFY_WF="$DIR/../../../.github/workflows/workspaces-luks-verify.yml"
wf_anchor="$(grep -oE "grep -cE '\^\\\\\[luks-monitor\\\\\] SOLEUR_WORKSPACES_READYZ ready=true '" "$VERIFY_WF" | sed -n '1p' | sed -E "s/^grep -cE '//; s/'$//")"
mon_prepare "$PROBE"; mkdir -p "$WSDIR/ws-a"; seed_count 1
mon_run LUKS_MONITOR_ASSERT_READYZ=1
if [ -n "$wf_anchor" ] && printf '%s\n' "$MON_OUT" | grep -cE "$wf_anchor" >/dev/null; then
  ok "the verify workflow's verdict-line anchor matches the emitted line (producer/consumer pinned)"
else
  no "the workflow's positive-control anchor [$wf_anchor] does NOT match the emitted verdict line — the workflow would fail closed on every run: ${MON_OUT:0:200}"
fi

# (y2) #13772 OK-line cipher/keysize anchor parity against workspaces-luks-verify.yml
wf_cipher_anchor="$(grep -v '^[[:space:]]*#' "$VERIFY_WF" | grep -oE "grep -cE '\^\\\\\[luks-monitor\\\\\] OK: /mnt/data is LUKS-backed [^']+'" | sed -n '1p' | sed -E "s/^grep -cE '//; s/'$//")"
if [ -n "$wf_cipher_anchor" ] && printf '%s\n' "$MON_OUT" | grep -cE "$wf_cipher_anchor" >/dev/null; then
  ok "#13772 verify workflow OK-line cipher/keysize anchor matches emitted OK line (producer/consumer pinned)"
else
  no "#13772 workflow OK-line cipher/keysize anchor [$wf_cipher_anchor] does NOT match emitted OK line: ${MON_OUT:0:300}"
fi

# ===========================================================================
# (t) #6808 — THE HEARTBEAT PUSH, both arms fatal.
#
# Until 2026-08-04 an absent URL logged a WARN and the probe exited 0, so a never-configured probe
# and a dead one were indistinguishable off-host and NEITHER paged. Nothing in this suite covered
# the heartbeat at all — in either direction — so the WARN could not have been caught here.
#
# All three cases assert on the REASON, not merely on a non-zero rc: rc=3 is shared with every
# readiness/inventory failure, so an rc-only assertion would pass against a probe that died at
# workspace_count_baseline_missing having never reached the heartbeat block.
# ===========================================================================

# (t1) POSITIVE CONTROL FIRST. A healthy probe must actually PUSH — without this, (t2)/(t3) below
# would both pass against a build that removed the push entirely.
mon_prepare "$PROBE"; mkdir -p "$WSDIR/ws-a"; seed_count 1
mon_run LUKS_MONITOR_ASSERT_READYZ=1
if [ "$MON_RC" -eq 0 ] && [ "$(hbcnt)" -eq 1 ]; then
  ok "healthy probe PUSHES the heartbeat and exits 0 (positive control for the two fatal arms)"
else
  no "healthy probe did not push the heartbeat exactly once (rc=$MON_RC, pushes=$(hbcnt)): ${MON_OUT:0:200}"
fi
# (t1a) #9757 — the URL is a path secret: it reaches curl ONLY on the stdin config, never on argv. The
# recorded argv line carries the transport flags (-q ignores ~/.curlrc, -g globoff, --config -) and no
# URL; the recorded stdin `url = "` line carries it. (Both halves: an argv-form push would red the
# first, a push that dropped the config would red the stub itself, rc 97, and the push count above.)
if [ "$(cnt '^curl .*betterstack')" -eq 0 ] && [ "$(cnt '^curl --disable --noproxy \* -gfsS --max-time 10 --config -$')" -eq 1 ] \
   && [ "$(cnt '^hbcfg-MISSING')" -eq 0 ]; then
  ok "heartbeat push: URL absent from curl argv, argv is exactly the --disable --noproxy * -gfsS --config - form, stdin config recorded"
else
  no "heartbeat argv/stdin contract broken (argv_with_url=$(cnt '^curl .*betterstack') argv_ok=$(cnt '^curl --disable --noproxy \* -gfsS --max-time 10 --config -$') missing=$(cnt '^hbcfg-MISSING'))"
fi

# (t1b) WIRE assert (#9245) — the argv log proves cryptsetup was ASKED; this proves the
# passphrase actually ARRIVED. The cryptsetup stub drains stdin into $CALLS.escrow-stdin;
# without the drain the file is absent and this fails DETERMINISTICALLY — not at the
# scheduler's discretion. `:-` (not `-`) keeps the compare discriminating even against an
# exported-empty MON_KEY — `"" = ""` would read delivery that never happened.
if [ "$(cat "$CALLS.escrow-stdin" 2>/dev/null)" = "${MON_KEY:-k}" ]; then
  ok "escrow passphrase reached cryptsetup on the wire (\$CALLS.escrow-stdin == MON_KEY)"
else
  no "escrow passphrase never reached cryptsetup — stdin undrained (captured: $(cat "$CALLS.escrow-stdin" 2>/dev/null || echo '<absent>'))"
fi

# (t1c)(t1d)(t1e) #9325 — the escrow FAILURE split. cryptsetup rejecting every keyslot is a real
# escrow_passphrase_mismatch (the at-rest p0 class). cryptsetup that never reached a keyslot
# verdict — an early device/tooling error, or the feed's producer taking SIGPIPE — must NOT
# file that verdict: it reports escrow_check_failed, which the workflow classes as
# probe-integrity (unavailable — still alarms, never the legal claim). The stub emits the
# knobbed stderr the SUT discriminates on.
mon_prepare "$PROBE"
mon_run MON_ESCROW_RC=1 MON_ESCROW_ERR='No key available with this passphrase.'
if [ "$MON_RC" -eq 1 ] && monOut 'escrow_passphrase_mismatch'; then
  ok "a keyslot rejection reports escrow_passphrase_mismatch (rc=1, the at-rest arm still reachable)"
else
  no "a keyslot rejection did not report escrow_passphrase_mismatch (rc=$MON_RC): ${MON_OUT:0:200}"
fi
mon_prepare "$PROBE"
mon_run MON_ESCROW_RC=1 MON_ESCROW_ERR='Device /dev/x failed: early cryptsetup error'
if [ "$MON_RC" -eq 1 ] && monOut 'escrow_check_failed' && monOut 'early cryptsetup error'; then
  ok "an early cryptsetup error reports escrow_check_failed + logs the real cause (probe-integrity, never the at-rest verdict)"
else
  no "an early cryptsetup error was misreported (rc=$MON_RC): ${MON_OUT:0:200}"
fi
mon_prepare "$PROBE"
mon_run MON_ESCROW_RC=141
if [ "$MON_RC" -eq 1 ] && monOut 'escrow_check_failed' && ! monOut 'escrow_passphrase_mismatch'; then
  ok "a 141 with empty stderr (the producer-SIGPIPE shape) reports escrow_check_failed, never mismatch"
else
  no "the SIGPIPE-shaped failure was misreported (rc=$MON_RC): ${MON_OUT:0:200}"
fi

# (t2) ABSENT URL => fatal. The exact state #6808 existed to remove.
mon_prepare "$PROBE"; mkdir -p "$WSDIR/ws-a"; seed_count 1
mon_run LUKS_MONITOR_ASSERT_READYZ=1 MON_HB_URL=
if [ "$MON_RC" -eq 3 ] && monOut 'heartbeat_url_absent'; then
  ok "absent WORKSPACES_LUKS_HEARTBEAT_URL is FATAL (rc=3 heartbeat_url_absent), never a survivable WARN"
else
  no "an absent heartbeat URL did not fail loudly (rc=$MON_RC): ${MON_OUT:0:300}"
fi

# (t3) EXHAUSTED PUSH => fatal, and only after retrying. The retry count is asserted because a
# build that dropped the loop would still be "fatal on a failing push" and pass a bare rc check,
# while turning one transient egress blip into a red daily probe.
mon_prepare "$PROBE"; mkdir -p "$WSDIR/ws-a"; seed_count 1
mon_run LUKS_MONITOR_ASSERT_READYZ=1 MON_HB_PUSH_RC=7
if [ "$MON_RC" -eq 3 ] && monOut 'heartbeat_push_failed' && [ "$(hbcnt)" -eq 3 ] && [ "$(cnt '^sleep 2$')" -eq 3 ]; then
  ok "an exhausted heartbeat push is FATAL (rc=3 heartbeat_push_failed) and is retried 3x first (one config read per attempt)"
else
  no "failing heartbeat push wrong (rc=$MON_RC, attempts=$(hbcnt), sleeps=$(cnt '^sleep 2$')): ${MON_OUT:0:300}"
fi

# (t4) The absent-URL arm must NOT be classified as at-rest drift. It exits 3, not 1 — an alerting
# fault must never file the p0 type/security issue whose body asserts the Article 32 claim is false.
if [ "$MON_RC" -ne 1 ]; then
  ok "a heartbeat fault never exits 1 (would classify a broken alerting path as plaintext-at-rest)"
else
  no "a heartbeat fault exited 1 — it would file the p0 at-rest drift verdict"
fi

# (t5) #6931 — the STANDBY profile (a fresh host) skips the shared heartbeat and still goes green. The
# push is web-1's dead-probe switch; a second pusher would mask a dead web-1 probe.
mon_prepare "$PROBE"
mon_run LUKS_MONITOR_PROFILE=standby
if [ "$MON_RC" -eq 0 ] && [ "$(hbcnt)" -eq 0 ] && nhas '^curl .*--config -' && monOut 'standby profile'; then
  ok "standby profile: rc 0, NO heartbeat push, and the skip is logged"
else
  no "standby profile wrong (rc=$MON_RC, pushes=$(hbcnt)): ${MON_OUT:0:300}"
fi
mon_prepare "$PROBE"
mon_run LUKS_MONITOR_PROFILE=standby MON_HB_URL=
if [ "$MON_RC" -eq 0 ] && ! monOut 'heartbeat_url_absent'; then
  ok "standby profile does not depend on the heartbeat URL (absent URL is not fatal there)"
else
  no "standby profile still required the heartbeat URL (rc=$MON_RC): ${MON_OUT:0:300}"
fi
# (t5b) fail TOWARD the heartbeat: only the exact word changes anything.
for _prof in standbyx STANDBY ''; do
  mon_prepare "$PROBE"
  mon_run "LUKS_MONITOR_PROFILE=$_prof"
  if [ "$MON_RC" -eq 0 ] && [ "$(hbcnt)" -eq 1 ]; then
    ok "profile '${_prof:-<empty>}' keeps the heartbeat push (a mis-set profile fails toward the beat)"
  else
    no "profile '${_prof:-<empty>}' skipped the heartbeat (rc=$MON_RC)"
  fi
done

# (t5c) #9757 — the heartbeat URL SHAPE GUARD. The value is judged once, before the retry loop, with no
# trimming. A hostile or malformed value makes ZERO curl calls and ZERO sleeps, prints the value-free
# SOLEUR_CREDENTIAL_REFUSED marker exactly once, and ends as an exhausted push does (rc 3,
# heartbeat_push_failed). A POSITIVE-pattern guard (`https://[...]*`, which constrains only the first
# character) passes every row below that carries a quote, a backslash or a newline mid-value; the
# marker count and the zero-request count are the discriminators. Every value is synthesized (.test).
_hb_refuse_row() {  # <label> <value> <expected reason>
  mon_prepare "$PROBE"; mkdir -p "$WSDIR/ws-a"; seed_count 1
  mon_run LUKS_MONITOR_ASSERT_READYZ=1 "MON_HB_URL=$2"
  _mk="$(grep -cF 'SOLEUR_CREDENTIAL_REFUSED script=luks-monitor reason='"$3"' var=WORKSPACES_LUKS_HEARTBEAT_URL' "$MARKER_LOG" || true)"
  _mk_any="$(grep -cF SOLEUR_CREDENTIAL_REFUSED "$MARKER_LOG" || true)"
  if [ "$MON_RC" -eq 3 ] && monOut 'heartbeat_push_failed' && [ "$_mk" -eq 1 ] && [ "$_mk_any" -eq 1 ] \
     && [ "$(cnt '^curl .*--config -')" -eq 0 ] && [ "$(cnt '^hbcfg')" -eq 0 ] && [ "$(cnt '^sleep ')" -eq 0 ]; then
    ok "heartbeat URL guard refuses $1: rc 3, one marker (reason=$3), zero curl calls, zero sleeps"
  else
    no "heartbeat URL guard wrong for $1 (rc=$MON_RC marker=$_mk any=$_mk_any curl=$(cnt '^curl .*--config -') sleeps=$(cnt '^sleep ')): ${MON_OUT:0:200}"
  fi
  # the value never reaches the marker log or the probe's own output
  if [ "$(grep -cF 'betterstack.test' "$MARKER_LOG" || true)" -eq 0 ] && ! monOut 'betterstack.test'; then
    ok "heartbeat URL guard ($1): the refused value is not echoed"
  else
    no "heartbeat URL guard ($1): the refused value reached the log or output"
  fi
}
_HB_BASE='https://uptime.betterstack.test/api/v1/heartbeat/stub-token'
_hb_refuse_row 'an embedded double quote' "${_HB_BASE}\"" token_shape
_hb_refuse_row 'a quote then an injected directive (newline)' "${_HB_BASE}
proxy = \"http://203.0.113.1:3128\"" control_char
_hb_refuse_row 'a mid-value newline' "${_HB_BASE}
x" control_char
_hb_refuse_row 'a backslash' "${_HB_BASE}\\x" token_shape
_hb_refuse_row 'an embedded space' "${_HB_BASE} x" token_shape
_hb_refuse_row 'a tab' "${_HB_BASE}	x" control_char
_hb_refuse_row 'a hash (comment)' "${_HB_BASE}#x" token_shape
_hb_refuse_row 'userinfo (@)' "https://u@uptime.betterstack.test/x" token_shape
_hb_refuse_row 'a scheme other than https' "http://uptime.betterstack.test/x" token_shape
_hb_refuse_row 'no scheme' "uptime.betterstack.test/x" token_shape
_hb_refuse_row 'a bare scheme (empty rest)' "https://" token_shape
_hb_refuse_row 'a leading space' " ${_HB_BASE}" token_shape
# must-PASS: a different well-formed token (every allowed punctuation class present) pushes once, and
# its URL is the recorded stdin line, not an argv word.
mon_prepare "$PROBE"; mkdir -p "$WSDIR/ws-a"; seed_count 1
mon_run LUKS_MONITOR_ASSERT_READYZ=1 'MON_HB_URL=https://uptime.betterstack.test/api/v1/heartbeat/A.b_c~d:9?x=1&y=%2B+z-Q'
if [ "$MON_RC" -eq 0 ] && [ "$(cnt '^hbcfg url = "https://uptime\.betterstack\.test/api/v1/heartbeat/A\.b_c~d:9\?x=1&y=%2B\+z-Q"$')" -eq 1 ] \
   && [ "$(cnt '^curl .*A\.b_c')" -eq 0 ]; then
  ok "a well-formed heartbeat URL (different token, all allowed punctuation) pushes once, on stdin only"
else
  no "a well-formed heartbeat URL was refused or sent on argv (rc=$MON_RC pushes=$(hbcnt)): ${MON_OUT:0:200}"
fi

# (t6) #6931 — the OK row carries the kernel boot id (lower-cased, charset-bound), `unknown` when unreadable.
mon_prepare "$PROBE"; assert_fixture_dir "$MON_DIR"; printf 'ABCDEF01-2345-6789-ABCD-EF0123456789\n' > "$MON_DIR/boot_id"
mon_run "LUKS_MONITOR_BOOT_ID_FILE=$MON_DIR/boot_id"
if [ "$MON_RC" -eq 0 ] && monOut 'boot_id=abcdef01-2345-6789-abcd-ef0123456789)'; then
  ok "the OK row ends with the lower-cased boot_id"
else
  no "OK row lacks the boot_id (rc=$MON_RC): ${MON_OUT:0:300}"
fi
mon_prepare "$PROBE"
mon_run "LUKS_MONITOR_BOOT_ID_FILE=$MON_DIR/absent-boot-id"
if [ "$MON_RC" -eq 0 ] && monOut 'boot_id=unknown)'; then
  ok "an unreadable boot id is reported as unknown, not omitted"
else
  no "unreadable boot id handled wrong (rc=$MON_RC): ${MON_OUT:0:300}"
fi

# (t6b) The boot id is CHARSET- and LENGTH-bound, PROVEN: a fixture with non-hex noise and an over-long
# tail, judged on the real probe and on copies with each bound removed. The previous fixture was already
# hex-and-dash, so dropping either `tr -cd` or `head -c 36` left the suite green.
BID_NOISY='ZZ ABCDEF01-2345-6789-ABCD-EF0123456789;x EXTRA tail'
BID_WANT='boot_id=abcdef01-2345-6789-abcd-ef0123456789)'
bid_probe_ok() { # <probe-path>: rc 0 and the OK row ends with exactly the bounded id
  mon_prepare "$1"; assert_fixture_dir "$MON_DIR"; printf '%s\n' "$BID_NOISY" > "$MON_DIR/boot_id"
  mon_run "LUKS_MONITOR_BOOT_ID_FILE=$MON_DIR/boot_id"
  [ "$MON_RC" -eq 0 ] && monOut "$BID_WANT"
}
bid_absent_silent() { # <probe-path>: a missing boot id file reads `unknown` and prints NO shell error
  mon_prepare "$1"; assert_fixture_dir "$MON_DIR"
  mon_run "LUKS_MONITOR_BOOT_ID_FILE=$MON_DIR/absent-boot-id"
  [ "$MON_RC" -eq 0 ] && monOut 'boot_id=unknown)' && ! monOut 'No such file'
}
BID_MUT="$RUN_SCRATCH/probe-mut"
assert_fixture_dir "$BID_MUT"
mkdir -p "$BID_MUT"; cp "$EMIT" "$BID_MUT/workspaces-luks-emit.sh"
bid_mut() { # <name> <from-literal> <to-literal> <expect: red|green> [check-fn]
  local name="$1" from="$2" to="$3" want="$4" chk="${5:-bid_probe_ok}" src mut verdict
  assert_fixture_dir "$BID_MUT"
  src="$(cat "$PROBE")"; mut="${src/"$from"/"$to"}"
  if [ "$mut" = "$src" ]; then no "boot_id mutation: $name — the mutation did not land"; return; fi
  printf '%s\n' "$mut" > "$BID_MUT/luks-monitor.sh"
  if "$chk" "$BID_MUT/luks-monitor.sh"; then verdict=green; else verdict=red; fi
  if [ "$verdict" = "$want" ]; then ok "boot_id mutation: $name -> $verdict"; else no "boot_id mutation: $name -> expected $want, got $verdict"; fi
}
if bid_probe_ok "$PROBE"; then
  ok "the OK row's boot_id is charset- and length-bound on a noisy over-long fixture (control)"
else
  no "boot_id bound wrong on the noisy fixture (rc=$MON_RC): ${MON_OUT:0:300}"
fi
if bid_absent_silent "$PROBE"; then
  ok "a missing boot id file reads unknown and prints no shell error (control)"
else
  no "a missing boot id file is noisy or not reported as unknown (rc=$MON_RC): ${MON_OUT:0:300}"
fi
bid_mut "stderr redirect after the < (a missing file is noisy)" "tr 'A-F' 'a-f' 2>/dev/null <" "tr 'A-F' 'a-f' <" red bid_absent_silent
bid_mut "charset bound dropped (tr -cd)" " | tr -cd '0-9a-f-'" "" red
bid_mut "length bound dropped (head -c 36)" " | head -c 36" "" red
bid_mut "HARMLESS: a trailing comment" "[ -n \"\$BOOT_ID\" ] || BOOT_ID=unknown" "[ -n \"\$BOOT_ID\" ] || BOOT_ID=unknown # harmless" green
# The production default is the KERNEL's per-boot id (every case above overrides the seam, so the default is
# pinned statically and its mutation is judged by the same static check).
bid_default_ok() { grep -qF '${LUKS_MONITOR_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}' "$1"; }
if bid_default_ok "$PROBE"; then
  ok "the boot id seam defaults to /proc/sys/kernel/random/boot_id"
else
  no "the boot id seam default drifted from /proc/sys/kernel/random/boot_id"
fi
assert_fixture_dir "$BID_MUT"
printf '%s\n' "$(sed 's#:-/proc/sys/kernel/random/boot_id}#:-/proc/sys/kernel/random/boot_id2}#' "$PROBE")" > "$BID_MUT/default-drift.sh"
if ! bid_default_ok "$BID_MUT/default-drift.sh" && ! cmp -s "$PROBE" "$BID_MUT/default-drift.sh"; then
  ok "boot_id mutation: a drifted default boot id path is caught by the static pin"
else
  no "boot_id mutation: a drifted default boot id path SURVIVED"
fi

# ===========================================================================
# (z) #8706 — the emit helper's two drop paths are VISIBLE. `[ -n "$dsn" ] || return 0` and the
# Sentry curl's `|| true` were silent, which kept host drift out of Sentry for nine weeks. Each now
# logs SOLEUR_WORKSPACES_LUKS_SEND_FAILED under the luks-monitor tag (Vector-allowlisted). Driven
# for real: the helper is sourced by a caller under `set -euo pipefail` (luks-monitor.sh's and the
# cutover's options) with PATH-shimmed logger/doppler/curl, and logger records its argv.
# The baked-DSN path is a fixed host path with no seam, so on a host that HAS a readable
# /etc/default/luks-monitor the no-DSN case is unreachable and is reported as skipped.
# ===========================================================================
EM_DIR="$RUN_SCRATCH/emit-skip"
assert_fixture_dir "$EM_DIR"
mkdir -p "$EM_DIR/bin"
cat > "$EM_DIR/bin/logger" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$EM_LOG"
STUB
cat > "$EM_DIR/bin/doppler" <<'STUB'
#!/usr/bin/env bash
[ -n "${EM_DSN:-}" ] || exit 1
printf '%s' "$EM_DSN"
STUB
cat > "$EM_DIR/bin/curl" <<'STUB'
#!/usr/bin/env bash
printf 'curl\n' >> "$EM_CALLS"
exit "${EM_CURL_RC:-0}"
STUB
chmod +x "$EM_DIR"/bin/*
# Synthesized DSN (cq-test-fixtures-synthesized-only): hex key, .example host.
EM_FAKE_DSN="https://0123456789abcdef0123456789abcdef@o0.ingest.example/0"
# shellcheck disable=SC2016  # the bash -c body expands $EMIT in the CHILD, by design
em_run() {
  assert_fixture_dir "$EM_DIR"
  : > "$EM_DIR/logger.log"; : > "$EM_DIR/calls.log"
  EM_OUT="$(
    env -u SOLEUR_SENTRY_DSN -u WORKSPACES_LUKS_LOG_TAG "$@" \
      PATH="$EM_DIR/bin:$PATH" EM_LOG="$EM_DIR/logger.log" EM_CALLS="$EM_DIR/calls.log" EMIT="$EMIT" \
      bash -c 'set -euo pipefail; . "$EMIT"; WL_REASON=mapper_absent workspaces_luks_emit; echo "EMIT_RC=$?"' 2>&1
  )"; EM_RC=$?
}
if [ -r /etc/default/luks-monitor ]; then
  ok "emit skip-marker cases skipped: this host has a readable /etc/default/luks-monitor (fixed path, no seam)"
else
  # (z1) no DSN resolvable -> no_dsn marker under the luks-monitor tag; no Sentry POST; caller continues.
  em_run EM_DSN=
  if [ "$EM_RC" -eq 0 ] && [[ "$EM_OUT" == *"EMIT_RC=0"* ]] \
    && grep -qxF -- "-p user.crit -t luks-monitor -- SOLEUR_WORKSPACES_LUKS_SEND_FAILED reason=no_dsn drift_reason=mapper_absent" "$EM_DIR/logger.log" \
    && ! grep -q curl "$EM_DIR/calls.log"; then
    ok "emit with no resolvable DSN logs SOLEUR_WORKSPACES_LUKS_SEND_FAILED reason=no_dsn under -t luks-monitor and returns 0 under set -euo pipefail"
  else
    no "emit no-DSN drop is not visible (rc=$EM_RC, logger=[$(cat "$EM_DIR/logger.log")]): ${EM_OUT:0:200}"
  fi
  # (z2) DSN resolves but the POST fails -> send_failed marker, the DSN/key never logged.
  em_run EM_DSN="$EM_FAKE_DSN" EM_CURL_RC=22
  if [ "$EM_RC" -eq 0 ] && [[ "$EM_OUT" == *"EMIT_RC=0"* ]] \
    && grep -qxF -- "-p user.crit -t luks-monitor -- SOLEUR_WORKSPACES_LUKS_SEND_FAILED reason=send_failed drift_reason=mapper_absent" "$EM_DIR/logger.log" \
    && ! grep -qF '0123456789abcdef' "$EM_DIR/logger.log" && [[ "$EM_OUT" != *0123456789abcdef* ]]; then
    ok "emit with a failed Sentry POST logs reason=send_failed (no DSN/key in the row) and returns 0"
  else
    no "emit send-failure drop is not visible or leaks the DSN (rc=$EM_RC, logger=[$(cat "$EM_DIR/logger.log")]): ${EM_OUT:0:200}"
  fi
  # (z3) POSITIVE CONTROL: DSN resolves and the POST succeeds -> the POST happens and NO skip marker.
  # Without this, (z1)/(z2) pass against a helper that logs the marker unconditionally.
  em_run EM_DSN="$EM_FAKE_DSN" EM_CURL_RC=0
  if [ "$EM_RC" -eq 0 ] && grep -q curl "$EM_DIR/calls.log" && ! grep -qF SEND_FAILED "$EM_DIR/logger.log"; then
    ok "emit with a DSN and a successful POST sends and logs no skip marker (positive control)"
  else
    no "emit success path wrong (rc=$EM_RC, posts=$(grep -c curl "$EM_DIR/calls.log"), logger=[$(cat "$EM_DIR/logger.log")])"
  fi
fi

# ===========================================================================
# (k*) #9377 — the monitor's KEY read follows the boot env file (the web-class split). A web-class host's boot env
# file (/etc/default/workspaces-luks-boot, written by cloud-init) names prd_workspaces_luks_web; web-1's names
# prd_workspaces_luks; an absent file or line falls back to prd_workspaces_luks so web-1 is unchanged and cloud-init
# bytes stay unchanged. Only the KEY read moves: the heartbeat read stays on prd_workspaces_luks because the
# standby profile (web-2) skips it. Parsing reuses the provisioner's `_one` shape (exactly one ^KEY= line, then sed)
# with the reopen script's ^[a-z0-9_]+$ shape check, and NEVER `source`s the file. The value is validated against the
# closed set {prd_workspaces_luks, prd_workspaces_luks_web}; anything else falls back, so a token scoped to the
# other config then fails the read loudly through doppler_unreachable (Sentry workspaces-luks-drift), never silently.
# ===========================================================================
KC_CFG_OLD=prd_workspaces_luks
KC_CFG_WEB=prd_workspaces_luks_web
# kc_run <probe> <file-content-or-@absent> [env assignments...]: prepare, drop the boot env fixture, run.
kc_run() {
  local probe="$1" content="$2"; shift 2
  mon_prepare "$probe"; assert_fixture_dir "$MON_DIR"
  if [ "$content" != "@absent" ]; then printf '%b' "$content" > "$MON_DIR/bootenv"; fi
  mon_run "LUKS_MONITOR_BOOT_ENV_FILE=$MON_DIR/bootenv" "$@"
}
# kc_key_cfg: the --config the recorded WORKSPACES_LUKS_KEY read used (empty = no read happened).
# `grep -m1`, not `| head -1`: head is an early-exit consumer, and a still-writing producer
# takes SIGPIPE under pipefail (#9325 class). -m1 makes grep itself stop at the first match.
kc_key_cfg() { grep -m1 -E '^doppler secrets get WORKSPACES_LUKS_KEY ' "$CALLS" | sed -n 's/.*--config //p'; }
kc_hb_cfg()  { grep -m1 -E '^doppler secrets get WORKSPACES_LUKS_HEARTBEAT_URL ' "$CALLS" | sed -n 's/.*--config //p'; }
BOOT_DEV='WORKSPACES_LUKS_DEV=/dev/disk/by-id/scsi-0HC_Volume_123\n'

kc_check() { # <label> <probe> <content> <want key cfg> <want hb cfg>|- [env...]
  local label="$1" probe="$2" content="$3" want="$4" wanthb="$5"; shift 5
  kc_run "$probe" "$content" "$@"
  local got hb; got="$(kc_key_cfg)"; hb="$(kc_hb_cfg)"
  if [ "$MON_RC" -eq 0 ] && [ "$got" = "$want" ] && { { [ "$wanthb" = "-" ] && [ -z "$hb" ]; } || [ "$hb" = "$wanthb" ]; }; then
    ok "$label (key config=$got heartbeat config=${hb:-none})"
  else
    no "$label: expected key=$want hb=$wanthb rc=0, got key='$got' hb='$hb' rc=$MON_RC: ${MON_OUT:0:200}"
  fi
}
kc_check "K1 no boot env file -> web-1 behaviour unchanged (key read under prd_workspaces_luks)" "$PROBE" "@absent" "$KC_CFG_OLD" "$KC_CFG_OLD"
kc_check "K2 boot env names prd_workspaces_luks_web -> the KEY read follows it; the heartbeat read stays on prd_workspaces_luks" "$PROBE" "${BOOT_DEV}WORKSPACES_DOPPLER_CONFIG=${KC_CFG_WEB}\n" "$KC_CFG_WEB" "$KC_CFG_OLD"
kc_check "K3 the standby profile on the web config -> key under the web config, NO heartbeat read at all" "$PROBE" "${BOOT_DEV}WORKSPACES_DOPPLER_CONFIG=${KC_CFG_WEB}\n" "$KC_CFG_WEB" "-" LUKS_MONITOR_PROFILE=standby
kc_check "K4 boot env names the un-suffixed config (web-1's installer) -> key under prd_workspaces_luks" "$PROBE" "${BOOT_DEV}WORKSPACES_DOPPLER_CONFIG=${KC_CFG_OLD}\n" "$KC_CFG_OLD" "$KC_CFG_OLD"
kc_check "K5 a config OUTSIDE the closed set (shared prd) is refused -> falls back to prd_workspaces_luks" "$PROBE" "${BOOT_DEV}WORKSPACES_DOPPLER_CONFIG=prd\n" "$KC_CFG_OLD" "$KC_CFG_OLD"
kc_check "K5b the marker config is outside the closed set too" "$PROBE" "${BOOT_DEV}WORKSPACES_DOPPLER_CONFIG=prd_workspaces_luks_marker\n" "$KC_CFG_OLD" "$KC_CFG_OLD"
kc_check "K6 two WORKSPACES_DOPPLER_CONFIG lines (ambiguous) -> falls back" "$PROBE" "${BOOT_DEV}WORKSPACES_DOPPLER_CONFIG=${KC_CFG_WEB}\nWORKSPACES_DOPPLER_CONFIG=${KC_CFG_WEB}\n" "$KC_CFG_OLD" "$KC_CFG_OLD"
kc_check "K7 a shape-invalid value (shell metacharacters) -> falls back, never evaluated" "$PROBE" "${BOOT_DEV}WORKSPACES_DOPPLER_CONFIG=${KC_CFG_WEB};touch /x\n" "$KC_CFG_OLD" "$KC_CFG_OLD"
kc_check "K7b an upper-case value fails the ^[a-z0-9_]+\$ shape -> falls back" "$PROBE" "${BOOT_DEV}WORKSPACES_DOPPLER_CONFIG=PRD_WORKSPACES_LUKS_WEB\n" "$KC_CFG_OLD" "$KC_CFG_OLD"
kc_check "K8 the file exists but carries no config line -> falls back" "$PROBE" "${BOOT_DEV}" "$KC_CFG_OLD" "$KC_CFG_OLD"
kc_check "K8b a commented-out config line is not a config line -> falls back" "$PROBE" "${BOOT_DEV}#WORKSPACES_DOPPLER_CONFIG=${KC_CFG_WEB}\n" "$KC_CFG_OLD" "$KC_CFG_OLD"
kc_check "K8c an indented config line is not a config line (anchored ^KEY=) -> falls back" "$PROBE" "${BOOT_DEV} WORKSPACES_DOPPLER_CONFIG=${KC_CFG_WEB}\n" "$KC_CFG_OLD" "$KC_CFG_OLD"

# K9 — a web-class host whose boot file lacks the line falls back to the old config, whose read the web-class token
# cannot satisfy: the probe must fail LOUDLY via the existing doppler_unreachable branch, never go green.
kc_run "$PROBE" "@absent" MON_KEY=
if [ "$MON_RC" -ne 0 ] && monOut 'doppler_unreachable'; then
  ok "K9 an unreadable key (a wrong-scope token after a fallback) fails loud via doppler_unreachable"
else
  no "K9 a failed key read did not fail loud via doppler_unreachable (rc=$MON_RC): ${MON_OUT:0:200}"
fi

# K9b — the failure line names WHICH config was asked for and WHY (a fallback vs a real outage look identical otherwise).
kc_run "$PROBE" "@absent" MON_KEY=
if monOut "key read failed: config=${KC_CFG_OLD} source=fallback-no-boot-file"; then ok "K9b a missing boot file: the failure line names config=prd_workspaces_luks source=fallback-no-boot-file"; else no "K9b missing-boot-file source not named: ${MON_OUT:0:240}"; fi
kc_run "$PROBE" "${BOOT_DEV}WORKSPACES_DOPPLER_CONFIG=prd\n" MON_KEY=
if monOut "key read failed: config=${KC_CFG_OLD} source=fallback-bad-value"; then ok "K9c a value outside the closed set: the failure line names source=fallback-bad-value"; else no "K9c bad-value source not named: ${MON_OUT:0:240}"; fi
kc_run "$PROBE" "${BOOT_DEV}" MON_KEY=
if monOut "key read failed: config=${KC_CFG_OLD} source=fallback-no-config-line"; then ok "K9d a boot file with no config line: the failure line names source=fallback-no-config-line"; else no "K9d no-config-line source not named: ${MON_OUT:0:240}"; fi
kc_run "$PROBE" "${BOOT_DEV}WORKSPACES_DOPPLER_CONFIG=${KC_CFG_WEB}\n" MON_KEY=
if monOut "key read failed: config=${KC_CFG_WEB} source=boot-file"; then ok "K9e a web-scoped boot file whose key read fails: config=prd_workspaces_luks_web source=boot-file (a real outage, not a fallback)"; else no "K9e web boot-file source not named: ${MON_OUT:0:240}"; fi

# K10 — the file is PARSED, never sourced: a boot env file that would run a command if sourced must run nothing.
kc_run "$PROBE" "${BOOT_DEV}WORKSPACES_DOPPLER_CONFIG=${KC_CFG_WEB}\ntouch $MON_DIR/SOURCED\n"
if [ ! -e "$MON_DIR/SOURCED" ] && [ "$(kc_key_cfg)" = "$KC_CFG_WEB" ]; then
  ok "K10 the boot env file is parsed, not sourced (an injected command never ran)"
else
  no "K10 the boot env file was sourced or mis-parsed (key config='$(kc_key_cfg)')"
fi

# K11 — static pins. The boot file path is the one cloud-init writes (cross-artifact), the override is test-seam
# gated (a stray env var must not redirect a root probe's passphrase read), and nothing sources the file.
CLOUD_INIT="$DIR/cloud-init.yml"
if have '^BOOT_ENV_FILE="/etc/default/workspaces-luks-boot"$' "$PROBE" && grep -qF '> /etc/default/workspaces-luks-boot' "$CLOUD_INIT"; then
  ok "K11a the monitor reads the boot env file cloud-init writes (/etc/default/workspaces-luks-boot)"
else
  no "K11a the monitor's boot env file path drifted from the one cloud-init.yml writes"
fi
if have '^\[ "\$\{LUKS_MONITOR_TEST_SEAM:-0\}" = "1" \] && BOOT_ENV_FILE="\$\{LUKS_MONITOR_BOOT_ENV_FILE:-\$BOOT_ENV_FILE\}"$' "$PROBE"; then
  ok "K11b the boot env file override is gated on LUKS_MONITOR_TEST_SEAM=1"
else
  no "K11b the boot env file override is not gated on the test seam"
fi
if ! grep -vE '^[[:space:]]*#' "$PROBE" | grep -cE >/dev/null '(^|[[:space:];&|(])(source|\.)[[:space:]]+"?\$\{?BOOT_ENV_FILE'; then
  ok "K11c the monitor never sources the boot env file"
else
  no "K11c the monitor sources the boot env file"
fi

# K12 — MUTATIONS on copies of the probe, judged by the same behavioural cases (each must flip a K-row). The
# exactly-one-line and shape checks are NOT mutation-rowed: the closed-set `case` subsumes both (a multi-line or
# metacharacter value can never equal a set member), so removing either alone is an EQUIVALENT mutant that no
# behavioural row can flip. K6/K7/K7b still pin the behaviour; the closed-set row below is the load-bearing mutation.
KC_MUT="$RUN_SCRATCH/kc-mut"; assert_fixture_dir "$KC_MUT"; mkdir -p "$KC_MUT"; cp "$EMIT" "$KC_MUT/workspaces-luks-emit.sh"
kc_mut() { # <name> <from-literal> <to-literal> <content> <want-key-cfg> <expect: red|green>
  local name="$1" from="$2" to="$3" content="$4" want="$5" exp="$6" src mut verdict got
  assert_fixture_dir "$KC_MUT"
  src="$(cat "$PROBE")"; mut="${src/"$from"/"$to"}"
  if [ "$mut" = "$src" ]; then no "K12 mutation: $name — the mutation did not land"; return; fi
  printf '%s\n' "$mut" > "$KC_MUT/luks-monitor.sh"
  kc_run "$KC_MUT/luks-monitor.sh" "$content"
  got="$(kc_key_cfg)"
  if [ "$MON_RC" -eq 0 ] && [ "$got" = "$want" ]; then verdict=green; else verdict=red; fi
  if [ "$verdict" = "$exp" ]; then ok "K12 mutation: $name -> $verdict"; else no "K12 mutation: $name -> expected $exp, got $verdict (key config='$got' rc=$MON_RC)"; fi
}
WEBFILE="${BOOT_DEV}WORKSPACES_DOPPLER_CONFIG=${KC_CFG_WEB}\n"
kc_mut "the key read reverted to the literal prd_workspaces_luks (Guard 3 row 4)" '--plain --config "$KEY_CONFIG"' '--plain --config prd_workspaces_luks' "$WEBFILE" "$KC_CFG_WEB" red
kc_mut "the closed-set check removed (shared prd would be honoured)" 'prd_workspaces_luks|prd_workspaces_luks_web)' 'prd_workspaces_luks|prd_workspaces_luks_web|prd)' "${BOOT_DEV}WORKSPACES_DOPPLER_CONFIG=prd\n" "$KC_CFG_OLD" red
kc_mut "the web config never selected (parse result ignored)" 'KEY_CONFIG="$_kc"' 'KEY_CONFIG="$KEY_CONFIG"' "$WEBFILE" "$KC_CFG_WEB" red
kc_mut "HARMLESS: a trailing comment on the fallback line" 'KEY_CONFIG=prd_workspaces_luks' 'KEY_CONFIG=prd_workspaces_luks # harmless' "$WEBFILE" "$KC_CFG_WEB" green

# ===========================================================================
# (#13702) wl_probe_readyz 4-field worktree/transcript LUKS scraping,
# per-attempt reset, Sentry tag emission, SOLEUR_WORKSPACES_READYZ surfacing,
# and workspaces-cutover.sh failure parity (placed OUTSIDE /etc/default skip).
# ===========================================================================
WT_UNIT_DIR="$RUN_SCRATCH/wl-readyz-13702"
assert_fixture_dir "$WT_UNIT_DIR"
mkdir -p "$WT_UNIT_DIR/bin"
cat > "$WT_UNIT_DIR/bin/docker" <<'STUB'
#!/usr/bin/env bash
[ "${1:-}" = exec ] && [ "${3:-}" = curl ] || exit 99
if [ -n "${WL_TEST_SEQ_FILE:-}" ]; then
  idx=0
  [ -f "${WL_TEST_SEQ_FILE}.idx" ] && idx="$(cat "${WL_TEST_SEQ_FILE}.idx")"
  idx=$((idx + 1))
  printf '%s' "$idx" > "${WL_TEST_SEQ_FILE}.idx"
  line="$(sed -n "${idx}p" "$WL_TEST_SEQ_FILE")"
  code="${line%%|*}"
  body="${line#*|}"
  printf '%s\n%s' "$body" "$code"
  exit 0
fi
printf '%s\n%s' "${WL_TEST_BODY:-}" "${WL_TEST_CODE:-200}"
STUB
cat > "$WT_UNIT_DIR/bin/sleep" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
chmod +x "$WT_UNIT_DIR"/bin/*

# (13702-a) Direct wl_probe_readyz scraping on compact 503 JSON with worktrees_on_luks=false and transcripts_writable=false
_wl13702_compact="$(
  PATH="$WT_UNIT_DIR/bin:$PATH" \
  WL_TEST_CODE=503 \
  WL_TEST_BODY='{"ready":false,"checks":{"workspaces_writable":true,"workspaces_populated":true,"worktrees_on_luks":false,"worktrees_writable":true,"transcripts_on_luks":true,"transcripts_writable":false}}' \
  WORKSPACES_CANARY_ATTEMPTS=1 WORKSPACES_CANARY_INTERVAL_S=0 \
  EMIT="$EMIT" bash -c '
    . "$EMIT"
    rc=0; wl_probe_readyz "http://127.0.0.1:3000/internal/readyz" 2>/dev/null || rc=$?
    printf "rc=%s reason=%s wr=%s pop=%s wt_luks=%s wt_wr=%s tr_luks=%s tr_wr=%s\n" \
      "$rc" "$WL_READYZ_REASON" "$WL_READYZ_WRITABLE" "$WL_READYZ_POPULATED" \
      "${WL_READYZ_WORKTREES_ON_LUKS:-unset}" "${WL_READYZ_WORKTREES_WRITABLE:-unset}" \
      "${WL_READYZ_TRANSCRIPTS_ON_LUKS:-unset}" "${WL_READYZ_TRANSCRIPTS_WRITABLE:-unset}"
  '
)"
if [ "$_wl13702_compact" = "rc=1 reason=readyz_not_ready wr=true pop=true wt_luks=false wt_wr=true tr_luks=true tr_wr=false" ]; then
  ok "#13702 wl_probe_readyz scrapes all 4 worktree/transcript LUKS booleans from compact JSON"
else
  no "#13702 wl_probe_readyz compact scraping wrong: got '$_wl13702_compact'"
fi

# (13702-b) Direct wl_probe_readyz scraping on whitespace-spaced JSON with complementary polarity
#           (kills the remaining worktrees_writable=false and transcripts_on_luks=false case-arm mutants)
_wl13702_spaced="$(
  PATH="$WT_UNIT_DIR/bin:$PATH" \
  WL_TEST_CODE=503 \
  WL_TEST_BODY='{ "ready": false, "checks": { "workspaces_writable": true, "workspaces_populated": true, "worktrees_on_luks": true, "worktrees_writable": false, "transcripts_on_luks": false, "transcripts_writable": true } }' \
  WORKSPACES_CANARY_ATTEMPTS=1 WORKSPACES_CANARY_INTERVAL_S=0 \
  EMIT="$EMIT" bash -c '
    . "$EMIT"
    rc=0; wl_probe_readyz "http://127.0.0.1:3000/internal/readyz" 2>/dev/null || rc=$?
    printf "rc=%s reason=%s wr=%s pop=%s wt_luks=%s wt_wr=%s tr_luks=%s tr_wr=%s\n" \
      "$rc" "$WL_READYZ_REASON" "$WL_READYZ_WRITABLE" "$WL_READYZ_POPULATED" \
      "${WL_READYZ_WORKTREES_ON_LUKS:-unset}" "${WL_READYZ_WORKTREES_WRITABLE:-unset}" \
      "${WL_READYZ_TRANSCRIPTS_ON_LUKS:-unset}" "${WL_READYZ_TRANSCRIPTS_WRITABLE:-unset}"
  '
)"
if [ "$_wl13702_spaced" = "rc=1 reason=readyz_not_ready wr=true pop=true wt_luks=true wt_wr=false tr_luks=false tr_wr=true" ]; then
  ok "#13702 wl_probe_readyz scrapes complementary 4-boolean polarity from whitespace-spaced JSON"
else
  no "#13702 wl_probe_readyz whitespace-spaced scraping wrong: got '$_wl13702_spaced'"
fi

# (13702-c) Pre-PR-3b readyz omitting the 4 new keys succeeds (rc=0) with all 4 vars defaulted to unknown
_wl13702_pre="$(
  PATH="$WT_UNIT_DIR/bin:$PATH" \
  WL_TEST_CODE=200 \
  WL_TEST_BODY='{"ready":true,"checks":{"workspaces_writable":true,"workspaces_populated":true}}' \
  WORKSPACES_CANARY_ATTEMPTS=1 WORKSPACES_CANARY_INTERVAL_S=0 \
  EMIT="$EMIT" bash -c '
    . "$EMIT"
    rc=0; wl_probe_readyz "http://127.0.0.1:3000/internal/readyz" 2>/dev/null || rc=$?
    printf "rc=%s reason=%s wt_luks=%s wt_wr=%s tr_luks=%s tr_wr=%s\n" \
      "$rc" "$WL_READYZ_REASON" \
      "${WL_READYZ_WORKTREES_ON_LUKS:-unset}" "${WL_READYZ_WORKTREES_WRITABLE:-unset}" \
      "${WL_READYZ_TRANSCRIPTS_ON_LUKS:-unset}" "${WL_READYZ_TRANSCRIPTS_WRITABLE:-unset}"
  '
)"
if [ "$_wl13702_pre" = "rc=0 reason= wt_luks=unknown wt_wr=unknown tr_luks=unknown tr_wr=unknown" ]; then
  ok "#13702 wl_probe_readyz pre-PR-3b body omits 4 keys -> rc=0 and all 4 vars stay unknown"
else
  no "#13702 wl_probe_readyz pre-PR-3b fallback wrong: got '$_wl13702_pre'"
fi

# (13702-d) Per-attempt reset: attempt 1 returns 502 with all 4 false (retryable), attempt 2 returns 000 -> all 4 reset to unknown
printf '%s\n%s\n' \
  '502|{"ready":false,"checks":{"workspaces_writable":false,"workspaces_populated":false,"worktrees_on_luks":false,"worktrees_writable":false,"transcripts_on_luks":false,"transcripts_writable":false}}' \
  '000|' > "$WT_UNIT_DIR/seq.txt"
rm -f "$WT_UNIT_DIR/seq.txt.idx"
_wl13702_reset="$(
  PATH="$WT_UNIT_DIR/bin:$PATH" \
  WL_TEST_SEQ_FILE="$WT_UNIT_DIR/seq.txt" \
  WORKSPACES_CANARY_ATTEMPTS=2 WORKSPACES_CANARY_INTERVAL_S=0 \
  EMIT="$EMIT" bash -c '
    . "$EMIT"
    rc=0; wl_probe_readyz "http://127.0.0.1:3000/internal/readyz" 2>/dev/null || rc=$?
    printf "rc=%s reason=%s wr=%s pop=%s wt_luks=%s wt_wr=%s tr_luks=%s tr_wr=%s\n" \
      "$rc" "$WL_READYZ_REASON" "$WL_READYZ_WRITABLE" "$WL_READYZ_POPULATED" \
      "${WL_READYZ_WORKTREES_ON_LUKS:-unset}" "${WL_READYZ_WORKTREES_WRITABLE:-unset}" \
      "${WL_READYZ_TRANSCRIPTS_ON_LUKS:-unset}" "${WL_READYZ_TRANSCRIPTS_WRITABLE:-unset}"
  '
)"
if [ "$_wl13702_reset" = "rc=1 reason=readyz_unreachable wr=unknown pop=unknown wt_luks=unknown wt_wr=unknown tr_luks=unknown tr_wr=unknown" ]; then
  ok "#13702 wl_probe_readyz resets all 4 new WL_READYZ_* vars to unknown on every retry attempt (no cross-attempt bleed)"
else
  no "#13702 wl_probe_readyz per-attempt reset leaked stale booleans: got '$_wl13702_reset'"
fi

# (13702-e) End-to-end mon_run readyz_not_ready (worktrees_on_luks=false, /workspaces healthy):
#           rc=3, FAIL log names all 4 readyz_* booleans, 0 heartbeats, Sentry JSON carries all 4 tags
mon_prepare "$PROBE"; mkdir -p "$WSDIR/ws-a"; seed_count 1
_sbody_13702="$MON_DIR/sentry-body-13702.json"
mon_run LUKS_MONITOR_ASSERT_READYZ=1 \
  MON_READYZ_CODE=503 \
  MON_READYZ_BODY='{"ready":false,"checks":{"workspaces_writable":true,"workspaces_populated":true,"worktrees_on_luks":false,"worktrees_writable":true,"transcripts_on_luks":true,"transcripts_writable":false}}' \
  MON_SENTRY_DSN="$EM_FAKE_DSN" \
  MON_SENTRY_BODY_FILE="$_sbody_13702"
if [ "$MON_RC" -eq 3 ] && [ "$(hbcnt)" -eq 0 ] \
   && monOut 'FAIL (readyz_not_ready):' \
   && monOut 'readyz_writable=true readyz_populated=true' \
   && monOut 'readyz_worktrees_on_luks=false readyz_worktrees_writable=true readyz_transcripts_on_luks=true readyz_transcripts_writable=false'; then
  ok "#13702 mon_run readyz_not_ready exits 3, pushes 0 heartbeats, and logs all 4 worktree/transcript LUKS booleans"
else
  no "#13702 mon_run readyz_not_ready wrong (rc=$MON_RC pushes=$(hbcnt)): ${MON_OUT:0:300}"
fi
if [ -s "$_sbody_13702" ] && jq -e '
  .tags.feature == "workspaces-luks"
  and .tags.op == "workspaces-luks-drift"
  and .tags.reason == "readyz_not_ready"
  and .tags.readyz_writable == "true"
  and .tags.readyz_populated == "true"
  and .tags.readyz_worktrees_on_luks == "false"
  and .tags.readyz_worktrees_writable == "true"
  and .tags.readyz_transcripts_on_luks == "true"
  and .tags.readyz_transcripts_writable == "false"
' "$_sbody_13702" >/dev/null 2>&1; then
  ok "#13702 mon_run Sentry envelope JSON carries feature/op and all 4 scrubbed readyz_* worktree/transcript tags"
else
  no "#13702 mon_run Sentry envelope JSON missing or wrong: $(cat "$_sbody_13702" 2>/dev/null || echo '<absent>')"
fi

# (13702-f) End-to-end mon_run green run emits SOLEUR_WORKSPACES_READYZ with all 4 new booleans while preserving prefix anchor
mon_prepare "$PROBE"; mkdir -p "$WSDIR/ws-a"; seed_count 1
mon_run LUKS_MONITOR_ASSERT_READYZ=1 \
  MON_READYZ_CODE=200 \
  MON_READYZ_BODY='{"ready":true,"checks":{"workspaces_writable":true,"workspaces_populated":true,"worktrees_on_luks":true,"worktrees_writable":true,"transcripts_on_luks":true,"transcripts_writable":true}}'
if [ "$MON_RC" -eq 0 ] \
   && monOut '[luks-monitor] SOLEUR_WORKSPACES_READYZ ready=true writable=true populated=true ' \
   && monOut 'worktrees_on_luks=true worktrees_writable=true transcripts_on_luks=true transcripts_writable=true'; then
  ok "#13702 mon_run green SOLEUR_WORKSPACES_READYZ verdict line preserves anchor and surfaces all 4 worktree/transcript booleans"
else
  no "#13702 mon_run green SOLEUR_WORKSPACES_READYZ wrong (rc=$MON_RC): ${MON_OUT:0:300}"
fi

# (13702-g) Static pin (syntax-anchored): workspaces_luks_emit() body=printf template carries all 4 new readyz_* tags
_missing_13702_tags=""
for _t in readyz_worktrees_on_luks readyz_worktrees_writable readyz_transcripts_on_luks readyz_transcripts_writable; do
  have '^[[:space:]]*body=\$\(printf.*'"\"$_t\":\"%s\"" "$EMIT" || _missing_13702_tags="$_missing_13702_tags $_t"
done
if [ -z "$_missing_13702_tags" ]; then
  ok "#13702 workspaces-luks-emit.sh Sentry envelope printf template carries all 4 worktree/transcript readyz_* tags"
else
  no "#13702 workspaces-luks-emit.sh Sentry envelope printf template missing tag(s):$_missing_13702_tags"
fi

# (13702-h) Static pin (syntax-anchored on live die statement): workspaces-cutover.sh app_canary die line carries all 4 fields (CTO Ruling T2)
if have '^[[:space:]]*die ".*populated=\$\{WL_READYZ_POPULATED\} worktrees_on_luks=\$\{WL_READYZ_WORKTREES_ON_LUKS:-unknown\} worktrees_writable=\$\{WL_READYZ_WORKTREES_WRITABLE:-unknown\} transcripts_on_luks=\$\{WL_READYZ_TRANSCRIPTS_ON_LUKS:-unknown\} transcripts_writable=\$\{WL_READYZ_TRANSCRIPTS_WRITABLE:-unknown\}' "$CUT"; then
  ok "#13702 workspaces-cutover.sh app_canary live die statement surfaces all 4 WL_READYZ_* worktree/transcript fields"
else
  no "#13702 workspaces-cutover.sh app_canary live die statement missing 4 WL_READYZ_* worktree/transcript fields"
fi

# (13702-i) Behavioral pin: workspaces_luks_emit() defaults all 4 new readyz_* Sentry tags to "unknown" when WL_READYZ_* vars are unset
mon_prepare "$PROBE"
_sbody_13702_unk="$MON_DIR/sentry-body-13702-unk.json"
env -u WL_READYZ_WORKTREES_ON_LUKS -u WL_READYZ_WORKTREES_WRITABLE -u WL_READYZ_TRANSCRIPTS_ON_LUKS -u WL_READYZ_TRANSCRIPTS_WRITABLE \
  PATH="$MON_DIR/bin:$PATH" CALLS="$CALLS" MARKER_LOG="$MARKER_LOG" \
  MON_SENTRY_DSN="$EM_FAKE_DSN" MON_SENTRY_BODY_FILE="$_sbody_13702_unk" \
  WL_REASON=mapper_absent EMIT="$EMIT" \
  bash -c '. "$EMIT"; workspaces_luks_emit' >/dev/null 2>&1 || true
if [ -s "$_sbody_13702_unk" ] && jq -e '
  .tags.readyz_worktrees_on_luks == "unknown"
  and .tags.readyz_worktrees_writable == "unknown"
  and .tags.readyz_transcripts_on_luks == "unknown"
  and .tags.readyz_transcripts_writable == "unknown"
' "$_sbody_13702_unk" >/dev/null 2>&1; then
  ok "#13702 workspaces_luks_emit defaults all 4 readyz_* worktree/transcript Sentry tags to unknown when unset"
else
  no "#13702 workspaces_luks_emit unset default tags wrong: $(cat "$_sbody_13702_unk" 2>/dev/null || echo '<absent>')"
fi

# ===========================================================================
# #13772 — Active LUKS cipher & keysize verification (cryptsetup status)
# ===========================================================================

# (13772-a) Healthy 512 bits (default stub) emits cipher=aes-xts-plain64 keysize=512 before boot_id=
mon_prepare "$PROBE"
mon_run
if [ "$MON_RC" -eq 0 ] && monOut 'header=readable cipher=aes-xts-plain64 keysize=512 boot_id='; then
  ok "#13772 healthy 512 bits emits cipher=aes-xts-plain64 keysize=512 before boot_id="
else
  no "#13772 healthy 512 bits OK line wrong (rc=$MON_RC): ${MON_OUT:0:300}"
fi

# (13772-b) Healthy 512 [bits] (cryptsetup 2.7+ bracket format) exits 0 and emits keysize=512
mon_prepare "$PROBE"
mon_run "MON_KEYSIZE=512 [bits]"
if [ "$MON_RC" -eq 0 ] && monOut 'header=readable cipher=aes-xts-plain64 keysize=512 boot_id='; then
  ok "#13772 healthy 512 [bits] bracket format exits 0 and emits keysize=512"
else
  no "#13772 512 [bits] format failed (rc=$MON_RC): ${MON_OUT:0:300}"
fi

# (13772-c) Wrong unit (512 bytes) -> rc=1, FAIL (cipher_unreadable), 0 heartbeats
mon_prepare "$PROBE"
mon_run "MON_KEYSIZE=512 bytes"
if [ "$MON_RC" -eq 1 ] && [ "$(hbcnt)" -eq 0 ] && monOut 'FAIL (cipher_unreadable):'; then
  ok "#13772 wrong keysize unit (512 bytes) fails closed as cipher_unreadable with 0 heartbeats"
else
  no "#13772 wrong keysize unit failed wrong (rc=$MON_RC pushes=$(hbcnt)): ${MON_OUT:0:300}"
fi

# (13772-d) Absent cipher line -> rc=1, FAIL (cipher_unreadable), 0 heartbeats
mon_prepare "$PROBE"
mon_run "MON_CIPHER="
if [ "$MON_RC" -eq 1 ] && [ "$(hbcnt)" -eq 0 ] && monOut 'FAIL (cipher_unreadable):'; then
  ok "#13772 absent cipher line fails closed as cipher_unreadable with 0 heartbeats"
else
  no "#13772 absent cipher line failed wrong (rc=$MON_RC pushes=$(hbcnt)): ${MON_OUT:0:300}"
fi

# (13772-e) Absent keysize line -> rc=1, FAIL (cipher_unreadable), 0 heartbeats
mon_prepare "$PROBE"
mon_run "MON_KEYSIZE="
if [ "$MON_RC" -eq 1 ] && [ "$(hbcnt)" -eq 0 ] && monOut 'FAIL (cipher_unreadable):'; then
  ok "#13772 absent keysize line fails closed as cipher_unreadable with 0 heartbeats"
else
  no "#13772 absent keysize line failed wrong (rc=$MON_RC pushes=$(hbcnt)): ${MON_OUT:0:300}"
fi

# (13772-f) Weak cipher (aes-cbc-essiv:sha256) -> rc=1, FAIL (cipher_weak), 0 heartbeats, Sentry JSON carries cipher+keysize tags
mon_prepare "$PROBE"
_sbody_13772="$MON_DIR/sentry-body-13772.json"
mon_run "MON_CIPHER=aes-cbc-essiv:sha256" "MON_SENTRY_DSN=$EM_FAKE_DSN" "MON_SENTRY_BODY_FILE=$_sbody_13772"
if [ "$MON_RC" -eq 1 ] && [ "$(hbcnt)" -eq 0 ] && monOut 'FAIL (cipher_weak):' && monOut 'cipher=aes-cbc-essiv:sha256 keysize=512'; then
  ok "#13772 weak cipher fails closed as cipher_weak with 0 heartbeats and cipher/keysize log fields"
else
  no "#13772 weak cipher failed wrong (rc=$MON_RC pushes=$(hbcnt)): ${MON_OUT:0:300}"
fi
if [ -s "$_sbody_13772" ] && jq -e '
  .tags.feature == "workspaces-luks"
  and .tags.op == "workspaces-luks-drift"
  and .tags.reason == "cipher_weak"
  and .tags.cipher == "aes-cbc-essiv:sha256"
  and .tags.keysize == "512"
' "$_sbody_13772" >/dev/null 2>&1; then
  ok "#13772 Sentry envelope JSON carries scrubbed cipher and keysize tags on cipher_weak"
else
  no "#13772 Sentry envelope JSON missing cipher/keysize tags: $(cat "$_sbody_13772" 2>/dev/null || echo '<absent>')"
fi

# (13772-g) Weak keysize (256 bits) -> rc=1, FAIL (cipher_weak), 0 heartbeats
mon_prepare "$PROBE"
mon_run "MON_KEYSIZE=256 bits"
if [ "$MON_RC" -eq 1 ] && [ "$(hbcnt)" -eq 0 ] && monOut 'FAIL (cipher_weak):' && monOut 'cipher=aes-xts-plain64 keysize=256'; then
  ok "#13772 weak keysize (256 bits) fails closed as cipher_weak with 0 heartbeats"
else
  no "#13772 weak keysize failed wrong (rc=$MON_RC pushes=$(hbcnt)): ${MON_OUT:0:300}"
fi

# (13772-h) Non-zero cryptsetup status exit (rc=4 with stdout) -> FAIL (cryptsetup_status_missing)
mon_prepare "$PROBE"
mon_run "MON_STATUS_RC=4" "MON_STATUS_OUT=workspaces is inactive."
if [ "$MON_RC" -eq 1 ] && [ "$(hbcnt)" -eq 0 ] && monOut 'FAIL (cryptsetup_status_missing):'; then
  ok "#13772 non-zero cryptsetup status exit with non-empty stdout still fails as cryptsetup_status_missing"
else
  no "#13772 non-zero cryptsetup status exit failed wrong (rc=$MON_RC): ${MON_OUT:0:300}"
fi

# (13772-i) P0-over-P1 precedence: weak cipher + device_not_luks -> emits device_not_luks (never masked by cipher_weak) while carrying cipher/keysize tags
mon_prepare "$PROBE"
mon_run "MON_CIPHER=aes-cbc-essiv:sha256" "MON_DEV_TYPE=ext4"
if [ "$MON_RC" -eq 1 ] && [ "$(hbcnt)" -eq 0 ] && monOut 'FAIL (device_not_luks):' && monOut 'cipher=aes-cbc-essiv:sha256 keysize=512'; then
  ok "#13772 P0 device_not_luks is never masked by P1 cipher_weak and still logs cipher/keysize"
else
  no "#13772 P0-over-P1 precedence broken (rc=$MON_RC): ${MON_OUT:0:300}"
fi

# (13772-j) Static & behavioral unset-default pins on workspaces-luks-emit.sh cipher/keysize Sentry tags
_missing_13772_tags=""
for _t in cipher keysize; do
  have '^[[:space:]]*body=\$\(printf.*'"\"$_t\":\"%s\"" "$EMIT" || _missing_13772_tags="$_missing_13772_tags $_t"
done
if [ -z "$_missing_13772_tags" ]; then
  ok "#13772 workspaces-luks-emit.sh Sentry envelope printf template carries cipher and keysize tags"
else
  no "#13772 workspaces-luks-emit.sh Sentry envelope printf template missing tag(s):$_missing_13772_tags"
fi
mon_prepare "$PROBE"
_sbody_13772_unk="$MON_DIR/sentry-body-13772-unk.json"
env -u WL_CIPHER -u WL_KEYSIZE \
  PATH="$MON_DIR/bin:$PATH" CALLS="$CALLS" MARKER_LOG="$MARKER_LOG" \
  MON_SENTRY_DSN="$EM_FAKE_DSN" MON_SENTRY_BODY_FILE="$_sbody_13772_unk" \
  WL_REASON=mapper_absent EMIT="$EMIT" \
  bash -c '. "$EMIT"; workspaces_luks_emit' >/dev/null 2>&1 || true
if [ -s "$_sbody_13772_unk" ] && jq -e '.tags.cipher == "unknown" and .tags.keysize == "unknown"' "$_sbody_13772_unk" >/dev/null 2>&1; then
  ok "#13772 workspaces_luks_emit defaults cipher and keysize Sentry tags to unknown when unset"
else
  no "#13772 workspaces_luks_emit unset cipher/keysize default wrong: $(cat "$_sbody_13772_unk" 2>/dev/null || echo '<absent>')"
fi

# (13772-k) Unscrubbed validation invariant: tainted cipher with trailing quote fails closed as cipher_weak while logging scrubbed value
mon_prepare "$PROBE"
mon_run 'MON_CIPHER=aes-xts-plain64"'
if [ "$MON_RC" -eq 1 ] && [ "$(hbcnt)" -eq 0 ] && monOut 'FAIL (cipher_weak):' && monOut 'cipher=aes-xts-plain64 keysize=512'; then
  ok "#13772 tainted cipher value fails unscrubbed validation as cipher_weak while logging scrubbed cipher=aes-xts-plain64"
else
  no "#13772 tainted cipher validation broken (rc=$MON_RC pushes=$(hbcnt)): ${MON_OUT:0:300}"
fi

# (13772-l) Step-6 precedence: P0 workspace_count_shortfall is never masked by Step-6b P1 cipher_weak
mon_prepare "$PROBE"; mkdir -p "$WSDIR/ws-a"; seed_count 8
mon_run LUKS_MONITOR_ASSERT_READYZ=1 "MON_CIPHER=aes-cbc-essiv:sha256"
if [ "$MON_RC" -eq 3 ] && [ "$(hbcnt)" -eq 0 ] && monOut 'FAIL (workspace_count_shortfall):' && ! monOut 'FAIL (cipher_weak):'; then
  ok "#13772 Step-6 P0 workspace_count_shortfall is never masked by Step-6b P1 cipher_weak"
else
  no "#13772 Step-6 over Step-6b precedence broken (rc=$MON_RC pushes=$(hbcnt)): ${MON_OUT:0:300}"
fi

# (13772-m) Provably weak cipher + unparseable keysize emits cipher_weak (never downgraded to cipher_unreadable)
mon_prepare "$PROBE"
mon_run "MON_CIPHER=aes-cbc-essiv:sha256" "MON_KEYSIZE=512 bytes"
if [ "$MON_RC" -eq 1 ] && [ "$(hbcnt)" -eq 0 ] && monOut 'FAIL (cipher_weak):'; then
  ok "#13772 provably weak cipher with unparseable keysize emits cipher_weak (not downgraded to cipher_unreadable)"
else
  no "#13772 weak-over-unreadable precedence broken (rc=$MON_RC pushes=$(hbcnt)): ${MON_OUT:0:300}"
fi

# (13772-n) cipher_unreadable logs scrubbed raw cryptsetup status cipher/keysize snippet (no-SSH diagnostic)
mon_prepare "$PROBE"
mon_run "MON_KEYSIZE=512 bytes"
if [ "$MON_RC" -eq 1 ] && monOut 'cipher unreadable: raw=' && monOut 'keysize: 512 bytes'; then
  ok "#13772 cipher_unreadable logs scrubbed raw cryptsetup status snippet before exiting"
else
  no "#13772 cipher_unreadable raw diagnostic snippet missing (rc=$MON_RC): ${MON_OUT:0:300}"
fi

# Anti-vacuity: an EXACT assertion count (deleting a block of cases, e.g. (t5)/(t6), must not leave the suite
# green; adding one means moving the number). A host with a readable /etc/default/luks-monitor reports the
# three emit-skip cases as one skip line, hence the adjustment.
EXPECTED_PASSES=185
[ -r /etc/default/luks-monitor ] && EXPECTED_PASSES=$((EXPECTED_PASSES - 2))
if [ "$passes" -ne "$EXPECTED_PASSES" ]; then no "count: ${passes} assertions passed, expected exactly ${EXPECTED_PASSES} — a block of cases was deleted or added without moving the number"; fi

echo ""
echo "=== luks-monitor.test.sh: ${passes} passed, ${fails} failed ==="
# PASS FLOOR, pinned at the EXACT measured count (`-lt`, so only an exact pin makes a dropped row bite).
# `fails -eq 0` alone is satisfied by a suite whose cases stopped dispatching or whose no() stopped
# counting. It reports through printf + exit 1, never through no() (ADR-193), and its bound is the
# literal on the line directly above the `if`, so guard-vacuity-floor can mutation-test it. Raise it
# when adding rows.
LUKS_MONITOR_MIN_PASS=183
if [ "$passes" -lt "$LUKS_MONITOR_MIN_PASS" ]; then
  printf '[FATAL] luks-monitor.test.sh: only %s assertions passed (floor %s) — a case was dropped, stopped dispatching, or its verdict was discarded\n' "$passes" "$LUKS_MONITOR_MIN_PASS" >&2
  exit 1
fi
[ "$fails" -eq 0 ] || exit 1
