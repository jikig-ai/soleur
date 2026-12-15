#!/bin/bash
# (#8210) Reopen the git-data LUKS mapper on EVERY boot.
#
# WHY THIS EXISTS. The birth heredoc (cloud-init runcmd, STAGE=luks_open) runs ONCE per
# instance and the fstab line it appends is `nofail`, so every later boot waited on a mapper
# nothing opened, timed out, and continued with the encrypted store absent and no signal.
# ADR-115 recorded that as a normative blocker; this script is the reboot-safe equivalent of
# the crypttab/keyscript it named. ADR-198 forbids baking the passphrase, so the key arrives
# at boot through `doppler run --only-secrets GIT_DATA_LUKS_KEY --no-fallback` on the unit's
# ExecStart (git-data-luks-reopen.service), never from the root disk.
#
# SHAPE. Straight-line, bash (dash has no pipefail), `set -euo pipefail`, NO traps and NO
# fatal emits: reporting belongs to the OnFailure= reporter unit, which reads the phase file
# this script maintains. Every external command is called by BARE name so a scratch PATH can
# intercept it (git-data-luks-reopen.test.sh). It NEVER formats, never runs mkfs, and never
# calls mount(8): under PrivateTmp=yes the unit has its own mount namespace, so the mount is
# delegated to PID 1 via the fstab-generated .mount unit (measured on systemd 255: a mount(8)
# inside the unit is invisible to the host; a PID-1 mount propagates back in).
#
# PHASE TABLE (the tag the reporter emits as action=<phase> when this script dies there):
#   config          GIT_DATA_LUKS_DEV / GIT_DATA_DOPPLER_CONFIG present and well-shaped
#   key             GIT_DATA_LUKS_KEY injected (never an unencrypted fallback)
#   device          the pinned by-id device answers blockdev within DEVICE_WAIT seconds
#   header          cryptsetup isLuks rc 0 (any other rc refuses; rc is not a blankness verdict, #7240)
#   target          exactly one fstab entry names the mapper (cutover-agnostic: #8211 repoints it).
#                   An fstab read only, so it runs before the open: the decision row can name it.
#   keyward-unlock  (B-2) the mapper is closed: ask keyward first (see THE DUAL PATH below)
#   open            re-read the mapper; luksOpen from Doppler if it is still closed (ACTION=reopened)
#   emit-fallback   (B-2, D-1) the paging luks_reopen_fallback row, sent at the decision point so a
#                   later failure and its restart cannot lose it; its rc is checked only after
#                   identity-mount.
#   identity        the mapper's backing device is the pin (a stale pin after a volume swap must not pass)
#   mount           PID-1 mount via `systemctl start <target>.mount` if not mounted (ACTION=mounted)
#   identity-mount  findmnt SOURCE of the target is the mapper (mountedness is not identity)
#   emit            (D-1) the store is open AND mounted: the deferred fallback rc check, then the
#                   luks_reopen_ok row of a run that opened the mapper. rc 0/1 pass; 2/126/127
#                   refuse (exit 3), so a structural emit exit always follows the mount.
#   emit-mounted    the preopened run's mount row (ACTION=mounted), unlock_path=preopened
# Rows: luks_reopen_ok (info, "mounted") for unlock_path=keyward (reason opened|already_open|
# late_open), for exit 19 (unlock_path=doppler reason=local_not_enrolled) and for the preopened
# mount; luks_reopen_fallback (error) for every other keyward outcome. ACTION=noop is silent.
# Failures are never emitted here: the OnFailure= reporter ships them (luks_reopen fatal).
#
# THE DUAL PATH (B-2, ADR-341 phase 1). When the mapper is closed and /usr/local/bin/keyward-host
# is executable AND matches KEYWARD_HOST_SHA256 (the pin rendered into the env file; P3 holds on
# every boot), it runs `keyward-host unlock` under `env -i` (D1: the unit's environment carries
# DOPPLER_TOKEN; the binary reads no variable, and cryptsetup inherits its env) inside
# `timeout -k 5 130` with --deadline 60s (T6/A2: at most 60 + OpenGrace 60 = 120 s). Any non-zero
# exit or signal re-reads the mapper first (a late open is not a failure), then opens from
# Doppler. class/reason come only from a strict class line; anything else is class=unparsed.
#
# TEST SEAMS. RUNDIR and DEVICE_WAIT are env-overridable so the suite can run this against a
# scratch dir with a 1 s device fixture. Production sets neither (the suite REDs on a unit that
# does). No literal of the form "doppler run" followed by "--project soleur" may appear in this
# file: git-data-luks.test.sh's config-scope census is not line-anchored.
set -euo pipefail
# (#7797) xtrace would print the Doppler-injected passphrase; refuse before anything reads it.
case "$-" in
  *x*)
    if [ -n "${GIT_DATA_LUKS_KEY:+x}" ]; then
      printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
      exit 78
    fi
    ;;
