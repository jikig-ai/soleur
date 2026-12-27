#!/bin/bash
# luks-open.sh: open (and on first birth only, create) the factory-runner state volume.
# Run as root by factory-runner-luks.service on every boot (ADR-352 D8, Volume lifecycle).
#
# THE FORMAT RULE (T9, Guard 4; quoted in the ADR-352 Volume lifecycle amendment):
#   luksFormat runs ONLY when `cryptsetup isLuks` returns 1 AND `blkid` on the raw device
#   returns 2 (no signature of any kind). Every other combination, a size-0 device node, or a
#   failed attach wait exits non-zero without writing to the device.
# THE MKFS RULE (cloud-init-git-data.yml precedent, `_luks_created_now`):
#   mkfs.ext4 runs only inside the same run that called luksFormat. An existing LUKS container
#   that opens to no filesystem is damage or an aborted first birth: fatal, never mkfs.
#   `-O project` with no `quota` (ADR-163: the quota feature needs a module the image lacks).
# THE SENTINEL RULE (D8): /var/lib/factory-runner/.luks-mapper is written only right after
#   that fresh mkfs, on the mounted filesystem. The runner refuses to open SQLite without it,
#   and the unmounted mountpoint is root-owned mode 0000, so nothing can land on the root disk.
#
# THE KEY never touches a file: it is read from secrets-fetch.sh's stdout into memory and
# handed to cryptsetup with the `printf` builtin over a pipe (--key-file=-), never on argv.
#
# Exit codes: 0 open and mounted; 1 retryable (key fetch failed, attach wait expired);
# 3 refusal (format rule, size-0 node, no filesystem, a failed first-birth mkfs, open or mount,
# missing sentinel). The unit sets
# RestartPreventExitStatus=3 so a refusal is never retried into a loop.
#
# Every binary that touches the device is called by absolute path. The only indirection is
# the test seam FACTORY_RUNNER_LUKS_TEST_ROOT, a prefix that host.test.sh points at a stub
# tree; no unit sets it (host.test.sh asserts that), so in production it is empty.
#
# LINT SHAPE (CTO ruling F25): scripts/lint-encryption-posture.py pins this file as the volume's
# apparatus and reads it literally, so three lines keep the shape it parses. luksFormat and luksOpen
# are spelled `"$R"/usr/sbin/cryptsetup <action>` (an absolute path whose basename is cryptsetup),
# the luksOpen line ends at its mapper operand, and the mount evidence is the literal
# MAPPER=/dev/mapper/<name> + MOUNT=<path> pair below. luksOpen opens any LUKS version, so the
# format rule probes `isLuks --type luks2`: a LUKS1 header answers 1, then blkid finds its
# signature (rc 0) and the volume is refused, never opened.
set -euo pipefail
umask 077

R="${FACTORY_RUNNER_LUKS_TEST_ROOT:-}"
case "$R" in
  "") ;;
  /*) case "$R" in */../*|*/..) echo "<3>event=luks_open result=refused reason=bad_test_root"; exit 3 ;; esac ;;
  *) echo "<3>event=luks_open result=refused reason=bad_test_root"; exit 3 ;;
esac

CRYPTSETUP="$R/usr/sbin/cryptsetup"
BLKID="$R/usr/sbin/blkid"
BLOCKDEV="$R/usr/sbin/blockdev"
MKFS_EXT4="$R/usr/sbin/mkfs.ext4"
MOUNT_BIN="$R/usr/bin/mount"
MOUNTPOINT="$R/usr/bin/mountpoint"
UDEVADM="$R/usr/bin/udevadm"
SECRETS_FETCH="$R/usr/local/libexec/factory-runner/secrets-fetch.sh"

ATTACH_WAIT="${FACTORY_RUNNER_LUKS_TEST_ATTACH_WAIT:-300}"
MAPPER_NAME="factory-runner-state"
MAPPER=/dev/mapper/factory-runner-state
MOUNT=/var/lib/factory-runner
MAPPER_DEV="$R$MAPPER"
MNT="$R$MOUNT"
SENTINEL="$MNT/.luks-mapper"
RUNNER_UID_GID="10001:10001"

# The canonical path guard, byte-identical to plugins/soleur/test/test-helpers.sh
# (fixture-dir-operand-assert.test.sh compares every copy). It refuses an empty, relative,
# root or synthetic-fs path before any write. Every path here is absolute by construction
# (the only variable part is the empty-or-absolute test-root prefix); this proves it at the
# write instead of trusting the construction.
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

log() { printf 'event=luks_open %s\n' "$*"; }
refuse() { printf '<3>event=luks_open result=refused reason=%s\n' "$1"; exit 3; }
retry() { printf '<3>event=luks_open result=failed reason=%s\n' "$1"; exit 1; }
# A failure after this run's luksFormat (CQ-06) is terminal, never a retry: the rerun sees
# _luks_created_now=0, so it refuses an unformatted mapper as existing_container_has_no_filesystem
# or a mounted store without the sentinel as sentinel_absent_on_existing_store. The refusal
# names the real cause instead. On an existing container the same failure really retries.
open_fail() {
  if [ "${_luks_created_now:-0}" -eq 1 ]; then refuse "$1_after_luks_format"; fi
  retry "$1"
}

