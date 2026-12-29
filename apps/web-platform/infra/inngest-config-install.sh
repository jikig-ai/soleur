#!/usr/bin/env bash
# inngest-config-install.sh — host-scoped root installer for soleur-inngest's
# signed config-refresh channel (ADR-135, #13430 Option 2, CTO T3-Amended #13778).
#
# Installed at /usr/local/bin/infra-config-install on soleur-inngest via
# cloud-init-inngest.yml (`infra_config_install_text`). Keeps LOG_TAG="infra-config-install"
# so vector.toml's existing journald allowlist ships its records unchanged.
#
# DEST_SPEC holds ONLY the four dedicated-host refresh-set members in
# apps/web-platform/infra/inngest-config-refresh-set.txt (enforced by exact
# set-equality in inngest-config-refresh.test.sh S7). Web-host destinations,
# /etc/default/* env-file writes, and systemd unit/drop-in writes are excluded
# by construction — zero lateral write surface and zero shared-DEST_SPEC
# user_data budget coupling with web hosts (#13430).
set -euo pipefail

readonly LOG_TAG="infra-config-install"

declare -rA DEST_SPEC=(
  ["/usr/local/bin/inngest-redis-bootstrap.sh"]="755 root:root"
  ["/usr/local/bin/inngest-cutover-flip.sh"]="755 root:root"
  ["/usr/local/bin/inngest-server-flip-guard.sh"]="755 root:root"
  ["/usr/local/bin/cat-inngest-cutover-state.sh"]="755 root:root"
)

DESTDIR="${TEST_DESTDIR:-}"

usage() {
  echo "usage: infra-config-install <canonical-dest> <mode> <owner> < payload" >&2
  exit 2
}

[[ "$#" -eq 3 ]] || usage
dest_canonical="$1"
caller_mode="$2"
caller_owner="$3"

reject() {
  local reason="$1"
  logger -t "$LOG_TAG" "REJECTED: dest=$dest_canonical reason=$reason" 2>/dev/null || true
  echo "ERROR: install rejected ($reason) for $dest_canonical" >&2
  exit 3
}

spec="${DEST_SPEC[$dest_canonical]:-}"
[[ -n "$spec" ]] || reject "dest_not_allowlisted"
read -r mode owner <<< "$spec"

[[ "$caller_mode" == "$mode" ]] || reject "mode_mismatch:caller=$caller_mode:expected=$mode"
[[ "$caller_owner" == "$owner" ]] || reject "owner_mismatch:caller=$caller_owner:expected=$owner"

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

dest="${DESTDIR}${dest_canonical}"
dest_dir="$(dirname "$dest")"

[[ -L "$dest" ]] && reject "dest_symlink"
[[ -L "$dest_dir" ]] && reject "dest_dir_symlink"

install_fail() {
  local reason="$1"
  logger -t "$LOG_TAG" "FAILED: dest=$dest_canonical reason=$reason" 2>/dev/null || true
  echo "ERROR: install failed ($reason) for $dest_canonical" >&2
  exit 1
}

assert_fixture_dir "$dest"
mkdir -p "$dest_dir" 2>/dev/null || install_fail "mkdir_dest_dir"

tmp="$(mktemp "${dest_dir}/tmp.infra-config-install.XXXXXX" 2>/dev/null)" || install_fail "mktemp"
trap 'rm -f "$tmp"' EXIT

assert_fixture_dir "$tmp"
cat > "$tmp" || install_fail "write"

if [[ -f "$dest" && ! -L "$dest" ]]; then
  new_sha="$(sha256sum "$tmp" 2>/dev/null | awk '{print $1}')" || new_sha=""
  old_sha="$(sha256sum "$dest" 2>/dev/null | awk '{print $1}')" || old_sha=""
  if [[ -n "$new_sha" && "$new_sha" == "$old_sha" ]]; then
    touch -r "$dest" "$tmp" 2>/dev/null || true
  fi
fi

chmod "$mode" "$tmp" || install_fail "chmod"
if [[ -z "$DESTDIR" ]]; then
  chown "$owner" "$tmp" || install_fail "chown"
fi
mv -fT "$tmp" "$dest" || install_fail "mv"

logger -t "$LOG_TAG" "installed: $dest_canonical mode=$mode owner=$owner" 2>/dev/null || true
exit 0