esac

RUNDIR="${GIT_DATA_REOPEN_RUNDIR:-/run/git-data-luks-reopen}"
DEVICE_WAIT="${GIT_DATA_REOPEN_DEVICE_WAIT:-30}"
# THE SEAM IS AN OPERAND, SO IT IS ASSERTED BEFORE ANYTHING INTERPOLATES IT. Every write below
# is `"$RUNDIR/<name>"`, which for an EMPTY or relative RUNDIR resolves to `/action` or to a
# path under the CWD — a root-filesystem write, as root, on a host whose whole job is holding
# user source. The default is absolute, but a default is not a guarantee: the seam exists so a
# test can redirect it, and the same lever is what a mistake or an injected environment would
# pull. `readonly` afterwards so nothing below can reintroduce the degenerate case.
# (Shape mirrors the repo's canonical assert_fixture_dir; caught by plugins/soleur/test/
# fixture-relative-assert.test.sh, whose P1b rule is exactly "an operand that is neither
# provably absolute nor guarded".)
case "$RUNDIR" in
  "")            printf '[FATAL] GIT_DATA_REOPEN_RUNDIR is EMPTY; refusing to write to /\n' >&2; exit 2 ;;
  */../*|*/..)   printf '[FATAL] run dir %s contains ..; refusing\n' "$RUNDIR" >&2; exit 2 ;;
  /|//|/.)       printf '[FATAL] run dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
  /proc/*|/sys/*|/dev/*) printf '[FATAL] run dir %s is a synthetic-fs path; refusing\n' "$RUNDIR" >&2; exit 2 ;;
  /*)            : ;;
  *)             printf '[FATAL] run dir %s is RELATIVE; refusing\n' "$RUNDIR" >&2; exit 2 ;;
esac
readonly RUNDIR
case "$DEVICE_WAIT" in
  ''|*[!0-9]*) printf '[FATAL] device wait %s is not a positive integer; refusing\n' "$DEVICE_WAIT" >&2; exit 2 ;;
esac
readonly DEVICE_WAIT
# (B-2) Seams, like RUNDIR above; production sets neither.
KW_BIN="${GIT_DATA_REOPEN_KEYWARD_BIN:-/usr/local/bin/keyward-host}"
ID_FILE="${GIT_DATA_REOPEN_INSTANCE_ID:-/var/lib/cloud/data/instance-id}"
MAPPER_NAME=git-data
MAPPER="/dev/mapper/$MAPPER_NAME"
UNIT=git-data-luks-reopen.service
LOG="$RUNDIR/log"

# `${VAR:?}` AT EVERY USE, not only the case-guard above. Two reasons, and the second is why it
# is not redundant: an empty operand here writes to `/` as root, and the P1b scanner
# (plugins/soleur/test/lib/fixture-scan.py) reads `readonly` as a re-binding, so a guard above it
# does not cover a use below it. The parameter expansion aborts at the use site regardless.
mkdir -p "${RUNDIR:?run dir unset}"
: > "${LOG:?log path unset}"
# Written BEFORE each phase runs, so the tag names the phase that was executing when the
# script died — including on SIGTERM, which runs no trap.
phase() { printf 'action=%s\n' "$1" > "${RUNDIR:?}/action"; }
# To the log (what the reporter ships) AND stderr (the journal — the only trace left when both
# of the reporter's arms are down).
die() { printf '%s\n' "$1" >> "${LOG:?}"; printf '%s\n' "$1" >&2; exit 1; }
ACTION=noop

phase config
[[ "${GIT_DATA_LUKS_DEV:-}" =~ ^/dev/disk/by-id/scsi-0HC_Volume_[0-9]+$ ]] \
  || die "GIT_DATA_LUKS_DEV is unset or not a by-id volume path"
[[ "${GIT_DATA_DOPPLER_CONFIG:-}" =~ ^[a-z0-9_]+$ ]] \
  || die "GIT_DATA_DOPPLER_CONFIG is unset or not a config name"
DEV="$GIT_DATA_LUKS_DEV"

phase key
[ -n "${GIT_DATA_LUKS_KEY:-}" ] || die "GIT_DATA_LUKS_KEY is empty: the passphrase was not injected"

phase device
_i=0
while :; do
  _sz=$(blockdev --getsize64 "$DEV" 2>>"$LOG" || true)
  if [[ "$_sz" =~ ^[0-9]+$ ]] && [ "$_sz" -gt 0 ]; then break; fi
  _i=$((_i + 1))
  [ "$_i" -lt "$DEVICE_WAIT" ] || die "device $DEV absent after ${DEVICE_WAIT}s"
  sleep 1
done

phase header
_rc=0
cryptsetup isLuks "$DEV" 2>>"$LOG" || _rc=$?
[ "$_rc" -eq 0 ] || die "cryptsetup isLuks $DEV rc=$_rc: refusing to open a device that is not a LUKS header"

phase target
# findmnt exits 1 on no match, so the `|| true` is what lets the count below decide.
_targets=$(findmnt --fstab -n -S "$MAPPER" -o TARGET 2>>"$LOG" || true)
[ "$(printf '%s\n' "$_targets" | grep -c .)" -eq 1 ] \
  || die "fstab names $MAPPER $(printf '%s\n' "$_targets" | grep -c .) times, expected exactly one"
TARGET="$_targets"
# ONE NAME, NOT ANY NAME (#8211). TARGET is read out of /etc/fstab and then handed to PID 1 as a
# unit to start, so without this the decrypted store follows whatever a garbled append put in that
# field. Since #8211 the mapper is born at /mnt/git-data, the path every store script acts on; the
# pre-#8211 /mnt/git-data-luks is refused like any other name, reported as action=target rather
# than mounted somewhere nobody is looking.
case "$TARGET" in
  /mnt/git-data) : ;;
  *) die "fstab points $MAPPER at '$TARGET', not /mnt/git-data" ;;
esac

phase keyward-unlock
# One row's worth of facts, filled in below and emitted once (phase emit-fallback or emit).
KW_LABEL="${KEYWARD_LABEL:-}"
KW_RAN=0; KW_RC=""; KW_CLASS=""; KW_REASON=""; UNLOCK_MS=0; UNLOCK_PATH=preopened; REASON=""
SERVER_ID="$(head -c 32 "$ID_FILE" 2>/dev/null | tr -d '[:space:]' || true)"
[[ "$SERVER_ID" =~ ^[0-9]{1,20}$ ]] || SERVER_ID=unknown
SWAP=unknown
if _sw="$(swapon --show=NAME --noheadings 2>/dev/null)"; then
  if [ -n "$_sw" ]; then SWAP=present; else SWAP=absent; fi
fi
_st=0
cryptsetup status "$MAPPER_NAME" >/dev/null 2>>"$LOG" || _st=$?
if [ "$_st" -eq 4 ]; then
  _sha="$(sha256sum "$KW_BIN" 2>/dev/null | cut -d' ' -f1 || true)"
  if [ ! -x "$KW_BIN" ]; then
    KW_CLASS=wrapper; KW_REASON=binary_absent
  elif [ -z "$_sha" ] || [ "$_sha" != "${KEYWARD_HOST_SHA256:-}" ]; then
    KW_CLASS=wrapper; KW_REASON=binary_mismatch
  elif [[ ! "$KW_LABEL" =~ ^[a-z][a-z0-9-]{0,30}$ ]]; then
    KW_CLASS=wrapper; KW_REASON=label_invalid
  else
    KW_RAN=1; KW_RC=0
    _t0=$(date +%s%3N)
    /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/nonexistent /usr/bin/timeout -k 5 130 "$KW_BIN" unlock --label "$KW_LABEL" --device "$DEV" --name "$MAPPER_NAME" --deadline 60s </dev/null >"${RUNDIR:?}/keyward.out" 2>"${RUNDIR:?}/keyward.err" || KW_RC=$?
    _t1=$(date +%s%3N)
    UNLOCK_MS=$((_t1 - _t0))
    if [ "$KW_RC" -eq 0 ]; then
      KW_CLASS=ok
      KW_REASON="$(sed -nE 's/^keyward-host: class=ok reason=(opened|already_open)( .*|$)/\1/p' "${RUNDIR:?}/keyward.out" | tail -n 1 || true)"
      [ -n "$KW_REASON" ] || KW_REASON=opened
    else
      # On a non-zero exit the outcome is the LAST non-warn class line; warn lines may precede
      # and follow it, and a Go panic or timeout's kill leaves none.
      _line="$(grep -E '^keyward-host: class=[a-z_]+ reason=[a-z0-9_]+' "${RUNDIR:?}/keyward.err" 2>/dev/null | grep -v '^keyward-host: class=warn ' | tail -n 1 || true)"
      KW_CLASS="$(printf '%s' "$_line" | sed -nE 's/^keyward-host: class=([a-z_]+) .*/\1/p')"
      KW_REASON="$(printf '%s' "$_line" | sed -nE 's/^keyward-host: class=[a-z_]+ reason=([a-z0-9_]+).*/\1/p')"
      [ -n "$KW_CLASS" ] || { KW_CLASS=unparsed; KW_REASON=no_class_line; }
    fi
  fi
