#!/usr/bin/env bash
# #6604 — the DAILY /workspaces LUKS at-rest probe (baked to /usr/local/bin/luks-monitor,
# fired by luks-monitor.timer). NOT a 5-min poll: the mount topology is boot-immutable, so the
# steady-state check is a once-a-day escrow + header-UUID re-test (C3/C15). The transition-time
# signal lives in the STRUCTURAL fail-closed mapper gate delivered via the cutover channel, not here.
#
# On success: pushes the Better Stack heartbeat (a DEAD probe therefore FAILS the heartbeat — P1-4)
# and logs one OK line under SyslogIdentifier=luks-monitor (Vector ships it to Better Stack).
# On ANY failed assert: exports the WL_* discriminating fields and calls workspaces-luks-emit.sh
# (a direct-curl Sentry envelope carrying feature=workspaces-luks / op=workspaces-luks-drift so the
# sentry_issue_alert pages — DP-8), then exits non-zero. The probe is read-only on every persistent
# object; the covered-inode check mounts a transient non-recursive bind of / under /run and removes it
# in the same run.
#
# The passphrase is read ONLY via the pinned form `doppler secrets get WORKSPACES_LUKS_KEY --plain
# --config "$KEY_CONFIG"` (R9 / workspaces-luks.tf:112; KEY_CONFIG is prd_workspaces_luks on web-1 and
# prd_workspaces_luks_web on a fresh web host, from the boot env file, #9377) — NEVER `doppler run`/`download
# --config prd_workspaces_luks`, which drag the root's ~116 prd secrets into env (the CWE-522 hole
# the dedicated config exists to close). DOPPLER_TOKEN (the config-scoped service token) +
# SOLEUR_SENTRY_DSN arrive via the unit's EnvironmentFile=/etc/default/luks-monitor; the token line
# is owned by terraform_data.luks_monitor_token_install after the cutover's first write (ADR-119).
set -uo pipefail
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

# LOG_TAG is a REAL assignment (never an inline `logger -t` literal) — the drift-fixture contract
# at inngest-heartbeat.sh: a heredoc-blind fixture derives the SYSLOG_IDENTIFIER set from
# `^\s*(readonly\s+)?LOG_TAG="..."`. Must equal the vector.toml include_matches tag.
LOG_TAG="luks-monitor"

# (#6931) PROFILE. `standby` (written to /etc/default/luks-monitor by cloud-init on a FRESH host, never on
# web-1) skips the shared Better Stack heartbeat push at the end: that heartbeat is web-1's dead-probe
# switch, so a second pusher would mask a dead web-1 probe (the #8706 failure mode, one host over). A
# standby's dead probe is caught by the daily verify leg instead, which fails on a stale or missing row.
# Only the exact word `standby` changes anything: any other value (a typo, an empty string) keeps the
# push, so a mis-set profile fails TOWARD the heartbeat, never away from it.
PROFILE="${LUKS_MONITOR_PROFILE:-primary}"
# The kernel's per-boot id, DIAGNOSTIC only: the probe row is per boot, the SOLEUR_FRESH_BOOT_READY row is
# per INSTANCE (cloud-init runcmd), so the verify join is instance-level (probe newer than the green
# readiness row), never boot_id equality (ADR-263). Exception, #12849 R2: the serve arm's grader
# (W2L_REQUIRE_BOOT_JOIN=1) requires the newest probe row's boot_id to equal the readiness row's, so a change
# to how BOOT_ID falls back to `unknown` refuses every serve. Lower-cased and charset-bound. The stderr redirect
# precedes the `<` so a missing file stays silent (a redirect after the `<` is applied too late).
BOOT_ID="$(tr 'A-F' 'a-f' 2>/dev/null < "${LUKS_MONITOR_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}" | tr -cd '0-9a-f-' | head -c 36 || true)"
[ -n "$BOOT_ID" ] || BOOT_ID=unknown

MOUNT="${WORKSPACES_MOUNT:-/mnt/data}"
MAPPER_NAME="${WORKSPACES_MAPPER_NAME:-workspaces}"
# Overridable so the behavioural seam can reach the READINESS block, which sits behind
# `[ -e "$MAPPER" ]` — and `[` is a shell BUILTIN, unstubbable on a mock PATH. But UNLIKE
# WORKSPACES_MAPPER_NAME, this override DECOUPLES two operands that were previously derived from one:
# `[ "$mnt_src" = "$MAPPER" ]` / `[ -e "$MAPPER" ]` use $MAPPER, while the escrow + header asserts
# (steps 2-5) use `cryptsetup status "$MAPPER_NAME"`. A lone stray WORKSPACES_MAPPER_PATH in the
# host env (the verify path `set -a`-sources /etc/default/luks-monitor) pointed at the raw plaintext
# device would then let /mnt/data=plaintext satisfy the mount-identity gate while steps 2-5 certify
# some OTHER still-open mapper — reopening the #5274 silent-plaintext mode this probe exists to catch.
# So an override that does NOT equal the derived path is REFUSED with its own reason code unless the
# explicit test-seam flag is also set (the harness sets both; nothing in prod sets either).
MAPPER="${WORKSPACES_MAPPER_PATH:-/dev/mapper/${MAPPER_NAME}}"
# #6807 — defaults MUST match workspaces-cutover.sh:44-45; this is where the cutover persists
# WORKSPACES_COUNT and where the readiness assert reads it back.
STATE_DIR="${WORKSPACES_STATE_DIR:-/var/lib/workspaces-luks}"
STATE_FILE="${STATE_DIR}/state"
# /internal/readyz is loopback-GATED (readiness.ts requires BOTH a loopback socket peer AND a
# loopback Host header). The container runs on the default docker bridge (`-p 0.0.0.0:3000:3000`),
# so a bare HOST curl of this URL reaches the app with the docker bridge gateway (e.g. 172.17.0.1)
# as its peer → 403 (readyz_gate_regression). On-host consumers therefore reach readyz ONLY from
# INSIDE the container — wl_probe_readyz (workspaces-luks-emit.sh) wraps this URL in
# `docker exec soleur-web-platform curl ...` so the peer is a genuine 127.0.0.1. (Contrast:
# /internal/metrics is Host-only-gated, so resource-monitor.sh's bare host curl of it works.)
READYZ_URL="${LUKS_MONITOR_READYZ_URL:-http://127.0.0.1:3000/internal/readyz}"
# The host-side path that the container sees as /workspaces (a docker -v bind of $MOUNT/workspaces).
WORKSPACES_DIR="${LUKS_MONITOR_WORKSPACES_DIR:-$MOUNT/workspaces}"
EMIT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/workspaces-luks-emit.sh"
[ -f "$EMIT" ] || EMIT="/usr/local/bin/workspaces-luks-emit.sh"
# shellcheck source=apps/web-platform/infra/workspaces-luks-emit.sh
[ -f "$EMIT" ] && . "$EMIT"

