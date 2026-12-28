#!/bin/bash
# Gate G1 Layer 2 disposable LUKS rehearsal — Phase B (ADOPT) (Ref #14081).
#
# Runs on a fresh throwaway Hetzner host after the synthetic LUKS2 volume was detached from
# the Phase A seed host and re-attached with automount = false. Proves live Hetzner server-side:
#   1. <300s attach latency on /dev/disk/by-id/scsi-0HC_Volume_<id>
#   2. Zero server-side automount (findmnt empty before cryptsetup open)
#   3. Zero re-format/overwrite (blkid TYPE == crypto_LUKS)
#   4. Byte-identical LUKS2 UUID and LUKS2 header SHA-256 preservation
#   5. Primary-mapper unlock (/dev/mapper/workspaces, LUKS_MONITOR_PROFILE=primary) + sentinel SHA-256 match
#
# Emits a secret-free structured event to Better Stack Logs and powers off. Zero SSH.
# Rendered by Terraform templatefile(): shell variable braces are written $${...}.
set -uo pipefail
umask 077

DEV="/dev/disk/by-id/scsi-0HC_Volume_${volume_id}"
MNT="/mnt/data"
MAPPER_NAME="workspaces"
MAPPER_DEV="/dev/mapper/$${MAPPER_NAME}"
LUKS_MONITOR_PROFILE="primary"
BS_URL='${betterstack_ingest_url}'
HOST_LABEL='${host_name}'
RUN_ID='${run_id}'
EXPECTED_LUKS_UUID='${expected_luks_uuid}'
EXPECTED_HEADER_SHA256='${expected_header_sha256}'
EXPECTED_SENTINEL_SHA256='${expected_sentinel_sha256}'
readonly BS_URL_PINNED="https://s2457081.eu-fsn-3.betterstackdata.com/"

if [ "$${BS_URL}" != "$${BS_URL_PINNED}" ] || [[ ! "$${HOST_LABEL}" =~ ^soleur-web1-luks-rehearsal-[0-9]+-adopt$ ]]; then
  echo "web1-luks-rehearsal adopt: refusing — ingest URL or host label does not match pinned contract" >&2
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
        --data-raw "{\"message\":\"SOLEUR_WEB1_LUKS_REHEARSAL phase=adopt run_id=$${RUN_ID} stage=$${stage} $${detail}\",\"level\":\"$${level}\",\"host_name\":\"$${HOST_LABEL}\"}" \
        >/dev/null 2>&1 || true
}

emit start info "status=started profile=$${LUKS_MONITOR_PROFILE}"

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

# Invariant 1: zero server-side automount before cryptsetup open.
if [ -n "$(findmnt -rn -S "$${DEV}" 2>/dev/null || true)" ]; then
  emit automount_check fatal "status=failed reason=unexpected_automount"
  exit 1
fi

# Invariant 2: no format/overwrite — raw device must still report crypto_LUKS.
RAW_FS="$(blkid -o value -s TYPE "$${DEV}" 2>/dev/null || true)"
if [ "$${RAW_FS}" != "crypto_LUKS" ]; then
  emit blkid_check fatal "status=failed reason=not_crypto_luks fs_type=$${RAW_FS:-none}"
  exit 1
fi

# Invariant 3: byte-identical LUKS2 UUID and LUKS2 header SHA-256 preservation.
ACTUAL_LUKS_UUID="$(cryptsetup luksUUID "$${DEV}" 2>/dev/null | tr -d '[:space:]')"
if [ "$${ACTUAL_LUKS_UUID}" != "$${EXPECTED_LUKS_UUID}" ]; then
  emit uuid_check fatal "status=failed reason=luks_uuid_mismatch actual=$${ACTUAL_LUKS_UUID:-none}"
  exit 1
fi

rm -f "$${HDR_FILE}"
if ! cryptsetup luksHeaderBackup "$${DEV}" --header-backup-file "$${HDR_FILE}"; then
  emit header_check fatal "status=failed reason=header_backup_failed"
  exit 1
fi
ACTUAL_HEADER_SHA256="$(sha256sum "$${HDR_FILE}" | awk '{print $1}')"
shred -u "$${HDR_FILE}" 2>/dev/null || rm -f "$${HDR_FILE}"
if [ "$${ACTUAL_HEADER_SHA256}" != "$${EXPECTED_HEADER_SHA256}" ]; then
  emit header_check fatal "status=failed reason=header_sha256_mismatch actual=$${ACTUAL_HEADER_SHA256:-none}"
  exit 1
fi

# Invariant 4 & 5: primary-mapper unlock (/dev/mapper/workspaces) without formatting + sentinel readback.
printf '%s' '${luks_passphrase}' > "$${KEY_FILE}"
chmod 0400 "$${KEY_FILE}"

if ! cryptsetup open --type luks2 --key-file "$${KEY_FILE}" "$${DEV}" "$${MAPPER_NAME}"; then
  emit open fatal "status=failed reason=luks_open_failed"
  exit 1
fi

mkdir -p "$${MNT}"
if ! mount -o ro "$${MAPPER_DEV}" "$${MNT}"; then
  emit mount fatal "status=failed reason=mount_ro_failed"
  exit 1
fi

SENTINEL_PATH="$${MNT}/.web1-luks-rehearsal-sentinel"
if [ ! -f "$${SENTINEL_PATH}" ]; then
  emit sentinel fatal "status=failed reason=sentinel_missing"
  exit 1
fi
ACTUAL_SENTINEL_SHA256="$(sha256sum "$${SENTINEL_PATH}" | awk '{print $1}')"
if [ "$${ACTUAL_SENTINEL_SHA256}" != "$${EXPECTED_SENTINEL_SHA256}" ]; then
  emit sentinel fatal "status=failed reason=sentinel_sha256_mismatch actual=$${ACTUAL_SENTINEL_SHA256:-none}"
  exit 1
fi

umount "$${MNT}" || true
cryptsetup close "$${MAPPER_NAME}" || true

emit complete info "status=ok profile=$${LUKS_MONITOR_PROFILE} mapper=$${MAPPER_DEV} attach_seconds=$${ATTACH_SECONDS} automount_observed=false blkid_type=$${RAW_FS} luks_uuid_match=true header_sha256_match=true sentinel_sha256_match=true"
cleanup
echo o > /proc/sysrq-trigger
sleep 60
exit 1