elif [ "$_st" -ne 0 ]; then
  die "cryptsetup status $MAPPER_NAME rc=$_st"
fi

phase open
_st=0
_status=$(cryptsetup status "$MAPPER_NAME" 2>>"$LOG") || _st=$?
if [ "$_st" -eq 0 ]; then
  # Active now. Keyward opened it (exit 0), or opened it late (a non-zero exit, but the open
  # landed: info, non-paging, the class kept as a tag) — or it was open before this run.
  if [ "$KW_RAN" -eq 1 ]; then
    ACTION=reopened; UNLOCK_PATH=keyward
    if [ "$KW_RC" -eq 0 ]; then REASON="$KW_REASON"; else REASON=late_open; fi
  fi
elif [ "$_st" -eq 4 ]; then
  [ "$KW_CLASS" != ok ] || { KW_CLASS=unparsed; KW_REASON=exit0_mapper_closed; }
  _lo=0
  printf '%s' "$GIT_DATA_LUKS_KEY" | cryptsetup luksOpen --key-file - "$DEV" "$MAPPER_NAME" 2>>"$LOG" || _lo=$?
  # The LAST log line carries keyward's class: the reporter ships a 180-byte tail.
  [ "$_lo" -eq 0 ] || die "cryptsetup luksOpen failed (wrong passphrase after a mis-rotation, or a damaged header); doppler luksOpen rc=$_lo after keyward class=$KW_CLASS reason=$KW_REASON rc=${KW_RC:-none}"
  ACTION=reopened; UNLOCK_PATH=doppler
  _status=$(cryptsetup status "$MAPPER_NAME" 2>>"$LOG") || die "mapper not active after luksOpen"