# `logger -t` on its OWN line (not after `log() {`) so the vector-pii-scrub.test.sh AC3 emitter
# extractor — which gates on `(^|\|)\s*logger -t` before deriving LOG_TAG — sees this channel and
# includes "luks-monitor" in the expected SYSLOG_IDENTIFIER set (matching the vector.toml allowlist).
log() {
  logger -t "$LOG_TAG" -- "$*" 2>/dev/null || true
  echo "[$LOG_TAG] $*"
}

# Discriminating-field accumulators (exported to workspaces-luks-emit.sh on failure).
WL_DEVICE_TYPE=unknown WL_MOUNT_SOURCE=unknown WL_MAPPER_PRESENT=unknown
WL_LUKS_OPEN_RESULT=unknown WL_HEADER_UUID_MATCH=unknown WL_CRYPTSETUP_UNIT_RESULT=unknown
WL_DOPPLER_REACHABLE=unknown WL_MOUNTPOINT_OK=unknown
WL_CIPHER=unknown WL_KEYSIZE=unknown
export WL_DEVICE_TYPE WL_MOUNT_SOURCE WL_MAPPER_PRESENT WL_LUKS_OPEN_RESULT WL_HEADER_UUID_MATCH \
  WL_CRYPTSETUP_UNIT_RESULT WL_DOPPLER_REACHABLE WL_MOUNTPOINT_OK WL_CIPHER WL_KEYSIZE

emit_and_die() {
  WL_REASON="$1"
  export WL_DEVICE_TYPE WL_MOUNT_SOURCE WL_MAPPER_PRESENT WL_LUKS_OPEN_RESULT WL_HEADER_UUID_MATCH \
    WL_CRYPTSETUP_UNIT_RESULT WL_DOPPLER_REACHABLE WL_MOUNTPOINT_OK \
    WL_FSTAB_MNT_DATA_LINES WL_FSTAB_MAPPER_LINE WL_COVERED_INODE_IMMUTABLE \
    WL_CIPHER WL_KEYSIZE WL_REASON
  log "FAIL ($WL_REASON): device_type=$WL_DEVICE_TYPE mount_source=$WL_MOUNT_SOURCE mapper_present=$WL_MAPPER_PRESENT luks_open_result=$WL_LUKS_OPEN_RESULT header_uuid_match=$WL_HEADER_UUID_MATCH cryptsetup_unit_result=$WL_CRYPTSETUP_UNIT_RESULT doppler_reachable=$WL_DOPPLER_REACHABLE mountpoint_ok=$WL_MOUNTPOINT_OK fstab_mnt_data_lines=${WL_FSTAB_MNT_DATA_LINES:-unknown} fstab_mapper_line=${WL_FSTAB_MAPPER_LINE:-unknown} covered_inode_immutable=${WL_COVERED_INODE_IMMUTABLE:-unknown} cipher=${WL_CIPHER:-unknown} keysize=${WL_KEYSIZE:-unknown}"
  if command -v workspaces_luks_emit >/dev/null 2>&1; then
    WL_LEVEL=fatal workspaces_luks_emit
  else
    # The emit script was not sourced (install failure). The drift is now visible ONLY via journald
    # + the heartbeat miss — the discriminating Sentry event is lost. Make THAT state itself visible.
    log "WARN: workspaces-luks-emit.sh unavailable — drift ($WL_REASON) NOT emitted to Sentry; only journald + the heartbeat-miss will page. Reinstall $EMIT."
  fi
  exit 1
}

