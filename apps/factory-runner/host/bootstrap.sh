#!/bin/bash
# bootstrap.sh: install the factory-runner host from the verified checkout (ADR-352, plan
# Phase 4). Run ONCE per instance, as root, as the last cloud-init runcmd entry. Every later
# boot is driven by factory-runner-start.service (installed and enabled here).
#
# INTERFACE (runner-cloud-init.yml calls it; keep the two in step):
#
#   Cloud-init clones the public repo to the FIXED path /opt/factory-runner/repo, fetching only
#   refs/heads/main (F20: never a by-SHA fetch, which can return refs/pull/* and fork objects),
#   fails closed on ancestry and on HEAD, then runs this file from that clone:
#
#     git clone --filter=blob:none --no-checkout --single-branch --branch main --no-tags \
#       https://github.com/jikig-ai/soleur.git /opt/factory-runner/repo
#     git -C /opt/factory-runner/repo merge-base --is-ancestor "$PIN" refs/remotes/origin/main
#     git -C /opt/factory-runner/repo checkout -q --detach "$PIN"
#     test "$(git -C /opt/factory-runner/repo rev-parse HEAD)" = "$PIN"
#     env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root \
#       FACTORY_RUNNER_COMMIT_SHA="$PIN" \
#       FACTORY_RUNNER_BASE_IMAGE_DIGEST=sha256:<64 hex> \
#       FACTORY_RUNNER_VOLUME_ID=<hcloud volume id, digits> \
#       FACTORY_RUNNER_WORKER_ORIGIN=https://<worker host> \
#       FACTORY_RUNNER_BETTERSTACK_INGEST_HOST=<per-source ingest host> \
#       /bin/bash /opt/factory-runner/repo/apps/factory-runner/host/bootstrap.sh
#
#   All five values are NON-SECRET (they sit in the keyless render whose hash triggers a host
#   replace). The Doppler read token is never passed here: secrets-fetch.sh reads it from the
#   metadata endpoint itself, from the user_data line `# FACTORY_RUNNER_DOPPLER_READ_TOKEN=<t>`.
#   Packages cloud-init must install first: docker.io, cryptsetup, git, curl, nftables,
#   python3 (present on the Ubuntu 24.04 image). This script installs cloudflared and Vector
#   itself from version- and sha256-pinned artifacts, so host.test.sh can pin them.
#
#   `bootstrap.sh --verify-only <repo_dir>` runs only the F20 provenance check (with
#   FACTORY_RUNNER_COMMIT_SHA set) and exits; host.test.sh drives it against scratch repos.
#
# PROVENANCE (F20, "integrity plus main ancestry"): the pin must be an ancestor of the fetched
# main tip, HEAD must equal the pin, and the checkout must be unmodified. This file and
# luks-open.sh run as root, so ancestry ties them to main's ruleset (no force-push).
#
# LOGGING: every line goes to journald as `systemd-cat -t factory-runner-boot` (cloud-init
# runcmd output would otherwise land under the `cloud-init` tag, which Vector does not ship).
set -euo pipefail
umask 022

REPO_DIR="/opt/factory-runner/repo"
HOST_SRC_REL="apps/factory-runner/host"
LIBEXEC="/usr/local/libexec/factory-runner"
ETC="/etc/factory-runner"
UNIT_DIR="/etc/systemd/system"
IMAGE_REPO="mirror.gcr.io/library/node:24-trixie-slim"

# Pinned host artifacts (bump together with a host replace).
CLOUDFLARED_VERSION="2026.10.4"
CLOUDFLARED_SHA256="3d73cd9f085de5a947fce8a72d0acc34a6a18cb23f369549b1cd0efc51121e98"
VECTOR_VERSION="0.43.1"
VECTOR_SHA256="8a3cc62d18ec88bb8433159d1d3455d3c77fefff73ce46d4f8cc464e100f65f1"

UNITS="factory-runner-nftables.service factory-runner-secrets-base.service factory-runner-secrets.service factory-runner-luks.service factory-runner.service factory-runner-cloudflared.service factory-runner-vector.service factory-runner-heartbeat.service factory-runner-heartbeat.timer factory-runner-start.service"

log() {
  printf 'event=boot %s\n' "$*" >&2
  printf 'event=boot %s\n' "$*" | systemd-cat -t factory-runner-boot -p info 2>/dev/null || true
}
die() {
  printf '<3>event=boot result=failed reason=%s\n' "$1" >&2
  printf 'event=boot result=failed reason=%s\n' "$1" | systemd-cat -t factory-runner-boot -p err 2>/dev/null || true
  exit 1
}