else
  die "cryptsetup status $MAPPER_NAME rc=$_st"
fi

# The emitter's contract: 0 delivered, 1 transient (a POST failed), 2 structural (no curl / no
# DSN); 126/127 are the shell's "not executable" / "not found". Only the first two are tolerated.
# The refusal exits 3, NOT 1: the unit's RestartPreventExitStatus=3 makes that attempt terminal,
# because a retry would find the store open, take the silent preopened branch and erase the
# fault (review). The runbook's emit row says so.
emit_rc_check() {
  case "$1" in
    0|1) : ;;
    *) printf '%s\n' "git-data-emit rc=$1 after a successful reopen: a structural emitter fault, not a transient POST failure — every later failure on this host would be silent" >> "${LOG:?}"; exit 3 ;;
  esac
}
_restarts=$(systemctl show --value -p NRestarts "$UNIT" 2>/dev/null || echo unknown)
TAGS=("action=reopened" "target=$TARGET" "restarts=${_restarts:-unknown}" "label=${KW_LABEL:-unset}" "server_id=$SERVER_ID" "unlock_ms=$UNLOCK_MS" "swap=$SWAP")
WARN=()
[ "$SWAP" != present ] || WARN=("kw_warn=1")
# The luks_reopen_ok tags this run owes after identity-mount; none on a reopen means fallback.
OK=(); _erc_early=0
if [ "$ACTION" = reopened ]; then
  if [ "$UNLOCK_PATH" = keyward ]; then
    OK=("unlock_path=keyward" "reason=$REASON")
    [ "$REASON" != late_open ] || OK+=("class=$KW_CLASS")
  elif [ "${KW_RC:-}" = 19 ]; then
    # Exit 19: this host never enrolled. Info, so every boot has its row; on prd it also warns
    # (DP-D5): after B-2 a prd exit 19 means a failed birth enroll or an unpaired replace.
    OK=("unlock_path=doppler" "reason=local_not_enrolled")
    [ "$KW_LABEL" != prd ] || WARN=("kw_warn=1")
  fi
