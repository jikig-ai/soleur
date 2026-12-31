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
LUKS_MONITOR_PROFILE="primary"
BS_URL='${betterstack_ingest_url}'
BS_TOKEN='${betterstack_logs_token}'
HOST_LABEL='${host_name}'
RUN_ID='${run_id}'
EXPECTED_LUKS_UUID='${expected_luks_uuid}'
EXPECTED_HEADER_SHA256='${expected_header_sha256}'
EXPECTED_SENTINEL_SHA256='${expected_sentinel_sha256}'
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

if [ "$${BS_URL}" != "$${BS_URL_PINNED}" ] || [[ ! "$${HOST_LABEL}" =~ ^soleur-web1-luks-rehearsal-[0-9]+-adopt$ ]]; then
  echo "web1-luks-rehearsal adopt: refusing — ingest URL or host label does not match pinned contract" >&2
  exit 1
fi
if [ -z "$${BS_TOKEN}" ] || [[ ! "$${BS_TOKEN}" =~ ^[A-Za-z0-9._~+/=-]+$ ]]; then
  echo "web1-luks-rehearsal adopt: refusing — invalid or empty Better Stack ingest token" >&2
  exit 1
fi
if [[ ! "$${RUN_ID}" =~ ^[0-9]{1,20}$ ]]; then
  echo "web1-luks-rehearsal adopt: refusing — invalid run_id" >&2
  exit 1
fi
if [[ ! "$${EXPECTED_LUKS_UUID}" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] \
  || [[ ! "$${EXPECTED_HEADER_SHA256}" =~ ^[0-9a-f]{64}$ ]] \
  || [[ ! "$${EXPECTED_SENTINEL_SHA256}" =~ ^[0-9a-f]{64}$ ]]; then
  echo "web1-luks-rehearsal adopt: refusing — missing or malformed Phase A expected digests" >&2
  exit 1
fi

emit() {
  local stage="$1" level="$2" detail="$3" payload="" http_code=""
  payload="$(python3 -c 'import json,sys; print(json.dumps({"message": f"SOLEUR_WEB1_LUKS_REHEARSAL phase=adopt run_id={sys.argv[1]} stage={sys.argv[2]} {sys.argv[3]}", "level": sys.argv[4], "host_name": sys.argv[5]}))' "$${RUN_ID}" "$${stage}" "$${detail}" "$${level}" "$${HOST_LABEL}")" || return 1
  http_code="$(curl --disable --noproxy '*' --proto =https --proto-redir =https --connect-timeout 5 -m 10 --retry 3 --retry-delay 2 --retry-all-errors -sS -o /dev/null -w '%%{http_code}' -X POST "$${BS_URL}" \
    -K - \
    -H 'Content-Type: application/json' \
    --data-raw "$${payload}" < <(printf 'header = "Authorization: Bearer %s"\n' "$${BS_TOKEN}"))" || {
      echo "adopt: emit stage=$${stage} failed (http=$${http_code:-err})" >&2
      return 1
    }
  case "$${http_code}" in
    2??) return 0 ;;
    *) echo "adopt: emit stage=$${stage} unexpected http=$${http_code}" >&2; return 1 ;;
  esac
}