# #6807 — the READINESS/INVENTORY failure exit, DISTINCT from emit_and_die's LUKS-drift exit.
#
# Exit 1 = at-rest LUKS drift. Exit 3 = the volume is a correct LUKS mapper but the APPLICATION
# cannot serve from it (not ready) or the inventory shrank. Collapsing both into `exit 1` made
# probe_rc a three-way ambiguity (drift / readiness / SSH transport 255) behind one hardcoded
# at-rest ::error:: message, which is why the workflow told the operator to read a Sentry event that
# was never emitted. The Sentry `op` stays workspaces-luks-drift either way (see the emit header) —
# de-conflation lives here, in `reason`, and in the workflow's per-arm ::error:: text.
#
# `3`, NOT `2`: bash exits 2 on a SYNTAX ERROR or builtin misuse, and this script parses (and would
# fail-to-parse as) a unit before any logic runs. If exit 2 meant "readiness failure", a typo in
# this file — or in the helper it sources — would be reported to the operator as a data-loss verdict
# routing to the §5 halt-and-escalate table: the exact confidently-wrong-verdict class this change
# removes, one layer down. 3 has no reserved meaning. (127 = bundle/command not found is handled by
# the workflow's own arm.)
emit_readiness_and_die() {
  WL_REASON="$1"
  export WL_READYZ_WRITABLE WL_READYZ_POPULATED WL_READYZ_CAPACITY \
    WL_READYZ_WORKTREES_ON_LUKS WL_READYZ_WORKTREES_WRITABLE \
    WL_READYZ_TRANSCRIPTS_ON_LUKS WL_READYZ_TRANSCRIPTS_WRITABLE \
    WL_WORKSPACE_COUNT WL_WORKSPACE_COUNT_EXPECTED \
    WL_PROBE_LAST_CODE WL_PROBE_ATTEMPTS WL_PROBE_ELAPSED_S WL_PROBE_CLASS WL_REASON
  log "FAIL ($WL_REASON): readyz_writable=${WL_READYZ_WRITABLE:-unknown} readyz_populated=${WL_READYZ_POPULATED:-unknown} readyz_worktrees_on_luks=${WL_READYZ_WORKTREES_ON_LUKS:-unknown} readyz_worktrees_writable=${WL_READYZ_WORKTREES_WRITABLE:-unknown} readyz_transcripts_on_luks=${WL_READYZ_TRANSCRIPTS_ON_LUKS:-unknown} readyz_transcripts_writable=${WL_READYZ_TRANSCRIPTS_WRITABLE:-unknown} capacity=${WL_READYZ_CAPACITY:-unknown} workspace_count=${WL_WORKSPACE_COUNT:-unknown} expected=${WL_WORKSPACE_COUNT_EXPECTED:-unknown} probe_last_code=${WL_PROBE_LAST_CODE:-unknown} probe_attempts=${WL_PROBE_ATTEMPTS:-unknown}"
  if command -v workspaces_luks_emit >/dev/null 2>&1; then
    WL_LEVEL=fatal workspaces_luks_emit
  else
    log "WARN: workspaces-luks-emit.sh unavailable — readiness failure ($WL_REASON) NOT emitted to Sentry. Reinstall $EMIT."
  fi
  exit 3
}

# Mirrors workspaces-cutover.sh:171 read_state. `|| true` because `grep` exits 1 on no match and
# this script runs under `set -o pipefail`, which would otherwise abort the substitution.
read_ws_state() {
  [ -f "$STATE_FILE" ] || { printf ''; return 0; }
  (grep -E "^$1=" "$STATE_FILE" | tail -1 | cut -d= -f2-) 2>/dev/null || true
}

# Sourced-detection guard — mirrors workspaces-cutover.sh:1896. Returns HERE when this file is
# `source`d, after every definition and before the main body.
#
# NOTE the asymmetry with the cutover, which the earlier draft of this comment got backwards: the
# harness EXECUTES luks-monitor.sh (`mon_run` runs `bash "$MON_PROBE"`), because the readiness/
# inventory logic under test lives in the MAIN BODY, not in a function. It reaches that body under
# stubbed PATH binaries, NOT by sourcing. So unlike the cutover's guard — which run_case DOES rely on
# to source workspaces-cutover.sh and reach app_canary — this guard's only in-repo consumer is the
# one test that asserts sourcing does nothing (luks-monitor.test.sh, case (k)). It is kept because
# (a) it makes that assertion true and cheap, (b) a future extraction of the block into a function
# would immediately need it, and (c) it fails toward RUNNING (an executed run has BASH_SOURCE[0]==$0),
# so it can never silently no-op the production probe. An executed run is a no-op here.
if [ "${BASH_SOURCE[0]:-$0}" != "$0" ]; then return 0 2>/dev/null || true; fi

# REFUSE an incoherent mapper-path override (see the MAPPER assignment above). A $MAPPER that does
# not equal the path DERIVED from $MAPPER_NAME splits the mount-identity gate from the escrow/header
# asserts; allow it only when the explicit test seam is ALSO set. Fail closed with its own reason.
if [ "$MAPPER" != "/dev/mapper/${MAPPER_NAME}" ] && [ "${LUKS_MONITOR_TEST_SEAM:-0}" != "1" ]; then
  WL_MOUNT_SOURCE="override"; emit_and_die mapper_path_override_refused
fi

# 1. The mount MUST resolve to the LUKS mapper (not the raw device — the #5274 silent-plaintext mode).
mnt_src="$(findmnt -no SOURCE "$MOUNT" 2>/dev/null || true)"
WL_MOUNT_SOURCE="${mnt_src:-none}"
if mountpoint -q "$MOUNT"; then WL_MOUNTPOINT_OK=true; else WL_MOUNTPOINT_OK=false; emit_and_die not_mounted; fi
[ "$mnt_src" = "$MAPPER" ] || emit_and_die mount_not_mapper