fi

phase emit-fallback
if [ "$ACTION" = reopened ] && [ "${#OK[@]}" -eq 0 ]; then
  git-data-emit "git-data LUKS opened via Doppler after keyward class=$KW_CLASS reason=$KW_REASON" luks_reopen_fallback error "" \
    "${TAGS[@]}" "unlock_path=doppler" "fallback_class=$KW_CLASS" "fallback_reason=$KW_REASON" "kw_rc=${KW_RC:-none}" "${WARN[@]}" || _erc_early=$?
fi

phase identity
_backing=$(printf '%s\n' "$_status" | awk '/^[[:space:]]*device:/{print $2; exit}')
[ -n "$_backing" ] || die "cryptsetup status reports no backing device"
# Each realpath captured and REQUIRED non-empty before the comparison: `$(...)` inside `[` is
# not errexit-checked, so two failing realpaths (a volume detached between the device and
# identity phases) compared "" to "" and PASSED (review).
_rb=$(realpath "$_backing" 2>>"$LOG") || die "realpath $_backing failed: the backing device vanished between phases"
_rd=$(realpath "$DEV" 2>>"$LOG") || die "realpath $DEV failed: the pinned device vanished between phases"
[ -n "$_rb" ] && [ -n "$_rd" ] || die "realpath returned an empty path for the backing device or the pin"
[ "$_rb" = "$_rd" ] \
  || die "mapper $MAPPER is backed by $_backing, not the pinned $DEV"

phase mount
if ! mountpoint -q "$TARGET"; then
  _munit=$(systemd-escape -p --suffix=mount "$TARGET")
  systemctl daemon-reload 2>>"$LOG" || true
  if ! systemctl start "$_munit" 2>>"$LOG"; then
    journalctl -u "$_munit" -n 20 --no-pager -o cat >>"${LOG:?}" 2>&1 || true
    die "systemctl start $_munit failed"
  fi
  [ "$ACTION" = reopened ] || ACTION=mounted
fi

phase identity-mount
_src=$(findmnt -n -o SOURCE "$TARGET" 2>>"$LOG" || true)
[ "$_src" = "$MAPPER" ] || die "$TARGET is mounted from '${_src:-nothing}', not $MAPPER"

phase emit
emit_rc_check "$_erc_early"
if [ "${#OK[@]}" -gt 0 ]; then
  _erc=0
  git-data-emit "git-data LUKS mapper reopened at boot" luks_reopen_ok info "" "${TAGS[@]}" "${OK[@]}" "${WARN[@]}" || _erc=$?
  emit_rc_check "$_erc"
fi

# THE PREOPENED MOUNT ROW. The mapper was open before this run (a restart after a post-decision
# failure, or a hand-mounted store) and this run mounted it. Best-effort for a transient, loud
# for a structural fault, exactly like the rows above.
phase emit-mounted
if [ "$ACTION" = mounted ]; then
  _erc=0
  git-data-emit "git-data LUKS mapper reopened at boot" luks_reopen_ok info "" \
    "action=mounted" "target=$TARGET" "restarts=${_restarts:-unknown}" "label=${KW_LABEL:-unset}" \
    "server_id=$SERVER_ID" "unlock_path=preopened" "swap=$SWAP" "${WARN[@]}" || _erc=$?
  emit_rc_check "$_erc"
fi
# Both files go on success so a later same-boot failure inside `doppler run` cannot ship a
# stale phase tag through the reporter.
rm -f "$RUNDIR/action" "$LOG" "$RUNDIR/keyward.out" "$RUNDIR/keyward.err"
