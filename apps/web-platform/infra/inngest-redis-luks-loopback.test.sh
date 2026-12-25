#!/usr/bin/env bash
#
# REAL-DEVICE evidence for the #7695 LUKS apparatus on the inngest Redis AOF store.
#
# Sibling of inngest-redis-luks.test.sh, which carries the STRUCTURAL tier and runs everywhere.
# This file is the behavioural half: it builds a real loopback device, runs the REAL extracted
# cloud-init LUKS stage against it, and drives the unpointed blkid arms and the pointer arms plus a SECOND SIMULATED BOOT
# through the REAL reopen script. Precedent: workspaces-luks-loopback.test.sh.
#
# IT LIVES IN ITS OWN FILE BECAUSE IT NEEDS ROOT. It is invoked as `sudo bash` inside a multi-line
# `run: |` block in infra-validation.yml, which makes it invisible to run-registered-suites.sh's
# single-line derivation — and it must STAY invisible: it exits 2 unprivileged, so deriving it
# would turn a mandated ship gate permanently RED for any operator without passwordless sudo.
# That is the same trade-off workspaces-luks-loopback.test.sh records, tracked in #7076, and it is
# why the structural arms are in the sibling rather than here.
#
# NO SILENT SKIP. If losetup/cryptsetup/mkfs.ext4/mount are unavailable, or the run lacks the
# privileges to use them, this suite exits NON-ZERO with the literal token LOOPBACK_UNAVAILABLE.
# A conditional self-skip is indistinguishable from a suite that greened wrongly.
#
# WHAT THE HARNESS REBINDS, AND WHAT IT DOES NOT. The stage is extracted VERBATIM, rendered with
# Terraform's two real escapes and nothing else, and then these ENVIRONMENT CONSTANTS are rebound:
# the by-id PREFIX (onto a per-arm directory of real symlinks to loop devices), the volume id and the
# rendered Doppler config, the mount point, the fstab path, the env file, the detail log, and the phone-home binary. Each
# substitution asserts it actually landed. Nothing in the DECISION path is touched — the pointer
# resolution, the blkid probes, the arms, the rc checks, the traps, the fstab rewrite and the
# positive controls all run as written against real dm-crypt and real sysfs. The one exception is
# declared at run_arm: the wait bound defaults to 2 rather than 300 (#10217 moved the literal
# 30 -> 300), and the STRUCTURAL sibling separately pins that the SOURCE bound is 300 — a harness
# that shortened the bound without that pin would be testing a budget it had itself invented.
# `udevadm` and `sleep` join `logger` as RECORDER stubs on PATH (each records argv, sleep also
# delegates to the real binary so the waits still cost real seconds) — that is what makes the
# "exactly one post-loop settle" / "zero sleeps at bound 0" arms measurable.
#
# Harness conventions (this repo's own post-mortems — load-bearing):
#   - NEVER pipe into an assertion predicate. Under `set -o pipefail` an early `grep -q` match
#     SIGPIPEs the producer (141) and a NEGATIVE assertion then fails OPEN.
#   - Every setup command is rc-checked. A harness that fails to SET UP must ABORT, never continue
#     into a confident wrong verdict about the SUT.
#   - mktemp for every path; the dm name is fixed by the SUT, so a concurrent run is REFUSED
#     rather than raced.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLOUD_INIT="$SCRIPT_DIR/cloud-init-inngest.yml"
REDIS_BOOTSTRAP="$SCRIPT_DIR/inngest-redis-bootstrap.sh"

pass=0
fail=0
executed=0
ok() { pass=$((pass + 1)); executed=$((executed + 1)); printf 'ok   - %s\n' "$1"; }
no() { fail=$((fail + 1)); executed=$((executed + 1)); printf 'FAIL - %s\n' "$1"; }

# INSTRUMENT SELF-TEST — drive both counters once each and refuse to continue unless both moved.
_p0=$pass; _f0=$fail
ok "instrument self-test (expected)" >/dev/null
no "instrument self-test (expected)" >/dev/null
if [ "$pass" -ne $((_p0 + 1)) ] || [ "$fail" -ne $((_f0 + 1)) ]; then
  echo "FATAL: instrument self-test did not move both counters" >&2; exit 2
fi
pass=$_p0; fail=$_f0; executed=0

unavailable() {
  echo "LOOPBACK_UNAVAILABLE: $*" >&2
  echo "inngest-redis-luks-loopback: LOOPBACK_UNAVAILABLE — real-device evidence was NOT collected." >&2
  echo "This is a FAILURE, not a skip: run as root on a host with losetup + cryptsetup +" >&2
  echo "mkfs.ext4 + a dm-crypt-capable kernel (GitHub-hosted ubuntu runners qualify, via sudo)." >&2
  # The anti-vacuity floor must be reachable on EVERY early exit, not only at the tail:
  # an unavailable run measured nothing, and a floor that cannot see that is decorative.
  # (This is also what lets the vacuity-guard mutation battery score the floor FIRES on a
  # non-sudo host — the neutered mutant exits here and the sentinel still prints.)
  printf 'FAIL - ANTI-VACUITY: only %s assertions ran, floor is 136. The suite exited before executing.\n' "$executed" >&2
  exit 2
}

for f in "$CLOUD_INIT" "$REDIS_BOOTSTRAP"; do
  [ -f "$f" ] || unavailable "required file not found: $f"
done

# The canonical P1b guard (#7810): the one shape plugins/soleur/test/lib/fixture-scan.py accepts as
# proof that a write's operand is absolute. Duplicated per file by the repo's own convention.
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

# ═══ TIER 2 — behavioural, on a real loopback device ═════════════════════════════

if [ "$(id -u)" -ne 0 ]; then
  if command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
    exec sudo -n bash "${BASH_SOURCE[0]}" "$@"
  fi
  unavailable "not running as root and passwordless sudo is unavailable"
fi
# mkswap is in this list because `new_loop swap` calls it (the ARM4 unhandled-signature
# fixture); it was absent, so a host without it produced `unavailable` from the middle of the run
# instead of from the preflight, where an infra gap belongs.
for b in losetup cryptsetup mkfs.ext4 mkswap mount umount findmnt mountpoint truncate; do
  command -v "$b" >/dev/null 2>&1 || unavailable "required binary '$b' not found on PATH"
done
for b in /usr/sbin/blkid /usr/sbin/blockdev /usr/bin/timeout; do
  [ -x "$b" ] || unavailable "required binary '$b' not found (the stage calls it by ABSOLUTE path)"
done