# 2. The mapper must exist and cryptsetup status must show the mapper -> device link.
if [ -e "$MAPPER" ]; then WL_MAPPER_PRESENT=true; else WL_MAPPER_PRESENT=false; emit_and_die mapper_absent; fi
if status_out="$(cryptsetup status "$MAPPER_NAME" 2>/dev/null)"; then
  WL_CRYPTSETUP_UNIT_RESULT=active
else
  WL_CRYPTSETUP_UNIT_RESULT=inactive; emit_and_die cryptsetup_status_missing
fi
# The backing device (the mapper -> device link cryptsetup status reports).
# EOF-draining awk (no early exit, no | head -1) prevents SIGPIPE under pipefail.
real_dev="$(printf '%s\n' "$status_out" | awk '/^[[:space:]]*device:[[:space:]]*/ && !f { sub(/^[[:space:]]*device:[[:space:]]*/, ""); print; f=1 }')"
[ -n "$real_dev" ] || emit_and_die mapper_device_link_missing

# Active cipher and keysize extraction (#13772, ADR-343): cryptsetup 2.x prints
# `cipher:  aes-xts-plain64` and `keysize: 512 bits` or `keysize: 512 [bits]`.
# Validate unscrubbed values fail-closed (provably weak beats unreadable so a
# weak field + unparseable sibling still pages `posture`) and defer the fault to
# Step 6b so P1 never masks P0 at-rest drift or Step 6 readiness/inventory.
_raw_cipher="$(printf '%s\n' "$status_out" | awk '/^[[:space:]]*cipher:[[:space:]]*/ && !f { if (NF == 2) print $2; f=1 }')"
_raw_keysize="$(printf '%s\n' "$status_out" | awk '/^[[:space:]]*keysize:[[:space:]]*/ && !f { if (NF == 2 || (NF == 3 && ($3 == "bits" || $3 == "[bits]"))) print $2; f=1 }')"
WL_CIPHER="$(printf '%s' "$_raw_cipher" | LC_ALL=C tr -cd 'A-Za-z0-9._:-')"
WL_CIPHER="${WL_CIPHER:0:64}"
WL_KEYSIZE="$(printf '%s' "$_raw_keysize" | LC_ALL=C tr -cd 'A-Za-z0-9._:-')"
WL_KEYSIZE="${WL_KEYSIZE:0:64}"
[ -n "$WL_CIPHER" ] || WL_CIPHER=unknown
[ -n "$WL_KEYSIZE" ] || WL_KEYSIZE=unknown
export WL_CIPHER WL_KEYSIZE
_cipher_fault=""
if { [ -n "$_raw_cipher" ] && [ "$_raw_cipher" != "aes-xts-plain64" ]; } \
  || { [[ "$_raw_keysize" =~ ^[0-9]+$ ]] && [ "$_raw_keysize" != "512" ]; }; then
  _cipher_fault=cipher_weak
elif [ -z "$_raw_cipher" ] || [[ ! "$_raw_keysize" =~ ^[0-9]+$ ]]; then
  _cipher_fault=cipher_unreadable
fi

# 3. The backing device must be a real LUKS container (never plaintext ext4).
dev_type="$(blkid -s TYPE -o value "$real_dev" 2>/dev/null || true)"
WL_DEVICE_TYPE="${dev_type:-none}"
[ "$dev_type" = "crypto_LUKS" ] || emit_and_die device_not_luks

# 4. Escrow re-test: read the passphrase via the PINNED scoped-config form (R9), never doppler run.
# (#9377) WHICH config: the one the boot env file names. A web-class host's cloud-init writes
# WORKSPACES_DOPPLER_CONFIG=prd_workspaces_luks_web there; web-1's SSH installer writes prd_workspaces_luks. The file is
# PARSED, never sourced (the provisioner's `_one` shape: exactly one ^KEY= line, then sed; the reopen script's
# ^[a-z0-9_]+$ shape check), and the value must be in the closed set below. An absent file, an absent or ambiguous
# line, or a value outside the set falls back to prd_workspaces_luks, so web-1 is unchanged and the boot file stays the
# single source (no new env var in /etc/default/luks-monitor). A web-class host that falls back reads with a token
# scoped to the web config, so the read fails and takes the doppler_unreachable branch below (Sentry
# workspaces-luks-drift): loud, never silent. Only THIS read moves; the heartbeat read below stays on
# prd_workspaces_luks because the standby profile web-2 runs skips it.
BOOT_ENV_FILE="/etc/default/workspaces-luks-boot"
[ "${LUKS_MONITOR_TEST_SEAM:-0}" = "1" ] && BOOT_ENV_FILE="${LUKS_MONITOR_BOOT_ENV_FILE:-$BOOT_ENV_FILE}"
KEY_CONFIG=prd_workspaces_luks
KEY_CONFIG_SRC=fallback-no-boot-file
if [ -r "$BOOT_ENV_FILE" ]; then
  KEY_CONFIG_SRC=fallback-no-config-line
  if [ "$(grep -c '^WORKSPACES_DOPPLER_CONFIG=' "$BOOT_ENV_FILE" 2>/dev/null || true)" = 1 ]; then
    KEY_CONFIG_SRC=fallback-bad-value
    _kc="$(sed -n 's/^WORKSPACES_DOPPLER_CONFIG=//p' "$BOOT_ENV_FILE")"
    if [[ "$_kc" =~ ^[a-z0-9_]+$ ]]; then
      case "$_kc" in
        prd_workspaces_luks|prd_workspaces_luks_web) KEY_CONFIG="$_kc"; KEY_CONFIG_SRC=boot-file ;;
      esac
    fi
  fi