verify_provenance() {
  local repo="$1" pin="$2" tip head
  [[ "$pin" =~ ^[0-9a-f]{40}$ ]] || die commit_sha_invalid
  case "$repo" in /*) ;; *) die repo_dir_not_absolute ;; esac
  [ -d "$repo/.git" ] || die repo_absent
  tip="$(git -C "$repo" rev-parse -q --verify 'refs/remotes/origin/main^{commit}' 2>/dev/null)" \
    || tip="$(git -C "$repo" rev-parse -q --verify 'FETCH_HEAD^{commit}' 2>/dev/null)" \
    || die main_ref_absent
  git -C "$repo" merge-base --is-ancestor "$pin" "$tip" 2>/dev/null || die pin_not_main_ancestor
  head="$(git -C "$repo" rev-parse HEAD 2>/dev/null)" || die head_unreadable
  [ "$head" = "$pin" ] || die head_not_pin
  git -C "$repo" diff-index --quiet HEAD -- 2>/dev/null || die checkout_modified
  log "provenance=ok pin=${pin}"
}

if [ "${1:-}" = "--verify-only" ]; then
  [ -n "${2:-}" ] || die verify_only_needs_repo_dir
  verify_provenance "$2" "${FACTORY_RUNNER_COMMIT_SHA:-}"
  exit 0
fi
[ "$#" -eq 0 ] || die unexpected_arguments
[ "$(id -u)" -eq 0 ] || die not_root

# --- inputs (closed set, each shape-checked) ------------------------------------------------
PIN="${FACTORY_RUNNER_COMMIT_SHA:-}"
DIGEST="${FACTORY_RUNNER_BASE_IMAGE_DIGEST:-}"
VOLUME_ID="${FACTORY_RUNNER_VOLUME_ID:-}"
WORKER_ORIGIN="${FACTORY_RUNNER_WORKER_ORIGIN:-}"
INGEST_HOST="${FACTORY_RUNNER_BETTERSTACK_INGEST_HOST:-}"
[[ "$DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] || die base_image_digest_invalid
[[ "$VOLUME_ID" =~ ^[0-9]{1,20}$ ]] || die volume_id_invalid
[[ "$WORKER_ORIGIN" =~ ^https://[a-z0-9.-]+$ ]] || die worker_origin_invalid
[[ "$INGEST_HOST" =~ ^[a-z0-9.-]+\.betterstackdata\.com$ ]] || die ingest_host_invalid
log "stage=start pin=${PIN}"

verify_provenance "$REPO_DIR" "$PIN"
SRC="$REPO_DIR/$HOST_SRC_REL"

# _atomic_write NAME MODE (content on stdin): ci-deploy.sh shape, always under /etc/factory-runner.
_atomic_write() {
  local dest="/etc/factory-runner/$1" mode="$2" tmp
  tmp="$(mktemp "/etc/factory-runner/$1.XXXXXX")" || return 1
  if ! chmod "$mode" "$tmp" || ! cat > "$tmp" || ! mv -f "$tmp" "$dest"; then
    rm -f "$tmp" 2>/dev/null || true
    return 1
  fi
}

# --- service identities -------------------------------------------------------------------
_sysuser() { # name [uid]
  getent passwd "$1" >/dev/null && return 0
  if [ -n "${2:-}" ]; then
    getent group "$1" >/dev/null || groupadd --system --gid "$2" "$1"
    useradd --system --uid "$2" --gid "$2" --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin "$1"
  else
    useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin "$1"
  fi
}
_sysuser factory-runner 10001 || die user_factory_runner
_sysuser factory-runner-heartbeat || die user_heartbeat
_sysuser cloudflared || die user_cloudflared
_sysuser vector || die user_vector
log "stage=users"

# --- pinned artifacts (fail closed on a checksum mismatch) ----------------------------------
# On disk, not /run: unpacking needs more than the /run of a 2 GB host. Cloud-init starts this
# script with env -i, so TMPDIR is unset there.
WORK="$(mktemp -d "${TMPDIR:-/var/tmp}/factory-runner-boot.XXXXXX")" || die workdir
trap 'rm -rf "$WORK"' EXIT
if [ "$(dpkg-query -W -f '${Version}' cloudflared 2>/dev/null || true)" != "$CLOUDFLARED_VERSION" ]; then
  curl -fsSL --proto '=https' --max-time 120 -o "$WORK/cloudflared.deb" \
    "https://github.com/cloudflare/cloudflared/releases/download/${CLOUDFLARED_VERSION}/cloudflared-linux-amd64.deb" || die cloudflared_download
  printf '%s  %s\n' "$CLOUDFLARED_SHA256" "$WORK/cloudflared.deb" | sha256sum -c --quiet - || die cloudflared_checksum
  dpkg -i "$WORK/cloudflared.deb" >/dev/null || die cloudflared_install
fi
if [ "$(cat /var/lib/vector-version 2>/dev/null || true)" != "$VECTOR_VERSION" ] || [ ! -x /usr/local/bin/vector ]; then
  curl -fsSL --proto '=https' --max-time 120 -o "$WORK/vector.tgz" \
    "https://packages.timber.io/vector/${VECTOR_VERSION}/vector-${VECTOR_VERSION}-x86_64-unknown-linux-musl.tar.gz" || die vector_download
  printf '%s  %s\n' "$VECTOR_SHA256" "$WORK/vector.tgz" | sha256sum -c --quiet - || die vector_checksum
  tar -xzf "$WORK/vector.tgz" -C "$WORK" || die vector_extract
  install -m 0755 "$WORK/vector-x86_64-unknown-linux-musl/bin/vector" /usr/local/bin/vector || die vector_install
  printf '%s\n' "$VECTOR_VERSION" > /var/lib/vector-version
fi
log "stage=artifacts cloudflared=${CLOUDFLARED_VERSION} vector=${VECTOR_VERSION}"

# --- files from the verified checkout ---------------------------------------------------------
install -d -m 0755 "$LIBEXEC" "$ETC" /etc/systemd/journald.conf.d /etc/docker
for s in luks-open.sh secrets-fetch.sh heartbeat.sh; do
  install -m 0755 -o root -g root "$SRC/$s" "$LIBEXEC/$s" || die "install_$s"
done
for u in $UNITS; do
  install -m 0644 -o root -g root "$SRC/$u" "$UNIT_DIR/$u" || die "install_$u"
done
install -m 0644 "$SRC/journald-factory-runner.conf" /etc/systemd/journald.conf.d/factory-runner.conf || die install_journald
install -m 0644 "$SRC/docker-daemon.json" /etc/docker/daemon.json || die install_daemon_json
install -m 0644 "$SRC/vector.toml" "$ETC/vector.toml" || die install_vector_toml
install -m 0644 "$SRC/factory-runner.nft" "$ETC/factory-runner.nft" || die install_nft

# Non-secret host settings (units read them through EnvironmentFile=).
printf 'FACTORY_RUNNER_IMAGE=%s@%s\nFACTORY_RUNNER_VOLUME_ID=%s\nFACTORY_RUNNER_BETTERSTACK_INGEST_HOST=%s\nFACTORY_RUNNER_COMMIT_SHA=%s\n' \
  "$IMAGE_REPO" "$DIGEST" "$VOLUME_ID" "$INGEST_HOST" "$PIN" | _atomic_write host.env 0644 || die write_host_env
# Non-secret runner settings, bind-mounted read-only at /run/config/runner. Secrets never
# appear here (they live in /run/factory-runner/runner.secrets -> /run/secrets/runner).
printf 'FACTORY_RUNNER_LISTEN_HOST=0.0.0.0\nFACTORY_RUNNER_PORT=8787\nWORKER_ORIGIN=%s\nFACTORY_RUNNER_STATE_DIR=/var/lib/factory-runner\nFACTORY_RUNNER_WORKSPACE_ROOT=/workspaces\nFACTORY_RUNNER_SECRETS_FILE=/run/secrets/runner\n' \
  "$WORKER_ORIGIN" | _atomic_write runner.conf 0644 || die write_runner_conf

# The unmounted state mountpoint is root-owned mode 0000: it can never receive a database.
if ! mountpoint -q /var/lib/factory-runner; then
  install -d -m 0000 -o root -g root /var/lib/factory-runner
  chmod 0000 /var/lib/factory-runner
fi
log "stage=files"

# --- activation -------------------------------------------------------------------------------
systemctl daemon-reload || die daemon_reload
systemctl restart systemd-journald || die journald_restart
systemctl enable factory-runner-nftables.service factory-runner-start.service factory-runner-heartbeat.timer >/dev/null 2>&1 || die enable_units
# Blocking: the metadata drops must be loaded before Docker (re)starts with the new daemon.json.
systemctl start factory-runner-nftables.service || die nftables_load
systemctl restart docker.service || die docker_restart
# Non-blocking: the secret-fetch units poll without bound and must not hold cloud-final.
systemctl start --no-block factory-runner-start.service || die start_chain
log "stage=installed result=ok"