main() {
cleanup startup

SHM_DIR="$(mktemp -d /dev/shm/rehearsal-luks-dir.XXXXXX)" || { echo "adopt: mktemp SHM_DIR failed" >&2; exit 1; }
KEY_FILE="$${SHM_DIR}/key"
HDR_FILE="$${SHM_DIR}/hdr"

emit start info "status=started profile=$${LUKS_MONITOR_PROFILE}" || true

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

# Invariant 1: zero server-side automount before cryptsetup open.
if [ -n "$(findmnt -rn -S "$${DEV}" 2>/dev/null || true)" ]; then
  emit automount_check fatal "status=failed reason=unexpected_automount" || true
  exit 1
fi

# Invariant 2: no format/overwrite — raw device must still report crypto_LUKS.
RAW_FS="$(blkid -o value -s TYPE "$${DEV}" 2>/dev/null || true)"
if [ "$${RAW_FS}" != "crypto_LUKS" ]; then
  emit blkid_check fatal "status=failed reason=not_crypto_luks fs_type=$${RAW_FS:-none}" || true
  exit 1
fi

# Invariant 3: byte-identical LUKS2 UUID and LUKS2 header SHA-256 preservation.
ACTUAL_LUKS_UUID="$(cryptsetup luksUUID "$${DEV}" 2>/dev/null | tr -d '[:space:]')"
if [ "$${ACTUAL_LUKS_UUID}" != "$${EXPECTED_LUKS_UUID}" ]; then
  emit uuid_check fatal "status=failed reason=luks_uuid_mismatch actual=$${ACTUAL_LUKS_UUID:-none}" || true
  exit 1
fi

rm -f "$${HDR_FILE}"
if ! cryptsetup luksHeaderBackup "$${DEV}" --header-backup-file "$${HDR_FILE}"; then
  emit header_check fatal "status=failed reason=header_backup_failed" || true
  exit 1
fi
ACTUAL_HEADER_SHA256="$(sha256sum "$${HDR_FILE}" | awk '{print $1}')"
shred -u "$${HDR_FILE}" 2>/dev/null || rm -f "$${HDR_FILE}"
if [ "$${ACTUAL_HEADER_SHA256}" != "$${EXPECTED_HEADER_SHA256}" ]; then
  emit header_check fatal "status=failed reason=header_sha256_mismatch actual=$${ACTUAL_HEADER_SHA256:-none}" || true
  exit 1
fi

# Invariant 4 & 5: primary-mapper unlock (/dev/mapper/workspaces) without formatting + sentinel readback.
if ! printf '%s' '${luks_passphrase}' > "$${KEY_FILE}" || ! chmod 0400 "$${KEY_FILE}"; then
  emit keyfile fatal "status=failed reason=keyfile_write_failed" || true
  exit 1
fi

if ! cryptsetup open --type luks2 --key-file "$${KEY_FILE}" "$${DEV}" "$${MAPPER_NAME}"; then
  emit open fatal "status=failed reason=luks_open_failed" || true
  exit 1
fi
shred -u -f "$${KEY_FILE}" 2>/dev/null || rm -f "$${KEY_FILE}"

if ! mkdir -p "$${MNT}" || ! mount -o ro "$${MAPPER_DEV}" "$${MNT}"; then
  emit mount fatal "status=failed reason=mount_ro_failed" || true
  exit 1
fi

SENTINEL_PATH="$${MNT}/.web1-luks-rehearsal-sentinel"
if [ ! -f "$${SENTINEL_PATH}" ]; then
  emit sentinel fatal "status=failed reason=sentinel_missing" || true
  exit 1
fi
ACTUAL_SENTINEL_SHA256="$(sha256sum "$${SENTINEL_PATH}" | awk '{print $1}')"
if [ "$${ACTUAL_SENTINEL_SHA256}" != "$${EXPECTED_SENTINEL_SHA256}" ]; then
  emit sentinel fatal "status=failed reason=sentinel_sha256_mismatch actual=$${ACTUAL_SENTINEL_SHA256:-none}" || true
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

if ! emit complete info "status=ok profile=$${LUKS_MONITOR_PROFILE} mapper=$${MAPPER_DEV} attach_seconds=$${ATTACH_SECONDS} automount_observed=false blkid_type=$${RAW_FS} luks_uuid_match=true header_sha256_match=true sentinel_sha256_match=true"; then
  echo "adopt: fatal — failed to emit complete marker to Better Stack" >&2
  exit 1
fi
cleanup exit
systemctl poweroff --no-block 2>/dev/null || echo o > /proc/sysrq-trigger
exit 0
}
main "$@"