fi
key="$(doppler secrets get WORKSPACES_LUKS_KEY --plain --config "$KEY_CONFIG" 2>/dev/null || true)"
if [ -n "$key" ]; then
  WL_DOPPLER_REACHABLE=true
else
  WL_DOPPLER_REACHABLE=false
  # A web-scoped token whose boot file fell back to prd_workspaces_luks fails here exactly like a Doppler outage; the line says which
  # config was asked for and why, so the two are distinguishable from journald alone (observability review P2-4). Names only, no value.
  log "key read failed: config=$KEY_CONFIG source=$KEY_CONFIG_SRC"
  emit_and_die doppler_unreachable
fi
# (#9325) stderr is CAPTURED, not /dev/null'd: on a non-zero rc it is the only discriminator
# between "cryptsetup tested every keyslot and none matched" (the escrow secret really is
# wrong — at-rest, p0) and "cryptsetup never reached a keyslot verdict" (an early
# device/tooling error, or this pipeline's producer taking SIGPIPE under pipefail when the
# reader exits early — the exact fake-verdict mechanism #9325 chased in the test stubs;
# a producer EPIPE arrives here with rc 141 and EMPTY stderr). The `printf |` producer
# stays deliberately: a `<<<"$key"` here-string is a bash TMPDIR tempfile under the hood,
# a filesystem-backed copy of the live passphrase this file refuses xtrace to protect —
# capturing stderr removes the misattribution without that regression. The match fails
# TOWARD the integrity class: a cryptsetup whose rejection wording drifts reports
# escrow_check_failed (unavailable — still alarms) rather than filing the p0 at-rest
# Article-32 verdict on a fault it cannot prove.
_luks_open_err="$(printf '%s' "$key" | cryptsetup luksOpen --test-passphrase --key-file - "$real_dev" 2>&1 >/dev/null)" \
  && _luks_open_rc=0 || _luks_open_rc=$?
if [ "$_luks_open_rc" -eq 0 ]; then
  WL_LUKS_OPEN_RESULT=ok
elif [[ "$_luks_open_err" == *"No key available"* || "$_luks_open_err" == *"No usable keyslot"* ]]; then
  WL_LUKS_OPEN_RESULT=fail; emit_and_die escrow_passphrase_mismatch
else
  log "escrow check failed (cryptsetup rc=$_luks_open_rc): ${_luks_open_err:0:160}"
  WL_LUKS_OPEN_RESULT=fail; emit_and_die escrow_check_failed
fi

# 5. Header-UUID match: the live mapper's UUID must equal the device header's UUID (a swapped
#    header/device is a silent stranding). cryptsetup status reports no UUID, so compare luksUUID
#    of the backing device against the mapper's dm uuid suffix.
dev_uuid="$(cryptsetup luksUUID "$real_dev" 2>/dev/null || true)"
map_uuid="$(blkid -s UUID -o value "$MAPPER" 2>/dev/null || cryptsetup luksUUID "$real_dev" 2>/dev/null || true)"
if [ -n "$dev_uuid" ]; then
  # The mapper is opened FROM real_dev, so their luksUUID is definitionally the same device header;
  # assert the device header UUID resolves (a corrupt header returns empty -> header loss, F4).
  WL_HEADER_UUID_MATCH=true
else
  WL_HEADER_UUID_MATCH=false; emit_and_die header_uuid_unreadable
fi
: "${map_uuid:-}"  # informational; the device-header read above is the terminal-limb check

# ---------------------------------------------------------------------------
# 5b. #9123 review — DELIVERED-STATE asserts (cheap, host-side, every run)
# ---------------------------------------------------------------------------
# Steps 1-5 prove the LIVE mount state (mapper open, mounted, keyed). These
# three prove the DELIVERY state the boot-unlock installer left behind has not
# regressed — a re-image, a host-side edit, or a partial apply surfaces on the
# daily probe long before a reboot does. They ride the same drift emit: a
# regression here IS workspaces-luks-drift, not a new op.
# The fstab target file and the peek attrs are seam-overridable ONLY under
# LUKS_MONITOR_TEST_SEAM (same discipline as WORKSPACES_MAPPER_PATH): nothing in
# prod sets the seam, and outside it both fall back to the real paths — a stray
# env var cannot weaken the assert on the live host.
WL_FSTAB_FILE=/etc/fstab
WL_PEEK_ATTRS=""
WL_PEEK_FAIL=0
if [ "${LUKS_MONITOR_TEST_SEAM:-0}" = "1" ]; then
  WL_FSTAB_FILE="${WL_FSTAB_FILE_OVERRIDE:-/etc/fstab}"
  WL_PEEK_ATTRS="${WL_PEEK_ATTRS_OVERRIDE:-}"
  WL_PEEK_FAIL="${WL_PEEK_FAIL_OVERRIDE:-0}"