# FACTORY_RUNNER_VOLUME_ID arrives through the unit's EnvironmentFile=/etc/factory-runner/host.env
# (non-secret; written by bootstrap.sh from the Terraform-templated cloud-init value).
VOLUME_ID="${FACTORY_RUNNER_VOLUME_ID:-}"
[[ "$VOLUME_ID" =~ ^[0-9]{1,20}$ ]] || refuse volume_id_invalid
[[ "$ATTACH_WAIT" =~ ^[0-9]{1,4}$ ]] || refuse attach_wait_invalid
DEV="$R/dev/disk/by-id/scsi-0HC_Volume_${VOLUME_ID}"

_size() { timeout -k 2 10 "$BLOCKDEV" --getsize64 "$DEV" 2>/dev/null || echo 0; }

# --- attach wait (the attachment is created after the server; git-data #10138 shape) -------
_i=0
while [ "$_i" -lt "$ATTACH_WAIT" ]; do
  if [ -e "$DEV" ] && [ "$(_size)" -gt 0 ]; then break; fi
  sleep 1; _i=$((_i + 1))
done
"$UDEVADM" settle --timeout=10 >/dev/null 2>&1 || true
[ -e "$DEV" ] || retry attach_timeout
[ "$(_size)" -gt 0 ] || refuse device_size_zero

KEY=""
_key() {
  if [ -z "$KEY" ]; then
    KEY="$("$SECRETS_FETCH" --print RUNNER_LUKS_KEY)" || retry key_fetch_failed
    [ "${#KEY}" -ge 32 ] || retry key_too_short
  fi
}

# --- the format rule (T9) -------------------------------------------------------------
_luks_created_now=0
if [ ! -e "$MAPPER_DEV" ]; then
  _isluks_rc=0
  "$CRYPTSETUP" isLuks --type luks2 "$DEV" >/dev/null 2>&1 || _isluks_rc=$?
  case "$_isluks_rc" in
    0) : ;;
    1)
      _blk_rc=0
      "$BLKID" -o value -s TYPE "$DEV" >/dev/null 2>&1 || _blk_rc=$?
      # Only rc 2 ("no signature found") authorises a format. rc 0 means SOME signature
      # (a damaged LUKS header, a filesystem, a partition table); anything else means the
      # probe could not read the device. Neither is a blank volume.
      [ "$_blk_rc" -eq 2 ] || refuse "isluks_1_blkid_rc_${_blk_rc}"
      _key
      printf '%s' "$KEY" | "$R"/usr/sbin/cryptsetup luksFormat --batch-mode --type luks2 \
        --cipher aes-xts-plain64 --key-size 512 --key-file=- "$DEV" || retry luks_format_failed
      _luks_created_now=1
      log "result=formatted"
      ;;
    *) refuse "isluks_rc_${_isluks_rc}" ;;
  esac
  _key
  printf '%s' "$KEY" | "$R"/usr/sbin/cryptsetup luksOpen --key-file=- "$DEV" "$MAPPER_NAME" \
    || open_fail luks_open_failed
fi
KEY=""
[ -e "$MAPPER_DEV" ] || open_fail mapper_absent_after_open

# --- the mkfs rule (_luks_created_now) --------------------------------------------------
_fs_rc=0
_fs_type="$("$BLKID" -o value -s TYPE "$MAPPER_DEV" 2>/dev/null)" || _fs_rc=$?
case "$_fs_rc" in
  0) [ "$_fs_type" = "ext4" ] || refuse "mapper_fs_${_fs_type:-unknown}" ;;
  2)
    [ "$_luks_created_now" -eq 1 ] || refuse existing_container_has_no_filesystem
    # Terminal, not retryable (CQ-02): the container now exists, so the next run sees
    # _luks_created_now=0 and the mkfs rule refuses it as existing_container_has_no_filesystem.
    # A retry label would promise a recovery the format guard (T9) forbids; the store must be
    # re-born by the operator (Volume lifecycle), so the refusal names why it happened.
    "$MKFS_EXT4" -q -O project "$MAPPER_DEV" || refuse mkfs_failed_after_luks_format
    ;;
  *) refuse "mapper_blkid_rc_${_fs_rc}" ;;
esac

# --- mount (fatal, never a fallback to anything but the mapper) ------------------------
if ! "$MOUNTPOINT" -q "$MNT"; then
  # Each write names its failure (CQ-06r): a bare `set -e` exit 1 would print no luks_open row,
  # and after this run's luksFormat the restart would then refuse with a misleading reason.
  if [ ! -d "$MNT" ]; then
    mkdir -p "$MNT" || open_fail mountpoint_mkdir_failed
  fi
  # Unmounted mountpoint: root-owned, mode 0000, so it can never receive a database.
  chown 0:0 "$MNT" || open_fail mountpoint_chown_failed
  chmod 0000 "$MNT" || open_fail mountpoint_chmod_failed
  "$MOUNT_BIN" -o nodev,nosuid,noexec "$MAPPER_DEV" "$MNT" || open_fail mount_failed
fi
"$MOUNTPOINT" -q "$MNT" || open_fail not_mounted_after_mount

# --- the sentinel rule ------------------------------------------------------------------
if [ "$_luks_created_now" -eq 1 ]; then
  # Only reached with _luks_created_now=1, so each open_fail below refuses <reason>_after_luks_format.
  chown "$RUNNER_UID_GID" "$MNT" || open_fail store_chown_failed
  chmod 0700 "$MNT" || open_fail store_chmod_failed
  assert_fixture_dir "$SENTINEL"
  : > "$SENTINEL" || open_fail sentinel_write_failed
  chmod 0444 "$SENTINEL" || open_fail sentinel_chmod_failed
  log "result=created sentinel=written"
fi
[ -f "$SENTINEL" ] || refuse sentinel_absent_on_existing_store
log "result=mounted created_now=${_luks_created_now}"
