#!/bin/bash
# Gate G1 Layer 2 disposable LUKS rehearsal — Phase A (SEED) (Ref #14081).
#
# Runs on a throwaway Hetzner host attached to a fresh synthetic volume (automount = false).
# Proves clean raw-device attach, formats LUKS2 (aes-xts-plain64, 512-bit), writes a synthetic
# sentinel file, captures LUKS2 UUID + LUKS2 header SHA-256 + sentinel SHA-256, cleanly unmounts
# and closes /dev/mapper/workspaces, emits a secret-free structured event to Better Stack Logs,
# and powers off. Zero SSH, zero production credentials, zero production volume references.
#
# Rendered by Terraform templatefile(): shell variable braces are written $${...}.
set -uo pipefail
umask 077

DEV="/dev/disk/by-id/scsi-0HC_Volume_${volume_id}"
MNT="/mnt/data"
MAPPER_NAME="workspaces"
MAPPER_DEV="/dev/mapper/$${MAPPER_NAME}"
BS_URL='${betterstack_ingest_url}'
HOST_LABEL='${host_name}'
RUN_ID='${run_id}'
SENTINEL_HEX='${sentinel_hex}'
readonly BS_URL_PINNED="https://s2457081.eu-fsn-3.betterstackdata.com/"

if [ "$${BS_URL}" != "$${BS_URL_PINNED}" ] || [[ ! "$${HOST_LABEL}" =~ ^soleur-web1-luks-rehearsal-[0-9]+-seed$ ]]; then
  echo "web1-luks-rehearsal seed: refusing — ingest URL or host label does not match pinned contract" >&2
  exit 1
fi

KEY_FILE="$(mktemp /dev/shm/rehearsal-luks-key.XXXXXX)"
HDR_FILE="$(mktemp /dev/shm/rehearsal-luks-hdr.XXXXXX)"
cleanup() {
  shred -u "$${KEY_FILE}" 2>/dev/null || rm -f "$${KEY_FILE}"
  shred -u "$${HDR_FILE}" 2>/dev/null || rm -f "$${HDR_FILE}"
}
trap cleanup EXIT

emit() {
  local stage="$1" level="$2" detail="$3"
  printf 'header = "Authorization: Bearer %s"\n' '${betterstack_logs_token}' \
    | curl --disable --noproxy '*' --connect-timeout 5 -m 10 -sf -X POST "$${BS_URL}" \
        -K - \
        -H 'Content-Type: application/json' \
        --data-raw "{\"message\":\"SOLEUR_WEB1_LUKS_REHEARSAL phase=seed run_id=$${RUN_ID} stage=$${stage} $${detail}\",\"level\":\"$${level}\",\"host_name\":\"$${HOST_LABEL}\"}" \
        >/dev/null 2>&1 || true
}

emit start info "status=started"

export DEBIAN_FRONTEND=noninteractive
if ! apt-get update -qq || ! apt-get install -y -qq cryptsetup e2fsprogs util-linux >/dev/null 2>&1; then
  emit deps fatal "status=failed reason=apt_install_failed"
  exit 1
fi

ATTACH_START="$(date +%s)"
ATTACHED=0
for _i in $(seq 1 60); do
  if [ -b "$${DEV}" ]; then
    ATTACHED=1
    break
  fi
  sleep 5
done
ATTACH_END="$(date +%s)"
ATTACH_SECONDS=$((ATTACH_END - ATTACH_START))
if [ "$${ATTACHED}" -ne 1 ] || [ "$${ATTACH_SECONDS}" -ge 300 ]; then
  emit attach fatal "status=failed attach_seconds=$${ATTACH_SECONDS}"
  exit 1
fi

if [ -n "$(findmnt -rn -S "$${DEV}" 2>/dev/null || true)" ]; then
  emit automount_check fatal "status=failed reason=unexpected_automount"
  exit 1
fi

RAW_FS="$(blkid -o value -s TYPE "$${DEV}" 2>/dev/null || true)"
if [ -n "$${RAW_FS}" ]; then
  emit raw_check fatal "status=failed reason=device_not_blank fs_type=$${RAW_FS}"
  exit 1
fi

printf '%s' '${luks_passphrase}' > "$${KEY_FILE}"
chmod 0400 "$${KEY_FILE}"

if ! cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --hash sha256 --key-file "$${KEY_FILE}" "$${DEV}"; then
  emit format fatal "status=failed reason=luks_format_failed"
  exit 1
fi

LUKS_UUID="$(cryptsetup luksUUID "$${DEV}" 2>/dev/null | tr -d '[:space:]')"
if [ -z "$${LUKS_UUID}" ]; then
  emit header fatal "status=failed reason=missing_luks_uuid"
  exit 1
fi

rm -f "$${HDR_FILE}"
if ! cryptsetup luksHeaderBackup "$${DEV}" --header-backup-file "$${HDR_FILE}"; then
  emit header fatal "status=failed reason=header_backup_failed"
  exit 1
fi
HEADER_SHA256="$(sha256sum "$${HDR_FILE}" | awk '{print $1}')"
shred -u "$${HDR_FILE}" 2>/dev/null || rm -f "$${HDR_FILE}"

if ! cryptsetup open --type luks2 --key-file "$${KEY_FILE}" "$${DEV}" "$${MAPPER_NAME}"; then
  emit open fatal "status=failed reason=luks_open_failed"
  exit 1
fi

if ! mkfs.ext4 -q -F "$${MAPPER_DEV}"; then
  emit mkfs fatal "status=failed reason=mkfs_failed"
  exit 1
fi

mkdir -p "$${MNT}"
if ! mount -o rw "$${MAPPER_DEV}" "$${MNT}"; then
  emit mount fatal "status=failed reason=mount_failed"
  exit 1
fi

SENTINEL_PATH="$${MNT}/.web1-luks-rehearsal-sentinel"
printf 'web1-luks-rehearsal run=%s token=%s\n' "$${RUN_ID}" "$${SENTINEL_HEX}" > "$${SENTINEL_PATH}"
sync -f "$${SENTINEL_PATH}"
SENTINEL_SHA256="$(sha256sum "$${SENTINEL_PATH}" | awk '{print $1}')"

if ! umount "$${MNT}"; then
  emit umount fatal "status=failed reason=umount_failed"
  exit 1
fi
if ! cryptsetup close "$${MAPPER_NAME}"; then
  emit close fatal "status=failed reason=cryptsetup_close_failed"
  exit 1
fi

emit complete info "status=ok attach_seconds=$${ATTACH_SECONDS} automount_observed=false luks_uuid=$${LUKS_UUID} header_sha256=$${HEADER_SHA256} sentinel_sha256=$${SENTINEL_SHA256}"
cleanup
echo o > /proc/sysrq-trigger
sleep 60
exit 1