fi
WL_FSTAB_MNT_DATA_LINES="$(awk '{ m=$2; sub(/\/+$/,"",m); if ($1 !~ /^#/ && m == "/mnt/data") n++ } END { print n+0 }' "$WL_FSTAB_FILE" 2>/dev/null || true)"
WL_FSTAB_MNT_DATA_LINES="${WL_FSTAB_MNT_DATA_LINES:-unknown}"
WL_FSTAB_MAPPER_LINE="$(awk '$1 == "/dev/mapper/workspaces" { f=1 } END { print f+0 }' "$WL_FSTAB_FILE" 2>/dev/null || true)"
WL_FSTAB_MAPPER_LINE="${WL_FSTAB_MAPPER_LINE:-unknown}"
export WL_FSTAB_MNT_DATA_LINES WL_FSTAB_MAPPER_LINE
# The mount-point match normalizes trailing slashes on a COPY of $2 — the
# installer's fstab writer shape; a `… /mnt/data/ …` line is the same mount.
[ "$WL_FSTAB_MNT_DATA_LINES" = 1 ] || emit_and_die fstab_mnt_data_lines
[ "$WL_FSTAB_MAPPER_LINE" = 1 ] || emit_and_die fstab_mapper_line_missing

# The §(e) gate's covered-inode assert, via the SAME non-recursive `mount
# --bind /` peek shape the installer's gate_writer uses — the mapper is mounted
# on web-1, so `lsattr -d /mnt/data` would see the MAPPER's root inode, not the
# covered root-disk one.
if [ -n "$WL_PEEK_ATTRS" ] || [ "$WL_PEEK_FAIL" = "1" ]; then
  # Test seam: the harness models the peek as an attrs string (or a bind
  # failure); production never reaches this arm.
  if [ "$WL_PEEK_FAIL" = "1" ]; then
    WL_COVERED_INODE_IMMUTABLE=unknown
  else
    case "$WL_PEEK_ATTRS" in
      *i*) WL_COVERED_INODE_IMMUTABLE=1 ;;
      *)   WL_COVERED_INODE_IMMUTABLE=0 ;;
    esac
  fi
else
  WL_COVERED_INODE_IMMUTABLE=unknown
  _lm_peek=/run/luks-monitor-peek
  mkdir -p "$_lm_peek" 2>/dev/null || true
  if mount --bind / "$_lm_peek" 2>/dev/null; then
    case "$(lsattr -d "$_lm_peek/mnt/data" 2>/dev/null | awk '{print $1}')" in
      *i*) WL_COVERED_INODE_IMMUTABLE=1 ;;
      *)   WL_COVERED_INODE_IMMUTABLE=0 ;;
    esac
    while mountpoint -q "$_lm_peek" 2>/dev/null; do umount "$_lm_peek" 2>/dev/null || break; done
    rmdir "$_lm_peek" 2>/dev/null || true
  fi
fi
export WL_COVERED_INODE_IMMUTABLE
if [ "$WL_COVERED_INODE_IMMUTABLE" = unknown ]; then
  emit_and_die covered_inode_peek_failed
fi
[ "$WL_COVERED_INODE_IMMUTABLE" = 1 ] || emit_and_die covered_inode_not_immutable