export TMPDIR="${TMPDIR:-/var/tmp}"
TMPROOT="$(mktemp -d -t inngest-luks.XXXXXXXX)" || unavailable "mktemp -d failed"
CLEAN_MOUNTS=(); CLEAN_MAPPERS=(); CLEAN_LOOPS=()
teardown() {
  local i _u
  for ((i = ${#CLEAN_MOUNTS[@]} - 1; i >= 0; i--)); do
    _u=0
    while [ "$_u" -lt 8 ] && mountpoint -q "${CLEAN_MOUNTS[$i]}" 2>/dev/null; do
      umount "${CLEAN_MOUNTS[$i]}" >/dev/null 2>&1 || umount -l "${CLEAN_MOUNTS[$i]}" >/dev/null 2>&1 || break
      _u=$((_u + 1))
    done
  done
  for ((i = ${#CLEAN_MAPPERS[@]} - 1; i >= 0; i--)); do
    cryptsetup status "${CLEAN_MAPPERS[$i]}" >/dev/null 2>&1 && cryptsetup close "${CLEAN_MAPPERS[$i]}" >/dev/null 2>&1
  done
  for ((i = ${#CLEAN_LOOPS[@]} - 1; i >= 0; i--)); do losetup -d "${CLEAN_LOOPS[$i]}" >/dev/null 2>&1; done
  rm -rf "$TMPROOT" >/dev/null 2>&1
  return 0
}
trap teardown EXIT

# The mapper NAME is fixed in the SUT (`inngest-redis`), so a concurrent run on the same box would
# collide. Refuse rather than race — a suite that silently reuses another run's mapper is reporting on
# a device it did not build. `inngest-insp` is this suite's own inspection name (PTR4), never the SUT's.
for _dm in inngest-redis inngest-insp; do
  if cryptsetup status "$_dm" >/dev/null 2>&1; then
    unavailable "device-mapper name '$_dm' is already in use (another run, or a real host)"
  fi
  CLEAN_MAPPERS+=("$_dm")
done

# ── Extract + render the REAL stage ─────────────────────────────────────────────
# Terraform's template unescape is EXACTLY two transforms — `$${` -> `${` and `%%{` -> `%{` — and
# nothing else; a doubled dollar not followed by a brace stays doubled. This render performs those
# two and no third (#6894: the BOOT2 render below used a global doubled-dollar-to-dollar sed, so it
# graded a reopen script that was never delivered while the delivered one failed to parse). The
# template variables are substituted with fixed ids, and the by-id PREFIX is rebound to a per-arm
# directory of REAL symlinks onto loop devices — the same alias-to-device indirection production
# mounts through, where the previous revision rebound the device path to the loop device directly.
# The rendered Doppler config is a parameter (8th): the unpointed format arm formats ONLY for a `rehearsal_*`
# config (#9786 D6, an allowlist) and refuses every other value, so the arms that must format render a
# `rehearsal_*` config (the default) and the arms that must refuse render `prd` or another value.
render_stage() {
  local byid="$1" mnt="$2" fstab="$3" detail="$4" phone="$5" waitbound="${6:-300}" out="$7" cfg="${8:-rehearsal_loopback}"
  # P1b relative-operand rule (#7810): the `> "$out"` below TRUNCATES whatever the 7th positional
  # names, and this function cannot see its root. Callers pass "$TMPROOT/...", but that is a fact
  # about the callers; a bare filename would truncate a file in the CWD instead.
  assert_fixture_dir "$out"
  # NOTE: no heredoc opener in the needle — a literal one here opens a span in guard-vacuity-floor's
  # heredoc-blanker and hides this suite's own tail floor (it did exactly that before #10228).
  awk '/doppler run --project soleur-inngest --config \${inngest_doppler_config\} .*-- bash -s.*LUKSEOF./{f=1;next} /^    LUKSEOF$/{f=0} f' "$CLOUD_INIT" \
    | sed -e 's/\$\${/${/g' -e 's/%%{/%{/g' \
          -e "s|\${inngest_luks_volume_id}|${LUKS_ID}|g" \
          -e "s|\${inngest_doppler_config}|${cfg}|g" \
          -e "s|^    BYID=/dev/disk/by-id/scsi-0HC_Volume_\$|    BYID=${byid}/scsi-0HC_Volume_|" \
          -e "s|/mnt/data|${mnt}|g" \
          -e "s|/etc/fstab|${fstab}|g" \
          -e "s|/etc/default/inngest-luks|${TMPROOT}/inngest-luks.env|g" \
          -e "s|/run/inngest-luks-stage.log|${detail}|g" \
          -e "s|/usr/local/bin/inngest-boot-phone-home.sh|${phone}|g" \
          -e "s|\\[ \"\\\$_i\" -lt 300 \\]|[ \"\$_i\" -lt ${waitbound} ]|" \
          -e 's|/usr/bin/udevadm|udevadm|g' \
    > "$out"   # operand guarded by assert_fixture_dir above (P1b, #7810)
  # EVERY substitution is asserted. A sed that matched nothing exits 0, so an un-rendered
  # placeholder would otherwise sail through and the case would measure the wrong device.
  local bad=""
  grep -qF 'inngest_volume_id' "$out" && bad="${bad} volume_id"
  grep -qF 'inngest_luks_volume_id' "$out" && bad="${bad} luks_volume_id"
  grep -qF 'inngest_doppler_config' "$out" && bad="${bad} doppler_config"
  grep -qF '$${' "$out" && bad="${bad} tf-escape"
  grep -qF "BYID=${byid}/scsi-0HC_Volume_" "$out" || bad="${bad} byid-rebind"
  grep -qF '/dev/disk/by-id/' "$out" && bad="${bad} byid-still-real"
  grep -qF "${mnt}" "$out" || bad="${bad} mount-rebind"
  # This runs as ROOT on the CI runner: a surviving /etc/default path would write the runner's own.
  grep -qF '/etc/default/' "$out" && bad="${bad} etc-default-still-real"
  grep -qF -- "-lt ${waitbound} ]" "$out" || bad="${bad} waitbound-rebind"
  grep -qF '/usr/bin/udevadm' "$out" && bad="${bad} udevadm-still-absolute"
  [ -z "$bad" ] || unavailable "stage render left unsubstituted tokens or missed a rebind:${bad}"
}

PHONE="$TMPROOT/phone-home.sh"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/phone.log"\n' "$TMPROOT" > "$PHONE"
chmod 0755 "$PHONE"
# `logger` may be absent in a container; stub it on PATH so the stage's emitters do not turn a
# missing syslog client into a case failure. It is stubbed to a RECORDER, not a no-op, so the
# emitted markers remain assertable.
mkdir -p "$TMPROOT/bin"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/logger.log"\nexit 0\n' "$TMPROOT" > "$TMPROOT/bin/logger"
chmod 0755 "$TMPROOT/bin/logger"
# `udevadm` RECORDER (#10217): the wait's single post-loop `udevadm settle --timeout=10` is a
# contract row — a per-pass settle would record once per pass. Recorded, never delegated: the
# settle's only semantic (drain the udev queue) is meaningless for pre-attached loop devices, and
# a container may not have the binary at all.
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/udevadm.log"\nexit 0\n' "$TMPROOT" > "$TMPROOT/bin/udevadm"
chmod 0755 "$TMPROOT/bin/udevadm"
# `systemctl` RECORDER (#10217 self-heal; Ref #13777 TOCTOU race hook): ensure_mount calls
# `systemctl daemon-reload` after the fstab install so the fstab generator re-reads the line THIS
# boot. Under a container real systemctl fails; recorded here, plus optional INNGEST_TEST_SYSTEMCTL_HOOK
# invoked strictly on daemon-reload (stamping .fired only after hook exit 0) so SH7/SH8/SH10 can
# inject deterministic kernel mounts inside the daemon-reload -> mount "$2" TOCTOU window.
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/systemctl.log"\nif [ "${1:-}" = "daemon-reload" ] && [ -n "${INNGEST_TEST_SYSTEMCTL_HOOK:-}" ] && [ -x "${INNGEST_TEST_SYSTEMCTL_HOOK}" ]; then\n  "${INNGEST_TEST_SYSTEMCTL_HOOK}" || exit $?\n  : > "${INNGEST_TEST_SYSTEMCTL_HOOK}.fired"\nfi\nexit 0\n' "$TMPROOT" > "$TMPROOT/bin/systemctl"
chmod 0755 "$TMPROOT/bin/systemctl"
# `sleep` DELEGATING RECORDER: the counted `sleep 1` passes are the wait's clock — the bound-0 arm
# asserts ZERO sleeps ran. It delegates to the real binary (captured BEFORE the PATH prepend) so
# every other arm's timing is unchanged.
_REAL_SLEEP="$(command -v sleep)"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/sleep.log"\nexec %s "$@"\n' "$TMPROOT" "$_REAL_SLEEP" > "$TMPROOT/bin/sleep"
chmod 0755 "$TMPROOT/bin/sleep"
export PATH="$TMPROOT/bin:$PATH"

KEY="synthesized-inngest-luks-test-passphrase-$$"
# The one volume id the template supplies (nine digits, like every hcloud id in-repo), and a third id
# the pointer may name but this host does not own (PTR3 / BOOT2-PTR3). The retired plaintext backstop's
# own id is also tried as a pointer (PTR3b): it is the value a stale Doppler pointer would carry.
LUKS_ID=222222222
THIRD_ID=333333333
RETIRED_ID=106261946

# new_loop <tag> [prep] — backing file -> loop device. prep: ext4 | luks | luks-ext4 | raw | swap
new_loop() {
  local tag="$1" prep="${2:-raw}" backing loop
  backing="$TMPROOT/backing-${tag}.img"
  truncate -s 96M "$backing" || unavailable "truncate failed for $tag"
  loop="$(losetup --find --show "$backing")" || unavailable "losetup failed for $tag"
  CLEAN_LOOPS+=("$loop")
  case "$prep" in
    ext4) mkfs.ext4 -q "$loop" || unavailable "mkfs.ext4 failed for $tag" ;;
    luks) printf '%s' "$KEY" | cryptsetup luksFormat --batch-mode --type luks2 --pbkdf pbkdf2 --pbkdf-force-iterations 1000 --key-file - "$loop" || unavailable "luksFormat failed for $tag" ;;
    swap) mkswap -q "$loop" >/dev/null 2>&1 || unavailable "mkswap failed for $tag" ;;
    raw)  : ;;
  esac
  printf '%s' "$loop"
}

# arm_reset — unmount this arm's mount and close the SUT mapper name, so the next arm starts from a
# known device state. The name is fixed in the SUT, so it is closed by name.
arm_reset() {
  [ -n "${ARM_MNT:-}" ] && umount "$ARM_MNT" >/dev/null 2>&1
  cryptsetup close inngest-redis >/dev/null 2>&1
  return 0
}

# run_arm <name> <loop|""> <want_rc> [waitbound] [pointer|""] [config] [decoy-loop|""]
# Runs the rendered stage with INNGEST_REDIS_LUKS_KEY (and the pointer) in the environment, as
# `doppler run` would supply them. An EMPTY loop argument means that volume is NOT ATTACHED: its
# by-id alias is simply never created, which is the production shape of an absent volume. <decoy>
# attaches a SECOND device under a by-id alias for THIRD_ID, a volume this host does not own: no arm
# may ever pick it up, so a refusal can be shown to have left it alone.
# Sets ARM_MNT / ARM_RC / ARM_DETAIL / ARM_FSTAB / ARM_BYID / ARM_LOG for the caller's assertions.
#
# THE WAIT BOUND DEFAULTS TO 2, not 300. A present device returns from the wait immediately, so the
# lower bound changes nothing for the arms that exercise a present device and only shortens the arms
# that wait out an absent one (ARM0, PTR2); T1.6 in the structural sibling pins that the SOURCE bound
# is 300, so this is a declared harness knob rather than a budget the suite invented.
run_arm() {
  local name="$1" vol="$2" want="$3" wb="${4:-2}" pointer="${5:-}" cfg="${6:-rehearsal_loopback}" decoy="${7:-}"
  # THE LABEL IS NOT A PATH. Every arm name here is a human sentence — spaces, and in one case a
  # slash. That directory becomes ARM_MNT, which render_stage substitutes into the SUT for the
  # UNQUOTED literal `/mnt/data`, so the rendered stage died at word-splitting with rc 127 before its
  # trap was even armed — all six arms, and three negative arms ("nothing was mounted", "the device
  # was left untouched") reporting green because the stage never ran. Take the leading tag only, and
  # refuse if it is still not a safe path component rather than discovering it as six rc-127s.
  local tag="${name%% *}"
  case "$tag" in
    ''|*[!A-Za-z0-9_-]*) unavailable "arm tag '$tag' is not a safe path component (derived from '$name')" ;;
  esac
  local d="$TMPROOT/arm-$tag"
  mkdir -p "$d/mnt" "$d/byid" || unavailable "mkdir failed for $name"
  ARM_MNT="$d/mnt"; ARM_DETAIL="$d/detail.log"; ARM_FSTAB="$d/fstab"; ARM_BYID="$d/byid"; ARM_LOG="$d/logger.log"
  ARM_UDEVADM="$d/udevadm.log"; ARM_SLP="$d/sleep.log"
  : > "$ARM_FSTAB" || unavailable "fstab seed failed for $name"
  if [ -n "$vol" ]; then ln -s "$vol" "$ARM_BYID/scsi-0HC_Volume_${LUKS_ID}" || unavailable "by-id link failed for $name"; fi
  if [ -n "$decoy" ]; then ln -s "$decoy" "$ARM_BYID/scsi-0HC_Volume_${THIRD_ID}" || unavailable "decoy by-id link failed for $name"; fi
  : > "$TMPROOT/logger.log"; : > "$TMPROOT/phone.log"; : > "$TMPROOT/udevadm.log"; : > "$TMPROOT/sleep.log"
  render_stage "$ARM_BYID" "$ARM_MNT" "$ARM_FSTAB" "$ARM_DETAIL" "$PHONE" "$wb" "$d/stage.sh" "$cfg"
  ARM_RC=0
  INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="$pointer" bash "$d/stage.sh" > "$d/out.log" 2>&1 || ARM_RC=$?
  cp "$TMPROOT/logger.log" "$ARM_LOG" 2>/dev/null || : > "$ARM_LOG"
  cp "$TMPROOT/udevadm.log" "$ARM_UDEVADM" 2>/dev/null || : > "$ARM_UDEVADM"
  cp "$TMPROOT/sleep.log" "$ARM_SLP" 2>/dev/null || : > "$ARM_SLP"
  CLEAN_MOUNTS+=("$ARM_MNT")
  if [ "$ARM_RC" -eq "$want" ]; then ok "$name (rc=$ARM_RC as designed)"; else no "$name expected rc=$want, got rc=$ARM_RC"; sed -n '1,20p' "$d/out.log" >&2; fi
}

# backing_of <mapper-name> — the kernel name of the mapper's single backing device, from sysfs.
backing_of() {
  local dm; dm="$(basename "$(readlink -f "/dev/mapper/$1" 2>/dev/null)" 2>/dev/null)" || dm=""
  ls "/sys/class/block/$dm/slaves" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'
}

# ═══ THE UNPOINTED ARMS (no pointer): the four-arm discriminator over the ONE volume ═════════
# After #9786 there is no plaintext volume. With no pointer the stage resolves the single rendered
# volume and the signature decides: ext4 and any foreign type REFUSE, crypto_LUKS opens, and only a
# measured-blank device may be formatted — and only when the rendered Doppler config is `rehearsal_*`.

# ── UNP3: ext4 REFUSES ────────────────────────────────────────────────────────────
# The ext4 mount arm is gone. Before the strip this very fixture mounted as-is (under the retired input's
# permissive value); with the arm and the input removed it must refuse like any other foreign signature.
L_EXT4="$(new_loop ext4 ext4)"
run_arm "UNP3 ext4 REFUSES" "$L_EXT4" 1
if ! mountpoint -q "$ARM_MNT"; then ok "UNP3 nothing was mounted on the refusal path"; else no "UNP3 the refusal still mounted the ext4 device"; fi
if grep -qF 'unhandled signature' "$ARM_DETAIL"; then ok "UNP3 the refusal names the unhandled signature"; else no "UNP3 the detail log does not explain the refusal"; fi
if [ "$(/usr/sbin/blkid -p -o value -s TYPE "$L_EXT4" 2>/dev/null)" = "ext4" ]; then ok "UNP3 the ext4 device was left untouched"; else no "UNP3 the refusal path wrote to a device carrying data"; fi

# ── ARM 3: empty device — the ONLY arm that may write a header ──────────────────
# Rendered with a `rehearsal_*` Doppler config (the provision-rehearsal shape). UNP5/UNP5b below are the same
# fixture shape under `prd` and under a non-rehearsal value.
L_RAW="$(new_loop raw raw)"
run_arm "ARM3 empty device luksFormats, mkfs, mounts" "$L_RAW" 0
if [ "$(/usr/sbin/blkid -o value -s TYPE "$L_RAW" 2>/dev/null)" = "crypto_LUKS" ]; then ok "ARM3 the device now carries a LUKS2 header"; else no "ARM3 the device was not luksFormatted"; fi
if [ "$(findmnt -no SOURCE "$ARM_MNT" 2>/dev/null)" = "/dev/mapper/inngest-redis" ]; then ok "ARM3 mounted from the MAPPER, not the raw device"; else no "ARM3 not mounted from /dev/mapper/inngest-redis"; fi
if grep -qE 'stage=verify .*detail=mode=unpointed' "$ARM_LOG"; then ok "ARM3 the verify row reports mode=unpointed"; else no "ARM3 no stage=verify mode=unpointed marker"; fi
# Bytes must land on the mapper. This is the property the 2026-07-19 workspaces incident disproved
# for its sibling: everything downstream is a pure function of the STRING "/mnt/data" unless
# something anchors it to a block device.
printf 'aof-canary\n' > "$ARM_MNT/canary" || no "ARM3 could not write to the mounted store"
sync
ARM3_MNT="$ARM_MNT"

# ── SECOND SIMULATED BOOT — the reopen unit's whole reason for existing ─────────
# cloud-init runcmd is FIRST-BOOT-ONLY, so the stage above opens the mapper exactly once in the
# life of the host. Boot 2 has no mapper: the nofail fstab line skips silently and Redis writes
# its AOF to the ephemeral root disk while every artifact claims LUKS at rest.
umount "$ARM3_MNT" >/dev/null 2>&1
cryptsetup close inngest-redis >/dev/null 2>&1
if [ ! -e /dev/mapper/inngest-redis ]; then ok "BOOT2 precondition: the mapper is closed (a fresh boot)"; else no "BOOT2 could not close the mapper — the case below would be vacuous"; fi

# render_reopen <byid-dir> <mnt> <fstab> <out> — the reopen script, rendered the way
# Terraform renders it. Since #10217 the reopen COMPLETES the mount (ensure_mount), so it now
# touches /mnt/data and /etc/fstab — both rebound to fixture paths, and callers export
# LIBMOUNT_FSTAB=<fstab> so the fstab-driven `mount <mp>` resolves the fixture's line rather than
# the runner's real /etc/fstab (util-linux >= 2.30 honours the variable).
# THE PREVIOUS RENDER WAS THE DEFECT'S HIDING PLACE. It applied a global doubled-dollar-to-dollar
# sed, so it graded a script that Terraform never produces; the script Terraform DID produce failed
# with `syntax error near unexpected token` on the live host on every boot (#6894). This render
# applies only Terraform's two real escapes, and the arm below requires the result to PARSE.
render_reopen() {
  local byid="$1" mnt="$2" fstab="$3" out="$4"
  assert_fixture_dir "$out"
  awk '/^  - path: \/usr\/local\/bin\/inngest-luks-open\.sh$/{f=1;next} f&&/^    content: \|$/{c=1;next} c&&/^    owner:/{exit} c' "$CLOUD_INIT" \
    | sed -e 's/^      //' -e 's/\$\${/${/g' -e 's/%%{/%{/g' \
          -e "s|\${inngest_luks_volume_id}|${LUKS_ID}|g" \
          -e "s|^BYID=/dev/disk/by-id/scsi-0HC_Volume_\$|BYID=${byid}/scsi-0HC_Volume_|" \
          -e "s|/mnt/data|${mnt}|g" \
          -e "s|/etc/fstab|${fstab}|g" \
          -e "s|\\[ \"\\\$_i\" -lt 300 \\]|[ \"\$_i\" -lt 2 ]|" \
          -e 's|/usr/bin/udevadm|udevadm|g' \
    > "$out"   # operand guarded by assert_fixture_dir above (P1b, #7810)
  # Same every-substitution-is-asserted discipline as render_stage: a sed that matched nothing
  # exits 0, and a survivor either measures the real bound (delegating sleep) or calls the
  # runner's real udevadm past the PATH stub.
  local bad=""
  grep -qF 'inngest_volume_id' "$out" && bad="${bad} volume_id"
  grep -qF 'inngest_luks_volume_id' "$out" && bad="${bad} luks_volume_id"
  grep -qF 'inngest_expect'"_luks" "$out" && bad="${bad} expectluks"
  grep -qF '$${' "$out" && bad="${bad} tf-escape"
  grep -qF "BYID=${byid}/scsi-0HC_Volume_" "$out" || bad="${bad} byid-rebind"
  grep -qF -- "-lt 2 ]" "$out" || bad="${bad} waitbound-rebind"
  grep -qF '/usr/bin/udevadm' "$out" && bad="${bad} udevadm-still-absolute"
  # NOTE: a /etc/default/inngest-luks mention in the rendered script is the pointer's
  # provenance COMMENT, not a write site — the script only reads env the unit injects.
  [ -z "$bad" ] || unavailable "reopen render left unsubstituted tokens or missed a rebind:${bad}"
}
REOPEN="$TMPROOT/inngest-luks-open.sh"
B2_BYID="$TMPROOT/b2-byid"; mkdir -p "$B2_BYID"
B2_MNT="$TMPROOT/b2-mnt"; B2_FSTAB="$TMPROOT/b2-fstab"
mkdir -p "$B2_MNT"; : > "$B2_FSTAB"
ln -sf "$L_RAW" "$B2_BYID/scsi-0HC_Volume_${LUKS_ID}"
render_reopen "$B2_BYID" "$B2_MNT" "$B2_FSTAB" "$REOPEN"
if [ -s "$REOPEN" ] && ! grep -qE 'inngest_(luks_)?volume_id|inngest_expect'"_luks"'|/dev/disk/by-id/' "$REOPEN" && grep -qF "BYID=${B2_BYID}/scsi-0HC_Volume_" "$REOPEN"; then
  ok "BOOT2 the reopen script extracts and renders (Terraform's escapes only, by-id rebound)"
else
  no "BOOT2 could not extract/render inngest-luks-open.sh — every assertion below would be vacuous"
fi
# The #10217 rebinds are asserted the other way: a SURVIVING real path means the sed missed a
# reference the self-heal added and the script below would write the runner's own /etc/fstab.
if ! grep -qF '/mnt/data' "$REOPEN" && ! grep -qF '/etc/fstab' "$REOPEN"; then
  ok "BOOT2 no /mnt/data or /etc/fstab literal survives the render (both rebound to fixtures)"
else
  no "BOOT2 a real /mnt/data or /etc/fstab path survived the render — the reopen would touch the runner's own filesystem"
fi
if bash -n "$REOPEN" 2>/dev/null; then ok "BOOT2 the reopen script PARSES as Terraform renders it (the #7695 script did not)"; else no "BOOT2 the reopen script does not parse as delivered: $(bash -n "$REOPEN" 2>&1 | head -1)"; fi

# THE CREDENTIAL IS THE POINT. The unit's EnvironmentFile is what supplies INNGEST_REDIS_LUKS_KEY;
# it shipped reading a file that carries only the Doppler token, so this script would have exited
# `reopen_key_missing` on every boot >= 2. Run it FIRST with the key absent to prove the failure is
# loud, then with it present to prove the reopen works.
R_RC=0
env -u INNGEST_REDIS_LUKS_KEY LIBMOUNT_FSTAB="$B2_FSTAB" bash "$REOPEN" > "$TMPROOT/reopen-nokey.log" 2>&1 || R_RC=$?
# `-ne 0` alone is satisfied by the WRONG refusal: if the device were never luksFormatted the
# reopen exits `reopen_not_luks` first, and the arm would report the credential path healthy while
# measuring a different failure entirely. The logger stub records the token; require it.
# THE TOKEN GOES TO `logger`, NOT TO STDOUT. The reopen script's `emit()` is
# `logger -t inngest-luks-stage "SOLEUR_INNGEST_LUKS_STAGE stage=$1 ..."`, and this suite stubs
# `logger` as a RECORDER on PATH — so the marker lands in logger.log, and the script's own stdout
# carries nothing. Grepping the stdout capture asserted the token was absent from a stream it was
# never written to; measured on the suite's first real run, where the arm failed while the script
# behaved exactly as designed.
if [ "$R_RC" -ne 0 ] && grep -qF 'reopen_key_missing' "$TMPROOT/logger.log"; then
  ok "BOOT2 reopen with NO passphrase fails LOUDLY, naming reopen_key_missing"
else
  no "BOOT2 no-passphrase reopen: rc=$R_RC, reopen_key_missing not in the logger recorder (a different refusal, or none)"
  sed -n '1,15p' "$TMPROOT/reopen-nokey.log" >&2
  tail -5 "$TMPROOT/logger.log" 2>/dev/null >&2 || true
fi

R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" LIBMOUNT_FSTAB="$B2_FSTAB" bash "$REOPEN" > "$TMPROOT/reopen.log" 2>&1 || R_RC=$?
if [ "$R_RC" -eq 0 ]; then ok "BOOT2 reopen with the staged passphrase succeeds"; else no "BOOT2 reopen failed rc=$R_RC"; sed -n '1,15p' "$TMPROOT/reopen.log" >&2; fi
CLEAN_MOUNTS+=("$B2_MNT" "${B2_MNT}-luks")
if [ -e /dev/mapper/inngest-redis ]; then ok "BOOT2 the mapper is open again"; else no "BOOT2 the mapper was not reopened — boot 2 would mount nothing and Redis would write to the root disk"; fi
mkdir -p "$TMPROOT/boot2mnt"
if mount /dev/mapper/inngest-redis "$TMPROOT/boot2mnt" >/dev/null 2>&1; then
  CLEAN_MOUNTS+=("$TMPROOT/boot2mnt")
  ok "BOOT2 the store mounts from the reopened mapper"
  if [ -f "$TMPROOT/boot2mnt/canary" ]; then ok "BOOT2 the data written on boot 1 survived"; else no "BOOT2 the boot-1 canary is missing — the reopen mounted a different store"; fi
  umount "$TMPROOT/boot2mnt" >/dev/null 2>&1
else
  no "BOOT2 could not mount the reopened mapper"
fi

# ── ARM 2: crypto_LUKS — open and mount; NEVER format. Rendered under `prd`: opening an existing
# store is the one thing a lost pointer on a production host must still be able to do. ────────────
# The reopen under #10217 also MOUNTS (ensure_mount) — umount its fixture mountpoint before
# closing, or the mapper stays busy and every later arm inherits it.
umount "$B2_MNT" >/dev/null 2>&1
cryptsetup close inngest-redis >/dev/null 2>&1
run_arm "ARM2 crypto_LUKS opens and mounts" "$L_RAW" 0 2 "" prd
if [ "$(findmnt -no SOURCE "$ARM_MNT" 2>/dev/null)" = "/dev/mapper/inngest-redis" ]; then ok "ARM2 mounted from the mapper"; else no "ARM2 not mounted from the mapper"; fi

# --- ARM2b — #8017's device resolution against a REAL, KERNEL-BUILT device tree -------------
# Every other data_mount_devid arm in this repo drives a PATH-stubbed lsblk, and a stub answers
# whatever the fixture author imagined lsblk prints. This arm is the only place the resolution
# meets a tree the KERNEL actually built: a real dm-crypt node over a real loopback device, with
# a real /sys topology underneath it. If `lsblk -s` does not walk dm -> backing device the way
# the emitter assumes, this is the arm that says so.
#
# THE PIPELINE IS EXTRACTED FROM THE EMITTER, not retyped. A retyped copy proves that some
# pipeline works, never that the SHIPPED one does -- and drifts the moment the emitter changes.
LB_EMITTER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/inngest-bootstrap.sh"
# EXTRACT BY DELIMITER, NEVER BY THE PROGRAM'S OWN TEXT. The previous form anchored on the awk's
# first rule (`NF{l=$1}`), so it silently stopped matching the moment that rule changed -- which is
# exactly what an extract-from-source arm exists to survive. It was already broken by the time this
# ran in CI: the emitter had moved to a leaf-counting program and the sed still asked for the
# original last-non-empty one. Anchor on the SHELL delimiters instead, which are the stable part.
LB_AWK="$(awk "/[|] awk '''/{f=1; sub(/.*[|] awk '''/, \"\")} f{ if (/''' [|][|] true\)\"/) { sub(/''' [|][|] true\)\".*/, \"\"); print; exit } print }" "$LB_EMITTER")"
if [ -n "$LB_AWK" ] && printf '%s\n' "" | awk "$LB_AWK" >/dev/null 2>&1; then
  ok "ARM2b the base-device awk was EXTRACTED from the emitter and PARSES (this arm cannot drift from it)"
else
  no "ARM2b could not extract a parseable base-device awk from the emitter"
  # HARD STOP, no fallback. The previous revision fell back to a RETYPED copy of the old program
  # (`awk "${LB_AWK:-NF{l=$1} ...}"`), so an extraction failure did not stop the arm -- it quietly
  # re-pointed every assertion below at stale text while the header still claimed the arm "cannot
  # drift from" the emitter. A guard whose failure mode is to test something else and keep going is
  # the vacuity class this whole file exists to close.
  printf '[FATAL] ARM2b cannot proceed: the emitter awk did not extract. Refusing to test a retyped copy.\n' >&2
  exit 1
fi

# What does the kernel actually report for a mapper over a loop device?
LB_SRC="$(findmnt -no SOURCE "$ARM_MNT" 2>/dev/null)"
# -inso, not -nso: the emitter asks lsblk for ASCII so byte depth tracks logical depth, and an arm
# that drives a DIFFERENT invocation is not exercising the shipped path.
LB_BASE="$(timeout 5 lsblk -inso NAME "$LB_SRC" 2>/dev/null | awk "$LB_AWK")"
LB_WANT="$(basename "$L_RAW")"
if [ "$LB_BASE" = "$LB_WANT" ]; then
  ok "ARM2b lsblk -s walks the REAL mapper to its REAL backing device ($LB_SRC -> $LB_BASE)"
else
  no "ARM2b the real device tree did NOT resolve to the backing device (got '$LB_BASE', want '$LB_WANT') — the emitter's assumption is false on a kernel-built tree"
fi

# ...and the reverse map, against real symlinks resolved by the real readlink. The Hetzner
# namespace is synthesized over the loop device because no HC_Volume exists on a CI box, but
# every link, target and resolution below is genuine.
LB_BYID="$TMPROOT/byid"; mkdir -p "$LB_BYID"
ln -sf "$L_RAW" "$LB_BYID/scsi-0HC_Volume_${LUKS_ID}"
lb_devid() {  # lb_devid <byid-dir> <base> -> the emitter's reverse map, same shape
  _h=0; _m=""
  for _a in "$1"/scsi-0HC_Volume_*; do
    [ -e "$_a" ] || continue
    _t="$(readlink -f "$_a" 2>/dev/null || true)"; [ -n "$_t" ] || continue
    case "$_t" in */"$2") _h=$((_h+1)); _m="${_a##*/}" ;; esac
  done
  if [ "$_h" -eq 0 ]; then printf '__NOMATCH__'; elif [ "$_h" -gt 1 ]; then printf '__AMBIGUOUS__'; else printf '%s' "$_m"; fi
}
LB_DEVID="$(lb_devid "$LB_BYID" "$LB_BASE")"
if [ "$LB_DEVID" = "scsi-0HC_Volume_${LUKS_ID}" ]; then
  ok "ARM2b the reverse map resolves a REAL symlink to the volume alias (the value G14 authorizes on)"
else
  no "ARM2b the reverse map failed against real symlinks (got '$LB_DEVID')"
fi
# A second alias on the same real device must be AMBIGUOUS, not an arbitrary pick.
ln -sf "$L_RAW" "$LB_BYID/scsi-0HC_Volume_999999999"
if [ "$(lb_devid "$LB_BYID" "$LB_BASE")" = "__AMBIGUOUS__" ]; then
  ok "ARM2b two REAL aliases on one device => __AMBIGUOUS__, never an arbitrary pick"
else
  no "ARM2b a genuinely multi-valued reverse map did not report __AMBIGUOUS__"
fi
rm -f "$LB_BYID/scsi-0HC_Volume_999999999"
# A dangling alias must be SKIPPED, not matched. This is production semantics -- an alias pointing
# at nothing is a device that is gone -- and it is the exact fixture defect that made an earlier
# stub-based arm silently report __NOMATCH__ while claiming to test a healthy host.
ln -sf "$TMPROOT/no-such-device" "$LB_BYID/scsi-0HC_Volume_111111111"
if [ "$(lb_devid "$LB_BYID" "$LB_BASE")" = "scsi-0HC_Volume_${LUKS_ID}" ]; then
  ok "ARM2b a DANGLING alias is skipped rather than matched (real -e semantics)"
else
  no "ARM2b a dangling alias perturbed the reverse map"
fi
rm -f "$LB_BYID/scsi-0HC_Volume_111111111"
if [ -f "$ARM_MNT/canary" ]; then ok "ARM2 the existing store was OPENED, not reformatted"; else no "ARM2 the canary is gone — the crypto_LUKS arm reformatted an existing store"; fi
umount "$ARM_MNT" >/dev/null 2>&1
cryptsetup close inngest-redis >/dev/null 2>&1

# ── ARM 4: an unhandled signature — refuse ──────────────────────────────────────
L_SWAP="$(new_loop swap swap)"
run_arm "ARM4 unhandled signature REFUSES" "$L_SWAP" 1
if grep -qF 'unhandled signature' "$ARM_DETAIL"; then ok "ARM4 the refusal names the unhandled type"; else no "ARM4 the detail log does not name the unhandled signature"; fi
if [ "$(/usr/sbin/blkid -o value -s TYPE "$L_SWAP" 2>/dev/null)" = "swap" ]; then ok "ARM4 the device was left untouched"; else no "ARM4 the refusal path wrote to a device whose contents were unknown"; fi

# ── ARM 0: the device is absent after the bounded wait ──────────────────────────
# blkid on an absent path returns rc 2, which the accept-0-or-2 policy would otherwise route
# straight into the luksFormat arm. The wait bound is lowered to 2 for this case ONLY; T1.6 pins
# that the SOURCE bound is 300, so this is a declared harness knob rather than an invented budget.
run_arm "ARM0 absent device REFUSES (never formats a non-device)" "" 1 2
if grep -qF 'is not a block device' "$ARM_DETAIL"; then ok "ARM0 the refusal names the absent device"; else no "ARM0 the detail log does not name the absent device"; fi

# ── UNP5: no pointer + a RAW volume + a PRODUCTION config REFUSES, and formats nothing (D6) ───
# The same fixture shape as ARM3 — blank device, no pointer — rendered with the config the sole
# scheduler carries. A lost Doppler pointer on a damaged-header volume reads exactly like this, and
# formatting it would destroy the only copy of the AOF. Deleting the refusal line must red THIS arm.
L_RAW5="$(new_loop raw5 raw)"
run_arm "UNP5 raw volume under a prd config REFUSES to format" "$L_RAW5" 1 2 "" prd
if grep -qF 'unpointed_raw_refused' "$ARM_DETAIL"; then ok "UNP5 the refusal names unpointed_raw_refused"; else no "UNP5 the detail log does not name the D6 refusal"; fi
if [ -z "$(/usr/sbin/blkid -p -o value -s TYPE "$L_RAW5" 2>/dev/null)" ]; then ok "UNP5 the device was NOT formatted (still blank)"; else no "UNP5 the refusal path wrote a header to the production volume"; fi
if ! mountpoint -q "$ARM_MNT"; then ok "UNP5 nothing was mounted"; else no "UNP5 a volume was mounted under the refusal"; fi
if ! grep -qF 'stage=luks_format' "$ARM_LOG"; then ok "UNP5 no luks_format stage ran"; else no "UNP5 a luks_format stage ran under a prd config"; fi
if grep -qE 'stage=unpointed_raw_refused rc=1' "$ARM_LOG"; then ok "UNP5 the off-box failure row carries stage=unpointed_raw_refused (not blkid_probe)"; else no "UNP5 the failure row does not name the refusal stage — the diagnosis would point at the probe"; fi
arm_reset

# ── UNP5b: the refusal is an ALLOWLIST, not a denylist of `prd` ────────────────────────────────
# Same blank device, no pointer, rendered with a config that is neither prd nor a rehearsal one. Only a
# `rehearsal_*` config may format, so any other value (a new environment, a typo) must refuse too.
L_RAW5B="$(new_loop raw5b raw)"
run_arm "UNP5b raw volume under a non-rehearsal config REFUSES to format" "$L_RAW5B" 1 2 "" staging
if grep -qF 'unpointed_raw_refused' "$ARM_DETAIL"; then ok "UNP5b the refusal names unpointed_raw_refused"; else no "UNP5b the detail log does not name the D6 refusal"; fi
if [ -z "$(/usr/sbin/blkid -p -o value -s TYPE "$L_RAW5B" 2>/dev/null)" ]; then ok "UNP5b the device was NOT formatted (still blank)"; else no "UNP5b the refusal path wrote a header under a non-rehearsal config"; fi
arm_reset

# ── UNP4: the boot-reopen unit with NO pointer opens a LUKS volume and refuses everything else ──
# BOOT2 above is the LUKS-opens leg. Before the strip a non-LUKS volume took `reopen_skip_plaintext`
# (exit 0); now it fails loudly, and the unit never formats.
U4_BYID="$TMPROOT/u4-byid"; mkdir -p "$U4_BYID"
ln -sf "$L_EXT4" "$U4_BYID/scsi-0HC_Volume_${LUKS_ID}"
mkdir -p "$TMPROOT/u4-mnt"; : > "$TMPROOT/u4-fstab"
render_reopen "$U4_BYID" "$TMPROOT/u4-mnt" "$TMPROOT/u4-fstab" "$TMPROOT/reopen-u4.sh"
: > "$TMPROOT/logger.log"
R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="" bash "$TMPROOT/reopen-u4.sh" > "$TMPROOT/reopen-u4.log" 2>&1 || R_RC=$?
if [ "$R_RC" -ne 0 ] && grep -qF 'reopen_not_luks' "$TMPROOT/logger.log"; then ok "UNP4 an ext4 volume with no pointer FAILS reopen_not_luks (it no longer skips with exit 0)"; else no "UNP4 ext4 reopen: rc=$R_RC, reopen_not_luks not recorded"; sed -n '1,8p' "$TMPROOT/reopen-u4.log" >&2; fi
if [ ! -e /dev/mapper/inngest-redis ] && [ "$(/usr/sbin/blkid -p -o value -s TYPE "$L_EXT4" 2>/dev/null)" = "ext4" ]; then ok "UNP4 nothing was opened and the ext4 device was left untouched"; else no "UNP4 the ext4 reopen opened a mapper or touched the device"; fi
ln -sf "$L_RAW5" "$U4_BYID/scsi-0HC_Volume_${LUKS_ID}"
: > "$TMPROOT/logger.log"
R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="" bash "$TMPROOT/reopen-u4.sh" > "$TMPROOT/reopen-u4b.log" 2>&1 || R_RC=$?
if [ "$R_RC" -ne 0 ] && grep -qF 'reopen_not_luks' "$TMPROOT/logger.log"; then ok "UNP4 a BLANK volume with no pointer FAILS reopen_not_luks (the unit never formats)"; else no "UNP4 blank reopen: rc=$R_RC, reopen_not_luks not recorded"; fi
if [ -z "$(/usr/sbin/blkid -p -o value -s TYPE "$L_RAW5" 2>/dev/null)" ] && [ ! -e /dev/mapper/inngest-redis ]; then ok "UNP4 the blank device was not formatted and nothing was opened"; else no "UNP4 the reopen unit wrote to a blank device or opened a mapper"; fi
arm_reset

# ═══ #6894 — the pointer resolver, against real dm-crypt and real sysfs ═════════════════════
# L_RAW is the store ARM3 formatted and the canary was written to: a LUKS volume carrying ext4.

# fstab_count <fstab> <mountpoint> — lines naming exactly that mountpoint in field 2.
fstab_count() { awk -v mp="$2" '$1 !~ /^#/ && $2 == mp' "$1" | wc -l; }

# ── PTR1: the pointer names the volume — it is the canonical store ────────────────────────────
# Rendered under `prd`, the config the sole scheduler carries: the production-shaped must-pass arm. The D6 refusal
# lives only in the unpointed arm, so a guard that wrongly fired on the pointer path would red here.
run_arm "PTR1 a pointer to the volume mounts it as the canonical store" "$L_RAW" 0 2 "$LUKS_ID" prd
if [ "$(findmnt -no SOURCE "$ARM_MNT" 2>/dev/null)" = "/dev/mapper/inngest-redis" ]; then ok "PTR1 /mnt/data is mounted from the CANONICAL mapper"; else no "PTR1 /mnt/data source is '$(findmnt -no SOURCE "$ARM_MNT" 2>/dev/null)'"; fi
if [ "$(backing_of inngest-redis)" = "$(basename "$L_RAW")" ]; then ok "PTR1 the canonical mapper is backed by the volume (real sysfs slaves/)"; else no "PTR1 the canonical mapper is backed by '$(backing_of inngest-redis)'"; fi
if [ -f "$ARM_MNT/canary" ]; then ok "PTR1 the store the pointer names is the one that was formatted (its canary is present)"; else no "PTR1 the canonical store is not the formatted one"; fi
if grep -qx "INNGEST_LUKS_ACTIVE_VOLUME_ID=${LUKS_ID}" "$TMPROOT/inngest-luks.env"; then ok "PTR1 the pointer is staged for the boot-reopen unit"; else no "PTR1 the pointer was not staged — boot 2 would take the unpointed arm"; fi
if [ "$(fstab_count "$ARM_FSTAB" "$ARM_MNT")" -eq 1 ] && grep -qF "/dev/mapper/inngest-redis $ARM_MNT " "$ARM_FSTAB"; then ok "PTR1 fstab carries exactly one /mnt/data line, naming the canonical mapper"; else no "PTR1 fstab: $(tr '\n' '|' < "$ARM_FSTAB")"; fi
if grep -qE 'stage=verify .*detail=mode=pointer' "$ARM_LOG"; then ok "PTR1 the verify row reports mode=pointer"; else no "PTR1 no stage=verify mode=pointer marker"; fi
arm_reset

# ── PTR2: the pointer names an ABSENT volume — refuse, never fall back (Guard 4, row 2) ──────
# A decoy ext4 volume is attached under a by-id alias this host does not own: the refusal must not
# reach for it.
L_DECOY="$(new_loop decoy ext4)"
run_arm "PTR2 a pointer to an ABSENT volume REFUSES" "" 1 2 "$LUKS_ID" rehearsal_loopback "$L_DECOY"
if ! mountpoint -q "$ARM_MNT"; then ok "PTR2 nothing is mounted — no other volume is used as a fallback"; else no "PTR2 /mnt/data was mounted from '$(findmnt -no SOURCE "$ARM_MNT" 2>/dev/null)' — the silent un-encryption Fork P refuses"; fi
if grep -qF 'is not attached' "$ARM_DETAIL"; then ok "PTR2 the refusal names the missing volume"; else no "PTR2 the detail log does not name the missing volume"; fi
arm_reset

# ── PTR3: the pointer names a THIRD id — refused before any device is derived (Guard 4, row 3) ───
# The volume itself (a healthy LUKS store) and a decoy at the third id are both attached: the
# refusal must come from the resolver's allowlist, not from a missing device.
run_arm "PTR3 a pointer to a third volume id REFUSES" "$L_RAW" 1 2 "$THIRD_ID" rehearsal_loopback "$L_DECOY"
if ! mountpoint -q "$ARM_MNT" && [ ! -e /dev/mapper/inngest-redis ]; then ok "PTR3 nothing is mounted and no mapper was opened"; else no "PTR3 a device was opened or mounted under a third-id pointer"; fi
if grep -qF "not this host's volume" "$ARM_DETAIL"; then ok "PTR3 the refusal names the foreign pointer"; else no "PTR3 the detail log does not name the foreign pointer"; fi
if [ "$(/usr/sbin/blkid -p -o value -s TYPE "$L_DECOY" 2>/dev/null)" = "ext4" ]; then ok "PTR3 the decoy volume was left untouched"; else no "PTR3 the refusal path touched the decoy volume"; fi
arm_reset
# ── PTR3b: the pointer names the RETIRED plaintext backstop's id — a stale value is a third id now ──
run_arm "PTR3b a pointer to the retired plaintext volume id REFUSES" "$L_RAW" 1 2 "$RETIRED_ID"
if grep -qF "not this host's volume" "$ARM_DETAIL"; then ok "PTR3b the retired id is refused as a foreign pointer"; else no "PTR3b the detail log does not name the foreign pointer"; fi
arm_reset

# ── PTR4: the pointer names a LUKS volume with an EMPTY filesystem — refuse, never mkfs ────────
L_E="$(new_loop pte luks)"
run_arm "PTR4 a pointer to an EMPTY store REFUSES" "$L_E" 1 2 "$LUKS_ID"
if grep -qF 'not ext4' "$ARM_DETAIL"; then ok "PTR4 the refusal names the empty store"; else no "PTR4 the detail log does not name the empty store"; fi
arm_reset
# Opened under this suite's OWN inspection name, never the SUT's, only to look inside.
printf '%s' "$KEY" | cryptsetup luksOpen --key-file - "$L_E" inngest-insp >/dev/null 2>&1 || unavailable "could not open the PTR4 fixture to inspect it"
if [ -z "$(/usr/sbin/blkid -p -o value -s TYPE /dev/mapper/inngest-insp 2>/dev/null)" ]; then ok "PTR4 the empty store was NOT given a filesystem"; else no "PTR4 the refusal path ran mkfs on the store the pointer names"; fi
cryptsetup close inngest-insp >/dev/null 2>&1

# ═══ #10217 — the bounded counted attach wait, driven against a REAL late-arriving link ════════
# The production shape of the incident: the hcloud_volume_attachment lands AFTER first boot has
# started. These arms run the stage's pointer path (MODE=pointer skips the staging section, so
# each run has exactly ONE wait_dev call site — the settle/sleep counts below measure that one
# invocation without a second waiter polluting the recorder).

# ── W1: the by-id link materialises MID-WAIT — the verdict must equal the on-time case ─────────
# A background subshell creates the alias ~2.5s in: pass boundaries fall at ~1s, so the link lands
# between probes with margin on both sides (the counted sleep-1 loop is the clock). Bound is
# rebound to 6 so a slow runner still resolves inside it.
( sleep 2.5 && ln -sf "$L_RAW" "$TMPROOT/arm-W1/byid/scsi-0HC_Volume_${LUKS_ID}" ) &
_W1_BG=$!
run_arm "W1 a pointer device attaching mid-wait resolves and mounts" "" 0 6 "$LUKS_ID"
wait "$_W1_BG" 2>/dev/null || true
if [ "$(findmnt -no SOURCE "$ARM_MNT" 2>/dev/null)" = "/dev/mapper/inngest-redis" ]; then ok "W1 /mnt/data is mounted from the canonical mapper — the on-time verdict"; else no "W1 mount verdict differs from on-time (src='$(findmnt -no SOURCE "$ARM_MNT" 2>/dev/null)')"; fi
if [ "$(backing_of inngest-redis)" = "$(basename "$L_RAW")" ]; then ok "W1 the canonical mapper is backed by the late-attaching volume"; else no "W1 canonical backing='$(backing_of inngest-redis)', not $(basename "$L_RAW")"; fi
if grep -qF 'appeared after' "$ARM_LOG"; then ok "W1 the wait emitted its appeared-after line"; else no "W1 no appeared-after emit in the logger recorder"; fi
# The settle is NOT PER PASS (CTO D1): a per-pass settle would record once per pass. The shipped
# shape breaks out of the loop and settles before reporting, so the contract-compliant count here is <= 1 —
# W2 (which exhausts the bound) pins the == 1 direction.
_w1_settle="$(grep -c 'settle' "$ARM_UDEVADM" 2>/dev/null || true)"
# CAUTION: arm-level `if` lines must not name the counter words `pass`/`fail`/`executed` —
# vacuity-floor's detector reads a `-lt/-le/-ge` comparison beside a counter WORD as a floor
# candidate, so "multi-pass" here would slice this line into a mutant and mask the real tail floor.
if [ "$_w1_settle" -le 1 ]; then ok "W1 udevadm settle recorded ${_w1_settle}x across a multi-iteration wait — NOT per iteration"; else no "W1 udevadm settle ran ${_w1_settle}x — a per-iteration settle is back"; fi
arm_reset

# ── W2: the link never materialises — the SAME named FATAL inside the rebound bound ────────────
run_arm "W2 a pointer device that never attaches hits the same named FATAL inside the bound" "" 1 2 "$LUKS_ID"
if grep -qF 'stage=pointer_device_wait rc=1' "$ARM_LOG"; then ok "W2 the refusal lands under the SAME stage name (pointer_device_wait rc=1)"; else no "W2 the refusal did not land under pointer_device_wait rc=1 — the named FATAL changed"; fi
if grep -qF 'is not attached' "$ARM_DETAIL"; then ok "W2 the refusal names the missing volume"; else no "W2 the detail log does not name the missing volume"; fi
if [ ! -e /dev/mapper/inngest-redis ] && [ "$(fstab_count "$ARM_FSTAB" "$ARM_MNT")" -eq 0 ]; then ok "W2 nothing past the wait ran — no mapper opened, no fstab line written"; else no "W2 work happened past the failed wait (mapper or fstab line present)"; fi
# Recorder liveness: this bounded wait MUST have slept — a dead sleep stub greens W3's
# zero-sleeps arm while measuring nothing.
if [ -s "$ARM_SLP" ] && [ "$(wc -l < "$ARM_SLP")" -ge 1 ]; then ok "W2 the counted wait actually slept (sleep recorder live: $(wc -l < "$ARM_SLP") entries)"; else no "W2 the sleep recorder stayed empty on a bound wait — the stub is dead and W3's zero-sleeps is vacuous"; fi
_w2_settle="$(grep -c 'settle' "$ARM_UDEVADM" 2>/dev/null || true)"
if [ "$_w2_settle" -eq 1 ]; then ok "W2 exactly ONE post-loop udevadm settle ran on the exhausted-bound path"; else no "W2 udevadm settle ran ${_w2_settle}x on a bound-exhausting wait — expected exactly one (post-loop, not per-pass)"; fi
arm_reset

# ── W3: bound 0 — no counted passes, never sleeps ────────────────────────────────────────────
# With the bound rebound to 0 the counted loop never runs a pass: the immediate probe plus the
# post-settle re-probe are the whole measurement. Zero sleeps is the measurable half here (the
# sleep stub is a recorder); the structural sibling pins that the loop is what would have
# re-probed.
run_arm "W3 a zero bound probes once and never sleeps" "" 1 0 "$LUKS_ID"
if grep -qF 'stage=pointer_device_wait rc=1' "$ARM_LOG"; then ok "W3 bound-0 ends in the same named FATAL"; else no "W3 bound-0 did not refuse"; fi
if [ ! -s "$ARM_SLP" ]; then ok "W3 bound-0 ran ZERO sleeps (the sleep recorder stayed empty)"; else no "W3 bound-0 slept: $(tr '\n' ' ' < "$ARM_SLP")"; fi
_w3_settle="$(grep -c 'settle' "$ARM_UDEVADM" 2>/dev/null || true)"
if [ "$_w3_settle" -eq 1 ]; then ok "W3 bound-0 still runs the one post-loop settle"; else no "W3 bound-0 settle count ${_w3_settle} != 1"; fi
arm_reset

# ── W4: MUTATION CONTROL — a one-reader bound drift must fail T1.6's per-window pin ────────────
# Degrade ONLY the runcmd reader's bound to a stale 30 in a fixture copy, then run the same
# split-and-count the structural arm performs: reopen window keeps its 300, runcmd window reads
# zero. A whole-file count would pass this — that is the defect T1.6 exists to catch.
_MUTD="$(mktemp -d)"; _MUTC="$_MUTD/ci-mut.yml"; cp "$CLOUD_INIT" "$_MUTC"
# The heredoc needle is assembled, not literal: a bare opener token in this file would open a
# span in guard-vacuity-floor's heredoc-blanker and hide the suite's own anti-vacuity floor.
_lu_lt='<'; _msplit="$(grep -n "bash -s ${_lu_lt}${_lu_lt}'LUKSEOF'" "$_MUTC" | sed -n '1p' | cut -d: -f1)"
if [ -n "$_msplit" ]; then
  { head -n "$((_msplit - 1))" "$_MUTC"; tail -n +"$_msplit" "$_MUTC" | sed '0,/\[ "\$_i" -lt 300 \]/s//[ "$_i" -lt 30 ]/'; } > "$_MUTC.new"
  _m6r="$(head -n "$((_msplit - 1))" "$_MUTC.new" | grep -cE '\[ "\$_i" -lt 300 \]')"
  _m6c="$(tail -n +"$_msplit" "$_MUTC.new" | grep -cE '\[ "\$_i" -lt 300 \]')"
  _m6c_orig="$(tail -n +"$_msplit" "$_MUTC" | grep -cE '\[ "\$_i" -lt 300 \]')"
  if [ "$_m6c_orig" -ge 1 ] && [ "$_m6r" -ge 1 ] && [ "$_m6c" -eq 0 ]; then ok "W4 a one-reader bound drift drops the runcmd window to 0 — T1.6 fails it"; else no "W4 the T1.6 per-window split does not see a one-reader drift (orig-runcmd=${_m6c_orig} reopen=${_m6r} mutated-runcmd=${_m6c}) — a whole-file count would have passed it"; fi
else
  no "W4 could not locate the LUKSEOF split in the fixture copy"
fi

# ── BOOT2 under a pointer: the reopen unit opens exactly the volume the pointer names ─────────
B3_BYID="$TMPROOT/b3-byid"; mkdir -p "$B3_BYID"
B3_MNT="$TMPROOT/b3-mnt"; B3_FSTAB="$TMPROOT/b3-fstab"
mkdir -p "$B3_MNT"; : > "$B3_FSTAB"
ln -sf "$L_RAW" "$B3_BYID/scsi-0HC_Volume_${LUKS_ID}"
render_reopen "$B3_BYID" "$B3_MNT" "$B3_FSTAB" "$TMPROOT/reopen-b3.sh"
R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="$LUKS_ID" LIBMOUNT_FSTAB="$B3_FSTAB" bash "$TMPROOT/reopen-b3.sh" > "$TMPROOT/reopen-b3.log" 2>&1 || R_RC=$?
if [ "$R_RC" -eq 0 ] && [ "$(backing_of inngest-redis)" = "$(basename "$L_RAW")" ]; then ok "BOOT2-PTR reboot reopens the volume as the canonical mapper"; else no "BOOT2-PTR rc=$R_RC canonical backing='$(backing_of inngest-redis)'"; sed -n '1,8p' "$TMPROOT/reopen-b3.log" >&2; fi
if mountpoint -q "$B3_MNT"; then
  if [ -f "$B3_MNT/canary" ]; then ok "BOOT2-PTR the store survives the reboot"; else no "BOOT2-PTR the reopened store is not the formatted one"; fi
else
  no "BOOT2-PTR the reopen did not leave the store mounted at $B3_MNT"
fi
# The reopen now also COMPLETES the mount (ensure_mount): register its mountpoint for teardown and
# umount before the next arm — a mounted mapper refuses cryptsetup close.
CLEAN_MOUNTS+=("$B3_MNT")
arm_reset

# BOOT2-PTR: a pointer to an absent volume REFUSES on reboot too (no fallback). The mapper
# must be unmounted and CLOSED first — arm_reset umounts only $ARM_MNT and a mounted
# mapper silently survives its cryptsetup close, which would fail the absent-mapper half.
umount "$B3_MNT" "${B3_MNT}-luks" >/dev/null 2>&1
cryptsetup close inngest-redis >/dev/null 2>&1
rm -f "$B3_BYID/scsi-0HC_Volume_${LUKS_ID}"
R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="$LUKS_ID" LIBMOUNT_FSTAB="$B3_FSTAB" bash "$TMPROOT/reopen-b3.sh" > "$TMPROOT/reopen-b3b.log" 2>&1 || R_RC=$?
if [ "$R_RC" -ne 0 ] && [ ! -e /dev/mapper/inngest-redis ]; then ok "BOOT2-PTR a pointer to an absent volume REFUSES on reboot too (no fallback)"; else no "BOOT2-PTR absent-volume reboot: rc=$R_RC, canonical mapper present=$([ -e /dev/mapper/inngest-redis ] && echo yes || echo no)"; fi
umount "$B3_MNT" "${B3_MNT}-luks" >/dev/null 2>&1
arm_reset

# ═══ #10217 BOOT2 SELF-HEAL — the reopen COMPLETES the mount ══════════════════════════════════
# The incident's exact post-state, reproduced on a real mapper: the aborted first-boot stage left
# the mapper OPEN but /mnt/data unmounted and NO fstab line — a state no reboot could heal because
# reopen opened only. ensure_mount must now converge it: fstab line, then a fstab-driven mount.
SH_DIR="$TMPROOT/selfheal"; mkdir -p "$SH_DIR/mnt" "$SH_DIR/byid"
SH_FSTAB="$SH_DIR/fstab"; : > "$SH_FSTAB"
ln -sf "$L_RAW" "$SH_DIR/byid/scsi-0HC_Volume_${LUKS_ID}"
render_reopen "$SH_DIR/byid" "$SH_DIR/mnt" "$SH_FSTAB" "$SH_DIR/reopen.sh"
CLEAN_MOUNTS+=("$SH_DIR/mnt" "${SH_DIR}/mnt-luks")
# Reproduce the post-state: the mapper is open (the reopen's own earlier run opened it), nothing
# is mounted, and the fstab fixture is empty.
printf '%s' "$KEY" | cryptsetup luksOpen --key-file - "$L_RAW" inngest-redis >/dev/null 2>&1 || unavailable "could not pre-open the mapper for the self-heal arms"
# Seed an unrelated fstab line the rewrite must preserve — the 'non-target lines survive' half of
# the awk filter is otherwise unmeasured (an ||->&& mutation drops them silently).
printf 'tmpfs /tmp tmpfs rw 0 0\n' > "$SH_FSTAB"

# ── SH1: mapper open, /mnt/data unmounted, NO fstab line → converges to mounted + fstab'd ──────
: > "$TMPROOT/logger.log"; : > "$TMPROOT/udevadm.log"
R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="" LIBMOUNT_FSTAB="$SH_FSTAB" bash "$SH_DIR/reopen.sh" > "$SH_DIR/run1.log" 2>&1 || R_RC=$?
if [ "$R_RC" -eq 0 ]; then ok "SH1 the self-heal reopen run succeeds"; else no "SH1 reopen rc=$R_RC"; sed -n '1,15p' "$SH_DIR/run1.log" >&2; fi
if grep -qF 'stage=reopen_noop' "$TMPROOT/logger.log"; then ok "SH1 the already-open mapper took the noop path — and still reached the mount"; else no "SH1 no reopen_noop emit — the noop path did not run"; fi
if mountpoint -q "$SH_DIR/mnt" && [ "$(findmnt -no SOURCE "$SH_DIR/mnt" 2>/dev/null)" = "/dev/mapper/inngest-redis" ]; then ok "SH1 the reopen COMPLETED the mount the aborted stage never reached"; else no "SH1 still unmounted or mounted from the wrong source"; fi
if [ "$(fstab_count "$SH_FSTAB" "$SH_DIR/mnt")" -eq 1 ] && grep -qF "/dev/mapper/inngest-redis $SH_DIR/mnt ext4 defaults,nofail 0 2" "$SH_FSTAB"; then ok "SH1 exactly one fstab line exists, written by the reopen"; else no "SH1 fstab after the run: $(tr '\n' '|' < "$SH_FSTAB")"; fi
if grep -qF 'tmpfs /tmp tmpfs rw 0 0' "$SH_FSTAB"; then ok "SH1 the rewrite preserved the unrelated fstab line (non-target rows survive)"; else no "SH1 the rewrite dropped a non-target line — the awk keep-predicate mutated"; fi
if grep -qF 'stage=reopen_mount' "$TMPROOT/logger.log"; then ok "SH1 reopen_mount was emitted"; else no "SH1 no reopen_mount emit in the logger recorder"; fi

# ── SH2: line already present but unmounted → still mounts, still exactly one line ─────────────
# The fstab write is replace-in-place, never append: a pre-existing line must not become two.
umount "$SH_DIR/mnt" >/dev/null 2>&1
: > "$TMPROOT/logger.log"
R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="" LIBMOUNT_FSTAB="$SH_FSTAB" bash "$SH_DIR/reopen.sh" > "$SH_DIR/run2.log" 2>&1 || R_RC=$?
if [ "$R_RC" -eq 0 ] && mountpoint -q "$SH_DIR/mnt"; then ok "SH2 with the fstab line already present the noop path still mounts"; else no "SH2 rc=$R_RC or still unmounted"; fi
if [ "$(fstab_count "$SH_FSTAB" "$SH_DIR/mnt")" -eq 1 ]; then ok "SH2 the rewrite stayed exactly-one, not append"; else no "SH2 fstab now has $(fstab_count "$SH_FSTAB" "$SH_DIR/mnt") lines for the mountpoint"; fi
if grep -qF 'stage=reopen_mount' "$TMPROOT/logger.log"; then ok "SH2 reopen_mount emitted on the re-mount"; else no "SH2 no reopen_mount emit"; fi

# ── SH3: a HEALTHY boot is a strict no-op — zero writes, no reopen_mount emit ─────────────────
# Now mounted AND fstab'd: mountpoint -q must take the fast path before any write.
_sh3_pre="$(stat -c '%y %s' "$SH_FSTAB")"; cp "$SH_FSTAB" "$SH_DIR/fstab.before"
: > "$TMPROOT/logger.log"
R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="" LIBMOUNT_FSTAB="$SH_FSTAB" bash "$SH_DIR/reopen.sh" > "$SH_DIR/run3.log" 2>&1 || R_RC=$?
if [ "$R_RC" -eq 0 ] && mountpoint -q "$SH_DIR/mnt" && [ "$(stat -c '%y %s' "$SH_FSTAB")" = "$_sh3_pre" ] && cmp -s "$SH_FSTAB" "$SH_DIR/fstab.before"; then ok "SH3 a healthy boot costs ZERO writes — fstab byte- AND mtime-identical"; else no "SH3 the no-op path wrote to fstab or unmounted the store (rc=$R_RC)"; fi
if ! grep -qF 'stage=reopen_mount' "$TMPROOT/logger.log" && grep -qF 'stage=reopen_noop' "$TMPROOT/logger.log"; then ok "SH3 no reopen_mount emit on the fast path (reopen_noop still reports)"; else no "SH3 the no-op path emitted reopen_mount or lost reopen_noop"; fi

# ── SH4: the fstab write FAILS → reopen_fstab, never a silent half-mount ───────────────────────
# Point the rebind at a directory that does not exist: mktemp fails, and the failure must be loud
# under its own stage name rather than leaving the mapper open with nothing mounted.
umount "$SH_DIR/mnt" >/dev/null 2>&1
render_reopen "$SH_DIR/byid" "$SH_DIR/mnt" "$SH_DIR/no-such-dir/fstab" "$SH_DIR/reopen-badfstab.sh"
: > "$TMPROOT/logger.log"
R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="" LIBMOUNT_FSTAB="$SH_DIR/no-such-dir/fstab" bash "$SH_DIR/reopen-badfstab.sh" > "$SH_DIR/run4.log" 2>&1 || R_RC=$?
if [ "$R_RC" -ne 0 ] && grep -qF 'stage=reopen_fstab' "$TMPROOT/logger.log"; then ok "SH4 an unwritable fstab fails loudly under reopen_fstab"; else no "SH4 fstab-write failure: rc=$R_RC, no reopen_fstab emit — a silent half-mount"; fi
if ! mountpoint -q "$SH_DIR/mnt"; then ok "SH4 nothing was mounted on the fstab failure"; else no "SH4 the failed fstab write still mounted"; fi
cryptsetup close inngest-redis >/dev/null 2>&1

# ── SH5: mounted from the WRONG source — converge, never no-op ───────────────────────────────
# The stale-generated-unit post-state: $SH_DIR/mnt is mounted, but NOT from the arm-verified
# device. ensure_mount must umount the wrong source and converge to the mapper — a bare
# mountpoint -q match must never accept it. tmpfs is the cheapest wrong source (no device prep).
printf '%s' "$KEY" | cryptsetup luksOpen --key-file - "$L_RAW" inngest-redis >/dev/null 2>&1 || unavailable "could not re-open the mapper for SH5"
mount -t tmpfs tmpfs "$SH_DIR/mnt" || unavailable "could not mount the wrong-source tmpfs at $SH_DIR/mnt"
: > "$TMPROOT/logger.log"; : > "$TMPROOT/systemctl.log"
R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="" LIBMOUNT_FSTAB="$SH_FSTAB" bash "$SH_DIR/reopen.sh" > "$SH_DIR/run5.log" 2>&1 || R_RC=$?
if [ "$R_RC" -eq 0 ] && [ "$(findmnt -no SOURCE "$SH_DIR/mnt" 2>/dev/null)" = "/dev/mapper/inngest-redis" ]; then ok "SH5 a wrong-source mount was umounted and converged to the verified mapper"; else no "SH5 rc=$R_RC source=$(findmnt -no SOURCE "$SH_DIR/mnt" 2>/dev/null || echo unmounted)"; sed -n '1,10p' "$SH_DIR/run5.log" >&2; fi
if [ "$(fstab_count "$SH_FSTAB" "$SH_DIR/mnt")" -eq 1 ]; then ok "SH5 fstab still carries exactly one line after the convergence"; else no "SH5 fstab line count drifted"; fi
if grep -qF 'daemon-reload' "$TMPROOT/systemctl.log"; then ok "SH5 daemon-reload ran after the fstab install (the systemctl recorder is live)"; else no "SH5 no daemon-reload recorded — the generated unit keeps the stale What="; fi
umount "$SH_DIR/mnt" >/dev/null 2>&1
cryptsetup close inngest-redis >/dev/null 2>&1

# ── SH6: congruent mount but the fstab line was LOST — heal the anchor, skip the mount ────────
# A death between the stage's mount and its fstab_set leaves /mnt/data correctly mounted but
# unanchored — next boot would have nothing to mount against. ensure_mount must rewrite the line
# WITHOUT touching the live mount.
printf '%s' "$KEY" | cryptsetup luksOpen --key-file - "$L_RAW" inngest-redis >/dev/null 2>&1 || unavailable "could not re-open the mapper for SH6"
mount /dev/mapper/inngest-redis "$SH_DIR/mnt" || unavailable "could not mount the mapper for SH6"
awk -v mp="$SH_DIR/mnt" '$1 ~ /^#/ || $2 != mp' "$SH_FSTAB" > "$SH_FSTAB.tmp" && mv "$SH_FSTAB.tmp" "$SH_FSTAB"
: > "$TMPROOT/logger.log"; : > "$TMPROOT/systemctl.log"
R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="" LIBMOUNT_FSTAB="$SH_FSTAB" bash "$SH_DIR/reopen.sh" > "$SH_DIR/run6.log" 2>&1 || R_RC=$?
if [ "$R_RC" -eq 0 ] && mountpoint -q "$SH_DIR/mnt" && [ "$(findmnt -no SOURCE "$SH_DIR/mnt" 2>/dev/null)" = "/dev/mapper/inngest-redis" ]; then ok "SH6 the congruent mount stayed mounted through the heal"; else no "SH6 rc=$R_RC or the mount was lost"; fi
if grep -qF 'fstab line healed' "$TMPROOT/logger.log"; then ok "SH6 the heal emitted reopen_mount with the anchor-heal detail"; else no "SH6 no anchor-heal emit"; fi
if [ "$(fstab_count "$SH_FSTAB" "$SH_DIR/mnt")" -eq 1 ]; then ok "SH6 the lost fstab line was restored (exactly one)"; else no "SH6 fstab count after heal: $(fstab_count "$SH_FSTAB" "$SH_DIR/mnt")"; fi
if grep -qF 'daemon-reload' "$TMPROOT/systemctl.log"; then ok "SH6 daemon-reload ran on the fstab heal"; else no "SH6 no daemon-reload recorded"; fi
umount "$SH_DIR/mnt" >/dev/null 2>&1
cryptsetup close inngest-redis >/dev/null 2>&1

# ── SH7: benign congruent TOCTOU race during daemon-reload -> mount "$2" (Ref #13777) ─────────
# Reproduces Ubuntu 26.04 run 51847316775 on a real kernel: mapper is open, $SH_DIR/mnt is
# unmounted at T0, then mnt-data.mount wins the race during daemon-reload so real `mount "$2"`
# exits 32 (already mounted). ensure_mount must re-verify congruent top-layer mount and exit 0.
printf '%s' "$KEY" | cryptsetup luksOpen --key-file - "$L_RAW" inngest-redis >/dev/null 2>&1 || unavailable "could not re-open the mapper for SH7"
SH7_HOOK="$SH_DIR/sh7-hook.sh"
printf '#!/usr/bin/env bash\nset -euo pipefail\nmount /dev/mapper/inngest-redis "%s"\n' "$SH_DIR/mnt" > "$SH7_HOOK"
chmod 0755 "$SH7_HOOK"
rm -f "${SH7_HOOK}.fired"
: > "$TMPROOT/logger.log"; : > "$TMPROOT/systemctl.log"
R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="" LIBMOUNT_FSTAB="$SH_FSTAB" INNGEST_TEST_SYSTEMCTL_HOOK="$SH7_HOOK" bash "$SH_DIR/reopen.sh" > "$SH_DIR/run7.log" 2>&1 || R_RC=$?
if [ -f "${SH7_HOOK}.fired" ]; then ok "SH7 daemon-reload race hook fired inside the TOCTOU window"; else no "SH7 daemon-reload race hook did not fire"; fi
if [ "$R_RC" -eq 0 ]; then ok "SH7 reopen.sh converged on benign rc=32 mount race (exit 0)"; else no "SH7 benign rc=32 race failed rc=$R_RC"; sed -n '1,12p' "$SH_DIR/run7.log" >&2; fi
_sh7_top="$(findmnt -no SOURCE "$SH_DIR/mnt" 2>/dev/null | tail -1 || true)"
if mountpoint -q "$SH_DIR/mnt" && [ -n "$_sh7_top" ] && [ "$(readlink -f -- "$_sh7_top")" = "$(readlink -f -- /dev/mapper/inngest-redis)" ] && [ -f "$SH_DIR/mnt/canary" ]; then ok "SH7 /mnt/data stayed congruently mounted from the mapper with canary readable"; else no "SH7 mount state invalid after race (top='${_sh7_top}')"; fi
if grep -qE 'stage=reopen_mount rc=0 .*already mounted at .* \(raced\)' "$TMPROOT/logger.log"; then ok "SH7 logger recorded stage=reopen_mount rc=0 with (raced) detail"; else no "SH7 missing (raced) reopen_mount emit in logger.log"; fi
if [ "$(fstab_count "$SH_FSTAB" "$SH_DIR/mnt")" -eq 1 ]; then ok "SH7 fstab stayed at exactly one line"; else no "SH7 fstab count=$(fstab_count "$SH_FSTAB" "$SH_DIR/mnt")"; fi
umount "$SH_DIR/mnt" >/dev/null 2>&1
cryptsetup close inngest-redis >/dev/null 2>&1

# ── SH8: stacked wrong-top absolute block device rc=32 race -> fail closed (Ref #13777) ───────
# Uses unformatted LUKS mapper L_E (isolated $SH_DIR/byid8 + reopen8.sh) so real `mount "$2"`
# deterministically exits 32 (EINVAL) instead of stacking a 3rd ext4 layer on Linux 6.8+, while
# the daemon-reload hook builds a real 2-layer stack (tmpfs bottom, real absolute block device
# $L_EXT4 top) — exercising BOTH tail -1 AND [ "$_em_rs" = "$_em_rw" ] against a real kernel mount.
mkdir -p "$SH_DIR/byid8"
ln -sf "$L_E" "$SH_DIR/byid8/scsi-0HC_Volume_${LUKS_ID}"
render_reopen "$SH_DIR/byid8" "$SH_DIR/mnt" "$SH_FSTAB" "$SH_DIR/reopen8.sh"
printf '%s' "$KEY" | cryptsetup luksOpen --key-file - "$L_E" inngest-redis >/dev/null 2>&1 || unavailable "could not open unformatted L_E for SH8"
SH8_HOOK="$SH_DIR/sh8-hook.sh"
printf '#!/usr/bin/env bash\nset -euo pipefail\nmount -t tmpfs tmpfs "%s"\nmount "%s" "%s"\n' "$SH_DIR/mnt" "$L_EXT4" "$SH_DIR/mnt" > "$SH8_HOOK"
chmod 0755 "$SH8_HOOK"
rm -f "${SH8_HOOK}.fired"
: > "$TMPROOT/logger.log"; : > "$TMPROOT/systemctl.log"
R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="" LIBMOUNT_FSTAB="$SH_FSTAB" INNGEST_TEST_SYSTEMCTL_HOOK="$SH8_HOOK" bash "$SH_DIR/reopen8.sh" > "$SH_DIR/run8.log" 2>&1 || R_RC=$?
_sh8_stack="$(findmnt -no SOURCE "$SH_DIR/mnt" 2>/dev/null || true)"
_sh8_bot="$(printf '%s\n' "$_sh8_stack" | sed -n '1p')"
_sh8_top="$(printf '%s\n' "$_sh8_stack" | tail -1)"
if [ -f "${SH8_HOOK}.fired" ] && [ "$_sh8_bot" = "tmpfs" ] && [ "$_sh8_top" = "$L_EXT4" ] && [ "$_sh8_top" != "$_sh8_bot" ]; then ok "SH8 hook fired and stacked absolute block device $L_EXT4 over tmpfs (top!=bottom verified)"; else no "SH8 stacked mount fixture mismatch (fired=$([ -f "${SH8_HOOK}.fired" ] && echo yes || echo no) bot='${_sh8_bot}' top='${_sh8_top}' want='${L_EXT4}')"; fi
if [ "$R_RC" -ne 0 ]; then ok "SH8 stacked wrong-top rc=32 race failed closed (rc=$R_RC)"; else no "SH8 FAIL-OPEN: stacked $L_EXT4 accepted as congruent"; fi
if grep -qE "stage=reopen_mount rc=32 .*top=${L_EXT4}" "$TMPROOT/logger.log"; then ok "SH8 logger recorded stage=reopen_mount rc=32 with top=${L_EXT4}"; else no "SH8 missing stage=reopen_mount rc=32 top=${L_EXT4} in logger.log"; fi
_u8=0
while [ "$_u8" -lt 4 ] && mountpoint -q "$SH_DIR/mnt" 2>/dev/null; do
  umount "$SH_DIR/mnt" >/dev/null 2>&1 || break
  _u8=$((_u8 + 1))
done
if ! mountpoint -q "$SH_DIR/mnt"; then ok "SH8 bounded double-umount cleared stacked mount cleanly"; else no "SH8 stacked mount survived bounded umount cleanup"; fi
cryptsetup close inngest-redis >/dev/null 2>&1

# ── SH9: genuine unmounted rc=32 failure (unformatted LUKS mapper) -> fail closed (Ref #13777) ─
# Isolated $SH_DIR/byid9 + reopen9.sh points LUKS_ID at unformatted L_E so open_as backing_is
# validates L_E without poisoning $SH_DIR/byid; real `mount "$2"` fails rc=32 while unmounted.
mkdir -p "$SH_DIR/byid9"
ln -sf "$L_E" "$SH_DIR/byid9/scsi-0HC_Volume_${LUKS_ID}"
render_reopen "$SH_DIR/byid9" "$SH_DIR/mnt" "$SH_FSTAB" "$SH_DIR/reopen9.sh"
printf '%s' "$KEY" | cryptsetup luksOpen --key-file - "$L_E" inngest-redis >/dev/null 2>&1 || unavailable "could not open unformatted L_E for SH9"
: > "$TMPROOT/logger.log"; : > "$TMPROOT/systemctl.log"
R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="" LIBMOUNT_FSTAB="$SH_FSTAB" bash "$SH_DIR/reopen9.sh" > "$SH_DIR/run9.log" 2>&1 || R_RC=$?
if [ "$R_RC" -ne 0 ]; then ok "SH9 unformatted mapper rc=32 mount failure failed closed (rc=$R_RC)"; else no "SH9 FAIL-OPEN: unformatted mapper rc=32 exited 0"; fi
if ! mountpoint -q "$SH_DIR/mnt"; then ok "SH9 target stayed unmounted on genuine rc=32 failure"; else no "SH9 target unexpectedly mounted"; fi
if grep -qE 'stage=reopen_mount rc=32 .*top=unmounted' "$TMPROOT/logger.log"; then ok "SH9 logger recorded stage=reopen_mount rc=32 with top=unmounted"; else no "SH9 missing stage=reopen_mount rc=32 top=unmounted in logger.log"; fi
cryptsetup close inngest-redis >/dev/null 2>&1

# ── SH10: non-32 exit code while congruently mounted -> fail closed (Ref #13777) ──────────────
# Capture real mount BEFORE adding $SH10_BIN so the daemon-reload hook mounts the real mapper
# while ensure_mount's `mount "$2"` hits an exact-argv stub returning rc=2 (scoped inline PATH).
_REAL_MOUNT="$(command -v mount)" || unavailable "command -v mount failed for SH10"
printf '%s' "$KEY" | cryptsetup luksOpen --key-file - "$L_RAW" inngest-redis >/dev/null 2>&1 || unavailable "could not re-open the mapper for SH10"
SH10_BIN="$SH_DIR/sh10-bin"; mkdir -p "$SH10_BIN"
SH10_HOOK="$SH_DIR/sh10-hook.sh"
printf '#!/usr/bin/env bash\nset -euo pipefail\n"%s" /dev/mapper/inngest-redis "%s"\n' "$_REAL_MOUNT" "$SH_DIR/mnt" > "$SH10_HOOK"
chmod 0755 "$SH10_HOOK"
printf '#!/usr/bin/env bash\n[ "$#" -eq 1 ] && [ "$1" = "%s" ] || exit 64\n: > "%s/sh10-mount.fired"\nexit 2\n' "$SH_DIR/mnt" "$SH_DIR" > "$SH10_BIN/mount"
chmod 0755 "$SH10_BIN/mount"
rm -f "${SH10_HOOK}.fired" "$SH_DIR/sh10-mount.fired"
: > "$TMPROOT/logger.log"; : > "$TMPROOT/systemctl.log"
R_RC=0
PATH="$SH10_BIN:$PATH" INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="" LIBMOUNT_FSTAB="$SH_FSTAB" INNGEST_TEST_SYSTEMCTL_HOOK="$SH10_HOOK" bash "$SH_DIR/reopen.sh" > "$SH_DIR/run10.log" 2>&1 || R_RC=$?
if [ -f "${SH10_HOOK}.fired" ] && [ -f "$SH_DIR/sh10-mount.fired" ]; then ok "SH10 daemon-reload hook and exact-argv mount rc=2 stub both fired"; else no "SH10 missing fired marker (hook=$([ -f "${SH10_HOOK}.fired" ] && echo yes || echo no) mount=$([ -f "$SH_DIR/sh10-mount.fired" ] && echo yes || echo no))"; fi
if [ "$R_RC" -ne 0 ]; then ok "SH10 non-32 mount exit rc=2 failed closed even while congruently mounted (rc=$R_RC)"; else no "SH10 FAIL-OPEN: non-32 rc=2 accepted as congruent race"; fi
_sh10_top="$(findmnt -no SOURCE "$SH_DIR/mnt" 2>/dev/null | tail -1 || true)"
if mountpoint -q "$SH_DIR/mnt" && [ -n "$_sh10_top" ] && [ "$(readlink -f -- "$_sh10_top")" = "$(readlink -f -- /dev/mapper/inngest-redis)" ]; then ok "SH10 mount was congruently active during rc=2 refusal (proves rc=32 gate is load-bearing)"; else no "SH10 target was not congruently mounted (top='${_sh10_top}')"; fi
if grep -qE 'stage=reopen_mount rc=2 ' "$TMPROOT/logger.log"; then ok "SH10 logger recorded stage=reopen_mount rc=2"; else no "SH10 missing stage=reopen_mount rc=2 in logger.log"; fi
umount "$SH_DIR/mnt" >/dev/null 2>&1
cryptsetup close inngest-redis >/dev/null 2>&1

# ── SH11: read-only congruent mount on rc=32 -> fail closed via [ -w "$2" ] (Ref #13777) ──────
# Hook mounts real /dev/mapper/inngest-redis -o ro at $SH_DIR/mnt; real `mount "$2"` (rw) exits 32
# (EBUSY). Linux access(W_OK) returns EROFS even for uid=0 on MS_RDONLY, so [ -w "$2" ] must fail closed.
printf '%s' "$KEY" | cryptsetup luksOpen --key-file - "$L_RAW" inngest-redis >/dev/null 2>&1 || unavailable "could not re-open the mapper for SH11"
SH11_HOOK="$SH_DIR/sh11-hook.sh"
printf '#!/usr/bin/env bash\nset -euo pipefail\nmount -o ro /dev/mapper/inngest-redis "%s"\n' "$SH_DIR/mnt" > "$SH11_HOOK"
chmod 0755 "$SH11_HOOK"
rm -f "${SH11_HOOK}.fired"
: > "$TMPROOT/logger.log"; : > "$TMPROOT/systemctl.log"
R_RC=0
INNGEST_REDIS_LUKS_KEY="$KEY" INNGEST_LUKS_ACTIVE_VOLUME_ID="" LIBMOUNT_FSTAB="$SH_FSTAB" INNGEST_TEST_SYSTEMCTL_HOOK="$SH11_HOOK" bash "$SH_DIR/reopen.sh" > "$SH_DIR/run11.log" 2>&1 || R_RC=$?
if [ -f "${SH11_HOOK}.fired" ]; then ok "SH11 daemon-reload ro-mount hook fired"; else no "SH11 daemon-reload ro-mount hook did not fire"; fi
if [ "$R_RC" -ne 0 ]; then ok "SH11 read-only congruent mount rc=32 failed closed (rc=$R_RC)"; else no "SH11 FAIL-OPEN: read-only congruent mount accepted as healthy (raced)"; fi
if grep -qE 'stage=reopen_mount rc=32 .*top=/dev/mapper/inngest-redis' "$TMPROOT/logger.log"; then ok "SH11 logger recorded stage=reopen_mount rc=32 with top=/dev/mapper/inngest-redis"; else no "SH11 missing stage=reopen_mount rc=32 top=/dev/mapper/inngest-redis in logger.log"; fi
umount "$SH_DIR/mnt" >/dev/null 2>&1
cryptsetup close inngest-redis >/dev/null 2>&1

# ── The mount guard's two states, behaviourally ─────────────────────────────────
# Extracted from inngest-redis-bootstrap.sh and driven directly. A guard that only ever runs on a
# host is a guard nothing can falsify.
GUARD_SRC="$TMPROOT/mount-guard.src.sh"
awk "/^install -m 0755 \/dev\/stdin \/usr\/local\/bin\/inngest-redis-mount-guard.sh.*'GUARDEOF'\$/{f=1;next} /^GUARDEOF\$/{f=0} f" "$REDIS_BOOTSTRAP" > "$GUARD_SRC"
if [ -s "$GUARD_SRC" ]; then ok "GUARD extracts from inngest-redis-bootstrap.sh"; else no "GUARD could not be extracted — the cases below would be vacuous"; fi
# A POSITIVE CONTROL ON THE EXTRACTION, the same shape as G10's in the dark gate: a range that ran
# to EOF or stopped early is still non-empty, and every negative arm below would pass on it.
if [ "$(grep -cE '^[[:space:]]*(exit 1|exit 0)' "$GUARD_SRC")" -ge 5 ]; then ok "GUARD extraction captured the whole guard (>=5 exit arms)"; else no "GUARD extraction looks truncated — $(grep -cE '^[[:space:]]*exit' "$GUARD_SRC") exit arms"; fi

# render_guard <mapper> <mount> <envfile> <out>
# The guard hardcodes three absolute paths, so driving it as-is can only ever reach the two states
# this host happens to be in. Rebinding them is what makes the other three reachable — including
# BOTH must-ALLOW directions, whose absence let a guard mutated to "refuse whenever the mapper
# exists" pass every arm that existed.
render_guard() {
  sed -e "s|^MAPPER=/dev/mapper/inngest-redis\$|MAPPER=$1|" \
      -e "s|^MOUNT=/mnt/data\$|MOUNT=$2|" \
      -e "s|^ENVFILE=/etc/default/inngest-server\$|ENVFILE=$3|" \
      "$GUARD_SRC" > "$4"
  # Assert the rebinding TOOK. A sed that matched nothing leaves the guard pointed at the real
  # host paths, where every case below reads whatever this machine happens to be.
  if grep -qF "MAPPER=$1" "$4" && grep -qF "MOUNT=$2" "$4" && grep -qF "ENVFILE=$3" "$4"; then
    ok "GUARD render rebound all three paths"
  else
    no "GUARD render did not rebind — the guard still points at the real host paths"
  fi
}

G_MNT="$TMPROOT/g-mnt";   mkdir -p "$G_MNT"
G_ENV="$TMPROOT/g-env"
G_MAPPER_ABSENT="$TMPROOT/g-no-such-mapper"

guard_case() {  # guard_case <label> <want-rc> <mapper> <mount> <envfile>
  local label="$1" want="$2"; shift 2
  local g="$TMPROOT/guard-$$-${RANDOM}.sh"
  render_guard "$1" "$2" "$3" "$g"
  local rc=0; bash "$g" >"$g.log" 2>&1 || rc=$?
  if [ "$rc" -eq "$want" ]; then ok "$label (rc=$rc as designed)"; else no "$label expected rc=$want, got rc=$rc"; sed -n '1,5p' "$g.log" >&2; fi
}

# STATE A — no mapper, identity is the WEB project => inert. The positive-identity scoping, driven
# with the file PRESENT and carrying a real other-project value, rather than by its absence.
printf 'DOPPLER_PROJECT=soleur-web-platform\n' > "$G_ENV"
guard_case "GUARD is inert on the web host (positive other-project identity)" 0 "$G_MAPPER_ABSENT" "$G_MNT" "$G_ENV"

# STATE B — no mapper, DEDICATED identity, /mnt/data NOT a mountpoint => refuse. The pre-recut
# failure the guard exists for: cloud-init's mount never happened and the AOF would land on root.
printf 'DOPPLER_PROJECT=soleur-inngest\n' > "$G_ENV"
guard_case "GUARD refuses on the dedicated host when /mnt/data is not a mountpoint" 1 "$G_MAPPER_ABSENT" "$G_MNT" "$G_ENV"

# STATE C — no mapper, DEDICATED identity, /mnt/data IS mounted => ALLOW. THE PRE-RECUT STEADY
# STATE, and a must-PASS direction that had no arm at all: a guard hardened into "always refuse
# without a mapper" would deadlock the very cutover this apparatus exists to enable, and would
# have passed every case that existed.
L_PRE="$(new_loop pre ext4)"
mount "$L_PRE" "$G_MNT" >/dev/null 2>&1 || unavailable "could not mount the pre-recut fixture"
CLEAN_MOUNTS+=("$G_MNT")
guard_case "GUARD ALLOWS the pre-recut steady state (plaintext ext4, mounted)" 0 "$G_MAPPER_ABSENT" "$G_MNT" "$G_ENV"
umount "$G_MNT" >/dev/null 2>&1

# STATE D — an env file that EXISTS but carries no DOPPLER_PROJECT => refuse. This arm exited 0
# before review: `proj=""` fell through to the `|| exit 0` that was written for the web host, so a
# dedicated host whose env file failed to write was waved through by the guard meant to catch it.
: > "$G_ENV"
guard_case "GUARD refuses an env file with no DOPPLER_PROJECT (identity unreadable is not a licence)" 1 "$G_MAPPER_ABSENT" "$G_MNT" "$G_ENV"
printf 'DOPPLER_PROJECT=soleur-inngest\n' > "$G_ENV"

# STATE E — mapper open, /mnt/data mounted FROM IT => ALLOW. The post-recut steady state; the
# second must-PASS direction, and the one that makes the two mapper refusals below meaningful
# rather than "this guard refuses whenever a mapper exists".
printf '%s' "$KEY" | cryptsetup luksOpen --key-file - "$L_RAW" inngest-redis >/dev/null 2>&1 || unavailable "could not reopen the mapper for the guard cases"
mount /dev/mapper/inngest-redis "$G_MNT" >/dev/null 2>&1 || unavailable "could not mount the mapper for the guard cases"
CLEAN_MOUNTS+=("$G_MNT")
guard_case "GUARD ALLOWS the post-recut steady state (mounted from the mapper)" 0 /dev/mapper/inngest-redis "$G_MNT" "$G_ENV"
umount "$G_MNT" >/dev/null 2>&1

# STATE F — mapper open, /mnt/data not a mountpoint => refuse, WITHOUT any identity read. The arm
# that cannot be disarmed by an unreadable env file: point ENVFILE at a path that does not exist
# and it must still refuse.
guard_case "GUARD refuses with the mapper open and /mnt/data unmounted, with NO readable identity" 1 /dev/mapper/inngest-redis "$G_MNT" "$TMPROOT/g-env-absent"

# STATE G — mapper open, /mnt/data mounted from something ELSE => refuse.
mount "$L_PRE" "$G_MNT" >/dev/null 2>&1 || unavailable "could not mount the wrong-source fixture"
CLEAN_MOUNTS+=("$G_MNT")
guard_case "GUARD refuses when /mnt/data is mounted from the WRONG device" 1 /dev/mapper/inngest-redis "$G_MNT" "$G_ENV"
umount "$G_MNT" >/dev/null 2>&1
cryptsetup close inngest-redis >/dev/null 2>&1

# ═══ FLOOR ══════════════════════════════════════════════════════════════════════
# Self-contained: bash builtins and this suite's own counters only. A floor that lives in a helper
# is silenced by the same move that silences the arms it guards.
# THE FLOOR IS NOW MEASURED, not projected. The first CI run (the first time this suite ever
# executed — it needs root, which the authoring machine does not have) reported 42 assertions
# against a projected 48. The projection over-counted: it treated a few if/else assertion pairs as
# two sites and assumed every branch of the BOOT2 mount block runs.
#
# 42 is taken as the floor only because the discrepancy is fully accounted for. Four arms DID fail
# on that run, and the rule this comment previously stated — do not lower a floor to match a suite
# that may have lost arms — is why that matters. Each failure was diagnosed and fixed, and none of
# the four fixes adds or removes an assertion:
#
#   ARM1 / ARM2 / ARM3 returned rc 1 while doing their work correctly (device mounted, LUKS header
#     written, canary intact). Cause: the stage's `trap luks_err EXIT` ended in an unconditional
#     `exit 1`, so a SUCCESSFUL stage re-entered the handler and reported itself failed. That is a
#     production defect in cloud-init-inngest.yml, not a test defect, and it is fixed there.
#   BOOT2's no-passphrase arm grepped the script's STDOUT for `reopen_key_missing`. The token is
#     written by `logger`, which this suite stubs as a recorder — so the assertion looked for it in
#     a stream it was never written to. Fixed here.
#
# So the arm COUNT was never in question; four of the 42 were reporting failures. If a later run
# reds on this floor, apply the same discipline: account for the difference before touching it.
#
# 42 -> 85 (#6894), a PROJECTION; the first measured run since is CI run 38219874443 (2026-10-12): 90 passed, 0 failed.
#
# 90 -> 79 (#9786), PROJECTED from that measured baseline by per-arm accounting, NOT yet measured: the authoring
# machine has no passwordless sudo, so this suite did not run there. It must be confirmed against the first CI run
# and, if it differs, the difference accounted for arm by arm before the literal moves.
#   removed (-34): ARM1 4, ARM1b 3, REG 6, ST1 7, ST2 3, ST3 4 (the plaintext mount, its ext4 refusal and
#     the staging block); PTR1 no-staging-mapper + plaintext-backstop rows 2; the old PTR3 (a pointer to the plaintext
#     volume) 3; BOOT2-PTR "opens nothing else" 1; BOOT2-STG 1.
#   added (+23): UNP3 4 (ext4 refuses), ARM3 mode=unpointed row 1, UNP5 5 (prd refuses to format), UNP4 4 (reopen
#     unit, no pointer), PTR1 mode=pointer row 1, the new PTR3 4 (third id, decoy untouched), PTR3b 2 (retired id),
#     BOOT2-PTR3 2 (reopen unit refuses a third id).
#   90 - 34 + 23 = 79. Every counted assertion is on the success path, so the count is exact, not a lower bound.
#
# 79 -> 82 (#9786 review fix round), also PROJECTED, and corrected by the round-1 fix-round seats (security,
# test-design and code-quality each read the first version of this comment as one low): ARM0 "nothing created at the
# absent alias" row deleted (-1: the harness never creates that alias when the volume is absent, so it could not
# fail); UNP5 gains the stage=unpointed_raw_refused failure-row assertion (+1); UNP5b is new (+3: the run_arm rc row,
# the refusal text, the device untouched; the refusal is an allowlist, so a non-rehearsal non-prd config must
# refuse too). PTR1 now renders under `prd` with no count change. Net -1 + 1 + 3 = +3 -> 79 + 3 = 82.
#
# MERGE with #10217 (which carried 127 measured on main): every #10217 arm survives the strip — W1-W4 (+16:
# five, six, four and one), the BOOT2 rebind assert (+1) and SH1-SH6 (+20: six, three, two, two, three, four).
# The two-volume callers were re-keyed to the one LUKS volume (L_RAW plays the store in every arm, including
# W1's late-attaching link), and BOOT2-STG plus the "opens nothing else" staging-mapper row went with the
# machinery they pinned. 82 + 16 + 1 + 20 = 119, PROJECTED the same way the 82 was.
#
# FIRST PRIVILEGED CI RUN measured 116: the projected 119 double-counted a duplicated BOOT2-PTR block that
# the merge left in (a stale 2-arg render_reopen arm that could only crash, removed in the resync fix) —
# its mount/canary pair was netted against the restored survival assertions on the ensure_mount path. The
# account: stale block carried reopen+mount+canary+absent = 4 assert sites, the dedup kept reopen + restored
# canary/mount pair + absent-volume arm = 117 measured (the mountpoint if/else emits exactly one assertion per run). Floor moved to the MEASURED 117.
# Ref #13777: 117 -> 136, PROJECTED by per-arm accounting (+19: SH7 +5, SH8 +4, SH9 +3, SH10 +4,
# SH11 +3; to be confirmed on the privileged deploy-script-tests-fixed CI run).
if [ "$executed" -lt 136 ]; then
  fail=$((fail + 1))
  printf 'FAIL - ANTI-VACUITY: only %s assertions ran, floor is 136. Arms were deleted, skipped, or the suite exited early.\n' "$executed" >&2
  exit 1
else
  printf 'ok   - anti-vacuity floor: %s assertions ran (floor 136)\n' "$executed"
fi

echo ""
echo "=== inngest-redis-luks-loopback.test.sh: ${pass} passed, ${fail} failed ==="
[ "$fail" -eq 0 ]
