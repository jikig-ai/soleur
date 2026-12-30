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
case "$-" in
  *x*)
    printf '[FATAL] refusing to trace with a live credential set (see #7797)\n' >&2
    exit 78
    ;;
esac
export LC_ALL=C
umask 077

unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME HOSTALIASES LOCALDOMAIN RES_OPTIONS TAR_OPTIONS
unset HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy

DEV="/dev/disk/by-id/scsi-0HC_Volume_${volume_id}"
MNT="/mnt/data"
MAPPER_NAME="workspaces"
MAPPER_DEV="/dev/mapper/$${MAPPER_NAME}"
BS_URL='${betterstack_ingest_url}'
BS_TOKEN='${betterstack_logs_token}'
HOST_LABEL='${host_name}'
RUN_ID='${run_id}'
SENTINEL_HEX='${sentinel_hex}'
readonly BS_URL_PINNED="https://s2457081.eu-fsn-3.betterstackdata.com/"

SHM_DIR=""
KEY_FILE=""
HDR_FILE=""
cleanup() {
  local mode="$${1:-exit}" _f=""
  if [ "$${mode}" != "startup" ]; then
    if [ -n "$${KEY_FILE}" ] && [ ! -L "$${KEY_FILE}" ] && [ -f "$${KEY_FILE}" ]; then
      shred -u -f "$${KEY_FILE}" 2>/dev/null || rm -f "$${KEY_FILE}"
    fi
    if [ -n "$${HDR_FILE}" ] && [ ! -L "$${HDR_FILE}" ] && [ -f "$${HDR_FILE}" ]; then
      shred -u -f "$${HDR_FILE}" 2>/dev/null || rm -f "$${HDR_FILE}"
    fi
    if [ -n "$${SHM_DIR}" ] && [ ! -L "$${SHM_DIR}" ] && [ -d "$${SHM_DIR}" ]; then
      rmdir "$${SHM_DIR}" 2>/dev/null || rm -rf "$${SHM_DIR}"
    fi
  fi
  for _f in /var/lib/cloud/instances/*/user-data* /var/lib/cloud/instances/*/scripts/* /var/lib/cloud/instances/*/obj.pkl /var/lib/cloud/instances/*/cloud-config.txt; do
    [ ! -L "$${_f}" ] && [ -f "$${_f}" ] || continue
    if [ "$${mode}" = "startup" ] && [ "$${_f}" -ef "$0" ]; then
      continue
    fi
    shred -u -f "$${_f}" 2>/dev/null || rm -f "$${_f}"
  done
}
trap 'cleanup exit' EXIT

if [ "$${BS_URL}" != "$${BS_URL_PINNED}" ] || [[ ! "$${HOST_LABEL}" =~ ^soleur-web1-luks-rehearsal-[0-9]+-seed$ ]]; then
  echo "web1-luks-rehearsal seed: refusing — ingest URL or host label does not match pinned contract" >&2
  exit 1
fi
if [ -z "$${BS_TOKEN}" ] || [[ ! "$${BS_TOKEN}" =~ ^[A-Za-z0-9._~+/=-]+$ ]]; then
  echo "web1-luks-rehearsal seed: refusing — invalid or empty Better Stack ingest token" >&2
  exit 1
fi
if [[ ! "$${RUN_ID}" =~ ^[0-9]{1,20}$ ]]; then
  echo "web1-luks-rehearsal seed: refusing — invalid run_id" >&2
  exit 1
fi

emit() {
  local stage="$1" level="$2" detail="$3" payload="" http_code=""
  payload="$(python3 -c 'import json,sys; print(json.dumps({"message": f"SOLEUR_WEB1_LUKS_REHEARSAL phase=seed run_id={sys.argv[1]} stage={sys.argv[2]} {sys.argv[3]}", "level": sys.argv[4], "host_name": sys.argv[5]}))' "$${RUN_ID}" "$${stage}" "$${detail}" "$${level}" "$${HOST_LABEL}")" || return 1
  http_code="$(curl --disable --noproxy '*' --proto =https --proto-redir =https --connect-timeout 5 -m 10 --retry 3 --retry-delay 2 --retry-all-errors -sS -o /dev/null -w '%%{http_code}' -X POST "$${BS_URL}" \
    -K - \
    -H 'Content-Type: application/json' \
    --data-raw "$${payload}" < <(printf 'header = "Authorization: Bearer %s"\n' "$${BS_TOKEN}"))" || {
      echo "seed: emit stage=$${stage} failed (http=$${http_code:-err})" >&2
      return 1
    }
  case "$${http_code}" in
    2??) return 0 ;;
    *) echo "seed: emit stage=$${stage} unexpected http=$${http_code}" >&2; return 1 ;;
  esac
}

main() {
cleanup startup

SHM_DIR="$(mktemp -d /dev/shm/rehearsal-luks-dir.XXXXXX)" || { echo "seed: mktemp SHM_DIR failed" >&2; exit 1; }
KEY_FILE="$${SHM_DIR}/key"
HDR_FILE="$${SHM_DIR}/hdr"

emit start info "status=started" || true

export DEBIAN_FRONTEND=noninteractive
if ! apt-get -o DPkg::Lock::Timeout=120 update -qq || ! apt-get -o DPkg::Lock::Timeout=120 install -y -qq cryptsetup e2fsprogs util-linux; then
  emit deps fatal "status=failed reason=apt_install_failed" || true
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
if [ "$${ATTACHED}" -ne 1 ] || [ "$${ATTACH_SECONDS}" -lt 0 ] || [ "$${ATTACH_SECONDS}" -ge 300 ]; then
  emit attach fatal "status=failed attach_seconds=$${ATTACH_SECONDS}" || true
  exit 1
fi

if [ -n "$(findmnt -rn -S "$${DEV}" 2>/dev/null || true)" ]; then
  emit automount_check fatal "status=failed reason=unexpected_automount" || true
  exit 1
fi

RAW_FS="$(blkid -o value -s TYPE "$${DEV}" 2>/dev/null || true)"
if [ -n "$${RAW_FS}" ]; then
  emit raw_check fatal "status=failed reason=device_not_blank fs_type=$${RAW_FS}" || true
  exit 1
fi

if ! printf '%s' '${luks_passphrase}' > "$${KEY_FILE}" || ! chmod 0400 "$${KEY_FILE}"; then
  emit keyfile fatal "status=failed reason=keyfile_write_failed" || true
  exit 1
fi

if ! cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --hash sha256 --key-file "$${KEY_FILE}" "$${DEV}"; then
  emit format fatal "status=failed reason=luks_format_failed" || true
  exit 1
fi

LUKS_UUID="$(cryptsetup luksUUID "$${DEV}" 2>/dev/null | tr -d '[:space:]')"
if [[ ! "$${LUKS_UUID}" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then
  emit header fatal "status=failed reason=missing_luks_uuid" || true
  exit 1
fi

rm -f "$${HDR_FILE}"
if ! cryptsetup luksHeaderBackup "$${DEV}" --header-backup-file "$${HDR_FILE}"; then
  emit header fatal "status=failed reason=header_backup_failed" || true
  exit 1
fi
HEADER_SHA256="$(sha256sum "$${HDR_FILE}" | awk '{print $1}')"
shred -u "$${HDR_FILE}" 2>/dev/null || rm -f "$${HDR_FILE}"
if [[ ! "$${HEADER_SHA256}" =~ ^[0-9a-f]{64}$ ]]; then
  emit header fatal "status=failed reason=header_sha256_invalid" || true
  exit 1
fi

if ! cryptsetup open --type luks2 --key-file "$${KEY_FILE}" "$${DEV}" "$${MAPPER_NAME}"; then
  emit open fatal "status=failed reason=luks_open_failed" || true
  exit 1
fi
shred -u -f "$${KEY_FILE}" 2>/dev/null || rm -f "$${KEY_FILE}"

if ! mkfs.ext4 -q -F "$${MAPPER_DEV}"; then
  emit mkfs fatal "status=failed reason=mkfs_failed" || true
  exit 1
fi

if ! mkdir -p "$${MNT}" || ! mount -o rw "$${MAPPER_DEV}" "$${MNT}"; then
  emit mount fatal "status=failed reason=mount_failed" || true
  exit 1
fi

SENTINEL_PATH="$${MNT}/.web1-luks-rehearsal-sentinel"
if ! printf 'web1-luks-rehearsal run=%s token=%s\n' "$${RUN_ID}" "$${SENTINEL_HEX}" > "$${SENTINEL_PATH}" || ! sync -f "$${SENTINEL_PATH}"; then
  emit sentinel fatal "status=failed reason=sentinel_write_failed" || true
  exit 1
fi
SENTINEL_SHA256="$(sha256sum "$${SENTINEL_PATH}" | awk '{print $1}')"
if [[ ! "$${SENTINEL_SHA256}" =~ ^[0-9a-f]{64}$ ]]; then
  emit sentinel fatal "status=failed reason=sentinel_sha256_invalid" || true
  exit 1
fi

if ! umount "$${MNT}"; then
  emit umount fatal "status=failed reason=umount_failed" || true
  exit 1
fi
if ! cryptsetup close "$${MAPPER_NAME}"; then
  emit close fatal "status=failed reason=cryptsetup_close_failed" || true
  exit 1
fi

if ! emit complete info "status=ok attach_seconds=$${ATTACH_SECONDS} automount_observed=false luks_uuid=$${LUKS_UUID} header_sha256=$${HEADER_SHA256} sentinel_sha256=$${SENTINEL_SHA256}"; then
  echo "seed: fatal — failed to emit complete marker to Better Stack" >&2
  exit 1
fi
cleanup exit
systemctl poweroff --no-block 2>/dev/null || echo o > /proc/sysrq-trigger
exit 0
}
main "$@"