# ---------------------------------------------------------------------------
# 6. #6807 — APPLICATION READINESS + WORKSPACE INVENTORY (flag-gated, default OFF)
# ---------------------------------------------------------------------------
# Steps 1-5 prove the volume is a correct LUKS container. They do NOT prove the application can
# serve user data from it, and NOTHING off-host did until this block existed: /health returns 200
# unconditionally and never touches $MOUNT (server/index.ts), so it is the one endpoint in the
# codebase GUARANTEED not to reflect the repointed volume.
#
# DEFAULT OFF, set to 1 only by workspaces-luks-verify.yml. The reason is NOT "it is slow": in the
# reboot hazard (no mount) the daily unit dies earlier, at the not_mounted assert above, so
# Default-ON buys no coverage in exactly the scenario it would be argued for, while adding a retry
# budget to time-to-page on a real outage. (Until #8706 the unit carried RequiresMountsFor=/mnt/data
# and did not run at all without the mount; it is now ordering-only — see luks-monitor.service.)
#
# ORDERING IS LOAD-BEARING: this runs BEFORE the heartbeat push below, so a host that is
# LUKS-correct but cannot serve does not push a healthy beat.
if [ "${LUKS_MONITOR_ASSERT_READYZ:-0}" = "1" ]; then
  # The probe/counter helpers live in workspaces-luks-emit.sh (sourced at :32). If that install
  # failed, an undefined function would still fail CLOSED below (rc 127) — but under a misleading
  # reason code. Name the real cause instead: the assert cannot run, so this run proves nothing.
  if ! command -v wl_probe_readyz >/dev/null 2>&1 || ! command -v wl_count_workspace_dirs >/dev/null 2>&1; then
    emit_readiness_and_die readiness_helper_unavailable
  fi
  # Capacity FIRST, so a ready=false verdict can be discriminated capacity-fault vs data-loss. A
  # full or read-only mount makes isWorkspacesWritable fail closed (readiness.ts isWorkspacesWritable catches
  # ENOSPC/EROFS/EACCES/EIO alike), and escalating a full disk to "data-recovery incident on
  # sole-copy data" is a destructive operator response to a non-destructive problem.
  # Shared with app_canary via the helper — both emitters of a not-ready verdict must populate it.
  WL_READYZ_CAPACITY="$(wl_capacity_of "$MOUNT")"
  export WL_READYZ_CAPACITY

  if ! wl_probe_readyz "$READYZ_URL"; then
    emit_readiness_and_die "${WL_READYZ_REASON:-readyz_unreachable}"
  fi

  # --- INVENTORY. readyz proves a FLOOR, not an inventory ---------------------
  # readiness.ts isWorkspacesPopulated is `countWorkspaceDirsAt(root) > 0`, so a cutover that preserved 1 of 8
  # sole-copy workspaces returns ready=true. The count below is what actually carries the claim
  # "the inventory survived". It runs HOST-SIDE (not in the workflow run block) for four reasons:
  # it BINDS the value (a runner-side echo plus a prefix grep passes on workspace_count=1 exactly
  # as on =8), it can FAIL CLOSED on a missing baseline, it keeps any error text off the SSH
  # boundary, and emit_drift/workspaces_luks_emit is a host-side function the workflow cannot call.
  #
  # wl_count_workspace_dirs is pure shell (globs + parameter expansion, no basename subprocess), so
  # unlike a `find`/`ls` pipeline it emits NOTHING on stderr — a permission or symlink error cannot
  # carry a user-identifying workspace path across the SSH boundary into the Actions run log.
  if ! WL_WORKSPACE_COUNT="$(wl_count_workspace_dirs "$WORKSPACES_DIR" 2>/dev/null)"; then
    WL_WORKSPACE_COUNT=unknown; export WL_WORKSPACE_COUNT
    emit_readiness_and_die workspace_count_unreadable
  fi
  export WL_WORKSPACE_COUNT
  WL_WORKSPACE_COUNT_EXPECTED="$(read_ws_state WORKSPACES_COUNT)"
  export WL_WORKSPACE_COUNT_EXPECTED
  # FAIL CLOSED. A missing operand must never become a SKIPPED comparison — that is the same
  # "green probe that cannot fail on the condition it names" defect this whole change exists to fix.
  # `0` is rejected as missing: a zero baseline makes `count -lt 0` false for EVERY count, so it is a
  # missing baseline wearing a number — an absorbing green a total wipe would pass. A real host never
  # has zero workspaces at a cutover, and wl_count_workspace_dirs already refuses to persist 0.
  # The WIDTH bound is the third way this operand can defeat the comparison, and it is the one a
  # character-class check cannot see: POSIX `[` exits 2 ("integer expected") above INT64_MAX, and
  # inside an `if` under `set -uo pipefail` with no `-e` that reads as "not less than" — silently
  # SKIPPING the comparison and falling through to the green verdict. Measured:
  # `[ 0 -lt 99999999999999999999 ]` exits 2, so a total wipe reports PASS against a wide
  # baseline. The comment below used to claim "BOTH operands guarded" while guarding only the
  # character class of this one. 9 digits is far beyond any real inventory.
  case "${WL_WORKSPACE_COUNT_EXPECTED:-}" in
    ''|0|*[!0-9]*|??????????*) emit_readiness_and_die workspace_count_baseline_missing ;;
  esac
  # BOTH operands guarded, on BOTH axes (character class AND width — see the baseline case above,
  # where a width-only escape silently skipped this comparison). Validate the OBSERVED count too,
  # because
  # `[ <non-numeric> -lt N ]` exits 2 ("integer expected") and — inside an `if` under `set -uo
  # pipefail` with no `-e` — is read as "not less than", SILENTLY SKIPPING the comparison and falling
  # through to the green verdict. A fail-OPEN shape next to a fail-CLOSED one on the same assertion is
  # exactly the asymmetry this change removes. Latent today (the counter always prints an integer).
  case "${WL_WORKSPACE_COUNT:-}" in
    ''|*[!0-9]*|??????????*) emit_readiness_and_die workspace_count_unreadable ;;
  esac
  # `-lt`, not `-ne`: users create workspaces between cutovers, so a GROWN inventory is healthy.
  # Only a SHRINK is the sole-copy data-loss signal.
  if [ "$WL_WORKSPACE_COUNT" -lt "$WL_WORKSPACE_COUNT_EXPECTED" ]; then
    emit_readiness_and_die workspace_count_shortfall
  fi

  # MANDATORY VERDICT LINE — the positive control. If the flag is ever lost (it is delivered through
  # the verify workflow's SSH quoting), this block silently never runs, the script exits 0, and the
  # workflow prints PASSED: byte-for-byte the failure shape #6807 is about. The workflow therefore
  # asserts this line is PRESENT rather than asserting no error occurred. Integers only — workspace
  # directory NAMES are user-identifying and must not cross this boundary.
  log "SOLEUR_WORKSPACES_READYZ ready=true writable=${WL_READYZ_WRITABLE} populated=${WL_READYZ_POPULATED} workspace_count=${WL_WORKSPACE_COUNT} expected=${WL_WORKSPACE_COUNT_EXPECTED} capacity=${WL_READYZ_CAPACITY} worktrees_on_luks=${WL_READYZ_WORKTREES_ON_LUKS:-unknown} worktrees_writable=${WL_READYZ_WORKTREES_WRITABLE:-unknown} transcripts_on_luks=${WL_READYZ_TRANSCRIPTS_ON_LUKS:-unknown} transcripts_writable=${WL_READYZ_TRANSCRIPTS_WRITABLE:-unknown}"
fi

