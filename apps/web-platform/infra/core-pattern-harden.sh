#!/usr/bin/env bash
# Stop the kernel handing crash dumps to a program (#13946 Gate B-3).
#
# When kernel.core_pattern starts with a pipe or a socket, the kernel ignores RLIMIT_CORE, so the
# zero core limit on the credential hook and the injector protects nothing. This points the
# pattern at a path that cannot exist, stops the unit that would write it back, and proves the
# value from the drop-ins the next boot will read.
#
# Runs as root from terraform_data.core_pattern_harden (web-1), .core_pattern_harden_web2 and
# soleur-host-bootstrap.sh (fresh hosts). Prints ONE line on stdout, without the raw pattern or a
# dump's file name. Everything else goes to stderr, where a failed systemd-sysctl may name the
# value it could not write. Never deletes a dump.
#
# To undo it, ship a forward change to this script; ADR-325 "Undoing it" has the steps. A revert
# leaves the drop-in and the mask on the hosts. Tests: ci-deploy-broker-probes.test.sh, which redirects every path below.
set -euo pipefail
export LC_ALL=C

DEAD_PATTERN=/nonexistent/core
dead_path="${CPH_DEAD_PATH:-/nonexistent}"
sysctl_dir="${CPH_SYSCTL_DIR:-/etc/sysctl.d}"
systemd_sysctl="${CPH_SYSTEMD_SYSCTL:-/usr/lib/systemd/systemd-sysctl}"
proc_core_pattern="${CPH_PROC_CORE_PATTERN:-/proc/sys/kernel/core_pattern}"
dump_dirs="${CPH_DUMP_DIRS:-/var/crash /var/lib/systemd/coredump /var/lib/apport/coredump}"

reason=unexpected
tmp=""

report() {
  trap - EXIT
  set +e
  local raw="" piped=unknown files=0 bytes=0 kib status=fail dir sizes size
  [[ -z "$tmp" ]] || rm -f -- "$tmp"
  { IFS= read -r raw <"$proc_core_pattern"; } 2>/dev/null
  case "$raw" in
    '') ;;
    '|'* | '@'*) piped=true ;;
    *) piped=false ;;
  esac
  for dir in $dump_dirs; do
    [[ -e "$dir" ]] || continue
    if ! sizes="$(find -H "$dir" -type f -printf '%s\n' 2>/dev/null)"; then
      files=unknown
      break
    fi
    for size in $sizes; do
      files=$((files + 1))
      bytes=$((bytes + size))
    done
  done
  kib=$(((bytes + 1023) / 1024))
  [[ "$files" != unknown ]] || kib=unknown
  [[ "$reason" != none ]] || status=ok
  printf 'core_pattern_harden status=%s reason=%s core_pattern_piped=%s crash_files=%s crash_kib=%s\n' \
    "$status" "$reason" "$piped" "$files" "$kib"
  [[ "$status" == ok ]] && exit 0
  exit 1
}
trap report EXIT

fail() {
  reason="$1"
  exit 1
}

# step 1: a dump could be written if the dead path existed. Nothing is changed in that case.
if [[ -e "$dead_path" || -L "$dead_path" ]]; then fail dead_path_exists; fi

# step 2: the temporary name does not end in .conf, so systemd never reads a leftover.
dropin="$sysctl_dir/99-soleur-core-pattern.conf"
{
  tmp="$(mktemp "$sysctl_dir/.soleur-core-pattern.XXXXXX")" &&
    printf '# Managed by core-pattern-harden.sh (#13946). Edits are overwritten.\nkernel.core_pattern=%s\n' "$DEAD_PATTERN" >"$tmp" &&
    chmod 0644 "$tmp" &&
    mv -f -- "$tmp" "$dropin"
} >&2 || fail dropin_write
tmp=""

# step 3: before the apply, because apport writes the pattern back when it stops. Stopping an
# absent unit exits 5, so only a unit that can run is stopped. The mask covers a later install.
load_state="$(systemctl show --property=LoadState --value apport.service)" || fail unit_query
case "$load_state" in
  '') fail unit_query ;;
  not-found | masked) ;;
  *)
    systemctl stop apport.service >&2 || fail apport_stop
    ;;
esac
systemctl mask apport.service >&2 || fail apport_mask

# step 4: reads every drop-in in boot order. `sysctl -w` would prove only this moment.
"$systemd_sysctl" --prefix=kernel.core_pattern >&2 || fail sysctl_apply

# step 5
{ IFS= read -r live <"$proc_core_pattern"; } 2>/dev/null || fail readback_unreadable
[[ "$live" == "$DEAD_PATTERN" ]] || fail readback_mismatch

reason=none