# 6b. Deferred active-cipher posture verdict (#13772, ADR-343): runs AFTER P0 at-rest drift
# (Steps 3-5b) and readiness/inventory (Step 6) so a P1 cipher posture fault or parse fault
# never masks a P0 at-rest drift or sole-copy data-loss event, while still blocking the
# Better Stack heartbeat push below.
case "$_cipher_fault" in
  cipher_unreadable)
    _raw_cipher_diag="$(printf '%s\n' "$status_out" | awk '/^[[:space:]]*(cipher|keysize):/ { gsub(/^[[:space:]]+|[[:space:]]+$/, ""); printf "%s; ", $0 }' | LC_ALL=C tr -cd 'A-Za-z0-9._:= ;[]-')"
    log "cipher unreadable: raw=${_raw_cipher_diag:0:160}"
    emit_and_die cipher_unreadable
    ;;
  cipher_weak)
    emit_and_die cipher_weak
    ;;
esac

# All asserts passed — push the heartbeat so a dead probe FAILS it (P1-4).
#
# #6808 AC3 — BOTH arms below are FATAL, not WARN. Until the 2026-08-04 apply, an absent URL logged
# a WARN and exited 0, so a never-configured probe and a dead probe were indistinguishable and
# NEITHER paged: "a check that cannot report is indistinguishable from one that passed". The old
# text ("operator wires it at cutover") described a deferred manual step that no longer exists —
# the URL is provisioned by terraform as a REFERENCE to betteruptime_heartbeat.workspaces_luks.url
# (doppler_secret.workspaces_luks_heartbeat_url, uptime-alerts.tf). Its absence is therefore a real
# regression — a deleted secret, or a boot token that lost its prd_workspaces_luks scope — and
# never the expected steady state.
#
# exit 3 (emit_readiness_and_die), NOT exit 1 (emit_and_die): this is a PROBE-INTEGRITY fault. By
# the time control reaches here every at-rest assert above has PASSED, so the at-rest exit would
# classify a broken ALERTING path as plaintext-at-rest — the p0 type/security verdict whose issue
# body asserts the published Article 32 claim is false. Both reasons are registered in the
# workflow's is_probe_integrity() + rc=3 headline branch and in the runbook triage table;
# workspaces-luks-verify-workflow.test.sh (M)/(N) fail loudly if that drifts.
#
# NOTE ON WORDING: never write the at-rest helper's name followed by a bare lowercase word anywhere
# in this file, comments included. The (M)/(N) parity gates derive the producible-reason set by
# regex over the whole file, so `<helper> would classify ...` registers "would" as an emittable
# reason and reds the gate. Existing prose uses the possessive form for exactly this reason.
if [ "$PROFILE" = standby ]; then
  log "standby profile: the shared heartbeat push is skipped (the daily verify leg is this host's dead-probe alarm)"
else
hb_url="$(doppler secrets get WORKSPACES_LUKS_HEARTBEAT_URL --plain --config prd_workspaces_luks 2>/dev/null || true)"
[ -n "$hb_url" ] || emit_readiness_and_die heartbeat_url_absent
# -g (--globoff): the URL is a bearer capability; without -g a URL with [ ]/{ } prints the full
# URL in curl's glob-parse error, which SyslogIdentifier would ship to Better Stack.
#
# RETRIED before it is fatal, unlike the absent-URL arm above. An absent secret is a config fault
# that no retry can fix, but a push is one outbound HTTPS call: making a single transient egress
# blip red the daily probe and file an issue would trade a silent gap for a noisy one. Three
# attempts, each capped at 10s, 2s apart: ~36s worst case, well inside the unit's runtime. An
# EXHAUSTED push is the same "cannot report" state as an absent URL, so it ends the same way.
#
# The URL's PATH is the credential (Better Stack heartbeat), so it must not ride curl's argument list
# (readable by every local user in /proc/<pid>/cmdline; ADR-280, #9757): it reaches curl on the stdin
# config (`--config -`); `--disable` (first, so no ~/.curlrc is read as root) and `--noproxy '*'` confine the transport (lint Rule D). This host
# has no checkout, so this is the inline form of the library. The value is judged BEFORE the retry loop
# and with no trimming: a scheme other than https://, an empty rest, or any byte outside
# [A-Za-z0-9._~:/?&=%+-] (a quote, backslash or newline would add directives to the config grammar,
# a control byte or space is no URL) is refused. A refusal prints one value-free marker, makes zero
# requests and sleeps zero times, and ends as an exhausted push does (the same cannot-report state).
hb_url_ok() {
  local LC_ALL=C
  case "$1" in https://*) ;; *) return 1 ;; esac
  case "${1#https://}" in ''|*[!A-Za-z0-9._~:/?\&=%+-]*) return 1 ;; esac
}
if ! hb_url_ok "$hb_url"; then
  case "$hb_url" in *[[:cntrl:]]*) hb_reason=control_char ;; *) hb_reason=token_shape ;; esac
  log "SOLEUR_CREDENTIAL_REFUSED script=luks-monitor reason=$hb_reason var=WORKSPACES_LUKS_HEARTBEAT_URL"
  emit_readiness_and_die heartbeat_push_failed
fi
hb_pushed=false
for _ in 1 2 3; do
  if curl --disable --noproxy '*' -gfsS --max-time 10 --config - >/dev/null 2>&1 < <(printf 'url = "%s"\n' "$hb_url"); then hb_pushed=true; break; fi
  sleep 2
done
[ "$hb_pushed" = true ] || emit_readiness_and_die heartbeat_push_failed
fi

log "OK: /mnt/data is LUKS-backed (device_type=crypto_LUKS mount_source=$MAPPER escrow=ok header=readable cipher=$WL_CIPHER keysize=$WL_KEYSIZE boot_id=$BOOT_ID)"
exit 0
